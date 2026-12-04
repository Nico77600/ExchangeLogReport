#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The databases of the Health view: the size, the growth for a week, the time left before the volume is full, and the low free space of each database,
# from the daily readings of the collection (database_size_day), with no performance counter. The same figures are in the description of the report
# (ext.views.databases) and in the portal (GET /api/health/databases).

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-health-databases-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Counter = 0
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Day = 86400000L
    $script:Start = [DateTimeOffset]::new(2026, 10, 1, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()

    # A reading: day index, server, database, bytes, free, total, free of the logs, total of the logs.
    function New-Reading([int]$Day, [string]$Server, [string]$Database, $Bytes, $Free, $Total = 1000GB, $LogFree = 50GB, $LogTotal = 100GB, $Key = $null) {
        , @($Day, $Server, $Database, $Bytes, $Free, $Total, $LogFree, $LogTotal, $Key)
    }
    function New-Database([object[]]$Readings = @()) {
        $script:Counter++
        $path = Join-Path $script:Work "db$script:Counter.sqlite"
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        try {
            if ($Readings.Count) {
                $sql = { param($v) if ($null -eq $v) { 'NULL' } else { [string][long]$v } }
                $values = foreach ($r in $Readings) {
                    '({0},''{1}'',''{2}'',{3},{4},{5},{6},{7},{8})' -f ($script:Start + [long]$r[0] * $script:Day), $r[1], $r[2], (& $sql $r[3]), (& $sql $r[4]), (& $sql $r[5]), (& $sql $r[6]), (& $sql $r[7]), $(if ($r.Count -gt 8) { & $sql $r[8] } else { 'NULL' })
                }
                $store.Exec('INSERT INTO database_size_day(day_ms, server, database, bytes, volume_free, volume_total, log_volume_free, log_volume_total, volume_key) VALUES' + ($values -join ',') + ';')
            }
        }
        finally { $store.Dispose() }
        return $path
    }
    # The databases of the description of a report that ends at the end of the day with the index given.
    function Get-Databases([string]$Path, [int]$LastDay, [int]$Threshold = 15, [string[]]$Servers = @(), [bool]$Detailed = $true) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Start; $q.EndMs = $script:Start + ($LastDay + 1) * $script:Day
        $q.OutputFolder = Join-Path $script:Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $q.Detailed = $Detailed; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.ConfiguredServers = [string[]]@('EXCH01', 'EXCH02'); $q.Servers = [string[]]$Servers; $q.DatabaseLowFreeSpacePercent = $Threshold
        $store = [ExchangeLogReport.Store]::new($Path, $true, 'synthetic')
        try { $ext = [ExchangeLogReport.ReportBuilder]::Build($store, $q).Ext } finally { $store.Dispose() }
        if (-not $ext.ContainsKey('views') -or -not $ext['views'].ContainsKey('databases')) { return $null }
        return $ext['views']['databases']
    }
    # One database of a list of the answer, by its name.
    function Get-One($Answer, [string]$Name, [string]$Server = 'EXCH01') {
        @($Answer['databases'] | Where-Object { $_['database'] -eq $Name -and $_['server'] -eq $Server })[0]
    }
    # One database that grows by a steady amount each day, with the free space of its volume falling by the same amount.
    function New-Series([string]$Server, [string]$Database, [int]$Days, [long]$Start, [long]$PerDay, [long]$Free, [long]$Total = 1000GB, [int]$From = 0) {
        foreach ($d in 0..($Days - 1)) { New-Reading ($From + $d) $Server $Database ($Start + $d * $PerDay) ($Free - $d * $PerDay) $Total }
    }
    function Start-Portal([string]$Path, [int]$Threshold = 0) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 20; $o.AggregateTimeoutSeconds = 30; $o.Zone = [TimeZoneInfo]::Utc
        if ($Threshold) { $o.DatabaseLowFreeSpacePercent = $Threshold }
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        return $h
    }
    function New-Config([string]$Report) {
        $path = Join-Path $script:Work ('config-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.psd1')
        [IO.File]::WriteAllText($path, "@{`r`n    Servers = @(@{ Name = 'EXCH01' })`r`n    Sources = @{}`r`n    $Report`r`n}`r`n", [Text.UTF8Encoding]::new($false))
        $path
    }
    function Get-Answer($Portal, [string]$Path) {
        Invoke-WebRequest -Uri ($Portal.Url + $Path) -Headers @{ 'X-Portal-Token' = $Portal.Token } -SkipHttpErrorCheck -TimeoutSec 30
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

Describe 'The wiring of the databases' {
    It 'is compiled for the report and the portal and not for a collection, and the route is the one of the stub' {
        $health = Get-EngineSourceFlavours 'Engine.ViewHealth.cs'
        $health.Collection | Should -BeFalse
        $health.Report | Should -BeTrue
        $health.Portal | Should -BeTrue
        $sizes = Get-EngineSourceFlavours 'Engine.CollectSizes.cs'
        $sizes.Collection | Should -BeTrue
        $sizes.Report | Should -BeFalse
        $sizes.Portal | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Root 'src\Engine.CollectSizes.cs') | Should -BeTrue
        $serve = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ServeRead', $true)
        $serve.GetField('HealthDatabasesParameters', [Reflection.BindingFlags]'NonPublic,Static').GetValue($null) | Should -Be @('from', 'to', 'server', 'user')
    }
}

