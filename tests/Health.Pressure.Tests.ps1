#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The back pressure that the performance counters measured replaces the estimate from the answers 452 4.3.1, for the servers and the hours that have a counter, in Queues over
# time (the periods, the card, the pressure indicators) and in the Mail flow overview (the tile and the line of each server): one source for a server and an hour, never both.
# The rows of the counters and of the answers are written by hand (tests\support\HealthFixtures.ps1); the references are worked out here.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-health-pressure-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Origin = $script:HealthOrigin
    $script:Hour = $script:HealthHour
    $script:End = $script:Origin + 12 * $script:Hour
    $script:Count = 0
    $script:Minute = 60000L

    function Open-Db([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    function ConvertTo-Canonical($Value) {
        if ($null -eq $Value) { return 'null' }
        if ($Value -is [Collections.IDictionary]) { return '{' + ((@($Value.Keys) | Sort-Object | ForEach-Object { "$_=" + (ConvertTo-Canonical $Value[$_]) }) -join ',') + '}' }
        if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-Canonical $_ }) -join ',') + ']' }
        if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
        if ($Value -is [double] -or $Value -is [single]) { return ([double]$Value).ToString('R', [Globalization.CultureInfo]::InvariantCulture) }
        [string]$Value
    }
    function ConvertTo-Iso([long]$Ms) { [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) }
    # A database of the servers given: Counters (hour numbers to the longest sustained time of the hour, 0 for a sample that says none), Answers (times in minutes from the origin).
    function New-PressureDb([hashtable]$Servers) {
        $script:Count++
        $path = New-HealthStore (Join-Path $script:Work "db$script:Count.sqlite")
        $store = Open-Db $path
        try {
            $sessions = 0
            foreach ($name in $Servers.Keys) {
                $store.Exec("INSERT INTO source_file(server,kind,path) VALUES('$name','MessageTracking','t');")
                $spec = $Servers[$name]
                if ($spec.ContainsKey('Counters')) { foreach ($h in $spec['Counters'].Keys) { Add-HealthHour $store ($script:Origin + [long]$h * $script:Hour) $name 13 -Max $spec['Counters'][$h] } }
                if ($spec.ContainsKey('Other')) { Add-HealthHour $store ($script:Origin + [long]$spec['Other'] * $script:Hour) $name 39 -Max 5 }
                if ($spec.ContainsKey('Answers') -and @($spec['Answers']).Count) {
                    $rows = foreach ($minute in $spec['Answers']) { $sessions++; "($($script:Origin + [long]$minute * $script:Minute),'$name','Receive','s$sessions','Deferred','452 4.3.1 Insufficient system resources')" }
                    $store.Exec('INSERT INTO smtp_transaction(time_ms,server,direction,session_id,status,response) VALUES' + ($rows -join ',') + ';')
                }
            }
            # The rows were written by a client that does not maintain the structures of the reports: nothing waits to be counted.
            foreach ($table in 'message_rollup_dirty', 'smtp_client_pending', 'smtp_client_dirty', 'mail_flow_dirty', 'smtp_tls_dirty', 'mail_stat_dirty') { $store.Exec("DELETE FROM $table;") }
        } finally { $store.Dispose() }
        $path
    }
    function Get-Ext([string]$Path, [string[]]$Configured, [bool]$Anonymise = $false, [bool]$Edge = $false) { (Get-HealthReportExt -Path $Path -Start $script:Origin -End $script:End -Configured $Configured -Anonymise $Anonymise -Edge $Edge -EdgeServers $(if ($Edge) { $Configured } else { @() }) -Work $script:Work).Ext }
    function Find-Server($Answer, [string]$Name) { $Answer['servers'] | Where-Object { $_['server'] -eq $Name } | Select-Object -First 1 }
    function Get-Indicators($Queues, [string]$Name) { @($Queues['indicators'] | Where-Object { $_[1] -eq $Name }) }
    function Get-Pressure($Server) { @($Server['episodes'] | Where-Object { $_['kind'] -eq 'BackPressure' }) }
    function Start-Portal([string]$Path) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60; $o.Zone = [TimeZoneInfo]::Utc
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        $h
    }
    function Get-Json($Portal, [string]$Path) {
        $r = Invoke-WebRequest -Uri ($Portal.Url + $Path) -Headers @{ 'X-Portal-Token' = $Portal.Token } -SkipHttpErrorCheck -TimeoutSec 60
        $r.StatusCode | Should -Be 200 -Because $Path
        $r.Content | ConvertFrom-Json -AsHashtable
    }

    # EXCH01 has the counters: hour 2 had 5 minutes of back pressure, hour 3 more than an hour (the counter reads 5000 s), hour 4 had a sample and no back pressure, hours 6 and 9 have
    # none; answers 452 4.3.1 in hour 3 (the counters measured it: not counted), at 6:05 and 6:08 (one estimated period), and at 9:30 (another). EXCH02 has no counter and one answer at 3:10.
    # EXCH03 has counters, but not this one, and one answer at 1:20.
    $script:Mixed = @{
        EXCH01 = @{ Counters = @{ 2 = 300; 3 = 5000; 4 = 0 }; Answers = @(190, 200, 365, 368, 570) }
        EXCH02 = @{ Answers = @(190) }
        EXCH03 = @{ Other = 1; Answers = @(80) }
    }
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

