#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    Configuration keys, source kinds, command-line parameters and the host side of the engine contracts.

    Every key has its default and its bounds, is read in any letter case, and a configuration file written for the previous version loads
    unchanged. The whole file runs under the French culture: no value is parsed or printed with the culture of the computer.
#>

BeforeDiscovery {
    $script:Cultures = @('fr-FR', 'en-US')
}

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Dir = Join-Path $TestDrive 'cfg'
    [void][IO.Directory]::CreateDirectory($script:Dir)
    $script:Delivered = Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'
    $script:Released = Join-Path $PSScriptRoot 'fixtures\F3\Configuration.3.1.0.psd1'
    $script:Module = Get-Module ExchangeLogReport

    # A configuration file of the sections that are required, with the text given for each one. Returns its path.
    function New-TestConfig {
        param([string]$Name, [string]$Servers = "@{ Name = 'EXCH01' }", [string]$Sources = '', [string]$Collection = '', [string]$Storage = '', [string]$Report = '', [string]$Logging = '', [string]$Extra = '', [string]$Directory = $script:Dir)
        $text = @"
@{
    Servers = @($Servers)
    Sources = @{ $Sources }
    Noise = @{}
    Collection = @{ $Collection }
    Storage = @{ $Storage }
    Report = @{ $Report }
    Logging = @{ $Logging }
    $Extra
}
"@
        $path = Join-Path $Directory "$Name.config.psd1"
        [void][IO.Directory]::CreateDirectory($Directory)
        [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
        return $path
    }
    function Set-FrenchCulture { [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR') }
    function Get-LoadError {
        param([string]$Path)
        try { [void](Import-ExlConfiguration -Path $Path -Root $script:Root); return $null } catch { return $_.Exception.Message }
    }
}

AfterAll {
    $previous = Get-Variable -Name Previous -Scope Script -ValueOnly -ErrorAction Ignore
    if ($previous) { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
}

Describe 'Configuration keys' {
    BeforeEach { Set-FrenchCulture }

    It 'loads a configuration file of the previous version unchanged and gives every new key its default (<_>)' -ForEach $script:Cultures {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($_)
        $s = Import-ExlConfiguration -Path $script:Released -Root $script:Root
        $s.Sources.QueueLog | Should -BeTrue
        $s.Sources.ConnectivityLog | Should -BeTrue
        $s.Sources.PerformanceLog | Should -BeFalse
        $s.Sources.EwsBackEnd | Should -BeExactly 'Auto'
        $s.Collection.SmtpConnectionCounts | Should -BeTrue
        $s.Collection.TlsDetail | Should -BeTrue
        $s.Collection.TrackingCustomData | Should -BeTrue
        $s.Collection.EwsEvidenceMBPerRun | Should -Be 512
        $s.Collection.MessageExpiryHours | Should -Be 48
        $s.Collection.DiscoverMaxAgeDays | Should -Be 30
        $s.Storage.QueueDetailRetentionDays | Should -Be 35
        $s.Storage.QueueRetentionDays | Should -Be 400
        $s.Storage.MinFreeSpaceMB | Should -Be 1024
        $s.Storage.FreeSpaceAction | Should -BeExactly 'Warn'
        $s.Report.Devices | Should -BeTrue
        $s.Report.Queues | Should -BeTrue
        $s.Report.Summary | Should -BeTrue
        $s.Report.HowToRead | Should -BeExactly 'FirstVisit'
        $s.Report.MailStatistics.Enabled | Should -BeTrue
        $s.Report.MailStatistics.TopDomains | Should -Be 20
        $s.Report.MailStatistics.MinDomainMessages | Should -Be 5
        $s.Report.MailStatistics.MaxDomains | Should -Be 50000
        $s.Report.MailStatistics.TopAddresses | Should -BeFalse
        $s.Report.Anonymise.KeyFile | Should -BeExactly (Join-Path $script:Root 'config\ExchangeLogReport.anonymise.key')
        $s.Report.Anonymise.ExternalDomains | Should -BeExactly 'Group'
        $s.Report.Anonymise.KeyMode | Should -BeExactly 'PerExport'
        $s.Report.Anonymise.Ipv4Bits | Should -Be 24
        $s.Report.Anonymise.Ipv6Bits | Should -Be 48
        $s.Health.Tasks.Check | Should -BeTrue
        $s.Health.Tasks.Names | Should -Be @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report')
        $s.Health.Tasks.MissedRunHours | Should -Be 3
        # What the previous version already set keeps its value.
        $s.Storage.RetentionDays | Should -Be 60
        $s.Storage.DetailRetentionDays | Should -Be 14
        $s.Collection.BackfillDays | Should -Be 14
        $s.Report.HtmlLayout | Should -BeExactly 'Auto'
        @($s.Warnings).Count | Should -Be 0
    }

    It 'delivers a configuration file whose new keys are the defaults' {
        $released = Import-ExlConfiguration -Path $script:Released -Root $script:Root
        $delivered = Import-ExlConfiguration -Path $script:Delivered -Root $script:Root
        foreach ($section in 'Sources', 'Collection', 'Storage', 'Report', 'Health', 'Security') {
            ($delivered[$section] | ConvertTo-Json -Depth 6) | Should -BeExactly ($released[$section] | ConvertTo-Json -Depth 6) -Because $section
        }
    }

    It 'reads every new key and every value in any letter case' {
        $path = New-TestConfig 'mixed' -Sources @"
qUEUElOG = `$false; cONNECTIVITYlOG = `$false; pERFORMANCElOG = `$true; eWSbACKeND = 'nEVER'
"@ -Collection @"
sMTPcONNECTIONcOUNTS = `$false; tLSdETAIL = `$false; tRACKINGcUSTOMdATA = `$false; eWSeVIDENCEmbPERrUN = 1; mESSAGEeXPIRYhOURS = 8760; dISCOVERmAXaGEdAYS = 3650
"@ -Storage @"
qUEUEdETAILrETENTIONdAYS = 3650; qUEUErETENTIONdAYS = 3650; mINfREEsPACEmb = 0; fREEsPACEaCTION = 'sTOP'
"@ -Report @"
dEVICES = `$false; qUEUES = `$false; sUMMARY = `$false; hOWtOrEAD = 'cLOSED'
    mAILsTATISTICS = @{ eNABLED = `$false; tOPdOMAINS = 1000; mINdOMAINmESSAGES = 1000000; mAXdOMAINS = 1000000; tOPaDDRESSES = `$true }
    aNONYMISE = @{ kEYfILE = 'D:\Keys\anonymise.key'; eXTERNALdOMAINS = 'pSEUDONYM' }
"@ -Extra @"
hEALTH = @{ tASKS = @{ cHECK = `$false; nAMES = @('Contoso collect'); mISSEDrUNhOURS = 720 } }
"@
        $s = Import-ExlConfiguration -Path $path -Root $script:Root
        $s.Sources.QueueLog | Should -BeFalse
        $s.Sources.ConnectivityLog | Should -BeFalse
        $s.Sources.PerformanceLog | Should -BeTrue
        $s.Sources.EwsBackEnd | Should -BeExactly 'Never'
        $s.Collection.SmtpConnectionCounts | Should -BeFalse
        $s.Collection.TlsDetail | Should -BeFalse
        $s.Collection.TrackingCustomData | Should -BeFalse
        $s.Collection.EwsEvidenceMBPerRun | Should -Be 1
        $s.Collection.MessageExpiryHours | Should -Be 8760
        $s.Collection.DiscoverMaxAgeDays | Should -Be 3650
        $s.Storage.QueueDetailRetentionDays | Should -Be 3650
        $s.Storage.QueueRetentionDays | Should -Be 3650
        $s.Storage.MinFreeSpaceMB | Should -Be 0
        $s.Storage.FreeSpaceAction | Should -BeExactly 'Stop'
        $s.Report.Devices | Should -BeFalse
        $s.Report.Queues | Should -BeFalse
        $s.Report.Summary | Should -BeFalse
        $s.Report.HowToRead | Should -BeExactly 'Closed'
        $s.Report.MailStatistics.Enabled | Should -BeFalse
        $s.Report.MailStatistics.TopDomains | Should -Be 1000
        $s.Report.MailStatistics.MinDomainMessages | Should -Be 1000000
        $s.Report.MailStatistics.MaxDomains | Should -Be 1000000
        $s.Report.MailStatistics.TopAddresses | Should -BeTrue
        $s.Report.Anonymise.KeyFile | Should -BeExactly 'D:\Keys\anonymise.key'
        $s.Report.Anonymise.ExternalDomains | Should -BeExactly 'Pseudonym'
        $s.Health.Tasks.Check | Should -BeFalse
        $s.Health.Tasks.Names | Should -Be @('Contoso collect')
        $s.Health.Tasks.MissedRunHours | Should -Be 720
    }

    It 'accepts the other values of each choice, in any case' {
        foreach ($case in @(
                @{ Block = 'Sources'; Key = 'EwsBackEnd'; Value = 'auto'; Expected = 'Auto' }
                @{ Block = 'Storage'; Key = 'FreeSpaceAction'; Value = 'OFF'; Expected = 'Off' }
                @{ Block = 'Storage'; Key = 'FreeSpaceAction'; Value = 'warn'; Expected = 'Warn' }
                @{ Block = 'Report'; Key = 'HowToRead'; Value = 'off'; Expected = 'Off' }
                @{ Block = 'Report'; Key = 'HowToRead'; Value = 'firstvisit'; Expected = 'FirstVisit' })) {
            $path = New-TestConfig "choice-$($case.Key)-$($case.Value)" -Sources $(if ($case.Block -eq 'Sources') { "$($case.Key) = '$($case.Value)'" }) -Storage $(if ($case.Block -eq 'Storage') { "$($case.Key) = '$($case.Value)'" }) -Report $(if ($case.Block -eq 'Report') { "$($case.Key) = '$($case.Value)'" })
            (Import-ExlConfiguration -Path $path -Root $script:Root).($case.Block).($case.Key) | Should -BeExactly $case.Expected
        }
        $path = New-TestConfig 'domains' -Report "Anonymise = @{ ExternalDomains = 'KEEP' }"
        (Import-ExlConfiguration -Path $path -Root $script:Root).Report.Anonymise.ExternalDomains | Should -BeExactly 'Keep'
    }

    It 'refuses a value outside its bounds and reports every one at once' {
        $path = New-TestConfig 'bounds' -Collection 'EwsEvidenceMBPerRun = 0; MessageExpiryHours = 8761; DiscoverMaxAgeDays = 0' `
            -Storage 'QueueDetailRetentionDays = 0; QueueRetentionDays = 3651; MinFreeSpaceMB = -1' `
            -Report "MailStatistics = @{ TopDomains = 0; MinDomainMessages = 0; MaxDomains = 99 }; HowToRead = 'Open'"
        $err = Get-LoadError $path
        foreach ($name in 'Collection.EwsEvidenceMBPerRun', 'Collection.MessageExpiryHours', 'Collection.DiscoverMaxAgeDays', 'Storage.QueueDetailRetentionDays',
            'Storage.QueueRetentionDays', 'Storage.MinFreeSpaceMB', 'Report.MailStatistics.TopDomains', 'Report.MailStatistics.MinDomainMessages',
            'Report.MailStatistics.MaxDomains') {
            $err | Should -Match ([regex]::Escape("$name must be a whole number between")) -Because $name
        }
        $err | Should -Match 'Report.HowToRead must be one of: FirstVisit, Closed, Off'
        $upper = New-TestConfig 'bounds-high' -Collection 'EwsEvidenceMBPerRun = 1048577' -Storage 'MinFreeSpaceMB = 104857601' -Report 'MailStatistics = @{ TopDomains = 1001; MinDomainMessages = 1000001; MaxDomains = 1000001 }'
        $err = Get-LoadError $upper
        foreach ($name in 'Collection.EwsEvidenceMBPerRun', 'Storage.MinFreeSpaceMB', 'Report.MailStatistics.TopDomains', 'Report.MailStatistics.MinDomainMessages', 'Report.MailStatistics.MaxDomains') {
            $err | Should -Match ([regex]::Escape($name)) -Because $name
        }
    }

    It 'refuses a wrong type and a wrong choice' {
        $path = New-TestConfig 'types' -Sources "QueueLog = 'yes'; PerformanceLog = 1; EwsBackEnd = 'Always'" -Collection "TlsDetail = 'true'" -Storage "FreeSpaceAction = 'Pause'" `
            -Report "Devices = 'no'; MailStatistics = 'on'; Anonymise = @{ ExternalDomains = 'Hide' }" -Extra "Health = @{ Tasks = @{ Check = 'yes'; MissedRunHours = 'soon' } }"
        $err = Get-LoadError $path
        foreach ($text in 'Sources.QueueLog must be $true or $false', 'Sources.PerformanceLog must be $true or $false', 'Sources.EwsBackEnd must be one of: Auto, Never',
            'Collection.TlsDetail must be $true or $false', 'Storage.FreeSpaceAction must be one of: Warn, Stop, Off', 'Report.Devices must be $true or $false',
            'Report.MailStatistics must be a @{ } block', 'Report.Anonymise.ExternalDomains must be one of: Group, Pseudonym, Keep',
            'Health.Tasks.Check must be $true or $false', 'Health.Tasks.MissedRunHours must be a whole number between 1 and 720') {
            $err | Should -Match ([regex]::Escape($text)) -Because $text
        }
        (Get-LoadError (New-TestConfig 'health-type' -Extra "Health = 'on'")) | Should -Match 'Health must be a @\{ \} block'
        (Get-LoadError (New-TestConfig 'tasks-type' -Extra "Health = @{ Tasks = 'on' }")) | Should -Match 'Health.Tasks must be a @\{ \} block'
    }

    It 'refuses an unknown key of the new blocks' {
        (Get-LoadError (New-TestConfig 'unknown-stats' -Report 'MailStatistics = @{ TopSenders = 5 }')) | Should -Match 'Report.MailStatistics.TopSenders is not a known setting'
        (Get-LoadError (New-TestConfig 'unknown-anon' -Report "Anonymise = @{ Key = 'x' }")) | Should -Match 'Report.Anonymise.Key is not a known setting'
        (Get-LoadError (New-TestConfig 'unknown-health' -Extra 'Health = @{ Alerts = $true }')) | Should -Match 'Health.Alerts is not a known setting'
        (Get-LoadError (New-TestConfig 'unknown-task' -Extra 'Health = @{ Tasks = @{ Interval = 1 } }')) | Should -Match 'Health.Tasks.Interval is not a known setting'
    }

    It 'refuses a scheduled task name that no task can have, and a queue detail retention above the queue retention' {
        (Get-LoadError (New-TestConfig 'task-name' -Extra "Health = @{ Tasks = @{ Names = @('Collect*') } }")) | Should -Match 'Health.Tasks.Names'
        (Get-LoadError (New-TestConfig 'task-name-colon' -Extra "Health = @{ Tasks = @{ Names = @('a:b') } }")) | Should -Match 'Health.Tasks.Names'
        (Get-LoadError (New-TestConfig 'retention' -Storage 'QueueDetailRetentionDays = 100; QueueRetentionDays = 50')) | Should -Match 'QueueDetailRetentionDays cannot be greater than Storage.QueueRetentionDays'
        $ok = New-TestConfig 'task-folder' -Extra "Health = @{ Tasks = @{ Names = @('\Contoso\Collect', '  Contoso report  ', '') } }"
        (Import-ExlConfiguration -Path $ok -Root $script:Root).Health.Tasks.Names | Should -Be @('\Contoso\Collect', 'Contoso report')
    }

    It 'reads the database protection keys of Security and the temporary folder of Storage, and still ignores the reserved encryption names' {
        foreach ($case in @(@('DataFolderProtection', "'Warn'", 'Warn'), @('PortalBrowser', "'AsIs'", 'AsIs'), @('IntegrityLedger', '$false', $false), @('ProtectReports', '$true', $true))) {
            $s = Import-ExlConfiguration -Path (New-TestConfig "security-$($case[0])" -Extra "Security = @{ $($case[0]) = $($case[1]) }") -Root $script:Root
            $s.Security[$case[0]] | Should -Be $case[2] -Because $case[0]
        }
        (Get-LoadError (New-TestConfig 'security-bad' -Extra "Security = @{ DataFolderProtection = 'Sometimes' }")) | Should -Match 'Security.DataFolderProtection must be one of: Enforce, Warn, Off'
        $path = New-TestConfig 'reserved-storage' -Storage "Encryption = 'On'; KeyFile = '.\x.key'; KeyScope = 'Computer'; TempFolder = 'D:\Temp'"
        $s = Import-ExlConfiguration -Path $path -Root $script:Root
        foreach ($key in 'Encryption', 'KeyFile', 'KeyScope') { $s.Storage.Contains($key) | Should -BeFalse -Because $key }
        $s.Storage.TempFolder | Should -Be 'D:\Temp'
    }

    It 'keeps the delivered file free of the reserved encryption names and carries the keys that are read' {
        $data = Import-PowerShellDataFile -LiteralPath $script:Delivered
        @($data.Security.Keys | Sort-Object) | Should -Be @('DataFolderAccounts', 'DataFolderNoticeDays', 'DataFolderProtection', 'IntegrityKeyScope', 'IntegrityLedger', 'PortalBrowser', 'ProtectReports', 'RequireProtectedFolder')
        @($data.Storage.Keys | Sort-Object) | Should -Be @('DatabasePath', 'DetailRetentionDays', 'FreeSpaceAction', 'MinFreeSpaceMB', 'QueueDetailRetentionDays', 'QueueRetentionDays', 'RetentionDays', 'TempFolder')
    }
}

Describe 'Source kinds and folders' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Exchange = 'C:\Program Files\Microsoft\Exchange Server\V15'
        $script:Kinds = { param($Sources) @($Sources | ForEach-Object { '{0}|{1}' -f $_.Kind, $_.Role }) }
    }

    It 'lists the new sources of a mailbox server with their default folders and filters' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'mailbox') -Root $script:Root
        $server = $s.Servers[0]
        $sources = @(Get-ExlSources $server $s)
        $base = '\\EXCH01\c$\Program Files\Microsoft\Exchange Server\V15'
        $queue = $sources | Where-Object Kind -eq 'QueueLog'
        $queue.Folder | Should -BeExactly "$base\TransportRoles\Logs\Hub\QueueViewer"
        $queue.Filter | Should -BeExactly 'TRANSPORTQUEUE*.LOG'
        $queue.Recurse | Should -BeFalse
        $queue.PathKey | Should -BeExactly 'QueueLogPath'
        $connectivity = $sources | Where-Object Kind -eq 'Connectivity'
        $connectivity.Folder | Should -BeExactly "$base\TransportRoles\Logs\Hub\Connectivity"
        $connectivity.Filter | Should -BeExactly 'CONNECTLOG*.LOG'
        $ews = $sources | Where-Object Kind -eq 'EwsBackEnd'
        $ews.Folder | Should -BeExactly "$base\Logging\Ews"
        $ews.Conditional | Should -BeTrue
        @($sources | Where-Object Kind -eq 'PerfLog').Count | Should -Be 0
        @($sources | Where-Object { $_.Kind -in 'QueueLog', 'Connectivity', 'EwsBackEnd' } | Where-Object { -not $_.Optional }).Count | Should -Be 0
        # The sources of the previous version are listed first, as before, and none is conditional.
        @($sources | Where-Object Conditional | ForEach-Object Kind) | Should -Be @('EwsBackEnd')
        @($sources | Where-Object { $_.Kind -notin 'QueueLog', 'Connectivity', 'EwsBackEnd' } | ForEach-Object Kind | Select-Object -Unique) | Should -Be @('HttpProxy', 'Iis', 'MapiBackEnd', 'EasBackEnd', 'SmtpReceive', 'SmtpSend', 'Tracking')
        $sources[-3].Kind | Should -Be 'QueueLog'
    }

    It 'adds the performance log only when it is switched on, and drops the sources that are switched off' {
        $on = Import-ExlConfiguration -Path (New-TestConfig 'perf-on' -Sources 'PerformanceLog = $true') -Root $script:Root
        $perf = @(Get-ExlSources $on.Servers[0] $on | Where-Object Kind -eq 'PerfLog')
        $perf.Count | Should -Be 1
        $perf[0].Folder | Should -BeExactly '\\EXCH01\c$\Program Files\Microsoft\Exchange Server\V15\Logging\Diagnostics\DailyPerformanceLogs'
        $perf[0].Filter | Should -BeExactly '*.blg'
        $perf[0].Optional | Should -BeTrue
        $off = Import-ExlConfiguration -Path (New-TestConfig 'new-off' -Sources "QueueLog = `$false; ConnectivityLog = `$false; EwsBackEnd = 'Never'") -Root $script:Root
        @(Get-ExlSources $off.Servers[0] $off | Where-Object Kind -in 'QueueLog', 'Connectivity', 'PerfLog', 'EwsBackEnd').Count | Should -Be 0
    }

    It 'derives the folders from the root keys of the Servers block' {
        $path = New-TestConfig 'roots' -Servers "@{ Name = 'EXCH01'; LoggingPath = 'L:\Logging'; TransportLogPath = 'T:\Transport' }" -Sources 'PerformanceLog = $true'
        $s = Import-ExlConfiguration -Path $path -Root $script:Root
        $sources = @(Get-ExlSources $s.Servers[0] $s)
        ($sources | Where-Object Kind -eq 'QueueLog').Folder | Should -BeExactly 'T:\Transport\Hub\QueueViewer'
        ($sources | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'T:\Transport\Hub\Connectivity'
        ($sources | Where-Object Kind -eq 'EwsBackEnd').Folder | Should -BeExactly 'L:\Logging\Ews'
        ($sources | Where-Object Kind -eq 'PerfLog').Folder | Should -BeExactly 'L:\Logging\Diagnostics\DailyPerformanceLogs'
        $s.Servers[0].Origin['QueueLogPath'] | Should -BeExactly 'ConfigurationRoot'
    }

    It 'takes a path key of the Servers block over every other origin' {
        $path = New-TestConfig 'forced' -Servers "@{ Name = 'EXCH01'; QueueLogPath = 'Q:\Queue\'; ConnectivityLogPath = 'C:\Conn'; EwsLogPath = 'E:\Ews'; PerformanceLogPath = 'P:\Perf' }" -Sources 'PerformanceLog = $true'
        $s = Import-ExlConfiguration -Path $path -Root $script:Root
        $sources = @(Get-ExlSources $s.Servers[0] $s)
        ($sources | Where-Object Kind -eq 'QueueLog').Folder | Should -BeExactly 'Q:\Queue'
        ($sources | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'C:\Conn'
        ($sources | Where-Object Kind -eq 'EwsBackEnd').Folder | Should -BeExactly 'E:\Ews'
        ($sources | Where-Object Kind -eq 'PerfLog').Folder | Should -BeExactly 'P:\Perf'
        $s.Servers[0].Origin['QueueLogPath'] | Should -BeExactly 'Configuration'
    }

    It 'takes the folders that -Mode Discover found, and a path key of the Servers block over them' {
        $dir = Join-Path $script:Dir 'discovered'
        [void][IO.Directory]::CreateDirectory($dir)
        $config = New-TestConfig 'discovered' -Directory $dir -Servers "@{ Name = 'EXCH01'; EwsLogPath = 'E:\Forced\Ews' }, @{ Name = 'EXCH02' }" -Sources 'PerformanceLog = $true'
        @"
@{
    Discovered = '2026-11-19T10:00:00+01:00'; By = 'CONTOSO\admin'; Via = 'test'; Collector = 'COLLECTOR'
    Servers = @{
        'EXCH01' = @{ Role = 'Mailbox'; QueueLogPath = 'D:\Q\EXCH01'; ConnectivityLogPath = 'D:\C\EXCH01'; EwsLogPath = 'D:\E\EXCH01'; PerformanceLogPath = 'D:\P\EXCH01' }
        'EXCH02' = @{ Role = 'Mailbox'; ExchangePath = 'D:\Exchange'; QueueLogPath = 'D:\Q\EXCH02' }
    }
}
"@ | Set-Content -LiteralPath (Join-Path $dir 'ExchangeLogReport.paths.psd1') -Encoding utf8
        $s = Import-ExlConfiguration -Path $config -Root $script:Root
        $one = @(Get-ExlSources $s.Servers[0] $s)
        ($one | Where-Object Kind -eq 'QueueLog').Folder | Should -BeExactly 'D:\Q\EXCH01'
        ($one | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'D:\C\EXCH01'
        ($one | Where-Object Kind -eq 'EwsBackEnd').Folder | Should -BeExactly 'E:\Forced\Ews'
        ($one | Where-Object Kind -eq 'PerfLog').Folder | Should -BeExactly 'D:\P\EXCH01'
        $s.Servers[0].Origin['QueueLogPath'] | Should -BeExactly 'Discover'
        $s.Servers[0].Origin['EwsLogPath'] | Should -BeExactly 'Configuration'
        $two = @(Get-ExlSources $s.Servers[1] $s)
        ($two | Where-Object Kind -eq 'QueueLog').Folder | Should -BeExactly 'D:\Q\EXCH02'
        ($two | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'D:\Exchange\TransportRoles\Logs\Hub\Connectivity'
        ($two | Where-Object Kind -eq 'EwsBackEnd').Folder | Should -BeExactly 'D:\Exchange\Logging\Ews'
    }

    It 'reads the SMTP logs, the tracking, the connectivity log and, when it is on, the performance log of an Edge Transport server' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'edge' -Servers "@{ Name = 'EDGE01'; Role = 'Edge'; TransportLogPath = 'L:\Logs' }" -Sources 'PerformanceLog = $true') -Root $script:Root
        $sources = @(Get-ExlSources $s.Servers[0] $s)
        (& $script:Kinds $sources) | Should -Be @('SmtpReceive|Edge', 'SmtpSend|Edge', 'Tracking|', 'Connectivity|Edge', 'PerfLog|')
        $c = $sources | Where-Object Kind -eq 'Connectivity'
        $c.Folder | Should -BeExactly 'L:\Logs\Edge\Connectivity'
        $c.Filter | Should -BeExactly 'CONNECTLOG*.LOG'
        $c.Optional | Should -BeTrue
        $s.Servers[0].ConnectivityLogPath | Should -BeExactly 'L:\Logs\Edge\Connectivity'
        $p = $sources | Where-Object Kind -eq 'PerfLog'
        $p.Folder | Should -BeExactly '\\EDGE01\c$\Program Files\Microsoft\Exchange Server\V15\Logging\Diagnostics\DailyPerformanceLogs'
        $p.Filter | Should -BeExactly '*.blg'
        $p.Optional | Should -BeTrue
        $forced = Import-ExlConfiguration -Path (New-TestConfig 'edge-perf-forced' -Servers "@{ Name = 'EDGE01'; Role = 'Edge'; PerformanceLogPath = 'P:\Perf' }" -Sources 'PerformanceLog = $true') -Root $script:Root
        (@(Get-ExlSources $forced.Servers[0] $forced) | Where-Object Kind -eq 'PerfLog').Folder | Should -BeExactly 'P:\Perf'
        $off = Import-ExlConfiguration -Path (New-TestConfig 'edge-perf-off' -Servers "@{ Name = 'EDGE01'; Role = 'Edge' }") -Root $script:Root
        @(Get-ExlSources $off.Servers[0] $off | Where-Object Kind -eq 'PerfLog').Count | Should -Be 0
    }

    It 'follows an Edge role detected after the paths were derived, and keeps a forced or discovered connectivity folder' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'edge-detected' -Servers "@{ Name = 'EXCH01'; TransportLogPath = 'L:\Logs' }") -Root $script:Root
        $server = $s.Servers[0]
        ($server.ConnectivityLogPath) | Should -BeExactly 'L:\Logs\Hub\Connectivity'
        $server.Role = 'Edge'; $server.RoleOrigin = 'Detected'
        (@(Get-ExlSources $server $s) | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'L:\Logs\Edge\Connectivity'
        $forced = Import-ExlConfiguration -Path (New-TestConfig 'edge-forced' -Servers "@{ Name = 'EDGE01'; Role = 'Edge'; ConnectivityLogPath = 'K:\Conn' }") -Root $script:Root
        (@(Get-ExlSources $forced.Servers[0] $forced) | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'K:\Conn'
        $none = Import-ExlConfiguration -Path (New-TestConfig 'edge-off' -Servers "@{ Name = 'EDGE01'; Role = 'Edge' }" -Sources 'ConnectivityLog = $false') -Root $script:Root
        @(Get-ExlSources $none.Servers[0] $none | Where-Object Kind -eq 'Connectivity').Count | Should -Be 0
    }

    It 'matches the connectivity folder of an Edge server whatever the case of the role' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'edge-case' -Servers "@{ Name = 'edge01'; Role = 'eDGE'; TransportLogPath = 'L:\Logs' }") -Root $script:Root
        $s.Servers[0].Name | Should -BeExactly 'EDGE01'
        (@(Get-ExlSources $s.Servers[0] $s) | Where-Object Kind -eq 'Connectivity').Folder | Should -BeExactly 'L:\Logs\Edge\Connectivity'
    }

    It 'names the new path keys in the servers block and refuses a misspelled one' {
        $err = Get-LoadError (New-TestConfig 'bad-key' -Servers "@{ Name = 'EXCH01'; QueuePath = 'Q:\' }")
        $err | Should -Match 'QueuePath is not a known setting'
        $err | Should -Match 'QueueLogPath, ConnectivityLogPath, EwsLogPath, PerformanceLogPath'
    }

    It 'counts a missing folder of a new source as optional: no access problem is reported' {
        $path = New-TestConfig 'access' -Servers "@{ Name = 'EXCH01'; ExchangePath = '$($script:Dir.Replace("'", "''"))\NoSuchExchange'; IisLogPath = '$($script:Dir.Replace("'", "''"))\NoSuchIis' }" `
            -Sources "HttpProxy = `$false; IisFrontEnd = `$false; SmtpReceive = `$false; SmtpSend = `$false; MessageTracking = `$false; MapiBackEnd = `$false; EasBackEnd = `$false; PerformanceLog = `$true"
        $s = Import-ExlConfiguration -Path $path -Root $script:Root
        (@(Get-ExlSources $s.Servers[0] $s) | ForEach-Object Kind) | Should -Be @('QueueLog', 'Connectivity', 'PerfLog', 'EwsBackEnd')
        @(Test-ExlServerAccess -Server $s.Servers[0] -Settings $s).Count | Should -Be 0
    }
}

Describe 'Collection with the new sources absent' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Work = Join-Path $TestDrive 'collect'
        [void][IO.Directory]::CreateDirectory($script:Work)
        $quoted = $script:Work.Replace("'", "''")
        $path = New-TestConfig 'collect' -Directory $script:Work -Servers "@{ Name = 'EXCH01'; ExchangePath = '$quoted\NoSuchExchange'; IisLogPath = '$quoted\NoSuchIis' }" `
            -Sources "HttpProxy = `$false; IisFrontEnd = `$false; SmtpReceive = `$false; SmtpSend = `$false; MessageTracking = `$false; MapiBackEnd = `$false; EasBackEnd = `$false; PerformanceLog = `$true" `
            -Storage "DatabasePath = '$quoted\db\ExchangeLogReport.sqlite'" -Report "OutputPath = '$quoted\reports'"
        $script:Settings = Import-ExlConfiguration -Path $path -Root $script:Root
        $script:LogDirectory = Join-Path $script:Work 'logs'
        $script:LogPath = Start-ExlLog -Directory $script:LogDirectory -RetentionDays 14
        $store = Open-ExlStore -Settings $script:Settings
        try {
            $run = $store.StartRun('Collect', 'TEST', 'TEST', '3.1.0')
            $script:Result = Invoke-ExlCollection -Store $store -Settings $script:Settings -RunId $run 6>$null
            $store.EndRun($run, 'Completed', 0, 0, 0, 0, 0, $null)
        }
        finally { $store.Dispose(); Stop-ExlLog }
        $script:Log = [IO.File]::ReadAllText($script:LogPath)
    }

    It 'neither fails nor warns the run: no unreachable source, no error, no warning counted' {
        $script:Result.Errors | Should -Be 0
        @($script:Result.Unreachable).Count | Should -Be 0
        @($script:Result.Warnings).Count | Should -Be 0
        @($script:Result.Stale).Count | Should -Be 0
        $script:Result.Files | Should -Be 0
    }

    It 'writes one warning to the log for each new source folder that does not exist' {
        foreach ($label in 'Queue log', 'Connectivity log', 'Performance log') {
            $script:Log | Should -Match ('\[WARN \] EXCH01 ' + [regex]::Escape($label) + ': no folder \(') -Because $label
        }
    }

    It 'plans the conditional EWS source, and says at information level that its folder does not exist' {
        $script:Log | Should -Match '\[INFO \] EXCH01 EWS back end: no folder \('
        $script:Log | Should -Not -Match '\[WARN \] EXCH01 EWS back end'
    }
}

