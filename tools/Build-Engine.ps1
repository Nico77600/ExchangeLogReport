#Requires -Version 7.4
<#
.SYNOPSIS
    Builds the engine assembly (ExchangeLogReport.Engine.dll) and its build record from the C# sources of the package.

.DESCRIPTION
    Compiles every src\Engine.*.cs and src\Storage.*.cs of -PackageRoot with the compiler of the PowerShell that runs this script, and writes
    ExchangeLogReport.Engine.dll and ExchangeLogReport.Engine.json into -OutputFolder.

    The recipe is the one of the module: Get-ExlEngineRecipe, Get-ExlOrdinalOrder, Resolve-ExlReferencePath and Invoke-ExlEngineCompile are taken by name
    from package\ExchangeLogReport.psm1, and the module compiles the engine in memory with the same four functions. Nothing else of the module runs.
    Sources are in ordinal order of their names, read as bytes and decoded as UTF-8; the references are the reference assemblies of this PowerShell
    (its ref folder) and the two SQLite libraries of the package; the compiler runs with the invariant culture, deterministic, no debug information.
    Two builds with the same PowerShell, the same sources and the same libraries give the same bytes, whatever the folder, the culture or the time.

    The build record is JSON (UTF-8, no byte order mark, LF, fixed key order) with the version of the product, the SHA-256 of the assembly as built, the
    compiler, the runtime, the options, the sources and the references with their SHA-256. It holds no date, no absolute path and no machine or account name.

    The tool runs only with the PowerShell of the archive that product.json pins (powerShell.sha256), and refuses any other. It measures the SHA-256 of the archive
    file, requires it to be the pinned one, and requires every file of the archive (the runtime, the compiler, the reference assemblies) to be present under
    $PSHOME with the same bytes. A PowerShell that differs by one byte, or an archive that is not the pinned one, stops the tool before anything is compiled. The record
    names the SHA-256 that was measured, never the one that product.json declares. The version of the record is the one of product.json, which must be the one of
    ExchangeLogReport.psd1.

    The output folder must be outside the package folder: a built assembly is never part of the source tree.

.PARAMETER PackageRoot
    The package folder that holds ExchangeLogReport.psm1, ExchangeLogReport.psd1, src\ and lib\sqlite\. Default: package\ of this repository.

.PARAMETER OutputFolder
    The folder that receives the assembly and its record. Default: artifacts\engine of this repository.

.PARAMETER PowerShellArchive
    The PowerShell archive that product.json pins. Default: .cache\PowerShell-<version>-win-x64.zip of this repository, where tools\Build-Standalone.ps1 keeps it.
    The tool never downloads it.

.PARAMETER ProductFile
    The product.json that holds the pins and the version. Default: product.json of this repository. The attestation workflow gives it the product.json of the tagged source, so
    that the tool of the workflow's commit builds with the pins of the tag.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.2.0
#>
[CmdletBinding()]
param(
    [string]$PackageRoot = (Join-Path (Split-Path $PSScriptRoot -Parent) 'package'),
    [string]$OutputFolder = (Join-Path (Split-Path $PSScriptRoot -Parent) 'artifacts\engine'),
    [string]$PowerShellArchive,
    [string]$ProductFile = (Join-Path (Split-Path $PSScriptRoot -Parent) 'product.json')
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
[Threading.Thread]::CurrentThread.CurrentUICulture = [Globalization.CultureInfo]::InvariantCulture

# The assembly is built by the PowerShell of the archive that product.json pins, and by no other: the compiler, the reference assemblies and the runtime that host the
# build are the ones of that archive.
$repositoryRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'RuntimeConfiguration.ps1')
$product = Get-Content -LiteralPath ([IO.Path]::GetFullPath($ProductFile)) -Raw | ConvertFrom-Json
if ($PSVersionTable.PSVersion.ToString() -cne [string]$product.powerShell.version) {
    throw "This PowerShell is $($PSVersionTable.PSVersion), product.json pins $($product.powerShell.version): the engine assembly is built by the pinned PowerShell only."
}