Describe 'The growth and the time left' {
    It 'gives the growth for a week and the days left from the daily sizes, 1 GB a day on a volume with 100 GB free' {
        $path = New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) (1GB) (100GB))
        $d = Get-One (Get-Databases $path 9) 'DB01'
        $d['bytes'] | Should -Be (59GB)
        $d['readings'] | Should -Be 10
        $d['growthPerWeek'] | Should -Be (7GB)
        # The growth is 1 GB a day and the free space of the last day is 91 GB.
        $d['free'] | Should -Be (91GB)
        $d['projection'] | Should -Be 'Days'
        $d['daysLeft'] | Should -Be 91
    }

    It 'never gives them with fewer than seven daily readings (<Days>)' -ForEach @(@{ Days = 1 }, @{ Days = 2 }, @{ Days = 3 }, @{ Days = 6 }) {
        $path = New-Database @(New-Series 'EXCH01' 'DB01' $Days (50GB) (1GB) (100GB))
        $d = Get-One (Get-Databases $path ($Days - 1)) 'DB01'
        $d['growthPerWeek'] | Should -BeNullOrEmpty
        $d['daysLeft'] | Should -BeNullOrEmpty
        $d['projection'] | Should -Be 'NotEnough'
        $d['bytes'] | Should -Be (50GB + ($Days - 1) * 1GB)
    }

    It 'gives them with exactly seven daily readings' {
        $path = New-Database @(New-Series 'EXCH01' 'DB01' 7 (50GB) (1GB) (100GB))
        $d = Get-One (Get-Databases $path 6) 'DB01'
        $d['growthPerWeek'] | Should -Be (7GB)
        $d['projection'] | Should -Be 'Days'
        $d['daysLeft'] | Should -Be 94
    }

    It 'counts readings of different days, with their gaps: seven readings in thirteen days give the growth of a day, not of a reading' {
        $rows = @(foreach ($d in 0, 2, 4, 6, 8, 10, 12) { New-Reading $d 'EXCH01' 'DB01' (10GB + $d * 1GB) (300GB - $d * 1GB) })
        $one = Get-One (Get-Databases (New-Database $rows) 12) 'DB01'
        $one['readings'] | Should -Be 7
        $one['growthPerWeek'] | Should -Be (7GB)
        $one['daysLeft'] | Should -Be 288
        $five = Get-One (Get-Databases (New-Database @($rows | Select-Object -First 6)) 10) 'DB01'
        $five['projection'] | Should -Be 'NotEnough'
    }

    It 'takes only the last 28 days before the last reading: an old plateau does not hide a growth that began later' {
        $rows = @(foreach ($d in 0..39) { New-Reading $d 'EXCH01' 'DB01' (20GB) (300GB) }) + @(foreach ($d in 40..59) { New-Reading $d 'EXCH01' 'DB01' (20GB + ($d - 39) * 2GB) (300GB - ($d - 39) * 2GB) })
        $one = Get-One (Get-Databases (New-Database $rows) 59) 'DB01'
        # In the last 28 days, 8 flat days and 20 days of 2 GB a day: the line through them climbs between 1.4 and 2 GB a day, where the 60 days give 0.7.
        ([double]$one['growthPerWeek'] / 1GB) | Should -BeGreaterThan 10
        ([double]$one['growthPerWeek'] / 1GB) | Should -BeLessThan 14
        $one['readings'] | Should -Be 28
    }

    It 'fits a line through noisy readings: the growth is the trend, not the difference of the last two' {
        $jitter = 3GB, -2GB, 1GB, -3GB, 2GB, 0GB, -1GB, 3GB, -2GB, 1GB
        $rows = @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB01' (100GB + $d * 1GB + $jitter[$d]) 400GB })
        $one = Get-One (Get-Databases (New-Database $rows) 9) 'DB01'
        ([double]$one['growthPerWeek'] / 1GB) | Should -BeGreaterThan 5
        ([double]$one['growthPerWeek'] / 1GB) | Should -BeLessThan 9
    }

    It 'says that a database that does not grow, or shrinks, has no time left, with a growth of zero or less' {
        $flat = Get-One (Get-Databases (New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) 0 (100GB))) 9) 'DB01'
        $flat['projection'] | Should -Be 'NotGrowing'
        $flat['daysLeft'] | Should -BeNullOrEmpty
        $flat['growthPerWeek'] | Should -Be 0
        $shrink = Get-One (Get-Databases (New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) (-1GB) (100GB))) 9) 'DB01'
        $shrink['projection'] | Should -Be 'NotGrowing'
        $shrink['growthPerWeek'] | Should -Be (-7GB)
    }

    It 'says more than a year above 365 days, and gives 365 days as they are' {
        $slow = Get-One (Get-Databases (New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) (1GB) (1000GB) (1000GB))) 9) 'DB01'
        $slow['projection'] | Should -Be 'OverYear'
        $slow['daysLeft'] | Should -BeNullOrEmpty
        # The last of 10 readings has 365 GB free and the volume loses 1 GB a day: 365 days left, and 366 days with one GB more.
        $edge = Get-One (Get-Databases (New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) (1GB) (374GB) (1000GB))) 9) 'DB01'
        $edge['daysLeft'] | Should -Be 365
        $edge['projection'] | Should -Be 'Days'
        $over = Get-One (Get-Databases (New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) (1GB) (375GB) (1000GB))) 9) 'DB01'
        $over['projection'] | Should -Be 'OverYear'
    }

    It 'gives at least one day, rounded to whole days' {
        $rows = @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB01' (50GB + $d * 10GB) (5GB) (1000GB) })
        $one = Get-One (Get-Databases (New-Database $rows) 9) 'DB01'
        $one['projection'] | Should -Be 'Days'
        $one['daysLeft'] | Should -Be 1
    }

    It 'gives no time left when the last reading is more than three days before the end of the period, but the growth it had' {
        $path = New-Database @(New-Series 'EXCH01' 'DB01' 10 (50GB) (1GB) (100GB))
        $recent = Get-One (Get-Databases $path 12) 'DB01'
        $recent['projection'] | Should -Be 'Days'
        $stale = Get-One (Get-Databases $path 13) 'DB01'
        $stale['projection'] | Should -Be 'Stale'
        $stale['daysLeft'] | Should -BeNullOrEmpty
        $stale['growthPerWeek'] | Should -Be (7GB)
        $stale['day'] | Should -Be ([long](($script:Start + 9 * $script:Day) / 1000))
    }

    It 'gives the growth and no time left when the space of the volume was not read, and no mark of low space' {
        $rows = @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB01' (50GB + $d * 1GB) $null $null $null $null })
        $one = Get-One (Get-Databases (New-Database $rows) 9) 'DB01'
        $one['growthPerWeek'] | Should -Be (7GB)
        $one['projection'] | Should -Be 'NoVolume'
        $one['freePercent'] | Should -BeNullOrEmpty
        $one['low'] | Should -BeFalse
        $one['free'] | Should -BeNullOrEmpty
        $one['logFree'] | Should -BeNullOrEmpty
    }
}