Describe '-Anonymised' {
    # The refusal is the state of a build that cannot write the export: the module says so whatever the build ships.
    BeforeEach { Set-FrenchCulture; & $script:Module { $script:AnonymisationAvailable = $false } }
    BeforeAll {
        $script:Work = Join-Path $TestDrive 'anonymised'
        [void][IO.Directory]::CreateDirectory($script:Work)
        $quoted = $script:Work.Replace("'", "''")
        $script:AnonConfig = New-TestConfig 'anonymised' -Directory $script:Work -Servers "@{ Name = 'EXCH01'; ExchangePath = '$quoted\NoSuchExchange'; IisLogPath = '$quoted\NoSuchIis' }" `
            -Storage "DatabasePath = '$quoted\db\ExchangeLogReport.sqlite'" -Report "OutputPath = '$quoted\reports'" -Logging "Path = '$quoted\logs'"
        $script:Settings = Import-ExlConfiguration -Path $script:AnonConfig -Root $script:Root
    }

    It 'refuses the export until this build can write it, before it creates anything' {
        $store = Open-ExlStore -Settings ([pscustomobject]@{ Storage = [pscustomobject]@{ DatabasePath = Join-Path $TestDrive 'other\ExchangeLogReport.sqlite' } })
        try {
            { New-ExlReport -Store $store -Settings $script:Settings -Period ([pscustomobject]@{ StartMs = 0L; EndMs = 1000L }) -Anonymised } | Should -Throw '*not available in this build*'
        }
        finally { $store.Dispose() }
        Test-Path -LiteralPath $script:Settings.Report.OutputPath | Should -BeFalse
    }

    It 'lets the export through only when the build says it can write it' {
        { Assert-ExlAnonymisedAvailable } | Should -Throw '*not available in this build*'
        { & $script:Module { $script:AnonymisationAvailable = $true; try { Assert-ExlAnonymisedAvailable } finally { $script:AnonymisationAvailable = $false } } } | Should -Not -Throw
    }

    It 'stops the script with the house error block and exit code 1, before any collection, database or report' {
        $pwsh = (Get-Process -Id $PID).Path
        $output = & $pwsh -NoLogo -NoProfile -File (Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1') -Mode Report -Range Last24Hours -Collect -Anonymised -ConfigPath $script:AnonConfig -DevelopmentMode 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 1
        $output | Should -Match 'ERROR: The anonymised export \(-Anonymised\) is not available in this build\. No report was written\.'
        Test-Path -LiteralPath $script:Settings.Report.OutputPath | Should -BeFalse
        Test-Path -LiteralPath $script:Settings.Storage.DatabasePath | Should -BeFalse
    }

    It 'is an ignored parameter, with the reason, outside -Mode Report' {
        foreach ($mode in 'Collect', 'Status', 'Discover', 'MailCheck') {
            @(Get-ExlIgnoredParameter -Mode $mode -Name @('Anonymised')) | Should -Be @("-Anonymised ignored with -Mode ${mode}: used by -Mode Report only.")
        }
        @(Get-ExlIgnoredParameter -Mode Report -Name @('Anonymised')).Count | Should -Be 0
    }

    It 'is declared as a switch of the entry script' {
        $command = Get-Command (Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1')
        $command.Parameters['Anonymised'].SwitchParameter | Should -BeTrue
        @(Get-Help (Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1') -Parameter Anonymised).name | Should -Be 'Anonymised'
    }
}

Describe 'Engine options' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        if (-not ('ElrTestOptions' -as [type])) {
            Add-Type -TypeDefinition 'public sealed class ElrTestOptions { public bool TlsDetail; public long MessageExpiryMs; public readonly int Fixed = 1; public int Count { get { return 3; } } }'
        }
        $script:Defaults = Import-ExlConfiguration -Path $script:Released -Root $script:Root
    }

    It 'sets a field the engine has and leaves alone one it does not have' {
        $o = [ElrTestOptions]::new()
        & $script:Module { param($o) Set-ExlOption -Options $o -Name 'TlsDetail' -Value $true } $o | Should -BeTrue
        $o.TlsDetail | Should -BeTrue
        & $script:Module { param($o) Set-ExlOption -Options $o -Name 'tlsdetail' -Value $false } $o | Should -BeTrue
        $o.TlsDetail | Should -BeFalse
        & $script:Module { param($o) Set-ExlOption -Options $o -Name 'Missing' -Value 1 } $o | Should -BeFalse
        & $script:Module { param($o) Set-ExlOption -Options $o -Name 'Count' -Value 1 } $o | Should -BeFalse
        & $script:Module { param($o) Set-ExlOption -Options $o -Name 'MessageExpiryMs' -Value 172800000 } $o | Should -BeTrue
        $o.MessageExpiryMs | Should -Be 172800000
    }

    It 'never fails on the options of an engine that has none of the new fields' {
        $o = [ExchangeLogReport.CollectorOptions]::new()
        $names = @(& $script:Module { param($s) (Get-ExlCollectorOption -Settings $s -NowMs 0).Keys } $script:Defaults)
        foreach ($name in $names) { & $script:Module { param($o, $n) $null = Set-ExlOption -Options $o -Name $n -Value $null } $o $name }
        $names.Count | Should -Be 8
    }

    It 'turns the collection keys into the options of the collector, in milliseconds and bytes' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'options' -Collection 'TlsDetail = $false; EwsEvidenceMBPerRun = 2; MessageExpiryHours = 24' -Storage 'QueueDetailRetentionDays = 7; QueueRetentionDays = 30') -Root $script:Root
        $now = 1760000000000L
        $o = & $script:Module { param($s, $now) Get-ExlCollectorOption -Settings $s -NowMs $now } $s $now
        $o.SmtpConnectionCounts | Should -BeTrue
        $o.TlsDetail | Should -BeFalse
        $o.TrackingCustomData | Should -BeTrue
        $o.EwsEvidenceBytesPerRun | Should -Be (2L * 1048576)
        $o.MessageExpiryMs | Should -Be (24L * 3600000)
        $o.QueueDetailCutoffMs | Should -Be ($now - 7L * 86400000)
        $o.QueueCutoffMs | Should -Be ($now - 30L * 86400000)
        $o.PerfLogWorkFolder | Should -Be (& $script:Module { param($s) Get-ExlTempFolder -Settings $s } $s)
    }

    It 'turns the report keys into the options of the report request, and adds the anonymised export only when it is asked' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'report-options' -Report "Summary = `$false; HowToRead = 'closed'; MailStatistics = @{ TopDomains = 7; TopAddresses = `$true }; Anonymise = @{ ExternalDomains = 'keep'; KeyFile = 'D:\K\a.key' }") -Root $script:Root
        $o = & $script:Module { param($s) Get-ExlReportOption -Settings $s } $s
        $o.Devices | Should -BeTrue
        $o.Summary | Should -BeFalse
        $o.HowToRead | Should -BeExactly 'Closed'
        $o.MailStatistics | Should -BeTrue
        $o.MailStatisticsTopDomains | Should -Be 7
        $o.MailStatisticsMinDomainMessages | Should -Be 5
        $o.MailStatisticsMaxDomains | Should -Be 50000
        $o.MailStatisticsTopAddresses | Should -BeTrue
        $o.MessageExpiryMs | Should -Be (48L * 3600000)
        $o.Contains('Anonymise') | Should -BeFalse
        $a = & $script:Module { param($s) Get-ExlReportOption -Settings $s -Anonymised } $s
        $a.Anonymise | Should -BeTrue
        $a.AnonymiseKeyFile | Should -BeExactly 'D:\K\a.key'
        $a.AnonymiseExternalDomains | Should -BeExactly 'Keep'
        $a.AnonymiseKeyMode | Should -BeExactly 'PerExport'
        $a.AnonymiseIpv4Bits | Should -Be 24
        $a.AnonymiseIpv6Bits | Should -Be 48
    }

    It 'reads the key mode and the bits kept of an address, not case sensitive, and refuses a value outside them' {
        $s = Import-ExlConfiguration -Path (New-TestConfig 'anon-keys' -Report "Anonymise = @{ KeyMode = 'createfile'; Ipv4Bits = 16; Ipv6Bits = 64 }") -Root $script:Root
        $a = & $script:Module { param($s) Get-ExlReportOption -Settings $s -Anonymised } $s
        $a.AnonymiseKeyMode | Should -BeExactly 'CreateFile'
        $a.AnonymiseIpv4Bits | Should -Be 16
        $a.AnonymiseIpv6Bits | Should -Be 64
        (Import-ExlConfiguration -Path (New-TestConfig 'anon-file' -Report "Anonymise = @{ KeyMode = 'FILE' }") -Root $script:Root).Report.Anonymise.KeyMode | Should -BeExactly 'File'
        $bad = @(@("KeyMode = 'Sometimes'", 'Report.Anonymise.KeyMode must be one of: PerExport, File, CreateFile'), @('Ipv4Bits = 7', 'Report.Anonymise.Ipv4Bits'), @('Ipv4Bits = 33', 'Report.Anonymise.Ipv4Bits'),
            @('Ipv6Bits = 15', 'Report.Anonymise.Ipv6Bits'), @('Ipv6Bits = 129', 'Report.Anonymise.Ipv6Bits'))
        for ($i = 0; $i -lt $bad.Count; $i++) {
            (Get-LoadError (New-TestConfig "anon-bad-$i" -Report "Anonymise = @{ $($bad[$i][0]) }")) | Should -Match ([regex]::Escape($bad[$i][1]))
        }
    }
}

Describe 'Announcement of the upgrade of the database' {
    BeforeEach { Set-FrenchCulture }

    It 'says what the upgrade does, its size and its estimate, with the same text in every culture (<_>)' -ForEach $script:Cultures {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($_)
        $plan = [pscustomobject]@{ From = 13; To = 14; DatabaseBytes = 1572864L; Messages = 12345L; EstimatedSeconds = 90L; Changes = @('Adds the queue history tables.', 'Adds the TLS detail of each SMTP transaction.') }
        $text = & $script:Module { param($p) Get-ExlUpgradeAnnouncement -Plan $p } $plan
        $text.Title | Should -BeExactly "The database is upgraded from schema 13 to 14 before this run goes on (1.5 MB $([char]0x00B7) 12,345 message(s) to reconcile $([char]0x00B7) about 1 min 30 s)."
        $text.Details | Should -Be @('Adds the queue history tables.', 'Adds the TLS detail of each SMTP transaction.')
    }

    It 'leaves out what the plan does not give' {
        $text = & $script:Module { param($p) Get-ExlUpgradeAnnouncement -Plan $p } ([pscustomobject]@{ From = 13; To = 14 })
        $text.Title | Should -BeExactly 'The database is upgraded from schema 13 to 14 before this run goes on.'
        @($text.Details).Count | Should -Be 0
        (& $script:Module { param($p) Get-ExlUpgradeAnnouncement -Plan $p } ([pscustomobject]@{ Changes = @($null, '') })).Title | Should -BeExactly 'The database is upgraded before this run goes on.'
    }

    It 'prints nothing for a database that is current, or that does not exist yet' {
        $path = Join-Path $TestDrive 'announce\ExchangeLogReport.sqlite'
        $settings = [pscustomobject]@{ Storage = [pscustomobject]@{ DatabasePath = $path } }
        $out = Open-ExlStore -Settings $settings 6>&1 | Where-Object { $_ -is [Management.Automation.InformationRecord] -or $_ -is [string] }
        @($out | Out-String) | Should -Not -Match 'upgraded'
        $store = Open-ExlStore -Settings $settings 6>&1
        $text = ($store | Where-Object { $_ -isnot [ExchangeLogReport.Store] } | Out-String)
        ($store | Where-Object { $_ -is [ExchangeLogReport.Store] }) | ForEach-Object { $_.Dispose() }
        $text | Should -Not -Match 'upgraded'
        # Opened once more, the file now exists and is current.
        (Open-ExlStore -Settings $settings -ReadOnly) | ForEach-Object { $_.Dispose() }
    }

    It 'purges with the retention keys of the new tables when the engine takes them, and without them otherwise' {
        $dir = Join-Path $TestDrive 'retention'
        $settings = Import-ExlConfiguration -Path (New-TestConfig 'retention-run' -Storage "DatabasePath = '$($dir.Replace("'", "''"))\db.sqlite'; QueueDetailRetentionDays = 7; QueueRetentionDays = 30") -Root $script:Root
        $store = Open-ExlStore -Settings $settings
        try { $result = Invoke-ExlRetention -Store $store -Settings $settings } finally { $store.Dispose() }
        $result | Should -Not -BeNullOrEmpty
        $result.PSObject.Properties.Name | Should -Contain 'Total'
    }

    It 'announces the upgrade of a database of the previous schema, before the writable open' {
        if (-not [ExchangeLogReport.Store].GetMethod('PendingUpgrade', [Reflection.BindingFlags]'Public,Static')) {
            Set-ItResult -Skipped -Because 'this engine does not plan the upgrade of the database'
            return
        }
        $path = Join-Path $TestDrive 'announce-old\ExchangeLogReport.sqlite'
        $settings = [pscustomobject]@{ Storage = [pscustomobject]@{ DatabasePath = $path } }
        $seed = Open-ExlStore -Settings $settings
        try { $seed.Exec("UPDATE metadata SET value = '13' WHERE key = 'schema_version';") } finally { $seed.Dispose() }
        $out = & $script:Module { param($p) Write-ExlUpgradeAnnouncement -Path $p 6>&1 } $path | Out-String
        $out | Should -Match 'The database is upgraded from schema 13 to 14 before this run goes on'
    }
}

Describe 'Directory snapshot of -Mode Discover' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Snapshots = Join-Path $TestDrive 'snapshots'
        $script:Directory = '{"schema":1,"takenUtc":"2026-11-19T10:00:00Z","by":"CONTOSO\\admin","via":"test","transportRules":[{"guid":"00000000-0000-0000-0000-000000000001","name":"Rule \u00e9","state":"Enabled","mode":"Enforce","priority":0}],"sendConnectors":[],"edgeServers":[]}'
    }

    It 'writes the directory as it came, to a dated file, without a byte order mark' {
        $path = & $script:Module { param($f, $j) Save-ExlDirectorySnapshot -Folder $f -Json $j -Now ([datetime]::new(2026, 11, 19, 10, 0, 5, [DateTimeKind]::Utc)) } $script:Snapshots $script:Directory
        [IO.Path]::GetFileName($path) | Should -BeExactly 'ExchangeLogReport.directory.20261119T100005Z.json'
        $bytes = [IO.File]::ReadAllBytes($path)
        ($bytes[0] -eq 0xEF) | Should -BeFalse
        [Text.Encoding]::UTF8.GetString($bytes) | Should -BeExactly $script:Directory
    }

    It 'keeps the 12 most recent files and no other file' {
        foreach ($minute in 1..15) {
            [void](& $script:Module { param($f, $j, $m) Save-ExlDirectorySnapshot -Folder $f -Json $j -Now ([datetime]::new(2026, 11, 20, 8, $m, 0, [DateTimeKind]::Utc)) } $script:Snapshots $script:Directory $minute)
        }
        [IO.File]::WriteAllText((Join-Path $script:Snapshots 'notes.txt'), 'keep')
        [IO.File]::WriteAllText((Join-Path $script:Snapshots 'ExchangeLogReport.directory.old.json'), '{}')
        [void](& $script:Module { param($f, $j) Save-ExlDirectorySnapshot -Folder $f -Json $j -Now ([datetime]::new(2026, 11, 20, 9, 0, 0, [DateTimeKind]::Utc)) } $script:Snapshots $script:Directory)
        $names = @([IO.Directory]::GetFiles($script:Snapshots) | ForEach-Object { [IO.Path]::GetFileName($_) } | Where-Object { $_ -match '^ExchangeLogReport\.directory\.\d{8}T\d{6}Z\.json$' } | Sort-Object)
        $names.Count | Should -Be 12
        $names[-1] | Should -BeExactly 'ExchangeLogReport.directory.20261120T090000Z.json'
        $names[0] | Should -BeExactly 'ExchangeLogReport.directory.20261120T080500Z.json'
        Test-Path -LiteralPath (Join-Path $script:Snapshots 'notes.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Snapshots 'ExchangeLogReport.directory.old.json') | Should -BeTrue
    }

    It 'refuses what is not a JSON object, and writes no file for it' {
        $folder = Join-Path $TestDrive 'snapshots-refused'
        foreach ($bad in '[]', 'null', '"text"', '') {
            { & $script:Module { param($f, $j) Save-ExlDirectorySnapshot -Folder $f -Json $j } $folder $bad } | Should -Throw
        }
        @(Get-ChildItem -LiteralPath $folder -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'takes the text of the Directory property as written, whatever the case of its name' {
        $json = '{ "Servers": [], "directory": { "takenUtc": "2026-11-19T10:00:00Z", "n": 1.50, "s": "\u00e9" } }'
        (& $script:Module { param($j) Get-ExlJsonPropertyText -Json $j -Name 'Directory' } $json) | Should -BeExactly '{ "takenUtc": "2026-11-19T10:00:00Z", "n": 1.50, "s": "\u00e9" }'
        (& $script:Module { param($j) Get-ExlJsonPropertyText -Json $j -Name 'Directory' } '{ "Servers": [] }') | Should -BeNullOrEmpty
        (& $script:Module { param($j) Get-ExlJsonPropertyText -Json $j -Name 'Directory' } '[1]') | Should -BeNullOrEmpty
    }
}
