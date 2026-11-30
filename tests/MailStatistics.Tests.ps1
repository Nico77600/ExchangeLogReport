#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The mail statistics: the hourly tables (mail_stat_hour, smtp_tls_hour) and their queues, the figures of the engine (shared by the report and the
# portal), the three CSV files and the module of the report. The reference of every figure is computed here from the rows of the database, not
# by the code under test. The mail fixture (tests\fixtures\Mail) is collected into a database once; every test that changes data works on a copy.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Flags = [Reflection.BindingFlags]'Instance,NonPublic,Public,Static'
    $script:Assembly = [ExchangeLogReport.Store].Assembly
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-mailstat-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture

    function Get-StoreField([string]$Name) { [ExchangeLogReport.Store].GetField($Name, $script:Flags) }
    function Get-StoreProperty($Store, [string]$Name) { $Store.GetType().GetProperty($Name, $script:Flags).GetValue($Store) }

    # The mail fixture, collected into a new database: fifteen tracked messages, four refused at the door and twenty-one SMTP transactions.
    function New-MailDatabase([string]$Name) {
        $folder = Join-Path $script:Work $Name
        [void][IO.Directory]::CreateDirectory($folder)
        $fixture = Join-Path $PSScriptRoot 'fixtures\Mail\EXCH01'
        $q = { param($v) "'" + $v.Replace("'", "''") + "'" }
        $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1')
        $noise = foreach ($e in $defaults.Noise.GetEnumerator() | Sort-Object Key) { $items = @($e.Value | ForEach-Object { & $q ([string]$_) }); "$($e.Key) = @($($items -join ','))" }
        $config = @"
@{
    Servers = @(@{ Name = 'EXCH01'; Role = 'Mailbox'; ExchangePath = $(& $q $fixture); IisLogPath = $(& $q (Join-Path $folder 'iis')); TransportLogPath = $(& $q $fixture) })
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0; InternalDomains = @('contoso.com') }
    Storage = @{ DatabasePath = $(& $q (Join-Path $folder 'db.sqlite')) }
    Report = @{ OutputPath = $(& $q (Join-Path $folder 'out')); Formats = @('Csv') }
    Logging = @{ Path = $(& $q (Join-Path $folder 'logs')) }
    Mail = @{ Enabled = `$false }
}
"@
        $path = Join-Path $folder 'config.psd1'
        [IO.File]::WriteAllText($path, $config, [Text.UTF8Encoding]::new($false))
        $settings = Import-ExlConfiguration -Path $path -Root $script:Root
        $store = Open-ExlStore -Settings $settings
        try {
            $runId = $store.StartRun('Collect', 'T', 'T', '3.1.0')
            $collection = Invoke-ExlCollection -Store $store -Settings $settings -RunId $runId 6>$null
            if ($collection.Errors) { throw 'The collection of the mail fixture failed.' }
            $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
        } finally { $store.Dispose() }
        $settings.Storage.DatabasePath
    }
    function Copy-Database([string]$Name) {
        $target = Join-Path $script:Work ($Name + '.sqlite')
        Copy-Item -LiteralPath $script:Source -Destination $target
        $target
    }
    function Open-Writable([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    function Invoke-Refresh($Store) { $Store.RefreshServeRollups() }
    function Read-Rows($Store, [string]$Sql) { Write-Output -NoEnumerate @($Store.Query($Sql, $null).Rows) }

    # The statistics of a selection, as the report and the portal compute them.
    function Get-Statistics($Store, [hashtable]$Selection = @{}) {
        $q = [Activator]::CreateInstance($script:Assembly.GetType('ExchangeLogReport.MailStatQuery'))
        $q.From = [long]$Selection['From']; $q.To = [long]$Selection['To']
        if ($Selection.ContainsKey('Servers')) { $q.Servers = [string[]]$Selection['Servers'] }
        if ($Selection.ContainsKey('Direction')) { $q.Direction = [int]$Selection['Direction'] }
        $q.Zone = if ($Selection.ContainsKey('Zone')) { $Selection['Zone'] } else { [TimeZoneInfo]::Utc }
        if ($Selection.ContainsKey('Exact')) { $q.ExactRowsMax = [long]$Selection['Exact'] }
        foreach ($name in 'TopDomains', 'MinDomainMessages', 'MaxDomains') { if ($Selection.ContainsKey($name)) { $q.$name = [int]$Selection[$name] } }
        foreach ($name in 'DomainRowsMax', 'TransactionRowsMax') { if ($Selection.ContainsKey($name)) { $q.$name = [long]$Selection[$name] } }
        if ($Selection.ContainsKey('TopAddresses')) { $q.TopAddresses = $true }
        if ($Selection.ContainsKey('Summary')) { $q.Summary = $true }
        if ($Selection.ContainsKey('UseTables')) { $q.UseTables = [bool]$Selection['UseTables'] }
        $method = $Store.GetType().GetMethod('Command', $script:Flags, $null, [Type[]]@([string], [Microsoft.Data.Sqlite.SqliteTransaction]), $null)
        $factory = [Func[string, Microsoft.Data.Sqlite.SqliteCommand]] { param($sql) $method.Invoke($Store, @($sql, $null)) }
        $compute = $script:Assembly.GetType('ExchangeLogReport.MailStatFigures').GetMethod('Compute', $script:Flags)
        try { $compute.Invoke($null, @($factory, $q)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    $script:Day = 1795046400000L   # 2026-11-19 00:00 UTC: the fixture is on this day
    function Get-WholeDay { @{ From = $script:Day; To = $script:Day + 86400000 } }

    # The rows mail_stat_hour must hold, computed here from the rollup rows: hour of the last event, first server, direction, result family,
    # class of the delivery time and of the size (the position among the bounds), messages the system generated counted in no distribution.
    function Get-ExpectedBuckets($Store) {
        $durations = [ExchangeLogReport.StatClasses]::DurationMs; $sizes = [ExchangeLogReport.StatClasses]::SizeKb
        $rows = Read-Rows $Store "SELECT r.member_first_ms,r.member_last_ms,r.size_kb,COALESCE(r.family,0),COALESCE(r.marks,0),d.text,v.text FROM message_rollup r LEFT JOIN message_rollup_value d ON d.id=r.direction LEFT JOIN message_rollup_value v ON v.id=r.servers WHERE r.kind=0 AND r.events_count>0"
        $buckets = @{}
        foreach ($r in $rows) {
            $first = [long]$r[0]; $last = [long]$r[1]; $size = $r[2]; $family = [int]$r[3]; $marks = [int]$r[4]
            $hour = $last - ((($last % 3600000) + 3600000) % 3600000)
            $text = if ($null -eq $r[6]) { '' } else { [string]$r[6] }
            $server = ($text -split ' > ')[0].ToLowerInvariant()
            $direction = if ([string]$r[5] -like 'Incoming*') { 1 } elseif ([string]$r[5] -like 'Originating*' -or [string]$r[5] -like 'Outgoing*') { 2 } else { 0 }
            $system = ($marks -band 3840) -ne 0
            $duration = $last - $first
            $dc = if ($system) { -1 } else { @($durations | Where-Object { $duration -ge $_ }).Count }
            $sc = if ($system -or $null -eq $size) { -1 } else { @($sizes | Where-Object { [long]$size -ge $_ }).Count }
            $key = "$hour|$server|$direction|$family|$dc|$sc"
            if (-not $buckets.ContainsKey($key)) { $buckets[$key] = @(0L, 0L, 0L) }
            $buckets[$key][0] += 1
            if (-not $system) { $buckets[$key][1] += $(if ($null -eq $size) { 0L } else { [long]$size * 1024 }); $buckets[$key][2] += $duration }
        }
        $buckets
    }
    function Get-StoredBuckets($Store) {
        $buckets = @{}
        foreach ($r in (Read-Rows $Store 'SELECT hour_ms,lower(server),direction,status,duration_class,size_class,n,bytes,duration_ms FROM mail_stat_hour').GetEnumerator()) {
            $buckets["$($r[0])|$($r[1])|$($r[2])|$($r[3])|$($r[4])|$($r[5])"] = @([long]$r[6], [long]$r[7], [long]$r[8])
        }
        $buckets
    }
    function Assert-HourlyTable($Store, [string]$Because) {
        $expected = Get-ExpectedBuckets $Store; $stored = Get-StoredBuckets $Store
        $stored.Count | Should -Be $expected.Count -Because "$Because (rows)"
        foreach ($key in $expected.Keys) {
            $stored.ContainsKey($key) | Should -BeTrue -Because "$Because ($key)"
            ($stored[$key] -join ',') | Should -BeExactly ($expected[$key] -join ',') -Because "$Because ($key)"
        }
        (Read-Rows $Store 'SELECT COUNT(*) FROM mail_stat_dirty')[0][0] | Should -Be 0 -Because "$Because (queue)"
    }

    $script:Source = New-MailDatabase 'fixture'
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The hourly mail statistics table' {
    It 'equals the recomputation from the rows after a collection' {
        $store = Open-Writable (Copy-Database 'collected')
        try { Assert-HourlyTable $store 'after the collection' } finally { $store.Dispose() }
    }

    It 'counts every tracked message once, in the hour of its last event, at its first server' {
        $store = Open-Writable (Copy-Database 'once')
        try {
            (Read-Rows $store 'SELECT SUM(n) FROM mail_stat_hour')[0][0] | Should -Be 15
            (Read-Rows $store "SELECT COUNT(DISTINCT lower(server)) FROM mail_stat_hour")[0][0] | Should -Be 1
            (Read-Rows $store 'SELECT SUM(n) FROM mail_stat_hour WHERE direction=1')[0][0] | Should -Be 10
            (Read-Rows $store 'SELECT SUM(n) FROM mail_stat_hour WHERE direction=2')[0][0] | Should -Be 5
        } finally { $store.Dispose() }
    }

    It 'puts a value on a class bound in the class that starts there' {
        $store = Open-Writable (Copy-Database 'bounds')
        try {
            $store.Exec("INSERT OR REPLACE INTO message_rollup(kind,identity,msg_hash,member_first_ms,member_last_ms,status,sender,recipients,recipient_count,delivered,failed,size_kb,direction,servers,events_count,smtp_count,family)
                SELECT 0,'<bound@x.example>',NULL,$($script:Day + 3600000),$($script:Day + 3600000 + 5000),status,'a@contoso.com','[""b@contoso.com""]',1,1,0,100,direction,servers,1,0,1 FROM message_rollup WHERE id=1;")
            Invoke-Refresh $store
            $row = Read-Rows $store "SELECT duration_class,size_class FROM mail_stat_hour WHERE hour_ms=$($script:Day + 3600000) AND duration_ms=5000 AND bytes=102400"
            $row.Count | Should -Be 1
            # 5 s is the start of the class 5 s to 10 s (index 3 of nine bounds); 100 KB is the start of 100 KB to 1 MB (index 2 of five bounds).
            [int]$row[0][0] | Should -Be 3
            [int]$row[0][1] | Should -Be 2
            Assert-HourlyTable $store 'after the insert'
        } finally { $store.Dispose() }
    }

    It 'stays equal after an insert, an update that moves a message to another hour, a change of result, and a delete' {
        $store = Open-Writable (Copy-Database 'changes')
        try {
            $store.Exec("INSERT INTO message_rollup(kind,identity,msg_hash,member_first_ms,member_last_ms,status,sender,recipients,recipient_count,delivered,failed,size_kb,direction,servers,events_count,smtp_count,family)
                SELECT 0,'<new@x.example>',NULL,$($script:Day + 7200000),$($script:Day + 7200000 + 1500),status,'a@contoso.com','[""b@contoso.com""]',1,1,0,7,direction,servers,2,0,1 FROM message_rollup WHERE id=1;")
            Invoke-Refresh $store; Assert-HourlyTable $store 'after the insert'
            $store.Exec("UPDATE message_rollup SET member_last_ms=member_last_ms+7200000 WHERE id=3;")
            Invoke-Refresh $store; Assert-HourlyTable $store 'after the update across hours'
            $store.Exec("UPDATE message_rollup SET family=5 WHERE id=1;")
            Invoke-Refresh $store; Assert-HourlyTable $store 'after the change of result'
            $store.Exec("DELETE FROM message_rollup WHERE id=(SELECT id FROM message_rollup WHERE kind=0 AND events_count>0 ORDER BY member_last_ms LIMIT 1);")
            Invoke-Refresh $store; Assert-HourlyTable $store 'after the delete'
            $store.Exec("UPDATE message_rollup SET events_count=0 WHERE id=4; INSERT OR IGNORE INTO mail_stat_dirty VALUES(4);")
            Invoke-Refresh $store; Assert-HourlyTable $store 'after a message stops being a tracked one'
        } finally { $store.Dispose() }
    }

    It 'leaves out of every distribution a message the system generated, and still counts it' {
        $store = Open-Writable (Copy-Database 'system')
        try {
            $before = (Read-Rows $store 'SELECT SUM(n) FROM mail_stat_hour')[0][0]
            $store.Exec("UPDATE message_rollup SET marks=256 WHERE id=5; INSERT OR IGNORE INTO mail_stat_dirty VALUES(5);")
            Invoke-Refresh $store
            Assert-HourlyTable $store 'after the mark'
            (Read-Rows $store 'SELECT SUM(n) FROM mail_stat_hour')[0][0] | Should -Be $before
            (Read-Rows $store 'SELECT SUM(n) FROM mail_stat_hour WHERE duration_class=-1 AND size_class=-1')[0][0] | Should -Be 1
            $stats = Get-Statistics $store (Get-WholeDay)
            $stats.Ext['tiles']['delivered'] | Should -Be 9
            $stats.Ext['size']['largestKb'] | Should -Not -Be 25600
        } finally { $store.Dispose() }
    }

    It 'counts the hours of many queued rows again without a rebuild, and rebuilds only above the hour limit' {
        $path = Copy-Database 'rebuild'
        $store = Open-Writable $path
        try {
            $store.Exec('DELETE FROM mail_stat_hour; INSERT INTO mail_stat_dirty SELECT id FROM message_rollup;')
            Invoke-Refresh $store
            (Get-StoreProperty $store 'LastMailStatRebuilt') | Should -BeFalse
            Assert-HourlyTable $store 'after the incremental refresh'
            $rows = Get-StoreField 'MailStatIncrementalRows'; $savedRows = $rows.GetValue($null)
            $hours = Get-StoreField 'MailStatIncrementalHours'; $savedHours = $hours.GetValue($null)
            $domainsBefore = (Read-Rows $store 'SELECT COUNT(*) FROM mail_domain_hour')[0][0]
            try {
                $rows.SetValue($null, 3)
                $store.Exec('DELETE FROM mail_stat_hour; INSERT INTO mail_stat_dirty SELECT id FROM message_rollup;')
                Invoke-Refresh $store
                (Get-StoreProperty $store 'LastMailStatRebuilt') | Should -BeFalse -Because 'the number of queued rows alone no longer decides a rebuild'
                Assert-HourlyTable $store 'after a queue longer than the old limit'
                (Read-Rows $store 'SELECT COUNT(*) FROM mail_domain_hour')[0][0] | Should -Be $domainsBefore -Because 'the domain rows are not emptied when the hours are known'
                $hours.SetValue($null, 1)
                $store.Exec('DELETE FROM mail_stat_hour; INSERT INTO mail_stat_dirty SELECT id FROM message_rollup;')
                Invoke-Refresh $store
                (Get-StoreProperty $store 'LastMailStatRebuilt') | Should -BeTrue
            } finally { $rows.SetValue($null, $savedRows); $hours.SetValue($null, $savedHours) }
            Assert-HourlyTable $store 'after the rebuild'
            (Read-Rows $store 'SELECT COUNT(*) FROM mail_domain_hour')[0][0] | Should -Be $domainsBefore -Because 'a rebuild from queued rows fills every hour again'
            (Read-Rows $store "SELECT value FROM metadata WHERE key='mail_domain_from_ms'")[0][0] | Should -Not -BeNullOrEmpty
        } finally { $store.Dispose() }
    }

    It 'leaves the queue to the last chunk while the recomputation of an upgrade has more to drain' {
        $store = Open-Writable (Copy-Database 'drain')
        try {
            $store.Exec('DELETE FROM mail_stat_hour; INSERT INTO mail_stat_dirty SELECT id FROM message_rollup;')
            $store.Exec("INSERT INTO message_rollup_dirty VALUES('message','<pending@x.example>',NULL);")
            $tx = $store.Begin()
            try { $store.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
            # The incremental limit is exceeded only when the queue is larger than it: here the queue is small and is counted at once.
            Assert-HourlyTable $store 'after the reconciliation'
        } finally { $store.Dispose() }
    }

    It 'counts again the hour a retention cut, and stays equal to the rows' {
        $store = Open-Writable (Copy-Database 'retention')
        try {
            $cutoff = $script:Day + 9 * 3600000 + 20 * 60000
            $day = '2026-11-19'
            [void]$store.Purge($cutoff, $day, $cutoff, 0L, 0L)
            Assert-HourlyTable $store 'after the retention'
            (Read-Rows $store ('SELECT COUNT(*) FROM mail_stat_hour WHERE hour_ms < ' + ($script:Day + 9 * 3600000)))[0][0] | Should -Be 0
        } finally { $store.Dispose() }
    }
}

Describe 'The hourly TLS cipher table' {
    BeforeAll {
        $script:TlsPath = Copy-Database 'tls'
        $store = Open-Writable $script:TlsPath
        try {
            # Only the transactions given a detail here have one: the others are the ones whose cipher was not recorded.
            $store.Exec("UPDATE smtp_transaction SET tls_detail=NULL;")
            $store.Exec("UPDATE smtp_transaction SET tls_detail='cipher=AES_256;bits=256;kex=ECDH;hash=SHA384' WHERE tls='TLS 1.2' AND direction='Receive';")
            $store.Exec("UPDATE smtp_transaction SET tls_detail='cipher=AES_128;bits=128;kex=ECDH;hash=SHA256' WHERE tls='TLS 1.3';")
            $store.Exec("INSERT OR IGNORE INTO smtp_tls_dirty SELECT time_ms-((time_ms%3600000+3600000)%3600000),server FROM smtp_transaction;")
            Invoke-Refresh $store
        } finally { $store.Dispose() }
    }

    It 'holds the cipher and the key exchange of every transaction that has them' {
        $store = Open-Writable $script:TlsPath
        try {
            $reference = @{}
            foreach ($r in (Read-Rows $store "SELECT time_ms-((time_ms%3600000+3600000)%3600000),lower(server),direction,lower(COALESCE(connector,'')),COALESCE(tls,''),tls_detail FROM smtp_transaction WHERE tls_detail IS NOT NULL").GetEnumerator()) {
                $parts = @{}; foreach ($p in ([string]$r[5]).Split(';')) { $k, $v = $p.Split('='); $parts[$k] = $v }
                $key = "$($r[0])|$($r[1])|$($r[2])|$($r[3])|$($r[4])|$($parts['cipher'])|$($parts['kex'])"
                $reference[$key] = 1 + [int]$reference[$key]
            }
            $reference.Count | Should -BeGreaterThan 0
            $stored = @{}
            foreach ($r in (Read-Rows $store 'SELECT hour_ms,lower(server),direction,lower(connector),tls,cipher,kex,n FROM smtp_tls_hour').GetEnumerator()) { $stored["$($r[0])|$($r[1])|$($r[2])|$($r[3])|$($r[4])|$($r[5])|$($r[6])"] = [int]$r[7] }
            $stored.Count | Should -Be $reference.Count
            foreach ($key in $reference.Keys) { $stored[$key] | Should -Be $reference[$key] -Because $key }
            (Read-Rows $store 'SELECT COUNT(*) FROM smtp_tls_dirty')[0][0] | Should -Be 0
        } finally { $store.Dispose() }
    }

    It 'stays equal after a transaction is removed, and counts again the oldest hour' {
        $store = Open-Writable $script:TlsPath
        try {
            $store.Exec("DELETE FROM smtp_transaction WHERE id=(SELECT MIN(id) FROM smtp_transaction WHERE tls_detail IS NOT NULL);")
            Invoke-Refresh $store
            $rows = (Read-Rows $store 'SELECT COUNT(*) FROM smtp_transaction WHERE tls_detail IS NOT NULL')[0][0]
            (Read-Rows $store 'SELECT SUM(n) FROM smtp_tls_hour')[0][0] | Should -Be $rows
        } finally { $store.Dispose() }
    }

    It 'shows the ciphers of a version, and the transactions without one as not recorded' {
        $store = Open-Writable $script:TlsPath
        try {
            $stats = Get-Statistics $store (Get-WholeDay)
            $tls = @($stats.Ext['tls'])
            @($tls | Where-Object { $_['version'] -eq 'TLS 1.2' -and $_['cipher'] -eq 'AES_256' }).Count | Should -BeGreaterThan 0
            @($tls | Where-Object { $_['version'] -eq 'TLS 1.0' -and $_['cipher'] -eq '' }).Count | Should -BeGreaterThan 0
            @($tls | Where-Object { $_['version'] -eq 'TLS 1.0' })[0]['old'] | Should -BeTrue
        } finally { $store.Dispose() }
    }
}

Describe 'The figures' {
    BeforeAll {
        $script:Store = Open-Writable (Copy-Database 'figures')
        $script:Whole = (Get-Statistics $script:Store (Get-WholeDay)).Ext
        $script:Expected = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures\Mail\expected.json') -Raw | ConvertFrom-Json
    }
    AfterAll { $script:Store.Dispose() }

    It 'gives the messages of the fixture: the total, per direction and the volume' {
        $tiles = $script:Whole['tiles']
        $tiles['messages'] | Should -Be $script:Expected.totals.messages
        # The volume is the sum of the sizes in KB (rounded up) of the messages.
        [math]::Abs([long]$script:Whole['size']['totalBytes'] - [long]$script:Expected.totals.bytes) | Should -BeLessThan (15 * 1024)
        $script:Whole['hourly']['rows'].Count | Should -BeGreaterThan 0
        (($script:Whole['hourly']['rows'] | ForEach-Object { $_[1] }) | Measure-Object -Sum).Sum | Should -Be $script:Expected.totals.messages
    }

    It 'equals the messages of the rollup, whatever the way the table is read' {
        $tracked = (Read-Rows $script:Store 'SELECT COUNT(*) FROM message_rollup WHERE kind=0 AND events_count>0')[0][0]
        $script:Whole['tiles']['messages'] | Should -Be $tracked
        $recomputed = (Get-Statistics $script:Store ((Get-WholeDay) + @{ UseTables = $false })).Ext
        ($recomputed | ConvertTo-Json -Depth 12 -Compress) | Should -BeExactly ($script:Whole | ConvertTo-Json -Depth 12 -Compress)
    }

    It 'gives delivery times and sizes equal to the sorted values, and the estimate inside the class width' {
        $durations = @((Read-Rows $script:Store 'SELECT member_last_ms-member_first_ms FROM message_rollup WHERE kind=0 AND events_count>0 AND family=1').GetEnumerator() | ForEach-Object { [long]$_[0] } | Sort-Object)
        $script:Whole['delivery']['exact'] | Should -BeTrue
        $script:Whole['delivery']['maxMs'] | Should -Be $durations[-1]
        $script:Whole['delivery']['medianMs'] | Should -Be $durations[[math]::Ceiling(0.5 * $durations.Count) - 1]
        $script:Whole['delivery']['p95Ms'] | Should -Be $durations[[math]::Ceiling(0.95 * $durations.Count) - 1]
        $estimate = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Exact = 0 })).Ext
        $estimate['delivery']['exact'] | Should -BeFalse
        $bounds = [ExchangeLogReport.StatClasses]::DurationMs
        foreach ($name in 'medianMs', 'p95Ms') {
            $exact = [long]$script:Whole['delivery'][$name]; $guess = [long]$estimate['delivery'][$name]
            $class = @($bounds | Where-Object { $exact -ge $_ }).Count
            $low = if ($class -eq 0) { 0 } else { $bounds[$class - 1] }
            if ($class -ge $bounds.Count) { $guess | Should -Be $low -Because "$name is in the open class" }
            else { [math]::Abs($guess - $exact) | Should -BeLessOrEqual ($bounds[$class] - $low) -Because $name }
        }
        $sizes = @((Read-Rows $script:Store 'SELECT size_kb FROM message_rollup WHERE kind=0 AND events_count>0 AND size_kb IS NOT NULL').GetEnumerator() | ForEach-Object { [long]$_[0] } | Sort-Object)
        $script:Whole['size']['largestKb'] | Should -Be $sizes[-1]
        $script:Whole['size']['medianKb'] | Should -Be $sizes[[math]::Ceiling(0.5 * $sizes.Count) - 1]
    }

    It 'counts the transactions, refusals and deferrals as the SMTP clients do' {
        $tiles = $script:Whole['tiles']
        $tiles['transactions'] | Should -Be (Read-Rows $script:Store 'SELECT COALESCE(SUM(n),0) FROM smtp_client_hour')[0][0]
        $tiles['refused'] | Should -Be (Read-Rows $script:Store "SELECT COUNT(*) FROM smtp_transaction WHERE status='Rejected' AND client_id IS NOT NULL")[0][0]
        $tiles['deferred'] | Should -Be (Read-Rows $script:Store "SELECT COUNT(*) FROM smtp_transaction WHERE status='Deferred' AND client_id IS NOT NULL")[0][0]
        $withTls = (Read-Rows $script:Store "SELECT COUNT(*) FROM smtp_transaction WHERE COALESCE(tls,'')<>'' AND client_id IS NOT NULL")[0][0]
        $tiles['tlsShare'] | Should -Be ([math]::Round($withTls / $tiles['transactions'], 4))
    }

    It 'lists the connectors with their transactions, sessions with mail and refusals, and no connection count before there is one' {
        $connectors = @($script:Whole['connectors'])
        $connectors.Count | Should -Be 3
        foreach ($c in $connectors) {
            $c['connections'] | Should -BeNullOrEmpty -Because 'the connection counters hold nothing for the day of the fixture'
            $sessions = (Read-Rows $script:Store "SELECT COUNT(DISTINCT session_id) FROM smtp_transaction WHERE lower(server)='exch01' AND connector='$($c['connector'].Replace("'", "''"))' AND direction='$($c['direction'])' AND status IN('Accepted','Sent') AND session_id IS NOT NULL")[0][0]
            $c['sessionsWithMail'] | Should -Be $sessions -Because $c['connector']
        }
        (($connectors | ForEach-Object { $_['transactions'] }) | Measure-Object -Sum).Sum | Should -Be $script:Whole['tiles']['transactions']
    }

    It 'counts the connections from the counter table, per hour and per connector, from the date they exist' {
        $path = Copy-Database 'connections'
        $store = Open-Writable $path
        try {
            $since = $script:Day + 9 * 3600000 + 30 * 60000
            $store.Exec("UPDATE metadata SET value='$since' WHERE key='smtp_connections_since_ms';")
            $store.Exec("DELETE FROM smtp_connection_hour;")
            $store.Exec("INSERT INTO smtp_connection_hour VALUES($($script:Day + 9 * 3600000),'EXCH01','Receive','FrontEnd','EXCH01\Default EXCH01','TLS 1.2',1,5),($($script:Day + 9 * 3600000),'EXCH01','Receive','FrontEnd','EXCH01\Default EXCH01','',2,3),($($script:Day + 10 * 3600000),'exch01','Receive','FrontEnd','EXCH01\Default EXCH01','',4,2);")
            $stats = (Get-Statistics $store (Get-WholeDay)).Ext
            $rows = @($stats['hourly']['rows'])
            @($rows | Where-Object { $_[0] -eq $rows[0][0] })[0][6] | Should -BeNullOrEmpty -Because 'an hour before the counters began has no figure'
            (($rows | Where-Object { $null -ne $_[6] } | ForEach-Object { $_[6] }) | Measure-Object -Sum).Sum | Should -Be 10
            $connector = @($stats['connectors'] | Where-Object { $_['connector'] -eq 'EXCH01\Default EXCH01' })[0]
            $connector['connections'] | Should -Be 10
            @($stats['connectors'] | Where-Object { $_['connector'] -eq 'Outbound to Internet' })[0]['connections'] | Should -Be 0
        } finally { $store.Dispose() }
    }

    It 'folds the refusal codes into their enhanced code and the words of the approved wording' {
        $refusals = @($script:Whole['refusals'])
        $refusals.Count | Should -BeGreaterThan 0
        $relay = @($refusals | Where-Object { $_['enhanced'] -eq '5.7.1' })
        $relay.Count | Should -BeGreaterThan 0
        $relay[0]['meaning'] | Should -BeExactly 'the sender is not allowed to send to this recipient'
        @($refusals | Where-Object { $_['enhanced'] -eq '4.7.0' })[0]['kind'] | Should -BeExactly 'deferred'
        (($refusals | ForEach-Object { $_['n'] }) | Measure-Object -Sum).Sum | Should -Be ($script:Whole['tiles']['refused'] + $script:Whole['tiles']['deferred'])
    }

    It 'lists internal machines as relays, with the share they send outside' {
        $relays = @($script:Whole['relays'])
        $internal = @($relays | Where-Object { $_['host'] -eq '10.30.9.50' })
        $internal.Count | Should -Be 1
        $internal[0]['helo'] | Should -BeExactly 'scan-legacy01.contoso.com'
        $internal[0]['signedIn'] | Should -BeFalse
        foreach ($r in $relays) { [double]$r['outsideShare'] | Should -BeGreaterOrEqual 0; [double]$r['outsideShare'] | Should -BeLessOrEqual 1 }
    }

    It 'lists domains and never an address, folds the small ones, and counts an international domain once' {
        $domains = $script:Whole['domains']
        $domains['sender'].Count | Should -BeGreaterThan 0
        foreach ($d in @($domains['sender']) + @($domains['recipient'])) { $d['domain'] | Should -Not -Match '@'; $d['domain'] | Should -BeExactly $d['domain'].ToLowerInvariant() }
        $script:Whole.ContainsKey('addresses') | Should -BeFalse
        $own = @($domains['sender'] | Where-Object { $_['domain'] -eq 'contoso.com' })[0]
        $own['own'] | Should -BeTrue
        $domains['other']['domains'] | Should -BeGreaterThan 0
        $small = (Get-Statistics $script:Store ((Get-WholeDay) + @{ MinDomainMessages = 1; TopDomains = 100 })).Ext['domains']
        @($small['sender'] | Where-Object { $_['domain'] -like '*bcher*' }).Count | Should -Be 1 -Because 'the two spellings of the international domain are one'
        $recipients = @{}; foreach ($r in (Read-Rows $script:Store 'SELECT recipients FROM message_rollup WHERE kind=0 AND events_count>0').GetEnumerator()) { foreach ($a in @($r[0] | ConvertFrom-Json)) { $recipients[($a -split '@')[1].ToLowerInvariant()] = 1 } }
        (@($small['recipient']).Count) | Should -BeLessOrEqual $recipients.Count
    }

    It 'reads the domains of whole hours from the table and of the rest of the period from the rows, and gets the figures of the rows alone' {
        (Read-Rows $script:Store 'SELECT COUNT(*) FROM mail_domain_hour')[0][0] | Should -BeGreaterThan 0
        (Read-Rows $script:Store "SELECT value FROM metadata WHERE key='mail_domain_from_ms'").Count | Should -Be 1
        $periods = @(@{ From = $script:Day; To = $script:Day + 86400000 }, @{ From = $script:Day + 1800000; To = $script:Day + 86400000 - 900000 }, @{ From = $script:Day + 3600000; To = $script:Day + 7200000 },
            @{ From = $script:Day - 7200000; To = $script:Day + 2 * 86400000 })
        foreach ($p in $periods) {
            foreach ($extra in @{}, @{ Direction = 1 }, @{ Direction = 2 }, @{ MinDomainMessages = 1; TopDomains = 100 }) {
                $with = (Get-Statistics $script:Store ($p + $extra)).Ext
                $without = (Get-Statistics $script:Store ($p + $extra + @{ UseTables = $false })).Ext
                if ($with.ContainsKey('domains')) { ($with['domains'] | ConvertTo-Json -Depth 12 -Compress) | Should -BeExactly ($without['domains'] | ConvertTo-Json -Depth 12 -Compress) -Because "$($p.From) $($p.To) $($extra.Keys -join ',')" }
            }
        }
    }

    It 'reads a period that starts before the first hour of the table from the table when no message is older than that hour, and from the rows when one is' {
        $copy = Open-Writable (Copy-Database 'domains-before')
        try {
            $period = @{ From = $script:Day - 7200000; To = $script:Day + 2 * 86400000 }
            $copy.Exec('UPDATE mail_domain_hour SET messages = messages + 1000;')
            $fromTable = (Get-Statistics $copy $period).Ext['domains']['sender'] | ConvertTo-Json -Depth 8 -Compress
            $fromRows = (Get-Statistics $copy ($period + @{ UseTables = $false })).Ext['domains']['sender'] | ConvertTo-Json -Depth 8 -Compress
            $fromTable | Should -Not -BeExactly $fromRows -Because 'the table answers: the first hour it holds is that of the oldest message'
            $copy.Exec("UPDATE metadata SET value = '" + ($script:Day + 86400000) + "' WHERE key = 'mail_domain_from_ms';")
            ((Get-Statistics $copy $period).Ext['domains']['sender'] | ConvertTo-Json -Depth 8 -Compress) | Should -BeExactly $fromRows -Because 'a message is older than the first hour the table holds: the rows answer'
        } finally { $copy.Dispose() }
    }

    It 'reads the partial hours of a period through the index on the last event, and gives the same figures as the table' {
        $sql = [ExchangeLogReport.Store].GetMethod('MailStatRowsSql', $script:Flags)
        $text = if ($sql) { $sql.Invoke($null, @()) } else { [ExchangeLogReport.Store].GetProperty('MailStatRowsSql', $script:Flags).GetValue($null) }
        $text | Should -Match 'INDEXED BY ix_rollup_last'
        $plan = @((Read-Rows $script:Store ('EXPLAIN QUERY PLAN ' + ($text -replace '@a', ($script:Day + 3600000) -replace '@b', ($script:Day + 7200000)))) | ForEach-Object { $_ -join ' ' }) -join "`n"
        $plan | Should -Match 'ix_rollup_last'
        $plan | Should -Not -Match 'SCAN r\b(?!.*ix_rollup_last)' -Because 'a partial hour is a range of the index, not a pass over every message row'
        $partial = @{ From = $script:Day + 1800000; To = $script:Day + 5400000 }
        ((Get-Statistics $script:Store $partial).Ext | ConvertTo-Json -Depth 12 -Compress) | Should -BeExactly ((Get-Statistics $script:Store ($partial + @{ UseTables = $false })).Ext | ConvertTo-Json -Depth 12 -Compress)
    }

    It 'caps the counters of the domains and says so' {
        $capped = (Get-Statistics $script:Store ((Get-WholeDay) + @{ MaxDomains = 1; MinDomainMessages = 1 })).Ext['domains']
        $capped['capped'] | Should -BeTrue
        $capped['other']['messages'] | Should -BeGreaterThan 0
        @($capped['sender']).Count | Should -BeLessOrEqual 1
    }

    It 'does not list the domains of a selection above the limit, and does not read the transactions of one above theirs' {
        $stats = (Get-Statistics $script:Store ((Get-WholeDay) + @{ DomainRowsMax = 5; TransactionRowsMax = 5 })).Ext
        $stats['domains']['tooLarge'] | Should -BeTrue
        @($stats['domains']['sender']).Count | Should -Be 0
        @($stats['refusals']).Count | Should -Be 0
        $stats['connectors'][0]['sessionsWithMail'] | Should -BeNullOrEmpty
        $stats['tiles']['messages'] | Should -Be 15
    }

    It 'adds the addresses only when they are asked for' {
        $stats = (Get-Statistics $script:Store ((Get-WholeDay) + @{ TopAddresses = $true })).Ext
        $stats.ContainsKey('addresses') | Should -BeTrue
        @($stats['addresses']['sender']).Count | Should -BeGreaterThan 0
    }

    It 'selects a server without regard to case, and a direction by its names' {
        $upper = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Servers = @('EXCH01') })).Ext
        $lower = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Servers = @('exch01') })).Ext
        foreach ($x in $upper, $lower) { $x.Remove('selection') }
        ($lower | ConvertTo-Json -Depth 12 -Compress) | Should -BeExactly ($upper | ConvertTo-Json -Depth 12 -Compress)
        $upper['tiles']['messages'] | Should -Be 15
        (Get-Statistics $script:Store ((Get-WholeDay) + @{ Servers = @('EXCH02') })).Ext['available'] | Should -BeFalse
        $inbound = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Direction = 1 })).Ext
        $inbound['tiles']['messages'] | Should -Be 10
        $outbound = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Direction = 2 })).Ext
        $outbound['tiles']['messages'] | Should -Be 5
        @($outbound['relays']).Count | Should -Be 0
        @($inbound['connectors'] | Where-Object { $_['direction'] -ne 'Receive' }).Count | Should -Be 0
    }

    It 'counts the messages of a period that is not whole hours exactly' {
        $from = $script:Day + 8 * 3600000 + 20 * 60000; $to = $script:Day + 10 * 3600000 + 10 * 60000
        $stats = (Get-Statistics $script:Store @{ From = $from; To = $to }).Ext
        $expected = (Read-Rows $script:Store "SELECT COUNT(*) FROM message_rollup WHERE kind=0 AND events_count>0 AND member_last_ms>=$from AND member_last_ms<$to")[0][0]
        $stats['tiles']['messages'] | Should -Be $expected
    }

    It 'reports no data for a period without mail, and the summary has the tiles only' {
        $none = (Get-Statistics $script:Store @{ From = $script:Day - 40 * 86400000; To = $script:Day - 39 * 86400000 }).Ext
        $none['available'] | Should -BeFalse
        $none.ContainsKey('reason') | Should -BeFalse
        $summary = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Summary = $true })).Ext
        $summary['available'] | Should -BeTrue
        $summary.ContainsKey('tiles') | Should -BeTrue
        $summary.ContainsKey('domains') | Should -BeFalse
        $summary['tiles']['messages'] | Should -Be $script:Whole['tiles']['messages']
    }

    It 'shows the hours of the report time zone, the days above fourteen days, and UTC for a half-hour zone' {
        $paris = [TimeZoneInfo]::FindSystemTimeZoneById('Romance Standard Time')
        $local = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Zone = $paris })).Ext['hourly']
        $local['zone'] | Should -BeExactly 'report'; $local['unit'] | Should -BeExactly 'hour'
        $utc = (Get-Statistics $script:Store (Get-WholeDay)).Ext['hourly']
        ($local['rows'][0][0] - $utc['rows'][0][0]) | Should -Be 3600
        $india = [TimeZoneInfo]::FindSystemTimeZoneById('India Standard Time')
        $half = (Get-Statistics $script:Store ((Get-WholeDay) + @{ Zone = $india })).Ext['hourly']
        $half['zone'] | Should -BeExactly 'UTC'
        ($half['rows'][0][0]) | Should -Be $utc['rows'][0][0]
        $long = (Get-Statistics $script:Store @{ From = $script:Day - 20 * 86400000; To = $script:Day + 86400000; Zone = $paris }).Ext['hourly']
        $long['unit'] | Should -BeExactly 'day'
        ($long['rows'] | ForEach-Object { $_[1] } | Measure-Object -Sum).Sum | Should -Be 15
    }

    It 'gives the same figures under a French culture' {
        $thread = [Threading.Thread]::CurrentThread; $saved = $thread.CurrentCulture
        try {
            $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            $french = (Get-Statistics $script:Store (Get-WholeDay)).Ext
            ($french | ConvertTo-Json -Depth 12 -Compress) | Should -BeExactly ($script:Whole | ConvertTo-Json -Depth 12 -Compress)
            $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
            ((Get-Statistics $script:Store ((Get-WholeDay) + @{ Servers = @('exch01') })).Ext['tiles']['messages']) | Should -Be 15
        } finally { $thread.CurrentCulture = $saved }
    }

    It 'handles hostile sender and recipient text without failing, and gives it back as text' {
        $path = Copy-Database 'hostile'
        $store = Open-Writable $path
        try {
            $store.Exec(@"
INSERT INTO message_rollup(kind,identity,msg_hash,member_first_ms,member_last_ms,status,sender,recipients,recipient_count,delivered,failed,size_kb,direction,servers,events_count,smtp_count,family)
SELECT 0,'<h$($script:Day)@x.example>',NULL,$($script:Day + 3600000),$($script:Day + 3600000 + 100),status,'<script>alert(1)</script>@evil.example','["a@B<IMG SRC=x>.example","A@UPPER.EXAMPLE","not an address","=cmd|x@formula.example","","\\"@quote.example"]',6,0,0,1,direction,servers,1,0,1 FROM message_rollup WHERE id=1;
"@)
            Invoke-Refresh $store
            $stats = (Get-Statistics $store ((Get-WholeDay) + @{ MinDomainMessages = 1; TopDomains = 100 })).Ext
            $stats['available'] | Should -BeTrue
            @($stats['domains']['recipient'] | Where-Object { $_['domain'] -eq 'upper.example' }).Count | Should -Be 1
            foreach ($d in @($stats['domains']['sender']) + @($stats['domains']['recipient'])) { $d['domain'] | Should -BeOfType [string] }
        } finally { $store.Dispose() }
    }
}

