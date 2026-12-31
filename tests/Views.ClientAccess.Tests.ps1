#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Client access view: its figures (tiles, client requests per hour or per day, one entry per protocol) in the description of a report and in the portal
# (GET /api/views/client), computed by the same code, and the page that draws them (overview, Protocol statistics) in a real browser. The database is
# small and written by hand, so that every figure has a known value: four sessions on two hours, three protocols, two days.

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
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-client-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Edge = $null
    $script:Counter = 0
    $script:Hour = 3600000L
    $script:Day = [DateTimeOffset]::new(2026, 11, 19, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()

    function Add-Usage($Store, [string]$Day, [string]$Server, [string]$User, [string]$Protocol, [long]$Requests, [long]$ClientErrors, [long]$ServerErrors, [long]$TotalMs, [long]$MaxMs) {
        $Store.Exec("INSERT INTO access_usage(day,server,user,protocol,mailbox,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms) VALUES('$Day','$Server','$User','$Protocol',NULL,$Requests,$($Requests - $ClientErrors - $ServerErrors),$ClientErrors,$ServerErrors,0,0,$TotalMs,$MaxMs,0,0,0,0);")
    }
    function Add-Action($Store, [string]$Day, [string]$Server, [string]$Protocol, [long]$Requests, [long]$Failures, [long]$Slow) {
        $Store.Exec("INSERT INTO access_action(day,server,protocol,action,requests,failures,slow,total_ms,max_ms) VALUES('$Day','$Server','$Protocol','Operation',$Requests,$Failures,$Slow,0,0);")
    }
    function Add-Client($Store, [string]$Day, [string]$User, [string]$Protocol, [string]$Server, [string]$Authentication) {
        $Store.Exec("INSERT INTO access_client(day,user,protocol,client_ip,user_agent,device_id,device_type,software,requests,failures,first_ms,last_ms,servers,auth_type) VALUES('$Day','$User','$Protocol','10.0.0.1','agent','device',NULL,NULL,1,0,0,0,'$Server','$Authentication');")
    }
    # A session of a known outcome: ok, slow (OK (slow)), recovered or failed.
    function Add-Session($Store, [long]$Id, [long]$Start, [long]$Minutes, [string]$User, [string]$Protocol, [string]$Server, [long]$Requests, [string]$Kind) {
        $end = $Start + $Minutes * 60000
        $failures = switch ($Kind) { 'recovered' { 5 } 'failed' { $Requests } default { 0 } }
        $successes = $Requests - $failures
        $slow = if ($Kind -eq 'slow') { 3 } else { 0 }
        $firstFailure = if ($failures) { $Start + 60000 } else { 0 }
        $lastFailure = if ($failures) { $Start + 120000 } else { 0 }
        $firstSuccess = if ($successes) { $Start } else { 0 }
        $lastSuccess = if ($successes) { $end } else { 0 }
        $Store.Exec("INSERT INTO client_session(id,skey,day,start_ms,end_ms,user,protocol,front_ends,requests,successes,failures,slow,first_success_ms,last_success_ms,first_failure_ms,last_failure_ms,total_ms,max_ms,bytes_in,bytes_out) VALUES($Id,'s$Id','2026-11-19',$Start,$end,'$User','$Protocol','$Server',$Requests,$successes,$failures,$slow,$firstSuccess,$lastSuccess,$firstFailure,$lastFailure,0,0,0,0);")
    }
    function New-ClientDatabase([string]$Name, [bool]$Sessions = $true, [bool]$Rows = $true) {
        $path = Join-Path $script:Work "$Name.sqlite"
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        try {
            if ($Rows) {
                Add-Usage $store '2026-11-19' 'EX1' 'u1' 'Mapi' 100 3 2 20000 900
                Add-Usage $store '2026-11-19' 'EX1' 'u2' 'Mapi' 50 0 0 5000 300
                Add-Usage $store '2026-11-19' 'EX1' 'u1' 'Eas' 40 4 0 8000 1500
                Add-Usage $store '2026-11-19' 'EX2' 'u3' 'Ews' 10 0 0 1000 200
                Add-Usage $store '2026-11-18' 'EX1' 'u1' 'Mapi' 30 0 0 3000 200
                Add-Action $store '2026-11-19' 'EX1' 'Mapi' 150 5 7
                Add-Action $store '2026-11-19' 'EX1' 'Eas' 40 4 3
                Add-Action $store '2026-11-19' 'EX2' 'Ews' 10 0 0
                Add-Client $store '2026-11-19' 'u1' 'Mapi' 'EX1' 'OAuth'
                Add-Client $store '2026-11-19' 'u2' 'Mapi' 'EX1' 'OAuth'
                Add-Client $store '2026-11-19' 'u1' 'Eas' 'EX1' 'Basic'
                Add-Client $store '2026-11-19' 'u3' 'Ews' 'EX2' 'Kerberos'
            }
            if ($Sessions) {
                $store.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES('session_max_span_ms','86400000');")
                Add-Session $store 1 ($script:Day + 8 * $script:Hour + 10 * 60000) 30 'u1' 'Mapi' 'EX1' 60 'ok'
                Add-Session $store 2 ($script:Day + 8 * $script:Hour + 50 * 60000) 40 'u1' 'Mapi' 'EX1' 40 'recovered'
                Add-Session $store 3 ($script:Day + 9 * $script:Hour + 5 * 60000) 15 'u2' 'Eas' 'EX1' 40 'slow'
                Add-Session $store 4 ($script:Day + 9 * $script:Hour + 40 * 60000) 5 'u3' 'Ews' 'EX2' 10 'failed'
            }
        } finally { $store.Dispose() }
        $path
    }
    function New-Folder([string]$Name) {
        $script:Counter++
        $path = Join-Path $script:Work ('{0}{1}' -f $Name, $script:Counter)
        [void][IO.Directory]::CreateDirectory($path)
        $path
    }
    # The report of a period of the database; the description holds the figures under ext.views.client.
    function Get-Report([string]$Path, [long]$From, [long]$To, [hashtable]$Options = @{}) {
        $store = [ExchangeLogReport.Store]::new($Path, $true, 'synthetic')
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.StartMs = $From; $q.EndMs = $To; $q.OutputFolder = New-Folder 'report'; $q.Zone = [TimeZoneInfo]::Utc
            $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
            foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
            [ExchangeLogReport.ReportBuilder]::Build($store, $q)
        } finally { $store.Dispose() }
    }
    function Get-Figures($Report) { $Report.Ext['views']['client'] }
    function Start-Portal([string]$Path, [string]$Zone = 'UTC') {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json')
        $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60; $o.MaxConcurrency = 4
        $o.Zone = [TimeZoneInfo]::FindSystemTimeZoneById($Zone)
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
    function Get-Period([long]$From, [long]$To) {
        'from={0}&to={1}' -f [uri]::EscapeDataString([DateTimeOffset]::FromUnixTimeMilliseconds($From).ToString('yyyy-MM-ddTHH:mm:ssZ')), [uri]::EscapeDataString([DateTimeOffset]::FromUnixTimeMilliseconds($To).ToString('yyyy-MM-ddTHH:mm:ssZ'))
    }
    function Get-ProtocolRow($Figures, [string]$Name) { @($Figures['protocols'] | Where-Object { $_['protocol'] -eq $Name })[0] }

    $script:Database = New-ClientDatabase 'full'
    $script:Portal = Start-Portal $script:Database
    # From before the first session: the sessions cover the period and the hours are drawn.
    $script:HourFrom = $script:Day + 7 * $script:Hour + 30 * 60000
    $script:HourTo = $script:Day + 12 * $script:Hour
}

