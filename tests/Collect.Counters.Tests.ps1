#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The collection of the performance counters: the counter files of a collector set written by hand, read as text, stored by the hour. No server, no share: the folder of the runs is
# a folder of the test (CounterRequest.RootForTests). The scaffold test comes first: the source file is compiled for a collection and the whole engine, not for a report.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    . (Join-Path $PSScriptRoot 'support\CounterFixtures.ps1')
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-counters-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Collector = [ExchangeLogReport.CounterCollector]
    $script:Statics = [Reflection.BindingFlags]'NonPublic,Static'
    $script:T0 = [datetime]'2026-12-02T10:00:00'
    $script:Now = [datetime]'2026-12-02T14:00:00'
    # The columns of the files of the tests: queue, processor, memory, a disk, two databases, an Exchange counter and a column that is not in the list.
    $script:Columns = @(
        '\MSExchangeTransport Queues(_total)\Submission Queue Length', '\Processor(_Total)\% Processor Time', '\Memory\Available MBytes', '\LogicalDisk(C:)\% Free Space',
        '\MSExchangeIS Store(DB01)\RPC Average Latency', '\MSExchangeIS Store(DB02)\RPC Average Latency', '\MSExchange HttpProxy(owa)\Proxy Requests/Sec', '\Process(unlisted)\Handle Count')
    $script:Cells = { param($i) @("$($i % 5)", "$(10 + $i % 3)", "$(6000 + $i)", '55', "$(10 + $i % 7)", '4', '2', '9') }
    $script:Run = 'EXCH01_20261202-{0:000000}'

    function New-Case {
        $dir = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 10))
        [void][IO.Directory]::CreateDirectory($dir)
        [pscustomobject]@{ Dir = $dir; Runs = (Join-Path $dir 'runs'); Store = [ExchangeLogReport.Store]::new((Join-Path $dir 'db.sqlite'), $false, 'synthetic') }
    }
    function Add-Hour([object]$Case, [int]$Number, [datetime]$Start, [int]$Count = 59, [scriptblock]$Cells = $script:Cells, [string[]]$Columns = $script:Columns, [hashtable]$Extra = @{}) {
        $rows = New-CounterRows -Start $Start -Count $Count -Cells $Cells
        New-CounterFile -Root $Case.Runs -Run ($script:Run -f $Number) -Columns $Columns -Rows $rows @Extra
    }
    function Get-Sql([object]$Case, [string]$Sql) { Get-PerfRows $Case.Store $Sql }
    function Get-One([object]$Case, [string]$Sql) { (Get-PerfRows $Case.Store $Sql)[0][0] }
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Counters collection scaffold' {
    It 'compiles the counters source for a collection and the whole engine only, and the catalogue for every engine' {
        $flavours = Get-EngineSourceFlavours 'Engine.CollectCounters.cs'
        $flavours.Collection | Should -BeTrue
        $flavours.Report | Should -BeFalse
        $flavours.Portal | Should -BeFalse
        $catalogue = Get-EngineSourceFlavours 'Engine.CounterCatalogue.cs'
        $catalogue.Collection | Should -BeTrue
        $catalogue.Report | Should -BeTrue
        $catalogue.Portal | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Root 'src\Engine.CollectCounters.cs') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Root 'src\Engine.CounterCatalogue.cs') | Should -BeTrue
    }

    It 'stores nothing until a collection runs' {
        $case = New-Case
        try {
            $tables = @($case.Store.Query("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'perf%' ORDER BY name;", $null).Rows | ForEach-Object { $_[0] })
            $tables | Should -Be @('perf_detail_hour', 'perf_instance', 'perf_minute', 'perf_stat_day', 'perf_stat_hour')
            foreach ($table in $tables) { [long]$case.Store.Scalar("SELECT COUNT(*) FROM $table;", $null) | Should -Be 0 -Because $table }
        } finally { $case.Store.Dispose() }
    }
}

Describe 'Reading a counter file' {
    It 'stores the hours of a closed run under the configured server, with the instances kept and nothing from an unknown column' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'SRV1'
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            $hour = ConvertTo-UnixMs $script:T0
            $rows = Get-Sql $case "SELECT server, counter, instance, n, sum, min, max FROM perf_stat_hour WHERE hour_ms = $hour ORDER BY counter, instance"
            @($rows | ForEach-Object { $_[0] } | Select-Object -Unique) | Should -Be @('SRV1')
            $queue = $rows | Where-Object { $_[1] -eq 1 }
            [long]$queue[3] | Should -Be 59
            [double]$queue[5] | Should -Be 0
            [double]$queue[6] | Should -Be 4
            $disk = $rows | Where-Object { $_[1] -eq 18 }
            [long]$disk[2] | Should -Be 0 -Because 'the instances of a disk are folded into the row of the server'
            [long]$disk[3] | Should -Be 59
            # only the databases keep a name: the disk and the protocol are in the row of the server
            @((Get-Sql $case 'SELECT name FROM perf_instance ORDER BY name') | ForEach-Object { $_[0] }) | Should -Be @('DB01', 'DB02')
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE counter NOT IN (1,14,16,18,29,37);", $null) | Should -Be 0
            # the machine name of the header is nowhere
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM source_file WHERE server <> 'SRV1';", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE server <> 'SRV1';", $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'sums the hour of a mailbox exactly as the samples say, and keeps a summary of the databases and their worst ones' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $hour = ConvertTo-UnixMs $script:T0
            $expected = 0.0; 0..58 | ForEach-Object { $expected += 6000 + $_ }
            [double](Get-One $case "SELECT sum FROM perf_stat_hour WHERE hour_ms = $hour AND counter = 16 AND instance = 0;") | Should -Be $expected
            # the databases: one summary (instance 0) of both, and the detail of both (fewer than five)
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $hour AND counter = 37 AND instance = 0;", $null) | Should -Be 118
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_detail_hour WHERE hour_ms = $hour AND counter = 37;", $null) | Should -Be 2
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 37 AND instance <> 0;", $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'reads the zone of the header: UTC is the time of a sample plus the offset, whatever the language of the zone name' {
        $case = New-Case
        try {
            $first = Add-Hour $case 1 $script:T0 -Extra @{ Offset = -60; Zone = 'Heure standard de Paris (heure d''hiver)' }
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Extra @{ Offset = -60; Zone = 'Heure standard de Paris (heure d''hiver)' })
            (Get-Content -LiteralPath $first -TotalCount 1) | Should -BeLike '*(heure d''hiver))(-60)*'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar("SELECT MIN(hour_ms) FROM perf_stat_hour;", $null) | Should -Be (ConvertTo-UnixMs $script:T0)
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 16;", $null) | Should -Be 1
        } finally { $case.Store.Dispose() }
    }

    It 'takes a blank cell for no sample and a server without a sample for no measurement, never zero' {
        $case = New-Case
        try {
            $cells = { param($i) @(' ', '11', "$(6000 + $i)", ' ', ' ', ' ', '2', ' ') }
            [void](Add-Hour $case 1 $script:T0 -Cells $cells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Cells $cells)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE counter IN (1,18,37);", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE min = 0 AND counter = 14;", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE counter = 14;", $null) | Should -Be 59
        } finally { $case.Store.Dispose() }
        $none = New-Case
        try {
            $blank = { param($i) @(' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ') }
            [void](Add-Hour $none 1 $script:T0 -Cells $blank)
            [void](Add-Hour $none 2 $script:T0.AddHours(1) -Cells $blank)
            $run = Invoke-CounterRun -Store $none.Store -Root $none.Runs -Now $script:Now
            [long]$none.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour;", $null) | Should -Be 0
            $run.Servers[0].NewestMs | Should -BeGreaterThan 0
        } finally { $none.Store.Dispose() }
    }

    It 'leaves a last line without a line break unread, in a file that is closed' {
        $case = New-Case
        try {
            $rows = @(New-CounterRows -Start $script:T0 -Count 10 -Cells $script:Cells)
            $tenth = '"' + $rows[9].Time.ToString('MM/dd/yyyy HH:mm:ss.fff', [Globalization.CultureInfo]::InvariantCulture) + '","1","10","6009","55","10","4","2","9"'
            [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows[0..8] -Tail $tenth -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(10))
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 9
        } finally { $case.Store.Dispose() }
    }

    It 'applies the hours that are complete in a file that is still written, and leaves the unfinished last line and the hour in progress' {
        $case = New-Case
        try {
            $rows = New-CounterRows -Start $script:T0 -Count 70 -Cells $script:Cells
            $path = New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(70)
            $bytes = [IO.File]::ReadAllBytes($path)
            [IO.File]::WriteAllBytes($path, $bytes[0..($bytes.Length - 6)])
            [IO.File]::SetCreationTimeUtc($path, [datetime]::SpecifyKind($script:T0.AddSeconds(-2), 'Utc'))
            [IO.File]::SetLastWriteTimeUtc($path, [datetime]::SpecifyKind($script:T0.AddMinutes(70), 'Utc'))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:T0.AddMinutes(75))
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 60
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms > $(ConvertTo-UnixMs $script:T0);", $null) | Should -Be 0
            # the line is finished and the file goes on: the hour in progress is applied when a later hour is read
            [IO.File]::AppendAllText($path, "`r`n", [Text.Encoding]::Latin1)
            [IO.File]::SetLastWriteTimeUtc($path, [datetime]::SpecifyKind($script:T0.AddMinutes(75), 'Utc'))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:T0.AddMinutes(76))
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 60
        } finally { $case.Store.Dispose() }
    }
}

