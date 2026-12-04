#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The directory objects of the Discover helper (src\Get-ExlExchangeSettings.ps1): transport rules, Send connectors, Edge Transport servers.
# The helper runs in Windows PowerShell 5.1 against a stand-in for RemoteExchange.ps1 (tests\fixtures\P10\RemoteExchange.Fake.ps1) that
# serves the cmdlets from a scenario file, so the whole helper is exercised without an Exchange server.

BeforeAll {
    $script:Helper = Join-Path (Split-Path $PSScriptRoot -Parent) 'package\src\Get-ExlExchangeSettings.ps1'
    $script:Fixtures = Join-Path $PSScriptRoot 'fixtures\P10'
    $script:WindowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    function Get-Scenario([string]$Name = 'Directory.cmdlets.json') {
        Get-Content -LiteralPath (Join-Path $script:Fixtures $Name) -Raw -Encoding UTF8 | ConvertFrom-Json
    }

    function Set-Refusal($Scenario, [string]$Command, [string]$Id, [string]$Message) {
        $failure = [pscustomobject]@{ id = $Id; message = $Message }
        $Scenario.fail | Add-Member -NotePropertyName $Command -NotePropertyValue $failure -Force
    }

    function Invoke-Helper($Scenario, [string]$Culture = '') {
        # Runs the helper in Windows PowerShell 5.1 with the stand-in Exchange Management Shell; returns the exit code, the console lines and the parsed result.
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $root 'bin'))
        Copy-Item -LiteralPath (Join-Path $script:Fixtures 'RemoteExchange.Fake.ps1') -Destination (Join-Path $root 'bin\RemoteExchange.ps1')
        $scenarioFile = Join-Path $root 'scenario.json'
        [IO.File]::WriteAllText($scenarioFile, ($Scenario | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
        $out = Join-Path $root 'out.json'
        $names = 'ExchangeInstallPath', 'ELR_P10_SCENARIO', 'ELR_P10_CULTURE'
        $saved = @{}
        foreach ($n in $names) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
        try {
            $env:ExchangeInstallPath = $root
            $env:ELR_P10_SCENARIO = $scenarioFile
            $env:ELR_P10_CULTURE = $Culture
            $lines = @(& $script:WindowsPowerShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:Helper -OutFile $out 2>&1 | ForEach-Object { "$_" })
            $code = $LASTEXITCODE
        }
        finally { foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) } }
        $raw = if (Test-Path -LiteralPath $out) { [IO.File]::ReadAllText($out) } else { $null }
        [pscustomobject]@{ ExitCode = $code; Lines = $lines; Raw = $raw; Result = $(if ($raw) { $raw | ConvertFrom-Json } else { $null }) }
    }

    function Invoke-HelperFunctions([string]$Snippet, [string]$Culture = 'fr-FR') {
        # Runs a snippet in Windows PowerShell 5.1 with the functions of the helper loaded (not its main script).
        $ast = [Management.Automation.Language.Parser]::ParseFile($script:Helper, [ref]$null, [ref]$null)
        $functions = ($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false) | ForEach-Object { $_.Extent.Text }) -join "`r`n"
        $script = "[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('$Culture')`r`n`$ErrorActionPreference = 'Stop'`r`n[Console]::OutputEncoding = New-Object Text.UTF8Encoding `$false`r`n" + $functions + "`r`n" + $Snippet
        $file = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.ps1')
        [IO.File]::WriteAllText($file, $script, [Text.UTF8Encoding]::new($true))
        $lines = @(& $script:WindowsPowerShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file 2>&1 | ForEach-Object { "$_" })
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = ($lines -join "`n") }
    }

    function Get-Names($Object) { @($Object.PSObject.Properties.Name) }
}

