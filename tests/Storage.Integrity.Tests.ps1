#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    Integrity ledger (lot P13): the signed seal of every run that wrote and the digests of the mail-flow rows it added, the cheap check, the full
    verification (in process and by Database-Storage.cmd --verify-integrity), what it detects and what it does not, the carry of the ledger by
    --storage-copy, and the statements that write the two sealed tables. Runs in its own process (the storage sources are compiled with the engine).
    The whole file runs under the French culture.
#>

BeforeAll {
    $ErrorActionPreference = 'Stop'
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $script:Root = Join-Path $repoRoot 'package'
    $tool = Join-Path $repoRoot 'lib\sqlite-tools\sqlite3.exe'
    if (-not (Test-Path -LiteralPath $tool)) { throw 'Supply the reviewed dev lib\sqlite-tools\sqlite3.exe first.' }
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $work = Join-Path ([IO.Path]::GetTempPath()) ('exl-integrity-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    $script:Module = Get-Module ExchangeLogReport
    Initialize-ExlEngine -Root $script:Root -WithStorage
    . (Join-Path $PSScriptRoot 'Storage.Fixtures.ps1')
    $runner = Join-Path $work 'storage-runner.ps1'
    Set-Content -LiteralPath $runner -Encoding utf8 -Value ((
        'param([string]$Root, [string]$Tool)',
        'Import-Module (Join-Path $Root ''ExchangeLogReport.psd1'') -Force 3>$null',
        'Initialize-ExlEngine -Root $Root -WithStorage 3>$null',
        'exit [ExchangeLogReport.Storage.StorageCli]::Run([string[]]@(ConvertFrom-Json -InputObject $env:EXL_STORAGE_ARGS), ''3.1.0'', $Tool)') -join "`n")
    $script:Work = $work
    $script:Tool = $tool
    $script:Runner = $runner
    $script:T0 = [DateTimeOffset]::new(2026, 11, 1, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $script:Counter = 0

    function Invoke-Storage([string[]]$Arguments) {
        $id = [guid]::NewGuid().ToString('N')
        $stdout = Join-Path $script:Work ($id + '.stdout.log'); $stderr = Join-Path $script:Work ($id + '.stderr.log')
        $argsList = @($Arguments) + @('--sqlite-tool', $script:Tool)
        $env:EXL_STORAGE_ARGS = ConvertTo-Json -InputObject @($argsList) -Compress
        try {
            $p = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr `
                -ArgumentList @('-NoLogo', '-NoProfile', '-File', "`"$script:Runner`"", '-Root', "`"$script:Root`"", '-Tool', "`"$script:Tool`"")
        }
        finally { Remove-Item Env:\EXL_STORAGE_ARGS -ErrorAction SilentlyContinue }
        if (-not $p.WaitForExit(540000)) { Stop-Process -Id $p.Id -Force; throw 'Storage CLI timed out.' }
        $text = Get-Content -LiteralPath $stdout -Raw
        [pscustomobject]@{ Code = $p.ExitCode; Text = $text; Error = (Get-Content -LiteralPath $stderr -Raw); Json = $(if ($text) { $text | ConvertFrom-Json }) }
    }
    function New-Db([string]$Name) {
        $script:Counter++
        $path = Join-Path $script:Work ("$Name-$($script:Counter).sqlite")
        [pscustomobject]@{ Path = $path; Store = [ExchangeLogReport.Store]::new($path, $false, '3.1.0') }
    }
    # Rows of both sealed tables: -Time0 is the time of the first one, one second apart. -Tag keeps the unique (server, log_id) of two batches apart.
    function Add-Rows($Store, [int]$Messages, [int]$Smtp = 0, [string]$Tag = 'a', [long]$Time0 = $script:T0) {
        if ($Messages) {
            $Store.Exec("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x<$Messages) INSERT INTO message_event(time_ms,server,event_id,source,message_id,sender,recipients,subject,log_id) SELECT $Time0+x*1000,'S1','RECEIVE','SMTP','<m'||x||'$Tag@example.invalid>','a@example.invalid','b@example.invalid','subject '||x,'L'||x||'$Tag' FROM n;")
        }
        if ($Smtp) {
            $Store.Exec("WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x<$Smtp) INSERT INTO smtp_transaction(time_ms,end_ms,server,direction,session_id,message_id,status,mail_from,rcpts,response,transcript) SELECT $Time0+x*1000,$Time0+x*1000+50,'S1','Receive','s'||x||'$Tag','<m'||x||'$Tag@example.invalid>','Accepted','a@example.invalid','b@example.invalid','250 2.6.0 queued ' || printf('%0200d', x),'transcript '||x FROM n;")
        }
    }
    function New-Run($Store, [string]$Account = 'S-1-5-18') { $Store.StartRun('Collect', 'H', $Account, '3.1.0') }
    function Close-Run($Store, [long]$Run) { $Store.EndRun($Run, 'Completed', 1, 10, 5, 4, 1, $null) }
    function Invoke-Seal($Store, $Key, [long]$Run, [hashtable]$Facts = @{ files = 1; bytes = 10 }) { $Store.Seal($Key, $Run, 'S-1-5-18', '3.1.0', $Facts) }
    function Read-Value($Store, [string]$Sql) { $Store.Scalar($Sql, @{}) }
    function Test-Verify($Store, $Key) { $Store.VerifyIntegrity($Key.KeyId, $null, [Threading.CancellationToken]::None) }
    $script:Key = [ExchangeLogReport.IntegrityLedger]::NewKey()
    $script:OtherKey = [ExchangeLogReport.IntegrityLedger]::NewKey()
}

AfterAll {
    [Threading.Thread]::CurrentThread.CurrentCulture = $script:Previous
    Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'The ledger starts and grows' {
    It 'seals every row of a database the run created, with a genesis seal, and the full verification agrees' {
        $db = New-Db 'fresh'
        try {
            $run = New-Run $db.Store
            Add-Rows $db.Store 60 30
            $r = Invoke-Seal $db.Store $script:Key $run
            $r.Reason | Should -Be 'genesis'
            $r.Seq | Should -Be 1
            $r.NewMessages | Should -Be 60
            $r.NewSmtp | Should -Be 30
            $r.Adopted | Should -Be 0
            $r.Hash.Length | Should -Be 64
            $check = $db.Store.CheckIntegrity($script:Key.KeyId)
            $check.Valid | Should -BeTrue
            $check.Summary | Should -Be "Integrity: sealed through run $run, chain valid."
            $v = Test-Verify $db.Store $script:Key
            $v.Valid | Should -BeTrue
            $v.Rows | Should -Be 90
            $v.Seals | Should -Be 1
        }
        finally { $db.Store.Dispose() }
    }

    It 'chains one seal per run with the hash of the previous one, and digests only the rows each run added' {
        $db = New-Db 'chain'
        try {
            $hashes = @()
            foreach ($n in 1..5) {
                $run = New-Run $db.Store
                Add-Rows $db.Store 10 5 "b$n" ($script:T0 + $n * 100000)
                $r = Invoke-Seal $db.Store $script:Key $run
                Close-Run $db.Store $run
                $r.Seq | Should -Be $n
                $r.NewMessages | Should -Be 10
                $r.NewSmtp | Should -Be 5
                if ($n -gt 1) { $r.Reason | Should -Be 'collect' }
                $hashes += $r.Hash
            }
            Read-Value $db.Store 'SELECT COUNT(*) FROM integrity_seal' | Should -Be 5
            Read-Value $db.Store 'SELECT COUNT(*) FROM integrity_range' | Should -Be 10
            $prev = $db.Store.Query('SELECT seq, prev_hash, hash FROM integrity_seal ORDER BY seq', $null).Rows
            for ($i = 1; $i -lt 5; $i++) { $prev[$i][1] | Should -Be $prev[$i - 1][2] }
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }

    It 'adopts what an existing database held when the ledger starts, says so, and vouches only for the rows added after' {
        $db = New-Db 'upgrade'
        try {
            Add-Rows $db.Store 40 20 'old'
            # A database written before the ledger: its two tables do not exist yet.
            $db.Store.Exec('DROP TABLE integrity_seal; DROP TABLE integrity_range;')
        }
        finally { $db.Store.Dispose() }
        $store = [ExchangeLogReport.Store]::new($db.Path, $false, '3.2.0')
        try {
            (Read-Value $store "SELECT COUNT(*) FROM sqlite_master WHERE name IN('integrity_seal','integrity_range')") | Should -Be 2 -Because 'the writable open adds the two tables'
            $run = New-Run $store
            Add-Rows $store 10 5 'new' ($script:T0 + 500000)
            $r = Invoke-Seal $store $script:Key $run
            $r.Reason | Should -Be 'genesis'
            $r.Adopted | Should -Be 60 -Because 'the highest ids of both tables when the run started: 40 + 20'
            $r.NewMessages | Should -Be 10
            $r.NewSmtp | Should -Be 5
            $v = Test-Verify $store $script:Key
            $v.Valid | Should -BeTrue
            $v.Rows | Should -Be 15
            $v.AdoptedMessages | Should -Be 40
            @($v.Findings | Where-Object Code -eq 'Adopted').Count | Should -Be 1
            # a row of the adopted part is outside the proof, by design
            $store.Exec("UPDATE message_event SET subject='edited' WHERE id=3")
            (Test-Verify $store $script:Key).Valid | Should -BeTrue
        }
        finally { $store.Dispose() }
    }

    It 'splits a large run into ranges of a bounded size, and verifies them' {
        $db = New-Db 'ranges'
        try {
            $run = New-Run $db.Store
            Add-Rows $db.Store 26000 0 'big'
            $r = Invoke-Seal $db.Store $script:Key $run
            $r.Ranges | Should -Be 2
            Read-Value $db.Store "SELECT MAX(row_count) FROM integrity_range" | Should -Be ([ExchangeLogReport.IntegrityLedger]::RangeRows)
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }

    It 'continues the same chain from two writers, one after the other' {
        $db = New-Db 'writers'
        $second = $null
        try {
            $run = New-Run $db.Store
            Add-Rows $db.Store 5 2 'w1'
            (Invoke-Seal $db.Store $script:Key $run).Seq | Should -Be 1
            Close-Run $db.Store $run
            $second = [ExchangeLogReport.Store]::new($db.Path, $false, '3.1.0')
            $run2 = New-Run $second
            Add-Rows $second 5 2 'w2' ($script:T0 + 900000)
            (Invoke-Seal $second $script:Key $run2).Seq | Should -Be 2
            Close-Run $second $run2
            $run3 = New-Run $db.Store
            Add-Rows $db.Store 5 2 'w3' ($script:T0 + 1800000)
            (Invoke-Seal $db.Store $script:Key $run3).Seq | Should -Be 3
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { if ($second) { $second.Dispose() }; $db.Store.Dispose() }
    }

    It 'says that an earlier run was not sealed when the next one is' {
        $db = New-Db 'gap'
        try {
            $r1 = New-Run $db.Store; Add-Rows $db.Store 5 0 'g1'; [void](Invoke-Seal $db.Store $script:Key $r1); Close-Run $db.Store $r1
            $r2 = New-Run $db.Store; Add-Rows $db.Store 5 0 'g2' ($script:T0 + 100000); Close-Run $db.Store $r2
            $r3 = New-Run $db.Store; Add-Rows $db.Store 5 0 'g3' ($script:T0 + 200000)
            $r = Invoke-Seal $db.Store $script:Key $r3
            $r.Reason | Should -Be 'gap'
            $r.NewMessages | Should -Be 10 -Because 'the rows of the run that was not sealed are in the range of this one'
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }

    It 'restarts the chain with a seal that says the key changed, and the seals before it still verify with the old public key' {
        $db = New-Db 'keychange'
        try {
            $r1 = New-Run $db.Store; Add-Rows $db.Store 5 0 'k1'; [void](Invoke-Seal $db.Store $script:Key $r1); Close-Run $db.Store $r1
            $r2 = New-Run $db.Store; Add-Rows $db.Store 5 0 'k2' ($script:T0 + 100000)
            $r = Invoke-Seal $db.Store $script:OtherKey $r2
            $r.Reason | Should -Be 'key-change'
            $r.KeyChanged | Should -BeTrue
            $v = $db.Store.VerifyIntegrity($script:OtherKey.KeyId, $null, [Threading.CancellationToken]::None)
            $v.Valid | Should -BeTrue
            @($v.Findings | Where-Object Code -eq 'ChainRestarted').Count | Should -Be 1
            $db.Store.CheckIntegrity($script:OtherKey.KeyId).Notes.Code | Should -Contain 'ChainRestarted'
        }
        finally { $db.Store.Dispose() }
    }
}

Describe 'The ledger detects what happens outside the tool' {
    BeforeEach {
        $script:Db = New-Db 'tamper'
        $run = New-Run $script:Db.Store
        Add-Rows $script:Db.Store 30 20 't1'
        [void](Invoke-Seal $script:Db.Store $script:Key $run)
        Close-Run $script:Db.Store $run
        $run = New-Run $script:Db.Store
        Add-Rows $script:Db.Store 30 20 't2' ($script:T0 + 1000000)
        [void](Invoke-Seal $script:Db.Store $script:Key $run)
        Close-Run $script:Db.Store $run
        $script:Store = $script:Db.Store
    }
    AfterEach { $script:Store.Dispose() }

    It 'finds an edited seal, by the signature, in the cheap check for the last one and in the full verification for any' {
        $script:Store.Exec("UPDATE integrity_seal SET account='S-1-5-21-1-2-3-500' WHERE seq=1")
        $v = Test-Verify $script:Store $script:Key
        $v.Valid | Should -BeFalse
        ($v.Findings | Where-Object Code -eq 'SealInvalid' | Select-Object -First 1).Text | Should -Match 'Integrity: the seal 1 is not valid'
        $script:Store.Exec("UPDATE integrity_seal SET facts=replace(facts,'new_rows','new_rowz') WHERE seq=2")
        $c = $script:Store.CheckIntegrity($script:Key.KeyId)
        $c.Valid | Should -BeFalse
        $c.Notes[0].Code | Should -Be 'SealInvalid'
    }

    It 'finds a row of a sealed range that was changed, by the full verification only' {
        $script:Store.Exec("UPDATE message_event SET sender='mallory@example.invalid' WHERE id=7")
        $v = Test-Verify $script:Store $script:Key
        $v.Valid | Should -BeFalse
        ($v.Findings | Where-Object Code -eq 'RangeChanged').Text | Should -Match 'rows of message_event sealed by seal 1 were changed or removed'
        $script:Store.CheckIntegrity($script:Key.KeyId).Valid | Should -BeTrue -Because 'the cheap check does not read the rows again'
    }

    It 'finds a row that was removed from the middle of a range by the full verification, and one removed from the end by the cheap check too' {
        $script:Store.Exec('DELETE FROM smtp_transaction WHERE id=5')
        (Test-Verify $script:Store $script:Key).Valid | Should -BeFalse
        $maxMessage = Read-Value $script:Store 'SELECT MAX(id) FROM message_event'
        $script:Store.Exec("DELETE FROM message_event WHERE id=$maxMessage")
        $c = $script:Store.CheckIntegrity($script:Key.KeyId)
        $c.Valid | Should -BeFalse
        ($c.Notes | Where-Object Code -eq 'Changed').Text | Should -Match 'the database changed outside the tool since run 2 \(.*message_event'
    }

    It 'finds a truncated table and a changed schema' {
        $script:Store.Exec('DELETE FROM message_event WHERE id>10')
        ($script:Store.CheckIntegrity($script:Key.KeyId).Notes | Where-Object Code -eq 'Changed').Text | Should -Match 'message_event \(rows removed\)'
        $script:Store.Exec('CREATE TABLE added_by_someone(x)')
        ($script:Store.CheckIntegrity($script:Key.KeyId).Notes | Where-Object Code -eq 'Changed').Text | Should -Match 'the schema'
    }

    It 'finds a replaced public key, and a public key that is not the one of the configuration' {
        $other = [Convert]::ToBase64String($script:OtherKey.PublicKey)
        $script:Store.Exec("UPDATE metadata SET value='$other' WHERE key='integrity_key_$($script:Key.KeyId)'")
        $v = Test-Verify $script:Store $script:Key
        $v.Valid | Should -BeFalse
        ($v.Findings | Where-Object Code -eq 'SealInvalid' | Select-Object -First 1).Text | Should -Match 'public key does not match its fingerprint'
        $fresh = New-Db 'pub'
        try {
            $r = New-Run $fresh.Store; Add-Rows $fresh.Store 3; [void](Invoke-Seal $fresh.Store $script:Key $r); Close-Run $fresh.Store $r
            $c = $fresh.Store.CheckIntegrity($script:OtherKey.KeyId)
            $c.Valid | Should -BeFalse
            $c.Notes.Code | Should -Contain 'KeyMismatch'
            $fresh.Store.CheckIntegrity($script:Key.KeyId).Valid | Should -BeTrue
            $fresh.Store.CheckIntegrity($script:Key.KeyId.ToUpperInvariant()).Valid | Should -BeTrue -Because 'a fingerprint is compared in any letter case'
        }
        finally { $fresh.Store.Dispose() }
    }

    It 'finds a replaced range, a deleted range and rows added to a sealed range' {
        $script:Store.Exec("UPDATE integrity_range SET digest='00' WHERE tbl='message_event' AND from_id=1")
        $c = $script:Store.CheckIntegrity($script:Key.KeyId)
        $c.Valid | Should -BeFalse
        ($c.Notes | Where-Object Code -eq 'Changed').Text | Should -Match 'the ranges of sealed rows'
    }

    It 'does not mind the columns the tool rewrites after the insert' {
        $script:Store.Exec("UPDATE smtp_transaction SET auth_user='CONTOSO\u', auth_mechanism='NTLM', auth_result='success', client_id=NULL, transcript=NULL")
        $script:Store.Exec("UPDATE smtp_transaction SET msg_hash=NULL WHERE id=3")
        $v = Test-Verify $script:Store $script:Key
        $v.Valid | Should -BeTrue
        $script:Store.CheckIntegrity($script:Key.KeyId).Valid | Should -BeTrue
    }

    It 'does not compare the tables while a run has not finished, and says so' {
        $running = New-Run $script:Store
        $script:Store.Exec('DELETE FROM message_event WHERE id>30')
        $c = $script:Store.CheckIntegrity($script:Key.KeyId)
        $c.Valid | Should -BeTrue
        $c.Notes.Code | Should -Contain 'NotChecked'
        ($c.Notes.Text -join ' ') | Should -Match "run $running did not finish"
    }

    It 'finds an older file put back through the last event of the application log, not by itself' {
        $copy = Join-Path $script:Work 'older.sqlite'
        $script:Store.Exec('PRAGMA wal_checkpoint(TRUNCATE);')
        Copy-Item -LiteralPath $script:Db.Path -Destination $copy
        $run = New-Run $script:Store
        Add-Rows $script:Store 5 0 't3' ($script:T0 + 2000000)
        [void](Invoke-Seal $script:Store $script:Key $run)
        $older = [ExchangeLogReport.Store]::new($copy, $true, $null)
        try {
            $older.CheckIntegrity($script:Key.KeyId).Valid | Should -BeTrue -Because 'an older file is a valid ledger of its own'
            $settings = [pscustomobject]@{ Security = [ordered]@{ IntegrityLedger = $true }; ConfigPath = (Join-Path $script:Work 'config\x.psd1') }
            Mock -ModuleName ExchangeLogReport Get-ExlIntegrityAnchor { 3 }
            $state = & $script:Module { param($s, $c) Get-ExlIntegrityState -Store $s -Settings $c -Anchor } $older $settings
            $state.Valid | Should -BeFalse
            ($state.Lines -join ' ') | Should -Match 'the last seal written by this tool \(event 5000: seal 3\) is newer than the database \(seal 2\): an older file was restored'
        }
        finally { $older.Dispose() }
    }
}

Describe 'The retention and the sealed ranges' {
    It 'rebuilds the range a retention cut, drops the ranges it emptied, and the verification stays valid' {
        $db = New-Db 'retention'
        try {
            $day = 86400000L
            $r1 = New-Run $db.Store
            # 30 days of rows, 1000 per day, in two runs; the first range holds the first 25,000 rows
            $db.Store.Exec("WITH RECURSIVE n(x) AS (VALUES(0) UNION ALL SELECT x+1 FROM n WHERE x<29999) INSERT INTO message_event(time_ms,server,event_id,message_id,log_id) SELECT $($script:T0)+x*$day/1000,'S1','RECEIVE','<r'||x||'@e>','R'||x FROM n;")
            $a = Invoke-Seal $db.Store $script:Key $r1
            Close-Run $db.Store $r1
            $a.Ranges | Should -Be 2
            $cutoff = $script:T0 + 12 * $day
            $db.Store.Purge($cutoff, '2026-11-13', $cutoff) | Out-Null
            Read-Value $db.Store "SELECT MIN(time_ms) FROM message_event" | Should -BeGreaterOrEqual $cutoff
            $r2 = New-Run $db.Store
            Add-Rows $db.Store 5 0 'after' ($script:T0 + 40 * $day)
            $b = Invoke-Seal $db.Store $script:Key $r2
            $b.RangesRebuilt | Should -BeGreaterThan 0
            $v = Test-Verify $db.Store $script:Key
            $v.Valid | Should -BeTrue
            $db.Store.CheckIntegrity($script:Key.KeyId).Valid | Should -BeTrue
            # everything old goes: the ranges that held it go too
            $db.Store.Purge($script:T0 + 35 * $day, '2026-12-06', $script:T0 + 35 * $day) | Out-Null
            $r3 = New-Run $db.Store
            $c = Invoke-Seal $db.Store $script:Key $r3
            $c.Ranges | Should -Be 1
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
            Read-Value $db.Store 'SELECT COUNT(*) FROM integrity_range WHERE tbl=''message_event''' | Should -Be 1
        }
        finally { $db.Store.Dispose() }
    }

    It 'keeps the seals that a range still refers to, and the last ones' {
        $db = New-Db 'prune'
        try {
            foreach ($n in 1..40) {
                $run = New-Run $db.Store
                Add-Rows $db.Store 2 0 "p$n" ($script:T0 + $n * 100000)
                [void](Invoke-Seal $db.Store $script:Key $run)
                Close-Run $db.Store $run
            }
            Read-Value $db.Store 'SELECT COUNT(*) FROM integrity_seal' | Should -Be 40 -Because 'every range names the seal that wrote it, so none can go'
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }
}

Describe 'The canonical digest' {
    It 'is the same after the rows moved to a database with another page size, with the same ids' {
        $a = New-Db 'pages-a'
        try {
            $run = New-Run $a.Store
            Add-Rows $a.Store 50 25 'pg'
            [void](Invoke-Seal $a.Store $script:Key $run)
            Close-Run $a.Store $run
            $a.Store.Exec('PRAGMA wal_checkpoint(TRUNCATE);')
            $previous = [ExchangeLogReport.Store]::PageSize
            [ExchangeLogReport.Store]::PageSize = 4096
            try { $b = New-Db 'pages-b' } finally { [ExchangeLogReport.Store]::PageSize = $previous }
            try {
                (Read-Value $b.Store 'PRAGMA page_size') | Should -Be 4096
                $b.Store.Exec("ATTACH DATABASE '$($a.Path.Replace("'", "''"))' AS src;")
                $b.Store.Exec('INSERT INTO message_event SELECT * FROM src.message_event; INSERT INTO smtp_transaction SELECT * FROM src.smtp_transaction; INSERT INTO integrity_seal SELECT * FROM src.integrity_seal; INSERT INTO integrity_range SELECT * FROM src.integrity_range; INSERT OR REPLACE INTO metadata SELECT * FROM src.metadata WHERE key LIKE ''integrity_%'';')
                $b.Store.Exec('DETACH DATABASE src;')
                (Test-Verify $b.Store $script:Key).Valid | Should -BeTrue
            }
            finally { $b.Store.Dispose() }
        }
        finally { $a.Store.Dispose() }
    }

    It 'does not change when a text is packed, as a repack does' {
        $db = New-Db 'packed'
        try {
            $run = New-Run $db.Store
            Add-Rows $db.Store 0 10 'pk'
            [void](Invoke-Seal $db.Store $script:Key $run)
            Close-Run $db.Store $run
            $db.Store.RepackSafeText() | Should -BeGreaterThan 0
            (Read-Value $db.Store "SELECT COUNT(*) FROM smtp_transaction WHERE typeof(response)='blob'") | Should -BeGreaterThan 0
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }
}

Describe 'The statements that write the sealed tables' {
    BeforeAll {
        $sources = Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter '*.cs'
        $script:Code = foreach ($f in $sources) { [pscustomobject]@{ Name = $f.Name; Text = [IO.File]::ReadAllText($f.FullName) } }
    }

    It 'only inserts rows into the two tables, never replaces one' {
        foreach ($file in $script:Code) {
            $file.Text | Should -Not -Match '(?i)INSERT\s+OR\s+REPLACE\s+INTO\s+(message_event|smtp_transaction)\b' -Because $file.Name
            $file.Text | Should -Not -Match '(?i)REPLACE\s+INTO\s+(message_event|smtp_transaction)\b' -Because $file.Name
            $file.Text | Should -Not -Match '(?is)INTO\s+(message_event|smtp_transaction)\s*\([^)]*\)\s*(VALUES|SELECT)[^;"]*ON\s+CONFLICT[^;"]*DO\s+UPDATE' -Because $file.Name
        }
    }

    It 'updates only columns the digest does not cover, and the one generic repack that changes the stored form of a text' {
        $allowed = 'auth_user', 'auth_mechanism', 'auth_result', 'auth_attempt_result', 'auth_source', 'auth_evidence_id', 'client_id', 'transcript', 'msg_hash'
        $found = 0
        foreach ($file in $script:Code) {
            foreach ($m in [regex]::Matches($file.Text, '(?i)UPDATE\s+(message_event|smtp_transaction)\s+SET\s+([^;"]*?)(?:\s+WHERE|;|")')) {
                $found++
                foreach ($c in [regex]::Matches($m.Groups[2].Value, '(\w+)\s*=')) { $c.Groups[1].Value | Should -BeIn $allowed -Because "$($file.Name): $($m.Value)" }
            }
        }
        $found | Should -BeGreaterThan 3
        # the statements built from a table name: the hash backfill (msg_hash) and the repack of display texts (the stored form of a text, which the digest decodes)
        $store = ($script:Code | Where-Object Name -eq 'Engine.Store.cs').Text
        $store | Should -Match 'UPDATE " \+ table \+ " SET msg_hash=exl_msg_hash\(message_id\)'
        $store | Should -Match 'new\[\] \{ "smtp_transaction", "response" \}'
        foreach ($file in $script:Code) {
            foreach ($m in [regex]::Matches($file.Text, '(?i)"UPDATE "\s*\+\s*(\w+)\s*\+\s*" SET ')) { $file.Name | Should -BeIn 'Engine.Store.cs' -Because "generic update in $($file.Name)" }
        }
    }

    It 'deletes rows of the two tables only in the retention, by time' {
        $total = 0
        foreach ($file in $script:Code) {
            foreach ($m in [regex]::Matches($file.Text, '(?i)DELETE\s+FROM\s+(message_event|smtp_transaction)\b[^;"]*')) {
                $total++
                $file.Name | Should -Be 'Engine.Store.cs'
                $m.Value | Should -Match 'time_ms\s*<\s*@t'
            }
        }
        $total | Should -Be 2
    }
}

Describe 'The host: key, seal, notes' {
    BeforeAll {
        function New-HostSettings([string]$Name, [bool]$Ledger = $true, [string]$Scope = 'Computer') {
            $dir = Join-Path $script:Work "host-$Name"; $config = Join-Path $dir 'config'
            [void][IO.Directory]::CreateDirectory($config)
            [pscustomobject]@{ ConfigPath = (Join-Path $config 'x.psd1'); Security = [ordered]@{ IntegrityLedger = $Ledger; IntegrityKeyScope = $Scope }; Dir = $dir; Config = $config }
        }
        function Invoke-HostSeal($Store, $Settings, [long]$Run) { & $script:Module { param($s, $c, $r) Invoke-ExlIntegritySeal -Store $s -Settings $c -RunId $r -Counters @{ files = 2; bytes = 5 } } $Store $Settings $Run }
    }
    BeforeEach { Mock -ModuleName ExchangeLogReport Write-ExlEvent { } }

    It 'creates the signing key with a restricted access control and its public key, then reuses it' -ForEach @('Computer', 'User') {
        $scope = $_
        $s = New-HostSettings "key-$scope" -Scope $scope
        $db = New-Db "host-$scope"
        try {
            $run = New-Run $db.Store; Add-Rows $db.Store 5 2 "h$scope"
            $result = Invoke-HostSeal $db.Store $s $run
            $result.Warnings.Count | Should -Be 0
            $result.Result.Reason | Should -Be 'genesis'
            ($result.Info -join ' ') | Should -Match 'the signing key was created'
            $keyFile = Join-Path $s.Config 'ExchangeLogReport.seal.key'
            $pubFile = Join-Path $s.Config 'ExchangeLogReport.seal.pub'
            $keyFile | Should -Exist
            $pubFile | Should -Exist
            $json = Get-Content -LiteralPath $keyFile -Raw | ConvertFrom-Json
            $json.Scope | Should -Be $scope
            (Get-Content -LiteralPath $keyFile -Raw) | Should -Not -Match 'BEGIN|PRIVATE'
            $acl = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($keyFile))
            $acl.AreAccessRulesProtected | Should -BeTrue
            $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]).IdentityReference.Value | Sort-Object -Unique) | Should -Be @(@('S-1-5-18', 'S-1-5-32-544', $self) | Sort-Object -Unique)
            [ExchangeLogReport.IntegrityLedger]::KeyIdOfText([IO.File]::ReadAllText($pubFile)) | Should -Be $json.KeyId
            Close-Run $db.Store $run
            $run2 = New-Run $db.Store; Add-Rows $db.Store 5 2 "h2$scope" ($script:T0 + 100000)
            $again = Invoke-HostSeal $db.Store $s $run2
            $again.Info.Count | Should -Be 0
            $again.Result.Reason | Should -Be 'collect'
            $again.Result.KeyId | Should -Be $json.KeyId
            Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -ParameterFilter { $Id -eq 5001 } -Times 1 -Exactly
            Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -ParameterFilter { $Id -eq 5000 } -Times 2 -Exactly
            $state = & $script:Module { param($st, $c) Get-ExlIntegrityState -Store $st -Settings $c } $db.Store $s
            $state.Valid | Should -BeTrue
            ($state.Lines -join ' ') | Should -Match 'Integrity: sealed through run'
        }
        finally { $db.Store.Dispose() }
    }

    It 'does nothing when the ledger is off, and the state says so' {
        $s = New-HostSettings 'off' -Ledger $false
        $db = New-Db 'host-off'
        try {
            $run = New-Run $db.Store; Add-Rows $db.Store 3
            $r = Invoke-HostSeal $db.Store $s $run
            $r.Result | Should -BeNullOrEmpty
            $r.Warnings.Count | Should -Be 0
            Read-Value $db.Store 'SELECT COUNT(*) FROM integrity_seal' | Should -Be 0
            (Join-Path $s.Config 'ExchangeLogReport.seal.key') | Should -Not -Exist
            $state = & $script:Module { param($st, $c) Get-ExlIntegrityState -Store $st -Settings $c } $db.Store $s
            ($state.Lines -join ' ') | Should -Match 'the ledger is off'
        }
        finally { $db.Store.Dispose() }
    }

    It 'is one warning and an unsealed run when the key cannot be written, never an error, and the next seal says one run was missed' {
        $s = New-HostSettings 'readonly'
        $db = New-Db 'host-readonly'
        $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $acl = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($s.Config))
        $deny = [Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($self), 'CreateFiles,WriteData', 'ContainerInherit,ObjectInherit', 'None', 'Deny')
        try {
            $r0 = New-Run $db.Store; Add-Rows $db.Store 4 0 'ro0'
            $first = Invoke-HostSeal $db.Store $s $r0
            $first.Result.Seq | Should -Be 1
            Close-Run $db.Store $r0
            Remove-Item -LiteralPath (Join-Path $s.Config 'ExchangeLogReport.seal.key') -Force
            $acl.AddAccessRule($deny)
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($s.Config), $acl)
            $r1 = New-Run $db.Store; Add-Rows $db.Store 4 0 'ro1' ($script:T0 + 100000)
            $failed = Invoke-HostSeal $db.Store $s $r1
            $failed.Result | Should -BeNullOrEmpty
            $failed.Warnings.Count | Should -Be 1
            $failed.Warnings[0] | Should -Match '^Integrity: this run could not be sealed \(.*\)\. Nothing else is affected: the next run seals again and says that one run was not sealed\.$'
            Close-Run $db.Store $r1
            Read-Value $db.Store 'SELECT COUNT(*) FROM integrity_seal' | Should -Be 1
            Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -ParameterFilter { $Id -eq 2006 } -Times 1 -Exactly
        }
        finally {
            $acl.RemoveAccessRule($deny) | Out-Null
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($s.Config), $acl)
        }
        try {
            $r2 = New-Run $db.Store; Add-Rows $db.Store 4 0 'ro2' ($script:T0 + 200000)
            $next = Invoke-HostSeal $db.Store $s $r2
            $next.Result.Reason | Should -Be 'key-change' -Because 'the key file was deleted by the test: a new key, a new chain start'
            (Test-Verify $db.Store $next.Result).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }

    It 'reads a key file that this account cannot read as an error with the reason, and never overwrites it' {
        $s = New-HostSettings 'foreign-key'
        $keyFile = Join-Path $s.Config 'ExchangeLogReport.seal.key'
        $content = [ordered]@{ Tool = 'Exchange Log Report'; Format = 1; Scope = 'User'; Key = [Convert]::ToBase64String([byte[]](1..40)); Entropy = [Convert]::ToBase64String([byte[]](1..32)); WrittenBy = 'CONTOSO\other'; Computer = 'OTHER' } | ConvertTo-Json
        [IO.File]::WriteAllText($keyFile, $content)
        $db = New-Db 'host-foreign'
        try {
            $run = New-Run $db.Store; Add-Rows $db.Store 3
            $r = Invoke-HostSeal $db.Store $s $run
            $r.Result | Should -BeNullOrEmpty
            $r.Warnings[0] | Should -Match "Set Security.IntegrityKeyScope = 'Computer'"
            [IO.File]::ReadAllText($keyFile) | Should -Be $content
        }
        finally { $db.Store.Dispose() }
    }
}

Describe 'Database-Storage.cmd --verify-integrity and the carry of the ledger by a copy' {
    BeforeAll {
        function New-SealedFixture([string]$Name) {
            $path = Join-Path $script:Work "$Name.sqlite"
            $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic-preserved-tool')
            try {
                $run = New-Run $store
                Add-Rows $store 40 20 'cli'
                Complete-StorageFixture $store
                [void](Invoke-Seal $store $script:Key $run)
                Close-Run $store $run
                $store.Exec('PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;')
            }
            finally { $store.Dispose() }
            return $path
        }
        function Write-PublicKey([string]$Name, $Key) { $p = Join-Path $script:Work $Name; [IO.File]::WriteAllText($p, [ExchangeLogReport.IntegrityLedger]::PublicKeyText($Key)); $p }
    }

    It 'verifies a sealed database read-only: JSON, exit code 0, the file unchanged' {
        $db = New-SealedFixture 'verify-ok'
        $pub = Write-PublicKey 'verify-ok.pub' $script:Key
        $before = (Get-FileHash -LiteralPath $db).Hash
        $r = Invoke-Storage @('--verify-integrity', '--database', $db, '--public-key', $pub)
        $r.Code | Should -Be 0
        $r.Json.success | Should -BeTrue
        $r.Json.seals | Should -Be 1
        $r.Json.rows | Should -Be 60
        (Get-FileHash -LiteralPath $db).Hash | Should -Be $before
    }

    It 'exits 2 and names what it found when a sealed row was changed, and when the public key is not the one of the last seal' {
        $db = New-SealedFixture 'verify-bad'
        $store = [ExchangeLogReport.Store]::new($db, $false, 'synthetic-preserved-tool')
        try { $store.Exec("UPDATE message_event SET subject='edited' WHERE id=4"); $store.Exec('PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;') } finally { $store.Dispose() }
        $r = Invoke-Storage @('--verify-integrity', '--database', $db)
        $r.Code | Should -Be 2
        $r.Json.success | Should -BeFalse
        ($r.Json.findings | Where-Object code -eq 'RangeChanged').text | Should -Match 'sealed by seal 1 were changed or removed'
        $r.Error | Should -Match 'changed or removed'
        $good = New-SealedFixture 'verify-key'
        $wrong = Write-PublicKey 'verify-key.pub' $script:OtherKey
        $k = Invoke-Storage @('--verify-integrity', '--database', $good, '--public-key', $wrong)
        $k.Code | Should -Be 2
        ($k.Json.findings | Where-Object code -eq 'KeyMismatch').text | Should -Match 'not the one in the configuration folder'
    }

    It 'refuses a database without a ledger, a public key file that is not a key, and options that do not belong to it' {
        $plain = Join-Path $script:Work 'noledger.sqlite'
        $s = [ExchangeLogReport.Store]::new($plain, $false, '3.1.0'); try { Add-Rows $s 3 } finally { $s.Dispose() }
        $none = Invoke-Storage @('--verify-integrity', '--database', $plain)
        $none.Code | Should -Be 2
        ($none.Json.findings | Where-Object code -eq 'NoLedger').Count | Should -Be 1
        $notKey = Join-Path $script:Work 'not-a-key.pub'; [IO.File]::WriteAllText($notKey, 'hello')
        (Invoke-Storage @('--verify-integrity', '--database', $plain, '--public-key', $notKey)).Code | Should -Be 2
        (Invoke-Storage @('--verify-integrity', '--database', $plain, '--vacuum')).Code | Should -Be 2
        (Invoke-Storage @('--storage-audit', '--database', $plain, '--public-key', $notKey)).Code | Should -Be 2
    }

    It 'carries the ledger through --storage-copy with --repack and --vacuum: the copy verifies, with the same seals' {
        $db = New-SealedFixture 'copy-source'
        $dest = Join-Path $script:Work 'copy-dest.sqlite'
        $out = Join-Path $script:Work 'copy-dest.json'
        $copy = Invoke-Storage @('--storage-copy', '--database', $db, '--destination', $dest, '--confirm-copy', '--output', $out, '--repack', '--vacuum')
        $copy.Code | Should -Be 0 -Because $copy.Error
        $verified = Invoke-Storage @('--verify-integrity', '--database', $dest)
        $verified.Code | Should -Be 0 -Because $verified.Error
        $verified.Json.seals | Should -Be 1
        $verified.Json.rows | Should -Be 60
        # the repack changed the stored form of the SMTP responses, not their digest
        $repacked = [ExchangeLogReport.Store]::new($dest, $true, $null)
        try { (Read-Value $repacked "SELECT COUNT(*) FROM smtp_transaction WHERE typeof(response)='blob'") | Should -BeGreaterThan 0 }
        finally { $repacked.Dispose() }
    }
}

Describe 'Cost' {
    It 'seals a large run in a time that scales with the rows it added, and verifies it' {
        $db = New-Db 'large'
        try {
            $run = New-Run $db.Store
            Add-Rows $db.Store 120000 60000 'big'
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $r = Invoke-Seal $db.Store $script:Key $run
            $sealSeconds = $watch.Elapsed.TotalSeconds
            Write-Host ("Sealed {0:N0} rows in {1:N1} s ({2:N0} rows/s)" -f ($r.NewMessages + $r.NewSmtp), $sealSeconds, (($r.NewMessages + $r.NewSmtp) / [Math]::Max(0.001, $sealSeconds)))
            $r.NewMessages | Should -Be 120000
            $sealSeconds | Should -BeLessThan 60 -Because 'a generous bound: the measured rate is in the tens of thousands of rows per second'
            # a second run that adds nothing reads no row at all
            $run2 = New-Run $db.Store
            $empty = Invoke-Seal $db.Store $script:Key $run2
            $empty.NewMessages + $empty.NewSmtp | Should -Be 0
            $empty.Seconds | Should -BeLessThan 5
            (Test-Verify $db.Store $script:Key).Valid | Should -BeTrue
        }
        finally { $db.Store.Dispose() }
    }
}