Describe 'Time' {
    It 'refuses a time in the future and a time outside the life of the file, and counts only the samples that are good' {
        $case = New-Case
        try {
            $rows = @(New-CounterRows -Start $script:T0 -Count 10 -Cells $script:Cells)
            $rows += @{ Time = $script:Now.AddHours(3); Cells = (& $script:Cells 0) }
            $rows += @{ Time = $script:T0.AddMinutes(11); Cells = (& $script:Cells 11) }
            $rows += @{ Time = $script:T0.AddHours(-5); Cells = (& $script:Cells 12) }
            [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(12))
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 11
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms > $(ConvertTo-UnixMs $script:Now);", $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'follows a step of one hour of the local time inside a file (daylight saving time), forward and back' {
        foreach ($step in 60, -60) {
            $case = New-Case
            try {
                $rows = [Collections.Generic.List[hashtable]]::new()
                for ($i = 0; $i -lt 40; $i++) {
                    $utc = $script:T0.AddMinutes($i)
                    $local = if ($i -lt 20) { $utc } else { $utc.AddMinutes($step) }
                    $rows.Add(@{ Time = $utc; Local = $local; Cells = (& $script:Cells $i) })
                }
                [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows.ToArray() -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(41))
                [void](Add-Hour $case 2 $script:T0.AddHours(1))
                [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
                [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 40 -Because "step $step"
                [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms <> $(ConvertTo-UnixMs $script:T0) AND hour_ms <> $(ConvertTo-UnixMs $script:T0.AddHours(1));", $null) | Should -Be 0 -Because "step $step"
            } finally { $case.Store.Dispose() }
        }
    }

    It 'shares an hour between two runs when the zone is not a whole number of hours, and counts every sample once' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0.AddMinutes(30) -Extra @{ Offset = -330 })
            [void](Add-Hour $case 2 $script:T0.AddMinutes(90) -Extra @{ Offset = -330 })
            [void](Add-Hour $case 3 $script:T0.AddMinutes(150) -Extra @{ Offset = -330 })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $total = [long]$case.Store.Scalar('SELECT SUM(n) FROM perf_stat_hour WHERE counter = 1;', $null)
            $total | Should -Be 148
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0.AddHours(1)) AND counter = 1;", $null) | Should -Be 59
        } finally { $case.Store.Dispose() }
    }

    It 'applies no sample at or before the newest one applied for the server, whatever the file' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $before = [long]$case.Store.Scalar('SELECT SUM(n) FROM perf_stat_hour;', $null)
            # the first run folder is replaced by another file of the same name: its samples are the ones that are stored already
            Remove-Item -LiteralPath (Join-Path $case.Runs ($script:Run -f 1)) -Recurse -Force
            [void](Add-Hour $case 1 $script:T0 -Extra @{ Created = $script:T0.AddMinutes(-30) })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar('SELECT SUM(n) FROM perf_stat_hour;', $null) | Should -Be $before
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The identity of a file and what is applied once' {
    It 'reads a closed run once: the run in progress is applied when it has not changed for 30 minutes, and then nothing is opened any more' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -Be 1
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -Be 2
            $sql = 'SELECT hour_ms, counter, instance, n, sum FROM perf_stat_hour ORDER BY 1,2,3'
            $snapshot = ((Get-Sql $case $sql) | ForEach-Object { $_ -join ',' }) -join ';'
            $opened = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            ((Get-Sql $case $sql) | ForEach-Object { $_ -join ',' }) -join ';' | Should -BeExactly $snapshot
            $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null) | Should -Be $opened
        } finally { $case.Store.Dispose() }
    }

    It 'takes a changed header for a new file and does not count its samples twice' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $before = [long]$case.Store.Scalar('SELECT SUM(n) FROM perf_stat_hour WHERE hour_ms < ' + (ConvertTo-UnixMs $script:T0.AddHours(1)) + ';', $null)
            $columns = @($script:Columns[0..2]) + '\MSExchange OWA\Requests/sec'
            [void](Add-Hour $case 1 $script:T0 -Columns $columns -Cells { param($i) @('1', '2', '3', '4') } -Extra @{ Created = $script:T0.AddSeconds(-1) })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar('SELECT SUM(n) FROM perf_stat_hour WHERE hour_ms < ' + (ConvertTo-UnixMs $script:T0.AddHours(1)) + ';', $null) | Should -Be $before
        } finally { $case.Store.Dispose() }
    }

    It 'resumes after a kill between two hours: the hours committed stay, the others are applied once, and the result is the one of a run that was not killed' {
        $rows = New-CounterRows -Start $script:T0 -Count 36 -Cells $script:Cells -StepSeconds 300
        $whole = New-Case
        $killed = New-Case
        $hook = $script:Collector.GetField('StepHook', $script:Statics)
        try {
            foreach ($case in $whole, $killed) {
                [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(181))
                [void](Add-Hour $case 2 $script:T0.AddHours(3))
            }
            [void](Invoke-CounterRun -Store $whole.Store -Root $whole.Runs -Now $script:Now)
            $seen = [Collections.Generic.List[string]]::new()
            $hook.SetValue($null, [Action[string]] { param($step) $seen.Add($step); if ($seen.Count -eq 1) { throw 'killed' } })
            { Invoke-CounterRun -Store $killed.Store -Root $killed.Runs -Now $script:Now } | Should -Throw
            $hook.SetValue($null, $null)
            [long]$killed.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -Be 1
            [long]$killed.Store.Scalar("SELECT MAX(offset) FROM source_file;", $null) | Should -BeGreaterThan 0
            [void](Invoke-CounterRun -Store $killed.Store -Root $killed.Runs -Now $script:Now)
            $sql = 'SELECT hour_ms, counter, instance, n, sum, min, max FROM perf_stat_hour ORDER BY 1,2,3'
            (((Get-Sql $killed $sql) | ForEach-Object { $_ -join ',' }) -join ';') | Should -BeExactly (((Get-Sql $whole $sql) | ForEach-Object { $_ -join ',' }) -join ';')
            [long]$killed.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -Be 3
        } finally { $hook.SetValue($null, $null); $whole.Store.Dispose(); $killed.Store.Dispose() }
    }

    It 'starts nothing for a collection of no server and reads none while there is nothing to read' {
        $case = New-Case
        try {
            $listings = $script:Collector.GetField('Listings', $script:Statics).GetValue($null)
            $run = [ExchangeLogReport.CounterCollector]::Collect($case.Store, @(), (ConvertTo-UnixMs $script:Now))
            $run.Asked | Should -Be 0
            $script:Collector.GetField('Listings', $script:Statics).GetValue($null) | Should -Be $listings
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The queue lengths of the counters' {
    BeforeAll {
        $script:QueueColumns = @('\MSExchangeTransport Queues(_total)\Submission Queue Length', '\MSExchangeTransport Queues(_total)\Poison Queue Length', '\MSExchangeTransport Queues(_total)\Messages Queued For Delivery',
            '\MSExchangeTransport Queues(_total)\Internal Largest Delivery Queue Length', '\Processor(_Total)\% Processor Time')
        $script:QueueCells = { param($i) @("$($i % 5)", '0', "$(100 + $i)", '10', '20') }
        function Get-QueueSnapshot($Case) {
            ((Get-Sql $Case 'SELECT hour_ms, metric, source, n, sum, min, max, hex(hist) FROM queue_stat_hour ORDER BY 1,2,3') | ForEach-Object { $_ -join ',' }) -join ';'
            ((Get-Sql $Case 'SELECT bucket_ms, metric, source, n, sum, min, max FROM queue_stat_5m ORDER BY 1,2,3') | ForEach-Object { $_ -join ',' }) -join ';'
        }
    }

    It 'are the hourly and five-minute queue figures of the server, under the source of the counters, with the same metrics as the performance log' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Columns $script:QueueColumns -Cells $script:QueueCells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:QueueColumns -Cells $script:QueueCells)
            # the second file is the newest: it is read once a later collection has seen it unchanged
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'EDGE01' -Role 'Edge')
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'EDGE01' -Role 'Edge')
            $hour = ConvertTo-UnixMs $script:T0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM queue_stat_hour WHERE source <> 5;", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM queue_stat_5m WHERE source <> 5;", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(DISTINCT hour_ms) FROM queue_stat_hour;", $null) | Should -Be 2
            # submission queue (metric 3): the samples 0 1 2 3 4 repeated over 59 minutes
            $row = (Get-Sql $case "SELECT n, sum, min, max, hist IS NOT NULL FROM queue_stat_hour WHERE hour_ms = $hour AND metric = 3 AND source = 5")[0]
            [long]$row[0] | Should -Be 59
            [double]$row[1] | Should -Be 116
            [double]$row[2] | Should -Be 0
            [double]$row[3] | Should -Be 4
            [long]$row[4] | Should -Be 1
            # messages queued for delivery (metric 15), the total the queue views draw
            [double](Get-One $case "SELECT sum FROM queue_stat_hour WHERE hour_ms = $hour AND metric = 15 AND source = 5;") | Should -Be 7611
            [double](Get-One $case "SELECT max FROM queue_stat_hour WHERE hour_ms = $hour AND metric = 9 AND source = 5;") | Should -Be 10
            # twelve five-minute buckets in the hour, the last one with four samples
            [long](Get-One $case "SELECT COUNT(*) FROM queue_stat_5m WHERE bucket_ms >= $hour AND bucket_ms < $($hour + 3600000) AND metric = 3;") | Should -Be 12
            [long](Get-One $case "SELECT n FROM queue_stat_5m WHERE bucket_ms = $($hour + 11 * 300000) AND metric = 3;") | Should -Be 4
            # the queue lengths of the catalogue, and only them: twelve metrics of the performance log, seeded once
            @((Get-Sql $case "SELECT name FROM queue_metric WHERE id IN (2,3,6,7,8,9,10,11,12,13,14,15) ORDER BY id") | ForEach-Object { $_[0] }).Count | Should -Be 12
            (Get-One $case "SELECT name FROM queue_metric WHERE id = 15;") | Should -Be 'MessagesQueuedForDelivery'
            # the processor is not a queue length
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM queue_stat_hour WHERE metric NOT IN (2,3,6,7,8,9,10,11,12,13,14,15);", $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'are written once: a second collection, and a collection that was killed between two hours, leave the figures of a collection that read each hour once' {
        $rows = New-CounterRows -Start $script:T0 -Count 36 -Cells $script:QueueCells -StepSeconds 300
        $whole = New-Case
        $killed = New-Case
        $hook = $script:Collector.GetField('StepHook', $script:Statics)
        try {
            foreach ($case in $whole, $killed) {
                [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:QueueColumns -Rows $rows -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(181))
                [void](Add-Hour $case 2 $script:T0.AddHours(3) -Columns $script:QueueColumns -Cells $script:QueueCells)
            }
            [void](Invoke-CounterRun -Store $whole.Store -Root $whole.Runs -Now $script:Now -Role 'Edge')
            $snapshot = Get-QueueSnapshot $whole
            [void](Invoke-CounterRun -Store $whole.Store -Root $whole.Runs -Now $script:Now -Role 'Edge')
            (Get-QueueSnapshot $whole) | Should -Be $snapshot
            $seen = [Collections.Generic.List[string]]::new()
            $hook.SetValue($null, [Action[string]] { param($step) $seen.Add($step); if ($seen.Count -eq 1) { throw 'killed' } })
            { Invoke-CounterRun -Store $killed.Store -Root $killed.Runs -Now $script:Now -Role 'Edge' } | Should -Throw
            $hook.SetValue($null, $null)
            [long]$killed.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM queue_stat_hour;', $null) | Should -Be 1
            [void](Invoke-CounterRun -Store $killed.Store -Root $killed.Runs -Now $script:Now -Role 'Edge')
            (Get-QueueSnapshot $killed) | Should -Be $snapshot
            [long]$killed.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM queue_stat_hour;', $null) | Should -Be 3
        } finally { $hook.SetValue($null, $null); $whole.Store.Dispose(); $killed.Store.Dispose() }
    }

    It 'leave out the samples older than the retention of the queue history, and the five-minute figures older than the one of the detail' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Columns $script:QueueColumns -Cells $script:QueueCells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:QueueColumns -Cells $script:QueueCells)
            $cutoff = ConvertTo-UnixMs $script:T0.AddHours(1)
            $customise = { param($r) $r.QueueCutoffMs = $cutoff; $r.QueueDetailCutoffMs = $cutoff + 1800000 }.GetNewClosure()
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Role 'Edge' -Customise $customise)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Role 'Edge' -Customise $customise)
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM queue_stat_hour WHERE hour_ms < $cutoff;", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(DISTINCT hour_ms) FROM queue_stat_hour WHERE hour_ms >= $cutoff;", $null) | Should -Be 1
            [long]$case.Store.Scalar("SELECT MIN(bucket_ms) FROM queue_stat_5m;", $null) | Should -Be ($cutoff + 1800000)
            # the processor of the same hours is stored whole
            [long]$case.Store.Scalar("SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour WHERE counter = 14;", $null) | Should -Be 2
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The back pressure counter' {
    BeforeAll {
        $script:PressureColumns = @('\MSExchangeTransport ResourceThrottling(edgetransport)\Backpressure: Current Sustained Time in seconds', '\MSExchangeTransport ResourceThrottling(msexchangefrontendtransport)\Backpressure: Current Sustained Time in seconds',
            '\MSExchangeTransport ResourceThrottling(msexchangedelivery)\Backpressure: Current Sustained Time in seconds', '\MSExchangeTransport ResourceThrottling(msexchangesubmission)\Backpressure: Current Sustained Time in seconds', '\Processor(_Total)\% Processor Time')
    }

    It 'keeps the minutes of an hour in which it is above 0 and none of an hour in which it reads 0, and each process that gave a value, so that the one that gave none can be told' {
        $case = New-Case
        try {
            # Hour 1: every process reads 0 and the delivery process has no value (it is stopped). Hour 2: the transport process starts at 300 after twenty minutes at 0 and rises by one a second.
            $quiet = { param($i) @('0', '0', ' ', '0', '20') }
            $busy = { param($i) @($(if ($i -lt 20) { '0' } else { [string](300 + $i - 20) }), '0', ' ', '0', '20') }
            [void](Add-Hour $case 1 $script:T0 -Columns $script:PressureColumns -Cells $quiet)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:PressureColumns -Cells $busy)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Role 'Edge')
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Role 'Edge')
            $quietHour = ConvertTo-UnixMs $script:T0; $busyHour = ConvertTo-UnixMs $script:T0.AddHours(1)
            [double](Get-One $case "SELECT max FROM perf_stat_hour WHERE counter = 13 AND instance = 0 AND hour_ms = $quietHour;") | Should -Be 0
            [double](Get-One $case "SELECT max FROM perf_stat_hour WHERE counter = 13 AND instance = 0 AND hour_ms = $busyHour;") | Should -Be 338
            @((Get-Sql $case "SELECT i.name FROM perf_detail_hour d JOIN perf_instance i ON i.id = d.instance WHERE d.counter = 13 AND d.hour_ms = $quietHour ORDER BY i.name") | ForEach-Object { $_[0] }) | Should -Be @('edgetransport', 'msexchangefrontendtransport', 'msexchangesubmission')
            @((Get-Sql $case "SELECT i.name FROM perf_detail_hour d JOIN perf_instance i ON i.id = d.instance WHERE d.counter = 13 AND d.hour_ms = $busyHour ORDER BY i.name") | ForEach-Object { $_[0] }).Count | Should -Be 3
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_minute WHERE counter = 13 AND hour_ms = $quietHour;", $null) | Should -Be 0
            $minutes = @(Get-Sql $case "SELECT i.name FROM perf_minute m JOIN perf_instance i ON i.id = m.instance WHERE m.counter = 13 AND m.hour_ms = $busyHour")
            $minutes.Count | Should -Be 1
            $minutes[0][0] | Should -Be 'edgetransport'
        } finally { $case.Store.Dispose() }
    }
}