Describe 'Queues over time' {
    BeforeAll {
        $script:MixedDb = New-PressureDb $script:Mixed
        $script:Queues = (Get-Ext $script:MixedDb @('EXCH01', 'EXCH02', 'EXCH03'))['queues']
    }

    It 'draws the periods the counters measured for a server and the hours that have them, and no estimate for those hours' {
        $periods = @(Get-Pressure (Find-Server $script:Queues 'EXCH01'))
        $periods.Count | Should -Be 3
        # Hours 2 and 3 are one measured period (hour 4 had a sample that says none: it ends the period); the answers of hour 3 do not make an estimated one.
        $periods[0]['source'] | Should -Be 5
        $periods[0]['start'] | Should -Be (($script:Origin + 2 * $script:Hour) / 1000)
        $periods[0]['end'] | Should -Be (($script:Origin + 4 * $script:Hour) / 1000)
        # The answers of hours without a counter are estimated, as before: one period of four minutes, one of a minute.
        $periods[1]['source'] | Should -Be 4
        $periods[1]['start'] | Should -Be (($script:Origin + 365 * $script:Minute) / 1000)
        $periods[1]['end'] | Should -Be (($script:Origin + 369 * $script:Minute) / 1000)
        $periods[2]['source'] | Should -Be 4
        $periods[2]['start'] | Should -Be (($script:Origin + 570 * $script:Minute) / 1000)
    }

    It 'says how many hours of the server the counter measured, and how many it has a sample for' {
        (Find-Server $script:Queues 'EXCH01')['pressure']['measuredHours'] | Should -Be 2
        (Find-Server $script:Queues 'EXCH01')['pressure']['sampledHours'] | Should -Be 3
    }

    It 'gives the sustained time in the pressure indicators for the hours that have a counter and the answers for the others, never both for one hour' {
        $rows = @(Get-Indicators $script:Queues 'EXCH01')
        @($rows | ForEach-Object { $_.Count } | Select-Object -Unique) | Should -Be @(6)
        $byHour = @{}
        foreach ($r in $rows) { $byHour[[long]$r[0]] = $r }
        $at = { param($h) ($script:Origin + $h * $script:Hour) / 1000 }
        $byHour[(& $at 2)][4] | Should -BeNullOrEmpty
        $byHour[(& $at 2)][5] | Should -Be 300
        $byHour[(& $at 3)][4] | Should -BeNullOrEmpty
        $byHour[(& $at 3)][5] | Should -Be 5000
        $byHour.ContainsKey((& $at 4)) | Should -BeFalse
        $byHour[(& $at 6)][4] | Should -Be 2
        $byHour[(& $at 6)][5] | Should -BeNullOrEmpty
        $byHour[(& $at 9)][4] | Should -Be 1
        foreach ($r in $rows) { ($null -ne $r[4]) -and ($null -ne $r[5]) | Should -BeFalse }
    }

    It 'leaves a server with no counter, and a server with counters but not this one, as they were: an estimate, five figures a row, no key about the counters' {
        foreach ($name in 'EXCH02', 'EXCH03') {
            $server = Find-Server $script:Queues $name
            $server.ContainsKey('pressure') | Should -BeFalse -Because $name
            $periods = @(Get-Pressure $server)
            $periods.Count | Should -Be 1
            $periods[0]['source'] | Should -Be 4
            foreach ($r in @(Get-Indicators $script:Queues $name)) { $r.Count | Should -Be 5 }
        }
    }
}

