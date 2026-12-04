#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The engine assembly at the customer: a package that carries engine\ExchangeLogReport.Engine.dll and its build record loads it instead of compiling the sources, after
    the checks that its manifest asks for, and a tree that is not such a package keeps compiling.
      - the library and its record are read once, compared with the hashes that the verified manifest listed, and the engine is loaded from those bytes;
      - a package verified as a distribution has no other engine: a missing, changed, unlisted or unreadable library is a refusal and nothing is compiled;
      - a manifest verified without a distribution uses the library when it is there and compiles the verified sources when it is not;
      - a tree without a verified manifest never opens the library;
      - the image hash of the engine is the same value through both paths, for the same sources.
    Nothing here loads the engine in this process: every case that loads or compiles it runs in a child process. The manifest of a package is simulated as in
    Security.Compile.Tests.ps1: the module judges a package from the copy of the signed manifest that the verifier accepted, and these tests give it one. The signed
    library is signed with a test certificate that exists in memory only.
#>

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\PinnedArchive.ps1')
    $script:SkipEngineBuild = (Get-PinnedArchiveState (Split-Path $PSScriptRoot -Parent)).Skip
    if ($script:SkipEngineBuild) { Write-Warning 'The engine library tests are skipped: the pinned PowerShell archive is not in .cache and this is not the packaged runtime.' }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\PinnedArchive.ps1')
    $archive = Get-PinnedArchiveState (Split-Path $PSScriptRoot -Parent)
    if ($archive.Skip) { return }
    if (-not $archive.Available) { throw $archive.Message }
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Tool = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Build-Engine.ps1'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    $script:Module = Get-Module ExchangeLogReport
    $script:Pwsh = (Get-Process -Id $PID).Path
    $tokens = $null; $errors = $null
    $script:Ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'ExchangeLogReport.psm1'), [ref]$tokens, [ref]$errors)
    function Get-Function([string]$Name) { $script:Ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true) }
    $script:LibraryRelative = 'engine\ExchangeLogReport.Engine.dll'
    $script:RecordRelative = 'engine\ExchangeLogReport.Engine.json'

    # The library and its record, built once by the build tool with this PowerShell.
    $script:Build = Join-Path $TestDrive 'build'
    $output = & $script:Pwsh -NoLogo -NoProfile -Command "& '$($script:Tool)' -PackageRoot '$($script:Root)' -OutputFolder '$($script:Build)' | Out-Null" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Build-Engine.ps1 failed: $($output -join ' ')" }
    $script:Library = [IO.File]::ReadAllBytes((Join-Path $script:Build 'ExchangeLogReport.Engine.dll'))
    $script:RecordText = [IO.File]::ReadAllText((Join-Path $script:Build 'ExchangeLogReport.Engine.json'))
    $script:Record = $script:RecordText | ConvertFrom-Json

    # The same library signed with a certificate that exists in memory only.
    function New-TestCertificate([string]$Name) {
        $key = [Security.Cryptography.RSA]::Create(2048)
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$Name", $key, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $usage = [Security.Cryptography.OidCollection]::new(); [void]$usage.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new([Security.Cryptography.X509Certificates.X509KeyUsageFlags]::DigitalSignature, $true))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($usage, $false))
        $self = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddDays(-1), [DateTimeOffset]::UtcNow.AddDays(2))
        return [Security.Cryptography.X509Certificates.X509Certificate2]::new($self.Export('Pfx', 't'), 't', 'Exportable')
    }
    $script:SignedLibrary = $null
    $certificate = New-TestCertificate 'Exchange Log Report engine test signer'
    try {
        $signedPath = Join-Path $TestDrive 'signed\ExchangeLogReport.Engine.dll'
        [void][IO.Directory]::CreateDirectory((Split-Path $signedPath -Parent))
        [IO.File]::WriteAllBytes($signedPath, $script:Library)
        [void](Set-AuthenticodeSignature -FilePath $signedPath -Certificate $certificate)
        if ([string](Get-AuthenticodeSignature -LiteralPath $signedPath).Status -cne 'NotSigned') { $script:SignedLibrary = [IO.File]::ReadAllBytes($signedPath) }
    }
    finally { $certificate.Dispose() }
    if (-not $script:SignedLibrary) { throw 'The test library could not be signed with an in-memory certificate: every case that loads the library needs it, so this suite fails instead of skipping.' }

    # A package: the sources and the SQLite libraries that the module reads, and engine\ with the library and the record. listed.json holds the SHA256 of every
    # file as the signed manifest lists it; it is written from what is on disk, before a test changes anything.
    function Write-Listed([string]$Package, [string[]]$Except = @()) {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $Package 'src') -File -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath (Join-Path $Package 'lib\sqlite') -Recurse -File) +
        @(Get-ChildItem -LiteralPath (Join-Path $Package 'engine') -File -ErrorAction SilentlyContinue)
        $listed = @($files | ForEach-Object { [pscustomobject]@{ Path = [IO.Path]::GetRelativePath($Package, $_.FullName); Sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } } | Where-Object { $_.Path -cnotin $Except })
        [IO.File]::WriteAllText((Join-Path $Package 'listed.json'), ($listed | ConvertTo-Json -Depth 3 -AsArray))
    }
    function New-ImagePackage([string]$Name, [switch]$Unsigned, [switch]$RemoveSources, [switch]$WithoutLibrary) {
        $package = Join-Path $TestDrive $Name
        $source = Join-Path $package 'src'
        [void][IO.Directory]::CreateDirectory($source)
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' }) { Copy-Item -LiteralPath $file.FullName -Destination $source }
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib') -Destination $package -Recurse
        [IO.File]::WriteAllText((Join-Path $package 'PackageIntegrity.psd1'), '@{}')
        $engine = Join-Path $package 'engine'
        [void][IO.Directory]::CreateDirectory($engine)
        [IO.File]::WriteAllBytes((Join-Path $engine 'ExchangeLogReport.Engine.dll'), $(if ($Unsigned) { $script:Library } else { $script:SignedLibrary }))
        [IO.File]::WriteAllText((Join-Path $engine 'ExchangeLogReport.Engine.json'), $script:RecordText, [Text.UTF8Encoding]::new($false))
        Write-Listed $package
        if ($RemoveSources) { Remove-Item -LiteralPath $source -Recurse -Force }
        if ($WithoutLibrary) { Remove-Item -LiteralPath (Join-Path $engine 'ExchangeLogReport.Engine.dll') }
        $package
    }
    # The record rewritten, and the package listing it as it now is: a record that the signed manifest lists but that says something else.
    function Set-Record([string]$Package, [scriptblock]$Change) {
        $record = $script:RecordText | ConvertFrom-Json
        & $Change $record
        $text = ($record | ConvertTo-Json -Depth 8) -replace "`r`n", "`n"
        [IO.File]::WriteAllText((Join-Path $Package $script:RecordRelative), $text + "`n", [Text.UTF8Encoding]::new($false))
        Write-Listed $Package
    }

    # One process that asks for the engine the way the entry scripts do and reports what it got.
    $script:ChildScript = Join-Path $TestDrive 'child.ps1'
    [IO.File]::WriteAllText($script:ChildScript, @'
param([string]$ModulePath, [string]$Package, [string]$State, [string[]]$Requests = @('Whole'), [string]$Hold, [string]$OtherPackage, [string]$Unseen = '', [string]$ToolRoot = '')
Import-Module $ModulePath -Force 3>$null
$module = Get-Module ExchangeLogReport
& $module {
    param($package, $state, $Unseen)
    $script:CompileCalls = 0
    $script:OriginalCompile = ${function:Invoke-ExlEngineCompile}
    function script:Invoke-ExlEngineCompile { param($Sources, $ReferencePath, $Recipe) $script:CompileCalls++; & $script:OriginalCompile -Sources $Sources -ReferencePath $ReferencePath -Recipe $Recipe }
    function script:Assert-ExlPackageIntegrity { }
    $script:Events = [Collections.Generic.List[string]]::new()
    function script:Write-ExlEvent { param($Id, $Level, $Message, [switch]$Always) $script:Events.Add("$Id|$Level|$Message") }
    $script:LogWriter = [IO.StringWriter]::new()
    function script:Set-VerifiedPackage { param($Package, $State, $Unseen)
        $files = @(Get-Content -LiteralPath (Join-Path $Package 'listed.json') -Raw | ConvertFrom-Json | ForEach-Object { @{ Path = $_.Path; Sha256 = $_.Sha256 } })
        $script:PackageVerified = $true
        $script:VerifiedManifest = [pscustomobject]@{ Root = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Package)); Files = $files
            Hashed = @($files | ForEach-Object { $_.Path } | Where-Object { $_ -cnotin @($Unseen -split '\|') }) }
        if ($State -ceq 'Required') { $script:VerifiedManifest | Add-Member -NotePropertyName Distribution -NotePropertyValue $true }
        elseif ($State -ceq 'Optional') { $script:VerifiedManifest | Add-Member -NotePropertyName Distribution -NotePropertyValue $false }
    }
    if ($state -cne 'Sources') { Set-VerifiedPackage $package $state $Unseen }
} $Package $State $Unseen
if ($ToolRoot) { & $module { param($r) $script:ToolRoot = $r } $ToolRoot }
$held = $null
if ($Hold -ceq 'LibraryExclusive') { $held = [IO.File]::Open((Join-Path $Package 'engine\ExchangeLogReport.Engine.dll'), 'Open', 'Read', 'None') }
if ($Hold -ceq 'LibraryWriter') { $held = [IO.File]::Open((Join-Path $Package 'engine\ExchangeLogReport.Engine.dll'), 'Open', 'ReadWrite', 'ReadWrite') }
$errors = [Collections.Generic.List[string]]::new()
$warnings = [Collections.Generic.List[string]]::new()
$zones = [Collections.Generic.List[string]]::new()
foreach ($request in @($Requests -split ',')) {
    if ($request -ceq 'Zone') {
        # The zone functions of the Discover launch: the zone of a path, the network path behind a drive, and both together.
        try { $zones.Add((& $module { "$(Get-ExlUrlZone -Path $env:SystemRoot)|$(Resolve-ExlDrivePath -Drive 'C:')|$(Get-ExlMappedZone -Path (Join-Path $env:SystemRoot 'notepad.exe'))|$(Get-ExlZoneId -Path (Join-Path $env:SystemRoot 'notepad.exe'))" })) }
        catch { $errors.Add('ZONE: ' + $_.Exception.Message) }
        continue
    }
    $arguments = @{ Root = $Package }
    switch ($request) { 'Storage' { $arguments.WithStorage = $true } 'Portal' { $arguments.Portal = $true } 'Collection' { $arguments.Collection = $true } 'Report' { $arguments.Report = $true } }
    try { & $module { param($a) Initialize-ExlEngine @a } $arguments 3>&1 | ForEach-Object { if ($_ -is [Management.Automation.WarningRecord]) { $warnings.Add($_.Message) } } }
    catch { $errors.Add($_.Exception.Message) }
}
if ($OtherPackage) {
    & $module { param($p, $s, $u) Set-VerifiedPackage $p $s $u } $OtherPackage $State $Unseen
    try { & $module { param($r) Initialize-ExlEngine -Root $r } $OtherPackage } catch { $errors.Add('OTHER: ' + $_.Exception.Message) }
}
if ($held) { $held.Dispose() }
$type = 'ExchangeLogReport.Store' -as [type]
$domain = [AppDomain]::CurrentDomain
[pscustomobject]@{
    Errors = @($errors); Warnings = @($warnings); Zones = @($zones); Loaded = [bool]$type
    ZoneType = $(if ('ExchangeLogReport.ZoneMapper' -as [type]) { ('ExchangeLogReport.ZoneMapper' -as [type]).Assembly.GetName().Name })
    Name = $(if ($type) { $type.Assembly.GetName().Name }); Location = $(if ($type) { [string]$type.Assembly.Location })
    Context = $(if ($type) { [string][Runtime.Loader.AssemblyLoadContext]::GetLoadContext($type.Assembly).Name })
    Mvid = $(if ($type) { $type.Assembly.ManifestModule.ModuleVersionId.ToString() })
    Storage = [bool]($type -and $type.Assembly.GetType('ExchangeLogReport.Storage.StorageCli'))
    Compiles = (& $module { $script:CompileCalls })
    ImageHash = [string]$domain.GetData('ExchangeLogReport.EngineImageHash'); ImageFile = [string]$domain.GetData('ExchangeLogReport.EngineImageFile')
    SourceHash = [string]$domain.GetData('ExchangeLogReport.EngineSourceHash')
    Identity = [string]$domain.GetData('ExchangeLogReport.EngineIdentity')
    Events = @(& $module { $script:Events }); Log = (& $module { $script:LogWriter.ToString() })
} | ConvertTo-Json -Compress -Depth 4
'@)
    function Invoke-Child([string]$Package, [string]$State, [string[]]$Requests = @('Whole'), [string]$Hold, [string]$OtherPackage, [string]$Unseen = '', [string]$ToolRoot = '') {
        $arguments = @('-NoLogo', '-NoProfile', '-File', $script:ChildScript, '-ModulePath', (Join-Path $script:Root 'ExchangeLogReport.psd1'), '-Package', $Package, '-State', $State, '-Requests', ($Requests -join ','))
        if ($Hold) { $arguments += '-Hold', $Hold }
        if ($OtherPackage) { $arguments += '-OtherPackage', $OtherPackage }
        if ($Unseen) { $arguments += '-Unseen', $Unseen }
        if ($ToolRoot) { $arguments += '-ToolRoot', $ToolRoot }
        $out = & $script:Pwsh @arguments 2>&1 | Where-Object { $_ -is [string] -and $_ -like '{*' }
        $result = $out | Select-Object -Last 1 | ConvertFrom-Json
        if ($null -eq $result) { throw 'The child process reported nothing.' }
        $result
    }
    $script:Hash = { param([byte[]]$Bytes) [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)) }
    # A small PE image, signed and not, whose headers the test writes itself: the layout of PE32 and of PE32+, the number of data directories, the position, the
    # length and the revision of the certificate table.
    function New-SyntheticImage([switch]$Plus, [int]$Directories = 16, [uint16]$Revision = 0x200, [uint16]$Type = 2, [switch]$TableInHeaders, [switch]$LongEntry) {
        $peOffset = 0x80
        $optional = $peOffset + 24
        $directoriesAt = if ($Plus) { $optional + 112 } else { $optional + 96 }
        $headersEnd = $directoriesAt + 16 * 8
        $unsignedLength = [int]([Math]::Ceiling(($headersEnd + 400) / 8) * 8)
        $unsigned = [byte[]]::new($unsignedLength)
        $unsigned[0] = 0x4D; $unsigned[1] = 0x5A
        [BitConverter]::GetBytes([int]$peOffset).CopyTo($unsigned, 0x3C)
        $unsigned[$peOffset] = 0x50; $unsigned[$peOffset + 1] = 0x45
        [BitConverter]::GetBytes([uint16]$(if ($Plus) { 0x20B } else { 0x10B })).CopyTo($unsigned, $optional)
        [BitConverter]::GetBytes([uint32]$Directories).CopyTo($unsigned, $directoriesAt - 4)
        for ($i = $headersEnd; $i -lt $unsigned.Length; $i++) { $unsigned[$i] = [byte](($i * 7) % 251 + 1) }
        $tableSize = 16
        $table = [byte[]]::new($tableSize)
        [BitConverter]::GetBytes([uint32]$(if ($LongEntry) { $tableSize + 8 } else { $tableSize })).CopyTo($table, 0)
        [BitConverter]::GetBytes($Revision).CopyTo($table, 4)
        [BitConverter]::GetBytes($Type).CopyTo($table, 6)
        $signed = [byte[]]::new($unsignedLength + $tableSize)
        [Array]::Copy($unsigned, $signed, $unsignedLength)
        $table.CopyTo($signed, $unsignedLength)
        [BitConverter]::GetBytes([uint32]0x1234).CopyTo($signed, $optional + 64)
        $tableAt = if ($TableInHeaders) { 0x100 } else { $unsignedLength }
        [BitConverter]::GetBytes([uint32]$tableAt).CopyTo($signed, $directoriesAt + 32)
        [BitConverter]::GetBytes([uint32]($signed.Length - $tableAt)).CopyTo($signed, $directoriesAt + 36)
        [pscustomobject]@{ Signed = $signed; Unsigned = $unsigned }
    }
    # The certificate table entry of a PE image: where its two fields are, and the two fields.
    function Get-TableEntry([byte[]]$Image) {
        $optional = [BitConverter]::ToInt32($Image, 0x3C) + 24
        $directories = if ([BitConverter]::ToUInt16($Image, $optional) -eq 0x10B) { $optional + 96 } else { $optional + 112 }
        [pscustomobject]@{ Entry = $directories + 32; Offset = [BitConverter]::ToUInt32($Image, $directories + 32); Size = [BitConverter]::ToUInt32($Image, $directories + 36) }
    }
    function Set-TableEntry([byte[]]$Image, [uint32]$Offset, [uint32]$Size) {
        $entry = (Get-TableEntry $Image).Entry
        [BitConverter]::GetBytes($Offset).CopyTo($Image, $entry)
        [BitConverter]::GetBytes($Size).CopyTo($Image, $entry + 4)
    }
}

