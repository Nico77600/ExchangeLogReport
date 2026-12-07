#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
# The same log lines give the same stored facts: two collections of the same synthetic logs into new databases, a collection of the same
# lines split over two runs (the second one reads the lines appended since the first), and two collections that apply the files in opposite
# orders, hold the same content in every table. Row ids are not compared: each reference to a row is replaced by the content of that row, and
# each dictionary code by its text. What a collection stores with its own clock is listed in $script:Excluded and $script:Canon with the reason, and
# what depends on the write times of the files in $script:OrderCanon. The synthetic logs hold events of one message at the same millisecond in
# different files (a SEND and a DELIVER, a RECEIVE and a SUBMIT, two DELIVER of different recipients, a FAIL and a DEFER): two collections that
# apply the files in opposite orders (one parse thread, the write times of the files set) store the same event path, recipients and result
# context, and so does a collection whose last commit holds no message but moves the end of the logs.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:Work = Join-Path $TestDrive 'determinism'
    $script:Servers = 'DET01', 'DET02', 'DET03'

    # Whole tables left out, with the reason.
    $script:Excluded = [ordered]@{
        run                  = 'one row per collection, with the start and end times of that run'
        session_step         = 'one row per session and commit: a commit is cut every 30 seconds of the clock, so the steps of a session whose files land in two commits depend on where the cut falls (compared on the interleaved session alone, whose files land in one commit)'
        message_rollup_value = 'dictionary of the status, direction, server and event texts: it also keeps the texts of states held between two commits'
        smtp_client_value    = 'dictionary: compared through the decoded codes of smtp_client_hour'
        source_fields        = 'dictionary: compared through source_file'
        queue_metric         = 'dictionary: compared through the decoded codes of the queue statistics'
        perf_instance        = 'dictionary: compared through the decoded codes of the performance statistics'
    }
    $fragment = { param([string]$Column) "(SELECT f.server||'|'||f.direction||'|'||f.role||'|'||f.source_key||'|'||f.session_id||'|'||f.first_offset||'|'||COALESCE(f.origin_first_ms,f.first_ms)||'|'||f.part FROM smtp_auth_fragment f WHERE f.id=t.$Column)" }
    $client = "(SELECT c.server||'|'||c.direction||'|'||c.role||'|'||COALESCE(c.connector,'')||'|'||COALESCE(c.remote_host,'')||'|'||COALESCE(c.helo,'')||'|'||COALESCE(c.account,'') FROM smtp_client c WHERE c.id=t.client_id)"
    $transaction = { param([string]$Id) "(SELECT x.server||'|'||x.direction||'|'||x.session_id||'|'||x.time_ms FROM smtp_transaction x WHERE x.id=$Id)" }
    $clientValue = { param([string]$Column) "(SELECT v.text FROM smtp_client_value v WHERE v.id=t.$Column)" }
    $rollupValue = { param([string]$Column) "(SELECT v.text FROM message_rollup_value v WHERE v.id=t.$Column)" }
    $perf = @{ Map = @{ instance = 'COALESCE((SELECT i.name FROM perf_instance i WHERE i.id=t.instance),t.instance)' } }
    $queue = @{ Map = @{ metric = '(SELECT q.name FROM queue_metric q WHERE q.id=t.metric)' } }
    # The timeline of a session: one row per session and commit, each holding the steps of the files applied in it. The steps of every commit of the session are put
    # together and in the order of their time (then source, request and action), with the log file of each step named by its path: the row of a commit is not content.
    function Read-Steps($Rows, [string]$Path) {
        $files = @{}
        foreach ($file in Read-Rows $Path 'SELECT id,path FROM source_file') { $files[[long]$file[0]] = [string]$file[1] }
        $bySession = [Collections.Generic.SortedDictionary[string, Collections.Generic.List[string[]]]]::new([StringComparer]::Ordinal)
        foreach ($row in $Rows) {
            $cell = [string]$row[1]
            $bytes = if ($cell.StartsWith('x')) { [Convert]::FromHexString($cell.Substring(1)) } else { [Text.Encoding]::UTF8.GetBytes($cell) }
            $json = if ($bytes.Length -gt 0 -and $bytes[0] -eq 1) {
                $packed = [IO.MemoryStream]::new($bytes, 1, $bytes.Length - 1)
                $deflate = [IO.Compression.DeflateStream]::new($packed, [IO.Compression.CompressionMode]::Decompress)
                try { $reader = [IO.StreamReader]::new($deflate, [Text.Encoding]::UTF8); $reader.ReadToEnd() } finally { $deflate.Dispose() }
            } else { [Text.Encoding]::UTF8.GetString($bytes) }
            $document = [Text.Json.JsonDocument]::Parse($json)
            try {
                foreach ($step in $document.RootElement.EnumerateArray()) {
                    $cells = @(foreach ($item in $step.EnumerateArray()) { if ($item.ValueKind -eq 'Null') { '<null>' } else { $item.ToString() } })
                    $cells[14] = if ($files.ContainsKey([long]$cells[14])) { $files[[long]$cells[14]] } else { 'file ' + $cells[14] }
                    if (-not $bySession.ContainsKey([string]$row[0])) { $bySession[[string]$row[0]] = [Collections.Generic.List[string[]]]::new() }
                    $bySession[[string]$row[0]].Add([string[]]$cells)
                }
            } finally { $document.Dispose() }
        }
        foreach ($steps in $bySession.Values) {
            $steps.Sort({ param($a, $b) $c = [long]$a[0] - [long]$b[0]; if ($c -ne 0) { return [Math]::Sign($c) }; $c = [string]::CompareOrdinal(($a[12] + $a[11] + $a[4]), ($b[12] + $b[11] + $b[4])); if ($c -ne 0) { return $c }; [string]::CompareOrdinal(($a -join '|'), ($b -join '|')) })
        }
        return $bySession
    }
    $stepText = {
        param($Rows, [string]$Path)
        $sessions = Read-Steps $Rows $Path
        foreach ($key in $sessions.Keys) { , @($key, (($sessions[$key] | ForEach-Object { $_ -join '|' }) -join "`n")) }
    }
    # Per table: Drop (columns left out), Map (column -> expression on the row t), Lists (comma lists compared as sets), Sql (the whole statement), Post (what makes the rows of the
    # statement the content: a script block of the rows and the database).
    $script:Canon = @{
        access_event       = @{ Drop = @('id') }
        message_event      = @{ Drop = @('id') }
        # updated_ms is the clock of the commit.
        client_session     = @{ Drop = @('id', 'updated_ms') }
        # An SMTP-only row is named by the row id of its transaction: replaced by the transaction.
        message_rollup     = @{
            Drop = @('id')
            Map  = @{
                identity  = "CASE WHEN t.kind=1 THEN COALESCE($(& $transaction 'CAST(t.identity AS INTEGER)'),t.identity) ELSE t.identity END"
                status    = & $rollupValue 'status'; direction = & $rollupValue 'direction'; servers = & $rollupValue 'servers'; events = & $rollupValue 'events'
            }
        }
        smtp_client        = @{ Drop = @('id') }
        smtp_client_hour   = @{ Map = @{
                client_id = $client; min_id = & $transaction 't.min_id'
                status = & $clientValue 'status'; tls = & $clientValue 'tls'; mechanism = & $clientValue 'mechanism'; result = & $clientValue 'result'; attempt = & $clientValue 'attempt'; source = & $clientValue 'source'
            } }
        smtp_transaction   = @{ Drop = @('id'); Map = @{ client_id = $client; auth_fragment_id = & $fragment 'auth_fragment_id'; auth_evidence_id = & $fragment 'auth_evidence_id' } }
        smtp_auth_fragment = @{ Drop = @('id'); Map = @{ source_file_id = '(SELECT s.path FROM source_file s WHERE s.id=t.source_file_id)' } }
        source_file        = @{ Drop = @('id', 'updated_ms'); Map = @{ fields_id = '(SELECT s.text FROM source_fields s WHERE s.id=t.fields_id)' } }
        perf_detail_hour   = $perf; perf_minute = $perf; perf_stat_day = $perf; perf_stat_hour = $perf
        queue_stat_5m      = $queue; queue_stat_hour = $queue
        # The steps of the timeline of a session, with the file of each step by its path.
        session_step       = @{ Sql = 'SELECT (SELECT c.skey||''|''||c.start_ms FROM client_session c WHERE c.id=t.session_id),t.data FROM session_step t'; Post = $stepText }
        # The noise lines of every run, summed: a collection split over two runs has two run ids.
        noise              = @{ Sql = 'SELECT server,kind,reason,SUM(lines) FROM noise GROUP BY server,kind,reason' }
        # The first collection of a feature is stamped with the clock.
        metadata           = @{ Sql = "SELECT key,value FROM metadata WHERE key NOT IN('smtp_connections_since_ms','tls_detail_since_ms','custom_data_since_ms','identity_evidence_scan')" }
    }
    # Between collections that apply the files in opposite orders: the write times the order is made of.
    $script:OrderCanon = @{ source_file = @{ last_write_ms = '0' } }

    function Read-Rows([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadOnly;Pooling=False")
        try {
            $db.Open()
            $c = $db.CreateCommand(); $c.CommandText = $Sql
            $r = $c.ExecuteReader()
            try {
                while ($r.Read()) {
                    $cells = for ($i = 0; $i -lt $r.FieldCount; $i++) {
                        if ($r.IsDBNull($i)) { '<null>' }
                        else { $v = $r.GetValue($i); if ($v -is [byte[]]) { 'x' + [Convert]::ToHexString($v) } else { [Convert]::ToString($v, $script:Inv) } }
                    }
                    , @($cells)
                }
            } finally { $r.Dispose() }
        } finally { $db.Dispose() }
    }

    # Every compared table of a database: table name -> the canonical rows, one text per row, sorted (ordinal).
    function Get-TableContent([string]$Path, [hashtable]$Override = @{}, [string[]]$Without = @(), [string[]]$Include = @()) {
        $result = [ordered]@{}
        $tables = @(Read-Rows $Path "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name" | ForEach-Object { $_[0] })
        foreach ($table in $tables) {
            if (($script:Excluded.Contains($table) -and $table -notin $Include) -or $table -in $Without) { continue }
            $spec = if ($script:Canon.ContainsKey($table)) { $script:Canon[$table] } else { @{} }
            $lists = @()
            if ($spec.ContainsKey('Sql')) { $sql = $spec.Sql }
            else {
                $columns = @(Read-Rows $Path "SELECT name FROM pragma_table_info('$table') ORDER BY cid" | ForEach-Object { $_[0] } | Where-Object { -not ($spec.ContainsKey('Drop') -and $_ -in $spec.Drop) })
                $expressions = foreach ($column in $columns) {
                    if ($Override.ContainsKey($table) -and $Override[$table].ContainsKey($column)) { $Override[$table][$column] }
                    elseif ($spec.ContainsKey('Map') -and $spec.Map.ContainsKey($column)) { $spec.Map[$column] } else { "t.`"$column`"" }
                }
                if ($spec.ContainsKey('Lists')) { $lists = @(for ($i = 0; $i -lt $columns.Count; $i++) { if ($columns[$i] -in $spec.Lists) { $i } }) }
                $sql = "SELECT $($expressions -join ',') FROM `"$table`" t"
            }
            $rows = [Collections.Generic.List[string]]::new()
            $read = @(Read-Rows $Path $sql)
            if ($spec.ContainsKey('Post')) { $read = @(& $spec.Post $read $Path) }
            foreach ($row in $read) {
                foreach ($i in $lists) { [string[]]$parts = $row[$i] -split ','; [Array]::Sort($parts, [StringComparer]::Ordinal); $row[$i] = $parts -join ',' }
                $rows.Add($row -join [char]0x1F)
            }
            $rows.Sort([StringComparer]::Ordinal)
            $result[$table] = $rows
        }
        return $result
    }

    # The rows only in A and only in B (a few of each), for each table whose content differs.
    function Compare-Content($A, $B) {
        $names = @($A.Keys) + @($B.Keys | Where-Object { -not $A.Contains($_) }) | Sort-Object -Unique
        foreach ($table in $names) {
            $left = [Collections.Generic.List[string]]::new(); if ($A.Contains($table)) { $left = $A[$table] }
            $right = [Collections.Generic.List[string]]::new(); if ($B.Contains($table)) { $right = $B[$table] }
            if ($left.Count -eq $right.Count -and [Linq.Enumerable]::SequenceEqual([string[]]$left, [string[]]$right)) { continue }
            $count = [Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
            foreach ($r in $left) { $n = 0; [void]$count.TryGetValue($r, [ref]$n); $count[$r] = $n + 1 }
            $onlyB = [Collections.Generic.List[string]]::new()
            foreach ($r in $right) { $n = 0; if ($count.TryGetValue($r, [ref]$n) -and $n -gt 0) { $count[$r] = $n - 1 } else { $onlyB.Add($r) } }
            $onlyA = @($count.GetEnumerator() | Where-Object Value -gt 0 | ForEach-Object Key)
            $show = { param($r) $t = $r.Replace([string][char]0x1F, ' | '); if ($t.Length -gt 300) { $t.Substring(0, 300) + '...' } else { $t } }
            "$table ($($left.Count) / $($right.Count) rows): $(@($onlyA).Count) only in the first, $($onlyB.Count) only in the second" +
                (@($onlyA | Select-Object -First 3 | ForEach-Object { "`n  - " + (& $show $_) }) -join '') + (@($onlyB | Select-Object -First 3 | ForEach-Object { "`n  + " + (& $show $_) }) -join '')
        }
    }

    function New-Settings([string]$Name, [string]$Logs, [int]$Parallelism = 0) {
        $quote = { param([string]$Value) "'" + $Value.Replace("'", "''") + "'" }
        $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1')
        $noise = foreach ($entry in $defaults.Noise.GetEnumerator() | Sort-Object Key) { "$($entry.Key) = @($((@($entry.Value | ForEach-Object { & $quote ([string]$_) })) -join ','))" }
        $servers = foreach ($s in $script:Servers) { "@{ Name = '$s'; Role = 'Mailbox'; ExchangePath = $(& $quote (Join-Path $Logs "$s\Exchange")); IisLogPath = $(& $quote (Join-Path $Logs "$s\inetpub\logs\LogFiles")) }" }
        $config = Join-Path $script:Work "$Name.config.psd1"
        [IO.File]::WriteAllText($config, @"
@{
    Servers = @($($servers -join ','))
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0; Parallelism = $Parallelism }
    Storage = @{ DatabasePath = $(& $quote (Join-Path $script:Work "$Name.sqlite")) }
    Report = @{ OutputPath = $(& $quote (Join-Path $script:Work "$Name-reports")); Formats = @('Csv') }
    Logging = @{ Path = $(& $quote (Join-Path $script:Work "$Name-logging")) }
    Mail = @{ Enabled = `$false }
}
"@, [Text.UTF8Encoding]::new($false))
        return Import-ExlConfiguration -Path $config -Root $script:Root
    }

    function Invoke-Collect([string]$Name, [string]$Logs, [int]$Parallelism = 0, [switch]$NoVerify) {
        $settings = New-Settings $Name $Logs $Parallelism
        $store = Open-ExlStore -Settings $settings
        try {
            $run = $store.StartRun('Collect', 'DET', 'DET', '3.3.0')
            $result = Invoke-ExlCollection -Store $store -Settings $settings -RunId $run 6>$null
            if ($result.Errors -or $result.Unreachable.Count) { throw "The synthetic collection $Name did not complete." }
            $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
            if (-not $NoVerify -and -not $store.VerifyServeRollups().Verified) { throw "The rollups of $Name are not exact." }
        } finally { $store.Dispose() }
        return (Join-Path $script:Work "$Name.sqlite")
    }

    # The folders of the generated logs without their files: the sources of a collection exist, and hold nothing.
    function New-EmptyTree([string]$From, [string]$To) {
        foreach ($folder in Get-ChildItem -LiteralPath $From -Recurse -Directory) { [void][IO.Directory]::CreateDirectory((Join-Path $To $folder.FullName.Substring($From.Length).TrimStart('\'))) }
    }
    # True when the rollups of the database are exact (the verification of the engine), else the reason it gives.
    function Get-Exactness([string]$Name, [string]$Logs) {
        $store = Open-ExlStore -Settings (New-Settings $Name $Logs 1)
        try { return [bool]$store.VerifyServeRollups().Verified } catch { return $_.Exception.Message } finally { $store.Dispose() }
    }

    # Copies the logs of From into To up to the first line of each file that starts at Cut or later (all of it without Cut), appending to the files
    # already there: the lines Exchange writes between two collections. The files get the times of the copy, as a log that grows does (an SMTP log
    # whose creation is later than the last write time the collection saw is read again as a new file).
    function Copy-Lines([string]$From, [string]$To, [Nullable[datetime]]$Cut, [datetime]$End) {
        $prefixes = @()
        if ($Cut) { for ($h = [datetime]$Cut; $h -lt $End.AddHours(1); $h = $h.AddHours(1)) { $prefixes += "`n" + $h.ToString('yyyy-MM-ddTHH', $script:Inv); $prefixes += "`n" + $h.ToString('yyyy-MM-dd HH', $script:Inv) } }
        foreach ($file in Get-ChildItem -LiteralPath $From -Recurse -File) {
            $target = Join-Path $To $file.FullName.Substring($From.Length).TrimStart('\')
            $bytes = [IO.File]::ReadAllBytes($file.FullName)
            $n = $bytes.Length
            if ($prefixes) {
                $text = [Text.Encoding]::Latin1.GetString($bytes)
                foreach ($p in $prefixes) { $at = $text.IndexOf($p, [StringComparison]::Ordinal); if ($at -ge 0 -and $at + 1 -lt $n) { $n = $at + 1 } }
            }
            $have = if (Test-Path -LiteralPath $target) { (Get-Item -LiteralPath $target).Length } else { 0 }
            if ($have -gt $n) { throw "$target is longer than the lines to copy." }
            [void][IO.Directory]::CreateDirectory((Split-Path $target))
            $stream = [IO.File]::Open($target, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            try { $stream.Write($bytes, $have, $n - $have) } finally { $stream.Dispose() }
        }
    }

    # Gives the files of a folder write times in the order of their paths (ordinal), or in the opposite order: with one parse thread the files are applied
    # oldest first, so the two orders apply them in opposite orders. Every file is idle (older than the idle time of an SMTP session).
    function Set-ApplyOrder([string]$Folder, [bool]$Reverse) {
        $paths = [string[]]@(Get-ChildItem -LiteralPath $Folder -Recurse -File | ForEach-Object FullName)
        [Array]::Sort($paths, [StringComparer]::Ordinal)
        $first = [datetime]::UtcNow.AddHours(-6)
        for ($i = 0; $i -lt $paths.Count; $i++) {
            $rank = if ($Reverse) { $paths.Count - 1 - $i } else { $i }
            [IO.File]::SetLastWriteTimeUtc($paths[$i], $first.AddSeconds(2 * $rank))
        }
    }

    # Requests that belong to one session of a user, logged by two servers at the same millisecond as one request of that session, with other texts,
    # clients and results (and the line of the back end that goes with one of them): what a session and a day keep of them must not depend on which
    # file is applied first. The lines are copies of an Execute request of the logs, in files of their own.
    function Add-TieRequests([string]$Generated) {
        $bom = [Text.UTF8Encoding]::new($true)
        $proxy = Join-Path $Generated 'DET01\Exchange\Logging\HttpProxy\Mapi'
        $base = $null
        foreach ($file in Get-ChildItem -LiteralPath $proxy -Filter '*.LOG' | Sort-Object Name) {
            $lines = [IO.File]::ReadAllLines($file.FullName)
            $header = @($lines | Where-Object { $_.StartsWith('#Fields:', [StringComparison]::Ordinal) })[0]
            $names = $header.Substring(8).Trim().Split(',')
            foreach ($line in $lines) {
                if ($line.StartsWith('#', [StringComparison]::Ordinal) -or $line.StartsWith('DateTime,', [StringComparison]::Ordinal)) { continue }
                $cells = $line.Split(',')
                if ($cells.Count -ne $names.Count) { continue }
                if ($cells[[array]::IndexOf($names, 'AuthenticatedUser')] -like 'CONTOSO\user*' -and $cells[[array]::IndexOf($names, 'HttpStatus')] -eq '200' -and $cells[[array]::IndexOf($names, 'ClientRequestId')] -like '*;RT:Execute;*') {
                    $base = @{ File = $file; Lines = $lines; Names = $names; Cells = $cells }
                    break
                }
            }
            if ($base) { break }
        }
        if (-not $base) { throw 'No request of a user to copy in the MAPI logs.' }
        $column = { param($n) [array]::IndexOf($base.Names, $n) }
        $requestId = $base.Cells[(& $column 'RequestId')]
        $time = $base.Cells[(& $column 'DateTime')]
        $head = @($base.Lines | Select-Object -First ([array]::IndexOf($base.Lines, @($base.Lines | Where-Object { $_.StartsWith('#Fields:', [StringComparison]::Ordinal) })[0]) + 1))
        $clone = {
            param([string]$Server, [string]$Agent, [string]$Status)
            $cells = $base.Cells.Clone()
            $cells[(& $column 'RequestId')] = [guid]::NewGuid().ToString()
            $cells[(& $column 'UserAgent')] = $Agent
            $cells[(& $column 'ServerHostName')] = $Server
            $cells[(& $column 'HttpStatus')] = $Status
            $cells[(& $column 'BackEndStatus')] = $Status
            , $cells
        }
        $first = & $clone 'DET01' 'ZZ tie agent' '500'
        $second = & $clone 'DET02' 'AA tie agent' '503'
        $name = $base.File.Name -replace '-1\.LOG$', '-2.LOG'
        [IO.File]::WriteAllLines((Join-Path $base.File.DirectoryName $name), @($head) + @($first -join ','), $bom)
        $other = Join-Path $Generated 'DET02\Exchange\Logging\HttpProxy\Mapi'
        [void][IO.Directory]::CreateDirectory($other)
        [IO.File]::WriteAllLines((Join-Path $other $name), @($head) + @($second -join ','), $bom)
        # The line of the back end of the same request: its time is that of the front end, and it failed.
        $mapi = Join-Path $Generated 'DET01\Exchange\Logging\MapiHttp\Mailbox'
        $backFile = Join-Path $mapi ($base.File.Name -replace '^HttpProxy_', 'MapiHttp_')
        $backLines = [IO.File]::ReadAllLines($backFile)
        $backHeader = @($backLines | Where-Object { $_.StartsWith('#Fields:', [StringComparison]::Ordinal) })[0]
        $backNames = $backHeader.Substring(8).Trim().Split(',')
        $backCells = $null
        foreach ($line in $backLines) {
            if ($line.StartsWith('#', [StringComparison]::Ordinal) -or $line.StartsWith('DateTime,', [StringComparison]::Ordinal)) { continue }
            $cells = $line.Split(',')
            if ($cells.Count -eq $backNames.Count -and $cells[[array]::IndexOf($backNames, 'RequestId')] -eq $requestId) { $backCells = $cells; break }
        }
        if (-not $backCells) { throw 'No line of the back end for the copied request.' }
        $backCells[[array]::IndexOf($backNames, 'DateTime')] = $time
        $backCells[[array]::IndexOf($backNames, 'RequestId')] = $first[(& $column 'RequestId')]
        $backCells[[array]::IndexOf($backNames, 'ResponseCode')] = '2'
        $backHead = @($backLines | Select-Object -First ([array]::IndexOf($backLines, $backHeader) + 1))
        [IO.File]::WriteAllLines((Join-Path $mapi ($base.File.Name -replace '^HttpProxy_', 'MapiHttp_' -replace '-1\.LOG$', '-2.LOG')), @($backHead) + @($backCells -join ','), $bom)
    }

    # One session of a user whose requests are in three files of two servers, the lines of the two servers interleaved in time: the first server logs 45 requests (the
    # last one fails) and later 5 more in a second file; the second server logs 40, one of them failing. The files are applied in the order of their write times, so the
    # first requests that a session keeps in detail, and the request after a failure, must not depend on that order: a request is in the detail when it is among the first 40
    # of the session by time, when it is the request after a failure of its own file, or when it is the first of its file and the last request that precedes it by time among the
    # other files failed.
    function Add-InterleavedSession([string]$From, [string]$Generated, [datetime]$At) {
        $bom = [Text.UTF8Encoding]::new($true)
        $proxy = Join-Path $From 'DET01\Exchange\Logging\HttpProxy\Mapi'
        $base = $null
        foreach ($file in Get-ChildItem -LiteralPath $proxy -Filter '*.LOG' | Sort-Object Name) {
            $lines = [IO.File]::ReadAllLines($file.FullName)
            $header = @($lines | Where-Object { $_.StartsWith('#Fields:', [StringComparison]::Ordinal) })[0]
            $names = $header.Substring(8).Trim().Split(',')
            foreach ($line in $lines) {
                if ($line.StartsWith('#', [StringComparison]::Ordinal) -or $line.StartsWith('DateTime,', [StringComparison]::Ordinal)) { continue }
                $cells = $line.Split(',')
                if ($cells.Count -eq $names.Count -and $cells[[array]::IndexOf($names, 'AuthenticatedUser')] -like 'CONTOSO\user*' -and $cells[[array]::IndexOf($names, 'HttpStatus')] -eq '200') {
                    $base = @{ Lines = $lines; Names = $names; Cells = $cells }
                    break
                }
            }
            if ($base) { break }
        }
        if (-not $base) { throw 'No request of a user to copy in the MAPI logs.' }
        $head = @($base.Lines | Select-Object -First ([array]::IndexOf($base.Lines, @($base.Lines | Where-Object { $_.StartsWith('#Fields:', [StringComparison]::Ordinal) })[0]) + 1))
        $column = { param($n) [array]::IndexOf($base.Names, $n) }
        $hour = $At.ToString('yyyyMMddHH', $script:Inv)
        $request = {
            param([int]$Server, [double]$Seconds, [bool]$Failed)
            $cells = $base.Cells.Clone()
            $cells[(& $column 'DateTime')] = $At.AddMilliseconds($Seconds * 1000).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv)
            $cells[(& $column 'RequestId')] = [guid]::new(('{0:x8}-0000-4000-8000-{1:x12}' -f $Server, [long]($Seconds * 1000))).ToString()
            $cells[(& $column 'AuthenticatedUser')] = 'CONTOSO\interleaved01'
            $cells[(& $column 'UserAgent')] = 'Interleaved agent'
            $cells[(& $column 'ServerHostName')] = 'DET0' + $Server
            $status = if ($Failed) { '500' } else { '200' }
            $cells[(& $column 'HttpStatus')] = $status
            $cells[(& $column 'BackEndStatus')] = $status
            $cells -join ','
        }
        $write = {
            param([int]$Server, [string]$Suffix, [string[]]$Requests)
            $folder = Join-Path $Generated "DET0$Server\Exchange\Logging\HttpProxy\Mapi"
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllLines((Join-Path $folder "HttpProxy_$hour-$Suffix.LOG"), @($head) + $Requests, $bom)
        }
        # Times in seconds after $At: the first server at the even seconds, the second at the odd ones.
        & $write 1 '3' @(foreach ($i in 0..44) { & $request 1 (2 * $i) ($i -eq 44) })
        & $write 2 '4' @(foreach ($i in 0..39) { & $request 2 (2 * $i + 1) ($i -eq 30) })
        & $write 1 '5' @(foreach ($i in 0..4) { & $request 1 (120 + 2 * $i) $false })
    }

    # The times, in seconds after the start of the session, of the requests that it keeps in detail (see Add-InterleavedSession): the first 40 by time, the two failures,
    # the request after the failure of the second server in its file, and the first request of the third file, which follows the failure that ends the first.
    $script:InterleavedDetail = @(0..39) + @(61, 63, 88, 120)

    # One message tracking line (the 30 columns the synthetic logs write): the lines of one message at the same millisecond are in different files.
    $script:TrackingFields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data,transport-traffic-type,log-id,schema-version'
    $script:LineCount = 0
    function New-TrackingLine([datetime]$At, [string]$Source, [string]$Event, [string]$MessageId, [string]$Recipient, [string]$Sender = 'alice@contoso.test') {
        $f = New-Object string[] 30
        $script:LineCount++
        $f[0] = $At.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv); $f[7] = $Source; $f[8] = $Event; $f[9] = [string](100000 + [Math]::Abs($MessageId.GetHashCode()) % 900000); $f[10] = $MessageId; $f[11] = '0f0e0d0c-0b0a-4908-8706-050403020100'
        $f[12] = $Recipient; $f[14] = '2048'; $f[15] = '1'; $f[18] = 'Tie'; $f[19] = $Sender; $f[22] = 'Incoming'; $f[28] = "tie-$($script:LineCount)"; $f[29] = '15.02.1544.004'
        return ($f -join ',')
    }
    function Write-TrackingFile([string]$Path, [string[]]$Lines) {
        [void][IO.Directory]::CreateDirectory((Split-Path $Path))
        [IO.File]::WriteAllLines($Path, [string[]](@('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', "#Fields: $script:TrackingFields") + $Lines))
    }
    # The messages whose events of one instant are in different files, for every server: a SEND (hub file) and a DELIVER (delivery file); a RECEIVE (hub) and a
    # SUBMIT (submission file); two DELIVER of different recipients, in two files; a FAIL (hub) and a DEFER (delivery file). The files are MSGTRKTIE-HUB, -DLV and -SUB.
    function Write-TieLogs([string]$Root, [datetime]$At) {
        for ($i = 0; $i -lt $script:Servers.Count; $i++) {
            $s = $script:Servers[$i]
            $t = $At.AddMilliseconds(123 + 1000 * $i)
            $folder = Join-Path $Root "$s\Exchange\TransportRoles\Logs\MessageTracking"
            $id = { param([int]$n) "<tie-$n-$s@contoso.test>" }
            $bob = 'bob@contoso.test'
            Write-TrackingFile (Join-Path $folder 'MSGTRKTIE-HUB.LOG') @(
                (New-TrackingLine $t 'SMTP' 'RECEIVE' (& $id 1) $bob), (New-TrackingLine $t.AddSeconds(5) 'AGENT' 'AGENTINFO' (& $id 1) $bob), (New-TrackingLine $t.AddSeconds(10) 'SMTP' 'SEND' (& $id 1) $bob),
                (New-TrackingLine $t.AddSeconds(20) 'SMTP' 'RECEIVE' (& $id 2) $bob),
                (New-TrackingLine $t.AddSeconds(30) 'STOREDRIVER' 'DELIVER' (& $id 3) 'b.recipient@contoso.test'),
                (New-TrackingLine $t.AddSeconds(40) 'ROUTING' 'FAIL' (& $id 4) $bob))
            Write-TrackingFile (Join-Path $folder 'MSGTRKTIE-DLV.LOG') @(
                (New-TrackingLine $t.AddSeconds(10) 'STOREDRIVER' 'DELIVER' (& $id 1) $bob),
                (New-TrackingLine $t.AddSeconds(30) 'STOREDRIVER' 'DELIVER' (& $id 3) 'a.recipient@contoso.test'),
                (New-TrackingLine $t.AddSeconds(40) 'SMTP' 'DEFER' (& $id 4) $bob))
            Write-TrackingFile (Join-Path $folder 'MSGTRKTIE-SUB.LOG') @((New-TrackingLine $t.AddSeconds(20) 'STOREDRIVER' 'SUBMIT' (& $id 2) $bob))
        }
    }
    # The files of Write-TieLogs get write times that make the collection apply the delivery and submission files after the hub file, or before it.
    function Set-TieOrder([string]$Root, [bool]$Reverse) {
        $base = $script:End.AddHours(-1)
        foreach ($s in $script:Servers) {
            $folder = Join-Path $Root "$s\Exchange\TransportRoles\Logs\MessageTracking"
            $hub = if ($Reverse) { 3 } else { 1 }
            [IO.File]::SetLastWriteTimeUtc((Join-Path $folder 'MSGTRKTIE-HUB.LOG'), $base.AddMinutes($hub))
            [IO.File]::SetLastWriteTimeUtc((Join-Path $folder 'MSGTRKTIE-DLV.LOG'), $base.AddMinutes(2))
            [IO.File]::SetLastWriteTimeUtc((Join-Path $folder 'MSGTRKTIE-SUB.LOG'), $base.AddMinutes($(if ($Reverse) { 1 } else { 3 })))
        }
    }
    # Messages that wait: received, nothing later, with the end of the logs of their server 2 minutes after them.
    function Write-WaitingLogs([string]$Root, [datetime]$At) {
        $folder = Join-Path $Root "$($script:Servers[0])\Exchange\TransportRoles\Logs\MessageTracking"
        Write-TrackingFile (Join-Path $folder 'MSGTRKWAIT-1.LOG') @(
            (New-TrackingLine $At 'SMTP' 'RECEIVE' '<wait-1@contoso.test>' 'bob@contoso.test'), (New-TrackingLine $At.AddMinutes(2) 'SMTP' 'RECEIVE' '<wait-2@contoso.test>' 'bob@contoso.test'))
        [IO.File]::SetLastWriteTimeUtc((Join-Path $folder 'MSGTRKWAIT-1.LOG'), $script:End.AddHours(-1).AddMinutes(10))
    }
    # A file with lines of a monitoring probe only: no message is stored, and the end of the logs of the server moves to the time of its last line.
    function Write-ProbeLogs([string]$Root, [datetime]$At) {
        $folder = Join-Path $Root "$($script:Servers[0])\Exchange\TransportRoles\Logs\MessageTracking"
        Write-TrackingFile (Join-Path $folder 'MSGTRKWAIT-2.LOG') @((New-TrackingLine $At 'SMTP' 'RECEIVE' '<probe-1@contoso.test>' 'HealthMailbox0ac3d1e2f4a5b6c7d8e9f0a1b2c3d4e5f6a@contoso.test' 'HealthMailbox0ac3d1e2f4a5b6c7d8e9f0a1b2c3d4e5f6a@contoso.test'))
        [IO.File]::SetLastWriteTimeUtc((Join-Path $folder 'MSGTRKWAIT-2.LOG'), $script:End.AddHours(-1).AddMinutes(20))
    }

    [void][IO.Directory]::CreateDirectory($script:Work)
    $end = [datetime]::SpecifyKind([datetime]::UtcNow.Date.AddDays(-1), [DateTimeKind]::Utc)
    $script:End = $end
    $generated = Join-Path $script:Work 'generated'
    & (Join-Path $PSScriptRoot 'support\New-ExlSyntheticLogs.ps1') -Path $generated -Server $script:Servers -Days 1 -Scale 0.02 -Users 30 -Profile Decommission -MultiDevice -TransportLogs -End $end 6>$null | Out-Null
    Add-TieRequests $generated
    Write-TieLogs $generated $end.AddHours(-2)
    # One folder for every collection, so that the paths, the identities and the write times of the files are the same: first the lines before the cut, then all.
    $script:Logs = Join-Path $script:Work 'logs'
    Copy-Lines $generated $script:Logs $end.AddHours(-11) $end
    $script:Split = Invoke-Collect 'split' $script:Logs
    Copy-Lines $generated $script:Logs $null $end
    $script:Split = Invoke-Collect 'split' $script:Logs
    $script:First = Invoke-Collect 'first' $script:Logs
    $script:Second = Invoke-Collect 'second' $script:Logs
    $script:FirstContent = Get-TableContent $script:First
    Set-ApplyOrder $script:Logs $false
    $script:Forward = Invoke-Collect 'forward' $script:Logs 1
    Set-ApplyOrder $script:Logs $true
    $script:Backward = Invoke-Collect 'backward' $script:Logs 1
    # The interleaved session alone, one parse thread, the files applied in the order of their write times and in the opposite order: few files, one commit.
    $script:Inter = Join-Path $script:Work 'inter-logs'
    New-EmptyTree $generated $script:Inter
    Add-InterleavedSession $generated $script:Inter $end.AddHours(-5)
    Set-ApplyOrder $script:Inter $false
    $script:InterForward = Invoke-Collect 'inter-forward' $script:Inter 1
    Set-ApplyOrder $script:Inter $true
    $script:InterBackward = Invoke-Collect 'inter-backward' $script:Inter 1
    # The tie messages alone, one parse thread, the files applied in the order of their write times: the hub file first, then the others, and the opposite.
    $script:Ties = Join-Path $script:Work 'tie-logs'
    New-EmptyTree $generated $script:Ties
    Write-TieLogs $script:Ties $end.AddHours(-3)
    Set-TieOrder $script:Ties $false
    $script:TieForward = Invoke-Collect 'tie-forward' $script:Ties 1
    Set-TieOrder $script:Ties $true
    $script:TieReversed = Invoke-Collect 'tie-reversed' $script:Ties 1
    # Messages that wait for their next event: their results are those of the end of the logs of their server, in one run and in two runs, the second one
    # holding no message but moving the end of the logs.
    $script:Waiting = Join-Path $script:Work 'waiting-logs'
    New-EmptyTree $generated $script:Waiting
    Write-WaitingLogs $script:Waiting $end.AddHours(-30)
    $script:Late = Invoke-Collect 'late' $script:Waiting 1 -NoVerify
    Write-ProbeLogs $script:Waiting $end.AddHours(-10)
    $script:Late = Invoke-Collect 'late' $script:Waiting 1 -NoVerify
    $script:Together = Invoke-Collect 'together' $script:Waiting 1 -NoVerify
}

Describe 'Collection determinism' {
    It 'stores something in the tables that carry the logs' {
        foreach ($table in 'access_event', 'access_usage', 'client_session', 'message_event', 'message_rollup', 'smtp_transaction', 'smtp_client_hour', 'mail_flow_hour', 'queue_stat_hour') {
            $script:FirstContent[$table].Count | Should -BeGreaterThan 0 -Because $table
        }
    }

    It 'gives the same content to two collections of the same logs into new databases' {
        @(Compare-Content $script:FirstContent (Get-TableContent $script:Second)) | Should -BeNullOrEmpty
    }

    It 'gives the same content when the lines are collected in two runs' {
        @(Compare-Content $script:FirstContent (Get-TableContent $script:Split)) | Should -BeNullOrEmpty
    }

    It 'gives the same content whatever the order in which the files are applied' {
        @(Compare-Content (Get-TableContent $script:Forward $script:OrderCanon) (Get-TableContent $script:Backward $script:OrderCanon)) | Should -BeNullOrEmpty
    }

    It 'keeps what the logs say first and last at the same millisecond: the back end over the front end, then the smaller text' {
        foreach ($path in $script:First, $script:Forward, $script:Backward) {
            # One request of a session, and two copies of it with other agents and HTTP 500 and 503 (on two servers) and a failure of the back end, all at the
            # same millisecond: the session keeps the back-end text, and the smallest agent; the first server's day keeps the smaller of its two agents.
            @(Read-Rows $path "SELECT COUNT(*) FROM client_session WHERE first_error LIKE 'MAPI Execute: MAPI failed (ResponseCode 2,%' AND last_error=first_error")[0][0] | Should -Be 1
            @(Read-Rows $path "SELECT COUNT(*) FROM client_session WHERE user_agent='AA tie agent'")[0][0] | Should -Be 1
            @(Read-Rows $path "SELECT COUNT(*) FROM access_usage WHERE server='DET01' AND user_agent='ZZ tie agent'")[0][0] | Should -Be 0
        }
    }

    It 'gives the same content, the steps of the timelines included, when the files of a session are applied in the opposite order' {
        $include = @('session_step')
        @(Compare-Content (Get-TableContent $script:InterForward $script:OrderCanon -Include $include) (Get-TableContent $script:InterBackward $script:OrderCanon -Include $include)) | Should -BeNullOrEmpty
    }

    It 'keeps the same requests of a session in detail whatever the order in which the files are applied' {
        foreach ($path in $script:InterForward, $script:InterBackward) {
            $sessions = Read-Steps @(Read-Rows $path $script:Canon['session_step'].Sql) $path
            $key = @($sessions.Keys | Where-Object { $_ -like '*interleaved01*' })
            $key.Count | Should -Be 1 -Because $path
            $steps = @($sessions[$key[0]])
            $detail = @($steps | Where-Object { $_[13] -eq 'False' -and $_[12] -eq 'FE' })
            $start = [DateTimeOffset]::new($script:End.AddHours(-5)).ToUnixTimeMilliseconds()
            @($detail | ForEach-Object { ([long]$_[0] - $start) / 1000 }) | Should -Be @($script:InterleavedDetail | ForEach-Object { [double]$_ }) -Because $path
            # Every request is in a step: the ones that are not in detail are in batches.
            (($steps | Measure-Object { [long]$_[6] } -Sum).Sum) | Should -Be 90 -Because $path
        }
    }

    It 'names only tables and columns of the schema' {
        $tables = @(Read-Rows $script:First "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'" | ForEach-Object { $_[0] })
        foreach ($name in @($script:Excluded.Keys) + @($script:Canon.Keys) + @($script:OrderCanon.Keys)) { $name | Should -BeIn $tables }
        foreach ($table in $script:Canon.Keys) {
            $columns = @(Read-Rows $script:First "SELECT name FROM pragma_table_info('$table')" | ForEach-Object { $_[0] })
            $spec = $script:Canon[$table]
            $named = @(foreach ($key in 'Drop', 'Lists') { if ($spec.ContainsKey($key)) { $spec[$key] } }) + @(if ($spec.ContainsKey('Map')) { $spec.Map.Keys }) + @(if ($script:OrderCanon.ContainsKey($table)) { $script:OrderCanon[$table].Keys })
            foreach ($column in $named) { $column | Should -BeIn $columns -Because $table }
        }
    }
}

Describe 'Collection determinism: the order in which the files are applied' {
    It 'gives the same content when the files that hold events of one instant are applied in the opposite order' {
        $override = @{ source_file = @{ last_write_ms = 'NULL' } }
        @(Compare-Content (Get-TableContent $script:TieForward $override) (Get-TableContent $script:TieReversed $override)) | Should -BeNullOrEmpty
    }

    It 'stores the tie messages, with their events of one instant, in both collections' {
        foreach ($path in $script:TieForward, $script:TieReversed) {
            @(Read-Rows $path "SELECT message_id,time_ms FROM message_event WHERE message_id LIKE '<tie-%' GROUP BY message_id,time_ms HAVING COUNT(*)>1").Count | Should -Be (4 * $script:Servers.Count)
        }
    }

    It 'puts the events of one instant in the order of their step: the receipt, the routing, the failures, the hand-over, the delivery' {
        foreach ($path in $script:TieForward, $script:TieReversed) {
            $events = @{}
            foreach ($row in Read-Rows $path 'SELECT r.identity,(SELECT text FROM message_rollup_value WHERE id=r.events) FROM message_rollup r WHERE r.kind=0') { $events[$row[0]] = $row[1] }
            foreach ($s in $script:Servers) {
                $events["<tie-1-$s@contoso.test>"] | Should -Be 'RECEIVE > AGENTINFO > SEND > DELIVER' -Because $s
                $events["<tie-2-$s@contoso.test>"] | Should -Be 'RECEIVE > SUBMIT' -Because $s
                $events["<tie-4-$s@contoso.test>"] | Should -Be 'DEFER > FAIL' -Because $s
            }
        }
    }

    It 'lists the recipients of two events of one instant in the order of the events, which is that of the recipients' {
        foreach ($path in $script:TieForward, $script:TieReversed) {
            foreach ($s in $script:Servers) {
                $list = @(Read-Rows $path "SELECT recipients FROM message_rollup WHERE kind=0 AND identity='<tie-3-$s@contoso.test>'")
                $list[0][0] | Should -Be '["a.recipient@contoso.test","b.recipient@contoso.test"]' -Because $s
            }
        }
    }
}

Describe 'Collection determinism: the context of the results' {
    It 'keeps the results of the messages that wait exact when the last run holds no message and moves the end of the logs' {
        foreach ($name in 'late', 'together') {
            $exact = Get-Exactness $name $script:Waiting
            $exact | Should -BeOfType ([bool]) -Because "$exact"
            $exact | Should -BeTrue
        }
    }

    It 'gives the messages that wait the result of the end of the logs after the last run, whether it holds a message or not' {
        foreach ($path in $script:Late, $script:Together) {
            foreach ($id in '<wait-1@contoso.test>', '<wait-2@contoso.test>') {
                $row = @(Read-Rows $path "SELECT family,result FROM message_rollup WHERE kind=0 AND identity='$id'")
                $row[0][0] | Should -Be '3' -Because "$id in $path"
                $row[0][1] | Should -Be '301' -Because "$id in $path"
            }
        }
    }

    It 'gives the same content, with the same context of the results, in one run and in two runs' {
        @(Compare-Content (Get-TableContent $script:Together) (Get-TableContent $script:Late)) | Should -BeNullOrEmpty
    }
}

Describe 'The order of the events of one message' {
    BeforeAll {
        $script:Assembly = [ExchangeLogReport.Store].Assembly
        $script:OrderType = $script:Assembly.GetType('ExchangeLogReport.MessageEventOrder')
        $script:HeldType = $script:Assembly.GetType('ExchangeLogReport.HeldRollupRows+HeldEvent')
        $script:Static = [Reflection.BindingFlags]'NonPublic,Public,Static'
    }

    It 'is the same in the statements and in the rows the collection holds, for events that tie in every column up to any depth' {
        $rng = [Random]::new(20260203)
        $times = 1792000000000, 1792000000001
        $names = 'RECEIVE', 'SUBMIT', 'SEND', 'DELIVER', 'DEFER', 'FAIL', 'XEVENT', 'AGENTINFO', ''
        $texts = $null, 'a', 'B', 'ab', 'é', 'Ω', 'z'
        $numbers = 0, 1, 2
        $pick = { param($list) $list[$rng.Next($list.Count)] }
        $quote = { param($v) if ($null -eq $v) { 'NULL' } elseif ($v -is [string]) { "'" + $v.Replace("'", "''") + "'" } else { [string]$v } }
        $textColumns = 'source', 'internal_id', 'sender', 'recipients', 'recipient_status', 'subject', 'client_ip', 'client_host', 'server_host', 'connector', 'source_context', 'directionality', 'related_recipient', 'reference', 'server_ip', 'network_id', 'custom_data'
        $path = Join-Path $TestDrive 'order.sqlite'
        $store = [ExchangeLogReport.Store]::new($path, $false, 'order')
        $list = [Collections.Generic.List[object]]::new()
        try {
            $statements = foreach ($id in 1..300) {
                $row = [ordered]@{ id = $id; time_ms = (& $pick $times); server = (& $pick @('EX1', 'ex1', 'EX2', 'Ünïcode')); event_id = (& $pick $names) }
                foreach ($column in $textColumns) { $row[$column] = if ($rng.Next(4) -eq 0) { & $pick $texts } else { $null } }
                $row['recipient_count'] = & $pick $numbers; $row['total_bytes'] = & $pick $numbers; $row['message_id'] = '<one@invalid>'; $row['log_id'] = "l$id"
                $held = [Activator]::CreateInstance($script:HeldType)
                $map = @{ id = 'RowId'; time_ms = 'TimeMs'; server = 'Server'; event_id = 'EventId'; source = 'Source'; internal_id = 'InternalId'; sender = 'Sender'; recipients = 'Recipients'
                    recipient_status = 'RecipientStatus'; subject = 'Subject'; client_ip = 'ClientIp'; client_host = 'ClientHost'; server_host = 'ServerHost'; connector = 'Connector'
                    source_context = 'SourceContext'; directionality = 'Directionality'; related_recipient = 'Related'; reference = 'Reference'; server_ip = 'ServerIp'; network_id = 'NetworkId'
                    custom_data = 'CustomData'; recipient_count = 'RecipientCount'; total_bytes = 'TotalBytes' }
                foreach ($key in $map.Keys) { $field = $script:HeldType.GetField($map[$key]); $v = $row[$key]; if ($v -is [int]) { $v = [long]$v }; if ($null -ne $v -or -not $field.FieldType.IsValueType) { $field.SetValue($held, $v) } }
                $script:HeldType.GetField('Rank').SetValue($held, [double]$script:OrderType.GetMethod('RankOf', $script:Static).Invoke($null, @([string]$row['event_id'])))
                $list.Add($held)
                "INSERT INTO message_event($($row.Keys -join ',')) VALUES($((@($row.Values | ForEach-Object { & $quote $_ })) -join ','));"
            }
            $store.Exec($statements -join "`n")
            $sqlOrder = [string]$script:OrderType.GetField('SqlOrder', $script:Static).GetValue($null)
            $fromSql = @($store.Query("SELECT id FROM message_event ORDER BY $sqlOrder;", $null).Rows | ForEach-Object { [long]$_[0] })
        } finally { $store.Dispose() }
        $comparisonType = [Comparison[object]].GetGenericTypeDefinition().MakeGenericType($script:HeldType)
        $comparison = [Delegate]::CreateDelegate($comparisonType, $script:OrderType.GetMethod('Compare', $script:Static))
        $generic = [Collections.Generic.List[int]].GetGenericTypeDefinition().MakeGenericType($script:HeldType)
        $typed = [Activator]::CreateInstance($generic)
        foreach ($held in $list) { [void]$generic.GetMethod('Add').Invoke($typed, @($held)) }
        [void]$generic.GetMethod('Sort', [Type[]]@($comparisonType)).Invoke($typed, @($comparison))
        $fromHeld = @($typed | ForEach-Object { [long]$script:HeldType.GetField('RowId').GetValue($_) })
        $fromSql.Count | Should -Be 300
        ($fromHeld -join ',') | Should -BeExactly ($fromSql -join ',')
    }

    It 'ranks the events of one instant as the result of a message does' {
        $rank = { param([string]$name) [double]$script:OrderType.GetMethod('RankOf', $script:Static).Invoke($null, @($name)) }
        $order = 'RECEIVE', 'SUBMIT', 'RESOLVE', 'AGENTINFO', 'TRANSFER', 'FAIL', 'SEND', 'DELIVER', 'DSN'
        for ($i = 1; $i -lt $order.Count; $i++) { (& $rank $order[$i]) | Should -BeGreaterThan (& $rank $order[$i - 1]) -Because "$($order[$i]) after $($order[$i - 1])" }
        (& $rank 'DEFER') | Should -Be (& $rank 'FAIL')
        (& $rank 'NOT-AN-EVENT') | Should -Be (& $rank 'FAIL')
        (& $rank $null) | Should -Be (& $rank 'FAIL')
    }
}
