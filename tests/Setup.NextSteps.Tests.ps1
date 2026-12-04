#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The Next steps page of the setup console: each button starts one existing command through the one function of the model, from a closed list; the command line that is shown
    is the one that is started; a command that prints is read without waiting; the counter-set button only prints; nothing starts when the console is not elevated, when the folder
    can be changed by others, when another console holds the folder, or in a demonstration. The recorded calls (the seam) stand for the real commands; a stand-in launcher stands for
    Run-Collector.cmd where a real process is started, so that no task is created and no collection runs.
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Package = Join-Path $script:RepoRoot 'package'
    Import-Module (Join-Path $script:Package 'ExchangeLogReport.psd1') -Force 3>$null
    . (Join-Path $script:Package 'src\Setup.Config.ps1')
    . (Join-Path $script:Package 'src\Setup.Model.ps1')
    . (Join-Path $PSScriptRoot 'support\SetupFixtures.ps1')
    $script:Base = Join-Path $TestDrive 'folders'
    [void][IO.Directory]::CreateDirectory($script:Base)
    $script:Four = Get-SetupDemoConfigText
    $script:Calls = [Collections.Generic.List[object]]::new()
    function New-TestFacts { param([bool]$Elevated = $true, [object[]]$Findings = @()) $f = Get-SetupDemoFacts -Root $script:Package -Elevated $Elevated; $f.Findings = $Findings; $f }
    function Get-Code([scriptblock]$Script) { Get-SetupErrorCode $Script }
}

AfterAll { $script:SetupRunner = $null }

Describe 'The Next steps start real commands' {
    It 'starts a command without a window through a real process when no seam is set, and reads its lines without waiting: a stand-in launcher stands for the real one' {
        $folder = New-SetupFolder -Base $script:Base -Package $script:Package -Text $script:Four
        [IO.File]::WriteAllText((Join-Path $folder.Root 'Run-Collector.cmd'), "@echo off`r`necho ARGS=%*`r`necho CWD=%CD%`r`nexit /b 3`r`n")
        $model = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts (New-TestFacts)
        $script:SetupRunner = $null
        $handle = Start-SetupCommand -Model $model -Name 'CounterSetBlocks'
        $handle.Style | Should -Be 'Capture'
        $handle.Fake | Should -BeFalse
        [void]$handle.Process.WaitForExit(30000)
        [void]$handle.Out.Wait(30000); [void]$handle.Err.Wait(30000)
        $result = Receive-SetupCommand $handle
        $result.Done | Should -BeTrue
        $result.ExitCode | Should -Be 3
        $result.Lines | Should -Contain 'ARGS=-Mode Status -CounterSetCommands'
        $result.Lines | Should -Contain "CWD=$($model.Root)"
        Get-Code { Start-SetupCommand -Model $model -Name 'Status' -Server 'EX-MBX-01' } | Should -Be 'CommandNotAllowed'
        Remove-Item -LiteralPath (Join-Path $folder.Root 'Run-Collector.cmd')
        Get-Code { Start-SetupCommand -Model $model -Name 'Status' } | Should -Be 'NotFound'
    }
    It 'starts each command that prints with exactly the words that are shown, and the counter-set button creates nothing: it asks for the blocks' -ForEach @(
        @{ Name = 'CreateTasks'; Words = '-Mode Status -CreateTasks' }
        @{ Name = 'CounterSetBlocks'; Words = '-Mode Status -CounterSetCommands' }
        @{ Name = 'Status'; Words = '-Mode Status' }
        @{ Name = 'MailCheck'; Words = '-Mode MailCheck' }
    ) {
        $folder = New-SetupFolder -Base $script:Base -Package $script:Package -Text $script:Four
        [IO.File]::WriteAllText((Join-Path $folder.Root 'Run-Collector.cmd'), "@echo off`r`necho ARGS=%*`r`nexit /b 0`r`n")
        $model = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts (New-TestFacts)
        $script:SetupRunner = $null
        $command = Get-SetupCommandLine -Root $model.Root -Name $Name
        $command.Display | Should -Be ('.\Run-Collector.cmd ' + $Words)
        $handle = Start-SetupCommand -Model $model -Name $Name
        [void]$handle.Process.WaitForExit(30000); [void]$handle.Out.Wait(30000); [void]$handle.Err.Wait(30000)
        (Receive-SetupCommand $handle).Lines | Should -Contain "ARGS=$Words"
        if ($Name -eq 'CounterSetBlocks') { $Words | Should -Not -Match 'Create(Counter|Set)' }
    }

    It 'starts nothing when the console is not elevated, when others can change the folder, when another console holds it, and in a demonstration' {
        $writer = [pscustomobject]@{ Sid = 'S-1-5-21-1-2-3-1001'; Path = 'C:\x'; Rights = 'Write' }
        foreach ($case in @(@('user', (New-TestFacts -Elevated $false)), @('writable', (New-TestFacts -Findings @($writer))), @('busy', (New-TestFacts)))) {
            $folder = New-SetupFolder -Base $script:Base -Package $script:Package -Text $script:Four
            $marker = Join-Path $folder.Root 'started.txt'
            [IO.File]::WriteAllText((Join-Path $folder.Root 'Run-Collector.cmd'), "@echo off`r`necho x> `"$marker`"`r`nexit /b 0`r`n")
            $model = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts $case[1]
            if ($case[0] -eq 'busy') { $model.Busy = $true }
            $script:SetupRunner = $null
            foreach ($name in 'CreateTasks', 'CounterSetBlocks', 'Collect', 'Status', 'MailCheck', 'Discover') { Get-Code { Start-SetupCommand -Model $model -Name $name } | Should -Be 'NotAllowed' -Because "$($case[0]) $name" }
            Test-Path -LiteralPath $marker | Should -BeFalse
        }
        $demo = New-SetupModel -Root $script:Package -Demo
        $handle = Start-SetupCommand -Model $demo -Name 'Collect'
        $handle.Fake | Should -BeTrue
        $handle.Process | Should -BeNullOrEmpty
        Close-SetupModel $demo
    }

    It 'refuses a launcher that is a link that redirects, and a package folder whose path cannot be passed to a window' {
        $folder = New-SetupFolder -Base $script:Base -Package $script:Package -Text $script:Four
        $target = Join-Path $folder.Root 'real.cmd'
        [IO.File]::WriteAllText($target, "@echo off`r`n")
        $link = Join-Path $folder.Root 'Run-Collector.cmd'
        try { [void](New-Item -ItemType SymbolicLink -Path $link -Target $target -ErrorAction Stop) } catch { Set-ItResult -Skipped -Because 'a symbolic link cannot be made here'; return }
        $model = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts (New-TestFacts)
        $script:SetupRunner = $null
        Get-Code { Start-SetupCommand -Model $model -Name 'Status' } | Should -Be 'ReparsePoint'
    }
}
