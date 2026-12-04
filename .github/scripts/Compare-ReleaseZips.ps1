#Requires -Version 7.4
<#
.SYNOPSIS
    Compares two release ZIPs built from the same commit and says exactly what differs.

.DESCRIPTION
    Reads both ZIPs as data; nothing in them is extracted to disk or run. Every file entry is compared by its SHA-256. An entry that differs is
    classed SignatureOnly when both copies carry an Authenticode block ("# SIG # Begin signature block") and the bytes before that block are
    identical: that is what a second seal of the same content changes (the signature and its timestamp). A PE image (the engine assembly) is SignatureOnly when both
    copies carry a certificate table and the images are the same bytes once that table, its entry and the check sum are removed (the function of the module that the
    loader and the builder use). Any other difference is Different.

    Verdict
      Identical          the two ZIP files are the same bytes.
      EquivalentPayload  the same entries, in the same set, every one identical or SignatureOnly; only the container bytes, the entry
                         and directory timestamps or the signature blocks differ.
      Different          an entry exists on one side only, or an entry differs outside its signature block.

    -OutputPath writes the result as JSON to a new file (an existing file is never overwritten). -FailOnDifference throws on Different.
    The result object is returned in every case.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReferenceZip,
    [Parameter(Mandatory)][string]$DifferenceZip,
    [string]$OutputPath,
    [switch]$FailOnDifference
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$ReferenceZip = [IO.Path]::GetFullPath($ReferenceZip)
$DifferenceZip = [IO.Path]::GetFullPath($DifferenceZip)
foreach ($path in $ReferenceZip, $DifferenceZip) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "The ZIP does not exist: $path" }
}
if ($OutputPath) {
    $OutputPath = [IO.Path]::GetFullPath($OutputPath)
    if (Test-Path -LiteralPath $OutputPath) { throw "The record already exists; existing files are never overwritten: $OutputPath" }
}

$signatureMarker = '# SIG # Begin signature block'
$signedBodyLimit = 16MB
$imageLimit = 64MB

# The image without its Authenticode data is cut by the function of the module that judges the engine assembly, taken from it by name.
$script:EngineLibraryFile = 'a PE image of the ZIP'
$moduleTokens = $null; $moduleErrors = $null
$moduleAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\..\package\ExchangeLogReport.psm1'), [ref]$moduleTokens, [ref]$moduleErrors)
if ($moduleErrors.Count) { throw "ExchangeLogReport.psm1 does not parse: $($moduleErrors[0].Message)" }
$imageFunction = @($moduleAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-ExlImageWithoutSignature' }, $false))
if ($imageFunction.Count -ne 1) { throw 'ExchangeLogReport.psm1 must define Get-ExlImageWithoutSignature exactly once.' }
. ([scriptblock]::Create($imageFunction[0].Extent.Text))

function Read-ZipEntries([string]$Path, $Directories) {
    $entries = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $position = 0
        foreach ($entry in $archive.Entries) {
            if ($entry.FullName.EndsWith('/')) { $Directories[$entry.FullName] = $entry.LastWriteTime.UtcDateTime; continue }
            if ($entries.ContainsKey($entry.FullName)) { throw "The ZIP holds the entry name twice: $($entry.FullName)" }
            $stream = $entry.Open()
            try { $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)).ToLowerInvariant() } finally { $stream.Dispose() }
            $entries[$entry.FullName] = [pscustomobject]@{
                Name = $entry.FullName; Position = $position++; Length = $entry.Length; Sha256 = $hash; LastWrite = $entry.LastWriteTime.UtcDateTime
            }
        }
    } finally { $archive.Dispose() }
    , $entries
}

# SHA-256 of the bytes before the signature block, or $null when the entry carries none (or is too large to be a signed script).
function Get-SignedBodyHash([string]$Path, [string]$Name) {
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $archive.GetEntry($Name)
        if ($entry.Length -gt $signedBodyLimit) { return $null }
        $memory = [IO.MemoryStream]::new()
        $stream = $entry.Open()
        try { $stream.CopyTo($memory) } finally { $stream.Dispose() }
        $bytes = $memory.ToArray()
        $text = [Text.Encoding]::Latin1.GetString($bytes)
        $index = $text.IndexOf($signatureMarker, [StringComparison]::Ordinal)
        if ($index -lt 0) { return $null }
        $sha256 = [Security.Cryptography.SHA256]::Create()
        try { [Convert]::ToHexString($sha256.ComputeHash($bytes, 0, $index)).ToLowerInvariant() } finally { $sha256.Dispose() }
    } finally { $archive.Dispose() }
}

