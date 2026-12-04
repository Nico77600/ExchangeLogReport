#Requires -Version 7.4
<#
.SYNOPSIS
    The one edit that the package makes to a file of the PowerShell archive: runtime properties inserted into powershell\pwsh.runtimeconfig.json.

.DESCRIPTION
    Dot-sourced by tools\Build-Standalone.ps1 (which makes the edit) and by tools\Build-Engine.ps1 (which accepts it as the only difference between the PowerShell it runs
    under and the pinned archive). .github\scripts\compare_release_source.py makes the same edit on the member of the pinned archive and requires the bytes of the release ZIP;
    the two implementations share the test vectors of tests\support\RuntimeConfigurationVectors.json.

    The edit is declared in product.json (powerShell.runtimeConfiguration): the file, the anchor and the properties. It is anchored: the anchor must be found exactly once, as a
    whole line, and each property is inserted as one line right after it, in the order declared, with the indentation of the anchor plus two spaces and the line ending of the file.
    It is refused when the anchor is not found exactly once, when a declared property is already in the file, when the file has a byte order mark, mixed line endings or is not
    JSON, and when the result is not the original document plus exactly the declared properties.
#>
Set-StrictMode -Version Latest

function Assert-RuntimeConfigurationDeclaration {
    <# The declaration of product.json (powerShell.runtimeConfiguration) as it is read by both implementations: a stop for anything else. #>
    param($Declaration)
    $stop = { param([string]$Why) throw "product.json powerShell.runtimeConfiguration is not valid: $Why." }
    if ($null -eq $Declaration -or $Declaration -isnot [pscustomobject]) { & $stop 'it is not an object' }
    if (@($Declaration.PSObject.Properties.Name | Sort-Object { $_ } -CaseSensitive) -join ',' -cne 'anchor,file,properties') { & $stop 'it must hold file, anchor and properties and nothing else' }
    if ($Declaration.file -isnot [string] -or $Declaration.file -cne 'pwsh.runtimeconfig.json') { & $stop 'file must be pwsh.runtimeconfig.json' }
    if ($Declaration.anchor -isnot [string] -or $Declaration.anchor -cne '"configProperties": {') { & $stop 'anchor must be the line that opens configProperties' }
    $properties = @($Declaration.properties)
    if ($properties.Count -lt 1) { & $stop 'properties is empty' }
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($property in $properties) {
        if ($property -isnot [pscustomobject] -or (@($property.PSObject.Properties.Name | Sort-Object { $_ } -CaseSensitive) -join ',') -cne 'name,value') { & $stop 'a property must hold name and value and nothing else' }
        if ($property.name -isnot [string] -or $property.name -cnotmatch '^[A-Za-z][A-Za-z0-9_.]{0,127}$') { & $stop 'a property name is not valid' }
        $isNumber = $property.value -is [int] -or $property.value -is [long]
        if ($property.value -isnot [bool] -and (-not $isNumber -or $property.value -lt 0 -or $property.value -gt 9007199254740991)) { & $stop "the value of $($property.name) must be true, false or a whole number" }
        if (-not $names.Add($property.name)) { & $stop "$($property.name) is declared twice" }
    }
}