Describe 'The Mail flow overview' {
    BeforeAll {
        $mail = (Get-Ext (New-PressureDb $script:Mixed) @('EXCH01', 'EXCH02', 'EXCH03'))['views']['mail']
        $script:Tile = $mail['tiles']['backPressure']
        $script:Lines = $mail['servers']
    }

    It 'adds the measured periods to the estimated ones, with one source for the tile, and names the source of the worst server' {
        # EXCH01: 5000 s measured (one pressure that lasts through two hours counts once, by its longest value: 300 s in the first hour, 5000 s at the end of the second), 240 s and 60 s estimated; EXCH02 and EXCH03: 60 s each.
        $script:Tile['ms'] | Should -Be (5000000 + 240000 + 60000 + 60000 + 60000)
        $script:Tile['episodes'] | Should -Be 5
        $script:Tile['servers'] | Should -Be 3
        $script:Tile['server'] | Should -Be 'EXCH01'
        $script:Tile['source'] | Should -Be 'mixed'
        $script:Tile['serverSource'] | Should -Be 'mixed'
        $script:Tile['from'] | Should -Be (($script:Origin + 2 * $script:Hour) / 1000)
        $script:Tile['to'] | Should -Be (($script:Origin + 4 * $script:Hour) / 1000)
    }

    It 'names the source on the line of a server that has counters, and on no other' {
        ($script:Lines | Where-Object { $_['server'] -eq 'EXCH01' })['pressureSource'] | Should -Be 'mixed'
        foreach ($name in 'EXCH02', 'EXCH03') { ($script:Lines | Where-Object { $_['server'] -eq $name }).ContainsKey('pressureSource') | Should -BeFalse -Because $name }
    }

    It 'says measured when every period was, and counts the answers of the measured hours for nothing' {
        $path = New-PressureDb @{ EXCH01 = @{ Counters = @{ 2 = 300; 3 = 5000 }; Answers = @(190, 200) } }
        $mail = (Get-Ext $path @('EXCH01'))['views']['mail']
        $tile = $mail['tiles']['backPressure']
        $tile['source'] | Should -Be 'measured'
        $tile['serverSource'] | Should -Be 'measured'
        $tile['episodes'] | Should -Be 1
        $tile['ms'] | Should -Be 5000000
        $mail['servers'][0]['pressureSource'] | Should -Be 'measured'
        $mail['servers'][0]['backPressure'] | Should -BeTrue
    }

    It 'counts a pressure that lasts through several hours once, by its longest value, and a pressure that began again as another one' {
        # The counter is the time the transport has been under pressure: it grows while the pressure lasts and is back to a small value when another begins.
        $lasting = New-PressureDb @{ EXCH01 = @{ Counters = @{ 2 = 1800; 3 = 5400; 4 = 9000 } } }
        (Get-Ext $lasting @('EXCH01'))['views']['mail']['tiles']['backPressure']['ms'] | Should -Be 9000000
        $again = New-PressureDb @{ EXCH01 = @{ Counters = @{ 2 = 3000; 3 = 600 } } }
        $tile = (Get-Ext $again @('EXCH01'))['views']['mail']['tiles']['backPressure']
        $tile['ms'] | Should -Be 3600000
        $tile['episodes'] | Should -Be 1
    }

    It 'says nothing was measured, with no period, for servers whose counters read 0 and that have no answer: the counter shows only a pressure that lasts about five minutes' {
        $path = New-PressureDb @{ EXCH01 = @{ Counters = @{ 2 = 0; 3 = 0 } }; EXCH02 = @{ Counters = @{ 5 = 0 } } }
        $tile = (Get-Ext $path @('EXCH01', 'EXCH02'))['views']['mail']['tiles']['backPressure']
        $tile['episodes'] | Should -Be 0
        $tile['source'] | Should -Be 'estimate'
        $tile['server'] | Should -BeNullOrEmpty
    }

    It 'reads an hour in which the counter read 0 from the answers 452 4.3.1 when it has some, and an hour in which it was above 0 from the counter only, never from both' {
        # EXCH01: the counter read 0 in hours 1 and 2; the answers of hour 1 (minute 70) are the estimate of that hour, and there is none in hour 2 (nothing is said).
        # EXCH02: the counter read 400 s in hour 1, and the answer of hour 1 is not counted.
        $path = New-PressureDb @{ EXCH01 = @{ Counters = @{ 1 = 0; 2 = 0 }; Answers = @(70) }; EXCH02 = @{ Counters = @{ 1 = 400 }; Answers = @(70) } }
        $ext = Get-Ext $path @('EXCH01', 'EXCH02')
        $mail = $ext['views']['mail']
        $first = Find-Server $mail 'EXCH01'; $second = Find-Server $mail 'EXCH02'
        $first['backPressure'] | Should -BeTrue
        $first.ContainsKey('pressureSource') | Should -BeFalse
        $second['backPressure'] | Should -BeTrue
        $second['pressureSource'] | Should -Be 'measured'
        $mail['tiles']['backPressure']['source'] | Should -Be 'mixed'
        $queues = $ext['queues']
        @(Get-Pressure (Find-Server $queues 'EXCH01') | ForEach-Object { $_['source'] }) | Should -Be @(4)
        @(Get-Pressure (Find-Server $queues 'EXCH02') | ForEach-Object { $_['source'] }) | Should -Be @(5)
        (Find-Server $queues 'EXCH01')['pressure']['measuredHours'] | Should -Be 0
        (Find-Server $queues 'EXCH01')['pressure']['sampledHours'] | Should -Be 2
        @(Get-Indicators $queues 'EXCH01').Count | Should -Be 1
        (@(Get-Indicators $queues 'EXCH01')[0]).Count | Should -Be 5
        (@(Get-Indicators $queues 'EXCH01')[0])[4] | Should -Be 1
    }

    It 'is what it was without any counter: an estimate, the same keys, no key about the source of a server' {
        $path = New-PressureDb @{ EXCH01 = @{ Answers = @(190, 200, 365) } }
        $mail = (Get-Ext $path @('EXCH01'))['views']['mail']
        $tile = $mail['tiles']['backPressure']
        @($tile.Keys | Sort-Object) | Should -Be @('episodes', 'from', 'ms', 'server', 'servers', 'source', 'to')
        $tile['source'] | Should -Be 'estimate'
        $mail['servers'][0].ContainsKey('pressureSource') | Should -BeFalse
        $queues = (Get-Ext $path @('EXCH01'))['queues']
        $queues['servers'][0].ContainsKey('pressure') | Should -BeFalse
    }
}

