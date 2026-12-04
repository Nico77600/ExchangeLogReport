#Requires -Version 7.4
# Build and supply-chain controls: the SQLite assemblies and their upstream pins, the SBOM, the CI module pins and the informational
# .NET security analyzers. Nothing here uses the network or the owner's signing key.
BeforeDiscovery {
    # The release ZIP comparison runs git and python. A machine without them skips it, with the reason; a GitHub runner has both and never skips.
    $missingTools = @('git', 'python' | Where-Object { -not (Get-Command $_ -CommandType Application -ErrorAction Ignore) })
    $script:SkipReleaseZip = ($missingTools.Count -gt 0) -and ($env:GITHUB_ACTIONS -ne 'true')
    if ($script:SkipReleaseZip) { Write-Warning ('The release ZIP comparison tests are skipped: {0} not found on this machine.' -f ($missingTools -join ' and ')) }
}

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Split-Path $PSScriptRoot -Parent
    $script:Product = Get-Content -LiteralPath (Join-Path $script:Root 'product.json') -Raw | ConvertFrom-Json
    $script:SqliteTool = Join-Path $script:Root 'tools\Test-SqliteLibraries.ps1'
    $script:SbomTool = Join-Path $script:Root 'tools\New-Sbom.ps1'
    $script:BuilderText = [IO.File]::ReadAllText((Join-Path $script:Root 'tools\Build-Standalone.ps1'))
    $script:Codeql = Get-Content -LiteralPath (Join-Path $script:Root '.github\workflows\codeql.yml') -Raw | ConvertFrom-Json
    $script:Analyzers = Get-Content -LiteralPath (Join-Path $script:Root '.github\codeql\build.json') -Raw | ConvertFrom-Json
    $script:FixtureNumber = 0
    $script:StandInRuntime = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $script:Root 'package\lib\sqlite\Microsoft.Data.Sqlite.dll')).ProductVersion

    function New-SqliteFixture {
        $script:FixtureNumber++
        $path = Join-Path $TestDrive ('sqlite-fixture-{0}' -f $script:FixtureNumber)
        [void][IO.Directory]::CreateDirectory((Join-Path $path 'lib'))
        Copy-Item -LiteralPath (Join-Path $script:Root 'package\lib\sqlite') -Destination (Join-Path $path 'lib\sqlite') -Recurse
        $path
    }
    function New-SbomFixture {
        $script:FixtureNumber++
        $path = Join-Path $TestDrive ('sbom-fixture-{0}' -f $script:FixtureNumber)
        foreach ($folder in 'powershell', 'sqlite-tools', 'lib') { [void][IO.Directory]::CreateDirectory((Join-Path $path $folder)) }
        # The stand-in runtime library below carries the product version of Microsoft.Data.Sqlite.dll.
        [IO.File]::WriteAllText((Join-Path $path 'product.json'), ([IO.File]::ReadAllText((Join-Path $script:Root 'product.json')) -replace '"dotNetRuntimeVersion": "[^"]+"', ('"dotNetRuntimeVersion": "' + $script:StandInRuntime + '"')))
        [IO.File]::WriteAllText((Join-Path $path 'powershell\pwsh.exe'), 'synthetic executable placeholder')
        Copy-Item -LiteralPath (Join-Path $script:Root 'package\lib\sqlite\Microsoft.Data.Sqlite.dll') -Destination (Join-Path $path 'powershell\System.Private.CoreLib.dll')
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib\sqlite-tools\sqlite3.exe') -Destination (Join-Path $path 'sqlite-tools\sqlite3.exe')
        Copy-Item -LiteralPath (Join-Path $script:Root 'package\lib\sqlite') -Destination (Join-Path $path 'lib\sqlite') -Recurse
        $files = [Collections.Generic.List[string]]::new()
        $distribution = [Collections.Generic.List[string]]::new()
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $path 'lib\sqlite') -Recurse -File) {
            $files.Add("        @{ Path = '$($file.FullName.Substring($path.Length + 1))'; Sha256 = '$((Get-FileHash -LiteralPath $file.FullName).Hash)' }")
        }
        foreach ($relative in 'powershell\pwsh.exe', 'powershell\System.Private.CoreLib.dll', 'sqlite-tools\sqlite3.exe') {
            $distribution.Add("        @{ Path = '$relative'; Sha256 = '$((Get-FileHash -LiteralPath (Join-Path $path $relative)).Hash)' }")
        }
        # The engine assembly and its build record: stand-ins that carry what the generator reads (the record) and are listed as the signed manifest lists them.
        [void][IO.Directory]::CreateDirectory((Join-Path $path 'engine'))
        [IO.File]::WriteAllBytes((Join-Path $path 'engine\ExchangeLogReport.Engine.dll'), [byte[]](77, 90, 1, 2, 3, 4, 5, 6))
        $unsignedImage = ('AB' * 32)
        [IO.File]::WriteAllText((Join-Path $path 'engine\ExchangeLogReport.Engine.json'), (@{ version = [string]$script:Product.version; assemblyName = 'ExchangeLogReport.Engine'; unsignedSha256 = $unsignedImage; compiler = @{ version = '5.0.0-2.25567.12' } } | ConvertTo-Json -Depth 3))
        foreach ($relative in 'engine\ExchangeLogReport.Engine.dll', 'engine\ExchangeLogReport.Engine.json') {
            $files.Add("        @{ Path = '$relative'; Sha256 = '$((Get-FileHash -LiteralPath (Join-Path $path $relative)).Hash)' }")
        }
        $manifest = @('@{', "    Version = '$($script:Product.version)'", '    Files = @(') + $files + @('    )', '    DistributionFiles = @(') + $distribution + @('    )', '}')
        [IO.File]::WriteAllText((Join-Path $path 'PackageIntegrity.psd1'), ($manifest -join "`r`n"))
        $zip = Join-Path $TestDrive ('sbom-fixture-{0}.zip' -f $script:FixtureNumber)
        [IO.File]::WriteAllText($zip, "synthetic zip $script:FixtureNumber")
        [pscustomobject]@{ Package = $path; Zip = $zip }
    }
}

Describe 'SQLite assemblies: declaration and upstream pins' {
    It 'pins every package by exact version, official nuget.org URL and lowercase SHA-256' {
        $packages = @($script:Product.sqliteLibraries.packages)
        $packages.Count | Should -Be 5
        foreach ($package in $packages) {
            $package.version | Should -Match '^\d+\.\d+\.\d+$'
            $package.url | Should -BeExactly ('https://www.nuget.org/api/v2/package/{0}/{1}' -f $package.id, $package.version)
            $package.packageSha256 | Should -Match '^[0-9a-f]{64}$'
            foreach ($file in $package.files) {
                $file.sha256 | Should -Match '^[0-9a-f]{64}$'
                $file.packagePath | Should -Not -BeNullOrEmpty
            }
        }
        @($packages.id) | Should -Be @('Microsoft.Data.Sqlite.Core', 'SQLitePCLRaw.core', 'SQLitePCLRaw.provider.e_sqlite3', 'SQLitePCLRaw.config.e_sqlite3', 'SQLite')
    }

    It 'accepts the committed assemblies and pins every one of them' {
        $results = @(& $script:SqliteTool -PackageRoot (Join-Path $script:Root 'package'))
        $committed = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'package\lib\sqlite') -Recurse -File)
        $results.Count | Should -Be $committed.Count
    }

    It 'refuses a modified, an unpinned and a missing file' {
        $modified = New-SqliteFixture
        $target = Join-Path $modified 'lib\sqlite\SQLitePCLRaw.core.dll'
        $bytes = [IO.File]::ReadAllBytes($target)
        $bytes[$bytes.Length - 1] = $bytes[$bytes.Length - 1] -bxor 0xFF
        [IO.File]::WriteAllBytes($target, $bytes)
        { & $script:SqliteTool -PackageRoot $modified } | Should -Throw '*does not match its upstream SHA-256 pin*'

        $extra = New-SqliteFixture
        [IO.File]::WriteAllText((Join-Path $extra 'lib\sqlite\extra.dll'), 'x')
        { & $script:SqliteTool -PackageRoot $extra } | Should -Throw '*Unpinned file*'

        $missing = New-SqliteFixture
        Remove-Item -LiteralPath (Join-Path $missing 'lib\sqlite\runtimes\win-arm64\e_sqlite3.dll')
        { & $script:SqliteTool -PackageRoot $missing } | Should -Throw '*is missing*'
    }

    It 'keeps the pin of sqlite3.exe held by the storage code and by the package verifier in step with product.json' {
        $audit = [IO.File]::ReadAllText((Join-Path $script:Root 'package\src\Storage.Audit.cs'))
        $audit | Should -Match ('private const string ToolSha256 = "{0}";' -f $script:Product.sqliteTools.executableSha256.ToUpperInvariant())
        $audit | Should -Match ('reviewed {0} executable' -f [regex]::Escape($script:Product.sqliteTools.version))
        $notice = [IO.File]::ReadAllText((Join-Path $script:Root 'lib\sqlite-tools\NOTICE.txt'))
        $notice | Should -Match ('SQLite command-line shell {0} ' -f [regex]::Escape($script:Product.sqliteTools.version))
        $notice | Should -Match $script:Product.sqliteTools.executableSha256
        (Get-FileHash -LiteralPath (Join-Path $script:Root 'lib\sqlite-tools\sqlite3.exe') -Algorithm SHA256).Hash.ToLowerInvariant() | Should -BeExactly $script:Product.sqliteTools.executableSha256
        $nativeVersion = @($script:Product.sqliteLibraries.packages | Where-Object { $_.PSObject.Properties['sqliteVersion'] })[0].sqliteVersion
        $notice | Should -Match ('e_sqlite3 library \({0}\)' -f [regex]::Escape($nativeVersion))
    }

    It 'never rewrites a pin' {
        $text = [IO.File]::ReadAllText($script:SqliteTool)
        $text | Should -Not -Match 'Set-Content|WriteAllText|Out-File'
    }

    It 'runs in every builder phase on the folder that phase handles' {
        $script:BuilderText | Should -Match 'Assert-SqliteLibraries \$Manifest'
        $script:BuilderText | Should -Match 'Assert-SqliteLibraries \$Seal'
        $script:BuilderText | Should -Match 'Assert-SqliteLibraries \$source'
        $script:BuilderText | Should -Match 'Assert-SqliteLibraries \$destination'
    }

    It 'declares the same packages and versions as the pins, as a NuGet declaration outside the package' {
        $declaration = Join-Path $script:Root 'lib\sqlite\packages.config'
        $xml = [xml][IO.File]::ReadAllText($declaration)
        $declared = @($xml.packages.package | ForEach-Object { '{0} {1}' -f $_.id, $_.version })
        $pinned = @($script:Product.sqliteLibraries.packages | ForEach-Object { '{0} {1}' -f $_.id, $_.version })
        $declared | Should -Be $pinned
        Test-Path -LiteralPath (Join-Path $script:Root 'package\lib\sqlite\packages.config') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $script:Root -Recurse -File -Include '*.csproj', '*.vbproj', '*.fsproj', 'Directory.Build.*', 'nuget.config' -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notlike '*\artifacts\*' -and $_.FullName -notlike '*\.git\*' }).Count | Should -Be 0
    }

    It 'declares the versions that the committed assemblies carry' {
        $libraries = Join-Path $script:Root 'package\lib\sqlite'
        $version = { param($name) [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $libraries $name)).ProductVersion -replace '\+.*$', '' }
        foreach ($package in $script:Product.sqliteLibraries.packages) {
            foreach ($file in $package.files | Where-Object { $_.path -like '*.dll' -and $_.path -notlike 'runtimes/*' }) {
                (& $version $file.path) | Should -BeExactly $package.version -Because $file.path
            }
        }
    }
}

