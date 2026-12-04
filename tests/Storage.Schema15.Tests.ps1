#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# Runs in its own PowerShell process (the storage tool compiles the engine together with the storage sources; a process holds one compiled shape).
BeforeAll {
    $ErrorActionPreference = 'Stop'
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $script:Root = Join-Path $repoRoot 'package'
    $tool = Join-Path $repoRoot 'lib\sqlite-tools\sqlite3.exe'
    if (-not (Test-Path -LiteralPath $tool)) { throw 'Supply the reviewed dev lib\sqlite-tools\sqlite3.exe first.' }
    $work = Join-Path ([IO.Path]::GetTempPath()) ('exl-storage15-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    $script:Work = $work
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root -WithStorage
    $runner = Join-Path $work 'storage-runner.ps1'
    Set-Content -LiteralPath $runner -Encoding utf8 -Value ((
        'param([string]$Root, [string]$Tool)',
        'Import-Module (Join-Path $Root ''ExchangeLogReport.psd1'') -Force 3>$null',
        'Initialize-ExlEngine -Root $Root -WithStorage 3>$null',
        'exit [ExchangeLogReport.Storage.StorageCli]::Run([string[]]@(ConvertFrom-Json -InputObject $env:EXL_STORAGE_ARGS), ''3.1.0'', $Tool)') -join "`n")
    . (Join-Path $PSScriptRoot 'Storage.Fixtures.ps1')

    # A database of the current schema with the messages the statuses need: a delivered, a failed, a deferred, an open one and SMTP-only transactions.
    function New-Fixture([string]$Name, [ValidateSet(6, 8, 11, 12, 13, 14, 15)][int]$Schema = 15) {
        $path = Join-Path $work ($Name + '.sqlite')
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic-preserved-tool')
        try {
            $store.Exec("INSERT INTO metadata(key,value) VALUES('custom_setting','kept');")
            $store.Exec(@"
INSERT INTO source_file(id,server,kind,path,offset,size,file_key) VALUES(41,'Synthetic-Mail','SMTPReceive','synthetic-only',98307,100000,'synthetic-key');
INSERT INTO message_event(id,time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count,total_bytes,subject) VALUES
(101,1791979200000,'Synthetic-Mail','RECEIVE','<Mixed@example.invalid>','a','alpha@example.invalid','one@example.invalid;two@example.invalid',2,8192,'subject'),
(102,1791979200100,'Synthetic-Mail','DELIVER','<Mixed@example.invalid>','b','alpha@example.invalid','one@example.invalid',1,8192,NULL),
(103,1791979200200,'Synthetic-Mail','FAIL','<Mixed@example.invalid>','c','alpha@example.invalid','two@example.invalid',1,8192,NULL),
(104,1791979200300,'Synthetic-Mail','RECEIVE','<ok@example.invalid>','d','beta@example.invalid','one@example.invalid',1,4096,'delivered'),
(105,1791979200400,'Synthetic-Mail','DELIVER','<ok@example.invalid>','e','beta@example.invalid','one@example.invalid',1,4096,NULL),
(106,1791979200500,'Synthetic-Mail','RECEIVE','<deferred@example.invalid>','f','gamma@example.invalid','one@example.invalid',1,2048,'deferred'),
(107,1791979200600,'Synthetic-Mail','DEFER','<deferred@example.invalid>','g','gamma@example.invalid','one@example.invalid',1,2048,NULL),
(108,1791979200700,'Synthetic-Mail','RECEIVE','<open@example.invalid>','h','gamma@example.invalid','one@example.invalid',1,1024,'open'),
(109,1791979200800,'Synthetic-Mail','RECEIVE','<tie@example.invalid>','i','alpha@example.invalid','one@example.invalid',1,1024,'tie'),
(110,1791979200900,'Synthetic-Mail','DELIVER','<tie@example.invalid>','j','alpha@example.invalid','one@example.invalid',1,1024,NULL),
(111,1791979200900,'Synthetic-Mail','SEND','<tie@example.invalid>','k','alpha@example.invalid','one@example.invalid',1,1024,NULL);
INSERT INTO smtp_transaction(id,time_ms,end_ms,server,direction,session_id,message_id,status,mail_from,rcpts,response) VALUES
(201,1791979300000,1791979300100,'Synthetic-Mail','Receive','s1','<smtp-rejected@example.invalid>','Rejected','gamma@example.invalid','one@example.invalid','550 5.7.1 refused'),
(202,1791979300200,1791979300300,'Synthetic-Mail','Send','s2','<smtp-sent@example.invalid>','Sent','gamma@example.invalid','far@example.invalid','250 ok'),
(203,1791979300400,1791979300500,'Synthetic-Mail','Receive','s3',NULL,'Rejected','gamma@example.invalid','one@example.invalid','550 5.1.1 unknown');
"@)
            Complete-StorageFixture $store
            # <tie@example.invalid> has its DELIVER stored before its SEND of the same millisecond: a database of schema 12 to 14 holds its events in the order of the row ids.
            if ($Schema -in 12, 13, 14) {
                $store.Exec("INSERT OR IGNORE INTO message_rollup_value(text) VALUES('RECEIVE > DELIVER > SEND'); UPDATE message_rollup SET events=(SELECT id FROM message_rollup_value WHERE text='RECEIVE > DELIVER > SEND') WHERE identity='<tie@example.invalid>';")
            }
            switch ($Schema) {
                14 { [ServeFixtures]::ConvertToSchema14([ServeFixtures]::Connection($store)) }
                13 { [ServeFixtures]::ConvertToSchema13([ServeFixtures]::Connection($store)) }
                12 { [ServeFixtures]::ConvertToSchema12([ServeFixtures]::Connection($store)) }
                { $_ -in 6, 8, 11 } { Set-LegacyStorageFixture ([ServeFixtures]::Connection($store)) $Schema }
            }
            $store.Exec('PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;')
        } finally { $store.Dispose() }
        return $path
    }
    function Invoke-Storage([string[]]$Arguments) {
        $id = [guid]::NewGuid().ToString('N')
        $stdout = Join-Path $work ($id + '.stdout.log'); $stderr = Join-Path $work ($id + '.stderr.log')
        $env:EXL_STORAGE_ARGS = ConvertTo-Json -InputObject @($Arguments + @('--sqlite-tool', $tool)) -Compress
        try {
            $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr `
                -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$runner`"", '-Root', "`"$script:Root`"", '-Tool', "`"$tool`"")
        } finally { Remove-Item Env:\EXL_STORAGE_ARGS -ErrorAction SilentlyContinue }
        if (-not $p.WaitForExit(120000)) { Stop-Process -Id $p.Id -Force; throw 'Storage CLI timed out.' }
        $text = Get-Content -LiteralPath $stdout -Raw
        [pscustomobject]@{ Code = $p.ExitCode; Text = $text; Error = (Get-Content -LiteralPath $stderr -Raw); Json = $(if ($text) { $text | ConvertFrom-Json }) }
    }
    function Copy-Storage([string]$Source, [string]$Name, [string[]]$Switches) {
        $destination = Join-Path $work ($Name + '.sqlite')
        $result = Invoke-Storage (@('--storage-copy', '--database', $Source, '--destination', $destination, '--output', (Join-Path $work ($Name + '.json')), '--confirm-copy') + $Switches)
        $result | Add-Member Destination $destination -PassThru
    }
    function Read-Events([string]$Path, [string]$Identity) {
        Read-Scalar $Path "SELECT x.text FROM message_rollup r JOIN message_rollup_value x ON x.id=r.events WHERE r.identity='$Identity'"
    }
    function Read-Scalar([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadOnly;Pooling=False")
        try { $db.Open(); $c = $db.CreateCommand(); try { $c.CommandText = $Sql; return $c.ExecuteScalar() } finally { $c.Dispose() } } finally { $db.Dispose() }
    }
    function Write-Sql([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadWrite;Pooling=False")
        try { $db.Open(); $c = $db.CreateCommand(); try { $c.CommandText = $Sql; [void]$c.ExecuteNonQuery() } finally { $c.Dispose() } } finally { $db.Dispose() }
    }
    function Assert-DestinationIsCurrent([string]$Path) {
        Read-Scalar $Path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Read-Scalar $Path "SELECT value FROM metadata WHERE key='custom_setting'" | Should -Be 'kept'
        Read-Scalar $Path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        foreach ($t in 'size_hour', 'database_size_day', 'perf_instance', 'perf_stat_hour', 'perf_stat_day', 'perf_detail_hour', 'perf_minute', 'access_hour', 'server_profile') {
            Read-Scalar $Path "SELECT count(*) FROM $t" | Should -Be 0 -Because $t
        }
        Read-Scalar $Path 'SELECT count(*) FROM message_rollup WHERE defers<>0' | Should -Be 1 -Because 'one message of the fixture was deferred'
        Read-Scalar $Path "SELECT defers FROM message_rollup WHERE identity='<deferred@example.invalid>'" | Should -Be 1
        Read-Scalar $Path 'PRAGMA integrity_check' | Should -Be 'ok'
        $read = [ExchangeLogReport.Store]::new($Path, $true, 'synthetic')
        try { $read.VerifyServeRollups().Verified | Should -BeTrue } finally { $read.Dispose() }
    }
    $script:Source15 = New-Fixture 'source15'
    $script:Source14 = New-Fixture 'source14' -Schema 14
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Storage check of schema 15' {
    It 'has a verification of the derived rows that touches nothing, next to the one of schema 14' {
        $type = [ExchangeLogReport.Store].Assembly.GetType('ExchangeLogReport.Storage.StorageRollupVerification', $true)
        $flags = [Reflection.BindingFlags]'NonPublic,Static'
        $type.GetMethod('VerifySchema14Derived', $flags) | Should -Not -BeNullOrEmpty
        $verify = $type.GetMethod('VerifySchema15Derived', $flags)
        $verify | Should -Not -BeNullOrEmpty
        $connection = [Microsoft.Data.Sqlite.SqliteConnection]::new('Data Source=:memory:')
        try {
            $connection.Open()
            { [void]$verify.Invoke($null, @($connection)) } | Should -Not -Throw
        } finally { $connection.Dispose() }
        [ExchangeLogReport.Store]::SchemaVersion | Should -BeExactly '15'
    }
}

Describe 'Copy-only migration from schema 14' {
    It 'migrates a schema-14 database, verifies the copy and leaves the source untouched' {
        Read-Scalar $script:Source14 "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '14'
        Read-Scalar $script:Source14 "SELECT count(*) FROM pragma_table_info('message_rollup') WHERE name='defers'" | Should -Be 0
        $before = (Get-FileHash -LiteralPath $script:Source14).Hash
        $r = Copy-Storage $script:Source14 'migrated14' @('--migrate')
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.success | Should -BeTrue
        $r.Json.sourceUnchanged | Should -BeTrue
        $r.Json.before.schemaVersion | Should -Be '14'
        $r.Json.after.schemaVersion | Should -Be '15'
        $r.Json.verification.derivedRollups.schemaVersion | Should -Be '15'
        $r.Json.verification.derivedRollups.validated | Should -BeTrue
        $r.Json.verification.exclusions | Should -Contain 'metadata.schema_version'
        $r.Json.verification.exclusions | Should -Not -Contain 'metadata.schema14_recompute' -Because 'a schema-14 source already has the keys of schema 14'
        ($r.Json.verification.exclusions -join '|') | Should -Match 'added size_hour, database_size_day, perf_instance, perf_stat_hour, perf_stat_day, perf_detail_hour, perf_minute, access_hour and server_profile tables and the column message_rollup\.defers only'
        ($r.Json.verification.exclusions -join '|') | Should -Match 'the added column counted from the copied events and verified by exact recomputation'
        ($r.Json.verification.exclusions -join '|') | Should -Match 'client_session\.field_ms, access_usage\.client_ms and access_usage\.mailbox_ms are added and verified NULL'
        ($r.Json.verification.exclusions -join '|') | Should -Not -Match 'added smtp_connection_hour'
        (Get-FileHash -LiteralPath $script:Source14).Hash | Should -BeExactly $before
        Assert-DestinationIsCurrent $r.Destination
        Read-Events $script:Source14 '<tie@example.invalid>' | Should -Be 'RECEIVE > DELIVER > SEND' -Because 'the source keeps the order of the row ids'
        Read-Events $r.Destination '<tie@example.invalid>' | Should -Be 'RECEIVE > SEND > DELIVER' -Because 'the migration puts the events of one instant in order'
        Read-Scalar $r.Destination "SELECT count(*) FROM message_rollup r JOIN message_rollup_value x ON x.id=r.events WHERE r.identity<>'<tie@example.invalid>' AND r.kind=0" | Should -Be (Read-Scalar $script:Source14 "SELECT count(*) FROM message_rollup WHERE identity<>'<tie@example.invalid>' AND kind=0")
        ($r.Json.verification.exclusions -join '|') | Should -Match 'events of one instant'
        foreach ($t in 'message_event', 'smtp_transaction', 'source_file', 'message_rollup', 'mail_stat_hour') {
            Read-Scalar $r.Destination "SELECT count(*) FROM $t" | Should -Be (Read-Scalar $script:Source14 "SELECT count(*) FROM $t") -Because $t
        }
    }

    It 'copies a schema-14 database without migrating it and keeps its shape' {
        $r = Copy-Storage $script:Source14 'plain14' @()
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.after.schemaVersion | Should -Be '14'
        $r.Json.verification.derivedRollups.schemaVersion | Should -Be '14'
        Read-Events $r.Destination '<tie@example.invalid>' | Should -Be 'RECEIVE > DELIVER > SEND' -Because 'a copy of a schema-14 database keeps the order of its row ids and is verified with it'
        Read-Scalar $r.Destination "SELECT count(*) FROM sqlite_master WHERE name IN('size_hour','server_profile','perf_stat_hour')" | Should -Be 0
        Read-Scalar $r.Destination "SELECT count(*) FROM pragma_table_info('message_rollup') WHERE name='defers'" | Should -Be 0
    }

    It 'refuses to repack a schema-14 database without --migrate, and writes nothing' {
        $r = Copy-Storage $script:Source14 'repack14' @('--repack')
        $r.Code | Should -Be 2
        $r.Json.error | Should -Match '--repack requires the current schema or explicit --migrate'
        Test-Path -LiteralPath $r.Destination | Should -BeFalse
    }

    It 'copies a database of the current schema as it is and verifies its objects' {
        $r = Copy-Storage $script:Source15 'plain15' @()
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.after.schemaVersion | Should -Be '15'
        ($r.Json.verification.exclusions -join '|') | Should -Not -Match 'added size_hour'
        Assert-DestinationIsCurrent $r.Destination
    }

    It 'refuses a schema-14 source that already holds an object of schema 15: <Case>' -ForEach @(
        @{ Case = 'a table of schema 15 has another definition'; Sql = 'CREATE TABLE size_hour(hour_ms INTEGER)' }
        @{ Case = 'the column of schema 15 exists with another default'; Sql = 'ALTER TABLE message_rollup ADD COLUMN defers INTEGER' }
    ) {
        $source = Join-Path $script:Work ('half-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sqlite')
        Copy-Item -LiteralPath $script:Source14 -Destination $source
        Write-Sql $source $Sql
        $r = Copy-Storage $source 'half' @('--migrate')
        $r.Code | Should -Be 2
        Test-Path -LiteralPath $r.Destination | Should -BeFalse
    }
}
