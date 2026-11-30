#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The names of the run modes: Portal and MailCheck are the names, Serve and MailTest are deprecated names that still run the same
    mode with one warning. Every name is read in any letter case. Help, completion, the launcher and the documents show the new names.
#>

BeforeDiscovery {
    $script:Portal = @('Serve', 'serve', 'SERVE', 'sErVe')
    $script:MailCheck = @('MailTest', 'mailtest', 'MAILTEST', 'mAiLtEsT')
}

BeforeAll {
    $script:Repo = Split-Path $PSScriptRoot -Parent
    $script:Root = Join-Path $script:Repo 'package'
    $script:Entry = Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:PortalWarning = '-Mode Serve is deprecated and will be removed in 4.0 at the earliest: use -Mode Portal.'
    $script:MailCheckWarning = '-Mode MailTest is deprecated and will be removed in 4.0 at the earliest: use -Mode MailCheck.'

    function Remove-Ansi([string]$Text) { [regex]::Replace($Text, '\x1b\[[0-9;]*m', '') }

    function Get-FreePort {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try { return ([Net.IPEndPoint]$listener.LocalEndpoint).Port } finally { $listener.Stop() }
    }

    # A configuration whose folders are in the test drive and whose Mail section points at a port nobody listens on.
    function New-MailConfig {
        $dir = Join-Path $TestDrive 'mail'
        [void][IO.Directory]::CreateDirectory($dir)
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'")
        $mail = "    Mail = @{ SmtpServer = 'localhost'; Port = $(Get-FreePort); Encryption = 'None'; From = 'elr@contoso.test'; To = @('team@contoso.test') }"
        $text = [regex]::Replace($text, '(?ms)^    Mail = @\{.*?^    \}', $mail.Replace('$', '$$'))
        $path = Join-Path $dir 'test.config.psd1'
        [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($true))
        return $path
    }

    function Invoke-Entry([string[]]$Arguments) {
        $output = & $script:Pwsh -NoProfile -File $script:Entry -DevelopmentMode @Arguments 2>&1 | Out-String
        [pscustomobject]@{ Output = (Remove-Ansi $output); ExitCode = $LASTEXITCODE }
    }

    # The portal started with this mode name, stopped through its API once it is ready; what it printed is returned.
    function Invoke-Portal([string]$Mode) {
        $dir = Join-Path $TestDrive ('portal-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($dir)
        $ready = Join-Path $dir 'ready.json'
        # The portal reads a database that exists: an empty one of the current schema.
        $database = Join-Path $dir 'empty.sqlite'
        (Open-ExlStore -Settings ([pscustomobject]@{ Storage = [pscustomobject]@{ DatabasePath = $database } })).Dispose()
        $arguments = @('-NoProfile', '-File', "`"$script:Entry`"", '-Mode', $Mode, '-DatabasePath', "`"$database`"",
            '-ConfigPath', "`"$(Join-Path $dir 'missing.psd1')`"", '-Port', '0', '-NoBrowser', '-ReadyFile', "`"$ready`"", '-ReadyFileWithToken', '-DevelopmentMode')
        $process = Start-Process -FilePath $script:Pwsh -ArgumentList $arguments -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput (Join-Path $dir 'stdout.txt') -RedirectStandardError (Join-Path $dir 'stderr.txt')
        $status = $null; $exitCode = $null
        try {
            $deadline = [datetime]::UtcNow.AddSeconds(90)
            while (-not (Test-Path -LiteralPath $ready) -and -not $process.HasExited -and [datetime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 200 }
            if (Test-Path -LiteralPath $ready) {
                $info = Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
                $status = $info.status
                if ($info.status -eq 'ready') {
                    Invoke-WebRequest -Uri ($info.url.TrimEnd('/') + '/api/shutdown') -Method Post -Headers @{ 'X-Portal-Token' = $info.token } -SkipHttpErrorCheck | Out-Null
                }
            }
        }
        finally {
            if (-not $process.WaitForExit(30000)) { Stop-Process -Id $process.Id -Force }
            $exitCode = if ($process.HasExited) { $process.ExitCode } else { $null }
        }
        $stdout = Get-Content -LiteralPath (Join-Path $dir 'stdout.txt') -Raw
        $stderr = Get-Content -LiteralPath (Join-Path $dir 'stderr.txt') -Raw
        [pscustomobject]@{ Status = $status; ExitCode = $exitCode; Output = (Remove-Ansi ($stdout + $stderr)) }
    }
}

Describe 'The mode parameter of the entry script' {
    It 'completes the six names of the modes and not the deprecated ones' {
        Push-Location $script:Root
        try {
            $line = '.\Invoke-ExchangeLogReport.ps1 -Mode '
            @((TabExpansion2 $line $line.Length).CompletionMatches.CompletionText) | Should -Be @('Report', 'Collect', 'Status', 'Discover', 'MailCheck', 'Portal')
            $line = '.\Invoke-ExchangeLogReport.ps1 -Mode m'
            @((TabExpansion2 $line $line.Length).CompletionMatches.CompletionText) | Should -Be @('MailCheck')
            $line = '.\Invoke-ExchangeLogReport.ps1 -Mode s'
            @((TabExpansion2 $line $line.Length).CompletionMatches.CompletionText) | Should -Be @('Status')
            $line = '.\Invoke-ExchangeLogReport.ps1 -Mode P'
            @((TabExpansion2 $line $line.Length).CompletionMatches.CompletionText) | Should -Be @('Portal')
        }
        finally { Pop-Location }
    }

    It 'describes Portal and MailCheck in its help, and the former names once' {
        $text = (Get-Help $script:Entry -Parameter Mode | Out-String) -replace '\r', ''
        $text | Should -Match '(?m)^\s+Portal\s+On-demand, loopback-only'
        $text | Should -Match '(?m)^\s+MailCheck\s+Checks the Mail section'
        $text | Should -Match '(?m)^\s+Serve, MailTest\s+Former names of Portal and MailCheck'
        $text | Should -Not -Match '(?m)^\s+(Serve|MailTest)\s+(On-demand|Checks)'
        $full = (Get-Help $script:Entry -Full | Out-String)
        $full | Should -Match 'Portal mode: '
        $full | Should -Not -Match 'Serve mode: '
        $full | Should -Not -Match '-Mode MailTest'
    }

    It 'refuses an unknown mode and lists the names to use' {
        $result = Invoke-Entry @('-Mode', 'Bogus')
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match ([regex]::Escape("The mode 'Bogus' is not valid. Use Report, Collect, Status, Discover, MailCheck or Portal."))
    }
}

Describe 'Get-ExlIgnoredParameter' {
    It 'speaks of MailCheck for MailCheck and for its former name' {
        foreach ($mode in 'MailCheck', 'MailTest') {
            @(Get-ExlIgnoredParameter -Mode $mode -Name @('Range')) | Should -Be @('-Range ignored with -Mode MailCheck: -Mode MailCheck only sends a test message.')
            @(Get-ExlIgnoredParameter -Mode $mode -Name @('Credential')).Count | Should -Be 0
        }
    }
}

Describe 'Portal' {
    It 'runs under the new name without a warning' {
        $result = Invoke-Portal 'Portal'
        $result.Status | Should -Be 'ready' -Because $result.Output
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'Listening on http://127\.0\.0\.1:\d+'
        $result.Output | Should -Not -Match 'deprecated'
    }

    It 'runs under the case variant of the new name without a warning' {
        $result = Invoke-Portal 'pOrTaL'
        $result.Status | Should -Be 'ready' -Because $result.Output
        $result.Output | Should -Not -Match 'deprecated'
    }

    It 'still runs under the former name <_>, with one warning that gives the new name' -ForEach $script:Portal {
        $result = Invoke-Portal $_
        $result.Status | Should -Be 'ready' -Because $result.Output
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'Listening on http://127\.0\.0\.1:\d+'
        ([regex]::Matches($result.Output, [regex]::Escape($script:PortalWarning))).Count | Should -Be 1 -Because $result.Output
    }
}

Describe 'MailCheck' {
    BeforeAll {
        $script:MailConfig = New-MailConfig
        $script:Reference = Invoke-Entry @('-Mode', 'MailCheck', '-ConfigPath', $script:MailConfig)
    }

    It 'runs under the new name, in any letter case, without a warning' {
        foreach ($name in 'MailCheck', 'mAiLcHeCk') {
            $result = Invoke-Entry @('-Mode', $name, '-ConfigPath', $script:MailConfig)
            $result.Output | Should -Match 'test of the e-mail settings' -Because $result.Output
            $result.Output | Should -Match '(?m)^\s*\S*\s*Mode\s+MailCheck\s*$' -Because $result.Output
            $result.Output | Should -Not -Match 'deprecated' -Because $result.Output
        }
    }

    It 'still runs under the former name <_>, with one warning that gives the new name' -ForEach $script:MailCheck {
        $result = Invoke-Entry @('-Mode', $_, '-ConfigPath', $script:MailConfig)
        $result.Output | Should -Match 'test of the e-mail settings' -Because $result.Output
        $result.Output | Should -Match '(?m)^\s*\S*\s*Mode\s+MailCheck\s*$' -Because $result.Output
        ([regex]::Matches($result.Output, [regex]::Escape($script:MailCheckWarning))).Count | Should -Be 1 -Because $result.Output
        $result.ExitCode | Should -Be $script:Reference.ExitCode
    }
}

Describe 'Documents and launcher' {
    It 'start the portal with the new name' {
        [IO.File]::ReadAllText((Join-Path $script:Root 'Start-Portal.cmd')) | Should -Match ([regex]::Escape('-Mode Portal %*'))
    }

    It 'name the former modes only as former names' -ForEach @(
        @{ Path = 'README.md' }, @{ Path = 'package\README.md' }, @{ Path = 'package\config\ExchangeLogReport.config.psd1' }
        @{ Path = 'package\docs\ExchangeLogReport-Guide.md' }, @{ Path = 'package\docs\ExchangeLogReport-UserGuide.md' }
        @{ Path = 'package\docs\ExchangeLogReport-Guide.html' }, @{ Path = 'package\docs\ExchangeLogReport-UserGuide.html' }
        @{ Path = 'package\ExchangeLogReport.psm1' }, @{ Path = 'package\src\Engine.Mail.cs' }, @{ Path = 'package\Start-Portal.cmd' }
    ) {
        $lines = [IO.File]::ReadAllLines((Join-Path $script:Repo $Path))
        $offending = @($lines | Where-Object { $_ -match '-Mode\s+(Serve|MailTest)\b|\(Serve mode\)|Serve: 504' -and $_ -notmatch 'former names?|earlier versions' })
        $offending.Count | Should -Be 0 -Because ($offending -join "`n")
    }

    It 'list the renaming in the changelog of the version' {
        $changelog = [IO.File]::ReadAllText((Join-Path $script:Repo 'CHANGELOG.md'))
        $section = [regex]::Match($changelog, '(?ms)^## \[3\.2\.0\].*?(?=^## \[)').Value
        $section | Should -Match '-Mode Serve. is now .-Mode Portal.'
        $section | Should -Match '-Mode MailTest. is now .-Mode MailCheck.'
        $section | Should -Match '4\.0'
    }
}
