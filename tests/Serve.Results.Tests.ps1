#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The stored result of a message (lot P05, step c): the reconciliation writes the family, the code, the sendings and the marks of every message from
# its events, in the collection and in the recomputation; the portal lists, filters and counts on them; the verification recomputes them. The
# result follows the end of the logs, the expiry time, the set of collected servers and the Discover snapshots, without a new event.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    if (-not ('ServeFixtures' -as [type])) {
        Add-Type -LiteralPath (Join-Path $PSScriptRoot 'ServeFixtures.cs') -IgnoreWarnings -WarningAction SilentlyContinue -ReferencedAssemblies @(
            (Join-Path $script:Root 'lib\sqlite\Microsoft.Data.Sqlite.dll'),
            'System.Runtime', 'System.Data.Common', 'System.Reflection', 'System.Net.Sockets', 'System.Net.Primitives',
            'System.Text.Encoding.Extensions', 'System.IO', 'System.Collections', 'System.Linq.Expressions', 'System.ComponentModel.Primitives', 'netstandard')
    }
    $script:Work = Join-Path $script:Root ('bin\t\r' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Epoch = 1792000000000L
    $script:Period = 'from=2026-10-14T00%3A00%3A00Z&to=2026-10-16T00%3A00%3A00Z'
    $script:Day = 'orderTo=2026-10-15T00%3A00%3A00Z'
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'

    function New-ResultStore([string]$Name) { [ExchangeLogReport.Store]::new((Join-Path $script:Work "$Name.sqlite"), $false, 'synthetic') }
    function Write-Sql($Store, [string]$Sql, [hashtable]$Values = @{}) {
        $c = [ServeFixtures]::Connection($Store).CreateCommand()
        try {
            $c.CommandText = $Sql
            foreach ($key in $Values.Keys) { $v = $Values[$key]; if ($null -eq $v) { $v = [DBNull]::Value }; [void]$c.Parameters.AddWithValue("@$key", $v) }
            [void]$c.ExecuteNonQuery()
        } finally { $c.Dispose() }
    }
    function Reconcile($Store) { $tx = $Store.Begin(); try { $Store.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() } }
    function Get-Result($Store, [string]$Identity) {
        $r = $Store.Query('SELECT family,result,sendings,marks FROM message_rollup WHERE identity=@i', @{ '@i' = $Identity }).Rows
        if ($r.Count -eq 0) { return $null }
        [pscustomobject]@{ Family = [long]$r[0][0]; Code = [long]$r[0][1]; Sendings = [long]$r[0][2]; Marks = [long]$r[0][3] }
    }
    # One message of each kind, on a server whose tracking log ends one day after the first event.
    function Add-Results($Store) {
        Write-Sql $Store @"
INSERT INTO source_file(id,server,kind,path,offset,size,first_ms,last_ms,file_key) VALUES(1,'EX1','Tracking','synthetic.log',1,1,@t-86400000,@t+86400000,'SYNTHETIC');
INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count) VALUES
(@t,'EX1','RECEIVE','<delivered@invalid>','a1','alpha@invalid','one@invalid',1),
(@t+100,'EX1','DELIVER','<delivered@invalid>','a2','alpha@invalid','one@invalid',1),
(@t+200,'EX1','RECEIVE','<failed@invalid>','b1','alpha@invalid','two@invalid',1),
(@t+300,'EX1','FAIL','<failed@invalid>','b2','alpha@invalid','two@invalid',1),
(@t+400,'EX1','RECEIVE','<deferred@invalid>','c1','alpha@invalid','three@invalid',1),
(@t+500,'EX1','DEFER','<deferred@invalid>','c2','alpha@invalid','three@invalid',1),
(@t+600,'EX1','RECEIVE','<silent@invalid>','d1','alpha@invalid','four@invalid',1),
(@t+700,'EX1','RECEIVE','<relayed@invalid>','e1','alpha@invalid','five@invalid',1);
INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count,server_host,connector,recipient_status) VALUES
(@t+800,'EX1','SEND','<relayed@invalid>','e2','alpha@invalid','five@invalid',1,'relay.example.net','To the relay','250 2.1.5 Ok');
INSERT INTO smtp_transaction(time_ms,end_ms,server,direction,session_id,message_id,status,mail_from,rcpts,response) VALUES
(@t+900,@t+950,'EX1','Receive','s1','<refused@invalid>','Rejected','alpha@invalid','six@invalid','550 5.7.1 refused'),
(@t+1000,@t+1050,'EX1','Receive','s2',NULL,'Rejected','alpha@invalid','seven@invalid','550 5.1.1 unknown');
"@ @{ t = $script:Epoch }
        Reconcile $Store
    }
    function Start-ResultHost([string]$Path) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json')
        $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 5; $o.AggregateTimeoutSeconds = 5; $o.MaxConcurrency = 4; $o.Zone = [TimeZoneInfo]::Utc
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
            if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Host stopped before ready.' }
            if ($wait.Elapsed.TotalSeconds -gt 20) { throw 'Ready timeout.' }
            Start-Sleep -Milliseconds 20
        }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        $h
    }
    function Request($HostInfo, [string]$Path) {
        Invoke-WebRequest -Uri ($HostInfo.Url + $Path) -Headers @{ 'X-Portal-Token' = $HostInfo.Token } -SkipHttpErrorCheck -TimeoutSec 20
    }
    function Get-Deferrals($Store, [string]$Identity) { $Store.Scalar('SELECT defers FROM message_rollup WHERE identity=@i', @{ '@i' = $Identity }) }
    function Get-Rows($HostInfo, [string]$Query) {
        $r = Request $HostInfo "/api/messages?$script:Period$Query"
        if ($r.StatusCode -ne 200) { return @() }
        $j = $r.Content | ConvertFrom-Json
        $names = @($j.columns | ForEach-Object { $_.name })
        foreach ($row in @($j.rows)) { $o = [ordered]@{ id = $row.id }; for ($i = 0; $i -lt $names.Count; $i++) { $o[$names[$i]] = $row.cells[$i] }; [pscustomobject]$o }
    }
    # A tracking log read by the collector, as the production path does (the rollups reconciled with the keys of the batch, the triggers of the connection off).
    function Collect-Tracking($Store, [string]$Folder, [long]$NowMs = ($script:Epoch + 86400000)) {
        $o = [ExchangeLogReport.CollectorOptions]::new()
        $o.NowMs = $NowMs; $o.Parallelism = 1; $o.DisableTriggersDuringApply = $true
        $o.RunId = $Store.StartRun('Collect', 'synthetic', 'synthetic', 'test')
        $collector = [ExchangeLogReport.Collector]::new($Store, $o)
        $job = [ExchangeLogReport.SourceJob]::new()
        $job.Server = 'EX1'; $job.Kind = 'Tracking'; $job.Folder = $Folder
        $collector.Plan(@($job), [datetime]::MinValue)
        $run = $collector.Start(@($job)); [void]$run.Wait(-1)
        if ($run.Error) { throw $run.Error }
        [void]$collector.Complete()
    }
    function Get-Iso([long]$Ms) { [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", [Globalization.CultureInfo]::InvariantCulture) }
    $script:Store = New-ResultStore 'portal'
    Add-Results $script:Store
    $script:Http = Start-ResultHost $script:Store.FilePath
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { [void](Invoke-WebRequest -Uri ($h.Url + '/api/shutdown') -Headers @{ 'X-Portal-Token' = $h.Token } -Method POST -SkipHttpErrorCheck -TimeoutSec 15) } catch { }
            [void]$h.Task.Wait(10000)
        }
    }
    if ($script:Store) { $script:Store.Dispose() }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Stored results: the reconciliation' {
    It 'writes the family, the code, one sending and no mark of every message from its events' {
        $expected = @{ '<delivered@invalid>' = @(1, 100); '<failed@invalid>' = @(5, 599); '<deferred@invalid>' = @(4, 400); '<silent@invalid>' = @(3, 301); '<relayed@invalid>' = @(2, 200) }
        foreach ($id in '<delivered@invalid>', '<deferred@invalid>', '<silent@invalid>', '<relayed@invalid>') {
            $r = Get-Result $script:Store $id
            $r.Family | Should -Be $expected[$id][0] -Because $id
            $r.Code | Should -Be $expected[$id][1] -Because $id
            $r.Sendings | Should -Be 1; $r.Marks | Should -Be 0
        }
        (Get-Result $script:Store '<failed@invalid>').Family | Should -Be 5
        # An SMTP-only identity and refused mail
        $refused = Get-Result $script:Store '<refused@invalid>'
        $refused.Family | Should -Be 7; $refused.Code | Should -Be 700
    }

    It 'counts the DEFER events of a message, and no other, when it writes its row' {
        Get-Deferrals $script:Store '<deferred@invalid>' | Should -Be 1
        foreach ($id in '<delivered@invalid>', '<failed@invalid>', '<silent@invalid>', '<relayed@invalid>', '<refused@invalid>') { Get-Deferrals $script:Store $id | Should -Be 0 -Because $id }
        $s = New-ResultStore 'deferrals'
        try {
            Add-Results $s
            Write-Sql $s @"
INSERT INTO message_event(time_ms,server,event_id,message_id,internal_id,log_id,sender,recipients,recipient_count) VALUES
(@t+2000,'EX1','RECEIVE','<many@invalid>','9','m1','alpha@invalid','a@invalid;b@invalid;c@invalid',3),
(@t+2100,'EX1','DEFER','<many@invalid>','9','m2','alpha@invalid','a@invalid;b@invalid;c@invalid',3),
(@t+2200,'EX1','DEFER','<many@invalid>','9','m3','alpha@invalid','a@invalid',1),
(@t+2300,'EX1','DEFER',NULL,'9','m4','alpha@invalid','b@invalid',1),
(@t+2400,'EX1','SUBMITDEFER','<many@invalid>','9','m5','alpha@invalid','b@invalid',1),
(@t+2500,'EX1','RESUBMITDEFER','<many@invalid>','9','m6','alpha@invalid','b@invalid',1);
"@ @{ t = $script:Epoch }
            Reconcile $s
            Get-Deferrals $s '<many@invalid>' | Should -Be 2 -Because 'one for each DEFER event of the message, whatever the recipients; the deferral without a Message-ID and the deferrals of the submission are not its own'
            Write-Sql $s "INSERT INTO message_event(time_ms,server,event_id,message_id,internal_id,log_id,sender,recipients,recipient_count) VALUES(@t+3000,'EX1','DEFER','<many@invalid>','9','m7','alpha@invalid','c@invalid',1)" @{ t = $script:Epoch }
            Reconcile $s
            Get-Deferrals $s '<many@invalid>' | Should -Be 3
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'counts the deferrals a collection reads, in the production path, from every line of the message and not from the lines it read last' {
        $s = New-ResultStore 'deferral-collection'
        $folder = Join-Path $script:Work 'deferral-logs'; [void][IO.Directory]::CreateDirectory($folder)
        $file = Join-Path $folder 'tracking.log'
        $head = '#Fields: date-time,event-id,message-id,internal-message-id,log-id,sender-address,recipient-address'
        try {
            [IO.File]::WriteAllLines($file, @($head,
                "$(Get-Iso $script:Epoch),RECEIVE,<later@invalid>,1,w1,sender@invalid,r@invalid",
                "$(Get-Iso ($script:Epoch + 1000)),DEFER,<later@invalid>,1,w2,sender@invalid,r@invalid",
                "$(Get-Iso ($script:Epoch + 2000)),DEFER,<later@invalid>,1,w3,sender@invalid,r@invalid"))
            Collect-Tracking $s $folder
            Get-Deferrals $s '<later@invalid>' | Should -Be 2
            [IO.File]::AppendAllText($file, "$(Get-Iso ($script:Epoch + 3000)),DEFER,<later@invalid>,1,w4,sender@invalid,r@invalid`r`n$(Get-Iso ($script:Epoch + 4000)),DELIVER,<later@invalid>,1,w5,sender@invalid,r@invalid`r`n")
            Collect-Tracking $s $folder
            Get-Deferrals $s '<later@invalid>' | Should -Be 3
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'gives the same result as the report' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Epoch - 86400000; $q.EndMs = $script:Epoch + 86400000
        $q.OutputFolder = Join-Path $script:Work 'report'; $q.Detailed = $true
        $q.WriteHtml = $false; $q.WriteCsv = $true; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $built = [ExchangeLogReport.ReportBuilder]::Build($script:Store, $q)
        $csv = @{}
        foreach ($row in Import-Csv -LiteralPath ($built.Files | Where-Object Dataset -EQ 'messages').Path -Delimiter ';') { $csv[$row.'Message ID'] = $row }
        $csv.Count | Should -BeGreaterThan 4
        foreach ($id in $csv.Keys) {
            $stored = Get-Result $script:Store $id
            if (-not $stored) { continue }
            [long]$csv[$id].'Result code' | Should -Be $stored.Code -Because $id
            [long]$csv[$id].Sendings | Should -Be $stored.Sendings -Because $id
        }
    }

    It 'verifies the stored results, and refuses one that differs from its events' {
        $script:Store.VerifyServeRollups().Verified | Should -BeTrue
        $copy = New-ResultStore 'tamper'
        try {
            Add-Results $copy
            Write-Sql $copy "UPDATE message_rollup SET result=599 WHERE identity='<delivered@invalid>'"
            { $copy.VerifyServeRollups() } | Should -Throw '*result of a message differs*'
            Write-Sql $copy "UPDATE message_rollup SET result=100 WHERE identity='<delivered@invalid>'; UPDATE message_rollup SET marks=4 WHERE identity='<silent@invalid>'"
            { $copy.VerifyServeRollups() } | Should -Throw '*result of a message differs*'
            Write-Sql $copy "UPDATE message_rollup SET marks=0 WHERE identity='<silent@invalid>'"
            $copy.VerifyServeRollups().Verified | Should -BeTrue
            Write-Sql $copy "UPDATE message_rollup SET defers=2 WHERE identity='<deferred@invalid>'"
            { $copy.VerifyServeRollups() } | Should -Throw '*result of a message differs*'
            Write-Sql $copy "UPDATE message_rollup SET defers=0 WHERE identity='<deferred@invalid>'"
            { $copy.VerifyServeRollups() } | Should -Throw '*result of a message differs*'
            Write-Sql $copy "UPDATE message_rollup SET defers=1 WHERE identity='<deferred@invalid>'"
            $copy.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $copy.Dispose() }
    }

    It 'computes the same results under another culture, and reads the server of the log without regard to case' {
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        $copy = $null
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            $copy = New-ResultStore 'french'
            Add-Results $copy
            Write-Sql $copy "UPDATE source_file SET server='ex1',last_ms=@e WHERE id=1" @{ e = $script:Epoch + 3 * 86400000 }
            Reconcile $copy
            # The log ends three days after the first event: the deferral is old whatever the case of the name of the server.
            (Get-Result $copy '<deferred@invalid>').Code | Should -Be 301
            (Get-Result $copy '<delivered@invalid>').Code | Should -Be 100
            (Get-Result $copy '<relayed@invalid>').Code | Should -Be 200
            $copy.VerifyServeRollups().Verified | Should -BeTrue
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture; if ($copy) { $copy.Dispose() } }
    }

    It 'computes the same results through the reference path of the reads as through the raw one' {
        $raw = [ExchangeLogReport.Store].GetField('RawRollupReads', $script:Internal)
        $before = $raw.GetValue($null)
        $copy = New-ResultStore 'reference'
        try {
            $raw.SetValue($null, $false)
            Add-Results $copy
            foreach ($id in '<delivered@invalid>', '<failed@invalid>', '<deferred@invalid>', '<silent@invalid>', '<relayed@invalid>', '<refused@invalid>') {
                $a = Get-Result $copy $id; $b = Get-Result $script:Store $id
                ($a | ConvertTo-Json -Compress) | Should -BeExactly ($b | ConvertTo-Json -Compress) -Because $id
            }
        } finally { $raw.SetValue($null, $before); $copy.Dispose() }
    }
}

Describe 'Stored results: the portal' {
    It 'lists the family, the code, the sendings and the marks of the stored result after the cells of the earlier rules' {
        $rows = @(Get-Rows $script:Http '')
        $rows.Count | Should -Be 6 -Because 'the five tracked messages and the mail refused without a Message-ID'
        $by = @{}; foreach ($r in $rows) { if ($r.'Message ID') { $by[$r.'Message ID'] = $r } }
        $by['<delivered@invalid>'].Family | Should -BeExactly 'Delivered'
        $by['<delivered@invalid>'].'Result code' | Should -Be 100
        $by['<failed@invalid>'].Family | Should -BeExactly 'Not delivered'
        $by['<deferred@invalid>'].Family | Should -BeExactly 'Pending'
        $by['<deferred@invalid>'].'Result code' | Should -Be 400
        $by['<silent@invalid>'].Family | Should -BeExactly 'No later event'
        $by['<relayed@invalid>'].Family | Should -BeExactly 'Sent to next hop'
        $by['<relayed@invalid>'].Sendings | Should -Be 1
        $by['<relayed@invalid>'].Marks | Should -BeExactly ''
        # The status is still the word of the earlier rules.
        $by['<delivered@invalid>'].Status | Should -BeExactly 'Delivered'
        $by['<failed@invalid>'].Status | Should -BeExactly 'Failed'
        @($rows | Where-Object { -not $_.'Message ID' })[0].Family | Should -BeExactly 'Refused (SMTP)'
    }

    It 'lists the count of the deferrals as the last column, and filters on it' {
        $list = (Request $script:Http "/api/messages?$script:Period").Content | ConvertFrom-Json
        $list.columns[-1].name | Should -BeExactly 'Deferrals'
        $list.columns[-1].kind | Should -BeExactly 'num'
        @($list.columns.name)[0..22] -join '|' | Should -BeExactly 'First event|Last event|Duration|Status|Sender|Recipients|Recipient count|Delivered|Failed|Subject|Size (KB)|Direction|Servers|Events|SMTP sessions|Message ID|Kind|Events count|Family|Result code|Sendings|Marks|Result'
        $by = @{}; foreach ($r in @(Get-Rows $script:Http '')) { $by[$(if ($r.'Message ID') { $r.'Message ID' } else { 'refused' })] = $r }
        $by['<deferred@invalid>'].Deferrals | Should -Be 1
        foreach ($id in '<delivered@invalid>', '<failed@invalid>', '<silent@invalid>', '<relayed@invalid>', 'refused') { $by[$id].Deferrals | Should -Be 0 -Because $id }
        $rows = @(Get-Rows $script:Http '&f.Deferrals=%3E0')
        $rows.Count | Should -Be 1
        $rows[0].'Message ID' | Should -BeExactly '<deferred@invalid>'
        $id = $script:Store.Scalar("SELECT id FROM message_rollup WHERE identity='<deferred@invalid>'", $null)
        $detail = (Request $script:Http "/api/messages/$($id)?$script:Period").Content | ConvertFrom-Json
        $detail.columns[-1].name | Should -BeExactly 'Deferrals'
    }

    It 'lists the result of each message as the word of its pill, and keeps the status as it was' {
        $by = @{}; foreach ($r in @(Get-Rows $script:Http '')) { $by[$(if ($r.'Message ID') { $r.'Message ID' } else { 'refused' })] = $r }
        $by['<delivered@invalid>'].Result | Should -BeExactly 'Delivered'
        $by['<failed@invalid>'].Result | Should -BeExactly 'Not delivered'
        $by['<deferred@invalid>'].Result | Should -BeExactly 'Pending'
        $by['<silent@invalid>'].Result | Should -BeExactly 'No later event'
        $by['<relayed@invalid>'].Result | Should -BeExactly 'Sent to next hop'
        $by['refused'].Result | Should -BeExactly 'Refused (SMTP)'
        $by['<delivered@invalid>'].Status | Should -BeExactly 'Delivered'
        $by['<failed@invalid>'].Status | Should -BeExactly 'Failed'
        $by['<relayed@invalid>'].Status | Should -Not -BeExactly $by['<relayed@invalid>'].Result
    }

    It 'filters on the result, whatever the letters, and on the counts of the same selection' {
        @(Get-Rows $script:Http '&f.Result=sent%20to').Count | Should -Be 1
        @(Get-Rows $script:Http '&f.Result=NOT%20DELIVERED').Count | Should -Be 1
        @(Get-Rows $script:Http '&f.Result=%3Ddelivered').Count | Should -Be 1
        @(Get-Rows $script:Http '&m.Result=Pending%7CDelivered').Count | Should -Be 2
        @(Get-Rows $script:Http '&x.Result=1&m.Result=Delivered').Count | Should -Be 5
        @(Get-Rows $script:Http '&m.Result=Refused%20(SMTP)').Count | Should -Be 1
        @(Get-Rows $script:Http '&m.Result=Not%20a%20result').Count | Should -Be 0
        @(Get-Rows $script:Http '&q=result:refused').Count | Should -Be 1
        (Request $script:Http "/api/messages/count?$script:Period&$script:Day&f.Result=pending").Content | Should -Match '"total":1'
        (Request $script:Http "/api/messages/count?$script:Period&$script:Day&x.Result=1&m.Result=Delivered").Content | Should -Match '"total":5'
    }

    It 'filters on the result that is stored, not on one computed again' {
        $copy = New-ResultStore 'stored-result'
        try {
            Add-Results $copy
            Write-Sql $copy "UPDATE message_rollup SET family=6,result=600 WHERE identity='<delivered@invalid>'"
            $h = Start-ResultHost $copy.FilePath
            $rows = @(Get-Rows $h '&f.Result=by%20design')
            $rows.Count | Should -Be 1
            $rows[0].'Message ID' | Should -BeExactly '<delivered@invalid>'
            $rows[0].Result | Should -BeExactly 'Not sent, by design'
            @(Get-Rows $h '&m.Result=Delivered').Count | Should -Be 0
        } finally { $copy.Dispose() }
    }

    It 'leaves the value list of the result and of the marks to a request that names it, and keeps the one of the status' {
        $default = (Request $script:Http "/api/messages/facets?$script:Period&$script:Day").Content | ConvertFrom-Json
        $names = @($default.columns.PSObject.Properties.Name)
        $names | Should -Contain 'Status'
        $names | Should -Not -Contain 'Result'
        $names | Should -Not -Contain 'Marks'
        $named = (Request $script:Http "/api/messages/facets?$script:Period&$script:Day&columns=Result").Content | ConvertFrom-Json
        $values = @{}; foreach ($v in @($named.columns.Result)) { $values[[string]$v[0]] = [long]$v[1] }
        $values['Delivered'] | Should -Be 1; $values['Sent to next hop'] | Should -Be 1; $values['Refused (SMTP)'] | Should -Be 1
    }

    It 'filters on the family with the stored value, without regard to case' {
        @(Get-Rows $script:Http '&m.Family=Not%20delivered').Count | Should -Be 1
        @(Get-Rows $script:Http '&m.Family=Pending%7CDelivered').Count | Should -Be 2
        @(Get-Rows $script:Http '&f.Family=sent%20to').Count | Should -Be 1
        @(Get-Rows $script:Http '&m.Family=Refused%20(SMTP)').Count | Should -Be 1
        @(Get-Rows $script:Http '&x.Family=1&m.Family=Delivered').Count | Should -Be 5
        @(Get-Rows $script:Http '&m.Family=Not%20a%20family').Count | Should -Be 0
        @(Get-Rows $script:Http '&status=Delivered').Count | Should -Be 1
    }

    It 'filters on the value that is stored, not on one computed again' {
        $copy = New-ResultStore 'stored'
        try {
            Add-Results $copy
            Write-Sql $copy "UPDATE message_rollup SET family=6,result=600 WHERE identity='<delivered@invalid>'"
            $h = Start-ResultHost $copy.FilePath
            $rows = @(Get-Rows $h '&m.Family=Not%20sent%2C%20by%20design')
            $rows.Count | Should -Be 1
            $rows[0].'Message ID' | Should -BeExactly '<delivered@invalid>'
            @(Get-Rows $h '&m.Family=Delivered').Count | Should -Be 0
            (Request $h "/api/messages/count?$script:Period&$script:Day&m.Family=Not%20sent%2C%20by%20design").Content | Should -Match '"total":1'
        } finally { $copy.Dispose() }
    }

    It 'counts and lists the values of the family column from the stored rows' {
        $facets = (Request $script:Http "/api/messages/facets?$script:Period&$script:Day&columns=Family|Marks").Content | ConvertFrom-Json
        $values = @{}; foreach ($v in @($facets.columns.Family)) { $values[[string]$v[0]] = [long]$v[1] }
        $values['Delivered'] | Should -Be 1; $values['Not delivered'] | Should -Be 1; $values['Pending'] | Should -Be 1
        $values['No later event'] | Should -Be 1; $values['Sent to next hop'] | Should -Be 1; $values['Refused (SMTP)'] | Should -Be 1
        (Request $script:Http "/api/messages/count?$script:Period&$script:Day&m.Family=Pending").Content | Should -Match '"total":1'
    }
}

Describe 'Stored results: they follow their context' {
    It 'turns a waiting message into "no later event" when the end of the logs moves past the expiry time, in the production path' {
        $s = New-ResultStore 'expiry'
        $folder = Join-Path $script:Work 'expiry-logs'; [void][IO.Directory]::CreateDirectory($folder)
        $file = Join-Path $folder 'tracking.log'
        $head = '#Fields: date-time,event-id,message-id,internal-message-id,log-id,sender-address,recipient-address'
        try {
            [IO.File]::WriteAllLines($file, @($head,
                "$(Get-Iso $script:Epoch),RECEIVE,<wait@invalid>,1,w1,sender@invalid,r@invalid",
                "$(Get-Iso ($script:Epoch + 1000)),DEFER,<wait@invalid>,1,w2,sender@invalid,r@invalid",
                "$(Get-Iso ($script:Epoch + 7200000)),RECEIVE,<today@invalid>,2,t1,sender@invalid,r@invalid"))
            Collect-Tracking $s $folder
            (Get-Result $s '<wait@invalid>').Code | Should -Be 400
            (Get-Result $s '<today@invalid>').Code | Should -Be 402
            # Fifty hours later the log goes on with another message: the first one is not waiting any more, though no event of its own was read.
            [IO.File]::AppendAllText($file, "$(Get-Iso ($script:Epoch + 50 * 3600000)),RECEIVE,<later@invalid>,3,l1,sender@invalid,r@invalid`r`n")
            Collect-Tracking $s $folder ($script:Epoch + 60 * 3600000)
            $r = Get-Result $s '<wait@invalid>'
            $r.Family | Should -Be 3; $r.Code | Should -Be 301
            $s.Scalar('SELECT COUNT(*) FROM message_rollup_dirty', $null) | Should -Be 0
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'turns "in progress" into "no later event" as the end of the logs moves on' {
        $s = New-ResultStore 'progress'
        try {
            Write-Sql $s @"
INSERT INTO source_file(id,server,kind,path,offset,size,first_ms,last_ms,file_key) VALUES(1,'EX1','Tracking','synthetic.log',1,1,@t-86400000,@t+90000,'SYNTHETIC');
INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count) VALUES(@t,'EX1','RECEIVE','<fresh@invalid>','f1','a@invalid','b@invalid',1);
"@ @{ t = $script:Epoch }
            Reconcile $s
            (Get-Result $s '<fresh@invalid>').Code | Should -Be 402
            Write-Sql $s 'UPDATE source_file SET last_ms=@e WHERE id=1' @{ e = $script:Epoch + 20 * 60000 }
            Reconcile $s
            (Get-Result $s '<fresh@invalid>').Code | Should -Be 301
        } finally { $s.Dispose() }
    }

    It 'applies a changed expiry time' {
        $s = New-ResultStore 'expiry-setting'
        try {
            Add-Results $s
            (Get-Result $s '<deferred@invalid>').Code | Should -Be 400
            $s.SetMessageExpiry(3600000L)
            Reconcile $s
            (Get-Result $s '<deferred@invalid>').Code | Should -Be 301
            $s.SetMessageExpiry(172800000L)
            Reconcile $s
            (Get-Result $s '<deferred@invalid>').Code | Should -Be 400
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'applies a changed set of collected servers to the hand-offs' {
        $s = New-ResultStore 'servers'
        try {
            Add-Results $s
            (Get-Result $s '<relayed@invalid>').Code | Should -Be 200
            $rules = $s.ReadMailFlowRules()
            $tx = $s.Begin()
            try {
                $changed = $rules.WithConfiguration([string[]]@(), [string[]]@(), [string[]]@('EX1', 'relay.example.net'))
                [void][ExchangeLogReport.Store].GetMethod('UpdateMailFlowRules', $script:Internal).Invoke($s, @($tx, $changed))
                $s.ReconcileMessageRollups($tx); $tx.Commit()
            } finally { $tx.Dispose() }
            $r = Get-Result $s '<relayed@invalid>'
            $r.Family | Should -Be 3; $r.Code | Should -Be 300
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'applies a Discover snapshot that names an Edge server to the hand-offs' {
        $s = New-ResultStore 'edge'
        try {
            Add-Results $s
            Reconcile $s
            (Get-Result $s '<relayed@invalid>').Code | Should -Be 200
            Write-Sql $s @"
INSERT INTO discover_snapshot(id,taken_ms,imported_ms,origin) VALUES(1,@t,@t,'EdgeServer');
INSERT INTO discover_object(kind,guid,name,data,first_snapshot,last_snapshot) VALUES('EdgeServer','11111111-1111-1111-1111-111111111111','relay','{"fqdn":"relay.example.net","site":"Edge","addresses":["203.0.113.9"]}',1,1);
"@ @{ t = $script:Epoch }
            Reconcile $s
            $r = Get-Result $s '<relayed@invalid>'
            $r.Family | Should -Be 2; $r.Code | Should -Be 210
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }

    It 'recomputes the rows of an upgraded database in place, from a database that has none of the results' {
        $s = New-ResultStore 'upgrade'
        try {
            Add-Results $s
            $before = @{}; foreach ($id in '<delivered@invalid>', '<failed@invalid>', '<deferred@invalid>', '<silent@invalid>', '<relayed@invalid>', '<refused@invalid>') { $before[$id] = Get-Result $s $id }
            $path = $s.FilePath
            Write-Sql $s "UPDATE message_rollup SET family=0,result=0,sendings=1,marks=0; INSERT OR IGNORE INTO message_rollup_dirty SELECT CASE kind WHEN 0 THEN 'message' ELSE 'smtp' END,identity,msg_hash FROM message_rollup; UPDATE metadata SET value='pending' WHERE key='schema14_recompute'; DELETE FROM metadata WHERE key='result_context'"
            $s.Dispose()
            $s = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
            foreach ($id in $before.Keys) { ($before[$id] | ConvertTo-Json -Compress) | Should -BeExactly ((Get-Result $s $id) | ConvertTo-Json -Compress) -Because $id }
            $s.Query("SELECT value FROM metadata WHERE key='schema14_recompute'", $null).Rows[0][0] | Should -Be 'done'
            $s.VerifyServeRollups().Verified | Should -BeTrue
        } finally { $s.Dispose() }
    }
}
