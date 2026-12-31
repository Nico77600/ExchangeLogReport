#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The performance logs (Sources.PerformanceLog, off by default): closed segments of the Exchange daily performance log read by relog.exe as a child
# process, a fixed list of sixteen counters, the managed reader of the CSV and the history it writes (source 2 of the queue tables). The segments are
# generated here (a CSV converted to a performance log by relog on this machine); nothing is read from a server. The servers are Contoso names.
# Cases that start relog are skipped on a machine without it.

$script:HasRelog = Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'relog.exe')

BeforeAll {
    $script:HasRelog = Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'relog.exe')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:RelogType = $script:Assembly.GetType('ExchangeLogReport.RelogProcess', $true)
    $script:Machine = $env:COMPUTERNAME
    # The hour the generated segments start in: whole hours, a few hours ago (inside the backfill window of a first collection).
    $now = [DateTime]::UtcNow.AddHours(-6)
    $script:T0 = [DateTime]::SpecifyKind([DateTime]::new($now.Year, $now.Month, $now.Day, $now.Hour, 0, 0), 'Utc')
    $script:T0Ms = [DateTimeOffset]::new($script:T0).ToUnixTimeMilliseconds()

    function Invoke-Internal([string]$TypeName, [string]$Method, [object[]]$Arguments = @()) {
        $type = $script:Assembly.GetType($TypeName, $true)
        $m = $type.GetMethod($Method, $script:Internal)
        if (-not $m) { throw "Method $Method of $TypeName not found." }
        try { $m.Invoke($null, $Arguments) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    function Get-Field($Object, [string]$Name) { $Object.GetType().GetField($Name, $script:Internal).GetValue($Object) }
    function Get-Starts { $script:RelogType.GetField('Starts', $script:Internal).GetValue($null) }
    function Set-RelogProgram([string]$Path) { $script:RelogType.GetField('ExecutableForTests', $script:Internal).SetValue($null, $(if ($Path) { $Path } else { $null })) }

    # ---- CSV fixtures: the text relog writes (first line "(PDH-CSV 4.0) (zone)(offset)", quoted cells, local times) ----
    $script:Q = '\MSExchangeTransport Queues(_total)\'
    $script:Sub = $script:Q + 'Submission Queue Length'
    $script:Poison = $script:Q + 'Poison Queue Length'
    $script:Backlog = $script:Q + 'Messages Queued For Delivery'
    $script:Pressure = '\MSExchangeTransport ResourceThrottling(edgetransport)\Backpressure: Current Sustained Time in seconds'

    # Rows: seconds after the first sample and the cells. OffsetMinutes: the zone of the SOURCE server when it wrote the samples (UTC = local + offset); the
    # times are written in that local time. HeaderOffset: the zone of the machine that ran relog (the offset in the first line); the source's when omitted.
    function Write-PerfCsv([string]$Path, [string[]]$Columns, [object[]]$Rows, [datetime]$FirstUtc = $script:T0, [int]$OffsetMinutes = -60, [string]$Machine = 'EXCH01', [string]$Zone = 'Romance Standard Time', $HeaderOffset = $null) {
        $sb = [Text.StringBuilder]::new()
        [void]$sb.Append('"(PDH-CSV 4.0) (' + $Zone + ')(' + $(if ($null -ne $HeaderOffset) { $HeaderOffset } else { $OffsetMinutes }) + ')"')
        foreach ($c in $Columns) { [void]$sb.Append(',"' + $(if ($c.StartsWith('\\')) { $c } else { '\\' + $Machine + $c }) + '"') }
        [void]$sb.Append("`r`n")
        foreach ($r in $Rows) {
            $local = $FirstUtc.AddSeconds($r.At).AddMinutes(-$OffsetMinutes)
            [void]$sb.Append('"' + $local.ToString('MM/dd/yyyy HH:mm:ss.fff', [Globalization.CultureInfo]::InvariantCulture) + '"')
            foreach ($cell in $r.Cells) { [void]$sb.Append(',"' + $cell + '"') }
            [void]$sb.Append("`r`n")
        }
        [IO.File]::WriteAllText($Path, $sb.ToString(), [Text.Encoding]::Default)
    }
    function New-Rows([int]$Count, [scriptblock]$Cells, [int]$Step = 60) { 0..($Count - 1) | ForEach-Object { $i = $_; [pscustomobject]@{ At = $i * $Step; Cells = @(& $Cells $i) } } }

    # The result of the managed reader on a CSV: the result object and the buckets it filled.
    function Read-Csv([string]$Path, [datetime]$Created = $script:T0, [datetime]$LastWrite = $script:T0.AddHours(2)) {
        $acc = [Activator]::CreateInstance($script:Assembly.GetType('ExchangeLogReport.TransportAcc', $true))
        $c = [DateTimeOffset]::new($Created).ToUnixTimeMilliseconds(); $w = [DateTimeOffset]::new($LastWrite).ToUnixTimeMilliseconds()
        $result = Invoke-Internal 'ExchangeLogReport.PerfCsv' 'Read' @($Path, $c, $w, [long]0, $acc)
        $hours = foreach ($kv in (Get-Field $acc 'Hours').GetEnumerator()) {
            [pscustomobject]@{ Hour = $kv.Key.Item1; Metric = $kv.Key.Item2; N = $kv.Value.Stat.N; Sum = $kv.Value.Stat.Sum; Min = $kv.Value.Stat.Min; Max = $kv.Value.Stat.Max }
        }
        [pscustomobject]@{ Result = $result; Hours = @($hours); Problem = $result.Problem; Rows = $result.Rows; Values = $result.Values; Partial = $result.Partial; Refused = $result.Refused; Noise = $result.Noise }
    }

    # ---- segments: a performance log made by relog from a CSV on this machine; the times of the file are set to the times of its samples ----
    function New-Segment([string]$Folder, [string]$Name, [datetime]$Start, [int]$Samples = 120, [int]$Step = 60, [switch]$LeaveTimes, [switch]$Active) {
        [void][IO.Directory]::CreateDirectory($Folder)
        $path = Join-Path $Folder $Name
        $zone = [TimeZoneInfo]::Local
        $columns = @($script:Sub, $script:Poison, $script:Backlog, $script:Pressure)
        $rows = New-Rows $Samples { param($i) @(($i % 7), 0, (2 * $i), $(if ($i -gt 10) { 5 } else { 0 })) } $Step
        $offset = -[int]$zone.GetUtcOffset($Start).TotalMinutes
        $csv = "$path.csv"
        Write-PerfCsv $csv $columns $rows $Start $offset $script:Machine
        # The local times of a day with a change of hour are ambiguous: written from the zone of this machine, one by one.
        $lines = [IO.File]::ReadAllLines($csv, [Text.Encoding]::Default)
        for ($i = 0; $i -lt $Samples; $i++) {
            $local = [TimeZoneInfo]::ConvertTimeFromUtc($Start.AddSeconds($i * $Step), $zone)
            $lines[$i + 1] = $lines[$i + 1] -replace '^"[^"]*"', ('"' + $local.ToString('MM/dd/yyyy HH:mm:ss.fff', [Globalization.CultureInfo]::InvariantCulture) + '"')
        }
        [IO.File]::WriteAllLines($csv, $lines, [Text.Encoding]::Default)
        & (Join-Path ([Environment]::SystemDirectory) 'relog.exe') $csv -f BIN -o $path -y 2>&1 | Out-Null
        Remove-Item -LiteralPath $csv -Force
        if (-not (Test-Path -LiteralPath $path)) { throw "The test segment $Name could not be made." }
        if (-not $LeaveTimes) {
            [IO.File]::SetCreationTimeUtc($path, $Start)
            [IO.File]::SetLastWriteTimeUtc($path, $Start.AddSeconds(($Samples - 1) * $Step + 30))
        }
        if ($Active) { [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow) }
        return $path
    }
    function Get-SegmentName([datetime]$Start) { 'ExchangeDiagnosticsDailyPerformanceLog_' + $Start.ToString('MMddHHmm', [Globalization.CultureInfo]::InvariantCulture) + '.blg' }

    # ---- a collection of the performance log folders, driven the way the module drives it (Plan, Start, Wait) ----
    function New-PerfLab([string]$Name) {
        $dir = Join-Path $TestDrive "perf-$Name"
        [void][IO.Directory]::CreateDirectory((Join-Path $dir 'logs'))
        [pscustomobject]@{ Dir = $dir; Folder = Join-Path $dir 'logs'; Database = Join-Path $dir 'test.sqlite' }
    }
    function Invoke-PerfRun($Lab, [hashtable]$Option = @{}, [string]$Server = 'EXCH01', [int]$StopAfterMs = 0) {
        $store = [ExchangeLogReport.Store]::new($Lab.Database, $false, 'synthetic')
        try {
            $o = [ExchangeLogReport.CollectorOptions]::new()
            $o.Parallelism = 1
            $o.RunId = $store.StartRun('Collect', 'test', 'test', '1.0.0')
            foreach ($key in $Option.Keys) { $o.$key = $Option[$key] }
            $collector = [ExchangeLogReport.Collector]::new($store, $o)
            $job = [ExchangeLogReport.SourceJob]::new()
            $job.Index = 0; $job.Server = $Server; $job.Kind = 'PerfLog'; $job.Label = 'Performance log'; $job.Folder = $Lab.Folder; $job.Filter = '*.blg'
            $collector.Plan(@($job), [DateTime]::UtcNow.AddDays(-14))
            $log = [Collections.Generic.List[string]]::new()
            $rows = [Collections.Generic.List[object]]::new()
            $error = $null
            if ($job.Files.Count) {
                $run = $collector.Start(@($job))
                $watch = [Diagnostics.Stopwatch]::StartNew()
                $stopped = $false
                while (-not $run.Wait(100)) {
                    foreach ($l in $run.TakeLog()) { $log.Add($l) }
                    foreach ($j in $run.TakeFinished()) { $rows.Add($j) }
                    if ($StopAfterMs -gt 0 -and -not $stopped -and $watch.ElapsedMilliseconds -gt $StopAfterMs) { $run.Stop(); $stopped = $true }
                }
                foreach ($l in $run.TakeLog()) { $log.Add($l) }
                foreach ($j in $run.TakeFinished()) { $rows.Add($j) }
                $error = $run.Error
            }
            [void]$collector.Complete()
            $store.EndRun($o.RunId, 'Completed', 0, 0, 0, 0, 0, $null)
            [pscustomobject]@{ Log = $log.ToArray(); Text = ($log -join "`n"); Job = $job; Finished = $rows.ToArray(); Error = $error }
        }
        finally { $store.Dispose() }
    }
    function Get-Rows([string]$Database, [string]$Sql) {
        $store = [ExchangeLogReport.Store]::new($Database, $false, 'synthetic')
        try { return , @($store.Query($Sql, $null).Rows | ForEach-Object { , $_ }) } finally { $store.Dispose() }
    }
    function Get-Value([string]$Database, [string]$Sql) { $r = Get-Rows $Database $Sql; if ($r.Count) { $r[0][0] } else { $null } }
    function Get-WorkFiles($Lab) { @(Get-ChildItem -LiteralPath $Lab.Dir -Filter 'perflog-*.csv' -Force -ErrorAction SilentlyContinue) }
    # A program that stands for relog.exe: it writes its arguments and its folder to a file, waits, then ends with a code.
    function New-FakeRelog([string]$Name, [int]$Seconds, [int]$ExitCode, [string]$Dump = $null) {
        $path = Join-Path $TestDrive "$Name.cmd"
        $lines = @('@echo off')
        if ($Dump) { $lines += "echo %* > `"$Dump`""; $lines += "echo %CD% >> `"$Dump`"" }
        $lines += 'echo Operation completed successfully'
        if ($Seconds -gt 0) { $lines += "ping -n $($Seconds + 1) 127.0.0.1 >nul" }
        $lines += "exit /b $ExitCode"
        [IO.File]::WriteAllLines($path, $lines)
        $path
    }
    # A stand-in for relog.exe that copies a prepared CSV to the output path it is given (the argument after -o), after an optional wait, then ends with a code.
    function New-CsvRelog([string]$Name, [string]$Csv, [int]$Seconds = 0, [int]$ExitCode = 0) {
        $path = Join-Path $TestDrive "$Name.cmd"
        $lines = @('@echo off', ':next', 'if "%~1"=="" goto done', 'if /i "%~1"=="-o" goto copy', 'shift', 'goto next', ':copy', "copy /y `"$Csv`" `"%~2`" >nul", ':done')
        if ($Seconds -gt 0) { $lines += "ping -n $($Seconds + 1) 127.0.0.1 >nul" }
        $lines += "exit /b $ExitCode"
        [IO.File]::WriteAllLines($path, $lines)
        $path
    }
    # A file with the name and the times of a segment, whatever it holds: for the stand-in of relog, which never reads it.
    function New-DummySegment([string]$Folder, [datetime]$Start, [int]$Bytes = 4096, [int]$Minutes = 120) {
        [void][IO.Directory]::CreateDirectory($Folder)
        $path = Join-Path $Folder (Get-SegmentName $Start)
        [IO.File]::WriteAllBytes($path, [byte[]]::new($Bytes))
        [IO.File]::SetCreationTimeUtc($path, $Start)
        [IO.File]::SetLastWriteTimeUtc($path, $Start.AddMinutes($Minutes))
        $path
    }
}

AfterAll { Set-RelogProgram $null }

Describe 'The counters of the performance log' {
    It 'are sixteen, written out, with no wildcard' {
        $paths = Invoke-Internal 'ExchangeLogReport.PerfLogCounters' 'get_Paths'
        $paths.Count | Should -Be 16
        ($paths | Select-Object -Unique).Count | Should -Be 16
        foreach ($p in $paths) { $p | Should -Match '^\\MSExchangeTransport (Queues\(_total\)|ResourceThrottling\((edgetransport|msexchangefrontendtransport|msexchangedelivery|msexchangesubmission)\))\\[A-Za-z: ()-]+$' }
        ($paths -join '').Contains('*') | Should -BeFalse
        @($paths | Where-Object { $_ -like '*Backpressure*' }).Count | Should -Be 4
    }
    It 'map to fixed metrics: poison and submission as the queue log, the others new' {
        $metrics = foreach ($p in (Invoke-Internal 'ExchangeLogReport.PerfLogCounters' 'get_Paths')) { $m = 0; $args2 = @($p, $m); [void](Invoke-Internal 'ExchangeLogReport.PerfLogCounters' 'TryMetric' $args2); $args2[1] }
        ($metrics | Sort-Object) -join ',' | Should -BeExactly '2,3,6,7,8,9,10,11,12,13,14,15,16,17,18,19'
    }
    It 'match a column of the CSV after the machine name is dropped, whatever the case' {
        foreach ($case in @(@('\\EXCH01\MSExchangeTransport Queues(_total)\Submission Queue Length', 3), @('\\exch01.contoso.example\msexchangetransport queues(_TOTAL)\poison queue length', 2),
                @('\MSExchangeTransport ResourceThrottling(MSExchangeSubmission)\Backpressure: Current Sustained Time in seconds', 19))) {
            $a = @($case[0], 0)
            Invoke-Internal 'ExchangeLogReport.PerfLogCounters' 'TryMetric' $a | Should -BeTrue -Because $case[0]
            $a[1] | Should -Be $case[1]
        }
    }
    It 'refuse anything else: other instances, other objects, a path without its machine part, nothing' {
        foreach ($text in '\\EXCH01\MSExchangeTransport Queues(high priority)\Submission Queue Length', '\\EXCH01\Process(w3wp)\% Processor Time', '\\EXCH01', '\\EXCH01\MSExchangeTransport Queues(_total)\Submission Queue Length\extra', '', $null,
                '\\EXCH01\MSExchangeTransport SmtpAvailability(Default)\% Failures Due To Back Pressure') {
            $a = @($text, 0)
            Invoke-Internal 'ExchangeLogReport.PerfLogCounters' 'TryMetric' $a | Should -BeFalse -Because "$text"
        }
    }
    It 'are written under the metric names of the table once, and the queue log keeps its five' {
        $names = [ExchangeLogReport.Store].Assembly.GetType('ExchangeLogReport.QueueMetrics').GetMethod('MetricsOf').Invoke($null, @(2))
        @($names).Count | Should -Be 16
        $queue = [ExchangeLogReport.Store].Assembly.GetType('ExchangeLogReport.QueueMetrics').GetMethod('MetricsOf').Invoke($null, @(1))
        @($queue).Count | Should -Be 5
    }
}

Describe 'The program and the paths given to it' {
    It 'recognises the file name of a segment of Exchange, in any case, and nothing else' {
        foreach ($ok in 'ExchangeDiagnosticsDailyPerformanceLog_11201530.blg', 'exchangediagnosticsdailyperformancelog_00000000.BLG') { Invoke-Internal 'ExchangeLogReport.RelogProcess' 'IsSegmentName' @($ok) | Should -BeTrue -Because $ok }
        foreach ($bad in 'ExchangeDiagnosticsDailyPerformanceLog_1120153.blg', 'ExchangeDiagnosticsDailyPerformanceLog_112015300.blg', 'ExchangeDiagnosticsDailyPerformanceLog_11201530.blg ', "ExchangeDiagnosticsDailyPerformanceLog_11201530.blg`n",
                'ExchangeDiagnosticsDailyPerformanceLog_11201530.csv', 'x.blg', '-config', "ExchangeDiagnosticsDailyPerformanceLog_$([char]0x0661)$([char]0x0662)$([char]0x0663)$([char]0x0664)$([char]0x0665)$([char]0x0666)$([char]0x0667)$([char]0x0668).blg", '', $null) {
            Invoke-Internal 'ExchangeLogReport.RelogProcess' 'IsSegmentName' @($bad) | Should -BeFalse -Because "$bad"
        }
    }
    It 'accepts only an absolute local path or share, with no option, device, stream, wildcard or data source' {
        foreach ($ok in 'C:\Logs\x.blg', '\\EXCH01\c$\Program Files\Microsoft\Exchange Server\V15\Logging\Diagnostics\DailyPerformanceLogs\x.blg', 'd:\a b\c.blg') { Invoke-Internal 'ExchangeLogReport.RelogProcess' 'IsPlainAbsolutePath' @($ok) | Should -BeTrue -Because $ok }
        foreach ($bad in 'x.blg', '.\x.blg', '-config', '-q', 'SQL:Contoso!x', 'C:x.blg', '\\?\C:\x.blg', '\\.\C:\x.blg', '\\\x.blg', 'C:\a\..\b.blg', 'C:\a\x.blg:stream', 'C:\a\*.blg', 'C:\a\x?.blg', 'C:\a"b.blg', "C:\a`tb.blg", 'C:/a/x.blg', '', $null, ('C:\' + ('a' * 2000))) {
            Invoke-Internal 'ExchangeLogReport.RelogProcess' 'IsPlainAbsolutePath' @($bad) | Should -BeFalse -Because "$bad"
        }
    }
    It 'takes relog.exe from the system folder of the operating system' {
        Set-RelogProgram $null
        $exe = Invoke-Internal 'ExchangeLogReport.RelogProcess' 'Executable'
        if ($script:HasRelog) { $exe | Should -BeExactly (Join-Path ([Environment]::SystemDirectory) 'relog.exe') } else { $exe | Should -BeNullOrEmpty }
    }
    It 'has no configuration key, option or environment variable that names another program' {
        $options = [ExchangeLogReport.CollectorOptions].GetFields() | ForEach-Object Name
        ($options | Where-Object { $_ -match 'Relog|Executable|Program' }) | Should -BeNullOrEmpty
        $source = Get-Content -LiteralPath (Join-Path $script:Root 'src\Engine.CollectPerfLog.cs') -Raw
        $source | Should -Not -Match 'GetEnvironmentVariable|ExpandEnvironmentVariables|\bUseShellExecute\s*=\s*true'
        $source | Should -Match 'Environment\.SystemDirectory'
    }
}

Describe 'The managed reader of the CSV' {
    It 'keeps the counters of the list, drops the machine name, skips blank cells and ignores other columns' {
        $csv = Join-Path $TestDrive 'ok.csv'
        $cols = @($script:Sub, '\Processor(_Total)\% Processor Time', $script:Backlog, $script:Poison)
        Write-PerfCsv $csv $cols (New-Rows 6 { param($i) @($i, 99, $(if ($i -eq 0) { ' ' } else { 10 * $i }), 0) }) -Machine 'OTHER-SERVER'
        $r = Read-Csv $csv
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 6
        $r.Values | Should -Be 17
        ($r.Hours | ForEach-Object { $_.Metric } | Sort-Object) -join ',' | Should -BeExactly '2,3,15'
        $sub = $r.Hours | Where-Object Metric -EQ 3
        $sub.N | Should -Be 6; $sub.Sum | Should -Be 15; $sub.Max | Should -Be 5
        ($r.Hours | Where-Object Metric -EQ 15).Sum | Should -Be 150
    }
    It 'places the first sample on the creation time of the file, a French zone name in the header included' {
        $csv = Join-Path $TestDrive 'french.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 3 { param($i) @(7) }) $script:T0 -120 -Zone ('Heure d' + [char]0x2019 + [char]0xE9 + 't' + ' ' + [char]0xE0 + ' Paris')
        $r = Read-Csv $csv
        $r.Problem | Should -BeNullOrEmpty
        $r.Hours.Count | Should -Be 1
        $r.Hours[0].Hour | Should -Be $script:T0Ms
        $r.Result.FirstMs | Should -Be $script:T0Ms
        $r.Result.LastMs | Should -Be ($script:T0Ms + 120000)
    }
    It 'does not use the offset of the header: the times are the clock of the source, the header is the zone of the machine that ran relog' {
        # Source and collector in different zones. The sample times are those of the source; the header offset is the collector's; the history is the same in every case.
        # source offset (minutes, UTC = local + offset), collector offset in the header, what the former rule (header offset) would have been off by.
        $cases = @(
            @{ Source = 0; Header = 480; Off = 28800 },      # source UTC, collector Pacific
            @{ Source = -540; Header = 480; Off = 61200 },   # source Tokyo, collector Pacific
            @{ Source = -540; Header = -540; Off = 0 },      # source and collector Tokyo
            @{ Source = -540; Header = 0; Off = 32400 },     # source Tokyo, collector UTC
            @{ Source = -660; Header = -660; Off = 0 },      # source Australia Eastern in summer time, collector the same
            @{ Source = -660; Header = -540; Off = 7200 },   # the same source, collector Tokyo
            @{ Source = -660; Header = 0; Off = 39600 },     # the same source, collector UTC
            @{ Source = -60; Header = -120; Off = 3600 },    # source in winter time, collector in summer time at the day of the read (daylight saving on the collector)
            @{ Source = -120; Header = -60; Off = 3600 }     # source in summer time, collector back to winter time
        )
        $reference = $null
        foreach ($case in $cases) {
            $csv = Join-Path $TestDrive 'zones.csv'
            Write-PerfCsv $csv @($script:Sub, $script:Backlog) (New-Rows 120 { param($i) @(($i % 7), (2 * $i)) }) $script:T0 $case.Source -HeaderOffset $case.Header
            $r = Read-Csv $csv
            $label = "source $($case.Source), header $($case.Header)"
            $r.Problem | Should -BeNullOrEmpty -Because $label
            $r.Partial | Should -BeFalse -Because $label
            $r.Rows | Should -Be 120 -Because $label
            $r.Result.FirstMs | Should -Be $script:T0Ms -Because $label
            ([long]$r.Result.LastMs - [long]$r.Result.FirstMs) | Should -Be (119 * 60000) -Because $label
            $key = ($r.Hours | Sort-Object Hour, Metric | ForEach-Object { "$($_.Hour):$($_.Metric):$($_.N):$($_.Sum):$($_.Min):$($_.Max)" }) -join ';'
            if ($null -eq $reference) { $reference = $key } else { $key | Should -BeExactly $reference -Because $label }
        }
    }
    It 'takes the creation time of the file as the first sample whatever the first time says, and the differences for the others' {
        $csv = Join-Path $TestDrive 'base.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 5 { param($i) @(1) }) $script:T0 -60
        foreach ($created in $script:T0.AddHours(-30), $script:T0, $script:T0.AddMinutes(11), $script:T0.AddHours(7)) {
            $r = Read-Csv $csv $created $created.AddMinutes(5)
            $r.Problem | Should -BeNullOrEmpty
            $r.Result.FirstMs | Should -Be ([DateTimeOffset]::new($created).ToUnixTimeMilliseconds())
            $r.Result.LastMs | Should -Be ([DateTimeOffset]::new($created.AddMinutes(4)).ToUnixTimeMilliseconds())
            $r.Partial | Should -BeFalse
        }
    }
    It 'refuses a segment whose creation time is after its first sample: no server is more than 12 hours behind UTC' {
        $csv = Join-Path $TestDrive 'created-late.csv'
        # The source is in UTC: the first sample says T0, and the file was created 13 hours later.
        Write-PerfCsv $csv @($script:Sub) (New-Rows 5 { param($i) @(1) }) $script:T0 0
        $late = Read-Csv $csv $script:T0.AddHours(13) $script:T0.AddHours(14)
        $late.Problem | Should -Be 'the creation time of the segment is after its first sample'
        $late.Rows | Should -Be 0
        # The same file created 11 hours after its first sample is a server of the Pacific, whose clock is 11 hours behind UTC: read.
        (Read-Csv $csv $script:T0.AddHours(11) $script:T0.AddHours(12)).Problem | Should -BeNullOrEmpty
        # A clock 12 hours behind UTC (the last zone) is read, one 13 hours behind is not a zone.
        Write-PerfCsv $csv @($script:Sub) (New-Rows 5 { param($i) @(1) }) $script:T0 720
        (Read-Csv $csv $script:T0 $script:T0.AddHours(1)).Problem | Should -BeNullOrEmpty
        Write-PerfCsv $csv @($script:Sub) (New-Rows 5 { param($i) @(1) }) $script:T0 780
        (Read-Csv $csv $script:T0 $script:T0.AddHours(1)).Problem | Should -Be 'the creation time of the segment is after its first sample'
        # A creation time long before the first sample is not refused.
        Write-PerfCsv $csv @($script:Sub) (New-Rows 5 { param($i) @(1) }) $script:T0 0
        (Read-Csv $csv $script:T0.AddHours(-30) $script:T0.AddHours(-29)).Problem | Should -BeNullOrEmpty
    }
    It 'refuses a segment whose creation time is after its last write, and reads one created at the instant of its last write' {
        $csv = Join-Path $TestDrive 'created-after-write.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 5 { param($i) @(1) }) $script:T0 -60
        $r = Read-Csv $csv $script:T0.AddMinutes(61) $script:T0.AddMinutes(60)
        $r.Problem | Should -Be 'the creation time of the segment is after its last write'
        $r.Rows | Should -Be 0
        (Read-Csv $csv $script:T0 $script:T0).Problem | Should -BeNullOrEmpty
        (Read-Csv $csv $script:T0.AddMinutes(60) $script:T0.AddMinutes(60)).Problem | Should -BeNullOrEmpty
    }
    It 'refuses a header without the performance CSV title, and a file with nothing usable; an offset in the header is not needed' {
        $csv = Join-Path $TestDrive 'bad.csv'
        [IO.File]::WriteAllText($csv, "`"Time`",`"\\X\MSExchangeTransport Queues(_total)\Submission Queue Length`"`r`n`"11/20/2026 08:00:00.000`",`"1`"`r`n")
        (Read-Csv $csv).Problem | Should -Match 'header'
        foreach ($title in '(PDH-CSV 4.0) (Zone)', '(PDH-CSV 4.0) (Zone)(99999)', '(PDH-CSV 4.0)') {
            $local = $script:T0.ToString('MM/dd/yyyy HH:mm:ss.fff', [Globalization.CultureInfo]::InvariantCulture)
            [IO.File]::WriteAllText($csv, "`"$title`",`"\\X\MSExchangeTransport Queues(_total)\Submission Queue Length`"`r`n`"$local`",`"1`"`r`n")
            $r = Read-Csv $csv
            $r.Problem | Should -BeNullOrEmpty -Because $title
            $r.Rows | Should -Be 1
        }
        [IO.File]::WriteAllText($csv, '')
        (Read-Csv $csv).Problem | Should -Not -BeNullOrEmpty
        Write-PerfCsv $csv @('\Processor(_Total)\% Processor Time') (New-Rows 3 { param($i) @(1) })
        (Read-Csv $csv).Problem | Should -Match 'none of the counters'
        Write-PerfCsv $csv @($script:Sub) @()
        (Read-Csv $csv).Problem | Should -Match 'no sample'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 3 { param($i) @(' ') })
        (Read-Csv $csv).Problem | Should -Match 'no value'
    }
    It 'refuses figures that are not queue lengths and counts them' {
        $csv = Join-Path $TestDrive 'values.csv'
        $figures = @('-1', '100000001', '1e400', 'NaN', 'abc', '99999999', '0', '12,5', '3.5', '1E3')
        Write-PerfCsv $csv @($script:Sub) (New-Rows $figures.Count { param($i) @($figures[$i]) })
        $r = Read-Csv $csv
        $r.Problem | Should -BeNullOrEmpty
        $r.Values | Should -Be 4
        $r.Refused | Should -Be 2
        $r.Noise | Should -Be 4
        $r.Hours[0].Max | Should -Be 99999999
    }
    It 'reads with the invariant culture: a decimal point, never a comma, whatever the culture of the process' {
        $csv = Join-Path $TestDrive 'culture.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 2 { param($i) @('2.5') })
        $saved = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            $r = Read-Csv $csv
        }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
        $r.Hours[0].Sum | Should -Be 5
    }
    It 'stops at a sample after the last write of the file, and marks the segment partial' {
        $csv = Join-Path $TestDrive 'window.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 120 { param($i) @(1) })
        $r = Read-Csv $csv $script:T0 $script:T0.AddMinutes(30)
        $r.Partial | Should -BeTrue
        $r.Rows | Should -BeLessOrEqual 41
        $r.Rows | Should -BeGreaterOrEqual 30
        $whole = Read-Csv $csv $script:T0 $script:T0.AddMinutes(120)
        $whole.Partial | Should -BeFalse
        $whole.Rows | Should -Be 120
    }
    It 'marks a segment partial when its samples end well before its last write (a truncated log)' {
        $csv = Join-Path $TestDrive 'short.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 60 { param($i) @(1) })
        $r = Read-Csv $csv $script:T0 $script:T0.AddHours(2)
        $r.Problem | Should -BeNullOrEmpty
        $r.Partial | Should -BeTrue
        (Read-Csv $csv $script:T0 $script:T0.AddMinutes(61)).Partial | Should -BeFalse
    }
    It 'keeps the samples in order across a change of hour of the clock of the source, either way, whatever the zone of the collector' {
        $csv = Join-Path $TestDrive 'dst.csv'
        # Spring forward: the local clock jumps from 01:59 to 03:00 while one minute passes.
        $lines = @('"(PDH-CSV 4.0) (Pacific Standard Time)(480)","\\EXCH01\MSExchangeTransport Queues(_total)\Submission Queue Length"')
        foreach ($t in '03/29/2026 01:58:00.000', '03/29/2026 01:59:00.000', '03/29/2026 03:00:00.000', '03/29/2026 03:01:00.000') { $lines += '"' + $t + '","4"' }
        [IO.File]::WriteAllLines($csv, $lines)
        $created = [DateTime]::SpecifyKind([DateTime]::new(2026, 3, 29, 0, 58, 0), 'Utc')
        $r = Read-Csv $csv $created $created.AddMinutes(4)
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 4
        $r.Partial | Should -BeFalse
        ([long]$r.Result.LastMs - [long]$r.Result.FirstMs) | Should -Be 180000
        # Fall back: 02:59 (summer) is followed by 02:00 (winter).
        $lines = @('"(PDH-CSV 4.0) (Pacific Daylight Time)(420)","\\EXCH01\MSExchangeTransport Queues(_total)\Submission Queue Length"')
        foreach ($t in '10/25/2026 02:58:00.000', '10/25/2026 02:59:00.000', '10/25/2026 02:00:00.000', '10/25/2026 02:01:00.000') { $lines += '"' + $t + '","4"' }
        [IO.File]::WriteAllLines($csv, $lines)
        $created = [DateTime]::SpecifyKind([DateTime]::new(2026, 10, 25, 0, 58, 0), 'Utc')
        $r = Read-Csv $csv $created $created.AddMinutes(4)
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 4
        ([long]$r.Result.LastMs - [long]$r.Result.FirstMs) | Should -Be 180000
    }
    It 'ends the read at a later gap or a forward jump that is not a change of hour, and keeps what came before' {
        $csv = Join-Path $TestDrive 'gap.csv'
        $rows = @(New-Rows 10 { param($i) @(1) }) + @(New-Rows 5 { param($i) @(1) } | ForEach-Object { [pscustomobject]@{ At = 3600 * 5 + $_.At; Cells = $_.Cells } })
        Write-PerfCsv $csv @($script:Sub) $rows
        $r = Read-Csv $csv
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 10
        $r.Partial | Should -BeTrue
        # A jump of 9 hours (the zone of the source changed inside the segment): the same.
        $rows = @(New-Rows 10 { param($i) @(1) }) + @(New-Rows 5 { param($i) @(1) } | ForEach-Object { [pscustomobject]@{ At = 9 * 3600 + 600 + $_.At; Cells = $_.Cells } })
        Write-PerfCsv $csv @($script:Sub) $rows
        $r = Read-Csv $csv
        $r.Rows | Should -Be 10
        $r.Partial | Should -BeTrue
    }
    It 'keeps the samples before a step back in time that no change of hour explains, and marks the segment partial' {
        $csv = Join-Path $TestDrive 'back.csv'
        # Time going back by a few minutes (not an hour) after ten samples.
        $rows = @(New-Rows 10 { param($i) @(1) }) + @([pscustomobject]@{ At = 300; Cells = @(1) }, [pscustomobject]@{ At = 360; Cells = @(1) })
        Write-PerfCsv $csv @($script:Sub) $rows
        $r = Read-Csv $csv $script:T0 $script:T0.AddMinutes(10)
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 10
        $r.Values | Should -Be 10
        $r.Partial | Should -BeTrue
        # Time going back by 9 hours (the zone of the source moved back inside the segment): the same.
        $rows = @(New-Rows 10 { param($i) @(1) }) + @([pscustomobject]@{ At = 540 - 9 * 3600; Cells = @(1) })
        Write-PerfCsv $csv @($script:Sub) $rows
        $r = Read-Csv $csv $script:T0 $script:T0.AddMinutes(10)
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 10
        $r.Partial | Should -BeTrue
    }
    It 'refuses the whole segment only when the series is not consistent from its start: the first step is a gap or goes back' {
        $csv = Join-Path $TestDrive 'inconsistent.csv'
        Write-PerfCsv $csv @($script:Sub) @([pscustomobject]@{ At = 300; Cells = @(1) }, [pscustomobject]@{ At = 120; Cells = @(1) }, [pscustomobject]@{ At = 180; Cells = @(1) })
        (Read-Csv $csv).Problem | Should -Match 'first two samples'
        # The first step is a gap: the samples are not the continuous series of the collector.
        $rows = @([pscustomobject]@{ At = 0; Cells = @(1) }, [pscustomobject]@{ At = 3 * 3600; Cells = @(1) }, [pscustomobject]@{ At = 3 * 3600 + 60; Cells = @(1) })
        Write-PerfCsv $csv @($script:Sub) $rows
        (Read-Csv $csv).Problem | Should -Match 'first two samples'
        # A step of exactly 15 minutes is a step, one second more is a gap.
        Write-PerfCsv $csv @($script:Sub) @([pscustomobject]@{ At = 0; Cells = @(1) }, [pscustomobject]@{ At = 900; Cells = @(1) }, [pscustomobject]@{ At = 1800; Cells = @(1) })
        $r = Read-Csv $csv $script:T0 $script:T0.AddMinutes(31)
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 3
        Write-PerfCsv $csv @($script:Sub) @([pscustomobject]@{ At = 0; Cells = @(1) }, [pscustomobject]@{ At = 901; Cells = @(1) })
        (Read-Csv $csv).Problem | Should -Match 'first two samples'
        # A lone sample is a series of one.
        Write-PerfCsv $csv @($script:Sub) @([pscustomobject]@{ At = 0; Cells = @(4) })
        $r = Read-Csv $csv $script:T0 $script:T0.AddMinutes(1)
        $r.Problem | Should -BeNullOrEmpty
        $r.Rows | Should -Be 1
    }
    It 'counts a repeated time as noise and an unreadable time as noise' {
        $csv = Join-Path $TestDrive 'noise.csv'
        $rows = @(New-Rows 3 { param($i) @(1) }) + @([pscustomobject]@{ At = 120; Cells = @(1) }) + @(New-Rows 2 { param($i) @(1) } | ForEach-Object { [pscustomobject]@{ At = 180 + $_.At; Cells = $_.Cells } })
        Write-PerfCsv $csv @($script:Sub) $rows
        $lines = [IO.File]::ReadAllLines($csv, [Text.Encoding]::Default)
        $lines += '"not a time","1"'
        [IO.File]::WriteAllLines($csv, $lines, [Text.Encoding]::Default)
        $r = Read-Csv $csv $script:T0 $script:T0.AddMinutes(5)
        $r.Rows | Should -Be 5
        $r.Noise | Should -Be 2
        $r.Partial | Should -BeFalse
    }
    It 'refuses a line that is too long and a header with too many columns' {
        $csv = Join-Path $TestDrive 'long.csv'
        Write-PerfCsv $csv @($script:Sub) (New-Rows 4 { param($i) @(1) })
        $lines = [IO.File]::ReadAllLines($csv, [Text.Encoding]::Default)
        $lines = @($lines[0], $lines[1], ('"x",' + ('"1",' * 20000)), $lines[2], $lines[3], $lines[4])
        [IO.File]::WriteAllLines($csv, $lines, [Text.Encoding]::Default)
        $r = Read-Csv $csv
        $r.Rows | Should -Be 4
        $r.Refused | Should -Be 1
        $r.Partial | Should -BeTrue
        $columns = 1..70 | ForEach-Object { "\Object$_(inst)\Counter" }
        Write-PerfCsv $csv (@($script:Sub) + $columns) (New-Rows 3 { param($i) @(1) })
        (Read-Csv $csv).Problem | Should -Match 'too many columns'
        # A first line of 9 MB.
        [IO.File]::WriteAllText($csv, ('"(PDH-CSV 4.0) (Z)(0)"' + (',"x"' * 3000000)) + "`r`n")
        (Read-Csv $csv).Problem | Should -Match 'too long'
    }
    It 'stops at the row limit and marks the segment partial' {
        $csv = Join-Path $TestDrive 'rows.csv'
        $sb = [Text.StringBuilder]::new()
        [void]$sb.Append("`"(PDH-CSV 4.0) (Z)(0)`",`"\\X\MSExchangeTransport Queues(_total)\Submission Queue Length`"`r`n")
        $t = $script:T0
        for ($i = 0; $i -lt 100050; $i++) { [void]$sb.Append('"' + $t.AddSeconds($i * 10).ToString('MM/dd/yyyy HH:mm:ss.fff', [Globalization.CultureInfo]::InvariantCulture) + '","1"' + "`r`n") }
        [IO.File]::WriteAllText($csv, $sb.ToString())
        $r = Read-Csv $csv $script:T0 $script:T0.AddDays(20)
        $r.Rows | Should -Be 100000
        $r.Partial | Should -BeTrue
    }
    It 'ignores a duplicate column of the same counter and keeps the first' {
        $csv = Join-Path $TestDrive 'dup.csv'
        Write-PerfCsv $csv @($script:Sub, $script:Sub) (New-Rows 3 { param($i) @(1, 500) })
        $r = Read-Csv $csv
        $r.Hours[0].Max | Should -Be 1
    }
    It 'rejects a column whose path only looks like a counter of the list' {
        $csv = Join-Path $TestDrive 'lookalike.csv'
        Write-PerfCsv $csv @('\MSExchangeTransport Queues(_total)\Submission Queue Length2', '\MSExchangeTransport Queues(_total2)\Poison Queue Length') (New-Rows 3 { param($i) @(1, 1) })
        (Read-Csv $csv).Problem | Should -Match 'none of the counters'
    }
}

Describe 'Segments, as the collection reads them' -Skip:(-not $script:HasRelog) {
    BeforeAll {
        $script:Lab = New-PerfLab 'main'
        $script:Older = $script:T0
        $script:Newer = $script:T0.AddHours(3)
        New-Segment $script:Lab.Folder (Get-SegmentName $script:Older) $script:Older 120 | Out-Null
        New-Segment $script:Lab.Folder (Get-SegmentName $script:Newer) $script:Newer 30 -Active | Out-Null
        $script:StartsBefore = Get-Starts
        $script:First = Invoke-PerfRun $script:Lab
        $script:StartsFirst = Get-Starts
        $script:H = $script:T0Ms
    }
    It 'reads the closed segment and leaves the newest one (the one that may still be written)' {
        $script:First.Error | Should -BeNullOrEmpty
        $script:StartsFirst - $script:StartsBefore | Should -Be 1
        $script:First.Text | Should -Match 'ExchangeDiagnosticsDailyPerformanceLog_\d{8}\.blg: performance log read, \d+ bytes'
        @($script:First.Log | Where-Object { $_ -like '*performance log read*' }).Count | Should -Be 1
    }
    It 'writes one execution log line per segment with the exit code in hexadecimal, the samples and the counters present' {
        $line = $script:First.Log | Where-Object { $_ -like '*performance log read*' }
        $line | Should -Match '^INFO\|EXCH01 ExchangeDiagnosticsDailyPerformanceLog_'
        $line | Should -Match 'exit code 0x00000000'
        $line | Should -Match ', \d+(\.\d)? s, '
        $line | Should -Match '480 value\(s\) in 120 sample\(s\), 4 of 16 counters present'
        $line | Should -Not -Match 'partially'
    }
    It 'stores the figures under source 2, the configured server, the UTC hour and the 5-minute bucket' {
        $h = $script:H
        $sub = (Get-Rows $script:Lab.Database "SELECT n,sum,min,max FROM queue_stat_hour WHERE hour_ms=$h AND server='EXCH01' AND metric=3 AND source=2")[0]
        $sub[0] | Should -Be 60; $sub[1] | Should -Be 174; $sub[2] | Should -Be 0; $sub[3] | Should -Be 6
        $queued = (Get-Rows $script:Lab.Database "SELECT n,sum,max FROM queue_stat_hour WHERE hour_ms=$h AND metric=15 AND source=2")[0]
        $queued[0] | Should -Be 60; $queued[1] | Should -Be 3540; $queued[2] | Should -Be 118
        (Get-Value $script:Lab.Database "SELECT max FROM queue_stat_hour WHERE hour_ms=$h AND metric=16 AND source=2") | Should -Be 5
        (Get-Value $script:Lab.Database "SELECT COUNT(*) FROM queue_stat_hour WHERE hour_ms=$($h + 3600000) AND source=2") | Should -Be 4
        $five = (Get-Rows $script:Lab.Database "SELECT n,sum FROM queue_stat_5m WHERE bucket_ms=$($h + 300000) AND metric=3 AND source=2")[0]
        $five[0] | Should -Be 5; $five[1] | Should -Be 14
        (Get-Value $script:Lab.Database "SELECT COUNT(DISTINCT server) FROM queue_stat_hour") | Should -Be 1
        (Get-Value $script:Lab.Database "SELECT COUNT(*) FROM queue_stat_hour WHERE source<>2") | Should -Be 0
        (Get-Value $script:Lab.Database "SELECT hist IS NOT NULL FROM queue_stat_hour WHERE hour_ms=$h AND metric=3 AND source=2") | Should -Be 1
    }
    It 'names the metrics it wrote' {
        $names = Get-Rows $script:Lab.Database 'SELECT id,name FROM queue_metric ORDER BY id'
        ($names | ForEach-Object { "$($_[0])=$($_[1])" }) -join ',' | Should -BeExactly '2=Poison,3=SubmissionQueue,6=Unreachable,7=InternalDeliveryQueue,8=ExternalDeliveryQueue,9=InternalLargestQueue,10=ExternalLargestQueue,11=RetryMailboxQueue,12=InternalRetryQueue,13=ExternalRetryQueue,14=RetryNonSmtpQueue,15=MessagesQueuedForDelivery,16=BackPressureEdgeTransport,17=BackPressureFrontEndTransport,18=BackPressureDelivery,19=BackPressureSubmission'
    }
    It 'ends the row of the source: one file read, its bytes, no error' {
        $script:First.Job.Done | Should -BeTrue
        $script:First.Finished.Count | Should -Be 1
        $script:First.Job.FilesRead | Should -Be 1
        $script:First.Job.Errors | Should -Be 0
        $script:First.Job.Bytes | Should -BeGreaterThan 1000
    }
    It 'records the segment as read to its end, so that it is applied once' {
        $row = (Get-Rows $script:Lab.Database "SELECT offset,size,lines,kept FROM source_file WHERE kind='PerfLog' AND path LIKE '%_$($script:Older.ToString('MMddHHmm')).blg'")[0]
        $row[0] | Should -Be $row[1]
        $row[1] | Should -BeGreaterThan 1000
        $row[3] | Should -Be 480
        $before = Get-Value $script:Lab.Database 'SELECT SUM(n) FROM queue_stat_hour'
        $starts = Get-Starts
        $again = Invoke-PerfRun $script:Lab
        (Get-Starts) | Should -Be $starts
        (Get-Value $script:Lab.Database 'SELECT SUM(n) FROM queue_stat_hour') | Should -Be $before
        $again.Text | Should -Not -Match 'performance log read'
    }
    It 'does not leave a work file or a file that was not there' {
        Get-WorkFiles $script:Lab | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $script:Lab.Folder -Force | ForEach-Object Name | Sort-Object) -join ',' | Should -BeExactly ((@((Get-SegmentName $script:Older), (Get-SegmentName $script:Newer)) | Sort-Object) -join ',')
    }
    It 'sees the newest segment only after it stopped changing, and then reads it once' {
        $path = Join-Path $script:Lab.Folder (Get-SegmentName $script:Newer)
        # Written now: never read. Written 2 hours ago, seen unchanged at an earlier collection: read.
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddHours(-2))
        $starts = Get-Starts
        $run = Invoke-PerfRun $script:Lab
        (Get-Starts) | Should -Be $starts
        $run = Invoke-PerfRun $script:Lab
        (Get-Starts) | Should -Be ($starts + 1)
        $run.Text | Should -Match 'performance log read'
    }
}

Describe 'Which segments are never read' -Skip:(-not $script:HasRelog) {
    It 'leaves a file whose name is not the one of the Exchange collector set, and the segment being written' {
        $lab = New-PerfLab 'names'
        foreach ($name in 'other.blg', 'ExchangeDiagnosticsDailyPerformanceLog_1.blg', 'ExchangeDiagnosticsPerformanceLog_11201530.blg', 'ExchangeDiagnosticsDailyPerformanceLog_11201530.blg.blg') {
            [IO.File]::WriteAllBytes((Join-Path $lab.Folder $name), [byte[]](1..200))
        }
        New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 20 -Active | Out-Null
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be $starts
        (Get-Value $lab.Database "SELECT COUNT(*) FROM queue_stat_hour") | Should -Be 0
        $run.Job.Done | Should -BeTrue
    }
    It 'does not read a segment of length zero' {
        $lab = New-PerfLab 'empty'
        $zero = Join-Path $lab.Folder (Get-SegmentName $script:T0)
        [IO.File]::WriteAllBytes($zero, [byte[]]@())
        [IO.File]::SetCreationTimeUtc($zero, $script:T0)
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(1)) $script:T0.AddHours(1) 20 -Active | Out-Null
        $starts = Get-Starts
        Invoke-PerfRun $lab | Out-Null
        (Get-Starts) | Should -Be $starts
    }
    It 'never reads a segment created after its last write (a copy or a restore), with one warning, and starts nothing for it' {
        $lab = New-PerfLab 'created-late'
        $path = New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 20
        [IO.File]::SetCreationTimeUtc($path, $script:T0.AddHours(2))
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(5)) $script:T0.AddHours(5) 10 -Active | Out-Null
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be $starts
        $run.Text | Should -Match 'WARN\|EXCH01 ExchangeDiagnosticsDailyPerformanceLog_\d{8}\.blg: the performance log segment is skipped \(created after its last write\)'
        $run.Job.Errors | Should -Be 1
        (Get-Value $lab.Database "SELECT COUNT(*) FROM queue_stat_hour") | Should -Be 0
        (Invoke-PerfRun $lab).Text | Should -Not -Match 'skipped'
    }
    It 'reads nothing and starts nothing when the folder has no segment, or does not exist' {
        $lab = New-PerfLab 'none'
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab
        $run.Job.FolderFound | Should -BeTrue
        $lab2 = [pscustomobject]@{ Dir = $lab.Dir; Folder = Join-Path $lab.Dir 'missing'; Database = $lab.Database }
        $run = Invoke-PerfRun $lab2
        $run.Job.FolderFound | Should -BeFalse
        (Get-Starts) | Should -Be $starts
    }
    It 'skips for good a segment above the size limit, with one warning, and starts nothing for it' {
        $lab = New-PerfLab 'big'
        $a = New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 20
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(3)) $script:T0.AddHours(3) 10 -Active | Out-Null
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab @{ PerfLogMaxSegmentBytes = 1000 }
        (Get-Starts) | Should -Be $starts
        $run.Text | Should -Match 'WARN\|EXCH01 ExchangeDiagnosticsDailyPerformanceLog_\d{8}\.blg: the performance log segment is skipped \(larger than the size limit\)'
        $run.Job.Errors | Should -Be 1
        (Get-Value $lab.Database "SELECT offset=size FROM source_file WHERE kind='PerfLog' AND path LIKE '%$(Split-Path $a -Leaf)'") | Should -Be 1
        $again = Invoke-PerfRun $lab @{ PerfLogMaxSegmentBytes = 1000 }
        $again.Text | Should -Not -Match 'skipped'
    }
    It 'reads at most the number of segments per server and day that the ceiling says, oldest first' {
        $lab = New-PerfLab 'day'
        $names = foreach ($h in 0, 1, 2) { $s = $script:T0.AddMinutes(10 * $h); New-Segment $lab.Folder (Get-SegmentName $s) $s 5 | Out-Null; Get-SegmentName $s }
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(5)) $script:T0.AddHours(5) 5 -Active | Out-Null
        $run = Invoke-PerfRun $lab @{ PerfLogSegmentsPerDay = 2 }
        @($run.Log | Where-Object { $_ -like '*performance log read*' -or $_ -like '*performance log not read*' }).Count | Should -Be 2
        $run.Text | Should -Match 'more than 2 performance log segments were created on one day'
        $line = @($run.Log | Where-Object { $_ -like '*: performance log read*' })
        $line[0] | Should -Match $names[0]
        $line[1] | Should -Match $names[1]
    }
    It 'reads the oldest segments first, one at a time' {
        $lab = New-PerfLab 'order'
        $stamps = 0, 1, 2 | ForEach-Object { $script:T0.AddHours(-24 * (2 - $_)) }
        foreach ($s in $stamps) { New-Segment $lab.Folder (Get-SegmentName $s) $s 5 | Out-Null }
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(3)) $script:T0.AddHours(3) 5 -Active | Out-Null
        $run = Invoke-PerfRun $lab
        $read = @($run.Log | Where-Object { $_ -like '*performance log read*' } | ForEach-Object { [regex]::Match($_, '_(\d{8})\.blg').Groups[1].Value })
        $read.Count | Should -Be 3
        $read | Should -Be @($stamps | ForEach-Object { $_.ToString('MMddHHmm') })
    }
}

