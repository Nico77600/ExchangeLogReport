#Requires -Version 7.4
<#
.SYNOPSIS
    Builds the release package ExchangeLogReport-<version>-win-x64 in four phases, so that the owner signs between them.

.DESCRIPTION
    A release carries twelve owner signatures, each with a trusted timestamp: the ten PowerShell files of package\ (signed before the build), the engine assembly
    (-SignEngine), and the manifest PackageIntegrity.psd1 (signed after -Manifest).

    Build (default): copies package\ (the portal is the report template of templates\) and the third-party binaries
    (PowerShell runtime, SQLite tools) into a new folder under -OutputRoot and refuses to continue unless the signed PowerShell files of
    package\ carry the timestamped owner signature. Then the PowerShell that was just extracted and checked builds the engine assembly
    (engine\ExchangeLogReport.Engine.dll) and its build record (engine\ExchangeLogReport.Engine.json) with tools\Build-Engine.ps1, into a folder outside the package, and
    both are placed in the built folder. The SHA-256 of the assembly before signing is printed. No manifest is written.
    -Unsigned (continuous integration): the same build without the signature requirement, and without the engine in the package: the assembly is built twice, from two
    folders, outside the package, the two builds must be the same bytes, and the record is compared with the committed manifest when that manifest describes these
    sources. The package then compiles its verified sources, as a source tree does. The committed package\PackageIntegrity.psd1 is copied when it exists.
    The folder is verified with -DevelopmentMode and an '-unsigned-ci' ZIP is written; it is never a release.
    -SignEngine <package folder>: signs the engine assembly with the certificate that is handed to it, after it has hashed the file in front of it, required the
    SHA-256 that the build printed (-EngineSha256) and the record, and required that the sources of the record are the sources of the package. Nothing of the
    certificate is read before those checks pass. After the signature the file is judged again.
    -TimestampServer (optional with -SignEngine) is handed to Set-AuthenticodeSignature, which speaks the legacy Authenticode timestamp protocol only: use it with a
    server of that protocol. With an RFC 3161 server, leave it out: the assembly is then signed without a timestamp, which the script says, and the RFC 3161 timestamp must
    be added to that signature before -Manifest, which requires it.
    -Manifest <package folder>: requires the engine assembly to be signed by the owner, to be the assembly that its record describes once its signature is removed,
    and the record to describe the sources and the libraries of the folder; hashes the built folder and writes an unsigned PackageIntegrity.psd1. The owner signs it.
    -Seal <package folder>: verifies the signed manifest on the built folder and on package\ (the bytes of the
    protected files must be the ones in the repository), then writes the release ZIP and prints its SHA-256.
    The SPDX 2.3 and CycloneDX 1.6 SBOMs of the ZIP are written next to it (tools\New-Sbom.ps1).
    Every phase checks the SQLite assemblies of lib\sqlite against the upstream SHA-256 pins of product.json (tools\Test-SqliteLibraries.ps1).
    The build makes one edit to a file of the PowerShell archive: the runtime properties that product.json declares (powerShell.runtimeConfiguration) are inserted into
    powershell\pwsh.runtimeconfig.json (tools\RuntimeConfiguration.ps1), and -Manifest requires that file to be the file of the pinned archive with that edit and nothing else.
    The script never reads, exports or stores key material: -SignEngine hands the certificate that the owner gives it to Set-AuthenticodeSignature, and the key stays
    where it is.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.1.0
