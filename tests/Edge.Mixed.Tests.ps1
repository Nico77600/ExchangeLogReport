#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# A report of Mailbox servers and Edge Transport servers: it keeps the Mailbox structure; its Edge servers are lines of Mail flow, they are not in client access
# and usage (no "No real usage" verdict for a server that cannot have users), SMTP destinations is built for them, the judgment of a listed Edge server is the one of
# an Edge server. The fixture is the Edge fixture (tests\support\EdgeFixture.ps1) with a Mailbox server of the synthetic generator in the same database.
# The page is in Page.EdgeMixed.Tests.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-mixed-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'mixed') -MailboxServer 'DEMO01' -Idle 'EDGE03' -Root $script:Root
    $script:Source = $script:Fixture.Database
    $script:Edges = @('EDGE01', 'EDGE02', 'EDGE03')
    $script:All = @('DEMO01') + $script:Edges
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $script:To = $script:From + 2 * 86400000L

    function Open-Store([string]$Path, [bool]$ReadOnly = $true) { [ExchangeLogReport.Store]::new($Path, $ReadOnly, 'synthetic') }
    function New-Report([string]$Name, [hashtable]$Options = @{}, [bool]$Detailed = $true, [string[]]$Servers = @(), [string[]]$Configured = $script:All, [string[]]$EdgeServers = $script:Edges) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:From; $q.EndMs = $script:To; $q.Edge = $false; $q.EdgeServers = [string[]]$EdgeServers; $q.ConfiguredServers = [string[]]$Configured; $q.Servers = [string[]]$Servers
        $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $true; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
        $store = Open-Store $script:Source $true
        try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $html = [IO.File]::ReadAllText($result.HtmlPath)
        $text = [regex]::Match($html, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        [pscustomobject]@{ Result = $result; Meta = ($text | ConvertFrom-Json -AsHashtable -Depth 50); Text = $text }
    }
    $script:Mixed = New-Report 'mixed'
    $script:Mailbox = New-Report 'mailbox' @{} $true @('DEMO01') @('DEMO01') @()
}