Describe 'Relog as a child process' -Skip:(-not $script:HasRelog) {
    BeforeAll {
        $script:Fresh = {
            param([string]$Name, [int]$Segments = 1)
            $lab = New-PerfLab $Name
            for ($i = 0; $i -lt $Segments; $i++) { $s = $script:T0.AddHours(-24 * ($Segments - $i)); New-Segment $lab.Folder (Get-SegmentName $s) $s 10 | Out-Null }
            New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(3)) $script:T0.AddHours(3) 5 -Active | Out-Null
            $lab
        }
    }
    AfterEach { Set-RelogProgram $null }
    It 'is started with fixed options, the counter list, one absolute input path and an output path, from the system folder' {
        $lab = & $script:Fresh 'args'
        $dump = Join-Path $TestDrive 'args.txt'
        Set-RelogProgram (New-FakeRelog 'dump' 0 0 $dump)
        $run = Invoke-PerfRun $lab
        $text = [IO.File]::ReadAllText($dump)
        $text | Should -Match '-f csv'
        $text | Should -Match ' -y'
        $text | Should -Match ' -o "?[A-Za-z]:\\[^"]*perflog-[0-9a-f]{32}\.csv'
        ([regex]::Matches($text, '\.blg')).Count | Should -Be 1
        $text | Should -Match 'ExchangeDiagnosticsDailyPerformanceLog_\d{8}\.blg'
        foreach ($p in (Invoke-Internal 'ExchangeLogReport.PerfLogCounters' 'get_Paths')) { $text | Should -Match ([regex]::Escape($p)) }
        foreach ($forbidden in ' -q', ' -config', ' -cf', ' -a ', ' -f SQL', ' -b ', ' -e ') { $text | Should -Not -Match ([regex]::Escape($forbidden)) -Because $forbidden }
        # The folder of the child is the system folder, not the folder of the package, the logs or the database.
        $text.Trim().Split("`n")[-1].Trim() | Should -Be ([Environment]::SystemDirectory)
    }
    It 'decides on the exit code, never on what it prints: a message of success with a failing code is a failure, with its code in hexadecimal' {
        $lab = & $script:Fresh 'exit'
        Set-RelogProgram (New-FakeRelog 'fail' 0 5)
        $run = Invoke-PerfRun $lab
        $run.Text | Should -Match 'WARN\|EXCH01 [^:]+: performance log not read \(relog.exe ended with exit code 0x00000005\), \d+ bytes, [\d.]+ s, try 1 of 2: tried once more at the next collection\.'
        $run.Text | Should -Not -Match 'successfully'
        $run.Job.Errors | Should -Be 1
        $run.Job.FilesRead | Should -Be 0
        (Get-Value $lab.Database 'SELECT COUNT(*) FROM queue_stat_hour') | Should -Be 0
    }
    It 'does not take a success code without an output file for a success' {
        $lab = & $script:Fresh 'noout'
        Set-RelogProgram (New-FakeRelog 'zero' 0 0)
        $run = Invoke-PerfRun $lab
        $run.Text | Should -Match 'relog.exe wrote no output'
        (Get-Value $lab.Database 'SELECT COUNT(*) FROM queue_stat_hour') | Should -Be 0
    }
    It 'tries a failing segment once more at the next collection, then skips it for good and reports it once' {
        $lab = & $script:Fresh 'retry'
        Set-RelogProgram (New-FakeRelog 'fail2' 0 7)
        $first = Invoke-PerfRun $lab
        $first.Text | Should -Match 'try 1 of 2: tried once more'
        $starts = Get-Starts
        $second = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be ($starts + 1)
        $second.Text | Should -Match 'try 2 of 2: skipped\.'
        $starts = Get-Starts
        $third = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be $starts
        $third.Text | Should -BeNullOrEmpty
        (Get-Value $lab.Database "SELECT offset=size FROM source_file WHERE kind='PerfLog' AND (SELECT text FROM source_fields WHERE id=fields_id) LIKE '%skip=failed%'") | Should -Be 1
    }
    It 'stops relog at the time limit of the segment, with its whole tree, and records the failure' {
        $lab = & $script:Fresh 'limit'
        Set-RelogProgram (New-FakeRelog 'slow' 40 0)
        $pings = @(Get-Process ping -ErrorAction SilentlyContinue).Count
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $run = Invoke-PerfRun $lab @{ PerfLogSegmentSeconds = 1.5 }
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 25
        $run.Text | Should -Match 'the time limit was reached'
        @(Get-Process ping -ErrorAction SilentlyContinue).Count | Should -BeLessOrEqual $pings
        Get-WorkFiles $lab | Should -BeNullOrEmpty
        (Get-Value $lab.Database "SELECT (SELECT text FROM source_fields WHERE id=fields_id) FROM source_file WHERE kind='PerfLog' AND fields_id IS NOT NULL") | Should -Match 'attempts=1'
    }
    It 'stops relog when the collection is cancelled, and records nothing for the segment' {
        $lab = & $script:Fresh 'cancel'
        Set-RelogProgram (New-FakeRelog 'slow2' 40 0)
        $pings = @(Get-Process ping -ErrorAction SilentlyContinue).Count
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $run = Invoke-PerfRun $lab @{} 'EXCH01' 1500
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 25
        @(Get-Process ping -ErrorAction SilentlyContinue).Count | Should -BeLessOrEqual $pings
        $run.Text | Should -Not -Match 'performance log not read'
        (Get-Value $lab.Database "SELECT COUNT(*) FROM source_file WHERE kind='PerfLog' AND offset>0") | Should -Be 0
        Get-WorkFiles $lab | Should -BeNullOrEmpty
    }
    It 'starts a segment only while the time allowance of the collection is not used up' {
        $lab = & $script:Fresh 'allowance' 3
        Set-RelogProgram (New-FakeRelog 'two' 2 3)
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab @{ PerfLogRunSeconds = 1 }
        (Get-Starts) | Should -Be ($starts + 1)
        $run.Text | Should -Match 'time allowance of the performance logs is used up: 2 segment\(s\) wait for the next collection'
        $starts = Get-Starts
        Invoke-PerfRun $lab @{ PerfLogRunSeconds = 0 } | Out-Null
        (Get-Starts) | Should -Be $starts
    }
    It 'warns once and records nothing for a segment when relog.exe is not there' {
        $lab = & $script:Fresh 'absent' 2
        Set-RelogProgram (Join-Path $TestDrive 'no-such-relog.exe')
        $run = Invoke-PerfRun $lab
        @($run.Log | Where-Object { $_ -like '*relog.exe was not found*' }).Count | Should -Be 1
        $run.Job.Errors | Should -Be 1
        (Get-Value $lab.Database "SELECT COUNT(*) FROM source_file WHERE kind='PerfLog' AND (SELECT text FROM source_fields WHERE id=fields_id) LIKE 'perf1%'") | Should -Be 0
        (Get-Value $lab.Database "SELECT COUNT(*) FROM source_file WHERE kind='PerfLog' AND offset>0") | Should -Be 0
    }
    It 'warns once, does not count a failure against the segments, and stops when relog.exe cannot be started' {
        $lab = & $script:Fresh 'blocked' 2
        $notProgram = Join-Path $TestDrive 'not-a-program.exe'
        # An empty file: Windows refuses it with an error code. A file with text can open a message box that waits for a click.
        [IO.File]::WriteAllBytes($notProgram, [byte[]]::new(0))
        Set-RelogProgram $notProgram
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be ($starts + 1)
        @($run.Log | Where-Object { $_ -like '*relog.exe could not be started*' }).Count | Should -Be 1
        $run.Text | Should -Not -Match 'try 1 of 2'
        (Get-Value $lab.Database "SELECT COUNT(*) FROM source_file WHERE kind='PerfLog' AND (SELECT text FROM source_fields WHERE id=fields_id) LIKE 'perf1%'") | Should -Be 0
        Set-RelogProgram $null
        (Invoke-PerfRun $lab).Text | Should -Match 'performance log read'
    }
    It 'stops relog when the work file passes its cap' {
        $lab = & $script:Fresh 'cap'
        $run = Invoke-PerfRun $lab @{ PerfLogWorkFileBytes = 40 }
        $run.Text | Should -Match 'the work file passed its size limit'
        Get-WorkFiles $lab | Should -BeNullOrEmpty
        (Get-Value $lab.Database 'SELECT COUNT(*) FROM queue_stat_hour') | Should -Be 0
    }
    It 'does not start when the volume of the work folder cannot hold the cap twice' {
        $lab = & $script:Fresh 'space'
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab @{ PerfLogWorkFileBytes = 4503599627370496 }
        (Get-Starts) | Should -Be $starts
        $run.Text | Should -Match 'has less than \d+ MB free'
        $run.Text | Should -Match 'twice the limit of the work file'
        $run.Text | Should -Match 'the free space of the volume is what bounds it, and it is checked before every segment'
    }
    It 'refuses a work folder that is below a link, at any depth up to the root of the volume, and reads one that is not' {
        $real = Join-Path $TestDrive 'parents-real'; [void][IO.Directory]::CreateDirectory((Join-Path $real 'one\two'))
        $link = Join-Path $TestDrive 'parents-link'
        New-Item -ItemType Junction -Path $link -Target $real | Out-Null
        $starts = Get-Starts
        foreach ($deep in 'work', 'one\two\work', 'not-created\work') {
            $run = Invoke-PerfRun (& $script:Fresh ('parent-' + $deep.Length)) @{ PerfLogWorkFolder = (Join-Path $link $deep) }
            (Get-Starts) | Should -Be $starts -Because $deep
            $run.Text | Should -Match ([regex]::Escape("a folder above the work folder is a link that is not accepted ($link)")) -Because $deep
        }
        Test-Path -LiteralPath (Join-Path $real 'not-created') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $real 'work') | Should -BeFalse
        # Nothing was changed for a folder whose parents are plain folders.
        $lab = & $script:Fresh 'parent-plain'
        Set-RelogProgram (New-FakeRelog 'plainparent' 0 1)
        Invoke-PerfRun $lab @{ PerfLogWorkFolder = (Join-Path $lab.Dir 'one\two\work') } | Out-Null
        (Get-Starts) | Should -Be ($starts + 1)
        Remove-Item -LiteralPath $link -Force
    }
    It 'writes the work file in the folder given by the options, never in the temporary folder, and refuses a reparse point' {
        $lab = & $script:Fresh 'folder'
        $work = Join-Path $lab.Dir 'work'
        $dump = Join-Path $TestDrive 'folder-args.txt'
        Set-RelogProgram (New-FakeRelog 'dumpfolder' 0 1 $dump)
        Invoke-PerfRun $lab @{ PerfLogWorkFolder = $work } | Out-Null
        (Test-Path $work) | Should -BeTrue
        [IO.File]::ReadAllText($dump) | Should -Match ([regex]::Escape($work))
        [IO.File]::ReadAllText($dump) | Should -Not -Match ([regex]::Escape([IO.Path]::GetTempPath()) + 'perflog-')
        $real = Join-Path $lab.Dir 'real'; [void][IO.Directory]::CreateDirectory($real)
        $link = Join-Path $lab.Dir 'link'
        New-Item -ItemType Junction -Path $link -Target $real | Out-Null
        $starts = Get-Starts
        $run = Invoke-PerfRun (& $script:Fresh 'folder2') @{ PerfLogWorkFolder = $link }
        (Get-Starts) | Should -Be $starts
        $run.Text | Should -Match 'the work folder is a reparse point'
    }
    It 'keeps the work file in the protected temporary folder of the storage, away from the database, and removes it on a failure, a time limit and a cancellation' {
        $module = Get-Module ExchangeLogReport
        $settings = Import-ExlConfiguration -Path (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1') -Root $script:Root
        $temp = & $module { param($s) Get-ExlTempFolder -Settings $s } $settings
        (& $module { param($s) (Get-ExlCollectorOption -Settings $s -NowMs 0).PerfLogWorkFolder } $settings) | Should -Be $temp
        $lab = & $script:Fresh 'tempfolder'
        $work = Join-Path $lab.Dir 'tmp'
        $dump = Join-Path $TestDrive 'tempfolder-args.txt'
        Set-RelogProgram (New-FakeRelog 'dumptemp' 0 5 $dump)
        Invoke-PerfRun $lab @{ PerfLogWorkFolder = $work } | Out-Null
        [IO.File]::ReadAllText($dump) | Should -Match ([regex]::Escape($work))
        @(Get-ChildItem -LiteralPath $lab.Dir -Filter 'perflog-*.csv' -Force) | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $work -Filter 'perflog-*.csv' -Force) | Should -BeNullOrEmpty
        $limit = & $script:Fresh 'tempfolder-limit'
        Set-RelogProgram (New-FakeRelog 'slowtemp' 40 0)
        Invoke-PerfRun $limit @{ PerfLogWorkFolder = (Join-Path $limit.Dir 'tmp'); PerfLogSegmentSeconds = 1.5 } | Out-Null
        @(Get-ChildItem -LiteralPath (Join-Path $limit.Dir 'tmp') -Filter 'perflog-*.csv' -Force) | Should -BeNullOrEmpty
        $cancel = & $script:Fresh 'tempfolder-cancel'
        Set-RelogProgram (New-FakeRelog 'slowtemp2' 40 0)
        Invoke-PerfRun $cancel @{ PerfLogWorkFolder = (Join-Path $cancel.Dir 'tmp') } 'EXCH01' 1500 | Out-Null
        @(Get-ChildItem -LiteralPath (Join-Path $cancel.Dir 'tmp') -Filter 'perflog-*.csv' -Force) | Should -BeNullOrEmpty
        Get-WorkFiles $cancel | Should -BeNullOrEmpty
    }
    It 'sweeps the leftovers of a collection that was killed, and leaves the files that are not its own' {
        $lab = & $script:Fresh 'sweep'
        $old = Join-Path $lab.Dir ('perflog-' + ([guid]::NewGuid().ToString('N')) + '.csv')
        $recent = Join-Path $lab.Dir ('perflog-' + ([guid]::NewGuid().ToString('N')) + '.csv')
        $foreign = @('perflog-notes.csv', 'perflog-' + ('A' * 32) + '.csv', 'report.csv', 'perflog-' + ('0' * 32) + '.csv.keep') | ForEach-Object { Join-Path $lab.Dir $_ }
        foreach ($f in @($old, $recent) + $foreign) { [IO.File]::WriteAllText($f, 'x') }
        [IO.File]::SetLastWriteTimeUtc($old, [DateTime]::UtcNow.AddHours(-1))
        foreach ($f in $foreign) { [IO.File]::SetLastWriteTimeUtc($f, [DateTime]::UtcNow.AddHours(-1)) }
        Invoke-PerfRun $lab | Out-Null
        (Test-Path $old) | Should -BeFalse
        (Test-Path $recent) | Should -BeTrue
        foreach ($f in $foreign) { (Test-Path $f) | Should -BeTrue -Because $f }
    }
    It 'places the history of a segment on the creation time of its file, and says it is partial when the file lasts longer than its samples' {
        $lab = New-PerfLab 'anchored'
        $a = New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 20
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(3)) $script:T0.AddHours(3) 5 -Active | Out-Null
        [IO.File]::SetCreationTimeUtc($a, $script:T0.AddHours(-3))
        $run = Invoke-PerfRun $lab
        $run.Text | Should -Match 'performance log read partially'
        (Get-Value $lab.Database "SELECT n FROM queue_stat_hour WHERE hour_ms=$($script:T0Ms - 3 * 3600000) AND metric=3 AND source=2") | Should -Be 20
        (Get-Value $lab.Database "SELECT COUNT(*) FROM queue_stat_hour WHERE hour_ms>=$($script:T0Ms) AND source=2") | Should -Be 0
    }
    It 'marks a segment partial when the file times say it is longer than the samples, and keeps what is true' {
        $lab = New-PerfLab 'partial'
        $a = New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 30
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(3)) $script:T0.AddHours(3) 5 -Active | Out-Null
        [IO.File]::SetLastWriteTimeUtc($a, $script:T0.AddHours(2))
        $run = Invoke-PerfRun $lab
        $run.Text | Should -Match 'WARN\|EXCH01 [^:]+: performance log read partially'
        (Get-Value $lab.Database 'SELECT SUM(n) FROM queue_stat_hour WHERE metric=3') | Should -Be 30
        (Get-Value $lab.Database "SELECT (SELECT text FROM source_fields WHERE id=fields_id) FROM source_file WHERE kind='PerfLog' AND offset=size AND offset>0") | Should -Match 'partial=1'
        $starts = Get-Starts
        Invoke-PerfRun $lab | Out-Null
        (Get-Starts) | Should -Be $starts
    }
    It 'adds the figures of two segments that share an hour, as one segment would' {
        $lab = New-PerfLab 'share'
        $a = New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 30
        $b = New-Segment $lab.Folder (Get-SegmentName $script:T0.AddMinutes(30)) $script:T0.AddMinutes(30) 30
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(4)) $script:T0.AddHours(4) 5 -Active | Out-Null
        Invoke-PerfRun $lab | Out-Null
        $row = (Get-Rows $lab.Database "SELECT n,sum,max FROM queue_stat_hour WHERE hour_ms=$($script:T0Ms) AND metric=3 AND source=2")[0]
        $row[0] | Should -Be 60
        $row[1] | Should -Be 170
        $row[2] | Should -Be 6
    }
}