Describe 'The image without its signature' -Skip:$script:SkipEngineBuild {
    It 'is the bytes themselves for an image that carries no signature' {
        $result = & $script:Module { param($i) Get-ExlImageWithoutSignature -Image $i } $script:Library
        $result.Signed | Should -BeFalse
        & $script:Hash $result.Image | Should -BeExactly $script:Record.unsignedSha256
    }

    It 'gives back exactly the bytes that were signed, whatever the certificate and its length' {
        $script:SignedLibrary.Length | Should -BeGreaterThan $script:Library.Length
        & $script:Hash $script:SignedLibrary | Should -Not -BeExactly $script:Record.unsignedSha256
        $result = & $script:Module { param($i) Get-ExlImageWithoutSignature -Image $i } $script:SignedLibrary
        $result.Signed | Should -BeTrue
        $result.Image.Length | Should -Be $script:Record.length
        & $script:Hash $result.Image | Should -BeExactly $script:Record.unsignedSha256
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'data after the certificate table'; Change = { param($b) [byte[]]($b + [byte[]](0, 0, 0, 0, 0, 0, 0, 0)) } }
        @{ Name = 'a certificate table that is cut short'; Change = { param($b) [byte[]]$b[0..($b.Length - 9)] } }
        @{ Name = 'a certificate table of another type than PKCS#7'; Change = { param($b) $table = Get-TableEntry $b; $b[$table.Offset + 6] = 1; $b } }
        @{ Name = 'two certificate entries in one table'; Change = { param($b) $table = Get-TableEntry $b; [byte[]]$all = $b + $b[$table.Offset..($b.Length - 1)]; Set-TableEntry $all $table.Offset ($table.Size * 2); $all } }
        @{ Name = 'a table that does not start on a multiple of 8'; Change = { param($b) $table = Get-TableEntry $b; [byte[]]$all = $b[0..($table.Offset - 1)] + [byte[]](0) + $b[$table.Offset..($b.Length - 1)]; Set-TableEntry $all ($table.Offset + 1) $table.Size; $all } }
        @{ Name = 'a table that is not at the end of the file'; Change = { param($b) $table = Get-TableEntry $b; Set-TableEntry $b $table.Offset ($table.Size - 8); $b } }
        @{ Name = 'a file that is not a PE image'; Change = { param($b) [byte[]](1..2000 | ForEach-Object { $_ % 251 }) } }
        @{ Name = 'a file that is too short'; Change = { param($b) [byte[]]$b[0..100] } }
    ) {
        $altered = [byte[]](& $Change ([byte[]]$script:SignedLibrary.Clone()))
        { & $script:Module { param($i) Get-ExlImageWithoutSignature -Image $i } $altered } | Should -Throw '*not a well-formed image*'
    }
}

