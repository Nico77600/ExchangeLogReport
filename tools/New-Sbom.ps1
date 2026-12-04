#Requires -Version 7.4
<#
.SYNOPSIS
    Writes the SPDX 2.3 and CycloneDX 1.6 (JSON) software bills of materials of a built package, next to its ZIP.

.DESCRIPTION
    Reads product.json and PackageIntegrity.psd1 of the built package folder and lists what the ZIP ships: the package itself,
    the bundled PowerShell with its .NET runtime, the SQLite command-line tools, the SQLite library with Microsoft.Data.Sqlite and
    the SQLitePCLRaw packages, and the engine assembly (engine\ExchangeLogReport.Engine.dll), a first-party component. Every checksum is the SHA-256 of the shipped bytes, taken from the folder.
    The engine assembly carries the SHA-256 of the signed file as its checksum and, in its comment, the SHA-256 of the image before it was signed, as its build record
    (engine\ExchangeLogReport.Engine.json) states it. A release build requires the assembly and its record; a continuous-integration build lists them when the folder holds them.
    Release build: each shipped file used here must equal its entry in the signed manifest and its pin in product.json, or the
    script stops. -Unsigned (continuous integration): the committed manifest is not authoritative and is not compared.
    The SPDX output is <zip name>.spdx.json by default; its path is returned. The CycloneDX 1.6 document is written next to it as
    <zip name>.cdx.json (-CycloneDxPath changes it). Both are built from the same component list, so they always name the same components
    with the same versions and checksums. An existing file is never overwritten, and nothing is written when either file exists.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.1.0
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PackageRoot,
    [Parameter(Mandatory)][string]$ZipPath,
    [string]$OutputPath,
    [string]$CycloneDxPath,
    [switch]$Unsigned,
    [datetime]$Created = (Get-Date).ToUniversalTime()
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$PackageRoot = [IO.Path]::GetFullPath($PackageRoot).TrimEnd('\')
$ZipPath = [IO.Path]::GetFullPath($ZipPath)
if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) { throw "The ZIP does not exist: $ZipPath" }
if (-not $OutputPath) { $OutputPath = "$ZipPath.spdx.json" }
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
if (-not $CycloneDxPath) {
    $CycloneDxPath = if ($OutputPath.EndsWith('.spdx.json', [StringComparison]::OrdinalIgnoreCase)) { $OutputPath.Substring(0, $OutputPath.Length - '.spdx.json'.Length) + '.cdx.json' } else { "$ZipPath.cdx.json" }
}
$CycloneDxPath = [IO.Path]::GetFullPath($CycloneDxPath)
if ($CycloneDxPath -ieq $OutputPath) { throw 'The SPDX and CycloneDX documents need different paths.' }
foreach ($existing in $OutputPath, $CycloneDxPath) {
    if (Test-Path -LiteralPath $existing) { throw "The SBOM already exists; existing files are never overwritten: $existing" }
}

$product = Get-Content -LiteralPath (Join-Path $PackageRoot 'product.json') -Raw | ConvertFrom-Json
$manifestPath = Join-Path $PackageRoot 'PackageIntegrity.psd1'
$manifest = $null
if (-not $Unsigned) {
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'The signed manifest PackageIntegrity.psd1 is missing from the package folder.' }
    $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath
    if ([string]$manifest.Version -cne [string]$product.version) { throw 'The manifest version differs from product.json.' }
}
$manifestHashes = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
if ($manifest) {
    foreach ($entry in @($manifest.Files) + @($manifest.DistributionFiles)) { $manifestHashes[[string]$entry.Path] = ([string]$entry.Sha256).ToLowerInvariant() }
}