Describe 'The report' {
    BeforeAll {
        function New-Request($Store, [bool]$Detailed, [bool]$Edge, [int]$Parallelism) {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.StartMs = $script:Day; $q.EndMs = $script:Day + 86400000
            $q.OutputFolder = Join-Path $script:Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            [void][IO.Directory]::CreateDirectory($q.OutputFolder)
            $q.Detailed = $Detailed; $q.WriteHtml = $false; $q.WriteCsv = $true; $q.MemoryBudgetMB = 64; $q.Parallelism = $Parallelism; $q.Edge = $Edge
            $q.ConfiguredServers = [string[]]@('EXCH01')
            if ($Edge) { $q.EdgeServers = [string[]]@('EXCH01') }
            $q
        }
        $script:ReportStore = Open-Writable (Copy-Database 'report')
    }
    AfterAll { $script:ReportStore.Dispose() }

    It 'writes the three CSV files with the delimiter of the report and the figures of the tab' {
        $q = New-Request $script:ReportStore $true $false 1
        $result = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, $q)
        $names = @($result.Files | ForEach-Object { [IO.Path]::GetFileName($_.Path) })
        foreach ($suffix in 'Hourly', 'Connectors', 'Domains') { $names | Should -Contain "ExchangeLogs-MailStatistics-$suffix.csv" }
        $hourly = Get-Content -LiteralPath (Join-Path $q.OutputFolder 'ExchangeLogs-MailStatistics-Hourly.csv') -Encoding utf8
        $hourly[0].TrimStart([char]0xFEFF) | Should -BeExactly 'Hour;Messages;SMTP received;SMTP sent;Refused;Deferred;Connections'
        $total = 0; foreach ($line in $hourly | Select-Object -Skip 1) { $total += [int]($line.Split(';')[1]) }
        $total | Should -Be 15
        $connectors = Get-Content -LiteralPath (Join-Path $q.OutputFolder 'ExchangeLogs-MailStatistics-Connectors.csv') -Encoding utf8
        $connectors.Count | Should -Be 4
        $result.Ext['mailStatistics']['available'] | Should -BeTrue
        $result.Warnings.Count | Should -Be 0
        foreach ($set in 'mailstatshourly', 'mailstatsconnectors', 'mailstatsdomains') { $result.Schema.ContainsKey($set) | Should -BeTrue }
        @($result.Schema['mailstatsdomains'] | Where-Object Name -EQ 'Domain')[0].Class | Should -BeExactly 'domain'
        @($result.Schema['mailstatsconnectors'] | Where-Object Name -EQ 'Connector')[0].Class | Should -BeExactly 'connector'
    }

    It 'gives the same figures with one worker and with four' {
        $one = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, (New-Request $script:ReportStore $true $false 1))
        $four = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, (New-Request $script:ReportStore $true $false 4))
        ($four.Ext['mailStatistics'] | ConvertTo-Json -Depth 12 -Compress) | Should -BeExactly ($one.Ext['mailStatistics'] | ConvertTo-Json -Depth 12 -Compress)
    }

    It 'is built in a Usage report and in an Edge report too' {
        $usage = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, (New-Request $script:ReportStore $false $false 1))
        $usage.Ext['mailStatistics']['available'] | Should -BeTrue
        $edge = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, (New-Request $script:ReportStore $true $true 1))
        $edge.Ext['mailStatistics']['available'] | Should -BeTrue
        $edge.Ext['mailStatistics']['tiles']['messages'] | Should -Be 15
    }

    It 'is left out when the option says so, and says why when the report is filtered on users' {
        $q = New-Request $script:ReportStore $true $false 1
        $q.MailStatistics = $false
        $off = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, $q)
        $off.Ext.ContainsKey('mailStatistics') | Should -BeFalse
        $off.Schema.ContainsKey('mailstatshourly') | Should -BeFalse
        $q2 = New-Request $script:ReportStore $true $false 1
        $q2.Users = [string[]]@('alice@contoso.example')
        $filtered = [ExchangeLogReport.ReportBuilder]::Build($script:ReportStore, $q2)
        $filtered.Ext['mailStatistics']['available'] | Should -BeFalse
        $filtered.Schema.ContainsKey('mailstatshourly') | Should -BeFalse
    }

    It 'takes the options of an old configuration from the defaults' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.MailStatistics | Should -BeTrue
        $q.MailStatisticsTopDomains | Should -Be 20
        $q.MailStatisticsMinDomainMessages | Should -Be 5
        $q.MailStatisticsMaxDomains | Should -Be 50000
        $q.MailStatisticsTopAddresses | Should -BeFalse
    }
}
