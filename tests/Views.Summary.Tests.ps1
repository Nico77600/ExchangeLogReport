#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The summary of the views and what the data covers: the sentences (Engine.ViewSummary.cs, one per view, no figure, each fact a link), their rules on
# answers written by hand, ext.views.summary of a report of the demonstration database (a Detailed report, a Usage report, an Edge report, the summary
# switched off, an anonymised export), GET /api/summary and GET /api/coverage of the portal on the same database, and the overview of the Health view.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:Figures = $script:Assembly.GetType('ExchangeLogReport.SummaryFigures', $true)
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-summary-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:HelpPath = Join-Path $script:Root 'templates\Report.help.json'
    $script:Help = [IO.File]::ReadAllText($script:HelpPath) | ConvertFrom-Json -AsHashtable -Depth 30
    $script:Words = [Text.Json.JsonDocument]::Parse([IO.File]::ReadAllText($script:HelpPath)).RootElement.GetProperty('summary').Clone()
    $script:Places = 'overview', 'mailstats', 'queues', 'messages', 'smtpclients', 'sessions', 'issues', 'users', 'operations', 'authentication', 'adoption', 'coverage'

    # ---------------------------------------------------------------- the sentences, from answers written by hand

    function ConvertTo-Plain($Value) { [Text.Json.JsonSerializer]::Serialize($Value, [object]) | ConvertFrom-Json -AsHashtable -Depth 60 }
    function Get-Sub($Link) { if ($Link.nav.ContainsKey('sub')) { $Link.nav.sub } else { $null } }
    function Invoke-Summary([hashtable]$In) {
        $node = [Text.Json.Nodes.JsonNode]::Parse(($In | ConvertTo-Json -Depth 30 -Compress))
        try { $answer = $script:Figures.GetMethod('Build', $script:Flags).Invoke($null, @($node, $script:Words)) }
        catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
        ConvertTo-Plain $answer
    }
    function Get-Sentence([hashtable]$Answer, [string]$Id) { $found = @($Answer.items | Where-Object { $_.id -eq $Id }); if ($found.Count) { $found[0] } }
    function New-Input([hashtable]$Change = @{}) {
        $in = @{
            edge = $false; servers = @('ALPHA', 'BRAVO')
            tables = @('sessions', 'issues', 'users', 'operations', 'authentication', 'messages', 'smtpclients')
            mail = @{ available = $true; tiles = @{ late = @{ count = 0 }; unresolved = @{ count = 0 }; deferred = @{ count = 0 }; backPressure = @{ episodes = 0 } }; servers = @(@{ server = 'ALPHA'; poison = $null }, @{ server = 'BRAVO'; poison = $null }) }
            client = @{ available = $true; tiles = @{ sessionsWithFailures = 0; slowSessions = 0; failedRequests = 0; slowRequests = 0; unresolved = 0 } }
            usage = @{ available = $true; users = 5; authentication = @{ basic = 0; legacy = 0 }; old = @{ users = 0; protocols = @{} } }
            verdicts = @(@{ server = 'ALPHA'; verdict = 'In use' }, @{ server = 'BRAVO'; verdict = 'In use' })
            coverage = @{ available = $true; daysWithoutData = 0; mailLines = 10; firstLine = @{ time = 1795046400 }; lastLine = @{ time = 1795132800 } }
            withoutTls = $false
        }
        foreach ($k in $Change.Keys) { $in[$k] = $Change[$k] }
        $in
    }
    function New-Mail([hashtable]$Tiles = @{}, $Servers = $null) {
        $t = @{ late = @{ count = 0 }; unresolved = @{ count = 0 }; deferred = @{ count = 0 }; backPressure = @{ episodes = 0 } }
        foreach ($k in $Tiles.Keys) { $t[$k] = $Tiles[$k] }
        @{ available = $true; tiles = $t; servers = $(if ($null -ne $Servers) { $Servers } else { @(@{ server = 'ALPHA' }, @{ server = 'BRAVO' }) }) }
    }
    function Assert-Links($Item) {
        foreach ($l in @($Item.links)) { $Item.text.Contains($l.text) | Should -BeTrue -Because $l.text; $l.nav.view | Should -Not -BeNullOrEmpty }
    }

    # ---------------------------------------------------------------- reports and the portal on the demonstration database

    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $script:DemoEndMs = [DateTimeOffset]::new((Get-DemoEnd), [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End (Get-DemoEnd) | ConvertFrom-Json
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Database = $demo.Database
    $script:Servers = @($script:Settings.Servers.Name)
    $script:Counter = 0
    function New-Report {
        param([bool]$Detailed = $true, [bool]$Edge = $false, [hashtable]$Options = @{}, [string[]]$Servers = $null, [bool]$Anonymise = $false, [bool]$Html = $true)
        $script:Counter++
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $script:DemoEndMs + 86400000; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.Detailed = $Detailed; $q.WriteHtml = $Html; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $names = if ($Servers) { $Servers } else { $script:Servers }
        $q.ConfiguredServers = [string[]]$names; $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
        $q.Edge = $Edge; if ($Edge) { $q.EdgeServers = [string[]]$names; $q.Servers = [string[]]$names }
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work ('r{0}' -f $script:Counter)
        $q.Anonymise = $Anonymise
        foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $ext = ConvertTo-Plain $result.Ext
        $meta = $null
        if ($Html -and $result.HtmlPath) {
            $page = [IO.File]::ReadAllText($result.HtmlPath)
            $meta = [regex]::Match($page, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value | ConvertFrom-Json -AsHashtable -Depth 60
        }
        [pscustomobject]@{ Result = $result; Ext = $ext; Meta = $meta; Summary = $(if ($ext.ContainsKey('views') -and $ext.views.ContainsKey('summary')) { $ext.views.summary } else { $null }) }
    }
    function Start-Host([string[]]$Listed = @()) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 60; $o.AggregateTimeoutSeconds = 120; $o.Zone = $script:Settings.Zone
        $o.DecommissionServers = [string[]]$Listed; $o.CollectedServers = [string[]]$script:Servers
        $o.Notices = [ExchangeLogReport.ServeNotices]::new()
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        if (-not $o.Notices.Started.Wait(60000)) { throw 'The host did not start.' }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $h = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($h)
        $h
    }
    function Get-Answer($HostInfo, [string]$Path) {
        Invoke-WebRequest -Uri ($HostInfo.Url + $Path) -Headers @{ 'X-Portal-Token' = $HostInfo.Token } -SkipHttpErrorCheck -TimeoutSec 120
    }
    $today = (Get-DemoEnd).Date
    $script:Period = 'from=' + $today.AddDays(-2).ToString('yyyy-MM-ddTHH:mm:ssZ') + '&to=' + $today.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ')
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($h.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $h.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$h.Task.Wait(15000)
        }
    }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The wording' {
    It 'holds the sentence of every view and no figure, and the four reading steps open a place of a view' {
        foreach ($k in 'read', 'mail', 'client', 'usage', 'health', 'decommission') { $script:Help.summary.ContainsKey($k) | Should -BeTrue -Because $k }
        $script:Help.summary.ContainsKey('who') | Should -BeFalse
        $script:Help.summary.ContainsKey('singular') | Should -BeFalse
        @($script:Help.howToRead).Count | Should -Be 4
        foreach ($s in $script:Help.howToRead) { $s.nav.view | Should -BeIn 'mail', 'client', 'usage' }
        $script:Help.panels.selectionSays | Should -Be 'What this selection says'
    }
}

