#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The files of the setup console as the package carries them: registered once in every list that the package keeps, exact bytes in Git, and inert
    until the lot of each one fills it (no function, no assembly, no process).
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Root = Join-Path $script:RepoRoot 'package'
    $script:Pwsh = Join-Path $PSHOME 'pwsh.exe'
    $script:Scripts = 'Start-Setup.ps1', 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1'
    $script:Others = 'Start-Setup.cmd', 'templates\Setup.Gui.xaml'

    # The literal strings of the array that a script assigns to a variable (the lists of the module, the verifier and the builder), read from the syntax tree.
    function Get-ListedName {
        param([string]$Path, [string]$Variable)
        $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $assignment = $ast.Find({ param($node) $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -in "`$script:$Variable", "`$$Variable" }, $true)
        if ($null -eq $assignment) { throw "No list named $Variable in $Path." }
        @($assignment.Right.FindAll({ param($node) $node -is [Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object Value)
    }
}

Describe 'Files of the setup console' {
    It 'are where the design puts them, with the line ends that the signature and the manifest need' -ForEach @(
        @{ Name = 'Start-Setup.ps1' }, @{ Name = 'src\Setup.Config.ps1' }, @{ Name = 'src\Setup.Model.ps1' }, @{ Name = 'src\Setup.Gui.ps1' }, @{ Name = 'Start-Setup.cmd' }, @{ Name = 'templates\Setup.Gui.xaml' }
    ) {
        $path = Join-Path $script:Root $Name
        Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
        $bytes = [IO.File]::ReadAllBytes($path)
        $bytes.Count | Should -BeGreaterThan 0
        $text = [Text.Encoding]::UTF8.GetString($bytes)
        $text | Should -Not -Match '(?<!\r)\n'
    }

    It 'are signed PowerShell files in the lists of the module, the verifier and the builder, and the other two are inventory files of the verifier' {
        $module = Get-ListedName (Join-Path $script:Root 'ExchangeLogReport.psm1') 'VerifiedPowerShellFiles'
        $verifier = Get-ListedName (Join-Path $script:Root 'src\Test-PackageIntegrity.ps1') 'signed'
        $required = Get-ListedName (Join-Path $script:Root 'src\Test-PackageIntegrity.ps1') 'required'
        $builder = Get-ListedName (Join-Path $script:RepoRoot 'tools\Build-Standalone.ps1') 'signedScripts'
        foreach ($name in $script:Scripts) {
            $module | Should -Contain $name
            $verifier | Should -Contain $name
            $builder | Should -Contain $name
        }
        $module.Count | Should -Be $verifier.Count
        $builder.Count | Should -Be $verifier.Count
        foreach ($name in $script:Others) { $required | Should -Contain $name }
        $builderText = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'tools\Build-Standalone.ps1'))
        foreach ($name in @($script:Scripts) + @($script:Others)) { $builderText | Should -Match ([regex]::Escape("'$name'")) }
    }

    It 'are named by the release checks and kept byte for byte by Git' {
        $comparer = [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.github\scripts\compare_release_source.py'))
        $workflow = [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.github\workflows\attest-release.yml'))
        $attributes = [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.gitattributes'))
        foreach ($name in $script:Scripts) {
            $comparer | Should -Match ([regex]::Escape('"' + $name.Replace('\', '/') + '"'))
            $workflow | Should -Match ([regex]::Escape('"' + $name.Replace('\', '/') + '"'))
            $attributes | Should -Match ('(?m)^' + [regex]::Escape('package/' + $name.Replace('\', '/')) + ' -text whitespace=')
        }
        $attributes | Should -Match '(?m)^package/templates/Setup\.Gui\.xaml -text\r?$'
        $attributes | Should -Match '(?m)^package/\*\.cmd -text\r?$'
    }

    It 'keep the configuration backups and the work file of a save out of the release package and out of Git' {
        $builder = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'tools\Build-Standalone.ps1'))
        $builder | Should -Match ([regex]::Escape("'config\backup\*'"))
        $builder | Should -Match ([regex]::Escape("'config\.ExchangeLogReport.config.psd1.*.tmp'"))
        [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.gitignore')) | Should -Match '(?m)^package/config/backup/\r?$'
    }

    It 'start nothing by themselves: the window definition is plain data that the console reads once from verified bytes' {
        $xaml = [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Setup.Gui.xaml'))
        $settings = [Xml.XmlReaderSettings]::new()
        $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
        $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($xaml), $settings)
        try { $document = [Xml.XmlDocument]::new(); $document.Load($reader) } finally { $reader.Dispose() }
        $document.DocumentElement.LocalName | Should -Be 'Window'
        $xaml | Should -Not -Match '(?i)ObjectDataProvider|XmlDataProvider|x:Code|MethodName|FactoryMethod|clr-namespace|Source\s*='
    }
    It 'are listed in the profile of the continuous integration with their test files' {
        $profile = Get-Content -LiteralPath (Join-Path $script:RepoRoot '.github\ci.json') -Raw | ConvertFrom-Json
        $profile.tests | Should -Contain 'tests/Setup.Package.Tests.ps1'
        $profile.tests | Should -Contain 'tests/Setup.Model.Tests.ps1'
        $profile.tests | Should -Contain 'tests/Setup.Gui.Tests.ps1'
        $profile.tests | Should -Contain 'tests/Setup.NextSteps.Tests.ps1'
    }
}
