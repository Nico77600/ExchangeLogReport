#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The recipe of the engine assembly: one definition (Get-ExlEngineRecipe and the functions beside it in the module) compiles the engine in memory for the
    module and writes the assembly to disk for tools\Build-Engine.ps1. These tests hold the properties that the two share:
      - the sources are in ordinal order of their names, whatever the culture of the computer;
      - two builds give the same bytes, from another folder and under another culture, and the assembly holds nothing of the machine;
      - the assembly is optimized, one constant of the recipe is the switch to the mode that Add-Type uses by default, and nothing else decides the mode;
      - the engine that the module compiles in memory is, byte for byte, the assembly that the build tool writes, and the ZoneMapper type is one of its sources.
    No test here loads the engine in this process: the ones that compile it run in a child process.
#>

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\PinnedArchive.ps1')
    $script:SkipEngineBuild = (Get-PinnedArchiveState (Split-Path $PSScriptRoot -Parent)).Skip
    if ($script:SkipEngineBuild) { Write-Warning 'The build tool tests are skipped: the pinned PowerShell archive is not in .cache and this is not the packaged runtime.' }
}

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Tool = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Build-Engine.ps1'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    $script:Module = Get-Module ExchangeLogReport
    $script:Pwsh = (Get-Process -Id $PID).Path
    $tokens = $null; $errors = $null
    $script:Ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'ExchangeLogReport.psm1'), [ref]$tokens, [ref]$errors)
    function Get-Function([string]$Name) { $script:Ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true) }

    # The tiniest source that has a method, compiled by the module with the recipe (the image bytes), whatever the recipe says.
    function Invoke-TinyCompile([string]$Optimization) {
        & $script:Module {
            param($optimization)
            $recipe = Get-ExlEngineRecipe
            if ($optimization) { $recipe.Optimization = $optimization }
            $source = [pscustomobject]@{ Name = 'Tiny.cs'; Bytes = [Text.Encoding]::UTF8.GetBytes('namespace Tiny { public static class A { public static int F(int x) { return x + 1; } } }') }
            $references = @(Resolve-ExlReferencePath -Name 'System.Runtime' -Folder (Get-ExlReferenceFolder))
            , [byte[]](Invoke-ExlEngineCompile -Sources @($source) -ReferencePath $references -Recipe $recipe).Image
        } $Optimization
    }
    # The DebuggableAttribute of an assembly image, as the number the runtime reads (DisableOptimizations is 0x100), and the other header facts that matter.
    function Get-ImageFacts([byte[]]$Image) {
        $pe = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new($Image, $false))
        try {
            $metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
            $debuggable = $null
            foreach ($handle in $metadata.GetAssemblyDefinition().GetCustomAttributes()) {
                $attribute = $metadata.GetCustomAttribute($handle)
                $constructor = $metadata.GetMemberReference([Reflection.Metadata.MemberReferenceHandle]$attribute.Constructor)
                $type = $metadata.GetTypeReference([Reflection.Metadata.TypeReferenceHandle]$constructor.Parent)
                if ($metadata.GetString($type.Name) -ceq 'DebuggableAttribute') { $debuggable = [BitConverter]::ToInt32($metadata.GetBlobBytes($attribute.Value), 2) }
            }
            $headers = $pe.PEHeaders
            [pscustomobject]@{
                Debuggable = $debuggable; CheckSum = $headers.PEHeader.CheckSum; Machine = [string]$headers.CoffHeader.Machine; CorFlags = [string]$headers.CorHeader.Flags
                CertificateBytes = $headers.PEHeader.CertificateTableDirectory.Size; DebugEntries = @($pe.ReadDebugDirectory() | ForEach-Object { [string]$_.Type })
                AssemblyName = $metadata.GetString($metadata.GetAssemblyDefinition().Name)
                Mvid = $metadata.GetGuid($metadata.GetModuleDefinition().Mvid).ToString()
                References = @($metadata.AssemblyReferences | ForEach-Object { $metadata.GetString($metadata.GetAssemblyReference($_).Name) })
            }
        }
        finally { $pe.Dispose() }
    }
    function Invoke-InCulture([string]$Name, [scriptblock]$Script) {
        $thread = [Threading.Thread]::CurrentThread
        $saved = $thread.CurrentCulture
        try { $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Name); & $Script } finally { $thread.CurrentCulture = $saved }
    }
    # A package folder that has what the tool reads and what the engine needs to load: the module and its manifest, the sources and the SQLite libraries.
    function New-PackageCopy([string]$Name) {
        $folder = Join-Path $TestDrive $Name
        [void][IO.Directory]::CreateDirectory((Join-Path $folder 'src'))
        Copy-Item -LiteralPath (Join-Path $script:Root 'ExchangeLogReport.psm1') -Destination $folder
        Copy-Item -LiteralPath (Join-Path $script:Root 'ExchangeLogReport.psd1') -Destination $folder
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' }) { Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $folder 'src') }
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib') -Destination $folder -Recurse
        $folder
    }
    # A repository folder that holds the build tool and a product.json that pins this PowerShell version with the given archive SHA-256.
    function New-FakeRepository([string]$Name, [string]$ArchiveSha256) {
        $fake = Join-Path $TestDrive $Name
        [void][IO.Directory]::CreateDirectory((Join-Path $fake 'tools'))
        Copy-Item -LiteralPath $script:Tool, (Join-Path (Split-Path $script:Tool -Parent) 'RuntimeConfiguration.ps1') -Destination (Join-Path $fake 'tools')
        $product = Get-Content -LiteralPath (Join-Path (Split-Path $script:Root -Parent) 'product.json') -Raw | ConvertFrom-Json
        $product.powerShell.sha256 = $ArchiveSha256
        [IO.File]::WriteAllText((Join-Path $fake 'product.json'), ($product | ConvertTo-Json -Depth 8))
        $fake
    }
    function Invoke-FakeBuild([string]$Fake, [string]$OutputFolder, [string]$Archive) {
        $command = "try { & '$(Join-Path $Fake 'tools\Build-Engine.ps1')' -PackageRoot '$($script:Root)' -OutputFolder '$OutputFolder'" + $(if ($Archive) { " -PowerShellArchive '$Archive'" }) + " } catch { `$_.Exception.Message }"
        (& $script:Pwsh -NoLogo -NoProfile -Command $command 2>&1 | Out-String) -replace '\s+', ' '
    }
    # The build tool in a process of its own, under a culture, writing to a folder.
    function Invoke-Build([string]$PackageRoot, [string]$OutputFolder, [string]$Culture = 'fr-FR') {
        $command = "[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('$Culture'); & '$($script:Tool)' -PackageRoot '$PackageRoot' -OutputFolder '$OutputFolder' | Out-Null"
        $output = & $script:Pwsh -NoLogo -NoProfile -Command $command 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Build-Engine.ps1 failed: $($output -join ' ')" }
    }
}

