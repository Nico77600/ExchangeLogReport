#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The mail statistics of an Edge Transport report: what an Edge server hands to the next hop counts as delivered, the refusals say who refused (Refused by, one
# table of the engine, "not determined" for an answer that does not say), the top sending hosts and the top destinations with their side. The Edge fixture
# (tests\support\EdgeFixture.ps1) holds the answers counted here; the references are counted from the rows of the database. The page is in
# Page.EdgeMailStatistics.Tests.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Flags = [Reflection.BindingFlags]'Instance,NonPublic,Public,Static'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-edgestat-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Root $script:Root
    $script:Source = $script:Fixture.Database
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $script:To = $script:From + 2 * 86400000L

    function Open-Store([string]$Path, [bool]$ReadOnly = $true) { [ExchangeLogReport.Store]::new($Path, $ReadOnly, 'synthetic') }
    function Read-Rows($Store, [string]$Sql) { Write-Output -NoEnumerate @($Store.Query($Sql, $null).Rows) }
    function New-Report([string]$Name, [hashtable]$Options = @{}, [bool]$Detailed = $false) {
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
    $script:Report = New-Report 'report'
    $script:Stats = $script:Report.Meta['ext']['mailStatistics']
}

AfterAll {
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Who refused (RefusedBy)' {
    BeforeAll {
        $script:RefusedBy = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.RefusedBy', $true)
        function Get-Origin([string]$Direction, [bool]$Deferred, [string]$Enhanced, [string]$Response) {
            $args2 = [object[]]@($Direction, $Deferred, $Enhanced, $Response, $null)
            $origin = $script:RefusedBy.GetMethod('Of', $script:Flags).Invoke($null, $args2)
            [pscustomobject]@{ Origin = $origin; Words = $args2[4] }
        }
    }
    It 'names the origin of an answer that identifies it, by its text or its enhanced status code' {
        (Get-Origin 'Receive' $false '5.1.0' '554 5.1.0 Sender denied').Origin | Should -Be 'Sender filtering'
        (Get-Origin 'Receive' $false '5.7.1' '550 5.7.1 Message rejected as spam by Content Filtering.').Origin | Should -Be 'Content filtering'
        (Get-Origin 'Receive' $false '5.7.1' '550 5.7.1 Service unavailable; Client host [203.0.113.9] blocked using zen.example.test').Origin | Should -Be 'Connection filtering'
        (Get-Origin 'Receive' $false '5.7.1' '550 5.7.1 External client with IP address 203.0.113.9 does not have permissions to submit to this server').Origin | Should -Be 'Connection filtering'
        (Get-Origin 'Receive' $false '5.7.1' '550 5.7.1 Connection rejected: your IP has been found on a block list').Origin | Should -Be 'Connection filtering'
        (Get-Origin 'Receive' $false '5.1.1' '550 5.1.1 User unknown').Origin | Should -Be 'Recipient filtering'
        (Get-Origin 'Receive' $false '5.7.54' '550 5.7.54 SMTP; Unable to relay recipient in non-accepted domain').Origin | Should -Be 'Receive connector'
        (Get-Origin 'Receive' $false '5.7.1' '550 5.7.1 Unable to relay').Origin | Should -Be 'Receive connector'
        (Get-Origin 'Receive' $false '5.7.57' '530 5.7.57 Client was not authenticated to send anonymous mail during MAIL FROM').Origin | Should -Be 'Receive connector'
        (Get-Origin 'Receive' $false '5.3.4' '552 5.3.4 Message size exceeds fixed maximum message size').Origin | Should -Be 'Receive connector'
        (Get-Origin 'Receive' $true '4.3.1' '452 4.3.1 Insufficient system resources').Origin | Should -Be 'Back pressure'
        (Get-Origin 'Send' $true '4.7.1' '451 4.7.1 Greylisted: try again later').Origin | Should -Be 'Destination'
        (Get-Origin 'Send' $false '5.7.1' '550 5.7.1 Recipient address rejected: Access denied').Origin | Should -Be 'Destination'
    }
    It 'takes the text in any letter case' {
        (Get-Origin 'receive' $false '5.1.0' '554 5.1.0 SENDER DENIED').Origin | Should -Be 'Sender filtering'
        (Get-Origin 'RECEIVE' $false '5.7.1' '550 5.7.1 message rejected as spam by content filtering.').Origin | Should -Be 'Content filtering'
    }
    It 'says nothing for an answer that does not identify who gave it: the code 550 5.7.1 is shared, a rule says what its author wrote' {
        foreach ($response in '550 5.7.1 Delivery not authorized, message refused', '550 5.7.1 Blocked by policy 4711', '550 5.7.1 Command rejected', '550 5.7.1', '', '554 5.7.1 Service unavailable') {
            (Get-Origin 'Receive' $false '5.7.1' $response).Origin | Should -BeNullOrEmpty -Because $response
        }
        (Get-Origin 'Receive' $false '5.1.0' '554 5.1.0 Something else').Origin | Should -BeNullOrEmpty
        (Get-Origin 'Receive' $false '5.1.1' '550 5.1.1 RESOLVER.ADR.RecipNotFound; not found').Origin | Should -BeNullOrEmpty
        (Get-Origin 'Receive' $false '5.3.4' '552 5.3.4 Message size exceeds administrative limit').Origin | Should -BeNullOrEmpty
        (Get-Origin '' $false '5.7.1' '550 5.7.1 Message rejected as spam by Content Filtering.').Origin | Should -BeNullOrEmpty
    }
    It 'gives the words of what it names' {
        (Get-Origin 'Receive' $false '5.7.1' '550 5.7.1 Message rejected as spam by Content Filtering.').Words | Should -Be 'the message was refused as spam'
        (Get-Origin 'Send' $true '4.7.1' '451 4.7.1 Greylisted').Words | Should -Be 'the destination asked to try again later, or did not answer'
    }
}

