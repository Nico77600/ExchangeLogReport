#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The list of the counters, its thresholds and the language table: the one place the collection, the commands that create the collector set and the Health view read.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Assembly = [ExchangeLogReport.CounterSetNames].Assembly
    $script:Catalogue = $script:Assembly.GetType('ExchangeLogReport.CounterCatalogue')
    $script:Statics = [Reflection.BindingFlags]'NonPublic,Public,Static'
    $script:Language = [ExchangeLogReport.CounterCsvLanguage]

    # The contract of the list: written here, not read from the engine. Number, object, counter, Mailbox only, one per database, threshold ('' for none).
    $script:Contract = @(
        '1|MSExchangeTransport Queues|Submission Queue Length|0|0|100|Over|Worst'
        '2|MSExchangeTransport Queues|Poison Queue Length|0|0|0|Over|Worst'
        '3|MSExchangeTransport Queues|Unreachable Queue Length|0|0|100|Over|Worst'
        '4|MSExchangeTransport Queues|Internal Aggregate Delivery Queue Length (All Internal Queues)|0|0|3000|Over|Worst'
        '5|MSExchangeTransport Queues|External Aggregate Delivery Queue Length (All External Queues)|0|0|3000|Over|Worst'
        '6|MSExchangeTransport Queues|Internal Largest Delivery Queue Length|0|0|200|Over|Worst'
        '7|MSExchangeTransport Queues|External Largest Delivery Queue Length|0|0|200|Over|Worst'
        '8|MSExchangeTransport Queues|Retry Mailbox Delivery Queue Length|0|0|100|Over|Worst'
        '9|MSExchangeTransport Queues|Internal Retry Remote Delivery Queue Length|0|0|100|Over|Worst'
        '10|MSExchangeTransport Queues|External Retry Remote Delivery Queue Length|0|0|100|Over|Worst'
        '11|MSExchangeTransport Queues|Retry Non-Smtp Delivery Queue Length|0|0|100|Over|Worst'
        '12|MSExchangeTransport Queues|Messages Queued For Delivery|0|0|'
        '13|MSExchangeTransport ResourceThrottling|Backpressure: Current Sustained Time in seconds|0|0|'
        '14|Processor|% Processor Time|0|0|75|Over|Average'
        '15|System|Processor Queue Length|0|0|'
        '16|Memory|Available MBytes|0|0|'
        '17|Memory|% Committed Bytes In Use|0|0|80|Over|Worst'
        '18|LogicalDisk|% Free Space|0|0|'
        '19|LogicalDisk|Avg. Disk sec/Read|0|0|0.02|Over|Average'
        '20|LogicalDisk|Avg. Disk sec/Write|0|0|0.02|Over|Average'
        '21|.NET CLR Memory|% Time in GC|0|0|10|Over|Average'
        '22|MSExchange MapiHttp Emsmdb|Averaged Latency|1|0|'
        '23|MSExchange MapiHttp Emsmdb|Active User Count|1|0|'
        '24|MSExchange RpcClientAccess|RPC Averaged Latency|1|0|'
        '25|MSExchange RpcClientAccess|RPC Requests|1|0|'
        '26|MSExchange RpcClientAccess|Active User Count|1|0|'
        '27|MSExchange HttpProxy|Average ClientAccess Server Processing Latency|1|0|'
        '28|MSExchange HttpProxy|Outstanding Proxy Requests|1|0|'
        '29|MSExchange HttpProxy|Proxy Requests/Sec|1|0|'
        '30|MSExchange ActiveSync|Average Request Time|1|0|'
        '31|MSExchange ActiveSync|Requests/sec|1|0|'
        '32|MSExchange OWA|Average Response Time|1|0|'
        '33|MSExchange OWA|Requests/sec|1|0|'
        '34|MSExchangeWS|Average Response Time|1|0|'
        '35|ASP.NET|Requests Queued|1|0|'
        '36|ASP.NET Applications|Requests in Application Queue|1|0|'
        '37|MSExchangeIS Store|RPC Average Latency|1|1|50|Over|Worst'
        '38|MSExchangeIS Store|RPC Operations/sec|1|1|'
        '39|MSExchange Database ==> Instances|I/O Database Reads (Attached) Average Latency|1|1|20|Over|Worst'
        '40|MSExchange Database ==> Instances|I/O Log Writes Average Latency|1|1|10|Over|Worst'
        '41|MSExchange ADAccess Domain Controllers|LDAP Read Time|1|0|50|Over|Worst'
        '42|MSExchange ADAccess Domain Controllers|LDAP Search Time|1|0|50|Over|Worst'
        '43|Netlogon|Semaphore Waiters|1|0|'
        '44|Netlogon|Average Semaphore Hold Time|1|0|'
        '45|MSExchange Replication|CopyQueueLength|1|1|'
        '46|MSExchange Replication|ReplayQueueLength|1|1|'
    )

    function Get-Column([string]$Text) {
        $method = $script:Catalogue.GetMethod('TryColumn', $script:Statics)
        $arguments = @($Text, $null, $null)
        $ok = $method.Invoke($null, $arguments)
        [pscustomobject]@{ Ok = [bool]$ok; Id = $(if ($ok) { [int]$arguments[1].Id } else { 0 }); Instance = $arguments[2] }
    }
}