function Get-RuntimeConfigurationWithProperties {
    <# The bytes of the runtime configuration with the declared properties inserted after the anchor. Stops when the file is not exactly what the declaration expects. #>
    param([Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)]$Declaration)
    Assert-RuntimeConfigurationDeclaration $Declaration
    $stop = { param([string]$Why) throw "The runtime configuration cannot be edited: $Why." }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { & $stop 'the file has a byte order mark' }
    try { $text = [Text.UTF8Encoding]::new($false, $true).GetString($Bytes) } catch { & $stop 'the file is not UTF-8' }
    $crlf = [regex]::Matches($text, "`r`n").Count
    $lf = [regex]::Matches($text, "(?<!`r)`n").Count
    if ($text.Contains("`r") -and [regex]::Matches($text, "`r(?!`n)").Count) { & $stop 'the file has a lone carriage return' }
    if ($crlf -and $lf) { & $stop 'the file mixes line endings' }
    $ending = if ($crlf) { "`r`n" } else { "`n" }
    $anchorAt = [regex]::Matches($text, [regex]::Escape($Declaration.anchor)).Count
    $line = [regex]::Matches($text, '(?m)^(?<indent>[ ]*)' + [regex]::Escape($Declaration.anchor) + '\r?$')
    if ($anchorAt -ne 1 -or $line.Count -ne 1) { & $stop "the anchor $($Declaration.anchor) is not found exactly once, as a whole line" }
    foreach ($property in @($Declaration.properties)) {
        if ($text.Contains('"' + $property.name + '"')) { & $stop "$($property.name) is already in the file" }
    }
    $insertAt = $line[0].Index + $line[0].Length + 1
    if ($insertAt -gt $text.Length -or $text[$insertAt - 1] -cne "`n") { & $stop 'the anchor line is the last line of the file' }
    $indent = $line[0].Groups['indent'].Value + '  '
    $inserted = foreach ($property in @($Declaration.properties)) {
        $value = if ($property.value -is [bool]) { if ($property.value) { 'true' } else { 'false' } } else { ([long]$property.value).ToString([Globalization.CultureInfo]::InvariantCulture) }
        "$indent`"$($property.name)`": $value,$ending"
    }
    $edited = $text.Substring(0, $insertAt) + ($inserted -join '') + $text.Substring($insertAt)
    # The result is the original document plus exactly the declared properties, and nothing else moved.
    try {
        $before = ConvertFrom-Json -InputObject $text -AsHashtable
        $result = ConvertFrom-Json -InputObject $edited -AsHashtable
        $expected = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
        foreach ($key in $before.runtimeOptions.configProperties.Keys) { $expected[[string]$key] = $before.runtimeOptions.configProperties[$key] }
        foreach ($property in @($Declaration.properties)) { $expected[[string]$property.name] = $property.value }
        $actual = $result.runtimeOptions.configProperties
        if ($actual -isnot [Collections.IDictionary]) { throw 'no configProperties' }
    }
    catch { & $stop 'the file or the result is not the JSON document of a runtime configuration' }
    if ($actual.Count -ne $expected.Count) { & $stop 'the result does not hold the original properties and the declared ones' }
    foreach ($key in $expected.Keys) {
        if (-not $actual.ContainsKey($key) -or ($actual[$key] -is [bool]) -ne ($expected[$key] -is [bool]) -or "$($actual[$key])" -cne "$($expected[$key])") { & $stop 'the result does not hold the original properties and the declared ones' }
    }
    return , [Text.UTF8Encoding]::new($false).GetBytes($edited)
}

function Get-ArchiveMemberBytes {
    <# The bytes of one member of a ZIP archive, by its exact name. #>
    param([Parameter(Mandatory)][string]$Archive, [Parameter(Mandatory)][string]$Name)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $entry = $zip.GetEntry($Name)
        if ($null -eq $entry) { throw "The archive $Archive has no member $Name." }
        $memory = [IO.MemoryStream]::new()
        $stream = $entry.Open()
        try { $stream.CopyTo($memory) } finally { $stream.Dispose() }
        return , $memory.ToArray()
    }
    finally { $zip.Dispose() }
}

function Set-PackageRuntimeConfiguration {
    <#
        Makes the declared edit in the PowerShell folder of a package: the file there must be the member of the archive, byte for byte, and it is replaced by the member with the
        declared properties inserted. Nothing else of the folder is touched.
    #>
    param([Parameter(Mandatory)][string]$Archive, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)]$Declaration)
    Assert-RuntimeConfigurationDeclaration $Declaration
    $path = Join-Path $Folder $Declaration.file
    $member = Get-ArchiveMemberBytes -Archive $Archive -Name $Declaration.file
    $present = [IO.File]::ReadAllBytes($path)
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($present)) -cne [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($member))) {
        throw "$path is not the file of the archive: the declared edit is made on the archive file only."
    }
    [IO.File]::WriteAllBytes($path, [byte[]](Get-RuntimeConfigurationWithProperties -Bytes $member -Declaration $Declaration))
}

function Get-UnpinnedPowerShellFile {
    <#
        The files of the PowerShell archive (without its .pdb files) that are not, byte for byte, in the PowerShell folder: a file that differs and a file that is missing, named as the archive
        names them. The one difference that is accepted is the declared edit of the runtime configuration: that file may be the file of the archive, or the file of the archive with the declared
        properties inserted. A member that would leave the folder stops the caller.
    #>
    param([Parameter(Mandatory)][string]$Archive, [Parameter(Mandatory)][string]$Folder, $Declaration)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $folderFull = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Folder))
    $notPinned = [Collections.Generic.List[string]]::new()
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        foreach ($member in $zip.Entries) {
            if ($member.FullName.EndsWith('/') -or $member.FullName.EndsWith('.pdb', [StringComparison]::OrdinalIgnoreCase)) { continue }
            $target = [IO.Path]::GetFullPath([IO.Path]::Combine($folderFull, $member.FullName.Replace('/', '\')))
            if (-not $target.StartsWith($folderFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw "The archive member $($member.FullName) leaves the PowerShell folder." }
            if (-not [IO.File]::Exists($target)) { $notPinned.Add("$($member.FullName) (missing)"); continue }
            $memory = [IO.MemoryStream]::new()
            $stream = $member.Open()
            try { $stream.CopyTo($memory) } finally { $stream.Dispose() }
            $original = $memory.ToArray()
            $expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($original))
            $file = [IO.File]::OpenRead($target)
            try { $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($file)) } finally { $file.Dispose() }
            if ($actual -cne $expected -and $null -ne $Declaration -and $member.FullName -ceq $Declaration.file) {
                $edited = [byte[]](Get-RuntimeConfigurationWithProperties -Bytes $original -Declaration $Declaration)
                $expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($edited))
            }
            if ($actual -cne $expected) { $notPinned.Add($member.FullName) }
        }
    }
    finally { $zip.Dispose() }
    return $notPinned.ToArray()
}

function Test-PackageRuntimeConfiguration {
    <# True when the file of the package folder is the member of the archive with the declared edit, byte for byte. #>
    param([Parameter(Mandatory)][string]$Archive, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)]$Declaration)
    $member = Get-ArchiveMemberBytes -Archive $Archive -Name $Declaration.file
    $expected = [byte[]](Get-RuntimeConfigurationWithProperties -Bytes $member -Declaration $Declaration)
    $present = [IO.File]::ReadAllBytes((Join-Path $Folder $Declaration.file))
    return ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($present)) -ceq [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($expected)))
}
