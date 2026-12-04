#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The size of mail.que in the description of the report (ext.views.queueDatabase) and in the portal (GET /api/queues/database): one reading for each hour of
# collection, the free space of the volume, the servers that have no reading, a long period merged into steps, the same figures in both, and nothing changed
# in the queue history that was there before (ext.queues).

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-serve-qdb-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Counter = 0
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Start = [DateTimeOffset]::new(2026, 11, 24, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $script:Hour = 3600000L
    $script:Period = 'from=2026-11-24T00%3A00%3A00Z&to=2026-11-26T00%3A00%3A00Z'

    # A database of schema 15 with the given size rows: (server, hour index, bytes, free, total).
    function New-Database([object[]]$Rows = @()) {
        $script:Counter++
        $path = Join-Path $script:Work "db$script:Counter.sqlite"
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        try {
            if ($Rows.Count) {
                $values = foreach ($r in $Rows) {
                    '({0},''{1}'',''QueueDatabase'',''mail.que'',{2},{3},{4})' -f ($script:Start + [long]$r[1] * $script:Hour), $r[0], $r[2], $(if ($null -eq $r[3]) { 'NULL' } else { $r[3] }), $(if ($null -eq $r[4]) { 'NULL' } else { $r[4] })
                }
                $store.Exec('INSERT INTO size_hour(hour_ms, server, kind, name, bytes, volume_free, volume_total) VALUES' + ($values -join ',') + ';')
            }
        }
        finally { $store.Dispose() }
        return $path
    }
    # The description of a report of a database: its ext, for the servers given.
    function Get-Ext([string]$Path, [string[]]$Servers, [long]$From = $script:Start, [long]$To = ($script:Start + 48 * $script:Hour), [bool]$Queues = $true) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $From; $q.EndMs = $To; $q.OutputFolder = Join-Path $script:Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.ConfiguredServers = [string[]]$Servers; $q.Queues = $Queues
        $store = [ExchangeLogReport.Store]::new($Path, $true, 'synthetic')
        try { [ExchangeLogReport.ReportBuilder]::Build($store, $q).Ext } finally { $store.Dispose() }
    }
    function Start-Portal([string]$Path) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 20; $o.AggregateTimeoutSeconds = 30; $o.Zone = [TimeZoneInfo]::Utc
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        return $h
    }
    function Get-Answer($Portal, [string]$Path) {
        Invoke-WebRequest -Uri ($Portal.Url + $Path) -Headers @{ 'X-Portal-Token' = $Portal.Token } -SkipHttpErrorCheck -TimeoutSec 30
    }
    function ConvertTo-Canonical($Value) { ($Value | ConvertTo-Json -Depth 12 -Compress) }

    # Two servers with one reading for each hour of two days, the first growing; a third server that was collected but has no reading yet.
    $script:Rows = @(
        foreach ($h in 0..47) { , @('EXCH01', $h, (1GB + $h * 10MB), (100GB - $h * 50MB), 500GB) }
        foreach ($h in 0..23) { , @('EXCH02', $h, (200MB), $null, $null) }
    )
    $script:Database = New-Database $script:Rows
    $script:Empty = New-Database
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($h.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $h.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$h.Task.Wait(15000)
        }
    }
    Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'The size of mail.que in the description of the report' {
    BeforeAll { $script:Ext = Get-Ext $script:Database @('EXCH01', 'EXCH02', 'EXCH03') }

    It 'lists each server of the report with its readings, the last one, and since when they exist' {
        $d = $script:Ext['views']['queueDatabase']
        $d['available'] | Should -BeTrue
        @($d['servers'] | ForEach-Object { $_['server'] }) | Should -Be @('EXCH01', 'EXCH02', 'EXCH03')
        $one = $d['servers'][0]
        @($one['points']).Count | Should -Be 48
        $one['stepHours'] | Should -Be 1
        $first = @($one['points'])[0]; $last = @($one['points'])[47]
        $first[0] | Should -Be ([long]($script:Start / 1000))
        $first[1] | Should -Be 1GB
        $last[1] | Should -Be (1GB + 47 * 10MB)
        $last[2] | Should -Be (100GB - 47 * 50MB)
        $last[3] | Should -Be 500GB
        @($one['latest']) | Should -Be @($last)
        $one['since'] | Should -Be ([long]($script:Start / 1000))
    }

    It 'keeps a reading whose volume was not read, with nothing for the space, and a server that has none, with nothing at all' {
        $two = $script:Ext['views']['queueDatabase']['servers'][1]
        @($two['points']).Count | Should -Be 24
        @($two['latest'])[1] | Should -Be 200MB
        @($two['latest'])[2] | Should -BeNullOrEmpty
        @($two['latest'])[3] | Should -BeNullOrEmpty
        $three = $script:Ext['views']['queueDatabase']['servers'][2]
        @($three['points']).Count | Should -Be 0
        $three['latest'] | Should -BeNullOrEmpty
        $three['since'] | Should -BeNullOrEmpty
    }

    It 'says when the readings began for a period that holds none of them' {
        $ext = Get-Ext $script:Database @('EXCH01') ($script:Start + 100 * $script:Hour) ($script:Start + 120 * $script:Hour)
        $one = $ext['views']['queueDatabase']['servers'][0]
        @($one['points']).Count | Should -Be 0
        $one['latest'] | Should -BeNullOrEmpty
        $one['since'] | Should -Be ([long]($script:Start / 1000))
    }

    It 'lists the servers of the selection only' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Start; $q.EndMs = $script:Start + 48 * $script:Hour; $q.OutputFolder = Join-Path $script:Work 'selection'
        $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.ConfiguredServers = [string[]]@('EXCH01', 'EXCH02'); $q.Servers = [string[]]@('exch02')
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $ext = [ExchangeLogReport.ReportBuilder]::Build($store, $q).Ext } finally { $store.Dispose() }
        @($ext['views']['queueDatabase']['servers'] | ForEach-Object { $_['server'] }) | Should -Be @('EXCH02')
    }

    It 'merges a long period into steps of hours, keeps the last reading of each step and never more points than the history of the queues' {
        $rows = @(foreach ($h in 0..5999) { , @('EXCH01', $h, (1GB + $h * 1KB), (50GB), 100GB) })
        $path = New-Database $rows
        $ext = Get-Ext $path @('EXCH01') $script:Start ($script:Start + 6000 * $script:Hour)
        $one = $ext['views']['queueDatabase']['servers'][0]
        $one['stepHours'] | Should -Be 2
        @($one['points']).Count | Should -BeLessOrEqual 4000
        @($one['points']).Count | Should -Be 3000
        @($one['points'])[0][1] | Should -Be (1GB + 1KB)
        @($one['points'])[2999][1] | Should -Be (1GB + 5999 * 1KB)
        @($one['latest'])[1] | Should -Be (1GB + 5999 * 1KB)
    }

    It 'adds the key and changes nothing of what was there: the queue history is the same with and without the sizes' {
        $without = Get-Ext $script:Empty @('EXCH01', 'EXCH02', 'EXCH03')
        ConvertTo-Canonical $script:Ext['queues'] | Should -BeExactly (ConvertTo-Canonical $without['queues'])
        $without['views']['queueDatabase']['servers'][0]['latest'] | Should -BeNullOrEmpty
        @($script:Ext.Keys | Where-Object { $_ -notin $without.Keys }) | Should -BeNullOrEmpty
    }

    It 'is not built when the queue history is switched off' {
        $ext = Get-Ext $script:Database @('EXCH01') -Queues $false
        $ext['queues']['available'] | Should -BeFalse
        ($ext.ContainsKey('views') -and $ext['views'].ContainsKey('queueDatabase')) | Should -BeFalse
    }
}