Describe 'The time left of a volume' {
    BeforeAll {
        # The databases of a server whose last reading gives the same total and the same free space of the volume are on one volume: the volume fills with their growth together.
        # A series for a database of a volume that loses Lost bytes a day, the free space being the one of the volume (the same figure for every database on it).
        function New-OnVolume([string]$Server, [string]$Database, [int]$Days, [long]$Start, [long]$PerDay, [long]$Free, [long]$Lost, [long]$Total = 1000GB) {
            foreach ($d in 0..($Days - 1)) { New-Reading $d $Server $Database ($Start + $d * $PerDay) ($Free - $d * $Lost) $Total }
        }
    }

    It 'divides the free space by the growth of the databases that are on the volume together, and gives each of them the same time left' {
        # 1 GB and 2 GB a day, and 173 GB free at the last of 10 readings on a volume that loses 3 GB a day.
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 3GB) + @(New-OnVolume 'EXCH01' 'DB02' 10 80GB 2GB 200GB 3GB)
        $a = Get-Databases (New-Database $rows) 9
        foreach ($name in 'DB01', 'DB02') {
            $d = Get-One $a $name
            $d['projection'] | Should -Be 'Days' -Because $name
            $d['daysLeft'] | Should -Be 58 -Because $name
            $d['volumeGrowthPerWeek'] | Should -Be (21GB) -Because $name
            $d['volumeDatabases'] | Should -Be 2 -Because $name
        }
        (Get-One $a 'DB01')['growthPerWeek'] | Should -Be (7GB)
        (Get-One $a 'DB02')['growthPerWeek'] | Should -Be (14GB)
    }

    It 'puts on one volume the databases that carry the same volume key, whatever the figures of their readings, and apart the ones that carry another' {
        # The free space of the volume was read a moment apart for each database: the figures differ by a little, the key is the same.
        $rows = @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB01' (50GB + $d * 1GB) (200GB - $d * 3GB) 1000GB 50GB 100GB 1234 }) +
            @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB02' (80GB + $d * 2GB) (200GB - $d * 3GB - 7MB) 1000GB 50GB 100GB 1234 }) +
            @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB03' (10GB + $d * 4GB) (200GB - $d * 3GB) 1000GB 50GB 100GB 99 })
        $a = Get-Databases (New-Database $rows) 9
        (Get-One $a 'DB01')['volumeDatabases'] | Should -Be 2
        (Get-One $a 'DB02')['volumeDatabases'] | Should -Be 2
        (Get-One $a 'DB01')['volumeGrowthPerWeek'] | Should -Be (21GB)
        (Get-One $a 'DB03')['volumeDatabases'] | Should -Be 1
        (Get-One $a 'DB03')['volumeGrowthPerWeek'] | Should -Be (28GB)
    }

    It 'keeps the rule of the same total and the same free space for the readings that carry no key' {
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 3GB) + @(New-OnVolume 'EXCH01' 'DB02' 10 80GB 2GB 200GB 3GB)
        $a = Get-Databases (New-Database $rows) 9
        (Get-One $a 'DB01')['volumeDatabases'] | Should -Be 2
    }

    It 'gives a database that does not grow the time left of its volume when another database on it grows' {
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 1GB) + @(New-OnVolume 'EXCH01' 'DB02' 10 80GB 0 200GB 1GB)
        $a = Get-Databases (New-Database $rows) 9
        (Get-One $a 'DB02')['growthPerWeek'] | Should -Be 0
        (Get-One $a 'DB02')['projection'] | Should -Be 'Days'
        (Get-One $a 'DB02')['daysLeft'] | Should -Be 191
        (Get-One $a 'DB02')['volumeDatabases'] | Should -Be 2
    }

    It 'sums the growth as it is: a database that shrinks takes from the growth of the volume' {
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 3GB 300GB 2GB) + @(New-OnVolume 'EXCH01' 'DB02' 10 80GB (-1GB) 300GB 2GB)
        $a = Get-Databases (New-Database $rows) 9
        (Get-One $a 'DB01')['volumeGrowthPerWeek'] | Should -Be (14GB)
        (Get-One $a 'DB01')['daysLeft'] | Should -Be 141
        (Get-One $a 'DB02')['daysLeft'] | Should -Be 141
        $less = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 300GB 0) + @(New-OnVolume 'EXCH01' 'DB02' 10 80GB (-2GB) 300GB 0)
        $b = Get-Databases (New-Database $less) 9
        (Get-One $b 'DB01')['projection'] | Should -Be 'NotGrowing'
        (Get-One $b 'DB02')['projection'] | Should -Be 'NotGrowing'
        (Get-One $b 'DB01')['daysLeft'] | Should -BeNullOrEmpty
    }

    It 'keeps databases apart when the total or the free space of their volume is not the same, and when they are on two servers' {
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 1GB) +
            @(New-OnVolume 'EXCH01' 'DB02' 10 80GB 2GB 200GB 2GB) +
            @(New-OnVolume 'EXCH01' 'DB03' 10 60GB 1GB 200GB 1GB 2000GB) +
            @(New-OnVolume 'EXCH02' 'DB01' 10 50GB 1GB 200GB 1GB)
        $a = Get-Databases (New-Database $rows) 9
        (Get-One $a 'DB01')['volumeDatabases'] | Should -Be 1
        (Get-One $a 'DB01')['daysLeft'] | Should -Be 191
        (Get-One $a 'DB02')['volumeDatabases'] | Should -Be 1
        (Get-One $a 'DB02')['daysLeft'] | Should -Be 91
        (Get-One $a 'DB03')['volumeDatabases'] | Should -Be 1
        (Get-One $a 'DB01' 'EXCH02')['volumeDatabases'] | Should -Be 1
        (Get-One $a 'DB01' 'EXCH02')['daysLeft'] | Should -Be 191
    }

    It 'names the server of a volume in any letter case, and counts the databases of the same server only' {
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 2GB) + @(New-OnVolume 'exch01' 'DB02' 10 80GB 1GB 200GB 2GB)
        $a = Get-Databases (New-Database $rows) 9
        (Get-One $a 'DB01')['volumeDatabases'] | Should -Be 2
        (Get-One $a 'DB01')['volumeGrowthPerWeek'] | Should -Be (14GB)
    }

    It 'does not count a database with too few readings, and gives it no figure of the volume, nor a database whose last reading is too old' {
        # DB02 has three readings, the last of them on the day of the last reading of DB01, on the same volume: it is not counted.
        $rows = @(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 1GB) + @(foreach ($d in 7..9) { New-Reading $d 'EXCH01' 'DB02' (80GB + $d * 5GB) (200GB - $d * 1GB) })
        $a = Get-Databases (New-Database $rows) 9
        $few = Get-One $a 'DB02'
        $few['projection'] | Should -Be 'NotEnough'
        $few['volumeGrowthPerWeek'] | Should -BeNullOrEmpty
        $few['volumeDatabases'] | Should -BeNullOrEmpty
        (Get-One $a 'DB01')['volumeDatabases'] | Should -Be 1
        (Get-One $a 'DB01')['daysLeft'] | Should -Be 191
        $stale = Get-Databases (New-Database $rows) 13
        (Get-One $stale 'DB01')['projection'] | Should -Be 'Stale'
        (Get-One $stale 'DB01')['volumeGrowthPerWeek'] | Should -BeNullOrEmpty
        (Get-One $stale 'DB01')['volumeDatabases'] | Should -BeNullOrEmpty
    }

    It 'counts a database alone when the space of its volume was not read, and its growth is the one of the volume' {
        $rows = @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB01' (50GB + $d * 1GB) $null $null $null $null }) + @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB02' (50GB + $d * 1GB) $null $null $null $null })
        $a = Get-Databases (New-Database $rows) 9
        $one = Get-One $a 'DB01'
        $one['projection'] | Should -Be 'NoVolume'
        $one['volumeDatabases'] | Should -Be 1
        $one['volumeGrowthPerWeek'] | Should -Be (7GB)
    }

    It 'is the same in the portal as in the report, with the figures of the volume' {
        $path = New-Database (@(New-OnVolume 'EXCH01' 'DB01' 10 50GB 1GB 200GB 3GB) + @(New-OnVolume 'EXCH01' 'DB02' 10 80GB 2GB 200GB 3GB))
        $portal = Start-Portal $path
        $period = ('from={0}&to={1}' -f [DateTimeOffset]::FromUnixTimeMilliseconds($script:Start).UtcDateTime.ToString("yyyy-MM-dd'T'HH':'mm':'ss'Z'", [Globalization.CultureInfo]::InvariantCulture).Replace(':', '%3A'),
            [DateTimeOffset]::FromUnixTimeMilliseconds($script:Start + 10 * $script:Day).UtcDateTime.ToString("yyyy-MM-dd'T'HH':'mm':'ss'Z'", [Globalization.CultureInfo]::InvariantCulture).Replace(':', '%3A'))
        $answer = (Get-Answer $portal "/api/health/databases?$period").Content | ConvertFrom-Json
        foreach ($d in $answer.databases) {
            $d.volumeDatabases | Should -Be 2
            $d.daysLeft | Should -Be 58
            [double]$d.volumeGrowthPerWeek | Should -Be (21GB)
        }
    }
}

