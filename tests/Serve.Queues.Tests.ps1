#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# GET /api/queues of the portal: the queue history of a selection, read with the code of the report. The database is collected from the transport
# fixtures (their dates moved to yesterday) and a few message tracking events, then served by a real host on a free port.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Fixtures = Join-Path $PSScriptRoot 'fixtures\Transport'
    $script:Day = [DateTime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $script:Stamp = $script:Day.Replace('-', '')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-serve-queues-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Hosts = [Collections.Generic.List[object]]::new()

    function Write-Text([string]$Path, [string]$Text) {
        [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
        [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
        [IO.File]::SetLastWriteTimeUtc($Path, [DateTime]::UtcNow.AddMinutes(-30))
    }
    function Get-Fixture([string]$Name) { [IO.File]::ReadAllText((Join-Path $script:Fixtures $Name)).Replace('2026-11-19', $script:Day) }
    function Get-Json([string]$Path) {
        $headers = @{ 'X-Portal-Token' = $script:Http.Token }
        Invoke-WebRequest -Uri ($script:Http.Url + $Path) -Headers $headers -SkipHttpErrorCheck -TimeoutSec 30
    }

    $dir = Join-Path $script:Work 'lab'
    $exchange = Join-Path $dir 'logs-src\EXCH01\Exchange'
    Write-Text (Join-Path $exchange "TransportRoles\Logs\Hub\QueueViewer\TRANSPORTQUEUE$script:Stamp-1.LOG") (Get-Fixture 'QueueLog\TRANSPORTQUEUE20261119-1.LOG')
    Write-Text (Join-Path $exchange "TransportRoles\Logs\Hub\Connectivity\CONNECTLOG$script:Stamp-1.LOG") (Get-Fixture 'Connectivity\CONNECTLOG20261119-1.LOG')
    $fields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data'.Split(',')
    $row = { param($time, $event, $internal, $id) $v = @{ 'date-time' = "${script:Day}T$time.000Z"; 'server-hostname' = 'EXCH01'; source = 'SMTP'; 'event-id' = $event; 'internal-message-id' = $internal; 'message-id' = "<$id@contoso.example>"
            'recipient-address' = 'bob@fabrikam.example'; 'recipient-status' = '250 2.1.5 Recipient OK'; 'total-bytes' = '2000'; 'recipient-count' = '1'; 'sender-address' = 'alice@contoso.example'; directionality = 'Originating'; 'message-subject' = 'Hello' }
        ($fields | ForEach-Object { $v[$_] }) -join ',' }
    $lines = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', "#Fields: $($fields -join ',')",
        (& $row '08:01:00' 'RECEIVE' '1001' 'm1'), (& $row '08:01:04' 'SEND' '1001' 'm1'), (& $row '08:02:00' 'DEFER' '1002' 'm2'), (& $row '08:03:00' 'DEFER' '1002' 'm2'))
    Write-Text (Join-Path $exchange "TransportRoles\Logs\MessageTracking\MSGTRK$script:Stamp-1.LOG") (($lines -join "`r`n") + "`r`n")

    $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
    $block = "Servers = @(`r`n        @{ Name = 'EXCH01'; ExchangePath = '$exchange' }`r`n    )"
    $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', $block.Replace('$', '$$'))
    $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'").Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0')
    [IO.File]::WriteAllText((Join-Path $dir 'test.config.psd1'), $text, [Text.UTF8Encoding]::new($true))
    $script:Settings = Import-ExlConfiguration -Path (Join-Path $dir 'test.config.psd1') -Root $script:Root
    $store = Open-ExlStore -Settings $script:Settings
    try {
        $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
        $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r 6>$null } $script:Settings $store $run
        $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
    } finally { $store.Dispose() }
    $script:Database = $script:Settings.Storage.DatabasePath

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 20; $o.AggregateTimeoutSeconds = 30; $o.MaxConcurrency = 4
    $o.Zone = [TimeZoneInfo]::Utc
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Host stopped before ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Ready timeout.' }
        Start-Sleep -Milliseconds 50
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Http = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
    $script:Period = "from=${script:Day}T00%3A00%3A00Z&to=${script:Day}T23%3A59%3A59Z"
    $script:Answer = Get-Json "/api/queues?$script:Period"

    # A second host on the same database that has answered nothing yet.
    $fresh = [ExchangeLogReport.ServeOptions]::new()
    $fresh.DatabasePath = $script:Database; $fresh.WebRoot = Join-Path $script:Root 'templates'; $fresh.Port = 0; $fresh.NoBrowser = $true
    $fresh.ReadyFile = Join-Path $script:Work 'ready-fresh.json'; $fresh.ReadyFileWithToken = $true; $fresh.RequestTimeoutSeconds = 20; $fresh.AggregateTimeoutSeconds = 30
    $fresh.Zone = [TimeZoneInfo]::Utc; $fresh.Notices = [ExchangeLogReport.ServeNotices]::new()
    $freshTask = [ExchangeLogReport.ServeHost]::RunAsync($fresh, [Threading.CancellationToken]::None)
    if (-not $fresh.Notices.Started.Wait(30000)) { throw 'The second host did not start.' }
    $freshReady = Get-Content -LiteralPath $fresh.ReadyFile -Raw | ConvertFrom-Json
    $script:Fresh = [pscustomobject]@{ Task = $freshTask; Url = $freshReady.url.TrimEnd('/'); Token = $freshReady.token }
    function Get-FreshJson([string]$Path) {
        Invoke-WebRequest -Uri ($script:Fresh.Url + $Path) -Headers @{ 'X-Portal-Token' = $script:Fresh.Token } -SkipHttpErrorCheck -TimeoutSec 30
    }
}