Describe 'Why mail was refused or deferred, in an Edge report' {
    BeforeAll {
        $script:Lines = @($script:Stats['refusals'])
        function Get-Line([string]$Code, [string]$Enhanced, [string]$Kind, [string]$By) {
            Write-Output -NoEnumerate @($script:Lines | Where-Object { $_['code'] -eq $Code -and $_['enhanced'] -eq $Enhanced -and $_['kind'] -eq $Kind -and ($_['by'] -eq $By -or ([string]::IsNullOrEmpty($By) -and $null -eq $_['by'])) })
        }
    }
    It 'is an Edge answer, and every line says its direction and who refused' {
        $script:Stats['edge'] | Should -BeTrue
        foreach ($line in $script:Lines) { $line.ContainsKey('by') | Should -BeTrue; $line['direction'] | Should -BeIn 'Receive', 'Send' }
    }
    It 'counts each origin of the answers of the fixture, and keeps the answers that do not say who refused apart, as not determined' {
        (Get-Line '550' '5.7.1' 'refused' 'Content filtering')[0]['n'] | Should -Be 12
        (Get-Line '554' '5.1.0' 'refused' 'Sender filtering')[0]['n'] | Should -Be 8
        (Get-Line '550' '5.7.1' 'refused' 'Connection filtering')[0]['n'] | Should -Be 8
        (Get-Line '550' '5.1.1' 'refused' 'Recipient filtering')[0]['n'] | Should -Be 8
        (Get-Line '550' '5.7.54' 'refused' 'Receive connector')[0]['n'] | Should -Be 4
        (Get-Line '452' '4.3.1' 'deferred' 'Back pressure')[0]['n'] | Should -Be 3
        (Get-Line '451' '4.7.1' 'deferred' 'Destination')[0]['n'] | Should -Be 8
        $unknown = Get-Line '550' '5.7.1' 'refused' ''
        $unknown.Count | Should -Be 1
        $unknown[0]['n'] | Should -Be 12
        $unknown[0]['by'] | Should -BeNullOrEmpty
    }
    It 'counts every refused or deferred transaction once: the lines add up to the rows of the database' {
        $store = Open-Store $script:Source $true
        try { $rows = [long](Read-Rows $store "SELECT COUNT(*) FROM smtp_transaction WHERE status IN('Rejected','Deferred')")[0][0] } finally { $store.Dispose() }
        (($script:Lines | ForEach-Object { $_['n'] }) | Measure-Object -Sum).Sum | Should -Be $rows
    }
    It 'gives the words of the origin as the meaning, and the words of the code for an answer that does not say who refused' {
        (Get-Line '550' '5.7.1' 'refused' 'Content filtering')[0]['meaning'] | Should -Be 'the message was refused as spam'
        (Get-Line '550' '5.1.1' 'refused' 'Recipient filtering')[0]['meaning'] | Should -Be 'the recipient does not exist in your organization'
        (Get-Line '550' '5.7.1' 'refused' '')[0]['meaning'] | Should -Be 'the sender is not allowed to send to this recipient'
    }
}