Describe 'The list of the counters' {
    It 'is the list of the scope, with its numbers: 46 counters, 21 of them on an Edge Transport server' {
        $all = $script:Catalogue.GetField('All', $script:Statics).GetValue($null)
        $all.Count | Should -Be 46
        for ($i = 0; $i -lt $script:Contract.Count; $i++) {
            $expected = $script:Contract[$i].Split('|')
            $def = $all[$i]
            [int]$def.Id | Should -Be ([int]$expected[0])
            $def.Object | Should -BeExactly $expected[1]
            $def.Name | Should -BeExactly $expected[2]
            [bool]$def.MailboxOnly | Should -Be ($expected[3] -eq '1') -Because $expected[2]
            [bool]$def.PerDatabase | Should -Be ($expected[4] -eq '1') -Because $expected[2]
            if ($expected[5]) {
                [double]$def.Threshold | Should -Be ([double]$expected[5]) -Because $expected[2]
                [string]$def.Direction | Should -Be $expected[6] -Because $expected[2]
                [string]$def.Basis | Should -Be $expected[7] -Because $expected[2]
            } else { [bool]$def.HasThreshold | Should -BeFalse -Because $expected[2] }
            [double]$def.Min | Should -Be 0
            [double]$def.Max | Should -BeGreaterThan 0
        }
        @($all | Where-Object { -not $_.MailboxOnly }).Count | Should -Be 21
        @($all | Select-Object -ExpandProperty Id | Select-Object -Unique).Count | Should -Be 46
        @($all | Where-Object HasThreshold).Count | Should -Be 21
    }

    It 'says how the instances of each counter are stored for the server: the rule of every counter that has instances, and the databases whose detail is kept' {
        $all = $script:Catalogue.GetField('All', $script:Statics).GetValue($null)
        $expected = @{ 13 = 'Worst'; 18 = 'Pooled'; 19 = 'Pooled'; 20 = 'Pooled'; 21 = 'Pooled'; 27 = 'Pooled'; 28 = 'Total'; 29 = 'Total'; 37 = 'Pooled'; 38 = 'Total'; 39 = 'Pooled'; 40 = 'Pooled'
            41 = 'Pooled'; 42 = 'Pooled'; 43 = 'Total'; 44 = 'Pooled'; 45 = 'Pooled'; 46 = 'Total' }
        foreach ($def in $all) {
            $rule = $(if ($expected.ContainsKey([int]$def.Id)) { $expected[[int]$def.Id] } else { 'Single' })
            [string]$def.Rollup | Should -Be $rule -Because "counter $($def.Id)"
        }
        # Every counter that is not a total or a single series has a rule, and a counter without instances has none.
        foreach ($def in $all) { if ([string]$def.Kind -in 'None', 'Total') { [string]$def.Rollup | Should -Be 'Single' -Because "counter $($def.Id) has no instances to fold" } }
        @($all | Where-Object { $_.KeepsDetail } | ForEach-Object { [int]$_.Id }) | Should -Be @(37, 39, 40, 45)
        @($all | Where-Object { $_.KeepsDetail -and -not $_.PerDatabase }).Count | Should -Be 0
    }

    It 'carries the published thresholds only, each with its direction and its figure' {
        $thresholds = @{}
        foreach ($line in $script:Contract) { $part = $line.Split('|'); if ($part[5]) { $thresholds[[int]$part[0]] = [double]$part[5] } }
        ($thresholds.Keys | Sort-Object) | Should -Be @(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 14, 17, 19, 20, 21, 37, 39, 40, 41, 42)
        $all = $script:Catalogue.GetField('All', $script:Statics).GetValue($null)
        # No threshold is published for these: they are shown and never judged.
        foreach ($id in 12, 13, 15, 16, 18) { [bool]($all | Where-Object { [int]$_.Id -eq $id }).HasThreshold | Should -BeFalse -Because "counter $id" }
        # The ones that are judged on their hourly average, as the published text says "on average"; every other one on its worst value.
        @($all | Where-Object { $_.HasThreshold -and [string]$_.Basis -eq 'Average' } | ForEach-Object { [int]$_.Id }) | Should -Be @(14, 19, 20, 21)
        @($all | Where-Object { $_.HasThreshold -and [string]$_.Direction -ne 'Over' }).Count | Should -Be 0
    }

    It 'judges a figure by its direction and its basis, and a threshold of 0 as any value above it' {
        $all = $script:Catalogue.GetField('All', $script:Statics).GetValue($null)
        $byId = { param($id) $all | Where-Object { [int]$_.Id -eq $id } }
        $submission = & $byId 1; $cpu = & $byId 14; $poison = & $byId 2
        $submission.Figure(10, 500, 3, 120) | Should -Be 120
        $submission.IsOver(100) | Should -BeFalse
        $submission.IsOver(100.5) | Should -BeTrue
        $submission.Ratio(250) | Should -Be 2.5
        $submission.Approaches(79) | Should -BeFalse
        $submission.Approaches(80) | Should -BeTrue
        $cpu.Figure(4, 200, 10, 99) | Should -Be 50
        $cpu.Figure(0, 0, 0, 0) | Should -Be 0
        $poison.IsOver(0) | Should -BeFalse
        $poison.IsOver(1) | Should -BeTrue
        $poison.Ratio(0) | Should -Be 0
        $poison.Ratio(3) | Should -Be 2
        $poison.Approaches(0) | Should -BeFalse
        # A counter whose bad state is below its threshold: the lowest value of the hour is judged, and the ratio is read the other way.
        $under = $script:Assembly.GetType('ExchangeLogReport.CounterDef').GetConstructor([Type]::EmptyTypes).Invoke(@())
        $under.Threshold = 10
        $under.Direction = [Enum]::Parse($script:Assembly.GetType('ExchangeLogReport.ThresholdDirection'), 'Under')
        $under.Figure(10, 500, 3, 120) | Should -Be 3
        $under.IsOver(9.9) | Should -BeTrue
        $under.IsOver(10) | Should -BeFalse
        $under.Ratio(5) | Should -Be 2
        $under.Ratio(0) | Should -Be 100
        $under.Approaches(12.5) | Should -BeTrue
        $under.Approaches(13) | Should -BeFalse
        [double]$all[11].Ratio(5) | Should -Be 0
    }

    It 'matches a column of the header to a counter after the machine name is removed, whatever the case, and keeps the instance the rule allows' -ForEach @(
        @{ Text = '\\EXCH01\Memory\Available MBytes'; Id = 16; Instance = '' }
        @{ Text = '\\ANOTHER\memory\AVAILABLE mbytes'; Id = 16; Instance = '' }
        @{ Text = '\Memory\Available MBytes'; Id = 16; Instance = '' }
        @{ Text = '\\EXCH01\MSExchangeTransport Queues(_total)\Submission Queue Length'; Id = 1; Instance = '' }
        @{ Text = '\\EXCH01\MSExchangeTransport Queues(_TOTAL)\Internal Aggregate Delivery Queue Length (All Internal Queues)'; Id = 4; Instance = '' }
        @{ Text = '\\EXCH01\MSExchangeTransport ResourceThrottling(EdgeTransport)\Backpressure: Current Sustained Time in seconds'; Id = 13; Instance = 'edgetransport' }
        @{ Text = '\\EXCH01\Processor(_Total)\% Processor Time'; Id = 14; Instance = '' }
        @{ Text = '\\EXCH01\LogicalDisk(c:)\% Free Space'; Id = 18; Instance = 'C:' }
        @{ Text = '\\EXCH01\LogicalDisk(E:\Mounts\DB 1)\Avg. Disk sec/Read'; Id = 19; Instance = 'E:\Mounts\DB 1' }
        @{ Text = '\\EXCH01\.NET CLR Memory(w3wp#7)\% Time in GC'; Id = 21; Instance = 'w3wp' }
        @{ Text = '\\EXCH01\.NET CLR Memory(MSExchangeDelivery)\% Time in GC'; Id = 21; Instance = 'MSExchangeDelivery' }
        @{ Text = '\\EXCH01\MSExchange HttpProxy(OWA)\Proxy Requests/Sec'; Id = 29; Instance = 'owa' }
        @{ Text = '\\EXCH01\ASP.NET Applications(__Total__)\Requests in Application Queue'; Id = 36; Instance = '' }
        @{ Text = '\\EXCH01\MSExchangeIS Store(DB01)\RPC Average Latency'; Id = 37; Instance = 'DB01' }
        @{ Text = '\\EXCH01\MSExchange Database ==> Instances(Information Store - DB01/_Total)\I/O Log Writes Average Latency'; Id = 40; Instance = 'DB01' }
        @{ Text = '\\EXCH01\MSExchange Database ==> Instances(information store - Db-02/_TOTAL)\I/O Database Reads (Attached) Average Latency'; Id = 39; Instance = 'Db-02' }
        @{ Text = '\\EXCH01\MSExchangeIS Store(db4)\RPC Operations/sec'; Id = 38; Instance = 'db4' }
        @{ Text = '\\EXCH01\MSExchange Replication(db2)\ReplayQueueLength'; Id = 46; Instance = 'db2' }
        @{ Text = '\\EXCH01\MSExchange ADAccess Domain Controllers(dc01.contoso.test)\LDAP Read Time'; Id = 41; Instance = 'dc01.contoso.test' }
        @{ Text = '\\EXCH01\Netlogon(contoso.test.)\Semaphore Waiters'; Id = 43; Instance = 'contoso.test.' }
        @{ Text = '\\EXCH01\Netlogon(\\DC01.contoso.test)\Average Semaphore Hold Time'; Id = 44; Instance = '\\DC01.contoso.test' }
        @{ Text = '\\EXCH01\Netlogon(_Total)\Semaphore Waiters'; Id = 43; Instance = '' }
        @{ Text = '\\EXCH01\MSExchange Replication(DB01)\CopyQueueLength'; Id = 45; Instance = 'DB01' }
    ) {
        $column = Get-Column $Text
        $column.Ok | Should -BeTrue -Because $Text
        $column.Id | Should -Be $Id
        $column.Instance | Should -BeExactly $Instance
    }

    It 'ignores a column that is not in the list or whose instance the rule refuses' -ForEach @(
        '\\EXCH01\Process(*)\% Processor Time', '\\EXCH01\Process(w3wp)\Working Set', '\\EXCH01\Memory\Pool Nonpaged Bytes', '\\EXCH01\Memory(x)\Available MBytes',
        '\\EXCH01\Processor(_Total)\% Idle Time', '\\EXCH01\Processor(0)\% Processor Time', '\\EXCH01\Processor\% Processor Time', '\\EXCH01\MSExchangeTransport Queues(high priority)\Submission Queue Length',
        '\\EXCH01\MSExchangeTransport ResourceThrottling(other)\Backpressure: Current Sustained Time in seconds', '\\EXCH01\LogicalDisk(HarddiskVolume3)\% Free Space', '\\EXCH01\LogicalDisk(_Total)\% Free Space',
        '\\EXCH01\LogicalDisk(C)\% Free Space', '\\EXCH01\.NET CLR Memory(powershell)\% Time in GC', '\\EXCH01\.NET CLR Memory(w3wp#x)\% Time in GC', '\\EXCH01\MSExchange HttpProxy(a;b)\Proxy Requests/Sec',
        '\\EXCH01\MSExchangeIS Store(_total)\RPC Average Latency', '\\EXCH01\MSExchange Database ==> Instances(edgetransport/Transport Mail Database)\I/O Log Writes Average Latency',
        '\\EXCH01\MSExchange Database ==> Instances(Microsoft.Exchange.Store.Worker/_Total)\I/O Log Writes Average Latency', '\\EXCH01\ASP.NET Applications(_LM_W3SVC_1_ROOT_owa)\Requests in Application Queue',
        '\\EXCH01\MSExchange Database ==> Instances(Microsoft.Exchange.Store.Worker/DB01)\I/O Log Writes Average Latency', '\\EXCH01\MSExchange Database ==> Instances(Information Store/_Total)\I/O Log Writes Average Latency',
        '\\EXCH01\MSExchange Database ==> Instances(Information Store - /_Total)\I/O Log Writes Average Latency', '\\EXCH01\MSExchange Database ==> Instances(Information Store - DB01/Other)\I/O Log Writes Average Latency',
        '\\EXCH01\MSExchange Database ==> Instances(Information Store - _total/_Total)\I/O Log Writes Average Latency',
        '\\EXCH01\MSExchange Database ==> Instances(msexchangerepl/DB01?EXCH01_PassiveInBlockMode)\I/O Log Writes Average Latency', '\\EXCH01\MSExchange Database ==> Instances(msexchangerepl/_Total)\I/O Database Reads (Attached) Average Latency',
        '\\EXCH01\MSExchange Database ==> Instances(msexchangerepl/Log Verifier E01 58800687)\I/O Log Writes Average Latency', '\\EXCH01\MSExchange Database ==> Instances(msexchangerepl/_Unused3)\I/O Log Writes Average Latency',
        '\\EXCH01\MSExchange Database ==> Instances(edgetransport/_Total)\I/O Log Writes Average Latency',
        '\\EXCH01\MSExchangeIS Store(db1/x)\RPC Average Latency', '\\EXCH01\MSExchange Replication(_total)\CopyQueueLength',
        '\\EXCH01', '\\EXCH01\', '', '\\EXCH01\Memory', 'Available MBytes', '\\EXCH01\MSExchangeIS Store(DB01\RPC Average Latency'
    ) {
        (Get-Column $_).Ok | Should -BeFalse -Because "'$_'"
    }

    It 'replaces what is not printable ASCII in a name and cuts it to 128 characters' {
        $method = $script:Catalogue.GetMethod('Clean', $script:Statics)
        $method.Invoke($null, @("a$([char]9)b$([char]0xE9)$([char]0x7F)c")) | Should -BeExactly 'a?b??c'
        $method.Invoke($null, @('x' * 300)).Length | Should -Be 128
        $method.Invoke($null, @($null)) | Should -BeExactly ''
    }
}

Describe 'The language table' {
    It 'reads the time column as local time, in milliseconds, and refuses what is not a time' {
        $ms = { param($text) $v = 0L; $ok = $script:Language::TryParseTime($text, [ref]$v); if ($ok) { $v } else { $null } }
        $expected = [DateTimeOffset]::new(2026, 12, 2, 18, 19, 15, 384, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        & $ms '12/02/2026 18:19:15.384' | Should -Be $expected
        & $ms '12/02/2026 18:19:15' | Should -Be ($expected - 384)
        & $ms '12/02/2026 18:19:15.3' | Should -Be ($expected - 84)
        & $ms '02/29/2028 00:00:00.000' | Should -Be ([DateTimeOffset]::new(2028, 2, 29, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds())
        foreach ($bad in '13/02/2026 18:19:15.384', '02/30/2026 00:00:00.000', '02/29/2027 00:00:00.000', '12/02/2026 24:00:00.000', '12/02/2026 18:60:00.000', '12/02/2026 18:19:60.000', '12/02/2026', '12/02/2026 18:19',
            '12-02-2026 18:19:15.384', '12/02/1969 00:00:00.000', '12/02/2026 18:19:15.', '12/02/2026 18:19:15.384x', 'abc', '', '12/02/2026  18:19:15.384') {
            & $ms $bad | Should -BeNullOrEmpty -Because "'$bad'"
        }
    }

    It 'reads the offset of the zone from the last parentheses of the first field, whatever the language of the name of the zone' -ForEach @(
        @{ Text = '(PDH-CSV 4.0) (Coordinated Universal Time)(0)'; Minutes = 0 }
        @{ Text = '(PDH-CSV 4.0) (Romance Standard Time)(-60)'; Minutes = -60 }
        @{ Text = '(PDH-CSV 4.0) (Heure standard de Paris (heure d''hiver))(-60)'; Minutes = -60 }
        @{ Text = '(PDH-CSV 4.0) (India Standard Time)(-330)'; Minutes = -330 }
        @{ Text = '(PDH-CSV 4.0) (Pacific Standard Time)(480) '; Minutes = 480 }
        @{ Text = '(PDH-CSV 4.0) (X)(+120)'; Minutes = 120 }
    ) {
        $v = 0
        $script:Language::TryParseOffsetMinutes($Text, [ref]$v) | Should -BeTrue
        $v | Should -Be $Minutes
    }

    It 'refuses a header whose offset is missing or not a plausible number of minutes' -ForEach @('(PDH-CSV 4.0) (Coordinated Universal Time)', '(PDH-CSV 4.0)', '(PDH-CSV 4.0) (X)(abc)', '(PDH-CSV 4.0) (X)(2000)', '(PDH-CSV 4.0) (X)()', '(PDH-CSV 4.0) (X)(12345678)', '') {
        $v = 0
        $script:Language::TryParseOffsetMinutes($_, [ref]$v) | Should -BeFalse -Because "'$_'"
    }

    It 'parses a number by the invariant culture, under a French culture too, and refuses what is not finite or has a thousands separator' {
        [Threading.Thread]::CurrentThread.CurrentCulture.Name | Should -Be 'fr-FR'
        $parse = { param($text) $v = 0.0; $ok = $script:Language::TryParseNumber($text, [ref]$v); if ($ok) { $v } else { $null } }
        & $parse '1.5' | Should -Be 1.5
        & $parse '6901' | Should -Be 6901
        & $parse '61.955199800886958883' | Should -Be 61.955199800886959
        & $parse '-3' | Should -Be -3
        & $parse '1E3' | Should -Be 1000
        foreach ($bad in '1,5', '1 000', '1,000.5', 'NaN', 'Infinity', '-Infinity', '1e999', '', ' ', 'abc', '1.2.3', ('1' * 41), '0x10') { & $parse $bad | Should -BeNullOrEmpty -Because "'$bad'" }
    }

    It 'takes a blank field for no value' {
        $script:Language::IsNoValue(' ') | Should -BeTrue
        $script:Language::IsNoValue('') | Should -BeTrue
        $script:Language::IsNoValue('0') | Should -BeFalse
        $script:Language::NoValue | Should -BeExactly ' '
    }

    It 'matches the English names of the list only: a name in another language is translated before the match, by the name tables of the server' {
        (Get-Column '\\EXCH01\Processeur(_Total)\% Temps processeur').Ok | Should -BeFalse
        (Get-Column '\\EXCH01\Processor(_Total)\% Processor Time').Ok | Should -BeTrue
        @($script:Language.GetMethods($script:Statics) | Where-Object { $_.Name -in 'EnglishObject', 'NamesOfCounter' }).Count | Should -Be 0
    }

    It 'names the folder of the runs below the Windows folder, reached through the share that shows the Windows folder whatever the drive, and the folder of the name tables on the same share' {
        [ExchangeLogReport.CounterSetNames]::RootRelative | Should -BeExactly 'Logs\ExchangeLogReport'
        [ExchangeLogReport.CounterSetNames]::RootDefinition | Should -BeExactly '%SystemRoot%\Logs\ExchangeLogReport'
        [ExchangeLogReport.CounterSetNames]::ShareName | Should -BeExactly 'ADMIN$'
        [ExchangeLogReport.CounterSetNames]::ShareRoot('EXCH01') | Should -BeExactly '\\EXCH01\ADMIN$\Logs\ExchangeLogReport'
        [ExchangeLogReport.CounterSetNames]::TablesFolder('EXCH01') | Should -BeExactly '\\EXCH01\ADMIN$\System32'
        [ExchangeLogReport.CounterSetNames]::TablesFolder('a\b') | Should -BeNullOrEmpty
    }

    It 'holds in one table what the language of the server changes, and says in which order the date is written' {
        $script:Language::DateOrder | Should -BeExactly 'MDY'
        [char]$script:Language::DecimalSeparator | Should -Be '.'
        [char]$script:Language::FieldSeparator | Should -Be ','
        $script:Language::HeaderMarker | Should -BeExactly '(PDH-CSV'
    }
}
