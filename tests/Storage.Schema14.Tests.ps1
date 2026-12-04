#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# Runs in its own PowerShell process (the storage tool compiles the engine together with the storage sources; a process holds one compiled shape).
BeforeAll {
    $ErrorActionPreference = 'Stop'
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $script:Root = Join-Path $repoRoot 'package'
    $tool = Join-Path $repoRoot 'lib\sqlite-tools\sqlite3.exe'
    if (-not (Test-Path -LiteralPath $tool)) { throw 'Supply the reviewed dev lib\sqlite-tools\sqlite3.exe first.' }
    $work = Join-Path ([IO.Path]::GetTempPath()) ('exl-storage14-' + [guid]::NewGuid().ToString('N'))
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
(108,1791979200700,'Synthetic-Mail','RECEIVE','<open@example.invalid>','h','gamma@example.invalid','one@example.invalid',1,1024,'open');
INSERT INTO smtp_transaction(id,time_ms,end_ms,server,direction,session_id,message_id,status,mail_from,rcpts,response) VALUES
(201,1791979300000,1791979300100,'Synthetic-Mail','Receive','s1','<smtp-rejected@example.invalid>','Rejected','gamma@example.invalid','one@example.invalid','550 5.7.1 refused'),
(202,1791979300200,1791979300300,'Synthetic-Mail','Send','s2','<smtp-sent@example.invalid>','Sent','gamma@example.invalid','far@example.invalid','250 ok'),
(203,1791979300400,1791979300500,'Synthetic-Mail','Receive','s3',NULL,'Rejected','gamma@example.invalid','one@example.invalid','550 5.1.1 unknown');
"@)
            Complete-StorageFixture $store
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
    function Read-Scalar([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadOnly;Pooling=False")
        try { $db.Open(); $c = $db.CreateCommand(); try { $c.CommandText = $Sql; return $c.ExecuteScalar() } finally { $c.Dispose() } } finally { $db.Dispose() }
    }
    function Write-Sql([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadWrite;Pooling=False")
        try { $db.Open(); $c = $db.CreateCommand(); try { $c.CommandText = $Sql; [void]$c.ExecuteNonQuery() } finally { $c.Dispose() } } finally { $db.Dispose() }
    }
    function Assert-DestinationIsCurrent([string]$Path, [switch]$Collected) {
        Read-Scalar $Path "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '15'
        Read-Scalar $Path "SELECT value FROM metadata WHERE key='schema14_recompute'" | Should -Be 'done'
        # The synthetic fixtures carry a setting of their own; a collected database does not.
        if (-not $Collected) { Read-Scalar $Path "SELECT value FROM metadata WHERE key='custom_setting'" | Should -Be 'kept' }
        Read-Scalar $Path 'SELECT count(*) FROM message_rollup_dirty' | Should -Be 0
        Read-Scalar $Path 'SELECT count(*) FROM message_rollup WHERE family IS NULL' | Should -Be 0
        Read-Scalar $Path 'SELECT count(*) FROM smtp_transaction WHERE tls_detail IS NOT NULL' | Should -Be 0
        foreach ($t in 'smtp_connection_hour', 'smtp_tls_hour', 'queue_stat_5m', 'queue_stat_hour', 'transport_episode', 'queue_nexthop_hour', 'discover_snapshot', 'discover_object') {
            Read-Scalar $Path "SELECT count(*) FROM $t" | Should -Be 0 -Because $t
        }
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
    $script:Source13 = New-Fixture 'source13' -Schema 13
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Copy-only migration to the current schema, from schema 13 and older' {
    It 'migrates a schema-13 database, verifies the copy and leaves the source untouched' {
        Read-Scalar $script:Source13 "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '13'
        $before = (Get-FileHash -LiteralPath $script:Source13).Hash
        $r = Copy-Storage $script:Source13 'migrated13' @('--migrate')
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.success | Should -BeTrue
        $r.Json.sourceUnchanged | Should -BeTrue
        $r.Json.before.schemaVersion | Should -Be '13'
        $r.Json.after.schemaVersion | Should -Be '15'
        $r.Json.verification.derivedRollups.schemaVersion | Should -Be '15'
        $r.Json.verification.derivedRollups.validated | Should -BeTrue
        foreach ($key in 'schema_version', 'recipient_rules_version', 'schema14_recompute', 'smtp_connections_since_ms', 'tls_detail_since_ms', 'custom_data_since_ms') {
            $r.Json.verification.exclusions | Should -Contain "metadata.$key"
        }
        ($r.Json.verification.exclusions -join '|') | Should -Match 'added smtp_connection_hour, .*discover_object tables.*message_rollup\.family, result, sendings and marks only'
        ($r.Json.verification.exclusions -join '|') | Should -Match 'added size_hour, .*server_profile tables and the column message_rollup\.defers only'
        ($r.Json.verification.exclusions -join '|') | Should -Not -Match 'mailflow_accepted_domains' -Because 'a schema-13 source already has the rules of the external status'
        (Get-FileHash -LiteralPath $script:Source13).Hash | Should -BeExactly $before
        Assert-DestinationIsCurrent $r.Destination
        Read-Scalar $r.Destination 'SELECT count(*) FROM mail_stat_dirty' | Should -Be 0 -Because 'the migration counted the rows it queued'
        Read-Scalar $r.Destination 'SELECT COALESCE(SUM(n),0) FROM mail_stat_hour' | Should -Be (Read-Scalar $r.Destination 'SELECT count(*) FROM message_rollup WHERE kind=0 AND events_count>0')
        # The rows of the source are in the copy.
        foreach ($t in 'message_event', 'smtp_transaction', 'source_file') {
            Read-Scalar $r.Destination "SELECT count(*) FROM $t" | Should -Be (Read-Scalar $script:Source13 "SELECT count(*) FROM $t") -Because $t
        }
    }

    It 'migrates a schema-<Schema> database to the current schema' -ForEach @(@{ Schema = 12 }, @{ Schema = 6 }) {
        $source = New-Fixture "source$Schema" -Schema $Schema
        Read-Scalar $source "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be "$Schema"
        $before = (Get-FileHash -LiteralPath $source).Hash
        $r = Copy-Storage $source "migrated$Schema" @('--migrate')
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.before.schemaVersion | Should -Be "$Schema"
        $r.Json.after.schemaVersion | Should -Be '15'
        $r.Json.verification.derivedRollups.schemaVersion | Should -Be '15'
        $r.Json.verification.exclusions | Should -Contain 'metadata.schema14_recompute'
        (Get-FileHash -LiteralPath $source).Hash | Should -BeExactly $before
        Assert-DestinationIsCurrent $r.Destination
    }

    It 'copies a database of the current schema as it is and verifies its objects' {
        $r = Copy-Storage $script:Source15 'plain15' @()
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.after.schemaVersion | Should -Be '15'
        $r.Json.verification.derivedRollups.schemaVersion | Should -Be '15'
        ($r.Json.verification.exclusions -join '|') | Should -Not -Match 'smtp_connection_hour'
        Assert-DestinationIsCurrent $r.Destination
    }

    It 'copies a schema-13 database without migrating it and keeps its shape' {
        $r = Copy-Storage $script:Source13 'plain13' @()
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.after.schemaVersion | Should -Be '13'
        $r.Json.verification.derivedRollups.schemaVersion | Should -Be '13'
        Read-Scalar $r.Destination "SELECT count(*) FROM sqlite_master WHERE name IN('mail_stat_hour','smtp_connection_hour')" | Should -Be 0
    }

    It 'refuses to repack a schema-13 database without --migrate, and writes nothing' {
        $r = Copy-Storage $script:Source13 'repack13' @('--repack')
        $r.Code | Should -Be 2
        $r.Json.error | Should -Match '--repack requires the current schema or explicit --migrate'
        Test-Path -LiteralPath $r.Destination | Should -BeFalse
    }

    It 'refuses a database of a schema it does not know, before any write' {
        $source = Join-Path $script:Work 'future.sqlite'
        Copy-Item -LiteralPath $script:Source15 -Destination $source
        Write-Sql $source "UPDATE metadata SET value='16' WHERE key='schema_version'"
        $r = Copy-Storage $source 'future-copy' @('--migrate')
        $r.Code | Should -Be 2
        $r.Json.error | Should -Match 'supports delivered schemas 6 through 15 only'
        Test-Path -LiteralPath $r.Destination | Should -BeFalse
    }

    It 'refuses a copy whose schema-14 or schema-15 objects differ: <Case>' -ForEach @(
        @{ Case = 'a trigger is missing'; Sql = 'DROP TRIGGER tr_message_rollup_stat_delete' }
        @{ Case = 'a table has another definition'; Sql = 'DROP TABLE queue_metric; CREATE TABLE queue_metric(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE)' }
        @{ Case = 'a table is missing'; Sql = 'DROP TABLE discover_snapshot' }
        @{ Case = 'a column of a stored table is missing'; Sql = 'ALTER TABLE smtp_transaction DROP COLUMN tls_detail' }
        @{ Case = 'an unknown object is attached to the rollup'; Sql = 'CREATE INDEX ix_extra_rollup ON message_rollup(sender)' }
        @{ Case = 'the recomputation queue is not empty'; Sql = "INSERT INTO message_rollup_dirty VALUES('message','<ok@example.invalid>',NULL)" }
        @{ Case = 'the hourly mail statistics differ from the rows they are derived from'; Sql = 'UPDATE mail_stat_hour SET n=n+1' }
        @{ Case = 'an hour of the TLS statistics has no transaction behind it'; Sql = "INSERT INTO smtp_tls_hour VALUES(3600000,'EX1','Receive','','tls','AES','ECDH',1)" }
        @{ Case = 'a table of schema 15 is missing'; Sql = 'DROP TABLE perf_stat_hour' }
        @{ Case = 'a table of schema 15 has another definition'; Sql = 'DROP TABLE server_profile; CREATE TABLE server_profile(server TEXT NOT NULL, since_ms INTEGER NOT NULL, role TEXT, functions TEXT, PRIMARY KEY(server, since_ms))' }
        @{ Case = 'the column of schema 15 is missing'; Sql = 'ALTER TABLE message_rollup DROP COLUMN defers' }
    ) {
        $source = Join-Path $script:Work ('tampered-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sqlite')
        Copy-Item -LiteralPath $script:Source15 -Destination $source
        # Through the engine's own connection (it registers the functions the triggers of the stored tables call).
        $store = [ExchangeLogReport.Store]::new($source, $false, 'synthetic')
        try { $store.Exec($Sql); $store.Exec('PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;') } finally { $store.Dispose() }
        $r = Copy-Storage $source 'tampered' @()
        $r.Code | Should -Be 2
        $r.Json.error | Should -Match 'derived rollup verification failed|Table inventory|Unexpected column|InvalidServeSchema|InvalidMailStatistics|failed'
        Test-Path -LiteralPath $r.Destination | Should -BeFalse
        Remove-Item -LiteralPath $r.Destination, ($r.Destination + '-wal'), ($r.Destination + '-shm') -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Copy-only migration of databases written by the released packages' {
    BeforeAll {
        $script:Released = @{ '3.1' = $env:EXL_TEST_PACKAGE_31; '3.0' = $env:EXL_TEST_PACKAGE_30 }
        $script:CollectScript = Join-Path $script:Work 'collect.ps1'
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
    }

    It 'migrates a database collected by the released <Release> package into a verified copy of the current schema' -ForEach @(@{ Release = '3.1' }, @{ Release = '3.0' }) -Skip:(-not [bool]$env:EXL_TEST_PACKAGE_31) {
        $package = $script:Released[$Release]
        if (-not $package) { Set-ItResult -Skipped -Because "EXL_TEST_PACKAGE_$($Release.Replace('.', '')) is not set"; return }
        $logs = Join-Path $script:Work 'logs'
        if (-not (Test-Path -LiteralPath $logs)) { & (Join-Path $PSScriptRoot 'support\New-ExlSyntheticLogs.ps1') -Path $logs -Server REL01, REL02 -Days 2 -Scale 0.001 -Users 20 | Out-Null }
        $database = Join-Path $script:Work "released-$Release.sqlite"
        $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $package 'config\ExchangeLogReport.config.psd1')
        $quote = { param([string]$v) "'" + $v.Replace("'", "''") + "'" }
        $servers = foreach ($n in 'REL01', 'REL02') { "@{ Name = '$n'; Role = 'Mailbox'; ExchangePath = $(& $quote (Join-Path $logs "$n\Exchange")); IisLogPath = $(& $quote (Join-Path $logs "$n\inetpub\logs\LogFiles")) }" }
        $noise = foreach ($entry in $defaults.Noise.GetEnumerator() | Sort-Object Key) { "$($entry.Key) = @($((@($entry.Value | ForEach-Object { & $quote ([string]$_) })) -join ','))" }
        $config = Join-Path $script:Work "released-$Release.config.psd1"
        [IO.File]::WriteAllText($config, "@{ Servers = @($($servers -join ',')); Sources = @{}; Noise = @{ $($noise -join "`n") }; Collection = @{ StaleSourceHours = 0 }; Storage = @{ DatabasePath = $(& $quote $database) }; Report = @{ OutputPath = $(& $quote (Join-Path $script:Work "released-$Release-out")); Formats = @('Csv') }; Logging = @{ Path = $(& $quote (Join-Path $script:Work "released-$Release-log")) }; Mail = @{ Enabled = `$false } }", [Text.UTF8Encoding]::new($false))
        $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -Wait -RedirectStandardError (Join-Path $script:Work "released-$Release.err") -RedirectStandardOutput (Join-Path $script:Work "released-$Release.out") `
            -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:CollectScript`"", '-Root', "`"$package`"", '-Logs', "`"$logs`"", '-Database', "`"$database`"", '-Config', "`"$config`"")
        if ($p.ExitCode -ne 0) { throw "Collection with $package failed: $(Get-Content -LiteralPath (Join-Path $script:Work "released-$Release.err") -Raw)" }
        Read-Scalar $database "SELECT value FROM metadata WHERE key='schema_version'" | Should -Be '13'
        $before = (Get-FileHash -LiteralPath $database).Hash
        $r = Copy-Storage $database "released-$Release-copy" @('--migrate')
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.after.schemaVersion | Should -Be '15'
        (Get-FileHash -LiteralPath $database).Hash | Should -BeExactly $before
        Assert-DestinationIsCurrent $r.Destination -Collected
        Read-Scalar $r.Destination 'SELECT count(*) FROM message_rollup' | Should -BeGreaterThan 0
    }
}