Describe 'The image without its signature, on images that the test writes' -Skip:$script:SkipEngineBuild {
    It 'cuts the signature of a PE32 image and of a PE32+ image, and gives back exactly what was signed' -ForEach @(@{ Plus = $false }, @{ Plus = $true }) {
        $image = New-SyntheticImage -Plus:$Plus
        $result = & $script:Module { param($i) Get-ExlImageWithoutSignature -Image $i } $image.Signed
        $result.Signed | Should -BeTrue
        & $script:Hash $result.Image | Should -BeExactly (& $script:Hash $image.Unsigned)
        $unsigned = & $script:Module { param($i) Get-ExlImageWithoutSignature -Image $i } $image.Unsigned
        $unsigned.Signed | Should -BeFalse
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'a negative offset of the PE header'; Make = { $i = New-SyntheticImage; [BitConverter]::GetBytes([int]-16).CopyTo($i.Signed, 0x3C); $i } }
        @{ Name = 'an offset of the PE header past the end of the file'; Make = { $i = New-SyntheticImage; [BitConverter]::GetBytes([int]0x7FFFFFF0).CopyTo($i.Signed, 0x3C); $i } }
        @{ Name = 'an offset of the PE header inside the DOS header'; Make = { $i = New-SyntheticImage; [BitConverter]::GetBytes([int]8).CopyTo($i.Signed, 0x3C); $i } }
        @{ Name = 'fewer than five data directories'; Make = { New-SyntheticImage -Directories 4 } }
        @{ Name = 'fewer than five data directories in a PE32+ image'; Make = { New-SyntheticImage -Plus -Directories 2 } }
        @{ Name = 'a certificate table inside the headers'; Make = { New-SyntheticImage -TableInHeaders } }
        @{ Name = 'an entry longer than the table'; Make = { New-SyntheticImage -LongEntry } }
        @{ Name = 'a revision that is not 1.0 or 2.0'; Make = { New-SyntheticImage -Revision 0x300 } }
        @{ Name = 'a type that is not PKCS#7'; Make = { New-SyntheticImage -Type 1 } }
        @{ Name = 'an optional header that is neither PE32 nor PE32+'; Make = { $i = New-SyntheticImage; [BitConverter]::GetBytes([uint16]0x107).CopyTo($i.Signed, 0x98); $i } }
        @{ Name = 'a missing PE signature'; Make = { $i = New-SyntheticImage; $i.Signed[0x80] = 0; $i } }
    ) {
        $image = & $Make
        { & $script:Module { param($i) Get-ExlImageWithoutSignature -Image $i } $image.Signed } | Should -Throw '*`[EngineImageMalformed`]*engine\ExchangeLogReport.Engine.dll is not a well-formed image*'
    }
}