Describe 'The delivery time of an Edge report' {
    It 'counts what the Edge servers handed to the next hop as delivered' {
        $t = $script:Stats['tiles']
        $t['delivered'] | Should -Be 48
        $t['messages'] | Should -Be 48
        (($script:Stats['delivery']['counts'] | Measure-Object -Sum).Sum) | Should -Be 48
        $t['medianMs'] | Should -Not -BeNullOrEmpty
        $script:Stats['delivery']['maxMs'] | Should -Be (7 * 60000)
    }
    It 'leaves the delivery time of a report of Mailbox servers as it is: nothing handed to the next hop is counted' {
        $store = Open-Store $script:Source $true
        try {
            $query = [Activator]::CreateInstance([ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.MailStatQuery', $true), $true)
            $query.From = $script:From; $query.To = $script:To; $query.Cancel = [Threading.CancellationToken]::None; $query.Zone = [TimeZoneInfo]::Utc; $query.Local = [Func[long, object]] { param($ms) [long]($ms / 1000) }
            $method = $store.GetType().GetMethod('Command', $script:Flags, $null, [Type[]]@([string], [Microsoft.Data.Sqlite.SqliteTransaction]), $null)
            $command = [Func[string, Microsoft.Data.Sqlite.SqliteCommand]] { param($sql) $method.Invoke($store, @($sql, $null)) }
            $mailbox = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.MailStatFigures', $true).GetMethod('Compute', $script:Flags).Invoke($null, @($command, $query))
            $mailbox.Ext['tiles']['delivered'] | Should -Be 0
            $mailbox.Ext.ContainsKey('hosts') | Should -BeFalse
            $mailbox.Ext.ContainsKey('edge') | Should -BeFalse
            $mailbox.Ext['refusals'][0].ContainsKey('by') | Should -BeFalse
        } finally { $store.Dispose() }
    }
}

Describe 'The top sending hosts and the top destinations of an Edge report' {
    It 'lists the sending hosts with their side, most transactions first: the Internet hosts and the Exchange server of the organization' {
        $hosts = @($script:Stats['hosts'])
        $hosts.Count | Should -BeGreaterThan 3
        $store = Open-Store $script:Source $true
        try {
            $top = (Read-Rows $store "SELECT COALESCE(c.remote_host,''),COALESCE(c.helo,''),SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id WHERE c.direction='Receive' GROUP BY 1,2 ORDER BY 3 DESC,1,2 LIMIT 1")[0]
        } finally { $store.Dispose() }
        $hosts[0]['host'] | Should -Be $top[0]
        $hosts[0]['helo'] | Should -Be $top[1]
        $hosts[0]['transactions'] | Should -Be ([long]$top[2])
        $order = @($hosts | ForEach-Object { $_['transactions'] })
        $order | Should -Be @($order | Sort-Object -Descending)
        foreach ($h in $hosts) { $h['side'] | Should -Be $(if ($h['host'] -like '10.*') { 'Your organization' } else { 'Internet' }) -Because $h['host'] }
        @($hosts | Where-Object { $_['host'] -eq '10.0.0.1' })[0]['side'] | Should -Be 'Your organization'
        @($hosts | Where-Object { $_['host'] -like '198.51.100.*' })[0]['side'] | Should -Be 'Internet'
        (($hosts | Where-Object { $_['host'] -like '203.0.113.*' }) | ForEach-Object { $_['refused'] } | Measure-Object -Sum).Sum | Should -BeGreaterThan 0
    }
    It 'counts the refused and the deferred transactions of a host' {
        $busy = @($script:Stats['hosts'] | Where-Object { $_['host'] -eq '198.51.100.99' })
        $busy.Count | Should -Be 1
        $busy[0]['transactions'] | Should -Be 3
        $busy[0]['deferred'] | Should -Be 3
        $busy[0]['refused'] | Should -Be 0
    }
    It 'lists the destinations with their side: the servers of the Internet, and the mailbox server of the organization reached by EdgeSync' {
        $dest = @($script:Stats['destinations'])
        $dest.Count | Should -Be 5
        @($dest | Where-Object { $_['connector'] -like 'EdgeSync*' })[0]['side'] | Should -Be 'Your organization'
        @($dest | Where-Object { $_['connector'] -eq 'Internet via EXO' } | ForEach-Object { $_['side'] } | Select-Object -Unique) | Should -Be @('Internet')
        @($dest | Where-Object { $_['connector'] -eq 'Partner MX' } | ForEach-Object { $_['side'] } | Select-Object -Unique) | Should -Be @('Internet')
        (($dest | ForEach-Object { $_['transactions'] }) | Measure-Object -Sum).Sum | Should -Be 56
        (($dest | ForEach-Object { $_['deferred'] }) | Measure-Object -Sum).Sum | Should -Be 8
    }
    It 'gives the Mailbox top relays none of it' {
        $script:Stats['relays'] | Should -HaveCount 0
    }
}

Describe 'The mail statistics of an Edge report in the anonymised export' {
    It 'passes through without a warning, keeps the origins and the sides, and names no address in clear' {
        $anonymous = New-Report 'anonymous' @{ Anonymise = $true }
        $anonymous.Result.Warnings | Should -BeNullOrEmpty
        $stats = $anonymous.Meta['ext']['mailStatistics']
        $stats['available'] | Should -BeTrue
        @($stats['refusals'] | Where-Object { $_['by'] -eq 'Content filtering' }).Count | Should -Be 1
        @($stats['hosts'] | Where-Object { $_['side'] -eq 'Your organization' }).Count | Should -BeGreaterThan 0
        foreach ($h in @($stats['hosts'])) { $h['host'] | Should -Not -Match '^198\.51\.100\.\d+$' }
    }
}
