#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The command line of an Edge Transport report: the box that closes a report run (Get-ExlReportSummaryValue) and -Mode Status, which follow the views of the
# page, Mail flow and Health, and have no client access. The Edge fixture (tests\support\EdgeFixture.ps1) is collected once; the report is the one a run builds.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-edgecli-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Root $script:Root
    $script:Settings = Import-ExlConfiguration -Path $script:Fixture.Config -Root $script:Root
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $script:Dot = [char]0x00B7
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try {
        $period = [pscustomobject]@{ StartMs = $script:From; EndMs = $script:From + 2 * 86400000L }
        $script:Report = New-ExlReport -Store $store -Settings $script:Settings -Period $period -ReportType Detailed
    } finally { $store.Dispose() }
    function Get-Summary($Report, [string]$Type = 'Detailed', [string[]]$Listed = @()) {
        & (Get-Module ExchangeLogReport) { param($r, $t, $l) Get-ExlReportSummaryValue -Report $r -ReportType $t -DecommissionServers $l } $Report $Type $Listed
    }
    function Get-Status($Settings) {
        & (Get-Module ExchangeLogReport) { param($se) $store = Open-ExlStore -Settings $se -ReadOnly; try { Show-ExlStatus -Store $store -Settings $se } finally { $store.Dispose() } } $Settings 6>&1 | Out-String
    }
}

AfterAll {
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The summary box of an Edge Transport report' {
    It 'knows the report is an Edge report: its result says so' {
        $script:Report.Edge | Should -BeTrue
    }
    It 'groups what it found by view: the servers and Mail flow, and no Client access, no Usage' {
        $r = Get-Summary $script:Report
        @($r.Keys) | Should -Be @('Servers', 'Mail flow')
        $r['Servers'] | Should -Be @('Server', "2 in the report $script:Dot Edge Transport")
    }
    It 'says in Mail flow the SMTP clients and destinations, the messages, what came in, went out and was refused, what was slow or deferred, and the back pressure' {
        $r = Get-Summary $script:Report
        $r['Mail flow'][0] | Should -Be 'Mail'
        $lines = @($r['Mail flow'] | Select-Object -Skip 1)
        $lines[0] | Should -Match "^\d+ SMTP client\(s\) $script:Dot 5 SMTP destination\(s\)$"
        $lines | Should -Contain "32 received from the Internet $script:Dot 16 sent to the Internet $script:Dot 52 refused during SMTP"
        $lines | Should -Contain "12 slower than 5 min $script:Dot 8 deferrals"
        $lines | Should -Contain "back pressure 8 min (EDGE01, estimate)"
        ($lines -join "`n") | Should -Not -Match 'highest queue|not delivered or pending'
    }
}

Describe '-Mode Status of Edge Transport servers' {
    It 'has no line of client access, and names the groups of sources by view: Mail flow, then Health' {
        $text = Get-Status $script:Settings
        $text | Should -Not -Match 'Client access:'
        $text | Should -Match 'Mail flow: \d'
        $text | Should -Match 'Mail flow\s+SmtpReceive, SmtpSend, Tracking'
        $text | Should -Match '(?s)Mail flow\s+SmtpReceive.*Health\s+performance counters \(collector set, one sample per minute\)'
        $text | Should -Match 'Performance counters: not collected \(Sources\.PerformanceCounters is off\)'
    }
    It 'keeps the line of client access for a configuration that has a Mailbox server' {
        $mixed = Import-ExlConfiguration -Path $script:Fixture.Config -Root $script:Root
        $mixed.Servers[0].Role = 'Mailbox'
        $text = Get-Status $mixed
        $text | Should -Match 'Client access: \d'
        $text | Should -Not -Match 'Health\s+performance counters \(collector set'
    }
}
