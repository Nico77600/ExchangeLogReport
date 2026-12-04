#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    What a server is read for: Servers[].Functions (client access, transport or both) and Servers[].Sources (the sources of one server). The checks of the
    configuration, the plan of what is read (function by global switch by override by decommission), the record of each server in the database, what the
    reports read from it, the Status lines and the daily look at the logs of the function a server is not read for. The whole file runs under the French
    culture, and nothing the operator types is case sensitive.
#>

BeforeDiscovery {
    # The planning matrix: a function of the server, the global switch of a source, its override for the server and whether the server is listed to decommission.
    $script:Matrix = foreach ($functions in @('Transport'), @('ClientAccess'), @('ClientAccess', 'Transport')) {
        foreach ($global in $true, $false) {
            foreach ($override in 'none', 'on', 'off') {
                foreach ($decommission in $false, $true) {
                    @{ Functions = $functions; Global = $global; Override = $override; Decommission = $decommission; Name = ('{0} global {1} override {2}{3}' -f ($functions -join '+'), $global, $override, $(if ($decommission) { ' decommission' } else { '' })) }
                }
            }
        }
    }
}

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Module = Get-Module ExchangeLogReport
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Now = [DateTimeOffset]::new(2026, 12, 3, 10, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $script:Day = 86400000L

    function Get-Data($Servers, [hashtable]$Sources = @{}, [hashtable]$Report = @{}) {
        @{ Servers = @($Servers); Sources = $Sources; Noise = @{}; Collection = @{}; Storage = @{}; Report = $Report; Logging = @{} }
    }
    function Load($Servers, [hashtable]$Sources = @{}, [hashtable]$Report = @{}, [string]$PathsFile) {
        $arguments = @{ Data = (Get-Data $Servers $Sources $Report); Root = $script:Root }
        if ($PathsFile) { $arguments.PathsFile = $PathsFile }
        ConvertTo-ExlSettings @arguments 3>$null
    }
    function Get-LoadError($Servers, [hashtable]$Sources = @{}, [hashtable]$Report = @{}) {
        try { [void](Load $Servers $Sources $Report); return $null } catch { return $_.Exception.Message }
    }
    function Get-State($Server, $Settings) { & $script:Module { param($a, $b) Get-ExlServerSourceState -Server $a -Settings $b } $Server $Settings }
    function Get-Kinds($Server, $Settings, [switch]$AllFunctions) { @(Get-ExlSources $Server $Settings -AllFunctions:$AllFunctions | ForEach-Object Kind) }
    function New-ProfileStore { [ExchangeLogReport.Store]::new((Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.sqlite')), $false, 'synthetic') }
    function Read-Profile($Store) {
        $rows = [Collections.Generic.List[string]]::new()
        foreach ($r in $Store.Query('SELECT server, since_ms, role, functions FROM server_profile ORDER BY server, since_ms', $null).Rows) { $rows.Add(('{0}|{1}|{2}|{3}' -f $r[0], $r[1], $r[2], $r[3])) }
        $rows.ToArray()
    }
}

AfterAll {
    $previous = Get-Variable -Name Previous -Scope Script -ValueOnly -ErrorAction Ignore
    if ($previous) { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
}

Describe 'Servers[].Functions in the configuration' {
    It 'is both functions for a Mailbox server and transport for an Edge server when the key is absent, and the sources are those of 3.2' {
        $s = Load @(@{ Name = 'EXCH01' }, @{ Name = 'EDGE01'; Role = 'Edge' })
        @($s.Servers[0].Functions) | Should -Be @('ClientAccess', 'Transport')
        @($s.Servers[1].Functions) | Should -Be @('Transport')
        foreach ($server in $s.Servers) { $server.SourceOverrides.Count | Should -Be 0; $server.Decommission | Should -BeFalse }
        $s.Warnings.Count | Should -Be 0
    }

    It 'reads <Value> in any letter case, with or without a list, and keeps the canonical spelling' -ForEach @(
        @{ Value = @('Transport'); Expected = @('Transport') }
        @{ Value = @('transport'); Expected = @('Transport') }
        @{ Value = @('CLIENTACCESS'); Expected = @('ClientAccess') }
        @{ Value = 'clientaccess'; Expected = @('ClientAccess') }
        @{ Value = @('Transport', 'ClientAccess'); Expected = @('ClientAccess', 'Transport') }
        @{ Value = @(' tRANSPORT ', 'cLIENTaCCESS'); Expected = @('ClientAccess', 'Transport') }
    ) {
        $s = Load @(@{ Name = 'EXCH01'; Functions = $Value })
        @($s.Servers[0].Functions) | Should -Be $Expected
        $s.Warnings.Count | Should -Be 0
    }

    It 'reads the key of the block and of its value in any letter case' {
        $s = Load @(@{ Name = 'EXCH01'; fUNCTIONS = @('transport'); sOURCES = @{ pOPiMAP = $true; tRANSPORTrOLES = @('hub') } })
        @($s.Servers[0].Functions) | Should -Be @('Transport')
        $s.Servers[0].SourceOverrides['PopImap'] | Should -BeTrue
        @($s.Servers[0].SourceOverrides['TransportRoles']) | Should -Be @('Hub')
    }

    It 'gives the same sources as 3.2 to a server that sets neither key, and the same as the explicit default' {
        $plain = Load @(@{ Name = 'EXCH01' })
        $explicit = Load @(@{ Name = 'EXCH01'; Functions = @('ClientAccess', 'Transport'); Sources = @{} })
        $a = @(Get-ExlSources $plain.Servers[0] $plain | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Kind, $_.Role, $_.Label, $_.Folder })
        $b = @(Get-ExlSources $explicit.Servers[0] $explicit | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Kind, $_.Role, $_.Label, $_.Folder })
        $a.Count | Should -BeGreaterThan 10
        $b | Should -Be $a
    }

    It 'refuses <Name> with the key and the value in the message' -ForEach @(
        @{ Name = 'a word that is not a function'; Value = @('Mail'); Pattern = "Servers\[1\]\.Functions must list ClientAccess and/or Transport \(current value: 'Mail'\)" }
        @{ Name = 'a number'; Value = @(5); Pattern = "Servers\[1\]\.Functions must list ClientAccess and/or Transport \(current value: '5'\)" }
        @{ Name = 'an empty text'; Value = @(''); Pattern = "Servers\[1\]\.Functions must list ClientAccess and/or Transport \(current value: ''\)" }
        @{ Name = 'an empty list'; Value = @(); Pattern = 'Servers\[1\]\.Functions must list at least one of: ClientAccess, Transport' }
        @{ Name = 'a list inside the list'; Value = @(, @('Transport')); Pattern = 'Servers\[1\]\.Functions must list ClientAccess and/or Transport' }
    ) {
        Get-LoadError @(@{ Name = 'EXCH01'; Functions = $Value }) | Should -Match $Pattern
    }

    It 'names every problem of the servers together, with the position of the server' {
        $message = Get-LoadError @(@{ Name = 'EXCH01'; Functions = @('Mail') }, @{ Name = 'EXCH02'; Functions = @() }, @{ Name = 'EXCH03'; Sources = @{ Bogus = 1 } })
        $message | Should -Match 'Servers\[1\]\.Functions must list'
        $message | Should -Match 'Servers\[2\]\.Functions must list at least one'
        $message | Should -Match 'Servers\[3\]\.Sources\.Bogus is not a known setting\. Allowed: HttpProxy, '
    }

    It 'warns of a function that is listed twice and keeps one' {
        $s = Load @(@{ Name = 'EXCH01'; Functions = @('Transport', 'transport') })
        @($s.Servers[0].Functions) | Should -Be @('Transport')
        ($s.Warnings -join "`n") | Should -Match 'Servers\[1\]\.Functions lists Transport more than once'
    }

    It 'refuses client access for an Edge server that the configuration says is one, and ignores it with a warning when -Mode Discover found it' {
        Get-LoadError @(@{ Name = 'EDGE01'; Role = 'edge'; Functions = @('ClientAccess') }) | Should -Match "Servers\[1\]\.Functions lists ClientAccess but the role of EDGE01 is Edge"
        $s = Load @(@{ Name = 'EDGE01'; Role = 'Edge'; Functions = @('Transport') })
        @($s.Servers[0].Functions) | Should -Be @('Transport')
        $paths = Join-Path $TestDrive 'edge.paths.psd1'
        [IO.File]::WriteAllText($paths, "@{ Servers = @{ 'EDGE01' = @{ Role = 'Edge' } } }", [Text.UTF8Encoding]::new($false))
        $d = Load @(@{ Name = 'edge01'; Functions = @('ClientAccess', 'Transport') }) -PathsFile $paths
        @($d.Servers[0].Functions) | Should -Be @('Transport')
        ($d.Warnings -join "`n") | Should -Match 'EDGE01 is an Edge Transport server \(found by -Mode Discover\): ClientAccess is ignored'
    }

    It 'reads both functions on a server that is listed to decommission, whatever is declared, and says so at the start' {
        $s = Load @(@{ Name = 'EXCH01'; Functions = @('Transport') }, @{ Name = 'EXCH02'; Functions = @('ClientAccess') }, @{ Name = 'EXCH03'; Functions = @('Transport') }) -Report @{ DecommissionServers = @('exch01', 'EXCH02') }
        $s.Servers[0].Decommission | Should -BeTrue
        $s.Servers[2].Decommission | Should -BeFalse
        @($s.Servers[0].Functions) | Should -Be @('Transport')
        @(Get-ExlServerFunction $s.Servers[0]) | Should -Be @('ClientAccess', 'Transport')
        @(Get-ExlServerFunction $s.Servers[1]) | Should -Be @('ClientAccess', 'Transport')
        @(Get-ExlServerFunction $s.Servers[2]) | Should -Be @('Transport')
        ($s.Warnings -join "`n") | Should -Match "Servers\[1\] 'EXCH01' is listed in Report\.DecommissionServers: both functions are read whatever Functions says"
        ($s.Warnings -join "`n") | Should -Match "Servers\[2\] 'EXCH02' is listed"
        ($s.Warnings -join "`n") | Should -Not -Match "Servers\[3\] 'EXCH03' is listed"
    }

    It 'says nothing about a server that is listed to decommission and declares nothing' {
        $s = Load @(@{ Name = 'EXCH01' }) -Report @{ DecommissionServers = @('EXCH01') }
        $s.Warnings.Count | Should -Be 0
    }

    It 'does not widen an Edge server that was detected at the collection' {
        $s = Load @(@{ Name = 'EXCH01' })
        $s.Servers[0].Role = 'Edge'
        @(Get-ExlServerFunction $s.Servers[0]) | Should -Be @('Transport')
        @(Get-ExlSources $s.Servers[0] $s | ForEach-Object Kind) | Should -Not -Contain 'HttpProxy'
    }
}

Describe 'Servers[].Sources in the configuration' {
    It 'keeps only what the file sets for the server, in the order of the catalogue, with the values read as the global ones are' {
        $s = Load @(@{ Name = 'EXCH01'; Sources = @{ QueueLog = $false; popimap = $true; EwsBackEnd = 'never'; IisSite = 'W3SVC3' } })
        @($s.Servers[0].SourceOverrides.Keys) | Should -Be @('IisSite', 'PopImap', 'QueueLog', 'EwsBackEnd')
        $s.Servers[0].SourceOverrides['EwsBackEnd'] | Should -BeExactly 'Never'
        $s.Sources.QueueLog | Should -BeTrue
        $s.Sources.PopImap | Should -BeFalse
        $s.Servers[0].IisFrontEndPath | Should -Match 'W3SVC3$'
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'a key that is not a source'; Block = @{ Bogus = $true }; Pattern = 'Servers\[1\]\.Sources\.Bogus is not a known setting\. Allowed: HttpProxy, IisFrontEnd' }
        @{ Name = 'a text where a switch is'; Block = @{ HttpProxy = 'yes' }; Pattern = "Servers\[1\]\.Sources\.HttpProxy must be \`$true or \`$false \(current value: 'yes'\)" }
        @{ Name = 'a value that is not one of the choices'; Block = @{ EwsBackEnd = 'Sometimes' }; Pattern = 'Servers\[1\]\.Sources\.EwsBackEnd must be one of: Auto, Never' }
        @{ Name = 'a transport service that does not exist'; Block = @{ TransportRoles = @('Hub', 'Bad') }; Pattern = "Servers\[1\]\.Sources\.TransportRoles accepts FrontEnd, Hub and Mailbox \(current value: 'Bad'\)" }
    ) {
        Get-LoadError @(@{ Name = 'EXCH01'; Sources = $Block }) | Should -Match $Pattern
    }

    It 'refuses a block that is not a block' {
        Get-LoadError @(@{ Name = 'EXCH01'; Sources = 'HttpProxy' }) | Should -Match 'Servers\[1\]\.Sources must be a @\{ \} block\.'
    }

    It 'ignores a value that is empty, as the global block does' {
        $s = Load @(@{ Name = 'EXCH01'; Sources = @{ PopImap = $null; QueueLog = '' } })
        $s.Servers[0].SourceOverrides.Count | Should -Be 0
    }

    It 'warns of a source that does not apply to what the server is read for, and applies it when the server is listed to decommission' {
        $s = Load @(@{ Name = 'EXCH01'; Functions = @('Transport'); Sources = @{ HttpProxy = $false; QueueLog = $false } }) -Report @{}
        ($s.Warnings -join "`n") | Should -Match 'Servers\[1\]\.Sources\.HttpProxy does not apply to EXCH01, which does not do client access: it is ignored\.'
        ($s.Warnings -join "`n") | Should -Not -Match 'QueueLog does not apply'
        $d = Load @(@{ Name = 'EXCH01'; Functions = @('Transport'); Sources = @{ HttpProxy = $false } }) -Report @{ DecommissionServers = @('EXCH01') }
        ($d.Warnings -join "`n") | Should -Not -Match 'does not apply'
    }

    It 'gives a configuration of 3.2 the settings it always gave, and the new keys only to a server that sets them' {
        $path = Join-Path $PSScriptRoot 'fixtures\F3\Configuration.3.1.0.psd1'
        $s = Import-ExlConfiguration -Path $path -Root $script:Root 3>$null
        foreach ($server in $s.Servers) {
            @($server.Functions) | Should -Be @('ClientAccess', 'Transport')
            $server.SourceOverrides.Count | Should -Be 0
            $server.Decommission | Should -BeFalse
        }
        @($s.Warnings).Count | Should -Be 0
    }
}

Describe 'What is read on a server' {
    It 'is the plan of 3.2 for a server that does both, and has no source of the other function for a server that does one' {
        $s = Load @(@{ Name = 'BOTH' }, @{ Name = 'TRANSPORT'; Functions = @('Transport') }, @{ Name = 'CLIENT'; Functions = @('ClientAccess') })
        $both = Get-Kinds $s.Servers[0] $s
        $transport = Get-Kinds $s.Servers[1] $s
        $client = Get-Kinds $s.Servers[2] $s
        $web = 'HttpProxy', 'Iis', 'MapiBackEnd', 'EasBackEnd'
        $mail = 'SmtpReceive', 'SmtpSend', 'Tracking', 'QueueLog', 'Connectivity'
        foreach ($kind in $web + $mail) { $both | Should -Contain $kind }
        foreach ($kind in $web) { $transport | Should -Not -Contain $kind; $client | Should -Contain $kind }
        foreach ($kind in $mail) { $client | Should -Not -Contain $kind; $transport | Should -Contain $kind }
        $transport | Should -Not -Contain 'EwsBackEnd'
        $client | Should -Contain 'EwsBackEnd'
    }

    It 'lists what would be read if the server did both with -AllFunctions, whatever it is read for' {
        $s = Load @(@{ Name = 'TRANSPORT'; Functions = @('Transport') })
        (Get-Kinds $s.Servers[0] $s -AllFunctions) | Should -Be (Get-Kinds (Load @(@{ Name = 'TRANSPORT' })).Servers[0] (Load @(@{ Name = 'TRANSPORT' })))
    }

    It 'plans <Name>' -ForEach $script:Matrix {
        $block = @{ Name = 'EXCH01'; Functions = $Functions }
        if ($Override -ne 'none') { $block.Sources = @{ HttpProxy = ($Override -eq 'on'); SmtpReceive = ($Override -eq 'on'); DatabaseSize = ($Override -eq 'on') } }
        $s = Load @($block) -Sources @{ HttpProxy = $Global; SmtpReceive = $Global; DatabaseSize = $Global } -Report $(if ($Decommission) { @{ DecommissionServers = @('EXCH01') } } else { @{} })
        $server = $s.Servers[0]
        $reads = if ($Decommission) { @('ClientAccess', 'Transport') } else { @($Functions) }
        $value = if ($Override -eq 'none') { $Global } else { $Override -eq 'on' }
        $kinds = Get-Kinds $server $s
        $effective = Get-ExlServerSource -Server $server -Settings $s
        ('HttpProxy' -in $kinds) | Should -Be ([bool]($value -and ('ClientAccess' -in $reads)))
        ('SmtpReceive' -in $kinds) | Should -Be ([bool]($value -and ('Transport' -in $reads)))
        $effective.HttpProxy | Should -Be ([bool]($value -and ('ClientAccess' -in $reads)))
        $effective.SmtpReceive | Should -Be ([bool]($value -and ('Transport' -in $reads)))
        # A source of both functions is read whatever the server does.
        $effective.DatabaseSize | Should -Be $value
        $states = @{}
        foreach ($state in Get-State $server $s) { $states[$state.Key] = $state }
        $states['HttpProxy'].Applies | Should -Be ('ClientAccess' -in $reads)
        $states['SmtpReceive'].Applies | Should -Be ('Transport' -in $reads)
        $states['DatabaseSize'].Applies | Should -BeTrue
        $states['HttpProxy'].Value | Should -Be $value
        $states['HttpProxy'].Origin | Should -Be $(if ($Override -eq 'none') { 'Global' } else { 'Server' })
    }

    It 'tells a source that the function leaves out from one that is switched off' {
        $s = Load @(@{ Name = 'TRANSPORT'; Functions = @('Transport') }, @{ Name = 'BOTH'; Sources = @{ HttpProxy = $false } })
        $states = @{}
        foreach ($state in Get-State $s.Servers[0] $s) { $states[$state.Key] = $state }
        $states['HttpProxy'].Applies | Should -BeFalse
        $states['HttpProxy'].Value | Should -BeTrue
        $off = @(Get-State $s.Servers[1] $s | Where-Object Key -eq 'HttpProxy')[0]
        $off.Applies | Should -BeTrue
        $off.Value | Should -BeFalse
        $off.Origin | Should -Be 'Server'
    }

    It 'keeps the transport services of a server for the SMTP logs it reads, and none for a server that does no transport' {
        $s = Load @(@{ Name = 'HUB'; Sources = @{ TransportRoles = @('Hub') } }, @{ Name = 'CLIENT'; Functions = @('ClientAccess'); Sources = @{ TransportRoles = @('Hub') } }, @{ Name = 'OTHER' })
        @(Get-ExlSources $s.Servers[0] $s | Where-Object Kind -eq 'SmtpReceive').Role | Should -Be @('Hub')
        @(Get-ExlSources $s.Servers[1] $s | Where-Object Kind -eq 'SmtpReceive').Count | Should -Be 0
        @(Get-ExlSources $s.Servers[2] $s | Where-Object Kind -eq 'SmtpReceive').Count | Should -Be 3
    }

    It 'reads the sources of the queue database and of the counters of a server by its own functions and switches' {
        $s = Load @(@{ Name = 'TRANSPORT'; Functions = @('Transport') }, @{ Name = 'CLIENT'; Functions = @('ClientAccess') }, @{ Name = 'LONE'; Sources = @{ PerformanceCounters = $true } }) -Sources @{ PerformanceCounters = $false }
        (Get-ExlServerSource -Server $s.Servers[0] -Settings $s).QueueDatabaseSize | Should -BeTrue
        (Get-ExlServerSource -Server $s.Servers[1] -Settings $s).QueueDatabaseSize | Should -BeFalse
        (Get-ExlServerSource -Server $s.Servers[1] -Settings $s).DatabaseSize | Should -BeTrue
        (Get-ExlServerSource -Server $s.Servers[0] -Settings $s).PerformanceCounters | Should -BeFalse
        (Get-ExlServerSource -Server $s.Servers[2] -Settings $s).PerformanceCounters | Should -BeTrue
    }

    It 'plans nothing else for a server than before when the key is absent, for the file of 3.2 in every case of the golden text' {
        $s = Import-ExlConfiguration -Path (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1') -Root $script:Root 3>$null
        foreach ($server in $s.Servers) {
            @(Get-ExlSources $server $s | ForEach-Object Kind) | Should -Be @(Get-ExlSources $server $s -AllFunctions | ForEach-Object Kind)
        }
    }
}

Describe 'The size and the counters of a server follow its functions' {
    BeforeEach { $script:Store = New-ProfileStore }
    AfterEach { $script:Store.Dispose() }

    It 'asks the sizes of the queue database only of the servers that do transport, and the databases of those that switch them on' {
        $s = Load @(@{ Name = 'TRANSPORT'; Functions = @('Transport') }, @{ Name = 'CLIENT'; Functions = @('ClientAccess') }) -Sources @{ DatabaseSize = $false }
        $field = [ExchangeLogReport.SizeCollector].GetField('Asked', [Reflection.BindingFlags]'NonPublic,Static')
        $before = [long]$field.GetValue($null)
        [void](Invoke-ExlSizeCollection -Store $script:Store -Settings $s -NowMs $script:Now 6>$null)
        ([long]$field.GetValue($null) - $before) | Should -Be 1
    }
}

Describe 'The record of each server in the database' {
    BeforeEach { $script:Store = New-ProfileStore }
    AfterEach { $script:Store.Dispose() }

    It 'is one row for each server on the first collection, with its role and its functions as text' {
        $s = Load @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH02'; Functions = @('Transport') }, @{ Name = 'EDGE01'; Role = 'Edge' }, @{ Name = 'EXCH04'; Functions = @('ClientAccess') })
        $added = Save-ExlServerProfile -Store $script:Store -Settings $s -NowMs $script:Now
        $added | Should -Be @('EXCH01', 'EXCH02', 'EDGE01', 'EXCH04')
        @(Read-Profile $script:Store) | Should -Be @(
            "EDGE01|$($script:Now)|Edge|Transport", "EXCH01|$($script:Now)|Mailbox|ClientAccess,Transport", "EXCH02|$($script:Now)|Mailbox|Transport", "EXCH04|$($script:Now)|Mailbox|ClientAccess")
    }

    It 'adds nothing when nothing changed, however many collections run' {
        $s = Load @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH02'; Functions = @('Transport') })
        [void](Save-ExlServerProfile -Store $script:Store -Settings $s -NowMs $script:Now)
        foreach ($hours in 1, 2, 30) { (Save-ExlServerProfile -Store $script:Store -Settings $s -NowMs ($script:Now + $hours * 3600000L)).Count | Should -Be 0 }
        @(Read-Profile $script:Store).Count | Should -Be 2
    }

    It 'adds one row for each change of the role or of the functions, and keeps the earlier rows' {
        $both = Load @(@{ Name = 'EXCH01' })
        $transport = Load @(@{ Name = 'EXCH01'; Functions = @('Transport') })
        $listed = Load @(@{ Name = 'EXCH01'; Functions = @('Transport') }) -Report @{ DecommissionServers = @('EXCH01') }
        [void](Save-ExlServerProfile -Store $script:Store -Settings $both -NowMs $script:Now)
        @(Save-ExlServerProfile -Store $script:Store -Settings $transport -NowMs ($script:Now + $script:Day)) | Should -Be @('EXCH01')
        @(Save-ExlServerProfile -Store $script:Store -Settings $listed -NowMs ($script:Now + 2 * $script:Day)) | Should -Be @('EXCH01')
        @(Save-ExlServerProfile -Store $script:Store -Settings $transport -NowMs ($script:Now + 3 * $script:Day)) | Should -Be @('EXCH01')
        $edge = Load @(@{ Name = 'EXCH01'; Role = 'Edge' })
        @(Save-ExlServerProfile -Store $script:Store -Settings $edge -NowMs ($script:Now + 4 * $script:Day)) | Should -Be @('EXCH01')
        @(Read-Profile $script:Store) | Should -Be @(
            "EXCH01|$($script:Now)|Mailbox|ClientAccess,Transport"
            "EXCH01|$($script:Now + $script:Day)|Mailbox|Transport"
            "EXCH01|$($script:Now + 2 * $script:Day)|Mailbox|ClientAccess,Transport"
            "EXCH01|$($script:Now + 3 * $script:Day)|Mailbox|Transport"
            "EXCH01|$($script:Now + 4 * $script:Day)|Edge|Transport")
    }

    It 'records an Edge server that the collection detected, and keeps its time in order when the clock of the collector is behind' {
        $s = Load @(@{ Name = 'EXCH01' })
        [void](Save-ExlServerProfile -Store $script:Store -Settings $s -NowMs $script:Now)
        $s.Servers[0].Role = 'Edge'
        @(Save-ExlServerProfile -Store $script:Store -Settings $s -NowMs ($script:Now - 5000)) | Should -Be @('EXCH01')
        @(Read-Profile $script:Store) | Should -Be @("EXCH01|$($script:Now)|Mailbox|ClientAccess,Transport", "EXCH01|$($script:Now + 1)|Edge|Transport")
    }

    It 'knows a server whatever the letter case of its name, and leaves a database without the table alone' {
        $s = Load @(@{ Name = 'EXCH01' })
        [void](Save-ExlServerProfile -Store $script:Store -Settings $s -NowMs $script:Now)
        $script:Store.SaveServerProfile('exch01', 'Mailbox', 'ClientAccess,Transport', $script:Now + 10) | Should -BeFalse
        $script:Store.SaveServerProfile('', 'Mailbox', 'Transport', $script:Now) | Should -BeFalse
        $script:Store.Exec('DROP TABLE server_profile')
        $script:Store.SaveServerProfile('EXCH01', 'Mailbox', 'Transport', $script:Now) | Should -BeFalse
    }
}

Describe 'What the reports read from the record' {
    BeforeAll {
        $script:Flags = [Reflection.BindingFlags]'Instance,NonPublic,Public,Static'
        $script:Assembly = [ExchangeLogReport.Store].Assembly
        $script:MailView = $script:Assembly.GetType('ExchangeLogReport.MailFlowView', $true)
        $script:SelectionType = $script:Assembly.GetType('ExchangeLogReport.MailFlowView+Selection', $true)
        $script:ClientFigures = $script:Assembly.GetType('ExchangeLogReport.ClientAccessFigures', $true)
        $script:QueryType = $script:Assembly.GetType('ExchangeLogReport.ClientAccessQuery', $true)
        function Get-Command2($Store) {
            $method = $Store.GetType().GetMethod('Command', $script:Flags, $null, [Type[]]@([string], [Microsoft.Data.Sqlite.SqliteTransaction]), $null)
            [Func[string, Microsoft.Data.Sqlite.SqliteCommand]] { param($sql) $method.Invoke($Store, @($sql, $null)) }.GetNewClosure()
        }
        function Get-MailView($Store, [long]$To, [string[]]$Known) {
            $s = [Activator]::CreateInstance($script:SelectionType, $true)
            $s.From = $To - 86400000L; $s.To = $To; $s.Servers = [string[]]@(); $s.Known = $Known; $s.Recompute = $true
            $s.LocalSeconds = [Func[long, long]] { param($ms) [long][Math]::Floor($ms / 1000) }
            $s.Command = Get-Command2 $Store
            try { $script:MailView.GetMethod('Build', $script:Flags).Invoke($null, @($s)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
        }
        function Get-ClientView($Store, [long]$To, [string[]]$Servers = @()) {
            $q = [Activator]::CreateInstance($script:QueryType, $true)
            $q.From = $To - 86400000L; $q.To = $To; $q.Zone = [TimeZoneInfo]::Utc; $q.FirstDay = '2026-12-02'; $q.LastDay = '2026-12-03'; $q.Servers = [string[]]$Servers
            $q.Usage = ' FROM access_usage WHERE day >= @d0 AND day <= @d1'; $q.Actions = ' FROM access_action WHERE day >= @d0 AND day <= @d1'
            $q.Clients = ' FROM access_client WHERE day >= @d0 AND day <= @d1'; $q.Sessions = ' FROM client_session c WHERE c.end_ms >= @d2 AND c.start_ms < @d3'
            $q.Bind = [Action[Microsoft.Data.Sqlite.SqliteCommand]] { param($c) [void]$c.Parameters.AddWithValue('@d0', '2026-12-02'); [void]$c.Parameters.AddWithValue('@d1', '2026-12-03'); [void]$c.Parameters.AddWithValue('@d2', $q.From); [void]$c.Parameters.AddWithValue('@d3', $q.To) }.GetNewClosure()
            $q.Cancel = [Threading.CancellationToken]::None
            try { $script:ClientFigures.GetMethod('Compute', $script:Flags).Invoke($null, @((Get-Command2 $Store), $q)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
        }
    }
    BeforeEach { $script:Store = New-ProfileStore }
    AfterEach { $script:Store.Dispose() }

    It 'gives the mail flow of a server that does transport and of one without a record exactly as before' {
        [void]$script:Store.SaveServerProfile('EXCH02', 'Mailbox', 'ClientAccess,Transport', $script:Now - 3600000)
        $view = Get-MailView $script:Store $script:Now @('EXCH01', 'EXCH02')
        foreach ($entry in $view['servers']) { $entry.ContainsKey('functions') | Should -BeFalse }
    }

    It 'says on the line of a server that is not read for transport what it is read for, and on no other' {
        [void]$script:Store.SaveServerProfile('EXCH01', 'Mailbox', 'ClientAccess', $script:Now - 3600000)
        [void]$script:Store.SaveServerProfile('EXCH02', 'Mailbox', 'Transport', $script:Now - 3600000)
        $view = Get-MailView $script:Store $script:Now @('EXCH01', 'EXCH02', 'EXCH03')
        $byName = @{}; foreach ($entry in $view['servers']) { $byName[$entry['server']] = $entry }
        $byName['EXCH01']['functions'] | Should -Be 'ClientAccess'
        $byName['EXCH02'].ContainsKey('functions') | Should -BeFalse
        $byName['EXCH03'].ContainsKey('functions') | Should -BeFalse
    }

    It 'reads the functions as they were at the end of the period, not before the first record' {
        [void]$script:Store.SaveServerProfile('EXCH01', 'Mailbox', 'ClientAccess,Transport', $script:Now - 10 * $script:Day)
        [void]$script:Store.SaveServerProfile('EXCH01', 'Mailbox', 'ClientAccess', $script:Now - 2 * $script:Day)
        (Get-MailView $script:Store $script:Now @('EXCH01'))['servers'][0]['functions'] | Should -Be 'ClientAccess'
        (Get-MailView $script:Store ($script:Now - 5 * $script:Day) @('EXCH01'))['servers'][0].ContainsKey('functions') | Should -BeFalse
        (Get-MailView $script:Store ($script:Now - 11 * $script:Day) @('EXCH01'))['servers'][0].ContainsKey('functions') | Should -BeFalse
    }

    It 'names, in the client access overview, the servers of the selection that are not read for client access, and nothing when none is' {
        (Get-ClientView $script:Store $script:Now).ContainsKey('notCollected') | Should -BeFalse
        [void]$script:Store.SaveServerProfile('EXCH02', 'Mailbox', 'Transport', $script:Now - 3600000)
        [void]$script:Store.SaveServerProfile('EXCH01', 'Mailbox', 'ClientAccess', $script:Now - 3600000)
        [void]$script:Store.SaveServerProfile('EXCH03', 'Mailbox', 'Transport', $script:Now - 3600000)
        [void]$script:Store.SaveServerProfile('EDGE01', 'Edge', 'Transport', $script:Now - 3600000)
        @((Get-ClientView $script:Store $script:Now)['notCollected']) | Should -Be @('EXCH02', 'EXCH03')
        @((Get-ClientView $script:Store $script:Now @('exch02'))['notCollected']) | Should -Be @('EXCH02')
        (Get-ClientView $script:Store $script:Now @('EXCH01')).ContainsKey('notCollected') | Should -BeFalse
    }

    It 'answers as before from a database that has no record at all' {
        $script:Store.Exec('DROP TABLE server_profile')
        (Get-ClientView $script:Store $script:Now).ContainsKey('notCollected') | Should -BeFalse
        foreach ($entry in (Get-MailView $script:Store $script:Now @('EXCH01'))['servers']) { $entry.ContainsKey('functions') | Should -BeFalse }
    }
}

Describe 'What the report says of a server that is not read for a function' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
        $script:Origin = [DateTimeOffset]::new(2026, 11, 2, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $path = New-HealthStore (Join-Path $TestDrive 'functions.sqlite')
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        try {
            [void]$store.SaveServerProfile('EXCH01', 'Mailbox', 'ClientAccess,Transport', $script:Origin)
            [void]$store.SaveServerProfile('EXCH02', 'Mailbox', 'Transport', $script:Origin)
            [void]$store.SaveServerProfile('EXCH03', 'Mailbox', 'ClientAccess', $script:Origin)
        } finally { $store.Dispose() }
        $script:FunctionsPath = $path
        $script:Result = Get-HealthReportExt -Path $path -Start $script:Origin -End ($script:Origin + 3 * 86400000L) -Configured @('EXCH01', 'EXCH02', 'EXCH03') -Work $TestDrive
        $script:Ext = $script:Result.Ext
    }

    It 'judges a server that is read for one function on that function alone: no real usage is for a server that does both' {
        $verdict = @{}; foreach ($row in $script:Result.ServerRows) { $verdict[[string]$row[0]] = [string]$row[1] }
        $verdict['EXCH01'] | Should -Be 'No real usage'
        $verdict['EXCH02'] | Should -Be 'No mail flow' -Because 'it is read for transport only: client access is not collected, so it is not judged unused for it'
        $verdict['EXCH03'] | Should -Be 'No client access'
    }

    It 'names, in the answer of the usage view, the servers that are not read for both functions and what they are read for' {
        $usage = $script:Ext['views']['usage']
        @($usage['servers'] | ForEach-Object { '{0}={1}' -f $_['server'], $_['functions'] }) | Should -Be @('EXCH02=Transport', 'EXCH03=ClientAccess')
    }

    It 'names the functions on the line of the coverage of a server for the log it is not read for, and on no other line' {
        $onboarding = [ExchangeLogReport.Store].Assembly.GetType('ExchangeLogReport.OnboardingData', $true)
        $selection = [Activator]::CreateInstance($onboarding.GetNestedType('CoverageSelection', [Reflection.BindingFlags]'NonPublic'), $true)
        $store = [ExchangeLogReport.Store]::new($script:FunctionsPath, $true, 'synthetic')
        try {
            $selection.StartMs = $script:Origin; $selection.EndMs = $script:Origin + 3 * 86400000L; $selection.Day0 = '2026-11-02'; $selection.Day1 = '2026-11-04'
            $selection.Servers = [Collections.Generic.List[string]]::new([string[]]@('EXCH01', 'EXCH02', 'EXCH03'))
            $selection.Local = [Func[long, object]] { param($ms) [long][Math]::Floor($ms / 1000) }
            $selection.Rows = {
                param($sql, $p)
                $rows = [Collections.Generic.List[object[]]]::new()
                foreach ($row in $store.Query($sql, $p).Rows) { $rows.Add([object[]]@($row)) }
                return , $rows
            }
            $data = $onboarding.GetMethod('CoverageOf', [Reflection.BindingFlags]'NonPublic,Static').Invoke($null, @($selection))
        } finally { $store.Dispose() }
        $by = @{}; foreach ($line in $data['coverage']) { $by[$line['server'] + '|' + $line['family']] = $line }
        $by['EXCH02|ClientAccess']['functions'] | Should -Be 'Transport'
        $by['EXCH03|Mail']['functions'] | Should -Be 'ClientAccess'
        foreach ($key in 'EXCH01|ClientAccess', 'EXCH01|Mail', 'EXCH02|Mail', 'EXCH03|ClientAccess') { $by[$key].ContainsKey('functions') | Should -BeFalse -Because $key }
    }

    It 'says on the card of the queues of a server that is not read for transport what it is read for, and on no other' {
        $by = @{}; foreach ($server in $script:Ext['queues']['servers']) { $by[$server['server']] = $server }
        $by['EXCH03']['functions'] | Should -Be 'ClientAccess'
        $by['EXCH01'].ContainsKey('functions') | Should -BeFalse
        $by['EXCH02'].ContainsKey('functions') | Should -BeFalse
    }
}

Describe 'The page words what it does not collect' {
    BeforeAll {
        $script:Help = Get-Content -LiteralPath (Join-Path $script:Root 'templates\Report.help.json') -Raw | ConvertFrom-Json
        $script:Modules = @{}
        foreach ($name in 'mailflow', 'clientaccess', 'queues', 'usage', 'health') { $script:Modules[$name] = [IO.File]::ReadAllText((Join-Path $script:Root "templates\Report.module.$name.js")) }
        $script:Core = [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Report.template.js'))
    }
    It 'holds every sentence about what is not collected in one place of the help data' {
        $f = $script:Help.functions
        $f.declared.ClientAccess | Should -Be 'client access'
        $f.declared.Transport | Should -Be 'transport'
        $f.mailNotCollected | Should -Be 'Mail flow: not collected on this server (declared {declared} only).'
        $f.clientAccessNotCollected | Should -Be 'Client access: not collected on this server (declared {declared} only).'
        $f.clientAccessNotCollectedOn | Should -Be 'Client access: not collected on {servers} (declared {declared} only).'
        $f.queuesNotCollected | Should -BeLike 'Queues: not collected on this server (declared {declared} only)*'
        $f.countersNotCollected | Should -Be 'No performance counter is collected on this server.'
    }
    It 'gives the modules one function that builds the sentence, and none of them writes its own' {
        $script:Core | Should -Match 'functions: \(key, values = \{\}\) =>'
        $script:Modules['mailflow'] | Should -Match 'api\.functions\("mailNotCollected", \{ functions: s\.functions \}\)'
        $script:Modules['clientaccess'] | Should -Match 'api\.functions\("clientAccessNotCollectedOn"'
        $script:Modules['queues'] | Should -Match 'api\.functions\("queuesNotCollected"'
        $script:Modules['usage'] | Should -Match 'api\.functions\("clientAccessNotCollected"'
        $script:Modules['usage'] | Should -Match 'api\.functions\("mailNotCollected"'
        $script:Modules['health'] | Should -Match 'api\.functions\("countersNotCollected"'
        $script:Modules['health'] | Should -Match 'api\.functions\(r\.family === "Mail" \? "mailNotCollected" : "clientAccessNotCollected"'
        foreach ($name in 'mailflow', 'clientaccess', 'queues', 'usage') { $script:Modules[$name] | Should -Not -Match 'not collected on (this server|\$\{)' -Because $name }
    }
}

Describe 'Status' {
    BeforeAll {
        $script:Esc = [char]27
        function Get-StatusText($Settings, $Store) {
            $log = Start-ExlLog -Directory (Join-Path $TestDrive ('status-' + [guid]::NewGuid().ToString('N').Substring(0, 6)))
            try { $screen = & { Show-ExlStatus -Store $Store -Settings $Settings } 6>&1 | Out-String }
            finally { Stop-ExlLog }
            [pscustomobject]@{ Screen = [regex]::Replace($screen, "$script:Esc\[[0-9;]*m", ''); Log = (Get-Content -LiteralPath $log -Raw) }
        }
        function Add-SourceFile($Store, [string]$Server, [string]$Kind, [long]$LastMs) {
            $Store.Exec(('INSERT INTO source_file(server, kind, path, "offset", size, lines, kept, noise, first_ms, last_ms, updated_ms) VALUES(''{0}'', ''{1}'', ''x-{0}-{1}'', 10, 10, 5, 4, 1, {2}, {3}, {3})' -f $Server, $Kind, ($LastMs - 3600000), $LastMs))
        }
    }
    BeforeEach { $script:Store = New-ProfileStore }
    AfterEach { $script:Store.Dispose() }

    It 'shows a source of a function that the server is not read for as not applicable, never as stale, and the others as before' {
        $s = Load @(@{ Name = 'EXCH01'; Functions = @('Transport') }, @{ Name = 'EXCH02' })
        $old = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 10 * $script:Day
        foreach ($server in 'EXCH01', 'EXCH02') { Add-SourceFile $script:Store $server 'HttpProxy' $old }
        $text = Get-StatusText $s $script:Store
        $text.Screen | Should -Match 'EXCH01\s+HttpProxy\s.*not applicable \(Transport only\)'
        $text.Screen | Should -Not -Match 'EXCH02\s+HttpProxy\s.*not applicable'
        $text.Screen | Should -Match 'No log line newer than 24 h for EXCH02 HttpProxy'
        $text.Screen | Should -Not -Match 'No log line newer than 24 h for .*EXCH01'
    }

    It 'shows a source that the server switches off for itself as off, never as stale' {
        $s = Load @(@{ Name = 'EXCH01'; Sources = @{ HttpProxy = $false } })
        Add-SourceFile $script:Store 'EXCH01' 'HttpProxy' ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 10 * $script:Day)
        $text = Get-StatusText $s $script:Store
        $text.Screen | Should -Match 'EXCH01\s+HttpProxy\s.*off for this server'
        $text.Screen | Should -Not -Match 'No log line newer'
    }

    It 'gives a line to each server that is not read for both functions and to each server that sets sources for itself, and none to the others' {
        $s = Load @(@{ Name = 'EXCH01'; Functions = @('Transport') }, @{ Name = 'EXCH02'; Functions = @('ClientAccess'); Sources = @{ PopImap = $true } }, @{ Name = 'EXCH03' }, @{ Name = 'EDGE01'; Role = 'Edge' })
        foreach ($server in 'EXCH01', 'EXCH02', 'EXCH03') { Add-SourceFile $script:Store $server 'Tracking' ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) }
        $text = Get-StatusText $s $script:Store
        $text.Screen | Should -Match 'EXCH01: read for Transport only \(Servers\[\]\.Functions\): its client access sources are not collected\.'
        $text.Screen | Should -Match 'EXCH02: read for ClientAccess only \(Servers\[\]\.Functions\): its mail flow sources are not collected\.'
        $text.Screen | Should -Match 'EXCH02: sources set for this server only \(Servers\[\]\.Sources\): PopImap on\.'
        $text.Screen | Should -Not -Match 'EXCH03: (read for|sources set)'
        $text.Screen | Should -Not -Match 'EDGE01: (read for|sources set)'
        $text.Log | Should -Match 'Status EXCH01 Functions: Transport'
    }

    It 'prints the Status lines of 3.2 as they were when no server sets anything' {
        $s = Load @(@{ Name = 'EXCH01' })
        Add-SourceFile $script:Store 'EXCH01' 'HttpProxy' ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        $text = Get-StatusText $s $script:Store
        $text.Screen | Should -Not -Match 'not applicable|off for this server|read for .* only|sources set for this server'
        $text.Log | Should -Match 'Status EXCH01 HttpProxy: 1 files, 5 lines, 4 kept, noise 20%'
    }
}

Describe 'The daily look at the logs of the function a server is not read for' {
    BeforeAll {
        $script:Esc = [char]27
        # A server whose log folders are under the test drive: a web log written at a given time, and an empty folder for the others.
        function New-Site([string]$Name, [hashtable]$Block = @{}, [hashtable]$Sources = @{}) {
            $folder = Join-Path $TestDrive ($Name + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            [void][IO.Directory]::CreateDirectory($folder)
            $block = $Block.Clone(); $block.Name = $Name; $block.ExchangePath = $folder; $block.IisLogPath = (Join-Path $folder 'iis'); $block.TransportLogPath = (Join-Path $folder 'Transport')
            [pscustomobject]@{ Folder = $folder; Settings = (Load @($block) $Sources) }
        }
        function Write-Log([string]$Folder, [string]$Relative, [datetime]$Written) {
            $path = Join-Path $Folder $Relative
            [void][IO.Directory]::CreateDirectory((Split-Path $path -Parent))
            [IO.File]::WriteAllText($path, "x`r`n")
            [IO.File]::SetLastWriteTimeUtc($path, $Written)
        }
        function Show-Functions($Store, $Settings) { & $script:Module { param($a, $b) Show-ExlFunctionStatus -Store $a -Settings $b } $Store $Settings }
        function Invoke-Check($Settings, $Store, [long]$At) {
            $text = & { $script:Result = Invoke-ExlFunctionCheck -Store $Store -Settings $Settings -NowMs $At } 6>&1 | Out-String
            [regex]::Replace($text, "$script:Esc\[[0-9;]*m", '')
        }
        $script:At = [DateTimeOffset]::new([DateTime]::UtcNow.Date.AddHours(12), [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $script:When = [DateTimeOffset]::FromUnixTimeMilliseconds($script:At).UtcDateTime
    }
    BeforeEach { $script:Store = New-ProfileStore }
    AfterEach { $script:Store.Dispose() }

    It 'warns once, when a log of the function that is not read was written in the last 24 hours, and says which log and what to change' {
        $site = New-Site 'EXCH03' @{ Functions = @('Transport') }
        Write-Log $site.Folder 'Logging\HttpProxy\Ews\HttpProxy_2026120301-1.log' $script:When.AddHours(-3)
        $text = Invoke-Check $site.Settings $script:Store $script:At
        $text | Should -Match 'EXCH03 is set to Transport only but its HttpProxy log was written on \d{4}-\d{2}-\d{2} \d{2}:\d{2}: its client access is not read\. Change Functions if clients use it\.'
        $script:Result.Checked | Should -Be 1
        $script:Result.Findings | Should -Be 1
    }

    It 'says the same of a server read for client access whose transport logs were written' {
        $site = New-Site 'EXCH03' @{ Functions = @('ClientAccess') }
        Write-Log $site.Folder 'Transport\MessageTracking\MSGTRK2026120301-1.log' $script:When.AddHours(-1)
        $text = Invoke-Check $site.Settings $script:Store $script:At
        $text | Should -Match 'EXCH03 is set to ClientAccess only but its Tracking log was written on'
        $text | Should -Match 'its mail flow is not read\. Change Functions if it handles mail\.'
    }

    It 'looks once a day: a second collection the same day looks at nothing and says nothing, the next day looks again' {
        $site = New-Site 'EXCH03' @{ Functions = @('Transport') }
        Write-Log $site.Folder 'Logging\HttpProxy\Ews\a.log' $script:When.AddHours(-1)
        (Invoke-Check $site.Settings $script:Store $script:At) | Should -Match 'is set to Transport only'
        (Invoke-Check $site.Settings $script:Store ($script:At + 600000)) | Should -BeNullOrEmpty
        $script:Result.Checked | Should -Be 0
        (Invoke-Check $site.Settings $script:Store ($script:At + 3600000)) | Should -BeNullOrEmpty
        Write-Log $site.Folder 'Logging\HttpProxy\Ews\b.log' $script:When.AddDays(1).AddHours(-1)
        (Invoke-Check $site.Settings $script:Store ($script:At + $script:Day)) | Should -Match 'is set to Transport only'
        $script:Result.Checked | Should -Be 1
    }

    It 'finds nothing when the logs of the other function are old, absent or when no folder exists' {
        $site = New-Site 'EXCH03' @{ Functions = @('Transport') }
        (Invoke-Check $site.Settings $script:Store $script:At) | Should -BeNullOrEmpty
        $script:Result.Checked | Should -Be 1
        $script:Result.Findings | Should -Be 0
        Write-Log $site.Folder 'Logging\HttpProxy\Ews\old.log' $script:When.AddHours(-30)
        (Invoke-Check $site.Settings $script:Store ($script:At + $script:Day)) | Should -BeNullOrEmpty
        $script:Result.Findings | Should -Be 0
    }

    It 'never looks at a server that is read for both functions, nor at an Edge server, nor at one listed to decommission' {
        $both = New-Site 'EXCH01'
        Write-Log $both.Folder 'Logging\HttpProxy\Ews\a.log' $script:When.AddHours(-1)
        (Invoke-Check $both.Settings $script:Store $script:At) | Should -BeNullOrEmpty
        $script:Result.Checked | Should -Be 0
        $edge = New-Site 'EDGE01' @{ Role = 'Edge' }
        (Invoke-Check $edge.Settings $script:Store $script:At) | Should -BeNullOrEmpty
        $script:Result.Checked | Should -Be 0
        $folder = Join-Path $TestDrive 'listed'
        $listed = Load @(@{ Name = 'EXCH05'; Functions = @('Transport'); ExchangePath = $folder }) -Report @{ DecommissionServers = @('EXCH05') }
        (Invoke-Check $listed $script:Store $script:At) | Should -BeNullOrEmpty
        $script:Result.Checked | Should -Be 0
    }

    It 'does not look at a source that is switched off, nor at the sources of the function the server is read for' {
        $site = New-Site 'EXCH03' @{ Functions = @('Transport') } @{ HttpProxy = $false }
        Write-Log $site.Folder 'Logging\HttpProxy\Ews\a.log' $script:When.AddHours(-1)
        Write-Log $site.Folder 'Transport\MessageTracking\MSGTRK2026120301-1.log' $script:When.AddHours(-1)
        (Invoke-Check $site.Settings $script:Store $script:At) | Should -BeNullOrEmpty
        $script:Result.Findings | Should -Be 0
    }

    It 'keeps what it found for -Mode Status, and clears it when the declaration changes' {
        $site = New-Site 'EXCH03' @{ Functions = @('Transport') }
        Write-Log $site.Folder 'Logging\HttpProxy\Ews\a.log' $script:When.AddHours(-1)
        [void](Invoke-Check $site.Settings $script:Store $script:At)
        $screen = & { Show-Functions $script:Store $site.Settings } 6>&1 | Out-String
        [regex]::Replace($screen, "$script:Esc\[[0-9;]*m", '') | Should -Match 'EXCH03 is set to Transport only but its HttpProxy log was written on .*\(checked \d{4}-\d{2}-\d{2}\)'
        $both = Load @(@{ Name = 'EXCH03'; ExchangePath = $site.Folder; IisLogPath = (Join-Path $site.Folder 'iis'); TransportLogPath = (Join-Path $site.Folder 'Transport') })
        [void](Invoke-Check $both $script:Store ($script:At + 3600000))
        $after = & { Show-Functions $script:Store $both } 6>&1 | Out-String
        $after | Should -Not -Match 'is set to'
    }

    It 'never changes the exit code of a collection: the run of the entry script ends with the same code with and without the disagreement, and says it once a day' {
        $entry = Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'
        $plain = { param($text) [regex]::Replace($text, "$script:Esc\[[0-9;]*m", '') }
        $make = {
            param([string]$Name)
            $dir = Join-Path $TestDrive $Name
            $quote = { param($v) $v.Replace("'", "''") }
            [void][IO.Directory]::CreateDirectory((Join-Path $dir 'tracking'))
            [void][IO.Directory]::CreateDirectory((Join-Path $dir 'logging\HttpProxy\Ews'))
            $config = @"
@{
    Servers = @(@{ Name = 'EXCH77'; Role = 'Mailbox'; Functions = @('transport'); LoggingPath = '$(& $quote (Join-Path $dir 'logging'))'; MessageTrackingPath = '$(& $quote (Join-Path $dir 'tracking'))' })
    Sources = @{ QueueDatabaseSize = `$false; DatabaseSize = `$false }
    Noise = @{}
    Collection = @{ StaleSourceHours = 0 }
    Storage = @{ DatabasePath = '$(& $quote (Join-Path $dir 'db\x.sqlite'))' }
    Report = @{ OutputPath = '$(& $quote (Join-Path $dir 'reports'))' }
    Logging = @{ Path = '$(& $quote (Join-Path $dir 'logs'))' }
    Security = @{ DataFolderProtection = 'Off' }
    Health = @{ Tasks = @{ Check = `$false } }
}
"@
            $cfg = Join-Path $dir 'config.psd1'
            [IO.File]::WriteAllText($cfg, $config, [Text.UTF8Encoding]::new($false))
            [pscustomobject]@{ Dir = $dir; Config = $cfg }
        }
        $quiet = & $make 'script-quiet'
        $text = & $plain (& pwsh -NoProfile -File $entry -DevelopmentMode -Mode Collect -ConfigPath $quiet.Config 2>&1 | Out-String)
        $baseline = $LASTEXITCODE
        $text | Should -Not -Match 'is set to Transport only'
        $text | Should -Match 'EXCH77: read for transport only \(Servers\[\]\.Functions\): its client access logs are not read\.'
        $loud = & $make 'script-loud'
        Write-Log $loud.Dir 'logging\HttpProxy\Ews\a.log' ([DateTime]::UtcNow.AddHours(-1))
        $first = & $plain (& pwsh -NoProfile -File $entry -DevelopmentMode -Mode Collect -ConfigPath $loud.Config 2>&1 | Out-String)
        $LASTEXITCODE | Should -Be $baseline -Because $first
        $first | Should -Match 'EXCH77 is set to Transport only but its HttpProxy log was written'
        $again = & $plain (& pwsh -NoProfile -File $entry -DevelopmentMode -Mode Collect -ConfigPath $loud.Config 2>&1 | Out-String)
        $LASTEXITCODE | Should -Be $baseline -Because $again
        $again | Should -Not -Match 'is set to Transport only'
        $status = & $plain (& pwsh -NoProfile -File $entry -DevelopmentMode -Mode Status -ConfigPath $loud.Config 2>&1 | Out-String)
        $LASTEXITCODE | Should -Be 0
        $status | Should -Match 'EXCH77: read for Transport only \(Servers\[\]\.Functions\)'
        $status | Should -Match 'EXCH77 is set to Transport only but its HttpProxy log was written .*\(checked \d{4}-\d{2}-\d{2}\)'
    }
}