Describe 'What is kept of an instance' {
    It 'replaces control characters and characters outside ASCII, cuts a long name, and keeps only what the rule of the counter allows' {
        $case = New-Case
        try {
            $long = 'D' * 200
            $columns = @(
                ('\MSExchangeIS Store(DB' + [char]9 + [char]1 + [char]0xE9 + 'x)\RPC Average Latency'), "\MSExchangeIS Store($long)\RPC Average Latency", '\MSExchangeIS Store(_total)\RPC Average Latency',
                '\LogicalDisk(HarddiskVolume3)\% Free Space', '\LogicalDisk(_Total)\% Free Space', '\LogicalDisk(C:\mnt\vol)\% Free Space', '\Process(*)\Handle Count', '\Process(w3wp)\Working Set',
                '\.NET CLR Memory(w3wp#3)\% Time in GC', '\.NET CLR Memory(w3wp)\% Time in GC', '\.NET CLR Memory(powershell)\% Time in GC', '\MSExchange HttpProxy(owa;evil)\Proxy Requests/Sec')
            $cells = { param($i) @('10', '11', '12', '13', '14', '15', '16', '17', "$(5 + $i % 2)", '7', '8', '7') }
            [void](Add-Hour $case 1 $script:T0 -Columns $columns -Cells $cells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $columns -Cells $cells)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $names = @((Get-Sql $case 'SELECT name FROM perf_instance ORDER BY name') | ForEach-Object { $_[0] })
            $names | Should -Contain 'DB???x'
            @($names | Where-Object { $_.Length -gt 128 }).Count | Should -Be 0
            @($names | Where-Object { $_ -like ('D' * 128) }).Count | Should -Be 1
            $names | Should -Not -Contain 'C:\mnt\vol' -Because 'a disk is folded into the row of the server'
            $names | Should -Not -Contain 'w3wp'
            $names | Should -Not -Contain 'HarddiskVolume3'
            $names | Should -Not -Contain '_total'
            $names | Should -Not -Contain 'powershell'
            $names | Should -Not -Contain '*'
            $names | Should -Not -Contain 'owa;evil'
            foreach ($name in $names) { $name | Should -Match '^[ -~]+$' }
            # the two worker processes of IIS are one series: the larger of the two values of a sample; a process that is not in the list is not read
            [double](Get-One $case "SELECT max FROM perf_stat_hour WHERE counter = 21;") | Should -Be 7
            [long](Get-One $case "SELECT n FROM perf_stat_hour WHERE counter = 21 AND hour_ms = $(ConvertTo-UnixMs $script:T0);") | Should -Be 59
            # only the disk that the rule keeps is in the row of the server, and an instance that the rule refuses makes no row at all
            [long](Get-One $case "SELECT n FROM perf_stat_hour WHERE counter = 18 AND hour_ms = $(ConvertTo-UnixMs $script:T0);") | Should -Be 59
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 29;', $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'refuses a value that is not a number, not finite or outside the range of its counter, and counts it' {
        $case = New-Case
        try {
            $values = '-1', '1e999', 'NaN', 'Infinity', 'abc', '1,5', '101.5', ('1' * 41)
            $cells = { param($i) @('3', $values[$i % $values.Count], '6000', '55', '10', '4', '2', '9') }
            [void](Add-Hour $case 1 $script:T0 -Cells $cells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Cells $cells)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 14;', $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT n FROM perf_stat_hour WHERE counter = 1;', $null) | Should -Be 59
            (Get-Sql $case "SELECT noise FROM source_file WHERE path LIKE '%000001%'")[0][0] | Should -BeGreaterThan 50
        } finally { $case.Store.Dispose() }
    }

    It 'reads a number written with a point under a French culture, and refuses a comma' {
        $case = New-Case
        try {
            $cells = { param($i) @('1', '12.5', '6000.25', '55', '10', '4', '2', '9') }
            [void](Add-Hour $case 1 $script:T0 -Cells $cells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Cells $cells)
            [Threading.Thread]::CurrentThread.CurrentCulture.Name | Should -Be 'fr-FR'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [double](Get-One $case 'SELECT max FROM perf_stat_hour WHERE counter = 14;') | Should -Be 12.5
            [double](Get-One $case 'SELECT max FROM perf_stat_hour WHERE counter = 16;') | Should -Be 6000.25
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The caps' {
    It 'reads at most the rows of a file, says which cap, and does not read the file again' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxRowsPerFile = 10 }
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE counter = 1 AND hour_ms = $(ConvertTo-UnixMs $script:T0);", $null) | Should -Be 10
            ($run.Messages -join "`n") | Should -BeLike '*cap: rows*'
            @($run.Messages | Where-Object { $_ -like '*cap: rows*' }).Count | Should -Be 1
            $opened = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxRowsPerFile = 10 })
            $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null) | Should -Be $opened
        } finally { $case.Store.Dispose() }
    }

    It 'skips the bytes of a file beyond the cap of the file' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxFileBytes = 2000 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: file bytes*'
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE counter = 1 AND hour_ms = $(ConvertTo-UnixMs $script:T0);", $null) | Should -BeLessThan 59
        } finally { $case.Store.Dispose() }
    }

    It 'refuses a line that is longer than the cap and goes on with the next one' {
        $case = New-Case
        try {
            $rows = @(New-CounterRows -Start $script:T0 -Count 20 -Cells $script:Cells)
            $rows[5].Cells = @('1', '2', '3', '4', '5', '6', '7', ('9' * 200))
            [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(21))
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxLineBytes = 190 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: line bytes*'
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE counter = 1 AND hour_ms = $(ConvertTo-UnixMs $script:T0);", $null) | Should -Be 19
        } finally { $case.Store.Dispose() }
    }

    It 'does not read a file whose header is longer than the cap, nor a file that is not a counter file, and does not try again' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Count 5)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Count 5)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxHeaderBytes = 100 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: header bytes*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            $opened = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null) | Should -Be $opened
        } finally { $case.Store.Dispose() }
        $other = New-Case
        try {
            [void](Add-Hour $other 1 $script:T0 -Count 5 -Extra @{ FirstField = 'Date and time' })
            [void](Add-Hour $other 2 $script:T0.AddHours(1) -Count 5 -Extra @{ FirstField = 'Date and time' })
            $run = Invoke-CounterRun -Store $other.Store -Root $other.Runs -Now $script:Now
            ($run.Messages -join "`n") | Should -BeLike '*not a performance counter file*'
            [long]$other.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
        } finally { $other.Store.Dispose() }
    }

    It 'reads a very wide file: the columns beyond the cap are ignored, with one warning' {
        $case = New-Case
        try {
            $wide = [string[]]@($script:Columns[0..2]) + @(1..5000 | ForEach-Object { "\P($_)\H" }) + '\Memory\% Committed Bytes In Use'
            $cells = { param($i) @('1', '12', '6000') + @(1..5000 | ForEach-Object { '1' }) + '30' }
            [void](Add-Hour $case 1 $script:T0 -Columns $wide -Cells $cells -Count 3)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $wide -Cells $cells -Count 3)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            ($run.Messages -join "`n") | Should -BeLike '*cap: columns*'
            @($run.Messages | Where-Object { $_ -like '*cap: columns*' }).Count | Should -Be 1
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 17;', $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT n FROM perf_stat_hour WHERE counter = 16;', $null) | Should -Be 3
        } finally { $case.Store.Dispose() }
    }

    It 'keeps the instances up to the cap of a counter, of a server and of a file, in the order of the header' {
        $case = New-Case
        try {
            $columns = @(1..6 | ForEach-Object { "\MSExchangeIS Store(DB0$_)\RPC Average Latency" }) + @(1..4 | ForEach-Object { "\MSExchange Replication(DB0$_)\CopyQueueLength" })
            $cells = { param($i) @(1..10 | ForEach-Object { "$_" }) }
            [void](Add-Hour $case 1 $script:T0 -Columns $columns -Cells $cells -Count 5)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $columns -Cells $cells -Count 5)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxInstancesPerCounter = 3 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: instances*'
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_detail_hour WHERE counter = 37;", $null) | Should -Be 3
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_detail_hour WHERE counter = 45;", $null) | Should -Be 3
        } finally { $case.Store.Dispose() }
        $server = New-Case
        try {
            $columns = @(1..6 | ForEach-Object { "\MSExchangeIS Store(DB0$_)\RPC Average Latency" })
            [void](Add-Hour $server 1 $script:T0 -Columns $columns -Cells { param($i) @(1..6 | ForEach-Object { "$_" }) } -Count 5)
            [void](Add-Hour $server 2 $script:T0.AddHours(1) -Columns $columns -Cells { param($i) @(1..6 | ForEach-Object { "$_" }) } -Count 5)
            $run = Invoke-CounterRun -Store $server.Store -Root $server.Runs -Now $script:Now -Limits { param($l) $l.MaxInstancesPerServer = 2 }
            [long]$server.Store.Scalar('SELECT COUNT(*) FROM perf_instance;', $null) | Should -Be 2
        } finally { $server.Store.Dispose() }
        $series = New-Case
        try {
            [void](Add-Hour $series 1 $script:T0 -Count 5)
            [void](Add-Hour $series 2 $script:T0.AddHours(1) -Count 5)
            $run = Invoke-CounterRun -Store $series.Store -Root $series.Runs -Now $script:Now -Limits { param($l) $l.MaxSeriesPerFile = 3 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: series*'
            [long]$series.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = ' + (ConvertTo-UnixMs $script:T0) + ';', $null) | Should -Be 3
        } finally { $series.Store.Dispose() }
    }

    It 'reads only the newest files of a server when there are more than the cap, and lists only so many folders' {
        $case = New-Case
        try {
            1..5 | ForEach-Object { [void](Add-Hour $case $_ $script:T0.AddHours($_ - 1) -Count 5) }
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxFilesPerServer = 2 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: files per collection*'
            $run.Servers[0].FilesRead | Should -Be 2
            [long]$case.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -Be 1
        } finally { $case.Store.Dispose() }
        $listed = New-Case
        try {
            1..5 | ForEach-Object { [void](Add-Hour $listed $_ $script:T0.AddHours($_ - 1) -Count 5) }
            $run = Invoke-CounterRun -Store $listed.Store -Root $listed.Runs -Now $script:Now -Limits { param($l) $l.MaxFoldersListed = 2 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: folders listed*'
            $run.Servers[0].FilesRead | Should -BeLessOrEqual 2
        } finally { $listed.Store.Dispose() }
    }

    It 'waits for the next collection when the bytes of a server or the time allowance are used up, and reads them then' {
        $case = New-Case
        try {
            1..3 | ForEach-Object { [void](Add-Hour $case $_ $script:T0.AddHours($_ - 1) -Count 5) }
            $bytes = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxServerBytes = 1 }
            ($bytes.Messages -join "`n") | Should -BeLike '*cap: bytes per collection*'
            $bytes.Servers[0].FilesRead | Should -Be 1
            $late = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxRunSeconds = -1 }
            $late.TimeUp | Should -BeTrue
            $late.Servers[0].FilesRead | Should -Be 0
            $rest = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            # the third run is the newest and is not applied before it is closed
            [long]$case.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -Be 2
        } finally { $case.Store.Dispose() }
    }

    It 'stores no new instance name once the dictionary is full or a server adds too many in one collection' {
        $case = New-Case
        try {
            $columns = @(1..6 | ForEach-Object { "\MSExchangeIS Store(DB0$_)\RPC Average Latency" })
            $cells = { param($i) @(1..6 | ForEach-Object { "$_" }) }
            [void](Add-Hour $case 1 $script:T0 -Columns $columns -Cells $cells -Count 5)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $columns -Cells $cells -Count 5)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxNewInstanceNamesPerServer = 2 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: new instance names*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_instance;', $null) | Should -Be 2
        } finally { $case.Store.Dispose() }
        $full = New-Case
        try {
            $columns = @(1..6 | ForEach-Object { "\MSExchangeIS Store(DB0$_)\RPC Average Latency" })
            $cells = { param($i) @(1..6 | ForEach-Object { "$_" }) }
            [void](Add-Hour $full 1 $script:T0 -Columns $columns -Cells $cells -Count 5)
            [void](Add-Hour $full 2 $script:T0.AddHours(1) -Columns $columns -Cells $cells -Count 5)
            $run = Invoke-CounterRun -Store $full.Store -Root $full.Runs -Now $script:Now -Limits { param($l) $l.MaxInstanceNames = 3 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: instance names*'
            [long]$full.Store.Scalar('SELECT COUNT(*) FROM perf_instance;', $null) | Should -Be 3
        } finally { $full.Store.Dispose() }
    }
}

Describe 'Databases, thresholds and the minutes of an hour' {
    BeforeAll {
        $script:Databases = @(1..8 | ForEach-Object { "\MSExchangeIS Store(DB0$_)\RPC Average Latency" })
        # latencies: the first two over the threshold of 50 ms, DB03 near it, the others low
        $script:Latency = @(80, 60, 45, 5, 4, 3, 2, 1)
    }

    It 'keeps for an hour the databases over their threshold and the five worst, with a summary of all of them' {
        $case = New-Case
        try {
            $latency = $script:Latency
            [void](Add-Hour $case 1 $script:T0 -Columns $script:Databases -Cells { param($i) @($latency | ForEach-Object { "$_" }) })
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:Databases -Cells { param($i) @($latency | ForEach-Object { "$_" }) })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $hour = ConvertTo-UnixMs $script:T0
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $hour AND counter = 37 AND instance = 0;", $null) | Should -Be (8 * 59)
            [double](Get-One $case "SELECT max FROM perf_stat_hour WHERE hour_ms = $hour AND counter = 37 AND instance = 0;") | Should -Be 80
            $detail = @((Get-Sql $case "SELECT p.name FROM perf_detail_hour d JOIN perf_instance p ON p.id = d.instance WHERE d.hour_ms = $hour AND d.counter = 37 ORDER BY d.max DESC") | ForEach-Object { $_[0] })
            $detail | Should -Be @('DB01', 'DB02', 'DB03', 'DB04', 'DB05')
        } finally { $case.Store.Dispose() }
    }

    It 'keeps the databases that are over a threshold even when they are more than five' {
        $case = New-Case
        try {
            $cells = { param($i) @(1..8 | ForEach-Object { '70' }) }
            [void](Add-Hour $case 1 $script:T0 -Columns $script:Databases -Cells $cells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:Databases -Cells $cells)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_detail_hour WHERE counter = 37 AND hour_ms = ' + (ConvertTo-UnixMs $script:T0) + ';', $null) | Should -Be 8
        } finally { $case.Store.Dispose() }
    }

    It 'reads no database counter when the switch of the databases is off' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Databases $false)
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter IN (37,38,39,40,45,46);', $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_detail_hour;', $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_instance WHERE name LIKE 'DB%';", $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 1;', $null) | Should -BeGreaterThan 0
        } finally { $case.Store.Dispose() }
    }

    It 'keeps the 60 samples of the hour of a series near or over its threshold, and only those' {
        $case = New-Case
        try {
            $latency = $script:Latency
            [void](Add-Hour $case 1 $script:T0 -Columns $script:Databases -Cells { param($i) @($latency | ForEach-Object { "$_" }) })
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:Databases -Cells { param($i) @($latency | ForEach-Object { "$_" }) })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $rows = Get-Sql $case "SELECT p.name, length(m.samples), m.samples FROM perf_minute m JOIN perf_instance p ON p.id = m.instance WHERE m.hour_ms = $(ConvertTo-UnixMs $script:T0) ORDER BY p.name"
            @($rows | ForEach-Object { $_[0] }) | Should -Be @('DB01', 'DB02', 'DB03')
            [long]$rows[0][1] | Should -Be 240
            [BitConverter]::ToSingle([byte[]]$rows[0][2], 0) | Should -Be 80
            # a minute without a row has no sample: not a zero (this file has 59 rows)
            [float]::IsNaN([BitConverter]::ToSingle([byte[]]$rows[0][2], 59 * 4)) | Should -BeTrue
        } finally { $case.Store.Dispose() }
    }

    It 'keeps at most the minutes of an hour and a day that the caps allow' {
        $case = New-Case
        try {
            $cells = { param($i) @(1..8 | ForEach-Object { '70' }) }
            [void](Add-Hour $case 1 $script:T0 -Columns $script:Databases -Cells $cells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:Databases -Cells $cells)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Limits { param($l) $l.MaxMinuteRowsPerHour = 3 }
            ($run.Messages -join "`n") | Should -BeLike '*cap: minute rows*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_minute;', $null) | Should -Be 3
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The instances that the Health view does not show are folded into one row for the server' {
    BeforeAll {
        # Cells are given in the order of the columns. Every hour is the same, so that the figures can be counted by hand.
        $script:Folded = @(
            @('\MSExchange HttpProxy(owa)\Proxy Requests/Sec', 3), @('\MSExchange HttpProxy(ews)\Proxy Requests/Sec', 5),
            @('\MSExchange HttpProxy(owa)\Average ClientAccess Server Processing Latency', 10), @('\MSExchange HttpProxy(ews)\Average ClientAccess Server Processing Latency', 30),
            @('\LogicalDisk(C:)\% Free Space', 40), @('\LogicalDisk(D:)\% Free Space', 60),
            @('\MSExchangeTransport ResourceThrottling(edgetransport)\Backpressure: Current Sustained Time in seconds', 120),
            @('\MSExchangeTransport ResourceThrottling(msexchangedelivery)\Backpressure: Current Sustained Time in seconds', 300),
            @('\MSExchangeIS Store(DB01)\RPC Operations/sec', 2), @('\MSExchangeIS Store(DB02)\RPC Operations/sec', 5),
            @('\MSExchangeIS Store(DB01)\RPC Average Latency', 10), @('\MSExchangeIS Store(DB02)\RPC Average Latency', 20),
            @('\Netlogon(_Total)\Semaphore Waiters', 3), @('\Netlogon(corp.contoso.test)\Semaphore Waiters', 99),
            @('\MSExchange ADAccess Domain Controllers(dc01.contoso.test)\LDAP Search Time', 60), @('\MSExchange ADAccess Domain Controllers(dc02.contoso.test)\LDAP Search Time', 5)
        )
        $script:FoldedColumns = [string[]]($script:Folded | ForEach-Object { $_[0] })
        $script:FoldedCells = { param($i) @($script:Folded | ForEach-Object { [string]$_[1] }) }
        $script:Stat = { param($case, $counter, $column) [double](Get-One $case "SELECT $column FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = $counter AND instance = 0") }
    }

    It 'stores one row for each counter, server and hour, and no row for an instance that the view does not show' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            $hour = ConvertTo-UnixMs $script:T0
            (Get-Sql $case "SELECT counter, COUNT(*) FROM perf_stat_hour WHERE hour_ms = $hour GROUP BY counter HAVING COUNT(*) > 1").Count | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $hour AND instance <> 0;", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $hour;", $null) | Should -Be 8
        } finally { $case.Store.Dispose() }
    }

    It 'adds the instances of a count or a rate at each sample, and pools the samples of a latency or a percentage' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            # requests a second of two protocols: the total of each sample, 3 + 5
            (& $script:Stat $case 29 'n') | Should -Be 59
            (& $script:Stat $case 29 'sum') | Should -Be (59 * 8)
            (& $script:Stat $case 29 'min') | Should -Be 8
            (& $script:Stat $case 29 'max') | Should -Be 8
            # latency of two protocols: every sample of each counts, the average stays an average
            (& $script:Stat $case 27 'n') | Should -Be 118
            ((& $script:Stat $case 27 'sum') / (& $script:Stat $case 27 'n')) | Should -Be 20
            (& $script:Stat $case 27 'min') | Should -Be 10
            (& $script:Stat $case 27 'max') | Should -Be 30
            # free space of two disks
            (& $script:Stat $case 18 'n') | Should -Be 118
            (& $script:Stat $case 18 'min') | Should -Be 40
            (& $script:Stat $case 18 'max') | Should -Be 60
            # operations a second of two databases are added, their latency is pooled
            (& $script:Stat $case 38 'sum') | Should -Be (59 * 7)
            (& $script:Stat $case 37 'n') | Should -Be 118
            (& $script:Stat $case 37 'max') | Should -Be 20
            # LDAP search time of two controllers: the worst of them is the figure that is judged
            (& $script:Stat $case 42 'n') | Should -Be 118
            (& $script:Stat $case 42 'max') | Should -Be 60
        } finally { $case.Store.Dispose() }
    }

    It 'takes the worst of the processes for the sustained back pressure, and the series of the server itself when the counter has one' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            (& $script:Stat $case 13 'n') | Should -Be 59
            (& $script:Stat $case 13 'min') | Should -Be 300
            (& $script:Stat $case 13 'max') | Should -Be 300
            # Netlogon: the _Total instance is the server; the channel is not added to it
            (& $script:Stat $case 43 'n') | Should -Be 59
            (& $script:Stat $case 43 'max') | Should -Be 3
        } finally { $case.Store.Dispose() }
    }

    It 'keeps the detail of the databases that the view reads (37, 39, 40, 45) and of the back pressure processes (13), and none for the others (38, 46); the minutes keep their instance' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0 -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $script:FoldedColumns -Cells $script:FoldedCells)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $hour = ConvertTo-UnixMs $script:T0
            @((Get-Sql $case "SELECT DISTINCT counter FROM perf_detail_hour WHERE hour_ms = $hour ORDER BY counter") | ForEach-Object { [int]$_[0] }) | Should -Be @(13, 37)
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_detail_hour WHERE hour_ms = $hour AND counter = 37;", $null) | Should -Be 2
            $minutes = @((Get-Sql $case "SELECT m.counter, p.name FROM perf_minute m JOIN perf_instance p ON p.id = m.instance WHERE m.hour_ms = $hour ORDER BY m.counter, p.name") | ForEach-Object { '{0}:{1}' -f $_[0], $_[1] })
            $minutes | Should -Contain '42:dc01.contoso.test'
        } finally { $case.Store.Dispose() }
    }
}