Describe 'Discovery helper directory objects' {
    Context 'every cmdlet available' {
        BeforeAll {
            $script:Run = Invoke-Helper (Get-Scenario)
            $script:Directory = $script:Run.Result.Directory
        }
        It 'succeeds and keeps the 3.1 console line' {
            $script:Run.ExitCode | Should -Be 0
            @($script:Run.Lines | Where-Object { $_ -match '4 Exchange server\(s\), 2 mailbox server\(s\), 2 Edge Transport server\(s\)\.$' }) | Should -HaveCount 1
        }
        It 'returns a Directory shaped as the snapshot file' {
            Get-Names $script:Directory | Should -Be @('schema', 'takenUtc', 'by', 'via', 'transportRules', 'sendConnectors', 'edgeServers')
            $script:Directory.schema | Should -Be 1
            $script:Run.Raw | Should -Match '"takenUtc":\s+"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z"'
            $script:Directory.by | Should -Be $script:Run.Result.Account
            $script:Directory.via | Should -Be ('Exchange Management Shell on ' + $script:Run.Result.Via)
            Get-Names $script:Directory.transportRules[0] | Should -Be @('guid', 'name', 'state', 'mode', 'priority')
            Get-Names $script:Directory.sendConnectors[0] | Should -Be @('guid', 'name', 'enabled', 'dnsRouting', 'smartHosts', 'addressSpaces', 'sourceServers')
            Get-Names $script:Directory.edgeServers[0] | Should -Be @('name', 'fqdn', 'addresses', 'site')
        }
        It 'records every transport rule by identifier, in priority order, with its name as text' {
            $rules = @($script:Directory.transportRules)
            $rules | Should -HaveCount 3
            $rules.guid | Should -Be @('0e5f4a10-3b6c-4d7e-8a9b-1c2d3e4f5a01', '1f6a5b21-4c7d-4e8f-9b0c-2d3e4f5a6b02', '2a7b6c32-5d8e-4f90-8c1d-3e4f5a6b7c03')
            $rules.priority | Should -Be @(0, 1, 2)
            $rules[0].name | Should -BeExactly 'Block executable attachments'
            $rules[0].state | Should -BeExactly 'Enabled'
            $rules[0].mode | Should -BeExactly 'Enforce'
            $rules[1].name | Should -BeExactly ('R' + [char]0xE8 + 'gle - Pi' + [char]0xE8 + 'ces jointes ' + [char]0xE9 + 'trang' + [char]0xE8 + 'res')
            $rules[1].state | Should -BeExactly 'Disabled'
            $rules[2].name | Should -BeExactly "<script>alert(1)</script> =cmd|'/C calc'!A0`r`nsecond line"
        }
        It 'records every Send connector with its routing, smart hosts, address spaces and source servers' {
            $connectors = @($script:Directory.sendConnectors)
            $connectors | Should -HaveCount 2
            $internet = $connectors | Where-Object name -eq 'To the Internet'
            $internet.guid | Should -Be '5b0b1c64-6d63-4a5e-9a64-0a1f6a2d1e01'
            $internet.enabled | Should -BeTrue
            $internet.dnsRouting | Should -BeTrue
            @($internet.smartHosts) | Should -HaveCount 0
            @($internet.addressSpaces) | Should -Be @('SMTP:*;1')
            @($internet.sourceServers) | Should -Be @('EXCH01', 'EXCH02')
            $partner = $connectors | Where-Object name -eq 'To the Partner Relay'
            $partner.enabled | Should -BeFalse
            $partner.dnsRouting | Should -BeFalse
            @($partner.smartHosts) | Should -Be @('198.51.100.25', 'relay.partner.example')
            @($partner.sourceServers) | Should -Be @('EXCH01')
        }
        It 'records the Edge Transport servers of the organization with their name, FQDN, addresses and site' {
            $edges = @($script:Directory.edgeServers)
            $edges.name | Should -Be @('EDGE01', 'EDGE02')
            $edges[0].fqdn | Should -Be 'edge01.dmz.contoso.example'
            @($edges[0].addresses) | Should -Be @('192.0.2.10', '2001:db8::10')
            $edges[0].site | Should -Be 'PARIS'
            @($edges[1].addresses) | Should -Be @('192.0.2.20')
            $edges[1].site | Should -Be 'LYON'
        }
        It 'has no warning' {
            @($script:Run.Result.DirectoryWarnings) | Should -HaveCount 0
        }
        It 'returns the queue log and the connectivity log folders when the transport service exposes them' {
            $servers = @($script:Run.Result.Servers)
            ($servers | Where-Object Name -eq 'EXCH01').QueueLogPath | Should -Be 'D:\Exchange\Logs\Hub\QueueViewer'
            ($servers | Where-Object Name -eq 'EXCH01').ConnectivityLogPath | Should -Be 'D:\Exchange\Logs\Hub\Connectivity'
            ($servers | Where-Object Name -eq 'EXCH02').QueueLogPath | Should -BeNullOrEmpty
            ($servers | Where-Object Name -eq 'EXCH02').ConnectivityLogPath | Should -BeNullOrEmpty
        }
        It 'leaves the rest of the output as it was before the directory was added' {
            $baseline = Get-Content -LiteralPath (Join-Path $script:Fixtures 'Directory.baseline.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $result = $script:Run.Result
            Get-Names $result | Should -Be @('Method', 'Via', 'Account', 'ExchangeCount', 'Servers', 'EdgeServers', 'Directory', 'DirectoryWarnings')
            $result.Method | Should -Be $baseline.Method
            $result.ExchangeCount | Should -Be $baseline.ExchangeCount
            @($result.EdgeServers) | Should -Be @($baseline.EdgeServers)
            $added = 'QueueLogPath', 'ConnectivityLogPath', 'Databases'
            @($result.Servers) | Should -HaveCount @($baseline.Servers).Count
            for ($i = 0; $i -lt @($baseline.Servers).Count; $i++) {
                $new = @($result.Servers)[$i]; $old = @($baseline.Servers)[$i]
                (Get-Names $new | Where-Object { $_ -notin $added }) | Should -Be (Get-Names $old)
                foreach ($name in Get-Names $old) { ($new.$name | ConvertTo-Json -Compress) | Should -Be ($old.$name | ConvertTo-Json -Compress) -Because $name }
            }
        }
        It 'gives the same result under the French culture' {
            $french = Invoke-Helper (Get-Scenario) 'fr-FR'
            $french.ExitCode | Should -Be 0
            ($french.Result.Directory | Select-Object -Property transportRules, sendConnectors, edgeServers | ConvertTo-Json -Depth 8) |
                Should -Be ($script:Directory | Select-Object -Property transportRules, sendConnectors, edgeServers | ConvertTo-Json -Depth 8)
        }
    }

    Context 'transport rules refused to the account' {
        BeforeAll {
            $script:RefusedEnglish = Get-Scenario
            Set-Refusal $script:RefusedEnglish 'Get-TransportRule' 'RoleDenied,Contoso.Test.RefusedCommand' 'The user has no role that allows Get-TransportRule.'
            $script:RefusedFrench = Get-Scenario
            Set-Refusal $script:RefusedFrench 'Get-TransportRule' 'RoleDenied,Contoso.Test.RefusedCommand' "L'utilisateur n'a aucun r$([char]0xF4)le qui autorise Get-TransportRule."
            $script:English = Invoke-Helper $script:RefusedEnglish
            $script:French = Invoke-Helper $script:RefusedFrench 'fr-FR'
        }
        It 'does not fail Discover and leaves the other kinds in place' {
            foreach ($run in $script:English, $script:French) {
                $run.ExitCode | Should -Be 0
                Get-Names $run.Result.Directory | Should -Be @('schema', 'takenUtc', 'by', 'via', 'sendConnectors', 'edgeServers')
                @($run.Result.Directory.sendConnectors) | Should -HaveCount 2
                @($run.Result.Directory.edgeServers) | Should -HaveCount 2
                @($run.Result.Servers) | Should -HaveCount 2
            }
        }
        It 'warns once, by error id and never by message' {
            foreach ($run in $script:English, $script:French) {
                @($run.Result.DirectoryWarnings) | Should -HaveCount 1
                $run.Result.DirectoryWarnings[0] | Should -Match '^Directory: Get-TransportRule could not be read \(RoleDenied,Contoso\.Test\.RefusedCommand System\.InvalidOperationException\): the transport rules are not recorded\.$'
                $run.Raw | Should -Not -Match 'Get-TransportRule\.'
            }
            @($script:French.Result.DirectoryWarnings) | Should -Be @($script:English.Result.DirectoryWarnings)
            $script:French.Raw | Should -Not -Match 'utilisateur'
        }
    }

    Context 'cmdlets that do not exist in the session' {
        It 'warns by error id for each and records what it can' {
            $scenario = Get-Scenario
            $scenario.absent = @('Get-TransportRule', 'Get-EdgeSubscription')
            $run = Invoke-Helper $scenario
            $run.ExitCode | Should -Be 0
            @($run.Result.DirectoryWarnings) | Should -Be @(
                'Directory: Get-TransportRule could not be read (CommandNotFoundException): the transport rules are not recorded.'
                'Directory: Get-EdgeSubscription could not be read (CommandNotFoundException): the Edge subscriptions are not recorded.')
            Get-Names $run.Result.Directory | Should -Not -Contain 'transportRules'
            @($run.Result.Directory.edgeServers.name) | Should -Be @('EDGE01', 'EDGE02')
        }
    }

    Context 'no Edge subscription' {
        BeforeAll {
            $scenario = Get-Scenario
            $scenario.exchangeServers = @($scenario.exchangeServers | Where-Object { -not $_.IsEdgeServer })
            $scenario.edgeSubscriptions = @()
            $script:NoEdge = Invoke-Helper $scenario
        }
        It 'records an empty list of Edge servers, which is not the same as a list that could not be read' {
            $script:NoEdge.ExitCode | Should -Be 0
            Get-Names $script:NoEdge.Result.Directory | Should -Contain 'edgeServers'
            @($script:NoEdge.Result.Directory.edgeServers) | Should -HaveCount 0
            @($script:NoEdge.Result.EdgeServers) | Should -HaveCount 0
            @($script:NoEdge.Result.DirectoryWarnings) | Should -HaveCount 0
            $script:NoEdge.Raw | Should -Match '"edgeServers":\s+\[\s*\]'
        }
        It 'still records the rules and the connectors' {
            @($script:NoEdge.Result.Directory.transportRules) | Should -HaveCount 3
            @($script:NoEdge.Result.Directory.sendConnectors) | Should -HaveCount 2
        }
    }

    Context 'an Edge subscription that Get-ExchangeServer does not list' {
        It 'is recorded from the subscription alone' {
            $scenario = Get-Scenario
            $scenario.exchangeServers = @($scenario.exchangeServers | Where-Object { -not $_.IsEdgeServer })
            $scenario.edgeSubscriptions = @([pscustomobject]@{ Name = 'edge01.dmz.contoso.example'; Site = 'contoso.example/Configuration/Sites/Paris' })
            $run = Invoke-Helper $scenario
            $edges = @($run.Result.Directory.edgeServers)
            $edges | Should -HaveCount 1
            $edges[0].name | Should -Be 'EDGE01'
            $edges[0].fqdn | Should -Be 'edge01.dmz.contoso.example'
            $edges[0].site | Should -Be 'PARIS'
        }
    }

    Context 'names in mixed case' {
        BeforeAll { $script:Mixed = Invoke-Helper (Get-Scenario 'Directory.cmdlets.mixedcase.json') }
        It 'merges an Edge server listed by the organization and by its subscription whatever the case' {
            $script:Mixed.ExitCode | Should -Be 0
            $edges = @($script:Mixed.Result.Directory.edgeServers)
            $edges.name | Should -Be @('EDGE01', 'EDGE03')
            $edges[0].fqdn | Should -BeExactly 'edge01.dmz.contoso.example'
            $edges[0].site | Should -BeExactly 'PARIS'
            @($edges[0].addresses) | Should -Be @('192.0.2.10')
            $edges[1].fqdn | Should -BeExactly ''
            $edges[1].site | Should -BeExactly 'LYON'
            @($edges[1].addresses) | Should -Be @('192.0.2.30')
            @($script:Mixed.Result.EdgeServers) | Should -Be @('EDGE01')
        }
        It 'normalises identifiers, host names and servers and keeps the names of the objects as they are' {
            $rule = @($script:Mixed.Result.Directory.transportRules)[0]
            $rule.guid | Should -BeExactly '0e5f4a10-3b6c-4d7e-8a9b-1c2d3e4f5a01'
            $rule.name | Should -BeExactly 'Mixed CASE Rule'
            $rule.priority | Should -Be 3
            $connector = @($script:Mixed.Result.Directory.sendConnectors)[0]
            $connector.guid | Should -BeExactly '5b0b1c64-6d63-4a5e-9a64-0a1f6a2d1e01'
            $connector.name | Should -BeExactly 'To The INTERNET'
            @($connector.smartHosts) | Should -BeExactly @('smarthost.contoso.example')
            @($connector.sourceServers) | Should -BeExactly @('EXCH01')
        }
        It 'has no warning' {
            @($script:Mixed.Result.DirectoryWarnings) | Should -HaveCount 0
        }
    }

    Context 'an Edge server that does not resolve' {
        It 'is recorded without addresses and the name resolution failure is a warning by error id' {
            $scenario = Get-Scenario
            $scenario.dns = [pscustomobject]@{ 'edge01.dmz.contoso.example' = @('192.0.2.10') }
            $run = Invoke-Helper $scenario
            $run.ExitCode | Should -Be 0
            $edge = @($run.Result.Directory.edgeServers) | Where-Object name -eq 'EDGE02'
            @($edge.addresses) | Should -HaveCount 0
            $edge.fqdn | Should -Be 'edge02.dmz.contoso.example'
            @($run.Result.DirectoryWarnings) | Should -HaveCount 1
            $run.Result.DirectoryWarnings[0] | Should -Match '^Directory: the addresses of Edge Transport server EDGE02 could not be resolved \(.*SocketException.*\)\.$'
        }
    }

    Context 'a cmdlet the 3.1 discovery already required' {
        It 'still fails Discover with its error id' {
            $scenario = Get-Scenario
            Set-Refusal $scenario 'Get-SendConnector' 'RoleDenied,Contoso.Test.RefusedCommand' "Acc$([char]0xE8)s refus$([char]0xE9)."
            $run = Invoke-Helper $scenario 'fr-FR'
            $run.ExitCode | Should -Be 1
            $run.Raw | Should -BeNullOrEmpty
            ($run.Lines -join "`n") | Should -Match 'ErrorId: RoleDenied,Contoso\.Test\.RefusedCommand'
        }
    }

    Context 'helper functions' {
        It 'reads a Send connector list that was not passed by the caller, and records a refusal by error id' {
            $run = Invoke-HelperFunctions @'
function Get-TransportRule {
    [pscustomobject]@{ Guid = [guid]'0E5F4A10-3B6C-4D7E-8A9B-1C2D3E4F5A01'; Name = 'Rule B'; State = 'Enabled'; Mode = 'Enforce'; Priority = '5' }
    [pscustomobject]@{ Guid = $null; Name = 'No identifier'; State = 'Enabled'; Mode = 'Enforce'; Priority = 9 }
    [pscustomobject]@{ Guid = '0e5f4a10-3b6c-4d7e-8a9b-1c2d3e4f5a01'; Name = 'Duplicate of Rule B'; State = 'Enabled'; Mode = 'Enforce'; Priority = 6 }
    [pscustomobject]@{ Guid = '1f6a5b21-4c7d-4e8f-9b0c-2d3e4f5a6b02'; Name = 'Rule A'; State = 'Disabled'; Mode = 'Audit'; Priority = 'not a number' }
}
function Get-SendConnector { throw (New-Object Management.Automation.ErrorRecord((New-Object InvalidOperationException 'Refus'), 'RoleDenied,Contoso.Test.RefusedCommand', 'PermissionDenied', $null)) }
function Get-EdgeSubscription { }
function Resolve-HostAddresses([string]$Name) { return @() }
$record = Get-DirectoryRecord -ExchangeServers @() -Account 'CONTOSO\svc' -Via 'test' -NowUtc ([datetime]::new(2026, 11, 19, 10, 0, 0, [DateTimeKind]::Utc))
$record | ConvertTo-Json -Depth 8
'@
            $run.ExitCode | Should -Be 0
            $record = $run.Text | ConvertFrom-Json
            $record.Directory.takenUtc | Should -Not -BeNullOrEmpty
            $run.Text | Should -Match '"takenUtc":\s+"2026-11-19T10:00:00Z"'
            Get-Names $record.Directory | Should -Be @('schema', 'takenUtc', 'by', 'via', 'transportRules', 'edgeServers')
            @($record.Directory.transportRules.name) | Should -Be @('Rule B', 'Rule A')
            @($record.Directory.transportRules.priority) | Should -Be @(5, $null)
            @($record.Warnings) | Should -Be @(
                'Directory: 1 transport rule(s) without an identifier not recorded.'
                'Directory: Get-SendConnector could not be read (RoleDenied,Contoso.Test.RefusedCommand System.InvalidOperationException): the Send connectors are not recorded.')
        }

        It 'orders its lists the same way under every culture' {
            $snippet = @'
function Get-TransportRule { }
function Get-SendConnector { }
function Get-EdgeSubscription { }
function Resolve-HostAddresses([string]$Name) { return @() }
$connectors = foreach ($name in 'zeta', 'Alpha', 'alpha2', 'Zeta', 'b') { [pscustomobject]@{ Guid = [guid]::NewGuid(); Name = $name; Enabled = $true; DNSRoutingEnabled = $false; SmartHosts = @('B.example', 'a.example'); AddressSpaces = @(); SourceTransportServers = @() } }
$record = Get-DirectoryRecord -ExchangeServers @() -SendConnectors @($connectors) -Account 'a' -Via 'v'
($record.Directory.sendConnectors | ForEach-Object { $_.name }) -join ','
($record.Directory.sendConnectors[0].smartHosts) -join ','
'@
            $french = Invoke-HelperFunctions $snippet 'fr-FR'
            $invariant = Invoke-HelperFunctions $snippet 'en-US'
            $french.ExitCode | Should -Be 0
            $french.Text | Should -Be $invariant.Text
            ($french.Text -split "`n")[0] | Should -Match '^Alpha,alpha2,b,(zeta|Zeta),(zeta|Zeta)$'
            ($french.Text -split "`n")[1] | Should -Be 'a.example,b.example'
        }
    }

    Context 'the helper as a whole' {
        BeforeAll {
            $parseErrors = $null
            $script:Ast = [Management.Automation.Language.Parser]::ParseFile($script:Helper, [ref]$null, [ref]$parseErrors)
            $script:ParseErrors = $parseErrors
            $script:Text = Get-Content -LiteralPath $script:Helper -Raw
        }
        It 'parses and stays compatible with Windows PowerShell 5.1' {
            $script:ParseErrors | Should -BeNullOrEmpty
            $script:Text | Should -Match '#Requires -Version 5\.1'
            $script:Text | Should -Not -Match '\?\?|\?\.|\s\?\s.+\s:\s'
            $script:Text | Should -Not -Match '-AsHashtable|-Parallel|\bForEach-Object\s+-Parallel'
        }
        It 'runs read-only cmdlets only' {
            $own = @($script:Ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false) | ForEach-Object Name)
            $allowed = 'Add-PSSnapin', 'Connect-ExchangeServer', 'ConvertTo-Json', 'ForEach-Object', 'Import-Clixml', 'Import-PSSession', 'Join-Path', 'New-Object', 'New-PSSession', 'Remove-PSSession', 'Select-Object', 'Test-Path', 'Where-Object', 'Write-Output'
            $commands = @($script:Ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -match '^[A-Za-z]+-[A-Za-z]+$' } | Sort-Object -Unique)
            @($commands | Where-Object { $_ -notmatch '^Get-' -and $_ -notin $allowed -and $_ -notin $own }) | Should -HaveCount 0
            $commands | Should -Contain 'Get-TransportRule'
            $commands | Should -Contain 'Get-EdgeSubscription'
        }
    }
}