AfterAll {
    if ($script:Fresh -and -not $script:Fresh.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Fresh.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Fresh.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Fresh.Task.Wait(15000)
    }
    if ($script:Http -and -not $script:Http.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Http.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Http.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Http.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'GET /api/queues' {
    It 'answers the queue history of the period' {
        $script:Answer.StatusCode | Should -Be 200
        $a = $script:Answer.Content | ConvertFrom-Json -Depth 20
        $a.available | Should -BeTrue
        $a.servers.server | Should -Contain 'EXCH01'
        $s = $a.servers | Where-Object server -EQ 'EXCH01'
        $s.measured | Should -BeTrue
        @($s.hourly)[0][2] | Should -Be 80
        @($s.fine).Count | Should -BeGreaterThan 1
        ($a.nextHops | Where-Object nextHop -EQ 'northwind.example').queueMax | Should -Be 42
    }
    It 'gives the estimates of the stored events apart from the measured series' {
        $a = $script:Answer.Content | ConvertFrom-Json -Depth 20
        $row = @($a.indicators | Where-Object { $_[1] -eq 'EXCH01' })[0]
        $row[2] | Should -Be 2
    }
    It 'gives the same figures as the report of the same period' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = [DateTimeOffset]::Parse("${script:Day}T00:00:00Z").ToUnixTimeMilliseconds(); $q.EndMs = [DateTimeOffset]::Parse("${script:Day}T23:59:59Z").ToUnixTimeMilliseconds()
        $q.OutputFolder = Join-Path $script:Work 'report'; $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.ConfiguredServers = [string[]]@('EXCH01')
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { $report = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        # The portal reads the time in server over the last day only: the estimates and the limits are compared apart.
        $reported = $report.Ext['queues'] | ConvertTo-Json -Depth 20 -Compress | ConvertFrom-Json -Depth 20
        $served = $script:Answer.Content | ConvertFrom-Json -Depth 20
        $fromReport = [pscustomobject]@{ servers = $reported.servers; nextHops = $reported.nextHops } | ConvertTo-Json -Depth 20 -Compress
        $fromPortal = [pscustomobject]@{ servers = $served.servers; nextHops = $served.nextHops } | ConvertTo-Json -Depth 20 -Compress
        $whole = '\.0(?=[,\]\}])'
        ($fromPortal -replace $whole, '') | Should -BeExactly ($fromReport -replace $whole, '')
    }
    It 'limits the answer to a server, whatever the letters of its name' {
        $a = (Get-Json "/api/queues?$script:Period&server=exch01").Content | ConvertFrom-Json -Depth 20
        @($a.servers).Count | Should -Be 1
        $a.servers[0].server | Should -Be 'EXCH01'
        $b = (Get-Json "/api/queues?$script:Period&server=nobody").Content | ConvertFrom-Json -Depth 20
        @($b.servers).Count | Should -Be 0
    }
    It 'is announced by the report description of the portal, which carries no queue history' {
        $meta = (Get-Json "/api/report-meta?$script:Period").Content | ConvertFrom-Json -Depth 30
        $meta.ext.queues.available | Should -BeTrue
        $meta.ext.queues.served | Should -BeTrue
        $meta.ext.queues.PSObject.Properties.Name | Should -Not -Contain 'servers'
    }
    It 'keeps the answers of the description, of the queues and of the mail statistics until the database changes' {
        foreach ($path in "/api/report-meta?$script:Period", "/api/queues?$script:Period", "/api/smtp/statistics?$script:Period") {
            $first = (Get-Json $path).Content | ConvertFrom-Json -Depth 30
            $second = (Get-Json $path).Content | ConvertFrom-Json -Depth 30
            $second.cached | Should -BeTrue -Because "$path is answered from memory while the database has not changed"
        }
        $w = [ExchangeLogReport.Store]::new($script:Database, $false, 'synthetic')
        try { $w.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES('cache_probe','1');") } finally { $w.Dispose() }
        foreach ($path in "/api/report-meta?$script:Period", "/api/queues?$script:Period", "/api/smtp/statistics?$script:Period") {
            ((Get-Json $path).Content | ConvertFrom-Json -Depth 30).cached | Should -BeFalse -Because "a collection that wrote to the database empties the answer of $path"
        }
    }
    It 'refuses a request without the session token and an unknown parameter' {
        (Invoke-WebRequest -Uri "$($script:Http.Url)/api/queues?$script:Period" -SkipHttpErrorCheck).StatusCode | Should -BeIn 401, 403
        (Get-Json "/api/queues?$script:Period&nothing=1").StatusCode | Should -Be 400
    }
    It 'answers in the time it takes to read a few rows' {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        [void](Get-Json "/api/queues?$script:Period")
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
    }
}

Describe 'The queues and the mail statistics are read when they are asked for' {
    It 'describes a host that has answered nothing without a figure of either view' {
        $meta = (Get-FreshJson "/api/report-meta?$script:Period").Content | ConvertFrom-Json -Depth 30
        @($meta.ext.queues.PSObject.Properties.Name | Where-Object { $_ -notin 'available', 'served' }) | Should -BeNullOrEmpty
        @($meta.ext.mailStatistics.PSObject.Properties.Name | Where-Object { $_ -notin 'available', 'served', 'reason' }) | Should -BeNullOrEmpty
    }
    It 'computes the answer of a view on its first request and keeps it for the next one' {
        foreach ($path in "/api/queues?$script:Period", "/api/smtp/statistics?$script:Period") {
            $first = Get-FreshJson $path
            $first.StatusCode | Should -Be 200 -Because $path
            ($first.Content | ConvertFrom-Json -Depth 30).cached | Should -BeFalse -Because "$path was not computed before it was asked for"
            ((Get-FreshJson $path).Content | ConvertFrom-Json -Depth 30).cached | Should -BeTrue -Because "$path is kept after its first request"
        }
    }
    It 'reads the figures of the two views from their own routes only' {
        $sources = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter 'Engine.Serve*.cs' -File)
        $calls = @($sources | Select-String -Pattern '\.Queues\(|\.MailStatistics\(' | Where-Object { $_.Line.Trim() -notmatch '^(///|//)' })
        @($calls | ForEach-Object { $_.Filename } | Sort-Object -Unique) | Should -BeExactly @('Engine.Serve.cs')
        $calls.Count | Should -Be 2
        ($calls | ForEach-Object { $_.Line }) -join "`n" | Should -Match 'path == "/api/queues"'
        ($calls | ForEach-Object { $_.Line }) -join "`n" | Should -Match 'path == "/api/smtp/statistics"'
    }
}