Describe 'SBOM generator' {
    BeforeAll {
        $script:Fixture = New-SbomFixture
        $script:SbomPath = & $script:SbomTool -PackageRoot $script:Fixture.Package -ZipPath $script:Fixture.Zip
        $script:Sbom = Get-Content -LiteralPath $script:SbomPath -Raw | ConvertFrom-Json
    }

    It 'writes the SBOM next to the ZIP, named as the ZIP plus .spdx.json, and returns that path' {
        $script:SbomPath | Should -BeExactly ($script:Fixture.Zip + '.spdx.json')
        Test-Path -LiteralPath $script:SbomPath | Should -BeTrue
    }

    It 'is a well-formed SPDX 2.3 document' {
        $script:Sbom.spdxVersion | Should -BeExactly 'SPDX-2.3'
        $script:Sbom.dataLicense | Should -BeExactly 'CC0-1.0'
        $script:Sbom.SPDXID | Should -BeExactly 'SPDXRef-DOCUMENT'
        $script:Sbom.documentNamespace | Should -Match '^https://[^#\s]+$'
        [IO.File]::ReadAllText($script:SbomPath) | Should -Match '"created": "\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z"'
        @($script:Sbom.creationInfo.creators).Count | Should -BeGreaterThan 0
        $ids = @($script:Sbom.packages.SPDXID)
        @($ids | Select-Object -Unique).Count | Should -Be $ids.Count
        foreach ($package in $script:Sbom.packages) {
            $package.SPDXID | Should -Match '^SPDXRef-[A-Za-z0-9.\-]+$'
            $package.name | Should -Not -BeNullOrEmpty
            $package.downloadLocation | Should -Not -BeNullOrEmpty
            $package.filesAnalyzed | Should -BeFalse
        }
        foreach ($relationship in $script:Sbom.relationships) {
            ($ids + 'SPDXRef-DOCUMENT') | Should -Contain $relationship.spdxElementId
            $ids | Should -Contain $relationship.relatedSpdxElement
            $relationship.relationshipType | Should -BeIn @('DESCRIBES', 'CONTAINS', 'DEPENDS_ON')
        }
        @($script:Sbom.relationships | Where-Object relationshipType -EQ 'DESCRIBES').Count | Should -Be 1
    }

    It 'lists the package, PowerShell with its .NET runtime, the SQLite tools and the SQLite library packages with versions and SHA-256' {
        $byName = @{}
        foreach ($package in $script:Sbom.packages) { $byName[$package.name] = $package }
        foreach ($name in $script:Product.name, 'PowerShell', '.NET Runtime', 'SQLite command-line tools', 'SQLite (native library)') { $byName.Keys | Should -Contain $name }
        $byName['PowerShell'].versionInfo | Should -BeExactly $script:Product.powerShell.version
        $byName['PowerShell'].checksums[0].checksumValue | Should -BeExactly $script:Product.powerShell.sha256
        $byName['PowerShell'].comment | Should -Match 'One file is edited at build: powershell.pwsh\.runtimeconfig\.json receives the 3 runtime properties'
        $byName['SQLite command-line tools'].versionInfo | Should -BeExactly $script:Product.sqliteTools.version
        $byName['SQLite (native library)'].versionInfo | Should -BeExactly (@($script:Product.sqliteLibraries.packages | Where-Object { $_.PSObject.Properties['sqliteVersion'] })[0].sqliteVersion)
        $byName['.NET Runtime'].versionInfo | Should -Match '^\d+\.\d+\.\d+$'
        $byName[$script:Product.name].checksums[0].checksumValue | Should -BeExactly (Get-FileHash -LiteralPath $script:Fixture.Zip).Hash.ToLowerInvariant()
        foreach ($package in $script:Product.sqliteLibraries.packages) {
            $byName[$package.id].versionInfo | Should -BeExactly $package.version
            $byName[$package.id].checksums[0].checksumValue | Should -BeExactly $package.packageSha256
            $byName[$package.id].externalRefs[0].referenceLocator | Should -BeExactly ('pkg:nuget/{0}@{1}' -f $package.id, $package.version)
        }
        foreach ($package in $script:Sbom.packages) {
            if ($package.PSObject.Properties['checksums']) { foreach ($checksum in @($package.checksums)) { $checksum.checksumValue | Should -Match '^[0-9a-f]{64}$' } }
        }
    }

    It 'lists the engine assembly as a first-party component: the signed file as its checksum, the image before signing in its comment, and what it is built against' {
        $engine = @($script:Sbom.packages | Where-Object name -EQ 'ExchangeLogReport.Engine')
        $engine.Count | Should -Be 1
        $engine[0].versionInfo | Should -BeExactly $script:Product.version
        $engine[0].supplier | Should -BeExactly 'Person: Nico77600'
        $engine[0].checksums[0].checksumValue | Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:Fixture.Package 'engine\ExchangeLogReport.Engine.dll')).Hash.ToLowerInvariant()
        $engine[0].comment | Should -Match ('SHA-256 of the image before it was signed: ' + ('ab' * 32))
        $engine[0].comment | Should -Match 'ExchangeLogReport\.Engine\.json'
        $engine[0].externalRefs[0].referenceLocator | Should -BeExactly "pkg:github/Nico77600/ExchangeLogReport@v$($script:Product.version)#engine/ExchangeLogReport.Engine.dll"
        $root = ($script:Sbom.packages | Where-Object name -EQ $script:Product.name).SPDXID
        @($script:Sbom.relationships | Where-Object { $_.spdxElementId -ceq $root -and $_.relationshipType -ceq 'CONTAINS' -and $_.relatedSpdxElement -ceq $engine[0].SPDXID }).Count | Should -Be 1
        $depends = @($script:Sbom.relationships | Where-Object { $_.spdxElementId -ceq $engine[0].SPDXID -and $_.relationshipType -ceq 'DEPENDS_ON' } | ForEach-Object {
            ($script:Sbom.packages | Where-Object SPDXID -EQ $_.relatedSpdxElement).name })
        @($depends | Sort-Object) | Should -Be @('.NET Runtime', 'Microsoft.Data.Sqlite.Core', 'SQLitePCLRaw.core')
        ($script:Sbom.packages | Where-Object name -EQ 'PowerShell').comment | Should -Match 'Microsoft\.CodeAnalysis\.CSharp 5\.0\.0-2\.25567\.12, builds the engine assembly'
    }

    It 'requires the engine assembly and its record in a release build, and lists them in a continuous-integration build only when the folder holds them' {
        $release = New-SbomFixture
        Remove-Item -LiteralPath (Join-Path $release.Package 'engine') -Recurse -Force
        { & $script:SbomTool -PackageRoot $release.Package -ZipPath $release.Zip } | Should -Throw '*engine*'
        $ci = New-SbomFixture
        Remove-Item -LiteralPath (Join-Path $ci.Package 'engine') -Recurse -Force
        $path = & $script:SbomTool -PackageRoot $ci.Package -ZipPath $ci.Zip -Unsigned
        @((Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).packages | Where-Object name -EQ 'ExchangeLogReport.Engine').Count | Should -Be 0
        $held = New-SbomFixture
        $heldPath = & $script:SbomTool -PackageRoot $held.Package -ZipPath $held.Zip -Unsigned
        @((Get-Content -LiteralPath $heldPath -Raw | ConvertFrom-Json).packages | Where-Object name -EQ 'ExchangeLogReport.Engine').Count | Should -Be 1
        $other = New-SbomFixture
        $recordFile = Join-Path $other.Package 'engine\ExchangeLogReport.Engine.json'
        $changed = [IO.File]::ReadAllText($recordFile).Replace($script:Product.version, '0.0.1')
        [IO.File]::WriteAllText($recordFile, $changed)
        { & $script:SbomTool -PackageRoot $other.Package -ZipPath $other.Zip -Unsigned } | Should -Throw '*build record*'
    }

    It 'refuses to overwrite and derives its namespace from the ZIP bytes' {
        { & $script:SbomTool -PackageRoot $script:Fixture.Package -ZipPath $script:Fixture.Zip } | Should -Throw '*never overwritten*'
        $other = New-SbomFixture
        $otherPath = & $script:SbomTool -PackageRoot $other.Package -ZipPath $other.Zip
        (Get-Content -LiteralPath $otherPath -Raw | ConvertFrom-Json).documentNamespace | Should -Not -BeExactly $script:Sbom.documentNamespace
    }

    It 'stops when a shipped file differs from the signed manifest or from its pin' {
        $tampered = New-SbomFixture
        [IO.File]::AppendAllText((Join-Path $tampered.Package 'sqlite-tools\sqlite3.exe'), 'x')
        { & $script:SbomTool -PackageRoot $tampered.Package -ZipPath $tampered.Zip } | Should -Throw '*does not match its pin*'

        $manifestMismatch = New-SbomFixture
        $manifestFile = Join-Path $manifestMismatch.Package 'PackageIntegrity.psd1'
        $manifestText = [IO.File]::ReadAllText($manifestFile)
        $first = [regex]::Match($manifestText, "Path = 'powershell\\pwsh\.exe'; Sha256 = '([0-9A-F]{64})'").Groups[1].Value
        [IO.File]::WriteAllText($manifestFile, $manifestText.Replace($first, ('0' * 64)))
        { & $script:SbomTool -PackageRoot $manifestMismatch.Package -ZipPath $manifestMismatch.Zip } | Should -Throw '*does not match the signed manifest*'

        $version = New-SbomFixture
        $versionFile = Join-Path $version.Package 'PackageIntegrity.psd1'
        [IO.File]::WriteAllText($versionFile, [IO.File]::ReadAllText($versionFile).Replace("Version = '$($script:Product.version)'", "Version = '0.0.0'"))
        { & $script:SbomTool -PackageRoot $version.Package -ZipPath $version.Zip } | Should -Throw '*manifest version*'
    }

    It 'stops when the runtime of the package is not the one product.json records' {
        $fixture = New-SbomFixture
        $productFile = Join-Path $fixture.Package 'product.json'
        [IO.File]::WriteAllText($productFile, ([IO.File]::ReadAllText($productFile) -replace '"dotNetRuntimeVersion": "[^"]+"', '"dotNetRuntimeVersion": "1.2.3"'))
        { & $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip -Unsigned } | Should -Throw '*differs from powerShell.dotNetRuntimeVersion*'
    }

    It 'requires the signed manifest for a release build and not for a continuous-integration build' {
        $fixture = New-SbomFixture
        Remove-Item -LiteralPath (Join-Path $fixture.Package 'PackageIntegrity.psd1')
        { & $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip } | Should -Throw '*manifest*missing*'
        $path = & $script:SbomTool -PackageRoot $fixture.Package -ZipPath $fixture.Zip -Unsigned
        $document = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $document.packages[0].downloadLocation | Should -BeExactly 'NOASSERTION'
    }

    It 'is written by the builder next to the sealed ZIP and next to the continuous-integration ZIP' {
        $script:BuilderText | Should -Match 'Compress-Archive -LiteralPath \$Seal -DestinationPath \$zip[^\r\n]*\r?\n\s*\$sbom = Write-Sbom \$Seal \$zip'
        $script:BuilderText | Should -Match 'Write-Sbom \$destination \$zip -UnsignedBuild'
        $tokens = $null
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($script:SbomTool, [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0
        [IO.File]::ReadAllText($script:SbomTool) | Should -Match '\$OutputPath = "\$ZipPath\.spdx\.json"'
    }
}

Describe 'CI module pins' {
    BeforeAll {
        $script:InitializerText = [IO.File]::ReadAllText((Join-Path $script:Root '.github\scripts\Initialize-CIModules.ps1'))
        $ast = [Management.Automation.Language.Parser]::ParseInput($script:InitializerText, [ref]$null, [ref]$null)
        $script:InstallFunction = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Install-PinnedModule'
        }, $true).Extent.Text
        $script:ModuleTable = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -ceq '$modules'
        }, $true).Extent.Text
    }

    It 'pins the exact version and the SHA-256 of Pester and PSScriptAnalyzer' {
        . ([scriptblock]::Create($script:ModuleTable))
        @($modules).Count | Should -Be 2
        $pester = $modules | Where-Object Name -EQ 'Pester'
        $analyzer = $modules | Where-Object Name -EQ 'PSScriptAnalyzer'
        $pester.Version | Should -BeExactly '6.1.0'
        $analyzer.Version | Should -BeExactly '1.25.0'
        $pester.PackageSha256 | Should -BeExactly '0207a75ea09f81b27c1ded44898b2bb3c845bafa02045bd64a39e26a53ca41b4'
        $analyzer.PackageSha256 | Should -BeExactly '14e634c828eb98efb9f40b2918ba90f139ed5eccdf663a2a747736d996995d60'
        $script:InitializerText | Should -Not -Match 'Save-Module|Install-Module|Install-PSResource|Save-PSResource'
    }

    It 'matches the hash before it extracts anything and fails on a mismatch' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        . ([scriptblock]::Create($script:InstallFunction))
        $work = Join-Path $TestDrive 'module-pin'
        $source = Join-Path $work 'source'
        [void][IO.Directory]::CreateDirectory((Join-Path $source '_rels'))
        [void][IO.Directory]::CreateDirectory((Join-Path $source 'package'))
        [IO.File]::WriteAllText((Join-Path $source '_rels\.rels'), 'rels')
        [IO.File]::WriteAllText((Join-Path $source '[Content_Types].xml'), 'types')
        [IO.File]::WriteAllText((Join-Path $source 'package\core.psmdcp'), 'core')
        [IO.File]::WriteAllText((Join-Path $source 'Synthetic.psd1'), "@{ ModuleVersion = '1.0.0' }")
        $package = Join-Path $work 'Synthetic.1.0.0.nupkg'
        [IO.Compression.ZipFile]::CreateFromDirectory($source, $package)
        $hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash.ToLowerInvariant()

        $refused = Join-Path $work 'refused'
        { Install-PinnedModule -Name Synthetic -Version 1.0.0 -PackageSha256 ('0' * 64) -Package $package -Destination $refused } |
            Should -Throw '*does not match its pinned SHA-256*'
        Test-Path -LiteralPath $refused | Should -BeFalse

        $accepted = Join-Path $work 'accepted'
        Install-PinnedModule -Name Synthetic -Version 1.0.0 -PackageSha256 $hash -Package $package -Destination $accepted
        Test-Path -LiteralPath (Join-Path $accepted 'Synthetic\1.0.0\Synthetic.psd1') | Should -BeTrue
        foreach ($removed in '_rels', 'package', '[Content_Types].xml') {
            Test-Path -LiteralPath (Join-Path $accepted "Synthetic\1.0.0\$removed") | Should -BeFalse
        }
    }

    It 'keeps the module layout that the CI runner imports' {
        $runner = [IO.File]::ReadAllText((Join-Path $script:Root '.github\scripts\Invoke-CITests.ps1'))
        $runner | Should -Match 'Pester\\6\.1\.0\\Pester\.psd1'
        $script:InitializerText | Should -Match "'\{0\}\\\{1\}' -f \`$Name, \`$Version"
    }
}

