#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    if (-not ('ServeFixtures' -as [type])) {
        Add-Type -LiteralPath (Join-Path $PSScriptRoot 'ServeFixtures.cs') -IgnoreWarnings -WarningAction SilentlyContinue -ReferencedAssemblies @(
            (Join-Path $script:Root 'lib\sqlite\Microsoft.Data.Sqlite.dll'),
            'System.Runtime', 'System.Data.Common', 'System.Reflection', 'System.Net.Sockets', 'System.Net.Primitives',
            'System.Text.Encoding.Extensions', 'System.IO', 'System.Collections', 'System.Linq.Expressions', 'System.ComponentModel.Primitives', 'netstandard')
    }
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-schema14-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:StoreType = [ExchangeLogReport.Store]
    $script:NonPublic = [Reflection.BindingFlags]'NonPublic,Static'

    # The contract of the objects (names, columns in order, primary key in order): written here, not read from the engine.
    $script:Contract = @(
        @{ Table = 'smtp_connection_hour'; Columns = 'hour_ms,server,direction,role,connector,tls,outcome,n'; Key = 'hour_ms,server,direction,role,connector,tls,outcome'; Nocase = 'server,connector' }
        @{ Table = 'smtp_tls_hour'; Columns = 'hour_ms,server,direction,connector,tls,cipher,kex,n'; Key = 'hour_ms,server,direction,connector,tls,cipher,kex'; Nocase = 'server,connector' }
        @{ Table = 'smtp_tls_dirty'; Columns = 'hour_ms,server'; Key = 'hour_ms,server'; Nocase = 'server' }
        @{ Table = 'mail_stat_hour'; Columns = 'hour_ms,server,direction,status,duration_class,size_class,n,bytes,duration_ms'; Key = 'hour_ms,server,direction,status,duration_class,size_class'; Nocase = 'server' }
        @{ Table = 'mail_stat_dirty'; Columns = 'rollup_id'; Key = 'rollup_id'; Nocase = '' }
        @{ Table = 'queue_metric'; Columns = 'id,name'; Key = 'id'; Nocase = 'name' }
        @{ Table = 'queue_stat_5m'; Columns = 'bucket_ms,server,metric,source,n,sum,min,max'; Key = 'bucket_ms,server,metric,source'; Nocase = 'server' }
        @{ Table = 'queue_stat_hour'; Columns = 'hour_ms,server,metric,source,n,sum,min,max,hist'; Key = 'hour_ms,server,metric,source'; Nocase = 'server' }
        @{ Table = 'transport_episode'; Columns = 'server,kind,start_ms,end_ms,source,detail'; Key = 'server,kind,start_ms,source'; Nocase = 'server' }
        @{ Table = 'queue_nexthop_hour'; Columns = 'hour_ms,server,next_hop,sessions,failed,messages,bytes,queue_max,queue_sum'; Key = 'hour_ms,server,next_hop'; Nocase = 'server,next_hop' }
        @{ Table = 'discover_snapshot'; Columns = 'id,taken_ms,imported_ms,origin'; Key = 'id'; Nocase = '' }
        @{ Table = 'discover_object'; Columns = 'kind,guid,name,data,first_snapshot,last_snapshot'; Key = 'kind,guid'; Nocase = 'kind,guid' }
    )
    $script:AddedColumns = @('smtp_transaction.tls_detail', 'message_event.custom_data', 'message_rollup.family', 'message_rollup.result', 'message_rollup.sendings', 'message_rollup.marks')
    # The family of the 3.1 status texts (contract C2, ResultModel.FamilyOfLegacyStatus): the compatibility mapping the reconciliation writes.
    $script:FamilyOfStatus = @{
        'Delivered' = 1; 'Delivered and sent to external' = 1; 'Delivered and handed off' = 1
        'Sent to external' = 2; 'Handed off outside collection' = 2; 'Sent (SMTP)' = 2
        'In transit' = 3; 'Accepted (SMTP)' = 3; 'Deferred' = 4
        'Failed' = 5; 'Partially failed' = 5; 'Poison' = 5; 'Dropped' = 5; 'Partially dropped' = 5
        'Suppressed (by design)' = 6; 'Deferred (SMTP)' = 7; 'Rejected (SMTP)' = 7; 'Not completed (SMTP)' = 7
    }

    function New-Populated([string]$Name, [int]$Bulk = 0) {
        $s = [ExchangeLogReport.Store]::new((Join-Path $script:Work ($Name + '.sqlite')), $false, 'synthetic')
        $s.Exec(@"
INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count,total_bytes,subject) VALUES
(1792000000000,'EX1','RECEIVE','<Case@invalid>','a','alpha@invalid','one@invalid;two@invalid',2,8192,'subject'),
(1792000000100,'EX1','DELIVER','<Case@invalid>','b','alpha@invalid','one@invalid',1,8192,NULL),
(1792000000200,'EX2','FAIL','<Case@invalid>','c','alpha@invalid','two@invalid',1,8192,NULL),
(1792000000300,'EX1','RECEIVE','<ok@invalid>','d','beta@invalid','one@invalid',1,4096,'delivered'),
(1792000000400,'EX1','DELIVER','<ok@invalid>','e','beta@invalid','one@invalid',1,4096,NULL),
(1792000000500,'EX1','RECEIVE','<failed@invalid>','f','beta@invalid','one@invalid',1,1024,'failed'),
(1792000000600,'EX1','FAIL','<failed@invalid>','g','beta@invalid','one@invalid',1,1024,NULL),
(1792000000700,'EX2','RECEIVE','<deferred@invalid>','h','gamma@invalid','one@invalid',1,2048,'deferred'),
(1792000000800,'EX2','DEFER','<deferred@invalid>','i','gamma@invalid','one@invalid',1,2048,NULL),
(1791900000000,'EX1','RECEIVE','<transit@invalid>','j','beta@invalid','one@invalid',1,1024,'transit');
INSERT INTO smtp_transaction(time_ms,end_ms,server,direction,session_id,message_id,status,mail_from,rcpts) VALUES
(1792000001000,1792000001100,'EX1','Receive','s1','<smtp-rejected@invalid>','Rejected','gamma@invalid','one@invalid'),
(1792000001200,1792000001300,'EX1','Receive','s2','<smtp-deferred@invalid>','Deferred','gamma@invalid','one@invalid'),
(1792000001400,1792000001500,'EX1','Receive','s3','<smtp-accepted@invalid>','Accepted','gamma@invalid','one@invalid'),
(1792000001600,1792000001700,'EX1','Send','s4','<smtp-sent@invalid>','Sent','gamma@invalid','one@invalid'),
(1792000001800,1792000001900,'EX1','Send','s5','<smtp-open@invalid>',NULL,'gamma@invalid','one@invalid'),
(1792000002000,1792000002100,'EX1','Receive','s6',NULL,'Rejected','gamma@invalid','one@invalid');
"@)
        if ($Bulk) {
            $s.Exec("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x<$Bulk) INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count,total_bytes) " +
                "SELECT 1792100000000+x,'EX1','RECEIVE','<bulk'||x||'@invalid>','bulk'||x,'a@invalid','b@invalid',1,1000 FROM n;")
        }
        $tx = $s.Begin()
        try { $s.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
        return $s
    }
    # A copy of the database with the shape of schema 13 (what the released 3.1.0 writes), closed.
    function New-Schema13Copy($Store, [string]$Name) {
        $path = Join-Path $script:Work ($Name + '.sqlite')
        $db = [ServeFixtures]::Schema13Copy($Store, $path)
        try { $c = $db.CreateCommand(); $c.CommandText = 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;'; [void]$c.ExecuteNonQuery() } finally { $db.Dispose() }
        return $path
    }
    function Read-Raw([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadWrite;Pooling=False")
        try {
            $db.Open()
            $c = $db.CreateCommand(); $c.CommandText = $Sql
            $table = [Collections.Generic.List[object]]::new()
            $r = $c.ExecuteReader()
            while ($r.Read()) { $row = for ($i = 0; $i -lt $r.FieldCount; $i++) { if ($r.IsDBNull($i)) { $null } else { $r.GetValue($i) } }; $table.Add(@($row)) }
            $r.Dispose()
            return , $table
        } finally { $db.Dispose() }
    }
    function Read-One([string]$Path, [string]$Sql) { $rows = Read-Raw $Path $Sql; if ($rows.Count) { $rows[0][0] } }
    function Run-Raw([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadWrite;Pooling=False")
        try { $db.Open(); $c = $db.CreateCommand(); $c.CommandText = $Sql; [void]$c.ExecuteNonQuery() } finally { $db.Dispose() }
    }
    # Every object of the database that is not an internal table: type, name, table and canonical text.
    function Get-Objects([string]$Path) {
        # The text of the tables a legacy fixture rebuilds (column order of the stored tables) is not compared; the derived and schema-14 tables are.
        ((Read-Raw $Path @"
SELECT type,name,tbl_name,CASE WHEN type='table' AND name IN('message_rollup','message_rollup_dirty','message_rollup_value','source_fields','smtp_client_value','smtp_client','smtp_client_hour',
 'smtp_client_pending','smtp_client_dirty','mail_flow_hour','mail_flow_dirty','smtp_connection_hour','smtp_tls_hour','smtp_tls_dirty','mail_stat_hour','mail_stat_dirty','queue_metric',
 'queue_stat_5m','queue_stat_hour','transport_episode','queue_nexthop_hour','discover_snapshot','discover_object','size_hour','database_size_day','perf_instance','perf_stat_hour','perf_stat_day',
 'perf_detail_hour','perf_minute','access_hour','server_profile') OR type<>'table' THEN COALESCE(sql,'') ELSE '' END
FROM sqlite_master WHERE name NOT LIKE 'sqlite_stat%' ORDER BY type,name
"@) | ForEach-Object { $_ -join '|' }) -join "`n"
    }
    # The rollup rows keyed by identity (ids and dictionary codes are not part of the comparison), with the added columns.
    # -IgnoreRoute: two collections of the same logs may order events of the same millisecond differently, so the route texts (servers, events) are left out.
    function Get-Rollup([string]$Path, [switch]$IgnoreRoute) {
        $servers = if ($IgnoreRoute) { "''" } else { 'v.text' }; $events = if ($IgnoreRoute) { "''" } else { 'x.text' }
        ((Read-Raw $Path @"
SELECT r.kind,r.identity,r.msg_hash,COALESCE(r.first_ms,r.member_first_ms),COALESCE(r.last_ms,r.member_last_ms),s.text,r.sender,r.recipients,r.recipient_count,r.delivered,r.failed,
 r.subject,r.size_kb,d.text,$servers,$events,r.events_count,r.smtp_count,r.family,r.result,r.sendings,r.marks
FROM message_rollup r LEFT JOIN message_rollup_value s ON s.id=r.status LEFT JOIN message_rollup_value d ON d.id=r.direction LEFT JOIN message_rollup_value v ON v.id=r.servers LEFT JOIN message_rollup_value x ON x.id=r.events
ORDER BY r.kind,r.identity COLLATE BINARY
"@) | ForEach-Object { $_ -join '|' }) -join "`n"
    }
    function Open-Writable([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    $script:KillScript = Join-Path $script:Work 'kill-at-step.ps1'
    Set-Content -LiteralPath $script:KillScript -Encoding utf8 -Value @'
param([string]$Root, [string]$Database, [string]$Step, [int]$Chunk)
Import-Module (Join-Path $Root 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $Root 3>$null
$type = [ExchangeLogReport.Store]
$flags = [Reflection.BindingFlags]'NonPublic,Static'
$type.GetField('Schema14ChunkKeys', $flags).SetValue($null, $Chunk)
$hook = { param($name) if ($name -eq $Step) { [Diagnostics.Process]::GetCurrentProcess().Kill() } }.GetNewClosure()
$type.GetField('Schema14StepHook', $flags).SetValue($null, [Action[string]]$hook)
$store = [ExchangeLogReport.Store]::new($Database, $false, 'synthetic')
$store.Dispose()
exit 0
'@
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Schema 14: a new database' {
    BeforeAll { $script:Fresh = New-Populated 'fresh'; $script:FreshPath = $script:Fresh.FilePath }
    AfterAll { $script:Fresh.Dispose() }

    It 'is the current schema and has every table of schema 14, the contract, with its columns, its key and its case-insensitive columns' {
        [ExchangeLogReport.Store]::SchemaVersion | Should -Be '15'
        Read-One $script:FreshPath "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        foreach ($t in $script:Contract) {
            $columns = ((Read-Raw $script:FreshPath "SELECT name FROM pragma_table_info('$($t.Table)') ORDER BY cid") | ForEach-Object { $_[0] }) -join ','
            $columns | Should -Be $t.Columns -Because $t.Table
            $key = ((Read-Raw $script:FreshPath "SELECT name FROM pragma_table_info('$($t.Table)') WHERE pk>0 ORDER BY pk") | ForEach-Object { $_[0] }) -join ','
            $key | Should -Be $t.Key -Because $t.Table
            $sql = Read-One $script:FreshPath "SELECT sql FROM sqlite_master WHERE type='table' AND name='$($t.Table)'"
            foreach ($column in @($t.Nocase -split ',' | Where-Object { $_ })) { $sql | Should -Match "(?i)\b$column\b TEXT NOT NULL( DEFAULT '')? COLLATE NOCASE" -Because "$($t.Table).$column" }
        }
        foreach ($t in 'smtp_connection_hour', 'smtp_tls_hour', 'smtp_tls_dirty', 'mail_stat_hour', 'queue_stat_5m', 'queue_stat_hour', 'transport_episode', 'queue_nexthop_hour', 'discover_object') {
            (Read-One $script:FreshPath "SELECT sql FROM sqlite_master WHERE name='$t'") | Should -Match 'WITHOUT ROWID$' -Because $t
        }
    }

    It 'adds the columns of the contract with their declared types and defaults' {
        foreach ($c in $script:AddedColumns) {
            $table, $column = $c -split '\.'
            (Read-One $script:FreshPath "SELECT count(*) FROM pragma_table_info('$table') WHERE name='$column'") | Should -Be 1 -Because $c
        }
        $info = Read-Raw $script:FreshPath 'SELECT name,type,"notnull",dflt_value FROM pragma_table_info(''message_rollup'') WHERE name IN(''family'',''result'',''sendings'',''marks'') ORDER BY cid'
        ($info | ForEach-Object { $_ -join ':' }) -join ',' | Should -Be 'family:INTEGER:0:,result:INTEGER:0:,sendings:INTEGER:1:1,marks:INTEGER:1:0'
        (Read-One $script:FreshPath "SELECT type FROM pragma_table_info('smtp_transaction') WHERE name='tls_detail'") | Should -Be 'TEXT'
        (Read-One $script:FreshPath "SELECT type FROM pragma_table_info('message_event') WHERE name='custom_data'") | Should -Be 'TEXT'
    }

    It 'writes the metadata keys of the contract and none of the keys that other parts own' {
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        Read-One $script:FreshPath "SELECT value FROM metadata WHERE key='recipient_rules_version'" | Should -Be '2'
        Read-One $script:FreshPath "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        foreach ($key in 'smtp_connections_since_ms', 'tls_detail_since_ms', 'custom_data_since_ms') {
            $value = [long](Read-One $script:FreshPath "SELECT value FROM metadata WHERE key='$key'")
            $value | Should -BeGreaterThan ($now - 600000) -Because $key
            $value | Should -BeLessOrEqual $now
        }
        foreach ($key in 'identity_evidence_scan_eas', 'discover_last_ms') { (Read-One $script:FreshPath "SELECT count(*) FROM metadata WHERE key='$key'") | Should -Be 0 }
    }

    It 'creates the two tables of the integrity ledger, empty until the first run that writes' {
        foreach ($name in 'integrity_seal', 'integrity_range') {
            (Read-One $script:FreshPath "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='$name'") | Should -Be 1 -Because $name
            (Read-One $script:FreshPath "SELECT count(*) FROM $name") | Should -Be 0 -Because $name
        }
    }

    It 'queues the rollup rows for the hourly statistics through three triggers' {
        $names = ((Read-Raw $script:FreshPath "SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE 'tr_message_rollup_stat_%' ORDER BY name") | ForEach-Object { $_[0] }) -join ','
        $names | Should -Be 'tr_message_rollup_stat_delete,tr_message_rollup_stat_insert,tr_message_rollup_stat_update'
        Read-One $script:FreshPath 'SELECT count(*) FROM message_rollup' | Should -BeGreaterThan 10
        Read-One $script:FreshPath 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0 -Because 'the writer that stored the rollup rows counted them'
        Read-One $script:FreshPath 'SELECT COALESCE(SUM(n),0) FROM mail_stat_hour' | Should -Be (Read-One $script:FreshPath 'SELECT count(*) FROM message_rollup WHERE kind=0 AND events_count>0')
        $s = New-Populated 'triggers'
        try {
            $s.Exec('DELETE FROM mail_stat_dirty')
            # A column the statistics read queues the row; a column they do not read does not.
            $s.Exec("UPDATE message_rollup SET subject='changed' WHERE identity='<ok@invalid>'")
            $s.Scalar('SELECT count(*) FROM mail_stat_dirty', $null) | Should -Be 0
            $s.Exec("UPDATE message_rollup SET size_kb=99 WHERE identity='<ok@invalid>'")
            $s.Scalar('SELECT count(*) FROM mail_stat_dirty', $null) | Should -Be 1
            foreach ($column in 'marks', 'events_count', 'kind') {
                $s.Exec('DELETE FROM mail_stat_dirty')
                $s.Exec("UPDATE message_rollup SET $column=$column WHERE identity='<ok@invalid>'")
                $s.Scalar('SELECT count(*) FROM mail_stat_dirty', $null) | Should -Be 1 -Because $column
            }
            $id = $s.Scalar("SELECT id FROM message_rollup WHERE identity='<failed@invalid>'", $null)
            $s.Exec("DELETE FROM message_rollup WHERE id=$id")
            $s.Scalar("SELECT count(*) FROM mail_stat_dirty WHERE rollup_id=$id", $null) | Should -Be 1
            $s.Exec("INSERT INTO message_rollup(kind,identity,msg_hash,member_first_ms,member_last_ms,status,recipients,recipient_count,delivered,failed,events_count,smtp_count) SELECT kind,'<new@invalid>',NULL,member_first_ms,member_last_ms,status,recipients,recipient_count,delivered,failed,events_count,smtp_count FROM message_rollup LIMIT 1")
            $s.Scalar("SELECT count(*) FROM mail_stat_dirty WHERE rollup_id=(SELECT id FROM message_rollup WHERE identity='<new@invalid>')", $null) | Should -Be 1
        } finally { $s.Dispose() }
    }

    It 'passes the exact verification of the derived objects, and fails it when an object of schema 14 differs' {
        $path = Join-Path $script:Work 'tampered.sqlite'
        $source = New-Populated 'tamper-source'
        try { $copy = [ServeFixtures]::LegacyCopy($source, $path, 12); $copy.Dispose() } finally { $source.Dispose() }
        $store = Open-Writable $path   # upgrades the schema-12 copy to the current shape
        $store.Dispose()
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
        Run-Raw $path 'DROP TRIGGER tr_message_rollup_stat_update'
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { { $read.VerifyServeRollups() } | Should -Throw '*missing or noncanonical object: tr_message_rollup_stat_update*' } finally { $read.Dispose() }
    }

    It 'refuses a database of a newer schema without changing it' {
        $path = Join-Path $script:Work 'newer.sqlite'
        $s = Open-Writable $path; $s.Dispose()
        Run-Raw $path "UPDATE metadata SET value='16' WHERE key='schema_version'"
        $hash = (Get-FileHash -LiteralPath $path).Hash
        { Open-Writable $path } | Should -Throw '*newer schema; no changes were made*'
        { [ExchangeLogReport.Store]::PendingUpgrade($path) } | Should -Throw '*newer schema; no changes were made*'
        (Get-FileHash -LiteralPath $path).Hash | Should -BeExactly $hash
    }
}

Describe 'Schema 14: the compatibility mapping of the result family' {
    It 'maps every status of the 3.1 vocabulary as contract C2 says' {
        $map = $script:StoreType.GetMethod('LegacyResultFamily', $script:NonPublic)
        foreach ($entry in $script:FamilyOfStatus.GetEnumerator()) { $map.Invoke($null, @([string]$entry.Key)) | Should -Be $entry.Value -Because $entry.Key }
        $map.Invoke($null, @([string]'Something else')) | Should -Be 0
        $map.Invoke($null, @($null)) | Should -Be 0
    }

    It 'writes the family and the code of the result model for every stored message, and keeps the 3.1 status' {
        $s = New-Populated 'family'
        try {
            $rows = $s.Query('SELECT v.text,r.family,r.result,r.sendings,r.marks FROM message_rollup r JOIN message_rollup_value v ON v.id=r.status', $null).Rows
            $rows.Count | Should -BeGreaterThan 10
            $seen = @{}
            foreach ($r in $rows) {
                $script:FamilyOfStatus.ContainsKey($r[0]) | Should -BeTrue -Because "status '$($r[0])' must be in the mapping"
                $r[1] | Should -Be $script:FamilyOfStatus[$r[0]] -Because $r[0]
                [int][math]::Floor($r[2] / 100) | Should -Be $r[1] -Because "the code of '$($r[0])' belongs to its family"; $r[3] | Should -BeGreaterThan 0
                $seen[$r[0]] = $true
            }
            foreach ($status in 'Delivered', 'Failed', 'Partially failed', 'Deferred', 'In transit', 'Rejected (SMTP)', 'Deferred (SMTP)', 'Accepted (SMTP)', 'Sent (SMTP)', 'Not completed (SMTP)') { $seen.ContainsKey($status) | Should -BeTrue -Because "the fixture has a '$status' message" }
        } finally { $s.Dispose() }
    }

    It 'queues the rows it writes for the statistics whether the triggers of the connection run or not' {
        foreach ($triggersOff in $false, $true) {
            $s = New-Populated ('queue' + $triggersOff)
            try {
                $s.Exec('DELETE FROM mail_stat_dirty')
                if ($triggersOff) { [void]$script:StoreType.GetMethod('SetTriggersEnabled', [Reflection.BindingFlags]'NonPublic,Instance').Invoke($s, @($false)) }
                # One identity changes, one disappears; without triggers the keys are queued by hand, as the collector does.
                $s.Exec("UPDATE message_event SET total_bytes=777 WHERE message_id='<ok@invalid>'")
                $s.Exec("DELETE FROM message_event WHERE message_id='<failed@invalid>'")
                if ($triggersOff) { $s.Exec("INSERT OR IGNORE INTO message_rollup_dirty SELECT 'message',identity,msg_hash FROM message_rollup WHERE identity IN('<ok@invalid>','<failed@invalid>')") }
                $s.Exec('DELETE FROM mail_stat_dirty')
                $counted = $s.Scalar('SELECT COALESCE(SUM(n),0) FROM mail_stat_hour', $null)
                $tx = $s.Begin(); try { $s.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
                # The rows it queued are counted in the same transaction: the queue is empty and the hours hold the rows that are left.
                $s.Scalar('SELECT count(*) FROM mail_stat_dirty', $null) | Should -Be 0 -Because "triggers off: $triggersOff"
                $s.Scalar("SELECT count(*) FROM message_rollup WHERE identity='<failed@invalid>'", $null) | Should -Be 0
                $left = $s.Scalar('SELECT count(*) FROM message_rollup WHERE kind=0 AND events_count>0', $null)
                $s.Scalar('SELECT COALESCE(SUM(n),0) FROM mail_stat_hour', $null) | Should -Be $left -Because "the deleted row is no longer counted, triggers off: $triggersOff"
                $left | Should -BeLessThan $counted
            } finally { $s.Dispose() }
        }
    }
}

Describe 'Schema 14: the upgrade of a schema-13 database' {
    BeforeAll {
        $script:Source = New-Populated 'source' -Bulk 1500
        $script:Path13 = New-Schema13Copy $script:Source 'v13'
        $script:Expected = $script:Source.FilePath
        $script:Source.Dispose()
    }

    It 'starts from a database of schema 13 that has none of the objects of schema 14' {
        Read-One $script:Path13 "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '13'
        foreach ($t in $script:Contract) { (Read-One $script:Path13 "SELECT count(*) FROM sqlite_master WHERE name='$($t.Table)'") | Should -Be 0 }
        foreach ($c in $script:AddedColumns) { $table, $column = $c -split '\.'; (Read-One $script:Path13 "SELECT count(*) FROM pragma_table_info('$table') WHERE name='$column'") | Should -Be 0 }
    }

    It 'announces what it will do without changing the file, under any culture' {
        $hash = (Get-FileHash -LiteralPath $script:Path13).Hash
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            foreach ($name in 'en-US', 'fr-FR') {
                [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::new($name)
                $plan = [ExchangeLogReport.Store]::PendingUpgrade($script:Path13)
                $plan | Should -Not -BeNullOrEmpty
                $plan.From | Should -Be 13
                $plan.To | Should -Be 15
                $plan.Messages | Should -Be (Read-One $script:Path13 'SELECT count(*) FROM message_rollup')
                $plan.Messages | Should -BeGreaterThan 1500
                $plan.DatabaseBytes | Should -BeGreaterOrEqual (Get-Item -LiteralPath $script:Path13).Length
                $plan.EstimatedSeconds | Should -BeGreaterThan 0
                $plan.Changes.Count | Should -BeGreaterThan 6
                ($plan.Changes -join ' ') | Should -Match "\b$($plan.Messages)\b" -Because "the count is written without a group separator in $name"
                foreach ($line in $plan.Changes) { $line | Should -Match '^[A-Z].*\.$' }
                ($plan.Changes -join ' ') | Should -Not -Match '[A-Za-z]:\\|\\\\|@' -Because 'the announcement names no path, no host and no account'
            }
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
        (Get-FileHash -LiteralPath $script:Path13).Hash | Should -BeExactly $hash
        [ExchangeLogReport.Store]::PendingUpgrade((Join-Path $script:Work 'absent.sqlite')) | Should -BeNullOrEmpty
    }

    It 'upgrades in place to the shape and the rows of a database written at schema 14, under fr-FR' {
        $path = Join-Path $script:Work 'upgraded.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        $started = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::new('fr-FR')
            $s = Open-Writable $path; $s.Dispose()
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        foreach ($key in 'smtp_connections_since_ms', 'tls_detail_since_ms', 'custom_data_since_ms') {
            $value = [long](Read-One $path "SELECT value FROM metadata WHERE key='$key'")
            $value | Should -BeGreaterOrEqual $started -Because $key
            (Read-One $path "SELECT typeof(value) FROM metadata WHERE key='$key'") | Should -Be 'text'
        }
        Read-One $path 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0 -Because 'the upgrade counted the rows it queued'
        Read-One $path 'SELECT COALESCE(SUM(n),0) FROM mail_stat_hour' | Should -Be (Read-One $path 'SELECT count(*) FROM message_rollup WHERE kind=0 AND events_count>0')
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
        # The second open changes nothing.
        $cookie = Read-One $path 'PRAGMA schema_version'
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path 'PRAGMA schema_version' | Should -Be $cookie
    }

    It 'upgrades a read-only open the way a report does, and the portal-side open does not' {
        $path = Join-Path $script:Work 'report.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic'); $read.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        $other = Join-Path $script:Work 'portal.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $other
        [void][ExchangeLogReport.Store]::RequiresUpgrade($other)
        Read-One $other "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '13'
    }

    It 'upgrades the older schemas to the same shape as a new database' {
        $s = Open-Writable $script:Expected
        try {
            foreach ($version in 6, 8, 11, 12) {
                $path = Join-Path $script:Work "old$version.sqlite"
                $db = [ServeFixtures]::LegacyCopy($s, $path, $version)
                try { $c = $db.CreateCommand(); $c.CommandText = 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;'; [void]$c.ExecuteNonQuery() } finally { $db.Dispose() }
                $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
                $plan.From | Should -Be $version
                $plan.Changes[0] | Should -Match "from schema $version to schema 13 first" -Because "from $version"
                $old = Open-Writable $path; $old.Dispose()
                Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15' -Because "from $version"
                Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
                Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected) -Because "from $version"
                Read-One $path 'SELECT count(*) FROM message_rollup WHERE family IS NULL' | Should -Be 0 -Because "from $version"
            }
        } finally { $s.Dispose() }
    }

    It 'leaves the recomputation to the end of the collection when it is deferred, then completes it' {
        $path = Join-Path $script:Work 'deferred.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $field = $script:StoreType.GetField('DeferSchema14Recompute', [Reflection.BindingFlags]'Public,Static')
        $field.SetValue($null, $true)
        try { $s = Open-Writable $path } finally { $field.SetValue($null, $false) }
        try {
            Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'pending'
            $total = Read-One $path 'SELECT count(*) FROM message_rollup'
            Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be $total
            $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
            $plan.From | Should -Be 15; $plan.To | Should -Be 15
            $plan.Messages | Should -Be $total
            $plan.Changes[0] | Should -Match 'Finishes the recomputation'
            $drained = $s.DrainMessageRollups(500, [Threading.CancellationToken]::None)
            $drained | Should -Be $total
        } finally { $s.Dispose() }
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
    }

    It 'rolls the additive part back when a step fails, and the next open completes it' {
        $path = Join-Path $script:Work 'failed.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $field = $script:StoreType.GetField('Schema14StepHook', $script:NonPublic)
        $field.SetValue($null, [Action[string]] { param($step) if ($step -eq 'additive') { throw 'synthetic failure' } })
        try { { Open-Writable $path } | Should -Throw '*synthetic failure*' } finally { $field.SetValue($null, $null) }
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '13'
        Read-One $path "SELECT count(*) FROM sqlite_master WHERE name IN('mail_stat_hour','mail_stat_dirty','smtp_connection_hour','tr_message_rollup_stat_insert')" | Should -Be 0
        Read-One $path "SELECT count(*) FROM pragma_table_info('message_rollup') WHERE name='family'" | Should -Be 0
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
    }

    It 'completes after the process is killed during <Step>' -ForEach @(
        @{ Step = 'additive'; Version = '13'; Recompute = $null; Queue = 'untouched' }
        @{ Step = 'committed'; Version = '14'; Recompute = 'pending'; Queue = 'full' }
        @{ Step = 'recompute'; Version = '14'; Recompute = 'pending'; Queue = 'full' }
        @{ Step = 'recompute-chunk'; Version = '14'; Recompute = 'pending'; Queue = 'partial' }
    ) {
        $path = Join-Path $script:Work "killed-$Step.sqlite"
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:KillScript`"", '-Root', "`"$script:Root`"", '-Database', "`"$path`"", '-Step', $Step, '-Chunk', '200')
        $p.ExitCode | Should -Not -Be 0 -Because 'the process was killed'
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be $Version
        $recompute = Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'"
        $recompute | Should -Be $Recompute
        $total = Read-One $path 'SELECT count(*) FROM message_rollup'
        $queue = Read-One $path 'SELECT count(*) FROM message_rollup_dirty'
        switch ($Queue) {
            'untouched' { $queue | Should -Be 0 }
            'full' { $queue | Should -Be $total }
            'partial' { $queue | Should -BeGreaterThan 0; $queue | Should -BeLessThan $total }
        }
        $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
        $plan | Should -Not -BeNullOrEmpty -Because 'an interrupted upgrade is announced again'
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
    }
}

Describe 'Schema 14: EnsureShape14 on a partial shape' {
    BeforeAll {
        $script:Base = New-Populated 'shape' -Bulk 40
        $script:BasePath = $script:Base.FilePath
        $script:Base.Exec('PRAGMA wal_checkpoint(TRUNCATE)')
    }
    AfterAll { $script:Base.Dispose() }

    It 'creates the missing tables, columns and triggers, queues the statistics again and completes the results' {
        $path = Join-Path $script:Work 'partial.sqlite'
        $copy = [ServeFixtures]::LegacyCopy($script:Base, $path, 12)
        $copy.Dispose()
        $s = Open-Writable $path; $s.Dispose()   # schema 14 again, through the chain
        Get-Objects $path | Should -BeExactly (Get-Objects $script:BasePath)
        Run-Raw $path @'
DROP TABLE mail_stat_hour; DROP TABLE mail_stat_dirty; DROP TABLE queue_metric; DROP TABLE discover_object;
DROP TRIGGER tr_message_rollup_stat_update;
DROP TRIGGER tr_message_rollup_stat_delete;
DROP TRIGGER tr_message_rollup_stat_insert;
CREATE TRIGGER tr_message_rollup_stat_insert AFTER INSERT ON message_rollup BEGIN SELECT 1; END;
ALTER TABLE smtp_transaction DROP COLUMN tls_detail;
ALTER TABLE message_event DROP COLUMN custom_data;
ALTER TABLE message_rollup DROP COLUMN defers;
ALTER TABLE message_rollup DROP COLUMN marks;
ALTER TABLE message_rollup DROP COLUMN sendings;
UPDATE metadata SET value='done' WHERE key='schema14_recompute';
'@
        $s = Open-Writable $path; $s.Dispose()
        Get-Objects $path | Should -BeExactly (Get-Objects $script:BasePath)
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Read-One $path 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0 -Because 'every row was queued again and counted'
        Read-One $path 'SELECT COALESCE(SUM(n),0) FROM mail_stat_hour' | Should -Be (Read-One $path 'SELECT count(*) FROM message_rollup WHERE kind=0 AND events_count>0') -Because 'every row is counted again'
        Read-One $path 'SELECT count(*) FROM message_rollup WHERE sendings IS NOT 1 OR marks IS NOT 0' | Should -Be 0
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
    }

    It 'fills the domains per hour of an upgraded database in full, and a second open changes nothing' {
        $path = Join-Path $script:Work 'domains.sqlite'
        $copy = [ServeFixtures]::LegacyCopy($script:Base, $path, 12)
        $copy.Dispose()
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT count(*) FROM sqlite_master WHERE name='mail_domain_hour'" | Should -Be 1
        $rows = Read-One $path 'SELECT count(*) FROM message_rollup'
        if ($rows -gt 0) {
            Read-One $path "SELECT count(*) FROM metadata WHERE key='mail_domain_from_ms'" | Should -Be 1
            $oldest = Read-One $path 'SELECT MIN(member_last_ms) FROM message_rollup'
            ([long](Read-One $path "SELECT value FROM metadata WHERE key='mail_domain_from_ms'")) | Should -BeLessOrEqual ([long]$oldest)
        }
        $sum = Read-One $path 'SELECT COALESCE(SUM(messages+refused),0) FROM mail_domain_hour WHERE side=0'
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path 'SELECT COALESCE(SUM(messages+refused),0) FROM mail_domain_hour WHERE side=0' | Should -Be $sum
    }

    It 'is idempotent: a second call changes nothing, even inside a transaction of the caller' {
        $s = Open-Writable $script:BasePath
        try {
            $before = Get-Objects $script:BasePath
            $method = $script:StoreType.GetMethod('EnsureShape14', [Reflection.BindingFlags]'NonPublic,Instance')
            $tx = $s.Begin()
            try { $method.Invoke($s, @($tx)); $method.Invoke($s, @($tx)); $tx.Commit() } finally { $tx.Dispose() }
            Get-Objects $script:BasePath | Should -BeExactly $before
            $s.Scalar('SELECT count(*) FROM mail_stat_dirty', $null) | Should -Be 0 -Because 'a complete shape queues nothing'
        } finally { $s.Dispose() }
    }
}

Describe 'Schema 14: retention of the new tables' {
    It 'removes whole hours and buckets before each cutoff, keeps the rest, and never ages out the Discover objects' {
        $s = New-Populated 'retention'
        try {
            $hour = 3600000L; $day = 86400000L
            $now = 1792000000000L + 10 * $day     # ten days after the messages of New-Populated: none of them is old enough to go
            $cut = $now - 60 * $day               # Storage.RetentionDays
            $detail = $now - 35 * $day            # Storage.QueueDetailRetentionDays
            $queue = $now - 400 * $day            # Storage.QueueRetentionDays
            $fh = { param($t) $t - ($t % $hour) }
            $old = (& $fh ($cut - 2 * $hour)); $keep = (& $fh ($cut + 2 * $hour))
            $s.Exec(@"
INSERT INTO smtp_connection_hour VALUES($old,'EX1','Receive','','Default',  'tls',1,5),($keep,'EX1','Receive','','Default','tls',1,5);
INSERT INTO smtp_tls_hour VALUES($old,'EX1','Receive','Default','tls','AES','ECDH',3),($keep,'EX1','Receive','Default','tls','AES','ECDH',3);
INSERT INTO smtp_tls_dirty VALUES($old,'EX1');
INSERT INTO mail_stat_hour VALUES($old,'EX1',0,1,0,0,2,10,20),($keep,'EX1',0,1,0,0,2,10,20);
"@)
            $o5 = $detail - 3 * 300000; $k5 = $detail + 3 * 300000
            $oh = (& $fh ($queue - 2 * $hour)); $kh = (& $fh ($queue + 2 * $hour))
            $s.Exec(@"
INSERT INTO queue_stat_5m VALUES($o5,'EX1',1,1,1,1,1,1),($k5,'EX1',1,1,1,1,1,1);
INSERT INTO queue_stat_hour VALUES($oh,'EX1',1,1,1,1,1,1,NULL),($kh,'EX1',1,1,1,1,1,1,NULL);
INSERT INTO queue_nexthop_hour VALUES($oh,'EX1','relay.example',1,0,1,1,1,1),($kh,'EX1','relay.example',1,0,1,1,1,1);
INSERT INTO transport_episode VALUES('EX1','BackPressure',$($queue - 5 * $day),$($queue - 4 * $day),1,NULL),('EX1','BackPressure',$($queue - 3 * $day),NULL,1,'open and old'),
  ('EX1','BackPressure',$($queue - 6 * $day),$($queue + $day),1,NULL),('EX1','BackPressure',$($queue + 3 * $day),NULL,1,NULL);
INSERT INTO discover_snapshot VALUES(1,1000,2000,'x');
INSERT INTO discover_object VALUES('TransportRule','G1','old rule','{}',1,1);
"@)
            $result = $s.Purge($cut, '2000-01-01', $detail, $detail, $queue)
            # Old rows go, current rows stay (the 5-minute buckets follow the second cutoff, the hourly queue tables and episodes the third).
            foreach ($t in 'smtp_connection_hour', 'smtp_tls_hour', 'mail_stat_hour') {
                $s.Scalar("SELECT count(*) FROM $t WHERE hour_ms=$old", $null) | Should -Be 0 -Because $t
            }
            foreach ($t in 'smtp_connection_hour', 'mail_stat_hour') { $s.Scalar("SELECT count(*) FROM $t WHERE hour_ms=$keep", $null) | Should -Be 1 -Because $t }
            # The purge counts again the oldest hour of the TLS table and the queue it leaves: no transaction is stored for that hour, so it is empty.
            $s.Scalar("SELECT count(*) FROM smtp_tls_hour WHERE hour_ms=$keep", $null) | Should -Be 0
            $s.Scalar('SELECT count(*) FROM smtp_tls_dirty', $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM queue_stat_5m WHERE bucket_ms<=$o5", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM queue_stat_5m WHERE bucket_ms>=$k5", $null) | Should -Be 1
            $s.Scalar("SELECT count(*) FROM queue_stat_hour WHERE hour_ms=$oh", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM queue_stat_hour WHERE hour_ms=$kh", $null) | Should -Be 1
            $s.Scalar("SELECT count(*) FROM queue_nexthop_hour WHERE hour_ms=$oh", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM queue_nexthop_hour WHERE hour_ms=$kh", $null) | Should -Be 1
            $s.Scalar('SELECT count(*) FROM transport_episode', $null) | Should -Be 2 -Because 'the closed old episode and the open old one go; the one that ended after the cutoff and the recent one stay'
            $s.Scalar("SELECT count(*) FROM transport_episode WHERE detail='open and old'", $null) | Should -Be 0
            $s.Scalar('SELECT count(*) FROM discover_object', $null) | Should -Be 1
            $s.Scalar('SELECT count(*) FROM discover_snapshot', $null) | Should -Be 1
            $result.Statistics | Should -Be 9
            $result.Total | Should -BeGreaterOrEqual 9
        } finally { $s.Dispose() }
    }

    It 'keeps the three-argument purge working with the default retention of the queue tables' {
        $s = New-Populated 'retention3'
        try {
            $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            $day = 86400000L; $hour = 3600000L
            $a = $now - 36 * $day; $b = $now - 34 * $day; $c = $now - 401 * $day; $d = $now - 399 * $day
            $a -= $a % 300000; $b -= $b % 300000; $c -= $c % $hour; $d -= $d % $hour
            $s.Exec("INSERT INTO queue_stat_5m VALUES($a,'EX1',1,1,1,1,1,1),($b,'EX1',1,1,1,1,1,1); INSERT INTO queue_stat_hour VALUES($c,'EX1',1,1,1,1,1,1,NULL),($d,'EX1',1,1,1,1,1,1,NULL);")
            [void]$s.Purge($now - 60 * $day, '2000-01-01', $now - 14 * $day)
            $s.Scalar("SELECT count(*) FROM queue_stat_5m WHERE bucket_ms=$a", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM queue_stat_5m WHERE bucket_ms=$b", $null) | Should -Be 1
            $s.Scalar("SELECT count(*) FROM queue_stat_hour WHERE hour_ms=$c", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM queue_stat_hour WHERE hour_ms=$d", $null) | Should -Be 1
        } finally { $s.Dispose() }
    }
}

Describe 'Schema 14: names are never case sensitive' {
    It 'treats <Table> rows whose names differ only by case as the same key' -ForEach @(
        @{ Table = 'smtp_connection_hour'; Sql = "INSERT INTO smtp_connection_hour VALUES(3600000,'{0}','Receive','','{1}','',1,1)" }
        @{ Table = 'smtp_tls_hour'; Sql = "INSERT INTO smtp_tls_hour VALUES(3600000,'{0}','Receive','{1}','','','',1)" }
        @{ Table = 'smtp_tls_dirty'; Sql = "INSERT INTO smtp_tls_dirty VALUES(3600000,'{0}')" }
        @{ Table = 'mail_stat_hour'; Sql = "INSERT INTO mail_stat_hour VALUES(3600000,'{0}',0,1,0,0,1,1,1)" }
        @{ Table = 'queue_stat_5m'; Sql = "INSERT INTO queue_stat_5m VALUES(300000,'{0}',1,1,1,1,1,1)" }
        @{ Table = 'queue_stat_hour'; Sql = "INSERT INTO queue_stat_hour VALUES(3600000,'{0}',1,1,1,1,1,1,NULL)" }
        @{ Table = 'transport_episode'; Sql = "INSERT INTO transport_episode VALUES('{0}','BackPressure',1,NULL,1,NULL)" }
        @{ Table = 'queue_nexthop_hour'; Sql = "INSERT INTO queue_nexthop_hour VALUES(3600000,'{0}','{1}',1,1,1,1,1,1)" }
        @{ Table = 'queue_metric'; Sql = "INSERT INTO queue_metric(name) VALUES('{0}')" }
        @{ Table = 'discover_object'; Sql = "INSERT INTO discover_object VALUES('{1}','{0}',NULL,NULL,1,1)" }
    ) {
        $s = Open-Writable (Join-Path $script:Work ("case-$Table.sqlite"))
        try {
            $s.Exec(($Sql -f 'EX01-Mixed', 'Relay.Example'))
            { $s.Exec(($Sql -f 'ex01-mixed', 'RELAY.EXAMPLE')) } | Should -Throw '*UNIQUE constraint*'
            $s.Scalar("SELECT count(*) FROM $Table", $null) | Should -Be 1
        } finally { $s.Dispose() }
    }
}

Describe 'Schema 14: databases written by the released packages' {
    BeforeAll {
        $script:Packages = @{ '3.1' = $env:EXL_TEST_PACKAGE_31; '3.0' = $env:EXL_TEST_PACKAGE_30 }
        $script:HasPackages = [bool]($script:Packages['3.1'] -and (Test-Path -LiteralPath (Join-Path $script:Packages['3.1'] 'ExchangeLogReport.psd1')))
        $script:CollectScript = Join-Path $script:Work 'collect.ps1'
        # Collects synthetic logs into a database with the package whose root is given (the engine of a process is the one of its package).
        Set-Content -LiteralPath $script:CollectScript -Encoding utf8 -Value @'
param([string]$Root, [string]$Logs, [string]$Database, [string]$Config)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $Root 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $Root 3>$null
$settings = Import-ExlConfiguration -Path $Config -Root $Root
$store = Open-ExlStore -Settings $settings
try {
    $runId = $store.StartRun('Collect', 'SYNTHETIC', 'SYNTHETIC', '3.1.0')
    $collection = Invoke-ExlCollection -Store $store -Settings $settings -RunId $runId
    if ($collection.Errors -or $collection.Unreachable.Count) { throw 'The synthetic collection did not complete.' }
    $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
} finally { $store.Dispose() }
'@
        if ($script:HasPackages) {
            $script:Logs = Join-Path $script:Work 'logs'
            & (Join-Path $PSScriptRoot 'support\New-ExlSyntheticLogs.ps1') -Path $script:Logs -Server REL01, REL02 -Days 2 -Scale 0.001 -Users 20 | Out-Null
            $script:Collect = {
                param([string]$Root, [string]$Name)
                $database = Join-Path $script:Work ($Name + '.sqlite')
                $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $Root 'config\ExchangeLogReport.config.psd1')
                $quote = { param([string]$v) "'" + $v.Replace("'", "''") + "'" }
                $servers = foreach ($n in 'REL01', 'REL02') { "@{ Name = '$n'; Role = 'Mailbox'; ExchangePath = $(& $quote (Join-Path $script:Logs "$n\Exchange")); IisLogPath = $(& $quote (Join-Path $script:Logs "$n\inetpub\logs\LogFiles")) }" }
                $noise = foreach ($entry in $defaults.Noise.GetEnumerator() | Sort-Object Key) { "$($entry.Key) = @($((@($entry.Value | ForEach-Object { & $quote ([string]$_) })) -join ','))" }
                $config = Join-Path $script:Work ($Name + '.config.psd1')
                [IO.File]::WriteAllText($config, "@{ Servers = @($($servers -join ',')); Sources = @{}; Noise = @{ $($noise -join "`n") }; Collection = @{ StaleSourceHours = 0 }; Storage = @{ DatabasePath = $(& $quote $database) }; Report = @{ OutputPath = $(& $quote (Join-Path $script:Work ($Name + '-out'))); Formats = @('Csv') }; Logging = @{ Path = $(& $quote (Join-Path $script:Work ($Name + '-log'))) }; Mail = @{ Enabled = `$false } }", [Text.UTF8Encoding]::new($false))
                $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -RedirectStandardError (Join-Path $script:Work ($Name + '.err')) -RedirectStandardOutput (Join-Path $script:Work ($Name + '.out')) `
                    -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:CollectScript`"", '-Root', "`"$Root`"", '-Logs', "`"$script:Logs`"", '-Database', "`"$database`"", '-Config', "`"$config`"")
                if ($p.ExitCode -ne 0) { throw "Collection with $Root failed: $(Get-Content -LiteralPath (Join-Path $script:Work ($Name + '.err')) -Raw)" }
                $database
            }
        }
    }

    It 'upgrades a database collected by the released <Release> package in place to what a collection of the same logs gives today' -ForEach @(
        @{ Release = '3.1' }, @{ Release = '3.0' }
    ) -Skip:(-not [bool]$env:EXL_TEST_PACKAGE_31) {
        if (-not $script:Packages[$Release]) { Set-ItResult -Skipped -Because "EXL_TEST_PACKAGE_$($Release.Replace('.', '')) is not set"; return }
        $released = & $script:Collect $script:Packages[$Release] "released-$Release"
        Read-One $released "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '13'
        $fresh = & $script:Collect $script:Root "fresh-$Release"
        $s = Open-Writable $released; $s.Dispose()
        Read-One $released "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Read-One $released "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        # The same objects, and the same derived rows (identity, status, family, counts).
        $names = { param($p) ((Read-Raw $p "SELECT type,name,tbl_name FROM sqlite_master WHERE name NOT LIKE 'sqlite_stat%' ORDER BY type,name") | ForEach-Object { $_ -join '|' }) -join "`n" }
        (& $names $released) | Should -BeExactly (& $names $fresh)
        foreach ($t in @($script:Contract | ForEach-Object { $_.Table }) + 'message_rollup') {
            $sql = { param($p) Read-One $p "SELECT sql FROM sqlite_master WHERE name='$t'" }
            ((& $sql $released) -replace '\s+', ' ') | Should -BeExactly ((& $sql $fresh) -replace '\s+', ' ') -Because $t
        }
        Get-Rollup $released -IgnoreRoute | Should -BeExactly (Get-Rollup $fresh -IgnoreRoute)
        foreach ($t in 'message_event', 'smtp_transaction') { (Read-One $released "SELECT count(*) FROM $t") | Should -Be (Read-One $fresh "SELECT count(*) FROM $t") -Because $t }
        Read-One $released 'SELECT count(*) FROM message_rollup' | Should -BeGreaterThan 0
        $read = [ExchangeLogReport.Store]::new($released, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
    }

    It 'is refused by the released 3.1.0 package without any change' -Skip:(-not [bool]$env:EXL_TEST_PACKAGE_31) {
        $path = Join-Path $script:Work 'refused.sqlite'
        $s = Open-Writable $path; $s.Dispose()
        $hash = (Get-FileHash -LiteralPath $path).Hash
        $script31 = Join-Path $script:Work 'open31.ps1'
        Set-Content -LiteralPath $script31 -Encoding utf8 -Value @'
param([string]$Root, [string]$Database)
Import-Module (Join-Path $Root 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $Root 3>$null
try { $s = [ExchangeLogReport.Store]::new($Database, $false, 'old'); $s.Dispose(); 'OPENED' } catch { $_.Exception.Message }
'@
        $out = & (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile -File $script31 -Root $script:Packages['3.1'] -Database $path
        ($out -join ' ') | Should -Match 'newer schema; no changes were made'
        (Get-FileHash -LiteralPath $path).Hash | Should -BeExactly $hash
    }
}