#>
[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(ParameterSetName = 'Build')][string]$OutputRoot = (Join-Path (Split-Path $PSScriptRoot -Parent) 'artifacts'),
    [Parameter(ParameterSetName = 'Build')][string]$PowerShellArchive,
    [Parameter(ParameterSetName = 'Build')][switch]$Unsigned,
    [Parameter(ParameterSetName = 'SignEngine', Mandatory)][string]$SignEngine,
    [Parameter(ParameterSetName = 'SignEngine', Mandatory)][ValidatePattern('^[0-9A-Fa-f]{64}$')][string]$EngineSha256,
    [Parameter(ParameterSetName = 'SignEngine')][ValidatePattern('^https?://\S+$')][string]$TimestampServer,
    [Parameter(ParameterSetName = 'SignEngine', Mandatory)][Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,
    [Parameter(ParameterSetName = 'Manifest', Mandatory)][string]$Manifest,
    [Parameter(ParameterSetName = 'Seal', Mandatory)][string]$Seal
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root 'package'
$product = Get-Content -LiteralPath (Join-Path $root 'product.json') -Raw | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'RuntimeConfiguration.ps1')
$signer = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'
$signedScripts = @('Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1',
    'src\Test-PackageIntegrity.ps1', 'src\Get-ExlExchangeSettings.ps1', 'Start-Setup.ps1', 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1')
# The signing inventory of a release: the ten scripts, the engine assembly and the manifest, twelve signatures.
$signedLibrary = 'engine\ExchangeLogReport.Engine.dll'
$engineRecord = 'engine\ExchangeLogReport.Engine.json'
$binaryFolders = @('powershell', 'sqlite-tools')

function Get-RelativeFile([string]$Base) {
    Get-ChildItem -LiteralPath $Base -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($Base.Length + 1) } | Sort-Object { $_ } -CaseSensitive
}
function Assert-OwnerSigned([string]$Path, [switch]$WithoutTimestamp) {
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ([string]$signature.Status -cne 'Valid' -or $null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.Thumbprint -cne $signer -or (-not $WithoutTimestamp -and $null -eq $signature.TimeStamperCertificate)) {
        throw "Not signed with the trusted, timestamped owner certificate ($($signature.Status)): $Path"
    }
}
function Assert-SqliteLibraries([string]$Package) {
    [void](& (Join-Path $PSScriptRoot 'Test-SqliteLibraries.ps1') -PackageRoot $Package -ProductFile (Join-Path $root 'product.json'))
}
function Assert-PackageRuntimeConfiguration([string]$Package) {
    # powershell\pwsh.runtimeconfig.json is the file of the pinned archive with the declared properties inserted, byte for byte, and nothing else of the folder is judged here.
    if (-not $product.powerShell.PSObject.Properties['runtimeConfiguration']) { return }
    $archive = Join-Path $root ".cache\PowerShell-$($product.powerShell.version)-win-x64.zip"
    if (-not (Test-Path -LiteralPath $archive -PathType Leaf) -or (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $product.powerShell.sha256) {
        throw "The pinned PowerShell archive is not in ${archive}: the runtime configuration of the package cannot be compared with it. Build the package first, which keeps the archive there."
    }
    if (-not (Test-PackageRuntimeConfiguration -Archive $archive -Folder (Join-Path $Package 'powershell') -Declaration $product.powerShell.runtimeConfiguration)) {
        throw 'powershell\pwsh.runtimeconfig.json is not the file of the pinned archive with the properties that product.json declares, and nothing else.'
    }
}
function Write-Sbom([string]$Package, [string]$ZipPath, [switch]$UnsignedBuild) {
    $arguments = @{ PackageRoot = $Package; ZipPath = $ZipPath; Unsigned = $UnsignedBuild.IsPresent }
    & (Join-Path $PSScriptRoot 'New-Sbom.ps1') @arguments
}
function Write-Manifest([string]$Package) {
    $entries = foreach ($relative in Get-RelativeFile $Package) {
        if ($relative -ceq 'PackageIntegrity.psd1' -or $relative -ceq 'config\ExchangeLogReport.config.psd1') { continue }
        [pscustomobject]@{
            Path = $relative
            Sha256 = (Get-FileHash -LiteralPath (Join-Path $Package $relative) -Algorithm SHA256).Hash
            Binary = ($relative.Split('\')[0] -cin $binaryFolders -and $relative -cne 'sqlite-tools\NOTICE.txt')
        }
    }
    $text = [Text.StringBuilder]::new()
    [void]$text.AppendLine('@{')
    [void]$text.AppendLine('    SchemaVersion = 1')
    [void]$text.AppendLine("    Algorithm = 'SHA256'")
    [void]$text.AppendLine("    SignerThumbprint = '$signer'")
    [void]$text.AppendLine("    Version = '$($product.version)'")
    foreach ($list in @(@{ Name = 'Files'; Binary = $false }, @{ Name = 'DistributionFiles'; Binary = $true })) {
        [void]$text.AppendLine("    $($list.Name) = @(")
        foreach ($entry in $entries | Where-Object { $_.Binary -eq $list.Binary }) {
            if ($entry.Path.Contains("'")) { throw "A packaged path contains a quote: $($entry.Path)" }
            [void]$text.AppendLine("        @{ Path = '$($entry.Path)'; Sha256 = '$($entry.Sha256)' }")
        }
        [void]$text.AppendLine('    )')
    }
    [void]$text.AppendLine('}')
    $target = Join-Path $Package 'PackageIntegrity.psd1'
    [IO.File]::WriteAllText($target, ($text.ToString() -replace "`r?`n", "`r`n"), [Text.UTF8Encoding]::new($false))
    $target
}

# The engine assembly is judged with the functions of the module that judge it at the customer: the image without its signature, the build record and the match of the
# record with the sources and the libraries. They are taken from the module by name; nothing else of the module runs.
if ($PSCmdlet.ParameterSetName -ne 'Seal') {
    $script:EngineLibraryFile = $signedLibrary
    $script:EngineRecordFile = $engineRecord
    $tokens = $null; $parseErrors = $null
    $moduleAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $source 'ExchangeLogReport.psm1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw "ExchangeLogReport.psm1 does not parse: $($parseErrors[0].Message)" }
    foreach ($name in 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Get-ExlImageWithoutSignature', 'ConvertFrom-ExlEngineRecord', 'Assert-ExlEngineRecordMatchesManifest') {
        $found = @($moduleAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name }, $false))
        if ($found.Count -ne 1) { throw "ExchangeLogReport.psm1 must define $name exactly once; it defines it $($found.Count) times." }
        . ([scriptblock]::Create($found[0].Extent.Text))
    }
}

function Get-EngineFiles([string]$Package) {
    $folder = Join-Path $Package 'engine'
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "The engine folder is missing from the built package: $folder" }
    $names = @(Get-ChildItem -LiteralPath $folder -Force | ForEach-Object Name | Sort-Object { $_ } -CaseSensitive)
    if (($names -join '|') -cne 'ExchangeLogReport.Engine.dll|ExchangeLogReport.Engine.json') {
        throw "engine\ must hold ExchangeLogReport.Engine.dll and ExchangeLogReport.Engine.json and nothing else; it holds: $($names -join ', ')"
    }
    $image = [IO.File]::ReadAllBytes((Join-Path $Package $signedLibrary))
    $recordBytes = [IO.File]::ReadAllBytes((Join-Path $Package $engineRecord))
    [pscustomobject]@{
        Path = Join-Path $Package $signedLibrary
        Image = $image
        Sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($image))
        Facts = ConvertFrom-ExlEngineRecord -Bytes $recordBytes
        Record = [Text.UTF8Encoding]::new($false, $true).GetString($recordBytes) | ConvertFrom-Json
        Stripped = Get-ExlImageWithoutSignature -Image $image
    }
}
function Get-PackageSourceHashes([string]$Package) {
    $listed = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $Package 'src') -File) { $listed["src\$($file.Name)"] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash }
    $library = Join-Path $Package 'lib\sqlite'
    foreach ($file in Get-ChildItem -LiteralPath $library -Recurse -File) { $listed['lib\sqlite\' + $file.FullName.Substring($library.Length + 1)] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash }
    , $listed
}
function Assert-EngineDescribedByRecord($Engine, [string]$Package, [switch]$Signed) {
    $facts = $Engine.Facts
    if ($facts.AssemblyName -cne (Get-ExlEngineRecipe).AssemblyName) { throw "The record of the engine assembly describes the assembly $($facts.AssemblyName)." }
    if ($facts.Version -cne [string]$product.version) { throw "The record of the engine assembly is the record of version $($facts.Version), this build is version $($product.version)." }
    if ($Signed -and -not $Engine.Stripped.Signed) { throw "The engine assembly is not signed: $($Engine.Path)" }
    if (-not $Signed -and $Engine.Stripped.Signed) { throw "The engine assembly is already signed; build the package again to sign it: $($Engine.Path)" }
    $image = $Engine.Stripped.Image
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($image)) -cne $facts.UnsignedSha256 -or $image.Length -ne $facts.Length) {
        throw "The engine assembly, without its signature, is not the assembly that its record describes (SHA-256 $($facts.UnsignedSha256)): it was not built by this build, or it changed since."
    }
    $reader = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new($image, $false))
    try {
        $metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($reader)
        $imageName = $metadata.GetString($metadata.GetAssemblyDefinition().Name)
        $imageMvid = $metadata.GetGuid($metadata.GetModuleDefinition().Mvid)
    }
    finally { $reader.Dispose() }
    if ($imageName -cne $facts.AssemblyName -or $imageMvid -ne $facts.ModuleVersionId) { throw 'The engine assembly is not the assembly that its record describes (name or module version id).' }
    try { Assert-ExlEngineRecordMatchesManifest -Facts $facts -Listed (Get-PackageSourceHashes $Package) }
    catch { throw "The engine assembly was not built from the sources and the libraries of this package: $($_.Exception.Message)" }
    $runtime = $Engine.Record.runtime
    if ([string]$runtime.powerShellVersion -cne [string]$product.powerShell.version -or [string]$runtime.powerShellArchiveSha256 -cne ([string]$product.powerShell.sha256).ToUpperInvariant()) {
        throw 'The record of the engine assembly does not name the PowerShell archive that product.json pins.'
    }
    # The compiler and the reference assemblies of the record are the ones of the PowerShell that this package carries, which is the pinned archive.
    $recorded = @(@($Engine.Record.compiler.files | ForEach-Object { [pscustomobject]@{ Relative = "powershell\$($_.name)"; Sha256 = [string]$_.sha256 } }) +
        @($facts.References | Where-Object { $_.Path.StartsWith('powershell/ref/', [StringComparison]::Ordinal) } | ForEach-Object { [pscustomobject]@{ Relative = $_.Path.Replace('/', '\'); Sha256 = $_.Sha256 } }))
    if ($recorded.Count -lt 3) { throw 'The record of the engine assembly names no compiler or no reference assembly of the PowerShell.' }
    foreach ($item in $recorded) {
        $file = Join-Path $Package $item.Relative
        if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -cne $item.Sha256) {
            throw "The engine assembly was built with another compiler or other reference assemblies than the PowerShell of this package: $($item.Relative)"
        }
    }
}
function Invoke-EngineSigning {
    param([Parameter(Mandatory)][string]$Package, [Parameter(Mandatory)][string]$ExpectedSha256, [Parameter(Mandatory)]$Certificate, [string]$TimestampServer)
    # Everything that can be checked without the key is checked first; the key is used by the last step only.
    $engine = Get-EngineFiles $Package
    if ($engine.Sha256 -cne $ExpectedSha256.ToUpperInvariant()) {
        throw "The engine assembly in front of the signature has the SHA-256 $($engine.Sha256), the build printed $($ExpectedSha256.ToUpperInvariant()): nothing was signed."
    }
    Assert-EngineDescribedByRecord $engine $Package
    if ([string]$Certificate.Thumbprint -cne $signer) { throw "The certificate $($Certificate.Thumbprint) is not the owner certificate ($signer): nothing was signed." }
    $arguments = @{ LiteralPath = $engine.Path; Certificate = $Certificate; HashAlgorithm = 'SHA256'; IncludeChain = 'All' }
    if ($TimestampServer) { $arguments['TimestampServer'] = $TimestampServer }
    [void](Set-AuthenticodeSignature @arguments)
    $after = Get-EngineFiles $Package
    if ($TimestampServer) { Assert-OwnerSigned $after.Path } else { Assert-OwnerSigned $after.Path -WithoutTimestamp }
    Assert-EngineDescribedByRecord $after $Package -Signed
    $after
}
function Invoke-EngineBuild {
    param([Parameter(Mandatory)][string]$PowerShellExe, [Parameter(Mandatory)][string]$PackageRoot, [Parameter(Mandatory)][string]$OutputFolder, [Parameter(Mandatory)][string]$Archive)
    $output = & $PowerShellExe -NoLogo -NoProfile -File (Join-Path $PSScriptRoot 'Build-Engine.ps1') -PackageRoot $PackageRoot -OutputFolder $OutputFolder -PowerShellArchive $Archive 2>&1
    if ($LASTEXITCODE -ne 0) { throw "The pinned PowerShell did not build the engine assembly: $(($output | Select-Object -Last 6 | ForEach-Object { "$_" }) -join ' ')" }
    $dll = Join-Path $OutputFolder 'ExchangeLogReport.Engine.dll'
    $record = Join-Path $OutputFolder 'ExchangeLogReport.Engine.json'
    $sha256 = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash
    if ($sha256 -cne ((Get-Content -LiteralPath $record -Raw | ConvertFrom-Json).unsignedSha256)) { throw 'The engine assembly that was built is not the one its record describes.' }
    [pscustomobject]@{ Dll = $dll; Record = $record; Sha256 = $sha256; RecordSha256 = (Get-FileHash -LiteralPath $record -Algorithm SHA256).Hash }
}
function Test-EngineAgainstCommittedManifest([string]$ManifestPath, [string]$Record, $Built) {
    # The committed manifest lists the engine record. When it also lists exactly the engine sources of this build, with the same hashes, the record of this build
    # must be the record it lists; when it describes other sources it says nothing about this build.
    if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) { return 'NotApplicable: no committed manifest' }
    $listed = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in @((Import-PowerShellDataFile -LiteralPath $ManifestPath).Files)) { $listed[[string]$entry.Path] = [string]$entry.Sha256 }
    if (-not $listed.ContainsKey($engineRecord)) { return 'NotApplicable: the committed manifest does not list the engine record' }
    $recipe = Get-ExlEngineRecipe
    $recorded = @((Get-Content -LiteralPath $Record -Raw | ConvertFrom-Json).sources)
    $names = @($listed.Keys | Where-Object { $key = $_; $_.StartsWith('src\', [StringComparison]::OrdinalIgnoreCase) -and $_.IndexOf('\', 4) -lt 0 -and @($recipe.SourcePatterns | Where-Object { $key.Substring(4) -like $_ }).Count })
    $same = $names.Count -eq $recorded.Count
    foreach ($source in $recorded) {
        if (-not $same) { break }
        $key = 'src\' + ([string]$source.path).Substring($recipe.TreePathPrefix.Length)
        if (-not $listed.ContainsKey($key) -or $listed[$key] -cne [string]$source.sha256) { $same = $false }
    }
    if (-not $same) { return 'NotApplicable: the committed manifest describes other sources' }
    if ($listed[$engineRecord] -cne $Built.RecordSha256) {
        throw "This build gives another engine record than the committed manifest lists for the same sources (SHA-256 $($Built.RecordSha256), the manifest lists $($listed[$engineRecord])): the engine assembly was not built as the release was prepared."
    }
    'Matches the committed manifest'
}

if ($PSCmdlet.ParameterSetName -eq 'SignEngine') {
    $SignEngine = [IO.Path]::GetFullPath($SignEngine).TrimEnd('\')
    $signedEngine = Invoke-EngineSigning -Package $SignEngine -ExpectedSha256 $EngineSha256 -Certificate $Certificate -TimestampServer $TimestampServer
    Write-Output "Engine assembly signed: $($signedEngine.Path)"
    Write-Output "  SHA-256 of the signed file: $($signedEngine.Sha256)"
    Write-Output "  SHA-256 before signing:     $($signedEngine.Facts.UnsignedSha256)"
    if (-not $TimestampServer) {
        Write-Output "The signature has no timestamp yet: add an RFC 3161 timestamp to it before -Manifest, which requires it."
    }
    Write-Output "Next: .\tools\Build-Standalone.ps1 -Manifest `"$SignEngine`""
    return
}

if ($PSCmdlet.ParameterSetName -eq 'Manifest') {
    $Manifest = [IO.Path]::GetFullPath($Manifest).TrimEnd('\')
    foreach ($relative in $signedScripts) { Assert-OwnerSigned (Join-Path $Manifest $relative) }
    $engine = Get-EngineFiles $Manifest
    Assert-OwnerSigned $engine.Path
    Assert-EngineDescribedByRecord $engine $Manifest -Signed
    Assert-PackageRuntimeConfiguration $Manifest
    $runtime = Get-AuthenticodeSignature -LiteralPath (Join-Path $Manifest 'powershell\pwsh.exe')
    if ($runtime.Status -ne 'Valid' -or $runtime.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
        throw "The pinned PowerShell executable signature is not valid Microsoft Authenticode: $($runtime.Status)"
    }
    if ((Get-FileHash -LiteralPath (Join-Path $Manifest 'sqlite-tools\sqlite3.exe') -Algorithm SHA256).Hash -ne $product.sqliteTools.executableSha256) {
        throw 'The packaged SQLite tool does not match its pinned SHA256.'
    }
    Assert-SqliteLibraries $Manifest
    $path = Write-Manifest $Manifest
    Write-Output "Unsigned manifest written: $path"
    Write-Output "Sign it, then copy the signed file to $(Join-Path $source 'PackageIntegrity.psd1') and run: .\tools\Build-Standalone.ps1 -Seal `"$Manifest`""
    return
}

if ($PSCmdlet.ParameterSetName -eq 'Seal') {
    $Seal = [IO.Path]::GetFullPath($Seal).TrimEnd('\')
    $signedManifest = Join-Path $source 'PackageIntegrity.psd1'
    if (-not (Test-Path -LiteralPath $signedManifest)) { throw "Copy the signed manifest to $signedManifest first." }
    if ((Get-FileHash -LiteralPath $signedManifest -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath (Join-Path $Seal 'PackageIntegrity.psd1') -Algorithm SHA256).Hash) {
        Copy-Item -LiteralPath $signedManifest -Destination (Join-Path $Seal 'PackageIntegrity.psd1') -Force
    }
    $result = & (Join-Path $Seal 'src\Test-PackageIntegrity.ps1') -Root $Seal -Distribution
    if ($result.Status -cne 'Valid') { throw 'The built package is not Valid.' }
    Assert-SqliteLibraries $Seal
    $sourceResult = & (Join-Path $source 'src\Test-PackageIntegrity.ps1') -Root $source
    if ($sourceResult.Status -notlike 'Valid*') { throw 'The repository package folder is not Valid.' }
    foreach ($relative in Get-RelativeFile $Seal) {
        $sourceFile = Join-Path $source $relative
        if ($relative.Split('\')[0] -cin $binaryFolders -or -not (Test-Path -LiteralPath $sourceFile)) { continue }
        if ($relative -ceq 'config\ExchangeLogReport.config.psd1') { continue }
        if ((Get-FileHash -LiteralPath $sourceFile -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath (Join-Path $Seal $relative) -Algorithm SHA256).Hash) {
            throw "The packaged file differs from the repository file: $relative"
        }
    }
    $zip = "$Seal.zip"
    if (Test-Path -LiteralPath $zip) { throw "The ZIP already exists: $zip" }
    Compress-Archive -LiteralPath $Seal -DestinationPath $zip -CompressionLevel Optimal
    $sbom = Write-Sbom $Seal $zip
    [pscustomobject]@{
        Package = $Seal; Zip = $zip; ZipBytes = (Get-Item -LiteralPath $zip).Length
        ZipSha256 = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        Sbom = $sbom; SbomSha256 = (Get-FileHash -LiteralPath $sbom -Algorithm SHA256).Hash
        Files = $result.Files + $result.DistributionFiles; Signed = $true; Published = $false
    } | ConvertTo-Json
    return
}

# ---- Build ---------------------------------------------------------------------------------------------------------
if (Test-Path -LiteralPath (Join-Path $source 'engine')) {
    throw "package\engine exists in the source tree: a built engine assembly never joins the source tree, and the builder writes it into the built folder only. Remove $(Join-Path $source 'engine')."
}
$sourceFiles = @(Get-ChildItem -LiteralPath $source -Recurse -File -Force | Where-Object {
    $relative = $_.FullName.Substring($source.Length + 1)
    $top = $relative.Split('\')[0]
    -not ($top -cin @('bin', 'data', 'logs', 'reports', 'host', 'powershell', 'sqlite-tools')) -and
    -not ($relative -clike 'docs\*.md') -and -not ($relative -clike 'docs\images\*') -and
    -not ($relative -clike 'config\discovery\*') -and
    -not ($relative -clike 'config\backup\*') -and -not ($relative -clike 'config\.ExchangeLogReport.config.psd1.*.tmp') -and
    $relative -cne 'PackageIntegrity.psd1' -and $_.Name -notlike '*.paths.psd1' -and $_.Extension -ne '.credential'
})
$inputFiles = @(
    $sourceFiles
    Get-Item -LiteralPath (Join-Path $root 'product.json'), (Join-Path $root 'LICENSE'), (Join-Path $root 'SECURITY.md'), (Join-Path $root 'CHANGELOG.md')
)
$inputs = @($inputFiles | Sort-Object FullName -Unique | ForEach-Object {
    [pscustomobject]@{ path = $_.FullName.Substring($root.Length + 1); sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
})
$OutputRoot = [IO.Path]::GetFullPath($OutputRoot)
$name = "$($product.name)-$($product.version)-win-x64"
$destination = Join-Path $OutputRoot $name
$zip = if ($Unsigned) { "$destination-unsigned-ci.zip" } else { "$destination.zip" }
$projectPrefix = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
$destinationPrefix = [IO.Path]::GetFullPath($destination).TrimEnd('\') + '\'
$artifactsPrefix = (Join-Path $root 'artifacts').TrimEnd('\') + '\'
if ($destinationPrefix.StartsWith($projectPrefix, [StringComparison]::OrdinalIgnoreCase) -and
    -not $destinationPrefix.StartsWith($artifactsPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Inside the source tree, packages must stay under the ignored artifacts folder.'
}
if ((Test-Path -LiteralPath $destination) -or (Test-Path -LiteralPath $zip)) {
    throw "Build destination already exists. Choose a new OutputRoot; existing deliveries are never overwritten: $destination"
}
if (-not $Unsigned) { foreach ($relative in $signedScripts) { Assert-OwnerSigned (Join-Path $source $relative) } }
Assert-SqliteLibraries $source
$cache = Join-Path $root '.cache'
[void][IO.Directory]::CreateDirectory($cache)
$sqliteTool = Join-Path $root 'lib\sqlite-tools\sqlite3.exe'
if (-not (Test-Path -LiteralPath $sqliteTool)) {
    $sqliteArchive = Join-Path $cache "sqlite-tools-$($product.sqliteTools.version)-win-x64.zip"
    if (-not (Test-Path -LiteralPath $sqliteArchive)) {
        Invoke-WebRequest -Uri $product.sqliteTools.url -OutFile $sqliteArchive
    }
    if ((Get-FileHash -LiteralPath $sqliteArchive -Algorithm SHA256).Hash -ne $product.sqliteTools.archiveSha256) {
        throw 'The official SQLite tools archive does not match its pinned SHA256.'
    }
    $sqliteStaging = Join-Path $cache ("sqlite-restore-" + [guid]::NewGuid().ToString('N'))
    try {
        Expand-Archive -LiteralPath $sqliteArchive -DestinationPath $sqliteStaging
        $executables = @(Get-ChildItem -LiteralPath $sqliteStaging -Filter 'sqlite3.exe' -File -Recurse)
        if ($executables.Count -ne 1) { throw 'Expected exactly one sqlite3.exe in the reviewed archive.' }
        [void][IO.Directory]::CreateDirectory((Split-Path $sqliteTool -Parent))
        Copy-Item -LiteralPath $executables[0].FullName -Destination $sqliteTool
    } finally { if (Test-Path -LiteralPath $sqliteStaging) { Remove-Item -LiteralPath $sqliteStaging -Recurse -Force } }
}
if ((Get-FileHash -LiteralPath $sqliteTool -Algorithm SHA256).Hash -ne $product.sqliteTools.executableSha256) {
    throw 'The SQLite diagnostic executable does not match its pinned SHA256.'
}
if (-not $PowerShellArchive) {
    $PowerShellArchive = Join-Path $cache "PowerShell-$($product.powerShell.version)-win-x64.zip"
    if (-not (Test-Path -LiteralPath $PowerShellArchive)) {
        Invoke-WebRequest -Uri $product.powerShell.url -OutFile $PowerShellArchive
    }
}
if ((Get-FileHash -LiteralPath $PowerShellArchive -Algorithm SHA256).Hash -ne $product.powerShell.sha256) {
    throw 'The portable PowerShell archive does not match its pinned SHA256.'
}
# The engine build tool and the tests that run it read the pinned archive from .cache: the archive that was just checked is kept there when it came from elsewhere.
$keptArchive = Join-Path $cache "PowerShell-$($product.powerShell.version)-win-x64.zip"
if (-not (Test-Path -LiteralPath $keptArchive)) { Copy-Item -LiteralPath $PowerShellArchive -Destination $keptArchive }
[void][IO.Directory]::CreateDirectory($destination)
foreach ($file in @('SECURITY.md', 'CHANGELOG.md', 'LICENSE', 'product.json')) {
    Copy-Item -LiteralPath (Join-Path $root $file) -Destination (Join-Path $destination $file)
}
$sqliteDestination = Join-Path $destination 'sqlite-tools'
[void][IO.Directory]::CreateDirectory($sqliteDestination)
Copy-Item -LiteralPath $sqliteTool -Destination (Join-Path $sqliteDestination 'sqlite3.exe')
Copy-Item -LiteralPath (Join-Path $root 'lib\sqlite-tools\NOTICE.txt') -Destination (Join-Path $sqliteDestination 'NOTICE.txt')
foreach ($sourceFile in $sourceFiles) {
    $relative = $sourceFile.FullName.Substring($source.Length + 1)
    $target = Join-Path $destination $relative
    [void][IO.Directory]::CreateDirectory((Split-Path $target -Parent))
    Copy-Item -LiteralPath $sourceFile.FullName -Destination $target
}
Assert-SqliteLibraries $destination
$config = Import-PowerShellDataFile -LiteralPath (Join-Path $destination 'config\ExchangeLogReport.config.psd1')
if (($config.Servers.Name -join ',') -ne 'EXCH01,EXCH02' -or $config.Mail.Enabled -or $config.Mail.SmtpServer -or
    $config.Mail.From -or @($config.Mail.To).Count -or @($config.Mail.Cc).Count -or $config.Mail.CertificateThumbprint) {
    throw 'The package configuration is not the reviewed empty/example configuration.'
}
Expand-Archive -LiteralPath $PowerShellArchive -DestinationPath (Join-Path $destination 'powershell')
Get-ChildItem -LiteralPath (Join-Path $destination 'powershell') -Filter '*.pdb' -Recurse -File | Remove-Item
if ($product.powerShell.PSObject.Properties['runtimeConfiguration']) {
    Set-PackageRuntimeConfiguration -Archive $PowerShellArchive -Folder (Join-Path $destination 'powershell') -Declaration $product.powerShell.runtimeConfiguration
    Assert-PackageRuntimeConfiguration $destination
}
$powerShellExe = Join-Path $destination 'powershell\pwsh.exe'
$signature = Get-AuthenticodeSignature -LiteralPath $powerShellExe
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
    throw "The pinned PowerShell executable signature is not valid Microsoft Authenticode: $($signature.Status)"
}
& $powerShellExe -NoLogo -NoProfile -Command 'if ([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne "X64") { exit 1 }; $PSVersionTable.PSVersion.ToString()'
if ($LASTEXITCODE -ne 0) { throw 'The bundled PowerShell executable did not start correctly.' }
$prohibited = @(Get-ChildItem -LiteralPath $destination -Recurse -File | Where-Object {
    $_.Name -match '\.(sqlite(?:-.*)?|db|log|credential|pdb)$' -or $_.Name -like '*.paths.psd1' -or $_.Name -like '*.seal.key' -or $_.Name -like '*.seal.pub' -or $_.Name -like 'ExchangeLogReport.directory.*.json*'
})
if ($prohibited.Count) { throw "Runtime/private files found in package: $($prohibited.Name -join ', ')" }
# The engine assembly is built by the PowerShell that was just extracted and checked, from the sources of the built folder, into a folder outside the package.
$engineStaging = @("$destination.engine-1", "$destination.engine-2")
$engineResult = $null
try {
    $first = Invoke-EngineBuild -PowerShellExe $powerShellExe -PackageRoot $destination -OutputFolder $engineStaging[0] -Archive $PowerShellArchive
    if ($Unsigned) {
        # A second build, from the repository folder, must give the same bytes: the assembly does not depend on the folder it is built in.
        $second = Invoke-EngineBuild -PowerShellExe $powerShellExe -PackageRoot $source -OutputFolder $engineStaging[1] -Archive $PowerShellArchive
        if ($first.Sha256 -cne $second.Sha256 -or $first.RecordSha256 -cne $second.RecordSha256) {
            throw "Two builds of the engine assembly from two folders gave different bytes (SHA-256 $($first.Sha256) and $($second.Sha256)): the build is not reproducible."
        }
        $engineResult = [pscustomobject]@{
            Sha256 = $first.Sha256; RecordSha256 = $first.RecordSha256; InPackage = $false; Reproducible = $true
            CommittedManifest = Test-EngineAgainstCommittedManifest (Join-Path $source 'PackageIntegrity.psd1') $first.Record $first
        }
    } else {
        $engineFolder = Join-Path $destination 'engine'
        [void][IO.Directory]::CreateDirectory($engineFolder)
        Move-Item -LiteralPath $first.Dll -Destination (Join-Path $destination $signedLibrary)
        Move-Item -LiteralPath $first.Record -Destination (Join-Path $destination $engineRecord)
        $engineResult = [pscustomobject]@{ Sha256 = $first.Sha256; RecordSha256 = $first.RecordSha256; InPackage = $true; Reproducible = $null; CommittedManifest = $null }
    }
}
finally { foreach ($folder in $engineStaging) { if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force } } }
foreach ($required in @('src\Engine.Anonymise.cs', 'src\Engine.Chronology.cs', 'src\Engine.CollectAuth.cs', 'src\Engine.CollectCounters.cs', 'src\Engine.CollectEws.cs', 'src\Engine.CollectPerfLog.cs', 'src\Engine.CollectSizes.cs', 'src\Engine.CollectSmtpStats.cs', 'src\Engine.CollectTransport.cs', 'src\Engine.CounterCatalogue.cs', 'src\Engine.CounterSet.cs', 'src\Engine.Device.cs',
        'src\Engine.Directory.cs', 'src\Engine.Identity.cs', 'src\Engine.Integrity.cs', 'src\Engine.MailStatHour.cs', 'src\Engine.Prepared.cs', 'src\Engine.Protection.cs', 'src\Engine.QueueMetrics.cs', 'src\Engine.ReportDevices.cs', 'src\Engine.ReportHealth.cs',
        'src\Engine.ReportMailStatistics.cs', 'src\Engine.ReportOnboarding.cs', 'src\Engine.ReportQueues.cs', 'src\Engine.ResultModel.cs', 'src\Engine.Schema14.cs', 'src\Engine.Schema15.cs',
        'src\Engine.ServeBrowser.cs', 'src\Engine.ServeDevices.cs', 'src\Engine.ServeQueues.cs', 'src\Engine.ServeStatistics.cs', 'src\Engine.ViewClientAccess.cs', 'src\Engine.ViewDecommission.cs', 'src\Engine.ViewHealth.cs', 'src\Engine.ViewMailFlow.cs',
        'src\Engine.ViewSummary.cs', 'src\Engine.ViewUsage.cs', 'src\Engine.Vocabulary.cs', 'src\Engine.ZoneMapper.cs',
        'src\Storage.Integrity.cs', 'src\Storage.Schema14Verification.cs', 'src\Storage.Schema15Verification.cs')) {
    if (-not (Test-Path -LiteralPath (Join-Path $destination $required))) { throw "Required package file missing: $required" }
}
foreach ($required in @('templates\Report.module.devices.js', 'templates\Report.module.onboarding.js', 'templates\Report.module.mailstats.js', 'templates\Report.module.chronology.js', 'templates\Report.module.messages.js',
        'templates\Report.module.queues.js', 'templates\Report.module.views.js', 'templates\Report.module.mailflow.js', 'templates\Report.module.clientaccess.js',
        'templates\Report.module.usage.js', 'templates\Report.module.decommission.js', 'templates\Report.module.health.js', 'templates\Report.help.json', 'templates\Report.reasons.json')) {
    if (-not (Test-Path -LiteralPath (Join-Path $destination $required))) { throw "Required package file missing: $required" }
}
foreach ($required in @('Start-Setup.cmd', 'Start-Setup.ps1', 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1', 'templates\Setup.Gui.xaml')) {
    if (-not (Test-Path -LiteralPath (Join-Path $destination $required))) { throw "Required package file missing: $required" }
}
foreach ($required in @('templates\Report.template.html', 'templates\Report.template.js', 'powershell\pwsh.exe', 'Run-Collector.cmd', 'Start-Portal.cmd',
        'Database-Storage.cmd', 'Database-Storage.ps1', 'sqlite-tools\sqlite3.exe', 'src\Test-PackageIntegrity.ps1', 'Invoke-ExchangeLogReport.ps1')) {
    if (-not (Test-Path -LiteralPath (Join-Path $destination $required))) { throw "Required package file missing: $required" }
}
if (-not $Unsigned) {
    foreach ($required in @($signedLibrary, $engineRecord)) {
        if (-not (Test-Path -LiteralPath (Join-Path $destination $required))) { throw "Required package file missing: $required" }
    }
}
foreach ($inputFile in $inputs) {
    if ((Get-FileHash -LiteralPath (Join-Path $root $inputFile.path) -Algorithm SHA256).Hash -ne $inputFile.sha256) {
        throw "Source changed during packaging; do not distribute this incomplete output: $($inputFile.path)"
    }
}
if ($Unsigned) {
    $committed = Join-Path $source 'PackageIntegrity.psd1'
    if (Test-Path -LiteralPath $committed) {
        Copy-Item -LiteralPath $committed -Destination (Join-Path $destination 'PackageIntegrity.psd1')
        & (Join-Path $destination 'src\Test-PackageIntegrity.ps1') -Root $destination -DevelopmentMode | Out-Null
    } else {
        Write-Warning 'package\PackageIntegrity.psd1 is not committed: this unsigned build carries no manifest.'
    }
    Compress-Archive -LiteralPath $destination -DestinationPath $zip -CompressionLevel Optimal
    $sbom = Write-Sbom $destination $zip -UnsignedBuild
    [pscustomobject]@{
        Package = $destination; Zip = $zip; ZipBytes = (Get-Item -LiteralPath $zip).Length; Sbom = $sbom
        Files = @(Get-ChildItem -LiteralPath $destination -Recurse -File).Count; Signed = $false; Published = $false; Engine = $engineResult
    } | ConvertTo-Json
    return
}
Write-Output "Package built (no manifest yet): $destination"
Write-Output "Engine assembly, not signed yet: $(Join-Path $destination $signedLibrary)"
Write-Output "  SHA-256 before signing: $($engineResult.Sha256)"
Write-Output "Next: sign the engine assembly with the owner certificate, then write the manifest:"
Write-Output "  .\tools\Build-Standalone.ps1 -SignEngine `"$destination`" -EngineSha256 $($engineResult.Sha256) -Certificate <owner certificate>"
Write-Output "  .\tools\Build-Standalone.ps1 -Manifest `"$destination`""