AfterAll {
    Stop-ExlEdge $script:Edge
    foreach ($p in $script:Hosts) {
        if (-not $p.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($p.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $p.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$p.Task.Wait(15000)
        }
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Client access view wiring' {
    It 'registers its route, its source file and its page module' {
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
        $serve = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ServeRead', $true)
        $serve.GetMethod('ViewClient', $flags).ReturnType | Should -Be ([object])
        $serve.GetField('ViewClientParameters', $flags).GetValue($null) | Should -Be @('from', 'to', 'server', 'user')
        $aggregate = $serve.GetField('ViewClientAggregate', $flags)
        $aggregate.IsLiteral | Should -BeTrue
        $aggregate.GetRawConstantValue() | Should -BeTrue -Because 'the route reads every client session and daily row of the period'
        $flavours = Get-EngineSourceFlavours 'Engine.ViewClientAccess.cs'
        $flavours.Collection | Should -BeFalse
        $flavours.Report | Should -BeTrue
        $flavours.Portal | Should -BeTrue
        Assert-ModuleListed 'clientaccess' $script:Root
    }
}

Describe 'The figures in the description of a report' {
    It 'counts the requests, the failures and the slow requests of the period, and the sessions by outcome' {
        $report = Get-Report $script:Database $script:Day ($script:Day + 86400000)
        $f = Get-Figures $report
        $f['available'] | Should -BeTrue
        $t = $f['tiles']
        $t['requests'] | Should -Be 200
        $t['failedRequests'] | Should -Be 9
        $t['slowRequests'] | Should -Be 10
        $t['sessions'] | Should -Be 4
        $t['sessionsWithFailures'] | Should -Be 2
        $t['slowSessions'] | Should -Be 1
        $t['unresolved'] | Should -Be 0
        $f['serverSide']['collected'] | Should -BeFalse
    }
    It 'says that performance counters are collected when an hour or a day of the period holds one for a server of the selection' {
        $end = $script:Day + 86400000
        $path = New-ClientDatabase 'counters'
        $add = { param([string]$Sql) $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic'); try { $store.Exec($Sql) } finally { $store.Dispose() } }
        $collected = { param([hashtable]$Options = @{}) (Get-Figures (Get-Report $path $script:Day $end $Options))['serverSide']['collected'] }
        & $add "INSERT INTO perf_stat_hour(hour_ms,server,counter,instance,n,sum,min,max) VALUES($($script:Day - 2 * $script:Hour),'EX1',14,0,60,600,5,20),($end,'EX1',14,0,60,600,5,20);"
        & $collected | Should -BeFalse -Because 'both hours are outside the period'
        & $add "INSERT INTO perf_stat_hour(hour_ms,server,counter,instance,n,sum,min,max) VALUES($($script:Day + 3 * $script:Hour),'EX1',14,0,60,600,5,20);"
        & $collected | Should -BeTrue
        & $collected @{ Servers = [string[]]@('ex1') } | Should -BeTrue
        & $collected @{ Servers = [string[]]@('EX2') } | Should -BeFalse
        & $add "INSERT INTO perf_stat_day(day_ms,server,counter,instance,n,sum,min,max) VALUES($($script:Day),'EX2',14,0,1440,14400,5,20);"
        & $collected @{ Servers = [string[]]@('ex2') } | Should -BeTrue
    }
    It 'gives one entry per protocol, most requests first, with its users, failures, latency and the kind of authentication in use' {
        $f = Get-Figures (Get-Report $script:Database $script:Day ($script:Day + 86400000))
        @($f['protocols'] | ForEach-Object { $_['protocol'] }) -join ',' | Should -BeExactly 'Mapi,Eas,Ews'
        $mapi = Get-ProtocolRow $f 'Mapi'
        $mapi['requests'] | Should -Be 150; $mapi['failed'] | Should -Be 5; $mapi['slow'] | Should -Be 7; $mapi['users'] | Should -Be 2
        $mapi['averageMs'] | Should -Be 166; $mapi['maxMs'] | Should -Be 900
        $mapi['authentication'] | Should -BeExactly 'modern'
        (Get-ProtocolRow $f 'Eas')['authentication'] | Should -BeExactly 'basic'
        (Get-ProtocolRow $f 'Ews')['authentication'] | Should -BeExactly 'legacy'
        (Get-ProtocolRow $f 'Eas')['averageMs'] | Should -Be 200
    }
    It 'draws the requests per hour of the sessions when they cover the whole period, with the hours of the period that hold none' {
        $f = Get-Figures (Get-Report $script:Database $script:HourFrom $script:HourTo)
        $chart = $f['chart']
        $chart['unit'] | Should -BeExactly 'hour'
        $chart['zone'] | Should -BeExactly 'report'
        @($chart['rows'] | ForEach-Object { $_[1] }) -join ',' | Should -BeExactly '0,100,50,0,0'
        $chart['rows'][0][0] | Should -Be (($script:Day + 7 * $script:Hour) / 1000)
        $chart['rows'][1][0] - $chart['rows'][0][0] | Should -Be 3600
    }
    It 'draws the requests per day when the stored sessions start after the period, and when the period is longer than 14 days' {
        $f = Get-Figures (Get-Report $script:Database ($script:Day - 86400000) ($script:Day + 86400000))
        $f['chart']['unit'] | Should -BeExactly 'day'
        @($f['chart']['rows'] | ForEach-Object { $_[1] }) -join ',' | Should -BeExactly '30,200'
        $f['chart']['rows'][0][0] | Should -Be (($script:Day - 86400000) / 1000)
        $f['tiles']['requests'] | Should -Be 230
        $long = Get-Figures (Get-Report $script:Database ($script:Day - 20 * 86400000) ($script:Day + 86400000))
        $long['chart']['unit'] | Should -BeExactly 'day'
        @($long['chart']['rows']).Count | Should -Be 21
    }
    It 'shows the wall clock of the report zone, and UTC for a zone that is not on a whole hour' {
        $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Europe/Paris')
        $f = Get-Figures (Get-Report $script:Database $script:HourFrom $script:HourTo @{ Zone = $paris })
        $f['chart']['zone'] | Should -BeExactly 'report'
        $f['chart']['rows'][1][0] | Should -Be (($script:Day + 8 * $script:Hour) / 1000 + 3600)
        $india = [TimeZoneInfo]::FindSystemTimeZoneById('Asia/Kolkata')
        $half = Get-Figures (Get-Report $script:Database $script:HourFrom $script:HourTo @{ Zone = $india })
        $half['chart']['zone'] | Should -BeExactly 'UTC'
        $half['chart']['rows'][1][0] | Should -Be (($script:Day + 8 * $script:Hour) / 1000)
    }
    It 'narrows the figures to a server and to a user, and leaves the slow requests out when a user is chosen (they are measured per server)' {
        $ex2 = Get-Figures (Get-Report $script:Database $script:Day ($script:Day + 86400000) @{ Servers = [string[]]@('ex2') })
        $ex2['tiles']['requests'] | Should -Be 10
        $ex2['tiles']['sessions'] | Should -Be 1
        $ex2['tiles']['sessionsWithFailures'] | Should -Be 1
        @($ex2['protocols']).Count | Should -Be 1
        $u1 = Get-Figures (Get-Report $script:Database $script:Day ($script:Day + 86400000) @{ Users = [string[]]@('U1') })
        $u1['tiles']['requests'] | Should -Be 140
        $u1['tiles']['slowRequests'] | Should -BeNullOrEmpty
        $u1['tiles']['sessions'] | Should -Be 2
        (Get-ProtocolRow $u1 'Mapi')['slow'] | Should -BeNullOrEmpty
    }
    It 'is available with zeros when nothing was collected, and has no hour when no session is stored' {
        $none = Get-Figures (Get-Report (New-ClientDatabase 'empty' $false $false) $script:Day ($script:Day + 86400000))
        $none['available'] | Should -BeTrue
        $none['tiles']['requests'] | Should -Be 0
        @($none['protocols']).Count | Should -Be 0
        $none['chart']['unit'] | Should -BeExactly 'day'
        $bare = Get-Figures (Get-Report (New-ClientDatabase 'nosessions' $false) $script:HourFrom $script:HourTo)
        $bare['chart']['unit'] | Should -BeExactly 'day'
        $bare['tiles']['sessions'] | Should -Be 0
    }
    It 'adds nothing to an Edge Transport report, and keeps the other entries of the views when it adds its own' {
        $edge = Get-Report $script:Database $script:Day ($script:Day + 86400000) @{ Edge = $true; EdgeServers = [string[]]@('EX1'); ConfiguredServers = [string[]]@('EX1') }
        @(@(if ($edge.Ext.ContainsKey('views')) { $edge.Ext['views'].Keys }) | Where-Object { $_ -notin 'queueDatabase', 'mail', 'health', 'healthHours', 'healthCounters', 'summary' }) | Should -BeNullOrEmpty
        if ($edge.Ext.ContainsKey('views')) { $edge.Ext['views'].ContainsKey('client') | Should -BeFalse }
        $internal = [Reflection.BindingFlags]'NonPublic,Public,Static'
        $builder = [ExchangeLogReport.ReportBuilder]
        $contextType = $builder.Assembly.GetType('ExchangeLogReport.ReportBuilder+ReportContext', $true)
        $x = [Activator]::CreateInstance($contextType)
        $x.Ext = [Collections.Generic.Dictionary[string, object]]::new()
        $mail = [Collections.Generic.Dictionary[string, object]]::new(); $mail['mail'] = 'kept'
        $x.Ext['views'] = $mail
        $views = $builder.GetMethod('ViewsExt', $internal).Invoke($null, @($x))
        $views['client'] = 1
        $x.Ext['views']['mail'] | Should -BeExactly 'kept'
        $x.Ext['views']['client'] | Should -Be 1
    }
}

Describe 'The portal call' {
    It 'gives the figures of the report for the same period, from the same code' {
        $report = Get-Figures (Get-Report $script:Database $script:HourFrom $script:HourTo)
        $answer = Get-Json (Request $script:Portal "/api/views/client?$(Get-Period $script:HourFrom $script:HourTo)")
        foreach ($key in 'tiles', 'chart', 'protocols', 'serverSide') {
            ($answer[$key] | ConvertTo-Json -Depth 10 -Compress) | Should -BeExactly (($report[$key] | ConvertTo-Json -Depth 10 -Compress) -replace ',"unresolved":0', '') -Because $key
        }
    }
    It 'answers for a server, and leaves out the slow requests when a user is chosen' {
        $server = Get-Json (Request $script:Portal "/api/views/client?$(Get-Period $script:Day ($script:Day + 86400000))&server=ex2")
        $server['tiles']['requests'] | Should -Be 10
        $server['tiles']['sessions'] | Should -Be 1
        $user = Get-Json (Request $script:Portal "/api/views/client?$(Get-Period $script:Day ($script:Day + 86400000))&user=U1")
        $user['tiles']['requests'] | Should -Be 140
        $user['tiles'].ContainsKey('slowRequests') | Should -BeTrue
        $user['tiles']['slowRequests'] | Should -BeNullOrEmpty
    }
    It 'draws the hours in the zone of the portal' {
        $paris = Start-Portal $script:Database 'Europe/Paris'
        $answer = Get-Json (Request $paris "/api/views/client?$(Get-Period $script:HourFrom $script:HourTo)")
        $answer['chart']['unit'] | Should -BeExactly 'hour'
        $answer['chart']['rows'][1][0] | Should -Be (($script:Day + 8 * $script:Hour) / 1000 + 3600)
    }
    It 'refuses a period of more than 31 days' {
        $response = Request $script:Portal "/api/views/client?$(Get-Period ($script:Day - 40 * 86400000) $script:Day)"
        $response.StatusCode | Should -Be 422
        (Get-Json $response)['error']['code'] | Should -BeExactly 'PeriodTooLarge'
    }
}

Describe 'The anonymised export' {
    It 'keeps the protocols and the shape of the figures, and stops for nothing it has no class for' {
        $report = Get-Report $script:Database $script:HourFrom $script:HourTo
        $json = ($report.Ext['views'] | ConvertTo-Json -Depth 12 -Compress)
        $apply = [ExchangeLogReport.ReportBuilder].GetMethod('ApplyAnonymisation', [Reflection.BindingFlags]'NonPublic,Static')
        $contextType = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ReportBuilder+ReportContext', $true)
        $store = [ExchangeLogReport.Store]::new((Join-Path (New-Folder 'anon') 'unit.sqlite'), $false, 'synthetic')
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.Anonymise = $true; $q.ConfiguredServers = [string[]]@('EX1', 'EX2'); $q.OutputFolder = New-Folder 'out'; $q.FilePrefix = 'u'
            $x = [Activator]::CreateInstance($contextType)
            $x.Store = $store; $x.Request = $q; $x.Result = [ExchangeLogReport.ReportResult]::new()
            $x.Sets = [Collections.Generic.List[ExchangeLogReport.Dataset]]::new()
            $x.Ext = [Collections.Generic.Dictionary[string, object]]::new()
            $x.Ext['views'] = [Text.Json.Nodes.JsonNode]::Parse($json)
            try { $apply.Invoke($null, @($x)) | Out-Null } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
            $kept = $x.Ext['views'].ToJsonString() | ConvertFrom-Json -AsHashtable -Depth 12
            @($kept['client']['protocols'] | ForEach-Object { $_['protocol'] }) -join ',' | Should -BeExactly 'Mapi,Eas,Ews'
            $kept['client']['chart']['unit'] | Should -BeExactly 'hour'
            $kept['client']['tiles']['requests'] | Should -Be 200
        } finally { $store.Dispose() }
    }
}

Describe 'The page' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        $script:Settings = $null
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:HourFrom; $q.EndMs = $script:HourTo; $q.Zone = [TimeZoneInfo]::Utc; $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false
        $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'; $q.ConfiguredServers = [string[]]@('EX1', 'EX2')
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = New-Folder 'page'
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $script:DetailedUrl = [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }
        $q.Detailed = $false; $q.OutputFolder = New-Folder 'page'
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $script:UsageUrl = [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }
        $script:Edge = Start-ExlEdge -WorkFolder $script:Work
        [void](Invoke-ExlCdp $script:Edge 'Log.enable')
        [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')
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
        function Open-Sub([string]$Name) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tabs button')].find(b => !b.hidden && b.firstChild.textContent === '$Name').click(), true" | Out-Null }
        $script:Tiles = '[...document.querySelectorAll("#tab-panel-overview-client .ca-tile")].map(t => t.querySelector(".tile-label").textContent + "=" + t.querySelector("strong").textContent).join("|")'
    }

    It 'opens Client access on its overview: tiles, the chart of the hours and the protocols, from the description of the report' {
        Open-Fresh "$($script:DetailedUrl)#view=client"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#tab-panel-overview-client .ca-tile").length > 0' 120 | Should -BeTrue
        $tabs = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|")'
        $tabs | Should -BeExactly 'Overview|Protocol statistics|Client sessions|Failed and slow requests|Users and devices|Operations|Authentication'
        (Invoke-ExlJs $script:Edge $script:Tiles) | Should -BeExactly 'Sessions with failures=2|Slow sessions=1|Unresolved failures=0'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-client .ca-panel h3").textContent') | Should -BeExactly 'Client requests per hour'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-client rect.ca-col").length') | Should -Be 5
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-client .ca-chips button")].map(b => b.textContent).join(",")') | Should -BeExactly 'Mapi,Eas,Ews'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens the sessions with a failure, the slow ones and the sessions of an hour from the tiles and the bars' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-client .ca-tile").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelector("#tabs button.active").firstChild.textContent === "Client sessions" && document.querySelectorAll("#spacer .grid-row").length > 0' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length') | Should -Be 2
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-client .ca-tile")][1].click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active").firstChild.textContent === "Client sessions" && document.querySelectorAll("#spacer .grid-row").length === 1' 60 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-client rect.ca-click")][1].dispatchEvent(new MouseEvent("click", { bubbles: true })), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active").firstChild.textContent === "Client sessions" && document.querySelectorAll("#xchips .server-chip").length === 1 && document.querySelectorAll("#spacer .grid-row").length === 2' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#xchips .server-chip").firstChild.textContent') | Should -Match 'Started in the hour of 2026-11-19 08:00'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws one card per protocol in Protocol statistics, says that no server counter is collected, and a protocol chip scrolls to its card' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active").firstChild.textContent === "Overview"' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-client .ca-chips button")].find(b => b.textContent === "Ews").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-protocols .ca-card").length === 3 && document.querySelector("#tab-panel-protocols .ca-card.ca-focus")' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-protocols .ca-card.ca-focus").dataset.protocol') | Should -BeExactly 'Ews'
        $cards = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-protocols .ca-card")].map(c => c.dataset.protocol + ":" + [...c.querySelectorAll(".kv b")].map(b => b.textContent).join("/") + ":" + (c.querySelector(".pill") || { textContent: "" }).textContent).join("|")'
        $cards | Should -BeExactly 'Mapi:150/2/166 ms:Modern authentication only|Eas:40/1/200 ms:Basic still used|Ews:10/1/100 ms:Legacy authentication used'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-protocols .ca-card")].every(c => /Server side: no performance counter is collected/.test(c.textContent))') | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-protocols .ca-card")][0].querySelector(".ca-around button").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active").firstChild.textContent === "Client sessions" && document.querySelectorAll("#spacer .grid-row").length === 2' 60 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the tiles of the requests in a report without sessions, and does not make the bars of the hours links' {
        Open-Fresh "$($script:UsageUrl)#view=client"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#tab-panel-overview-client .ca-tile").length > 0' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge $script:Tiles) | Should -BeExactly 'Failed requests=9|Slow requests=10'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-client rect.ca-click").length') | Should -Be 0
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-client .ca-tile")][1].click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active").firstChild.textContent === "Operations"' 60 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'says that a scope does not narrow its figures in a report' {
        Open-Fresh "$($script:DetailedUrl)#view=client&server=EX1"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#tab-panel-overview-client .ca-tile").length > 0' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-client .ca-note").textContent') | Should -Match 'every server and user of the report'
    }
    It 'reads the figures of the portal, and the unresolved failures of the servers of its overview' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=client&tab=overview&day=2026-11-19&days=1"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-client .ca-tile").length === 3' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge $script:Tiles) | Should -BeExactly 'Sessions with failures=2|Slow sessions=1|Unresolved failures=0'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-client .ca-panel h3").textContent') | Should -BeExactly 'Client requests per day'
        @(Get-PageFaults).Count | Should -Be 0
    }
}
