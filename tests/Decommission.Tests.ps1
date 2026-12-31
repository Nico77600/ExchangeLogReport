#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

<#
    Servers to decommission: the key Report.DecommissionServers, and the answer of the portal for each server of the list. One database holds a server
    for each case (used by clients only, by SMTP only, by other collected servers only, as back end only, never collected, with a gap in its logs,
    ready), read through GET /api/decommission by a real host. With an empty list the view does not exist: its route has nothing and the description
    of the report says nothing about it.
#>

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Module = Get-Module ExchangeLogReport
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-decommission-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $script:Day = [DateTimeOffset]::new((Get-DemoEnd).Date.AddDays(-2), [TimeSpan]::Zero)
    $script:Start = $script:Day.ToUnixTimeMilliseconds()
    $script:End = $script:Start + 86400000L
    $script:Hour = 3600000L

    function Add-Logs($Store, [string]$Server, [string[]]$Kinds, [long]$From = $script:Start, [long]$To = $script:End) {
        foreach ($kind in $Kinds) {
            $Store.Exec("INSERT INTO source_file(server,kind,path,first_ms,last_ms,last_write_ms) VALUES('$Server','$kind','\\$Server\$kind.log',$($From + 1000),$($To - 1000),$($To - 1000));")
        }
    }
    $script:AllLogs = 'HttpProxy', 'SmtpReceive', 'SmtpSend', 'Tracking'
    function Add-Usage($Store, [string]$Server, [string]$User, [long]$At, [string]$Protocol = 'Mapi') {
        $day = [DateTimeOffset]::FromUnixTimeMilliseconds($At).ToString('yyyy-MM-dd')
        $Store.Exec("INSERT INTO access_usage(day,server,user,protocol,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms) VALUES('$day','$Server','$User','$Protocol',10,10,0,0,0,0,100,20,$At,$($At + 60000),$($At + 60000),0);")
    }
    function Add-Session($Store, [string]$Front, [string]$Back, [string]$User, [long]$At, [string]$Device = '') {
        $day = [DateTimeOffset]::FromUnixTimeMilliseconds($At).ToString('yyyy-MM-dd')
        $key = [guid]::NewGuid().ToString('N')
        $Store.Exec("INSERT INTO client_session(skey,day,start_ms,end_ms,user,protocol,device_id,device_type,front_ends,back_ends,requests,successes,failures,slow,first_success_ms,last_success_ms,first_failure_ms,last_failure_ms,total_ms,max_ms,bytes_in,bytes_out,auth_modes) VALUES('$key','$day',$At,$($At + 120000),'$User','Mapi','$Device',$(if ($Device) { "'Phone'" } else { 'NULL' }),'$Front','$Back',5,5,0,0,$At,$($At + 120000),0,0,100,20,0,0,'Kerberos');")
    }
    function Add-Smtp($Store, [string]$Server, [string]$Direction, [string]$Remote, [string]$Helo, [long]$At, [string]$Local = '10.0.0.1:25', [string]$Role = 'FrontEnd') {
        $id = [guid]::NewGuid().ToString('N')
        $Store.Exec("INSERT INTO smtp_transaction(time_ms,server,direction,role,connector,session_id,local_ep,remote_ep,helo,status,rcpt_count) VALUES($At,'$Server','$Direction','$Role','Default','$id','$Local','$Remote','$Helo','Accepted',1);")
    }
    function Complete($Store) {
        $tx = $Store.Begin()
        try { $Store.ReconcileSmtpClients($tx); $Store.ReconcileMailFlow($tx); $Store.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
    }

    # The database: EXCH01 is the active server, the others are the cases.
    $script:Database = Join-Path $script:Work 'decommission.sqlite'
    $s = [ExchangeLogReport.Store]::new($script:Database, $false, 'test')
    try {
        $at = $script:Start + 10 * $script:Hour
        foreach ($name in 'EXCH01', 'EXCH02', 'EXCH03', 'EXCH04', 'EXCH05', 'EXCH08', 'EXCH09', 'EXCH10', 'EXCH11') { Add-Logs $s $name $script:AllLogs }
        $s.Exec("DELETE FROM source_file WHERE server='EXCH09' AND kind='Tracking';")
        Add-Logs $s 'EXCH12' @('HttpProxy') $script:Start ($script:Start + 12 * $script:Hour)
        Add-Logs $s 'EXCH12' @('SmtpReceive', 'SmtpSend', 'Tracking') ($script:Start + 12 * $script:Hour) $script:End
        # Active server: users, sessions, an external SMTP client, a mailbox delivery.
        Add-Usage $s 'EXCH01' 'alice' $at
        Add-Session $s 'EXCH01' 'EXCH01' 'alice' $at
        Add-Smtp $s 'EXCH01' 'Receive' '203.0.113.9:40001' 'mail.fabrikam.example' $at
        # EXCH02: used by client access only (front end).
        Add-Usage $s 'EXCH02' 'bob' $at 'Ews'
        # EXCH03: used by SMTP only (an application that is not a collected server).
        Add-Smtp $s 'EXCH03' 'Receive' '198.51.100.7:40002' 'app01.contoso.example' $at '10.0.0.3:25'
        # EXCH04: only the other collected servers talk to it (HELO of EXCH01, and a send to the address of EXCH01).
        Add-Smtp $s 'EXCH04' 'Receive' '10.0.0.1:40003' 'exch01.contoso.example' $at '10.0.0.4:25'
        Add-Smtp $s 'EXCH04' 'Send' '10.0.0.1:25' '' ($at + 1000) '10.0.0.4:40004' 'Hub'
        Add-Smtp $s 'EXCH04' 'Receive' '10.0.0.4:40005' 'EXCH04.contoso.example' ($at + 2000) '10.0.0.4:25' 'Mailbox'
        # EXCH05: back end only (another server received the requests, EXCH05 served the mailbox).
        Add-Session $s 'EXCH01' 'EXCH05' 'carol' $at 'dev-1'
        Add-Session $s 'EXCH01' 'EXCH01' 'carol' ($script:Start - 3 * 86400000L)
        # EXCH08: nothing in the period, the last client request is five days before it.
        Add-Usage $s 'EXCH08' 'dave' ($script:Start - 5 * 86400000L + 9 * $script:Hour)
        # EXCH10: mail delivered to a mailbox on it, nothing else. EXCH11: mail submitted on it, nothing else.
        $s.Exec("INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients) VALUES($at,'EXCH10','DELIVER','<d1@contoso.example>','d1','a@contoso.example','b@contoso.example');")
        $s.Exec("INSERT INTO message_event(time_ms,server,event_id,source,message_id,internal_id,log_id,sender,recipients,recipient_count,directionality,total_bytes) VALUES($at,'EXCH11','RECEIVE','STOREDRIVER','<s1@contoso.example>','1001','s1','a@contoso.example','[`"b@contoso.example`"]',1,'Originating',2048);")
        Complete $s
    } finally { $s.Dispose() }

    function Start-Host([string[]]$Listed, [string[]]$Collected = @()) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60; $o.Zone = [TimeZoneInfo]::Utc
        $o.DecommissionServers = [string[]]$Listed; $o.CollectedServers = [string[]]$Collected
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(30000)) { throw 'The host did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        return $h
    }
    function Get-Answer($HostInfo, [string]$Path) {
        Invoke-WebRequest -Uri ($HostInfo.Url + $Path) -Headers @{ 'X-Portal-Token' = $HostInfo.Token } -SkipHttpErrorCheck -TimeoutSec 60
    }
    $script:Period = 'from=' + $script:Day.ToString('yyyy-MM-ddTHH:mm:ssZ') + '&to=' + $script:Day.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ')
    # The names are given as a person writes them: any letter case.
    $script:Listed = 'exch02', 'Exch03', 'EXCH04', 'EXCH05', 'EXCH06', 'EXCH08', 'EXCH09', 'EXCH10', 'EXCH11', 'EXCH12'
    $script:Collected = 'EXCH01', 'EXCH02', 'EXCH03', 'EXCH04', 'EXCH05', 'EXCH06', 'EXCH08', 'EXCH09', 'EXCH10', 'EXCH11', 'EXCH12'
    $script:Http = Start-Host $script:Listed $script:Collected
    $script:Raw = Get-Answer $script:Http "/api/decommission?$script:Period"
    $script:Answer = $script:Raw.Content | ConvertFrom-Json -Depth 30
    function Get-Server([string]$Name) { @($script:Answer.servers | Where-Object server -EQ $Name)[0] }
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($h.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $h.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$h.Task.Wait(15000)
        }
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Servers to decommission: the list' {
    It 'keeps the collected servers in the order of the list, once each, whatever the letter case, and leaves the others out with a warning' {
        $r = & $script:Module { Resolve-ExlDecommissionServer -Value @('exch02', 'EXCH01', 'Exch02', 'exch09', ' ', $null) -Collected @('EXCH01', 'EXCH02') }
        $r.Servers | Should -Be @('EXCH02', 'EXCH01')
        $r.Warnings | Should -Be @('Report.DecommissionServers: "exch09" is not one of the collected servers (Servers). It is ignored.')
        $r.Errors | Should -BeNullOrEmpty
    }
    It 'refuses a value that is not text' {
        $r = & $script:Module { Resolve-ExlDecommissionServer -Value @('EXCH01', 7) -Collected @('EXCH01') }
        $r.Errors.Count | Should -Be 1
        $r.Errors[0] | Should -BeLike 'Report.DecommissionServers must list server names as text*'
    }
    It 'is empty by default and read, with its warnings, from the configuration file' {
        $dir = Join-Path $script:Work 'config'
        [void][IO.Directory]::CreateDirectory($dir)
        $write = {
            param($name, $report)
            $text = "@{ Servers = @(@{ Name = 'exch01' }, @{ Name = 'EXCH02' }); Sources = @{}; Noise = @{}; Collection = @{}; Storage = @{}; Report = @{ $report }; Logging = @{} }"
            $path = Join-Path $dir "$name.psd1"; [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false)); $path
        }
        $none = Import-ExlConfiguration -Path (& $write 'none' '') -Root $script:Root
        @($none.Report.DecommissionServers).Count | Should -Be 0
        $some = Import-ExlConfiguration -Path (& $write 'some' "DecommissionServers = @('exch02', 'EXCH77')") -Root $script:Root
        $some.Report.DecommissionServers | Should -Be @('EXCH02')
        $some.Warnings | Should -Contain 'Report.DecommissionServers: "EXCH77" is not one of the collected servers (Servers). It is ignored.'
        { Import-ExlConfiguration -Path (& $write 'bad' 'DecommissionServers = @(3)') -Root $script:Root } | Should -Throw '*Report.DecommissionServers must list server names as text*'
    }
    It 'gives the report request the list and the shipped configuration an empty one' {
        $shipped = Import-ExlConfiguration -Path (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1') -Root $script:Root
        @($shipped.Report.DecommissionServers).Count | Should -Be 0
        $shipped.Report['DecommissionServers'] = [string[]]@('EXCH01')
        $options = & $script:Module { param($s) Get-ExlReportOption -Settings $s } $shipped
        $options['DecommissionServers'] | Should -Be @('EXCH01')
    }
}

Describe 'Servers to decommission: the verdicts' {
    It 'answers every server of the list, in its order, spelled as it is collected' {
        $script:Answer.available | Should -BeTrue
        @($script:Answer.servers.server) | Should -Be @('EXCH02', 'EXCH03', 'EXCH04', 'EXCH05', 'EXCH06', 'EXCH08', 'EXCH09', 'EXCH10', 'EXCH11', 'EXCH12')
    }
    It 'says a server read by clients only is not ready, for client access only, on the front end' {
        $s = Get-Server 'EXCH02'
        $s.state | Should -BeExactly 'notReady'
        @($s.used) | Should -Be @('clientAccess')
        $s.clientAccess.used | Should -BeTrue
        $s.clientAccess.front.used | Should -BeTrue
        $s.clientAccess.back.used | Should -BeFalse
        $s.clientAccess.users | Should -Be 1
        @($s.clientAccess.protocols) | Should -Be @('Ews')
        $s.smtp.used | Should -BeFalse
        @($s.clientAccess.who | Where-Object kind -EQ 'User').name | Should -Be @('bob')
    }
    It 'says a server read by SMTP only is not ready, for SMTP only, and names the client' {
        $s = Get-Server 'EXCH03'
        $s.state | Should -BeExactly 'notReady'
        @($s.used) | Should -Be @('smtp')
        $s.clientAccess.used | Should -BeFalse
        $s.smtp.received | Should -Be 1
        $s.smtp.clients | Should -Be 1
        @($s.smtp.who)[0].helo | Should -BeExactly 'app01.contoso.example'
        @($s.smtp.who)[0].address | Should -BeExactly '198.51.100.7'
    }
    It 'does not count the traffic between the collected servers: it is relayed, and the server is ready' {
        $s = Get-Server 'EXCH04'
        $s.smtp.used | Should -BeFalse
        $s.smtp.received | Should -Be 0
        $s.smtp.sent | Should -Be 0
        $s.smtp.relayed | Should -Be 3
        @($s.smtp.relayServers) | Should -Contain 'EXCH01'
        $s.state | Should -BeExactly 'ready'
    }
    It 'reads client access on the back end too: a server that only served the mailbox is used, with its device' {
        $s = Get-Server 'EXCH05'
        $s.state | Should -BeExactly 'notReady'
        $s.clientAccess.used | Should -BeTrue
        $s.clientAccess.front.used | Should -BeFalse
        $s.clientAccess.back.used | Should -BeTrue
        $s.clientAccess.back.sessions | Should -Be 1
        $s.clientAccess.devices | Should -Be 1
        @($s.clientAccess.who | Where-Object kind -EQ 'Device').name | Should -Be @('Phone')
    }
    It 'says a server that was never collected is not proven, whatever the case it was written in' {
        $s = Get-Server 'EXCH06'
        $s.collected | Should -BeFalse
        $s.state | Should -BeExactly 'notProven'
        $s.logs.state | Should -BeExactly 'none'
    }
    It 'says a server with nothing in the period is ready, and when its last client request was' {
        $s = Get-Server 'EXCH08'
        $s.state | Should -BeExactly 'ready'
        $s.clientAccess.used | Should -BeFalse
        $s.smtp.used | Should -BeFalse
        $s.logs.state | Should -BeExactly 'cover'
        $s.clientAccess.back.covers | Should -BeTrue
        [long]$s.clientAccess.last | Should -BeLessThan ([long]($script:Start / 1000))
        [long]$s.clientAccess.last | Should -BeGreaterThan ([long](($script:Start - 6 * 86400000L) / 1000))
    }
    It 'says a clear server whose message tracking has a gap is not proven, and names the day' {
        $s = Get-Server 'EXCH09'
        $s.state | Should -BeExactly 'notProven'
        $s.logs.state | Should -BeExactly 'gap'
        $line = @($s.logs.lines | Where-Object kind -EQ 'tracking')[0]
        $line.missingCount | Should -Be 1
        @($line.missing) | Should -Be @($script:Day.ToString('yyyy-MM-dd'))
        @($s.unproven) | Should -Contain 'logs'
    }
    It 'counts mail delivered to a mailbox on the server as SMTP use' {
        $s = Get-Server 'EXCH10'
        $s.state | Should -BeExactly 'notReady'
        @($s.used) | Should -Be @('smtp')
        $s.smtp.delivered | Should -Be 1
        $s.smtp.clients | Should -Be 0
    }
    It 'counts mail submitted on the server as SMTP use' {
        $s = Get-Server 'EXCH11'
        @($s.used) | Should -Be @('smtp')
        $s.smtp.submitted | Should -Be 1
    }
    It 'judges the whole period by the days that the logs of each kind cover (a log that begins at noon covers the day)' {
        (Get-Server 'EXCH12').logs.state | Should -BeExactly 'cover'
    }
    It 'tells the state of the list: how many servers are ready' {
        $script:Answer.listed | Should -Be 10
        $script:Answer.ready | Should -Be 3
    }
    It 'narrows to one server of the list when the scope names it, in any letter case, and to none when it names another' {
        $one = (Get-Answer $script:Http "/api/decommission?$script:Period&server=exch03").Content | ConvertFrom-Json -Depth 30
        @($one.servers.server) | Should -Be @('EXCH03')
        $other = (Get-Answer $script:Http "/api/decommission?$script:Period&server=EXCH01").Content | ConvertFrom-Json -Depth 30
        @($other.servers).Count | Should -Be 0
    }
    It 'does not narrow the verdict by the user of the scope' {
        $r = (Get-Answer $script:Http "/api/decommission?$script:Period&user=nobody").Content | ConvertFrom-Json -Depth 30
        @($r.servers).Count | Should -Be 10
    }
    It 'refuses a period longer than the portal reads' {
        $long = 'from=' + $script:Day.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ') + '&to=' + $script:Day.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ')
        (Get-Answer $script:Http "/api/decommission?$long").StatusCode | Should -Be 422
    }
}

Describe 'Servers to decommission: the report' {
    BeforeAll {
        function Build-Report([string[]]$Listed, [scriptblock]$Tune = {}) {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.StartMs = $script:Start; $q.EndMs = $script:End; $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
            $q.WriteCsv = $false; $q.WriteHtml = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
            $q.ConfiguredServers = [string[]]$script:Collected
            $q.OutputFolder = Join-Path $script:Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            $q.DecommissionServers = [string[]]$Listed
            & $Tune $q
            $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'test')
            try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        }
    }
    It 'carries the verdicts in ext.decommission, with the figures of the portal, in the order of the list' {
        $r = Build-Report @('EXCH03', 'EXCH08', 'EXCH02')
        $d = $r.Ext['decommission']
        $d['available'] | Should -BeTrue
        @($d['servers'] | ForEach-Object { $_['server'] }) | Should -Be @('EXCH03', 'EXCH08', 'EXCH02')
        @($d['servers'] | ForEach-Object { $_['state'] }) | Should -Be @('notReady', 'ready', 'notReady')
        $portal = @($script:Answer.servers | Where-Object server -EQ 'EXCH03')[0]
        $d['servers'][0]['smtp']['received'] | Should -Be $portal.smtp.received
        $d['servers'][0]['clientAccess']['front']['used'] | Should -Be $portal.clientAccess.front.used
        $d['from'] | Should -Be ([long]($script:Start / 1000))
    }
    It 'adds nothing to the description when the list is empty, and judges a listed Edge server by the mail of its two sides, not by client access (Edge.Decommission.Tests.ps1)' {
        (Build-Report @()).Ext.ContainsKey('decommission') | Should -BeFalse
        $edge = (Build-Report @('EXCH03') { param($q) $q.Edge = $true; $q.EdgeServers = [string[]]@('EXCH03') }).Ext['decommission']
        $edge['available'] | Should -BeTrue -Because "$($edge['reason'])"
        $edge['servers'][0]['edge'] | Should -BeTrue
        $edge['servers'][0].ContainsKey('clientAccess') | Should -BeFalse
        $edge['servers'][0].ContainsKey('internet') | Should -BeTrue
        (Build-Report @('EXCH03')).Ext['decommission']['servers'][0].ContainsKey('edge') | Should -BeFalse
    }
    It 'says it does not judge servers in a report filtered on users' {
        $d = (Build-Report @('EXCH03') { param($q) $q.Users = [string[]]@('alice') }).Ext['decommission']
        $d['available'] | Should -BeFalse
        $d['reason'] | Should -Match 'filtered on users'
    }
    It 'does not carry the judgment of the servers in an anonymised export' {
        $d = (Build-Report @('EXCH03') { param($q) $q.Anonymise = $true; $q.AnonymiseKeyMode = 'PerExport'; $q.AnonymiseExternalDomains = 'Group'; $q.AnonymiseIpv4Bits = 24; $q.AnonymiseIpv6Bits = 48 }).Ext['decommission']
        ([string]$d['available']) | Should -BeExactly 'false'
        $d.ContainsKey('servers') | Should -BeFalse
    }
    It 'is set from the configuration into the report request by the host' {
        $request = [ExchangeLogReport.ReportRequest]::new()
        (& $script:Module { param($o) Set-ExlOption -Options $o -Name DecommissionServers -Value ([string[]]@('EXCH01', 'EXCH02')) } $request) | Should -BeTrue
        $request.DecommissionServers | Should -Be @('EXCH01', 'EXCH02')
    }
}

Describe 'Servers to decommission: an empty list' {
    BeforeAll {
        $script:Empty = Start-Host @() @('EXCH01')
        $script:Listing = Start-Host @('EXCH02') @('EXCH01', 'EXCH02')
    }
    It 'has no route content and no word in the description of the portal' {
        $a = (Get-Answer $script:Empty "/api/decommission?$script:Period").Content | ConvertFrom-Json
        @($a.PSObject.Properties.Name | Where-Object { $_ -ne 'cached' }) | Should -Be @('available')
        $a.available | Should -BeFalse
        $meta = Get-Answer $script:Empty "/api/report-meta?$script:Period"
        $meta.Content | Should -Not -Match 'decommission'
        @(($meta.Content | ConvertFrom-Json).ext.PSObject.Properties.Name) | Should -Not -Contain 'decommission'
    }
    It 'says in the description of the portal that the view exists when the list has a server' {
        $meta = (Get-Answer $script:Listing "/api/report-meta?$script:Period").Content | ConvertFrom-Json
        $meta.ext.decommission.available | Should -BeTrue
        $meta.ext.decommission.served | Should -BeTrue
        $meta.ext.decommission.listed | Should -Be 1
        @($meta.ext.decommission.servers) | Should -Be @('EXCH02')
    }
    It 'keeps the judgment in the response cache: the second call of a selection is not read again, whatever the order of its parameters' {
        $first = Get-Answer $script:Listing "/api/decommission?$script:Period"
        $second = Get-Answer $script:Listing "/api/decommission?$script:Period"
        ($second.Content | ConvertFrom-Json).cached | Should -BeTrue
        $second.Content.Replace('{"cached":true,', '{"cached":false,') | Should -BeExactly $first.Content.Replace('{"cached":true,', '{"cached":false,')
        $query = $script:Period.Split('&')
        [array]::Reverse($query)
        ((Get-Answer $script:Listing "/api/decommission?$($query -join '&')").Content | ConvertFrom-Json).cached | Should -BeTrue
        ((Get-Answer $script:Listing "/api/decommission?$script:Period&server=EXCH02").Content | ConvertFrom-Json).cached | Should -BeFalse
    }
    It 'answers the same description, byte for byte, as an engine that knows nothing of the list' {
        $plain = Start-Host @() @()
        $a = (Get-Answer $script:Empty "/api/report-meta?$script:Period").Content -replace '"generated":"[^"]*"', '"generated":""' -replace '"cached":(true|false)', '"cached":false'
        $b = (Get-Answer $plain "/api/report-meta?$script:Period").Content -replace '"generated":"[^"]*"', '"generated":""' -replace '"cached":(true|false)', '"cached":false'
        $a | Should -BeExactly $b
    }
}

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

# The view in a real browser: the static report and the portal, with the servers of the list and with none. Synthetic logs of three servers, the last one
# idle and the one before it used by a few legacy clients (the Decommission profile of the generator).
Describe 'Servers to decommission in the page' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
        $script:Edge = $null; $script:Portals = @()
        $script:PageWork = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-decommission-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][IO.Directory]::CreateDirectory($script:PageWork)
        . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
        $end = Get-DemoEnd
        $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:PageWork 'demo') -End $end | ConvertFrom-Json
        $script:DemoDatabase = $demo.Database
        $settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
        $endMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds() + 3600000

        $script:Ext = @{}
        function New-PageReport([string]$Name, [string[]]$Listed, [bool]$Detailed = $true) {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.EndMs = $endMs; $q.StartMs = $q.EndMs - 5 * 86400000
            $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
            $q.ConfiguredServers = [string[]]@($settings.Servers.Name); $q.Zone = $settings.Zone; $q.TimeZoneName = $settings.Report.TimeZone
            $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
            $q.OutputFolder = Join-Path $script:PageWork $Name
            $q.DecommissionServers = [string[]]$Listed
            $store = Open-ExlStore -Settings $settings -ReadOnly
            try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q); $script:Ext[$Name] = @($result.Ext.Keys); [Uri]::new($result.HtmlPath).AbsoluteUri } finally { $store.Dispose() }
        }
        $script:ListedUrl = New-PageReport 'listed' @('DEMO02', 'DEMO03')
        $script:EmptyUrl = New-PageReport 'empty' @()
        $script:UsageUrl = New-PageReport 'usage' @('DEMO03') $false

        function Start-PagePortal([string[]]$Listed) {
            $o = [ExchangeLogReport.ServeOptions]::new()
            $o.DatabasePath = $script:DemoDatabase; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
            $o.ReadyFile = Join-Path $script:PageWork ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
            $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60; $o.Zone = $settings.Zone
            $o.DecommissionServers = [string[]]$Listed; $o.CollectedServers = [string[]]@($settings.Servers.Name)
            $o.Notices = [ExchangeLogReport.ServeNotices]::new()
            $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
            if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
            $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
            $p = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
            $script:Portals += $p
            $p
        }
        $last = [DateTimeOffset]::FromUnixTimeMilliseconds($endMs - 3600000).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $script:Days = "day=$last&days=3"
        $script:ListedPortal = Start-PagePortal @('DEMO02', 'DEMO03')
        $script:EmptyPortal = Start-PagePortal @()

        $script:Edge = Start-ExlEdge -WorkFolder $script:PageWork
        [void](Invoke-ExlCdp $script:Edge 'Log.enable')
        [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')
        function Open-Fresh([string]$Url) {
            Open-ExlPage $script:Edge 'about:blank'
            Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
            $script:Edge.Events.Clear()
            Open-ExlPage $script:Edge $Url
            Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#views .vbtn").length > 0' 120 | Should -BeTrue
        }
        function Get-PageFaults {
            [void](Invoke-ExlCdp $script:Edge 'Runtime.evaluate' @{ expression = '0'; returnByValue = $true })
            @($script:Edge.Events | Where-Object { ($_.method -eq 'Log.entryAdded' -and $_.params.entry.text -match 'Content Security Policy') -or $_.method -eq 'Runtime.exceptionThrown' })
        }
        $script:Read = @'
(() => ({
  views: [...document.querySelectorAll("#views .vbtn")].map(b => b.textContent + (b.getAttribute("aria-current") === "true" ? "*" : "")).join("|"),
  doors: [...document.querySelectorAll("#doors .door")].map(b => b.querySelector(".tile-label").textContent + ":" + b.querySelector("strong").textContent + ":" + b.querySelector("small").textContent).join("|"),
  blocks: [...document.querySelectorAll(".dc-server")].map(b => ({
    server: b.dataset.decommission, state: b.querySelector(".dc-head .pill").textContent,
    rows: [...b.querySelectorAll("table.mini")][0] ? [...[...b.querySelectorAll("table.mini")][0].querySelectorAll("tr")].slice(1).map(r => [...r.children].map(c => c.textContent)) : [],
    links: [...b.querySelectorAll(".dc-open .dc-link")].map(l => l.textContent), who: b.querySelectorAll(".dc-who tr.dc-row").length })),
  hash: location.hash, text: document.body.innerText
}))()
'@
        function Get-State { Invoke-ExlJs $script:Edge $script:Read }
    }
    AfterAll {
        Stop-ExlEdge $script:Edge
        foreach ($p in $script:Portals) {
            if (-not $p.Task.IsCompleted) {
                try { Invoke-WebRequest -Uri "$($p.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $p.Token } -SkipHttpErrorCheck | Out-Null } catch { }
                [void]$p.Task.Wait(15000)
            }
        }
        if ($script:PageWork -and (Test-Path -LiteralPath $script:PageWork)) { Remove-Item -LiteralPath $script:PageWork -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'holds nothing about decommission in a report whose list is empty: no sub-view, no door, no word, no key in its description' {
        Open-Fresh $script:EmptyUrl
        $s = Get-State
        $s.views | Should -Not -Match '(?i)decommission'
        $s.doors | Should -Not -Match '(?i)decommission'
        $s.text | Should -Not -Match '(?i)decommission'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("[data-decommission], .dc-server, .pill.decom").length') | Should -Be 0
        $script:Ext['empty'] | Should -Not -Contain 'decommission'
        $script:Ext['listed'] | Should -Contain 'decommission'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the view of a report with a list: a fifth view and door, one block per server in the order of the list, three lines each' {
        Open-Fresh $script:ListedUrl
        $s = Get-State
        $s.views | Should -Match 'Servers to decommission$'
        $s.doors | Should -Match 'Servers to decommission:\d+ / 2:ready to remove'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Servers to decommission").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".dc-server").length === 2' 30 | Should -BeTrue
        $s = Get-State
        @($s.blocks.server) | Should -Be @('DEMO02', 'DEMO03')
        foreach ($b in $s.blocks) {
            @($b.rows).Count | Should -Be 3
            @($b.rows | ForEach-Object { $_[0] }) | Should -Be @('Client access', 'SMTP', 'Logs')
            $b.state | Should -BeIn @('Ready', 'Not ready', 'Not proven')
        }
        $s.hash | Should -Match '^#view=decommission&tab=overview'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'states the verdict of the report: the residual server is not ready for client access, with the rows that prove it one click away' {
        $s = Get-State
        $residual = $s.blocks | Where-Object server -EQ 'DEMO02'
        $residual.state | Should -Be 'Not ready'
        $residual.rows[0][1] | Should -Be 'Still used'
        $residual.links | Should -Contain 'Users and devices'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".dc-server")][0].querySelector(".dc-open .dc-link").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'location.hash.includes("tab=users")' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.body.innerText') | Should -Match 'Server DEMO02'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .back")].length') | Should -BeGreaterThan 0
    }
    It 'brings Back to the view, then marks the listed servers where the page names them' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'location.hash.includes("view=decommission")' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Usage").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#cards [data-server] .pill.decom").length === 2' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#cards [data-server]")].filter(c => !c.querySelector(".pill.decom")).map(c => c.dataset.server).join(",")') | Should -Be 'DEMO01'
    }
    It 'marks the listed servers on their lines of the Mail flow overview and on their cards of Queues over time' {
        Open-Fresh $script:ListedUrl
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Mail flow").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel td[data-server] .pill.decom").length > 0' 60 | Should -BeTrue
        $lines = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-panel td[data-server]")].map(c => c.dataset.server + ":" + c.querySelectorAll(".pill.decom").length).join(",")'
        $lines | Should -Match 'DEMO02:1'
        $lines | Should -Match 'DEMO03:1'
        $lines | Should -Not -Match 'DEMO01:1'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Queues over time").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues summary[data-server] .pill.decom").length > 0' 60 | Should -BeTrue
        $cards = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-queues summary[data-server]")].map(c => c.dataset.server + ":" + c.querySelectorAll(".pill.decom").length).join(",")'
        $cards | Should -Match 'DEMO0[23]:1'
        $cards | Should -Not -Match 'DEMO01:1'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the view in a usage report too, from the same description' {
        Open-Fresh $script:UsageUrl
        (Get-State).views | Should -Match 'Servers to decommission$'
    }
    It 'gives the portal the door at once and its figure when the answer is read, and draws the same blocks' {
        Open-Fresh "$($script:ListedPortal.Url)/#token=$($script:ListedPortal.Token)&$($script:Days)"
        Wait-ExlJs $script:Edge '/Servers to decommission:\d+ \/ 2:ready to remove/.test([...document.querySelectorAll("#doors .door")].map(b => b.querySelector(".tile-label").textContent + ":" + b.querySelector("strong").textContent + ":" + b.querySelector("small").textContent).join("|"))' 60 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Servers to decommission").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".dc-server").length === 2' 60 | Should -BeTrue
        @((Get-State).blocks.server) | Should -Be @('DEMO02', 'DEMO03')
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'shows nothing of the view in a portal whose list is empty' {
        Open-Fresh "$($script:EmptyPortal.Url)/#token=$($script:EmptyPortal.Token)&$($script:Days)"
        $s = Get-State
        $s.views | Should -Not -Match '(?i)decommission'
        $s.doors | Should -Not -Match '(?i)decommission'
        $s.text | Should -Not -Match '(?i)decommission'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

# The three verdicts side by side: the DecommissionReady profile of the generator adds, before the residual server and the idle one, a server with no real usage whose four logs
# cover the whole period. The idle server keeps no SMTP send log and is not proven; the residual server is used; the new one is ready.
Describe 'The three verdicts of Servers to decommission in the page' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
        $script:Edge = $null; $script:VerdictPortal = $null
        $script:VerdictWork = Join-Path ([IO.Path]::GetTempPath()) ('exl-verdicts-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][IO.Directory]::CreateDirectory($script:VerdictWork)
        . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
        $end = Get-DemoEnd
        $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:VerdictWork 'demo') -End $end -Days 2 -ServerName 'DEMO01', 'DEMO02', 'DEMO03', 'DEMO04', 'DEMO05' -Profile DecommissionReady | ConvertFrom-Json
        $settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
        $endMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds() + 3600000
        $listed = [string[]]@('DEMO03', 'DEMO04', 'DEMO05')
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $endMs; $q.StartMs = $endMs - 86400000
        $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@($settings.Servers.Name); $q.Zone = $settings.Zone; $q.TimeZoneName = $settings.Report.TimeZone
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:VerdictWork 'report'
        $q.DecommissionServers = $listed
        $store = Open-ExlStore -Settings $settings -ReadOnly
        try { $script:VerdictUrl = [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $demo.Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:VerdictWork 'ready.json'; $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 60; $o.AggregateTimeoutSeconds = 120; $o.Zone = $settings.Zone
        $o.DecommissionServers = $listed; $o.CollectedServers = [string[]]@($settings.Servers.Name)
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $script:VerdictPortal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:VerdictFrom = [DateTimeOffset]::FromUnixTimeMilliseconds($endMs - 86400000).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
        $script:VerdictTo = [DateTimeOffset]::FromUnixTimeMilliseconds($endMs).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
        $script:Edge = Start-ExlEdge -WorkFolder $script:VerdictWork
        [void](Invoke-ExlCdp $script:Edge 'Log.enable')
        [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')
    }
    AfterAll {
        Stop-ExlEdge $script:Edge
        if ($script:VerdictPortal -and -not $script:VerdictPortal.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($script:VerdictPortal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:VerdictPortal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$script:VerdictPortal.Task.Wait(15000)
        }
        if ($script:VerdictWork -and (Test-Path -LiteralPath $script:VerdictWork)) { Remove-Item -LiteralPath $script:VerdictWork -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'answers ready for the server with all four logs and no use, not ready for the residual one and not proven for the idle one that has no SMTP send log' {
        $a = (Invoke-WebRequest -Uri "$($script:VerdictPortal.Url)/api/decommission?from=$($script:VerdictFrom.Replace(':', '%3A'))&to=$($script:VerdictTo.Replace(':', '%3A'))" -Headers @{ 'X-Portal-Token' = $script:VerdictPortal.Token } -TimeoutSec 120).Content | ConvertFrom-Json -AsHashtable -Depth 20
        @($a['servers'] | ForEach-Object { $_['server'] }) | Should -Be @('DEMO03', 'DEMO04', 'DEMO05')
        @($a['servers'] | ForEach-Object { $_['state'] }) | Should -Be @('ready', 'notReady', 'notProven')
    }
    It 'draws the three verdicts in the static report, in the order of the list' {
        Open-ExlPage $script:Edge $script:VerdictUrl
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#views .vbtn").length > 0' 120 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Servers to decommission").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".dc-server").length === 3' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".dc-server")].map(b => b.dataset.decommission + ":" + b.querySelector(".dc-head .pill").textContent).join("|")') | Should -Be 'DEMO03:Ready|DEMO04:Not ready|DEMO05:Not proven'
    }
    It 'draws the same three verdicts in the portal' {
        Open-ExlPage $script:Edge 'about:blank'
        Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
        Open-ExlPage $script:Edge "$($script:VerdictPortal.Url)/#token=$($script:VerdictPortal.Token)&day=$($script:VerdictTo.Substring(0, 10))&days=1"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#views .vbtn").length > 0' 120 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#views .vbtn")].find(b => b.textContent === "Servers to decommission").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".dc-server").length === 3' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".dc-server")].map(b => b.dataset.decommission + ":" + b.querySelector(".dc-head .pill").textContent).join("|")') | Should -Be 'DEMO03:Ready|DEMO04:Not ready|DEMO05:Not proven'
    }
}
