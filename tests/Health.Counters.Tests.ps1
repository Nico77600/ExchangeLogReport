#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The counters of the Health view (Engine.ViewHealth.cs): the state of each hour against the published thresholds, the hours over a threshold, the counters, the minutes
# of an hour over a threshold, the days that were rolled up, the latency of the databases, and what a server without counters says. The rows of the counters are written
# by hand (tests\support\HealthFixtures.ps1); the references are worked out here, not by the code under test. The report (ext.views) and the portal give the same answers.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-health-counters-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Origin = $script:HealthOrigin
    $script:Hour = $script:HealthHour
    $script:Day = $script:HealthDay
    $script:Count = 0

    function New-Db { $script:Count++; New-HealthStore (Join-Path $script:Work "db$script:Count.sqlite") }
    function Open-Db([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    function Get-Views($Path, [long]$Start, [long]$End, [string[]]$Configured = @(), [bool]$Anonymise = $false, [bool]$Edge = $false) {
        (Get-HealthReportExt -Path $Path -Start $Start -End $End -Configured $Configured -Anonymise $Anonymise -Edge $Edge -Work $script:Work).Ext
    }
    function Find-Server($Answer, [string]$Name) { $Answer['servers'] | Where-Object { $_['server'] -eq $Name } | Select-Object -First 1 }
    function Find-Row($Counters, [string]$Server, [int]$Counter) { (Find-Server $Counters $Server)['rows'] | Where-Object { $_['counter'] -eq $Counter } | Select-Object -First 1 }
    # A tree of dictionaries and arrays as one line: the keys in order.
    function ConvertTo-Canonical($Value) {
        if ($null -eq $Value) { return 'null' }
        if ($Value -is [Collections.IDictionary]) { return '{' + ((@($Value.Keys) | Sort-Object | ForEach-Object { "$_=" + (ConvertTo-Canonical $Value[$_]) }) -join ',') + '}' }
        if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) { return '[' + ((@($Value) | ForEach-Object { ConvertTo-Canonical $_ }) -join ',') + ']' }
        if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
        if ($Value -is [double] -or $Value -is [single]) { return ([double]$Value).ToString('R', [Globalization.CultureInfo]::InvariantCulture) }
        [string]$Value
    }
    function Remove-Daily($Counters) { foreach ($s in $Counters['servers']) { foreach ($r in $s['rows']) { [void]$r.Remove('daily') } } }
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
    function Get-Answer($Portal, [string]$Path) { Invoke-WebRequest -Uri ($Portal.Url + $Path) -Headers @{ 'X-Portal-Token' = $Portal.Token } -SkipHttpErrorCheck -TimeoutSec 60 }
    function Get-Json($Portal, [string]$Path) { $r = Get-Answer $Portal $Path; $r.StatusCode | Should -Be 200 -Because $Path; $r.Content | ConvertFrom-Json -AsHashtable }
    function ConvertTo-Iso([long]$Ms) { [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) }

    # Eight hours of one server and two others. Counter 39 (database reads, threshold 20 ms) has these highest values in hours 0 to 5: under 80 %, 80 %, the threshold, a little
    # over it, twice it, a little over twice it; hour 6 has no sample at all; hour 7 has only a counter without a published threshold. EXCH02 has one hour; EXCH03 none.
    function New-ThresholdDb {
        $path = New-Db
        $store = Open-Db $path
        try {
            $o = $script:Origin; $h = $script:Hour
            $ids = 1..5 | ForEach-Object { Add-HealthInstance $store "DB0$_" }
            $db1 = $ids[0]
            $values = 15, 16, 20, 20.5, 40, 40.5
            for ($i = 0; $i -lt $values.Count; $i++) { Add-HealthHour $store ($o + $i * $h) 'EXCH01' 39 -Average ($values[$i] / 2) -Max $values[$i] }
            Add-HealthHour $store ($o + 7 * $h) 'EXCH01' 16 -Average 20 -Max 30
            Add-HealthHour $store ($o + 2 * $h) 'EXCH02' 39 -Average 5 -Max 10
            Add-HealthHour $store ($o + 3 * $h) 'EXCH01' 39 -Max 20.5 -Table perf_detail_hour -Instance $db1
            Add-HealthMinutes $store ($o + 3 * $h) 'EXCH01' 39 $db1 @(1, 2, $null, 4, 21.5, 20.25, $null, 3)
            Add-HealthMinutes $store ($o + 4 * $h) 'EXCH01' 39 $db1 @(40, 12)
            # Five series in the worst hour: only three are given with it, the nearest to their threshold first.
            foreach ($k in 1..5) { Add-HealthMinutes $store ($o + 5 * $h) 'EXCH01' 39 $ids[$k - 1] @($k * 8) }
            Set-HealthMetadata $store 'EXCH01' ($o + 7 * $h) '3 of 46 planned counters have no column (Netlogon)' 'header read with name tables perfc009.dat and perfc00C.dat; 40 of 119 columns matched planned counters; permissions of the counter folder and of its run folders accepted'
        } finally { $store.Dispose() }
        $path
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

Describe 'The wiring of the Health view' {
    It 'is compiled for the report and the portal and not for a collection, with the routes of the portal built' {
        $health = Get-EngineSourceFlavours 'Engine.ViewHealth.cs'
        $health.Collection | Should -BeFalse
        $health.Report | Should -BeTrue
        $health.Portal | Should -BeTrue
        $serve = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ServeRead', $true)
        $flags = [Reflection.BindingFlags]'NonPublic,Static'
        $serve.GetField('HealthHoursParameters', $flags).GetValue($null) | Should -Be @('from', 'to', 'server', 'user', 'hour')
        $serve.GetField('HealthCountersParameters', $flags).GetValue($null) | Should -Be @('from', 'to', 'server', 'user', 'counter')
        foreach ($name in 'ViewHealth', 'HealthHours', 'HealthCounters', 'HealthDatabases') { $serve.GetField($name + 'Aggregate', $flags).GetRawConstantValue() | Should -BeTrue -Because $name }
    }

    It 'groups every counter of the catalogue in a family, in the order of the catalogue, and names no counter of its own' {
        $catalogue = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.CounterCatalogue', $true)
        $all = $catalogue.GetField('All', [Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
        $families = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.HealthFamilies', $true)
        $of = $families.GetMethod('Of', [Reflection.BindingFlags]'NonPublic,Static')
        $names = $families.GetField('Names', [Reflection.BindingFlags]'NonPublic,Static').GetValue($null)
        $seen = @()
        foreach ($def in $all) { $family = [int]$of.Invoke($null, @([int]$def.Id)); $family | Should -BeIn (0..5); $seen += $names[$family] }
        @($seen | Select-Object -Unique).Count | Should -Be 6
        $ext = Get-Views (New-Db) $script:Origin ($script:Origin + $script:Day)
        @($ext['views']['health']['catalogue']).Count | Should -Be @($all).Count
    }
}

Describe 'The state of an hour' {
    BeforeAll {
        $script:A = New-ThresholdDb
        $script:End = $script:Origin + 8 * $script:Hour
        $script:Ext = Get-Views $script:A $script:Origin $script:End @('EXCH03')
        $script:Views = $script:Ext['views']
    }

    It 'is within, near, at, over, at twice and over twice the threshold, with no state for an hour without a sample and for an hour without a counter that has a threshold' {
        $hours = $script:Views['healthHours']
        (Find-Server $hours 'EXCH01')['levels'] | Should -BeExactly 'abbccd.u'
        (Find-Server $hours 'EXCH02')['levels'] | Should -BeExactly '..a.....'
        @($hours['at']).Count | Should -Be 8
        $hours['at'][0] | Should -Be ($script:Origin / 1000)
        $hours['at'][7] | Should -Be (($script:Origin + 7 * $script:Hour) / 1000)
        $hours['startUtc'] | Should -Be $script:Origin
    }

    It 'counts the hours over a threshold (not the hour at it), and the hours over twice it, for each server' {
        $overview = $script:Views['health']
        $one = Find-Server $overview 'EXCH01'
        $one['hoursOver'] | Should -Be 3
        $one['hoursBad'] | Should -Be 1
        $one['hours'] | Should -Be 7
        $one['worst']['counter'] | Should -Be 39
        $one['worst']['value'] | Should -Be 40.5
        $one['worst']['hour'] | Should -Be (($script:Origin + 5 * $script:Hour) / 1000)
        $one['daysOver'] | Should -Be @(3)
        (Find-Server $overview 'EXCH02')['hoursOver'] | Should -Be 0
        $overview['hoursOver'] | Should -Be 3
        $overview['collected'] | Should -BeTrue
    }

    It 'says no counter was collected for a configured server with no row, and never draws it as a state' {
        $none = Find-Server $script:Views['health'] 'EXCH03'
        $none['collected'] | Should -BeFalse
        $none['hours'] | Should -Be 0
        $none['worst'] | Should -BeNullOrEmpty
        $none['newest'] | Should -BeNullOrEmpty
        (Find-Server $script:Views['healthHours'] 'EXCH03')['levels'] | Should -BeNullOrEmpty
        @((Find-Server $script:Views['healthCounters'] 'EXCH03')['rows']).Count | Should -Be 0
    }

    It 'gives the newest sample, the first one and the text about the planned counters that have no column' {
        $one = Find-Server $script:Views['health'] 'EXCH01'
        $one['newest'] | Should -Be (($script:Origin + 7 * $script:Hour) / 1000)
        $one['since'] | Should -Be ($script:Origin / 1000)
        $one['gap'] | Should -Be '3 of 46 planned counters have no column (Netlogon)'
        (Find-Server $script:Views['health'] 'EXCH02')['gap'] | Should -BeNullOrEmpty
    }

    It 'says what the collection recognised of the planned counters of a server, from the gap and from how the header was read' {
        $one = Find-Server $script:Views['health'] 'EXCH01'
        $one['recognised'] | Should -Be '43 of 46 planned counters recognised; Netlogon absent. Header read with name tables perfc009.dat and perfc00C.dat'
        (Find-Server $script:Views['health'] 'EXCH02')['recognised'] | Should -BeNullOrEmpty
        $type = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.CounterRecognition', $true)
        $text = $type.GetMethod('Text', [Reflection.BindingFlags]'NonPublic,Static')
        $text.Invoke($null, @("2 of 46 planned counters have no column (ASP.NET); 2 of 46 planned counters are not recognised in this server's language (Netlogon)", $null)) |
            Should -Be "42 of 46 planned counters recognised; ASP.NET absent; Netlogon not recognised in this server's language"
        $text.Invoke($null, @('4 of 46 planned counters are not recognised in this server''s language (Netlogon, ASP.NET)', 'header read with no name table read (English header); 1 of 2 columns matched planned counters')) |
            Should -Be "42 of 46 planned counters recognised; Netlogon, ASP.NET not recognised in this server's language. Header read with no name table read (English header)"
        $text.Invoke($null, @('', 'header read with no name table read (English header); 119 of 119 columns matched planned counters')) | Should -Be 'every planned counter recognised. Header read with no name table read (English header)'
        $text.Invoke($null, @($null, $null)) | Should -BeNullOrEmpty
    }

    It 'fills the tiles from the counters: servers within thresholds, counters over a threshold, the slowest database' {
        $tiles = $script:Views['health']['tiles']
        $tiles['within']['total'] | Should -Be 2
        $tiles['within']['ok'] | Should -Be 1
        @($tiles['within']['over']) | Should -Be @('EXCH01')
        $tiles['countersOver'] | Should -Be 1
        $tiles['mapi'] | Should -BeNullOrEmpty
        $tiles['ldap'] | Should -BeNullOrEmpty
        $tiles['slowestDatabase']['database'] | Should -Be 'DB01'
        $tiles['slowestDatabase']['value'] | Should -Be 20.5
        $tiles['slowestDatabase']['threshold'] | Should -Be 20
        $tiles['leastFree'] | Should -BeNullOrEmpty
    }

    It 'gives for each counter of each server the average, the worst hour, the hours over its threshold and its state' {
        $counters = $script:Views['healthCounters']
        $row = Find-Row $counters 'EXCH01' 39
        $row['n'] | Should -Be 360
        $row['avg'] | Should -Be 12.67
        $row['min'] | Should -Be 7.5
        $row['max'] | Should -Be 40.5
        $row['maxHour'] | Should -Be (($script:Origin + 5 * $script:Hour) / 1000)
        $row['hoursOver'] | Should -Be 3
        $row['state'] | Should -Be 'over'
        (Find-Row $counters 'EXCH01' 16)['state'] | Should -Be 'none'
        (Find-Row $counters 'EXCH02' 39)['state'] | Should -Be 'ok'
        # A counter that was never sampled has no row: no measurement is not a zero.
        Find-Row $counters 'EXCH01' 22 | Should -BeNullOrEmpty
        @($counters['servers'] | Where-Object { $_['server'] -eq 'EXCH01' })[0]['rows'].Count | Should -Be 2
    }

    It 'calls a counter near its threshold when its highest value is at least 80 % of it and it was never over' {
        $path = New-Db
        $store = Open-Db $path
        try { Add-HealthHour $store $script:Origin 'EXCH01' 39 -Max 16; Add-HealthHour $store $script:Origin 'EXCH01' 40 -Max 5; Add-HealthHour $store $script:Origin 'EXCH01' 41 -Max 100 } finally { $store.Dispose() }
        $counters = (Get-Views $path $script:Origin ($script:Origin + $script:Hour))['views']['healthCounters']
        (Find-Row $counters 'EXCH01' 39)['state'] | Should -Be 'near'
        (Find-Row $counters 'EXCH01' 40)['state'] | Should -Be 'ok'
        (Find-Row $counters 'EXCH01' 41)['state'] | Should -Be 'over'
    }

    It 'keeps one figure a day for each counter in a report (average and highest), never an hourly figure of every counter' {
        $row = Find-Row $script:Views['healthCounters'] 'EXCH01' 39
        @($row['daily']).Count | Should -Be 1
        $row['daily'][0][0] | Should -Be ($script:Origin / 1000)
        $row['daily'][0][2] | Should -Be 40.5
    }
}

Describe 'The hours over a threshold and their minutes' {
    BeforeAll {
        $script:B = New-ThresholdDb
        $script:Hours = (Get-Views $script:B $script:Origin ($script:Origin + 8 * $script:Hour))['views']['healthHours']
    }

    It 'lists the hours over a threshold, oldest first, with the counters that have a threshold in them' {
        $incidents = @($script:Hours['incidents'])
        $incidents.Count | Should -Be 3
        @($incidents | ForEach-Object { $_['hour'] }) | Should -Be @(3, 4, 5 | ForEach-Object { ($script:Origin + $_ * $script:Hour) / 1000 })
        @($incidents | ForEach-Object { $_['level'] }) | Should -Be @(1, 1, 2)
        $incidents[0]['server'] | Should -Be 'EXCH01'
        $incidents[0]['worst']['counter'] | Should -Be 39
        $incidents[0]['worst']['value'] | Should -Be 20.5
        [Math]::Abs($incidents[0]['worst']['ratio'] - 1.025) | Should -BeLessThan 0.006
        $incidents[0]['counters'][0][0] | Should -Be 39
        $incidents[0]['counters'][0][1] | Should -Be 10.3
        $incidents[0]['counters'][0][2] | Should -Be 20.5
    }

    It 'gives the 60 minutes of a series with no value (null) where there was no sample, never zero' {
        $minutes = @($script:Hours['incidents'][0]['minutes'])
        $minutes.Count | Should -Be 1
        $minutes[0]['counter'] | Should -Be 39
        $minutes[0]['instance'] | Should -Be 'DB01'
        $values = @($minutes[0]['values'])
        $values.Count | Should -Be 60
        $values[0] | Should -Be 1
        $values[2] | Should -BeNullOrEmpty
        $values[4] | Should -Be 21.5
        $values[5] | Should -Be 20.3
        $values[6] | Should -BeNullOrEmpty
        $values[7] | Should -Be 3
        $values[8] | Should -BeNullOrEmpty
        $values[59] | Should -BeNullOrEmpty
    }

    It 'gives at most three series with an hour, the nearest to their threshold first' {
        $minutes = @($script:Hours['incidents'][2]['minutes'])
        $minutes.Count | Should -Be 3
        @($minutes | ForEach-Object { $_['values'][0] }) | Should -Be @(40, 32, 24)
    }

    It 'keeps at most 48 hours over a threshold for each server, the worst first, in the report' {
        $path = New-Db
        $store = Open-Db $path
        try { for ($i = 0; $i -lt 100; $i++) { Add-HealthHour $store ($script:Origin + $i * $script:Hour) 'EXCH01' 39 -Max (21 + $i * 0.1) } } finally { $store.Dispose() }
        $hours = (Get-Views $path $script:Origin ($script:Origin + 100 * $script:Hour))['views']['healthHours']
        $incidents = @($hours['incidents'])
        $incidents.Count | Should -Be 48
        (Find-Server $hours 'EXCH01')['levels'].Length | Should -Be 100
        # The worst 48 are the last 48 hours.
        $incidents[0]['hour'] | Should -Be (($script:Origin + 52 * $script:Hour) / 1000)
        $incidents[47]['hour'] | Should -Be (($script:Origin + 99 * $script:Hour) / 1000)
    }

    It 'draws the last 31 days of a longer period hour by hour and says so with the number of hours' {
        $path = New-Db
        $store = Open-Db $path
        try { foreach ($d in 0, 20, 39) { Add-HealthHour $store ($script:Origin + $d * $script:Day) 'EXCH01' 39 -Max 5 } } finally { $store.Dispose() }
        $hours = (Get-Views $path $script:Origin ($script:Origin + 40 * $script:Day))['views']['healthHours']
        @($hours['at']).Count | Should -Be 744
        $hours['limits']['hours'] | Should -Be 744
        $hours['startUtc'] | Should -Be ($script:Origin + 40 * $script:Day - 744 * $script:Hour)
        $levels = (Find-Server $hours 'EXCH01')['levels']
        $levels.Length | Should -Be 744
        ($levels.ToCharArray() | Where-Object { $_ -ne '.' }).Count | Should -Be 2
        $overview = (Get-Views $path $script:Origin ($script:Origin + 40 * $script:Day))['views']['health']
        @($overview['days']).Count | Should -Be 40
        (Find-Server $overview 'EXCH01')['hours'] | Should -Be 3
    }
}

Describe 'The days that were rolled up' {
    BeforeAll {
        $o = $script:Origin; $d = $script:Day; $h = $script:Hour
        $script:C = New-Db
        $store = Open-Db $script:C
        try {
            # Three days: two whole days rolled up (one of them over the threshold), the day the hourly rows start in (its first twelve hours were rolled up), then twelve hours.
            Add-HealthHour $store ($o - 2 * $d) 'EXCH05' 39 -Table perf_stat_day -N 1440 -Average 6 -Max 10
            Add-HealthHour $store ($o - 1 * $d) 'EXCH05' 39 -Table perf_stat_day -N 1440 -Average 12 -Max 55
            Add-HealthHour $store $o 'EXCH05' 39 -Table perf_stat_day -N 720 -Average 4 -Max 9
            for ($i = 12; $i -lt 24; $i++) { Add-HealthHour $store ($o + $i * $h) 'EXCH05' 39 -Average 5 -Max 10 }
        } finally { $store.Dispose() }
    }

    It 'adds the days to the hours: the whole days and the day the hourly rows start in, each hour counted once' {
        $views = (Get-Views $script:C ($script:Origin - 2 * $script:Day) ($script:Origin + $script:Day))['views']
        $row = Find-Row $views['healthCounters'] 'EXCH05' 39
        $row['n'] | Should -Be (1440 + 1440 + 720 + 720)
        $row['max'] | Should -Be 55
        $row['maxHour'] | Should -Be (($script:Origin - 1 * $script:Day) / 1000)
        $row['daysOver'] | Should -Be 1
        $row['hoursOver'] | Should -Be 0
        $row['state'] | Should -Be 'over'
        $server = Find-Server $views['health'] 'EXCH05'
        $server['hours'] | Should -Be 12
        $server['since'] | Should -Be (($script:Origin - 2 * $script:Day) / 1000)
        $levels = (Find-Server $views['healthHours'] 'EXCH05')['levels']
        $levels.Length | Should -Be 72
        $levels.Substring(0, 60) | Should -BeExactly ('.' * 60)
        $levels.Substring(60) | Should -BeExactly ('a' * 12)
        $views['health']['tiles']['countersOver'] | Should -Be 1
    }

    It 'leaves out a day that the period cuts, and a day that lies after its end' {
        $views = (Get-Views $script:C ($script:Origin + 6 * $script:Hour) ($script:Origin + $script:Day))['views']
        $row = Find-Row $views['healthCounters'] 'EXCH05' 39
        $row['n'] | Should -Be 720
        $row['daysOver'] | Should -Be 0
        $before = (Get-Views $script:C ($script:Origin - 2 * $script:Day) ($script:Origin - 12 * $script:Hour))['views']
        (Find-Row $before['healthCounters'] 'EXCH05' 39)['n'] | Should -Be 1440
    }
}

Describe 'The latency of the databases' {
    BeforeAll {
        $o = $script:Origin; $h = $script:Hour
        $script:D = New-Db
        $store = Open-Db $script:D
        try {
            $ids = @{}
            foreach ($n in 1..7) { $ids["DB0$n"] = Add-HealthInstance $store "DB0$n" }
            foreach ($t in 0, 1, 2) { Add-HealthHour $store ($o + $t * $h) 'EXCH01' 39 -Max 12; Add-HealthHour $store ($o + $t * $h) 'EXCH01' 37 -Max 30 }
            # What the collection keeps: the databases over a threshold or among the five worst of an hour. DB06 and DB07 never are.
            Add-HealthHour $store $o 'EXCH01' 39 $ids['DB01'] -Max 25 -Average 10 -Table perf_detail_hour
            Add-HealthHour $store ($o + $h) 'EXCH01' 39 $ids['DB01'] -Max 30 -Average 12 -Table perf_detail_hour
            Add-HealthHour $store ($o + $h) 'EXCH01' 39 $ids['DB02'] -Max 18 -Average 9 -Table perf_detail_hour
            Add-HealthHour $store ($o + 2 * $h) 'EXCH01' 39 $ids['DB03'] -Max 11 -Average 8 -Table perf_detail_hour
            Add-HealthHour $store $o 'EXCH01' 37 $ids['DB01'] -Max 60 -Average 20 -Table perf_detail_hour
            Add-HealthHour $store $o 'EXCH01' 40 $ids['DB02'] -Max 12 -Average 5 -Table perf_detail_hour
            Add-HealthHour $store $o 'EXCH01' 45 $ids['DB01'] -Max 7 -Average 2 -Table perf_detail_hour
            Set-HealthMetadata $store 'EXCH01' ($o + 2 * $h)
            Add-HealthHour $store $o 'EXCH02' 39 -Max 5
            $script:Ids = $ids
        } finally { $store.Dispose() }
        $script:Latency = (Get-Views $script:D $o ($o + 3 * $h))['views']['databases']['latency']
    }

    It 'gives the worst hour of each counter of a database the counters kept, with the hours over its threshold' {
        $one = @($script:Latency['databases'] | Where-Object { $_['database'] -eq 'DB01' })[0]
        $one['server'] | Should -Be 'EXCH01'
        $one['reads']['max'] | Should -Be 30
        $one['reads']['avg'] | Should -Be 11
        $one['reads']['hour'] | Should -Be (($script:Origin + $script:Hour) / 1000)
        $one['reads']['hoursOver'] | Should -Be 2
        $one['storeRpc']['max'] | Should -Be 60
        $one['storeRpc']['hoursOver'] | Should -Be 1
        $one['copyQueue']['max'] | Should -Be 7
        $one['copyQueue']['hoursOver'] | Should -Be 0
        $one['logWrites'] | Should -BeNullOrEmpty
        $two = @($script:Latency['databases'] | Where-Object { $_['database'] -eq 'DB02' })[0]
        $two['logWrites']['hoursOver'] | Should -Be 1
        $two['reads']['hoursOver'] | Should -Be 0
        @($script:Latency['thresholds'].Keys | Sort-Object) | Should -Be @('logWrites', 'reads', 'storeRpc')
        $script:Latency['thresholds']['reads'] | Should -Be 20
    }

    It 'gives no figure to a database that the counters never kept: not a zero' {
        @($script:Latency['databases'] | ForEach-Object { $_['database'] }) | Should -Be @('DB01', 'DB02', 'DB03')
        @($script:Latency['servers']) | Should -Be @('EXCH01')
    }

    It 'adds nothing to the databases of a report without counters' {
        $path = New-Db
        $store = Open-Db $path
        try { $store.Exec("INSERT INTO database_size_day(day_ms, server, database, bytes, volume_free, volume_total, log_volume_free, log_volume_total) VALUES($($script:Origin),'EXCH01','DB01',100,50,1000,10,100);") } finally { $store.Dispose() }
        $databases = (Get-Views $path $script:Origin ($script:Origin + $script:Day))['views']['databases']
        $databases.ContainsKey('latency') | Should -BeFalse
        @($databases.Keys) | Should -Be @('available', 'lowFreeSpacePercent', 'minDays', 'windowDays', 'since', 'databases')
    }
}

Describe 'A report of an Edge Transport server' {
    It 'has the overview, the hours and the counters of Health, and no databases' {
        $ext = Get-Views (New-ThresholdDb) $script:Origin ($script:Origin + 8 * $script:Hour) @() $false $true
        $views = if ($ext.ContainsKey('views')) { $ext['views'] } else { @{} }
        foreach ($key in 'health', 'healthHours', 'healthCounters') { $views.ContainsKey($key) | Should -BeTrue -Because $key }
        $views.ContainsKey('databases') | Should -BeFalse
    }
}

Describe 'A database with no counter and one that has an older schema' {
    It 'says no counter is collected for any server, with no tile figure and no state' {
        $path = New-Db
        $ext = Get-Views $path $script:Origin ($script:Origin + $script:Day) @('EXCH01', 'EXCH02')
        $overview = $ext['views']['health']
        $overview['available'] | Should -BeTrue
        $overview['collected'] | Should -BeFalse
        $overview['hoursOver'] | Should -Be 0
        @($overview['servers'] | ForEach-Object { $_['collected'] }) | Should -Be @($false, $false)
        $overview['tiles']['within']['total'] | Should -Be 0
        (Find-Server $ext['views']['healthHours'] 'EXCH01')['levels'] | Should -BeNullOrEmpty
    }
}

Describe 'The portal gives the figures of the report' {
    BeforeAll {
        $script:P = New-ThresholdDb
        $script:Portal = Start-Portal $script:P
        $script:Query = "from=$(ConvertTo-Iso $script:Origin)&to=$(ConvertTo-Iso ($script:Origin + 8 * $script:Hour))"
        $script:Report = (Get-Views $script:P $script:Origin ($script:Origin + 8 * $script:Hour))['views']
    }

    It 'answers the overview, the hours, the counters and the databases like the report, for the same period' {
        $overview = Get-Json $script:Portal "/api/views/health?$script:Query"
        $overview.Remove('cached')
        ConvertTo-Canonical $overview | Should -BeExactly (ConvertTo-Canonical $script:Report['health'])
        $hours = Get-Json $script:Portal "/api/health/hours?$script:Query"
        $hours.Remove('cached')
        ConvertTo-Canonical $hours | Should -BeExactly (ConvertTo-Canonical $script:Report['healthHours'])
        $counters = Get-Json $script:Portal "/api/health/counters?$script:Query"
        $counters.Remove('cached')
        $reference = $script:Report['healthCounters']
        Remove-Daily $reference
        ConvertTo-Canonical $counters | Should -BeExactly (ConvertTo-Canonical $reference)
        $databases = Get-Json $script:Portal "/api/health/databases?$script:Query"
        ConvertTo-Canonical $databases | Should -BeExactly (ConvertTo-Canonical $script:Report['databases'])
    }

    It 'keeps an answer for the same request, and answers a request for a server with the rows of that server' {
        $first = Get-Answer $script:Portal "/api/health/counters?$script:Query&server=EXCH02"
        $second = Get-Answer $script:Portal "/api/health/counters?$script:Query&server=EXCH02"
        $first.Content | Should -Match '^\{"cached":false,'
        $second.Content | Should -Match '^\{"cached":true,'
        $answer = $second.Content | ConvertFrom-Json -AsHashtable
        @($answer['servers'] | ForEach-Object { $_['server'] }) | Should -Be @('EXCH02')
    }

    It 'gives the curve of a counter of a server, one point for each hour with a sample, and its minutes' {
        $curve = (Get-Json $script:Portal "/api/health/counters?$script:Query&server=EXCH01&counter=39")['curve']
        $curve['server'] | Should -Be 'EXCH01'
        @($curve['points']).Count | Should -Be 6
        $curve['points'][3][1] | Should -Be 10.25
        $curve['points'][3][2] | Should -Be 20.5
        @($curve['minutes']).Count | Should -Be 7
        @($curve['minutes'][0]['values'])[2] | Should -BeNullOrEmpty
    }

    It 'gives one server at one hour: every counter it has, its state, and the minutes stored' {
        $hour = ConvertTo-Iso ($script:Origin + 3 * $script:Hour)
        $detail = (Get-Json $script:Portal "/api/health/hours?$script:Query&server=EXCH01&hour=$hour")['detail']
        $detail['measured'] | Should -BeTrue
        $detail['level'] | Should -Be 'c'
        @($detail['counters']).Count | Should -Be 1
        $detail['counters'][0]['state'] | Should -Be 'over'
        $detail['counters'][0]['max'] | Should -Be 20.5
        @($detail['minutes']).Count | Should -Be 1
        $gap = (Get-Json $script:Portal "/api/health/hours?$script:Query&server=EXCH01&hour=$(ConvertTo-Iso ($script:Origin + 6 * $script:Hour))")['detail']
        $gap['measured'] | Should -BeFalse
        $gap['level'] | Should -Be '.'
        @($gap['counters']).Count | Should -Be 0
    }

    It 'refuses a curve without a server, a counter that is not a number or not in the list, and an hour without a server' {
        (Get-Answer $script:Portal "/api/health/counters?$script:Query&counter=39").StatusCode | Should -Be 400
        (Get-Answer $script:Portal "/api/health/counters?$script:Query&server=EXCH01&counter=abc").StatusCode | Should -Be 400
        (Get-Answer $script:Portal "/api/health/counters?$script:Query&server=EXCH01&counter=9999").StatusCode | Should -Be 400
        (Get-Answer $script:Portal "/api/health/hours?$script:Query&hour=$(ConvertTo-Iso $script:Origin)").StatusCode | Should -Be 400
        (Get-Answer $script:Portal "/api/health/hours?$script:Query&server=EXCH01&hour=yesterday").StatusCode | Should -Be 400
    }

    It 'says in the summary which servers went over a threshold, with a link to the worst hour of the first, and that every server was within when none was' {
        $summary = Get-Json $script:Portal "/api/summary?$script:Query"
        $health = @($summary['items'] | Where-Object { $_['id'] -eq 'health' })[0]
        $health['text'] | Should -Be 'Health: EXCH01 went over a threshold.'
        $health['links'][0]['nav']['view'] | Should -Be 'health'
        $health['links'][0]['nav']['sub'] | Should -Be 'hours'
        $health['links'][0]['nav']['focus']['server'] | Should -Be 'EXCH01'
        $health['links'][0]['nav']['focus']['hour'] | Should -Be (($script:Origin + 5 * $script:Hour) / 1000)
        $within = Get-Json $script:Portal "/api/summary?$script:Query&server=EXCH02"
        @($within['items'] | Where-Object { $_['id'] -eq 'health' })[0]['text'] | Should -Be 'Health: every server that has counters stayed within its thresholds.'
    }

    It 'refuses a period of more than 31 days, like the other views' {
        (Get-Answer $script:Portal "/api/views/health?from=$(ConvertTo-Iso $script:Origin)&to=$(ConvertTo-Iso ($script:Origin + 40 * $script:Day))").StatusCode | Should -Be 422
    }
}

Describe 'The thresholds of the transport and machine counters' {
    BeforeAll {
        # One server, eight hours: the processor on its average (the spike of the first hour is not judged), a poison queue (any message is over the threshold of 0), a submission queue
        # at two and a half times its threshold, a counter that has no published threshold, and an hour without a sample. Disk reads on their average, over 20 ms in hour 1.
        $path = New-Db
        $store = Open-Db $path
        try {
            $o = $script:Origin; $h = $script:Hour
            Add-HealthHour $store $o 'EDGE01' 14 -Average 50 -Max 99
            Add-HealthHour $store ($o + $h) 'EDGE01' 14 -Average 70 -Max 80
            Add-HealthHour $store ($o + 2 * $h) 'EDGE01' 14 -Average 80 -Max 90
            Add-HealthHour $store ($o + 3 * $h) 'EDGE01' 2 -Average 0.5 -Max 1
            Add-HealthHour $store ($o + 4 * $h) 'EDGE01' 2 -Average 0 -Max 0
            Add-HealthHour $store ($o + 5 * $h) 'EDGE01' 1 -Average 100 -Max 250
            Add-HealthHour $store ($o + 6 * $h) 'EDGE01' 13 -Average 0 -Max 0
            Add-HealthHour $store ($o + $h) 'EDGE01' 19 -Average 0.025 -Max 0.04
            Add-HealthHour $store $o 'EDGE01' 19 -Average 0.01 -Max 0.04
            Set-HealthMetadata $store 'EDGE01' ($o + 6 * $h)
        } finally { $store.Dispose() }
        $script:EdgeViews = (Get-Views $path $script:Origin ($script:Origin + 8 * $script:Hour) @('EDGE01'))['views']
    }

    It 'gives the state of an hour from the figure the threshold is published for: the average for the processor, the highest value for a queue, any message for the poison queue' {
        (Find-Server $script:EdgeViews['healthHours'] 'EDGE01')['levels'] | Should -BeExactly 'acccadu.'
    }

    It 'counts the hours over a threshold of each counter and leaves a counter that has none without a state' {
        $rows = $script:EdgeViews['healthCounters']
        $state = { param($id) (Find-Row $rows 'EDGE01' $id)['state'] }
        & $state 14 | Should -Be 'over'
        (Find-Row $rows 'EDGE01' 14)['hoursOver'] | Should -Be 1
        & $state 2 | Should -Be 'over'
        (Find-Row $rows 'EDGE01' 2)['hoursOver'] | Should -Be 1
        & $state 1 | Should -Be 'over'
        & $state 19 | Should -Be 'over'
        (Find-Row $rows 'EDGE01' 19)['hoursOver'] | Should -Be 1
        & $state 13 | Should -Be 'none'
    }

    It 'says in the list of the counters which figure is judged, only where it is not the highest value, and which direction' {
        $catalogue = @($script:EdgeViews['health']['catalogue'])
        $cpu = $catalogue | Where-Object { $_['id'] -eq 14 }
        $cpu['threshold'] | Should -Be 75
        $cpu['basis'] | Should -Be 'average'
        $cpu['direction'] | Should -Be 'over'
        $queue = $catalogue | Where-Object { $_['id'] -eq 1 }
        $queue['threshold'] | Should -Be 100
        $queue.ContainsKey('basis') | Should -BeFalse
        ($catalogue | Where-Object { $_['id'] -eq 12 })['threshold'] | Should -BeNullOrEmpty
    }
}

Describe 'An anonymised export' {
    It 'is accepted, with the servers that are not collected and the names of the databases and of the instances in the Health view made into pseudonyms' {
        $path = New-ThresholdDb
        $ext = Get-Views $path $script:Origin ($script:Origin + 8 * $script:Hour) @('EXCH01') $true
        $views = $ext['views']
        $names = @($views['health']['servers'] | ForEach-Object { [string]$_['server'] })
        ($names -contains 'EXCH01') | Should -BeTrue
        ($names -contains 'EXCH02') | Should -BeFalse
        $views['health']['tiles']['slowestDatabase']['database'] | Should -Not -Be 'DB01'
        $views['health']['tiles']['slowestDatabase']['database'] | Should -Not -BeNullOrEmpty
        $views['healthHours']['incidents'][0]['minutes'][0]['instance'] | Should -Not -Be 'DB01'
        $views['health']['servers'][0]['gap'] | Should -Be '3 of 46 planned counters have no column (Netlogon)'
    }
}