AfterAll {
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'A report of Mailbox servers and Edge Transport servers' {
    It 'is not an Edge report, and says which of its servers are Edge servers; a report of Mailbox servers says nothing of it' {
        $script:Mixed.Result.Edge | Should -BeFalse
        @($script:Mixed.Result.EdgeServers) | Should -Be $script:Edges
        $script:Mixed.Meta['edge'] | Should -BeFalse
        @($script:Mixed.Meta['edgeServers']) | Should -Be $script:Edges
        $script:Mailbox.Meta.ContainsKey('edgeServers') | Should -BeFalse
        $script:Mailbox.Result.Edge | Should -BeFalse
    }
    It 'builds the SMTP destinations of its Edge servers, and of them only' {
        $script:Mixed.Result.Counts.ContainsKey('smtpdestinations') | Should -BeTrue
        $script:Mailbox.Result.Counts.ContainsKey('smtpdestinations') | Should -BeFalse
        $csv = @(Import-Csv -LiteralPath (Join-Path $script:Mixed.Result.Folder 'ExchangeLogs-SmtpDestinations.csv') -Delimiter ';')
        $csv.Count | Should -BeGreaterThan 3
        foreach ($row in $csv) { foreach ($name in ($row.Servers -split ', ')) { $name | Should -Match '^EDGE0[12]$' } }
        @($csv | Where-Object { $_.Servers -match 'DEMO' }).Count | Should -Be 0
        $script:Mixed.Meta['datasets'].ContainsKey('smtpdestinations') | Should -BeTrue
    }
    It 'builds the SMTP destinations of the Edge servers of the server chosen, and none when a Mailbox server alone is chosen' {
        $one = New-Report 'one-edge' @{} $true @('EDGE01')
        $csv = @(Import-Csv -LiteralPath (Join-Path $one.Result.Folder 'ExchangeLogs-SmtpDestinations.csv') -Delimiter ';')
        $csv.Count | Should -BeGreaterThan 0
        foreach ($row in $csv) { $row.Servers | Should -Be 'EDGE01' }
        $none = New-Report 'one-mailbox' @{} $true @('DEMO01')
        $none.Result.Counts.ContainsKey('smtpdestinations') | Should -BeFalse
    }
    It 'lists its Edge servers as lines of Mail flow, with the figures of the Mailbox overview and no tile of an Edge report' {
        $mail = $script:Mixed.Meta['ext']['views']['mail']
        $mail['available'] | Should -BeTrue
        $mail.ContainsKey('edge') | Should -BeFalse
        @($mail['servers'] | ForEach-Object { $_['server'] }) | Should -Be $script:All
        $mail['tiles'].ContainsKey('highestQueue') | Should -BeTrue
        $mail['tiles'].ContainsKey('received') | Should -BeFalse
    }
    It 'does not judge an Edge server by what it cannot have: its verdict is its mail flow, never No real usage' {
        $csv = @(Import-Csv -LiteralPath (Join-Path $script:Mixed.Result.Folder 'ExchangeLogs-Servers.csv') -Delimiter ';')
        ($csv | Where-Object { $_.Server -eq 'EDGE01' }).Verdict | Should -Be 'Mail flow only'
        ($csv | Where-Object { $_.Server -eq 'EDGE03' }).Verdict | Should -Be 'No mail flow'
        ($csv | Where-Object { $_.Server -eq 'DEMO01' }).Verdict | Should -Not -Match 'Mail flow only|No mail flow'
        # The servers file of a report of Edge servers only keeps the verdicts it had.
        $edge = New-Report 'edge-only' @{ Edge = $true } $true $script:Edges $script:Edges $script:Edges
        $edgeCsv = @(Import-Csv -LiteralPath (Join-Path $edge.Result.Folder 'ExchangeLogs-Servers.csv') -Delimiter ';')
        $edgeCsv.Count | Should -Be 3
        ($edgeCsv | Where-Object { $_.Server -eq 'EDGE03' }).Verdict | Should -Be 'No real usage'
    }
    It 'gives client access and usage the figures of the Mailbox server alone' {
        foreach ($view in 'client', 'usage') {
            $mixed = $script:Mixed.Meta['ext']['views'][$view]; $alone = $script:Mailbox.Meta['ext']['views'][$view]
            $mixed['available'] | Should -BeTrue
            ($mixed['tiles'] | ConvertTo-Json -Depth 8 -Compress) | Should -Be ($alone['tiles'] | ConvertTo-Json -Depth 8 -Compress) -Because $view
        }
        $script:Mixed.Meta['ext']['views']['usage']['users'] | Should -Be $script:Mailbox.Meta['ext']['views']['usage']['users']
    }
    It 'leaves the Edge servers out of the sentences about usage: no server without real usage, no caution' {
        $summary = $script:Mixed.Meta['ext']['views']['summary']
        $usage = @($summary['items'] | Where-Object { $_['id'] -eq 'usage' })
        $usage.Count | Should -Be 1
        $usage[0]['text'] | Should -Not -Match 'EDGE0'
        "$($summary['caution'])" | Should -Not -Match 'EDGE0'
        (@($summary['items'] | Where-Object { $_['id'] -eq 'read' })[0]['text']) | Should -Match 'DEMO01, EDGE01, EDGE02, EDGE03'
        @($summary['items'] | ForEach-Object { $_['id'] }) | Should -Be @('read', 'mail', 'client', 'usage', 'health')
    }
    It 'counts the Edge servers apart in the command line box, and says its Mail flow as a report of Mailbox servers does' {
        $r = & (Get-Module ExchangeLogReport) { param($report) Get-ExlReportSummaryValue -Report $report -ReportType Detailed -DecommissionServers @() } $script:Mixed.Result
        $r['Servers'][1] | Should -Match '^4 in the report · \d+ really used · 3 Edge Transport$'
        @($r.Keys) | Should -Contain 'Client access'
        @($r.Keys) | Should -Contain 'Usage'
        (@($r['Mail flow']) -join "`n") | Should -Not -Match 'received from the Internet'
    }
    It 'judges a listed Edge server by its two sides and a listed Mailbox server as it always did' {
        $listed = New-Report 'listed' @{ DecommissionServers = [string[]]@('DEMO01', 'EDGE03', 'EDGE01') }
        $servers = @($listed.Result.Ext['decommission']['servers'])
        ($servers | Where-Object { $_['server'] -eq 'DEMO01' })['edge'] | Should -BeNullOrEmpty
        ($servers | Where-Object { $_['server'] -eq 'DEMO01' }).ContainsKey('clientAccess') | Should -BeTrue
        ($servers | Where-Object { $_['server'] -eq 'EDGE03' })['edge'] | Should -BeTrue
        ($servers | Where-Object { $_['server'] -eq 'EDGE03' })['state'] | Should -Be 'ready'
        ($servers | Where-Object { $_['server'] -eq 'EDGE01' })['state'] | Should -Be 'notReady'
    }
    It 'passes through the anonymised export without a warning' {
        # The servers of the scope: the Mailbox server and the Edge server whose logs hold no mail.
        $anonymous = New-Report 'anonymous' @{ Anonymise = $true } $true @('DEMO01', 'EDGE03')
        $anonymous.Result.Warnings | Should -BeNullOrEmpty
        # The names of the servers are kept by the anonymised export, as the other lists of servers of the description keep them.
        @($anonymous.Meta['edgeServers']) | Should -Be $script:Edges
        @($anonymous.Meta['configuredServers']) | Should -Be $script:All
        @($anonymous.Meta['servers']) | Should -Be @('DEMO01', 'EDGE03')
        $anonymous.Meta['ext']['views']['mail']['available'] | Should -BeTrue
    }
}