Describe 'Order of the sources' {
    It 'is ordinal: Engine.CollectPerfLog.cs comes before Engine.Collector.cs, as the character code says and as no culture says' {
        $names = 'Engine.Collector.cs', 'Engine.CollectPerfLog.cs', 'Engine.CollectEws.cs'
        $expected = @('Engine.CollectEws.cs', 'Engine.CollectPerfLog.cs', 'Engine.Collector.cs')
        foreach ($culture in 'fr-FR', 'tr-TR', 'en-US', 'de-DE', 'sv-SE') {
            $ordered = Invoke-InCulture $culture { & $script:Module { param($n) Get-ExlOrdinalOrder -Name $n } $names }
            $ordered | Should -Be $expected -Because $culture
        }
    }

    It 'orders by character code under tr-TR and fr-FR, with the dotless and the dotted i, upper case before lower case, and without duplicates' {
        $names = [string[]]@('Engine.b.cs', "Engine.$([char]0x131).cs", 'Engine.i.cs', 'Engine.B.cs', 'Engine.I.cs', "Engine.$([char]0x130).cs", 'Engine.i.cs')
        $expected = [string[]]@($names | Select-Object -Unique)
        [Array]::Sort($expected, [StringComparer]::Ordinal)
        $expected.Count | Should -Be 6
        foreach ($culture in 'tr-TR', 'fr-FR', 'en-US') {
            $ordered = Invoke-InCulture $culture { & $script:Module { param($n) Get-ExlOrdinalOrder -Name $n } $names }
            @($ordered) | Should -Be $expected -Because $culture
        }
        $expected[0] | Should -BeExactly 'Engine.B.cs'
    }

    It 'locks the sources of the engine in the same order under every culture, and that order is ordinal' {
        $orders = foreach ($culture in 'fr-FR', 'tr-TR', 'en-US') {
            Invoke-InCulture $culture {
                $locked = & $script:Module { param($r) Lock-ExlEngineSources -Root $r -Filters 'Engine.*.cs', 'Storage.*.cs' } $script:Root
                try { ($locked.Sources | ForEach-Object Name) -join '|' } finally { & $script:Module { param($l) Unlock-ExlEngineSources $l } $locked }
            }
        }
        @($orders | Select-Object -Unique).Count | Should -Be 1
        $names = [string[]]($orders[0] -split '\|')
        $sorted = [string[]]$names.Clone()
        [Array]::Sort($sorted, [StringComparer]::Ordinal)
        $names | Should -Be $sorted
        $names.IndexOf('Engine.CollectPerfLog.cs') | Should -BeLessThan $names.IndexOf('Engine.Collector.cs')
    }

    It 'does not sort with a cmdlet anywhere in the recipe, the lock of the sources or the build tool' {
        foreach ($name in 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Resolve-ExlReferencePath', 'Invoke-ExlEngineCompile', 'Lock-ExlEngineSources') {
            $commands = @((Get-Function $name).FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            $commands | Should -Not -Contain 'Sort-Object' -Because $name
        }
        $toolAst = [Management.Automation.Language.Parser]::ParseFile($script:Tool, [ref]$null, [ref]$null)
        @($toolAst.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() }) | Should -Not -Contain 'Sort-Object'
    }
}

