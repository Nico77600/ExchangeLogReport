#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Mail flow overview: its figures (Engine.ViewMailFlow.cs, shared by the report and the portal), ext.views.mail of a report, GET /api/views/mail
# of the portal and the module of the page. The reference of every figure is computed here from the rows of the database, not by the code under test.
# The mail fixture (tests\fixtures\Mail) and the queue log of the transport fixture are collected into a database once, with a few more events: two
# deferrals, a message delivered after seven minutes and four sessions that were answered 452 4.3.1. Tagged Browser: the page tests are skipped where
# Edge is not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Flags = [Reflection.BindingFlags]'Instance,NonPublic,Public,Static'
    $script:Assembly = [ExchangeLogReport.Store].Assembly
    $script:ViewType = $script:Assembly.GetType('ExchangeLogReport.MailFlowView', $true)
    $script:SelectionType = $script:Assembly.GetType('ExchangeLogReport.MailFlowView+Selection', $true)
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-mailflow-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Day = 1795046400000L   # 2026-11-19 00:00 UTC: the fixtures are on this day
    $script:Hour = 3600000L
    $script:Edge = $null; $script:Portal = $null

    function Write-Text([string]$Path, [string]$Text) {
        [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
        [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
        [IO.File]::SetLastWriteTimeUtc($Path, [DateTime]::UtcNow.AddHours(-2))
    }
    # A time of the day of the fixtures: minutes after midnight, as a log writes it.
    function Get-Stamp([long]$Minutes, [long]$Seconds = 0) { [DateTimeOffset]::FromUnixTimeMilliseconds($script:Day + $Minutes * 60000 + $Seconds * 1000).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", [Globalization.CultureInfo]::InvariantCulture) }

    # The sources of one server: the fixtures of the mail and of the queues, and the events the tests count.
    function New-Sources([string]$Folder) {
        $exchange = Join-Path $Folder 'EXCH01'
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures\Mail\EXCH01') -Destination $exchange -Recurse
        Write-Text (Join-Path $exchange 'Hub\QueueViewer\TRANSPORTQUEUE20261119-1.LOG') ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures\Transport\QueueLog\TRANSPORTQUEUE20261119-1.LOG')))
        $fields = ([IO.File]::ReadAllLines((Join-Path $PSScriptRoot 'fixtures\Mail\EXCH01\MessageTracking\MSGTRK2026111908-1.LOG')) | Where-Object { $_ -like '#Fields:*' } | Select-Object -First 1).Substring(9).Trim().Split(',')
        $line = {
            param([long]$At, [string]$Event, [string]$Internal, [string]$Id, [string]$Source, [string]$Status)
            $v = @{ 'date-time' = (Get-Stamp $At); 'server-ip' = '10.20.0.11'; 'server-hostname' = 'exch01.contoso.com'; source = $Source; 'event-id' = $Event; 'internal-message-id' = $Internal
                'message-id' = "<$Id@fabrikam.example>"; 'network-message-id' = [guid]::NewGuid().ToString(); 'recipient-address' = 'alice@contoso.com'; 'recipient-status' = $Status; 'total-bytes' = '2048'
                'recipient-count' = '1'; 'message-subject' = 'Mail flow'; 'sender-address' = 'bob@fabrikam.example'; 'return-path' = 'bob@fabrikam.example'; directionality = 'Incoming'
                'transport-traffic-type' = 'Email'; 'log-id' = [guid]::NewGuid().ToString(); 'schema-version' = '15.02.1544.004' }
            ($fields | ForEach-Object { if ($v.ContainsKey($_)) { $v[$_] } else { '' } }) -join ','
        }
        $header = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', "#Fields: $($fields -join ',')")
        $events = @(
            (& $line 780 'RECEIVE' '5000901' 'late.1' 'SMTP' ''), (& $line 787 'DELIVER' '5000901' 'late.1' 'STOREDRIVER' '250 2.0.0 Delivered'),
            (& $line 720 'RECEIVE' '5000902' 'deferred.1' 'SMTP' ''), (& $line 725 'DEFER' '5000902' 'deferred.1' 'SMTP' '451 4.4.0 Primary target IP address responded with: 421 4.4.2'),
            (& $line 726 'DEFER' '5000902' 'deferred.1' 'SMTP' '451 4.4.0 Primary target IP address responded with: 421 4.4.2'))
        Write-Text (Join-Path $exchange 'MessageTracking\MSGTRK2026111912-1.LOG') ((($header + $events) -join "`r`n") + "`r`n")
        # Four sessions that the server answered 452 4.3.1: three less than ten minutes apart (one episode of nine minutes), then one alone (an episode of a minute).
        $receive = @('#Software: Microsoft Exchange Server', '#Version: 15.0.0.0', '#Log-type: SMTP Receive Protocol Log', '#Date: 2026-11-19T12:00:00.000Z', '#Fields: date-time,connector-id,session-id,sequence-number,local-endpoint,remote-endpoint,event,data,context')
        $n = 0
        foreach ($at in 720, 723, 728, 750) {
            $n++; $session = '08DE00000000020{0}' -f $n; $remote = "198.51.100.4${n}:5100$n"; $step = 0
            foreach ($item in @(@(0, '+', ''), @(1, '>', '"220 exch01.contoso.com Microsoft ESMTP MAIL Service ready"'), @(2, '<', 'EHLO busy.fabrikam.example'), @(3, '>', '"250  exch01.contoso.com Hello PIPELINING"'),
                    @(4, '<', 'MAIL FROM:<sender@fabrikam.example> SIZE=2048'), @(5, '>', '452 4.3.1 Insufficient system resources'), @(6, '<', 'QUIT'), @(7, '>', '221 2.0.0 Service closing transmission channel'), @(8, '-', ''))) {
                $receive += "$(Get-Stamp $at $item[0]),EXCH01\Default EXCH01,$session,$step,10.20.0.11:25,$remote,$($item[1]),$($item[2]),"
                $step++
            }
        }
        Write-Text (Join-Path $exchange 'FrontEnd\ProtocolLog\SmtpReceive\RECV2026111912-1.LOG') (($receive -join "`r`n") + "`r`n")
        $exchange
    }
    function New-Database([string]$Name) {
        $folder = Join-Path $script:Work $Name
        $exchange = New-Sources $folder
        $q = { param($v) "'" + $v.Replace("'", "''") + "'" }
        $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1')
        $noise = foreach ($e in $defaults.Noise.GetEnumerator() | Sort-Object Key) { $items = @($e.Value | ForEach-Object { & $q ([string]$_) }); "$($e.Key) = @($($items -join ','))" }
        $config = @"
@{
    Servers = @(@{ Name = 'EXCH01'; Role = 'Mailbox'; ExchangePath = $(& $q $exchange); IisLogPath = $(& $q (Join-Path $folder 'iis')); TransportLogPath = $(& $q $exchange) })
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
        $script:Settings = Import-ExlConfiguration -Path $path -Root $script:Root
        $store = Open-ExlStore -Settings $script:Settings
        try {
            $runId = $store.StartRun('Collect', 'T', 'T', '3.1.0')
            $collection = Invoke-ExlCollection -Store $store -Settings $script:Settings -RunId $runId 6>$null
            if ($collection.Errors) { throw 'The collection of the fixtures failed.' }
            $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
        } finally { $store.Dispose() }
        $script:Settings.Storage.DatabasePath
    }
    function Copy-Database([string]$Name) {
        $target = Join-Path $script:Work ($Name + '.sqlite')
        Copy-Item -LiteralPath $script:Source -Destination $target
        $target
    }
    function Open-Store([string]$Path, [bool]$ReadOnly = $false) { [ExchangeLogReport.Store]::new($Path, $ReadOnly, 'synthetic') }
    # A tree of dictionaries and arrays as one line: the keys in order, so that two answers compare whatever their order of keys.
    function ConvertTo-Canonical($Value) {
        if ($null -eq $Value) { return 'null' }
        if ($Value -is [Collections.IDictionary]) { return '{' + ((@($Value.Keys) | Sort-Object | ForEach-Object { "$_=" + (ConvertTo-Canonical $Value[$_]) }) -join ',') + '}' }
        if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-Canonical $_ }) -join ',') + ']' }
        [string]$Value
    }
    function Read-Rows($Store, [string]$Sql) { Write-Output -NoEnumerate @($Store.Query($Sql, $null).Rows) }
    function Read-Number($Store, [string]$Sql) { $r = Read-Rows $Store $Sql; if ($r.Count -eq 0 -or $null -eq $r[0][0] -or $r[0][0] -is [DBNull]) { 0L } else { [long]$r[0][0] } }

    # The figures of a selection, as the report and the portal compute them.
    function Get-Figures($Store, [long]$From, [long]$To, [string[]]$Servers = @(), [string]$Part = $null, [bool]$Recompute = $false) {
        $s = [Activator]::CreateInstance($script:SelectionType, $true)
        $s.From = $From; $s.To = $To; $s.Servers = [string[]]$Servers; $s.Known = [string[]]@('EXCH01'); $s.Recompute = $Recompute; $s.Part = $(if ($Part) { $Part } else { $null })
        $s.LocalSeconds = [Func[long, long]] { param($ms) [long][Math]::Floor($ms / 1000) }
        $method = $Store.GetType().GetMethod('Command', $script:Flags, $null, [Type[]]@([string], [Microsoft.Data.Sqlite.SqliteTransaction]), $null)
        $s.Command = [Func[string, Microsoft.Data.Sqlite.SqliteCommand]] { param($sql) $method.Invoke($Store, @($sql, $null)) }
        try { $script:ViewType.GetMethod('Build', $script:Flags).Invoke($null, @($s)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }

    # The references: counted from the rows of the database in the way the page of the figures is explained, apart from the code under test.
    function Get-LateReference($Store, [long]$From, [long]$To) {
        Read-Number $Store "SELECT COUNT(*) FROM message_rollup r WHERE r.kind=0 AND r.events_count>0 AND r.family=1 AND (COALESCE(r.marks,0)&3840)=0 AND r.member_last_ms>=$From AND r.member_last_ms<$To AND r.member_last_ms-r.member_first_ms>=300000"
    }
    function Get-FamilyReference($Store, [long]$From, [long]$To, [int]$Family) {
        Read-Number $Store "SELECT COUNT(*) FROM message_rollup r WHERE (r.kind=1 OR r.events_count>0) AND r.family=$Family AND r.member_last_ms>=$From AND r.member_last_ms<$To"
    }
    # The episodes of the answers 452 4.3.1: answers less than ten minutes apart are one episode, which counts until a minute after its last answer.
    function Get-PressureReference($Store, [long]$From, [long]$To) {
        $times = Read-Rows $Store "SELECT time_ms FROM smtp_transaction WHERE time_ms>=$From AND time_ms<$To AND direction='Receive' AND status='Deferred' AND response LIKE '452 4.3.1%' ORDER BY time_ms"
        $episodes = [Collections.Generic.List[object]]::new(); $start = $null; $last = 0L
        foreach ($row in $times) {
            $t = [long]$row[0]
            if ($null -ne $start -and $t - $last -gt 600000) { $episodes.Add(@($start, ($last + 60000))); $start = $null }
            if ($null -eq $start) { $start = $t }
            $last = $t
        }
        if ($null -ne $start) { $episodes.Add(@($start, ($last + 60000))) }
        $total = 0L; foreach ($e in $episodes) { $total += $e[1] - $e[0] }
        [pscustomobject]@{ Episodes = $episodes.Count; Ms = $total; List = $episodes }
    }

    function New-Report([string]$Name, [hashtable]$Options = @{}, [string[]]$Users = @(), [bool]$Detailed = $true) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Day; $q.EndMs = $script:Day + 24 * $script:Hour
        $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@('EXCH01'); $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'; $q.Users = [string[]]$Users
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
        $store = Open-Store $script:Source $true
        try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $html = [IO.File]::ReadAllText($result.HtmlPath)
        $text = [regex]::Match($html, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        [pscustomobject]@{ Result = $result; Meta = ($text | ConvertFrom-Json -AsHashtable -Depth 50); Text = $text }
    }
    $script:Source = New-Database 'fixtures'
    $script:Report = New-Report 'report'

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Source; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
    $o.Zone = [TimeZoneInfo]::Utc
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
        Start-Sleep -Milliseconds 50
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The fixtures' {
    It 'hold what the figures below count: a late message, deferrals, four answers 452 4.3.1, a queue history, mail refused at the door' {
        $store = Open-Store $script:Source $true
        try {
            (Get-LateReference $store $script:Day ($script:Day + 24 * $script:Hour)) | Should -BeGreaterOrEqual 2
            (Read-Number $store "SELECT COUNT(*) FROM message_event WHERE event_id='DEFER'") | Should -Be 2
            (Read-Number $store "SELECT COUNT(*) FROM smtp_transaction WHERE status='Deferred' AND response LIKE '452 4.3.1%'") | Should -Be 4
            (Read-Number $store 'SELECT COUNT(*) FROM queue_stat_hour WHERE source=1 AND metric=1') | Should -BeGreaterThan 0
            (Get-FamilyReference $store $script:Day ($script:Day + 24 * $script:Hour) 7) | Should -BeGreaterThan 0
            (Get-FamilyReference $store $script:Day ($script:Day + 24 * $script:Hour) 4) | Should -BeGreaterThan 0
        } finally { $store.Dispose() }
    }
}

Describe 'The figures of the overview' {
    BeforeAll {
        $script:Store = Open-Store $script:Source $true
        $script:End = $script:Day + 24 * $script:Hour
        $script:Whole = Get-Figures $script:Store $script:Day $script:End
    }
    AfterAll { $script:Store.Dispose() }

    It 'counts the delivered messages that reached the limit of five minutes, the limit being a class bound of the delivery time' {
        [ExchangeLogReport.StatClasses]::DurationMs | Should -Contain 300000
        $script:ViewType.GetProperty('LateClass', $script:Flags).GetValue($null) | Should -Be 7
        $script:Whole['lateMs'] | Should -Be 300000
        $script:Whole['tiles']['late']['count'] | Should -Be (Get-LateReference $script:Store $script:Day $script:End)
        $script:Whole['tiles']['late']['limitMs'] | Should -Be 300000
    }
    It 'counts the messages without a good end: refused, not delivered, pending, with the mail refused during the SMTP conversation' {
        $t = $script:Whole['tiles']['unresolved']
        $t['refused'] | Should -Be (Get-FamilyReference $script:Store $script:Day $script:End 7)
        $t['notDelivered'] | Should -Be (Get-FamilyReference $script:Store $script:Day $script:End 5)
        $t['pending'] | Should -Be (Get-FamilyReference $script:Store $script:Day $script:End 4)
        $t['count'] | Should -Be ($t['refused'] + $t['notDelivered'] + $t['pending'])
        $t['refused'] | Should -BeGreaterThan 0
        $t['pending'] | Should -BeGreaterThan 0
    }
    It 'counts the DEFER events of the period and names the server with the most' {
        $t = $script:Whole['tiles']['deferred']
        $t['count'] | Should -Be 2
        $t['servers'] | Should -Be 1
        $t['server'] | Should -BeExactly 'EXCH01'
    }
    It 'finds the episodes of back pressure from the answers 452 4.3.1: nine minutes, then one, as an estimate' {
        $reference = Get-PressureReference $script:Store $script:Day $script:End
        $reference.Episodes | Should -Be 2
        $reference.Ms | Should -Be ((9 + 1) * 60000)
        $t = $script:Whole['tiles']['backPressure']
        $t['episodes'] | Should -Be 2
        $t['ms'] | Should -Be $reference.Ms
        $t['servers'] | Should -Be 1
        $t['server'] | Should -BeExactly 'EXCH01'
        $t['source'] | Should -BeExactly 'estimate'
        # The longest episode is named: from its first answer to a minute after its last.
        $longest = $reference.List | Sort-Object { $_[1] - $_[0] } -Descending | Select-Object -First 1
        $t['from'] | Should -Be ([long]($longest[0] / 1000))
        $t['to'] | Should -Be ([long]($longest[1] / 1000))
        ($longest[1] - $longest[0]) | Should -Be (9 * 60000)
    }
    It 'gives the highest queue of the queue history, the earliest hour of the highest value' {
        $t = $script:Whole['tiles']['highestQueue']
        $max = Read-Number $script:Store 'SELECT MAX(max) FROM queue_stat_hour WHERE source=1 AND metric=1'
        $t['value'] | Should -Be $max
        $hour = Read-Number $script:Store "SELECT MIN(hour_ms) FROM queue_stat_hour WHERE source=1 AND metric=1 AND max=$max"
        $t['hour'] | Should -Be ([long]($hour / 1000))
        $t['server'] | Should -BeExactly 'EXCH01'
    }
    It 'gives one line per server: its mail, whether it has SMTP clients, its poison messages and its back pressure' {
        $servers = @($script:Whole['servers'])
        $servers.Count | Should -Be 1
        $servers[0]['server'] | Should -BeExactly 'EXCH01'
        $servers[0]['messages'] | Should -BeGreaterThan 0
        $servers[0]['smtpClients'] | Should -BeTrue
        $servers[0]['backPressure'] | Should -BeTrue
        $servers[0].ContainsKey('poison') | Should -BeTrue
    }
    It 'asks for the cheap tiles and the ones that read the rows apart, and for both when no part is named' {
        $quick = Get-Figures $script:Store $script:Day $script:End @() 'quick'
        $pressure = Get-Figures $script:Store $script:Day $script:End @() 'pressure'
        (@($quick['tiles'].Keys) | Sort-Object) | Should -Be @('highestQueue', 'late', 'unresolved')
        (@($pressure['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred')
        $quick['servers'][0].ContainsKey('backPressure') | Should -BeFalse
        $pressure['servers'][0].ContainsKey('messages') | Should -BeFalse
        $pressure['servers'][0]['backPressure'] | Should -BeTrue
        (@($script:Whole['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred', 'highestQueue', 'late', 'unresolved')
        $quick['tiles']['late']['count'] | Should -Be $script:Whole['tiles']['late']['count']
        $pressure['tiles']['backPressure']['ms'] | Should -Be $script:Whole['tiles']['backPressure']['ms']
    }
    It 'takes the server in any letter case and the period of any length, with the same figures' {
        $lower = Get-Figures $script:Store $script:Day $script:End @('exch01')
        (ConvertTo-Canonical $lower) | Should -BeExactly (ConvertTo-Canonical $script:Whole)
    }
    It 'counts a period that cuts an hour as the rows of that period, the hours inside it from the hourly table' {
        $from = $script:Day + 8 * $script:Hour + 1800000; $to = $script:Day + 12 * $script:Hour + 900000
        $cut = Get-Figures $script:Store $from $to @() 'quick'
        $cut['tiles']['late']['count'] | Should -Be (Get-LateReference $script:Store $from $to)
        $cut['tiles']['unresolved']['pending'] | Should -Be (Get-FamilyReference $script:Store $from $to 4)
        $cut['tiles']['unresolved']['refused'] | Should -Be (Get-FamilyReference $script:Store $from $to 7)
        $cut['tiles']['unresolved']['notDelivered'] | Should -Be (Get-FamilyReference $script:Store $from $to 5)
        $pressure = Get-Figures $script:Store $from $to @() 'pressure'
        $pressure['tiles']['deferred']['count'] | Should -Be (Read-Number $script:Store "SELECT COUNT(*) FROM message_event WHERE event_id='DEFER' AND time_ms>=$from AND time_ms<$to")
        $pressure['tiles']['backPressure']['ms'] | Should -Be (Get-PressureReference $script:Store $from $to).Ms
    }
    It 'says nothing for a server or a period with nothing collected, and no tile of the other servers' {
        (Get-Figures $script:Store $script:Day $script:End @('OTHER'))['available'] | Should -BeFalse
        $empty = Get-Figures $script:Store ($script:Day + 400 * 24 * $script:Hour) ($script:Day + 401 * 24 * $script:Hour)
        $empty['available'] | Should -BeTrue
        $empty['tiles']['late']['count'] | Should -Be 0
        $empty['tiles']['unresolved']['count'] | Should -Be 0
        $empty['tiles']['deferred']['count'] | Should -Be 0
        $empty['tiles']['backPressure']['episodes'] | Should -Be 0
        $empty['tiles']['backPressure']['server'] | Should -BeNullOrEmpty
        $empty['tiles']['highestQueue'] | Should -BeNullOrEmpty
        @($empty['servers'])[0]['messages'] | Should -Be 0
    }
}

Describe 'The tiles that read the mail statistics tables' {
    It 'are counted again from the rows for a report, and unavailable for the portal, while the statistics queue is not empty' {
        $copy = Copy-Database 'dirty'
        $writable = Open-Store $copy
        try {
            $end = $script:Day + 24 * $script:Hour
            $before = Get-Figures $writable $script:Day $end @() 'quick'
            $writable.Exec('INSERT INTO mail_stat_dirty(rollup_id) VALUES(1);')
            $portal = Get-Figures $writable $script:Day $end @() 'quick' $false
            $portal['tiles']['late']['available'] | Should -BeFalse
            $portal['tiles']['late']['reason'] | Should -BeExactly 'MailStatPending'
            $portal['tiles']['unresolved']['reason'] | Should -BeExactly 'MailStatPending'
            $portal['tiles']['highestQueue']['value'] | Should -Be $before['tiles']['highestQueue']['value']
            $report = Get-Figures $writable $script:Day $end @() 'quick' $true
            $report['tiles']['late']['count'] | Should -Be $before['tiles']['late']['count']
            $report['tiles']['unresolved']['count'] | Should -Be $before['tiles']['unresolved']['count']
        } finally { $writable.Dispose() }
    }
}

Describe 'The back pressure read over a very large number of answers' {
    It 'finds every episode and keeps no row: what stays in memory does not grow with the number of answers' {
        $copy = Copy-Database 'volume'
        $writable = Open-Store $copy
        try {
            # 600 bursts of 1,000 answers, one a second, a burst every half hour: 600,000 answers, 600 episodes of 999 s and the minute after.
            $base = $script:Day + 3 * 24 * $script:Hour
            $writable.Exec("WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i<599999) INSERT INTO smtp_transaction(time_ms,server,direction,session_id,status,response) SELECT $base+(i/1000)*1800000+(i%1000)*1000,'EXCH01','Receive','volume'||i,'Deferred','452 4.3.1 Insufficient system resources' FROM n;")
            (Read-Number $writable "SELECT COUNT(*) FROM smtp_transaction WHERE session_id LIKE 'volume%'") | Should -Be 600000
            $from = $base - $script:Hour; $to = $base + 14 * 24 * $script:Hour
            [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
            $before = [GC]::GetTotalMemory($true)
            $answer = Get-Figures $writable $from $to @() 'pressure'
            [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
            $after = [GC]::GetTotalMemory($true)
            $t = $answer['tiles']['backPressure']
            $t['episodes'] | Should -Be 600
            $t['ms'] | Should -Be (600 * (999000 + 60000))
            $t['servers'] | Should -Be 1
            # A list of the 600,000 times alone would weigh 4.8 MB.
            ($after - $before) | Should -BeLessThan 1000000
        } finally { $writable.Dispose() }
    }
}

Describe 'The overview in a report' {
    It 'writes ext.views.mail to the description with the figures of the engine, every part in one answer' {
        $mail = $script:Report.Meta['ext']['views']['mail']
        $mail['available'] | Should -BeTrue
        $store = Open-Store $script:Source $true
        try { $engine = Get-Figures $store $script:Day ($script:Day + 24 * $script:Hour) } finally { $store.Dispose() }
        $mail['tiles']['late']['count'] | Should -Be $engine['tiles']['late']['count']
        $mail['tiles']['unresolved']['count'] | Should -Be $engine['tiles']['unresolved']['count']
        $mail['tiles']['deferred']['count'] | Should -Be 2
        $mail['tiles']['backPressure']['episodes'] | Should -Be 2
        $mail['tiles']['highestQueue']['value'] | Should -Be $engine['tiles']['highestQueue']['value']
        @($mail['servers'])[0]['server'] | Should -BeExactly 'EXCH01'
        $script:Report.Result.Warnings | Should -BeNullOrEmpty
    }
    It 'leaves the other keys of the description and the files of the report as they are' {
        $script:Report.Meta['ext'].Keys | Should -Contain 'queues'
        $script:Report.Meta['ext'].Keys | Should -Contain 'mailStatistics'
        $script:Report.Meta['ext']['views'].Keys | Should -Contain 'mail'
    }
    It 'is not built for a report filtered on users' {
        $filtered = New-Report 'users' @{} @('alice')
        $filtered.Meta['ext']['views']['mail']['available'] | Should -BeFalse
        $filtered.Meta['ext']['views']['mail']['reason'] | Should -BeExactly 'UserFilter'
    }
    It 'is built for an Edge Transport report with the tiles of an Edge report alongside its Health and summary views' {
        $edge = New-Report 'edge' @{ Edge = $true; EdgeServers = [string[]]@('EXCH01'); Servers = [string[]]@('EXCH01') }
        $mail = $edge.Meta['ext']['views']['mail']
        $mail['edge'] | Should -BeTrue
        (@($mail['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred', 'late', 'received', 'refused', 'sent')
        $script:Report.Meta['ext']['views']['mail'].ContainsKey('edge') | Should -BeFalse
        @($edge.Meta['ext']['views'].Keys | Where-Object { $_ -ne 'queueDatabase' }) | Should -Be @('mail', 'health', 'healthHours', 'healthCounters', 'summary')
    }
    It 'passes through the anonymised export: every text of the key has a class, nothing stops the export, the servers are named as the queues of the same report name them' {
        $anonymous = New-Report 'anonymous' @{ Anonymise = $true }
        $anonymous.Result.Warnings | Should -BeNullOrEmpty
        $mail = $anonymous.Meta['ext']['views']['mail']
        $mail['available'] | Should -BeTrue
        $name = @($anonymous.Meta['ext']['queues']['servers'])[0]['server']
        @($mail['servers'])[0]['server'] | Should -BeExactly $name
        foreach ($tile in 'deferred', 'backPressure', 'highestQueue') { $mail['tiles'][$tile]['server'] | Should -BeExactly $name -Because $tile }
        $mail['tiles']['backPressure']['source'] | Should -BeExactly 'estimate'
        $mail['tiles']['late']['count'] | Should -Be $script:Report.Meta['ext']['views']['mail']['tiles']['late']['count']
    }
    It 'stops an anonymised export that holds a text of the key without a class' {
        $field = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.Anonymiser', $true).GetField('ExtFields', $script:Flags)
        $declared = @($field.GetValue($null).Keys | Where-Object { $_ -like 'views/mail/*' })
        $declared | Should -Contain 'views/mail/servers[]/server'
        $declared | Should -Contain 'views/mail/tiles/backPressure/source'
        $declared | Should -Contain 'views/mail/servers[]/functions'
        $declared | Should -Contain 'views/mail/tiles/backPressure/serverSource'
        $declared | Should -Contain 'views/mail/servers[]/pressureSource'
        $declared | Should -Contain 'views/mail/servers[]/pressureNoValue[]'
        @($declared).Count | Should -Be 9
    }
}

Describe 'GET /api/views/mail' {
    BeforeAll {
        $script:Period = 'from=2026-11-19T00%3A00%3A00Z&to=2026-11-20T00%3A00%3A00Z'
        function Get-View([string]$Query) {
            Invoke-WebRequest -Uri "$($script:Portal.Url)/api/views/mail?$Query" -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck -TimeoutSec 60
        }
    }

    It 'answers the two parts apart and both together, with the figures of the report' {
        $quick = (Get-View "$script:Period&part=quick").Content | ConvertFrom-Json -AsHashtable -Depth 20
        $pressure = (Get-View "$script:Period&part=pressure").Content | ConvertFrom-Json -AsHashtable -Depth 20
        $both = (Get-View $script:Period).Content | ConvertFrom-Json -AsHashtable -Depth 20
        $report = $script:Report.Meta['ext']['views']['mail']
        (@($quick['tiles'].Keys) | Sort-Object) | Should -Be @('highestQueue', 'late', 'unresolved')
        (@($pressure['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred')
        $quick['part'] | Should -BeExactly 'quick'
        $both.ContainsKey('part') | Should -BeFalse
        foreach ($name in 'late', 'unresolved', 'highestQueue', 'deferred', 'backPressure') { (ConvertTo-Canonical $both['tiles'][$name]) | Should -BeExactly (ConvertTo-Canonical $report['tiles'][$name]) -Because $name }
        (ConvertTo-Canonical $pressure['tiles']) | Should -BeExactly (ConvertTo-Canonical @{ backPressure = $both['tiles']['backPressure']; deferred = $both['tiles']['deferred'] })
        (ConvertTo-Canonical $quick['tiles']) | Should -BeExactly (ConvertTo-Canonical @{ late = $both['tiles']['late']; unresolved = $both['tiles']['unresolved']; highestQueue = $both['tiles']['highestQueue'] })
    }
    It 'takes the server in any letter case, narrows to it, and says nothing for a server it does not know' {
        $one = (Get-View "$script:Period&server=exch01&part=quick").Content | ConvertFrom-Json -AsHashtable -Depth 20
        $one['tiles']['late']['count'] | Should -Be $script:Report.Meta['ext']['views']['mail']['tiles']['late']['count']
        $other = (Get-View "$script:Period&server=OTHER").Content | ConvertFrom-Json -AsHashtable
        $other['available'] | Should -BeFalse
        @($other.Keys | Where-Object { $_ -ne 'cached' }).Count | Should -Be 1
    }
    It 'is not built for a user, refuses a part it does not know and a period of more than 31 days' {
        ((Get-View "$script:Period&user=alice").Content | ConvertFrom-Json -AsHashtable).reason | Should -BeExactly 'UserFilter'
        $bad = Get-View "$script:Period&part=everything"
        $bad.StatusCode | Should -Be 400
        (Get-View 'from=2026-09-01T00%3A00%3A00Z&to=2026-11-20T00%3A00%3A00Z').StatusCode | Should -Be 422
    }
    It 'is admitted as an aggregate: its answer has its own deadline, as the other figures that read every row of the period' {
        $script:Assembly.GetType('ExchangeLogReport.ServeRead').GetField('ViewMailAggregate', $script:Flags).GetRawConstantValue() | Should -BeTrue
        (@($script:Assembly.GetType('ExchangeLogReport.ServeRead').GetField('ViewMailParameters', $script:Flags).GetValue($null)) -join ',') | Should -BeExactly 'from,to,server,user,part'
    }
    It 'keeps its answer, and those of the Client access and Usage views, in the response cache: the same selection in any order of its parameters is not read again' {
        foreach ($route in 'mail', 'client', 'usage') {
            $get = { param([string]$Query) Invoke-WebRequest -Uri "$($script:Portal.Url)/api/views/${route}?$Query" -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck -TimeoutSec 60 }
            $first = & $get 'from=2026-11-19T00%3A00%3A00Z&to=2026-11-19T18%3A00%3A00Z'
            $first.StatusCode | Should -Be 200 -Because $route
            ($first.Content | ConvertFrom-Json).cached | Should -BeFalse -Because $route
            $second = & $get 'from=2026-11-19T00%3A00%3A00Z&to=2026-11-19T18%3A00%3A00Z'
            ($second.Content | ConvertFrom-Json).cached | Should -BeTrue -Because $route
            $second.Content.Replace('{"cached":true,', '{"cached":false,') | Should -BeExactly $first.Content -Because $route
            ((& $get 'to=2026-11-19T18%3A00%3A00Z&from=2026-11-19T00%3A00%3A00Z').Content | ConvertFrom-Json).cached | Should -BeTrue -Because "$route in another order"
            ((& $get 'from=2026-11-19T00%3A00%3A00Z&to=2026-11-19T12%3A00%3A00Z').Content | ConvertFrom-Json).cached | Should -BeFalse -Because "$route for another period"
        }
    }
}

Describe 'The overview in the page' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        $script:Edge = Start-ExlEdge -WorkFolder $script:Work
        [void](Invoke-ExlCdp $script:Edge 'Log.enable')
        [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')
        $servers = @{ ConfiguredServers = [string[]]@('EXCH01', 'EXCH02') }
        $script:DetailedPath = (New-Report 'page-detailed' $servers).Result.HtmlPath
        $script:DetailedUrl = [Uri]::new($script:DetailedPath).AbsoluteUri
        $script:UsagePath = (New-Report 'page-usage' $servers @() $false).Result.HtmlPath
        $script:UsageUrl = [Uri]::new($script:UsagePath).AbsoluteUri
        $script:Panel = '#tab-panel-overview-mail'
        function Open-Fresh([string]$Url) {
            Open-ExlPage $script:Edge 'about:blank'
            Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
            $script:Edge.Events.Clear()
            Open-ExlPage $script:Edge $Url
        }
        function Get-PageFaults {
            [void](Invoke-ExlCdp $script:Edge 'Runtime.evaluate' @{ expression = '0'; returnByValue = $true })
            @($script:Edge.Events | Where-Object { ($_.method -eq 'Log.entryAdded' -and $_.params.entry.text -match 'Content Security Policy') -or $_.method -eq 'Runtime.exceptionThrown' })
        }
        $script:Read = @'
(() => {
  const p = document.getElementById("tab-panel-overview-mail");
  return {
    tiles: [...p.querySelectorAll(".mf-tiles button.tile")].map(b => ({ label: b.querySelector(".tile-label").textContent, value: b.querySelector("strong").textContent, note: b.querySelectorAll("small")[0].textContent,
      go: b.querySelector(".go").textContent, wait: b.classList.contains("mf-wait"), disabled: b.disabled, tone: b.className.replace(/^tile ?/, "") })),
    rows: [...p.querySelectorAll(".mf-panel table.mini tr")].slice(1).map(r => r.cells[0].textContent + " | " + [...r.cells[1].querySelectorAll(".pill, .muted")].map(x => x.textContent).join(",") + " | " + [...r.cells[2].querySelectorAll("button")].map(x => x.textContent).join(",")),
    notice: !!p.querySelector(".notice"), empty: p.querySelector(".mf-empty") ? p.querySelector(".mf-empty").textContent : "", shown: !p.hidden
  };
})()
'@
        function Get-Overview { Invoke-ExlJs $script:Edge $script:Read }
        function Get-Place { Invoke-ExlJs $script:Edge '({ tab: (document.querySelector("#tabs button.active") || {}).textContent, hash: location.hash, back: document.querySelector("#views .back").hidden ? "" : document.querySelector("#views .back").textContent, chips: [...document.querySelectorAll("#xchips .server-chip")].map(c => c.firstChild.textContent).join("|"), result: document.getElementById("result-state").textContent })' }
        # The grid of the open table: its heads, the one it is sorted by, and the cells of its rows.
        function Get-Grid { Invoke-ExlJs $script:Edge '({ heads: [...document.querySelectorAll("#grid-head div")].map(d => d.textContent), sorted: [...document.querySelectorAll("#grid-head div.sorted")].map(d => d.textContent + (d.classList.contains("asc") ? " asc" : " desc")), rows: [...document.querySelectorAll("#spacer .grid-row")].map(r => [...r.children].map(c => c.textContent)) })' }
        function Click-Tile([string]$Label) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === '$Label').click(), true" | Out-Null }
        # A block is reached when it exists, it and the blocks around it are open, and it is in the window.
        $script:Landed = @'
(() => {
  const p = document.getElementById("__ID__");
  if (!p) return false;
  for (let n = p; n; n = n.parentElement) if (n.tagName === "DETAILS" && !n.open) return false;
  const r = p.getBoundingClientRect();
  return r.bottom > 0 && r.top < innerHeight;
})()
'@
        function Assert-Lands([string]$Url, [string]$Ready, [string]$Absent, [scriptblock]$Click, [string]$Id, [string]$Tab) {
            Open-Fresh $Url
            Wait-ExlJs $script:Edge $Ready 120 | Should -BeTrue
            (Invoke-ExlJs $script:Edge $Absent) | Should -BeTrue -Because 'the sub-view is not drawn before the click'
            & $Click
            Wait-ExlJs $script:Edge $script:Landed.Replace('__ID__', $Id) 60 | Should -BeTrue -Because $Id
            (Invoke-ExlJs $script:Edge '(document.querySelector("#tabs button.active") || {}).textContent') | Should -Match "^$Tab"
            @(Get-PageFaults).Count | Should -Be 0
        }
        $script:Late = $script:Report.Meta['ext']['views']['mail']['tiles']
    }

    Context 'a detailed report' {
        BeforeAll {
            Open-Fresh $script:DetailedUrl
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5' 120 | Should -BeTrue
        }
        It 'opens on the overview of Mail flow, the first of its sub-views, with no violation and no failure of a module' {
            @(Get-PageFaults).Count | Should -Be 0
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 0
            $place = Get-Place
            $place.tab | Should -Match '^Overview'
            $place.hash | Should -Be '#view=mail&tab=overview'
            (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|")') | Should -Be 'Overview|Mail statistics|Messages|SMTP clients|Queues over time'
            (Get-Overview).shown | Should -BeTrue
        }
        It 'draws the five tiles with the figures of the report, each saying where it leads' {
            $o = Get-Overview
            ($o.tiles.label -join '|') | Should -Be 'Slower than 5 min|Refused, not delivered or pending|Deferred|Back pressure|Highest queue'
            ($o.tiles.value -join '|') | Should -Be "$($script:Late['late']['count'])|$($script:Late['unresolved']['count'])|$($script:Late['deferred']['count'])|10 min|$($script:Late['highestQueue']['value'])"
            @($o.tiles | Where-Object { $_.wait -or $_.disabled }).Count | Should -Be 0
            ($o.tiles.go -join '|') | Should -Be 'Opens Mail statistics, Delivery time|Opens Messages, these results only|Opens Messages, the most deferred first|Opens Queues over time|Opens Queues over time at that hour'
            $o.tiles[3].note | Should -Be 'EXCH01, 2026-11-19 12:00 to 12:09, estimate'
            $o.tiles[4].note | Should -Match '^EXCH01, 2026-11-19 08:00$'
            $o.notice | Should -BeFalse
        }
        It 'draws one line per server of the report with its state and its links, a server without mail apart' {
            $o = Get-Overview
            $o.rows | Should -Be @('EXCH01 | Back pressure,Poison messages | Queues,SMTP clients', 'EXCH02 | No mail | Queues')
        }
        It 'opens Mail statistics at Delivery time from the first tile and comes back with Back' {
            Click-Tile 'Slower than 5 min'
            $place = Get-Place
            $place.tab | Should -Be 'Mail statistics'
            $place.back | Should -Be "$([char]0x2190) Back to Mail flow"
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
            (Get-Place).tab | Should -Match '^Overview'
        }
        It 'opens Messages on the results that did not end well from the second tile, and Queues over time from the two others' {
            Click-Tile 'Refused, not delivered or pending'
            $place = Get-Place
            $place.tab | Should -Match '^Messages'
            $place.result | Should -Match "^$($script:Late['unresolved']['count']) "
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
            foreach ($label in 'Back pressure', 'Highest queue') {
                Click-Tile $label
                (Get-Place).tab | Should -Be 'Queues over time' -Because $label
                Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
                (Get-Place).tab | Should -Match '^Overview' -Because $label
            }
        }
        It 'opens Messages on the messages that were deferred from the tile Deferred, the most deferred first, and comes back with Back' {
            Click-Tile 'Deferred'
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && location.hash.includes("sort=Deferrals")' 60 | Should -BeTrue
            $place = Get-Place
            $place.tab | Should -Match '^Messages'
            $place.chips | Should -Be 'Deferred at least once'
            $place.result | Should -Match '^1 of \d+ rows - Deferred at least once$'
            $place.hash | Should -Match 'sort=Deferrals'
            $grid = Get-Grid
            $grid.sorted | Should -Be @('Deferrals desc')
            $grid.rows.Count | Should -Be 1
            $grid.rows[0][$grid.heads.IndexOf('Message ID')] | Should -Be '<deferred.1@fabrikam.example>'
            $grid.rows[0][$grid.heads.IndexOf('Deferrals')] | Should -Be '2'
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
            (Get-Place).tab | Should -Match '^Overview'
            @(Get-PageFaults).Count | Should -Be 0
        }
        It 'opens the SMTP clients of a server with a chip that names the server, and its queues' {
            Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-panel button")].find(b => b.textContent === "SMTP clients").click(), true' | Out-Null
            $place = Get-Place
            $place.tab | Should -Match '^SMTP clients'
            $place.chips | Should -Be 'Server EXCH01'
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
            Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-panel button")].find(b => b.textContent === "Queues").click(), true' | Out-Null
            (Get-Place).tab | Should -Be 'Queues over time'
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        }
        It 'narrows the lines to the server of the scope and says nothing more: the scope bar says that the tiles cover the whole report' {
            Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = "EXCH02"; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr").length === 2' 30 | Should -BeTrue
            (Get-Overview).rows | Should -Be @('EXCH02 | No mail | Queues')
            ((Get-Overview).tiles.value -join '|') | Should -Be "$($script:Late['late']['count'])|$($script:Late['unresolved']['count'])|$($script:Late['deferred']['count'])|10 min|$($script:Late['highestQueue']['value'])"
            Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = ""; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr").length === 3' 30 | Should -BeTrue
        }
    }

    Context 'the links to a block of another sub-view, on the first open' {
        It 'lands on <Id> from the tile <Label> when the report is opened at its address and the tile is the first click' -ForEach @(
            @{ Label = 'Slower than 5 min'; Id = 'ms-delivery'; Tab = 'Mail statistics'; Absent = '!document.getElementById("ms-delivery")' }
            @{ Label = 'Back pressure'; Id = 'qs-exch01'; Tab = 'Queues over time'; Absent = '!document.querySelector("#tab-panel-queues .q-server")' }
            @{ Label = 'Highest queue'; Id = 'qs-exch01'; Tab = 'Queues over time'; Absent = '!document.querySelector("#tab-panel-queues .q-server")' }
        ) {
            $tile = "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === '$Label').click(), true"
            Assert-Lands $script:DetailedUrl 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' $Absent { Invoke-ExlJs $script:Edge $tile | Out-Null } $Id $Tab
        }
        It 'marks the hour of the highest queue in the chart of the card it opens' {
            $tile = "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === 'Highest queue').click(), true"
            Assert-Lands $script:DetailedUrl 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' '!document.querySelector("#tab-panel-queues .q-server")' { Invoke-ExlJs $script:Edge $tile | Out-Null } 'qs-exch01' 'Queues over time'
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#qs-exch01 .q-hit").length === 1' 30 | Should -BeTrue
            (Invoke-ExlJs $script:Edge 'document.querySelector("#qs-exch01 .q-hit title").textContent') | Should -BeExactly 'Hour opened by the link: 2026-11-19 08:00'
            $inside = Invoke-ExlJs $script:Edge '(() => { const hit = document.querySelector("#qs-exch01 .q-hit").getBoundingClientRect(), chart = document.querySelector("#qs-exch01 .q-chart svg").getBoundingClientRect(); return hit.width > 0 && hit.left >= chart.left && hit.right <= chart.right + 1; })()'
            $inside | Should -BeTrue
        }
        It 'opens the card of the server of the back pressure tile and marks the start of the period when the chart holds it' {
            $tile = "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === 'Back pressure').click(), true"
            Assert-Lands $script:DetailedUrl 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' '!document.querySelector("#tab-panel-queues .q-server")' { Invoke-ExlJs $script:Edge $tile | Out-Null } 'qs-exch01' 'Queues over time'
            $state = Invoke-ExlJs $script:Edge '({ hits: document.querySelectorAll("#qs-exch01 .q-hit").length, periods: document.querySelectorAll("#qs-exch01 .q-ep").length })'
            $state.hits | Should -Be $(if ($state.periods) { 1 } else { 0 })
        }
        It 'does not wait for a block that the card does not have: the tile Deferred of a report without lists, for a server without indicators, opens its card at once' {
            $html = [IO.File]::ReadAllText($script:UsagePath)
            $at = $html.IndexOf('"indicators":[')
            $at | Should -BeGreaterThan 0
            $open = $at + '"indicators":'.Length; $depth = 0; $close = -1
            for ($i = $open; $i -lt $html.Length; $i++) { if ($html[$i] -eq '[') { $depth++ } elseif ($html[$i] -eq ']') { $depth--; if ($depth -eq 0) { $close = $i; break } } }
            $close | Should -BeGreaterThan $open
            $bare = Join-Path (Split-Path $script:UsagePath -Parent) 'without-indicators.html'
            [IO.File]::WriteAllText($bare, $html.Substring(0, $open) + '[]' + $html.Substring($close + 1), [Text.UTF8Encoding]::new($false))
            Open-Fresh ([Uri]::new($bare).AbsoluteUri)
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#views .vbtn").length > 0' 120 | Should -BeTrue
            Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Mail flow").click(), true' | Out-Null
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' 120 | Should -BeTrue
            Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === 'Deferred').click(), true" | Out-Null
            $clock = [Diagnostics.Stopwatch]::StartNew()
            Wait-ExlJs $script:Edge $script:Landed.Replace('__ID__', 'qs-exch01') 10 | Should -BeTrue
            $clock.Elapsed.TotalSeconds | Should -BeLessThan 8
            (Invoke-ExlJs $script:Edge '!document.getElementById("qp-exch01")') | Should -BeTrue
            @(Get-PageFaults).Count | Should -Be 0
        }
        It 'lands on the card of a server from its line in By server on the first open' {
            $line = '[...document.querySelectorAll("#tab-panel-overview-mail .mf-panel button")].find(b => b.textContent === "Queues").click(), true'
            Assert-Lands $script:DetailedUrl 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr").length === 3' '!document.querySelector("#tab-panel-queues .q-server")' { Invoke-ExlJs $script:Edge $line | Out-Null } 'qs-exch01' 'Queues over time'
        }
    }

    Context 'a Usage report' {
        BeforeAll {
            Open-Fresh $script:UsageUrl
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#views .vbtn").length > 0' 120 | Should -BeTrue
            Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Mail flow").click(), true' | Out-Null
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5' 60 | Should -BeTrue
        }
        It 'has no list of messages: the second tile opens the SMTP clients that refused most, and a note says where the lists are' {
            $o = Get-Overview
            $o.notice | Should -BeTrue
            $o.tiles[1].go | Should -Be 'Opens SMTP clients, most refusals first'
            Click-Tile 'Refused, not delivered or pending'
            (Get-Place).tab | Should -Match '^SMTP clients'
            @(Get-PageFaults).Count | Should -Be 0
        }
        It 'keeps the Pressure indicators of Queues over time for the tile Deferred, which has no Messages to open' {
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
            ((Get-Overview).tiles | Where-Object label -EQ 'Deferred').go | Should -Be 'Opens Queues over time, Pressure indicators'
            Click-Tile 'Deferred'
            (Get-Place).tab | Should -Be 'Queues over time'
            @(Get-PageFaults).Count | Should -Be 0
        }
    }

    Context 'the portal' {
        BeforeAll {
            Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&day=2026-11-19&days=1"
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' 120 | Should -BeTrue
        }
        It 'fills the tiles from the answers of the portal, the cheap tiles first and the heavier read after them' {
            @(Get-PageFaults).Count | Should -Be 0
            $o = Get-Overview
            ($o.tiles.value -join '|') | Should -Be "$($script:Late['late']['count'])|$($script:Late['unresolved']['count'])|$($script:Late['deferred']['count'])|10 min|$($script:Late['highestQueue']['value'])"
            $calls = @(Invoke-ExlJs $script:Edge '[...performance.getEntriesByType("resource")].filter(e => e.name.includes("/api/views/mail")).map(e => ({ part: new URL(e.name).searchParams.get("part"), start: e.startTime, end: e.responseEnd }))')
            # A request that the portal turns away as busy is asked again: the first read of the rows starts after the last answer of the cheap part.
            $calls[0].part | Should -Be 'quick'
            $quick = @($calls | Where-Object part -EQ 'quick' | Select-Object -Last 1)[0]
            $first = @($calls | Where-Object part -EQ 'pressure' | Select-Object -First 1)[0]
            $first.start | Should -BeGreaterOrEqual $quick.end
        }
        It 'draws the line of the server with the states of both parts' {
            (Get-Overview).rows | Should -Be @('EXCH01 | Back pressure,Poison messages | Queues,SMTP clients')
        }
        It 'opens the messages without a good end from the portal as from a report' {
            Click-Tile 'Refused, not delivered or pending'
            Wait-ExlJs $script:Edge '/^\d+ /.test(document.getElementById("result-state").textContent)' 60 | Should -BeTrue
            (Get-Place).tab | Should -Match '^Messages'
            (Get-Place).result | Should -Match "^$($script:Late['unresolved']['count']) "
        }
        It 'opens the messages that were deferred from the portal as from a report, the most deferred first' {
            Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&day=2026-11-19&days=1"
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' 120 | Should -BeTrue
            Click-Tile 'Deferred'
            Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && /^\d+ of /.test(document.getElementById("result-state").textContent) && location.hash.includes("sort=Deferrals")' 60 | Should -BeTrue
            $place = Get-Place
            $place.tab | Should -Match '^Messages'
            $place.hash | Should -Match 'sort=Deferrals'
            $grid = Get-Grid
            $grid.sorted | Should -Be @('Deferrals desc')
            $grid.rows.Count | Should -Be 1
            $grid.rows[0][$grid.heads.IndexOf('Message ID')] | Should -Be '<deferred.1@fabrikam.example>'
            $grid.rows[0][$grid.heads.IndexOf('Deferrals')] | Should -Be '2'
            @(Get-PageFaults).Count | Should -Be 0
        }
        It 'lands on <Id> from the tile <Label> in the portal when the address is pasted and the tile is the first click' -ForEach @(
            @{ Label = 'Slower than 5 min'; Id = 'ms-delivery'; Tab = 'Mail statistics'; Absent = '!document.getElementById("ms-delivery")' }
            @{ Label = 'Highest queue'; Id = 'qs-exch01'; Tab = 'Queues over time'; Absent = '!document.querySelector("#tab-panel-queues .q-server")' }
        ) {
            $tile = "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === '$Label').click(), true"
            Assert-Lands "$($script:Portal.Url)/#token=$($script:Portal.Token)&day=2026-11-19&days=1" 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' $Absent { Invoke-ExlJs $script:Edge $tile | Out-Null } $Id $Tab
        }
        It 'says that the overview is not built for one user' {
            Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&day=2026-11-19&days=1&user=alice"
            Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-mail .mf-empty")' 120 | Should -BeTrue
            (Get-Overview).empty | Should -Match 'not built for one user'
            @(Get-PageFaults).Count | Should -Be 0
        }
    }
}