# SHA-256 of a PE image without its certificate table, or $null when the entry is not a signed, well-formed PE image (or is too large to be the engine assembly).
function Get-UnsignedImageHash([string]$Path, [string]$Name) {
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $archive.GetEntry($Name)
        if ($entry.Length -gt $imageLimit -or $entry.Length -lt 2) { return $null }
        $memory = [IO.MemoryStream]::new()
        $stream = $entry.Open()
        try { $stream.CopyTo($memory) } finally { $stream.Dispose() }
        $bytes = $memory.ToArray()
        if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { return $null }
        try { $image = Get-ExlImageWithoutSignature -Image $bytes } catch { return $null }
        if (-not $image.Signed) { return $null }
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($image.Image)).ToLowerInvariant()
    } finally { $archive.Dispose() }
}

$referenceDirectories = @{}
$otherDirectories = @{}
$reference = Read-ZipEntries $ReferenceZip $referenceDirectories
$other = Read-ZipEntries $DifferenceZip $otherDirectories
$directoryTimestamps = @($referenceDirectories.Keys | Where-Object { $otherDirectories.ContainsKey($_) -and $otherDirectories[$_] -ne $referenceDirectories[$_] }).Count
$onlyReference = @($reference.Keys | Where-Object { -not $other.ContainsKey($_) } | Sort-Object { $_ } -CaseSensitive)
$onlyOther = @($other.Keys | Where-Object { -not $reference.ContainsKey($_) } | Sort-Object { $_ } -CaseSensitive)
$signatureOnly = [Collections.Generic.List[string]]::new()
$different = [Collections.Generic.List[string]]::new()
$timestamps = 0
foreach ($name in @($reference.Keys | Where-Object { $other.ContainsKey($_) } | Sort-Object { $_ } -CaseSensitive)) {
    $left = $reference[$name]
    $right = $other[$name]
    if ($left.LastWrite -ne $right.LastWrite) { $timestamps++ }
    if ($left.Sha256 -ceq $right.Sha256) { continue }
    $leftBody = Get-SignedBodyHash $ReferenceZip $name
    $rightBody = Get-SignedBodyHash $DifferenceZip $name
    if (-not $leftBody -and -not $rightBody) {
        $leftBody = Get-UnsignedImageHash $ReferenceZip $name
        $rightBody = Get-UnsignedImageHash $DifferenceZip $name
    }
    if ($leftBody -and $rightBody -and $leftBody -ceq $rightBody) { $signatureOnly.Add($name) } else { $different.Add($name) }
}
$orderReference = @($reference.Values | Sort-Object Position | ForEach-Object Name)
$orderOther = @($other.Values | Sort-Object Position | ForEach-Object Name)
$sameOrder = ($orderReference -join "`n") -ceq ($orderOther -join "`n")
$referenceSha256 = (Get-FileHash -LiteralPath $ReferenceZip -Algorithm SHA256).Hash.ToLowerInvariant()
$differenceSha256 = (Get-FileHash -LiteralPath $DifferenceZip -Algorithm SHA256).Hash.ToLowerInvariant()
$verdict = if ($referenceSha256 -ceq $differenceSha256) { 'Identical' }
    elseif ($onlyReference.Count -or $onlyOther.Count -or $different.Count) { 'Different' }
    else { 'EquivalentPayload' }

$result = [pscustomobject][ordered]@{
    Verdict = $verdict
    Reference = [ordered]@{ Name = [IO.Path]::GetFileName($ReferenceZip); Bytes = (Get-Item -LiteralPath $ReferenceZip).Length; Sha256 = $referenceSha256; Entries = $reference.Count }
    Difference = [ordered]@{ Name = [IO.Path]::GetFileName($DifferenceZip); Bytes = (Get-Item -LiteralPath $DifferenceZip).Length; Sha256 = $differenceSha256; Entries = $other.Count }
    EntriesInBoth = $reference.Count - $onlyReference.Count
    IdenticalEntries = $reference.Count - $onlyReference.Count - $signatureOnly.Count - $different.Count
    SignatureOnlyEntries = $signatureOnly.ToArray()
    DifferentEntries = $different.ToArray()
    OnlyInReference = $onlyReference
    OnlyInDifference = $onlyOther
    EntryTimestampDifferences = $timestamps
    DirectoryTimestampDifferences = $directoryTimestamps
    DirectoryEntries = [ordered]@{ Reference = $referenceDirectories.Count; Difference = $otherDirectories.Count }
    SameEntryOrder = $sameOrder
}
if ($OutputPath) {
    [IO.File]::WriteAllText($OutputPath, ((ConvertTo-Json -InputObject $result -Depth 6) -replace "`r?`n", "`n") + "`n", [Text.UTF8Encoding]::new($false))
}
if ($FailOnDifference -and $verdict -ceq 'Different') {
    throw "The two ZIPs differ outside their signature blocks: $($different.Count) changed, $($onlyReference.Count) only in the reference, $($onlyOther.Count) only in the other."
}
$result