Describe 'Segments through a stand-in for relog' {
    BeforeAll {
        $script:StandIn = {
            param([string]$Name)
            $lab = New-PerfLab $Name
            New-DummySegment $lab.Folder $script:T0 | Out-Null
            $active = New-DummySegment $lab.Folder $script:T0.AddHours(3)
            [IO.File]::SetLastWriteTimeUtc($active, [DateTime]::UtcNow)   # the segment being written
            $lab
        }
        $script:Columns = @($script:Sub, $script:Backlog)
        $script:NoCounterExit = -2147481643   # 0x800007D5 as the signed code of a process
    }
    AfterEach { Set-RelogProgram $null }
    It 'puts the history of a source in another zone than the collector on the UTC hours of the creation time of the file' {
        $lab = & $script:StandIn 'zones'
        $csv = Join-Path $TestDrive 'tokyo-pacific.csv'
        Write-PerfCsv $csv $script:Columns (New-Rows 120 { param($i) @(($i % 7), (2 * $i)) }) $script:T0 -540 -HeaderOffset 480
        Set-RelogProgram (New-CsvRelog 'zones' $csv)
        $run = Invoke-PerfRun $lab
        $run.Text | Should -Match 'performance log read, 4096 bytes, [\d.]+ s, exit code 0x00000000, 240 value\(s\) in 120 sample\(s\), 2 of 16 counters present'
        $run.Text | Should -Not -Match 'WARN'
        (Get-Value $lab.Database "SELECT n FROM queue_stat_hour WHERE hour_ms=$($script:T0Ms) AND metric=3 AND source=2") | Should -Be 60
        (Get-Value $lab.Database "SELECT n FROM queue_stat_hour WHERE hour_ms=$($script:T0Ms + 3600000) AND metric=3 AND source=2") | Should -Be 60
        (Get-Value $lab.Database "SELECT COUNT(*) FROM queue_stat_hour WHERE hour_ms<$($script:T0Ms)") | Should -Be 0
    }
    It 'keeps the samples before a step back in time, marks the segment partial with one line, and does not try it again or fail the collection' {
        $lab = & $script:StandIn 'back'
        $csv = Join-Path $TestDrive 'back2.csv'
        Write-PerfCsv $csv $script:Columns (@(New-Rows 10 { param($i) @(1, 1) }) + @([pscustomobject]@{ At = 300; Cells = @(1, 1) }))
        Set-RelogProgram (New-CsvRelog 'back2' $csv)
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab
        $run.Log.Count | Should -Be 1
        $run.Log[0] | Should -Match '^WARN\|EXCH01 [^:]+: performance log read partially \(.*\), 4096 bytes, [\d.]+ s, exit code 0x00000000, 20 value\(s\) in 10 sample\(s\)'
        $run.Text | Should -Not -Match 'not read|try 1'
        $run.Job.Errors | Should -Be 0
        $run.Job.FilesRead | Should -Be 1
        (Get-Value $lab.Database "SELECT SUM(n) FROM queue_stat_hour WHERE metric=3 AND source=2") | Should -Be 10
        (Get-Value $lab.Database "SELECT (SELECT text FROM source_fields WHERE id=fields_id) FROM source_file WHERE kind='PerfLog' AND offset=size AND offset>0") | Should -Match 'partial=1'
        (Get-Starts) | Should -Be ($starts + 1)
        $again = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be ($starts + 1)
        $again.Text | Should -BeNullOrEmpty
    }
    It 'does not read a segment whose creation time is after its first sample: a failure of the segment, tried once more, then skipped' {
        $lab = & $script:StandIn 'created-before-sample'
        $csv = Join-Path $TestDrive 'created-before-sample.csv'
        Write-PerfCsv $csv $script:Columns (New-Rows 10 { param($i) @(1, 1) }) $script:T0 780
        Set-RelogProgram (New-CsvRelog 'createdlate' $csv)
        $run = Invoke-PerfRun $lab
        $run.Text | Should -Match 'performance log not read \(the creation time of the segment is after its first sample\), 4096 bytes, [\d.]+ s, try 1 of 2'
        (Get-Value $lab.Database "SELECT COUNT(*) FROM queue_stat_hour") | Should -Be 0
        (Invoke-PerfRun $lab).Text | Should -Match 'try 2 of 2: skipped'
        (Invoke-PerfRun $lab).Text | Should -BeNullOrEmpty
    }
    It 'takes relog exit 0x800007D5 (no selected counter in the segment) as no data: one information line, read once, never retried, no warning, no error' {
        $lab = & $script:StandIn 'nocounter'
        Set-RelogProgram (New-FakeRelog 'nocounter' 0 $script:NoCounterExit)
        $starts = Get-Starts
        $run = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be ($starts + 1)
        $run.Log.Count | Should -Be 1
        $run.Log[0] | Should -Match '^INFO\|EXCH01 ExchangeDiagnosticsDailyPerformanceLog_\d{8}\.blg: performance log has none of the counters it reads, nothing to keep, 4096 bytes, [\d.]+ s, exit code 0x800007D5\.$'
        $run.Text | Should -Not -Match 'WARN|not read|try 1'
        $run.Job.Errors | Should -Be 0
        $run.Job.FilesRead | Should -Be 1
        $run.Error | Should -BeNullOrEmpty
        (Get-Value $lab.Database 'SELECT COUNT(*) FROM queue_stat_hour') | Should -Be 0
        (Get-Value $lab.Database "SELECT offset=size AND offset>0 FROM source_file WHERE kind='PerfLog' AND path LIKE '%_$($script:T0.ToString('MMddHHmm')).blg'") | Should -Be 1
        (Get-Value $lab.Database "SELECT COUNT(*) FROM source_file WHERE kind='PerfLog' AND fields_id IS NOT NULL AND (SELECT text FROM source_fields WHERE id=fields_id) LIKE '%skip=%'") | Should -Be 0
        $starts = Get-Starts
        $again = Invoke-PerfRun $lab
        (Get-Starts) | Should -Be $starts
        $again.Text | Should -BeNullOrEmpty
    }
    It 'still takes another relog status for a failure, a damaged file included' {
        foreach ($code in -1073739784, -1073739829, 2) {
            $lab = & $script:StandIn "fail$code"
            Set-RelogProgram (New-FakeRelog "fail$code" 0 $code)
            $run = Invoke-PerfRun $lab
            $run.Text | Should -Match ('WARN\|EXCH01 [^:]+: performance log not read \(relog.exe ended with exit code 0x' + ('{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$code), 0)) + '\)')
            $run.Job.Errors | Should -Be 1
        }
    }
    It 'counts the time of the segments, so the source shows a rate that can be true' {
        $lab = New-PerfLab 'rate'
        New-DummySegment $lab.Folder $script:T0 3000000 | Out-Null
        New-DummySegment $lab.Folder $script:T0.AddHours(3) | Out-Null
        $csv = Join-Path $TestDrive 'rate.csv'
        Write-PerfCsv $csv $script:Columns (New-Rows 120 { param($i) @(1, 1) })
        Set-RelogProgram (New-CsvRelog 'rate' $csv 2)
        $run = Invoke-PerfRun $lab
        $run.Job.Bytes | Should -Be 3000000
        $run.Job.Seconds | Should -BeGreaterThan 1.5
        $run.Job.Seconds | Should -BeLessThan 60
        ($run.Job.Bytes / $run.Job.Seconds) | Should -BeLessThan 3000000
    }
}

Describe 'Damaged segments' -Skip:(-not $script:HasRelog) {
    It 'never hang or fail the collection: truncated at many offsets, random bytes, an empty file; the good segment is still read' {
        $lab = New-PerfLab 'damaged'
        $good = New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(-30)) $script:T0.AddHours(-30) 30
        $source = Join-Path $TestDrive 'source.blg'
        New-Segment $TestDrive 'source.blg' $script:T0 120 | Out-Null
        $bytes = [IO.File]::ReadAllBytes($source)
        $i = 0
        foreach ($fraction in 0.02, 0.1, 0.25, 0.5, 0.75, 0.9, 0.99) {
            $s = $script:T0.AddHours($i * 3 - 24); $i++
            $path = Join-Path $lab.Folder (Get-SegmentName $s)
            [IO.File]::WriteAllBytes($path, $bytes[0..([int]($bytes.Length * $fraction) - 1)])
            [IO.File]::SetCreationTimeUtc($path, $s); [IO.File]::SetLastWriteTimeUtc($path, $s.AddMinutes(119))
        }
        $random = Join-Path $lab.Folder (Get-SegmentName $script:T0.AddHours(-26))
        $rng = [Random]::new(7); $junk = [byte[]]::new(5000); $rng.NextBytes($junk)
        [IO.File]::WriteAllBytes($random, $junk)
        [IO.File]::SetCreationTimeUtc($random, $script:T0.AddHours(-26)); [IO.File]::SetLastWriteTimeUtc($random, $script:T0.AddHours(-25))
        $mutated = Join-Path $lab.Folder (Get-SegmentName $script:T0.AddHours(-27))
        $copy = [byte[]]$bytes.Clone()
        foreach ($p in 1..40) { $copy[$rng.Next(64, $copy.Length)] = [byte]$rng.Next(256) }
        [IO.File]::WriteAllBytes($mutated, $copy)
        [IO.File]::SetCreationTimeUtc($mutated, $script:T0.AddHours(-27)); [IO.File]::SetLastWriteTimeUtc($mutated, $script:T0.AddHours(-25))
        New-Segment $lab.Folder (Get-SegmentName $script:T0.AddHours(20)) $script:T0.AddHours(20) 5 -Active | Out-Null
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $run = Invoke-PerfRun $lab @{ PerfLogSegmentsPerDay = 100; PerfLogRunSeconds = 120 }
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 110
        $run.Error | Should -BeNullOrEmpty
        $run.Text | Should -Match ([regex]::Escape((Split-Path $good -Leaf)) + ': performance log read')
        Get-WorkFiles $lab | Should -BeNullOrEmpty
        # Whatever relog answered, a segment that was read has only figures that are queue lengths, inside its own time window.
        (Get-Value $lab.Database 'SELECT COUNT(*) FROM queue_stat_hour WHERE max<0 OR max>100000000 OR min<0') | Should -Be 0
        (Get-Value $lab.Database "SELECT COUNT(*) FROM queue_stat_hour WHERE source<>2 OR server<>'EXCH01'") | Should -Be 0
        $run.Text | Should -Not -Match 'Exception'
    }
}