Describe 'The size of mail.que in the portal' {
    BeforeAll { $script:Portal = Start-Portal $script:Database }

    It 'answers with the figures of the report for the same period' {
        $answer = Get-Answer $script:Portal "/api/queues/database?$script:Period"
        $answer.StatusCode | Should -Be 200
        $answer.Headers['Content-Type'] | Should -Match 'application/json'
        $portal = $answer.Content | ConvertFrom-Json
        $portal.available | Should -BeTrue
        $report = Get-Ext $script:Database @('EXCH01', 'EXCH02')
        $theirs = ConvertTo-Canonical ($report['views']['queueDatabase']['servers'])
        ConvertTo-Canonical $portal.servers | Should -BeExactly $theirs
    }

    It 'narrows to the server of the selection and takes no other parameter than the selection' {
        $one = (Get-Answer $script:Portal "/api/queues/database?$script:Period&server=EXCH02").Content | ConvertFrom-Json
        @($one.servers).Count | Should -Be 1
        $one.servers[0].server | Should -Be 'EXCH02'
        (Get-Answer $script:Portal "/api/queues/database?$script:Period&bogus=1").StatusCode | Should -Be 400
    }

    It 'leaves the answer of /api/queues as it was' {
        $with = (Get-Answer $script:Portal "/api/queues?$script:Period").Content
        $other = Start-Portal $script:Empty
        $without = (Get-Answer $other "/api/queues?$script:Period").Content
        ($with -replace '^\{"cached":(true|false),', '{') | Should -BeExactly ($without -replace '^\{"cached":(true|false),', '{')
    }
}
