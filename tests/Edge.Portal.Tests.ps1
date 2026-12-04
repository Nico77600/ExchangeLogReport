#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The portal of a database of Edge Transport servers: the structure of an Edge report (edge in the description, no list of client access, the figures of the
# Mail flow overview, the mail statistics, the summary and Servers to decommission of an Edge server), and the report and the portal say the same for the same
# period. A database that holds Mailbox servers and Edge servers keeps the Mailbox structure and names its Edge servers; a database of Mailbox servers is
# described as it always was. The fixtures are the Edge fixture (tests\support\EdgeFixture.ps1), alone and with a Mailbox server of the synthetic generator.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-edgeportal-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Edge = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Idle 'EDGE03' -Root $script:Root
    $script:Mixed = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'mixed') -MailboxServer 'DEMO01' -Root $script:Root
    $script:Mailbox = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'mailbox') -Server @() -MailboxServer 'DEMO01' -Root $script:Root
    $script:From = [DateTimeOffset]::new($script:Edge.FirstDay).ToUnixTimeMilliseconds()
    $script:To = $script:From + 2 * 86400000L
    $script:Period = 'from=' + [Uri]::EscapeDataString([DateTimeOffset]::FromUnixTimeMilliseconds($script:From).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")) + '&to=' + [Uri]::EscapeDataString([DateTimeOffset]::FromUnixTimeMilliseconds($script:To).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"))

    function Open-Store([string]$Path) { [ExchangeLogReport.Store]::new($Path, $true, 'synthetic') }
    function Start-Host($Fixture, [string[]]$Listed = @()) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Fixture.Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 60; $o.AggregateTimeoutSeconds = 120; $o.Zone = [TimeZoneInfo]::Utc
        $o.DecommissionServers = [string[]]$Listed; $o.CollectedServers = [string[]]$Fixture.Servers
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(60000)) { throw 'The host did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        $h
    }
    function Get-Answer($HostInfo, [string]$Path) {
        $r = Invoke-WebRequest -Uri ($HostInfo.Url + $Path) -Headers @{ 'X-Portal-Token' = $HostInfo.Token } -SkipHttpErrorCheck -TimeoutSec 120
        if ($r.StatusCode -ne 200) { throw "$Path answered $($r.StatusCode): $($r.Content)" }
        $a = $r.Content | ConvertFrom-Json -AsHashtable -Depth 60
        [void]$a.Remove('cached')
        $a
    }
    function ConvertTo-Canonical($Value) {
        if ($null -eq $Value) { return 'null' }
        if ($Value -is [Collections.IDictionary]) { return '{' + ((@($Value.Keys) | Sort-Object | ForEach-Object { "$_=" + (ConvertTo-Canonical $Value[$_]) }) -join ',') + '}' }
        if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-Canonical $_ }) -join ',') + ']' }
        if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
        [string]$Value
    }
    function New-Report($Fixture, [string[]]$Edge, [string[]]$Listed = @(), [bool]$IsEdge = $true) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:From; $q.EndMs = $script:To; $q.Edge = $IsEdge; $q.EdgeServers = [string[]]$Edge; $q.ConfiguredServers = [string[]]$Fixture.Servers
        $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'; $q.DecommissionServers = [string[]]$Listed
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $store = Open-Store $Fixture.Database
        try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $html = [IO.File]::ReadAllText($result.HtmlPath)
        $text = [regex]::Match($html, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        [pscustomobject]@{ Result = $result; Meta = ($text | ConvertFrom-Json -AsHashtable -Depth 60) }
    }
    $script:EdgeHost = Start-Host $script:Edge @('EDGE01', 'EDGE03')
    $script:EdgeReport = New-Report $script:Edge $script:Edge.Servers @('EDGE01', 'EDGE03')
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if ($h -and -not $h.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($h.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $h.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$h.Task.Wait(15000)
        }
    }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The description of the portal of Edge Transport servers' {
    BeforeAll { $script:Meta = Get-Answer $script:EdgeHost "/api/report-meta?$script:Period" }
    It 'says it is the portal of an Edge report, and keeps the servers of the database' {
        $script:Meta['edge'] | Should -BeTrue
        @($script:Meta['configuredServers']) | Should -Be @('EDGE01', 'EDGE02', 'EDGE03')
        $script:Meta.ContainsKey('edgeServers') | Should -BeFalse
    }
    It 'lists the datasets of an Edge report: no list of users, operations, authentication, client sessions or requests' {
        @($script:Meta['datasets'].Keys | Sort-Object) | Should -Be @('daily', 'messages', 'servers', 'smtp', 'smtpclients')
    }
}