# The engine side of the snapshots: the files written by Discover are imported at the next collection into discover_snapshot and discover_object,
# and DirectoryLookup answers from them. The samples are the two snapshot files of tests\fixtures\P10 (a rename, a removal, an addition).

Describe 'Discover snapshots in the engine' {
    BeforeAll {
        $root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
        Import-Module (Join-Path $root 'ExchangeLogReport.psd1') -Force
        Initialize-ExlEngine -Root $root
        $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
        $script:Flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
        $script:Stores = [Collections.Generic.List[object]]::new()
        $script:Fixtures = Join-Path $PSScriptRoot 'fixtures\P10'
        $script:Day = 86400000L
        $script:Rule = @{ Block = '0e5f4a10-3b6c-4d7e-8a9b-1c2d3e4f5a01'; Footer = '1f6a5b21-4c7d-4e8f-9b0c-2d3e4f5a6b02'; Journal = '2a7b6c32-5d8e-4f90-8c1d-3e4f5a6b7c03'; Quarantine = '3b8c7d43-6e9f-40a1-9d2e-4f5a6b7c8d04' }
        $script:Connector = @{ Internet = '5b0b1c64-6d63-4a5e-9a64-0a1f6a2d1e01'; Partner = 'c7d3a1f0-2b8e-4c41-8f1d-5e6a7b8c9d02' }

        function Get-Ms([string]$Utc) { [DateTimeOffset]::Parse($Utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeMilliseconds() }
        function New-DirStore { $s = [ExchangeLogReport.Store]::new((Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.sqlite')), $false, 'synthetic'); $script:Stores.Add($s); $s }
        function New-Folder { $f = Join-Path $TestDrive ('snap' + [guid]::NewGuid().ToString('N').Substring(0, 8)); [void][IO.Directory]::CreateDirectory($f); $f }
        function Copy-Sample([string]$Folder, [string]$Stamp) { Copy-Item -LiteralPath (Join-Path $script:Fixtures "ExchangeLogReport.directory.$Stamp.json") -Destination $Folder }
        function ConvertTo-SnapshotStamp([string]$Utc) { ([DateTimeOffset]::Parse($Utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal)).UtcDateTime.ToString("yyyyMMdd'T'HHmmss'Z'") }
        function Write-Snapshot([string]$Folder, [string]$Taken, $Rules, $Connectors, $Edges, [string]$Name, [int]$Schema = 1) {
            $doc = [ordered]@{ schema = $Schema; takenUtc = $Taken; by = 'CONTOSO\svc-elr'; via = 'Exchange Management Shell on EXCH01' }
            if ($null -ne $Rules) { $doc.transportRules = @($Rules) }
            if ($null -ne $Connectors) { $doc.sendConnectors = @($Connectors) }
            if ($null -ne $Edges) { $doc.edgeServers = @($Edges) }
            if (-not $Name) { $Name = 'ExchangeLogReport.directory.' + (ConvertTo-SnapshotStamp $Taken) + '.json' }
            $path = Join-Path $Folder $Name
            [IO.File]::WriteAllText($path, ($doc | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
            $path
        }
        function New-RuleItem([string]$Guid, [string]$Name, [int]$Priority = 0) { [ordered]@{ guid = $Guid; name = $Name; state = 'Enabled'; mode = 'Enforce'; priority = $Priority } }
        function New-ConnectorItem([string]$Guid, [string]$Name) { [ordered]@{ guid = $Guid; name = $Name; enabled = $true; dnsRouting = $true; smartHosts = @(); addressSpaces = @('SMTP:*;1'); sourceServers = @('EXCH01') } }
        function Import-Folder($Store, [string]$Folder, [long]$NowMs = (Get-Ms '2026-11-20T08:00:00Z')) { [ExchangeLogReport.DiscoverDirectory]::Import($Store, $Folder, $NowMs) }

        function Get-DirLookup($Store) { $script:Assembly.GetType('ExchangeLogReport.DirectoryLookup').GetMethod('Read', $script:Flags).Invoke($null, @($Store)) }
        function Invoke-Lookup($Lookup, [string]$Method, [object[]]$Arguments) { $Lookup.GetType().GetMethod($Method, $script:Flags).Invoke($Lookup, $Arguments) }
        function Find-Rule($Lookup, [string]$Guid) {
            $a = [object[]]@($Guid, $null, 0L, $false)
            $found = Invoke-Lookup $Lookup 'TryRule' $a
            [pscustomobject]@{ Found = $found; Name = $a[1]; AsOfMs = $a[2]; Current = $a[3] }
        }
        function Find-Connector($Lookup, [string]$Key) {
            $a = [object[]]@($Key, $null)
            $found = Invoke-Lookup $Lookup 'TrySendConnector' $a
            [pscustomobject]@{ Found = $found; Connector = $a[1] }
        }
        function Test-Edge($Lookup, [string]$Host1) { [bool](Invoke-Lookup $Lookup 'IsEdge' @($Host1)) }
        function Find-Edge($Lookup, [string]$Host1) {
            $a = [object[]]@($Host1, $null)
            $found = Invoke-Lookup $Lookup 'TryEdge' $a
            [pscustomobject]@{ Found = $found; Edge = $a[1] }
        }
        function Get-LastMs($Lookup) { $Lookup.GetType().GetField('LastSnapshotMs', $script:Flags).GetValue($Lookup) }
        function Get-LoadError($Lookup) { $Lookup.GetType().GetField('LoadError', $script:Flags).GetValue($Lookup) }
        function Get-Unknown($Lookup) { @($Lookup.GetType().GetProperty('UnknownSeen', $script:Flags).GetValue($Lookup)) }
        function Get-ObjectRows($Store) { $Store.Query('SELECT kind, guid, name, first_snapshot, last_snapshot FROM discover_object ORDER BY kind, guid', $null).Rows }
        function Get-SnapshotCount($Store) { $Store.Scalar('SELECT COUNT(*) FROM discover_snapshot', $null) }
        function Add-Event($Store, [long]$TimeMs, [string]$EventId, $Connector, $Custom) {
            $Store.Query('INSERT INTO message_event(time_ms, server, event_id, connector, custom_data, log_id) VALUES(@t, ''EXCH01'', @e, @c, @d, @l) RETURNING id', @{ t = $TimeMs; e = $EventId; c = $Connector; d = $Custom; l = [guid]::NewGuid().ToString('N') }) | Out-Null
        }
    }
    AfterAll { foreach ($s in $script:Stores) { try { $s.Dispose() } catch { $null = $_ } } }

    Context 'two snapshots with a rename, a removal and an addition' {
        BeforeAll {
            $script:Store = New-DirStore
            $script:Folder = New-Folder
            Copy-Sample $script:Folder '20261101T100000Z'
            Copy-Sample $script:Folder '20261115T100000Z'
            $script:Result = Import-Folder $script:Store $script:Folder
            $script:Lookup = Get-DirLookup $script:Store
        }
        It 'imports both files, oldest first, and records the time of the latest' {
            $script:Result.Imported | Should -Be 2
            $script:Result.Skipped | Should -Be 0
            $script:Result.LastSnapshotMs | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
            Get-SnapshotCount $script:Store | Should -Be 2
            $script:Store.Scalar("SELECT value FROM metadata WHERE key = 'discover_last_ms'", $null) | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
            (Get-LastMs $script:Lookup) | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
            (Get-LoadError $script:Lookup) | Should -BeNullOrEmpty
        }
        It 'says what each snapshot held, without account or path' {
            @($script:Result.Messages) | Should -HaveCount 2
            $script:Result.Messages[0] | Should -Be 'INFO|Discover snapshot of 2026-11-01 imported: 3 transport rules, 2 Send connectors, 1 Edge server.'
            $script:Result.Messages[1] | Should -Be 'INFO|Discover snapshot of 2026-11-15 imported: 3 transport rules, 1 Send connector, 2 Edge servers.'
            ($script:Result.Messages -join "`n") | Should -Not -Match 'svc-elr|CONTOSO|\\'
        }
        It 'keeps one row per object, keyed by its GUID, with the first and the last snapshot that listed it' {
            $rows = Get-ObjectRows $script:Store
            @($rows).Count | Should -Be 8
            $footer = @($rows | Where-Object { $_[1] -eq $script:Rule.Footer })
            $footer.Count | Should -Be 1
            $footer[0][2] | Should -Be 'Footer for all external mail'
            $footer[0][3] | Should -Be 1
            $footer[0][4] | Should -Be 2
        }
        It 'keeps the identity of a renamed rule and names it with its new name' {
            $r = Find-Rule $script:Lookup $script:Rule.Footer
            $r.Found | Should -BeTrue
            $r.Name | Should -Be 'Footer for all external mail'
            $r.Current | Should -BeTrue
            $r.AsOfMs | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
        }
        It 'shows a rule missing from the latest snapshot with its last known name and the date of the last snapshot that listed it' {
            $r = Find-Rule $script:Lookup $script:Rule.Journal
            $r.Found | Should -BeTrue
            $r.Name | Should -Be 'Legacy journaling bypass'
            $r.Current | Should -BeFalse
            $r.AsOfMs | Should -Be (Get-Ms '2026-11-01T10:00:00Z')
        }
        It 'knows a rule added by the later snapshot, and finds a rule whatever the case and the braces of its identifier' {
            (Find-Rule $script:Lookup $script:Rule.Quarantine).Current | Should -BeTrue
            (Find-Rule $script:Lookup $script:Rule.Quarantine.ToUpperInvariant()).Name | Should -Be 'Quarantine large attachments'
            (Find-Rule $script:Lookup ('{' + $script:Rule.Block.ToUpperInvariant() + '}')).Name | Should -Be 'Block executable attachments'
            (Find-Rule $script:Lookup '00000000-0000-0000-0000-000000000001').Found | Should -BeFalse
            (Find-Rule $script:Lookup 'not an identifier').Found | Should -BeFalse
            (Find-Rule $script:Lookup '').Found | Should -BeFalse
        }
        It 'finds a Send connector by its name in any case, or by its GUID' {
            $c = Find-Connector $script:Lookup 'to the internet'
            $c.Found | Should -BeTrue
            $c.Connector.Guid | Should -Be $script:Connector.Internet
            $c.Connector.Current | Should -BeTrue
            $c.Connector.DnsRouting | Should -BeTrue
            $c.Connector.AddressSpaces | Should -Be @('SMTP:*;1')
            $c.Connector.SourceServers | Should -Be @('EXCH01', 'EXCH02')
            (Find-Connector $script:Lookup $script:Connector.Internet.ToUpperInvariant()).Connector.Name | Should -Be 'To the Internet'
        }
        It 'returns a connector that the latest snapshot no longer lists as not current, with its date and its smart host' {
            $c = Find-Connector $script:Lookup 'TO THE PARTNER RELAY'
            $c.Found | Should -BeTrue
            $c.Connector.Current | Should -BeFalse
            $c.Connector.AsOfMs | Should -Be (Get-Ms '2026-11-01T10:00:00Z')
            $c.Connector.SmartHosts | Should -Be @('relay.partner.example')
            $c.Connector.DnsRouting | Should -BeFalse
            (Find-Connector $script:Lookup 'No such connector').Found | Should -BeFalse
        }
        It 'recognises an Edge Transport server by name, FQDN or address, in any case and in the forms a log shows' {
            foreach ($h in 'EDGE01', 'edge01', 'Edge01.DMZ.Contoso.Example', 'edge01.dmz.contoso.example.', '192.0.2.10', '[192.0.2.10]:25', '192.0.2.10:25', '::ffff:192.0.2.10', 'EDGE02', '192.0.2.20') {
                Test-Edge $script:Lookup $h | Should -BeTrue -Because $h
            }
            foreach ($h in 'edge01.other.example', 'edge03', '192.0.2.11', '10', '', '[', 'smtp.contoso.example') {
                Test-Edge $script:Lookup $h | Should -BeFalse -Because "'$h'"
            }
            Test-Edge $script:Lookup $null | Should -BeFalse
        }
        It 'keeps the previous names of a renamed object, so that an older log still finds it' {
            $data = $script:Store.Query("SELECT data FROM discover_object WHERE guid = '$($script:Rule.Footer)'", $null).Rows[0][0] | ConvertFrom-Json
            @($data.previousNames) | Should -HaveCount 1
            $data.previousNames[0].name | Should -Be 'Footer for external mail'
            $data.previousNames[0].untilMs | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
        }
    }

    Context 'a Send connector that is renamed' {
        It 'is found under the name it has now and under the names it had' {
            $store = New-DirStore; $folder = New-Folder
            [void](Write-Snapshot $folder '2026-11-01T10:00:00Z' @() @((New-ConnectorItem $script:Connector.Internet 'Outbound to Internet')) @())
            [void](Write-Snapshot $folder '2026-11-10T10:00:00Z' @() @((New-ConnectorItem $script:Connector.Internet 'To the Internet')) @())
            [void](Write-Snapshot $folder '2026-11-12T10:00:00Z' @() @((New-ConnectorItem $script:Connector.Internet 'Internet out')) @())
            (Import-Folder $store $folder).Imported | Should -Be 3
            $lookup = Get-DirLookup $store
            foreach ($n in 'Internet out', 'to the internet', 'OUTBOUND TO INTERNET') {
                $c = Find-Connector $lookup $n
                $c.Found | Should -BeTrue -Because $n
                $c.Connector.Guid | Should -Be $script:Connector.Internet
                $c.Connector.Name | Should -Be 'Internet out'
                $c.Connector.Current | Should -BeTrue
            }
            @(Get-ObjectRows $store).Count | Should -Be 1
        }
        It 'gives a name to the connector that holds it now when an older connector had it' {
            $store = New-DirStore; $folder = New-Folder
            [void](Write-Snapshot $folder '2026-11-01T10:00:00Z' @() @((New-ConnectorItem $script:Connector.Internet 'Out')) @())
            [void](Write-Snapshot $folder '2026-11-10T10:00:00Z' @() @((New-ConnectorItem $script:Connector.Internet 'Internet out'), (New-ConnectorItem $script:Connector.Partner 'Out')) @())
            [void](Import-Folder $store $folder)
            (Find-Connector (Get-DirLookup $store) 'out').Connector.Guid | Should -Be $script:Connector.Partner
        }
    }

    Context 'import is idempotent and never goes back in time' {
        It 'imports nothing the second time, whatever happens to the last-imported marker' {
            $store = New-DirStore; $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'; Copy-Sample $folder '20261115T100000Z'
            (Import-Folder $store $folder).Imported | Should -Be 2
            $before = @(Get-ObjectRows $store | ForEach-Object { $_ -join '|' })
            $again = Import-Folder $store $folder
            $again.Imported | Should -Be 0
            $again.Skipped | Should -Be 2
            @($again.Messages) | Should -HaveCount 0
            $store.Exec("DELETE FROM metadata WHERE key = 'discover_last_ms'")
            (Import-Folder $store $folder).Imported | Should -Be 0
            Get-SnapshotCount $store | Should -Be 2
            @(Get-ObjectRows $store | ForEach-Object { $_ -join '|' }) | Should -Be $before
        }
        It 'imports only the files newer than the last one, at the next collection' {
            $store = New-DirStore; $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'
            (Import-Folder $store $folder).Imported | Should -Be 1
            Copy-Sample $folder '20261115T100000Z'
            $next = Import-Folder $store $folder
            $next.Imported | Should -Be 1
            $next.Skipped | Should -Be 1
            @(Get-ObjectRows $store) | Should -HaveCount 8
        }
        It 'does not import an older file that appears after a newer one' {
            $store = New-DirStore; $folder = New-Folder
            Copy-Sample $folder '20261115T100000Z'
            (Import-Folder $store $folder).Imported | Should -Be 1
            Copy-Sample $folder '20261101T100000Z'
            $late = Import-Folder $store $folder
            $late.Imported | Should -Be 0
            Get-SnapshotCount $store | Should -Be 1
            (Find-Rule (Get-DirLookup $store) $script:Rule.Footer).Name | Should -Be 'Footer for all external mail'
        }
        It 'reads the time of the snapshot from the file, and from its name when the file does not say' {
            $store = New-DirStore; $folder = New-Folder
            $a = Write-Snapshot $folder '2026-11-03T08:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @() 'ExchangeLogReport.directory.20261103T080500Z.json'
            $doc = Get-Content -LiteralPath $a -Raw | ConvertFrom-Json
            $doc.PSObject.Properties.Remove('takenUtc')
            Remove-Item -LiteralPath $a
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.20261104T090000Z.json'), ($doc | ConvertTo-Json -Depth 10))
            (Import-Folder $store $folder).Imported | Should -Be 1
            (Get-LastMs (Get-DirLookup $store)) | Should -Be (Get-Ms '2026-11-04T09:00:00Z')
        }
        It 'ignores files that are not snapshots and takes the name of the file in any case' {
            $store = New-DirStore; $folder = New-Folder
            [void](Write-Snapshot $folder '2026-11-03T08:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @() 'EXCHANGELOGREPORT.DIRECTORY.20261103T080000Z.JSON')
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.20261105T080000Z.json.tmp'), '{}')
            [IO.File]::WriteAllText((Join-Path $folder 'notes.txt'), 'x')
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.latest.json'), '{}')
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 1
            @($result.Messages | Where-Object { $_ -like 'WARN*' }) | Should -HaveCount 0
        }
        It 'does nothing when Discover never ran, when the folder is empty or when there is no folder' {
            $store = New-DirStore
            (Import-Folder $store (Join-Path $TestDrive 'missing')).Imported | Should -Be 0
            (Import-Folder $store (New-Folder)).Imported | Should -Be 0
            (Import-Folder $store '').Imported | Should -Be 0
            (Import-Folder $null (New-Folder)).Imported | Should -Be 0
            Get-SnapshotCount $store | Should -Be 0
        }
        It 'does not write through a read-only store' {
            $path = Join-Path $TestDrive ('ro' + [guid]::NewGuid().ToString('N') + '.sqlite')
            $writable = [ExchangeLogReport.Store]::new($path, $false, 'synthetic'); $writable.Dispose()
            $readOnly = [ExchangeLogReport.Store]::new($path, $true, 'synthetic'); $script:Stores.Add($readOnly)
            $folder = New-Folder; Copy-Sample $folder '20261101T100000Z'
            $result = Import-Folder $readOnly $folder
            $result.Imported | Should -Be 0
            @($result.Messages) | Should -HaveCount 0
            (Get-LastMs (Get-DirLookup $readOnly)) | Should -Be 0
        }
    }

    Context 'a kind that a snapshot could not read' {
        BeforeAll {
            $script:Folder = New-Folder
            $script:Store = New-DirStore
            Copy-Sample $script:Folder '20261115T100000Z'
            [void](Import-Folder $script:Store $script:Folder)
            # The latest snapshot has no transportRules property (the command was refused) and an empty list of Edge servers (read, none left).
            [void](Write-Snapshot $script:Folder '2026-11-18T10:00:00Z' $null @((New-ConnectorItem $script:Connector.Internet 'To the Internet')) @())
            $script:Result = Import-Folder $script:Store $script:Folder
            $script:Lookup = Get-DirLookup $script:Store
        }
        It 'keeps the objects of the earlier snapshots, with their own date' {
            $script:Result.Imported | Should -Be 1
            @(Get-ObjectRows $script:Store | Where-Object { $_[0] -eq 'TransportRule' }) | Should -HaveCount 3
            $r = Find-Rule $script:Lookup $script:Rule.Footer
            $r.Name | Should -Be 'Footer for all external mail'
            $r.AsOfMs | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
            $r.Current | Should -BeFalse
        }
        It 'says in the message which kind was not read' {
            $script:Result.Messages[0] | Should -Be 'INFO|Discover snapshot of 2026-11-18 imported: 1 Send connector, 0 Edge servers (not read: transport rules).'
        }
        It 'treats a kind read and empty as read: its objects are not current but nothing says it could not be read' {
            Test-Edge $script:Lookup 'EDGE01' | Should -BeFalse
            $e = Find-Edge $script:Lookup 'EDGE01'
            $e.Found | Should -BeTrue
            $e.Edge.Current | Should -BeFalse
            $e.Edge.AsOfMs | Should -Be (Get-Ms '2026-11-15T10:00:00Z')
            $status = [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, (Get-Ms '2026-11-19T10:00:00Z'), 7)
            @($status.NotRead) | Should -Be @('transport rules')
            @($status.Warnings) | Should -Contain 'Discover could not read the transport rules: your account may not run that command. The reports work without them.'
        }
        It 'treats every kind that a snapshot lists as read, even when it lists nothing' {
            $folder = New-Folder; $store = New-DirStore
            [void](Write-Snapshot $folder '2026-11-18T10:00:00Z' @() @() @())
            [void](Import-Folder $store $folder)
            $status = [ExchangeLogReport.DiscoverDirectory]::Status($store, 30, (Get-Ms '2026-11-19T10:00:00Z'), 7)
            @($status.NotRead) | Should -HaveCount 0
            @($status.Warnings) | Should -HaveCount 0
        }
        It 'names the kinds when several were refused' {
            $folder = New-Folder; $store = New-DirStore
            [void](Write-Snapshot $folder '2026-11-18T10:00:00Z' $null $null @())
            [void](Import-Folder $store $folder)
            $status = [ExchangeLogReport.DiscoverDirectory]::Status($store, 30, (Get-Ms '2026-11-19T10:00:00Z'), 7)
            @($status.Warnings) | Should -Contain 'Discover could not read the transport rules, Send connectors: your account may not run that command. The reports work without them.'
        }
    }

    Context 'an Edge Transport server that is removed' {
        It 'is no longer an Edge for the decision, and the caller can still say that it was one' {
            $store = New-DirStore; $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'
            [void](Write-Snapshot $folder '2026-11-15T10:00:00Z' @() @() @([ordered]@{ name = 'EDGE09'; fqdn = 'edge09.dmz.contoso.example'; addresses = @('192.0.2.90'); site = 'PARIS' }))
            [void](Import-Folder $store $folder)
            $lookup = Get-DirLookup $store
            Test-Edge $lookup 'EDGE01' | Should -BeFalse
            Test-Edge $lookup 'edge09.dmz.contoso.example' | Should -BeTrue
            $old = Find-Edge $lookup '192.0.2.10'
            $old.Found | Should -BeTrue
            $old.Edge.Current | Should -BeFalse
            $old.Edge.Name | Should -Be 'EDGE01'
            $old.Edge.Site | Should -Be 'PARIS'
        }
    }

    Context 'what the logs show against what the snapshots know' {
        BeforeAll {
            $script:Store = New-DirStore
            $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'; Copy-Sample $folder '20261115T100000Z'
            [void](Import-Folder $script:Store $folder)
            $script:Now = Get-Ms '2026-11-20T08:00:00Z'
            $inWindow = $script:Now - 2 * $script:Day
            Add-Event $script:Store $inWindow 'SEND' 'to the internet' $null
            Add-Event $script:Store $inWindow 'SEND' 'To the Partner Relay' $null
            Add-Event $script:Store $inWindow 'SEND' 'Intra-Organization SMTP Send Connector' $null
            Add-Event $script:Store $inWindow 'SEND' 'Client Proxy EXCH01' $null
            Add-Event $script:Store $inWindow 'SEND' 'Contoso Cloud Filter' $null
            Add-Event $script:Store ($script:Now - 30 * $script:Day) 'SEND' 'Old Connector' $null
            Add-Event $script:Store $inWindow 'RECEIVE' 'Default Frontend EXCH01' $null
            Add-Event $script:Store $inWindow 'AGENTINFO' $null "ruleId=$($script:Rule.Footer.ToUpperInvariant());action=AppendDisclaimer;mode=Enforce"
            Add-Event $script:Store $inWindow 'AGENTINFO' $null "ruleId=$($script:Rule.Journal);action=RejectMessage;mode=Enforce"
            Add-Event $script:Store $inWindow 'AGENTINFO' $null 'ruleId=9d9d9d9d-1111-4222-8333-444455556666;action=DeleteMessage;mode=Enforce'
            Add-Event $script:Store $inWindow 'AGENTINFO' $null 'ruleId=not-a-guid;action=DeleteMessage'
            Add-Event $script:Store $inWindow 'AGENTINFO' $null $null
            Add-Event $script:Store ($script:Now - 40 * $script:Day) 'AGENTINFO' $null 'ruleId=7e7e7e7e-1111-4222-8333-444455556666;action=DeleteMessage'
            $script:Status = [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Now, 7)
        }
        It 'lists the connectors and the rule identifiers of the last days that no snapshot knows' {
            $script:Status.HasSnapshot | Should -BeTrue
            @($script:Status.Unknown) | Should -HaveCount 2
            @($script:Status.Unknown) | Should -Contain 'Contoso Cloud Filter'
            @($script:Status.Unknown) | Should -Contain '9d9d9d9d-1111-4222-8333-444455556666'
        }
        It 'does not count what Exchange creates by itself, what a snapshot once listed, a receive connector or an event outside the window' {
            $u = @($script:Status.Unknown)
            $u | Should -Not -Contain 'Intra-Organization SMTP Send Connector'
            $u | Should -Not -Contain 'Client Proxy EXCH01'
            $u | Should -Not -Contain 'To the Partner Relay'
            $u | Should -Not -Contain 'Old Connector'
            $u | Should -Not -Contain 'Default Frontend EXCH01'
            $u | Should -Not -Contain '7e7e7e7e-1111-4222-8333-444455556666'
        }
        It 'widens or narrows the window' {
            @([ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Now, 60).Unknown) | Should -Contain 'Old Connector'
            @([ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Now, 60).Unknown) | Should -Contain '7e7e7e7e-1111-4222-8333-444455556666'
            @([ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Now, 1).Unknown) | Should -HaveCount 0
        }
        It 'reads every rule of an event that names several, in the stored custom data format' {
            $store = New-DirStore; $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'; Copy-Sample $folder '20261115T100000Z'
            [void](Import-Folder $store $folder)
            $at = $script:Now - 2 * $script:Day
            Add-Event $store $at 'AGENTINFO' $null "ruleId=$($script:Rule.Footer);action=AppendDisclaimer;mode=Enforce|ruleId=4f4f4f4f-1111-4222-8333-444455556666;action=Reject;mode=Audit|ruleId=5a5a5a5a-1111-4222-8333-444455556666;action=Delete"
            $unknown = @([ExchangeLogReport.DiscoverDirectory]::Status($store, 30, $script:Now, 7).Unknown)
            $unknown | Should -HaveCount 2
            $unknown | Should -Contain '4f4f4f4f-1111-4222-8333-444455556666'
            $unknown | Should -Contain '5a5a5a5a-1111-4222-8333-444455556666'
        }
        It 'warns with the approved wording and the command to run again' {
            @($script:Status.Warnings) | Should -HaveCount 1
            $script:Status.Warnings[0] | Should -Match '^The logs name 2 connectors or transport rules that the last Discover does not know: .+\. Run \.\\Run-Collector\.cmd -Mode Discover again\.$'
            $script:Status.Warnings[0] | Should -Match 'Contoso Cloud Filter'
        }
        It 'counts the connectors of the hourly SMTP counters too' {
            $hour = [long][Math]::Floor(($script:Now - 3 * $script:Day) / 3600000) * 3600000
            $script:Store.Exec("INSERT INTO smtp_connection_hour(hour_ms, server, direction, role, connector, tls, outcome, n) VALUES($hour, 'EXCH01', 'Send', 'Hub', 'Partner Gateway', '', 1, 4)")
            $script:Store.Exec("INSERT INTO smtp_connection_hour(hour_ms, server, direction, role, connector, tls, outcome, n) VALUES($hour, 'EXCH01', 'Receive', 'Frontend', 'Default Frontend EXCH01', '', 1, 4)")
            @([ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Now, 7).Unknown) | Should -Contain 'Partner Gateway'
            @([ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Now, 7).Unknown) | Should -Not -Contain 'Default Frontend EXCH01'
        }
        It 'gives the health JSON of the host contract' {
            $json = $script:Status.ToJson() | ConvertFrom-Json
            $script:Status.ToJson() | Should -Match '^\{"lastUtc":"2026-11-15T10:00:00Z","ageDays":4,"stale":false,"unknown":\['
            $json.ageDays | Should -Be 4
            $json.stale | Should -BeFalse
            @($json.unknown) | Should -HaveCount 2
            @($json.PSObject.Properties.Name) | Should -Be @('lastUtc', 'ageDays', 'stale', 'unknown')
        }
    }

    Context 'the age of the latest snapshot' {
        BeforeAll {
            $script:Store = New-DirStore
            $folder = New-Folder
            Copy-Sample $folder '20261115T100000Z'
            [void](Import-Folder $script:Store $folder)
            $script:Taken = Get-Ms '2026-11-15T10:00:00Z'
        }
        It 'is fine up to the limit' {
            $s = [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Taken + 30 * $script:Day, 7)
            $s.Stale | Should -BeFalse
            $s.AgeDays | Should -Be 30
            @($s.Warnings) | Should -HaveCount 0
        }
        It 'warns once it is older than the limit' {
            $s = [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Taken + 30 * $script:Day + 1, 7)
            $s.Stale | Should -BeTrue
            @($s.Warnings) | Should -HaveCount 1
            $s.Warnings[0] | Should -Be 'The last Discover is 30 days old (2026-11-15). Names of connectors and transport rules may have changed since. Run .\Run-Collector.cmd -Mode Discover again.'
            ($s.ToJson() | ConvertFrom-Json).stale | Should -BeTrue
        }
        It 'follows the configured limit, kept in its bounds' {
            [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 7, $script:Taken + 8 * $script:Day, 7).Stale | Should -BeTrue
            [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 0, $script:Taken + 2 * $script:Day, 7).Stale | Should -BeTrue
            [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 1000000, $script:Taken + 3000 * $script:Day, 7).Stale | Should -BeFalse
        }
        It 'never gives a negative age when the clock is behind' {
            $s = [ExchangeLogReport.DiscoverDirectory]::Status($script:Store, 30, $script:Taken - 5 * $script:Day, 7)
            $s.AgeDays | Should -Be 0
            $s.Stale | Should -BeFalse
        }
    }

    Context 'a database that never had a snapshot' {
        It 'knows nothing, names nothing and says that Discover has not recorded the directory' {
            $store = New-DirStore
            $lookup = Get-DirLookup $store
            (Get-LastMs $lookup) | Should -Be 0
            (Find-Rule $lookup $script:Rule.Block).Found | Should -BeFalse
            (Find-Connector $lookup 'To the Internet').Found | Should -BeFalse
            Test-Edge $lookup 'EDGE01' | Should -BeFalse
            Invoke-Lookup $lookup 'NoteSeen' @('connector', 'Anything') | Out-Null
            Invoke-Lookup $lookup 'NoteSeen' @('rule', $script:Rule.Block) | Out-Null
            Get-Unknown $lookup | Should -HaveCount 0
            $s = [ExchangeLogReport.DiscoverDirectory]::Status($store, 30)
            $s.HasSnapshot | Should -BeFalse
            $s.Stale | Should -BeFalse
            @($s.Warnings) | Should -HaveCount 1
            $s.Warnings[0] | Should -Be 'Discover has not recorded the connectors, transport rules and Edge servers yet. Rejections show the identifier of the rule, and "Sent to Edge" is never shown. Run .\Run-Collector.cmd -Mode Discover once with this version.'
            $s.ToJson() | Should -Be '{"lastUtc":null,"ageDays":null,"stale":false,"unknown":[]}'
        }
        It 'reads a database that has no snapshot tables as empty' {
            $store = New-DirStore
            $store.Exec('DROP TABLE discover_object')
            $store.Exec('DROP TABLE discover_snapshot')
            $lookup = Get-DirLookup $store
            (Get-LastMs $lookup) | Should -Be 0
            (Get-LoadError $lookup) | Should -BeNullOrEmpty
            (Import-Folder $store (New-Folder)).Imported | Should -Be 0
            $folder = New-Folder; Copy-Sample $folder '20261101T100000Z'
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 0
            @($result.Messages) | Should -HaveCount 0
            [ExchangeLogReport.DiscoverDirectory]::Status($store, 30).HasSnapshot | Should -BeFalse
        }
    }

    Context 'what NoteSeen remembers' {
        BeforeAll {
            $script:Store = New-DirStore
            $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'; Copy-Sample $folder '20261115T100000Z'
            [void](Import-Folder $script:Store $folder)
        }
        It 'knows a renamed rule, a removed rule and a removed connector, whatever the case, and flags the others once' {
            $lookup = Get-DirLookup $script:Store
            foreach ($id in $script:Rule.Footer.ToUpperInvariant(), $script:Rule.Journal, ('{' + $script:Rule.Block + '}')) { Invoke-Lookup $lookup 'NoteSeen' @('rule', $id) | Out-Null }
            foreach ($n in 'TO THE PARTNER RELAY', 'to the internet', 'Intra-Organization SMTP Send Connector', 'client proxy exch02', '', '   ') { Invoke-Lookup $lookup 'NoteSeen' @('connector', $n) | Out-Null }
            Get-Unknown $lookup | Should -HaveCount 0
            foreach ($n in 'Hybrid Relay', 'HYBRID RELAY', ' hybrid relay ') { Invoke-Lookup $lookup 'NoteSeen' @('Send connector', $n) | Out-Null }
            Invoke-Lookup $lookup 'NoteSeen' @('Transport Rule', '8f8f8f8f-1111-4222-8333-444455556666') | Out-Null
            Invoke-Lookup $lookup 'NoteSeen' @('Transport Rule', '8F8F8F8F-1111-4222-8333-444455556666') | Out-Null
            Invoke-Lookup $lookup 'NoteSeen' @('mailbox', 'ignored') | Out-Null
            Invoke-Lookup $lookup 'NoteSeen' @($null, 'ignored') | Out-Null
            Invoke-Lookup $lookup 'NoteSeen' @('connector', $null) | Out-Null
            $u = Get-Unknown $lookup
            $u | Should -HaveCount 2
            $u | Should -Contain '8f8f8f8f-1111-4222-8333-444455556666'
            @($u | Where-Object { $_ -ieq 'hybrid relay' }) | Should -HaveCount 1
        }
        It 'stays correct when several threads note at once, and is bounded' {
            $lookup = Get-DirLookup $script:Store
            1..4 | ForEach-Object -Parallel {
                $l = $using:lookup
                $m = $l.GetType().GetMethod('NoteSeen', [Reflection.BindingFlags]'NonPublic,Public,Instance')
                foreach ($i in 1..3000) { [void]$m.Invoke($l, @('connector', "Connector $i")) }
            } -ThrottleLimit 4
            $count = (Get-Unknown $lookup).Count
            $count | Should -Be 3000
            Invoke-Lookup $lookup 'NoteSeen' @('connector', ('x' * 513)) | Out-Null
            (Get-Unknown $lookup).Count | Should -Be 3000
        }
    }

    Context 'hostile and damaged snapshot files' {
        It 'leaves a truncated, an empty and a binary file alone and goes on with the next valid file' {
            $store = New-DirStore; $folder = New-Folder
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.20261101T100000Z.json'), '{ "schema": 1, "takenUtc": "2026-11-01T10:00:00Z", "transportRules": [ { "guid": ')
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.20261102T100000Z.json'), '')
            [IO.File]::WriteAllBytes((Join-Path $folder 'ExchangeLogReport.directory.20261103T100000Z.json'), [byte[]](0xFF, 0xFE, 0x00, 0x80, 0xC3, 0x28, 0x7B, 0x7D))
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.20261104T100000Z.json'), '[1,2,3]')
            Copy-Sample $folder '20261115T100000Z'
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 1
            $result.Skipped | Should -Be 4
            @($result.Messages | Where-Object { $_ -like 'WARN*' }) | Should -HaveCount 4
            ($result.Messages -join "`n") | Should -Not -Match [regex]::Escape($folder)
            Get-SnapshotCount $store | Should -Be 1
            (Find-Rule (Get-DirLookup $store) $script:Rule.Footer).Found | Should -BeTrue
        }
        It 'retries a damaged file at the next collection, and imports it once it is repaired' {
            $store = New-DirStore; $folder = New-Folder
            $path = Join-Path $folder 'ExchangeLogReport.directory.20261105T100000Z.json'
            [IO.File]::WriteAllText($path, '{ broken')
            (Import-Folder $store $folder).Imported | Should -Be 0
            (Import-Folder $store $folder).Imported | Should -Be 0
            Remove-Item -LiteralPath $path
            [void](Write-Snapshot $folder '2026-11-05T10:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @())
            (Import-Folder $store $folder).Imported | Should -Be 1
        }
        It 'refuses a snapshot of another format, one dated in the future and one nested too deeply' {
            $store = New-DirStore; $folder = New-Folder
            [void](Write-Snapshot $folder '2026-11-05T10:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @() -Schema 2)
            [void](Write-Snapshot $folder '2027-11-05T10:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @())
            $deep = ('[' * 200) + (']' * 200)
            [IO.File]::WriteAllText((Join-Path $folder 'ExchangeLogReport.directory.20261107T100000Z.json'), '{ "schema": 1, "takenUtc": "2026-11-07T10:00:00Z", "transportRules": ' + $deep + ' }')
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 0
            @($result.Messages | Where-Object { $_ -like 'WARN*' }) | Should -HaveCount 3
            ($result.Messages -join "`n") | Should -Match 'format this version does not read'
            ($result.Messages -join "`n") | Should -Match 'dated in the future'
            Get-SnapshotCount $store | Should -Be 0
        }
        It 'does not let a future date block the snapshots that follow' {
            $store = New-DirStore; $folder = New-Folder
            [void](Write-Snapshot $folder '2036-01-01T00:00:00Z' @() @() @())
            [void](Import-Folder $store $folder)
            [void](Write-Snapshot $folder '2026-11-18T10:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @())
            (Import-Folder $store $folder).Imported | Should -Be 1
        }
        It 'does not read a file larger than 16 MB' {
            $store = New-DirStore; $folder = New-Folder
            $path = Join-Path $folder 'ExchangeLogReport.directory.20261105T100000Z.json'
            $stream = [IO.File]::Create($path); $stream.SetLength(17MB); $stream.Dispose()
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 0
            ($result.Messages -join "`n") | Should -Match 'larger than 16 MB'
        }
        It 'accepts a file that begins with a byte order mark' {
            $store = New-DirStore; $folder = New-Folder
            $path = Write-Snapshot $folder '2026-11-05T10:00:00Z' @((New-RuleItem $script:Rule.Block 'Block')) @() @()
            $bytes = [IO.File]::ReadAllBytes($path)
            [IO.File]::WriteAllBytes($path, [byte[]](@(0xEF, 0xBB, 0xBF) + $bytes))
            (Import-Folder $store $folder).Imported | Should -Be 1
        }
        It 'keeps names as text: control characters removed, length bounded, markup untouched' {
            $store = New-DirStore; $folder = New-Folder
            $long = 'N' * 1048576
            $rules = @(
                (New-RuleItem $script:Rule.Block "Block`u{0}`u{1B}[31m<script>alert(1)</script> & `"quoted`"`r`nsecond line"),
                (New-RuleItem $script:Rule.Footer $long)
            )
            [void](Write-Snapshot $folder '2026-11-05T10:00:00Z' $rules @() @())
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 1
            $lookup = Get-DirLookup $store
            $a = (Find-Rule $lookup $script:Rule.Block).Name
            $a | Should -Be 'Block[31m<script>alert(1)</script> & "quoted"second line'
            $a | Should -Not -Match '[\x00-\x1F]'
            (Find-Rule $lookup $script:Rule.Footer).Name.Length | Should -Be 512
        }
        It 'refuses an object without a valid identifier, takes the first of a duplicate, and says how many it left out' {
            $store = New-DirStore; $folder = New-Folder
            $rules = @(
                (New-RuleItem 'not-a-guid' 'Bad one'), (New-RuleItem '' 'Empty'), (New-RuleItem $script:Rule.Block 'First'),
                (New-RuleItem $script:Rule.Block.ToUpperInvariant() 'Second'), (New-RuleItem ('{' + $script:Rule.Footer + '}') 'Braces')
            )
            [void](Write-Snapshot $folder '2026-11-05T10:00:00Z' $rules @() @())
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 1
            $lookup = Get-DirLookup $store
            (Find-Rule $lookup $script:Rule.Block).Name | Should -Be 'First'
            (Find-Rule $lookup $script:Rule.Footer).Name | Should -Be 'Braces'
            @(Get-ObjectRows $store) | Should -HaveCount 2
            ($result.Messages -join "`n") | Should -Match '2 object\(s\) of the Discover snapshot .* without a valid identifier'
        }
        It 'stops at 20,000 objects of a kind' {
            $store = New-DirStore; $folder = New-Folder
            $rules = 1..20500 | ForEach-Object { [ordered]@{ guid = [guid]::NewGuid().ToString(); name = "Rule $_"; state = 'Enabled'; mode = 'Enforce'; priority = $_ } }
            [void](Write-Snapshot $folder '2026-11-05T10:00:00Z' $rules @() @())
            $result = Import-Folder $store $folder
            $result.Imported | Should -Be 1
            $store.Scalar("SELECT COUNT(*) FROM discover_object WHERE kind = 'TransportRule'", $null) | Should -Be 20000
            ($result.Messages -join "`n") | Should -Match '500 object\(s\)'
        }
        It 'bounds the lists of a connector and ignores values that are not text' {
            $store = New-DirStore; $folder = New-Folder
            $c = [ordered]@{ guid = $script:Connector.Internet; name = 'To the Internet'; enabled = 'maybe'; dnsRouting = 1; smartHosts = @(1..150 | ForEach-Object { "h$_.example" }) + @(7, $null); addressSpaces = 'SMTP:*;1'; sourceServers = @(('s' * 300)) }
            [void](Write-Snapshot $folder '2026-11-05T10:00:00Z' @() @($c) @())
            [void](Import-Folder $store $folder)
            $found = (Find-Connector (Get-DirLookup $store) 'To the Internet').Connector
            $found.SmartHosts.Count | Should -Be 100
            $found.AddressSpaces.Count | Should -Be 0
            $found.SourceServers[0].Length | Should -Be 256
            $found.Enabled | Should -BeTrue
            $found.DnsRouting | Should -BeFalse
        }
        It 'does not store the account that ran Discover' {
            $store = New-DirStore; $folder = New-Folder
            Copy-Sample $folder '20261101T100000Z'
            [void](Import-Folder $store $folder)
            $text = ($store.Query('SELECT origin FROM discover_snapshot', $null).Rows | ForEach-Object { $_[0] }) -join "`n"
            $text | Should -Match '^kinds:TransportRule,SendConnector,EdgeServer;via:Exchange Management Shell on EXCH01$'
            $text | Should -Not -Match 'svc-elr|CONTOSO'
        }
    }

    Context 'any Windows language' {
        It 'gives the same results and texts in French culture' {
            $saved = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
                $store = New-DirStore; $folder = New-Folder
                Copy-Sample $folder '20261101T100000Z'; Copy-Sample $folder '20261115T100000Z'
                $result = Import-Folder $store $folder
                $result.Imported | Should -Be 2
                $result.Messages[0] | Should -Be 'INFO|Discover snapshot of 2026-11-01 imported: 3 transport rules, 2 Send connectors, 1 Edge server.'
                $now = (Get-Ms '2026-11-15T10:00:00Z') + 31 * $script:Day
                $s = [ExchangeLogReport.DiscoverDirectory]::Status($store, 30, $now, 7)
                $s.Warnings[0] | Should -Be 'The last Discover is 31 days old (2026-11-15). Names of connectors and transport rules may have changed since. Run .\Run-Collector.cmd -Mode Discover again.'
                ($s.ToJson() | ConvertFrom-Json).ageDays | Should -Be 31
                $s.ToJson() | Should -Match '"lastUtc":"2026-11-15T10:00:00Z"'
                $lookup = Get-DirLookup $store
                (Find-Rule $lookup $script:Rule.Footer).Name | Should -Be 'Footer for all external mail'
                Test-Edge $lookup 'EDGE01' | Should -BeTrue
                Test-Edge $lookup '192.0.2.10' | Should -BeTrue
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
        }
    }

    Context 'the wording of the detail lines' {
        It 'uses the approved sentences for an object missing from the latest snapshot' {
            $type = $script:Assembly.GetType('ExchangeLogReport.DirectoryText')
            $ms = Get-Ms '2026-11-01T10:00:00Z'
            $type.GetMethod('AsKnownOn', $script:Flags).Invoke($null, @('SendConnector', 'To the Partner Relay', $ms)) | Should -Be 'Connector "To the Partner Relay" as known on 2026-11-01: run Discover again.'
            $type.GetMethod('AsKnownOn', $script:Flags).Invoke($null, @('TransportRule', 'Legacy journaling bypass', $ms)) | Should -Be 'Transport rule "Legacy journaling bypass" as known on 2026-11-01.'
            $type.GetMethod('UnknownRule', $script:Flags).Invoke($null, @('1f6a5b21')) | Should -Be 'Rejected by a transport rule (identifier 1f6a5b21).'
        }
    }
}

Describe 'Discovery helper mailbox databases' {
    BeforeAll {
        $script:DatabaseScenario = {
            $s = Get-Scenario
            $databases = @(
                [pscustomobject]@{ Name = 'DB01'; EdbFilePath = 'D:\Databases\DB01\DB01.edb'; LogFolderPath = 'D:\Databases\DB01'; Servers = @([pscustomobject]@{ Name = 'EXCH01' }, [pscustomobject]@{ Name = 'EXCH02' }); Server = [pscustomobject]@{ Name = 'EXCH01' } }
                [pscustomobject]@{ Name = 'DB02'; EdbFilePath = 'E:\Databases\DB02\DB02.edb'; LogFolderPath = 'F:\Logs\DB02'; Servers = @(); Server = [pscustomobject]@{ Name = 'exch01' } }
                [pscustomobject]@{ Name = 'DB03'; EdbFilePath = 'D:\Databases\DB03\DB03.edb'; LogFolderPath = 'D:\Databases\DB03'; Servers = @([pscustomobject]@{ Name = 'EXCH02' }) }
                [pscustomobject]@{ Name = 'Orphan'; EdbFilePath = 'D:\Databases\Orphan.edb'; LogFolderPath = 'D:\Databases'; Servers = @(); Server = $null }
            )
            $s | Add-Member -NotePropertyName databases -NotePropertyValue $databases -Force
            $s
        }
    }

    It 'lists the databases under the server that holds each of them, with the file and the folder of the logs as Exchange writes them' {
        $run = Invoke-Helper (& $script:DatabaseScenario) 'fr-FR'
        $run.ExitCode | Should -Be 0
        $servers = @($run.Result.Servers)
        $one = @($servers | Where-Object Name -eq 'EXCH01')[0]
        $two = @($servers | Where-Object Name -eq 'EXCH02')[0]
        @($one.Databases | ForEach-Object Name) | Should -Be @('DB01', 'DB02')
        @($two.Databases | ForEach-Object Name) | Should -Be @('DB01', 'DB03')
        Get-Names $one.Databases[0] | Should -Be @('Name', 'EdbFilePath', 'LogFolderPath')
        $one.Databases[0].EdbFilePath | Should -BeExactly 'D:\Databases\DB01\DB01.edb'
        $one.Databases[1].LogFolderPath | Should -BeExactly 'F:\Logs\DB02'
        @($run.Result.Servers | ForEach-Object { @($_.Warnings) }) | Should -HaveCount 0
    }

    It 'reads them once for the organisation, without -Status' {
        # The stand-in cmdlet takes no parameter: a call with -Status would have failed the helper.
        $run = Invoke-Helper (& $script:DatabaseScenario)
        $run.ExitCode | Should -Be 0
        $run.Lines | Should -Not -Match 'Status'
    }

    It 'gives a server that holds none an empty list, and a warning with the error id only when the cmdlet is refused, in any language' {
        $s = & $script:DatabaseScenario
        Set-Refusal $s 'Get-MailboxDatabase' 'DeniedForTheTest' "Acc$([char]0xE8)s refus$([char]0xE9) pour ce compte"
        $run = Invoke-Helper $s 'fr-FR'
        $run.ExitCode | Should -Be 0
        foreach ($server in @($run.Result.Servers)) {
            @($server.Databases) | Should -HaveCount 0
            ($server.Warnings -join ' ') | Should -Match 'The mailbox databases were not read \(DeniedForTheTest'
            ($server.Warnings -join ' ') | Should -Not -Match 'refus'
        }
    }

    It 'says that the cmdlet is missing, by its error id' {
        $s = & $script:DatabaseScenario
        $s | Add-Member -NotePropertyName absent -NotePropertyValue @('Get-MailboxDatabase') -Force
        $run = Invoke-Helper $s
        $run.ExitCode | Should -Be 0
        (@($run.Result.Servers)[0].Warnings -join ' ') | Should -Match 'The mailbox databases were not read \(CommandNotFoundException\)'
    }
}
