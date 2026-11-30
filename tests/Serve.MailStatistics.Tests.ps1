#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The portal call GET /api/smtp/statistics: the same figures as the engine, the parameters it takes, the limits and the answers while the queues of
# the hourly tables are not empty, and the summary the report description carries. The database is the mail fixture collected once; the figures
# of the engine are checked against their reference in MailStatistics.Tests.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-servestat-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Period = 'from=2026-11-19T00%3A00%3A00Z&to=2026-11-20T00%3A00%3A00Z'

    function New-MailDatabase([string]$Name) {
        $folder = Join-Path $script:Work $Name
        [void][IO.Directory]::CreateDirectory($folder)
        $fixture = Join-Path $PSScriptRoot 'fixtures\Mail\EXCH01'
        $q = { param($v) "'" + $v.Replace("'", "''") + "'" }
        $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1')
        $noise = foreach ($e in $defaults.Noise.GetEnumerator() | Sort-Object Key) { $items = @($e.Value | ForEach-Object { & $q ([string]$_) }); "$($e.Key) = @($($items -join ','))" }
        $config = @"
@{
    Servers = @(@{ Name = 'EXCH01'; Role = 'Mailbox'; ExchangePath = $(& $q $fixture); IisLogPath = $(& $q (Join-Path $folder 'iis')); TransportLogPath = $(& $q $fixture) })
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0; InternalDomains = @('contoso.com') }
    Storage = @{ DatabasePath = $(& $q (Join-Path $folder 'db.sqlite')) }
    Report = @{ OutputPath = $(& $q (Join-Path $folder 'out')); Formats = @('Csv') }
    Logging = @{ Path = $(& $q (Join-Path $folder 'logs')) }
    Mail = @{ Enabled = `$false }
}
"@
        $path = Join-Path $folder 'config.psd1'
        [IO.File]::WriteAllText($path, $config, [Text.UTF8Encoding]::new($false))
        $settings = Import-ExlConfiguration -Path $path -Root $script:Root
        $store = Open-ExlStore -Settings $settings
        try {
            $runId = $store.StartRun('Collect', 'T', 'T', '3.1.0')
            $collection = Invoke-ExlCollection -Store $store -Settings $settings -RunId $runId 6>$null
            if ($collection.Errors) { throw 'The collection of the mail fixture failed.' }
            $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
        } finally { $store.Dispose() }
        $settings.Storage.DatabasePath
    }
    function Start-Portal([string]$Path) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json')
        $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60; $o.MaxConcurrency = 4
        $o.Zone = [TimeZoneInfo]::Utc
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
            if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
            if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
            Start-Sleep -Milliseconds 20
        }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($portal)
        $portal
    }
    function Request($Portal, [string]$Path, [bool]$Token = $true) {
        $headers = @{}
        if ($Token) { $headers['X-Portal-Token'] = $Portal.Token }
        Invoke-WebRequest -Uri ($Portal.Url + $Path) -Headers $headers -SkipHttpErrorCheck -TimeoutSec 60
    }
    function Get-Json($Response) { $Response.Content | ConvertFrom-Json -AsHashtable -Depth 30 }

    $script:Database = New-MailDatabase 'fixture'
    $script:Portal = Start-Portal $script:Database
}

AfterAll {
    foreach ($p in $script:Hosts) {
        if (-not $p.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($p.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $p.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$p.Task.Wait(15000)
        }
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Portal: mail statistics' {
    It 'answers with the figures of the fixture in the shape of the report description' {
        $response = Request $script:Portal "/api/smtp/statistics?$script:Period"
        $response.StatusCode | Should -Be 200
        $stats = Get-Json $response
        $stats['available'] | Should -BeTrue
        foreach ($key in 'since', 'tiles', 'hourly', 'delivery', 'size', 'connectors', 'tls', 'domains', 'relays', 'refusals', 'notes') { $stats.ContainsKey($key) | Should -BeTrue -Because $key }
        $stats['tiles']['messages'] | Should -Be 15
        $stats['tiles']['transactions'] | Should -Be 21
        $stats['hourly']['unit'] | Should -BeExactly 'hour'
        $stats['hourly']['zone'] | Should -BeExactly 'report'
        ($stats['hourly']['rows'] | ForEach-Object { $_[1] } | Measure-Object -Sum).Sum | Should -Be 15
        $stats['notes'][0] | Should -BeExactly 'Delivery time on the collected servers.'
        $stats['delivery']['bounds'].Count | Should -Be 9
        $stats['delivery']['counts'].Count | Should -Be 10
        $stats['size']['bounds'].Count | Should -Be 5
        $stats['size']['counts'].Count | Should -Be 6
        @($stats['connectors']).Count | Should -Be 3
        $stats['domains']['sender'][0]['domain'] | Should -BeExactly 'contoso.com'
    }

    It 'gives the same figures as the report for the same period' {
        $stats = Get-Json (Request $script:Portal "/api/smtp/statistics?$script:Period")
        $store = [ExchangeLogReport.Store]::new($script:Database, $false, 'synthetic')
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.StartMs = 1795046400000L; $q.EndMs = 1795046400000L + 86400000
            $q.OutputFolder = Join-Path $script:Work 'report'; [void][IO.Directory]::CreateDirectory($q.OutputFolder)
            $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
            $report = [ExchangeLogReport.ReportBuilder]::Build($store, $q)
            $ext = $report.Ext['mailStatistics']
            foreach ($tile in 'messages', 'transactions', 'refused', 'deferred', 'delivered', 'medianMs', 'p95Ms') { $stats['tiles'][$tile] | Should -Be $ext['tiles'][$tile] -Because $tile }
            ($stats['hourly']['rows'] | ForEach-Object { $_ -join ',' }) -join ';' | Should -BeExactly (($ext['hourly']['rows'] | ForEach-Object { $_ -join ',' }) -join ';')
            @($stats['connectors']).Count | Should -Be @($ext['connectors']).Count
            @($stats['refusals']).Count | Should -Be @($ext['refusals']).Count
        } finally { $store.Dispose() }
    }

    It 'takes the direction in any letter case and under the names of the portal and of the SMTP logs' {
        foreach ($name in 'Inbound', 'inbound', 'RECEIVE', 'incoming') {
            $stats = Get-Json (Request $script:Portal "/api/smtp/statistics?$script:Period&direction=$name")
            $stats['tiles']['messages'] | Should -Be 10 -Because $name
        }
        foreach ($name in 'Outbound', 'send', 'Outgoing') {
            $stats = Get-Json (Request $script:Portal "/api/smtp/statistics?$script:Period&direction=$name")
            $stats['tiles']['messages'] | Should -Be 5 -Because $name
        }
        $bad = Request $script:Portal "/api/smtp/statistics?$script:Period&direction=sideways"
        $bad.StatusCode | Should -Be 400
        (Get-Json $bad)['error']['code'] | Should -BeExactly 'InvalidDirection'
        (Request $script:Portal "/api/smtp/statistics?$script:Period&direction=Inbound&direction=Outbound").StatusCode | Should -Be 400
    }

    It 'selects a server without regard to case' {
        (Get-Json (Request $script:Portal "/api/smtp/statistics?$script:Period&server=exch01"))['tiles']['messages'] | Should -Be 15
        $other = Request $script:Portal "/api/smtp/statistics?$script:Period&server=EXCH02"
        $other.StatusCode | Should -Be 200
        (Get-Json $other)['available'] | Should -BeFalse
    }

    It 'refuses a selection of more than 31 days and a call without the token' {
        $over = Request $script:Portal '/api/smtp/statistics?from=2026-10-01T00%3A00%3A00Z&to=2026-11-02T00%3A00%3A01Z'
        $over.StatusCode | Should -Be 422
        (Get-Json $over)['error']['code'] | Should -BeExactly 'PeriodTooLarge'
        (Request $script:Portal "/api/smtp/statistics?$script:Period" $false).StatusCode | Should -Be 401
    }

    It 'says it has no statistic for one user instead of a figure that is not theirs' {
        $stats = Get-Json (Request $script:Portal "/api/smtp/statistics?$script:Period&user=alice")
        $stats['available'] | Should -BeFalse
        $stats['reason'] | Should -BeExactly 'UserFilter'
    }

    It 'says in the description of the report that the statistics exist, and carries no figure: the tab reads them from /api/smtp/statistics' {
        $meta = Get-Json (Request $script:Portal "/api/report-meta?$script:Period")
        $ext = $meta['ext']['mailStatistics']
        $ext['available'] | Should -BeTrue
        $ext['served'] | Should -BeTrue
        foreach ($key in 'tiles', 'domains', 'hourly') { $ext.ContainsKey($key) | Should -BeFalse -Because $key }
        (Get-Json (Request $script:Portal "/api/smtp/statistics?$script:Period"))['tiles']['messages'] | Should -Be 15
    }

    It 'answers 503 while the hourly statistics wait to be counted, then answers again' {
        $path = Join-Path $script:Work 'pending.sqlite'
        Copy-Item -LiteralPath $script:Database -Destination $path
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        try {
            $store.Exec('PRAGMA journal_mode=DELETE;')
            $store.Exec('INSERT INTO mail_stat_dirty SELECT id FROM message_rollup WHERE id=1;')
        } finally { $store.Dispose() }
        $portal = Start-Portal $path
        $pending = Request $portal "/api/smtp/statistics?$script:Period"
        $pending.StatusCode | Should -Be 503
        (Get-Json $pending)['error']['code'] | Should -BeExactly 'MailStatPending'
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        try { $store.RefreshServeRollups() } finally { $store.Dispose() }
        $again = Request $portal "/api/smtp/statistics?$script:Period"
        $again.StatusCode | Should -Be 200
        (Get-Json $again)['tiles']['messages'] | Should -Be 15
    }
}
