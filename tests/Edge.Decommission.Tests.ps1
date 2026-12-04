#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# Servers to decommission for an Edge Transport server (Report.DecommissionServers): two lines, the mail from the Internet and the mail from your organization,
# Ready when both are clear and the logs cover the period. The Edge fixture (tests\support\EdgeFixture.ps1) has two Edge servers with mail and a third whose logs
# hold none; the references are counted from the rows of the database. The page is in Page.EdgeDecommission.Tests.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-edgedecom-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Idle 'EDGE03' -Root $script:Root
    $script:Source = $script:Fixture.Database
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $script:To = $script:From + 2 * 86400000L

    function Open-Store([string]$Path, [bool]$ReadOnly = $true) { [ExchangeLogReport.Store]::new($Path, $ReadOnly, 'synthetic') }
    function Read-Number($Store, [string]$Sql) { $r = @($Store.Query($Sql, $null).Rows); if ($r.Count -eq 0 -or $null -eq $r[0][0] -or $r[0][0] -is [DBNull]) { 0L } else { [long]$r[0][0] } }
    function New-Report([string]$Name, [string[]]$Listed, [hashtable]$Options = @{}, [long]$To = $script:To) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:From; $q.EndMs = $To; $q.Edge = $true; $q.EdgeServers = [string[]]$script:Fixture.Servers; $q.ConfiguredServers = [string[]]$script:Fixture.Servers
        $q.Detailed = $false; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.HtmlLayout = 'SingleFile'; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'; $q.DecommissionServers = [string[]]$Listed
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
        $store = Open-Store $script:Source $true
        try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    }
    function ConvertTo-Plain($Value) {
        if ($Value -is [Collections.IDictionary]) { $h = @{}; foreach ($k in $Value.Keys) { $h[$k] = ConvertTo-Plain $Value[$k] }; return $h }
        if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) { return @($Value | ForEach-Object { ConvertTo-Plain $_ }) }
        $Value
    }
    function Get-Server($Answer, [string]$Name) { @($Answer['servers'] | Where-Object { $_['server'] -eq $Name })[0] }
    $script:Report = New-Report 'report' @('EDGE01', 'EDGE02', 'EDGE03')
    $script:Answer = ConvertTo-Plain $script:Report.Ext['decommission']
    $script:Store = Open-Store $script:Source $true
}