Describe 'The source off, and the host' {
    BeforeAll {
        # A collection run the way the module runs it, from a configuration written for it: one server block, the sources named (the others off).
        function Invoke-HostCollection([string]$Dir, [string]$ServerBlock, [string]$SourceOverride) {
            $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
            $off = 'HttpProxy = $false; IisFrontEnd = $false; SmtpReceive = $false; SmtpSend = $false; MessageTracking = $false; MapiBackEnd = $false; EasBackEnd = $false; PopImap = $false; QueueLog = $false; ConnectivityLog = $false'
            $sources = "Sources = @{ $off; $SourceOverride; EwsBackEnd = 'Never'; TransportRoles = @() }"
            $text = [regex]::Replace($text, '(?ms)^    Sources = @\{.*?^    \}', $sources.Replace('$', '$$'))
            $block = "Servers = @(`r`n        $ServerBlock`r`n    )"
            $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', $block.Replace('$', '$$'))
            $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$Dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$Dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$Dir\reports'")
            [void][IO.Directory]::CreateDirectory($Dir)
            [IO.File]::WriteAllText((Join-Path $Dir 'test.config.psd1'), $text, [Text.UTF8Encoding]::new($true))
            $settings = Import-ExlConfiguration -Path (Join-Path $Dir 'test.config.psd1') -Root $script:Root
            $log = [IO.StringWriter]::new()
            $saved = & (Get-Module ExchangeLogReport) { $s = $script:LogWriter; $script:LogWriter = $args[0]; $s } $log
            $result = $null; $failure = $null
            try {
                $store = Open-ExlStore -Settings $settings
                try {
                    $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
                    try { $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r 6>$null } $settings $store $run }
                    catch { $failure = $_.Exception.Message }
                    if ($result) { $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null) }
                }
                finally { $store.Dispose() }
            }
            finally { & (Get-Module ExchangeLogReport) { $script:LogWriter = $args[0] } $saved }
            [pscustomobject]@{ Result = $result; Error = $failure; Log = $log.ToString() }
        }
    }
    It 'starts nothing and reads nothing when no source of this kind is planned: the default configuration' {
        $starts = Get-Starts
        $lab = New-PerfLab 'off'
        if ($script:HasRelog) { New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 10 | Out-Null }
        $settings = Import-ExlConfiguration -Path (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1') -Root $script:Root
        $settings.Sources.PerformanceLog | Should -BeFalse
        @(& (Get-Module ExchangeLogReport) { param($server, $s) Get-ExlSources $server $s } $settings.Servers[0] $settings | Where-Object Kind -EQ 'PerfLog').Count | Should -Be 0
        (Get-Starts) | Should -Be $starts
    }
    It 'is not read by the parse threads: a job of this kind adds nothing to the planned files of the run' {
        $lab = New-PerfLab 'planned'
        if (-not $script:HasRelog) { return }
        New-Segment $lab.Folder (Get-SegmentName $script:T0) $script:T0 10 | Out-Null
        $run = Invoke-PerfRun $lab
        $run.Job.Kind | Should -Be 'PerfLog'
    }
    It 'plans the performance log of an Edge Transport server (its own DailyPerformanceLogs) and reads it' {
        $dir = Join-Path $TestDrive 'edge'
        $exchange = Join-Path $dir 'logs-src\EDGE01\Exchange'
        $perf = Join-Path $exchange 'Logging\Diagnostics\DailyPerformanceLogs'
        New-DummySegment $perf $script:T0 | Out-Null
        New-DummySegment $perf $script:T0.AddHours(3) | Out-Null
        $csv = Join-Path $TestDrive 'edge.csv'
        Write-PerfCsv $csv @($script:Sub, $script:Backlog) (New-Rows 120 { param($i) @(3, 5) }) $script:T0 0 -HeaderOffset -60
        Set-RelogProgram (New-CsvRelog 'edge' $csv)
        try { $r = Invoke-HostCollection $dir "@{ Name = 'EDGE01'; Role = 'Edge'; ExchangePath = '$exchange' }" 'PerformanceLog = $true' }
        finally { Set-RelogProgram $null }
        $r.Error | Should -BeNullOrEmpty
        $r.Result.Errors | Should -Be 0
        $r.Result.Files | Should -Be 1
        $r.Log | Should -Match 'performance log read'
        (Get-Value (Join-Path $dir 'data\test.sqlite') "SELECT SUM(n) FROM queue_stat_hour WHERE metric=3 AND source=2 AND server='EDGE01'") | Should -Be 120
    }
    It 'does not fail when a collection plans no source at all (an Edge Transport server with every source off)' {
        $dir = Join-Path $TestDrive 'nosource'
        $r = Invoke-HostCollection $dir "@{ Name = 'EDGE01'; Role = 'Edge' }" 'PerformanceLog = $false'
        $r.Error | Should -BeNullOrEmpty
        $r.Result.Errors | Should -Be 0
        $r.Result.Files | Should -Be 0
        $r.Log | Should -Match 'Listing: 0 folder\(s\), 0 file\(s\), 0 to read'
    }
    It 'runs from the module with the source on: the table row of the source, the log lines and the history' -Skip:(-not $script:HasRelog) {
        $dir = Join-Path $TestDrive 'host'
        $exchange = Join-Path $dir 'logs-src\EXCH01\Exchange'
        $perf = Join-Path $exchange 'Logging\Diagnostics\DailyPerformanceLogs'
        New-Segment $perf (Get-SegmentName $script:T0) $script:T0 120 | Out-Null
        New-Segment $perf (Get-SegmentName $script:T0.AddHours(3)) $script:T0.AddHours(3) 5 -Active | Out-Null
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $sources = "Sources = @{ HttpProxy = `$false; IisFrontEnd = `$false; SmtpReceive = `$false; SmtpSend = `$false; MessageTracking = `$false; MapiBackEnd = `$false; EasBackEnd = `$false; PopImap = `$false; QueueLog = `$false; ConnectivityLog = `$false; PerformanceLog = `$true; EwsBackEnd = 'Never'; TransportRoles = @() }"
        $text = [regex]::Replace($text, '(?ms)^    Sources = @\{.*?^    \}', $sources.Replace('$', '$$'))
        $block = "Servers = @(`r`n        @{ Name = 'EXCH01'; ExchangePath = '$exchange' }`r`n    )"
        $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', $block.Replace('$', '$$'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'")
        [void][IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllText((Join-Path $dir 'test.config.psd1'), $text, [Text.UTF8Encoding]::new($true))
        $settings = Import-ExlConfiguration -Path (Join-Path $dir 'test.config.psd1') -Root $script:Root
        $log = [IO.StringWriter]::new()
        $saved = & (Get-Module ExchangeLogReport) { $s = $script:LogWriter; $script:LogWriter = $args[0]; $s } $log
        try {
            $store = Open-ExlStore -Settings $settings
            try {
                $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
                $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r 6>$null } $settings $store $run
                $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
            }
            finally { $store.Dispose() }
        }
        finally { & (Get-Module ExchangeLogReport) { $script:LogWriter = $args[0] } $saved }
        $result.Errors | Should -Be 0
        $result.Files | Should -Be 1
        $log.ToString() | Should -Match 'performance log read'
        (Get-Value (Join-Path $dir 'data\test.sqlite') "SELECT SUM(n) FROM queue_stat_hour WHERE metric=3 AND source=2 AND server='EXCH01'") | Should -Be 120
    }
}
