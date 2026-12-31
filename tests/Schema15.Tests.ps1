#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    if (-not ('ServeFixtures' -as [type])) {
        Add-Type -LiteralPath (Join-Path $PSScriptRoot 'ServeFixtures.cs') -IgnoreWarnings -WarningAction SilentlyContinue -ReferencedAssemblies @(
            (Join-Path $script:Root 'lib\sqlite\Microsoft.Data.Sqlite.dll'),
            'System.Runtime', 'System.Data.Common', 'System.Reflection', 'System.Net.Sockets', 'System.Net.Primitives',
            'System.Text.Encoding.Extensions', 'System.IO', 'System.Collections', 'System.Linq.Expressions', 'System.ComponentModel.Primitives', 'netstandard')
    }
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-schema15-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:StoreType = [ExchangeLogReport.Store]
    $script:NonPublic = [Reflection.BindingFlags]'NonPublic,Static'
    $script:NewTables = 'size_hour', 'database_size_day', 'perf_instance', 'perf_stat_hour', 'perf_stat_day', 'perf_detail_hour', 'perf_minute', 'access_hour', 'server_profile'

    # The contract of the objects (names, columns in order, primary key in order): written here, not read from the engine.
    $script:Contract = @(
        @{ Table = 'size_hour'; Columns = 'hour_ms,server,kind,name,bytes,volume_free,volume_total,volume_key'; Key = 'hour_ms,server,kind,name'; Nocase = 'server,name' }
        @{ Table = 'database_size_day'; Columns = 'day_ms,server,database,bytes,volume_free,volume_total,log_volume_free,log_volume_total,volume_key'; Key = 'day_ms,server,database'; Nocase = 'server,database' }
        @{ Table = 'perf_instance'; Columns = 'id,name'; Key = 'id'; Nocase = 'name' }
        @{ Table = 'perf_stat_hour'; Columns = 'hour_ms,server,counter,instance,n,sum,min,max'; Key = 'hour_ms,server,counter,instance'; Nocase = 'server' }
        @{ Table = 'perf_stat_day'; Columns = 'day_ms,server,counter,instance,n,sum,min,max'; Key = 'day_ms,server,counter,instance'; Nocase = 'server' }
        @{ Table = 'perf_detail_hour'; Columns = 'hour_ms,server,counter,instance,n,sum,min,max'; Key = 'hour_ms,server,counter,instance'; Nocase = 'server' }
        @{ Table = 'perf_minute'; Columns = 'hour_ms,server,counter,instance,samples'; Key = 'hour_ms,server,counter,instance'; Nocase = 'server' }
        @{ Table = 'access_hour'; Columns = 'hour_ms,server,protocol,requests,failures,total_ms,max_ms'; Key = 'hour_ms,server,protocol'; Nocase = 'server,protocol' }
        @{ Table = 'server_profile'; Columns = 'server,since_ms,role,functions'; Key = 'server,since_ms'; Nocase = 'server' }
    )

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
    # A copy of the database with the shape of schema 14, closed.
    function New-Schema14Copy($Store, [string]$Name) {
        $path = Join-Path $script:Work ($Name + '.sqlite')
        $db = [ServeFixtures]::Schema14Copy($Store, $path)
        try { $c = $db.CreateCommand(); $c.CommandText = 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;'; [void]$c.ExecuteNonQuery() } finally { $db.Dispose() }
        return $path
    }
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
        # The text of the tables a legacy fixture rebuilds (column order of the stored tables) is not compared; the derived tables and those of schemas 14 and 15 are.
        ((Read-Raw $Path @"
SELECT type,name,tbl_name,CASE WHEN type='table' AND name IN('message_rollup','message_rollup_dirty','message_rollup_value','source_fields','smtp_client_value','smtp_client','smtp_client_hour',
 'smtp_client_pending','smtp_client_dirty','mail_flow_hour','mail_flow_dirty','smtp_connection_hour','smtp_tls_hour','smtp_tls_dirty','mail_stat_hour','mail_stat_dirty','mail_domain_hour','queue_metric',
 'queue_stat_5m','queue_stat_hour','transport_episode','queue_nexthop_hour','discover_snapshot','discover_object','integrity_seal','integrity_range','size_hour','database_size_day','perf_instance',
 'perf_stat_hour','perf_stat_day','perf_detail_hour','perf_minute','access_hour','server_profile') OR type<>'table' THEN COALESCE(sql,'') ELSE '' END
FROM sqlite_master WHERE name NOT LIKE 'sqlite_stat%' ORDER BY type,name
"@) | ForEach-Object { $_ -join '|' }) -join "`n"
    }
    # The rollup rows keyed by identity, with every column (ids and dictionary codes are not part of the comparison).
    function Get-Rollup([string]$Path) {
        ((Read-Raw $Path @"
SELECT r.kind,r.identity,r.msg_hash,COALESCE(r.first_ms,r.member_first_ms),COALESCE(r.last_ms,r.member_last_ms),s.text,r.sender,r.recipients,r.recipient_count,r.delivered,r.failed,
 r.subject,r.size_kb,d.text,v.text,x.text,r.events_count,r.smtp_count,r.family,r.result,r.sendings,r.marks,r.defers
FROM message_rollup r LEFT JOIN message_rollup_value s ON s.id=r.status LEFT JOIN message_rollup_value d ON d.id=r.direction LEFT JOIN message_rollup_value v ON v.id=r.servers LEFT JOIN message_rollup_value x ON x.id=r.events
ORDER BY r.kind,r.identity COLLATE BINARY
"@) | ForEach-Object { $_ -join '|' }) -join "`n"
    }
    function Open-Writable([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    $script:KillScript = Join-Path $script:Work 'kill-at-step.ps1'
    Set-Content -LiteralPath $script:KillScript -Encoding utf8 -Value @'
param([string]$Root, [string]$Database, [string]$Step, [string]$Hook, [int]$Chunk, [long]$Window = 0, [int]$Occurrence = 1)
Import-Module (Join-Path $Root 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $Root 3>$null
$type = [ExchangeLogReport.Store]
$flags = [Reflection.BindingFlags]'NonPublic,Static'
$type.GetField('Schema14ChunkKeys', $flags).SetValue($null, $Chunk)
if ($Window -gt 0) { $type.GetField('DefersWindowMs', $flags).SetValue($null, $Window) }
$seen = @{ n = 0 }
$hookAction = { param($name) if ($name -eq $Step) { $seen.n++; if ($seen.n -ge $Occurrence) { [Diagnostics.Process]::GetCurrentProcess().Kill() } } }.GetNewClosure()
$type.GetField($Hook, $flags).SetValue($null, [Action[string]]$hookAction)
$store = [ExchangeLogReport.Store]::new($Database, $false, 'synthetic')
$store.Dispose()
exit 0
'@
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Schema 15: the source file' {
    It 'is compiled where the source of schema 14 is' {
        foreach ($name in 'Engine.Schema14.cs', 'Engine.Schema15.cs') {
            $flavours = Get-EngineSourceFlavours $name
            $flavours.Collection | Should -BeTrue -Because $name
            $flavours.Report | Should -BeTrue -Because $name
            $flavours.Portal | Should -BeTrue -Because $name
        }
    }
}

Describe 'Schema 15: a new database' {
    BeforeAll { $script:Fresh = New-Populated 'fresh'; $script:FreshPath = $script:Fresh.FilePath }
    AfterAll { $script:Fresh.Dispose() }

    It 'is schema 15 and has every table of the contract with its columns, its key and its case-insensitive columns' {
        [ExchangeLogReport.Store]::SchemaVersion | Should -BeExactly '15'
        Read-One $script:FreshPath "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        foreach ($t in $script:Contract) {
            $columns = ((Read-Raw $script:FreshPath "SELECT name FROM pragma_table_info('$($t.Table)') ORDER BY cid") | ForEach-Object { $_[0] }) -join ','
            $columns | Should -Be $t.Columns -Because $t.Table
            $key = ((Read-Raw $script:FreshPath "SELECT name FROM pragma_table_info('$($t.Table)') WHERE pk>0 ORDER BY pk") | ForEach-Object { $_[0] }) -join ','
            $key | Should -Be $t.Key -Because $t.Table
            $sql = Read-One $script:FreshPath "SELECT sql FROM sqlite_master WHERE type='table' AND name='$($t.Table)'"
            foreach ($column in @($t.Nocase -split ',' | Where-Object { $_ })) { $sql | Should -Match "(?i)\b$column\b TEXT NOT NULL( DEFAULT '')? COLLATE NOCASE" -Because "$($t.Table).$column" }
        }
        foreach ($t in $script:NewTables | Where-Object { $_ -ne 'perf_instance' }) {
            (Read-One $script:FreshPath "SELECT sql FROM sqlite_master WHERE name='$t'") | Should -Match 'WITHOUT ROWID$' -Because $t
        }
    }

    It 'adds the count of the deferrals with its declared type and default, after the columns of schema 14' {
        $info = Read-Raw $script:FreshPath 'SELECT name,type,"notnull",dflt_value FROM pragma_table_info(''message_rollup'') WHERE cid>=(SELECT cid FROM pragma_table_info(''message_rollup'') WHERE name=''family'') ORDER BY cid'
        ($info | ForEach-Object { $_ -join ':' }) -join ',' | Should -Be 'family:INTEGER:0:,result:INTEGER:0:,sendings:INTEGER:1:1,marks:INTEGER:1:0,defers:INTEGER:1:0'
        Read-One $script:FreshPath 'SELECT count(*) FROM message_rollup WHERE defers<>0' | Should -Be 1
        Read-One $script:FreshPath "SELECT defers FROM message_rollup WHERE identity='<deferred@invalid>'" | Should -Be 1
        Read-One $script:FreshPath 'SELECT count(*) FROM message_rollup' | Should -BeGreaterThan 10
    }

    It 'adds the key of the volume of a file to the sizes, as a column that holds nothing until a collection writes it' {
        $info = Read-Raw $script:FreshPath 'SELECT ''size_hour'',name,type,"notnull",dflt_value FROM pragma_table_info(''size_hour'') WHERE name=''volume_key'' UNION ALL SELECT ''database_size_day'',name,type,"notnull",dflt_value FROM pragma_table_info(''database_size_day'') WHERE name=''volume_key'''
        ($info | ForEach-Object { $_ -join ':' }) -join ',' | Should -Be 'size_hour:volume_key:INTEGER:0:,database_size_day:volume_key:INTEGER:0:'
    }

    It 'adds the times of the values a session and a day keep, as columns that hold nothing until a collection writes them' {
        $info = Read-Raw $script:FreshPath 'SELECT ''client_session'',name,type,"notnull",dflt_value FROM pragma_table_info(''client_session'') WHERE name=''field_ms'' UNION ALL SELECT ''access_usage'',name,type,"notnull",dflt_value FROM pragma_table_info(''access_usage'') WHERE name IN(''client_ms'',''mailbox_ms'')'
        ($info | ForEach-Object { $_ -join ':' }) -join ',' | Should -Be 'client_session:field_ms:TEXT:0:,access_usage:client_ms:INTEGER:0:,access_usage:mailbox_ms:INTEGER:0:'
        Read-One $script:FreshPath 'SELECT count(*) FROM client_session WHERE field_ms IS NOT NULL' | Should -Be 0
        Read-One $script:FreshPath 'SELECT count(*) FROM access_usage WHERE client_ms IS NOT NULL OR mailbox_ms IS NOT NULL' | Should -Be 0
    }

    It 'leaves every new table empty, and writes one metadata key of its own: the count of the deferrals is complete' {
        foreach ($t in $script:NewTables) { Read-One $script:FreshPath "SELECT count(*) FROM $t" | Should -Be 0 -Because $t }
        Read-One $script:FreshPath "SELECT group_concat(key || '=' || value) FROM metadata WHERE key LIKE 'schema15%'" | Should -Be 'schema15_defers=done'
    }

    It 'gives a row written without a count of deferrals a count of zero, and does not queue it for the hourly statistics' {
        $s = New-Populated 'defers'
        try {
            $s.Exec('DELETE FROM mail_stat_dirty')
            $s.Exec("UPDATE message_rollup SET defers=3 WHERE identity='<ok@invalid>'")
            $s.Scalar("SELECT defers FROM message_rollup WHERE identity='<ok@invalid>'", $null) | Should -Be 3
            $s.Scalar('SELECT count(*) FROM mail_stat_dirty', $null) | Should -Be 0 -Because 'the hourly statistics do not read it'
            $s.Exec("INSERT INTO message_rollup(kind,identity,msg_hash,member_first_ms,member_last_ms,status,recipients,recipient_count,delivered,failed,events_count,smtp_count) SELECT kind,'<new@invalid>',NULL,member_first_ms,member_last_ms,status,recipients,recipient_count,delivered,failed,events_count,smtp_count FROM message_rollup LIMIT 1")
            $s.Scalar("SELECT defers FROM message_rollup WHERE identity='<new@invalid>'", $null) | Should -Be 0
        } finally { $s.Dispose() }
    }

    It 'passes the exact verification of the objects, and fails it when an object of schema 15 differs' {
        $path = Join-Path $script:Work 'tampered.sqlite'
        $source = New-Populated 'tamper-source'
        try { $copy = [ServeFixtures]::LegacyCopy($source, $path, 12); $copy.Dispose() } finally { $source.Dispose() }
        $store = Open-Writable $path   # upgrades the schema-12 copy to the current shape
        $store.Dispose()
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue; $read.VerifyServeRollups().SchemaVersion | Should -Be 15 } finally { $read.Dispose() }
        Run-Raw $path 'DROP TABLE perf_minute'
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { { $read.VerifyServeRollups() } | Should -Throw '*missing or noncanonical object: perf_minute*' } finally { $read.Dispose() }
        $s = Open-Writable $path; $s.Dispose()
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue -Because 'the next writable open creates the table again' } finally { $read.Dispose() }
        Run-Raw $path 'DROP TABLE access_hour; CREATE TABLE access_hour(hour_ms INTEGER NOT NULL, server TEXT NOT NULL, protocol TEXT NOT NULL, requests INTEGER NOT NULL, failures INTEGER NOT NULL, total_ms INTEGER NOT NULL, max_ms INTEGER NOT NULL, PRIMARY KEY(hour_ms, server, protocol)) WITHOUT ROWID'
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { { $read.VerifyServeRollups() } | Should -Throw '*missing or noncanonical object: access_hour*' } finally { $read.Dispose() }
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

Describe 'Schema 15: what the tables hold' {
    It 'keeps the rows the collections write: one row per key, whatever the case of a name' {
        $s = Open-Writable (Join-Path $script:Work 'rows.sqlite')
        try {
            $s.Exec(@"
INSERT INTO perf_instance(name) VALUES('Database01'),('Volume C');
INSERT INTO size_hour VALUES(3600000,'EX1','mail.que','D:\Queue\mail.que',1048576,5000,10000,NULL);
INSERT INTO database_size_day VALUES(86400000,'EX1','DB01',1000,500,2000,NULL,NULL,NULL);
INSERT INTO perf_stat_hour VALUES(3600000,'EX1',1,0,60,120.5,1.5,9.5),(3600000,'EX1',1,1,60,10,0,1);
INSERT INTO perf_stat_day VALUES(86400000,'EX1',1,0,1440,1,0,2);
INSERT INTO perf_detail_hour VALUES(3600000,'EX1',2,1,60,10,0,1);
INSERT INTO access_hour VALUES(3600000,'EX1','OWA',100,2,5000,900);
INSERT INTO server_profile VALUES('EX1',1000,'Mailbox','ClientAccess,Transport'),('EX1',2000,'Mailbox','Transport');
"@)
            $samples = [byte[]]::new(60 * 8); for ($i = 0; $i -lt 60; $i++) { [BitConverter]::GetBytes([double]$i).CopyTo($samples, $i * 8) }
            $s.Exec("INSERT INTO perf_minute VALUES(3600000,'EX1',1,0,x'$([Convert]::ToHexString($samples))')")
            $s.Scalar('SELECT length(samples) FROM perf_minute', $null) | Should -Be 480
            $s.Scalar("SELECT count(*) FROM perf_stat_hour WHERE server='ex1' AND instance=0", $null) | Should -Be 1
            $s.Scalar("SELECT count(*) FROM server_profile WHERE server='ex1'", $null) | Should -Be 2
            foreach ($sql in "INSERT INTO size_hour VALUES(3600000,'ex1','mail.que','d:\queue\MAIL.QUE',1,1,1,NULL)",
                "INSERT INTO database_size_day VALUES(86400000,'ex1','db01',1,1,1,NULL,NULL,NULL)", "INSERT INTO perf_instance(name) VALUES('DATABASE01')",
                "INSERT INTO perf_stat_hour VALUES(3600000,'ex1',1,0,1,1,1,1)", "INSERT INTO access_hour VALUES(3600000,'ex1','owa',1,1,1,1)",
                "INSERT INTO server_profile VALUES('ex1',1000,'','')") {
                { $s.Exec($sql) } | Should -Throw '*UNIQUE constraint*' -Because $sql
            }
        } finally { $s.Dispose() }
    }
}

Describe 'Schema 15: the upgrade of a schema-14 database' {
    BeforeAll {
        $script:Source = New-Populated 'source' -Bulk 1500
        $script:Path14 = New-Schema14Copy $script:Source 'v14'
        $script:Path13 = New-Schema13Copy $script:Source 'v13'
        $script:Expected = $script:Source.FilePath
        $script:Source.Dispose()
    }

    It 'starts from a database of schema 14 that has none of the objects of schema 15' {
        Read-One $script:Path14 "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '14'
        foreach ($t in $script:NewTables) { (Read-One $script:Path14 "SELECT count(*) FROM sqlite_master WHERE name='$t'") | Should -Be 0 }
        (Read-One $script:Path14 "SELECT count(*) FROM pragma_table_info('message_rollup') WHERE name='defers'") | Should -Be 0
        (Read-One $script:Path14 "SELECT count(*) FROM sqlite_master WHERE name='mail_stat_hour'") | Should -Be 1
    }

    It 'announces what it will do without changing the file, under any culture' {
        $hash = (Get-FileHash -LiteralPath $script:Path14).Hash
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            foreach ($name in 'en-US', 'fr-FR') {
                [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::new($name)
                $plan = [ExchangeLogReport.Store]::PendingUpgrade($script:Path14)
                $plan | Should -Not -BeNullOrEmpty
                $plan.From | Should -Be 14
                $plan.To | Should -Be 15
                $plan.Messages | Should -Be 0 -Because 'no message row is read or rewritten'
                $plan.DatabaseBytes | Should -BeGreaterOrEqual (Get-Item -LiteralPath $script:Path14).Length
                $plan.EstimatedSeconds | Should -BeLessOrEqual 1
                $plan.Changes.Count | Should -Be 3
                foreach ($line in $plan.Changes) { $line | Should -Match '^[A-Z].*\.$' }
                ($plan.Changes -join ' ') | Should -Match 'counts it for the stored events, one hour of events at a time; only the messages that were deferred are written'
                ($plan.Changes -join ' ') | Should -Match 'schema 15 cannot be opened by version 3\.2 or older'
                ($plan.Changes -join ' ') | Should -Not -Match '[A-Za-z]:\\|\\\\|@' -Because 'the announcement names no path, no host and no account'
            }
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
        (Get-FileHash -LiteralPath $script:Path14).Hash | Should -BeExactly $hash
        $text = & (Get-Module ExchangeLogReport) { param($p) Get-ExlUpgradeAnnouncement -Plan $p } $plan
        $text.Title | Should -Match 'upgraded from schema 14 to 15 before this run goes on'
        $text.Title | Should -Not -Match 'message\(s\) to reconcile'
    }

    It 'upgrades in place to the shape and the rows of a database written at schema 15, under fr-FR' {
        $path = Join-Path $script:Work 'upgraded.sqlite'
        Copy-Item -LiteralPath $script:Path14 -Destination $path
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::new('fr-FR')
            $s = Open-Writable $path; $s.Dispose()
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        Read-One $path 'SELECT count(*) FROM message_rollup WHERE defers<>0' | Should -Be 1
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done'
        foreach ($t in $script:NewTables) { Read-One $path "SELECT count(*) FROM $t" | Should -Be 0 -Because $t }
        Read-One $path 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
        # The second open changes nothing.
        $cookie = Read-One $path 'PRAGMA schema_version'
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path 'PRAGMA schema_version' | Should -Be $cookie
    }

    It 'rewrites the row of a deferred message only: the file grows by the pages of the new tables, and one row is written' {
        $path = Join-Path $script:Work 'pages.sqlite'
        Copy-Item -LiteralPath $script:Path14 -Destination $path
        $pages = [long](Read-One $path 'PRAGMA page_count')
        $free = [long](Read-One $path 'PRAGMA freelist_count')
        $rollup = [long](Read-One $path 'SELECT count(*) FROM message_rollup')
        $rollup | Should -BeGreaterThan 1500
        $s = Open-Writable $path; $s.Dispose()
        $grown = ([long](Read-One $path 'PRAGMA page_count') - [long](Read-One $path 'PRAGMA freelist_count')) - ($pages - $free)
        $grown | Should -BeGreaterThan 0
        $grown | Should -BeLessOrEqual 24 -Because 'nine empty tables and one automatic index, not a copy of any table'
        [long](Read-One $path 'SELECT count(*) FROM message_rollup') | Should -Be $rollup
        Read-One $path "SELECT count(*) FROM message_rollup WHERE typeof(defers)<>'integer'" | Should -Be 0
        Read-One $path 'SELECT count(*) FROM message_rollup WHERE defers<>0' | Should -Be 1
    }

    It 'upgrades a read-only open the way a report does, and the portal-side open does not' {
        $path = Join-Path $script:Work 'report.sqlite'
        Copy-Item -LiteralPath $script:Path14 -Destination $path
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic'); $read.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        $other = Join-Path $script:Work 'portal.sqlite'
        Copy-Item -LiteralPath $script:Path14 -Destination $other
        [ExchangeLogReport.Store]::RequiresUpgrade($other) | Should -BeTrue
        Read-One $other "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '14'
    }

    It 'upgrades the older schemas to the same shape as a new database' {
        $s = Open-Writable $script:Expected
        try {
            foreach ($version in 6, 12, 13) {
                $path = Join-Path $script:Work "old$version.sqlite"
                if ($version -eq 13) { Copy-Item -LiteralPath $script:Path13 -Destination $path }
                else {
                    $db = [ServeFixtures]::LegacyCopy($s, $path, $version)
                    try { $c = $db.CreateCommand(); $c.CommandText = 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;'; [void]$c.ExecuteNonQuery() } finally { $db.Dispose() }
                }
                $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
                $plan.From | Should -Be $version
                $plan.To | Should -Be 15
                ($plan.Changes -join ' ') | Should -Match 'sizes, of the performance counters' -Because "from $version"
                $old = Open-Writable $path; $old.Dispose()
                Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15' -Because "from $version"
                Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected) -Because "from $version"
                Read-One $path 'SELECT count(*) FROM message_rollup WHERE defers<>0' | Should -Be 1 -Because "from $version"
                Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done' -Because "from $version"
            }
        } finally { $s.Dispose() }
    }

    It 'applies schema 15 even when the recomputation of schema 14 is left to the end of the collection, and announces what is left' {
        $path = Join-Path $script:Work 'deferred.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $field = $script:StoreType.GetField('DeferSchema14Recompute', [Reflection.BindingFlags]'Public,Static')
        $field.SetValue($null, $true)
        try { $s = Open-Writable $path } finally { $field.SetValue($null, $false) }
        try {
            Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
            Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'pending'
            $total = Read-One $path 'SELECT count(*) FROM message_rollup'
            $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
            $plan.From | Should -Be 15; $plan.To | Should -Be 15
            $plan.Messages | Should -Be $total
            $plan.Changes.Count | Should -Be 1
            $plan.Changes[0] | Should -Match 'Finishes the recomputation'
            $s.DrainMessageRollups(500, [Threading.CancellationToken]::None) | Should -Be $total
        } finally { $s.Dispose() }
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
    }

    It 'rolls the additive part back when its step fails, and the next open completes it' {
        $path = Join-Path $script:Work 'failed.sqlite'
        Copy-Item -LiteralPath $script:Path14 -Destination $path
        $field = $script:StoreType.GetField('Schema15StepHook', $script:NonPublic)
        $field.SetValue($null, [Action[string]] { param($step) if ($step -eq 'additive15') { throw 'synthetic failure' } })
        try { { Open-Writable $path } | Should -Throw '*synthetic failure*' } finally { $field.SetValue($null, $null) }
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '14'
        foreach ($t in $script:NewTables) { Read-One $path "SELECT count(*) FROM sqlite_master WHERE name='$t'" | Should -Be 0 -Because $t }
        Read-One $path "SELECT count(*) FROM pragma_table_info('message_rollup') WHERE name='defers'" | Should -Be 0
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
    }

    It 'completes after the process is killed during <Step>' -ForEach @(
        @{ Step = 'additive15'; Hook = 'Schema15StepHook'; Version = '14' }
        @{ Step = 'committed15'; Hook = 'Schema15StepHook'; Version = '15' }
    ) {
        $path = Join-Path $script:Work "killed-$Step.sqlite"
        Copy-Item -LiteralPath $script:Path14 -Destination $path
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:KillScript`"", '-Root', "`"$script:Root`"", '-Database', "`"$path`"", '-Step', $Step, '-Hook', $Hook, '-Chunk', '200')
        $p.ExitCode | Should -Not -Be 0 -Because 'the process was killed'
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be $Version
        if ($Version -eq '14') {
            foreach ($t in $script:NewTables) { Read-One $path "SELECT count(*) FROM sqlite_master WHERE name='$t'" | Should -Be 0 -Because "$t is not half created" }
            [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -Not -BeNullOrEmpty -Because 'an interrupted upgrade is announced again'
        } else {
            $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
            $plan.From | Should -Be 15; $plan.To | Should -Be 15
            $plan.Changes.Count | Should -Be 1
            $plan.Changes[0] | Should -Match 'Finishes counting the deferrals'
        }
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
    }

    It 'finishes the interrupted recomputation of schema 14 and applies schema 15 when a schema-13 upgrade was killed after its additive part' {
        $path = Join-Path $script:Work 'killed-14.sqlite'
        Copy-Item -LiteralPath $script:Path13 -Destination $path
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:KillScript`"", '-Root', "`"$script:Root`"", '-Database', "`"$path`"", '-Step', 'recompute-chunk', '-Hook', 'Schema14StepHook', '-Chunk', '200')
        $p.ExitCode | Should -Not -Be 0
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '14'
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'pending'
        $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
        $plan.From | Should -Be 14; $plan.To | Should -Be 15
        $plan.Messages | Should -Be (Read-One $path 'SELECT count(*) FROM message_rollup_dirty')
        $plan.Changes[0] | Should -Match 'Finishes the recomputation'
        $plan.Changes.Count | Should -Be 4
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Read-One $path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        Get-Objects $path | Should -BeExactly (Get-Objects $script:Expected)
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
    }
}

Describe 'Schema 15: EnsureShape15 on a partial shape' {
    BeforeAll {
        $script:Base = New-Populated 'shape' -Bulk 40
        $script:BasePath = $script:Base.FilePath
        $script:Base.Exec('PRAGMA wal_checkpoint(TRUNCATE)')
    }
    AfterAll { $script:Base.Dispose() }

    It 'creates the missing tables and the missing column, and keeps the rows of the tables that exist' {
        $path = Join-Path $script:Work 'partial.sqlite'
        $copy = [ServeFixtures]::Schema14Copy($script:Base, $path)
        $copy.Dispose()
        $s = Open-Writable $path; $s.Dispose()   # schema 15, through the chain
        Run-Raw $path "INSERT INTO perf_minute VALUES(3600000,'EX1',1,0,x'00'); INSERT INTO server_profile VALUES('EX1',1,'Mailbox','Transport');"
        Run-Raw $path 'DROP TABLE size_hour; DROP TABLE perf_instance; DROP TABLE access_hour; ALTER TABLE message_rollup DROP COLUMN defers; ALTER TABLE client_session DROP COLUMN field_ms; ALTER TABLE access_usage DROP COLUMN client_ms; ALTER TABLE access_usage DROP COLUMN mailbox_ms; ALTER TABLE database_size_day DROP COLUMN volume_key;'
        $s = Open-Writable $path; $s.Dispose()
        Get-Objects $path | Should -BeExactly (Get-Objects $script:BasePath)
        Read-One $path 'SELECT count(*) FROM perf_minute' | Should -Be 1
        Read-One $path 'SELECT count(*) FROM server_profile' | Should -Be 1
        Read-One $path 'SELECT count(*) FROM message_rollup WHERE defers<>0' | Should -Be 1 -Because 'the column that was missing is counted again'
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
    }

    It 'is idempotent: a second call changes nothing, even inside a transaction of the caller' {
        $s = Open-Writable $script:BasePath
        try {
            $before = Get-Objects $script:BasePath
            $method = $script:StoreType.GetMethod('EnsureShape15', [Reflection.BindingFlags]'NonPublic,Instance')
            $tx = $s.Begin()
            try { $method.Invoke($s, @($tx)); $method.Invoke($s, @($tx)); $tx.Commit() } finally { $tx.Dispose() }
            Get-Objects $script:BasePath | Should -BeExactly $before
        } finally { $s.Dispose() }
    }
}

Describe 'Schema 15: the deferrals of the messages' {
    BeforeAll {
        $script:Hour = 3600000L
        $script:T0 = 1792000000000L
        $script:Counts = @(@('<one@invalid>', 2), @('<ONE@invalid>', 0), @('<sub@invalid>', 0), @('<none@invalid>', 0), @('<late@invalid>', 3))
        # Five messages over two days: DEFER events in several hours, one with two recipients, one that carries no Message-ID, and the two kinds of deferral of
        # the submission, which are not counted. <ONE@invalid> differs from <one@invalid> by case only.
        function New-Deferrals([string]$Name) {
            $s = [ExchangeLogReport.Store]::new((Join-Path $script:Work ($Name + '.sqlite')), $false, 'synthetic')
            $h = $script:Hour; $t = $script:T0
            $s.Exec(@"
INSERT INTO message_event(time_ms,server,event_id,message_id,internal_id,log_id,sender,recipients,recipient_count) VALUES
($t,'EX1','RECEIVE','<one@invalid>','11','d01','a@invalid','x@invalid;y@invalid',2),
($($t + 500),'EX1','RECEIVE','<ONE@invalid>','12','d02','a@invalid','x@invalid',1),
($($t + 600),'EX1','DELIVER','<ONE@invalid>','12','d03','a@invalid','x@invalid',1),
($($t + $h),'EX1','DEFER','<one@invalid>','11','d04','a@invalid','x@invalid;y@invalid',2),
($($t + $h + 1000),'EX1','DEFER',NULL,'11','d05','a@invalid','x@invalid',1),
($($t + 2 * $h),'EX1','DEFER','<one@invalid>','11','d06','a@invalid','x@invalid;y@invalid',2),
($($t + 3 * $h),'EX1','DELIVER','<one@invalid>','11','d07','a@invalid','x@invalid;y@invalid',2),
($($t + 4 * $h),'EX1','RECEIVE','<sub@invalid>','21','d08','a@invalid','x@invalid',1),
($($t + 4 * $h + 1000),'EX1','SUBMITDEFER','<sub@invalid>','21','d09','a@invalid','x@invalid',1),
($($t + 5 * $h),'EX1','RESUBMITDEFER','<sub@invalid>','21','d10','a@invalid','x@invalid',1),
($($t + 6 * $h),'EX1','DELIVER','<sub@invalid>','21','d11','a@invalid','x@invalid',1),
($($t + 7 * $h),'EX1','RECEIVE','<none@invalid>','31','d12','a@invalid','x@invalid',1),
($($t + 7 * $h + 1000),'EX1','DELIVER','<none@invalid>','31','d13','a@invalid','x@invalid',1),
($($t + 8 * $h),'EX1','RECEIVE','<late@invalid>','41','d14','a@invalid','x@invalid',1),
($($t + 9 * $h),'EX1','DEFER','<late@invalid>','41','d15','a@invalid','x@invalid',1),
($($t + 9 * $h + 1000),'EX1','DEFER','<late@invalid>','41','d16','a@invalid','x@invalid',1),
($($t + 34 * $h),'EX1','DEFER','<late@invalid>','41','d17','a@invalid','x@invalid',1),
($($t + 35 * $h),'EX1','FAIL','<late@invalid>','41','d18','a@invalid','x@invalid',1);
INSERT INTO smtp_transaction(time_ms,end_ms,server,direction,session_id,message_id,status,mail_from,rcpts) VALUES
($($t + 2000),$($t + 2100),'EX1','Receive','s1','<one@invalid>','Deferred','a@invalid','x@invalid'),
($($t + 3000),$($t + 3100),'EX1','Receive','s2',NULL,'Deferred','a@invalid','x@invalid');
"@)
            $tx = $s.Begin()
            try { $s.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
            return $s
        }
        function Get-Defers([string]$Path) {
            $map = [Collections.Generic.Dictionary[string, long]]::new([StringComparer]::Ordinal)
            foreach ($r in (Read-Raw $Path 'SELECT identity,defers FROM message_rollup WHERE kind=0 ORDER BY identity COLLATE BINARY')) { $map[[string]$r[0]] = [long]$r[1] }
            $map
        }
        function Format-Defers($Map) { (@($Map.Keys) | Sort-Object -CaseSensitive | ForEach-Object { "$_=$($Map[$_])" }) -join ',' }
        $script:DeferSource = New-Deferrals 'defer-source'
        $script:DeferExpected = $script:DeferSource.FilePath
        $script:Defer14 = New-Schema14Copy $script:DeferSource 'defer-v14'
        $script:DeferSource.Exec('PRAGMA wal_checkpoint(TRUNCATE)')
    }
    AfterAll { $script:DeferSource.Dispose() }

    It 'counts the DEFER events of a message, one for each event, with its Message-ID and no other, when its row is written' {
        foreach ($pair in $script:Counts) {
            $script:DeferSource.Scalar("SELECT defers FROM message_rollup WHERE kind=0 AND identity='$($pair[0])'", $null) | Should -Be $pair[1] -Because $pair[0]
        }
        $script:DeferSource.Scalar('SELECT count(*) FROM message_rollup WHERE kind=1 AND defers<>0', $null) | Should -Be 0
    }

    It 'counts again the whole journey when a later event reaches the message' {
        $s = New-Deferrals 'defer-later'
        try {
            $s.Exec("INSERT INTO message_event(time_ms,server,event_id,message_id,internal_id,log_id,sender,recipients,recipient_count) VALUES($($script:T0 + 36 * $script:Hour),'EX1','DEFER','<one@invalid>','11','d99','a@invalid','x@invalid',1)")
            $tx = $s.Begin()
            try { $s.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
            $s.Scalar("SELECT defers FROM message_rollup WHERE identity='<one@invalid>'", $null) | Should -Be 3
            $s.Scalar("SELECT defers FROM message_rollup WHERE identity='<ONE@invalid>'", $null) | Should -Be 0
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'counts the stored messages of an upgraded database to what a new database holds, whatever the window' -ForEach @(
        @{ Window = 3600000; Name = 'hour' }, @{ Window = 1000; Name = 'second' }, @{ Window = 365 * 86400000; Name = 'year' }
    ) {
        $path = Join-Path $script:Work "defer-up-$Name.sqlite"
        Copy-Item -LiteralPath $script:Defer14 -Destination $path
        $field = $script:StoreType.GetField('DefersWindowMs', $script:NonPublic)
        $before = $field.GetValue($null)
        $windows = [Collections.Generic.List[string]]::new()
        $hook = $script:StoreType.GetField('Schema15StepHook', $script:NonPublic)
        $field.SetValue($null, [long]$Window)
        $hook.SetValue($null, [Action[string]]({ param($step) if ($step -eq 'defers-window') { $windows.Add($step) } }.GetNewClosure()))
        try { $s = Open-Writable $path; $s.Dispose() } finally { $field.SetValue($null, $before); $hook.SetValue($null, $null) }
        Format-Defers (Get-Defers $path) | Should -BeExactly (Format-Defers (Get-Defers $script:DeferExpected))
        Format-Defers (Get-Defers $path) | Should -Be '<late@invalid>=3,<none@invalid>=0,<one@invalid>=2,<ONE@invalid>=0,<sub@invalid>=0'
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:DeferExpected)
        if ($Name -eq 'year') { $windows.Count | Should -BeGreaterOrEqual 1; $windows.Count | Should -BeLessOrEqual 2 }
        if ($Name -eq 'hour') { $windows.Count | Should -BeGreaterThan 3 -Because 'the events span two days with gaps: one transaction for each window that holds events' }
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done'
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Read-One $path 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
    }

    It 'resumes where it stopped after the process is killed between two windows, and counts nothing twice over' {
        $path = Join-Path $script:Work 'defer-killed.sqlite'
        Copy-Item -LiteralPath $script:Defer14 -Destination $path
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:KillScript`"", '-Root', "`"$script:Root`"", '-Database', "`"$path`"", '-Step', 'defers-window', '-Hook', 'Schema15StepHook', '-Chunk', '200', '-Window', '3600000', '-Occurrence', '3')
        $p.ExitCode | Should -Not -Be 0 -Because 'the process was killed'
        Read-One $path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        $state = [string](Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'")
        $state | Should -Match '^scan:\d+$'
        $cursor = [long]($state -replace '^scan:')
        $cursor | Should -BeGreaterThan $script:T0 -Because 'three windows were committed'
        $cursor | Should -BeLessThan ($script:T0 + 34 * $script:Hour) -Because 'the last events were not reached'
        (Get-Defers $path)['<late@invalid>'] | Should -Be 0 -Because 'its window was not reached'
        $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
        $plan.From | Should -Be 15; $plan.To | Should -Be 15
        $plan.Messages | Should -Be 0
        $plan.Changes.Count | Should -Be 1
        $plan.Changes[0] | Should -Match '^Finishes counting the deferrals of the stored messages'
        $windows = [Collections.Generic.List[string]]::new()
        $hook = $script:StoreType.GetField('Schema15StepHook', $script:NonPublic)
        $hook.SetValue($null, [Action[string]]({ param($step) if ($step -eq 'defers-window') { $windows.Add($step) } }.GetNewClosure()))
        try { $s = Open-Writable $path; $s.Dispose() } finally { $hook.SetValue($null, $null) }
        Format-Defers (Get-Defers $path) | Should -BeExactly (Format-Defers (Get-Defers $script:DeferExpected))
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done'
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:DeferExpected)
    }

    It 'does nothing on an open when the count is complete, and reads no event' {
        $path = Join-Path $script:Work 'defer-done.sqlite'
        Copy-Item -LiteralPath $script:Defer14 -Destination $path
        $s = Open-Writable $path; $s.Dispose()
        $cookie = Read-One $path 'PRAGMA schema_version'
        $hash = Format-Defers (Get-Defers $path)
        $steps = [Collections.Generic.List[string]]::new()
        $hook = $script:StoreType.GetField('Schema15StepHook', $script:NonPublic)
        $hook.SetValue($null, [Action[string]]({ param($step) $steps.Add($step) }.GetNewClosure()))
        try { $s = Open-Writable $path; $s.Dispose() } finally { $hook.SetValue($null, $null) }
        $steps.Count | Should -Be 0
        Read-One $path 'PRAGMA schema_version' | Should -Be $cookie
        Format-Defers (Get-Defers $path) | Should -BeExactly $hash
    }

    It 'has nothing to count in a database with no message, and reads an absent state as nothing to count' {
        $empty = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'defer-empty.sqlite'), $false, 'synthetic')
        try { $empty.Scalar("SELECT count(*) FROM metadata WHERE key='schema15_defers' AND value='done'", $null) | Should -Be 1 } finally { $empty.Dispose() }
        $path = Join-Path $script:Work 'defer-absent.sqlite'
        Copy-Item -LiteralPath $script:DeferExpected -Destination $path
        Run-Raw $path "DELETE FROM metadata WHERE key='schema15_defers'; UPDATE message_rollup SET defers=0;"
        $s = Open-Writable $path; $s.Dispose()
        (Get-Defers $path)['<one@invalid>'] | Should -Be 0 -Because 'the state names no count to make'
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
    }

    It 'is refused by the verification, with the exact recomputation, when a stored count differs or when the count is not complete' {
        $path = Join-Path $script:Work 'defer-tamper.sqlite'
        Copy-Item -LiteralPath $script:DeferExpected -Destination $path
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
        Run-Raw $path "UPDATE message_rollup SET defers=defers+1 WHERE identity='<one@invalid>'"
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { { $read.VerifyServeRollups() } | Should -Throw '*result of a message differs*' } finally { $read.Dispose() }
        Run-Raw $path "UPDATE message_rollup SET defers=defers-1 WHERE identity='<one@invalid>'; UPDATE metadata SET value='scan:0' WHERE key='schema15_defers'"
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { { $read.VerifyServeRollups() } | Should -Throw '*deferrals of the stored messages are not all counted*' } finally { $read.Dispose() }
    }
}

Describe 'Schema 15: retention of the new tables' {
    It 'removes whole hours and whole days before each cutoff, keeps the rest, and never ages out the profile of a server or the instances' {
        $s = New-Populated 'retention'
        try {
            $hour = 3600000L; $day = 86400000L
            $now = 1792000000000L + 10 * $day     # ten days after the messages of New-Populated: none of them is old enough to go
            $cut = $now - 60 * $day               # Storage.RetentionDays
            $detail = $now - 35 * $day            # Storage.QueueDetailRetentionDays
            $queue = $now - 400 * $day            # Storage.QueueRetentionDays
            $fh = { param($t) $t - ($t % $hour) }
            $fd = { param($t) $t - ($t % $day) }
            $hOld = & $fh ($cut - 2 * $hour); $hKeep = & $fh ($cut + 2 * $hour)
            $dOld = & $fh ($detail - 2 * $hour); $dKeep = & $fh ($detail + 2 * $hour)
            $qOld = & $fh ($queue - 2 * $hour); $qKeep = & $fh ($queue + 2 * $hour)
            $yOld = (& $fd $queue) - $day; $yKeep = & $fd $queue
            $s.Exec(@"
INSERT INTO access_hour VALUES($hOld,'EX1','OWA',1,0,1,1),($hKeep,'EX1','OWA',1,0,1,1);
INSERT INTO perf_stat_hour VALUES($hOld,'EX1',1,0,1,1,1,1),($hKeep,'EX1',1,0,1,1,1,1);
INSERT INTO perf_detail_hour VALUES($dOld,'EX1',1,1,1,1,1,1),($dKeep,'EX1',1,1,1,1,1,1);
INSERT INTO perf_minute VALUES($dOld,'EX1',1,1,x'00'),($dKeep,'EX1',1,1,x'00');
INSERT INTO size_hour VALUES($qOld,'EX1','mail.que','q',1,1,1,NULL),($qKeep,'EX1','mail.que','q',1,1,1,NULL);
INSERT INTO perf_stat_day VALUES($yOld,'EX1',1,0,1,1,1,1),($yKeep,'EX1',1,0,1,1,1,1);
INSERT INTO database_size_day VALUES($yOld,'EX1','DB01',1,1,1,NULL,NULL,NULL),($yKeep,'EX1','DB01',1,1,1,NULL,NULL,NULL);
INSERT INTO perf_instance(name) VALUES('DB01');
INSERT INTO server_profile VALUES('EX1',$($queue - 30 * $day),'Mailbox','Transport');
"@)
            $result = $s.Purge($cut, '2000-01-01', $detail, $detail, $queue)
            $s.Scalar("SELECT count(*) FROM access_hour WHERE hour_ms=$hOld", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM access_hour WHERE hour_ms=$hKeep", $null) | Should -Be 1
            $s.Scalar("SELECT count(*) FROM perf_stat_hour WHERE hour_ms=$hOld", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM perf_stat_hour WHERE hour_ms=$hKeep", $null) | Should -Be 1
            foreach ($t in 'perf_detail_hour', 'perf_minute') {
                $s.Scalar("SELECT count(*) FROM $t WHERE hour_ms=$dOld", $null) | Should -Be 0 -Because $t
                $s.Scalar("SELECT count(*) FROM $t WHERE hour_ms=$dKeep", $null) | Should -Be 1 -Because $t
            }
            $s.Scalar("SELECT count(*) FROM size_hour WHERE hour_ms=$qOld", $null) | Should -Be 0
            $s.Scalar("SELECT count(*) FROM size_hour WHERE hour_ms=$qKeep", $null) | Should -Be 1
            foreach ($t in 'perf_stat_day', 'database_size_day') {
                $s.Scalar("SELECT count(*) FROM $t WHERE day_ms=$yOld", $null) | Should -Be 0 -Because $t
                $s.Scalar("SELECT count(*) FROM $t WHERE day_ms=$yKeep", $null) | Should -Be 1 -Because "the day of the cutoff stays, $t"
            }
            $s.Scalar('SELECT count(*) FROM server_profile', $null) | Should -Be 1
            $s.Scalar('SELECT count(*) FROM perf_instance', $null) | Should -Be 1
            $result.Statistics | Should -Be 7
        } finally { $s.Dispose() }
    }
}

Describe 'Schema 15: the stored messages whose events of one instant are in the order of their row ids' {
    BeforeAll {
        # Three messages whose DELIVER was stored before the SEND of the same millisecond (MessageEventOrder puts the SEND first), a message whose SEND was stored first,
        # and a message whose events are at different instants. The rollup rows of the first three are written back with the events in the order of the row ids, as a
        # database of schema 14 holds them, and the count of the deferrals is not done.
        function New-OrderDatabase([string]$Name, [bool]$Stale) {
            $path = Join-Path $script:Work ($Name + '.sqlite')
            $s = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
            try {
                $values = foreach ($n in 1..3) {
                    $t = 1792000000000 + $n * 1000
                    "($t,'EX1','RECEIVE','<inverted$n@invalid>','i$n-a','alpha@invalid','one@invalid',1,1024,'subject'),($($t + 100),'EX1','DELIVER','<inverted$n@invalid>','i$n-b','alpha@invalid','one@invalid',1,1024,NULL),($($t + 100),'EX1','SEND','<inverted$n@invalid>','i$n-c','alpha@invalid','one@invalid',1,1024,NULL)"
                }
                $s.Exec("INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count,total_bytes,subject) VALUES " + ($values -join ',') + @"
,(1792000009000,'EX1','RECEIVE','<ordered@invalid>','o-a','beta@invalid','one@invalid',1,1024,'subject'),(1792000009100,'EX1','SEND','<ordered@invalid>','o-b','beta@invalid','one@invalid',1,1024,NULL),(1792000009100,'EX1','DELIVER','<ordered@invalid>','o-c','beta@invalid','one@invalid',1,1024,NULL)
,(1792000010000,'EX1','RECEIVE','<plain@invalid>','p-a','beta@invalid','one@invalid',1,1024,'subject'),(1792000010100,'EX1','SEND','<plain@invalid>','p-b','beta@invalid','one@invalid',1,1024,NULL),(1792000010200,'EX1','DELIVER','<plain@invalid>','p-c','beta@invalid','one@invalid',1,1024,NULL);
"@)
                $tx = $s.Begin()
                try { $s.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
                if ($Stale) {
                    $s.Exec(@"
INSERT OR IGNORE INTO message_rollup_value(text) VALUES('RECEIVE > DELIVER > SEND');
UPDATE message_rollup SET events=(SELECT id FROM message_rollup_value WHERE text='RECEIVE > DELIVER > SEND') WHERE identity LIKE '<inverted%';
UPDATE metadata SET value='scan:0' WHERE key='schema15_defers';
"@)
                }
            } finally { $s.Dispose() }
            Run-Raw $path 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;'
            return $path
        }
        function Get-Events([string]$Path) {
            $events = @{}
            foreach ($row in (Read-Raw $Path "SELECT r.identity,x.text FROM message_rollup r JOIN message_rollup_value x ON x.id=r.events WHERE r.kind=0")) { $events[[string]$row[0]] = [string]$row[1] }
            return $events
        }
        $script:Expected = New-OrderDatabase 'order-expected' $false
        $script:Stale = New-OrderDatabase 'order-stale' $true
        $script:StepsField = $script:StoreType.GetField('Schema15StepHook', $script:NonPublic)
    }

    It 'has a rollup row that is not exact while the events of one instant are in the order of their row ids' {
        $expected = Get-Events $script:Expected
        foreach ($n in 1..3) { $expected["<inverted$n@invalid>"] | Should -Be 'RECEIVE > SEND > DELIVER' }
        $expected['<ordered@invalid>'] | Should -Be 'RECEIVE > SEND > DELIVER'
        $expected['<plain@invalid>'] | Should -Be 'RECEIVE > SEND > DELIVER'
        $path = Join-Path $script:Work 'order-not-exact.sqlite'
        Copy-Item -LiteralPath $script:Stale -Destination $path
        Run-Raw $path "UPDATE metadata SET value='done' WHERE key='schema15_defers'"
        (Get-Events $path)['<inverted1@invalid>'] | Should -Be 'RECEIVE > DELIVER > SEND'
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { { $read.VerifyServeRollups() } | Should -Throw '*events*' } finally { $read.Dispose() }
    }

    It 'puts them in order in the pass of the deferrals: only the messages whose order differs are queued, the state says so, and the rollups are exact after it' {
        $path = Join-Path $script:Work 'order-pass.sqlite'
        Copy-Item -LiteralPath $script:Stale -Destination $path
        $seen = [Collections.Generic.List[string]]::new()
        $scalar = { param([string]$Database, [string]$Sql) $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Database;Mode=ReadWrite;Pooling=False"); try { $db.Open(); $c = $db.CreateCommand(); $c.CommandText = $Sql; [string]$c.ExecuteScalar() } finally { $db.Dispose() } }
        $script:StepsField.SetValue($null, [Action[string]]({ param($step)
                    if ($step -eq 'order') { $seen.Add((& $scalar $path "SELECT value FROM metadata WHERE key='schema15_defers'") + ':' + (& $scalar $path 'SELECT count(*) FROM message_rollup_dirty')) }
                }.GetNewClosure()))
        try { $s = Open-Writable $path; $s.Dispose() } finally { $script:StepsField.SetValue($null, $null) }
        $seen.Count | Should -Be 1
        $seen[0] | Should -Be 'order:3'
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Read-One $path 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
        $read = [ExchangeLogReport.Store]::new($path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
        [ExchangeLogReport.Store]::PendingUpgrade($path) | Should -BeNullOrEmpty
    }

    It 'keeps what is left for the next open when the process is killed before the queue is drained, and completes it' {
        $path = Join-Path $script:Work 'order-killed.sqlite'
        Copy-Item -LiteralPath $script:Stale -Destination $path
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:KillScript`"", '-Root', "`"$script:Root`"", '-Database', "`"$path`"", '-Step', 'order', '-Hook', 'Schema15StepHook', '-Chunk', '1', '-Occurrence', '1')
        $p.ExitCode | Should -Not -Be 0 -Because 'the process was killed'
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'order'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 3
        $plan = [ExchangeLogReport.Store]::PendingUpgrade($path)
        $plan.Changes[0] | Should -Match '^Finishes counting the deferrals of the stored messages'
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done'
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
    }

    It 'resumes after a chunk of the queue: the keys not drained stay queued, and the state stays order' {
        $path = Join-Path $script:Work 'order-chunk.sqlite'
        Copy-Item -LiteralPath $script:Stale -Destination $path
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:KillScript`"", '-Root', "`"$script:Root`"", '-Database', "`"$path`"", '-Step', 'order-chunk', '-Hook', 'Schema15StepHook', '-Chunk', '1', '-Occurrence', '1')
        $p.ExitCode | Should -Not -Be 0 -Because 'the process was killed'
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'order'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 2
        $s = Open-Writable $path; $s.Dispose()
        Read-One $path "SELECT value FROM metadata WHERE key='schema15_defers'" | Should -Be 'done'
        Read-One $path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Get-Rollup $path | Should -BeExactly (Get-Rollup $script:Expected)
    }
}
