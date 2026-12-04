#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Mail flow overview of an Edge Transport report: its figures (Engine.ViewMailFlow.cs with the Edge selection, shared by the report and the portal) and
# ext.views.mail of an Edge report. The Edge fixture (tests\support\EdgeFixture.ps1) is two Edge servers collected from synthetic logs of two days that end at
# the fixed demo hour; the references are counted here from the rows of the database, not by the code under test. The page is in Page.EdgeMailFlow.Tests.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Flags = [Reflection.BindingFlags]'Instance,NonPublic,Public,Static'
    $script:Assembly = [ExchangeLogReport.Store].Assembly
    $script:ViewType = $script:Assembly.GetType('ExchangeLogReport.MailFlowView', $true)
    $script:SelectionType = $script:Assembly.GetType('ExchangeLogReport.MailFlowView+Selection', $true)
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-edgeflow-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Root $script:Root
    $script:Source = $script:Fixture.Database
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $script:To = $script:From + 2 * 86400000L
    $script:Hour = 3600000L

    function Open-Store([string]$Path, [bool]$ReadOnly = $true) { [ExchangeLogReport.Store]::new($Path, $ReadOnly, 'synthetic') }
    function Read-Rows($Store, [string]$Sql) { Write-Output -NoEnumerate @($Store.Query($Sql, $null).Rows) }
    function Read-Number($Store, [string]$Sql) { $r = Read-Rows $Store $Sql; if ($r.Count -eq 0 -or $null -eq $r[0][0] -or $r[0][0] -is [DBNull]) { 0L } else { [long]$r[0][0] } }
    function Get-Figures($Store, [long]$From, [long]$To, [string[]]$Servers = @(), [string]$Part = $null, [bool]$Recompute = $false, [bool]$Edge = $true) {
        $s = [Activator]::CreateInstance($script:SelectionType, $true)
        $s.From = $From; $s.To = $To; $s.Servers = [string[]]$Servers; $s.Known = [string[]]$script:Fixture.Servers; $s.Recompute = $Recompute; $s.Edge = $Edge; $s.Part = $(if ($Part) { $Part } else { $null })
        $s.LocalSeconds = [Func[long, long]] { param($ms) [long][Math]::Floor($ms / 1000) }
        $method = $Store.GetType().GetMethod('Command', $script:Flags, $null, [Type[]]@([string], [Microsoft.Data.Sqlite.SqliteTransaction]), $null)
        $s.Command = [Func[string, Microsoft.Data.Sqlite.SqliteCommand]] { param($sql) $method.Invoke($Store, @($sql, $null)) }
        try { $script:ViewType.GetMethod('Build', $script:Flags).Invoke($null, @($s)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    # Messages of a direction and result family that ended in the period, from the rollup rows.
    function Get-MessageReference($Store, [long]$From, [long]$To, [string]$Direction, [string]$Families, [string]$Server = '') {
        $where = if ($Server) { " AND v.text LIKE '$Server%'" } else { '' }
        Read-Number $Store "SELECT COUNT(*) FROM message_rollup r JOIN message_rollup_value d ON d.id=r.direction LEFT JOIN message_rollup_value v ON v.id=r.servers WHERE r.kind=0 AND r.events_count>0 AND d.text LIKE '$Direction%' AND r.family IN($Families) AND r.member_last_ms>=$From AND r.member_last_ms<$To$where"
    }
    function Get-LateReference($Store, [long]$From, [long]$To) {
        Read-Number $Store "SELECT COUNT(*) FROM message_rollup r WHERE r.kind=0 AND r.events_count>0 AND r.family IN(1,2) AND (COALESCE(r.marks,0)&3840)=0 AND r.member_last_ms>=$From AND r.member_last_ms<$To AND r.member_last_ms-r.member_first_ms>=300000"
    }
    function Get-RefusedReference($Store, [long]$From, [long]$To, [string]$Server = '') {
        $where = if ($Server) { " AND server='$Server'" } else { '' }
        Read-Number $Store "SELECT COUNT(*) FROM smtp_transaction WHERE status='Rejected' AND time_ms>=$From AND time_ms<$To$where"
    }
    function New-Report([string]$Name, [hashtable]$Options = @{}, [bool]$Detailed = $true) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:From; $q.EndMs = $script:To; $q.Edge = $true; $q.EdgeServers = [string[]]$script:Fixture.Servers; $q.ConfiguredServers = [string[]]$script:Fixture.Servers
        $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
        $store = Open-Store $script:Source $true
        try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $html = [IO.File]::ReadAllText($result.HtmlPath)
        $text = [regex]::Match($html, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        [pscustomobject]@{ Result = $result; Meta = ($text | ConvertFrom-Json -AsHashtable -Depth 50); Text = $text }
    }
    $script:Store = Open-Store $script:Source $true
    $script:Whole = Get-Figures $script:Store $script:From $script:To
}

AfterAll {
    if ($script:Store) { $script:Store.Dispose() }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The Edge fixture' {
    It 'holds what the figures below count: mail from the Internet and from the organization, a slow message, deferrals, refusals, back pressure' {
        (Read-Number $script:Store "SELECT COUNT(DISTINCT server) FROM smtp_transaction") | Should -Be 2
        (Get-MessageReference $script:Store $script:From $script:To 'Incoming' '1,2,3,4,5,6') | Should -Be 32
        (Get-MessageReference $script:Store $script:From $script:To 'Originating' '1,2') | Should -Be 16
        (Get-LateReference $script:Store $script:From $script:To) | Should -Be 12
        (Read-Number $script:Store "SELECT COUNT(*) FROM message_event WHERE event_id='DEFER'") | Should -Be 8
        (Get-RefusedReference $script:Store $script:From $script:To) | Should -Be 52
        (Read-Number $script:Store "SELECT COUNT(*) FROM smtp_transaction WHERE status='Deferred' AND direction='Receive' AND response LIKE '452 4.3.1%'") | Should -Be 3
        (Read-Number $script:Store "SELECT COUNT(*) FROM server_profile WHERE role='Edge'") | Should -Be 2
    }
}

Describe 'The figures of the Edge overview' {
    It 'is an Edge answer: six tiles, no highest queue and no count of the messages without a good end' {
        $script:Whole['available'] | Should -BeTrue
        $script:Whole['edge'] | Should -BeTrue
        (@($script:Whole['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred', 'late', 'received', 'refused', 'sent')
        $script:Whole['lateMs'] | Should -Be 300000
    }
    It 'counts the messages accepted from outside the organization and the messages handed to the next hop' {
        $script:Whole['tiles']['received']['count'] | Should -Be (Get-MessageReference $script:Store $script:From $script:To 'Incoming' '1,2,3,4,5,6')
        $script:Whole['tiles']['sent']['count'] | Should -Be (Get-MessageReference $script:Store $script:From $script:To 'Originating' '1,2')
        $script:Whole['tiles']['received']['count'] | Should -Be 32
        $script:Whole['tiles']['sent']['count'] | Should -Be 16
    }
    It 'counts the transactions that were refused, and the messages handed on after five minutes or more, which an Edge server counts as delivered' {
        $script:Whole['tiles']['refused']['count'] | Should -Be (Get-RefusedReference $script:Store $script:From $script:To)
        $script:Whole['tiles']['late']['count'] | Should -Be (Get-LateReference $script:Store $script:From $script:To)
        $script:Whole['tiles']['late']['count'] | Should -Be 12
    }
    It 'counts the deferrals and finds the episode of back pressure from the answers 452 4.3.1 of the first server' {
        $script:Whole['tiles']['deferred']['count'] | Should -Be 8
        $script:Whole['tiles']['deferred']['servers'] | Should -Be 2
        $t = $script:Whole['tiles']['backPressure']
        $t['episodes'] | Should -Be 1
        $t['server'] | Should -BeExactly 'EDGE01'
        $t['ms'] | Should -Be ((7 + 1) * 60000)
        $t['source'] | Should -BeExactly 'estimate'
    }
    It 'gives each server its own figures: received, refused, sent, failures, the days with mail and the last activity' {
        $servers = @($script:Whole['servers'])
        $servers.Count | Should -Be 2
        foreach ($s in $servers) {
            $name = $s['server']
            $s['received'] | Should -Be (Get-MessageReference $script:Store $script:From $script:To 'Incoming' '1,2,3,4,5,6' $name)
            $s['sent'] | Should -Be (Get-MessageReference $script:Store $script:From $script:To 'Originating' '1,2' $name)
            $s['refused'] | Should -Be (Get-RefusedReference $script:Store $script:From $script:To $name)
            $s['failures'] | Should -Be 0
            $s['activeDays'] | Should -Be 2
            $s['last'] | Should -BeGreaterThan ([long]($script:From / 1000))
            $s['last'] | Should -BeLessThan ([long]($script:To / 1000))
            $s['smtpClients'] | Should -BeTrue
            $s.ContainsKey('backPressure') | Should -BeTrue
        }
        ($servers | Where-Object { $_['server'] -eq 'EDGE01' })['backPressure'] | Should -BeTrue
        ($servers | Where-Object { $_['server'] -eq 'EDGE02' })['backPressure'] | Should -BeFalse
        (($servers | ForEach-Object { $_['received'] }) | Measure-Object -Sum).Sum | Should -Be $script:Whole['tiles']['received']['count']
        (($servers | ForEach-Object { $_['sent'] }) | Measure-Object -Sum).Sum | Should -Be $script:Whole['tiles']['sent']['count']
    }
    It 'gives the messages of each day of the report time zone, as many as the tiles' {
        $days = @($script:Whole['days'])
        $days.Count | Should -Be 2
        $days[0][0] | Should -Be ([long]($script:From / 1000))
        $days[1][0] | Should -Be ([long]($script:From / 1000) + 86400)
        (($days | ForEach-Object { $_[1] }) | Measure-Object -Sum).Sum | Should -Be $script:Whole['tiles']['received']['count']
        (($days | ForEach-Object { $_[2] }) | Measure-Object -Sum).Sum | Should -Be $script:Whole['tiles']['sent']['count']
    }
    It 'asks for the cheap tiles and the ones that read the rows apart, and for both when no part is named' {
        $quick = Get-Figures $script:Store $script:From $script:To @() 'quick'
        $pressure = Get-Figures $script:Store $script:From $script:To @() 'pressure'
        (@($quick['tiles'].Keys) | Sort-Object) | Should -Be @('late', 'received', 'refused', 'sent')
        (@($pressure['tiles'].Keys) | Sort-Object) | Should -Be @('backPressure', 'deferred')
        $quick.ContainsKey('days') | Should -BeTrue
        $pressure.ContainsKey('days') | Should -BeFalse
        $quick['servers'][0].ContainsKey('received') | Should -BeTrue
        $pressure['servers'][0].ContainsKey('received') | Should -BeFalse
        $quick['tiles']['received']['count'] | Should -Be $script:Whole['tiles']['received']['count']
    }
    It 'takes the server in any letter case, and gives one server its own tiles' {
        $one = Get-Figures $script:Store $script:From $script:To @('edge02')
        @($one['servers']).Count | Should -Be 1
        $one['tiles']['received']['count'] | Should -Be (Get-MessageReference $script:Store $script:From $script:To 'Incoming' '1,2,3,4,5,6' 'EDGE02')
        $one['tiles']['refused']['count'] | Should -Be (Get-RefusedReference $script:Store $script:From $script:To 'EDGE02')
        $one['tiles']['backPressure']['episodes'] | Should -Be 0
    }
    It 'counts a period that cuts an hour as the rows of that period, the hours inside it from the hourly table' {
        $from = $script:From + 8 * $script:Hour + 1800000; $to = $script:From + 20 * $script:Hour + 900000
        $cut = Get-Figures $script:Store $from $to
        $cut['tiles']['refused']['count'] | Should -Be (Get-RefusedReference $script:Store $from $to)
        $cut['tiles']['late']['count'] | Should -Be (Get-LateReference $script:Store $from $to)
        $cut['tiles']['received']['count'] | Should -Be (Get-MessageReference $script:Store $from $to 'Incoming' '1,2,3,4,5,6')
        $cut['tiles']['sent']['count'] | Should -Be (Get-MessageReference $script:Store $from $to 'Originating' '1,2')
        $cut['tiles']['deferred']['count'] | Should -Be (Read-Number $script:Store "SELECT COUNT(*) FROM message_event WHERE event_id='DEFER' AND time_ms>=$from AND time_ms<$to")
    }
    It 'answers a period with nothing collected with zeros and no day' {
        $empty = Get-Figures $script:Store ($script:From + 400 * 24 * $script:Hour) ($script:From + 401 * 24 * $script:Hour)
        $empty['available'] | Should -BeTrue
        foreach ($tile in 'received', 'sent', 'refused', 'late', 'deferred') { $empty['tiles'][$tile]['count'] | Should -Be 0 }
        @($empty['days']).Count | Should -Be 0
        @($empty['servers'])[0]['received'] | Should -Be 0
        @($empty['servers'])[0]['activeDays'] | Should -Be 0
    }
    It 'leaves the figures unavailable, not at zero, while the statistics of the hours are being counted (the portal), and counts them again for a report' {
        $copy = Join-Path $script:Work 'dirty.sqlite'
        Copy-Item -LiteralPath $script:Source -Destination $copy
        $writable = Open-Store $copy $false
        try {
            $before = Get-Figures $writable $script:From $script:To @() 'quick'
            $writable.Exec('INSERT INTO mail_stat_dirty(rollup_id) VALUES(1);')
            $portal = Get-Figures $writable $script:From $script:To @() 'quick' $false
            foreach ($tile in 'received', 'sent', 'late') { $portal['tiles'][$tile]['available'] | Should -BeFalse -Because $tile; $portal['tiles'][$tile]['reason'] | Should -BeExactly 'MailStatPending' }
            $portal['tiles']['refused']['count'] | Should -Be $before['tiles']['refused']['count']
            $report = Get-Figures $writable $script:From $script:To @() 'quick' $true
            $report['tiles']['received']['count'] | Should -Be $before['tiles']['received']['count']
            $report['tiles']['late']['count'] | Should -Be $before['tiles']['late']['count']
        } finally { $writable.Dispose() }
    }
}

Describe 'The overview in an Edge report' {
    BeforeAll { $script:Report = New-Report 'report' }
    It 'writes ext.views.mail to the description with the figures of the engine' {
        $mail = $script:Report.Meta['ext']['views']['mail']
        $mail['available'] | Should -BeTrue
        $mail['edge'] | Should -BeTrue
        foreach ($tile in 'received', 'sent', 'refused', 'late', 'deferred') { $mail['tiles'][$tile]['count'] | Should -Be $script:Whole['tiles'][$tile]['count'] -Because $tile }
        $mail['tiles']['backPressure']['ms'] | Should -Be $script:Whole['tiles']['backPressure']['ms']
        @($mail['servers']).Count | Should -Be 2
        @($mail['days']).Count | Should -Be 2
        $script:Report.Result.Warnings | Should -BeNullOrEmpty
    }
    It 'builds the same overview for a Usage report' {
        $usage = New-Report 'usage' @{} $false
        $usage.Meta['ext']['views']['mail']['tiles']['received']['count'] | Should -Be 32
    }
    It 'is not built for a report filtered on users' {
        $filtered = New-Report 'users' @{ Users = [string[]]@('alice@contoso.test') }
        $filtered.Meta['ext']['views']['mail']['available'] | Should -BeFalse
        $filtered.Meta['ext']['views']['mail']['reason'] | Should -BeExactly 'UserFilter'
    }
    It 'passes through the anonymised export without a warning: the figures stay, the servers of the key are not named in clear' {
        $anonymous = New-Report 'anonymous' @{ Anonymise = $true }
        $anonymous.Result.Warnings | Should -BeNullOrEmpty
        $mail = $anonymous.Meta['ext']['views']['mail']
        $mail['available'] | Should -BeTrue
        $mail['tiles']['received']['count'] | Should -Be 32
        @($mail['servers']).Count | Should -Be 2
        # The servers are named as the queues of the same report name them.
        $names = @($anonymous.Meta['ext']['queues']['servers'] | ForEach-Object { $_['server'] })
        @($mail['servers'] | ForEach-Object { $_['server'] }) | Should -Be $names
        $mail['tiles']['backPressure']['server'] | Should -BeIn $names
    }
}
