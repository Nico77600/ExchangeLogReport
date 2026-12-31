#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The three portal calls of the modules, with the extra parameter each one takes (read at discovery by the cases below).
$script:Routes = @(
    @{ Name = 'smtp statistics'; Path = '/api/smtp/statistics'; Extra = 'direction=Receive' }
    @{ Name = 'queues'; Path = '/api/queues'; Extra = $null }
    @{ Name = 'user timeline'; Path = '/api/users/YWxpY2VAY29udG9zby5leGFtcGxl/timeline'; Extra = 'orderFrom=2026-10-14T00%3A00%3A00Z&orderTo=2026-10-15T00%3A00%3A00Z' }
)

# The routes of the views: each one that is not built yet answers that it is not available, through the pipeline of the other routes.
$script:ViewRoutes = @('/api/views/mail', '/api/views/client', '/api/views/usage', '/api/views/health', '/api/usage/trends', '/api/decommission', '/api/summary',
    '/api/coverage', '/api/health/hours', '/api/health/counters', '/api/health/databases', '/api/queues/database') | ForEach-Object { @{ Path = $_ } }

# The shared vocabulary, the classes of the columns, the hooks, the stub files and the portal routes that several parts of the engine agree on.
# Everything here is neutral: no stub produces a figure, and the product behaves as before.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:Work = Join-Path $script:Root ('bin\t\c' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Pending = $null
    $script:Epoch = 1792000000000L

    # A fresh store of the current schema: every dataset of a report exists in it, empty.
    function New-ContractStore([string]$Name) { [ExchangeLogReport.Store]::new((Join-Path $script:Work "$Name.sqlite"), $false, 'synthetic') }
    function Invoke-Internal([string]$TypeName, [string]$Method, $Instance, [object[]]$Arguments = @()) {
        $type = $script:Assembly.GetType($TypeName, $true)
        $m = $type.GetMethod($Method, $script:Internal)
        if (-not $m) { throw "Method $Method of $TypeName not found." }
        try { $m.Invoke($Instance, $Arguments) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    function Get-ReportSchema($Store, [bool]$Edge) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:Epoch; $q.EndMs = $script:Epoch + 86400000
        $q.OutputFolder = Join-Path $script:Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.Edge = $Edge
        if ($Edge) { $q.EdgeServers = [string[]]@('EX1'); $q.ConfiguredServers = [string[]]@('EX1') }
        [ExchangeLogReport.ReportBuilder]::Build($Store, $q)
    }
    function Start-ContractHost([string]$Path) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json')
        $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 10; $o.AggregateTimeoutSeconds = 10; $o.MaxConcurrency = 4
        $o.Zone = [TimeZoneInfo]::Utc
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
            if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Host stopped before ready.' }
            if ($wait.Elapsed.TotalSeconds -gt 15) { throw 'Ready timeout.' }
            Start-Sleep -Milliseconds 20
        }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $hostInfo = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($hostInfo)
        $hostInfo
    }
    function Request([string]$Path, [bool]$Token = $true, [string]$Method = 'GET') {
        $headers = @{}
        if ($Token) { $headers['X-Portal-Token'] = $script:Http.Token }
        Invoke-WebRequest -Uri ($script:Http.Url + $Path) -Headers $headers -Method $Method -SkipHttpErrorCheck -TimeoutSec 20
    }

    $script:Store = New-ContractStore 'contracts'
    $script:Http = Start-ContractHost $script:Store.FilePath
    $script:Period = 'from=2026-10-14T00%3A00%3A00Z&to=2026-10-16T00%3A00%3A00Z'

    # Every column of every dataset of the report, in order, with its class: a column that is not here fails the test, so a new column is
    # reviewed (a figure, a time or a fixed vocabulary is none; a name, an address, an identifier or text taken from the logs is not).
    $script:Columns = [ordered]@{
        servers = @'
Server|host
Verdict|none
Real users|none
Requests|none
Failed requests|none
Unresolved failures|none
Protocols|none
First activity|none
Last activity|none
Active days|none
SMTP received|none
SMTP sent|none
SMTP rejected|none
Messages|none
Deliveries|none
Message failures|none
Protocol detail|text
'@
        daily = @'
Day|none
Server|host
Real users|none
Requests|none
Failed requests|none
SMTP received|none
SMTP sent|none
Messages|none
'@
        users = @'
User|account
Mailbox|account
Protocols|none
Clients|none
Servers|host
Requests|none
Failed requests|none
Unresolved failures|none
Active days|none
First seen|none
Last seen|none
Last client IP|ip
Last user agent|text
Protocol detail|text
Clients and devices|text
Authentication|none
Identifiers|text
Devices|text
Device timeline|text
'@
        clients = @'
User|account
Protocol|none
Client|none
Device type|none
Device ID|device
Client IPs|ip
Servers|host
Requests|none
Failures|none
Active days|none
First seen|none
Last seen|none
User agent|text
Authentication|none
Device|device
Device identifier|device
Identified by|none
'@
        operations = @'
Protocol|none
Operation|none
Requests|none
Share of protocol (%)|none
Failures|none
Failure rate (%)|none
Slow|none
Average (ms)|none
Max (ms)|none
Servers|host
'@
        authentication = @'
Protocol|none
Authentication|none
OAuth possible|none
Users|none
Clients|none
Devices|none
Requests|none
Failed requests|none
Active days|none
First seen|none
Last seen|none
Servers|host
Clients detail|text
'@
        smtpclients = @'
Remote IP|ip
HELO|host
Servers|host
Connectors|connector
Transactions|none
Accepted|none
Rejected|none
Deferred|none
Not completed|none
Recipients|none
Senders|address
TLS|none
Authentication|none
First seen|none
Last seen|none
Last error|text
Transactions detail|text
Authentication mechanism|none
Authentication result|none
Last AUTH attempt|none
Authenticated users|account
Identity evidence|text
Transactions without authenticated user|none
'@
        smtpdestinations = @'
Remote IP|ip
Remote host|host
Connector|connector
Servers|host
Transactions|none
Sent|none
Deferred|none
Failed|none
Not completed|none
Recipients|none
Senders|address
TLS|none
First seen|none
Last seen|none
Last error|text
Transactions detail|text
'@
        sessions = @'
Start|none
End|none
Duration|none
Outcome|none
User|account
Protocol|none
Client|none
Client IP|ip
Front ends|host
Back ends|host
Requests|none
Failures|none
Slow|none
Average (ms)|none
Max (ms)|none
Operations|none
Last error|text
Software|none
Client mode|none
Device ID|device
Mailbox|account
Connections|none
First error|text
User agent|text
Session ID|none
Authentication|none
Timeline|text
Device|device
Device identifier|device
'@
        issues = @'
Time|none
Server|host
Source|none
Protocol|none
User|account
Mailbox|account
Client IP|ip
Client|none
Method|none
URL|text
Action|none
Status|none
Sub-status|none
Win32 status|none
Back-end status|none
Error code|none
Target server|host
Authentication|none
Duration (ms)|none
Outcome|none
Resolution|none
Recovered after|none
Request ID|text
User agent|text
Errors|text
'@
        messages = @'
First event|none
Last event|none
Duration|none
Status|none
Sender|address
Recipients|address
Recipient count|none
Delivered|none
Failed|none
Subject|subject
Size (KB)|none
Direction|none
Servers|host
Events|none
SMTP sessions|none
Message ID|text
Route|text
SMTP transcripts|text
Result|text
Family|none
Result code|none
Sendings|none
Marks|none
Status (3.1)|none
Recipient results|text
Report of|text
Reported by|text
Chronology|text
Deferrals|none
'@
        smtp = @'
Time|none
End|none
Server|host
Direction|none
Role|none
Connector|connector
Remote|ip
Local|ip
HELO|host
TLS|none
Authentication|none
Mail from|address
Recipient count|none
Recipients|address
Message ID|text
Status|none
Response|text
Session ID|text
Transcript|text
Authentication mechanism|none
Authentication result|none
Last AUTH attempt|none
Authenticated user|account
Identity evidence|text
'@
    }
    # The columns the portal lists for a dataset that the report does not have (the portal reads the same datasets from the database).
    $script:PortalOnly = @{
        smtpclients = @('Server|host', 'Direction|none', 'Role|none', 'Connector|connector', 'Authenticated user|account',
            'Authentication mechanisms|none', 'Authentication results|none', 'AUTH attempt outcomes|none')
        messages = @('Kind|none', 'Events count|none')
        smtp = @()
    }
    function Get-Expected([string]$Dataset) {
        $script:Columns[$Dataset] -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $name, $class = $_ -split '\|'; [pscustomobject]@{ Name = $name; Class = $class } }
    }
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { [void](Invoke-WebRequest -Uri ($h.Url + '/api/shutdown') -Headers @{ 'X-Portal-Token' = $h.Token } -Method POST -SkipHttpErrorCheck -TimeoutSec 15) } catch { }
            if (-not $h.Task.Wait(10000)) { throw 'Serve did not stop cleanly.' }
        }
        $h.Task.GetAwaiter().GetResult()
    }
    if ($script:Store) { $script:Store.Dispose() }
    if ($script:Pending) { $script:Pending.Store.Dispose() }
    if ($script:Work) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Result vocabulary' {
    It 'pins every number of the result families' {
        $expected = [ordered]@{ None = 0; Delivered = 1; SentToNextHop = 2; EndNotVisible = 3; Pending = 4; NotDelivered = 5; NotSentByDesign = 6; RefusedAtTheDoor = 7; NotARecipient = 8 }
        $actual = [ordered]@{}
        foreach ($name in [Enum]::GetNames([ExchangeLogReport.ResultFamily])) { $actual[$name] = [int][ExchangeLogReport.ResultFamily]::$name }
        ($actual.GetEnumerator() | Sort-Object Value | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ',' | Should -BeExactly (($expected.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ',')
    }

    It 'pins every number of the result codes' {
        $expected = @{
            Unknown = 0; DeliveredToMailbox = 100; DuplicateIgnored = 101; NextHop = 200; NextHopOutside = 201; NextHopExchangeOnline = 202; NextHopEdge = 210
            CollectedServerNoEvent = 300; ReceivedNoLaterEvent = 301; DelayedInQueue = 400; AwaitingModeration = 401; InProgress = 402
            RejectedByTransportRule = 500; RejectedByDestination = 501; RecipientNotFound = 502; MailboxFull = 503; NotAllowed = 504; Expired = 505
            ModeratorRejected = 506; ModerationExpired = 507; DeletedByRuleOrAgent = 508; Poison = 509; CouldNotBeDelivered = 599; SuppressedByDesign = 600
            SmtpRejected = 700; SmtpRetryAsked = 701; SmtpNotCompleted = 702; ListExpanded = 800; AddressResolved = 801; Redirected = 802
        }
        $names = [Enum]::GetNames([ExchangeLogReport.ResultCode])
        $names.Count | Should -Be $expected.Count
        foreach ($name in $names) { [int][ExchangeLogReport.ResultCode]::$name | Should -Be $expected[$name] -Because $name }
    }

    It 'pins every mark and keeps them independent bits' {
        $expected = @{ None = 0; SeveralSendings = 1; DifferentMessages = 2; NotSure = 4; ContradictoryEvents = 8; CutInStorage = 16; SmtpLinkedIgnoringCase = 32
            NonDeliveryReport = 256; DelayReport = 512; JournalReport = 1024; ApprovalRequest = 2048; HasReport = 4096 }
        $names = [Enum]::GetNames([ExchangeLogReport.MessageMarks])
        $names.Count | Should -Be $expected.Count
        foreach ($name in $names) { [int][ExchangeLogReport.MessageMarks]::$name | Should -Be $expected[$name] -Because $name }
        [ExchangeLogReport.MessageMarks].GetCustomAttributes([FlagsAttribute], $false).Count | Should -Be 1
        $bits = @($names | Where-Object { $_ -ne 'None' } | ForEach-Object { [int][ExchangeLogReport.MessageMarks]::$_ })
        ($bits | ForEach-Object { [Convert]::ToString($_, 2).TrimStart('0').Length - 1 } | Select-Object -Unique).Count | Should -Be $bits.Count
        @($bits | Where-Object { ($_ -band ($_ - 1)) -ne 0 }).Count | Should -Be 0
    }

    It 'gives every code the family of its hundred' {
        foreach ($code in [Enum]::GetValues([ExchangeLogReport.ResultCode])) {
            $family = Invoke-Internal 'ExchangeLogReport.ResultModel' 'FamilyOf' $null @($code)
            [int]$family | Should -Be ([Math]::Floor([int]$code / 100)) -Because "$code"
            [Enum]::IsDefined([ExchangeLogReport.ResultFamily], $family) | Should -BeTrue -Because "$code"
        }
    }

    It 'reads Sent to next hop for every last hand-off, Sent to Edge for a certain Edge, and never Sent outside' {
        $label = { param($code) Invoke-Internal 'ExchangeLogReport.ResultModel' 'Label' $null @([ExchangeLogReport.ResultCode]::$code) }
        foreach ($code in 'NextHop', 'NextHopOutside', 'NextHopExchangeOnline') { & $label $code | Should -BeExactly 'Sent to next hop' -Because $code }
        & $label 'NextHopEdge' | Should -BeExactly 'Sent to Edge'
        foreach ($code in [Enum]::GetNames([ExchangeLogReport.ResultCode])) {
            & $label $code | Should -Not -Match 'outside' -Because "$code is never a pill about the outside"
        }
        foreach ($family in [Enum]::GetValues([ExchangeLogReport.ResultFamily])) {
            Invoke-Internal 'ExchangeLogReport.ResultModel' 'FamilyLabel' $null @($family) | Should -Not -Match 'outside'
        }
    }

    It 'maps the statuses of the earlier rules to a family, whatever their case' {
        $map = [ordered]@{
            'Delivered' = 'Delivered'; 'sent to external' = 'SentToNextHop'; 'Delivered and sent to external' = 'Delivered'; 'HANDED OFF' = 'SentToNextHop'
            'Delivered and handed off' = 'Delivered'; 'Handed off outside collection' = 'SentToNextHop'; 'In transit' = 'EndNotVisible'; 'Deferred' = 'Pending'
            'Failed' = 'NotDelivered'; 'Partially failed' = 'NotDelivered'; 'Poison' = 'NotDelivered'; 'Dropped' = 'NotDelivered'; 'Partially dropped' = 'NotDelivered'
            'Suppressed' = 'NotSentByDesign'; 'Suppressed (by design)' = 'NotSentByDesign'
            'Deferred (SMTP)' = 'RefusedAtTheDoor'; 'rejected (smtp)' = 'RefusedAtTheDoor'; 'Not completed (SMTP)' = 'RefusedAtTheDoor'; 'Something else' = 'None'
        }
        foreach ($status in $map.Keys) {
            [string](Invoke-Internal 'ExchangeLogReport.ResultModel' 'FamilyOfLegacyStatus' $null @($status)) | Should -BeExactly $map[$status] -Because $status
        }
        [string](Invoke-Internal 'ExchangeLogReport.ResultModel' 'FamilyOfLegacyStatus' $null @($null)) | Should -BeExactly 'None'
    }

    It 'reads statuses, classes and identifiers the same under a culture with a dotted and a dotless I' {
        $thread = [Threading.Thread]::CurrentThread
        $saved = $thread.CurrentCulture
        $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
        try {
            [string](Invoke-Internal 'ExchangeLogReport.ResultModel' 'FamilyOfLegacyStatus' $null @('In transit')) | Should -BeExactly 'EndNotVisible'
            [string](Invoke-Internal 'ExchangeLogReport.ResultModel' 'FamilyOfLegacyStatus' $null @('Handed off outside collection')) | Should -BeExactly 'SentToNextHop'
            [ExchangeLogReport.ColumnClasses]::Of('users', 'Identifiers') | Should -BeExactly 'text'
            [ExchangeLogReport.ColumnClasses]::Of('USERS', 'identifiers') | Should -BeExactly 'text'
            $upper = Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Compute' $null @('IVAN@CONTOSO.EXAMPLE', 'Mapi', '10.0.0.1', 'OUTLOOK', $null, $null, $null)
            $lower = Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Compute' $null @('ivan@contoso.example', 'Mapi', '10.0.0.1', 'outlook', $null, $null, $null)
            $upper.Id | Should -BeExactly $lower.Id
        } finally { $thread.CurrentCulture = $saved }
    }

    It 'pins the version of the rules, the column classes and the statistics classes' {
        $type = $script:Assembly.GetType('ExchangeLogReport.ResultModel')
        $type.GetField('RulesVersion', $script:Internal).GetRawConstantValue() | Should -Be 2
        $names = [ExchangeLogReport.ColumnClass].GetFields() | ForEach-Object { "$($_.Name)=$($_.GetRawConstantValue())" }
        ($names | Sort-Object) -join ',' | Should -BeExactly 'Account=account,Address=address,Connector=connector,Device=device,Domain=domain,Host=host,Ip=ip,None=none,Subject=subject,Text=text'
        ([ExchangeLogReport.StatClasses]::DurationMs -join ',') | Should -BeExactly '1000,2000,5000,10000,30000,60000,300000,900000,3600000'
        ([ExchangeLogReport.StatClasses]::SizeKb -join ',') | Should -BeExactly '10,100,1024,10240,25600'
    }

    It 'gives no result for a message without a journey and without rules' {
        $context = [Activator]::CreateInstance([ExchangeLogReport.Store].Assembly.GetType('ExchangeLogReport.ResultContext', $true))
        $result = Invoke-Internal 'ExchangeLogReport.ResultModel' 'ClassifyJourney' $null @($null, $context)
        [string]$result.Family | Should -BeExactly 'None'
        [string]$result.Code | Should -BeExactly 'Unknown'
        $result.Sendings | Should -Be 1
        $result.SendingList.Count | Should -Be 0
    }
}

Describe 'Column classes' {
    It 'gives every column of every dataset of a Detailed report a class, as the table says' {
        $result = Get-ReportSchema $script:Store $false
        @($result.Schema.Keys | Sort-Object) -join ',' | Should -BeExactly ((@('servers', 'daily', 'users', 'clients', 'operations', 'authentication', 'smtpclients', 'sessions', 'issues', 'messages', 'smtp') | Sort-Object) -join ',')
        foreach ($name in $result.Schema.Keys) {
            $expected = @(Get-Expected $name)
            $actual = @($result.Schema[$name])
            ($actual | ForEach-Object Name) -join '|' | Should -BeExactly (($expected | ForEach-Object Name) -join '|') -Because "the columns of $name are not in the table"
            for ($i = 0; $i -lt $actual.Count; $i++) {
                $actual[$i].Class | Should -BeExactly $expected[$i].Class -Because "$name / $($actual[$i].Name)"
                [ExchangeLogReport.ColumnClasses]::Of($name, $actual[$i].Name) | Should -BeExactly $expected[$i].Class
            }
        }
    }

    It 'gives every column of an Edge report a class, as the table says' {
        $result = Get-ReportSchema $script:Store $true
        @($result.Schema.Keys | Sort-Object) -join ',' | Should -BeExactly ((@('servers', 'daily', 'smtpclients', 'smtpdestinations', 'messages', 'smtp') | Sort-Object) -join ',')
        $clientAccess = 'Real users', 'Requests', 'Failed requests', 'Unresolved failures', 'Protocols', 'Protocol detail'
        foreach ($name in $result.Schema.Keys) {
            $expected = @(Get-Expected $name | Where-Object { $_.Name -notin $clientAccess -or $name -notin 'servers', 'daily' })
            # The side of a client or a destination (the Internet, or your organization) is a fixed vocabulary, in the page and not in the CSV file.
            if ($name -in 'smtpclients', 'smtpdestinations') { $expected += [pscustomobject]@{ Name = 'Side'; Class = 'none' } }
            $actual = @($result.Schema[$name])
            ($actual | ForEach-Object Name) -join '|' | Should -BeExactly (($expected | ForEach-Object Name) -join '|') -Because "the columns of $name are not in the table"
            for ($i = 0; $i -lt $actual.Count; $i++) { $actual[$i].Class | Should -BeExactly $expected[$i].Class -Because "$name / $($actual[$i].Name)" }
        }
    }

    It 'treats a column that is not listed as none and does not depend on case' {
        [ExchangeLogReport.ColumnClasses]::Of('users', 'Some new column') | Should -BeExactly 'none'
        [ExchangeLogReport.ColumnClasses]::Of('nothing', 'User') | Should -BeExactly 'none'
        [ExchangeLogReport.ColumnClasses]::Of('USERS', 'last client ip') | Should -BeExactly 'ip'
        [ExchangeLogReport.ColumnClasses]::Of($null, 'User') | Should -BeExactly 'none'
        [ExchangeLogReport.Column]::new('x', 'text').Class | Should -BeExactly 'none'
    }

    It 'keeps the columns the report always had, in their order, with their kind and visibility' {
        $result = Get-ReportSchema $script:Store $false
        $users = @($result.Schema['users'])
        $users[0].Name | Should -BeExactly 'User'
        $users.Count | Should -Be 19
        ($users | Where-Object { -not $_.Grid } | ForEach-Object Name) -join ',' | Should -BeExactly 'Protocol detail,Clients and devices,Identifiers,Devices,Device timeline'
        ($users | Where-Object { -not $_.Csv } | ForEach-Object Name) -join ',' | Should -BeExactly 'Protocol detail,Clients and devices,Identifiers,Devices,Device timeline'
        $users[11].Kind | Should -BeExactly 'text'
        $users[9].Kind | Should -BeExactly 'time'
    }

    It 'lists in the portal description the columns of the report with their class, the help data, and the summaries of the modules' {
        $response = Request "/api/report-meta?$script:Period"
        $response.StatusCode | Should -Be 200
        $meta = $response.Content | ConvertFrom-Json -AsHashtable
        foreach ($key in 'served', 'title', 'toolVersion', 'datasets', 'data', 'notes', 'periodStart', 'periodEnd', 'configuredServers') { $meta.ContainsKey($key) | Should -BeTrue -Because $key }
        foreach ($name in $meta.datasets.Keys) {
            $known = @(Get-Expected $name) + @($script:PortalOnly[$name] | ForEach-Object { if ($_) { $n, $c = $_ -split '\|'; [pscustomobject]@{ Name = $n; Class = $c } } })
            foreach ($column in $meta.datasets[$name].columns) {
                foreach ($key in 'name', 'kind', 'grid', 'class') { $column.ContainsKey($key) | Should -BeTrue -Because "$name / $key" }
                $entry = @($known | Where-Object Name -EQ $column.name)
                $entry.Count | Should -Be 1 -Because "the portal column $name / $($column.name) is not in the table"
                $column.class | Should -BeExactly $entry[0].Class -Because "$name / $($column.name)"
            }
        }
        foreach ($key in 'help', 'reasons', 'longRunningPatterns') { $meta.ContainsKey($key) | Should -BeTrue -Because $key }
        $meta.help.terms.Count | Should -BeGreaterThan 0
        $meta.reasons.version | Should -Be 1
        (@($meta.ext.Keys) | Sort-Object) -join ',' | Should -BeExactly 'devices,mailStatistics,onboarding,queues'
        $meta.ext.devices.available | Should -BeTrue -Because 'the portal reads the device timelines of the selection'
        $meta.ext.mailStatistics.ContainsKey('available') | Should -BeTrue
        foreach ($module in 'onboarding', 'queues') { $meta.ext[$module].available | Should -BeTrue -Because $module }
        $meta.ext.queues.served | Should -BeTrue -Because 'the description carries no queue history: the tab reads /api/queues'
        $meta.ext.queues.ContainsKey('servers') | Should -BeFalse
        $meta.ext.mailStatistics.ContainsKey('tiles') | Should -BeFalse -Because 'the description carries no figure of the mail statistics'
    }
}

Describe 'Stub files' {
    It 'identifies a device by a stable key, a twelve character identifier and a label that claims no more than the address and the build' {
        $identity = Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Compute' $null @('Alice@Contoso.Example', 'Mapi', '10.2.86.239', 'Microsoft Office/16.0', $null, $null, $null)
        $identity.Key | Should -BeExactly $identity.Key.ToLowerInvariant()
        $identity.Id | Should -Match '^[0-9a-f]{12}$'
        $identity.Kind | Should -BeExactly 'Outlook'
        $identity.Label | Should -BeExactly 'Windows PC - Outlook 16.0 - 10.2.86.239'
        $again = Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Compute' $null @('ALICE@contoso.example', 'Mapi', '10.2.86.239', 'MICROSOFT OFFICE/16.0', $null, $null, $null)
        $again.Id | Should -BeExactly $identity.Id
        $other = Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Compute' $null @('bob@contoso.example', 'Mapi', '10.2.86.239', 'Microsoft Office/16.0', $null, $null, $null)
        $other.Id | Should -Not -BeExactly $identity.Id
        $none = Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Compute' $null @($null, $null, $null, $null, $null, $null, $null)
        $none.Id | Should -Match '^[0-9a-f]{12}$'
        $sha = [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($identity.Key))
        $identity.Id | Should -BeExactly ([Convert]::ToHexString($sha)).Substring(0, 12).ToLowerInvariant()
    }

    It 'numbers devices A to Z, then AA, AB and so on' {
        $letters = @{ 0 = 'A'; 1 = 'B'; 25 = 'Z'; 26 = 'AA'; 27 = 'AB'; 51 = 'AZ'; 52 = 'BA'; 701 = 'ZZ'; 702 = 'AAA' }
        foreach ($rank in $letters.Keys) { Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Letter' $null @([int]$rank) | Should -BeExactly $letters[$rank] -Because "rank $rank" }
        { Invoke-Internal 'ExchangeLogReport.DeviceRules' 'Letter' $null @(-1) } | Should -Throw
    }

    It 'knows no directory object until a snapshot is imported' {
        $lookup = Invoke-Internal 'ExchangeLogReport.DirectoryLookup' 'Read' $null @($script:Store)
        $type = $lookup.GetType()
        $type.GetField('LastSnapshotMs', $script:Internal).GetValue($lookup) | Should -Be 0
        $arguments = [object[]]@('{00000000-0000-0000-0000-000000000000}', $null, 0L, $false)
        $type.GetMethod('TryRule', $script:Internal).Invoke($lookup, $arguments) | Should -BeFalse
        $connector = [object[]]@('Internet out', $null)
        $type.GetMethod('TrySendConnector', $script:Internal).Invoke($lookup, $connector) | Should -BeFalse
        $type.GetMethod('IsEdge', $script:Internal).Invoke($lookup, @('edge1.contoso.example')) | Should -BeFalse
        $type.GetMethod('NoteSeen', $script:Internal).Invoke($lookup, @('connector', 'Internet out')) | Should -BeNullOrEmpty
        @($type.GetProperty('UnknownSeen', $script:Internal).GetValue($lookup)).Count | Should -Be 0
    }

    It 'does not read a performance log in the parse stage (its segments have their own reader) and stores nothing for a file without buckets' {
        $o = [ExchangeLogReport.CollectorOptions]::new()
        $o.NowMs = $script:Epoch; $o.Parallelism = 1
        $collector = [ExchangeLogReport.Collector]::new($script:Store, $o)
        $collectorType = [ExchangeLogReport.Collector]
        $contextType = $collectorType.GetNestedType('ParseContext', $script:Internal)
        $applyType = $collectorType.GetNestedType('ApplyFile', $script:Internal)
        $context = [Activator]::CreateInstance($contextType)
        $contextType.GetField('StartOffset').SetValue($context, 4242L)
        foreach ($name in 'ParsePerfLog') {
            $collectorType.GetMethod($name, $script:Internal).Invoke($collector, @($context)) | Should -Be 4242 -Because $name
        }
        $file = [Activator]::CreateInstance($applyType, $true)
        foreach ($name in 'ApplyPerfLog') {
            { [void]$collectorType.GetMethod($name, $script:Internal).Invoke($collector, @($file, $context)) } | Should -Not -Throw -Because $name
        }
        $context.GetType().GetField('Messages').GetValue($context).Count | Should -Be 0
        [long]$script:Store.Query('SELECT COUNT(*) FROM queue_stat_hour WHERE source=2;', $null).Rows[0][0] | Should -Be 0
    }

    It 'compiles the stub files of the modules in the report and the portal' {
        foreach ($name in 'ContributeDevices', 'ApplyAnonymisation') {
            # A partial method without implementation leaves no trace in the assembly: both of these have one.
            [ExchangeLogReport.ReportBuilder].GetMethod($name, $script:Internal) | Should -Not -BeNullOrEmpty -Because $name
        }
        $serve = $script:Assembly.GetType('ExchangeLogReport.ServeRead')
        foreach ($name in 'UserTimeline', 'MailStatistics', 'Queues', 'ExtendReportMeta') { $serve.GetMethod($name, $script:Internal) | Should -Not -BeNullOrEmpty -Because $name }
        foreach ($name in 'ViewMail', 'ViewClient', 'ViewUsage', 'ViewHealth', 'UsageTrends', 'Decommission', 'Summary', 'Coverage', 'HealthHours', 'HealthCounters', 'HealthDatabases') {
            $serve.GetMethod($name, $script:Internal) | Should -Not -BeNullOrEmpty -Because $name
        }
        $result = Get-ReportSchema $script:Store $false
        $result.Warnings.Count | Should -Be 0
    }
}

Describe 'Hooks that throw' {
    It 'degrades a report module to not available with one warning and still finishes' {
        $contextType = $script:Assembly.GetType('ExchangeLogReport.ReportBuilder+ReportContext', $true)
        $context = [Activator]::CreateInstance($contextType)
        $result = [ExchangeLogReport.ReportResult]::new()
        $context.Result = $result
        $context.Ext = $result.Ext
        $thrower = [Action]{ throw 'the module could not be built' }
        $builder = $script:Assembly.GetType('ExchangeLogReport.ReportBuilder')
        $run = $builder.GetMethod('RunContribution', $script:Internal)
        { $run.Invoke($null, @($context, 'devices', $thrower)) } | Should -Not -Throw
        $result.Ext['devices'].available | Should -BeFalse
        $result.Ext['devices'].reason | Should -Match 'could not be built'
        $result.Warnings.Count | Should -Be 1
        $result.Warnings[0] | Should -Match 'devices'
        $ran = [ref]$false
        $run.Invoke($null, @($context, 'queues', [Action]{ $ran.Value = $true })) | Out-Null
        $ran.Value | Should -BeTrue
        $result.Ext.ContainsKey('queues') | Should -BeFalse
        $result.Warnings.Count | Should -Be 1
    }

    It 'keeps the first failure of an observer of the collection and reports it once per collection' {
        $o = [ExchangeLogReport.CollectorOptions]::new()
        $o.NowMs = $script:Epoch; $o.Parallelism = 1
        $collector = [ExchangeLogReport.Collector]::new($script:Store, $o)
        $collectorType = [ExchangeLogReport.Collector]
        $contextType = $collectorType.GetNestedType('ParseContext', $script:Internal)
        $failed = $collectorType.GetMethod('HookFailed', $script:Internal)
        $forward = $collectorType.GetMethod('ForwardHookFailures', $script:Internal)
        $run = [ExchangeLogReport.CollectionRun]::new()
        $lines = [ExchangeLogReport.CollectionRun].GetField('LogLines', $script:Internal)
        foreach ($file in 1..2) {
            $context = [Activator]::CreateInstance($contextType)
            $failed.Invoke($null, @($context, 'OnTrackingRow', [InvalidOperationException]::new('first failure'))) | Out-Null
            $failed.Invoke($null, @($context, 'OnTrackingRow', [InvalidOperationException]::new('second failure'))) | Out-Null
            $failed.Invoke($null, @($context, 'OnSmtpTlsLine', [InvalidOperationException]::new('other observer'))) | Out-Null
            $contextType.GetField('HookFailures').GetValue($context).Count | Should -Be 2
            $contextType.GetField('HookFailures').GetValue($context)['OnTrackingRow'] | Should -Match 'first failure'
            $forward.Invoke($collector, @($context, $run)) | Out-Null
        }
        $written = @($lines.GetValue($run))
        $written.Count | Should -Be 2
        @($written | Where-Object { $_ -like 'WARN|OnTrackingRow failed and was skipped*' }).Count | Should -Be 1
        @($written | Where-Object { $_ -like 'WARN|OnSmtpTlsLine failed and was skipped*' }).Count | Should -Be 1
    }

    It 'does not change the collection of an SMTP protocol log' {
        $folder = Join-Path $script:Work 'smtp'
        [void][IO.Directory]::CreateDirectory($folder)
        $c = 'EX1\Default Frontend EX1'
        $row = { param($sid, $n, $remote, $event, $data, $context) "2026-10-14T12:00:0$n.000Z,$c,$sid,$n,10.0.0.1:25,$remote,$event,$data,$context" }
        $lines = @(
            '#Software: Microsoft Exchange Server', '#Version: 15.0.0.0', '#Log-type: SMTP Receive Protocol Log',
            '#Fields: date-time,connector-id,session-id,sequence-number,local-endpoint,remote-endpoint,event,data,context'
            (& $row 'S1' 0 '10.1.1.50:50001' '+' '' '')
            (& $row 'S1' 1 '10.1.1.50:50001' '<' 'EHLO app01.contoso.example' '')
            (& $row 'S1' 2 '10.1.1.50:50001' '<' 'STARTTLS' '')
            (& $row 'S1' 3 '10.1.1.50:50001' '*' '' '"TLS protocol SP_PROT_TLS1_2_SERVER negotiation succeeded"')
            (& $row 'S1' 4 '10.1.1.50:50001' '<' 'MAIL FROM:<alice@contoso.example> SIZE=2048' '')
            (& $row 'S1' 5 '10.1.1.50:50001' '<' 'RCPT TO:<bob@contoso.example>' '')
            (& $row 'S1' 6 '10.1.1.50:50001' '<' 'BDAT 2048 LAST' '')
            (& $row 'S1' 7 '10.1.1.50:50001' '>' '"250 2.6.0 <msg-001@contoso.example> [InternalId=1001, Hostname=EX1.contoso.example] Queued mail for delivery"' '')
            (& $row 'S1' 8 '10.1.1.50:50001' '<' 'QUIT' '')
            (& $row 'S1' 9 '10.1.1.50:50001' '-' '' 'Local')
            (& $row 'S2' 0 '10.1.1.51:50002' '+' '' '')
            (& $row 'S2' 1 '10.1.1.51:50002' '-' '' 'Remote(SocketError)')
        )
        [IO.File]::WriteAllText((Join-Path $folder 'RECV20261014-1.LOG'), ($lines -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        $store = New-ContractStore 'smtp'
        try {
            $o = [ExchangeLogReport.CollectorOptions]::new()
            $o.NowMs = $script:Epoch + 86400000; $o.Parallelism = 1
            $o.RunId = $store.StartRun('Collect', 'synthetic', 'synthetic', 'test')
            $collector = [ExchangeLogReport.Collector]::new($store, $o)
            $job = [ExchangeLogReport.SourceJob]::new()
            $job.Server = 'EX1'; $job.Kind = 'SmtpReceive'; $job.Folder = $folder
            $collector.Plan(@($job), [datetime]::MinValue)
            $run = $collector.Start(@($job)); [void]$run.Wait(-1)
            if ($run.Error) { throw $run.Error }
            [void]$collector.Complete()
            $store.Scalar('SELECT COUNT(*) FROM smtp_transaction;', $null) | Should -Be 1
            $store.Query('SELECT tls FROM smtp_transaction;', $null).Rows[0][0] | Should -BeExactly 'TLS 1.2'
            $store.Query('SELECT status FROM smtp_transaction;', $null).Rows[0][0] | Should -BeExactly 'Accepted'
        } finally { $store.Dispose() }
    }

    It 'does not change the collection of a message tracking log' {
        $folder = Join-Path $script:Work 'tracking'
        [void][IO.Directory]::CreateDirectory($folder)
        $lines = @(
            '#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004',
            '#Fields: date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data',
            '2026-10-14T12:00:00.000Z,,,,EX1,,,STOREDRIVER,DELIVER,1,<one@contoso.example>,net1,bob@contoso.example,,1200,1,,,Hello,alice@contoso.example,alice@contoso.example,,Originating,,,,'
        )
        [IO.File]::WriteAllText((Join-Path $folder 'MSGTRK20261014-1.LOG'), ($lines -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        $store = New-ContractStore 'tracking'
        try {
            $o = [ExchangeLogReport.CollectorOptions]::new()
            $o.NowMs = $script:Epoch + 86400000; $o.Parallelism = 1
            $o.RunId = $store.StartRun('Collect', 'synthetic', 'synthetic', 'test')
            $collector = [ExchangeLogReport.Collector]::new($store, $o)
            $job = [ExchangeLogReport.SourceJob]::new()
            $job.Server = 'EX1'; $job.Kind = 'Tracking'; $job.Folder = $folder
            $collector.Plan(@($job), [datetime]::MinValue)
            $run = $collector.Start(@($job)); [void]$run.Wait(-1)
            if ($run.Error) { throw $run.Error }
            [void]$collector.Complete()
            $store.Scalar('SELECT COUNT(*) FROM message_event;', $null) | Should -Be 1
            $store.Query('SELECT message_id FROM message_event;', $null).Rows[0][0] | Should -BeExactly '<one@contoso.example>'
            $store.Query('SELECT msg_hash FROM message_event;', $null).Rows[0][0] | Should -Be ([ExchangeLogReport.Store]::MessageHash('<one@contoso.example>'))
            $store.Scalar("SELECT COUNT(*) FROM pragma_table_info('message_event') WHERE name='custom_data';", $null) | Should -Be 1
            $store.Scalar('SELECT COUNT(*) FROM message_event WHERE custom_data IS NULL;', $null) | Should -Be 1
        } finally { $store.Dispose() }
    }
}

Describe 'Portal routes of the modules' {
    It 'answers that the module is not available (mail statistics), has no history yet (queues) or has no device yet (user timeline), for <Name>' -ForEach $script:Routes {
        $response = Request "${Path}?$script:Period"
        $response.StatusCode | Should -Be 200
        $body = $response.Content | ConvertFrom-Json -AsHashtable
        if ($Name -eq 'queues') {
            $body.available | Should -BeTrue
            @($body.servers).Count | Should -Be 0 -Because 'no queue history was collected'
        } elseif ($Name -eq 'user timeline') {
            $body.ContainsKey('devices') | Should -BeTrue
            $body.mode | Should -BeIn 'spans', 'buckets'
            $body.ContainsKey('available') | Should -BeFalse
        } else {
            @($body.Keys | Where-Object { $_ -notin 'available', 'reason', 'cached' }).Count | Should -Be 0
            $body.available | Should -BeFalse
        }
        $response.Headers['Content-Type'] | Should -Match 'application/json'
    }

    It 'answers the default period of a week when none is given, for <Name>' -ForEach $script:Routes {
        (Request $Path).StatusCode | Should -Be 200
    }

    It 'refuses a request without the session token, for <Name>' -ForEach $script:Routes {
        (Request "${Path}?$script:Period" $false).StatusCode | Should -Be 401
        (Request "${Path}?$script:Period" $true 'POST').StatusCode | Should -BeIn 400, 405
    }

    It 'validates the parameters, for <Name>' -ForEach $script:Routes {
        (Request "${Path}?$script:Period&bogus=1").StatusCode | Should -Be 400
        (Request "${Path}?$script:Period&from=2026-10-15T00%3A00%3A00Z").StatusCode | Should -Be 400
        (Request "${Path}?from=2026-10-16T00%3A00%3A00Z&to=2026-10-14T00%3A00%3A00Z").StatusCode | Should -Be 400
        (Request "${Path}?from=not-a-date").StatusCode | Should -Be 400
        if ($Extra) { (Request "${Path}?$script:Period&$Extra").StatusCode | Should -Be 200 }
    }

    It 'takes direction on the statistics only' {
        (Request "/api/queues?$script:Period&direction=Receive").StatusCode | Should -Be 400
        (Request "/api/users/YWxpY2U/timeline?$script:Period&direction=Receive").StatusCode | Should -Be 400
        (Request "/api/smtp/statistics?$script:Period&direction=Receive&direction=Send").StatusCode | Should -Be 400
    }

    It 'obeys the 31-day selection limit, for <Name>' -ForEach @($script:Routes | Where-Object { $_.Name -ne 'queues' }) {
        $limit = Request "${Path}?from=2026-09-01T00%3A00%3A00Z&to=2026-10-02T00%3A00%3A00Z"
        $limit.StatusCode | Should -Be 200
        $over = Request "${Path}?from=2026-09-01T00%3A00%3A00Z&to=2026-10-02T00%3A00%3A01Z"
        $over.StatusCode | Should -Be 422
        ($over.Content | ConvertFrom-Json).error.code | Should -BeExactly 'PeriodTooLarge'
    }

    It 'answers the queue history for a selection longer than 31 days, which it reads from hourly figures' {
        $long = Request "/api/queues?from=2026-01-01T00%3A00%3A00Z&to=2026-10-02T00%3A00%3A01Z"
        $long.StatusCode | Should -Be 200
        ($long.Content | ConvertFrom-Json).available | Should -BeTrue
    }

    It 'answers 503 while the rollup queues are not empty, for <Name>' -ForEach $script:Routes {
        if (-not $script:Pending) {
            $store = New-ContractStore 'pending'
            $store.Exec("INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients) VALUES($script:Epoch,'EX1','RECEIVE','<queued@contoso.example>','q1','a@contoso.example','b@contoso.example');")
            $script:Pending = [pscustomobject]@{ Store = $store; Host = Start-ContractHost $store.FilePath }
        }
        $response = Invoke-WebRequest -Uri ($script:Pending.Host.Url + "${Path}?$script:Period") -Headers @{ 'X-Portal-Token' = $script:Pending.Host.Token } -SkipHttpErrorCheck -TimeoutSec 20
        $response.StatusCode | Should -Be 503
        ($response.Content | ConvertFrom-Json).error.retryable | Should -BeTrue
    }

    It 'does not take another path of the same shape as a timeline' {
        (Request "/api/users/YWxpY2U/other?$script:Period").StatusCode | Should -Be 404
        (Request "/api/users/YWxpY2U/timeline/extra?$script:Period").StatusCode | Should -Be 404
        (Request "/api/users//timeline?$script:Period").StatusCode | Should -Be 404
        (Request "/api/smtp/statistics/extra?$script:Period").StatusCode | Should -Be 404
        (Request "/api/queues/extra?$script:Period").StatusCode | Should -Be 404
    }

    It 'keeps the routes that existed before' {
        foreach ($path in '/api/overview/servers', '/api/users', '/api/operations', '/api/authentication', '/api/report-meta') {
            (Request "${path}?$script:Period").StatusCode | Should -Be 200 -Because $path
        }
        (Request "/api/users/YWxpY2U?$script:Period").StatusCode | Should -BeIn 200, 404
    }
}

Describe 'Portal routes of the views' {
    # The views that are built answer with their figures, whatever the store holds (their own tests read them): here the answer says whether it is available, through the pipeline of the other routes.
    It 'answers with an available member, with the headers of the other routes, for the built view <Path>' -ForEach @('/api/views/usage', '/api/views/health', '/api/summary', '/api/coverage', '/api/health/hours', '/api/health/counters' | ForEach-Object { @{ Path = $_ } }) {
        $response = Request "${Path}?$script:Period"
        $response.StatusCode | Should -Be 200
        @(($response.Content | ConvertFrom-Json).PSObject.Properties.Name) | Should -Contain 'available'
        $response.Headers['Content-Type'] | Should -Match 'application/json'
        $own = @($response.Headers.Keys | Where-Object { $_ -notin 'Content-Length', 'Date' } | Sort-Object)
        $reference = @((Request "/api/queues?$script:Period").Headers.Keys | Where-Object { $_ -notin 'Content-Length', 'Date' } | Sort-Object)
        $own | Should -Be $reference
        (Request $Path).StatusCode | Should -Be 200
    }

    It 'answers that the view is not available, with the headers of the other routes, for <Path>' -ForEach @('/api/views/mail', '/api/usage/trends', '/api/decommission' | ForEach-Object { @{ Path = $_ } }) {
        $response = Request "${Path}?$script:Period"
        $response.StatusCode | Should -Be 200
        # An answer kept in the response cache starts with its mark.
        ($response.Content -replace '^\{"cached":(true|false),', '{') | Should -BeExactly '{"available":false}'
        $response.Headers['Content-Type'] | Should -Match 'application/json'
        $own = @($response.Headers.Keys | Where-Object { $_ -notin 'Content-Length', 'Date' } | Sort-Object)
        $reference = @((Request "/api/queues?$script:Period").Headers.Keys | Where-Object { $_ -notin 'Content-Length', 'Date' } | Sort-Object)
        $own | Should -Be $reference
        (Request $Path).StatusCode | Should -Be 200
    }

    It 'answers a route that is built with its own figures, with the headers of the other routes, for <Path>' -ForEach @($script:ViewRoutes | Where-Object { $_.Path -in '/api/queues/database', '/api/health/databases' }) {
        $response = Request "${Path}?$script:Period"
        $response.StatusCode | Should -Be 200
        $response.Headers['Content-Type'] | Should -Match 'application/json'
        ($response.Content | ConvertFrom-Json).available | Should -BeTrue
        $own = @($response.Headers.Keys | Where-Object { $_ -notin 'Content-Length', 'Date' } | Sort-Object)
        $reference = @((Request "/api/queues?$script:Period").Headers.Keys | Where-Object { $_ -notin 'Content-Length', 'Date' } | Sort-Object)
        $own | Should -Be $reference
    }

    It 'refuses a request without the session token and a method other than GET, for <Path>' -ForEach $script:ViewRoutes {
        (Request "${Path}?$script:Period" $false).StatusCode | Should -Be 401
        (Request "${Path}?$script:Period" $true 'POST').StatusCode | Should -BeIn 400, 405
    }

    It 'refuses a parameter it does not take and a period it cannot read, for <Path>' -ForEach $script:ViewRoutes {
        (Request "${Path}?$script:Period&bogus=1").StatusCode | Should -Be 400
        (Request "${Path}?$script:Period&direction=Receive").StatusCode | Should -Be 400
        (Request "${Path}?$script:Period&from=2026-10-15T00%3A00%3A00Z").StatusCode | Should -Be 400
        (Request "${Path}?from=2026-10-16T00%3A00%3A00Z&to=2026-10-14T00%3A00%3A00Z").StatusCode | Should -Be 400
        (Request "${Path}?from=not-a-date").StatusCode | Should -Be 400
        (Request "${Path}?$script:Period&server=EX1&user=alice").StatusCode | Should -Be 200
    }

    It 'answers 503 while the rollup queues are not empty, for <Path>' -ForEach $script:ViewRoutes {
        if (-not $script:Pending) {
            $store = New-ContractStore 'pending'
            $store.Exec("INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients) VALUES($script:Epoch,'EX1','RECEIVE','<queued@contoso.example>','q1','a@contoso.example','b@contoso.example');")
            $script:Pending = [pscustomobject]@{ Store = $store; Host = Start-ContractHost $store.FilePath }
        }
        $response = Invoke-WebRequest -Uri ($script:Pending.Host.Url + "${Path}?$script:Period") -Headers @{ 'X-Portal-Token' = $script:Pending.Host.Token } -SkipHttpErrorCheck -TimeoutSec 20
        $response.StatusCode | Should -Be 503
        ($response.Content | ConvertFrom-Json).error.retryable | Should -BeTrue
    }

    It 'does not take another path of the same shape, for <Path>' -ForEach $script:ViewRoutes {
        (Request "${Path}/extra?$script:Period").StatusCode | Should -Be 404
    }

    It 'lists the page modules in the order they are declared, the modules of the views last' {
        $field = [ExchangeLogReport.ReportBuilder].GetField('TemplateModules', $script:Internal)
        @($field.GetValue($null)) -join ',' | Should -BeExactly 'devices,onboarding,mailstats,chronology,messages,queues,views,mailflow,clientaccess,usage,decommission,health'
    }
}