Describe 'The build record' -Skip:$script:SkipEngineBuild {
    It 'is read for the facts that the loader uses' {
        $facts = & $script:Module { param($b) ConvertFrom-ExlEngineRecord -Bytes $b } ([Text.Encoding]::UTF8.GetBytes($script:RecordText))
        $facts.AssemblyName | Should -BeExactly 'ExchangeLogReport.Engine'
        $facts.Version | Should -BeExactly (& $script:Module { $script:ToolVersion })
        $facts.UnsignedSha256 | Should -BeExactly $script:Record.unsignedSha256
        $facts.ModuleVersionId | Should -Be ([guid]$script:Record.moduleVersionId)
        $facts.DotNetMajor | Should -Be ([Environment]::Version.Major)
        $facts.Sources.Count | Should -Be $script:Record.sources.Count
    }

    It 'carries the version of the package, the one of the manifest of the module' {
        $script:Record.version | Should -BeExactly (Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'ExchangeLogReport.psd1')).ModuleVersion
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'text that is not JSON'; Text = 'not json' }
        @{ Name = 'another record version'; Text = '{"recordVersion":2}' }
        @{ Name = 'a record without sources'; Text = $null; Change = { param($r) $r.sources = @() } }
        @{ Name = 'an image hash that is not a SHA256'; Text = $null; Change = { param($r) $r.unsignedSha256 = 'abc' } }
        @{ Name = 'a module version id that is not a GUID'; Text = $null; Change = { param($r) $r.moduleVersionId = 'x' } }
        @{ Name = 'a major that is not a number'; Text = $null; Change = { param($r) $r.runtime.dotNetMajor = 'ten' } }
        @{ Name = 'a source with a hash that is not a SHA256'; Text = $null; Change = { param($r) $r.sources[0].sha256 = 'zz' } }
    ) {
        $text = $Text
        if ($null -eq $text) { $record = $script:RecordText | ConvertFrom-Json; & $Change $record; $text = $record | ConvertTo-Json -Depth 8 }
        { & $script:Module { param($b) ConvertFrom-ExlEngineRecord -Bytes $b } ([Text.Encoding]::UTF8.GetBytes($text)) } | Should -Throw '*not a valid build record*'
    }
}

Describe 'Where the engine comes from' -Skip:$script:SkipEngineBuild {
    It 'is decided by the verified manifest alone: <Name>' -ForEach @(
        @{ Name = 'no verified manifest'; Verified = $false; Distribution = $null; Expected = 'Sources' }
        @{ Name = 'a manifest verified without a distribution'; Verified = $true; Distribution = $false; Expected = 'Optional' }
        @{ Name = 'a manifest verified as a distribution'; Verified = $true; Distribution = $true; Expected = 'Required' }
        @{ Name = 'a manifest verified by a caller that did not say'; Verified = $true; Distribution = $null; Expected = 'Optional' }
    ) {
        $package = Join-Path $TestDrive "state-$Expected-$([guid]::NewGuid().ToString('N'))"
        [void][IO.Directory]::CreateDirectory($package)
        [IO.File]::WriteAllText((Join-Path $package 'PackageIntegrity.psd1'), '@{}')
        $saved = & $script:Module { [pscustomobject]@{ Verified = $script:PackageVerified; Manifest = $script:VerifiedManifest } }
        try {
            $state = & $script:Module {
                param($package, $verified, $distribution)
                $script:PackageVerified = $verified
                $script:VerifiedManifest = $null
                if ($verified) {
                    $script:VerifiedManifest = [pscustomobject]@{ Root = $package; Files = @() }
                    if ($null -ne $distribution) { $script:VerifiedManifest | Add-Member -NotePropertyName Distribution -NotePropertyValue $distribution }
                }
                Get-ExlEngineSourceState -Root $package
            } $package $Verified $Distribution
            $state | Should -BeExactly $Expected
        }
        finally { & $script:Module { param($s) $script:PackageVerified = $s.Verified; $script:VerifiedManifest = $s.Manifest } $saved }
    }

    It 'has no switch, parameter, environment variable or configuration key that chooses' {
        foreach ($name in 'Get-ExlEngineSourceState', 'Import-ExlEngineImage', 'Initialize-ExlEngine') {
            $function = Get-Function $name
            $function.Body.ParamBlock.Parameters.Name.VariablePath.UserPath | Should -Not -Contain 'UseLibrary'
            @($function.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -match '^env:' }, $true)).Count | Should -Be 0 -Because $name
            @($function.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in 'Get-ChildItem', 'Get-Location', 'Resolve-Path', 'Get-Content', 'Get-FileHash', 'Add-Type' }, $true)).Count | Should -Be 0 -Because $name
        }
        $parameters = @((Get-Function 'Initialize-ExlEngine').Body.ParamBlock.Parameters.Name.VariablePath.UserPath)
        $parameters | Should -Be @('Root', 'WithStorage', 'Collection', 'Report', 'Portal')
    }
}

