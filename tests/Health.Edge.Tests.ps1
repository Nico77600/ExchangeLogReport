#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Health view of Edge Transport servers (Engine.ViewHealth.cs): a selection whose servers are all Edge servers has the overview of the Edge role (the processor, the memory, the disk
# writes and the volume of the queue database) and no databases; a selection that mixes the roles keeps the overview of the Mailbox role and marks its Edge servers. The report and the
# portal give the same answers. The rows of the counters are written by hand (tests\support\HealthFixtures.ps1); the references are worked out here.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-health-edge-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Origin = $script:HealthOrigin
    $script:Hour = $script:HealthHour
    $script:End = $script:Origin + 5 * $script:Hour
    $script:Count = 0
    $script:Edges = @('EDGE01', 'EDGE02', 'EDGE03')

    function New-Db { $script:Count++; New-HealthStore (Join-Path $script:Work "db$script:Count.sqlite") }
    function Open-Db([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    function Get-Views($Path, [string[]]$Configured, [bool]$Edge, [string[]]$EdgeServers, [bool]$Anonymise = $false) {
        $ext = (Get-HealthReportExt -Path $Path -Start $script:Origin -End $script:End -Configured $Configured -Servers $(if ($Edge) { @() } else { $Configured }) -Edge $Edge -EdgeServers $EdgeServers -Anonymise $Anonymise -Work $script:Work).Ext
        , $ext['views']
    }
    function Find-Server($Answer, [string]$Name) { $Answer['servers'] | Where-Object { $_['server'] -eq $Name } | Select-Object -First 1 }
    function ConvertTo-Iso([long]$Ms) { [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) }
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
    function Add-Profile($Store, [string]$Server, [string]$Role) {
        $Store.Exec("INSERT INTO server_profile(server,since_ms,role,functions) VALUES('$Server',0,'$Role','');")
        $Store.Exec("INSERT INTO source_file(server,kind,path) VALUES('$Server','MessageTracking','t');")
    }
    function Add-QueueVolume($Store, [string]$Server, [int]$Hour, [long]$Free) {
        $Store.Exec("INSERT INTO size_hour(hour_ms,server,kind,name,bytes,volume_free,volume_total) VALUES($($script:Origin + $Hour * $script:Hour),'$Server','QueueDatabase','mail.que',1000000000,$Free,100000000000);")
    }

    # Three Edge servers. EDGE01: processor on its hourly average 50 70 82 (over in hour 2), committed memory at its highest 60 85 70 (over in hour 1), disk writes on their average 0.01 0.03 0.012
    # seconds (over in hour 1), a poison message in hour 3 (over any amount), back pressure in hour 1 (no threshold). EDGE02 stays within. EDGE03 has no counter.
    function New-EdgeDb {
        $path = New-Db
        $store = Open-Db $path
        try {
            $o = $script:Origin; $h = $script:Hour
            foreach ($name in $script:Edges) { Add-Profile $store $name 'Edge' }
            $cpu = 50, 70, 82; $memory = 60, 85, 70; $disk = 0.01, 0.03, 0.012
            for ($i = 0; $i -lt 3; $i++) {
                Add-HealthHour $store ($o + $i * $h) 'EDGE01' 14 -Average $cpu[$i] -Max 99
                Add-HealthHour $store ($o + $i * $h) 'EDGE01' 17 -Average ($memory[$i] - 5) -Max $memory[$i]
                Add-HealthHour $store ($o + $i * $h) 'EDGE01' 20 -Average $disk[$i] -Max 0.2
            }
            Add-HealthHour $store ($o + 3 * $h) 'EDGE01' 2 -Average 0.5 -Max 1
            Add-HealthHour $store ($o + $h) 'EDGE01' 13 -Average 60 -Max 120
            Add-HealthHour $store $o 'EDGE02' 14 -Average 30 -Max 40
            Add-HealthHour $store $o 'EDGE02' 17 -Average 40 -Max 40
            Add-HealthHour $store $o 'EDGE02' 20 -Average 0.005 -Max 0.01
            foreach ($i in 0..2) { Add-QueueVolume $store 'EDGE01' $i (@(30e9, 20e9, 10e9)[$i]) }
            foreach ($i in 0..2) { Add-QueueVolume $store 'EDGE02' $i 50e9 }
            Set-HealthMetadata $store 'EDGE01' ($o + 3 * $h)
            Set-HealthMetadata $store 'EDGE02' $o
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

Describe 'The Health view of a report of Edge Transport servers' {
    BeforeAll {
        $script:Path = New-EdgeDb
        $script:Views = Get-Views $script:Path $script:Edges $true $script:Edges
    }

    It 'has the overview, the hours and the counters of its servers, and no databases' {
        foreach ($key in 'health', 'healthHours', 'healthCounters') { $script:Views[$key]['available'] | Should -BeTrue -Because $key }
        $script:Views.ContainsKey('databases') | Should -BeFalse
        $script:Views['health']['edge'] | Should -BeTrue
        @($script:Views['health']['servers'] | ForEach-Object { $_['server'] }) | Should -Be $script:Edges
        foreach ($view in 'health', 'healthHours', 'healthCounters') { foreach ($s in $script:Views[$view]['servers']) { $s['role'] | Should -Be 'Edge' -Because "$view $($s['server'])" } }
    }

    It 'gives the tiles of the transport and of the machine, at the worst hour by the figure each threshold judges, and none of the Mailbox role' {
        $tiles = $script:Views['health']['tiles']
        foreach ($key in 'mapi', 'ldap', 'slowestDatabase', 'leastFree') { $tiles.ContainsKey($key) | Should -BeFalse -Because $key }
        $at = { param($h) ($script:Origin + $h * $script:Hour) / 1000 }
        $tiles['processor']['server'] | Should -Be 'EDGE01'
        $tiles['processor']['value'] | Should -Be 82
        $tiles['processor']['hour'] | Should -Be (& $at 2)
        $tiles['memory']['value'] | Should -Be 85
        $tiles['memory']['hour'] | Should -Be (& $at 1)
        $tiles['diskWrites']['value'] | Should -Be 0.03
        $tiles['diskWrites']['hour'] | Should -Be (& $at 1)
        $tiles['within']['total'] | Should -Be 2
        $tiles['within']['ok'] | Should -Be 1
        @($tiles['within']['over']) | Should -Be @('EDGE01')
        $tiles['countersOver'] | Should -Be 4
    }

    It 'gives the volume of the queue database that has the least free space, at the last reading of each server' {
        $volume = $script:Views['health']['tiles']['queueVolume']
        $volume['server'] | Should -Be 'EDGE01'
        $volume['freePercent'] | Should -Be 10
        $volume['free'] | Should -Be 10e9
        $volume['total'] | Should -Be 100e9
        $volume['hour'] | Should -Be (($script:Origin + 2 * $script:Hour) / 1000)
    }

    It 'lists the counters of the Edge role only' {
        $catalogue = @($script:Views['health']['catalogue'])
        $catalogue.Count | Should -Be 21
        @($catalogue | Where-Object { $_['mailbox'] }).Count | Should -Be 0
        (@($catalogue | Where-Object { $_['id'] -eq 20 })[0])['basis'] | Should -Be 'average'
    }

    It 'judges each hour by the figure of the threshold of its counters, and leaves an hour without a counter that has a threshold, and a server without counters, without a state' {
        $levels = (Find-Server $script:Views['healthHours'] 'EDGE01')['levels']
        $levels | Should -BeExactly 'accc.'
        (Find-Server $script:Views['healthHours'] 'EDGE02')['levels'] | Should -BeExactly 'a....'
        (Find-Server $script:Views['healthHours'] 'EDGE03')['collected'] | Should -BeFalse
        $rows = (Find-Server $script:Views['healthCounters'] 'EDGE01')['rows']
        (@($rows | Where-Object { $_['counter'] -eq 14 })[0])['state'] | Should -Be 'over'
        (@($rows | Where-Object { $_['counter'] -eq 2 })[0])['state'] | Should -Be 'over'
        (@($rows | Where-Object { $_['counter'] -eq 13 })[0])['state'] | Should -Be 'none'
    }

    It 'is accepted in an anonymised export: every text of the new tiles and of the role has its class, and the servers of the report keep their names' {
        $views = Get-Views $script:Path $script:Edges $true $script:Edges $true
        $views['health']['tiles']['processor']['server'].ToString() | Should -Be 'EDGE01'
        $views['health']['tiles']['queueVolume']['server'].ToString() | Should -Be 'EDGE01'
        $views['health']['servers'][0]['role'].ToString() | Should -Be 'Edge'
    }
}

Describe 'The Health view of a report of both roles' {
    BeforeAll {
        $path = New-EdgeDb
        $store = Open-Db $path
        try {
            Add-Profile $store 'EXCH01' 'Mailbox'
            Add-HealthHour $store $script:Origin 'EXCH01' 39 -Average 8 -Max 25
        } finally { $store.Dispose() }
        $script:Mixed = Get-Views $path @('EXCH01', 'EDGE01') $false @()
    }

    It 'keeps the overview of the Mailbox role, marks the Edge servers, and still has the databases' {
        $script:Mixed['health'].ContainsKey('edge') | Should -BeFalse
        $script:Mixed['health']['tiles'].ContainsKey('slowestDatabase') | Should -BeTrue
        $script:Mixed['health']['tiles'].ContainsKey('processor') | Should -BeFalse
        (Find-Server $script:Mixed['health'] 'EDGE01')['role'] | Should -Be 'Edge'
        (Find-Server $script:Mixed['health'] 'EXCH01').ContainsKey('role') | Should -BeFalse
        $script:Mixed.ContainsKey('databases') | Should -BeTrue
        @($script:Mixed['health']['catalogue']).Count | Should -Be 46
    }

    It 'counts the hours over a threshold of both kinds of server' {
        (Find-Server $script:Mixed['health'] 'EXCH01')['hoursOver'] | Should -Be 1
        (Find-Server $script:Mixed['health'] 'EDGE01')['hoursOver'] | Should -Be 3
    }
}

Describe 'The Health routes of the portal on a database of Edge Transport servers' {
    BeforeAll {
        $script:Portal = Start-Portal (New-EdgeDb)
        $script:Query = "from=$(ConvertTo-Iso $script:Origin)&to=$(ConvertTo-Iso $script:End)"
    }

    It 'answers the overview of the Edge role, the same as the report' {
        $overview = Get-Json $script:Portal "/api/views/health?$script:Query"
        $overview['edge'] | Should -BeTrue
        $overview['tiles']['processor']['value'] | Should -Be 82
        $overview['tiles'].ContainsKey('leastFree') | Should -BeFalse
        $overview['tiles']['queueVolume']['freePercent'] | Should -Be 10
        (Find-Server $overview 'EDGE01')['role'] | Should -Be 'Edge'
        @($overview['catalogue']).Count | Should -Be 21
    }

    It 'has no databases for them' {
        $databases = Get-Json $script:Portal "/api/health/databases?$script:Query"
        $databases['available'] | Should -BeFalse
        $databases['reason'] | Should -BeLike '*Edge Transport*'
    }

    It 'answers the hours and the counters with the role of the servers' {
        (Find-Server (Get-Json $script:Portal "/api/health/hours?$script:Query") 'EDGE01')['role'] | Should -Be 'Edge'
        (Find-Server (Get-Json $script:Portal "/api/health/counters?$script:Query") 'EDGE01')['role'] | Should -Be 'Edge'
    }

    It 'says its Health in the summary like the other views do' {
        $summary = Get-Json $script:Portal "/api/summary?$script:Query"
        $health = @($summary['items'] | Where-Object { $_['id'] -eq 'health' })[0]
        $health['text'] | Should -Be 'Health: EDGE01 went over a threshold.'
        $health['links'][0]['nav']['sub'] | Should -Be 'hours'
    }
}