$packageFull = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($PackageRoot))
$outputFull = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($OutputFolder))
if ($outputFull.Equals($packageFull, [StringComparison]::OrdinalIgnoreCase) -or $outputFull.StartsWith($packageFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "The output folder $outputFull is inside the package folder: a built assembly is never written into the source tree."
}

# The archive, measured; then every file of it against the PowerShell that runs this tool.
if (-not $PowerShellArchive) { $PowerShellArchive = Join-Path $repositoryRoot ".cache\PowerShell-$($product.powerShell.version)-win-x64.zip" }
$archiveFull = [IO.Path]::GetFullPath($PowerShellArchive)
if (-not [IO.File]::Exists($archiveFull)) {
    throw "The pinned PowerShell archive is not at ${archiveFull}: the engine assembly is built by the PowerShell of that archive only. tools\Build-Standalone.ps1 downloads it and checks it."
}
$archiveSha256 = (Get-FileHash -LiteralPath $archiveFull -Algorithm SHA256).Hash.ToUpperInvariant()
if ($archiveSha256 -cne ([string]$product.powerShell.sha256).ToUpperInvariant()) {
    throw "The PowerShell archive $archiveFull has the SHA-256 $archiveSha256, product.json pins $($product.powerShell.sha256): the engine assembly is built by the pinned PowerShell only."
}
$powerShellHome = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($PSHOME))
$runtimeEdit = if ($product.powerShell.PSObject.Properties['runtimeConfiguration']) { $product.powerShell.runtimeConfiguration } else { $null }
$notPinned = @(Get-UnpinnedPowerShellFile -Archive $archiveFull -Folder $powerShellHome -Declaration $runtimeEdit)
if ($notPinned.Count) {
    throw "This PowerShell ($powerShellHome) is not the pinned archive: $($notPinned.Count) of its files differ from the archive, for example $(($notPinned | Select-Object -First 3) -join ', '). The engine assembly is built by the pinned PowerShell only."
}

# The recipe, from the module, by name.
$recipeFunctions = 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Resolve-ExlReferencePath', 'Invoke-ExlEngineCompile'
$tokens = $null; $parseErrors = $null
$moduleAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $packageFull 'ExchangeLogReport.psm1'), [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw "ExchangeLogReport.psm1 does not parse: $($parseErrors[0].Message)" }
$recipeText = foreach ($name in $recipeFunctions) {
    $found = @($moduleAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name }, $false))
    if ($found.Count -ne 1) { throw "ExchangeLogReport.psm1 must define $name exactly once; it defines it $($found.Count) times." }
    $found[0].Extent.Text
}
. ([scriptblock]::Create($recipeText -join "`n"))
$recipe = Get-ExlEngineRecipe

# The sources, in ordinal order, as bytes.
$sourceFolder = Join-Path $packageFull 'src'
$byName = @{}
foreach ($pattern in $recipe.SourcePatterns) {
    foreach ($file in Get-ChildItem -LiteralPath $sourceFolder -Filter $pattern -File) { $byName[$file.Name] = $file.FullName }
}
if (-not $byName.Count) { throw "No engine source found in $sourceFolder." }
$sources = @(Get-ExlOrdinalOrder -Name @($byName.Keys) | ForEach-Object {
        $bytes = [IO.File]::ReadAllBytes($byName[$_])
        [pscustomobject]@{ Name = $_; Bytes = $bytes; Sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) }
    })

# The references: the reference assemblies of this PowerShell, then the SQLite libraries of the package.
$referenceFolder = Join-Path $PSHOME 'ref'
if (-not (Test-Path -LiteralPath $referenceFolder -PathType Container)) { throw "The reference assemblies of this PowerShell are not at $referenceFolder." }
$sqliteFolder = Join-Path $packageFull 'lib\sqlite'
$referenceEntries = @(
    foreach ($path in @(Resolve-ExlReferencePath -Name $recipe.ReferenceNames -Folder $referenceFolder)) { [pscustomobject]@{ Path = $path; Logical = 'powershell/ref/' + [IO.Path]::GetFileName($path) } }
    foreach ($path in @(Resolve-ExlReferencePath -Name $recipe.SqliteReferenceNames -Folder $sqliteFolder)) { [pscustomobject]@{ Path = $path; Logical = 'lib/sqlite/' + [IO.Path]::GetFileName($path) } }
)