Describe 'A package that carries the engine library' -Skip:$script:SkipEngineBuild {
    It 'loads it from the bytes that were checked: no compile, no path, no source read, the default load context, the identity of the record' {
        $package = New-ImagePackage 'library' -RemoveSources
        $result = Invoke-Child $package 'Required'
        $result.Errors | Should -BeNullOrEmpty
        $result.Loaded | Should -BeTrue
        $result.Compiles | Should -Be 0
        $result.Name | Should -BeExactly 'ExchangeLogReport.Engine'
        $result.Location | Should -BeNullOrEmpty
        $result.Context | Should -BeExactly 'Default'
        $result.Mvid | Should -BeExactly $script:Record.moduleVersionId
        $result.Storage | Should -BeTrue
        $result.ImageHash | Should -BeExactly $script:Record.unsignedSha256
        $result.ImageFile | Should -BeExactly (& $script:Hash $script:SignedLibrary)
        $result.Identity | Should -Be "loaded from the engine library, SHA-256 $(& $script:Hash $script:SignedLibrary) (image $($script:Record.unsignedSha256)), nothing compiled"
        $result.Log | Should -Match ([regex]::Escape("[INFO ] Engine: $($result.Identity)"))
    }

    It 'loads the signed library, and the image hash is the one of the library as it was built' {
        $package = New-ImagePackage 'signed'
        $result = Invoke-Child $package 'Required'
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 0
        $result.ImageFile | Should -BeExactly (& $script:Hash $script:SignedLibrary)
        $result.ImageFile | Should -Not -BeExactly $result.ImageHash
        $result.ImageHash | Should -BeExactly $script:Record.unsignedSha256
        $result.Mvid | Should -BeExactly $script:Record.moduleVersionId
    }

    It 'serves every later request of the process, whatever its flavour, without compiling or reading a source' {
        $package = New-ImagePackage 'later' -RemoveSources
        $result = Invoke-Child $package 'Required' @('Portal', 'Collection', 'Report', 'Storage', 'Whole')
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 0
        $result.ImageHash | Should -BeExactly $script:Record.unsignedSha256
    }

    It 'compiles nothing in any mode, the zone functions of the Discover launch included, whichever of them asks for the engine first' -ForEach @(
        @{ Name = 'the zone first, then every flavour'; Requests = @('Zone', 'Portal', 'Collection', 'Report', 'Storage', 'Whole') }
        @{ Name = 'every flavour, then the zone'; Requests = @('Collection', 'Report', 'Portal', 'Whole', 'Storage', 'Zone') }
        @{ Name = 'the zone alone'; Requests = @('Zone') }
    ) {
        $package = New-ImagePackage ('no-compile-' + ($Name -replace '\W', '')) -RemoveSources
        $result = Invoke-Child $package 'Required' $Requests -ToolRoot $package
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 0
        $result.ZoneType | Should -BeExactly 'ExchangeLogReport.Engine'
        $result.Name | Should -BeExactly 'ExchangeLogReport.Engine'
        $result.Location | Should -BeNullOrEmpty
        $result.Zones.Count | Should -Be ([int]($Requests -contains 'Zone'))
        foreach ($zone in $result.Zones) { ($zone -split '\|')[0] | Should -BeIn '0', '1', '2', '3', '4' }
    }

    It 'refuses a request for another package whose manifest lists another library, and keeps the engine it has' {
        $first = New-ImagePackage 'first'
        $second = New-ImagePackage 'second'
        $changed = $script:Library.Clone(); $changed[2000] = $changed[2000] -bxor 1
        [IO.File]::WriteAllBytes((Join-Path $second 'engine\ExchangeLogReport.Engine.dll'), $changed)
        Write-Listed $second
        $result = Invoke-Child $first 'Required' @('Whole') -OtherPackage $second
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike 'OTHER: *`[EngineAlreadyLoaded`]*engine\ExchangeLogReport.Engine.dll*an engine from disk or different source is already loaded*'
        $result.Events.Count | Should -Be 1
        $result.Events[0] | Should -BeLike '2000|Error|Package refused: *`[EngineAlreadyLoaded`]*'
        $result.Mvid | Should -BeExactly $script:Record.moduleVersionId
    }

    It 'accepts a request for another package that lists the same library' {
        $first = New-ImagePackage 'same-first'
        $second = New-ImagePackage 'same-second'
        $result = Invoke-Child $first 'Required' @('Whole') -OtherPackage $second
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 0
    }

    It 'gives the engine the same identity through both paths: the same image hash for the same sources, and the same source hash' {
        $withLibrary = Invoke-Child (New-ImagePackage 'both-library') 'Optional' @('Storage')
        $compiled = Invoke-Child (New-ImagePackage 'both-compiled' -WithoutLibrary) 'Optional' @('Storage')
        $withLibrary.Errors | Should -BeNullOrEmpty
        $compiled.Errors | Should -BeNullOrEmpty
        $withLibrary.Compiles | Should -Be 0
        $compiled.Compiles | Should -Be 1
        $compiled.ImageHash | Should -BeExactly $withLibrary.ImageHash
        $compiled.ImageHash | Should -BeExactly $script:Record.unsignedSha256
        $compiled.Mvid | Should -BeExactly $withLibrary.Mvid
        $compiled.SourceHash | Should -BeExactly $withLibrary.SourceHash
        $locked = & $script:Module { param($r) $l = Lock-ExlEngineSources -Root $r -Filters 'Engine.*.cs', 'Storage.*.cs'; try { $l.Hash } finally { Unlock-ExlEngineSources $l } } $script:Root
        $withLibrary.SourceHash | Should -BeExactly $locked
    }

    It 'is refused when the library is missing, and nothing is compiled in its place' {
        $package = New-ImagePackage 'missing' -WithoutLibrary
        $result = Invoke-Child $package 'Required'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*`[EngineLibraryMissing`]*engine\ExchangeLogReport.Engine.dll is missing*'
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }

    It 'is refused when the record is missing' {
        $package = New-ImagePackage 'no-record'
        Remove-Item -LiteralPath (Join-Path $package $script:RecordRelative)
        $result = Invoke-Child $package 'Required'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*`[EngineRecordMissing`]*engine\ExchangeLogReport.Engine.json is missing*'
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }

    It 'is refused in a distribution, and not used in a package that is not one, when the signed manifest does not list the library' {
        $package = New-ImagePackage 'unlisted'
        Write-Listed $package -Except $script:LibraryRelative, $script:RecordRelative
        $result = Invoke-Child $package 'Required'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*`[EngineLibraryNotListed`]*the signed manifest does not list*'
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
        $optional = Invoke-Child $package 'Optional' @('Storage')
        $optional.Errors | Should -BeNullOrEmpty
        $optional.Compiles | Should -Be 1 -Because 'the verifier did not hash it, so it is not used'
        $optional.ImageFile | Should -BeNullOrEmpty
    }

    It 'refuses an unsigned library, in a distribution and in a package that is not one: a verified package carries a signed library' {
        $package = New-ImagePackage 'unsigned' -Unsigned
        foreach ($state in 'Required', 'Optional') {
            $result = Invoke-Child $package $state
            $result.Errors.Count | Should -Be 1 -Because $state
            $result.Errors[0] | Should -BeLike '*`[EngineLibraryUnsigned`]*engine\ExchangeLogReport.Engine.dll carries no signature*' -Because $state
            $result.Loaded | Should -BeFalse
            $result.Compiles | Should -Be 0
            $result.Events.Count | Should -Be 1
        }
    }

    It 'refuses again, with one event for the process, when the engine is asked for again after a refusal' {
        $package = New-ImagePackage 'twice'
        $path = Join-Path $package $script:LibraryRelative
        $bytes = [IO.File]::ReadAllBytes($path); $bytes[2000] = $bytes[2000] -bxor 1; [IO.File]::WriteAllBytes($path, $bytes)
        $result = Invoke-Child $package 'Required' @('Whole', 'Portal', 'Whole')
        $result.Errors.Count | Should -Be 3
        foreach ($message in $result.Errors) { $message | Should -BeLike '*`[EngineLibraryHash`]*' }
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
        $result.Events.Count | Should -Be 1
    }

    It 'is refused when the record is not the one the manifest lists' {
        $package = New-ImagePackage 'record-changed'
        $path = Join-Path $package $script:RecordRelative
        [IO.File]::WriteAllText($path, $script:RecordText.Replace('"recordVersion": 1', '"recordVersion": 1 '), [Text.UTF8Encoding]::new($false))
        $result = Invoke-Child $package 'Required'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*`[EngineRecordHash`]*engine\ExchangeLogReport.Engine.json is not the file the signed manifest lists*'
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }

    It 'is refused when the record that the manifest lists says something else than the library: <Name>' -ForEach @(
        @{ Name = 'another version'; Change = { param($r) $r.version = '9.9.9' }; Message = '*`[EngineRecordVersion`]*record of version 9.9.9*' }
        @{ Name = 'another assembly name'; Change = { param($r) $r.assemblyName = 'Other.Engine' }; Message = '*`[EngineRecordAssembly`]*describes the assembly Other.Engine*' }
        @{ Name = 'another image hash'; Change = { param($r) $r.unsignedSha256 = ('0' * 64) }; Message = '*`[EngineLibraryImage`]*is not the assembly that*describes*' }
        @{ Name = 'another length'; Change = { param($r) $r.length = $r.length + 8 }; Message = '*`[EngineLibraryImage`]*is not the assembly that*describes*' }
        @{ Name = 'another module version id'; Change = { param($r) $r.moduleVersionId = [guid]::NewGuid().ToString() }; Message = '*`[EngineLibraryImage`]*is not the assembly that*describes*' }
        @{ Name = 'a source that is not the one of the package'; Change = { param($r) $r.sources[3].sha256 = ('0' * 64) }; Message = '*`[EngineLibraryStale`]*was not built from this package*' }
        @{ Name = 'a source that the package does not have'; Change = { param($r) $r.sources = @($r.sources | Select-Object -SkipLast 1) }; Message = '*`[EngineLibraryStale`]*was not built from this package*' }
        @{ Name = 'a SQLite library that is not the one of the package'; Change = { param($r) $last = $r.references.Count - 1; $r.references[$last].sha256 = ('0' * 64) }; Message = '*`[EngineLibraryStale`]*was not built from this package*' }
        @{ Name = 'sources that are not in ordinal order'; Change = { param($r) $first = $r.sources[0]; $r.sources[0] = $r.sources[1]; $r.sources[1] = $first }; Message = '*`[EngineLibraryStale`]*was not built from this package*' }
    ) {
        $package = New-ImagePackage "record-$([guid]::NewGuid().ToString('N'))"
        Set-Record $package $Change
        $result = Invoke-Child $package 'Required'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike $Message
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }

    It 'compiles the verified sources, with one warning, when this process runs on another .NET major than the library is built for, in a distribution too' {
        $package = New-ImagePackage 'foreign-runtime'
        Set-Record $package { param($r) $r.runtime.dotNetMajor = [Environment]::Version.Major - 2 }
        foreach ($state in 'Required', 'Optional') {
            $result = Invoke-Child $package $state @('Storage', 'Whole')
            $result.Errors | Should -BeNullOrEmpty -Because $state
            @($result.Warnings).Count | Should -Be 1 -Because 'one warning for the process'
            $result.Warnings[0] | Should -BeLike "*started by a PowerShell on .NET $([Environment]::Version.Major)*compiled from the verified sources*"
            @($result.Events).Count | Should -Be 1 -Because 'one event for the process'
            $result.Events[0] | Should -BeLike '2007|Warning|*compiled from the verified sources*'
            $result.Log | Should -Match '\[WARN \] Package integrity: started by a PowerShell on'
            $result.Compiles | Should -Be 1
            $result.ImageHash | Should -BeExactly $script:Record.unsignedSha256 -Because 'the same sources give the same image'
            $result.ImageFile | Should -BeNullOrEmpty
            $result.Identity | Should -BeLike "compiled from the sources (this PowerShell runs on .NET $([Environment]::Version.Major) and the engine library is for .NET*), image $($script:Record.unsignedSha256)"
            $result.Log | Should -BeLike "*Engine: compiled from the sources*"
        }
    }

    It 'does not compile for a library that fails after the checks: a refusal is an error, never a fallback' {
        $package = New-ImagePackage 'no-sqlite'
        Remove-Item -LiteralPath (Join-Path $package 'lib\sqlite\Microsoft.Data.Sqlite.dll')
        $result = Invoke-Child $package 'Required'
        $result.Errors.Count | Should -Be 1
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }
}