Describe 'The recipe' {
    It 'holds every input of the compile as a value, and nothing that depends on the machine' {
        $recipe = & $script:Module { Get-ExlEngineRecipe }
        $recipe.AssemblyName | Should -BeExactly 'ExchangeLogReport.Engine'
        $recipe.Deterministic | Should -BeTrue
        $recipe.LanguageVersion | Should -Be 14
        $recipe.Platform | Should -BeExactly 'AnyCpu'
        $recipe.OutputKind | Should -BeExactly 'DynamicallyLinkedLibrary'
        $recipe.DebugInformation | Should -BeExactly 'None'
        @($recipe.PreprocessorSymbols).Count | Should -Be 0
        $recipe.TreePathPrefix | Should -BeExactly 'src/'
        $recipe.SourcePatterns | Should -Be @('Engine.*.cs', 'Storage.*.cs')
        foreach ($property in $recipe.PSObject.Properties) {
            foreach ($value in @($property.Value)) { [string]$value | Should -Not -Match '[A-Za-z]:\\|\\\\' -Because $property.Name }
        }
        @($recipe.ReferenceNames).Count | Should -Be 46
        @($recipe.ReferenceNames | Select-Object -Unique).Count | Should -Be 46
    }

    It 'names reference assemblies that exist in the reference folder of this PowerShell and in the SQLite folder of the package' {
        $recipe = & $script:Module { Get-ExlEngineRecipe }
        $folder = & $script:Module { Get-ExlReferenceFolder }
        $paths = @(& $script:Module { param($r, $f) Resolve-ExlReferencePath -Name $r.ReferenceNames -Folder $f } $recipe $folder)
        $paths.Count | Should -Be 46
        $sqlite = @(& $script:Module { param($r, $f) Resolve-ExlReferencePath -Name $r.SqliteReferenceNames -Folder $f } $recipe (Join-Path $script:Root 'lib\sqlite'))
        $sqlite.Count | Should -Be 2
        { & $script:Module { param($f) Resolve-ExlReferencePath -Name 'No.Such.Assembly' -Folder $f } $folder } | Should -Throw '*Reference assembly not found*'
    }

    It 'is optimized by default, and one constant of the recipe is the switch to the mode that Add-Type used' {
        $function = Get-Function 'Get-ExlEngineRecipe'
        $assignments = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -ceq '$optimization' }, $true))
        $assignments.Count | Should -Be 1
        $assignments[0].Right.Extent.Text | Should -BeExactly "'Release'"
        $literals = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -cin 'Release', 'Debug' }, $true))
        $literals.Count | Should -Be 1
        (& $script:Module { (Get-ExlEngineRecipe).Optimization }) | Should -BeExactly 'Release'

        $default = Get-ImageFacts (Invoke-TinyCompile $null)
        $release = Get-ImageFacts (Invoke-TinyCompile 'Release')
        $debug = Get-ImageFacts (Invoke-TinyCompile 'Debug')
        ($default.Debuggable -band 0x100) | Should -Be 0 -Because 'the optimizer of the runtime is not disabled'
        $release.Debuggable | Should -Be $default.Debuggable
        ($debug.Debuggable -band 0x100) | Should -Be 0x100

        $addType = Join-Path $TestDrive 'add-type.dll'
        Add-Type -TypeDefinition 'namespace Tiny { public static class A { public static int F(int x) { return x + 1; } } }' -OutputAssembly $addType
        $addTypeFacts = Get-ImageFacts ([IO.File]::ReadAllBytes($addType))
        $debug.Debuggable | Should -Be $addTypeFacts.Debuggable -Because 'the constant gives the mode that Add-Type compiles in'
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData((Invoke-TinyCompile 'Debug'))) | Should -Not -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData((Invoke-TinyCompile 'Release'))))
    }

    It 'gives the same bytes under another culture, and holds no path of this computer' {
        $reference = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData((Invoke-TinyCompile $null)))
        foreach ($culture in 'fr-FR', 'tr-TR', 'en-US') {
            Invoke-InCulture $culture { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData((Invoke-TinyCompile $null))) } | Should -BeExactly $reference -Because $culture
        }
        $text = [Text.Encoding]::Latin1.GetString((Invoke-TinyCompile $null))
        $text | Should -Not -Match ([regex]::Escape($env:TEMP))
        $text | Should -Not -Match ([regex]::Escape($TestDrive))
    }

    It 'is taken from the module by the build tool as four functions that use nothing of the state of the module' {
        $tool = [IO.File]::ReadAllText($script:Tool)
        $tool | Should -Match "'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Resolve-ExlReferencePath', 'Invoke-ExlEngineCompile'"
        foreach ($name in 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Resolve-ExlReferencePath', 'Invoke-ExlEngineCompile') {
            $function = Get-Function $name
            $scoped = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.IsScript }, $true))
            $scoped.Count | Should -Be 0 -Because $name
            $calls = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -like '*-Exl*' })
            foreach ($call in $calls) { $call | Should -BeIn 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Resolve-ExlReferencePath', 'Invoke-ExlEngineCompile' -Because "$name calls only the recipe" }
        }
    }

    It 'sets none of its own options in the build tool, and the module compiles through it in every place' {
        $tool = [IO.File]::ReadAllText($script:Tool)
        foreach ($option in 'WithOptimizationLevel', 'WithDeterministic', 'CSharpCompilation]::Create', 'CSharpParseOptions', "'Release'", "'Debug'") { $tool | Should -Not -Match ([regex]::Escape($option)) -Because $option }
        $import = (Get-Function 'Import-ExlEngineAssembly').Extent.Text
        $import | Should -Match 'Get-ExlEngineRecipe'
        $import | Should -Match 'Invoke-ExlEngineCompile .*-Recipe \$recipe'
        foreach ($name in 'Get-ExlUrlZone', 'Resolve-ExlDrivePath') {
            $zone = (Get-Function $name).Extent.Text
            $zone | Should -Not -Match 'Add-Type|Invoke-ExlEngineCompile|TypeDefinition' -Because "$name asks for the engine and compiles nothing"
            $zone | Should -Match 'Initialize-ExlEngine -Collection'
        }
        $addTypes = @($script:Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-Type' -and $n.Extent.Text -match 'TypeDefinition|ReferencedAssemblies|CompilerOptions' }, $true))
        $addTypes.Count | Should -Be 0 -Because 'no code of the module is compiled by Add-Type'
    }
}