Describe 'The low free space' {
    BeforeAll {
        # Four databases on one server, each on a volume of 1000 GB: 14.9, 15.0, 15.1 and 40 percent free.
        $script:Low = New-Database @(
            (New-Reading 0 'EXCH01' 'DB-LOW' 10GB 149GB 1000GB),
            (New-Reading 0 'EXCH01' 'DB-AT' 10GB 150GB 1000GB),
            (New-Reading 0 'EXCH01' 'DB-OVER' 10GB 151GB 1000GB),
            (New-Reading 0 'EXCH01' 'DB-FREE' 10GB 400GB 1000GB),
            (New-Reading 0 'EXCH02' 'DB-NOVOLUME' 10GB $null $null)
        )
    }

    It 'marks a database whose volume has less free space than the threshold, and none at the threshold or above' {
        $a = Get-Databases $script:Low 0
        $a['lowFreeSpacePercent'] | Should -Be 15
        (Get-One $a 'DB-LOW')['low'] | Should -BeTrue
        (Get-One $a 'DB-LOW')['freePercent'] | Should -Be 14.9
        (Get-One $a 'DB-AT')['low'] | Should -BeFalse
        (Get-One $a 'DB-AT')['freePercent'] | Should -Be 15
        (Get-One $a 'DB-OVER')['low'] | Should -BeFalse
        (Get-One $a 'DB-FREE')['low'] | Should -BeFalse
    }

    It 'takes the threshold of the configuration (Report.DatabaseLowFreeSpacePercent)' {
        $a = Get-Databases $script:Low 0 -Threshold 40
        $a['lowFreeSpacePercent'] | Should -Be 40
        (Get-One $a 'DB-OVER')['low'] | Should -BeTrue
        (Get-One $a 'DB-FREE')['low'] | Should -BeFalse
        $b = Get-Databases $script:Low 0 -Threshold 1
        @($b['databases'] | Where-Object { $_['low'] }).Count | Should -Be 0
    }

    It 'lists the least free space first and the databases whose volume was not read last, by name inside a tie' {
        $a = Get-Databases $script:Low 0
        @($a['databases'] | ForEach-Object { $_['database'] }) | Should -Be @('DB-LOW', 'DB-AT', 'DB-OVER', 'DB-FREE', 'DB-NOVOLUME')
    }

    It 'narrows to the servers of the selection, in any letter case' {
        $a = Get-Databases $script:Low 0 -Servers @('exch02')
        @($a['databases'] | ForEach-Object { $_['database'] }) | Should -Be @('DB-NOVOLUME')
    }

    It 'gives the space of the volume of the logs and its share, and the day of the last reading' {
        $a = Get-Databases (New-Database @(, (New-Reading 3 'EXCH01' 'DB01' 10GB 200GB 1000GB 30GB 100GB))) 3
        $d = Get-One $a 'DB01'
        $d['logFree'] | Should -Be 30GB
        $d['logTotal'] | Should -Be 100GB
        $d['total'] | Should -Be 1000GB
        $d['day'] | Should -Be ([long](($script:Start + 3 * $script:Day) / 1000))
        $a['since'] | Should -Be ([long](($script:Start + 3 * $script:Day) / 1000))
    }
}