Describe 'A package whose manifest was verified without a distribution' -Skip:$script:SkipEngineBuild {
    It 'uses the library when it is there, and compiles the verified sources when it is not' {
        $with = Invoke-Child (New-ImagePackage 'optional-with') 'Optional'
        $with.Errors | Should -BeNullOrEmpty
        $with.Compiles | Should -Be 0
        $with.ImageFile | Should -Not -BeNullOrEmpty
        $without = Invoke-Child (New-ImagePackage 'optional-without' -WithoutLibrary) 'Optional'
        $without.Errors | Should -BeNullOrEmpty
        $without.Compiles | Should -Be 1
        $without.ImageFile | Should -BeNullOrEmpty
        $without.Identity | Should -BeLike 'compiled from the sources (this package has no engine\ExchangeLogReport.Engine.dll), image *'
    }

    It 'does not use a library that the verifier did not see in this process: one that appeared after the verification is not loaded, and the verified sources are compiled' {
        $package = New-ImagePackage 'appeared'
        $result = Invoke-Child $package 'Optional' @('Storage') -Unseen "$script:LibraryRelative|$script:RecordRelative"
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 1
        $result.ImageFile | Should -BeNullOrEmpty
        $result.Identity | Should -BeLike 'compiled from the sources (the verifier did not see engine\ExchangeLogReport.Engine.dll*'
        $result.ImageHash | Should -BeExactly $script:Record.unsignedSha256
        $partly = Invoke-Child (New-ImagePackage 'appeared-record') 'Optional' @('Storage') -Unseen $script:RecordRelative
        $partly.Compiles | Should -Be 1
        $partly.ImageFile | Should -BeNullOrEmpty
    }

    It 'compares the verified sources with the manifest when it compiles, as it always did' {
        $package = New-ImagePackage 'optional-tampered-source' -WithoutLibrary
        $path = Join-Path $package 'src\Engine.Text.cs'
        [IO.File]::AppendAllText($path, "`r`n// changed")
        $result = Invoke-Child $package 'Optional'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*`[EngineSourceHash`]*Engine.Text.cs is not the file the signed manifest lists*'
        $result.Events.Count | Should -Be 1
        $result.Events[0] | Should -BeLike '2000|Error|Package refused: *`[EngineSourceHash`]*'
        $result.Loaded | Should -BeFalse
    }
}