Describe 'The build tool' -Skip:$script:SkipEngineBuild {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'support\PinnedArchive.ps1')
        $archive = Get-PinnedArchiveState (Split-Path $PSScriptRoot -Parent)
        if (-not $archive.Available) { throw $archive.Message }
        $script:BuildA = Join-Path $TestDrive 'build-a'
        $script:BuildB = Join-Path $TestDrive 'build-b'
        $script:BuildC = Join-Path $TestDrive 'build-c'
        Invoke-Build -PackageRoot $script:Root -OutputFolder $script:BuildA -Culture 'fr-FR'
        $copy = New-PackageCopy 'package-copy'
        Invoke-Build -PackageRoot $copy -OutputFolder $script:BuildB -Culture 'tr-TR'
        Invoke-Build -PackageRoot $script:Root -OutputFolder $script:BuildC -Culture 'en-US'
        $script:DllA = [IO.File]::ReadAllBytes((Join-Path $script:BuildA 'ExchangeLogReport.Engine.dll'))
        $script:Record = [IO.File]::ReadAllBytes((Join-Path $script:BuildA 'ExchangeLogReport.Engine.json'))
    }

    It 'writes the assembly and its record, and nothing else' {
        @(Get-ChildItem -LiteralPath $script:BuildA -File | ForEach-Object Name | Sort-Object) | Should -Be @('ExchangeLogReport.Engine.dll', 'ExchangeLogReport.Engine.json')
        $script:DllA.Length | Should -BeGreaterThan 1000000
    }

    It 'gives the same bytes in two builds on this computer, from another folder and under another culture, for the assembly and for its record' {
        foreach ($other in $script:BuildB, $script:BuildC) {
            [Convert]::ToHexString([IO.File]::ReadAllBytes((Join-Path $other 'ExchangeLogReport.Engine.dll'))) | Should -BeExactly ([Convert]::ToHexString($script:DllA)) -Because $other
            [Convert]::ToHexString([IO.File]::ReadAllBytes((Join-Path $other 'ExchangeLogReport.Engine.json'))) | Should -BeExactly ([Convert]::ToHexString($script:Record)) -Because $other
        }
    }

    It 'builds an assembly that is optimized, IL only and AnyCPU, with the fixed name, a zero check sum, no certificate and no debug information' {
        $facts = Get-ImageFacts $script:DllA
        ($facts.Debuggable -band 0x100) | Should -Be 0
        $facts.AssemblyName | Should -BeExactly 'ExchangeLogReport.Engine'
        $facts.Machine | Should -BeExactly 'I386'
        $facts.CorFlags | Should -BeExactly 'ILOnly'
        $facts.CheckSum | Should -Be 0
        $facts.CertificateBytes | Should -Be 0
        $facts.DebugEntries | Should -Not -Contain 'CodeView'
        $facts.DebugEntries | Should -Not -Contain 'EmbeddedPortablePdb'
        $facts.References | Should -Not -Contain 'System.Management.Automation'
        $facts.References | Should -Not -Contain 'Microsoft.CodeAnalysis'
        ($script:DllA.Length % 8) | Should -Be 0
    }

    It 'writes a record that describes the assembly, the options, the sources in ordinal order and the references, and that holds nothing of the machine' {
        $text = [Text.UTF8Encoding]::new($false, $true).GetString($script:Record)
        $script:Record[0] | Should -Not -Be 0xEF -Because 'no byte order mark'
        $text | Should -Not -Match "`r"
        $text.EndsWith("`n") | Should -BeTrue
        $record = $text | ConvertFrom-Json
        $recipe = & $script:Module { Get-ExlEngineRecipe }
        $facts = Get-ImageFacts $script:DllA
        $record.unsignedSha256 | Should -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:DllA)))
        $record.length | Should -Be $script:DllA.Length
        $record.moduleVersionId | Should -BeExactly $facts.Mvid
        $record.assemblyName | Should -BeExactly $recipe.AssemblyName
        $product = Get-Content -LiteralPath (Join-Path (Split-Path $script:Root -Parent) 'product.json') -Raw | ConvertFrom-Json
        $record.version | Should -BeExactly $product.version
        $record.version | Should -BeExactly (Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'ExchangeLogReport.psd1')).ModuleVersion
        $record.runtime.powerShellArchiveSha256 | Should -BeExactly $product.powerShell.sha256.ToUpperInvariant()
        $record.options.optimization | Should -BeExactly $recipe.Optimization
        $record.options.languageVersion | Should -Be $recipe.LanguageVersion
        $record.options.deterministic | Should -BeTrue
        $record.options.platform | Should -BeExactly $recipe.Platform
        $record.runtime.dotNetMajor | Should -Be ([Environment]::Version.Major)
        $record.runtime.powerShellVersion | Should -BeExactly $PSVersionTable.PSVersion.ToString()
        @($record.compiler.files).Count | Should -Be 2
        $names = [string[]]@(Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' } | ForEach-Object Name)
        [Array]::Sort($names, [StringComparer]::Ordinal)
        @($record.sources | ForEach-Object path) | Should -Be @($names | ForEach-Object { "src/$_" })
        foreach ($source in $record.sources) {
            $source.sha256 | Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:Root $source.path.Replace('/', '\')) -Algorithm SHA256).Hash
        }
        @($record.references).Count | Should -Be 48
        @($record.references | Select-Object -First 46 | ForEach-Object path) | Should -Be @($recipe.ReferenceNames | ForEach-Object { "powershell/ref/$_.dll" })
        @($record.references | Select-Object -Last 2 | ForEach-Object path) | Should -Be @('lib/sqlite/Microsoft.Data.Sqlite.dll', 'lib/sqlite/SQLitePCLRaw.core.dll')
        foreach ($reference in $record.references) { $reference.sha256 | Should -Match '^[0-9A-F]{64}$' }
        $text | Should -Not -Match '[A-Za-z]:[\\/]' -Because 'no absolute path'
        $text | Should -Not -Match '\\\\' -Because 'no UNC path and no escaped backslash'
        $text | Should -Not -Match '\d{4}-\d{2}-\d{2}' -Because 'no date'
        foreach ($private in $env:COMPUTERNAME, $env:USERNAME, $env:USERDOMAIN) { if ($private) { $text | Should -Not -Match ([regex]::Escape($private)) } }
    }

    It 'compiles in memory, with the module, byte for byte the assembly that the tool writes, for the whole engine with the storage sources' {
        $pkg = New-PackageCopy 'in-memory'
        $record = [Text.UTF8Encoding]::new($false, $true).GetString($script:Record) | ConvertFrom-Json
        $child = Join-Path $pkg 'child.ps1'
        [IO.File]::WriteAllText($child, @'
param([string]$ModulePath, [string]$Package)
Import-Module $ModulePath -Force 3>$null
$module = Get-Module ExchangeLogReport
& $module { function script:Assert-ExlPackageIntegrity { } }
& $module { param($p) Initialize-ExlEngine -Root $p -WithStorage } $Package
$assembly = ('ExchangeLogReport.Store' -as [type]).Assembly
[pscustomobject]@{
    Name = $assembly.GetName().Name; Location = [string]$assembly.Location; Mvid = $assembly.ManifestModule.ModuleVersionId.ToString()
    ImageHash = [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.EngineImageHash')
    Context = [string][Runtime.Loader.AssemblyLoadContext]::GetLoadContext($assembly).Name
    Debuggable = [bool]($assembly.GetCustomAttributes($false) | Where-Object { $_ -is [Diagnostics.DebuggableAttribute] -and $_.IsJITOptimizerDisabled })
    Storage = [bool]($assembly.GetType('ExchangeLogReport.Storage.StorageCli'))
} | ConvertTo-Json -Compress
'@)
        $out = & $script:Pwsh -NoLogo -NoProfile -File $child -ModulePath (Join-Path $script:Root 'ExchangeLogReport.psd1') -Package $pkg 2>&1 | Where-Object { $_ -is [string] -and $_ -like '{*' }
        $loaded = $out | Select-Object -Last 1 | ConvertFrom-Json
        $loaded.Name | Should -BeExactly 'ExchangeLogReport.Engine'
        $loaded.Location | Should -BeNullOrEmpty
        $loaded.Context | Should -BeExactly 'Default'
        $loaded.Debuggable | Should -BeFalse
        $loaded.Storage | Should -BeTrue
        $loaded.ImageHash | Should -BeExactly $record.unsignedSha256
        $loaded.Mvid | Should -BeExactly $record.moduleVersionId
    }

    It 'refuses to run under a PowerShell that product.json does not pin, and names both versions' {
        $fake = Join-Path $TestDrive 'pinned'
        [void][IO.Directory]::CreateDirectory((Join-Path $fake 'tools'))
        Copy-Item -LiteralPath $script:Tool, (Join-Path (Split-Path $script:Tool -Parent) 'RuntimeConfiguration.ps1') -Destination (Join-Path $fake 'tools')
        $product = Get-Content -LiteralPath (Join-Path (Split-Path $script:Root -Parent) 'product.json') -Raw | ConvertFrom-Json
        $product.powerShell.version = '7.0.0'
        [IO.File]::WriteAllText((Join-Path $fake 'product.json'), ($product | ConvertTo-Json -Depth 8))
        $out = Join-Path $TestDrive 'pinned-out'
        $command = "try { & '$(Join-Path $fake 'tools\Build-Engine.ps1')' -PackageRoot '$($script:Root)' -OutputFolder '$out' } catch { `$_.Exception.Message }"
        $message = & $script:Pwsh -NoLogo -NoProfile -Command $command 2>&1 | Out-String
        $message | Should -Match 'product\.json pins 7\.0\.0'
        $message | Should -Match ([regex]::Escape($PSVersionTable.PSVersion.ToString()))
        Test-Path -LiteralPath $out | Should -BeFalse
    }

    It 'refuses a PowerShell archive that is missing or is not the pinned one, and names the SHA-256 that it measured' {
        $product = Get-Content -LiteralPath (Join-Path (Split-Path $script:Root -Parent) 'product.json') -Raw | ConvertFrom-Json
        $fake = New-FakeRepository 'archive-pin' $product.powerShell.sha256
        $out = Join-Path $TestDrive 'archive-pin-out'
        $missing = Invoke-FakeBuild $fake $out
        $missing | Should -Match 'pinned PowerShell archive is not at'
        $other = Join-Path $TestDrive 'not-the-archive.zip'
        [IO.File]::WriteAllText($other, 'not the pinned archive')
        $measured = (Get-FileHash -LiteralPath $other -Algorithm SHA256).Hash
        $wrong = Invoke-FakeBuild $fake $out $other
        $wrong | Should -Match ('has the SHA-256 ' + $measured)
        $wrong | Should -Match ('product\.json pins ' + $product.powerShell.sha256)
        Test-Path -LiteralPath $out | Should -BeFalse
    }

    It 'refuses a PowerShell whose files are not the files of the pinned archive: a file that differs and a file that is missing' {
        $archive = Join-Path $TestDrive 'members.zip'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::Open($archive, 'Create')
        try {
            foreach ($member in @(@('ref/System.Runtime.dll', 'not the reference assembly'), @('Microsoft.Missing.dll', 'nothing like it here'), @('ref/System.Runtime.pdb', 'symbols are not compared'))) {
                $stream = $zip.CreateEntry($member[0]).Open()
                try { $bytes = [Text.Encoding]::UTF8.GetBytes($member[1]); $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
            }
        } finally { $zip.Dispose() }
        $fake = New-FakeRepository 'archive-members' (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
        $out = Join-Path $TestDrive 'archive-members-out'
        $message = Invoke-FakeBuild $fake $out $archive
        $message | Should -Match 'is not the pinned archive: 2 of its files differ'
        $message | Should -Match 'ref/System\.Runtime\.dll'
        $message | Should -Match 'Microsoft\.Missing\.dll \(missing\)'
        $message | Should -Not -Match 'System\.Runtime\.pdb'
        Test-Path -LiteralPath $out | Should -BeFalse
    }

    It 'writes the SHA-256 of the archive that it measured into the record, and never the one that product.json declares' {
        $tool = [IO.File]::ReadAllText($script:Tool)
        $tool | Should -Match 'powerShellArchiveSha256 = \$archiveSha256;'
        $tool | Should -Not -Match 'powerShellArchiveSha256 = \(\[string\]\$product'
        $tool | Should -Match 'Get-FileHash -LiteralPath \$archiveFull -Algorithm SHA256'
        $tool.IndexOf('is not the pinned archive', [StringComparison]::Ordinal) | Should -BeLessThan $tool.IndexOf('Invoke-ExlEngineCompile -Sources', [StringComparison]::Ordinal)
        ([IO.File]::ReadAllText((Join-Path $script:BuildA 'ExchangeLogReport.Engine.json')) | ConvertFrom-Json).runtime.powerShellArchiveSha256 |
            Should -BeExactly (Get-FileHash -LiteralPath (Join-Path (Split-Path $script:Root -Parent) ".cache\PowerShell-$($PSVersionTable.PSVersion)-win-x64.zip") -Algorithm SHA256).Hash
    }

    It 'refuses an output folder inside the package folder, so that a built assembly never joins the source tree' {
        $inside = Join-Path $script:Root 'engine'
        $command = "try { & '$($script:Tool)' -PackageRoot '$($script:Root)' -OutputFolder '$inside' } catch { `$_.Exception.Message }"
        $message = & $script:Pwsh -NoLogo -NoProfile -Command $command 2>&1 | Out-String
        $message | Should -Match 'inside the package folder'
        Test-Path -LiteralPath $inside | Should -BeFalse
    }
}

Describe 'The ZoneMapper type' {
    It 'is a source of the engine, in every flavour that the module compiles, and answers from the engine assembly' {
        $listed = & $script:Module { $script:CollectionEngineSources }
        $listed | Should -Contain 'Engine.ZoneMapper.cs'
        $excluded = & $script:Module { @($script:ReportExcludedEngineSources) + @($script:PortalExcludedEngineSources) }
        $excluded | Should -Not -Contain 'Engine.ZoneMapper.cs'
        (Test-Path -LiteralPath (Join-Path $script:Root 'src\Engine.ZoneMapper.cs')) | Should -BeTrue
        $child = Join-Path $TestDrive 'zone.ps1'
        [IO.File]::WriteAllText($child, @'
param([string]$ModulePath)
Import-Module $ModulePath -Force 3>$null
$module = Get-Module ExchangeLogReport
$zone = & $module { Get-ExlUrlZone -Path $env:SystemRoot }
$type = 'ExchangeLogReport.ZoneMapper' -as [type]
[pscustomobject]@{
    Zone = [int]$zone; Name = $type.Assembly.GetName().Name; Location = [string]$type.Assembly.Location
    Disabled = [bool]($type.Assembly.GetCustomAttributes($false) | Where-Object { $_ -is [Diagnostics.DebuggableAttribute] -and $_.IsJITOptimizerDisabled })
} | ConvertTo-Json -Compress
'@)
        $out = & $script:Pwsh -NoLogo -NoProfile -File $child -ModulePath (Join-Path $script:Root 'ExchangeLogReport.psd1') 2>&1 | Where-Object { $_ -is [string] -and $_ -like '{*' }
        $result = $out | Select-Object -Last 1 | ConvertFrom-Json
        $result.Zone | Should -BeIn 0, 1, 2, 3, 4
        $result.Name | Should -BeExactly 'ExchangeLogReport.Engine'
        $result.Location | Should -BeNullOrEmpty
        $result.Disabled | Should -BeFalse
    }
}
