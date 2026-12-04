# Helpers of the configuration parity tests: a set of configuration files, a plain-text dump of what the module makes of each one (the settings object
# with the type of every value, the sources listed for each server, or the exact error), and the golden text kept in tests\fixtures\F3.
# Dot-source it after the module is imported. The dump holds no path of this computer: the package folder and the folder of the cases are tokens.

function New-ParityConfigText {
    param([string]$Servers = "@{ Name = 'EXCH01' }", [string]$Sources = '', [string]$Collection = '', [string]$Storage = '', [string]$Report = '', [string]$Logging = '', [string]$Extra = '')
    return @"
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
}

# The configuration files of the parity cases, written under $Directory. Returns (Name, Path) for each one.
function New-ParityCase {
    param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][string]$PackageRoot, [Parameter(Mandatory)][string]$FixtureRoot)
    $cases = [Collections.Generic.List[object]]::new()
    $write = {
        param([string]$Name, [string]$Text)
        $folder = Join-Path $Directory $Name
        [void][IO.Directory]::CreateDirectory($folder)
        $path = Join-Path $folder 'ExchangeLogReport.config.psd1'
        [IO.File]::WriteAllText($path, $Text.Replace('{DIR}', $folder), [Text.UTF8Encoding]::new($false))
        $cases.Add([pscustomobject]@{ Name = $Name; Path = $path; Folder = $folder })
        return $folder
    }
    $cases.Add([pscustomobject]@{ Name = 'delivered'; Path = (Join-Path $PackageRoot 'config\ExchangeLogReport.config.psd1'); Folder = $null })
    $cases.Add([pscustomobject]@{ Name = 'released-3.1.0'; Path = (Join-Path $FixtureRoot 'F3\Configuration.3.1.0.psd1'); Folder = $null })
    $cases.Add([pscustomobject]@{ Name = 'missing-file'; Path = (Join-Path $Directory 'nothing\ExchangeLogReport.config.psd1'); Folder = $null })

    [void](& $write 'minimal' (New-ParityConfigText))
    [void](& $write 'inverted-sources' (New-ParityConfigText -Servers "@{ Name = 'EXCH01' }; @{ Name = 'exch02'; Role = 'mailbox' }" -Sources @'

        HttpProxy = $false; IisFrontEnd = $false; SmtpReceive = $false; SmtpSend = $false; MessageTracking = $false
        TransportRoles = @('Hub'); IisSite = 'W3SVC3'; MapiBackEnd = $false; EasBackEnd = $false; IisBackEndSite = 'W3SVC4'
        PopImap = $true; QueueLog = $false; ConnectivityLog = $false; PerformanceLog = $true; EwsBackEnd = 'never'
'@))
    [void](& $write 'edge-and-paths' (New-ParityConfigText -Servers @'

        @{ Name = 'EDGE01'; Role = 'edge'; EdgeReceivePath = 'E:\Edge\In\'; EdgeSendPath = 'E:\Edge\Out'; ConnectivityLogPath = 'E:\Edge\Conn' }
        @{ Name = 'EXCH05'; ExchangePath = 'D:\Exchange'; LoggingPath = 'L:\Logging'; HubReceivePath = 'H:\In' }
'@ -Sources 'PerformanceLog = $true; EwsBackEnd = ''Auto'''))
    [void](& $write 'sources-case' (New-ParityConfigText -Sources "TransportRoles = @('hub'); EwsBackEnd = 'AUTO'"))
    [void](& $write 'every-block' (New-ParityConfigText -Servers "@{ Name = 'EXCH01' }; @{ Name = 'EXCH02.contoso.test' }" -Sources 'PopImap = $true' -Collection @'

        BackfillDays = 30; RecoveryWindowMinutes = 45; SmtpSessionIdleMinutes = 20; FullDetailUsers = @('alice@contoso.test', '')
        StoreAllRequests = $true; SessionIdleMinutes = 60; SlowRequestMs = 8000; SessionDetailRequests = 10; MaxSessionSteps = 20
        StaleSourceHours = 12; Parallelism = 4; MaxFilesPerServer = 2; DeferRollups = 'auto'; ResolveSids = $false
        EvidenceRescanMBPerRun = 1024; InternalDomains = @('contoso.test', '@fabrikam.test'); InternalConnectors = @('^Inbound')
        SmtpConnectionCounts = $false; TlsDetail = $false; TrackingCustomData = $false; EwsEvidenceMBPerRun = 256; MessageExpiryHours = 24; DiscoverMaxAgeDays = 7
'@ -Storage @'

        DatabasePath = '.\db\x.sqlite'; RetentionDays = 90; DetailRetentionDays = 30; QueueDetailRetentionDays = 20; QueueRetentionDays = 200
        MinFreeSpaceMB = 2048; FreeSpaceAction = 'stop'; TempFolder = '.\tmp'
'@ -Report @'

        DefaultRange = 'Last30Days'; DefaultType = 'Detailed'; TimeZone = 'UTC'; OutputPath = 'R:\reports'; FilePrefix = 'Logs'; Formats = @('Html')
        IncludeRoutingDetails = $false; IncludeSessionDetails = $false; CsvDelimiter = ','; HtmlLayout = 'folder'; SingleFileMaxMB = 50; MaxHtmlRows = 5000
        ScratchFolder = '.\scratch'; MemoryBudgetMB = 256; Parallelism = 2; RetentionDays = 30; MaxDataAgeMinutes = 120; Title = 'Parity'
        Devices = $false; Queues = $false; Summary = $false; HowToRead = 'closed'
        MailStatistics = @{ Enabled = $false; TopDomains = 5; MinDomainMessages = 2; MaxDomains = 500; TopAddresses = $true }
        Anonymise = @{ KeyFile = '.\k.key'; ExternalDomains = 'keep'; KeyMode = 'file'; Ipv4Bits = 16; Ipv6Bits = 32 }
'@ -Logging 'EventLog = $true; Path = ''.\log2''; RetentionDays = 30' -Extra @'

    Mail = @{
        Enabled = $true; SmtpServer = 'smtp.contoso.test'; Port = 587; Encryption = 'starttls'; Authentication = 'anonymous'; MinimumTls = 'tls12'
        AllowedRecipientDomains = @('contoso.test', '@fabrikam.test'); From = 'elr@contoso.test'; FromName = 'ELR'
        To = @('team@contoso.test', ' boss@contoso.test '); Cc = @('cc@contoso.test'); Bcc = @(); Subject = 'S'; Attach = 'zip'; MaxAttachmentMB = 10; TimeoutSeconds = 30
        CertificateThumbprint = 'aa bb cc dd ee ff 00 11 22 33 44 55 66 77 88 99 aa bb cc dd'; CheckRevocation = $true
    }
    Security = @{ RequireProtectedFolder = $true; DataFolderProtection = 'warn'; DataFolderNoticeDays = 3; DataFolderAccounts = @(' BUILTIN\Administrators ', ''); ProtectReports = $true; PortalBrowser = 'asis'; IntegrityLedger = $false; IntegrityKeyScope = 'user' }
    Health = @{ Tasks = @{ Check = $false; Names = @('One', ' Two '); MissedRunHours = 5 } }
'@))
    $identity = & $write 'identity-map' (New-ParityConfigText -Collection "IdentityMapFile = '{DIR}\map.psd1'")
    [IO.File]::WriteAllText((Join-Path $identity 'map.psd1'), "@{ 'S-1-5-21-1-2-3-1001' = ' CONTOSO\alice '; 'S-1-5-21-1-2-3-1002' = 'CONTOSO\bob' }", [Text.UTF8Encoding]::new($false))
    $discovered = & $write 'discovered' (New-ParityConfigText -Servers "@{ Name = 'EXCH01.contoso.test' }; @{ Name = 'EXCH09' }; @{ Name = '10.0.0.5' }; @{ Name = 'edge01' }")
    [IO.File]::WriteAllText((Join-Path $discovered 'ExchangeLogReport.paths.psd1'), @'
@{
    Discovered = '2026-01-01T00:00:00Z'; By = 'CONTOSO\admin'; Via = 'Remote'; Collector = 'COLLECT01'
    Servers = @{
        'EXCH01' = @{ ExchangePath = 'E:\Exchange'; HttpProxyPath = 'E:\Logs\HttpProxy'; Role = 'Mailbox' }
        'EDGE01' = @{ Role = 'Edge'; TransportLogPath = 'F:\Transport' }
        'EXCH02' = @{ ExchangePath = 'E:\Exchange' }
    }
}
'@, [Text.UTF8Encoding]::new($false))

    [void](& $write 'error-not-data' "@{ Servers = @(@{ Name = 'EXCH01' }); Sources = `$notAllowed }")
    [void](& $write 'error-sections' "@{ Servers = @(@{ Name = 'EXCH01' }); Noise = @{}; Sources = 'text' }")
    [void](& $write 'error-no-servers' (New-ParityConfigText -Servers ''))
    [void](& $write 'error-many' (New-ParityConfigText -Servers @'

        @{ Name = 'EXCH01'; Bogus = 1; Role = 'Hub' }
        @{ Role = 'Mailbox' }
        'text'
        @{ Name = 'exch01' }
        @{ Name = '\\EXCH03\c$' }
'@ -Sources "HttpProxy = 'yes'; TransportRoles = @('Hub', 'Bad'); EwsBackEnd = 'Sometimes'; PopImap = 1" -Collection "BackfillDays = 0; DeferRollups = 'Maybe'; InternalDomains = @('bad domain'); LongRunningPatterns = @('(')" -Storage "RetentionDays = 5; DetailRetentionDays = 10; QueueRetentionDays = 5; QueueDetailRetentionDays = 9; FreeSpaceAction = 'x'" -Report "DefaultRange = 'Never'; DefaultType = 'Full'; Formats = @('Pdf'); CsvDelimiter = '#'; MaxHtmlRows = 10; FilePrefix = 'a?b'; TimeZone = 'Nowhere Standard Time'; MailStatistics = @{ Bad = 1 }; Anonymise = @{ Ipv4Bits = 4 }" -Logging "RetentionDays = 0" -Extra @'

    Mail = @{ Enabled = $true; Port = 99999; Encryption = 'Rot13'; Authentication = 'Basic'; Surprise = 1; To = @('not an address') }
    Security = @{ DataFolderProtection = 'Maybe'; Unknown = 1 }
    Health = @{ Tasks = @{ Names = @('a:b') }; Other = 1 }
'@))
    [void](& $write 'error-blocks' (New-ParityConfigText -Extra "Mail = 'x'; Security = 1; Health = @{ Tasks = 'x' }"))
    [void](& $write 'error-identity-map' (New-ParityConfigText -Collection "IdentityMapFile = '.\absent.psd1'"))
    $badMap = & $write 'error-identity-entries' (New-ParityConfigText -Collection "IdentityMapFile = '{DIR}\map.psd1'")
    [IO.File]::WriteAllText((Join-Path $badMap 'map.psd1'), "@{ 'not-a-sid' = 'x'; 'S-1-5-21-1-2-3-1001' = 'S-1-5-21-1-2-3-1002'; 'S-1-5-21-1-2-3-1003' = 5 }", [Text.UTF8Encoding]::new($false))
    $badPaths = & $write 'error-paths-file' (New-ParityConfigText -Servers "@{ Name = 'EXCH01' }")
    [IO.File]::WriteAllText((Join-Path $badPaths 'ExchangeLogReport.paths.psd1'), '@{ Servers = $broken }', [Text.UTF8Encoding]::new($false))
    return $cases.ToArray()
}

# The lines that describe a value: the path of each value, its type and its text, keys of an ordered block in their order and keys of a plain hashtable sorted.
function ConvertTo-ParityText {
    param([string]$Text, [Parameter(Mandatory)][hashtable]$Token)
    foreach ($pair in $Token.GetEnumerator() | Sort-Object { $_.Key.Length } -Descending) { $Text = $Text.Replace($pair.Key, $pair.Value) }
    return ($Text -replace "`r", '\r' -replace "`n", '\n')
}

function ConvertTo-ParityLine {
    param($Value, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][hashtable]$Token)
    if ($null -eq $Value) { return "$Name = `$null" }
    if ($Value -is [string]) { return "$Name = [String] $(ConvertTo-ParityText $Value $Token)" }
    if ($Value -is [TimeZoneInfo]) { return "$Name = [TimeZoneInfo] $($Value.Id)" }
    if ($Value -is [Collections.IDictionary]) {
        $keys = @(if ($Value -is [Collections.Specialized.OrderedDictionary]) { $Value.Keys } else { $Value.Keys | Sort-Object { [string]$_ } })
        $type = if ($Value -is [Collections.Specialized.OrderedDictionary]) { 'ordered' } else { 'hashtable' }
        "$Name = {$type, $($keys.Count) keys: $(($keys | ForEach-Object { [string]$_ }) -join ',')}"
        foreach ($k in $keys) { ConvertTo-ParityLine -Value $Value[$k] -Name "$Name.$k" -Token $Token }
        return
    }
    if ($Value -is [pscustomobject]) {
        $names = @($Value.PSObject.Properties.Name)
        "$Name = {object, $($names.Count) properties: $($names -join ',')}"
        foreach ($p in $names) { ConvertTo-ParityLine -Value $Value.$p -Name "$Name.$p" -Token $Token }
        return
    }
    if ($Value -is [array]) {
        "$Name = [$($Value.GetType().Name)] count $($Value.Count)"
        for ($i = 0; $i -lt $Value.Count; $i++) { ConvertTo-ParityLine -Value $Value[$i] -Name "$Name[$i]" -Token $Token }
        return
    }
    $display = if ($Value -is [IFormattable]) { $Value.ToString($null, [Globalization.CultureInfo]::InvariantCulture) } else { [string]$Value }
    return "$Name = [$($Value.GetType().Name)] $(ConvertTo-ParityText $display $Token)"
}

# What the module makes of one case: the settings and the sources of each server, or the message of the error. Returns the lines.
function Get-ParityLine {
    param([Parameter(Mandatory)]$Case, [Parameter(Mandatory)][string]$PackageRoot, [Parameter(Mandatory)][string]$Directory, [scriptblock]$Load)
    $token = @{ $PackageRoot.TrimEnd('\') = '<root>'; $Directory.TrimEnd('\') = '<cases>'; (Split-Path $PackageRoot -Parent).TrimEnd('\') = '<tree>' }
    $lines = [Collections.Generic.List[string]]::new()
    try {
        $settings = if ($Load) { & $Load $Case } else { Import-ExlConfiguration -Path $Case.Path -Root $PackageRoot }
    }
    catch {
        $lines.Add('ERROR')
        # The text of the PowerShell parser depends on the language of the computer.
        $message = $_.Exception.Message -replace '(?<=(?:is not valid PowerShell data|The paths file written by -Mode Discover is not valid) \([^)]*\): ).*?(?=\.?\.? Run -Mode Discover again\.|$)', '<parser message>'
        foreach ($l in ($message -split "\r?\n")) { $lines.Add('  ' + (ConvertTo-ParityText $l $token)) }
        return $lines.ToArray()
    }
    foreach ($l in ConvertTo-ParityLine -Value $settings -Name 'Settings' -Token $token) { $lines.Add($l) }
    foreach ($server in $settings.Servers) {
        $i = 0
        foreach ($s in @(Get-ExlSources $server $settings)) {
            foreach ($l in ConvertTo-ParityLine -Value $s -Name "Sources($($server.Name))[$i]" -Token $token) { $lines.Add($l) }
            $i++
        }
    }
    return $lines.ToArray()
}

function Get-ParityGolden {
    param([Parameter(Mandatory)][string]$Path)
    $golden = [ordered]@{}
    $name = $null
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if ($line.StartsWith('## ')) { $name = $line.Substring(3); $golden[$name] = [Collections.Generic.List[string]]::new() }
        elseif ($null -ne $name) { $golden[$name].Add($line) }
    }
    return $golden
}