Describe 'A tree without a verified manifest' -Skip:$script:SkipEngineBuild {
    It 'never opens the library: a library that is locked, changed or garbage changes nothing' {
        $package = New-ImagePackage 'tree'
        Remove-Item -LiteralPath (Join-Path $package 'PackageIntegrity.psd1')
        [IO.File]::WriteAllBytes((Join-Path $package $script:LibraryRelative), [byte[]](1..64))
        $result = Invoke-Child $package 'Sources' @('Storage') -Hold 'LibraryExclusive'
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 1
        $result.ImageFile | Should -BeNullOrEmpty
        $result.ImageHash | Should -BeExactly $script:Record.unsignedSha256
        $result.Identity | Should -BeLike 'compiled from the sources (this tree has no verified manifest*'
    }

    It 'ignores a genuine library too, and compiles the sources' {
        $package = New-ImagePackage 'tree-genuine'
        Remove-Item -LiteralPath (Join-Path $package 'PackageIntegrity.psd1')
        $result = Invoke-Child $package 'Sources' @('Storage')
        $result.Errors | Should -BeNullOrEmpty
        $result.Compiles | Should -Be 1
        $result.ImageFile | Should -BeNullOrEmpty
    }
}

Describe 'The files of the library are held while they are used' -Skip:$script:SkipEngineBuild {
    It 'refuses a library that is open for writing elsewhere' {
        $package = New-ImagePackage 'writer'
        $result = Invoke-Child $package 'Required' @('Whole') -Hold 'LibraryWriter'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*`[EngineFileLocked`]*engine\ExchangeLogReport.Engine.dll cannot be locked for reading*'
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }

    It 'refuses a library that is open without sharing' {
        $package = New-ImagePackage 'exclusive'
        $result = Invoke-Child $package 'Optional' @('Whole') -Hold 'LibraryExclusive'
        $result.Errors.Count | Should -Be 1
        $result.Errors[0] | Should -BeLike '*cannot be locked for reading*'
        $result.Loaded | Should -BeFalse
        $result.Compiles | Should -Be 0
    }

    It 'keeps a file closed to writers, renames and deletion while its bytes are in use, and open to readers' {
        $package = New-ImagePackage 'held'
        $file = Join-Path $package $script:LibraryRelative
        $read = & $script:Module { param($r) Read-ExlLockedFile -Root $r -Relative 'engine\ExchangeLogReport.Engine.dll' -MaxBytes 64MB } $package
        try {
            $read.Sha256 | Should -BeExactly (& $script:Hash $script:SignedLibrary)
            $read.Bytes.Length | Should -Be $script:SignedLibrary.Length
            $state = [hashtable]::Synchronized(@{ Refused = 0; Written = 0 })
            $attacker = Start-ThreadJob -ArgumentList $state, $file, $package -ScriptBlock {
                param($state, $file, $package)
                foreach ($attempt in 1..50) {
                    try { [IO.File]::AppendAllText($file, ' '); $state.Written++ } catch { $state.Refused++ }
                    try { [IO.File]::WriteAllBytes($file, [byte[]](1, 2, 3)); $state.Written++ } catch { $state.Refused++ }
                    try { [IO.File]::Move($file, "$file.moved"); $state.Written++ } catch { $state.Refused++ }
                    try { [IO.File]::Delete($file); if (-not [IO.File]::Exists($file)) { $state.Written++ } else { $state.Refused++ } } catch { $state.Refused++ }
                    try { [IO.File]::Replace((Join-Path $package 'lib\sqlite\SQLitePCLRaw.core.dll'), $file, $null); $state.Written++ } catch { $state.Refused++ }
                    try { [IO.Directory]::Move((Join-Path $package 'engine'), (Join-Path $package 'engine2')); $state.Written++ } catch { $state.Refused++ }
                }
            }
            $attacker | Wait-Job | Out-Null
            $state.Written | Should -Be 0
            $state.Refused | Should -Be 300
            & $script:Hash ([IO.File]::ReadAllBytes($file)) | Should -BeExactly $read.Sha256
            $reader = [IO.File]::Open($file, 'Open', 'Read', 'Read'); $reader.Dispose()
        }
        finally { $read.Stream.Dispose() }
        $writer = [IO.File]::Open($file, 'Open', 'Write', 'ReadWrite'); $writer.Dispose()
    }

    It 'refuses a folder or a file whose reparse tag is not accepted, and a file larger than the limit' {
        $package = New-ImagePackage 'junction'
        $target = Join-Path $TestDrive 'junction-target'
        [void][IO.Directory]::CreateDirectory($target)
        Copy-Item -Path (Join-Path $package 'engine\*') -Destination $target
        Remove-Item -LiteralPath (Join-Path $package 'engine') -Recurse -Force
        New-Item -ItemType Junction -Path (Join-Path $package 'engine') -Target $target | Out-Null
        try {
            foreach ($state in 'Required', 'Optional') {
                $result = Invoke-Child $package $state
                $result.Errors.Count | Should -Be 1 -Because $state
                $result.Errors[0] | Should -BeLike '*`[EngineFileReparse`]*engine\ExchangeLogReport.Engine.dll is behind a reparse point that is not accepted*'
                $result.Loaded | Should -BeFalse
                $result.Compiles | Should -Be 0
            }
        }
        finally { (Get-Item -LiteralPath (Join-Path $package 'engine') -Force).Delete() }
        $large = New-ImagePackage 'large'
        $oversize = & $script:Module { param($r) try { Read-ExlLockedFile -Root $r -Relative 'engine\ExchangeLogReport.Engine.dll' -MaxBytes 1000 } catch { $_.Exception.Message } } $large
        $oversize | Should -BeLike '*is larger than 1000 bytes*'
        Test-Path -LiteralPath (Join-Path $large 'engine\ExchangeLogReport.Engine.dll') | Should -BeTrue
        $closed = [IO.File]::Open((Join-Path $large 'engine\ExchangeLogReport.Engine.dll'), 'Open', 'Write', 'None'); $closed.Dispose()
    }

    It 'refuses a file whose package sits behind a junction, whatever the junction points to, and judges it with the file open' {
        $package = New-ImagePackage 'behind'
        $link = Join-Path $TestDrive 'behind-link'
        New-Item -ItemType Junction -Path $link -Target $TestDrive | Out-Null
        try {
            $message = & $script:Module { param($r) try { Read-ExlLockedFile -Root $r -Relative 'engine\ExchangeLogReport.Engine.dll' -MaxBytes 64MB } catch { $_.Exception.Message } } (Join-Path $link 'behind')
            $message | Should -BeLike '*`[EngineFileReparse`]*engine\ExchangeLogReport.Engine.dll is behind a reparse point that is not accepted*'
        }
        finally { (Get-Item -LiteralPath $link -Force).Delete() }
        $text = (Get-Function 'Read-ExlLockedFile').Extent.Text
        $text.IndexOf('[IO.FileStream]::new') | Should -BeLessThan $text.IndexOf('Get-RefusedReparseTag')
        $text | Should -Match 'GetDirectoryName\(\$cursor\)'
    }

    It 'tells a missing file from a refused one: no file is $null, a folder in its place is no file' {
        $package = New-ImagePackage 'absent' -WithoutLibrary
        (& $script:Module { param($r) Read-ExlLockedFile -Root $r -Relative 'engine\ExchangeLogReport.Engine.dll' -MaxBytes 64MB } $package) | Should -BeNullOrEmpty
        (& $script:Module { param($r) Read-ExlLockedFile -Root $r -Relative 'nothing\ExchangeLogReport.Engine.dll' -MaxBytes 64MB } $package) | Should -BeNullOrEmpty
    }
}

