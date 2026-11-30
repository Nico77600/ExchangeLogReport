#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The identity of a device (DeviceRules), the letters, the Device columns of the clients and client sessions files and the report with and without
# the devices. Synthetic names only. The portal side is in Serve.Devices.Tests.ps1, the page in Page.Devices.Tests.ps1.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'fixtures\P04\New-DeviceStore.ps1')
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:Work = Join-Path $script:Root ('bin\t\d' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    function Get-Identity([string]$User, [string]$Protocol, [string]$Address, [string]$Agent, [string]$DeviceId = $null, [string]$DeviceType = $null, [string]$Software = $null) {
        $type = $script:Assembly.GetType('ExchangeLogReport.DeviceRules', $true)
        $type.GetMethod('Compute', $script:Internal).Invoke($null, @($User, $Protocol, $Address, $Agent, $DeviceId, $DeviceType, $Software))
    }
    function Get-Letter([int]$Rank) { $script:Assembly.GetType('ExchangeLogReport.DeviceRules', $true).GetMethod('Letter', $script:Internal).Invoke($null, @($Rank)) }
    $script:Outlook = 'Microsoft Office/16.0 (Windows NT 10.0; Microsoft Outlook 16.0.17928; Pro)'
    $script:Edge = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/129.0.0.0 Safari/537.36 Edg/129.0.0.0'
    $script:Store = New-DeviceStore -Path (Join-Path $script:Work 'devices.sqlite') -BulkSessions 3000
    $script:Full = Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'full')
    $script:Clients = Import-Csv -LiteralPath (Join-Path $script:Work 'full\ExchangeLogs-Clients.csv') -Delimiter ';'
    $script:Sessions = Import-Csv -LiteralPath (Join-Path $script:Work 'full\ExchangeLogs-ClientSessions.csv') -Delimiter ';'
}