Describe 'Roles' {
    It 'reads no Exchange counter of an Edge Transport server and does not say that it started before Exchange' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Role 'Edge'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter > 21;', $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter <= 21;', $null) | Should -BeGreaterThan 0
            $run.Servers[0].ExchangeMissing | Should -BeFalse
        } finally { $case.Store.Dispose() }
    }

    It 'says that a run of a mailbox server started before Exchange when it has no Exchange column, and keeps the machine counters' {
        $case = New-Case
        try {
            $columns = $script:Columns[0..3]
            [void](Add-Hour $case 1 $script:T0 -Columns $columns -Cells { param($i) @('1', '2', '3', '4') })
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Columns $columns -Cells { param($i) @('1', '2', '3', '4') })
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            $run.Servers[0].ExchangeMissing | Should -BeTrue
            ($run.Messages -join "`n") | Should -BeLike '*started before Exchange*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter = 14;', $null) | Should -Be 1
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The folder' {
    It 'warns once for a folder that does not exist and does not change what is stored' {
        $case = New-Case
        try {
            $run = Invoke-CounterRun -Store $case.Store -Root (Join-Path $case.Dir 'nothing') -Now $script:Now
            $run.Servers[0].FolderFound | Should -BeFalse
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 1
            $run.Warnings | Should -Be 1
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'does not follow a folder of the runs that is a junction, nor a run folder that is one' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $link = Join-Path $case.Dir 'link'
            try { [void](New-Item -ItemType Junction -Path $link -Target $case.Runs -ErrorAction Stop) } catch { Set-ItResult -Skipped -Because 'a junction cannot be created here'; return }
            $run = Invoke-CounterRun -Store $case.Store -Root $link -Now $script:Now
            $run.Servers[0].Refused | Should -BeTrue
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            # a run folder that is a junction: skipped, the others are read
            $other = Join-Path $case.Dir 'runs2'
            [void][IO.Directory]::CreateDirectory($other)
            [void](New-Item -ItemType Junction -Path (Join-Path $other ($script:Run -f 1)) -Target (Join-Path $case.Runs ($script:Run -f 1)))
            Copy-Item -LiteralPath (Join-Path $case.Runs ($script:Run -f 2)) -Destination $other -Recurse
            $second = Invoke-CounterRun -Store $case.Store -Root $other -Now $script:Now
            ($second.Messages -join "`n") | Should -BeLike '*link that is not accepted*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -BeLessOrEqual 1
        } finally { $case.Store.Dispose() }
    }

    It 'builds the folder of a server from its configured name and the constant root, and refuses a name that is not a server name' {
        [ExchangeLogReport.CounterSetNames]::ShareRoot('EXCH01') | Should -BeExactly '\\EXCH01\ADMIN$\Logs\ExchangeLogReport'
        [ExchangeLogReport.CounterSetNames]::ShareRoot('exch01.contoso.test') | Should -BeExactly '\\exch01.contoso.test\ADMIN$\Logs\ExchangeLogReport'
        foreach ($name in '', $null, '..\x', 'a\b', 'a/b', 'a b', '.x', '-x', 'x:y', ('a' * 256), 'x$') { [ExchangeLogReport.CounterSetNames]::ShareRoot($name) | Should -BeNullOrEmpty -Because "'$name'" }
        $request = [ExchangeLogReport.CounterRequest]::new()
        $request.Server = '..\evil'
        $case = New-Case
        try {
            $run = [ExchangeLogReport.CounterCollector]::Collect($case.Store, @($request), (ConvertTo-UnixMs $script:Now))
            $run.Servers[0].Refused | Should -BeTrue
            $run.Servers[0].FolderFound | Should -BeFalse
        } finally { $case.Store.Dispose() }
    }

    It 'reads a run folder only under the name Windows gives it, and the file only under the constant name' {
        foreach ($name in 'EXCH01_20261202-000001', 'A_20261202-000099', 'srv-1.x_20261231-123456') { [ExchangeLogReport.CounterSetNames]::IsRunFolderName($name) | Should -BeTrue -Because $name }
        foreach ($name in 'EXCH01', '_20261202-000001', 'EXCH01_20261202_000001', 'EXCH01_2026120-000001', 'EXCH01_20261202-00000a', 'EX CH_20261202-000001', '..', 'EXCH01_20261202-0000011') { [ExchangeLogReport.CounterSetNames]::IsRunFolderName($name) | Should -BeFalse -Because $name }
        [ExchangeLogReport.CounterSetNames]::FileName | Should -BeExactly 'counters.csv'
        [ExchangeLogReport.CounterSetNames]::RootRelative | Should -BeExactly 'Logs\ExchangeLogReport'
    }
}

Describe 'Servers' {
    It 'reads several servers and a server that fails does not stop the others' {
        $one = New-Case
        $two = New-Case
        try {
            [void](Add-Hour $one 1 $script:T0)
            [void](Add-Hour $one 2 $script:T0.AddHours(1))
            $requests = foreach ($pair in @(@('SRV1', $one.Runs), @('SRV2', (Join-Path $two.Dir 'missing')))) {
                $r = [ExchangeLogReport.CounterRequest]::new(); $r.Server = $pair[0]; $r.RootForTests = $pair[1]; $r
            }
            $run = [ExchangeLogReport.CounterCollector]::Collect($one.Store, @($requests), (ConvertTo-UnixMs $script:Now))
            $run.Servers.Count | Should -Be 2
            @($run.Servers | Where-Object FolderFound).Count | Should -Be 1
            [long]$one.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE server = 'SRV1';", $null) | Should -BeGreaterThan 0
            ($run.Messages -join "`n") | Should -BeLike '*SRV2*no counter folder*'
        } finally { $one.Store.Dispose(); $two.Store.Dispose() }
    }
}