AfterAll {
    if ($script:Store) { $script:Store.Dispose() }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The judgment of an Edge Transport server' {
    It 'is made for an Edge report: every listed server has the two lines of an Edge server and no client access' {
        $script:Answer['available'] | Should -BeTrue
        $script:Answer['listed'] | Should -Be 3
        foreach ($s in @($script:Answer['servers'])) {
            $s['edge'] | Should -BeTrue
            $s.ContainsKey('internet') | Should -BeTrue
            $s.ContainsKey('organization') | Should -BeTrue
            $s.ContainsKey('clientAccess') | Should -BeFalse
            @($s['logs']['lines'] | ForEach-Object { $_['kind'] }) | Should -Be @('smtpReceive', 'smtpSend', 'tracking')
        }
    }
    It 'says a server that received mail from the Internet and from the organization is not ready, with the figures of each side' {
        $s = Get-Server $script:Answer 'EDGE01'
        $s['state'] | Should -Be 'notReady'
        @($s['used']) | Should -Be @('internet', 'organization')
        $private = Read-Number $script:Store "SELECT SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id WHERE c.server='EDGE01' AND c.direction='Receive' AND c.remote_host LIKE '10.%'"
        $all = Read-Number $script:Store "SELECT SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id WHERE c.server='EDGE01' AND c.direction='Receive'"
        $s['organization']['transactions'] | Should -Be $private
        $s['internet']['transactions'] | Should -Be ($all - $private)
        $s['organization']['messages'] | Should -Be 8
        $s['internet']['messages'] | Should -Be 16
        $s['internet']['used'] | Should -BeTrue
        $s['organization']['used'] | Should -BeTrue
        $s['internet']['clients'] | Should -BeGreaterThan 3
        $s['organization']['clients'] | Should -Be 1
        $s['internet']['last'] | Should -BeGreaterThan ([long]($script:From / 1000))
    }
    It 'lists who still uses it, the clients of each side with their transactions' {
        $s = Get-Server $script:Answer 'EDGE01'
        $org = @($s['organization']['who'])
        $org.Count | Should -Be 1
        $org[0]['address'] | Should -Be '10.0.0.1'
        $org[0]['transactions'] | Should -Be 8
        @($s['internet']['who'] | Where-Object { $_['address'] -like '10.*' }).Count | Should -Be 0
        $order = @($s['internet']['who'] | ForEach-Object { $_['transactions'] })
        $order | Should -Be @($order | Sort-Object -Descending)
    }
    It 'says Ready for a server whose logs cover the period and hold no mail, with the evidence and not an authorisation to come from the page' {
        $s = Get-Server $script:Answer 'EDGE03'
        $s['collected'] | Should -BeTrue
        $s['state'] | Should -Be 'ready'
        @($s['used']) | Should -HaveCount 0
        $s['internet']['used'] | Should -BeFalse
        $s['organization']['used'] | Should -BeFalse
        $s['internet']['transactions'] | Should -Be 0
        $s['logs']['state'] | Should -Be 'cover'
        $script:Answer['ready'] | Should -Be 1
    }
    It 'says Not proven when the logs do not cover the period, and Not ready as soon as mail arrived in it' {
        $longer = ConvertTo-Plain (New-Report 'longer' @('EDGE03', 'EDGE01') @{} ($script:To + 2 * 86400000L)).Ext['decommission']
        $s = Get-Server $longer 'EDGE03'
        $s['state'] | Should -Be 'notProven'
        $s['logs']['state'] | Should -Be 'gap'
        @($s['unproven']) | Should -Contain 'logs'
        (Get-Server $longer 'EDGE01')['state'] | Should -Be 'notReady'
        ($s['logs']['lines'] | Where-Object { $_['kind'] -eq 'tracking' })['missingCount'] | Should -Be 2
    }
    It 'says Not proven for a listed server that nothing was collected from' {
        $answer = ConvertTo-Plain (New-Report 'none' @('EDGE09')).Ext['decommission']
        $s = Get-Server $answer 'EDGE09'
        $s['collected'] | Should -BeFalse
        $s['state'] | Should -Be 'notProven'
        $s['logs']['state'] | Should -Be 'none'
    }
    It 'counts a transaction that was refused as mail that still arrives: the MX record still points to the server' {
        $s = Get-Server $script:Answer 'EDGE02'
        $refused = Read-Number $script:Store "SELECT COUNT(*) FROM smtp_transaction WHERE server='EDGE02' AND direction='Receive' AND status='Rejected' AND remote_ep NOT LIKE '10.%'"
        $refused | Should -BeGreaterThan 0
        $s['internet']['transactions'] | Should -BeGreaterThan $refused
    }
}

Describe 'Servers to decommission in the rest of the report' {
    It 'is carried to the summary: the servers that are ready, in use, or not proven are named' {
        $summary = $script:Report.Ext['views']['summary']
        $item = @($summary['items'] | Where-Object { $_['id'] -eq 'decommission' })
        $item.Count | Should -Be 1
        $item[0]['text'] | Should -Match 'ready to remove: EDGE03'
        $item[0]['text'] | Should -Match 'still used: EDGE01, EDGE02'
    }
    It 'writes the line of the command line box: the servers listed, which are ready, and what is still used' {
        $r = & (Get-Module ExchangeLogReport) { param($report) Get-ExlReportSummaryValue -Report $report -ReportType Usage -DecommissionServers @('EDGE01', 'EDGE02', 'EDGE03') } $script:Report
        $lines = @($r['Decommission'])
        $lines[0] | Should -Be 'Broom'
        $lines[1] | Should -Be "3 server(s) listed $([char]0x00B7) 1 ready to remove"
        $lines | Should -Contain 'EDGE01  not ready: mail from the Internet and mail from your organization still used'
        $lines | Should -Contain 'EDGE03  ready'
    }
    It 'is not carried by an anonymised export, or by a report filtered on users' {
        "$((New-Report 'anonymous' @('EDGE01') @{ Anonymise = $true }).Ext['decommission']['available'])" | Should -Be 'False'
        "$((New-Report 'users' @('EDGE01') @{ Users = [string[]]@('alice@contoso.test') }).Ext['decommission']['available'])" | Should -Be 'False'
    }
    It 'is not in the description when no server is listed' {
        (New-Report 'empty' @()).Ext.ContainsKey('decommission') | Should -BeFalse
    }
}