Describe 'The portal of Edge Transport servers says what the report says' {
    It 'gives the Mail flow overview of an Edge report: the same tiles, servers and days' {
        $portal = Get-Answer $script:EdgeHost "/api/views/mail?$script:Period"
        $report = $script:EdgeReport.Meta['ext']['views']['mail']
        $portal['edge'] | Should -BeTrue
        (@($portal['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred', 'late', 'received', 'refused', 'sent')
        (ConvertTo-Canonical $portal['tiles']) | Should -BeExactly (ConvertTo-Canonical $report['tiles'])
        (ConvertTo-Canonical $portal['servers']) | Should -BeExactly (ConvertTo-Canonical $report['servers'])
        (ConvertTo-Canonical $portal['days']) | Should -BeExactly (ConvertTo-Canonical $report['days'])
        $portal['tiles']['received']['count'] | Should -Be 32
    }
    It 'gives the mail statistics of an Edge report: who refused, the hosts, the destinations, the delivery time' {
        $portal = Get-Answer $script:EdgeHost "/api/smtp/statistics?$script:Period"
        $report = $script:EdgeReport.Meta['ext']['mailStatistics']
        $portal['edge'] | Should -BeTrue
        (ConvertTo-Canonical $portal['refusals']) | Should -BeExactly (ConvertTo-Canonical $report['refusals'])
        (ConvertTo-Canonical $portal['hosts']) | Should -BeExactly (ConvertTo-Canonical $report['hosts'])
        (ConvertTo-Canonical $portal['destinations']) | Should -BeExactly (ConvertTo-Canonical $report['destinations'])
        (ConvertTo-Canonical $portal['delivery']) | Should -BeExactly (ConvertTo-Canonical $report['delivery'])
        $portal['tiles']['delivered'] | Should -Be 48
        @($portal['refusals'] | Where-Object { $_['by'] -eq 'Content filtering' }).Count | Should -Be 1
    }
    It 'says what an Edge report says in its summary: what was read, the mail flow, its Health, the servers to decommission, no client access' {
        $portal = Get-Answer $script:EdgeHost "/api/summary?$script:Period"
        $report = $script:EdgeReport.Meta['ext']['views']['summary']
        @($portal['items'] | ForEach-Object { $_['id'] }) | Should -Be @('read', 'mail', 'health', 'decommission')
        @($report['items'] | ForEach-Object { $_['id'] }) | Should -Be @('read', 'mail', 'health', 'decommission')
        foreach ($id in 'mail', 'health', 'decommission') { (@($portal['items'] | Where-Object { $_['id'] -eq $id })[0]['text']) | Should -BeExactly (@($report['items'] | Where-Object { $_['id'] -eq $id })[0]['text']) -Because $id }
        (@($portal['items'] | Where-Object { $_['id'] -eq 'read' })[0]['text']) | Should -Match 'They are Edge Transport servers: they have mail logs only, no client access\.'
    }
    It 'judges a listed Edge server by its two sides, with the figures of the report' {
        $portal = Get-Answer $script:EdgeHost "/api/decommission?$script:Period"
        $report = $script:EdgeReport.Meta['ext']['decommission']
        $portal['listed'] | Should -Be 2
        foreach ($name in 'EDGE01', 'EDGE03') {
            $p = @($portal['servers'] | Where-Object { $_['server'] -eq $name })[0]; $r = @($report['servers'] | Where-Object { $_['server'] -eq $name })[0]
            $p['edge'] | Should -BeTrue
            foreach ($key in 'state', 'used', 'internet', 'organization', 'logs') { (ConvertTo-Canonical $p[$key]) | Should -BeExactly (ConvertTo-Canonical $r[$key]) -Because "$name $key" }
        }
        (@($portal['servers'] | Where-Object { $_['server'] -eq 'EDGE03' })[0]['state']) | Should -Be 'ready'
    }
}

Describe 'The portal of a database of Mailbox servers and Edge servers' {
    BeforeAll {
        $script:MixedHost = Start-Host $script:Mixed
        $script:MixedMeta = Get-Answer $script:MixedHost "/api/report-meta?$script:Period"
    }
    It 'keeps the Mailbox structure and names its Edge servers' {
        $script:MixedMeta['edge'] | Should -BeFalse
        @($script:MixedMeta['edgeServers']) | Should -Be @('EDGE01', 'EDGE02')
        @($script:MixedMeta['datasets'].Keys) | Should -Contain 'users'
        @($script:MixedMeta['datasets'].Keys) | Should -Contain 'sessions'
    }
    It 'gives the Mail flow overview of a Mailbox report, with the Edge servers among its lines, and no tile of an Edge report' {
        $mail = Get-Answer $script:MixedHost "/api/views/mail?$script:Period"
        $mail.ContainsKey('edge') | Should -BeFalse
        $mail['tiles'].ContainsKey('received') | Should -BeFalse
        @($mail['servers'] | ForEach-Object { $_['server'] }) | Should -Be @('DEMO01', 'EDGE01', 'EDGE02')
    }
    It 'leaves the Edge servers out of the verdicts of the summary' {
        $summary = Get-Answer $script:MixedHost "/api/summary?$script:Period"
        (@($summary['items'] | Where-Object { $_['id'] -eq 'usage' })[0]['text']) | Should -Not -Match 'EDGE0'
        "$($summary['caution'])" | Should -Not -Match 'EDGE0'
    }
}

Describe 'The portal of a database of Mailbox servers' {
    It 'is described as it always was: no key for Edge servers, not an Edge portal' {
        $host1 = Start-Host $script:Mailbox
        $meta = Get-Answer $host1 "/api/report-meta?$script:Period"
        $meta['edge'] | Should -BeFalse
        $meta.ContainsKey('edgeServers') | Should -BeFalse
        @($meta.Keys | Sort-Object) | Should -Be @('served', 'title', 'toolVersion', 'generated', 'timeZone', 'timeZoneIana', 'periodStart', 'periodEnd', 'from', 'to', 'firstDay', 'lastDay', 'detailed', 'edge', 'includeRouting', 'includeSessions',
            'slowRequestMs', 'users', 'servers', 'configuredServers', 'notes', 'clientRowsMax', 'scanBudgetMs', 'aggregateTimeoutSeconds', 'longRunningPatterns', 'help', 'reasons', 'datasets', 'ext', 'data' | Sort-Object)
        @($meta['datasets'].Keys) | Should -Contain 'users'
        $mail = Get-Answer $host1 "/api/views/mail?$script:Period"
        $mail.ContainsKey('edge') | Should -BeFalse
        (@($mail['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred', 'highestQueue', 'late', 'unresolved')
        $stats = Get-Answer $host1 "/api/smtp/statistics?$script:Period"
        $stats.ContainsKey('hosts') | Should -BeFalse
        $stats.ContainsKey('edge') | Should -BeFalse
    }
}