AfterAll {
    if ($script:Store) { $script:Store.Dispose() }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Identity of a device' {
    It 'is one device for every protocol of one computer: Mapi, Ews, Autodiscover, Oab and RpcHttp' {
        $ids = foreach ($protocol in 'Mapi', 'Ews', 'Autodiscover', 'Oab', 'RpcHttp', 'Rest') { (Get-Identity 'contoso\alice' $protocol '10.0.0.1' $script:Outlook).Id }
        @($ids | Select-Object -Unique).Count | Should -Be 1
        # The build of the back end does not change the identity either.
        (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $script:Outlook $null $null 'OUTLOOK.EXE 16.0.17928').Id | Should -BeExactly $ids[0]
    }

    It 'tells two computers of one Outlook build apart by their address, and the same computer across two builds of one major version is one' {
        (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $script:Outlook).Id | Should -Not -BeExactly (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.2' $script:Outlook).Id
        $update = $script:Outlook.Replace('16.0.17928', '16.0.18025')
        (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $update).Id | Should -BeExactly (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $script:Outlook).Id
        (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $script:Outlook.Replace('16.0', '15.0')).Id | Should -Not -BeExactly (Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $script:Outlook).Id
    }

    It 'tells two phones of one model apart by their device ID, whatever their address, and ignores the case of the ID and of the agent' {
        $a = Get-Identity 'contoso\alice' 'Eas' '198.51.100.5' 'Apple-iPhone15C2/2107.102' 'AAAA1111BBBB2222' 'iPhone'
        $moved = Get-Identity 'contoso\alice' 'Eas' '203.0.113.9' 'Apple-iPhone15C2/2107.102' 'AAAA1111BBBB2222' 'iPhone'
        $cased = Get-Identity 'CONTOSO\Alice' 'EAS' '198.51.100.5' 'APPLE-IPHONE15C2/2107.102' 'aaaa1111bbbb2222' 'IPHONE'
        $second = Get-Identity 'contoso\alice' 'Eas' '198.51.100.5' 'Apple-iPhone15C2/2107.102' 'CCCC3333DDDD4444' 'iPhone'
        $moved.Id | Should -BeExactly $a.Id
        $cased.Id | Should -BeExactly $a.Id
        $second.Id | Should -Not -BeExactly $a.Id
        $a.Kind | Should -BeExactly 'ActiveSync'
        $a.IdentifiedBy | Should -BeExactly 'ActiveSync device ID'
        $a.Label | Should -BeExactly 'iPhone - iPhone15C2 ...2222'
        $a.Version | Should -BeExactly '2107.102'
    }

    It 'never merges two accounts, even behind one address with one build' {
        $a = Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $script:Outlook
        $b = Get-Identity 'contoso\bob' 'Mapi' '10.0.0.1' $script:Outlook
        $b.Id | Should -Not -BeExactly $a.Id
        (Get-Identity 'contoso\alice' 'Eas' '' 'Apple-iPhone15C2/1' 'AAAA1111BBBB2222').Id | Should -Not -BeExactly (Get-Identity 'contoso\bob' 'Eas' '' 'Apple-iPhone15C2/1' 'AAAA1111BBBB2222').Id
    }

    It 'gives the same identity for the same values, whatever the number of connections read before, and a different one for a different value' {
        $first = Get-Identity 'contoso\memo' 'Mapi' '10.9.0.1' $script:Outlook
        foreach ($n in 1..60) { $null = Get-Identity "contoso\other$n" 'Mapi' "10.9.1.$n" $script:Outlook }
        $again = Get-Identity 'contoso\memo' 'Mapi' '10.9.0.1' $script:Outlook
        $again.Id | Should -BeExactly $first.Id
        $again.Label | Should -BeExactly $first.Label
        (Get-Identity 'contoso\memo' 'Mapi' '10.9.0.2' $script:Outlook).Id | Should -Not -BeExactly $first.Id
        # A value that differs by one field of the seven is another connection: the fields do not run into each other.
        (Get-Identity 'contoso\memo' 'Eas' '' 'ab' 'c').Id | Should -Not -BeExactly (Get-Identity 'contoso\memo' 'Eas' '' 'a' 'bc').Id
    }

    It 'stays correct beyond the bound of what it remembers' {
        $known = Get-Identity 'contoso\bound' 'Mapi' '10.8.0.1' $script:Outlook
        $compute = $script:Assembly.GetType('ExchangeLogReport.DeviceRules', $true).GetMethod('Compute', $script:Internal)
        foreach ($n in 1..50500) { $null = $compute.Invoke($null, @("contoso\flood$n", 'Eas', '198.51.100.7', 'Apple-iPhone15C2/2107.102', ('DEV{0:D8}' -f $n), 'iPhone', $null)) }
        $after = Get-Identity 'contoso\bound' 'Mapi' '10.8.0.1' $script:Outlook
        $after.Id | Should -BeExactly $known.Id
        $after.Key | Should -BeExactly $known.Key
    }

    It 'gives the kind, the label and the line "Identified by" of each client family' {
        $cases = @(
            @{ Args = @('contoso\alice', 'Mapi', '10.2.86.239', $script:Outlook); Kind = 'Outlook'; Label = 'Windows PC - Outlook 16.0 - 10.2.86.239'; By = 'address + Outlook build'; Version = '16.0.17928' }
            @{ Args = @('contoso\alice', 'Mapi', '10.2.86.239', 'Microsoft Office/15.0 (Windows NT 6.1; Microsoft Outlook 15.0.5537; Pro)'); Kind = 'Outlook'; Label = 'Windows PC - Outlook 2013 - 10.2.86.239'; By = 'address + Outlook build'; Version = '15.0.5537' }
            @{ Args = @('contoso\alice', 'Ews', '10.2.86.240', 'MacOutlook/16.78.0.230 (Intel Mac OS X 14.2)'); Kind = 'Outlook'; Label = 'Mac - Outlook 16 - 10.2.86.240'; By = 'address + Outlook build'; Version = '16.78.0.230' }
            @{ Args = @('contoso\alice', 'Mapi', '10.2.86.241', $null); Kind = 'Outlook'; Label = 'Windows PC - Outlook - 10.2.86.241'; By = 'address + Outlook build'; Version = '' }
            @{ Args = @('contoso\alice', 'Owa', '10.8.121.179', $script:Edge); Kind = 'Browser'; Label = 'Browser - Edge - 10.8.121.179'; By = 'address + user agent'; Version = '129' }
            @{ Args = @('contoso\alice', 'Owa', '10.8.121.180', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:130.0) Gecko/20100101 Firefox/130.0'); Kind = 'Browser'; Label = 'Browser - Firefox - 10.8.121.180'; By = 'address + user agent'; Version = '130' }
            @{ Args = @('contoso\alice', 'Owa', '10.8.121.181', 'Mozilla/5.0 (Windows NT 6.1; WOW64; Trident/7.0; rv:11.0) like Gecko'); Kind = 'Browser'; Label = 'Browser - Internet Explorer - 10.8.121.181'; By = 'address + user agent'; Version = '11' }
            @{ Args = @('contoso\alice', 'Ews', '10.7.243.105', 'ERP-Connector/2.1'); Kind = 'Application'; Label = 'ERP-Connector - 10.7.243.105'; By = 'address + user agent'; Version = '2.1' }
            @{ Args = @('contoso\alice', 'Imap4', '10.7.243.106', $null); Kind = 'Application'; Label = 'IMAP4 client - 10.7.243.106'; By = 'address + user agent'; Version = '' }
        )
        foreach ($case in $cases) {
            $arguments = $case.Args
            $identity = Get-Identity @arguments
            $identity.Kind | Should -BeExactly $case.Kind -Because $case.Label
            $identity.Label | Should -BeExactly $case.Label
            $identity.IdentifiedBy | Should -BeExactly $case.By
            $identity.Version | Should -BeExactly $case.Version -Because $case.Label
            $identity.Key | Should -BeExactly $identity.Key.ToLowerInvariant()
            $identity.Id | Should -Match '^[0-9a-f]{12}$'
        }
    }

    It 'gives the same identity under French culture' {
        $before = [Globalization.CultureInfo]::CurrentCulture
        try {
            [Globalization.CultureInfo]::CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            $identity = Get-Identity 'CONTOSO\ALICE' 'MAPI' '10.0.0.1' $script:Outlook.ToUpperInvariant()
            $identity.Key | Should -BeExactly 'outlook|contoso\alice|10.0.0.1|windows|16'
            $identity.Label | Should -BeExactly 'Windows PC - Outlook 16.0 - 10.0.0.1'
            (Get-Letter 3) | Should -BeExactly 'D'
        } finally { [Globalization.CultureInfo]::CurrentCulture = $before }
    }

    It 'bounds and cleans what a hostile log line can put in a user agent, an address or a device ID' {
        $huge = 'Microsoft Office/16.0 (' + ('A' * 1048576) + ')'
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $identity = Get-Identity 'contoso\alice' 'Mapi' '10.0.0.1' $huge
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
        $identity.Label.Length | Should -BeLessThan 120
        $control = Get-Identity "contoso\alice`r`n" 'Eas' "10.0.0.1`t|" "Apple-iPhone`u{0007}15C2/1|2" "dev|ice`u{0000}ID99" "iPhone`r`n<script>alert(1)</script>"
        $control.Key | Should -Not -Match '[\x00-\x1f]'
        $control.Label | Should -Not -Match '[\x00-\x1f]'
        ($control.Key -split '\|').Count | Should -Be 3
        $control.Id | Should -Match '^[0-9a-f]{12}$'
        $none = Get-Identity $null $null $null $null $null $null $null
        $none.Id | Should -Match '^[0-9a-f]{12}$'
        $none.Label | Should -Not -BeNullOrEmpty
        $wide = Get-Identity 'contoso\alice' 'Ews' '10.0.0.1' ('x' * 100000 + '/1')
        $wide.Label.Length | Should -BeLessThan 160
    }

    It 'numbers devices A to Z, then AA, AB and so on' {
        $letters = @{ 0 = 'A'; 1 = 'B'; 25 = 'Z'; 26 = 'AA'; 27 = 'AB'; 51 = 'AZ'; 52 = 'BA'; 701 = 'ZZ'; 702 = 'AAA' }
        foreach ($rank in $letters.Keys) { Get-Letter $rank | Should -BeExactly $letters[$rank] -Because "rank $rank" }
        { Get-Letter -1 } | Should -Throw
    }
}

Describe 'Device columns of the report' {
    It 'appends Device, Device identifier and Identified by to the clients file and leaves the first fourteen columns as they were' {
        $names = (Get-Content -LiteralPath (Join-Path $script:Work 'full\ExchangeLogs-Clients.csv') -TotalCount 1).TrimStart([char]0xFEFF) -split ';'
        $names.Count | Should -Be 17
        $names[14..16] | Should -Be @('Device', 'Device identifier', 'Identified by')
        $names[0..13] | Should -Be @('User', 'Protocol', 'Client', 'Device type', 'Device ID', 'Client IPs', 'Servers', 'Requests', 'Failures', 'Active days', 'First seen', 'Last seen', 'User agent', 'Authentication')
    }

    It 'appends Device and Device identifier to the client sessions file, after the timeline' {
        $names = (Get-Content -LiteralPath (Join-Path $script:Work 'full\ExchangeLogs-ClientSessions.csv') -TotalCount 1).TrimStart([char]0xFEFF) -split ';'
        $names.Count | Should -Be 29
        $names[27..28] | Should -Be @('Device', 'Device identifier')
        $names[26] | Should -BeExactly 'Timeline'
    }

    It 'counts one PC as one device across protocols and two PCs of one build as two' {
        $alice = $script:Clients | Where-Object User -EQ 'contoso\alice'
        $pcs = $alice | Where-Object { $_.Device -match 'Windows PC' } | Select-Object -ExpandProperty 'Device identifier' -Unique
        @($pcs).Count | Should -Be 2
        $phones = $alice | Where-Object { $_.'Identified by' -eq 'ActiveSync device ID' } | Select-Object -ExpandProperty 'Device identifier' -Unique
        @($phones).Count | Should -Be 2 -Because 'one phone logged with two cases of its ID and agent, and one other phone of the same model'
        @($alice | Select-Object -ExpandProperty 'Device identifier' -Unique).Count | Should -Be 5
    }

    It 'gives the two spellings of one device ID, logged from two addresses, one identifier' {
        $rows = @($script:Clients | Where-Object { $_.User -eq 'contoso\alice' -and $_.'Device ID' -ieq 'aaaa1111bbbb2222' })
        $rows.Count | Should -Be 2
        @($rows | Select-Object -ExpandProperty 'Device identifier' -Unique).Count | Should -Be 1
        @($rows | Select-Object -ExpandProperty 'Device' -Unique).Count | Should -Be 1
    }

    It 'never gives an identifier of one account to another' {
        $alice = @($script:Clients | Where-Object User -EQ 'contoso\alice' | Select-Object -ExpandProperty 'Device identifier')
        $bob = @($script:Clients | Where-Object User -EQ 'contoso\bob' | Select-Object -ExpandProperty 'Device identifier')
        $bob.Count | Should -BeGreaterThan 0
        @($bob | Where-Object { $alice -contains $_ }).Count | Should -Be 0
    }

    It 'letters the devices of an account by decreasing activity, from A, the same in both files' {
        $alice = $script:Clients | Where-Object User -EQ 'contoso\alice'
        $byDevice = $alice | Group-Object 'Device identifier' | ForEach-Object { [pscustomobject]@{ Id = $_.Name; Device = $_.Group[0].Device; Requests = ($_.Group | Measure-Object -Property Requests -Sum).Sum } } | Sort-Object Requests -Descending
        $byDevice[0].Device | Should -BeLike 'A - Windows PC - Outlook 16.0 - 10.0.0.1'
        $letters = $byDevice | ForEach-Object { $_.Device.Split(' ')[0] }
        $letters | Should -Be @('A', 'B', 'C', 'D', 'E')
        # The sessions carry the same letter and label for the same identifier.
        foreach ($d in $byDevice) {
            $rows = @($script:Sessions | Where-Object { $_.User -eq 'contoso\alice' -and $_.'Device identifier' -eq $d.Id })
            $rows.Count | Should -BeGreaterThan 0
            @($rows | Select-Object -ExpandProperty Device -Unique) | Should -Be @($d.Device)
        }
    }

    It 'counts the sessions of each device: they add up to the sessions of the account' {
        $alice = @($script:Sessions | Where-Object User -EQ 'contoso\alice')
        $alice.Count | Should -Be 35
        ($alice | Group-Object 'Device identifier' | Measure-Object).Count | Should -Be 5
    }

    It 'gives the report of 3.1 when the devices are turned off' {
        $off = Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'off') -Devices $false
        $clients = (Get-Content -LiteralPath (Join-Path $script:Work 'off\ExchangeLogs-Clients.csv') -TotalCount 1).TrimStart([char]0xFEFF) -split ';'
        $clients.Count | Should -Be 14
        ((Get-Content -LiteralPath (Join-Path $script:Work 'off\ExchangeLogs-ClientSessions.csv') -TotalCount 1).TrimStart([char]0xFEFF) -split ';').Count | Should -Be 27
        $off.Warnings | Should -BeNullOrEmpty
    }

    It 'gives the cards without a timeline in a Usage report, which has no client session' {
        $usage = Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'usage') -Detailed $false
        Test-Path -LiteralPath (Join-Path $script:Work 'usage\ExchangeLogs-ClientSessions.csv') | Should -BeFalse
        $header = (Get-Content -LiteralPath (Join-Path $script:Work 'usage\ExchangeLogs-Clients.csv') -TotalCount 1).TrimStart([char]0xFEFF) -split ';'
        $header[14] | Should -BeExactly 'Device'
        $usage.Warnings | Should -BeNullOrEmpty
    }

    It 'is the same with the report parallelism at 1 and at 4' {
        $one = Get-Content -LiteralPath (Join-Path $script:Work 'full\ExchangeLogs-ClientSessions.csv') -Raw
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:DeviceDay0; $q.EndMs = $script:DeviceDay0 + 86400000L; $q.OutputFolder = Join-Path $script:Work 'four'
        $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $true; $q.MemoryBudgetMB = 64; $q.Parallelism = 4
        [void][ExchangeLogReport.ReportBuilder]::Build($script:Store, $q)
        Get-Content -LiteralPath (Join-Path $script:Work 'four\ExchangeLogs-ClientSessions.csv') -Raw | Should -BeExactly $one
    }
}