Describe 'The portal gives the figures of the report' {
    BeforeAll {
        $script:PortalDb = New-PressureDb $script:Mixed
        $script:Portal = Start-Portal $script:PortalDb
        $script:Query = "from=$(ConvertTo-Iso $script:Origin)&to=$(ConvertTo-Iso $script:End)"
        $script:Report = Get-Ext $script:PortalDb @('EXCH01', 'EXCH02', 'EXCH03')
    }

    It 'answers the queues, with the periods and the indicators of the report' {
        $queues = Get-Json $script:Portal "/api/queues?$script:Query"
        foreach ($name in 'EXCH01', 'EXCH02', 'EXCH03') {
            $mine = Find-Server $queues $name
            $reference = Find-Server $script:Report['queues'] $name
            ConvertTo-Canonical $mine['episodes'] | Should -BeExactly (ConvertTo-Canonical $reference['episodes']) -Because $name
            ConvertTo-Canonical (Get-Indicators $queues $name) | Should -BeExactly (ConvertTo-Canonical (Get-Indicators $script:Report['queues'] $name)) -Because $name
        }
        (Find-Server $queues 'EXCH01')['pressure']['measuredHours'] | Should -Be 2
        (Find-Server $queues 'EXCH01')['pressure']['sampledHours'] | Should -Be 3
    }

    It 'answers the back pressure of the Mail flow overview, with the source, like the report' {
        $mail = Get-Json $script:Portal "/api/views/mail?$script:Query&part=pressure"
        ConvertTo-Canonical $mail['tiles']['backPressure'] | Should -BeExactly (ConvertTo-Canonical $script:Report['views']['mail']['tiles']['backPressure'])
        ($mail['servers'] | Where-Object { $_['server'] -eq 'EXCH01' })['pressureSource'] | Should -Be 'mixed'
    }
}