$built = Invoke-ExlEngineCompile -Sources $sources -ReferencePath @($referenceEntries.Path) -Recipe $recipe
if ($built.LanguageVersion -ne $recipe.LanguageVersion) {
    throw "The compiler of this PowerShell compiles C# $($built.LanguageVersion), the recipe is C# $($recipe.LanguageVersion): the assembly would not be the one of the recipe."
}
$image = $built.Image
$imageHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($image))

$peReader = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new($image, $false))
try {
    $metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($peReader)
    $moduleVersionId = $metadata.GetGuid($metadata.GetModuleDefinition().Mvid).ToString()
}
finally { $peReader.Dispose() }

$compilerFiles = foreach ($name in 'Microsoft.CodeAnalysis.dll', 'Microsoft.CodeAnalysis.CSharp.dll') {
    $path = Join-Path ([IO.Path]::GetDirectoryName([Microsoft.CodeAnalysis.CSharp.CSharpCompilation].Assembly.Location)) $name
    [ordered]@{ name = $name; sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($path))) }
}
$productVersion = [string]$product.version
$moduleVersion = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $packageFull 'ExchangeLogReport.psd1')).ModuleVersion
if ($productVersion -cnotmatch '^\d+\.\d+\.\d+$' -or $moduleVersion -cne $productVersion) { throw "The version of product.json ('$productVersion') and the one of ExchangeLogReport.psd1 ('$moduleVersion') must be the same and of the form 1.2.3." }
$compilerVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo([Microsoft.CodeAnalysis.CSharp.CSharpCompilation].Assembly.Location).ProductVersion

$record = [ordered]@{
    recordVersion   = 1
    assemblyName    = $recipe.AssemblyName
    version         = $productVersion
    unsignedSha256  = $imageHash
    length          = $image.Length
    moduleVersionId = $moduleVersionId
    compiler        = [ordered]@{ name = 'Microsoft.CodeAnalysis.CSharp'; version = $compilerVersion; files = @($compilerFiles) }
    runtime         = [ordered]@{ powerShellVersion = $PSVersionTable.PSVersion.ToString(); powerShellArchiveSha256 = $archiveSha256; dotNetVersion = [Environment]::Version.ToString(); dotNetMajor = [Environment]::Version.Major }
    options         = [ordered]@{
        optimization = $recipe.Optimization; languageVersion = $recipe.LanguageVersion; documentationMode = $recipe.DocumentationMode; outputKind = $recipe.OutputKind
        platform = $recipe.Platform; deterministic = $recipe.Deterministic; allowUnsafe = $recipe.AllowUnsafe; checkOverflow = $recipe.CheckOverflow
        nullableContextOptions = $recipe.NullableContextOptions; preprocessorSymbols = @($recipe.PreprocessorSymbols); debugInformation = $recipe.DebugInformation
        encoding = $recipe.Encoding; treePathPrefix = $recipe.TreePathPrefix
    }
    sources         = @($sources | ForEach-Object { [ordered]@{ path = $recipe.TreePathPrefix + $_.Name; sha256 = $_.Sha256 } })
    references      = @($referenceEntries | ForEach-Object { [ordered]@{ path = $_.Logical; sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($_.Path))) } })
}
$recordText = (($record | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n"

[void][IO.Directory]::CreateDirectory($outputFull)
$dllPath = Join-Path $outputFull 'ExchangeLogReport.Engine.dll'
$recordPath = Join-Path $outputFull 'ExchangeLogReport.Engine.json'
[IO.File]::WriteAllBytes($dllPath, $image)
[IO.File]::WriteAllBytes($recordPath, [Text.UTF8Encoding]::new($false).GetBytes($recordText))

Write-Host "Engine assembly: $dllPath"
Write-Host "  SHA-256 $imageHash  ($($image.Length) bytes, $($sources.Count) sources, $($built.Warnings.Count) compiler warnings)"
Write-Host "Build record:    $recordPath"
[pscustomobject]@{ DllPath = $dllPath; RecordPath = $recordPath; Sha256 = $imageHash; Length = $image.Length; ModuleVersionId = $moduleVersionId; WarningIds = @($built.Warnings | Select-Object -Unique) }