Describe 'The loader as written' -Skip:$script:SkipEngineBuild {
    BeforeAll {
        $script:Import = Get-Function 'Import-ExlEngineImage'
        $script:Commands = @($script:Import.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))
    }

    It 'loads once, from the bytes it read, and reads nothing else from disk' {
        $loads = @($script:Import.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Value -match '^(Load|LoadFrom|LoadFile|LoadFromStream|LoadFromAssemblyPath|LoadFromNativeImagePath)$' }, $true))
        $loads.Count | Should -Be 1
        $loads[0].Extent.Text | Should -Match '^\[Runtime\.Loader\.AssemblyLoadContext\]::Default\.LoadFromStream\(\[IO\.MemoryStream\]::new\(\$library\.Bytes, \$false\)\)$'
        $names = @($script:Commands | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        foreach ($forbidden in 'Get-FileHash', 'Get-Content', 'Add-Type', 'Import-Module', 'Invoke-Expression', 'Get-ChildItem', 'Resolve-Path', 'Get-Location', 'Set-Location') { $names | Should -Not -Contain $forbidden }
        $script:Import.Extent.Text | Should -Not -Match 'ReadAllBytes|ReadAllText|File\]::Open|OpenRead|\$env:|\$PWD|GetCurrentDirectory'
    }

    It 'judges the assembly that the load returned, not one found by name' {
        $text = $script:Import.Extent.Text
        $text | Should -Match '\$assembly = \[Runtime\.Loader\.AssemblyLoadContext\]::Default\.LoadFromStream'
        foreach ($check in 'GetName().Name', 'ManifestModule.ModuleVersionId', '.Location', 'GetLoadContext($assembly)', "GetType('ExchangeLogReport.Store', `$false)") { $text | Should -BeLike "*$($check.Replace('[', '`[').Replace(']', '`]'))*" }
        $text.Substring($text.IndexOf('LoadFromStream')) | Should -Not -Match "-as \[type\]"
    }

    It 'checks everything before it loads, and loads inside the scope that holds the files' {
        $text = $script:Import.Extent.Text
        $load = $text.IndexOf('LoadFromStream')
        foreach ($check in 'Get-ExlImageWithoutSignature', 'Assert-ExlEngineRecordMatchesManifest', 'ConvertFrom-ExlEngineRecord', '$library.Sha256 -cne $libraryHash', '$record.Sha256 -cne $recordHash', '[Environment]::Version.Major', 'GetMetadataReader', 'Mount-ExlSqlite') {
            $at = $text.IndexOf($check)
            $at | Should -BeGreaterThan -1 -Because $check
            $at | Should -BeLessThan $load -Because "$check comes before the load"
        }
        $text.IndexOf('Mount-ExlSqlite') | Should -BeLessThan $load
        $text.LastIndexOf('finally') | Should -BeGreaterThan $load
        $text | Should -Match '(?s)finally \{\s*if \(\$record\) \{ \$record\.Stream\.Dispose\(\) \}\s*if \(\$library\) \{ \$library\.Stream\.Dispose\(\) \}'
    }

    It 'compares with the hashes that the verifier returned and never with a manifest read again, and the module never reads the library by a path of its own' {
        $text = $script:Import.Extent.Text
        $text | Should -Match 'Get-ExlVerifiedSourceHashes -Root \$Root'
        $text | Should -Not -Match 'PackageIntegrity\.psd1|Import-PowerShellDataFile'
        $read = (Get-Function 'Read-ExlLockedFile').Extent.Text
        $read | Should -Match 'Get-RefusedReparseTag'
        $read | Should -Match '\[IO\.FileShare\]::Read'
        $read | Should -Match 'ReadExactly'
        $module = [IO.File]::ReadAllText((Join-Path $script:Root 'ExchangeLogReport.psm1'))
        ([regex]::Matches($module, [regex]::Escape("'engine\ExchangeLogReport.Engine.dll'"))).Count | Should -Be 1 -Because 'the path of the library is written once as a value'
    }

    It 'shows the identity of the engine in the status, and keeps no handler that resolves an assembly by itself' {
        (Get-Function 'Show-ExlStatus').Extent.Text | Should -Match "GetData\('ExchangeLogReport\.EngineIdentity'\)"
        $module = [IO.File]::ReadAllText((Join-Path $script:Root 'ExchangeLogReport.psm1'))
        $module | Should -Not -Match 'AssemblyResolve|\.Resolving\b|ResolvingUnmanagedDll'
    }

    It 'keeps the compile of the sources as the path of the tree, with the exact text the compile tests hold' {
        $initialize = (Get-Function 'Initialize-ExlEngine').Extent.Text
        $initialize | Should -Match '(?s)try \{ Import-ExlEngineAssembly .*?\}\s*finally \{ Unlock-ExlEngineSources'
        $initialize.IndexOf('Import-ExlEngineImage') | Should -BeLessThan $initialize.IndexOf('Lock-ExlEngineSources')
        $initialize | Should -Match "-Required:\(\`$state -ceq 'Required'\)"
    }
}