Describe 'The messages of a collection' {
    It 'tells a counter folder that does not exist, with a warning that points to the commands, from one that holds no run yet, which is information' {
        $case = New-Case
        try {
            $missing = Invoke-CounterRun -Store $case.Store -Root (Join-Path $case.Dir 'nothing') -Now $script:Now
            $warnings = @($missing.Messages | Where-Object { $_ -like 'WARN*' })
            $warnings.Count | Should -Be 1
            $warnings[0] | Should -BeLike '*no counter folder (*): nothing to read. The source is on and the collector set is not created or not running on this server, or it was created less than an hour ago and has not started yet*-Mode Status -CounterSetCommands*'
            [void][IO.Directory]::CreateDirectory($case.Runs)
            $empty = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            @($empty.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            $empty.Warnings | Should -Be 0
            $empty.Servers[0].FolderFound | Should -BeTrue
            @($empty.Messages | Where-Object { $_ -like 'INFO*Counters EXCH01: the counter folder holds no run yet: the collector set starts its first run at the next full hour of the server.' }).Count | Should -Be 1
            ($empty.Messages -join "`n") | Should -BeLike '*0 file(s) read, 0 hour(s) stored, 0 value(s), no measurement yet.*'
            [void](Add-Hour $case 1 $script:T0)
            $started = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            ($started.Messages -join "`n") | Should -Not -BeLike '*holds no run yet*'
        } finally { $case.Store.Dispose() }
    }

    It 'gives the age of the newest sample that is stored, and no measurement yet while no hour is stored, never the age of the run in progress' {
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            $open = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            ($open.Messages -join "`n") | Should -BeLike '*1 file(s) read, 0 hour(s) stored, 0 value(s), no measurement yet.*'
            ($open.Messages -join "`n") | Should -Not -BeLike '*min old*'
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $second = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            ($second.Messages -join "`n") | Should -BeLike '*1 hour(s) stored*newest stored sample 182 min old.*'
            $third = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            ($third.Messages -join "`n") | Should -BeLike '*1 hour(s) stored*newest stored sample 122 min old.*'
            $later = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddMinutes(30)
            ($later.Messages -join "`n") | Should -BeLike '*0 hour(s) stored*newest stored sample 152 min old.*'
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The hourly rows and the days' {
    It 'adds the hourly rows to their day before the retention removes them, once, even when a day is cut in two' {
        $case = New-Case
        try {
            $day = ConvertTo-UnixMs ([datetime]'2026-06-01T00:00:00')
            foreach ($h in 0..23) {
                $case.Store.Exec("INSERT INTO perf_stat_hour(hour_ms,server,counter,instance,n,sum,min,max) VALUES($($day + $h * 3600000),'SRV1',1,0,60,$(60 * ($h + 1)),$h,$($h + 10));")
            }
            $case.Store.Exec("INSERT INTO perf_stat_hour(hour_ms,server,counter,instance,n,sum,min,max) VALUES($($day + 30 * 3600000),'SRV1',1,0,60,600,1,9);")
            $future = ConvertTo-UnixMs ([datetime]'2026-12-01T00:00:00')
            # the cutoff falls in the middle of the day: the hours before it go, the others stay
            $cut = $day + 12 * 3600000
            $null = $case.Store.Purge($cut, '2000-01-01', $future, $future, $future - 400L * 86400000L)
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 13
            $row = Get-Sql $case 'SELECT n, sum, min, max FROM perf_stat_day'
            @($row).Count | Should -Be 1
            [long]$row[0][0] | Should -Be (12 * 60)
            [double]$row[0][1] | Should -Be (60 * (12 * 13 / 2))
            [double]$row[0][2] | Should -Be 0
            [double]$row[0][3] | Should -Be 21
            # the rest of the day goes later: it joins the same day, and the first hours are not counted again
            $null = $case.Store.Purge($day + 48 * 3600000, '2000-01-01', $future, $future, $future - 400L * 86400000L)
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            $total = Get-Sql $case 'SELECT SUM(n), SUM(sum), MAX(max) FROM perf_stat_day'
            [long]$total[0][0] | Should -Be (25 * 60)
            [double]$total[0][1] | Should -Be (60 * (24 * 25 / 2) + 600)
            [double]$total[0][2] | Should -Be 33
            $null = $case.Store.Purge($day + 48 * 3600000, '2000-01-01', $future, $future, $future - 400L * 86400000L)
            [long](Get-Sql $case 'SELECT SUM(n) FROM perf_stat_day')[0][0] | Should -Be (25 * 60)
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The shape of the file' {
    BeforeAll {
        $script:Tables = [ExchangeLogReport.CounterSetNames].Assembly.GetType('ExchangeLogReport.CounterNameTables')
        $script:Guard = [ExchangeLogReport.CounterSetNames].Assembly.GetType('ExchangeLogReport.CounterFolderGuard')
        $script:Instance = [Reflection.BindingFlags]'NonPublic,Static,Public'
        function Get-Counted([string]$Name) { $script:Tables.GetField($Name, $script:Instance).GetValue($null) }
        function Reset-Caches { $script:Tables.GetMethod('Forget', $script:Instance).Invoke($null, @()); $script:Guard.GetMethod('Forget', $script:Instance).Invoke($null, @()) }
        # the English table and the French one of a server, as small synthetic tables (the indexes are the ones of these files only)
        function New-Tables([object]$Case, [switch]$German) {
            $e9 = [string][char]0xE9; $e8 = [string][char]0xE8; $q = [string][char]0x92; $bad = [string][char]0xFFFD
            $folder = Join-Path $Case.Dir 'tables'
            $english = [ordered]@{
                1 = '1847'; 2 = 'System'; 4 = 'Memory'; 6 = '% Processor Time'; 10 = 'File Read Operations/sec'; 44 = 'Available MBytes'; 236 = 'LogicalDisk'; 238 = 'Processor'; 408 = '% Free Space'
                1130 = 'Processor Queue Length'; 2001 = 'MSExchange ADAccess Domain Controllers'; 2002 = 'LDAP Read Time'; 2003 = 'MSExchange Database ==> Instances'
                2004 = 'I/O Database Reads (Attached) Average Latency'; 2005 = 'MSExchange OWA'; 2006 = 'MSExchange ActiveSync'; 2007 = 'Requests/sec'; 2008 = 'Average Request Time'
                2012 = 'MSExchangeIS Store'; 2013 = 'RPC Average Latency'
            }
            $french = [ordered]@{
                1 = '1847'; 2 = "Syst${e8}me"; 4 = "M${e9}moire"; 6 = '% de temps du processeur'; 10 = "Op${e9}rations de lecture"; 44 = 'Mo disponibles'; 236 = 'Volume logique'; 238 = 'Processeur'
                408 = "% d${q}espace disponible"; 1130 = 'Taille de la file du processeur'; 2001 = "Contr${bad}leurs AD MSExchange"; 2002 = "Dur${bad}e LDAP lecture"
                2003 = "Base MSExchange ==> Instances"; 2004 = "Latence lecture base (associ${e9}e)"; 2005 = 'Objet X'; 2006 = 'Objet X'
                2007 = 'Demandes/s'; 2008 = 'Duree'; 2012 = 'MSExchangeIS Store'; 2013 = 'Duree'
            }
            [void](New-NameTable -Folder $folder -File 'perfc009.dat' -Pairs $english)
            [void](New-NameTable -Folder $folder -File 'perfc00C.dat' -Pairs $french)
            if ($German) {
                [void](New-NameTable -Folder $folder -File 'perfc407.dat' -Pairs ([ordered]@{ 1 = '1847'; 4 = 'Arbeitsspeicher'; 6 = '% Prozessorzeit'; 44 = 'Verfuegbare MB'; 238 = 'Prozessor' }))
            }
            return $folder
        }
        # a header of a server in French: names in the language of the server, a damaged letter, the zone with a comma, the description with quotes that are not doubled
        function Get-FrenchColumns {
            $e9 = [string][char]0xE9; $e8 = [string][char]0xE8; $q = [string][char]0x92
            @(
                '\Processeur(_Total)\% de temps du processeur', "\M${e9}moire\Mo disponibles", "\Syst${e8}me\Taille de la file du processeur", "\Volume logique(C:)\% d${q}espace disponible",
                "\Volume logique(_Total)\% d${q}espace disponible", '\Contr?leurs AD MSExchange(dc01.contoso.test)\Dur?e LDAP lecture', '\MSExchangeIS Store(db1)\RPC Average Latency',
                "\Base MSExchange ==> Instances(Information Store - DB1/_Total)\Latence lecture base (associ${e9}e)",
                "\Base MSExchange ==> Instances(msexchangerepl/DB1?EXCH01_PassiveInBlockMode)\Latence lecture base (associ${e9}e)",
                "\Ouverture de session(_Total)\Attente de s${e9}maphore", '\Objet X\Demandes/s', '\Objet X\Duree', "\Inconnu${e9}\Autre"
            )
        }
        $script:FrenchCells = { param($i) @('10', '6000', '2', '55', '66', '12', '7', '5', '99', '3', '8', '9', '1') }
        $script:Description = 'set, with a comma and "quoted" words'
        function Add-FrenchHour([object]$Case, [int]$Number, [datetime]$Start, [int]$Count = 60) {
            $rows = New-CounterRows -Start $Start -Count $Count -Cells $script:FrenchCells
            New-CounterFile -Root $Case.Runs -Run ($script:Run -f $Number) -Columns (Get-FrenchColumns) -Rows $rows -Offset -60 -Zone 'Zone one, zone two' -Description $script:Description
        }
        function Get-Counters([object]$Case) { @((Get-Sql $Case 'SELECT DISTINCT counter FROM perf_stat_hour ORDER BY counter') | ForEach-Object { [int]$_[0] }) }
        # a run whose header holds only the columns given (in the language of the server), written in the zone and with the description of the French fixtures
        function Add-LocalFile([object]$Case, [int]$Number, [datetime]$Start, [string[]]$Columns, [scriptblock]$Cells, [int]$Count = 30) {
            $rows = New-CounterRows -Start $Start -Count $Count -Cells $Cells
            New-CounterFile -Root $Case.Runs -Run ($script:Run -f $Number) -Columns $Columns -Rows $rows -Offset -60 -Zone 'Zone one, zone two' -Description $script:Description
        }
        # the state of each file of a case, by the name of its run folder
        function Get-Fields([object]$Case) {
            $states = @{}
            foreach ($row in (Get-Sql $Case 'SELECT s.path, COALESCE(d.text, s.fields) FROM source_file s LEFT JOIN source_fields d ON d.id = s.fields_id ORDER BY s.path')) {
                $states[[IO.Path]::GetFileName([IO.Path]::GetDirectoryName([string]$row[0]))] = [string]$row[1]
            }
            $states
        }
        # the English table and the tables of two languages of a server with the object and the counters of the queues, for the tests of the choice of the language and of what a table may say
        function New-QueueTables([object]$Case, [System.Collections.IDictionary]$Languages) {
            $folder = Join-Path $Case.Dir 'tables'
            [void](New-NameTable -Folder $folder -File 'perfc009.dat' -Pairs ([ordered]@{ 1 = '1847'; 300 = 'MSExchangeTransport Queues'; 301 = 'Submission Queue Length'; 302 = 'Poison Queue Length'; 400 = 'Memory'; 401 = 'Available MBytes' }))
            foreach ($file in $Languages.Keys) { [void](New-NameTable -Folder $folder -File $file -Pairs $Languages[$file]) }
            $folder
        }
        $script:QueueColumns = @('\Files MSX(_total)\Longueur', '\Files MSX(_total)\Autre')
        $script:QueueCells = { param($i) @('3', '4') }
        $script:TrustedOwner = 'O:S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464D:P(A;;FA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(A;;FRFX;;;SY)(A;;FRFX;;;BA)(A;;FRFX;;;BU)'
        function Get-QueueCounters([object]$Case) { @((Get-Sql $Case 'SELECT DISTINCT counter FROM perf_stat_hour ORDER BY counter') | ForEach-Object { [int]$_[0] }) }
        $script:Good = 'O:SYG:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OI;FR;;;LU)'
        function Get-Verdict([string]$Descriptor) { $script:Guard.GetMethod('Judge', $script:Instance).Invoke($null, @($Descriptor)) }
        function Get-Pairs([byte[]]$Bytes, [object]$Limits = [ExchangeLogReport.CounterLimits]::new()) {
            $seen = [Collections.Generic.List[string]]::new()
            $visit = [Action[int, string]]({ param($index, $name) $seen.Add("$index=$name") }.GetNewClosure())
            $why = $script:Tables.GetMethod('ParsePairs', $script:Instance).Invoke($null, @($Bytes, $Bytes.Length, $Limits, $visit))
            [pscustomobject]@{ Why = $why; Pairs = $seen.ToArray() }
        }
    }

    It 'translates the header of a server in French through the name tables: the damaged letter, the instance kept, the zone with a comma and the description with quotes included' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0 -Count 60)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1) -Count 60)
            $tables = New-Tables $case
            $first = Join-Path (Join-Path $case.Runs ($script:Run -f 1)) 'counters.csv'
            (Get-Content -LiteralPath $first -TotalCount 1) | Should -BeLike '*(Zone one, zone two)(-60)*set, with a comma and "quoted" words"'
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV1' -Tables $tables
            $run.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            Get-Counters $case | Should -Be @(14, 15, 16, 18, 30, 37, 39, 41)
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 14;", $null) | Should -Be 60
            $names = @((Get-Sql $case 'SELECT name FROM perf_instance ORDER BY name') | ForEach-Object { $_[0] })
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter IN (18, 41) AND instance <> 0;', $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter IN (18, 41) AND instance = 0;', $null) | Should -Be 2
            @($names | Where-Object { $_ -like 'db1' }).Count | Should -Be 1
            @($names | Where-Object { $_ -like '*Passive*' -or $_ -like '_Total' }).Count | Should -Be 0
            # the name that is not in the tables, the ambiguous one and the unknown one are not stored, and no name of the header is in the messages
            ($run.Messages -join "`n") | Should -Not -BeLike '*Inconnu*'
            ($run.Messages -join "`n") | Should -Not -BeLike '*Objet X*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour WHERE counter IN (31, 33, 43, 44);', $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'reads the hour that has 60 rows, the minute 59 included, and an hour that starts at hh:00:00' {
        $case = New-Case
        try {
            $latency = 80
            $columns = @(1..8 | ForEach-Object { "\MSExchangeIS Store(DB0$_)\RPC Average Latency" })
            [void](Add-Hour $case 1 $script:T0 -Count 60 -Columns $columns -Cells { param($i) @(1..8 | ForEach-Object { "$latency" }) })
            [void](Add-Hour $case 2 $script:T0.AddHours(1) -Count 60 -Columns $columns -Cells { param($i) @(1..8 | ForEach-Object { "$latency" }) })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 37 AND instance = 0;", $null) | Should -Be (8 * 60)
            $rows = Get-Sql $case "SELECT m.samples FROM perf_minute m WHERE m.hour_ms = $(ConvertTo-UnixMs $script:T0) LIMIT 1"
            [BitConverter]::ToSingle([byte[]]$rows[0][0], 59 * 4) | Should -Be 80
            [BitConverter]::ToSingle([byte[]]$rows[0][0], 0) | Should -Be 80
        } finally { $case.Store.Dispose() }
    }

    It 'reads no name table for a header in English, whatever the tables of the folder say' {
        Reset-Caches
        $case = New-Case
        try {
            $tables = New-Tables $case
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $before = Get-Counted 'Opened'
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'ENSRV1' -Tables $tables
            Get-Counted 'Opened' | Should -Be $before
            $run.Servers[0].Table | Should -BeNullOrEmpty
            Get-Counters $case | Should -Be @(1, 14, 16, 18, 29, 37)
        } finally { $case.Store.Dispose() }
    }

    It 'reads the tables of a server once, keeps them, and reads a file again only when it changes' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $tables = New-Tables $case
            $opened = Get-Counted 'Opened'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV2' -Tables $tables)
            (Get-Counted 'Opened') - $opened | Should -Be 2
            # the newest run is read once more when it is closed: the header is parsed again and no table is opened
            $files = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)
            [void](Add-FrenchHour $case 3 $script:T0.AddHours(2))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(3) -Server 'FRSRV2' -Tables $tables
            $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null) | Should -BeGreaterThan $files
            $run.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            (Get-Counted 'Opened') - $opened | Should -Be 2
            # a table that changes (size, time and content) is read again, and only that one
            $french = Join-Path $tables 'perfc00C.dat'
            [void](New-NameTable -Folder $tables -File 'perfc00C.dat' -Pairs ([ordered]@{ 1 = '1847'; 238 = 'Processeur'; 6 = '% de temps du processeur'; 4 = ('M' + [char]0xE9 + 'moire'); 44 = 'Mo disponibles'; 2 = 'Systeme'; 1130 = 'File du processeur' }))
            [void](Add-FrenchHour $case 4 $script:T0.AddHours(3))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(5) -Server 'FRSRV2' -Tables $tables)
            (Get-Counted 'Opened') - $opened | Should -Be 3
        } finally { $case.Store.Dispose() }
    }

    It 'chooses the table of the language by the header: the French file for a French header, the German file for a German one' {
        Reset-Caches
        $one = New-Case
        $two = New-Case
        try {
            [void](Add-FrenchHour $one 1 $script:T0)
            [void](Add-FrenchHour $one 2 $script:T0.AddHours(1))
            $columns = @('\Prozessor(_Total)\% Prozessorzeit', '\Arbeitsspeicher\Verfuegbare MB', '\MSExchangeIS Store(db1)\RPC Average Latency')
            $cells = { param($i) @('10', '6000', '7') }
            [void](Add-Hour $two 1 $script:T0 -Columns $columns -Cells $cells -Count 30)
            [void](Add-Hour $two 2 $script:T0.AddHours(1) -Columns $columns -Cells $cells -Count 30)
            $a = Invoke-CounterRun -Store $one.Store -Root $one.Runs -Now $script:Now -Server 'FRSRV3' -Tables (New-Tables $one -German)
            $b = Invoke-CounterRun -Store $two.Store -Root $two.Runs -Now $script:Now -Server 'DESRV3' -Tables (New-Tables $two -German)
            $a.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            $b.Servers[0].Table | Should -BeExactly 'perfc407.dat'
            Get-Counters $two | Should -Be @(14, 16, 37)
        } finally { $one.Store.Dispose(); $two.Store.Dispose() }
    }

    It 'does not read the file now, and says so once, when the tables cannot be read, and reads it at the next collection' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $folder = Join-Path $case.Dir 'tables'
            [void][IO.Directory]::CreateDirectory($folder)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV4' -Tables $folder
            @($run.Messages | Where-Object { $_ -like 'WARN*cannot be translated now*' }).Count | Should -Be 1
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 1
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -Be 0
            [void](New-Tables $case)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV4' -Tables $folder)
            [long]$case.Store.Scalar('SELECT COUNT(DISTINCT hour_ms) FROM perf_stat_hour;', $null) | Should -BeGreaterThan 0
        } finally { $case.Store.Dispose() }
    }

    It 'does not read a table over the cap of bytes, and does not follow a folder of tables that is a link' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $tables = New-Tables $case
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV5' -Tables $tables -Limits { param($l) $l.MaxTableBytes = 200 }
            ($run.Messages -join "`n") | Should -BeLike '*cannot be translated now*cap: table bytes*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            $link = Join-Path $case.Dir 'tables-link'
            try { [void](New-Item -ItemType Junction -Path $link -Target $tables -ErrorAction Stop) } catch { Set-ItResult -Skipped -Because 'a junction cannot be created here'; return }
            Reset-Caches
            $second = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV5' -Tables $link
            ($second.Messages -join "`n") | Should -BeLike '*cannot be translated now*a link that is not accepted*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'reads a table only when it is UTF-16 pairs of an index and a name, and refuses the others and the ones over a cap' {
        $unicode = [Text.Encoding]::Unicode
        $ok = Get-Pairs ($unicode.GetBytes("1`0" + '1847' + "`0" + '2' + "`0" + 'System' + "`0`0"))
        $ok.Why | Should -BeNullOrEmpty
        $ok.Pairs | Should -Be @('1=1847', '2=System')
        (Get-Pairs ([byte[]](0xFF, 0xFE) + $unicode.GetBytes("4`0Memory`0"))).Pairs | Should -Be @('4=Memory')
        (Get-Pairs ($unicode.GetBytes("4`0Memory`0`0"))).Why | Should -BeNullOrEmpty
        foreach ($bad in @{ Name = 'odd length'; Bytes = ($unicode.GetBytes("4`0Memory`0`0") + [byte[]](0x41)) },
            @{ Name = 'index not digits'; Bytes = $unicode.GetBytes("4a`0Memory`0`0") },
            @{ Name = 'index too long'; Bytes = $unicode.GetBytes("1234567`0Memory`0`0") },
            @{ Name = 'no name'; Bytes = $unicode.GetBytes("4`0`0") },
            @{ Name = 'index without name at the end'; Bytes = $unicode.GetBytes("4`0Memory`06`0") },
            @{ Name = 'control character'; Bytes = $unicode.GetBytes("4`0Mem$([char]7)ory`0`0") },
            @{ Name = 'unterminated string'; Bytes = $unicode.GetBytes("4`0Memory") },
            @{ Name = 'data after the end'; Bytes = $unicode.GetBytes("4`0Memory`0`0" + "6`0Time`0") },
            @{ Name = 'empty'; Bytes = [byte[]]@() }) {
            (Get-Pairs ([byte[]]$bad.Bytes)).Why | Should -BeExactly 'malformed' -Because $bad.Name
        }
        $many = $unicode.GetBytes((1..5 | ForEach-Object { "$_`0name$_`0" }) -join '')
        $limits = [ExchangeLogReport.CounterLimits]::new(); $limits.MaxTablePairs = 3
        (Get-Pairs $many $limits).Why | Should -BeExactly 'cap: table pairs'
        $limits = [ExchangeLogReport.CounterLimits]::new(); $limits.MaxTableNameChars = 5
        (Get-Pairs ($unicode.GetBytes("4`0Memory`0`0")) $limits).Why | Should -BeExactly 'cap: table name characters'
    }

    It 'says once per change how many planned counters have no column and which objects, as constants of the list, and not again while it is the same' {
        Reset-Caches
        $case = New-Case
        try {
            $tables = New-Tables $case
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $first = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV6' -Tables $tables
            $lines = @($first.Messages | Where-Object { $_ -like 'INFO*planned counters have no column*' })
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeLike '*38 of 46 planned counters have no column (*Netlogon*'
            $lines[0] | Should -Not -BeLike '*Objet*'
            $first.Servers[0].Gap | Should -BeLike '38 of 46*'
            [void](Add-FrenchHour $case 3 $script:T0.AddHours(2))
            $same = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(3) -Server 'FRSRV6' -Tables $tables
            @($same.Messages | Where-Object { $_ -like '*planned counters have no column*' }).Count | Should -Be 0
            # another header: the text changes, so the line is said again
            [void](Add-Hour $case 4 $script:T0.AddHours(3))
            $changed = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(5) -Server 'FRSRV6' -Tables $tables
            @($changed.Messages | Where-Object { $_ -like '*planned counters have no column*' }).Count | Should -Be 1
            [string](Get-One $case "SELECT value FROM metadata WHERE key = 'counters_gap:frsrv6'") | Should -BeLike '*planned counters have no column*'
        } finally { $case.Store.Dispose() }
    }

    It 'says that the counters of an object that is in the header, under names that no table translates, are not recognised in the language of the server, and not that they have no column' {
        Reset-Caches
        $case = New-Case
        try {
            $tables = New-Tables $case
            $columns = @(Get-FrenchColumns | Where-Object { $_ -notlike '*Ouverture de session*' -and $_ -notlike '*Objet X*' }) + @('\NetLogon(_Total)\Attente de semaphore', '\NetLogon(_Total)\Duree moyenne')
            $width = $columns.Count
            $cells = { param($i) @(1..$width | ForEach-Object { '5' }) }.GetNewClosure()
            foreach ($number in 1, 2) {
                $rows = New-CounterRows -Start $script:T0.AddHours($number - 1) -Count 60 -Cells $cells
                [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f $number) -Columns $columns -Rows $rows -Offset -60 -Zone 'Zone one, zone two' -Description $script:Description)
            }
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV9' -Tables $tables
            $line = @($run.Messages | Where-Object { $_ -like 'INFO*planned counters have no column*' })
            $line.Count | Should -Be 1
            $line[0] | Should -BeLike '*Counters FRSRV9: * of 46 planned counters have no column (*); 2 of 46 planned counters are not recognised in this server''s language (Netlogon).'
            ($line[0] -split '; ')[0] | Should -Not -BeLike '*Netlogon*'
            $run.Servers[0].Gap | Should -BeLike '*; 2 of 46 planned counters are not recognised in this server''s language (Netlogon)'
        } finally { $case.Store.Dispose() }
    }

    It 'says once per change which name tables read the header, how many columns matched planned counters and that the permissions were accepted, and nothing that is in the file' {
        Reset-Caches
        $case = New-Case
        try {
            $tables = New-Tables $case
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $first = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV8' -Tables $tables -Security @{ '' = $script:Good }
            $lines = @($first.Messages | Where-Object { $_ -like 'INFO*header read with*' })
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeExactly 'INFO|Counters FRSRV8: header read with name tables perfc009.dat and perfc00C.dat; 8 of 13 columns matched planned counters; permissions of the counter folder, of its run folders and of their counter files accepted.'
            [string](Get-One $case "SELECT value FROM metadata WHERE key = 'counters_basis:frsrv8'") | Should -BeExactly 'header read with name tables perfc009.dat and perfc00C.dat; 8 of 13 columns matched planned counters; permissions of the counter folder, of its run folders and of their counter files accepted'
            [void](Add-FrenchHour $case 3 $script:T0.AddHours(2))
            $same = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(3) -Server 'FRSRV8' -Tables $tables -Security @{ '' = $script:Good }
            @($same.Messages | Where-Object { $_ -like '*header read with*' }).Count | Should -Be 0
            $idle = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(4) -Server 'FRSRV8' -Tables $tables -Security @{ '' = $script:Good }
            @($idle.Messages | Where-Object { $_ -like '*header read with*' }).Count | Should -Be 0
            [void](Add-Hour $case 4 $script:T0.AddHours(3))
            [void](Add-Hour $case 5 $script:T0.AddHours(4))
            $changed = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(6) -Server 'FRSRV8' -Tables $tables -Security @{ '' = $script:Good }
            $again = @($changed.Messages | Where-Object { $_ -like 'INFO*header read with*' })
            $again.Count | Should -Be 1
            $again[0] | Should -BeExactly 'INFO|Counters FRSRV8: header read with no name table read (English header); 7 of 8 columns matched planned counters; permissions of the counter folder, of its run folders and of their counter files accepted.'
        } finally { $case.Store.Dispose() }
    }

    It 'says once per change that the permissions were refused and why, besides the warning that every collection gives' {
        $bad = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1301bf;;;AU)'
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $security = @{ '' = $script:Good }
            $security[$case.Runs] = $bad
            $first = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'SRV9' -Security $security
            @($first.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 1
            @($first.Messages | Where-Object { $_ -eq 'INFO|Counters SRV9: permissions refused: the counter folder has an entry that lets another account write in it (S-1-5-11).' }).Count | Should -Be 1
            $second = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'SRV9' -Security $security
            @($second.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 1
            @($second.Messages | Where-Object { $_ -like '*permissions refused*' }).Count | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'judges each name table before it is read, with TrustedInstaller as a possible owner, and asks for the descriptor of a table once for each change of it' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $tables = New-Tables $case
            $security = @{ '' = $script:Good }
            foreach ($file in 'perfc009.dat', 'perfc00C.dat') { $security[(Join-Path $tables $file)] = $script:TrustedOwner }
            $before = $script:Guard.GetField('Queries', $script:Instance).GetValue($null)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV20' -Tables $tables -Security $security
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            $run.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(1) -Server 'FRSRV20' -Tables $tables -Security $security)
            ($script:Guard.GetField('Queries', $script:Instance).GetValue($null)) - $before | Should -Be 7 -Because 'the folder of the runs, two run folders, two counter files and two tables'
        } finally { $case.Store.Dispose() }
    }

    It 'does not use a name table whose permissions are not accepted: one warning, the columns stay unmatched, the hours are not lost, and the file is read once the table is accepted: <Case>' -ForEach @(
        @{ Case = 'the table of the language can be written by another account'; Table = 'perfc00C.dat'; Text = 'O:S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464D:P(A;;FA;;;SY)(A;;0x1301bf;;;AU)'; Notice = 'the name table perfc00C.dat has an entry that lets another account write in it (S-1-5-11): it is not used, and the names of the counters stay untranslated' }
        @{ Case = 'the English table is owned by another account'; Table = 'perfc009.dat'; Text = 'O:BUD:P(A;;FA;;;SY)(A;;FA;;;BA)'; Notice = 'the name table perfc009.dat is not owned by SYSTEM, Administrators or TrustedInstaller: it is not used, and the names of the counters stay untranslated' }
        @{ Case = 'the table of the language has no access list'; Table = 'perfc00C.dat'; Text = 'O:SYD:NO_ACCESS_CONTROL'; Notice = 'the name table perfc00C.dat has no access list: it is not used, and the names of the counters stay untranslated' }
    ) {
        Reset-Caches
        $case = New-Case
        try {
            foreach ($number in 1, 2, 3) { [void](Add-FrenchHour $case $number $script:T0.AddHours($number - 1)) }
            $tables = New-Tables $case
            $refused = @{ '' = $script:Good; (Join-Path $tables $Table) = $Text }
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV21' -Tables $tables -Security $refused
            $notices = @($run.Messages | Where-Object { $_ -like 'WARN|Counters FRSRV21: the name table *' })
            $notices.Count | Should -Be 1
            $notices[0] | Should -BeExactly "WARN|Counters FRSRV21: $Notice."
            $run.Servers[0].Table | Should -BeNullOrEmpty
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0 -Because 'nothing is applied without its translated columns'
            $states = Get-Fields $case
            $states[($script:Run -f 1)] | Should -BeLike '*;try=1*'
            $states[($script:Run -f 1)] | Should -Not -BeLike '*;fin=1*'
            $states[($script:Run -f 3)] | Should -Not -BeLike '*;try=*' -Because 'the run in progress is not closed: it is not a try'
            # the table is accepted at the next collection: the hours are read then, with every column
            Reset-Caches
            $accepted = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(1) -Server 'FRSRV21' -Tables $tables -Security @{ '' = $script:Good }
            $accepted.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            Get-Counters $case | Should -Be @(14, 15, 16, 18, 30, 37, 39, 41)
            (Get-Fields $case)[($script:Run -f 1)] | Should -BeLike '*;fin=1*'
            (Get-Fields $case)[($script:Run -f 1)] | Should -Not -BeLike '*;try=*'
        } finally { $case.Store.Dispose() }
    }

    It 'does not lose the hour of a closed file whose header the tables could not translate: it is tried again at each collection, and given up with a warning when the tries are used up' {
        Reset-Caches
        $case = New-Case
        try {
            $columns = @("\Processeur(_Total)\% de temps du processeur", "\M$([char]0xE9)moire\Mo disponibles")
            $cells = { param($i) @('10', '6000') }
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $columns $cells) }
            $tables = New-Tables $case
            $bad = @{ '' = $script:Good; (Join-Path $tables 'perfc00C.dat') = 'O:BUD:P(A;;FA;;;SY)' }
            $limits = { param($l) $l.MaxHeaderTries = 3 }
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV22' -Tables $tables -Security $bad -Limits $limits
            (Get-Fields $case)[($script:Run -f 1)] | Should -BeLike '*;try=1*'
            @($run.Messages | Where-Object { $_ -like 'WARN*no column of the header could be translated by the name tables: the file is read again at the next collection*' }).Count | Should -Be 1
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(1) -Server 'FRSRV22' -Tables $tables -Security $bad -Limits $limits)
            (Get-Fields $case)[($script:Run -f 1)] | Should -BeLike '*;try=2*'
            (Get-Fields $case)[($script:Run -f 1)] | Should -Not -BeLike '*;fin=1*'
            $last = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(2) -Server 'FRSRV22' -Tables $tables -Security $bad -Limits $limits
            (Get-Fields $case)[($script:Run -f 1)] | Should -BeLike '*;fin=1*'
            (Get-Fields $case)[($script:Run -f 1)] | Should -BeLike '*;cap=names*'
            @($last.Messages | Where-Object { $_ -like 'WARN*only its columns in English are read (cap: header tries)*' }).Count | Should -Be 1
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            # a file that is read again as soon as the tables are usable, before the tries are used up
            $other = New-Case
            try {
                foreach ($number in 1, 2) { [void](Add-LocalFile $other $number $script:T0.AddHours($number - 1) $columns $cells) }
                Reset-Caches
                [void](Invoke-CounterRun -Store $other.Store -Root $other.Runs -Now $script:Now -Server 'FRSRV23' -Tables $tables -Security $bad -Limits $limits)
                [long]$other.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
                Reset-Caches
                [void](Invoke-CounterRun -Store $other.Store -Root $other.Runs -Now $script:Now.AddHours(1) -Server 'FRSRV23' -Tables $tables -Security @{ '' = $script:Good } -Limits $limits)
                Get-Counters $other | Should -Be @(14, 16)
                [long]$other.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 14;", $null) | Should -Be 30
            } finally { $other.Store.Dispose() }
        } finally { $case.Store.Dispose() }
    }

    It 'gives up a file at once when its folder is older than the runs the set keeps, and when there is no table to ask, and never counts a try for a run in progress' {
        Reset-Caches
        $case = New-Case
        try {
            $columns = @("\Processeur(_Total)\% de temps du processeur", "\M$([char]0xE9)moire\Mo disponibles")
            $cells = { param($i) @('10', '6000') }
            foreach ($number in 1, 2, 3) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $columns $cells) }
            $tables = New-Tables $case
            $bad = @{ '' = $script:Good; (Join-Path $tables 'perfc00C.dat') = 'O:BUD:P(A;;FA;;;SY)' }
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV24' -Tables $tables -Security $bad -Limits { param($l) $l.MaxRetainedRuns = 1 })
            $states = Get-Fields $case
            $states[($script:Run -f 1)] | Should -BeLike '*;fin=1*'
            $states[($script:Run -f 1)] | Should -Not -BeLike '*;try=*'
            $states[($script:Run -f 2)] | Should -BeLike '*;fin=1*'
            $states[($script:Run -f 3)] | Should -Not -BeLike '*;fin=1*'
            $states[($script:Run -f 3)] | Should -Not -BeLike '*;try=*'
        } finally { $case.Store.Dispose() }
        $none = New-Case
        try {
            foreach ($number in 1, 2) { [void](Add-LocalFile $none $number $script:T0.AddHours($number - 1) @('\Process(unlisted)\Handle Count') { param($i) @('9') }) }
            [void](Invoke-CounterRun -Store $none.Store -Root $none.Runs -Now $script:Now -Server 'FRSRV25')
            (Get-Fields $none)[($script:Run -f 1)] | Should -BeLike '*;fin=1*' -Because 'no table was to be asked: the file cannot be read, now or later'
        } finally { $none.Store.Dispose() }
        [ExchangeLogReport.CounterLimits]::RetainedRuns | Should -Be 72
        [ExchangeLogReport.CounterLimits]::HeaderTries | Should -BeGreaterThan 1
    }

    It 'keeps the number of run folders of the set the same in the engine of the collection and in the definition of the set' {
        [ExchangeLogReport.CounterLimits]::RetainedRuns | Should -Be ([ExchangeLogReport.CounterSetDefinition]::MaxFolders)
    }

    It 'takes the table of the language that translates the most columns to planned counters, and the first of the names when the tables read the header alike' -ForEach @(@{ First = '00C'; Second = '05A' }, @{ First = '05A'; Second = '00C' }) {
        Reset-Caches
        $case = New-Case
        try {
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $script:QueueColumns $script:QueueCells) }
            $same = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Longueur'; 302 = 'Autre' }
            $fewer = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Longueur' }
            $languages = [ordered]@{}
            foreach ($id in $First, $Second) { $languages["perfc$id.dat"] = $same }
            $languages['perfc040.dat'] = $fewer
            $tables = New-QueueTables $case $languages
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV26' -Role Edge -Tables $tables
            $run.Servers[0].Table | Should -BeExactly 'perfc00C.dat' -Because 'the table of 040 reads one column, those of 00C and 05A read both, and 00C comes first'
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            Get-QueueCounters $case | Should -Be @(1, 2)
        } finally { $case.Store.Dispose() }
    }

    It 'does not translate when two tables that translate the same most read the header differently and nothing in the file says the language: one warning, the columns stay unmatched, the file is read again' {
        Reset-Caches
        $case = New-Case
        try {
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $script:QueueColumns $script:QueueCells) }
            $tables = New-QueueTables $case ([ordered]@{
                    'perfc00C.dat' = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Longueur'; 302 = 'Autre' }
                    'perfc05A.dat' = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Autre'; 302 = 'Longueur' }
                })
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV27' -Tables $tables
            @($run.Messages | Where-Object { $_ -like 'WARN*the name tables perfc00C.dat, perfc05A.dat translate the header differently and nothing in the file says which language it is written in: its names are not translated.' }).Count | Should -Be 1
            $run.Servers[0].Table | Should -BeNullOrEmpty
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
            (Get-Fields $case)[($script:Run -f 1)] | Should -BeLike '*;try=1*'
            # the same answer at the next collection
            Reset-Caches
            $again = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(1) -Server 'FRSRV27' -Tables $tables
            @($again.Messages | Where-Object { $_ -like 'WARN*translate the header differently*' }).Count | Should -Be 1
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'takes a table that reads fewer columns than the first by name when another reads more' {
        Reset-Caches
        $case = New-Case
        try {
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $script:QueueColumns $script:QueueCells) }
            $tables = New-QueueTables $case ([ordered]@{
                    'perfc000.dat' = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Longueur' }
                    'perfc05A.dat' = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Longueur'; 302 = 'Autre' }
                })
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV28' -Role Edge -Tables $tables
            $run.Servers[0].Table | Should -BeExactly 'perfc05A.dat'
            Get-QueueCounters $case | Should -Be @(1, 2)
        } finally { $case.Store.Dispose() }
    }

    It 'stops reading the tables when the time allowance of the tables is used up, says so, and reads the file at the next collection' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $tables = New-Tables $case
            $opened = Get-Counted 'Opened'
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV29' -Tables $tables -Limits { param($l) $l.MaxTableSeconds = 0 }
            Get-Counted 'Opened' | Should -Be $opened -Because 'no table was opened'
            ($run.Messages -join "`n") | Should -BeLike '*cannot be translated now*cap: table seconds*'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -Be 0
            $next = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(1) -Server 'FRSRV29' -Tables $tables
            $next.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            Get-Counters $case | Should -Be @(14, 15, 16, 18, 30, 37, 39, 41)
        } finally { $case.Store.Dispose() }
    }

    It 'gives the tables the time that is left of the allowance of the tables and of the collection, whichever is shorter, and never a negative one' -ForEach @(
        @{ Table = 20; Used = 5; Run = 120; RunUsed = 10; Left = 15 }
        @{ Table = 20; Used = 5; Run = 120; RunUsed = 118; Left = 2 }
        @{ Table = 20; Used = 25; Run = 120; RunUsed = 10; Left = 0 }
        @{ Table = 20; Used = 0; Run = 120; RunUsed = 130; Left = 0 }
        @{ Table = 0; Used = 0; Run = 120; RunUsed = 0; Left = 0 }
    ) {
        $translator = [ExchangeLogReport.CounterSetNames].Assembly.GetType('ExchangeLogReport.CounterTranslator')
        $translator.GetMethod('TableAllowance', $script:Instance).Invoke($null, @([double]$Table, [double]$Used, [double]$Run, [double]$RunUsed)) | Should -Be $Left
        [ExchangeLogReport.CounterLimits]::TableSeconds | Should -BeLessThan ([ExchangeLogReport.CounterLimits]::RunSeconds)
    }

    It 'attributes a column to the counter that the table says, and only to a counter of the list of the same object: a table that mislabels a name is believed (the residual risk: whoever writes the tables of the server controls the server)' {
        Reset-Caches
        $case = New-Case
        try {
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $script:QueueColumns $script:QueueCells) }
            # the counter that is called Longueur is Submission Queue Length (301); this table gives its name to Poison Queue Length (302), and 'Autre' to Submission Queue Length
            $tables = New-QueueTables $case ([ordered]@{ 'perfc00C.dat' = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Autre'; 302 = 'Longueur' } })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV30' -Tables $tables)
            Get-QueueCounters $case | Should -Be @(1, 2)
            [long]$case.Store.Scalar("SELECT sum FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 2;", $null) | Should -Be 90 -Because 'the cells of the first column (3 each, 30 rows) are the ones of Poison Queue Length'
            [long]$case.Store.Scalar("SELECT sum FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 120
        } finally { $case.Store.Dispose() }
    }

    It 'leaves a column unmatched when the table gives its counter the name of a counter of another object, or its object the name of a counter, or does not name its object, or does not name its counter: <Case>' -ForEach @(
        @{ Case = 'the counter is the name of a counter of another object'; Pairs = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 401 = 'Longueur' } }
        @{ Case = 'the object is the name of a counter'; Pairs = [ordered]@{ 1 = '1847'; 301 = 'Files MSX'; 302 = 'Longueur' } }
        @{ Case = 'the object is not in the table'; Pairs = [ordered]@{ 1 = '1847'; 301 = 'Longueur'; 302 = 'Autre' } }
        @{ Case = 'the counters are not in the table'; Pairs = [ordered]@{ 1 = '1847'; 300 = 'Files MSX' } }
    ) {
        Reset-Caches
        $case = New-Case
        try {
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $script:QueueColumns $script:QueueCells) }
            $tables = New-QueueTables $case ([ordered]@{ 'perfc00C.dat' = $Pairs })
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV31' -Tables $tables
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0 -Because $Case
            ($run.Messages -join "`n") | Should -Not -BeLike '*Longueur*'
        } finally { $case.Store.Dispose() }
    }

    It 'does not translate a column whose object is in English and whose counter only is in the table: the object and the counter come from the same table' {
        Reset-Caches
        $case = New-Case
        try {
            $columns = @('\MSExchangeTransport Queues(_total)\Longueur', '\Files MSX(_total)\Autre')
            foreach ($number in 1, 2) { [void](Add-LocalFile $case $number $script:T0.AddHours($number - 1) $columns $script:QueueCells) }
            $tables = New-QueueTables $case ([ordered]@{ 'perfc00C.dat' = [ordered]@{ 1 = '1847'; 300 = 'Files MSX'; 301 = 'Longueur'; 302 = 'Autre' } })
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV32' -Tables $tables)
            Get-QueueCounters $case | Should -Be @(2) -Because 'only the column whose object and counter are both in the table is read'
        } finally { $case.Store.Dispose() }
    }

    It 'keeps an hour that has far fewer columns and rows (a server that restarted), for what it has' {
        $case = New-Case
        try {
            $columns = $script:Columns[0..3]
            [void](Add-Hour $case 1 $script:T0 -Columns $columns -Cells { param($i) @('1', '2', '3', '4') } -Count 20)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 14;", $null) | Should -Be 20
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter IN (37, 38);", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0.AddHours(1)) AND counter = 37 AND instance = 0;", $null) | Should -BeGreaterThan 0
        } finally { $case.Store.Dispose() }
    }

    It 'wants one more field in every row when the header ends with the description, and none when it does not' {
        $case = New-Case
        try {
            $rows = @(New-CounterRows -Start $script:T0 -Count 10 -Cells $script:Cells)
            [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows -Description 'set' -NoExtraCell -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(11))
            [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 2) -Columns $script:Columns -Rows ($rows | ForEach-Object { @{ Time = $_.Time.AddHours(1); Cells = $_.Cells } }) -ExtraCell -Created $script:T0.AddHours(1).AddSeconds(-2) -LastWrite $script:T0.AddMinutes(71))
            [void](New-CounterFile -Root $case.Runs -Run ($script:Run -f 3) -Columns $script:Columns -Rows ($rows | ForEach-Object { @{ Time = $_.Time.AddHours(2); Cells = $_.Cells } }) -Description 'set' -Created $script:T0.AddHours(2).AddSeconds(-2) -LastWrite $script:T0.AddMinutes(131))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now)
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0);", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0.AddHours(1));", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0.AddHours(2)) AND counter = 1;", $null) | Should -Be 10
        } finally { $case.Store.Dispose() }
    }

    It 'keeps in the store what it read from the tables, so that another process opens them only when they change, and ignores a text that is not what it wrote' {
        Reset-Caches
        $case = New-Case
        try {
            [void](Add-FrenchHour $case 1 $script:T0)
            [void](Add-FrenchHour $case 2 $script:T0.AddHours(1))
            $tables = New-Tables $case
            $opened = Get-Counted 'Opened'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Server 'FRSRV7' -Tables $tables)
            (Get-Counted 'Opened') - $opened | Should -Be 2
            $stored = [string](Get-One $case "SELECT value FROM metadata WHERE key = 'counters_names:frsrv7'")
            $stored | Should -BeLike 'counter-names-1*perfc00C.dat*'
            $stored | Should -Not -BeLike '*Inconnu*'
            # another process: nothing in memory, the store has the names, the two files are the same
            Reset-Caches
            [void](Add-FrenchHour $case 3 $script:T0.AddHours(2))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(3) -Server 'FRSRV7' -Tables $tables
            (Get-Counted 'Opened') - $opened | Should -Be 2
            $run.Servers[0].Table | Should -BeExactly 'perfc00C.dat'
            Get-Counters $case | Should -Contain 18
            # a text that is not what the engine wrote is not taken, and the tables are read
            $number = 3
            foreach ($bad in 'hello', 'counter-names-1', ($stored -replace '(?m)^N ', 'X '), ($stored -replace "`n$", "`n`tNot a name`n"), ($stored -replace '^counter-names-1', 'counter-names-2'),
                ($stored -replace '(?m)^E (\d+) (\d+) \w+', 'E $1 $2 nothex'), ($stored + ('N x' * 10000))) {
                $number++
                Reset-Caches
                $case.Store.Exec("UPDATE metadata SET value = '" + $bad.Replace("'", "''") + "' WHERE key = 'counters_names:frsrv7';")
                $before = Get-Counted 'Opened'
                [void](Add-FrenchHour $case $number $script:T0.AddHours($number - 1))
                [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours($number) -Server 'FRSRV7' -Tables $tables)
                (Get-Counted 'Opened') - $before | Should -Be 2 -Because $bad.Substring(0, [Math]::Min(30, $bad.Length))
            }
            # a table that changed since the store was written is read again
            Reset-Caches
            [void](New-NameTable -Folder $tables -File 'perfc00C.dat' -Pairs ([ordered]@{ 1 = '1847'; 238 = 'Processeur'; 6 = '% de temps du processeur'; 4 = ('M' + [char]0xE9 + 'moire'); 44 = 'Mo disponibles' }))
            $before = Get-Counted 'Opened'
            [void](Add-FrenchHour $case 20 $script:T0.AddHours(20))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(22) -Server 'FRSRV7' -Tables $tables)
            (Get-Counted 'Opened') - $before | Should -Be 2
        } finally { $case.Store.Dispose() }
    }

    It 'reads a file that the set still holds open for writing, with a last line that is not finished' {
        $case = New-Case
        try {
            $rows = @(New-CounterRows -Start $script:T0 -Count 30 -Cells $script:Cells)
            $path = New-CounterFile -Root $case.Runs -Run ($script:Run -f 1) -Columns $script:Columns -Rows $rows -Created $script:T0.AddSeconds(-2) -LastWrite $script:T0.AddMinutes(31)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $writer = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            try {
                $bytes = [Text.Encoding]::Latin1.GetBytes('"12/02/2026 10:31:00.000","1","10"')
                [void]$writer.Seek(0, [IO.SeekOrigin]::End)
                $writer.Write($bytes, 0, $bytes.Length); $writer.Flush()
                $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now
                @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
                [long]$case.Store.Scalar("SELECT n FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0) AND counter = 1;", $null) | Should -Be 30
            } finally { $writer.Dispose() }
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The permissions of the folders' {
    BeforeAll {
        $script:Guard = [ExchangeLogReport.CounterSetNames].Assembly.GetType('ExchangeLogReport.CounterFolderGuard')
        $script:Instance = [Reflection.BindingFlags]'NonPublic,Static,Public'
        function Get-Verdict([string]$Descriptor) { $script:Guard.GetMethod('Judge', $script:Instance).Invoke($null, @($Descriptor)) }
        $script:Good = 'O:SYG:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OI;FR;;;LU)'
    }

    It 'accepts what Windows writes for the folders of the set: SYSTEM or Administrators as owner, full control for them, read for Performance Log Users' -ForEach @(
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OI;FR;;;LU)' }
        @{ Text = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)' }
        @{ Text = 'O:SYD:(A;ID;FA;;;SY)(A;ID;FA;;;BA)(A;ID;FR;;;LU)' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OI;0x1200a9;;;S-1-5-21-1-2-3-1001)' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;;FA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(D;;FA;;;BU)(A;;FR;;;BU)' }
    ) {
        Get-Verdict $Text | Should -BeNullOrEmpty -Because $Text
    }

    It 'refuses an owner that is not SYSTEM or Administrators, an entry of another account that can write, delete or change the permissions, no list, and a text that is not a descriptor' -ForEach @(
        @{ Text = 'O:BUD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'; Why = 'owner' }
        @{ Text = 'O:S-1-5-21-1-2-3-500D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'; Why = 'owner' }
        @{ Text = 'D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'; Why = 'owner' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;0x1301bf;;;AU)'; Why = 'entry:S-1-5-11' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;0x2;;;BU)'; Why = 'entry:S-1-5-32-545' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;0x4;;;WD)'; Why = 'entry:S-1-1-0' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;0x10000;;;LU)'; Why = 'entry:S-1-5-32-559' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;0x40000;;;LU)'; Why = 'entry:S-1-5-32-559' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;0x80000;;;LU)'; Why = 'entry:S-1-5-32-559' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;0x1200af;;;LU)'; Why = 'entry:S-1-5-32-559' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;;GW;;;BU)'; Why = 'entry:S-1-5-32-545' }
        @{ Text = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICIIO;GA;;;CO)'; Why = 'entry:S-1-3-0' }
        @{ Text = 'O:SYD:NO_ACCESS_CONTROL'; Why = 'list' }
        @{ Text = 'O:SY'; Why = 'list' }
        @{ Text = 'not a descriptor'; Why = 'unreadable' }
        @{ Text = ''; Why = 'owner' }
    ) {
        Get-Verdict $Text | Should -BeExactly $Why -Because $Text
    }

    It 'reads a server whose folders are protected, and reads nothing, with one warning, when the folder of the runs or one run folder is not' {
        $bad = 'O:SYD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1301bf;;;AU)'
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Security @{ '' = $script:Good }
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -BeGreaterThan 0
        } finally { $case.Store.Dispose() }
        foreach ($which in 'root', 'run') {
            $other = New-Case
            try {
                $script:Guard.GetMethod('Forget', $script:Instance).Invoke($null, @())
                [void](Add-Hour $other 1 $script:T0)
                [void](Add-Hour $other 2 $script:T0.AddHours(1))
                $security = @{ '' = $script:Good }
                if ($which -eq 'root') { $security[$other.Runs] = $bad } else { $security[(Join-Path $other.Runs ($script:Run -f 2))] = $bad }
                $before = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)
                $run = Invoke-CounterRun -Store $other.Store -Root $other.Runs -Now $script:Now -Security $security
                @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 1 -Because $which
                ($run.Messages -join "`n") | Should -BeLike '*an entry that lets another account write in it (S-1-5-11)*nothing is read for this server*'
                $run.Servers[0].Refused | Should -BeTrue
                $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null) | Should -Be $before
                [long]$other.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -Be 0
            } finally { $other.Store.Dispose() }
        }
        $none = New-Case
        try {
            [void](Add-Hour $none 1 $script:T0)
            $run = Invoke-CounterRun -Store $none.Store -Root $none.Runs -Now $script:Now -Security @{ 'elsewhere' = $script:Good }
            ($run.Messages -join "`n") | Should -BeLike '*permissions that cannot be read*nothing is read*'
            [long]$none.Store.Scalar('SELECT COUNT(*) FROM perf_stat_hour;', $null) | Should -Be 0
        } finally { $none.Store.Dispose() }
    }

    It 'judges the counter file with the rule of the folders, by identifier, and does not read a file that is refused: <Case>' -ForEach @(
        @{ Case = 'an owner that is not SYSTEM or Administrators'; Text = 'O:BUD:P(A;;FA;;;SY)(A;;FA;;;BA)'; Why = 'is not owned by SYSTEM or Administrators' }
        @{ Case = 'an entry that lets another account write'; Text = 'O:SYD:P(A;;FA;;;SY)(A;;0x1301bf;;;AU)'; Why = 'has an entry that lets another account write in it (S-1-5-11)' }
        @{ Case = 'an entry that lets an account append'; Text = 'O:BAD:P(A;;FA;;;SY)(A;;0x4;;;S-1-5-21-1-2-3-1001)'; Why = 'has an entry that lets another account write in it (S-1-5-21-1-2-3-1001)' }
        @{ Case = 'no access list'; Text = 'O:SYD:NO_ACCESS_CONTROL'; Why = 'has no access list' }
        @{ Case = 'a descriptor that cannot be read'; Text = 'not a descriptor'; Why = 'has permissions that cannot be read' }
    ) {
        $script:Guard.GetMethod('Forget', $script:Instance).Invoke($null, @())
        $case = New-Case
        try {
            foreach ($number in 1, 2, 3) { [void](Add-Hour $case $number $script:T0.AddHours($number - 1)) }
            $refused = Join-Path (Join-Path $case.Runs ($script:Run -f 1)) 'counters.csv'
            $opened = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Security @{ '' = $script:Good; $refused = $Text }
            $warnings = @($run.Messages | Where-Object { $_ -like 'WARN*' })
            $warnings.Count | Should -Be 1
            $warnings[0] | Should -BeExactly ('WARN|Counters EXCH01: the counter file of ' + ($script:Run -f 1) + ' ' + $Why + ': it is not read.')
            $run.Servers[0].Refused | Should -BeTrue
            $run.Servers[0].Permissions | Should -BeLike 'permissions refused: the counter file of EXCH01_20261202-000001 *'
            ($script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null)) - $opened | Should -Be 2 -Because 'the refused file is never opened'
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -Be 2
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0);", $null) | Should -Be 0
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0.AddHours(1));", $null) | Should -BeGreaterThan 0
        } finally { $case.Store.Dispose() }
    }

    It 'accepts a counter file that TrustedInstaller may write, with a deny entry, and read for Performance Log Users: the allow entries are what is judged' {
        $script:Guard.GetMethod('Forget', $script:Instance).Invoke($null, @())
        $case = New-Case
        try {
            foreach ($number in 1, 2, 3) { [void](Add-Hour $case $number $script:T0.AddHours($number - 1)) }
            $file = Join-Path (Join-Path $case.Runs ($script:Run -f 1)) 'counters.csv'
            $text = 'O:SYD:P(D;;FA;;;BU)(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(A;;FR;;;LU)'
            $run = Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Security @{ '' = $script:Good; $file = $text }
            @($run.Messages | Where-Object { $_ -like 'WARN*' }).Count | Should -Be 0
            $run.Servers[0].Refused | Should -BeFalse
            [long]$case.Store.Scalar("SELECT COUNT(*) FROM perf_stat_hour WHERE hour_ms = $(ConvertTo-UnixMs $script:T0);", $null) | Should -BeGreaterThan 0
        } finally { $case.Store.Dispose() }
    }

    It 'reads only the allow entries: a deny entry never hides an allow entry, whatever their order, and a deny alone changes nothing' {
        Get-Verdict 'O:SYD:P(D;;0x1301bf;;;AU)(A;OICI;FA;;;SY)' | Should -BeNullOrEmpty
        Get-Verdict 'O:SYD:P(D;;FA;;;AU)(A;;0x1301bf;;;AU)(A;OICI;FA;;;SY)' | Should -BeExactly 'entry:S-1-5-11'
        Get-Verdict 'O:SYD:P(A;;0x1301bf;;;AU)(D;;FA;;;AU)(A;OICI;FA;;;SY)' | Should -BeExactly 'entry:S-1-5-11'
        Get-Verdict 'O:SYD:P(A;OICI;FA;;;SY)(D;;FA;;;BA)(A;;FA;;;BA)' | Should -BeNullOrEmpty
    }

    It 'asks for the descriptor of a file once for each file and creation time, whatever the number of its lines' {
        $script:Guard.GetMethod('Forget', $script:Instance).Invoke($null, @())
        $asked = @{ Count = 0 }
        $read = [Func[string, string]]({ param($path) $asked.Count++; 'O:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)' }.GetNewClosure())
        $check = $script:Guard.GetMethod('CheckFile', $script:Instance)
        $check.Invoke($null, @('S1', 'p', 1L, $read)) | Should -BeNullOrEmpty
        $check.Invoke($null, @('S1', 'p', 1L, $read)) | Should -BeNullOrEmpty
        $asked.Count | Should -Be 1
        $check.Invoke($null, @('S1', 'p', 2L, $read)) | Should -BeNullOrEmpty -Because 'a file that is replaced has another creation time'
        $asked.Count | Should -Be 2
        $check.Invoke($null, @('S2', 'p', 1L, $read)) | Should -BeNullOrEmpty
        $asked.Count | Should -Be 3
    }

    It 'asks for the descriptor of a folder once: the root and each new run folder, not again at the next collection' {
        $script:Guard.GetMethod('Forget', $script:Instance).Invoke($null, @())
        $case = New-Case
        try {
            [void](Add-Hour $case 1 $script:T0)
            [void](Add-Hour $case 2 $script:T0.AddHours(1))
            $before = $script:Guard.GetField('Queries', $script:Instance).GetValue($null)
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Security @{ '' = $script:Good })
            ($script:Guard.GetField('Queries', $script:Instance).GetValue($null)) - $before | Should -Be 5 -Because 'the folder of the runs, two run folders and two counter files'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Security @{ '' = $script:Good })
            ($script:Guard.GetField('Queries', $script:Instance).GetValue($null)) - $before | Should -Be 5
            [void](Add-Hour $case 3 $script:T0.AddHours(2))
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now -Security @{ '' = $script:Good })
            ($script:Guard.GetField('Queries', $script:Instance).GetValue($null)) - $before | Should -Be 7 -Because 'a new run folder and its new counter file, and nothing for the files that were judged'
            [void](Invoke-CounterRun -Store $case.Store -Root $case.Runs -Now $script:Now.AddHours(8) -Security @{ '' = $script:Good })
            ($script:Guard.GetField('Queries', $script:Instance).GetValue($null)) - $before | Should -Be 7
        } finally { $case.Store.Dispose() }
    }
}

