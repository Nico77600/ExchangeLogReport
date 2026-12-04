#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The stored result of a message (lot P05, step c) in the storage tool: the copy-only migration of a schema-13 database computes the family, the code,
# the sendings and the marks of every message from its events, and the verification of the copy recomputes them and refuses a stored result that
# differs. Runs in its own PowerShell process (the storage tool compiles the engine together with the storage sources).
BeforeAll {
    $ErrorActionPreference = 'Stop'
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $script:Root = Join-Path $repoRoot 'package'
    $tool = Join-Path $repoRoot 'lib\sqlite-tools\sqlite3.exe'
    if (-not (Test-Path -LiteralPath $tool)) { throw 'Supply the reviewed dev lib\sqlite-tools\sqlite3.exe first.' }
    $work = Join-Path ([IO.Path]::GetTempPath()) ('exl-storage-results-' + [guid]::NewGuid().ToString('N'))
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

    # One message of each family: delivered, delivered and failed, delayed, received at the end of the logs, an SMTP-only message that was sent, one that was
    # refused, and the mail refused without a Message-ID.
    function New-Fixture([string]$Name, [ValidateSet(13, 15)][int]$Schema = 15) {
        $path = Join-Path $work ($Name + '.sqlite')
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic-preserved-tool')
        try {
            $store.Exec(@"
INSERT INTO source_file(id,server,kind,path,offset,size,file_key,first_ms,last_ms) VALUES(41,'Synthetic-Mail','Tracking','synthetic-only',98307,100000,'synthetic-key',1791979000000,1791979200700);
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
            if ($Schema -eq 13) { [ServeFixtures]::ConvertToSchema13([ServeFixtures]::Connection($store)) }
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
        if (-not $p.WaitForExit(240000)) { Stop-Process -Id $p.Id -Force; throw 'Storage CLI timed out.' }
        $text = Get-Content -LiteralPath $stdout -Raw
        [pscustomobject]@{ Code = $p.ExitCode; Text = $text; Error = (Get-Content -LiteralPath $stderr -Raw); Json = $(if ($text) { $text | ConvertFrom-Json }) }
    }
    function Copy-Storage([string]$Source, [string]$Name, [string[]]$Switches) {
        $destination = Join-Path $work ($Name + '.sqlite')
        $result = Invoke-Storage (@('--storage-copy', '--database', $Source, '--destination', $destination, '--output', (Join-Path $work ($Name + '.json')), '--confirm-copy') + $Switches)
        $result | Add-Member Destination $destination -PassThru
    }
    function Read-Rows([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadOnly;Pooling=False")
        try {
            $db.Open(); $c = $db.CreateCommand()
            try { $c.CommandText = $Sql; $r = $c.ExecuteReader(); $rows = @(); while ($r.Read()) { $row = [object[]]::new($r.FieldCount); [void]$r.GetValues($row); $rows += , $row }; $r.Dispose(); return , $rows } finally { $c.Dispose() }
        } finally { $db.Dispose() }
    }
    # identity -> family, code, sendings, marks
    function Read-Results([string]$Path) {
        $map = @{}
        foreach ($r in (Read-Rows $Path 'SELECT identity,kind,family,result,sendings,marks FROM message_rollup')) { $map[[string]$r[0]] = [pscustomobject]@{ Kind = [long]$r[1]; Family = $r[2]; Code = $r[3]; Sendings = $r[4]; Marks = $r[5] } }
        $map
    }
    $script:Source13 = New-Fixture 'source13' -Schema 13
    $script:Source15 = New-Fixture 'source14'
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Storage tool and message results' {
    It 'computes the result of every message of a schema-13 database in the migrated copy' {
        $r = Copy-Storage $script:Source13 'migrated13' @('--migrate')
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.verification.derivedRollups.validated | Should -BeTrue
        $m = Read-Results $r.Destination
        $m['<ok@example.invalid>'].Family | Should -Be 1;           $m['<ok@example.invalid>'].Code | Should -Be 100
        $m['<Mixed@example.invalid>'].Family | Should -Be 5;        [math]::Floor($m['<Mixed@example.invalid>'].Code / 100) | Should -Be 5
        $m['<deferred@example.invalid>'].Family | Should -Be 4;     $m['<deferred@example.invalid>'].Code | Should -Be 400
        $m['<open@example.invalid>'].Family | Should -Be 4;         $m['<open@example.invalid>'].Code | Should -Be 402
        $m['<smtp-rejected@example.invalid>'].Family | Should -Be 7; $m['<smtp-rejected@example.invalid>'].Code | Should -Be 700
        $m['<smtp-sent@example.invalid>'].Family | Should -Be 2;    $m['<smtp-sent@example.invalid>'].Code | Should -Be 200
        $m['203'].Kind | Should -Be 1;                              $m['203'].Family | Should -Be 7; $m['203'].Code | Should -Be 700
        foreach ($k in $m.Keys) { $m[$k].Sendings | Should -BeGreaterThan 0 -Because $k; $m[$k].Marks | Should -Not -BeNullOrEmpty -Because $k }
        $m['<ok@example.invalid>'].Sendings | Should -Be 1
        $m['<ok@example.invalid>'].Marks | Should -Be 0
    }

    It 'gives the copy of a schema-13 database the same results as the schema-15 database of the same logs' {
        $a = Read-Results (Copy-Storage $script:Source13 'migrated13b' @('--migrate')).Destination
        $b = Read-Results $script:Source15
        $a.Count | Should -Be $b.Count
        foreach ($k in $b.Keys) {
            $a[$k].Family | Should -Be $b[$k].Family -Because $k
            $a[$k].Code | Should -Be $b[$k].Code -Because $k
            $a[$k].Sendings | Should -Be $b[$k].Sendings -Because $k
            $a[$k].Marks | Should -Be $b[$k].Marks -Because $k
        }
    }

    It 'refuses a copy whose stored result differs from the one its events give: <Case>' -ForEach @(
        @{ Case = 'another code'; Sql = "UPDATE message_rollup SET result=599 WHERE identity='<ok@example.invalid>'" }
        @{ Case = 'another family'; Sql = "UPDATE message_rollup SET family=5 WHERE identity='<ok@example.invalid>'" }
        @{ Case = 'a mark that no event gives'; Sql = "UPDATE message_rollup SET marks=4 WHERE identity='<deferred@example.invalid>'" }
        @{ Case = 'another number of sendings'; Sql = "UPDATE message_rollup SET sendings=3 WHERE identity='<Mixed@example.invalid>'" }
        @{ Case = 'no result'; Sql = "UPDATE message_rollup SET family=NULL,result=NULL WHERE identity='<open@example.invalid>'" }
        @{ Case = 'the refused mail given another code'; Sql = "UPDATE message_rollup SET result=701 WHERE kind=1" }
    ) {
        $source = Join-Path $script:Work ('tampered-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.sqlite')
        Copy-Item -LiteralPath $script:Source15 -Destination $source
        $store = [ExchangeLogReport.Store]::new($source, $false, 'synthetic')
        try { $store.Exec($Sql); $store.Exec('PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;') } finally { $store.Dispose() }
        $r = Copy-Storage $source 'tampered' @()
        $r.Code | Should -Be 2
        $r.Json.error | Should -Match 'InvalidMessageResults|differs|failed'
        Test-Path -LiteralPath $r.Destination | Should -BeFalse
    }

    It 'copies a schema-15 database whose results are right' {
        $r = Copy-Storage $script:Source15 'plain15' @()
        $r.Code | Should -Be 0 -Because $r.Error
        $r.Json.verification.derivedRollups.validated | Should -BeTrue
    }
}