Describe 'An Edge Transport server' {
    BeforeAll {
        # EDGE01 has the sustained time of its transport processes for hours 0 to 4: none, 120 s, 300 s, none, 60 s. The answers 452 4.3.1 are at minute 90 (an hour that has a sample) and
        # minute 200 (an hour whose sample reads 0: the estimate) and minute 400 (an hour that has none).
        $script:EdgeExt = Get-Ext (New-PressureDb @{ EDGE01 = @{ Counters = @{ 0 = 0; 1 = 120; 2 = 300; 3 = 0; 4 = 60 }; Answers = @(90, 200, 400) } }) @('EDGE01') $false $true
    }

    It 'has its back pressure measured for the hours that have a sample, like a Mailbox server: the runs of hours above zero are the periods' {
        $entry = Find-Server $script:EdgeExt['queues'] 'EDGE01'
        $entry['pressure']['measuredHours'] | Should -Be 3
        $entry['pressure']['sampledHours'] | Should -Be 5
        $measured = @(Get-Pressure $entry | Where-Object { $_['source'] -eq 5 })
        $measured.Count | Should -Be 2
        $measured[0]['start'] | Should -Be (($script:Origin + 1 * $script:Hour) / 1000)
        $measured[0]['end'] | Should -Be (($script:Origin + 3 * $script:Hour) / 1000)
        $measured[1]['start'] | Should -Be (($script:Origin + 4 * $script:Hour) / 1000)
    }

    It 'keeps the estimate from the answers 452 4.3.1 for the hours without a sample and for the hours whose sample reads 0, and counts none for the hours above 0' {
        $entry = Find-Server $script:EdgeExt['queues'] 'EDGE01'
        $estimated = @(Get-Pressure $entry | Where-Object { $_['source'] -eq 4 })
        $estimated.Count | Should -Be 2
        $estimated[0]['start'] | Should -Be (($script:Origin + 200 * $script:Minute) / 1000)
        $estimated[1]['start'] | Should -Be (($script:Origin + 400 * $script:Minute) / 1000)
        (Get-Indicators $script:EdgeExt['queues'] 'EDGE01').Count | Should -BeGreaterThan 0
    }
}