Describe 'The servers whose logs did not answer in the run' {
    BeforeAll {
        function Get-Settings([object[]]$Servers, [hashtable]$Sources = @{ PerformanceCounters = $false; QueueDatabaseSize = $false; DatabaseSize = $false }, [string]$Database = (Join-Path $TestDrive 'unused.sqlite')) {
            ConvertTo-ExlSettings -Data @{ Servers = $Servers; Sources = $Sources; Noise = @{}; Collection = @{ BackfillDays = 365 }; Storage = @{ DatabasePath = $Database }; Report = @{}; Logging = @{ Path = (Join-Path $TestDrive 'logs') } } -Root $script:Root 3>$null
        }
    }

    It 'lists a server none of whose log folders was found, and no other, in the run that reads the logs' {
        $folder = Join-Path $TestDrive 'answers'
        $here = @{ Name = 'HERE'; ExchangePath = (Join-Path $folder 'here\Exchange'); IisLogPath = (Join-Path $folder 'here\iis') }
        $gone = @{ Name = 'GONE'; ExchangePath = (Join-Path $folder 'gone\Exchange'); IisLogPath = (Join-Path $folder 'gone\iis') }
        $settings = Get-Settings @($here, $gone) -Database (Join-Path $folder 'db.sqlite')
        $first = @(Get-ExlSources $settings.Servers[0] $settings | Where-Object { -not $_.Optional })[0]
        [void][IO.Directory]::CreateDirectory($first.Folder)
        $store = [ExchangeLogReport.Store]::new((Join-Path $folder 'db.sqlite'), $false, 'synthetic')
        try {
            $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
            $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r 6>$null } $settings $store $run
            $store.EndRun($run, 'Completed', 0, 0, 0, 0, 0, $null)
        } finally { $store.Dispose() }
        @($result.Unanswered) | Should -Be @('GONE')
        @($result.Unreachable | Where-Object { $_ -like 'HERE *' }).Count | Should -BeGreaterThan 0 -Because 'a folder of a server that answers can be missing'
    }

    It 'leaves out of the sizes and of the counters a server that did not answer when it has them on, and says so in one line' {
        $sources = @{ PerformanceCounters = $false; QueueDatabaseSize = $false; DatabaseSize = $false }
        $settings = Get-Settings @(@{ Name = 'EXCH01'; Sources = @{ PerformanceCounters = $true } }, @{ Name = 'EXCH02'; Sources = @{ PerformanceCounters = $true } }, @{ Name = 'EXCH03' },
            @{ Name = 'EXCH04'; Sources = @{ QueueDatabaseSize = $true } }) $sources
        $collection = [pscustomobject]@{ Unanswered = [Collections.Generic.List[string]]@('exch02', 'EXCH03', 'EXCH04') }
        $kept = @(Select-ExlAnsweringServer -Settings $settings -Collection $collection -InformationAction SilentlyContinue -InformationVariable said)
        @($kept.Name) | Should -Be @('EXCH01', 'EXCH03')
        @($said).Count | Should -Be 1
        [string]$said[0] | Should -Match 'Sizes and performance counters: not asked for on EXCH02, EXCH04, none of its log folders answered in this run\.$'
    }

    It 'asks every server, and says nothing, when every log folder of the run answered or the run read no log' {
        $settings = Get-Settings @(@{ Name = 'EXCH01'; Sources = @{ PerformanceCounters = $true } }, @{ Name = 'COUNTERS'; Sources = @{ PerformanceCounters = $true } })
        foreach ($collection in [pscustomobject]@{ Unanswered = [Collections.Generic.List[string]]::new() }, [pscustomobject]@{ Other = 1 }, $null) {
            $kept = @(Select-ExlAnsweringServer -Settings $settings -Collection $collection -InformationAction SilentlyContinue -InformationVariable said)
            @($kept.Name) | Should -Be @('EXCH01', 'COUNTERS')
            @($said).Count | Should -Be 0
        }
    }
}