function Get-ShippedSha256([string]$Relative, [string]$Pinned) {
    $path = Join-Path $PackageRoot $Relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Shipped file missing from the package folder: $Relative" }
    $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($Pinned -and $hash -cne $Pinned.ToLowerInvariant()) { throw "Shipped file does not match its pin: $Relative" }
    if ($manifest) {
        if (-not $manifestHashes.ContainsKey($Relative)) { throw "Shipped file is not in the signed manifest: $Relative" }
        if ($manifestHashes[$Relative] -cne $hash) { throw "Shipped file does not match the signed manifest: $Relative" }
    }
    $hash
}
function ConvertTo-SpdxId([string]$Text) { 'SPDXRef-' + ($Text -replace '[^A-Za-z0-9.\-]', '-') }
function New-SpdxPackage {
    param(
        [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Name, [string]$Version, [string]$Supplier = 'NOASSERTION',
        [string]$DownloadLocation = 'NOASSERTION', [string]$Sha256, [string]$License = 'NOASSERTION', [string]$Purl, [string]$Cpe,
        [string]$Purpose = 'LIBRARY', [string]$Comment
    )
    $package = [ordered]@{ SPDXID = $Id; name = $Name }
    if ($Version) { $package['versionInfo'] = $Version }
    $package['supplier'] = $Supplier
    $package['downloadLocation'] = $DownloadLocation
    $package['filesAnalyzed'] = $false
    if ($Sha256) { $package['checksums'] = @([ordered]@{ algorithm = 'SHA256'; checksumValue = $Sha256 }) }
    $package['licenseConcluded'] = $License
    $package['licenseDeclared'] = $License
    $package['copyrightText'] = 'NOASSERTION'
    $package['primaryPackagePurpose'] = $Purpose
    $references = [Collections.Generic.List[object]]::new()
    if ($Purl) { $references.Add([ordered]@{ referenceCategory = 'PACKAGE-MANAGER'; referenceType = 'purl'; referenceLocator = $Purl }) }
    if ($Cpe) { $references.Add([ordered]@{ referenceCategory = 'SECURITY'; referenceType = 'cpe23Type'; referenceLocator = $Cpe }) }
    if ($references.Count) { $package['externalRefs'] = $references.ToArray() }
    if ($Comment) { $package['comment'] = $Comment }
    $package
}

# The CycloneDX component of an SPDX package: the same name, version, supplier, checksum, license, identifiers and download location.
function ConvertTo-CycloneDxComponent($Package, [string]$ZipSha512, [string]$Repository) {
    $component = [ordered]@{
        type = $(if ([string]$Package['primaryPackagePurpose'] -ceq 'APPLICATION') { 'application' } else { 'library' })
        'bom-ref' = [string]$Package['SPDXID']
    }
    if ([string]$Package['supplier'] -cne 'NOASSERTION') { $component['supplier'] = [ordered]@{ name = ([string]$Package['supplier'] -replace '^(Organization|Person): ', '') } }
    $component['name'] = [string]$Package['name']
    if ($Package.Contains('versionInfo')) { $component['version'] = [string]$Package['versionInfo'] }
    if ($Package.Contains('comment')) { $component['description'] = [string]$Package['comment'] }
    $hashes = [Collections.Generic.List[object]]::new()
    if ($Package.Contains('checksums')) {
        foreach ($checksum in $Package['checksums']) { $hashes.Add([ordered]@{ alg = 'SHA-256'; content = [string]$checksum['checksumValue'] }) }
    }
    if ($ZipSha512) { $hashes.Add([ordered]@{ alg = 'SHA-512'; content = $ZipSha512 }) }
    if ($hashes.Count) { $component['hashes'] = $hashes.ToArray() }
    $license = [string]$Package['licenseDeclared']
    if ($license -ceq 'LicenseRef-PublicDomain') { $component['licenses'] = @([ordered]@{ license = [ordered]@{ name = 'Public domain' } }) }
    elseif ($license -cne 'NOASSERTION') { $component['licenses'] = @([ordered]@{ license = [ordered]@{ id = $license } }) }
    if ($Package.Contains('externalRefs')) {
        foreach ($reference in $Package['externalRefs']) {
            if ($reference['referenceType'] -ceq 'purl') { $component['purl'] = [string]$reference['referenceLocator'] }
            elseif ($reference['referenceType'] -ceq 'cpe23Type') { $component['cpe'] = [string]$reference['referenceLocator'] }
        }
    }
    $links = [Collections.Generic.List[object]]::new()
    if ([string]$Package['downloadLocation'] -cne 'NOASSERTION') { $links.Add([ordered]@{ type = 'distribution'; url = [string]$Package['downloadLocation'] }) }
    if ($Repository) { $links.Add([ordered]@{ type = 'vcs'; url = $Repository }) }
    if ($links.Count) { $component['externalReferences'] = $links.ToArray() }
    $component
}

$zipName = [IO.Path]::GetFileName($ZipPath)
$zipSha256 = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
$version = [string]$product.version
$packages = [Collections.Generic.List[object]]::new()
$relationships = [Collections.Generic.List[object]]::new()
$rootId = 'SPDXRef-Package-' + $product.name
$download = if ($Unsigned) { 'NOASSERTION' } else { "https://github.com/Nico77600/ExchangeLogReport/releases/download/v$version/$zipName" }
$packages.Add((New-SpdxPackage -Id $rootId -Name ([string]$product.name) -Version $version -Supplier 'Person: Nico77600' -DownloadLocation $download `
    -Sha256 $zipSha256 -License 'MIT' -Purpose 'APPLICATION' -Purl "pkg:github/Nico77600/ExchangeLogReport@v$version" `
    -Comment $(if ($Unsigned) { 'Unsigned continuous-integration build; never a release.' } else { "Release ZIP $zipName; the file inventory and hashes are in the signed manifest PackageIntegrity.psd1 inside the ZIP." })))
$relationships.Add([ordered]@{ spdxElementId = 'SPDXRef-DOCUMENT'; relationshipType = 'DESCRIBES'; relatedSpdxElement = $rootId })

$pwshExe = Get-ShippedSha256 'powershell\pwsh.exe' $null
$engineLibrary = 'engine\ExchangeLogReport.Engine.dll'
$engineRecordFile = 'engine\ExchangeLogReport.Engine.json'
$engineRecord = $null
if (-not $Unsigned -or (Test-Path -LiteralPath (Join-Path $PackageRoot $engineLibrary) -PathType Leaf)) {
    [void](Get-ShippedSha256 $engineRecordFile $null)
    $engineRecord = Get-Content -LiteralPath (Join-Path $PackageRoot $engineRecordFile) -Raw | ConvertFrom-Json
    if ([string]$engineRecord.version -cne $version -or [string]$engineRecord.unsignedSha256 -cnotmatch '^[0-9A-F]{64}$') { throw "The build record of the engine assembly is not the record of version $version." }
}
$powerShellId = 'SPDXRef-Package-PowerShell'
$packages.Add((New-SpdxPackage -Id $powerShellId -Name 'PowerShell' -Version ([string]$product.powerShell.version) -Supplier 'Organization: Microsoft Corporation' `
    -DownloadLocation ([string]$product.powerShell.url) -Sha256 ([string]$product.powerShell.sha256).ToLowerInvariant() -License 'MIT' -Purpose 'APPLICATION' `
    -Purl "pkg:github/PowerShell/PowerShell@v$($product.powerShell.version)" `
    -Cpe "cpe:2.3:a:microsoft:powershell:$($product.powerShell.version):*:*:*:*:*:*:*" `
    -Comment ("Portable win-x64 archive extracted to powershell\; the checksum is the archive. pwsh.exe SHA-256 $pwshExe." +
        $(if ($product.powerShell.PSObject.Properties['runtimeConfiguration']) { " One file is edited at build: powershell\$($product.powerShell.runtimeConfiguration.file) receives the $(@($product.powerShell.runtimeConfiguration.properties).Count) runtime properties that product.json declares (powerShell.runtimeConfiguration)." }) +
        $(if ($engineRecord) { " Its C# compiler, Microsoft.CodeAnalysis.CSharp $($engineRecord.compiler.version), builds the engine assembly; it is a build tool and is not part of it." }))))
$relationships.Add([ordered]@{ spdxElementId = $rootId; relationshipType = 'CONTAINS'; relatedSpdxElement = $powerShellId })

$coreLib = 'powershell\System.Private.CoreLib.dll'
$coreLibSha256 = Get-ShippedSha256 $coreLib $null
$runtimeVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $PackageRoot $coreLib)).ProductVersion
if ($runtimeVersion -cmatch '^(?<version>\d+\.\d+\.\d+)') { $runtimeVersion = $Matches['version'] }
else { throw "The .NET runtime version cannot be read from $coreLib." }
if ($product.powerShell.PSObject.Properties['dotNetRuntimeVersion'] -and [string]$product.powerShell.dotNetRuntimeVersion -cne $runtimeVersion) {
    throw "The .NET runtime of the package ($runtimeVersion) differs from powerShell.dotNetRuntimeVersion of product.json ($($product.powerShell.dotNetRuntimeVersion))."
}
$runtimeId = 'SPDXRef-Package-DotNetRuntime'
$packages.Add((New-SpdxPackage -Id $runtimeId -Name '.NET Runtime' -Version $runtimeVersion -Supplier 'Organization: Microsoft Corporation' -Sha256 $coreLibSha256 `
    -License 'MIT' -Purl "pkg:nuget/Microsoft.NETCore.App.Runtime.win-x64@$runtimeVersion" -Cpe "cpe:2.3:a:microsoft:.net:${runtimeVersion}:*:*:*:*:*:*:*" `
    -Comment "Self-contained runtime inside the PowerShell archive; the version is the product version of $coreLib and the checksum is that file."))