Describe 'A process that gave the counter no value' {
    BeforeAll {
        # MBX01 is a Mailbox server: in hour 1 its four processes were stored one by one except msexchangedelivery; in hour 0 they were not stored one by one (nothing is said of it).
        # EDGE01 is an Edge Transport server, which runs the transport process only: it has nothing missing.
        $path = New-PressureDb @{ MBX01 = @{ Counters = @{ 0 = 0; 1 = 400 } }; EDGE01 = @{ Counters = @{ 1 = 400 } } }
        $store = Open-Db $path
        try {
            $store.Exec("INSERT INTO server_profile(server,since_ms,role,functions) VALUES('EDGE01',0,'Edge','');")
            $ids = @{}
            foreach ($name in 'edgetransport', 'msexchangefrontendtransport', 'msexchangedelivery', 'msexchangesubmission') { $ids[$name] = Add-HealthInstance $store $name }
            foreach ($name in 'edgetransport', 'msexchangefrontendtransport', 'msexchangesubmission') { Add-HealthHour $store ($script:Origin + $script:Hour) 'MBX01' 13 -Table perf_detail_hour -Instance $ids[$name] -Max 0 }
            Add-HealthHour $store ($script:Origin + $script:Hour) 'EDGE01' 13 -Table perf_detail_hour -Instance $ids['edgetransport'] -Max 400
        } finally { $store.Dispose() }
        $script:Ext = Get-Ext $path @('MBX01', 'EDGE01')
        $script:NoValueDb = $path
    }

    It 'is named, with the number of hours, in Queues over time, for a Mailbox server only' {
        $mailbox = Find-Server $script:Ext['queues'] 'MBX01'
        $missing = @($mailbox['pressure']['noValue'])
        $missing.Count | Should -Be 1
        $missing[0]['process'] | Should -Be 'msexchangedelivery'
        $missing[0]['hours'] | Should -Be 1
        (Find-Server $script:Ext['queues'] 'EDGE01')['pressure'].ContainsKey('noValue') | Should -BeFalse
    }

    It 'is named in the Mail flow overview' {
        (Find-Server $script:Ext['views']['mail'] 'MBX01')['pressureNoValue'] | Should -Be @('msexchangedelivery')
        (Find-Server $script:Ext['views']['mail'] 'EDGE01').ContainsKey('pressureNoValue') | Should -BeFalse
    }

    It 'is named in the hour detail of the portal, for the hour that has it only' {
        $portal = Start-Portal $script:NoValueDb
        $query = "from=$(ConvertTo-Iso $script:Origin)&to=$(ConvertTo-Iso $script:End)&server=MBX01"
        $with = Get-Json $portal "/api/health/hours?$query&hour=$(ConvertTo-Iso ($script:Origin + $script:Hour))"
        @($with['detail']['noValue']) | Should -Be @('msexchangedelivery')
        $without = Get-Json $portal "/api/health/hours?$query&hour=$(ConvertTo-Iso $script:Origin)"
        $without['detail'].ContainsKey('noValue') | Should -BeFalse
    }

    It 'is accepted in an anonymised export' {
        $anon = Get-Ext $script:NoValueDb @('MBX01', 'EDGE01') $true
        $anon['views']['mail']['servers'] | Should -Not -BeNullOrEmpty
    }
}

Describe 'An anonymised export' {
    It 'is accepted with the source of the back pressure in the Mail flow overview and the periods in the queues' {
        $ext = Get-Ext (New-PressureDb $script:Mixed) @('EXCH01') $true
        $ext['views']['mail']['tiles']['backPressure']['serverSource'] | Should -Be 'mixed'
        $ext['views']['mail']['tiles']['backPressure']['source'] | Should -Be 'mixed'
        $queues = $ext['queues'].ToJsonString() | ConvertFrom-Json -AsHashtable
        @(Get-Pressure $queues['servers'][0]).Count | Should -Be 3
    }
}