Describe 'The sentences' {
    It 'say one thing per view in the order of the views, name no figure and keep the sentence of a view that has nothing to say' {
        $a = Invoke-Summary (New-Input)
        $a.available | Should -BeTrue
        @($a.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health')
        (Get-Sentence $a 'read').text | Should -Be 'What was read: the logs of ALPHA, BRAVO, from 2026-11-19 00:00 to 2026-11-20 00:00. Every day of the period has data: What the data covers shows it log by log.'
        (Get-Sentence $a 'mail').text | Should -Be 'Mail flow: nothing needs attention: no message was late, refused, deferred or held back.'
        (Get-Sentence $a 'client').text | Should -Be 'Client access: no failed or slow client request in the logs that were read.'
        (Get-Sentence $a 'usage').text | Should -Be 'Usage: nothing needs attention: every server has real usage and no account signs in with legacy authentication.'
        (Get-Sentence $a 'health').text | Should -Be 'Health: No performance counter is collected on these servers. What the data covers says what the logs hold.'
        $a.caution | Should -BeNullOrEmpty
        foreach ($i in $a.items) { Assert-Links $i; if ($i.id -ne 'read') { $i.text | Should -Not -Match '\d' -Because $i.id } }
        (Get-Sentence $a 'health').links[0].nav.view | Should -Be 'health'
        (Get-Sentence $a 'health').links[0].nav.sub | Should -Be 'coverage'
    }

    It 'name the gaps of the logs, and the coverage that is not available' {
        $gap = Invoke-Summary (New-Input @{ coverage = @{ available = $true; daysWithoutData = 2; mailLines = 10; firstLine = @{ time = 1795046400 }; lastLine = @{ time = 1795132800 } } })
        (Get-Sentence $gap 'read').text | Should -Match 'Some days of the period have no data: see What the data covers\.$'
        (Get-Sentence $gap 'read').links[0].nav.sub | Should -Be 'coverage'
        $none = Invoke-Summary (New-Input @{ coverage = @{ available = $true; daysWithoutData = 3; mailLines = 0 } })
        (Get-Sentence $none 'read').text | Should -Match '^What was read: no log line of this period was read for ALPHA, BRAVO\. Some days'
        (Get-Sentence $none 'mail').text | Should -Be 'Mail flow: No mail log was read for these servers, so this report cannot say whether they carry mail.'
        $unknown = Invoke-Summary (New-Input @{ coverage = $null })
        (Get-Sentence $unknown 'read').text | Should -Be 'What was read: the logs of ALPHA, BRAVO. What they cover is not available for this selection.'
        @((Get-Sentence $unknown 'read').links).Count | Should -Be 0
    }

    It 'list at most six servers and say that there are others' {
        $names = 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT'
        $a = Invoke-Summary (New-Input @{ servers = $names })
        (Get-Sentence $a 'read').text | Should -Match '^What was read: the logs of ONE, TWO, THREE, FOUR, FIVE, SIX and other servers, from'
    }

    It 'make each fact of the mail flow a link to the place that proves it' {
        $mail = New-Mail @{
            late = @{ count = 4 }; unresolved = @{ count = 2; refused = 1; notDelivered = 1; pending = 0 }
            deferred = @{ count = 3; servers = 1; server = 'Alpha' }
            backPressure = @{ episodes = 1; servers = 1; server = 'Bravo'; from = 1795050000; to = 1795053600; ms = 3600000 }
        } @(@{ server = 'ALPHA'; poison = $null }, @{ server = 'BRAVO'; poison = 2 })
        $a = Invoke-Summary (New-Input @{ mail = $mail; withoutTls = $true })
        $m = Get-Sentence $a 'mail'
        $m.text | Should -Be 'Mail flow: some messages were late; some messages were refused, not delivered or are still pending; some messages were deferred, most of them on Alpha; Bravo was under back pressure; poison messages were set aside on BRAVO; some SMTP clients send mail without TLS.'
        Assert-Links $m
        @($m.links).Count | Should -Be 6
        $by = @{}; foreach ($l in $m.links) { $by[$l.text] = $l.nav }
        $by['some messages were late'].sub | Should -Be 'mailstats'
        $by['some messages were late'].focus.part | Should -Be 'ms-delivery'
        $by['some messages were refused, not delivered or are still pending'].sub | Should -Be 'messages'
        @($by['some messages were refused, not delivered or are still pending'].filters.'m.Result') | Should -Be @('Refused (SMTP)', 'Not delivered', 'Pending')
        $by['some messages were deferred'].sub | Should -Be 'queues'
        $by['some messages were deferred'].focus.part | Should -Be 'qp-alpha'
        $by['some messages were deferred'].focus.server | Should -Be 'Alpha'
        $by['Bravo was under back pressure'].focus.part | Should -Be 'qs-bravo'
        $by['Bravo was under back pressure'].focus.hour | Should -Be 1795050000
        $by['poison messages were set aside on BRAVO'].focus.part | Should -Be 'qs-bravo'
        $by['some SMTP clients send mail without TLS'].sub | Should -Be 'smtpclients'
        $by['some SMTP clients send mail without TLS'].filters.'f.TLS' | Should -Be '=No'
        $m.text | Should -Not -Match '\d'
    }

    It 'open Queues alone for back pressure on several servers, and the SMTP clients when a report has no list of messages' {
        $mail = New-Mail @{ unresolved = @{ count = 5 }; backPressure = @{ episodes = 3; servers = 2; server = 'ALPHA'; from = 1795050000 } }
        $a = Invoke-Summary (New-Input @{ mail = $mail; tables = @('users', 'operations', 'authentication') })
        $m = Get-Sentence $a 'mail'
        $m.text | Should -Be 'Mail flow: some messages were refused, not delivered or are still pending; some servers were under back pressure.'
        $m.links[0].nav.sub | Should -Be 'smtpclients'
        @($m.links[0].nav.sort) | Should -Be @('Rejected', -1)
        $m.links[1].nav.sub | Should -Be 'queues'
        $m.links[1].nav.ContainsKey('focus') | Should -BeFalse
    }

    It 'say that the mail flow is not built for one user, or not available' {
        (Get-Sentence (Invoke-Summary (New-Input @{ mail = @{ available = $false; reason = 'UserFilter' } })) 'mail').text | Should -Be 'Mail flow: not built for one user: clear the user to see it.'
        (Get-Sentence (Invoke-Summary (New-Input @{ mail = @{ available = $false; reason = 'Failed' } })) 'mail').text | Should -Be 'Mail flow: not available for this selection.'
        (Get-Sentence (Invoke-Summary (New-Input @{ client = $null })) 'client').text | Should -Be 'Client access: not available for this selection.'
    }

    It 'make each fact of client access a link, the sessions when the page has them and the operations when it has not' {
        $tiles = @{ sessionsWithFailures = 7; slowSessions = 3; failedRequests = 40; slowRequests = 9; unresolved = 4 }
        $a = Invoke-Summary (New-Input @{ client = @{ available = $true; tiles = $tiles } })
        $c = Get-Sentence $a 'client'
        $c.text | Should -Be 'Client access: some sessions have failed requests; some failures were not followed by a success; some sessions were slow.'
        Assert-Links $c
        $by = @{}; foreach ($l in $c.links) { $by[$l.text] = $l.nav }
        $by['some sessions have failed requests'].sub | Should -Be 'sessions'
        @($by['some sessions have failed requests'].filters.'m.Outcome') | Should -Be @('OK', 'OK (slow)')
        $by['some sessions have failed requests'].filters.'x.Outcome' | Should -Be '1'
        $by['some failures were not followed by a success'].sub | Should -Be 'issues'
        $by['some failures were not followed by a success'].filters.'m.Resolution' | Should -Be 'Unresolved'
        $by['some sessions were slow'].filters.'m.Outcome' | Should -Be 'OK (slow)'
        @($by['some sessions were slow'].sort) | Should -Be @('Average (ms)', -1)
        $usage = Invoke-Summary (New-Input @{ client = @{ available = $true; tiles = $tiles }; tables = @('users', 'operations', 'authentication') })
        $u = Get-Sentence $usage 'client'
        $u.text | Should -Be 'Client access: some requests failed; some failures were not followed by a success; some requests were slow.'
        $u.links[0].nav.sub | Should -Be 'operations'
        @($u.links[0].nav.sort) | Should -Be @('Failure rate (%)', -1)
        $u.links[1].nav.ContainsKey('sub') | Should -BeFalse
        $u.links[2].nav.sub | Should -Be 'operations'
    }

    It 'name the servers without real usage and the accounts on legacy authentication, and caution about the servers' {
        $in = New-Input @{
            verdicts = @(@{ server = 'ALPHA'; verdict = 'In use' }, @{ server = 'BRAVO'; verdict = 'No real usage' }, @{ server = 'CHARLIE'; verdict = 'No real usage' })
            usage = @{ available = $true; users = 9; authentication = @{ basic = 2; legacy = 5 }; old = @{ users = 1; protocols = @{ Imap4 = 1; RpcHttp = 0 } } }
        }
        $a = Invoke-Summary $in
        $u = Get-Sentence $a 'usage'
        $u.text | Should -Be 'Usage: BRAVO, CHARLIE have no real usage; some accounts still sign in with Basic; some accounts use old protocols.'
        Assert-Links $u
        $u.links[0].nav.view | Should -Be 'usage'
        $u.links[0].nav.focus.server | Should -Be 'BRAVO'
        $u.links[1].nav.sub | Should -Be 'adoption'
        $u.links[2].nav.view | Should -Be 'client'
        $u.links[2].nav.sub | Should -Be 'users'
        @($u.links[2].nav.filters.'m.Protocols') | Should -Be @('Imap4')
        $a.caution | Should -Match '^Before you decide anything about BRAVO, CHARLIE: "No real usage" is evidence, not an authorisation\.'
        $legacy = Invoke-Summary (New-Input @{ usage = @{ available = $true; users = 9; authentication = @{ basic = 0; legacy = 5 }; old = @{ users = 0 } } })
        (Get-Sentence $legacy 'usage').text | Should -Be 'Usage: some accounts still sign in with legacy authentication.'
        (Get-Sentence (Invoke-Summary (New-Input @{ usage = @{ available = $true; users = 0 } })) 'usage').text | Should -Be 'Usage: No account used these servers in the logs that were read.'
        $one = Invoke-Summary (New-Input @{ verdicts = @(@{ server = 'BRAVO'; verdict = 'No real usage' }) })
        (Get-Sentence $one 'usage').text | Should -Match '^Usage: BRAVO has no real usage'
    }

    It 'add the servers to decommission only when servers are listed, grouped by state' {
        (Get-Sentence (Invoke-Summary (New-Input)) 'decommission') | Should -BeNullOrEmpty
        (Get-Sentence (Invoke-Summary (New-Input @{ decommission = @{ available = $false; reason = 'x' } })) 'decommission') | Should -BeNullOrEmpty
        (Get-Sentence (Invoke-Summary (New-Input @{ decommission = @{ available = $true; servers = @() } })) 'decommission') | Should -BeNullOrEmpty
        $list = @(@{ server = 'ALPHA'; state = 'ready' }, @{ server = 'BRAVO'; state = 'notReady' }, @{ server = 'CHARLIE'; state = 'ready' }, @{ server = 'DELTA'; state = 'notProven' })
        $a = Invoke-Summary (New-Input @{ decommission = @{ available = $true; servers = $list } })
        @($a.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health', 'decommission')
        $d = Get-Sentence $a 'decommission'
        $d.text | Should -Be 'Servers to decommission: ready to remove: ALPHA, CHARLIE (evidence, not an authorisation); still used: BRAVO; not proven: DELTA.'
        Assert-Links $d
        @($d.links).Count | Should -Be 3
        foreach ($l in $d.links) { $l.nav.view | Should -Be 'decommission' }
    }

    It 'give an Edge report the sentences it can say: what was read with the fact that there is no client access, the mail flow and its Health, no caution' {
        $in = New-Input @{ edge = $true; mail = (New-Mail @{ received = @{ count = 3 }; sent = @{ count = 2 }; refused = @{ count = 9 } }); client = $null; usage = $null; health = $null; verdicts = @(@{ server = 'ALPHA'; verdict = 'No real usage' }); tables = @('smtpdestinations') }
        $a = Invoke-Summary $in
        @($a.items.id) | Should -Be @('read', 'mail', 'health')
        (Get-Sentence $a 'read').text | Should -Be 'What was read: the logs of ALPHA, BRAVO, from 2026-11-19 00:00 to 2026-11-20 00:00. They are Edge Transport servers: they have mail logs only, no client access. Every day of the period has data: What the data covers shows it log by log.'
        (Get-Sentence $a 'mail').text | Should -Be 'Mail flow: nothing needs attention: no message was late or deferred, and no server was under back pressure.'
        (Get-Sentence $a 'health').text | Should -Match '^Health: No performance counter is collected'
        @((Get-Sentence $a 'read').links).Count | Should -Be 0
        $a.caution | Should -BeNullOrEmpty
    }

    It 'says what needs attention at the perimeter, never the refusals, and adds the Health sentence when the Health view answers' {
        $mail = New-Mail @{ late = @{ count = 2 }; deferred = @{ count = 4; server = 'ALPHA' }; backPressure = @{ episodes = 1; servers = 1; server = 'ALPHA'; from = 100 }; refused = @{ count = 500 } } @(@{ server = 'ALPHA'; poison = 3 }, @{ server = 'BRAVO' })
        $health = @{ available = $true; collected = $true; servers = @(@{ server = 'ALPHA'; collected = $true; hoursOver = 2; worst = @{ hour = 3600 } }) }
        $a = Invoke-Summary (New-Input @{ edge = $true; mail = $mail; client = $null; usage = $null; health = $health })
        @($a.items.id) | Should -Be @('read', 'mail', 'health')
        (Get-Sentence $a 'mail').text | Should -Be 'Mail flow: some messages were late; some messages were deferred, most of them on ALPHA; ALPHA was under back pressure; poison messages were set aside on ALPHA.'
        (Get-Sentence $a 'mail').text | Should -Not -Match 'refused'
        (Get-Sentence $a 'health').text | Should -Match '^Health: ALPHA went over a threshold\.$'
        Assert-Links (Get-Sentence $a 'mail')
        Assert-Links (Get-Sentence $a 'health')
    }

    It 'stop with the missing wording named, and read a coverage digest from the coverage of the engine' {
        $broken = [Text.Json.JsonDocument]::Parse('{"read":{}}').RootElement.Clone()
        $node = [Text.Json.Nodes.JsonNode]::Parse((New-Input | ConvertTo-Json -Depth 20 -Compress))
        { try { $script:Figures.GetMethod('Build', $script:Flags).Invoke($null, @($node, $broken)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException } } | Should -Throw "*summary text 'others' is missing*"
        $coverage = [Collections.Generic.Dictionary[string, object]]::new()
        $coverage['available'] = $true; $coverage['daysWithoutData'] = 1
        $coverage['firstLine'] = @{ time = 100 }; $coverage['lastLine'] = @{ time = 200 }
        $coverage['coverage'] = @(@{ server = 'A'; family = 'Mail'; lines = 5 }, @{ server = 'A'; family = 'ClientAccess'; lines = 9 }, @{ server = 'B'; family = 'Mail'; lines = 2 })
        $digest = $script:Figures.GetMethod('CoverageDigest', $script:Flags).Invoke($null, @($coverage))
        [long]$digest['mailLines'].ToJsonString() | Should -Be 7
        [long]$digest['daysWithoutData'].ToJsonString() | Should -Be 1
        $off = [Collections.Generic.Dictionary[string, object]]::new(); $off['available'] = $false
        $script:Figures.GetMethod('CoverageDigest', $script:Flags).Invoke($null, @($off)) | Should -BeNullOrEmpty
    }
}

Describe 'The summary of a report' {
    BeforeAll {
        $script:Detailed = New-Report
        $script:Usage = New-Report -Detailed $false
    }

    It 'is written to ext.views.summary, not to ext.onboarding, one sentence per view' {
        $s = $script:Detailed.Summary
        $s.available | Should -BeTrue
        @($s.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health')
        $script:Detailed.Ext.onboarding.ContainsKey('summary') | Should -BeFalse
        $script:Detailed.Ext.onboarding.available | Should -BeTrue
        @($script:Detailed.Result.Warnings | Where-Object { $_ -like '*summary*' }).Count | Should -Be 0
        $script:Detailed.Meta.ext.views.summary.available | Should -BeTrue
    }

    It 'says what was read and names no figure outside the dates and the names of the servers' {
        $s = $script:Detailed.Summary
        (Get-Sentence $s 'read').text | Should -Match '^What was read: the logs of DEMO01, DEMO02, DEMO03, from \d{4}-\d\d-\d\d \d\d:\d\d to \d{4}-\d\d-\d\d \d\d:\d\d\. Some days of the period have no data: see What the data covers\.$'
        foreach ($i in $s.items) { if ($i.id -ne 'read') { ($i.text -replace 'DEMO0\d', '') | Should -Not -Match '\d' -Because $i.id } }
        ($s.caution -replace 'DEMO0\d', '' -replace 'chapter 4, step 6', '') | Should -Not -Match '\d'
    }

    It 'links the facts of the demonstration database to places the Detailed report has, and the servers without real usage' {
        $s = $script:Detailed.Summary
        foreach ($i in $s.items) { Assert-Links $i }
        $usage = Get-Sentence $s 'usage'
        $usage.text | Should -Match 'DEMO03 has no real usage'
        $usage.links[0].nav.focus.server | Should -Be 'DEMO03'
        $s.caution | Should -Match '^Before you decide anything about DEMO03:'
        (Get-Sentence $s 'health').text | Should -Match '^Health: No performance counter is collected'
        $places = @($s.items | ForEach-Object { $_.links } | ForEach-Object { Get-Sub $_ } | Where-Object { $_ })
        foreach ($p in $places) { $p | Should -BeIn $script:Places }
    }

    It 'leaves out the links to the lists that a Usage report does not have' {
        $s = $script:Usage.Summary
        @($s.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health')
        $places = @($s.items | ForEach-Object { $_.links } | ForEach-Object { Get-Sub $_ } | Where-Object { $_ })
        foreach ($p in $places) { $p | Should -Not -BeIn 'messages', 'sessions', 'issues' }
        foreach ($i in $s.items) { Assert-Links $i }
    }

    It 'is not written when the report has no page or the summary is off' {
        (New-Report -Options @{ Summary = $false }).Summary | Should -BeNullOrEmpty
        (New-Report -Html $false).Summary | Should -BeNullOrEmpty
        (New-Report -Options @{ Summary = $false }).Ext.onboarding.options.summary | Should -BeFalse
    }

    It 'gives an Edge report the sentences of an Edge report' {
        $edge = New-Report -Edge $true -Servers @('DEMO01')
        @($edge.Summary.items.id) | Should -Be @('read', 'mail', 'health')
        (Get-Sentence $edge.Summary 'read').text | Should -Match 'They are Edge Transport servers: they have mail logs only, no client access\.'
        (Get-Sentence $edge.Summary 'mail').text | Should -Match '^Mail flow: '
        (Get-Sentence $edge.Summary 'mail').text | Should -Not -Match 'This is an Edge server'
        (Get-Sentence $edge.Summary 'health').text | Should -Match '^Health: '
        $edge.Result.Edge | Should -BeTrue
        $edge.Summary.caution | Should -BeNullOrEmpty
        $edge.Ext.ContainsKey('views') | Should -BeTrue
        $edge.Ext.views.ContainsKey('health') | Should -BeTrue
        $edge.Ext.views.ContainsKey('databases') | Should -BeFalse
    }

    It 'adds the servers to decommission when the configuration lists them' {
        $listed = New-Report -Options @{ DecommissionServers = [string[]]@('DEMO03') }
        @($listed.Summary.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health', 'decommission')
        (Get-Sentence $listed.Summary 'decommission').text | Should -Match '^Servers to decommission: (ready to remove|still used|not proven): DEMO03'
    }

    It 'is accepted by an anonymised export, which keeps its words and the names of the servers' {
        $anon = New-Report -Anonymise $true
        $anon.Summary.available | Should -BeTrue
        @($anon.Summary.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health')
        (Get-Sentence $anon.Summary 'read').text | Should -Match '^What was read: the logs of DEMO01, DEMO02, DEMO03'
    }

    It 'carries the overview of the Health view: no counter is collected, and none for an Edge report' {
        $h = $script:Detailed.Ext.views.health
        $h.available | Should -BeTrue
        $h.collected | Should -BeFalse
        $h.hoursOver | Should -Be 0
        @($h.servers | Where-Object { $_.collected }).Count | Should -Be 0
    }
}

Describe 'The portal answers' {
    BeforeAll {
        $script:Http = Start-Host
        $script:SummaryRaw = Get-Answer $script:Http "/api/summary?$script:Period"
        $script:Summary = ($script:SummaryRaw.Content | ConvertFrom-Json -AsHashtable -Depth 30)
        $script:CoverageRaw = Get-Answer $script:Http "/api/coverage?$script:Period"
        $script:Coverage = ($script:CoverageRaw.Content | ConvertFrom-Json -AsHashtable -Depth 30)
    }

    It 'gives the summary of the selection with the sentences of a Detailed report' {
        [int]$script:SummaryRaw.StatusCode | Should -Be 200
        $script:Summary.available | Should -BeTrue
        @($script:Summary.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health')
        (Get-Sentence $script:Summary 'read').text | Should -Match '^What was read: the logs of DEMO01, DEMO02, DEMO03, from \d{4}-\d\d-\d\d \d\d:\d\d to \d{4}-\d\d-\d\d \d\d:\d\d\.'
        foreach ($i in $script:Summary.items) { Assert-Links $i; if ($i.id -ne 'read') { ($i.text -replace 'DEMO0\d', '') | Should -Not -Match '\d' -Because $i.id } }
        (Get-Sentence $script:Summary 'usage').text | Should -Match 'DEMO03 has no real usage'
        $script:Summary.caution | Should -Match '^Before you decide anything about DEMO03:'
    }

    It 'says in the Portal what the report says of the same period, sentence for sentence in kind' {
        $report = (New-Report).Summary
        foreach ($id in 'mail', 'client', 'usage', 'health') {
            @((Get-Sentence $script:Summary $id).links | ForEach-Object { Get-Sub $_ }) | Should -Be @((Get-Sentence $report $id).links | ForEach-Object { Get-Sub $_ }) -Because $id
        }
    }

    It 'gives what the data covers as ext.onboarding of a report holds it, for the selection' {
        [int]$script:CoverageRaw.StatusCode | Should -Be 200
        $c = $script:Coverage
        $c.available | Should -BeTrue
        $c.periodDays | Should -BeGreaterOrEqual 3
        @($c.coverage).Count | Should -Be 6
        foreach ($line in $c.coverage) { @($line.days).Count | Should -Be $c.periodDays }
        @($c.coverage | Where-Object { $_.server -eq 'DEMO03' -and $_.family -eq 'Mail' })[0].noiseOnly | Should -BeTrue
        @($c.coverage | Where-Object { $_.server -eq 'DEMO01' -and $_.family -eq 'ClientAccess' })[0].lines | Should -BeGreaterThan 0
        $c.firstLine.server | Should -Not -BeNullOrEmpty
        $c.firstDay | Should -Match '^\d{4}-\d\d-\d\d$'
    }

    It 'narrows the coverage to the server of the selection' {
        $one = ((Get-Answer $script:Http "/api/coverage?$script:Period&server=demo01").Content | ConvertFrom-Json -AsHashtable -Depth 30)
        @($one.coverage).Count | Should -Be 2
        @($one.coverage.server | Select-Object -Unique) | Should -Be @('DEMO01')
    }

    It 'answers the summary and the coverage again from the cache, and refuses a parameter that is not of a selection' {
        $again = Get-Answer $script:Http "/api/summary?$script:Period"
        $script:SummaryRaw.Content | Should -Match '^{"cached":false,'
        $again.Content | Should -Match '^{"cached":true,'
        [int](Get-Answer $script:Http "/api/summary?$script:Period&part=quick").StatusCode | Should -Be 400
        [int](Get-Answer $script:Http "/api/coverage?$script:Period&direction=Inbound").StatusCode | Should -Be 400
    }

    It 'reuses the answers that the views already hold in the cache for the same selection, and says the same bytes as without them' {
        $reads = [ExchangeLogReport.ServeHost].Assembly.GetType('ExchangeLogReport.ServeRead').GetField('KeptReads', [Reflection.BindingFlags]'Static,NonPublic,Public')
        $cold = Start-Host @('DEMO03')
        $before = [long]$reads.GetValue($null)
        $first = Get-Answer $cold "/api/summary?$script:Period"
        [int]$first.StatusCode | Should -Be 200
        ([long]$reads.GetValue($null) - $before) | Should -Be 0 -Because 'nothing was asked of the views before it'
        $warm = Start-Host @('DEMO03')
        foreach ($path in "/api/views/mail?$script:Period&part=quick", "/api/views/mail?$script:Period&part=pressure", "/api/views/client?$script:Period", "/api/views/usage?$script:Period",
            "/api/views/health?$script:Period", "/api/overview/servers?$script:Period", "/api/decommission?$script:Period") { [int](Get-Answer $warm $path).StatusCode | Should -Be 200 -Because $path }
        $before = [long]$reads.GetValue($null)
        $second = Get-Answer $warm "/api/summary?$script:Period"
        [int]$second.StatusCode | Should -Be 200
        ([long]$reads.GetValue($null) - $before) | Should -Be 7 -Because 'the two parts of the mail flow, client access, usage, health, the servers and the decommission'
        $second.Content | Should -BeExactly $first.Content
    }

    It 'computes only the part of the mail flow that the cache does not hold, and the whole answer when it holds none' {
        $reads = [ExchangeLogReport.ServeHost].Assembly.GetType('ExchangeLogReport.ServeRead').GetField('KeptReads', [Reflection.BindingFlags]'Static,NonPublic,Public')
        $plain = Get-Answer $script:Http "/api/summary?$script:Period&server=DEMO01"
        foreach ($part in 'quick', 'pressure') {
            $one = Start-Host
            [int](Get-Answer $one "/api/views/mail?$script:Period&server=DEMO01&part=$part").StatusCode | Should -Be 200
            $before = [long]$reads.GetValue($null)
            $got = Get-Answer $one "/api/summary?$script:Period&server=DEMO01"
            ([long]$reads.GetValue($null) - $before) | Should -Be 1 -Because $part
            $got.Content | Should -BeExactly $plain.Content -Because $part
        }
    }

    It 'refuses a selection of more than the days a module reads' {
        $long = 'from=' + (Get-DemoEnd).Date.AddDays(-60).ToString('yyyy-MM-ddTHH:mm:ssZ') + '&to=' + (Get-DemoEnd).Date.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ')
        [int](Get-Answer $script:Http "/api/summary?$long").StatusCode | Should -Be 422
        [int](Get-Answer $script:Http "/api/coverage?$long").StatusCode | Should -Be 422
    }

    It 'adds the servers to decommission when the configuration lists them' {
        $listed = Start-Host @('DEMO03')
        $a = ((Get-Answer $listed "/api/summary?$script:Period").Content | ConvertFrom-Json -AsHashtable -Depth 30)
        @($a.items.id) | Should -Be @('read', 'mail', 'client', 'usage', 'health', 'decommission')
    }

    It 'does not change the description of the portal: its onboarding entry still says the sentences are not carried' {
        $meta = (Get-Answer $script:Http "/api/report-meta?$script:Period").Content | ConvertFrom-Json -AsHashtable -Depth 30
        $meta.ext.onboarding | ConvertTo-Json -Compress | Should -Be '{"available":true,"options":{"summary":false,"howToRead":"FirstVisit"}}'
    }

    It 'says that no counter is collected, with the hours and the counters answering for no server' {
        $h = (Get-Answer $script:Http "/api/views/health?$script:Period").Content | ConvertFrom-Json -AsHashtable
        $h.available | Should -BeTrue
        $h.collected | Should -BeFalse
        $h.hoursOver | Should -Be 0
        @($h.servers | Where-Object { $_.collected }).Count | Should -Be 0
        $hours = (Get-Answer $script:Http "/api/health/hours?$script:Period").Content | ConvertFrom-Json -AsHashtable
        $hours.available | Should -BeTrue
        @($hours.servers | Where-Object { $_.collected }).Count | Should -Be 0
        $counters = (Get-Answer $script:Http "/api/health/counters?$script:Period").Content | ConvertFrom-Json -AsHashtable
        @($counters.servers | ForEach-Object { $_.rows } | Where-Object { $_ }).Count | Should -Be 0
    }

    It 'compiles the source of the summary for the report and the portal and not for a collection' {
        $flavours = Get-EngineSourceFlavours 'Engine.ViewSummary.cs'
        $flavours.Collection | Should -BeFalse
        $flavours.Report | Should -BeTrue
        $flavours.Portal | Should -BeTrue
    }
}