$relationships.Add([ordered]@{ spdxElementId = $powerShellId; relationshipType = 'CONTAINS'; relatedSpdxElement = $runtimeId })

$toolsExe = Get-ShippedSha256 'sqlite-tools\sqlite3.exe' ([string]$product.sqliteTools.executableSha256)
$toolsId = 'SPDXRef-Package-SQLiteTools'
$packages.Add((New-SpdxPackage -Id $toolsId -Name 'SQLite command-line tools' -Version ([string]$product.sqliteTools.version) -Supplier 'Organization: SQLite Development Team' `
    -DownloadLocation ([string]$product.sqliteTools.url) -Sha256 ([string]$product.sqliteTools.archiveSha256).ToLowerInvariant() -License 'LicenseRef-PublicDomain' `
    -Purpose 'APPLICATION' -Purl "pkg:generic/sqlite@$($product.sqliteTools.version)" -Cpe "cpe:2.3:a:sqlite:sqlite:$($product.sqliteTools.version):*:*:*:*:*:*:*" `
    -Comment "Official archive; the checksum is the archive. Shipped file sqlite-tools\sqlite3.exe SHA-256 $toolsExe."))
$relationships.Add([ordered]@{ spdxElementId = $rootId; relationshipType = 'CONTAINS'; relatedSpdxElement = $toolsId })

$directory = ([string]$product.sqliteLibraries.directory).Replace('/', '\')
foreach ($library in $product.sqliteLibraries.packages) {
    $files = foreach ($file in $library.files) {
        $relative = Join-Path $directory ([string]$file.path).Replace('/', '\')
        '{0} SHA-256 {1}' -f $relative, (Get-ShippedSha256 $relative ([string]$file.sha256))
    }
    $libraryId = ConvertTo-SpdxId ('Package-' + $library.id)
    $packages.Add((New-SpdxPackage -Id $libraryId -Name ([string]$library.id) -Version ([string]$library.version) -Supplier "Organization: $($library.supplier)" `
        -DownloadLocation ([string]$library.url) -Sha256 ([string]$library.packageSha256) -License ([string]$library.license) `
        -Purl "pkg:nuget/$($library.id)@$($library.version)" -Comment ('Official NuGet package; the checksum is the package. Shipped files: ' + ($files -join '; '))))
    $relationships.Add([ordered]@{ spdxElementId = $rootId; relationshipType = 'CONTAINS'; relatedSpdxElement = $libraryId })
    if ($library.PSObject.Properties['sqliteVersion']) {
        $engineId = 'SPDXRef-Package-SQLiteLibrary'
        $packages.Add((New-SpdxPackage -Id $engineId -Name 'SQLite (native library)' -Version ([string]$library.sqliteVersion) -Supplier 'Organization: SQLite Development Team' `
            -License 'LicenseRef-PublicDomain' -Purl "pkg:generic/sqlite@$($library.sqliteVersion)" -Cpe "cpe:2.3:a:sqlite:sqlite:$($library.sqliteVersion):*:*:*:*:*:*:*" `
            -Comment "Compiled into e_sqlite3.dll of $($library.id) $($library.version)."))
        $relationships.Add([ordered]@{ spdxElementId = $libraryId; relationshipType = 'CONTAINS'; relatedSpdxElement = $engineId })
    }
}

if ($engineRecord) {
    $engineSha256 = Get-ShippedSha256 $engineLibrary $null
    $engineId = 'SPDXRef-Package-ExchangeLogReport.Engine'
    $packages.Add((New-SpdxPackage -Id $engineId -Name ([string]$engineRecord.assemblyName) -Version $version -Supplier 'Person: Nico77600' -Sha256 $engineSha256 -License 'MIT' `
        -Purl "pkg:github/Nico77600/ExchangeLogReport@v$version#engine/ExchangeLogReport.Engine.dll" `
        -Comment ("First-party assembly built from the C# sources of the package by the pinned PowerShell and signed by the publisher; the checksum is the signed file engine\ExchangeLogReport.Engine.dll. " +
            "SHA-256 of the image before it was signed: $(([string]$engineRecord.unsignedSha256).ToLowerInvariant()), as the build record engine\ExchangeLogReport.Engine.json states.")))
    $relationships.Add([ordered]@{ spdxElementId = $rootId; relationshipType = 'CONTAINS'; relatedSpdxElement = $engineId })
    foreach ($dependency in 'SPDXRef-Package-Microsoft.Data.Sqlite.Core', 'SPDXRef-Package-SQLitePCLRaw.core', $runtimeId) {
        $relationships.Add([ordered]@{ spdxElementId = $engineId; relationshipType = 'DEPENDS_ON'; relatedSpdxElement = $dependency })
    }
}

$document = [ordered]@{
    spdxVersion = 'SPDX-2.3'
    dataLicense = 'CC0-1.0'
    SPDXID = 'SPDXRef-DOCUMENT'
    name = [IO.Path]::GetFileNameWithoutExtension($zipName)
    documentNamespace = 'https://github.com/Nico77600/ExchangeLogReport/spdx/{0}-{1}' -f [IO.Path]::GetFileNameWithoutExtension($zipName), $zipSha256.Substring(0, 32)
    creationInfo = [ordered]@{
        created = $Created.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
        creators = @("Tool: ExchangeLogReport-New-Sbom-$version")
        comment = $(if ($Unsigned) { 'Generated from product.json of the built package folder.' } else { 'Generated from product.json and the signed manifest PackageIntegrity.psd1 of the built package folder.' })
    }
    packages = $packages.ToArray()
    hasExtractedLicensingInfos = @([ordered]@{
        licenseId = 'LicenseRef-PublicDomain'
        name = 'Public domain'
        extractedText = 'SQLite is in the public domain. See https://sqlite.org/copyright.html'
    })
    relationships = $relationships.ToArray()
}

$zipSha512 = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA512).Hash.ToLowerInvariant()
$createdText = $Created.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
$cycloneDxComponents = [Collections.Generic.List[object]]::new()
foreach ($package in $packages) {
    if ($package['SPDXID'] -cne $rootId) { $cycloneDxComponents.Add((ConvertTo-CycloneDxComponent $package $null $null)) }
}
$contained = [Collections.Generic.Dictionary[string, Collections.Generic.List[string]]]::new([StringComparer]::Ordinal)
foreach ($package in $packages) { $contained[[string]$package['SPDXID']] = [Collections.Generic.List[string]]::new() }
foreach ($relationship in $relationships) {
    if ($relationship['relationshipType'] -cin 'CONTAINS', 'DEPENDS_ON') { $contained[[string]$relationship['spdxElementId']].Add([string]$relationship['relatedSpdxElement']) }
}
$cycloneDxDependencies = foreach ($package in $packages) {
    [ordered]@{ ref = [string]$package['SPDXID']; dependsOn = @($contained[[string]$package['SPDXID']]) }
}
$serial = $zipSha256.Substring(0, 32)
$cycloneDx = [ordered]@{
    '$schema' = 'http://cyclonedx.org/schema/bom-1.6.schema.json'
    bomFormat = 'CycloneDX'
    specVersion = '1.6'
    serialNumber = 'urn:uuid:{0}-{1}-{2}-{3}-{4}' -f $serial.Substring(0, 8), $serial.Substring(8, 4), $serial.Substring(12, 4), $serial.Substring(16, 4), $serial.Substring(20, 12)
    version = 1
    metadata = [ordered]@{
        timestamp = $createdText
        lifecycles = @([ordered]@{ phase = 'build' })
        tools = [ordered]@{ components = @([ordered]@{ type = 'application'; name = 'ExchangeLogReport-New-Sbom'; version = $version }) }
        component = ConvertTo-CycloneDxComponent ($packages | Where-Object { $_['SPDXID'] -ceq $rootId }) $zipSha512 'https://github.com/Nico77600/ExchangeLogReport'
        properties = @([ordered]@{ name = 'exl:generation-context'; value = $(if ($Unsigned) { 'unsigned continuous-integration build' } else { 'release build from the signed manifest' }) })
    }
    components = $cycloneDxComponents.ToArray()
    dependencies = @($cycloneDxDependencies)
}
$json = ConvertTo-Json -InputObject $document -Depth 10
$cycloneDxJson = ConvertTo-Json -InputObject $cycloneDx -Depth 12
[IO.File]::WriteAllText($OutputPath, ($json -replace "`r?`n", "`n") + "`n", [Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText($CycloneDxPath, ($cycloneDxJson -replace "`r?`n", "`n") + "`n", [Text.UTF8Encoding]::new($false))
$OutputPath
