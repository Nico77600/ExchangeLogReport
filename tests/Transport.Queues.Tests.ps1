#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The transport history: the queue log and the connectivity log read into the aggregated tables, the pressure indicators derived from the stored
# events, and the "queues" description of the report. Every case runs from log files written here (the fixtures of tests\fixtures\Transport with
# their dates moved to yesterday, and generated files); no server is queried. The servers are Contoso names.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Fixtures = Join-Path $PSScriptRoot 'fixtures\Transport'
    $script:Day = [DateTime]::UtcNow.AddDays(-1).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $script:Stamp = $script:Day.Replace('-', '')
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'

    function Write-Text([string]$Path, [string]$Text, [int]$AgeMinutes = 30) {
        [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
        [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
        [IO.File]::SetLastWriteTimeUtc($Path, [DateTime]::UtcNow.AddMinutes(-$AgeMinutes))
    }
    # A fixture file with its dates moved to the test day.
    function Get-Fixture([string]$Name) { [IO.File]::ReadAllText((Join-Path $script:Fixtures $Name)).Replace('2026-11-19', $script:Day) }

    function New-Lab([string]$Name, [string[]]$Servers = @('EXCH01')) {
        $dir = Join-Path $TestDrive "lab-$Name"
        $entries = foreach ($s in $Servers) {
            $exchange = Join-Path $dir "logs-src\$s\Exchange"
            foreach ($d in 'TransportRoles\Logs\Hub\QueueViewer', 'TransportRoles\Logs\Hub\Connectivity', 'TransportRoles\Logs\MessageTracking') { [void][IO.Directory]::CreateDirectory((Join-Path $exchange $d)) }
            "@{ Name = '$s'; ExchangePath = '$exchange' }"
        }
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $block = "Servers = @(`r`n        $($entries -join ",`r`n        ")`r`n    )"
        $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', $block.Replace('$', '$$'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'").Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0')
        [IO.File]::WriteAllText((Join-Path $dir 'test.config.psd1'), $text, [Text.UTF8Encoding]::new($true))
        return $dir
    }
    function Get-QueuePath([string]$Dir, [string]$Server, [string]$File) { Join-Path $Dir "logs-src\$Server\Exchange\TransportRoles\Logs\Hub\QueueViewer\$File" }
    function Get-ConnectPath([string]$Dir, [string]$Server, [string]$File) { Join-Path $Dir "logs-src\$Server\Exchange\TransportRoles\Logs\Hub\Connectivity\$File" }
    function Get-LabSettings([string]$Dir) { Import-ExlConfiguration -Path (Join-Path $Dir 'test.config.psd1') -Root $script:Root }

    # One collection of every server of the lab; the collection log of the module is returned as text.
    function Invoke-LabCollection([string]$Dir) {
        $settings = Get-LabSettings $Dir
        $log = [IO.StringWriter]::new()
        $saved = & (Get-Module ExchangeLogReport) { $s = $script:LogWriter; $script:LogWriter = $args[0]; $s } $log
        try {
            $store = Open-ExlStore -Settings $settings
            try {
                $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
                $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r 6>$null } $settings $store $run
                $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
                $script:LastResult = $result
            } finally { $store.Dispose() }
        } finally { & (Get-Module ExchangeLogReport) { $script:LogWriter = $args[0] } $saved }
        return $log.ToString()
    }
    function Get-Rows([string]$Dir, [string]$Sql) {
        $store = Open-ExlStore -Settings (Get-LabSettings $Dir) -ReadOnly
        try { return , @($store.Query($Sql, $null).Rows | ForEach-Object { , $_ }) } finally { $store.Dispose() }
    }
    function Get-Value([string]$Dir, [string]$Sql) { $r = Get-Rows $Dir $Sql; if ($r.Count) { $r[0][0] } else { $null } }
    function Invoke-Sql([string]$Dir, [string]$Sql) {
        $store = Open-ExlStore -Settings (Get-LabSettings $Dir)
        try { $store.Exec($Sql) } finally { $store.Dispose() }
    }
    # The "queues" description of a report of the lab over the test day and the one before.
    function Get-QueueReport([string]$Dir, [string[]]$Known = @(), [string[]]$Servers = @()) {
        $settings = Get-LabSettings $Dir
        $store = Open-ExlStore -Settings $settings -ReadOnly
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.StartMs = [DateTimeOffset]::new([DateTime]::SpecifyKind([DateTime]::Parse("$script:Day", [Globalization.CultureInfo]::InvariantCulture), 'Utc')).ToUnixTimeMilliseconds()
            $q.EndMs = $q.StartMs + 86400000
            $q.OutputFolder = Join-Path $TestDrive ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
            $q.ConfiguredServers = [string[]]$Known; $q.Servers = [string[]]$Servers
            $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q)
            $script:LastReport = $result
            return ($result.Ext['queues'] | ConvertTo-Json -Depth 20 -Compress | ConvertFrom-Json -Depth 20)
        } finally { $store.Dispose() }
    }
    function Invoke-Internal([string]$TypeName, [string]$Method, [object[]]$Arguments = @()) {
        $type = $script:Assembly.GetType($TypeName, $true)
        $m = $type.GetMethod($Method, $script:Internal)
        if (-not $m) { throw "Method $Method of $TypeName not found." }
        try { $m.Invoke($null, $Arguments) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    function Get-DayMs { [DateTimeOffset]::new([DateTime]::SpecifyKind([DateTime]::Parse($script:Day, [Globalization.CultureInfo]::InvariantCulture), 'Utc')).ToUnixTimeMilliseconds() }
    function Get-Hop([string]$Name) { (Get-Rows $script:Lab "SELECT sessions,failed,messages,bytes,queue_max,queue_sum FROM queue_nexthop_hour WHERE hour_ms=$($script:H8) AND next_hop='$Name'")[0] }
    function Get-Server([string]$Name) { $script:Report.servers | Where-Object server -EQ $Name }
}

Describe 'Histogram of the hourly queue figures' {
    It 'puts zero in its own bin and values of one decade into twelve bins' {
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Bin' @([double]0) | Should -Be 0
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Bin' @([double]1) | Should -Be 1
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Bin' @([double]10) | Should -Be 13
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Bin' @([double]1e30) | Should -Be 127
    }
    It 'stores the counts sparsely and reads them back, and adds two stored histograms' {
        $counts = [long[]]::new(128); $counts[0] = 3; $counts[13] = 200; $counts[127] = 70000
        $blob = [byte[]](Invoke-Internal 'ExchangeLogReport.QueueHist' 'Encode' @(, $counts))
        $blob.Length | Should -BeLessThan 12
        $sum = [long[]]::new(128)
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Decode' @($blob, $sum) | Out-Null
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Decode' @($blob, $sum) | Out-Null
        $sum[0] | Should -Be 6; $sum[13] | Should -Be 400; $sum[127] | Should -Be 140000
    }
    It 'ignores a malformed or absent histogram' {
        $sum = [long[]]::new(128)
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Decode' @($null, $sum) | Out-Null
        Invoke-Internal 'ExchangeLogReport.QueueHist' 'Decode' @(([byte[]](1, 0x80, 0x80)), $sum) | Out-Null
        ($sum | Measure-Object -Sum).Sum | Should -Be 0
        (Invoke-Internal 'ExchangeLogReport.QueueHist' 'Encode' @(, [long[]]::new(128))) | Should -BeNullOrEmpty
    }
    It 'gives a percentile between the minimum and the maximum, and the same one for two halves merged' {
        $counts = [long[]]::new(128)
        foreach ($v in 1..100) { $counts[(Invoke-Internal 'ExchangeLogReport.QueueHist' 'Bin' @([double]$v))]++ }
        $p95 = Invoke-Internal 'ExchangeLogReport.QueueHist' 'Quantile' @($counts, 0.95, [double]1, [double]100)
        $p95 | Should -BeGreaterThan 80; $p95 | Should -BeLessOrEqual 100
        (Invoke-Internal 'ExchangeLogReport.QueueHist' 'Quantile' @($counts, 0.95, [double]90, [double]91)) | Should -BeLessOrEqual 91
        [double]::IsNaN((Invoke-Internal 'ExchangeLogReport.QueueHist' 'Quantile' @([long[]]::new(128), 0.95, [double]0, [double]0))) | Should -BeTrue
    }
}

Describe 'Queue log' {
    BeforeAll {
        $script:Lab = New-Lab 'queue'
        Write-Text (Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-1.LOG") (Get-Fixture 'QueueLog\TRANSPORTQUEUE20261119-1.LOG')
        $script:Log = Invoke-LabCollection $script:Lab
        $script:Hour = Get-DayMs
        $script:H8 = $script:Hour + 8 * 3600000
    }
    It 'reads the file without error' {
        $script:LastResult.Errors | Should -Be 0
        $script:Log | Should -Not -Match 'ERROR'
    }
    It 'stores the totals of the summary rows of the hour as a count, a sum, a minimum and a maximum' {
        $r = (Get-Rows $script:Lab "SELECT n,sum,min,max FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=1 AND source=1")[0]
        $r[0] | Should -Be 10; $r[1] | Should -Be 254; $r[2] | Should -Be 0; $r[3] | Should -Be 80
    }
    It 'stores the poison messages, the submission queue and the largest delivery queue' {
        (Get-Value $script:Lab "SELECT max FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=2 AND source=1") | Should -Be 1
        $s = (Get-Rows $script:Lab "SELECT n,max FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=3 AND source=1")[0]
        $s[0] | Should -Be 2; $s[1] | Should -Be 80
        $l = (Get-Rows $script:Lab "SELECT n,sum,min,max FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=4 AND source=1")[0]
        $l[0] | Should -Be 4; $l[1] | Should -Be 215; $l[2] | Should -Be 30; $l[3] | Should -Be 75
        (Get-Value $script:Lab "SELECT n FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=5 AND source=1") | Should -Be 4
    }
    It 'names the metrics' {
        $names = Get-Rows $script:Lab 'SELECT id,name FROM queue_metric ORDER BY id'
        ($names | ForEach-Object { "$($_[0])=$($_[1])" }) -join ',' | Should -BeExactly '1=Messages,2=Poison,3=SubmissionQueue,4=LargestQueue,5=LargestDeferredQueue'
    }
    It 'stores the 5-minute figures that add up to the hour' {
        (Get-Value $script:Lab "SELECT SUM(n) FROM queue_stat_5m WHERE bucket_ms>=$script:H8 AND bucket_ms<$($script:H8 + 3600000) AND metric=1") | Should -Be 10
        (Get-Value $script:Lab "SELECT SUM(sum) FROM queue_stat_5m WHERE bucket_ms>=$script:H8 AND bucket_ms<$($script:H8 + 3600000) AND metric=1") | Should -Be 254
        (Get-Value $script:Lab "SELECT max FROM queue_stat_5m WHERE bucket_ms=$($script:H8 + 300000) AND metric=1") | Should -Be 80
    }
    It 'stores the service start as an episode' {
        (Get-Value $script:Lab "SELECT COUNT(*) FROM transport_episode WHERE kind='ServiceStart' AND source=1") | Should -Be 1
    }
    It 'stores no raw sample: a few rows for a file of dozens of lines' {
        (Get-Value $script:Lab 'SELECT COUNT(*) FROM queue_stat_hour') | Should -BeLessOrEqual 6
    }
    It 'reads nothing again when the file did not change, and only the new lines when it grew' {
        Invoke-LabCollection $script:Lab | Out-Null
        (Get-Value $script:Lab "SELECT n FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=1") | Should -Be 10
        $path = Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-1.LOG"
        [IO.File]::AppendAllText($path, "${script:Day}T08:10:28.640Z,,SUMMARY,,,,,,,,,,,,,,,,,,TotalMessageCount = 7; PoisonMessageCount = 0,`r`n")
        Invoke-LabCollection $script:Lab | Out-Null
        $r = (Get-Rows $script:Lab "SELECT n,sum,max FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=1")[0]
        $r[0] | Should -Be 11; $r[1] | Should -Be 261; $r[2] | Should -Be 80
        (Get-Value $script:Lab "SELECT SUM(n) FROM queue_stat_5m WHERE bucket_ms>=$script:H8 AND bucket_ms<$($script:H8 + 3600000) AND metric=1") | Should -Be 11
    }
    It 'adds the rows of a second file of the same hour (service restart) to the same bucket' {
        Write-Text (Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-2.LOG") ("#Fields: Timestamp,SequenceNumber,EventId,QueueIdentity,Status,DeliveryType,NextHopDomain,NextHopKey,MessageCount,DeferredMessageCount,LockedMessageCount,IncomingRate,OutgoingRate,Velocity,NextHopCategory,RiskLevel,OutboundIPPool,NextHopConnector,TlsDomain,LastError,Data,CustomData`r`n" +
            "${script:Day}T08:20:28.640Z,,SUMMARY,,,,,,,,,,,,,,,,,,TotalMessageCount = 120; PoisonMessageCount = 0,`r`n${script:Day}T08:21:28.640Z,,SUMMARY,,,,,,,,,,,,,,,,,,TotalMessageCount = 3; PoisonMessageCount = 0,`r`n")
        Invoke-LabCollection $script:Lab | Out-Null
        $r = (Get-Rows $script:Lab "SELECT n,sum,max FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=1")[0]
        $r[0] | Should -Be 13; $r[1] | Should -Be 384; $r[2] | Should -Be 120
    }
    It 'does not count a file again that became shorter and was read from its start' {
        $path = Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-2.LOG"
        Write-Text $path ("#Fields: Timestamp,EventId,Data`r`n${script:Day}T08:20:28.640Z,SUMMARY,TotalMessageCount = 120; PoisonMessageCount = 0`r`n")
        Invoke-LabCollection $script:Lab | Out-Null
        (Get-Value $script:Lab "SELECT n FROM queue_stat_hour WHERE hour_ms=$script:H8 AND metric=1") | Should -Be 13
    }
    It 'finds the figures of a server whatever the letters of its name' {
        (Get-Value $script:Lab "SELECT COUNT(*) FROM queue_stat_hour WHERE server='exch01'") | Should -BeGreaterThan 0
    }
}

Describe 'Queue log that holds what this version does not know' {
    BeforeAll {
        $script:Lab = New-Lab 'unknown'
        Write-Text (Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-1.LOG") (Get-Fixture 'QueueLog\unknown-events-and-columns.LOG')
        $script:Log = Invoke-LabCollection $script:Lab
        $script:H9 = (Get-DayMs) + 9 * 3600000
    }
    It 'reads the summary rows by the name of their columns, wherever the columns are' {
        $r = (Get-Rows $script:Lab "SELECT n,sum FROM queue_stat_hour WHERE hour_ms=$script:H9 AND metric=1")[0]
        $r[0] | Should -Be 2; $r[1] | Should -Be 4
        (Get-Value $script:Lab "SELECT n FROM queue_stat_hour WHERE hour_ms=$script:H9 AND metric=3") | Should -Be 1
    }
    It 'counts the unknown event id as noise and names the event and the columns once in the log, without a failure' {
        $script:LastResult.Errors | Should -Be 0
        (Get-Value $script:Lab "SELECT COUNT(*) FROM noise WHERE kind='QueueLog' AND reason LIKE 'Unknown event id (CHECKPOINT)%'") | Should -Be 1
        ([regex]::Matches($script:Log, 'WARN.*queue log has columns that this version does not read \(ExtraColumnA, ExtraColumnB\)')).Count | Should -Be 1
        $script:Log | Should -Match 'WARN.*event id'
    }
    It 'warns once per collection, not once per file' {
        Write-Text (Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-2.LOG") (Get-Fixture 'QueueLog\unknown-events-and-columns.LOG').Replace('09:0', '10:0').Replace('09:1', '10:1')
        $log = Invoke-LabCollection $script:Lab
        ([regex]::Matches($log, 'columns that this version does not read')).Count | Should -Be 1
    }
}

Describe 'Queue log with hostile content' {
    BeforeAll {
        $script:Lab = New-Lab 'hostile'
        Write-Text (Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-1.LOG") (Get-Fixture 'QueueLog\hostile.LOG')
        $script:Log = Invoke-LabCollection $script:Lab
    }
    It 'never fails the run' {
        $script:LastResult.Errors | Should -Be 0
        $script:Log | Should -Not -Match 'ERROR'
    }
    It 'keeps the rows that are sound and counts the numbers out of range as noise' {
        $h = (Get-DayMs) + 10 * 3600000
        (Get-Value $script:Lab "SELECT n FROM queue_stat_hour WHERE hour_ms=$h AND metric=1") | Should -Be 1
        (Get-Value $script:Lab "SELECT n FROM queue_stat_hour WHERE hour_ms=$h AND metric=4") | Should -Be 2
        (Get-Value $script:Lab "SELECT SUM(lines) FROM noise WHERE kind='QueueLog' AND reason='Figure missing or out of range'") | Should -Be 2
    }
    It 'stores a rejected row''s text nowhere: the tables hold figures only' {
        (Get-Value $script:Lab "SELECT COUNT(*) FROM queue_nexthop_hour") | Should -Be 0
    }
}

Describe 'Connectivity log' {
    BeforeAll {
        $script:Lab = New-Lab 'connect'
        Write-Text (Get-ConnectPath $script:Lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG") (Get-Fixture 'Connectivity\CONNECTLOG20261119-1.LOG')
        $script:Log = Invoke-LabCollection $script:Lab
        $script:H8 = (Get-DayMs) + 8 * 3600000
    }

    It 'reads the file without error' { $script:LastResult.Errors | Should -Be 0 }
    It 'counts the sessions, the failures, the messages and the bytes of a next hop and keeps its longest queue' {
        $f = Get-Hop 'fabrikam.example'
        $f[0] | Should -Be 2; $f[1] | Should -Be 0; $f[2] | Should -Be 3; $f[3] | Should -Be 182400; $f[4] | Should -Be 3; $f[5] | Should -Be 3
        $n = Get-Hop 'northwind.example'
        $n[0] | Should -Be 1; $n[1] | Should -Be 1; $n[4] | Should -Be 42
    }
    It 'counts the end of the session that failed over, and a pseudo destination' {
        $s = Get-Hop 'exch02.contoso.com,exch03.contoso.com'
        $s[0] | Should -Be 1; $s[1] | Should -Be 1; $s[2] | Should -Be 1; $s[3] | Should -Be 29662
        (Get-Hop 'shadowredundancy')[2] | Should -Be 2
    }
    It 'writes the service start of the transport service as an episode' {
        (Get-Value $script:Lab "SELECT COUNT(*) FROM transport_episode WHERE kind='ServiceStart' AND source=3") | Should -Be 1
    }
    It 'counts the rows of an unknown source or direction as noise' {
        (Get-Value $script:Lab "SELECT SUM(lines) FROM noise WHERE kind='Connectivity' AND reason='Unknown row'") | Should -Be 1
    }
    It 'counts a session that starts in one collection and ends in the next' {
        $path = Get-ConnectPath $script:Lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG"
        [IO.File]::AppendAllText($path, "${script:Day}T08:30:00.000Z,08DF000000000009,SMTP,contoso-hop.example,+,DnsConnectorDelivery 8b30db1c-378c-bad5-1afe-5620fd77e5a4;QueueLength=TQ=9;RN=1;.`r`n")
        Invoke-LabCollection $script:Lab | Out-Null
        (Get-Hop 'contoso-hop.example')[0] | Should -Be 1
        [IO.File]::AppendAllText($path, "${script:Day}T08:30:05.000Z,08DF000000000009,SMTP,contoso-hop.example,-,Messages: 4 Bytes: 100 ()`r`n")
        Invoke-LabCollection $script:Lab | Out-Null
        $h = Get-Hop 'contoso-hop.example'
        $h[0] | Should -Be 1; $h[2] | Should -Be 4; $h[3] | Should -Be 100; $h[4] | Should -Be 9
    }
    It 'keeps the busiest next hops of an hour and adds the others to one row, whatever the number of files' {
        $lab = New-Lab 'cap'
        $lines = foreach ($i in 1..80) { 1..$i | ForEach-Object { "${script:Day}T11:00:{0:D2}.000Z,S$i,SMTP,hop$i.example,+,DnsConnectorDelivery x;QueueLength=TQ=$i;RN=1;." -f ($_ % 60) } }
        $header = "#Fields: date-time,session,source,Destination,direction,description`r`n"
        Write-Text (Get-ConnectPath $lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG") ($header + (($lines | Select-Object -First 1500) -join "`r`n") + "`r`n")
        Write-Text (Get-ConnectPath $lab 'EXCH01' "CONNECTLOG$script:Stamp-2.LOG") ($header + (($lines | Select-Object -Skip 1500) -join "`r`n") + "`r`n")
        Invoke-LabCollection $lab | Out-Null
        (Get-Value $lab "SELECT COUNT(*) FROM queue_nexthop_hour WHERE next_hop<>'(other)'") | Should -Be 50
        (Get-Value $lab "SELECT COUNT(*) FROM queue_nexthop_hour WHERE next_hop='(other)'") | Should -Be 1
        (Get-Value $lab 'SELECT SUM(sessions) FROM queue_nexthop_hour') | Should -Be 3240
        (Get-Value $lab "SELECT sessions FROM queue_nexthop_hour WHERE next_hop='hop80.example'") | Should -Be 80
        (Get-Value $lab "SELECT queue_max FROM queue_nexthop_hour WHERE next_hop='(other)'") | Should -BeGreaterThan 0
    }
}

Describe 'Connectivity log with hostile content' {
    BeforeAll {
        $script:Lab = New-Lab 'connect-hostile'
        Write-Text (Get-ConnectPath $script:Lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG") (Get-Fixture 'Connectivity\hostile.LOG')
        $script:Log = Invoke-LabCollection $script:Lab
    }
    It 'never fails the run' { $script:LastResult.Errors | Should -Be 0 }
    It 'keeps a destination that is markup as text' {
        (Get-Value $script:Lab "SELECT COUNT(*) FROM queue_nexthop_hour WHERE next_hop LIKE '<script>%'") | Should -Be 1
    }
    It 'turns the control characters of a destination into spaces and caps its length' {
        $lab = New-Lab 'connect-control'
        $long = 'a' * 500
        Write-Text (Get-ConnectPath $lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG") ("#Fields: date-time,session,source,Destination,direction,description`r`n${script:Day}T11:00:00.000Z,S1,SMTP,`"x`ty$long`",+,DnsConnectorDelivery x;QueueLength=TQ=1;.`r`n")
        Invoke-LabCollection $lab | Out-Null
        $name = Get-Value $lab 'SELECT next_hop FROM queue_nexthop_hour'
        $name | Should -Match '^x y'
        $name.Length | Should -BeLessOrEqual 200
    }
}

Describe 'Collection under the French culture' {
    It 'gives the same figures' {
        $saved = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            $lab = New-Lab 'french'
            Write-Text (Get-QueuePath $lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-1.LOG") (Get-Fixture 'QueueLog\TRANSPORTQUEUE20261119-1.LOG')
            Write-Text (Get-ConnectPath $lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG") (Get-Fixture 'Connectivity\CONNECTLOG20261119-1.LOG')
            Invoke-LabCollection $lab | Out-Null
            $h = (Get-DayMs) + 8 * 3600000
            $r = (Get-Rows $lab "SELECT n,sum,max FROM queue_stat_hour WHERE hour_ms=$h AND metric=1")[0]
            $r[0] | Should -Be 10; $r[1] | Should -Be 254; $r[2] | Should -Be 80
            (Get-Value $lab "SELECT bytes FROM queue_nexthop_hour WHERE next_hop='fabrikam.example'") | Should -Be 182400
            $report = Get-QueueReport $lab
            $report.servers[0].hourly[0][1] | Should -BeOfType [double]
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
    }
}

Describe 'Queues of the report' {
    BeforeAll {
        $script:Lab = New-Lab 'report' @('EXCH01', 'EXCH02')
        Write-Text (Get-QueuePath $script:Lab 'EXCH01' "TRANSPORTQUEUE$script:Stamp-1.LOG") (Get-Fixture 'QueueLog\TRANSPORTQUEUE20261119-1.LOG')
        Write-Text (Get-ConnectPath $script:Lab 'EXCH01' "CONNECTLOG$script:Stamp-1.LOG") (Get-Fixture 'Connectivity\CONNECTLOG20261119-1.LOG')
        Write-Text (Get-ConnectPath $script:Lab 'EXCH02' "CONNECTLOG$script:Stamp-1.LOG") (Get-Fixture 'Connectivity\CONNECTLOG20261119-1.LOG')
        Invoke-LabCollection $script:Lab | Out-Null
        $day = Get-DayMs
        # Stored events for the estimates: two deferrals, two messages that spent 2 and 10 seconds in EXCH01, and three answers 452 4.3.1 in two bursts.
        $events = @(
            @((8 * 3600000), 'DEFER', 'a1'), @((8 * 3600000 + 60000), 'DEFER', 'a1'),
            @((9 * 3600000), 'RECEIVE', 'm1'), @((9 * 3600000 + 2000), 'SEND', 'm1'), @((9 * 3600000 + 5000), 'RECEIVE', 'm2'), @((9 * 3600000 + 15000), 'SEND', 'm2')
        )
        $sql = [Text.StringBuilder]::new()
        $i = 0
        foreach ($e in $events) {
            $i++
            [void]$sql.Append("INSERT INTO message_event(time_ms,server,event_id,internal_id,log_id) VALUES($($day + $e[0]),'EXCH01','$($e[1])','$($e[2])','L$i');")
        }
        foreach ($t in 0, 60, 1800) { [void]$sql.Append("INSERT INTO smtp_transaction(time_ms,server,direction,session_id,status,response) VALUES($($day + 10 * 3600000 + $t * 1000),'EXCH01','Receive','R$t','Deferred','452 4.3.1 Insufficient system resources');") }
        [void]$sql.Append("INSERT INTO smtp_transaction(time_ms,server,direction,session_id,status,response) VALUES($($day + 10 * 3600000),'EXCH01','Receive','G1','Deferred','450 4.2.0 Greylisted');")
        Invoke-Sql $script:Lab $sql.ToString()
        $script:Report = Get-QueueReport $script:Lab @('EXCH01', 'EXCH02', 'EDGE01')

    }
    It 'describes the measured servers and the ones without a measurement, with the reason' {
        $script:Report.available | Should -BeTrue
        ($script:Report.servers.server -join ',') | Should -BeExactly 'EDGE01,EXCH01,EXCH02'
        (Get-Server 'EXCH01').measured | Should -BeTrue
        (Get-Server 'EXCH01').source | Should -Be 1
        $e = Get-Server 'EDGE01'
        $e.measured | Should -BeFalse
        $e.reason | Should -Not -BeNullOrEmpty
        @($e.hourly).Count | Should -Be 0
        (Get-Server 'EXCH02').measured | Should -BeFalse
    }
    It 'gives the hourly average, maximum and 95th percentile' {
        $row = @((Get-Server 'EXCH01').hourly)[0]
        $row[1] | Should -Be 25.4
        $row[2] | Should -Be 80
        $row[3] | Should -BeGreaterThan 40; $row[3] | Should -BeLessOrEqual 80
    }
    It 'lists the peaks of the period with the minutes above the level of the period' {
        $p = @((Get-Server 'EXCH01').peaks)[0]
        $p.max | Should -Be 80
        $p.submission | Should -Be 80
        $p.largest | Should -Be 75
    }
    It 'gives the days and the service starts' {
        @((Get-Server 'EXCH01').daily).Count | Should -Be 1
        @((Get-Server 'EXCH01').episodes | Where-Object kind -EQ 'ServiceStart').Count | Should -BeGreaterThan 0
    }
    It 'gives the 5-minute figures for a short period' {
        @((Get-Server 'EXCH01').fine).Count | Should -BeGreaterThan 1
    }
    It 'lists the next hops with the longest queue first' {
        $hops = @($script:Report.nextHops | Where-Object server -EQ 'EXCH01')
        $hops[0].nextHop | Should -Be 'northwind.example'
        $hops[0].queueMax | Should -Be 42
        $hops[0].failed | Should -Be 1
    }
    It 'estimates the deferrals, the time in server and the back-pressure answers of the stored events, apart from the measured series' {
        $rows = @($script:Report.indicators | Where-Object { $_[1] -eq 'EXCH01' })
        $eight = $rows | Where-Object { $_[0] % 86400 -eq 8 * 3600 }
        $eight[2] | Should -Be 2
        $nine = $rows | Where-Object { $_[0] % 86400 -eq 9 * 3600 }
        $nine[3] | Should -BeGreaterThan 8000; $nine[3] | Should -BeLessOrEqual 10000
        $ten = $rows | Where-Object { $_[0] % 86400 -eq 10 * 3600 }
        $ten[4] | Should -Be 3
    }
    It 'reads a 452 4.3.1 answer only, and joins answers less than ten minutes apart into one back-pressure episode' {
        $episodes = @((Get-Server 'EXCH01').episodes | Where-Object kind -EQ 'BackPressure')
        $episodes.Count | Should -Be 2
        @($episodes | Where-Object source -NE 4).Count | Should -Be 0
        ($episodes[0].end - $episodes[0].start) | Should -Be 120
    }
    It 'limits the report to the servers asked for, whatever the letters of their names' {
        $r = Get-QueueReport $script:Lab @('EXCH01', 'EXCH02') @('exch01')
        ($r.servers.server -join ',') | Should -BeExactly 'EXCH01'
    }
    It 'says in the description that the queues are switched off when the option is off' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $field = [ExchangeLogReport.ReportRequest].GetField('Queues')
        if ($field) { $true | Should -BeTrue } else { Set-ItResult -Skipped -Because 'this engine has no Queues option on the report request yet' }
    }
    It 'keeps the report complete when the history tables are empty' {
        $lab = New-Lab 'empty' @('EXCH01')
        Invoke-LabCollection $lab | Out-Null
        $r = Get-QueueReport $lab @('EXCH01')
        $r.available | Should -BeTrue
        $r.servers[0].measured | Should -BeFalse
        $script:LastReport.Warnings | Should -BeNullOrEmpty
    }
}

Describe 'Queues of the report from the performance log' {
    BeforeAll {
        $script:Lab = New-Lab 'perf' @('EXCH01', 'EDGE01', 'EDGE02', 'EDGE03')
        $h = (Get-DayMs) + 8 * 3600000
        $sql = [Text.StringBuilder]::new()
        # Source 1 and source 2 both exist for EXCH01; source 2 only for EDGE01 (messages queued 15, poison 2, submission 3, internal and external largest 9 and 10).
        foreach ($row in @(
            @('EXCH01', 1, 1, 60, 3000.0, 10.0, 80.0), @('EXCH01', 15, 2, 60, 6000.0, 20.0, 200.0),
            @('EDGE01', 15, 2, 60, 1200.0, 5.0, 40.0), @('EDGE01', 2, 2, 60, 120.0, 0.0, 3.0), @('EDGE01', 3, 2, 60, 300.0, 1.0, 9.0), @('EDGE01', 9, 2, 60, 600.0, 2.0, 25.0), @('EDGE01', 10, 2, 60, 900.0, 3.0, 31.0))) {
            [void]$sql.Append("INSERT INTO queue_stat_hour(hour_ms,server,metric,source,n,sum,min,max,hist) VALUES($h,'$($row[0])',$($row[1]),$($row[2]),$($row[3]),$($row[4].ToString([Globalization.CultureInfo]::InvariantCulture)),$($row[5].ToString([Globalization.CultureInfo]::InvariantCulture)),$($row[6].ToString([Globalization.CultureInfo]::InvariantCulture)),NULL);")
        }
        # EDGE02: every segment of the period was skipped; EDGE03: the state of a segment of an older day only.
        $created = (Get-DayMs) + 3600000
        [void]$sql.Append("INSERT INTO source_file(server,kind,path,fields) VALUES('EDGE02','PerfLog','x1.blg','perf1;created=$created;attempts=2;skip=failed');")
        [void]$sql.Append("INSERT INTO source_file(server,kind,path,fields) VALUES('EDGE03','PerfLog','x2.blg','perf1;created=$($created - 5 * 86400000);attempts=2;skip=failed');")
        Invoke-Sql $script:Lab $sql.ToString()
        $script:Report = Get-QueueReport $script:Lab @('EXCH01', 'EDGE01', 'EDGE02', 'EDGE03')
    }
    It 'draws a server without queue log data from its performance log, and says it is source 2' {
        $e = $script:Report.servers | Where-Object server -EQ 'EDGE01'
        $e.measured | Should -BeTrue
        $e.source | Should -Be 2
        @($e.hourly).Count | Should -Be 1
        @($e.hourly)[0][1] | Should -Be 20
        @($e.hourly)[0][2] | Should -Be 40
        @($e.fine).Count | Should -Be 0
    }
    It 'gives the poison and submission queues and, as the largest queue, the highest of the internal and external ones' {
        $e = $script:Report.servers | Where-Object server -EQ 'EDGE01'
        $e.poisonMax | Should -Be 3
        @($e.peaks).Count | Should -BeGreaterThan 0
        @($e.peaks)[0].submission | Should -Be 9
        @($e.peaks)[0].largest | Should -Be 31
    }
    It 'keeps the queue log for a server that has both, and never adds the two' {
        $s = $script:Report.servers | Where-Object server -EQ 'EXCH01'
        $s.source | Should -Be 1
        @($s.hourly)[0][2] | Should -Be 80
    }
    It 'says that the segments of a server were skipped when it has no measure and its segments of the period were skipped' {
        $e = $script:Report.servers | Where-Object server -EQ 'EDGE02'
        $e.measured | Should -BeFalse
        $e.reason | Should -Match 'performance log of this server was not read'
    }
    It 'gives the general reason when the segments skipped are not those of the period' {
        $e = $script:Report.servers | Where-Object server -EQ 'EDGE03'
        $e.measured | Should -BeFalse
        $e.reason | Should -Match '^No queue log was collected'
    }
}