Describe 'The curve of a database' {
    It 'gives one point a day from the first reading of the last sixty days to the last, a day without a reading being a gap' {
        $rows = @(foreach ($d in 0..89) { if ($d % 10 -ne 5) { New-Reading $d 'EXCH01' 'DB01' (10GB + $d * 1GB) (500GB - $d * 1GB) } })
        $one = Get-One (Get-Databases (New-Database $rows) 89) 'DB01'
        @($one['size']).Count | Should -BeLessOrEqual 60
        @($one['size']).Count | Should -Be 60
        $one['seriesStart'] | Should -Be ([long](($script:Start + 30 * $script:Day) / 1000))
        @($one['size'])[0] | Should -Be (10GB + 30GB)
        @($one['size'])[-1] | Should -Be (10GB + 89GB)
        @($one['room'])[-1] | Should -Be (500GB - 89GB)
        # Day 35 has no reading: it is the sixth point of a series that starts on day 30.
        @($one['size'])[5] | Should -BeNullOrEmpty
        @($one['room'])[5] | Should -BeNullOrEmpty
        @($one['size'])[4] | Should -Be (10GB + 34GB)
    }
}

Describe 'The databases with no reading, and the report and the portal' {
    BeforeAll {
        $rows = @(foreach ($d in 0..9) { New-Reading $d 'EXCH01' 'DB01' (50GB + $d * 1GB) (100GB - $d * 1GB) 200GB }) + @(foreach ($d in 6..9) { New-Reading $d 'EXCH02' 'DB09' 5GB 400GB 500GB })
        $script:Database = New-Database $rows
        $script:Empty = New-Database
        $script:Portal = Start-Portal $script:Database 60
        $script:Period = ('from={0}&to={1}' -f [DateTimeOffset]::FromUnixTimeMilliseconds($script:Start).UtcDateTime.ToString("yyyy-MM-dd'T'HH':'mm':'ss'Z'", [Globalization.CultureInfo]::InvariantCulture).Replace(':', '%3A'),
            [DateTimeOffset]::FromUnixTimeMilliseconds($script:Start + 10 * $script:Day).UtcDateTime.ToString("yyyy-MM-dd'T'HH':'mm':'ss'Z'", [Globalization.CultureInfo]::InvariantCulture).Replace(':', '%3A'))
    }

    It 'lists nothing, with no failure, when no size was read' {
        $a = Get-Databases $script:Empty 9
        $a['available'] | Should -BeTrue
        @($a['databases']).Count | Should -Be 0
        $a['since'] | Should -BeNullOrEmpty
    }

    It 'works with no performance counter: the overview of the Health view says none is collected and the databases are there' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Start; $q.EndMs = $script:Start + 10 * $script:Day; $q.OutputFolder = Join-Path $script:Work 'nocounter'
        $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.ConfiguredServers = [string[]]@('EXCH01', 'EXCH02')
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $ext = [ExchangeLogReport.ReportBuilder]::Build($store, $q).Ext } finally { $store.Dispose() }
        $ext['views']['health']['collected'] | Should -BeFalse
        @($ext['views']['databases']['databases']).Count | Should -Be 2
    }

    It 'has no databases in the description of an Edge Transport report' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Start; $q.EndMs = $script:Start + 10 * $script:Day; $q.OutputFolder = Join-Path $script:Work 'edge'
        $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.Edge = $true; $q.EdgeServers = [string[]]@('EXCH01'); $q.ConfiguredServers = [string[]]@('EXCH01')
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $ext = [ExchangeLogReport.ReportBuilder]::Build($store, $q).Ext } finally { $store.Dispose() }
        ($ext.ContainsKey('views') -and $ext['views'].ContainsKey('databases')) | Should -BeFalse
    }

    It 'answers in the portal with the figures of the report, and the threshold of the portal' {
        $answer = Get-Answer $script:Portal "/api/health/databases?$script:Period"
        $answer.StatusCode | Should -Be 200
        $answer.Headers['Content-Type'] | Should -Match 'application/json'
        $portal = $answer.Content | ConvertFrom-Json
        $portal.available | Should -BeTrue
        $portal.lowFreeSpacePercent | Should -Be 60
        $report = Get-Databases $script:Database 9 -Threshold 60
        $normal = { param($v) ($v | ConvertTo-Json -Depth 12 -Compress) -replace '(\d)\.0([,}\]])', '$1$2' }
        (& $normal $portal) | Should -BeExactly (& $normal $report)
        @($portal.databases | ForEach-Object { $_.database }) | Should -Be @('DB01', 'DB09')
        $portal.databases[0].low | Should -BeTrue
        $portal.databases[1].low | Should -BeFalse
    }

    It 'narrows to the server of the selection and takes no other parameter than the selection' {
        $one = (Get-Answer $script:Portal "/api/health/databases?$script:Period&server=EXCH02").Content | ConvertFrom-Json
        @($one.databases | ForEach-Object { $_.server }) | Should -Be @('EXCH02')
        (Get-Answer $script:Portal "/api/health/databases?$script:Period&bogus=1").StatusCode | Should -Be 400
    }

    It 'uses 15 percent when the portal is given no threshold' {
        (New-Object ExchangeLogReport.ServeOptions).DatabaseLowFreeSpacePercent | Should -Be 15
        $other = Start-Portal $script:Database
        ((Get-Answer $other "/api/health/databases?$script:Period").Content | ConvertFrom-Json).lowFreeSpacePercent | Should -Be 15
    }
}

