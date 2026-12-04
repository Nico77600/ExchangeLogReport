#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The SMTP clients and the SMTP destinations of an Edge Transport report: the column Side (the Internet, or your organization), which is in the page and not in the
# CSV files. The Edge fixture (tests\support\EdgeFixture.ps1) holds a host of each side; the references are counted from the rows of the database.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-edgelists-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Root $script:Root
    $script:Source = $script:Fixture.Database
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $script:To = $script:From + 2 * 86400000L

    function Open-Store([string]$Path, [bool]$ReadOnly = $true) { [ExchangeLogReport.Store]::new($Path, $ReadOnly, 'synthetic') }
    function New-Report([string]$Name, [hashtable]$Options = @{}, [bool]$Detailed = $true, [bool]$Csv = $true) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:From; $q.EndMs = $script:To; $q.Edge = $true; $q.EdgeServers = [string[]]$script:Fixture.Servers; $q.ConfiguredServers = [string[]]$script:Fixture.Servers
        $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $Csv; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        foreach ($k in $Options.Keys) { $q.$k = $Options[$k] }
        $store = Open-Store $script:Source $true
        try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $result
    }
    $script:Report = New-Report 'report'
}

AfterAll {
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The column Side of the SMTP clients and destinations of an Edge report' {
    BeforeAll { $script:Schema = $script:Report.Schema }
    It 'is the last column of both lists, and the other columns are the ones of 3.2 in their order' {
        $clients = @($script:Schema['smtpclients'] | ForEach-Object { $_.Name })
        $clients[-1] | Should -Be 'Side'
        ($clients[0..($clients.Count - 2)] -join '|') | Should -Be 'Remote IP|HELO|Servers|Connectors|Transactions|Accepted|Rejected|Deferred|Not completed|Recipients|Senders|TLS|Authentication|First seen|Last seen|Last error|Transactions detail|Authentication mechanism|Authentication result|Last AUTH attempt|Authenticated users|Identity evidence|Transactions without authenticated user'
        $destinations = @($script:Schema['smtpdestinations'] | ForEach-Object { $_.Name })
        $destinations[-1] | Should -Be 'Side'
        ($destinations[0..($destinations.Count - 2)] -join '|') | Should -Be 'Remote IP|Remote host|Connector|Servers|Transactions|Sent|Deferred|Failed|Not completed|Recipients|Senders|TLS|First seen|Last seen|Last error|Transactions detail'
    }
    It 'is in the page and not in the CSV files, whose columns and order stay what they were' {
        foreach ($set in 'smtpclients', 'smtpdestinations') { $side = $script:Schema[$set] | Where-Object Name -EQ 'Side'; $side.Csv | Should -BeFalse; $side.Grid | Should -BeTrue }
        $clients = (Get-Content -LiteralPath (Join-Path $script:Report.Folder 'ExchangeLogs-SmtpClients.csv') -TotalCount 1).TrimStart([char]0xFEFF)
        $clients | Should -Be 'Remote IP;HELO;Servers;Connectors;Transactions;Accepted;Rejected;Deferred;Not completed;Recipients;Senders;TLS;Authentication;First seen;Last seen;Last error;Authentication mechanism;Authentication result;Last AUTH attempt;Authenticated users;Identity evidence;Transactions without authenticated user'
        $destinations = (Get-Content -LiteralPath (Join-Path $script:Report.Folder 'ExchangeLogs-SmtpDestinations.csv') -TotalCount 1).TrimStart([char]0xFEFF)
        $destinations | Should -Be 'Remote IP;Remote host;Connector;Servers;Transactions;Sent;Deferred;Failed;Not completed;Recipients;Senders;TLS;First seen;Last seen;Last error'
    }
    It 'has a class of its own: a fixed vocabulary, not a name or an address' {
        foreach ($set in 'smtpclients', 'smtpdestinations') { ($script:Schema[$set] | Where-Object Name -EQ 'Side').Class | Should -Be 'none' }
    }
    It 'says Internet for the hosts of the Internet and your organization for a private address, in the page rows' {
        $report = New-Report 'rows' @{} $true $false
        $text = [IO.File]::ReadAllText($report.HtmlPath)
        $text | Should -Match '"Side"'
        $text | Should -Match 'Your organization'
        $text | Should -Match '"Internet"'
    }
}

Describe 'The side of a client and of a destination' {
    BeforeAll {
        $script:Side = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.PerimeterSide', $true)
        $script:Flags = [Reflection.BindingFlags]'NonPublic,Public,Static'
        $script:Rules = [ExchangeLogReport.MailFlowRules]::new().WithConfiguration([string[]]@('contoso.test'), [string[]]@('^Hybrid '), [string[]]@())
        function Get-ClientSide([string]$Ip, [string]$Helo) { $script:Side.GetMethod('OfClient', $script:Flags).Invoke($null, @($script:Rules, $Ip, $Helo)) }
        function Get-DestinationSide([string]$Ip, [string]$Connector) { $script:Side.GetMethod('OfDestination', $script:Flags).Invoke($null, @($script:Rules, $Ip, $Connector)) }
    }
    It 'puts a client on your side for a private address or a HELO name of an accepted domain, and on the Internet for any other' {
        Get-ClientSide '10.0.0.1' 'exch01.fabrikam.example' | Should -Be 'Your organization'
        Get-ClientSide '192.168.4.9' '' | Should -Be 'Your organization'
        Get-ClientSide '172.20.1.1' $null | Should -Be 'Your organization'
        Get-ClientSide '198.51.100.7' 'EXCH01.Contoso.Test' | Should -Be 'Your organization'
        Get-ClientSide '198.51.100.7' 'mail.fabrikam.example' | Should -Be 'Internet'
        Get-ClientSide '198.51.100.7' '' | Should -Be 'Internet'
        Get-ClientSide '172.32.0.1' 'x.example' | Should -Be 'Internet'
        Get-ClientSide '' '' | Should -Be 'Internet'
    }
    It 'puts a destination on your side for a private address or a connector that stays inside, and on the Internet for any other' {
        Get-DestinationSide '10.0.0.1' 'Internet via EXO' | Should -Be 'Your organization'
        Get-DestinationSide '203.0.113.25' 'EdgeSync - Inbound to Default-First-Site-Name' | Should -Be 'Your organization'
        Get-DestinationSide '203.0.113.25' 'Hybrid to the cloud' | Should -Be 'Your organization'
        Get-DestinationSide '203.0.113.25' 'Internet via EXO' | Should -Be 'Internet'
        Get-DestinationSide '203.0.113.25' '' | Should -Be 'Internet'
        Get-DestinationSide '203.0.113.25' $null | Should -Be 'Internet'
    }
}