Describe 'Informational .NET security analyzers' {
    It 'pins the analyzer package by exact version, official URL and SHA-256' {
        $analyzer = $script:Analyzers.netAnalyzers
        $analyzer.package | Should -BeExactly 'Microsoft.CodeAnalysis.NetAnalyzers'
        $analyzer.version | Should -Match '^\d+\.\d+\.\d+$'
        $analyzer.url | Should -BeExactly ('https://www.nuget.org/api/v2/package/{0}/{1}' -f $analyzer.package, $analyzer.version)
        $analyzer.sha256 | Should -Match '^[0-9a-f]{64}$'
    }

    It 'runs before CodeQL starts tracing, only for C#, and can never fail the job' {
        $steps = @($script:Codeql.jobs.analyze.steps)
        $names = @($steps.name)
        $step = $steps | Where-Object name -Like 'Run .NET security analyzers*'
        @($step).Count | Should -Be 1
        $step.'continue-on-error' | Should -BeTrue
        $step.if | Should -Match "matrix.language == 'csharp'"
        $step.run | Should -Match 'Invoke-NetAnalyzers\.ps1'
        [array]::IndexOf($names, $step.name) | Should -BeLessThan ([array]::IndexOf($names, 'Initialize language-specific analysis'))
        $upload = $steps | Where-Object { $_.PSObject.Properties['uses'] -and $_.uses -like 'actions/upload-artifact@*' }
        $upload.with.path | Should -Match 'netanalyzers/netanalyzers\.sarif'
    }

    It 'enables only the Security category as warnings, outside the production compilation' {
        $config = [IO.File]::ReadAllText((Join-Path $script:Root '.github\codeql\security-analyzers.globalconfig'))
        $config | Should -Match '(?m)^is_global = true'
        $config | Should -Match '(?m)^dotnet_analyzer_diagnostic\.severity = none'
        $config | Should -Match '(?m)^dotnet_analyzer_diagnostic\.category-Security\.severity = warning'
        $project = [IO.File]::ReadAllText((Join-Path $script:Root '.github\codeql\Analyzers.proj'))
        $project | Should -Match 'TreatWarningsAsErrors="false"'
        $project | Should -Not -Match 'PackageReference|Restore|Sdk='
        [IO.File]::ReadAllText((Join-Path $script:Root '.github\codeql\Production.proj')) | Should -Not -Match 'Analyzer'
    }

    It 'reports and exits 0 even when it cannot complete' {
        $existing = Join-Path $TestDrive 'existing-analysis-output'
        [void][IO.Directory]::CreateDirectory($existing)
        $script = Join-Path $script:Root '.github\scripts\Invoke-NetAnalyzers.ps1'
        $output = & (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile -File $script -OutputDirectory $existing 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $output | Should -Match 'did not complete'
        $text = [IO.File]::ReadAllText($script)
        $text | Should -Match '(?m)^exit 0\s*$'
    }

    It 'refuses an output folder inside the runtime package, without failing' {
        $script = Join-Path $script:Root '.github\scripts\Invoke-NetAnalyzers.ps1'
        $inside = Join-Path $script:Root 'package\netanalyzers-should-not-exist'
        $output = & (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile -File $script -OutputDirectory $inside 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $output | Should -Match 'must not enter the runtime package'
        Test-Path -LiteralPath $inside | Should -BeFalse
    }
}

Describe 'The edit of the runtime configuration in the package builder' {
    BeforeAll {
        . (Join-Path $script:Root 'tools\RuntimeConfiguration.ps1')
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $script:Vectors = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'support\RuntimeConfigurationVectors.json') -Raw | ConvertFrom-Json
        $script:Declaration = $script:Vectors.declaration
        $script:Pristine = [Convert]::FromBase64String($script:Vectors.cases[0].input)
        $script:Edited = [Convert]::FromBase64String($script:Vectors.cases[0].expected)
        function New-FakeArchive([string]$Name) {
            $path = Join-Path $TestDrive "$Name.zip"
            $zip = [IO.Compression.ZipFile]::Open($path, 'Create')
            try {
                foreach ($member in @(@('pwsh.runtimeconfig.json', $script:Pristine), @('pwsh.dll', [byte[]](1, 2, 3)), @('pwsh.pdb', [byte[]](9)))) {
                    $stream = $zip.CreateEntry($member[0]).Open()
                    try { $stream.Write([byte[]]$member[1], 0, $member[1].Length) } finally { $stream.Dispose() }
                }
            } finally { $zip.Dispose() }
            $path
        }
        function New-FakeFolder([string]$Name, [byte[]]$Configuration) {
            $folder = Join-Path $TestDrive $Name
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllBytes((Join-Path $folder 'pwsh.runtimeconfig.json'), $Configuration)
            [IO.File]::WriteAllBytes((Join-Path $folder 'pwsh.dll'), [byte[]](1, 2, 3))
            $folder
        }
        $script:Archive = New-FakeArchive 'powershell'
        $script:BuilderText = [IO.File]::ReadAllText((Join-Path $script:Root 'tools\Build-Standalone.ps1'))
        $script:EngineToolText = [IO.File]::ReadAllText((Join-Path $script:Root 'tools\Build-Engine.ps1'))
    }

    It 'accepts the file of the archive and the file of the archive with the declared properties, and nothing else, as the file of the PowerShell folder' {
        @(Get-UnpinnedPowerShellFile -Archive $script:Archive -Folder (New-FakeFolder 'pristine' $script:Pristine) -Declaration $script:Declaration).Count | Should -Be 0
        @(Get-UnpinnedPowerShellFile -Archive $script:Archive -Folder (New-FakeFolder 'edited' $script:Edited) -Declaration $script:Declaration).Count | Should -Be 0
        $other = [Text.Encoding]::UTF8.GetBytes([Text.Encoding]::UTF8.GetString($script:Edited).Replace('33554432', '16777216'))
        @(Get-UnpinnedPowerShellFile -Archive $script:Archive -Folder (New-FakeFolder 'other' $other) -Declaration $script:Declaration) | Should -Be @('pwsh.runtimeconfig.json')
        @(Get-UnpinnedPowerShellFile -Archive $script:Archive -Folder (New-FakeFolder 'undeclared' $script:Edited) -Declaration $null) | Should -Be @('pwsh.runtimeconfig.json')
        $changed = New-FakeFolder 'changed' $script:Edited
        [IO.File]::WriteAllBytes((Join-Path $changed 'pwsh.dll'), [byte[]](1, 2, 4))
        @(Get-UnpinnedPowerShellFile -Archive $script:Archive -Folder $changed -Declaration $script:Declaration) | Should -Be @('pwsh.dll')
        $missing = New-FakeFolder 'missing' $script:Edited
        Remove-Item -LiteralPath (Join-Path $missing 'pwsh.dll')
        @(Get-UnpinnedPowerShellFile -Archive $script:Archive -Folder $missing -Declaration $script:Declaration) | Should -Be @('pwsh.dll (missing)')
    }

    It 'writes the declared edit over the file of the archive, and only over that file' {
        $folder = New-FakeFolder 'set' $script:Pristine
        Set-PackageRuntimeConfiguration -Archive $script:Archive -Folder $folder -Declaration $script:Declaration
        [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $folder 'pwsh.runtimeconfig.json'))) | Should -BeExactly $script:Vectors.cases[0].expected
        [IO.File]::ReadAllBytes((Join-Path $folder 'pwsh.dll')) | Should -Be ([byte[]](1, 2, 3))
        Test-PackageRuntimeConfiguration -Archive $script:Archive -Folder $folder -Declaration $script:Declaration | Should -BeTrue
        # The edit is made once: a file that already has it, or that is not the archive's, is refused.
        { Set-PackageRuntimeConfiguration -Archive $script:Archive -Folder $folder -Declaration $script:Declaration } | Should -Throw '*is not the file of the archive*'
        { Set-PackageRuntimeConfiguration -Archive $script:Archive -Folder (New-FakeFolder 'foreign' ([byte[]](1, 2))) -Declaration $script:Declaration } | Should -Throw '*is not the file of the archive*'
        Test-PackageRuntimeConfiguration -Archive $script:Archive -Folder (New-FakeFolder 'unedited' $script:Pristine) -Declaration $script:Declaration | Should -BeFalse
        Test-PackageRuntimeConfiguration -Archive $script:Archive -Folder (New-FakeFolder 'two-lines' ([Text.Encoding]::UTF8.GetBytes([Text.Encoding]::UTF8.GetString($script:Edited).Replace("      `"System.StartupHookProvider.IsSupported`": false,`r`n", '')))) -Declaration $script:Declaration | Should -BeFalse
    }

    It 'makes the edit in the build phase after the extraction and before the engine is built, and requires it again in the manifest phase before the manifest is written' {
        $text = $script:BuilderText
        $extract = $text.IndexOf("Expand-Archive -LiteralPath `$PowerShellArchive -DestinationPath (Join-Path `$destination 'powershell')", [StringComparison]::Ordinal)
        $edit = $text.IndexOf('Set-PackageRuntimeConfiguration -Archive $PowerShellArchive', [StringComparison]::Ordinal)
        $start = $text.IndexOf("& `$powerShellExe -NoLogo -NoProfile -Command 'if ([Runtime.InteropServices", [StringComparison]::Ordinal)
        $build = $text.IndexOf('Invoke-EngineBuild -PowerShellExe $powerShellExe', [StringComparison]::Ordinal)
        $extract | Should -BeGreaterThan -1
        $edit | Should -BeGreaterThan $extract
        $edit | Should -BeLessThan $start
        $edit | Should -BeLessThan $build
        $manifest = $text.Substring($text.IndexOf("if (`$PSCmdlet.ParameterSetName -eq 'Manifest')", [StringComparison]::Ordinal))
        $manifest = $manifest.Substring(0, $manifest.IndexOf("if (`$PSCmdlet.ParameterSetName -eq 'Seal')", [StringComparison]::Ordinal))
        $manifest.IndexOf('Assert-PackageRuntimeConfiguration $Manifest', [StringComparison]::Ordinal) | Should -BeGreaterThan -1
        $manifest.IndexOf('Assert-PackageRuntimeConfiguration $Manifest', [StringComparison]::Ordinal) | Should -BeLessThan $manifest.IndexOf('Write-Manifest $Manifest', [StringComparison]::Ordinal)
    }

    It 'lets the engine build tool accept that edit and no other difference from the archive, and gives it the product file of the tag' {
        $script:EngineToolText | Should -Match "Get-UnpinnedPowerShellFile -Archive \`$archiveFull -Folder \`$powerShellHome -Declaration \`$runtimeEdit"
        $script:EngineToolText | Should -Match "\[string\]\`$ProductFile = \(Join-Path \(Split-Path \`$PSScriptRoot -Parent\) 'product\.json'\)"
        $script:EngineToolText | Should -Match "\. \(Join-Path \`$PSScriptRoot 'RuntimeConfiguration\.ps1'\)"
    }

    It 'declares three runtime properties, and the notices, the guide and SECURITY.md say so where a customer reads' {
        $product = Get-Content -LiteralPath (Join-Path $script:Root 'product.json') -Raw | ConvertFrom-Json
        { Assert-RuntimeConfigurationDeclaration $product.powerShell.runtimeConfiguration } | Should -Not -Throw
        $notices = [IO.File]::ReadAllText((Join-Path $script:Root 'package\THIRD-PARTY-NOTICES.md'))
        foreach ($property in $product.powerShell.runtimeConfiguration.properties) {
            $notices | Should -Match ([regex]::Escape('`' + $property.name + '` set to `' + $property.value.ToString().ToLowerInvariant() + '`'))
        }
        $notices | Should -Match 'powershell\\pwsh\.runtimeconfig\.json'
        $guide = [IO.File]::ReadAllText((Join-Path $script:Root 'package\docs\ExchangeLogReport-Guide.md'))
        foreach ($text in 'DOTNET_STARTUP_HOOKS', 'does not instrument this tool', 'System.StartupHookProvider.IsSupported', 'powershell\pwsh.runtimeconfig.json') { $guide | Should -Match ([regex]::Escape($text)) }
        $security = [IO.File]::ReadAllText((Join-Path $script:Root 'SECURITY.md'))
        $security | Should -Match 'pwsh\.runtimeconfig\.json'
    }

    It 'sets the runtime settings in one place: the launchers do not set what the file carries, and the server collector keeps the budget it computes' {
        $collector = [IO.File]::ReadAllText((Join-Path $script:Root 'package\Run-Collector.cmd'))
        $portal = [IO.File]::ReadAllText((Join-Path $script:Root 'package\Start-Portal.cmd'))
        foreach ($launcher in $collector, $portal) { $launcher | Should -Not -Match '(?im)^\s*set\s+"?DOTNET_(TieredPGO|GCgen0size)=' }
        $collector | Should -Match '(?m)^set DOTNET_GCgen0MaxBudget=0\r?$'
        $collector | Should -Match '(?m)^set DOTNET_gcServer=1\r?$'
        $portal | Should -Not -Match '(?im)^\s*set\s+"?DOTNET_'
        $entry = [IO.File]::ReadAllText((Join-Path $script:Root 'package\Invoke-ExchangeLogReport.ps1'))
        $entry | Should -Match 'DOTNET_GCgen0MaxBudget=0'
        $entry | Should -Not -Match 'DOTNET_TieredPGO|DOTNET_GCgen0size'
    }
}

Describe 'Release ZIP comparison with the tagged source' -Skip:$script:SkipReleaseZip {
    BeforeAll {
        $script:Python = (Get-Command python -ErrorAction Stop).Source
        $script:Comparer = Join-Path $script:Root '.github\scripts\compare_release_source.py'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $utf8 = [Text.UTF8Encoding]::new($false)
        $signedNames = 'Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src/Test-PackageIntegrity.ps1',
            'src/Get-ExlExchangeSettings.ps1', 'Start-Setup.ps1', 'src/Setup.Config.ps1', 'src/Setup.Model.ps1', 'src/Setup.Gui.ps1', 'PackageIntegrity.psd1'
        $script:SignedNames = $signedNames
        function Write-Bytes([string]$Path, [byte[]]$Bytes) {
            [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
            [IO.File]::WriteAllBytes($Path, $Bytes)
        }
        function Write-Text([string]$Path, [string]$Text) { Write-Bytes $Path $utf8.GetBytes($Text) }
        function Get-Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
        function Invoke-Git([string]$Repository, [string[]]$Arguments) {
            $output = & git -C $Repository -c core.autocrlf=false -c user.name=fixture -c user.email=fixture@example.invalid @Arguments 2>&1
            if ($LASTEXITCODE) { throw "git $($Arguments -join ' ') failed: $output" }
        }
        function ConvertTo-Crlf([string]$Path) { Write-Text $Path (([IO.File]::ReadAllText($Path) -replace "`r`n", "`n") -replace "`n", "`r`n") }

        $work = Join-Path $TestDrive 'release-comparison'
        $script:Work = $work
        $source = Join-Path $work 'source'
        $script:Source = $source
        [void][IO.Directory]::CreateDirectory($source)

        $archiveFolder = Join-Path $work 'powershell-archive-source'
        Write-Text (Join-Path $archiveFolder 'pwsh.exe') 'synthetic pwsh'
        Write-Text (Join-Path $archiveFolder 'System.Private.CoreLib.dll') 'synthetic runtime'
        Write-Text (Join-Path $archiveFolder 'pwsh.pdb') 'symbols removed by the builder'
        Write-Text (Join-Path $archiveFolder 'Modules\Sample\Sample.psd1') '@{ ModuleVersion = ''1.0'' }'
        # What the engine library is built with: the runtime configuration that the builder edits, the compiler and the reference assemblies of the recipe.
        . (Join-Path $script:Root 'tools\RuntimeConfiguration.ps1')
        $runtimeVectors = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'support\RuntimeConfigurationVectors.json') -Raw | ConvertFrom-Json
        $script:Declaration = $runtimeVectors.declaration
        $script:OriginalRuntimeConfiguration = [Convert]::FromBase64String($runtimeVectors.cases[0].input)
        $script:EditedRuntimeConfiguration = [byte[]](Get-RuntimeConfigurationWithProperties -Bytes $script:OriginalRuntimeConfiguration -Declaration $script:Declaration)
        Write-Bytes (Join-Path $archiveFolder 'pwsh.runtimeconfig.json') $script:OriginalRuntimeConfiguration
        $moduleAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'package\ExchangeLogReport.psm1'), [ref]$null, [ref]$null)
        foreach ($name in 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder') {
            . ([scriptblock]::Create(@($moduleAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name }, $true))[0].Extent.Text))
        }
        $recipe = Get-ExlEngineRecipe
        foreach ($name in 'Microsoft.CodeAnalysis.dll', 'Microsoft.CodeAnalysis.CSharp.dll') { Write-Text (Join-Path $archiveFolder $name) "compiler $name" }
        foreach ($name in $recipe.ReferenceNames) { Write-Text (Join-Path $archiveFolder "ref\$name.dll") "reference $name" }
        $script:PowerShellArchive = Join-Path $work 'PowerShell.zip'
        $script:PowerShellArchiveFolder = $archiveFolder
        [IO.Compression.ZipFile]::CreateFromDirectory($archiveFolder, $script:PowerShellArchive)

        $script:DllBytes = [byte[]](0x4D, 0x5A, 0x00, 0x01, 0x0A, 0x02)
        Write-Bytes (Join-Path $source 'package\lib\sqlite\Pinned.dll') $script:DllBytes
        foreach ($name in $recipe.SqliteReferenceNames) { Write-Text (Join-Path $source "package\lib\sqlite\$name.dll") "sqlite reference $name" }
        Write-Text (Join-Path $source 'lib\sqlite-tools\sqlite3.exe') 'synthetic sqlite tool'
        Write-Text (Join-Path $source 'lib\sqlite-tools\NOTICE.txt') "notice`nsecond line`n"
        $product = [ordered]@{
            name = 'ExchangeLogReport'; version = '9.9.9'
            sqliteTools = @{ executableSha256 = Get-Sha (Join-Path $source 'lib\sqlite-tools\sqlite3.exe') }
            sqliteLibraries = @{ packages = @(@{ files = @(@{ path = 'Pinned.dll'; sha256 = Get-Sha (Join-Path $source 'package\lib\sqlite\Pinned.dll') }) +
                        @($recipe.SqliteReferenceNames | ForEach-Object { @{ path = "$_.dll"; sha256 = Get-Sha (Join-Path $source "package\lib\sqlite\$_.dll") } }) }) }
            powerShell = [ordered]@{ version = '7.7.0'; dotNetRuntimeVersion = '11.0.0'; url = 'https://invalid.example/PowerShell.zip'; sha256 = Get-Sha $script:PowerShellArchive; runtimeConfiguration = $script:Declaration }
        }
        Write-Text (Join-Path $source 'product.json') ((ConvertTo-Json $product -Depth 8) + "`n")
        foreach ($name in 'LICENSE', 'SECURITY.md', 'CHANGELOG.md') { Write-Text (Join-Path $source $name) "$name text`nsecond line`n" }
        foreach ($name in $signedNames) {
            Write-Text (Join-Path $source ('package\' + $name.Replace('/', '\'))) "# $name`r`nbody`r`n`r`n# SIG # Begin signature block`r`n# c2lnbmF0dXJlQQ==`r`n# SIG # End signature block`r`n"
        }
        Write-Text (Join-Path $source 'package\src\Engine.A.cs') "class A { }`n"
        Write-Text (Join-Path $source 'package\src\Storage.B.cs') "class B { }`n"
        Write-Text (Join-Path $source 'package\config\ExchangeLogReport.config.psd1') "@{ A = 1 }`n"
        Write-Text (Join-Path $source 'package\templates\Report.template.html') "<html>`n</html>`n"
        Write-Text (Join-Path $source 'package\docs\Guide.html') "<p>guide</p>`n"
        Write-Text (Join-Path $source 'package\docs\Guide.md') "guide source`n"
        Write-Text (Join-Path $source 'package\docs\images\shot.png') 'image'
        Write-Text (Join-Path $source '.gitattributes') "package/src/Engine.*.cs -text`npackage/src/Storage.*.cs -text`n"
        & git init --quiet $source
        Invoke-Git $source @('config', 'core.autocrlf', 'false')
        Invoke-Git $source @('add', '--all')
        Invoke-Git $source @('commit', '--quiet', '-m', 'release')
        Invoke-Git $source @('tag', 'v9.9.9')

        # What the builder packs: the working tree of a machine whose core.autocrlf turns lone LF into CRLF, minus the builder exclusions.
        $package = Join-Path $work 'package-template\ExchangeLogReport-9.9.9-win-x64'
        $script:PackageTemplate = $package
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $source 'package') -Recurse -File) {
            $relative = $file.FullName.Substring((Join-Path $source 'package').Length + 1)
            if ($relative -like 'docs\*.md' -or $relative -like 'docs\images\*') { continue }
            $target = Join-Path $package $relative
            [void][IO.Directory]::CreateDirectory((Split-Path $target -Parent))
            Copy-Item -LiteralPath $file.FullName -Destination $target
        }
        foreach ($name in 'config\ExchangeLogReport.config.psd1', 'templates\Report.template.html', 'docs\Guide.html') { ConvertTo-Crlf (Join-Path $package $name) }
        foreach ($name in 'product.json', 'LICENSE', 'SECURITY.md', 'CHANGELOG.md') {
            Copy-Item -LiteralPath (Join-Path $source $name) -Destination (Join-Path $package $name)
            ConvertTo-Crlf (Join-Path $package $name)
        }
        Write-Bytes (Join-Path $package 'sqlite-tools\sqlite3.exe') ([IO.File]::ReadAllBytes((Join-Path $source 'lib\sqlite-tools\sqlite3.exe')))
        Write-Text (Join-Path $package 'sqlite-tools\NOTICE.txt') "notice`r`nsecond line`r`n"
        [IO.Compression.ZipFile]::ExtractToDirectory($script:PowerShellArchive, (Join-Path $package 'powershell'))
        Remove-Item -LiteralPath (Join-Path $package 'powershell\pwsh.pdb')
        Write-Bytes (Join-Path $package 'powershell\pwsh.runtimeconfig.json') $script:EditedRuntimeConfiguration

        # The engine library (a signed image) and its build record, as the builder would have written them for these sources, this archive and these libraries.
        $peVectors = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'support\PeStripVectors.json') -Raw | ConvertFrom-Json
        $script:SignedImage = [Convert]::FromBase64String($peVectors.vectors[0].image)
        $script:UnsignedImage = [Convert]::FromBase64String($peVectors.vectors[0].unsigned)
        function Get-HexSha([byte[]]$Bytes) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)) }
        function ConvertTo-RecordBytes($Record) { [Text.UTF8Encoding]::new($false).GetBytes((($Record | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n") }
        $engineRecord = [ordered]@{
            recordVersion = 1; assemblyName = $recipe.AssemblyName; version = '9.9.9'; unsignedSha256 = Get-HexSha $script:UnsignedImage; length = $script:UnsignedImage.Length
            moduleVersionId = '8a6b2f1e-3c4d-4e5f-9a7b-0c1d2e3f4a5b'
            compiler = [ordered]@{ name = 'Microsoft.CodeAnalysis.CSharp'; version = '5.0.0-test'
                files = @(foreach ($name in 'Microsoft.CodeAnalysis.dll', 'Microsoft.CodeAnalysis.CSharp.dll') { [ordered]@{ name = $name; sha256 = Get-HexSha ([IO.File]::ReadAllBytes((Join-Path $archiveFolder $name))) } }) }
            runtime = [ordered]@{ powerShellVersion = '7.7.0'; powerShellArchiveSha256 = (Get-Sha $script:PowerShellArchive).ToUpperInvariant(); dotNetVersion = '11.0.0'; dotNetMajor = 11 }
            options = [ordered]@{
                optimization = $recipe.Optimization; languageVersion = $recipe.LanguageVersion; documentationMode = $recipe.DocumentationMode; outputKind = $recipe.OutputKind
                platform = $recipe.Platform; deterministic = $recipe.Deterministic; allowUnsafe = $recipe.AllowUnsafe; checkOverflow = $recipe.CheckOverflow
                nullableContextOptions = $recipe.NullableContextOptions; preprocessorSymbols = @($recipe.PreprocessorSymbols); debugInformation = $recipe.DebugInformation
                encoding = $recipe.Encoding; treePathPrefix = $recipe.TreePathPrefix }
            sources = @(foreach ($name in Get-ExlOrdinalOrder -Name @(Get-ChildItem -LiteralPath (Join-Path $source 'package\src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' } | ForEach-Object Name)) {
                    [ordered]@{ path = $recipe.TreePathPrefix + $name; sha256 = Get-HexSha ([IO.File]::ReadAllBytes((Join-Path $source "package\src\$name"))) } })
            references = @(
                foreach ($name in $recipe.ReferenceNames) { [ordered]@{ path = "powershell/ref/$name.dll"; sha256 = Get-HexSha ([IO.File]::ReadAllBytes((Join-Path $archiveFolder "ref\$name.dll"))) } }
                foreach ($name in $recipe.SqliteReferenceNames) { [ordered]@{ path = "lib/sqlite/$name.dll"; sha256 = Get-HexSha ([IO.File]::ReadAllBytes((Join-Path $source "package\lib\sqlite\$name.dll"))) } })
        }
        $script:EngineRecordBytes = ConvertTo-RecordBytes $engineRecord
        Write-Bytes (Join-Path $package 'engine\ExchangeLogReport.Engine.dll') $script:SignedImage
        Write-Bytes (Join-Path $package 'engine\ExchangeLogReport.Engine.json') $script:EngineRecordBytes
        # A copy of the template's record, changed by a script block that receives it as an object, for the cases that say something else than the sources and the pins.
        function Edit-EngineRecord([string]$Folder, [scriptblock]$Change) {
            $path = Join-Path $Folder 'engine\ExchangeLogReport.Engine.json'
            $record = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($path)) | ConvertFrom-Json
            & $Change $record
            Write-Bytes $path (ConvertTo-RecordBytes $record)
        }

        function New-ReleaseZip {
            param([scriptblock]$Mutate)
            $script:FixtureNumber++
            $copy = Join-Path $script:Work ('copy-{0}' -f $script:FixtureNumber)
            Copy-Item -LiteralPath (Split-Path $script:PackageTemplate -Parent) -Destination $copy -Recurse
            $folder = Join-Path $copy 'ExchangeLogReport-9.9.9-win-x64'
            if ($Mutate) { & $Mutate $folder }
            $zip = Join-Path $script:Work ('release-{0}.zip' -f $script:FixtureNumber)
            [IO.Compression.ZipFile]::CreateFromDirectory($folder, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
            $zip
        }
        function Invoke-Comparison([string]$Zip, [string]$SourcePath = $script:Source) {
            $output = & $script:Python $script:Comparer --zip $Zip --source $SourcePath --tag v9.9.9 --powershell-archive $script:PowerShellArchive 2>&1 | Out-String
            [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
        }
    }

    It 'accepts the exact tagged source and pinned binaries, with the builder line-ending conversion' {
        $result = Invoke-Comparison (New-ReleaseZip)
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $report = ($result.Output -split "`r?`n" | Where-Object { $_ -like '{*' } | Select-Object -First 1) | ConvertFrom-Json
        $report.line_ending_conversions | Should -BeGreaterThan 0
        $report.from_powershell_archive | Should -Be (@(Get-ChildItem -LiteralPath $script:PowerShellArchiveFolder -Recurse -File | Where-Object Extension -NE '.pdb').Count)
        $report.engine.engine_digest | Should -BeExactly (Get-HexSha ([Text.Encoding]::ASCII.GetBytes("$((Get-HexSha $script:UnsignedImage).ToLowerInvariant())`n$((Get-HexSha $script:EngineRecordBytes).ToLowerInvariant())`n"))).ToLowerInvariant()
        $report.engine.unsigned_sha256 | Should -BeExactly (Get-HexSha $script:UnsignedImage).ToLowerInvariant()
        $result.Output | Should -Not -Match 'FAILED'
    }

    It 'refuses a modified file of the repository' {
        $zip = New-ReleaseZip { param($folder) Add-Content -LiteralPath (Join-Path $folder 'templates\Report.template.html') -Value '<script>evil()</script>' }
        $result = Invoke-Comparison $zip
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'File differs from the tag: templates/Report.template.html'
    }

    It 'refuses a file that is in neither the tag nor the pins' {
        foreach ($mutation in @(
                { param($folder) Write-Text (Join-Path $folder 'extra.txt') 'x' },
                { param($folder) Write-Text (Join-Path $folder 'powershell\evil.dll') 'x' },
                { param($folder) Write-Text (Join-Path $folder 'docs\Guide.md') 'guide source' },
                { param($folder) Write-Text (Join-Path $folder 'lib\sqlite\Unpinned.dll') 'x' },
                { param($folder) Write-Text (Join-Path $folder 'powershell\pwsh.pdb') 'symbols' })) {
            $result = Invoke-Comparison (New-ReleaseZip $mutation)
            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'in neither the tag nor the pins'
        }
    }

    It 'refuses a missing file' {
        $result = Invoke-Comparison (New-ReleaseZip { param($folder) Remove-Item -LiteralPath (Join-Path $folder 'docs\Guide.html') })
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'missing from the ZIP: docs/Guide.html'
    }

    It 'refuses a modified third-party binary' {
        foreach ($case in @(
                @{ Path = 'powershell\pwsh.exe'; Expected = 'powershell/pwsh.exe' },
                @{ Path = 'sqlite-tools\sqlite3.exe'; Expected = 'sqlite-tools/sqlite3.exe' },
                @{ Path = 'lib\sqlite\Pinned.dll'; Expected = 'lib/sqlite/Pinned.dll' })) {
            $script:Relative = $case.Path
            $result = Invoke-Comparison (New-ReleaseZip { param($folder) [IO.File]::AppendAllText((Join-Path $folder $script:Relative), 'tampered') })
            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match ('differs from its pin: ' + [regex]::Escape($case.Expected))
        }
    }

    It 'treats a file that must keep its bytes as exact, however its line endings look' {
        $result = Invoke-Comparison (New-ReleaseZip { param($folder) ConvertTo-Crlf (Join-Path $folder 'src\Engine.A.cs') })
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'File differs from the tag: src/Engine.A.cs'
    }

    It 'allows only the Authenticode signature block to differ in a signed file and in the manifest' {
        foreach ($name in $script:SignedNames) {
            $relative = $name.Replace('/', '\')
            $script:Relative = $relative
            $resigned = New-ReleaseZip { param($folder)
                $path = Join-Path $folder $script:Relative
                Write-Text $path (([IO.File]::ReadAllText($path)).Replace('# c2lnbmF0dXJlQQ==', '# c2lnbmF0dXJlQg=='))
            }
            $result = Invoke-Comparison $resigned
            $result.ExitCode | Should -Be 0 -Because "$name $($result.Output)"
            $result.Output | Should -Match ([regex]::Escape($name))

            $tampered = New-ReleaseZip { param($folder)
                $path = Join-Path $folder $script:Relative
                Write-Text $path (([IO.File]::ReadAllText($path)).Replace('body', 'body; Invoke-Evil'))
            }
            $result = Invoke-Comparison $tampered
            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'before the signature block differs'
        }
        $unsigned = New-ReleaseZip { param($folder) Write-Text (Join-Path $folder 'Database-Storage.ps1') "# Database-Storage.ps1`r`nbody`r`n" }
        $result = Invoke-Comparison $unsigned
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'carries no Authenticode signature block'
    }

    It 'accepts only a well-formed signature block: nothing after it, nothing but signature data inside it, and on its own line' {
        $path = 'Invoke-ExchangeLogReport.ps1'
        $cases = @(
            @{ Mutate = { param($text) $text + "Invoke-Evil`r`n" }; Expected = 'text after the signature block' },
            @{ Mutate = { param($text) $text.Replace('# c2lnbmF0dXJlQQ==', '# not base64 data!') }; Expected = 'not signature data' },
            @{ Mutate = { param($text) $text.Replace("# SIG # End signature block`r`n", '') }; Expected = 'not terminated' },
            @{ Mutate = { param($text) $text.Replace("`r`n`r`n# SIG # Begin signature block", '; x # SIG # Begin signature block') }; Expected = 'does not start on its own line' })
        foreach ($case in $cases) {
            $script:Case = $case
            $zip = New-ReleaseZip { param($folder)
                $file = Join-Path $folder 'Invoke-ExchangeLogReport.ps1'
                Write-Text $file (& $script:Case.Mutate ([IO.File]::ReadAllText($file)))
            }
            $result = Invoke-Comparison $zip
            $result.ExitCode | Should -Not -Be 0 -Because $case.Expected
            $result.Output | Should -Match ([regex]::Escape($case.Expected))
        }
    }

    It 'refuses a source folder that is not the exact tag' {
        $moved = Join-Path $script:Work 'moved-source'
        & git clone --quiet $script:Source $moved 2>&1 | Out-Null
        Write-Text (Join-Path $moved 'SECURITY.md') "changed`n"
        Invoke-Git $moved @('add', '--all')
        Invoke-Git $moved @('commit', '--quiet', '-m', 'after the tag')
        & git -C $moved fetch --quiet --tags 2>&1 | Out-Null
        $result = Invoke-Comparison (New-ReleaseZip) $moved
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'not the exact tag'
    }

    It 'accepts the one edit that the builder makes to the PowerShell archive, and no other state of pwsh.runtimeconfig.json' {
        foreach ($case in @(
                @{ Name = 'the file of the archive, without the edit'; Mutate = { param($folder) Write-Bytes (Join-Path $folder 'powershell\pwsh.runtimeconfig.json') $script:OriginalRuntimeConfiguration } }
                @{ Name = 'the edit with another value'; Mutate = { param($folder) $path = Join-Path $folder 'powershell\pwsh.runtimeconfig.json'; Write-Bytes $path ([Text.Encoding]::UTF8.GetBytes(([Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($path))).Replace('33554432', '67108864'))) } }
                @{ Name = 'the edit and one more property'; Mutate = { param($folder) $path = Join-Path $folder 'powershell\pwsh.runtimeconfig.json'; Write-Bytes $path ([Text.Encoding]::UTF8.GetBytes(([Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($path))).Replace('"configProperties": {', "`"configProperties`": {`r`n      `"System.Extra`": true,"))) } }
                @{ Name = 'the edit with the line endings changed'; Mutate = { param($folder) $path = Join-Path $folder 'powershell\pwsh.runtimeconfig.json'; Write-Bytes $path ([Text.Encoding]::UTF8.GetBytes(([Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($path))).Replace("`r`n", "`n"))) } }
            )) {
            $result = Invoke-Comparison (New-ReleaseZip $case.Mutate)
            $result.ExitCode | Should -Not -Be 0 -Because $case.Name
            $result.Output | Should -Match 'Third-party binary differs from its pin: powershell/pwsh\.runtimeconfig\.json' -Because $case.Name
        }
        (Invoke-Comparison (New-ReleaseZip)).ExitCode | Should -Be 0
    }

    It 'refuses a product.json whose declared edit is not the one it knows' {
        $script:Declared = $null
        foreach ($case in @(
                @{ Name = 'another file'; Change = { param($d) $d.file = 'pwsh.deps.json' } }
                @{ Name = 'another anchor'; Change = { param($d) $d.anchor = '"runtimeOptions": {' } }
                @{ Name = 'no property'; Change = { param($d) $d.properties = @() } }
                @{ Name = 'a property that is declared twice'; Change = { param($d) $d.properties = @($d.properties) + @($d.properties[0]) } }
                @{ Name = 'a value that is not a boolean or a whole number'; Change = { param($d) $d.properties[0].value = 'no' } }
                @{ Name = 'a field that it does not know'; Change = { param($d) $d | Add-Member -NotePropertyName extra -NotePropertyValue 1 } }
            )) {
            $moved = Join-Path $script:Work ('declared-' + ($case.Name -replace '\W', ''))
            & git clone --quiet $script:Source $moved 2>&1 | Out-Null
            $product = Get-Content -LiteralPath (Join-Path $moved 'product.json') -Raw | ConvertFrom-Json
            & $case.Change $product.powerShell.runtimeConfiguration
            Write-Text (Join-Path $moved 'product.json') ((ConvertTo-Json $product -Depth 8) + "`n")
            Invoke-Git $moved @('add', '--all')
            Invoke-Git $moved @('commit', '--quiet', '-m', 'declaration')
            Invoke-Git $moved @('tag', '-f', 'v9.9.9')
            $result = Invoke-Comparison (New-ReleaseZip) $moved
            $result.ExitCode | Should -Not -Be 0 -Because $case.Name
            $result.Output | Should -Match 'powerShell.runtimeConfiguration is not valid' -Because $case.Name
        }
    }

    It 'compares the engine library, signed, with its build record, the tag, the pinned archive and the pinned libraries, and reports the digest that the rebuild must reproduce' {
        $result = Invoke-Comparison (New-ReleaseZip)
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $report = ($result.Output -split "`r?`n" | Where-Object { $_ -like '{*' } | Select-Object -First 1) | ConvertFrom-Json
        $report.engine.signed_sha256 | Should -BeExactly (Get-HexSha $script:SignedImage).ToLowerInvariant()
        $report.engine.unsigned_sha256 | Should -Not -BeExactly $report.engine.signed_sha256
        $report.engine.record_sha256 | Should -BeExactly (Get-HexSha $script:EngineRecordBytes).ToLowerInvariant()
        $report.engine.sources | Should -Be 2
    }

    It 'accepts an engine library that was signed again: only its Authenticode data may differ' {
        $resigned = New-ReleaseZip { param($folder)
            $path = Join-Path $folder 'engine\ExchangeLogReport.Engine.dll'
            $bytes = [byte[]]$script:SignedImage.Clone()
            for ($i = $bytes.Length - 8; $i -lt $bytes.Length; $i++) { $bytes[$i] = 0x5A }
            Write-Bytes $path $bytes
        }
        $result = Invoke-Comparison $resigned
        $result.ExitCode | Should -Be 0 -Because $result.Output
    }

    It 'refuses an engine library that is missing, unsigned, malformed or not the image of its record' {
        foreach ($case in @(
                @{ Expected = 'missing from the ZIP: engine/ExchangeLogReport.Engine.dll'; Mutate = { param($folder) Remove-Item -LiteralPath (Join-Path $folder 'engine\ExchangeLogReport.Engine.dll') } }
                @{ Expected = 'missing from the ZIP: engine/ExchangeLogReport.Engine.json'; Mutate = { param($folder) Remove-Item -LiteralPath (Join-Path $folder 'engine\ExchangeLogReport.Engine.json') } }
                @{ Expected = 'in neither the tag nor the pins: engine/Other.dll'; Mutate = { param($folder) Write-Text (Join-Path $folder 'engine\Other.dll') 'x' } }
                @{ Expected = 'carries no Authenticode signature'; Mutate = { param($folder) Write-Bytes (Join-Path $folder 'engine\ExchangeLogReport.Engine.dll') $script:UnsignedImage } }
                @{ Expected = 'not a well-formed image'; Mutate = { param($folder) Write-Bytes (Join-Path $folder 'engine\ExchangeLogReport.Engine.dll') ([byte[]]($script:SignedImage + [byte[]](0, 0, 0, 0, 0, 0, 0, 0))) } }
                @{ Expected = 'not a well-formed image'; Mutate = { param($folder) Write-Bytes (Join-Path $folder 'engine\ExchangeLogReport.Engine.dll') ([byte[]](1..2000 | ForEach-Object { $_ % 251 })) } }
                @{ Expected = 'not the image that its build record describes'; Mutate = { param($folder) $b = [byte[]]$script:SignedImage.Clone(); $b[300] = $b[300] -bxor 1; Write-Bytes (Join-Path $folder 'engine\ExchangeLogReport.Engine.dll') $b } }
            )) {
            $result = Invoke-Comparison (New-ReleaseZip $case.Mutate)
            $result.ExitCode | Should -Not -Be 0 -Because $case.Expected
            $result.Output | Should -Match ([regex]::Escape($case.Expected))
        }
    }

    It 'refuses a build record that does not describe the tag, the pinned archive and the pinned libraries: <Name>' -ForEach @(
        @{ Name = 'a record that is not JSON'; Expected = 'not UTF-8 JSON'; Change = $null }
        @{ Name = 'a record of another version'; Expected = 'is for version'; Change = { param($r) $r.version = '9.9.8' } }
        @{ Name = 'a record of another assembly'; Expected = 'not a record of the engine assembly'; Change = { param($r) $r.assemblyName = 'Other' } }
        @{ Name = 'another length'; Expected = 'not the image that its build record describes'; Change = { param($r) $r.length = $r.length + 8 } }
        @{ Name = 'another image hash'; Expected = 'not the image that its build record describes'; Change = { param($r) $r.unsignedSha256 = ('AB' * 32) } }
        @{ Name = 'a source whose hash is not the file at the tag'; Expected = 'The source Engine.A.cs of the engine build record is not the file at the tag'; Change = { param($r) $r.sources[0].sha256 = ('CD' * 32) } }
        @{ Name = 'a tagged source that is missing from the record'; Expected = 'not the engine sources of the tag \(missing: Storage.B.cs'; Change = { param($r) $r.sources = @($r.sources[0]) } }
        @{ Name = 'a source that is not at the tag'; Expected = 'not at the tag: Engine.Z.cs'; Change = { param($r) $r.sources = @($r.sources[0], [pscustomobject]@{ path = 'src/Engine.Z.cs'; sha256 = ('EF' * 32) }, $r.sources[1]) } }
        @{ Name = 'sources that are not in ordinal order'; Expected = 'not in ordinal order'; Change = { param($r) $r.sources = @($r.sources[1], $r.sources[0]) } }
        @{ Name = 'another optimization'; Expected = 'options of the engine build record are not the options of the recipe'; Change = { param($r) $r.options.optimization = 'Debug' } }
        @{ Name = 'another language version'; Expected = 'not the options of the recipe'; Change = { param($r) $r.options.languageVersion = 13 } }
        @{ Name = 'a preprocessor symbol'; Expected = 'not the options of the recipe'; Change = { param($r) $r.options.preprocessorSymbols = @('DEBUG') } }
        @{ Name = 'a compiler file that is not the one of the archive'; Expected = 'compiler file Microsoft.CodeAnalysis.CSharp.dll .* is not the file of the pinned PowerShell archive'; Change = { param($r) $r.compiler.files[1].sha256 = ('12' * 32) } }
        @{ Name = 'a reference that is not the one of the archive'; Expected = 'reference powershell/ref/System.Runtime.dll of the engine build record is not the pinned file'; Change = { param($r) ($r.references | Where-Object path -EQ 'powershell/ref/System.Runtime.dll').sha256 = ('34' * 32) } }
        @{ Name = 'a SQLite reference that is not the pinned one'; Expected = 'reference lib/sqlite/Microsoft.Data.Sqlite.dll of the engine build record is not the pinned file'; Change = { param($r) ($r.references | Where-Object path -EQ 'lib/sqlite/Microsoft.Data.Sqlite.dll').sha256 = ('56' * 32) } }
        @{ Name = 'a reference that the recipe does not have'; Expected = 'not the references of the recipe'; Change = { param($r) $r.references = @($r.references) + @([pscustomobject]@{ path = 'powershell/ref/System.Xml.dll'; sha256 = ('78' * 32) }) } }
        @{ Name = 'a reference that is missing'; Expected = 'not the references of the recipe'; Change = { param($r) $r.references = @($r.references | Select-Object -Skip 1) } }
        @{ Name = 'another PowerShell archive'; Expected = 'does not name the PowerShell archive that product.json pins'; Change = { param($r) $r.runtime.powerShellArchiveSha256 = ('9A' * 32) } }
        @{ Name = 'another .NET major'; Expected = 'not the one product.json pins'; Change = { param($r) $r.runtime.dotNetMajor = 10 } }
        @{ Name = 'a field that the record does not have'; Expected = 'does not have the expected fields'; Change = { param($r) $r | Add-Member -NotePropertyName extra -NotePropertyValue 1 } }
    ) {
        $script:Mutation = $Change
        $zip = New-ReleaseZip { param($folder)
            if ($null -eq $script:Mutation) { Write-Text (Join-Path $folder 'engine\ExchangeLogReport.Engine.json') 'not json' } else { Edit-EngineRecord $folder $script:Mutation }
        }
        $result = Invoke-Comparison $zip
        $result.ExitCode | Should -Not -Be 0 -Because $Name
        $result.Output | Should -Match $Expected
    }

    It 'refuses an engine source that does not keep its bytes on every checkout' {
        $moved = Join-Path $script:Work 'text-attribute'
        & git clone --quiet $script:Source $moved 2>&1 | Out-Null
        Write-Text (Join-Path $moved '.gitattributes') "package/src/Engine.*.cs -text`n"
        Invoke-Git $moved @('add', '--all')
        Invoke-Git $moved @('commit', '--quiet', '-m', 'text attribute')
        Invoke-Git $moved @('tag', '-f', 'v9.9.9')
        $result = Invoke-Comparison (New-ReleaseZip) $moved
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'must have text unset in \.gitattributes'
    }

    It 'keeps the builder rules it mirrors in step with Build-Standalone.ps1' {
        $text = [IO.File]::ReadAllText($script:Comparer)
        $folders = [regex]::Match($text, 'BUILDER_EXCLUDED_TOP_FOLDERS = \(([^)]*)\)').Groups[1].Value
        $builderFolders = [regex]::Match($script:BuilderText, "-not \(\`$top -cin @\(([^)]*)\)\)").Groups[1].Value
        (($folders -split ',' | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ }) -join ',') |
            Should -BeExactly (($builderFolders -split ',' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ }) -join ',')
        foreach ($name in 'product.json', 'LICENSE', 'SECURITY.md', 'CHANGELOG.md') { $text | Should -Match ('"' + [regex]::Escape($name) + '"') }
        $script:BuilderText | Should -Match "-clike 'docs\\\*\.md'"
        $script:BuilderText | Should -Match "-clike 'docs\\images\\\*'"
        $script:BuilderText | Should -Match "'lib\\sqlite-tools\\NOTICE\.txt'"
        $signed = [regex]::Match($script:BuilderText, '\$signedScripts = @\(([^)]*)\)').Groups[1].Value
        foreach ($name in $script:SignedNames | Where-Object { $_ -ne 'PackageIntegrity.psd1' }) { $signed | Should -Match ([regex]::Escape($name.Replace('/', '\'))) }
    }
}

Describe 'The two implementations of the strip and of the runtime configuration edit' -Skip:$script:SkipReleaseZip {
    # PowerShell (the module and tools\RuntimeConfiguration.ps1) and Python (the comparison script) implement the same two functions, on the same vectors.
    BeforeAll {
        $script:Python = (Get-Command python -ErrorAction Stop).Source
        $script:Comparer = Join-Path $script:Root '.github\scripts\compare_release_source.py'
        . (Join-Path $script:Root 'tools\RuntimeConfiguration.ps1')
        $moduleAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'package\ExchangeLogReport.psm1'), [ref]$null, [ref]$null)
        $script:EngineLibraryFile = 'engine\ExchangeLogReport.Engine.dll'
        foreach ($name in 'Get-ExlImageWithoutSignature', 'Get-ExlEngineRecipe') {
            . ([scriptblock]::Create(@($moduleAst.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name }, $true))[0].Extent.Text))
        }
        $script:PeVectorsFile = Join-Path $PSScriptRoot 'support\PeStripVectors.json'
        $script:RuntimeVectorsFile = Join-Path $PSScriptRoot 'support\RuntimeConfigurationVectors.json'
        $script:Harness = Join-Path $TestDrive 'harness.py'
        [IO.File]::WriteAllText($script:Harness, @'
import base64, importlib.util, json, sys
spec = importlib.util.spec_from_file_location("compare_release_source", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
mode, vectors = sys.argv[2], json.load(open(sys.argv[3], encoding="utf-8"))
out = []
if mode == "strip":
    for item in vectors["vectors"]:
        try:
            image, signed = module.strip_authenticode(base64.b64decode(item["image"]))
            out.append({"name": item["name"], "error": None, "unsigned": base64.b64encode(image).decode(), "signed": signed})
        except module.Mismatch as error:
            out.append({"name": item["name"], "error": str(error)})
elif mode == "runtime":
    declaration = module.runtime_configuration_declaration({"powerShell": {"runtimeConfiguration": vectors["declaration"]}})
    for item in vectors["cases"]:
        try:
            out.append({"name": item["name"], "error": None, "edited": base64.b64encode(module.edit_runtime_configuration(base64.b64decode(item["input"]), declaration)).decode()})
        except module.Mismatch as error:
            out.append({"name": item["name"], "error": str(error)})
elif mode == "constants":
    out = {"options": module.ENGINE_OPTIONS, "references": list(module.ENGINE_REFERENCE_NAMES), "sqlite": list(module.ENGINE_SQLITE_REFERENCES), "assembly": module.ENGINE_ASSEMBLY_NAME,
           "patterns": list(module.ENGINE_SOURCE_PATTERNS), "compiler": list(module.ENGINE_COMPILER_FILES)}
print(json.dumps(out))
'@)
        function Invoke-Harness([string]$Mode, [string]$Vectors) {
            $output = & $script:Python -I $script:Harness $script:Comparer $Mode $Vectors 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "The Python harness failed: $output" }
            $output | ConvertFrom-Json
        }
    }

    It 'cuts the Authenticode data of an image the same way in both, and refuses the same images' {
        $vectors = (Get-Content -LiteralPath $script:PeVectorsFile -Raw | ConvertFrom-Json).vectors
        $vectors.Count | Should -BeGreaterThan 20
        $python = @(Invoke-Harness 'strip' $script:PeVectorsFile)
        $python.Count | Should -Be $vectors.Count
        for ($i = 0; $i -lt $vectors.Count; $i++) {
            $vector = $vectors[$i]
            $python[$i].name | Should -BeExactly $vector.name
            $powerShell = try { Get-ExlImageWithoutSignature -Image ([Convert]::FromBase64String($vector.image)) } catch { $_.Exception.Message }
            if ($vector.PSObject.Properties['unsigned']) {
                $powerShell.Signed | Should -Be $vector.signed -Because $vector.name
                [Convert]::ToBase64String($powerShell.Image) | Should -BeExactly $vector.unsigned -Because $vector.name
                $python[$i].error | Should -BeNullOrEmpty -Because $vector.name
                $python[$i].signed | Should -Be $vector.signed -Because $vector.name
                $python[$i].unsigned | Should -BeExactly $vector.unsigned -Because $vector.name
            }
            else {
                $powerShell | Should -BeLike '*is not a well-formed image*' -Because $vector.name
                $python[$i].error | Should -BeLike '*is not a well-formed image*' -Because $vector.name
            }
        }
    }

    It 'inserts the declared runtime properties the same way in both, and refuses the same files' {
        $vectors = Get-Content -LiteralPath $script:RuntimeVectorsFile -Raw | ConvertFrom-Json
        $python = @(Invoke-Harness 'runtime' $script:RuntimeVectorsFile)
        $python.Count | Should -Be $vectors.cases.Count
        for ($i = 0; $i -lt $vectors.cases.Count; $i++) {
            $case = $vectors.cases[$i]
            $powerShell = $null; $failure = $null
            try { $powerShell = [Convert]::ToBase64String([byte[]](Get-RuntimeConfigurationWithProperties -Bytes ([Convert]::FromBase64String($case.input)) -Declaration $vectors.declaration)) } catch { $failure = $_.Exception.Message }
            if ($case.PSObject.Properties['expected']) {
                $failure | Should -BeNullOrEmpty -Because $case.name
                $powerShell | Should -BeExactly $case.expected -Because $case.name
                $python[$i].error | Should -BeNullOrEmpty -Because $case.name
                $python[$i].edited | Should -BeExactly $case.expected -Because $case.name
            }
            else {
                $failure | Should -BeLike "*$($case.refused)*" -Because $case.name
                $python[$i].error | Should -BeLike "*$($case.refused)*" -Because $case.name
            }
        }
    }

    It 'makes the edit that product.json declares on the runtime configuration of the pinned archive, in both implementations, with the three declared lines' {
        $product = Get-Content -LiteralPath (Join-Path $script:Root 'product.json') -Raw | ConvertFrom-Json
        { Assert-RuntimeConfigurationDeclaration $product.powerShell.runtimeConfiguration } | Should -Not -Throw
        @($product.powerShell.runtimeConfiguration.properties | ForEach-Object { '{0}={1}' -f $_.name, $_.value.ToString().ToLowerInvariant() }) |
            Should -Be @('System.Runtime.TieredPGO=false', 'System.GC.Gen0MaxBudget=33554432', 'System.StartupHookProvider.IsSupported=false')
        $archive = Join-Path $script:Root ".cache\PowerShell-$($product.powerShell.version)-win-x64.zip"
        if (-not (Test-Path -LiteralPath $archive)) { Set-ItResult -Skipped -Because 'the pinned PowerShell archive is not in .cache of this tree'; return }
        (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash | Should -BeExactly $product.powerShell.sha256.ToUpperInvariant()
        $member = Get-ArchiveMemberBytes -Archive $archive -Name 'pwsh.runtimeconfig.json'
        $edited = [byte[]](Get-RuntimeConfigurationWithProperties -Bytes $member -Declaration $product.powerShell.runtimeConfiguration)
        $text = [Text.Encoding]::UTF8.GetString($edited)
        $text | Should -Match '(?s)"configProperties": \{\r\n      "System\.Runtime\.TieredPGO": false,\r\n      "System\.GC\.Gen0MaxBudget": 33554432,\r\n      "System\.StartupHookProvider\.IsSupported": false,\r\n      "'
        $edited.Length | Should -Be ($member.Length + ($text.Length - [Text.Encoding]::UTF8.GetString($member).Length))
        $script = Join-Path $TestDrive 'archive-edit.py'
        [IO.File]::WriteAllText($script, @'
import importlib.util, json, sys, zipfile, hashlib
spec = importlib.util.spec_from_file_location("compare_release_source", sys.argv[1]); module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
product = json.load(open(sys.argv[2], encoding="utf-8-sig"))
with zipfile.ZipFile(sys.argv[3]) as archive:
    edited = module.edit_runtime_configuration(archive.read("pwsh.runtimeconfig.json"), module.runtime_configuration_declaration(product))
print(hashlib.sha256(edited).hexdigest())
'@)
        (& $script:Python -I $script $script:Comparer (Join-Path $script:Root 'product.json') $archive 2>&1 | Out-String).Trim() | Should -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($edited)).ToLowerInvariant())
    }

    It 'holds in the comparison script the recipe that the module compiles with: the options, the references, the sources and the compiler files' {
        $recipe = Get-ExlEngineRecipe
        $constants = Invoke-Harness 'constants' $script:PeVectorsFile
        $constants.assembly | Should -BeExactly $recipe.AssemblyName
        @($constants.references) | Should -Be @($recipe.ReferenceNames)
        @($constants.sqlite) | Should -Be @($recipe.SqliteReferenceNames)
        @($constants.patterns) | Should -Be @($recipe.SourcePatterns)
        @($constants.compiler) | Should -Be @('Microsoft.CodeAnalysis.dll', 'Microsoft.CodeAnalysis.CSharp.dll')
        $options = $constants.options
        $options.optimization | Should -BeExactly $recipe.Optimization
        $options.languageVersion | Should -Be $recipe.LanguageVersion
        $options.documentationMode | Should -BeExactly $recipe.DocumentationMode
        $options.outputKind | Should -BeExactly $recipe.OutputKind
        $options.platform | Should -BeExactly $recipe.Platform
        $options.deterministic | Should -Be $recipe.Deterministic
        $options.allowUnsafe | Should -Be $recipe.AllowUnsafe
        $options.checkOverflow | Should -Be $recipe.CheckOverflow
        $options.nullableContextOptions | Should -BeExactly $recipe.NullableContextOptions
        @($options.preprocessorSymbols).Count | Should -Be @($recipe.PreprocessorSymbols).Count
        $options.debugInformation | Should -BeExactly $recipe.DebugInformation
        $options.encoding | Should -BeExactly $recipe.Encoding
        $options.treePathPrefix | Should -BeExactly $recipe.TreePathPrefix
        # The record that the build tool writes has these keys and no others.
        $tool = [IO.File]::ReadAllText((Join-Path $script:Root 'tools\Build-Engine.ps1'))
        foreach ($key in 'recordVersion', 'assemblyName', 'version', 'unsignedSha256', 'length', 'moduleVersionId', 'compiler', 'runtime', 'options', 'sources', 'references',
            'powerShellVersion', 'powerShellArchiveSha256', 'dotNetVersion', 'dotNetMajor') { $tool | Should -Match ("(?m)\b$key\s*=") }
    }
}

Describe 'Attestation workflow: source comparison and SBOM' {
    BeforeAll {
        $script:Attest = [IO.File]::ReadAllText((Join-Path $script:Root '.github\workflows\attest-release.yml')) -replace "`r`n", "`n"
        $split = $script:Attest.IndexOf("`n  attest:`n")
        $rebuildAt = $script:Attest.IndexOf('  # The rebuild job:')
        $script:CompareJob = $script:Attest.Substring(0, $rebuildAt)
        $script:RebuildJob = $script:Attest.Substring($rebuildAt, $split - $rebuildAt)
        $script:AttestJob = $script:Attest.Substring($split)
    }

    It 'compares the ZIPs with the tag in a separate read-only job with no secret, no token right and no build' {
        $script:CompareJob | Should -Match '(?m)^  compare:$'
        $script:CompareJob | Should -Match '(?ms)^    permissions:\n      contents: read\n    outputs:'
        $script:CompareJob | Should -Not -Match 'id-token|attestations:|actions/attest|contents: write|secrets\.|npm|dotnet'
        $script:CompareJob | Should -Match 'compare_release_source\.py'
        $script:CompareJob | Should -Match '--tag "\$RELEASE_TAG"'
        $script:CompareJob | Should -Match 'git -C tagged-source rev-parse HEAD'
        @([regex]::Matches($script:CompareJob, 'uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262')).Count | Should -Be 2
        @([regex]::Matches($script:CompareJob, 'persist-credentials: false')).Count | Should -Be 2
        $script:CompareJob | Should -Match 'ref: \$\{\{ github\.sha \}\}'
        $script:CompareJob | Should -Match 'sparse-checkout: \.github/scripts/compare_release_source\.py'
        $script:CompareJob | Should -Match 'ref: refs/tags/\$\{\{ github\.event\.release\.tag_name \|\| inputs\.tag \}\}'
        $script:CompareJob | Should -Not -Match 'curl|raw\.githubusercontent'
        $script:CompareJob | Should -Match 'time\.sleep\(5 \* 2 \*\* attempt\)'
    }

    It 'lets the attest job run only after the comparison, with nothing of the repository run in it, and re-checks what was compared' {
        $script:AttestJob | Should -Match '(?m)^    needs: \[compare, rebuild\]$'
        $script:AttestJob | Should -Match '(?m)^      id-token: write$'
        $script:AttestJob | Should -Not -Match 'uses: actions/checkout|compare_release_source|workflow-source|tagged-source|sparse-checkout|actions/download-artifact'
        $script:AttestJob | Should -Match 'COMPARED_COMMIT: \$\{\{ needs\.compare\.outputs\.commit \}\}'
        $script:AttestJob | Should -Match 'COMPARED_ZIPS: \$\{\{ needs\.compare\.outputs\.zips \}\}'
        $script:AttestJob | Should -Match 'The commit of the release tag is not the commit that was compared with the ZIPs'
        $script:AttestJob | Should -Match 'The ZIP bytes to attest are not the bytes that were compared with the tagged source'
        $compared = $script:AttestJob.IndexOf('is not the commit that was compared')
        $zipAttestation = $script:AttestJob.IndexOf('name: Generate attestation for the verified distributed ZIP bytes')
        $compared | Should -BeGreaterThan -1
        $compared | Should -BeLessThan $zipAttestation
        $script:AttestJob.IndexOf('name: Generate attestation for the verified distributed ZIP bytes') | Should -BeLessThan $script:AttestJob.IndexOf('name: Generate attestation for the verified SPDX SBOM')
    }

    It 'says in the run summary that a failed release is published and not attested, and what to do' {
        foreach ($job in $script:CompareJob, $script:RebuildJob, $script:AttestJob) {
            $job | Should -Match "if: \$\{\{ failure\(\) \}\}"
            $job | Should -Match 'published but NOT attested'
            $job | Should -Match 'run it manually from the default branch with the exact tag'
            $job | Should -Match 'treat the release as suspect'
        }
        $agents = [IO.File]::ReadAllText((Join-Path $script:Root 'AGENTS.md'))
        $agents | Should -Match 'separate read-only job'
        $agents | Should -Match 'published but not attested'
    }

    It 'rebuilds the engine library in a separate read-only job that holds no secret, no identity token and no attestation right, and whose only output is one digest' {
        $script:RebuildJob | Should -Match '(?m)^  rebuild:$'
        $script:RebuildJob | Should -Match '(?ms)^    runs-on: windows-2022\n    timeout-minutes: 30\n    permissions:\n      contents: read\n    outputs:\n      engine_digest: \$\{\{ steps\.rebuild\.outputs\.engine_digest \}\}\n    steps:'
        $script:RebuildJob | Should -Not -Match 'id-token|attestations:|actions/attest|contents: write|secrets\.|GH_TOKEN|github\.token|npm|dotnet build|gh release|gh api'
        @([regex]::Matches($script:RebuildJob, '(?m)^    permissions:$')).Count | Should -Be 1
        @([regex]::Matches($script:RebuildJob, '(?m)^      [a-z_]+: \$\{\{ steps\.')).Count | Should -Be 1
        @([regex]::Matches($script:RebuildJob, 'uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262')).Count | Should -Be 2
        @([regex]::Matches($script:RebuildJob, 'uses: ')).Count | Should -Be 2
        @([regex]::Matches($script:RebuildJob, 'persist-credentials: false')).Count | Should -Be 2
        $script:RebuildJob | Should -Match 'ref: \$\{\{ github\.sha \}\}'
        $script:RebuildJob | Should -Match 'ref: refs/tags/\$\{\{ github\.event\.release\.tag_name \|\| inputs\.tag \}\}'
        $script:RebuildJob | Should -Match '(?m)^          sparse-checkout: \|\n            tools/Build-Engine\.ps1\n            tools/RuntimeConfiguration\.ps1\n          sparse-checkout-cone-mode: false$'
        $script:RebuildJob | Should -Match 'github\.event_name == .workflow_dispatch. && github\.ref == format\(.refs/heads/\{0\}., github\.event\.repository\.default_branch\)'
        $script:RebuildJob | Should -Match "github\.repository == 'Nico77600/ExchangeLogReport'"
    }

    It 'runs the code of the tag only in the rebuild job, and runs it in a process of its own with an empty environment, under the pinned PowerShell, with the tool of this workflow''s commit' {
        # The tool takes the recipe from the module of the tagged package: that is code of the tag. No other job may run a build, a PowerShell or a package script.
        foreach ($job in $script:CompareJob, $script:AttestJob) {
            $job | Should -Not -Match 'Build-Engine|RuntimeConfiguration|Invoke-WebRequest|Expand-Archive|ProcessStartInfo|Start-Process|shell: pwsh|dotnet|msbuild'
        }
        $script:CompareJob | Should -Match 'workflow-source/\.github/scripts/compare_release_source\.py'
        $script:RebuildJob | Should -Match "Join-Path \`$workspace 'workflow-source/tools/Build-Engine\.ps1'"
        $script:RebuildJob | Should -Match "'-ProductFile', \(Join-Path \`$workspace 'tagged-source/product\.json'\)"
        $script:RebuildJob | Should -Match '\$start\.Environment\.Clear\(\)'
        $script:RebuildJob | Should -Not -Match 'GITHUB_TOKEN|ACTIONS_ID_TOKEN|ACTIONS_RUNTIME_TOKEN|\$env:GITHUB_(ENV|PATH)'
        $script:RebuildJob | Should -Match '\$start\.UseShellExecute = \$false'
        $script:RebuildJob | Should -Match 'WaitForExit\(20 \* 60 \* 1000\)'
        $script:RebuildJob | Should -Match "-cne \[string\]\`$pin\.sha256\) \{ throw 'The downloaded PowerShell archive is not the pinned one' \}"
        $script:RebuildJob | Should -Match "if \(\[string\]\`$product\.version -cne \`$tag\.Substring\(1\)\)"
        # The step that wrote nothing of the tool's output reads the two files and writes the one value.
        $script:RebuildJob | Should -Match 'ExchangeLogReport\.Engine\.dll\|ExchangeLogReport\.Engine\.json'
        $script:RebuildJob | Should -Match ([regex]::Escape('"$image`n$record`n"'))
        @([regex]::Matches($script:RebuildJob, 'GITHUB_OUTPUT')).Count | Should -Be 1
        $script:RebuildJob | Should -Match '"engine_digest=\$digest" \| Out-File -FilePath \$env:GITHUB_OUTPUT'
    }

    It 'lists the engine library and its record in the comparison and in the verification of the attest job, and needs the rebuilt digest to be the compared one' {
        $comparer = [IO.File]::ReadAllText((Join-Path $script:Root '.github\scripts\compare_release_source.py'))
        foreach ($name in 'engine/ExchangeLogReport.Engine.dll', 'engine/ExchangeLogReport.Engine.json') {
            $comparer | Should -Match ([regex]::Escape('"' + $name + '"'))
            $script:AttestJob | Should -Match ([regex]::Escape('"' + $name + '"'))
        }
        foreach ($name in 'Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src/Test-PackageIntegrity.ps1', 'src/Get-ExlExchangeSettings.ps1',
            'Start-Setup.ps1', 'src/Setup.Config.ps1', 'src/Setup.Model.ps1', 'src/Setup.Gui.ps1') {
            $comparer | Should -Match ([regex]::Escape('"' + $name + '"'))
            $script:AttestJob | Should -Match ([regex]::Escape('"' + $name + '"'))
        }
        $script:CompareJob | Should -Match 'engine_digest: \$\{\{ steps\.compare\.outputs\.engine_digest \}\}'
        $script:CompareJob | Should -Match '--output "report-\$\(basename "\$archive" \.zip\)\.json"'
        $script:AttestJob | Should -Match 'COMPARED_ENGINE: \$\{\{ needs\.compare\.outputs\.engine_digest \}\}'
        $script:AttestJob | Should -Match 'REBUILT_ENGINE: \$\{\{ needs\.rebuild\.outputs\.engine_digest \}\}'
        $script:AttestJob | Should -Match 'The engine library that was rebuilt from the tag is not the engine library of the ZIP that was compared'
        $script:AttestJob.IndexOf('is not the engine library of the ZIP that was compared') | Should -BeLessThan $script:AttestJob.IndexOf('name: Generate attestation for the verified distributed ZIP bytes')
        $script:AttestJob | Should -Match 'The engine library carries no certificate table'
    }

    It 'attests the SBOM asset as its own subject only when the release carries one' {
        $script:Attest | Should -Match "if: \$\{\{ steps\.verify\.outputs\.sbom_count != '0' \}\}"
        $script:Attest | Should -Match "subject-path: 'dist-sbom/\*\.spdx\.json'"
        $script:Attest | Should -Match 'sbom_count='
        $script:Attest | Should -Match '"SPDX-2\.3"'
        $script:Attest | Should -Match 'bomFormat'
        $script:Attest | Should -Match 'An SBOM asset has no matching ZIP asset'
        $script:Attest | Should -Match 'The SBOM does not describe the ZIP bytes and version of this release'
    }

    It 'keeps the comparer a stdlib-only script that builds and executes nothing from the tag' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Root '.github\scripts\compare_release_source.py'))
        $text | Should -Not -Match 'import (requests|yaml)|os\.system|shell=True|exec\(|eval\('
    }
}