Describe 'The threshold of the configuration in the portal' {
    BeforeAll {
        # The statement of the Portal branch of the entry script that reads the key from the raw data of the configuration (the portal does not validate the file): run on data of its own.
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'))
        $match = [regex]::Match($text, '(?m)^\s*\$databaseLowFreeSpace = 15\r?\n(?<read>\s*if \(.*\r?\n)')
        $script:Read = [scriptblock]::Create('param($data) ' + $match.Value + '; $databaseLowFreeSpace')
        $script:Passed = $text -match '-DatabaseLowFreeSpacePercent \$databaseLowFreeSpace'
    }

    It 'is read by the portal from the raw configuration and handed to Start-ExlServe' {
        $script:Passed | Should -BeTrue
        $script:Read | Should -Not -BeNullOrEmpty
    }

    It 'gives the portal the share set in Report.DatabaseLowFreeSpacePercent, in any letter case, from 1 to 90' {
        & $script:Read (Import-PowerShellDataFile -LiteralPath (New-Config 'Report = @{ DatabaseLowFreeSpacePercent = 33 }')) | Should -Be 33
        & $script:Read (Import-PowerShellDataFile -LiteralPath (New-Config 'Report = @{ databaselowfreespacepercent = 60 }')) | Should -Be 60
        & $script:Read (Import-PowerShellDataFile -LiteralPath (New-Config 'Report = @{ DATABASELOWFREESPACEPERCENT = 1 }')) | Should -Be 1
        & $script:Read (Import-PowerShellDataFile -LiteralPath (New-Config 'Report = @{ DatabaseLowFreeSpacePercent = 90 }')) | Should -Be 90
    }

    It 'keeps 15 percent when the key is absent, or is not a whole number from 1 to 90' {
        & $script:Read (Import-PowerShellDataFile -LiteralPath (New-Config 'Report = @{ }')) | Should -Be 15
        foreach ($bad in "'fifteen'", '200', '0', '-3', '15.5', '$true', '@(15)') {
            & $script:Read (Import-PowerShellDataFile -LiteralPath (New-Config "Report = @{ DatabaseLowFreeSpacePercent = $bad }")) | Should -Be 15 -Because $bad
        }
        & $script:Read @{} | Should -Be 15
        & $script:Read @{ Report = 'text' } | Should -Be 15
    }

    It 'is a parameter of Start-ExlServe, from 1 to 90, and of the options of the portal, 15 by default' {
        $parameter = (Get-Command Start-ExlServe).Parameters['DatabaseLowFreeSpacePercent']
        $parameter | Should -Not -BeNullOrEmpty
        $range = $parameter.Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] }
        $range.MinRange | Should -Be 1
        $range.MaxRange | Should -Be 90
        (New-Object ExchangeLogReport.ServeOptions).DatabaseLowFreeSpacePercent | Should -Be 15
    }
}
