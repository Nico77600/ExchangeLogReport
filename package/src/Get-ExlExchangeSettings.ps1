#Requires -Version 5.1
<#
.SYNOPSIS
    Exchange Log Report - reads the log settings of the Exchange organisation (internal helper).

.DESCRIPTION
    Run by Invoke-ExchangeLogReport.ps1 -Mode Discover in Windows PowerShell 5.1 (powershell.exe):
    the Exchange management cmdlets are supported in Windows PowerShell only. Not meant to be run
    directly.

    Only read-only Get-* cmdlets are used (View-Only Organization Management is enough); nothing
    is changed in Exchange.
      - On an Exchange server, without -ConnectTo: the Exchange Management Shell of the server
        (RemoteExchange.ps1 + Connect-ExchangeServer -Auto, as its Start menu shortcut).
      - On an Edge Transport server, without -ConnectTo: its local Exchange Management Shell
        (snap-in Microsoft.Exchange.Management.PowerShell.E2010, as bin\Exchange.ps1; no RBAC on an
        Edge, a local administrator or SYSTEM is enough). Only this server is returned, with
        Role = 'Edge': its SMTP protocol log folders (Edge) and message tracking.
      - Elsewhere, or with -ConnectTo: Exchange remote PowerShell (http://<server>/PowerShell/,
        Kerberos), on the first server of -ConnectTo that answers.

    The result (one entry per mailbox server, paths as Exchange returns them, and the names of the
    subscribed Edge Transport servers) is written as JSON to -OutFile. From an Exchange server or
    through remote PowerShell the result also has a Directory property: the transport rules, the
    Send connectors and the Edge Transport servers of the organisation (identifier, name and the
    few settings that qualify a next hop), and DirectoryWarnings, one line per cmdlet that could not
    be read. A kind of object that could not be read is absent from Directory (an empty list means
    that none exists). Errors are written to the error stream and the exit code is 1.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.2.0
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutFile,
    [string]$ConnectTo,       # comma-separated server names (FQDN or short names)
    [string]$CredentialFile   # Export-Clixml of a PSCredential (DPAPI: same account, same computer)
)

$ErrorActionPreference = 'Stop'
$WarningPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false

function Get-Prop($Object, [string]$Name) {
    # Property of a (deserialized) object, $null when it does not exist.
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

function Get-PathText($Value) {
    # Exchange paths are LocalLongFullPath objects; through remote PowerShell they arrive as strings or objects with PathName.
    if ($null -eq $Value) { return $null }
    $text = if ($Value -is [string]) { $Value } elseif (Get-Prop $Value 'PathName') { [string](Get-Prop $Value 'PathName') } else { "$Value" }
    $text = $text.Trim()
    if ($text) { return $text }
    return $null
}

function Get-Leaf($Value) {
    # Last part of an AD object name (contoso.com/Configuration/Sites/Paris -> PARIS).
    if ($null -eq $Value) { return $null }
    $text = if (Get-Prop $Value 'Name') { [string](Get-Prop $Value 'Name') } else { [string]$Value }
    return $text.Split([char[]]@('/', '\'))[-1].ToUpperInvariant()
}

function Get-VersionText($Value) {
    # AdminDisplayVersion "Version 15.2 (Build 2562.17)" -> "15.2.2562.17".
    $text = "$Value".Trim()
    if ($text -match '^Version (\d+\.\d+) \(Build (\d+)\.(\d+)\)$') { return '{0}.{1}.{2}' -f $Matches[1], $Matches[2], $Matches[3] }
    return $text
}

function Get-ErrorId($Record) {
    # The error id and the exception type: names that do not depend on the language of Windows.
    return ('{0} {1}' -f $Record.FullyQualifiedErrorId, $Record.Exception.GetType().FullName)
}

function Get-GuidText($Value) {
    # A GUID as lower-case text in the 'D' format; other identifiers are trimmed and lower-cased. $null when empty.
    if ($null -eq $Value) { return $null }
    $text = "$Value".Trim()
    if (-not $text) { return $null }
    $parsed = [guid]::Empty
    if ([guid]::TryParse($text, [ref]$parsed)) { return $parsed.ToString('D') }
    return $text.ToLowerInvariant()
}

function Get-ObjectGuid($Object) {
    # Identifier of an Exchange configuration object: its Guid, else the ObjectGuid of its Identity.
    foreach ($candidate in @((Get-Prop $Object 'Guid'), (Get-Prop $Object 'ObjectGuid'), (Get-Prop (Get-Prop $Object 'Identity') 'ObjectGuid'))) {
        $text = Get-GuidText $candidate
        if ($text) { return $text }
    }
    return $null
}

function Get-TextList($Values, [switch]$Lower, [switch]$Upper, [switch]$Leaf) {
    # A list of strings: trimmed, without empty entries or duplicates (any case), in ordinal order of their upper-case form.
    $items = [Collections.Generic.List[string]]::new()
    foreach ($v in @($Values)) {
        if ($null -eq $v) { continue }
        $text = if ($Leaf) { [string](Get-Leaf $v) } else { "$v".Trim() }
        if (-not $text.Trim()) { continue }
        $text = $text.Trim()
        if ($Lower) { $text = $text.ToLowerInvariant() } elseif ($Upper) { $text = $text.ToUpperInvariant() }
        $items.Add($text)
    }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $unique = [Collections.Generic.List[string]]::new()
    foreach ($t in $items) { if ($seen.Add($t)) { $unique.Add($t) } }
    $keys = [string[]]@($unique | ForEach-Object { $_.ToUpperInvariant() })
    $values = $unique.ToArray()
    [Array]::Sort([Array]$keys, [Array]$values, [Collections.IComparer][StringComparer]::Ordinal)
    return $values
}

function Sort-Ordinal($Items, [scriptblock]$Key) {
    # The items in ordinal order of the text returned by $Key (stable across cultures, so that two snapshots of the same directory are identical).
    $list = @($Items)
    if ($list.Count -lt 2) { return $list }
    $keys = [string[]]@($list | ForEach-Object { [string](& $Key $_) })
    $copy = $list.Clone()
    [Array]::Sort([Array]$keys, [Array]$copy, [Collections.IComparer][StringComparer]::Ordinal)
    return $copy
}

function Read-DirectoryCmdlet([string]$Command, [scriptblock]$Script) {
    # Runs one read-only cmdlet. A cmdlet that is missing or refused is recorded by its error id (never by its message): Read is $false.
    $outcome = [ordered]@{ Read = $false; Items = @(); ErrorId = $null }
    if (-not (Get-Command $Command -ErrorAction SilentlyContinue)) { $outcome.ErrorId = 'CommandNotFoundException'; return [pscustomobject]$outcome }
    try { $outcome.Items = @(& $Script); $outcome.Read = $true }
    catch { $outcome.ErrorId = Get-ErrorId $_ }
    return [pscustomobject]$outcome
}

function Resolve-HostAddresses([string]$Name) {
    # IP addresses of a host name, as text, sorted; an empty list when the name does not resolve.
    $addresses = [Collections.Generic.List[string]]::new()
    foreach ($a in [Net.Dns]::GetHostAddresses($Name)) { $addresses.Add($a.IPAddressToString.ToLowerInvariant()) }
    return Get-TextList $addresses
}

function Get-DirectoryRecord {
    # The directory objects of the organisation: transport rules, Send connectors and Edge Transport servers, as the Directory property of the result.
    # A kind that could not be read is left out of Directory and explained in Warnings; the caller never fails because of it.
    param(
        [object[]]$ExchangeServers = @(),
        [object[]]$SendConnectors,
        [string]$Account,
        [string]$Via,
        [datetime]$NowUtc = [datetime]::UtcNow
    )
    $warnings = [Collections.Generic.List[string]]::new()
    $directory = [ordered]@{
        schema   = 1
        takenUtc = $NowUtc.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
        by       = $Account
        via      = $Via
    }
    $skip = {
        param([string]$Command, [string]$What, $Outcome)
        $warnings.Add(('Directory: {0} could not be read ({1}): {2} not recorded.' -f $Command, $Outcome.ErrorId, $What))
    }
    $withoutId = {
        param([string]$What, [int]$Count)
        if ($Count) { $warnings.Add(('Directory: {0} {1} without an identifier not recorded.' -f $Count, $What)) }
    }

    # ---- transport rules ----
    $read = Read-DirectoryCmdlet 'Get-TransportRule' { Get-TransportRule }
    if ($read.Read) {
        $rules = [Collections.Generic.List[object]]::new(); $seen = @{}; $missing = 0
        foreach ($r in $read.Items) {
            $guid = Get-ObjectGuid $r
            if (-not $guid) { $missing++; continue }
            if ($seen.ContainsKey($guid)) { continue }
            $seen[$guid] = $true
            $priority = $null
            $priorityValue = Get-Prop $r 'Priority'
            $parsed = 0
            if ($null -ne $priorityValue -and [int]::TryParse("$priorityValue", [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { $priority = $parsed }
            $rules.Add([ordered]@{
                    guid     = $guid
                    name     = [string](Get-Prop $r 'Name')
                    state    = "$(Get-Prop $r 'State')"
                    mode     = "$(Get-Prop $r 'Mode')"
                    priority = $priority
                })
        }
        & $withoutId 'transport rule(s)' $missing
        $directory.transportRules = @(Sort-Ordinal $rules.ToArray() { param($i) '{0:D10}|{1}' -f $(if ($null -eq $i.priority) { [int]::MaxValue } else { [Math]::Max(0, $i.priority) }), $i.guid })
    }
    else { & $skip 'Get-TransportRule' 'the transport rules are' $read }

    # ---- Send connectors (already read by the caller when it passes them) ----
    $connectorItems = $null
    if ($PSBoundParameters.ContainsKey('SendConnectors')) { $connectorItems = @($SendConnectors) }
    else {
        $read = Read-DirectoryCmdlet 'Get-SendConnector' { Get-SendConnector }
        if ($read.Read) { $connectorItems = @($read.Items) } else { & $skip 'Get-SendConnector' 'the Send connectors are' $read }
    }
    if ($null -ne $connectorItems) {
        $connectors = [Collections.Generic.List[object]]::new(); $seen = @{}; $missing = 0
        foreach ($c in $connectorItems) {
            if ($null -eq $c) { continue }
            $guid = Get-ObjectGuid $c
            if (-not $guid) { $missing++; continue }
            if ($seen.ContainsKey($guid)) { continue }
            $seen[$guid] = $true
            $connectors.Add([ordered]@{
                    guid          = $guid
                    name          = [string](Get-Prop $c 'Name')
                    enabled       = (Get-Prop $c 'Enabled') -ne $false
                    dnsRouting    = (Get-Prop $c 'DNSRoutingEnabled') -eq $true
                    smartHosts    = @(Get-TextList (Get-Prop $c 'SmartHosts') -Lower)
                    addressSpaces = @(Get-TextList (Get-Prop $c 'AddressSpaces'))
                    sourceServers = @(Get-TextList (Get-Prop $c 'SourceTransportServers') -Leaf)
                })
        }
        & $withoutId 'Send connector(s)' $missing
        $directory.sendConnectors = @(Sort-Ordinal $connectors.ToArray() { param($i) '{0}{1}{2}' -f $i.name.ToUpperInvariant(), [char]1, $i.guid })
    }

    # ---- Edge Transport servers: the subscribed ones are Exchange servers of the organisation; the subscriptions complete them ----
    $edges = @{}
    $addEdge = {
        param([string]$Name, [string]$Fqdn, $Site)
        $key = $Name.Trim().ToUpperInvariant()
        if (-not $key) { return }
        if (-not $edges.ContainsKey($key)) { $edges[$key] = [ordered]@{ name = $key; fqdn = ''; site = '' } }
        $entry = $edges[$key]
        if ($Fqdn -and -not $entry.fqdn) { $entry.fqdn = $Fqdn.Trim().ToLowerInvariant() }
        if ($Site -and -not $entry.site) { $entry.site = [string](Get-Leaf $Site) }
    }
    foreach ($x in @($ExchangeServers)) {
        if ((Get-Prop $x 'IsEdgeServer') -ne $true) { continue }
        $fqdn = [string](Get-Prop $x 'Fqdn')
        & $addEdge ([string](Get-Prop $x 'Name')) $fqdn (Get-Prop $x 'Site')
    }
    $read = Read-DirectoryCmdlet 'Get-EdgeSubscription' { Get-EdgeSubscription }
    if ($read.Read) {
        foreach ($s in $read.Items) {
            $name = [string](Get-Prop $s 'Name')
            if (-not $name) { $name = [string](Get-Leaf (Get-Prop $s 'Identity')) }
            $fqdn = if ($name.Contains('.')) { $name } else { '' }
            $short = if ($name.Contains('.')) { $name.Split('.')[0] } else { $name }
            & $addEdge $short $fqdn (Get-Prop $s 'Site')
        }
    }
    else { & $skip 'Get-EdgeSubscription' 'the Edge subscriptions are' $read }
    $edgeList = [Collections.Generic.List[object]]::new()
    foreach ($entry in $edges.Values) {
        $addresses = @()
        $target = if ($entry.fqdn) { $entry.fqdn } else { $entry.name }
        try { $addresses = @(Resolve-HostAddresses $target) }
        catch { $warnings.Add(('Directory: the addresses of Edge Transport server {0} could not be resolved ({1}).' -f $entry.name, (Get-ErrorId $_))) }
        $edgeList.Add([ordered]@{ name = $entry.name; fqdn = $entry.fqdn; addresses = @($addresses); site = $entry.site })
    }
    $directory.edgeServers = @(Sort-Ordinal $edgeList.ToArray() { param($i) $i.name })

    return [pscustomobject]@{ Directory = $directory; Warnings = @($warnings) }
}

$session = $null
$exitCode = 0
$failureId = $null
try {
    if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'This helper must run in Windows PowerShell 5.1 (powershell.exe).' }
    $credential = $null
    if ($CredentialFile) { $credential = Import-Clixml -LiteralPath $CredentialFile }
    $candidates = @(if ($ConnectTo) { $ConnectTo.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ } })
    $install = $env:ExchangeInstallPath
    $commands = 'Get-ExchangeServer', 'Get-TransportService', 'Get-FrontEndTransportService', 'Get-MailboxTransportService', 'Get-ImapSettings', 'Get-PopSettings', 'Get-ReceiveConnector', 'Get-SendConnector'
    $directoryCommands = 'Get-TransportRule', 'Get-EdgeSubscription'
    $edge =-not $candidates.Count -and -not $credential -and (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\ExchangeServer\v15\EdgeTransportRole')

    if ($edge) {
        # ---- Edge Transport server: local Exchange Management Shell (no remote PowerShell, no RBAC) ----
        $method = 'Exchange Management Shell (Edge Transport)'
        try { Add-PSSnapin Microsoft.Exchange.Management.PowerShell.E2010 -ErrorAction Stop }
        catch { $failureId = Get-ErrorId $_; throw ("The Exchange Management Shell of the Edge Transport server {0} could not be loaded as {1} (Add-PSSnapin Microsoft.Exchange.Management.PowerShell.E2010): the account must be a local administrator of the server. {2}" -f $env:COMPUTERNAME, [Security.Principal.WindowsIdentity]::GetCurrent().Name, $_.Exception.Message.Trim()) }
        $via = $env:COMPUTERNAME
    } elseif (-not $candidates.Count -and -not $credential -and $install -and (Test-Path -LiteralPath (Join-Path $install 'bin\RemoteExchange.ps1'))) {
        # ---- Exchange Management Shell of this server ----
        $method = 'Exchange Management Shell'
        . (Join-Path $install 'bin\RemoteExchange.ps1') *> $null
        $reason = $null
        try { Connect-ExchangeServer -Auto -ClientApplication:ManagementShell *> $null } catch { $reason = $_.Exception.Message.Trim(); $failureId = Get-ErrorId $_ }
        if (-not (Get-Command Get-ExchangeServer -ErrorAction SilentlyContinue)) {
            throw ("The Exchange Management Shell of {0} could not connect as {1} (Connect-ExchangeServer -Auto). The account needs View-Only Organization Management (or above).{2}" -f $env:COMPUTERNAME, [Security.Principal.WindowsIdentity]::GetCurrent().Name, $(if ($reason) { ' ' + $reason } else { '' }))
        }
        $via = @(Get-PSSession | Where-Object { $_.ConfigurationName -eq 'Microsoft.Exchange' } | ForEach-Object ComputerName | Select-Object -First 1)
        $via = if ($via.Count) { [string]$via[0] } else { $env:COMPUTERNAME }
    } else {
        # ---- Exchange remote PowerShell (Kerberos) ----
        $method = 'Exchange remote PowerShell (Kerberos)'
        if (-not $candidates.Count) { throw 'No Exchange server to connect to: use -ConnectTo.' }
        $failures = @()
        foreach ($c in $candidates) {
            $p = @{ ConfigurationName = 'Microsoft.Exchange'; ConnectionUri = "http://$c/PowerShell/"; Authentication = 'Kerberos'; ErrorAction = 'Stop' }
            if ($credential) { $p.Credential = $credential }
            try { $session = New-PSSession @p; $via = $c; break }
            catch { $failures += ('{0}: {1}' -f $c, $_.Exception.Message.Trim()) }
        }
        if (-not $session) {
            throw ("Exchange remote PowerShell could not be opened (http://<server>/PowerShell/, Kerberos). Check the server name, HTTP (port 80) to the server, and that the account is a member of View-Only Organization Management (or above).`n" + ($failures -join "`n"))
        }
        Import-PSSession -Session $session -CommandName $commands -DisableNameChecking -AllowClobber *> $null
        # The directory cmdlets are optional: one the account may not run is reported by Get-DirectoryRecord, it never stops the discovery.
        foreach ($optional in $directoryCommands) {
            try { Import-PSSession -Session $session -CommandName $optional -DisableNameChecking -AllowClobber *> $null } catch { $null = $_ }
        }
    }

    # ---- organisation-wide settings ----
    $all = @(Get-ExchangeServer)
    $index = {
        param($Items)
        $h = @{}
        foreach ($i in @($Items)) { $h[([string](Get-Prop $i 'Name')).ToUpperInvariant()] = $i }
        $h
    }
    $servers = @()
    $edgeServers = @()

    if ($edge) {
        # ---- this Edge Transport server only (the mailbox servers seen here are copies made by EdgeSync) ----
        $name = $env:COMPUTERNAME.ToUpperInvariant()
        $x = @($all | Where-Object { ([string](Get-Prop $_ 'Name')).ToUpperInvariant() -eq $name }) | Select-Object -First 1
        $transport = @(Get-TransportService | Where-Object { ([string](Get-Prop $_ 'Name')).ToUpperInvariant() -eq $name }) | Select-Object -First 1
        if (-not $transport) { throw "Get-TransportService returned no transport service for $name." }
        # Receive connectors of this server; every send connector of an Edge is used by it (EdgeSync copies only those of its subscription).
        $off = @()
        foreach ($c in @(Get-ReceiveConnector)) {
            if ((Get-Leaf (Get-Prop $c 'Server')) -eq $name -and "$(Get-Prop $c 'ProtocolLoggingLevel')" -eq 'None') { $off += "receive connector '$(Get-Prop $c 'Name')'" }
        }
        foreach ($c in @(Get-SendConnector)) {
            if ("$(Get-Prop $c 'ProtocolLoggingLevel')" -eq 'None') { $off += "send connector '$(Get-Prop $c 'Name')'" }
        }
        $servers += New-Object PSObject -Property ([ordered]@{
                Name                   = $name
                Role                   = 'Edge'
                Version                = Get-VersionText (Get-Prop $x 'AdminDisplayVersion')
                Site                   = Get-Leaf (Get-Prop $x 'Site')
                InstallPath            = $(if ($install) { $install.TrimEnd('\') } else { $null })
                EdgeReceivePath        = Get-PathText (Get-Prop $transport 'ReceiveProtocolLogPath')
                EdgeSendPath           = Get-PathText (Get-Prop $transport 'SendProtocolLogPath')
                MessageTrackingPath    = Get-PathText (Get-Prop $transport 'MessageTrackingLogPath')
                MessageTrackingEnabled = (Get-Prop $transport 'MessageTrackingLogEnabled') -ne $false
                QueueLogPath           = Get-PathText (Get-Prop $transport 'QueueLogPath')
                ConnectivityLogPath    = Get-PathText (Get-Prop $transport 'ConnectivityLogPath')
                LoggingOff             = @($off)
                Warnings               = @()
            })
    }
    else {
        $hub = & $index (Get-TransportService)
        $frontEnd = & $index (Get-FrontEndTransportService)
        $mailbox = & $index (Get-MailboxTransportService)
        $receive = @(Get-ReceiveConnector)
        $send = @(Get-SendConnector)

        # ---- one entry per mailbox server ----
        foreach ($x in $all) {
            if ((Get-Prop $x 'IsEdgeServer') -eq $true) { $edgeServers += ([string]$x.Name).ToUpperInvariant(); continue }
            if (-not ((Get-Prop $x 'IsMailboxServer') -eq $true -or "$(Get-Prop $x 'ServerRole')" -match 'Mailbox')) { continue }
            $name = ([string]$x.Name).ToUpperInvariant()
            $warnings = @()
            $imap = $null; $pop = $null
            try { $imap = @(Get-ImapSettings -Server $name)[0] } catch { $warnings += "IMAP4 settings not read ($($_.Exception.Message.Trim()))." }
            try { $pop = @(Get-PopSettings -Server $name)[0] } catch { $warnings += "POP3 settings not read ($($_.Exception.Message.Trim()))." }

            # SMTP connectors of this server whose protocol logging is off.
            $off = @()
            foreach ($c in $receive) {
                if ((Get-Leaf (Get-Prop $c 'Server')) -eq $name -and "$(Get-Prop $c 'ProtocolLoggingLevel')" -eq 'None') { $off += "receive connector '$(Get-Prop $c 'Name')'" }
            }
            foreach ($c in $send) {
                $sources = @(Get-Prop $c 'SourceTransportServers' | ForEach-Object { Get-Leaf $_ })
                if ($sources -contains $name -and "$(Get-Prop $c 'ProtocolLoggingLevel')" -eq 'None') { $off += "send connector '$(Get-Prop $c 'Name')'" }
            }
            foreach ($check in @(@($hub[$name], 'IntraOrgConnectorProtocolLoggingLevel', 'Hub intra-organization connector'),
                    @($frontEnd[$name], 'IntraOrgConnectorProtocolLoggingLevel', 'FrontEnd intra-organization connector'),
                    @($mailbox[$name], 'MailboxDeliveryConnectorProtocolLoggingLevel', 'Mailbox delivery connector'),
                    @($mailbox[$name], 'MailboxSubmissionConnectorProtocolLoggingLevel', 'Mailbox submission connector'))) {
                if ("$(Get-Prop $check[0] $check[1])" -eq 'None') { $off += $check[2] }
            }

            $servers += New-Object PSObject -Property ([ordered]@{
                    Name                   = $name
                    Role                   = 'Mailbox'
                    Version                = Get-VersionText (Get-Prop $x 'AdminDisplayVersion')
                    Site                   = Get-Leaf (Get-Prop $x 'Site')
                    DataPath               = Get-PathText (Get-Prop $x 'DataPath')
                    ImapLogPath            = Get-PathText (Get-Prop $imap 'LogFileLocation')
                    ImapProtocolLog        = (Get-Prop $imap 'ProtocolLogEnabled') -eq $true
                    PopLogPath             = Get-PathText (Get-Prop $pop 'LogFileLocation')
                    PopProtocolLog         = (Get-Prop $pop 'ProtocolLogEnabled') -eq $true
                    FrontEndReceivePath    = Get-PathText (Get-Prop $frontEnd[$name] 'ReceiveProtocolLogPath')
                    FrontEndSendPath       = Get-PathText (Get-Prop $frontEnd[$name] 'SendProtocolLogPath')
                    HubReceivePath         = Get-PathText (Get-Prop $hub[$name] 'ReceiveProtocolLogPath')
                    HubSendPath            = Get-PathText (Get-Prop $hub[$name] 'SendProtocolLogPath')
                    MailboxReceivePath     = Get-PathText (Get-Prop $mailbox[$name] 'ReceiveProtocolLogPath')
                    MailboxSendPath        = Get-PathText (Get-Prop $mailbox[$name] 'SendProtocolLogPath')
                    MessageTrackingPath    = Get-PathText (Get-Prop $hub[$name] 'MessageTrackingLogPath')
                    MessageTrackingEnabled = (Get-Prop $hub[$name] 'MessageTrackingLogEnabled') -ne $false
                    QueueLogPath           = Get-PathText (Get-Prop $hub[$name] 'QueueLogPath')
                    ConnectivityLogPath    = Get-PathText (Get-Prop $hub[$name] 'ConnectivityLogPath')
                    LoggingOff             = @($off)
                    Warnings               = @($warnings)
                })
        }
    }

    $account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $resultProperties = [ordered]@{
        Method        = $method
        Via           = $via
        Account       = $account
        ExchangeCount = $all.Count
        Servers       = @($servers)
        EdgeServers   = @($edgeServers)
    }
    if (-not $edge) {
        # Rules, Send connectors and Edge servers of the organisation. Whatever goes wrong here is a warning, never a failure of the discovery.
        try {
            $record = Get-DirectoryRecord -ExchangeServers $all -SendConnectors $send -Account $account -Via ('{0} on {1}' -f $method, $via)
            $resultProperties.Directory = $record.Directory
            $resultProperties.DirectoryWarnings = @($record.Warnings)
        }
        catch { $resultProperties.DirectoryWarnings = @('Directory: the directory objects could not be recorded ({0}).' -f (Get-ErrorId $_)) }
    }
    $result = New-Object PSObject -Property $resultProperties
    [IO.File]::WriteAllText($OutFile, (ConvertTo-Json -InputObject $result -Depth 8), (New-Object Text.UTF8Encoding $false))
    if ($edge) { Write-Output ('{0} on {1}: Edge Transport server {2}.' -f $method, $via, $env:COMPUTERNAME.ToUpperInvariant()) }
    else { Write-Output ('{0} on {1}: {2} Exchange server(s), {3} mailbox server(s), {4} Edge Transport server(s).' -f $method, $via, $all.Count, $servers.Count, $edgeServers.Count) }
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    [Console]::Error.WriteLine('ErrorId: ' + $(if ($failureId) { $failureId } else { Get-ErrorId $_ }))
    $exitCode = 1
}
finally {
    if ($session) { Remove-PSSession -Session $session -ErrorAction SilentlyContinue }
    Get-PSSession -ErrorAction SilentlyContinue | Where-Object { $_.ConfigurationName -eq 'Microsoft.Exchange' } | Remove-PSSession -ErrorAction SilentlyContinue
}
exit $exitCode

# SIG # Begin signature block
# MIIolgYJKoZIhvcNAQcCoIIohzCCKIMCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCASFbxqoP5Kd1CF
# SDSnAwjqAU6IdmP/axCbIVSCaw0tL6CCIYYwggZyMIIEWqADAgECAghkM1HTxzif
# CDANBgkqhkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMx
# EDAOBgNVBAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8G
# A1UEAwwoU1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAe
# Fw0xNjA2MjQyMDQ0MzBaFw0zMTA2MjQyMDQ0MzBaMHgxCzAJBgNVBAYTAlVTMQ4w
# DAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENv
# cnAxNDAyBgNVBAMMK1NTTC5jb20gQ29kZSBTaWduaW5nIEludGVybWVkaWF0ZSBD
# QSBSU0EgUjEwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCfgxNzqrDG
# bSHL24t6h3TQcdyOl3Ka5LuINLTdgAPGL0WkdJq/Hg9Q6p5tePOf+lEmqT2d0bKU
# Vz77OYkbkStW72fL5gvjDjmMxjX0jD3dJekBrBdCfVgWQNz51ShEHZVkMGE6ZPKX
# 13NMfXsjAm3zdetVPW+qLcSvvnSsXf5qtvzqXHnpD0OctVIFD+8+sbGP0EmtpuNC
# GVQ/8y8Ooct8/hP5IznaJRy4PgBKOm8yMDdkHseudQfYVdIYyQ6KvKNc8HwKp4WB
# wg6vj5lc02AlvINaaRwlE81y9eucgJvcLGfE3ckJmNVz68Qho+Uyjj4vUpjGYDdk
# jLJvSlRyGMwnh/rNdaJjIUy1PWT9K6abVa8mTGC0uVz+q0O9rdATZlAfC9KJpv/X
# gAbxwxECMzNhF/dWH44vO2jnFfF3VkopngPawismYTJboFblSSmNNqf1x1KiVgMg
# Lzh4gL32Bq5BNMuURb2bx4kYHwu6/6muakCZE93vUN8BuvIE1tAx3zQ4XldbyDge
# VtSsSKbt//m4wTvtwiS+RGCnd83VPZhZtEPqqmB9zcLlL/Hr9dQg1Zc0bl0EawUR
# 0tOSjAknRO1PNTFGfnQZBWLsiePqI3CY5NEv1IoTGEaTZeVYc9NMPSd6Ij/D+KNV
# t/nmh4LsRR7Fbjp8sU65q2j3m2PVkUG8qQIDAQABo4H7MIH4MA8GA1UdEwEB/wQF
# MAMBAf8wHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKSle44gCUNplkwMAYIKwYBBQUH
# AQEEJDAiMCAGCCsGAQUFBzABhhRodHRwOi8vb2NzcHMuc3NsLmNvbTARBgNVHSAE
# CjAIMAYGBFUdIAAwEwYDVR0lBAwwCgYIKwYBBQUHAwMwOwYDVR0fBDQwMjAwoC6g
# LIYqaHR0cDovL2NybHMuc3NsLmNvbS9zc2wuY29tLXJzYS1Sb290Q0EuY3JsMB0G
# A1UdDgQWBBRUwv4QlQCTzWr158DX2bJLuI8M4zAOBgNVHQ8BAf8EBAMCAYYwDQYJ
# KoZIhvcNAQELBQADggIBAPUPJodwr5miyvXWyfCNZj05gtOII9iCv49UhCe204MH
# 154niU2EjlTRIO5gQ9tXQjzHsJX2vszqoz2OTwbGK1mGf+tzG8rlQCbgPW/M9r1x
# xs19DiBAOdYF0q+UCL9/wlG3K7V7gyHwY9rlnOFpLnUdTsthHvWlM98CnRXZ7WmT
# V7pGRS6AvGW+5xI+3kf/kJwQrfZWsqTU+tb8LryXIbN2g9KR+gZQ0bGAKID+260P
# Z+34fdzZcFt6umi1s0pmF4/n8OdX3Wn+vF7h1YyfE7uVmhX7eSuF1W0+Z0duGwdc
# +1RFDxYRLhHDsLy1bhwzV5Qe/kI0Ro4xUE7bM1eV+jjk5hLbq1guRbfZIsr0WkdJ
# LCjoT4xCPGRo6eZDrBmRqccTgl/8cQo3t51Qezxd96JSgjXktefTCm9r/o35pNfV
# HUvnfWII+NnXrJlJ27WEQRQu9i5gl1NLmv7xiHp0up516eDap8nMLDt7TAp4z5T3
# NmC2gzyKVMtODWgqlBF1JhTqIDfM63kXdlV4cW3iSTgzN9vkbFnHI2LmvM4uVEv9
# XgMqyN0eS3FE0HU+MWJliymm7STheh2ENH+kF3y0rH0/NVjLw78a3Z9UVm1F5VPz
# iIorMaPKPlDRADTsJwjDZ8Zc6Gi/zy4WZbg8Zv87spWrmo2dzJTw7XhQf+xkR6Od
# MIIGgjCCBGqgAwIBAgIQNsKwvXwbOuejs902y8l1aDANBgkqhkiG9w0BAQwFADCB
# iDELMAkGA1UEBhMCVVMxEzARBgNVBAgTCk5ldyBKZXJzZXkxFDASBgNVBAcTC0pl
# cnNleSBDaXR5MR4wHAYDVQQKExVUaGUgVVNFUlRSVVNUIE5ldHdvcmsxLjAsBgNV
# BAMTJVVTRVJUcnVzdCBSU0EgQ2VydGlmaWNhdGlvbiBBdXRob3JpdHkwHhcNMjEw
# MzIyMDAwMDAwWhcNMzgwMTE4MjM1OTU5WjBXMQswCQYDVQQGEwJHQjEYMBYGA1UE
# ChMPU2VjdGlnbyBMaW1pdGVkMS4wLAYDVQQDEyVTZWN0aWdvIFB1YmxpYyBUaW1l
# IFN0YW1waW5nIFJvb3QgUjQ2MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKC
# AgEAiJ3YuUVnnR3d6LkmgZpUVMB8SQWbzFoVD9mUEES0QUCBdxSZqdTkdizICFNe
# INCSJS+lV1ipnW5ihkQyC0cRLWXUJzodqpnMRs46npiJPHrfLBOifjfhpdXJ2aHH
# sPHggGsCi7uE0awqKggE/LkYw3sqaBia67h/3awoqNvGqiFRJ+OTWYmUCO2GAXse
# PHi+/JUNAax3kpqstbl3vcTdOGhtKShvZIvjwulRH87rbukNyHGWX5tNK/WABKf+
# Gnoi4cmisS7oSimgHUI0Wn/4elNd40BFdSZ1EwpuddZ+Wr7+Dfo0lcHflm/FDDrO
# J3rWqauUP8hsokDoI7D/yUVI9DAE/WK3Jl3C4LKwIpn1mNzMyptRwsXKrop06m7N
# UNHdlTDEMovXAIDGAvYynPt5lutv8lZeI5w3MOlCybAZDpK3Dy1MKo+6aEtE9vti
# TMzz/o2dYfdP0KWZwZIXbYsTIlg1YIetCpi5s14qiXOpRsKqFKqav9R1R5vj3Nge
# vsAsvxsAnI8Oa5s2oy25qhsoBIGo/zi6GpxFj+mOdh35Xn91y72J4RGOJEoqzEIb
# W3q0b2iPuWLA911cRxgY5SJYubvjay3nSMbBPPFsyl6mY4/WYucmyS9lo3l7jk27
# MAe145GWxK4O3m3gEFEIkv7kRmefDR7Oe2T1HxAnICQvr9sCAwEAAaOCARYwggES
# MB8GA1UdIwQYMBaAFFN5v1qqK0rPVIDh2JvAnfKyA2bLMB0GA1UdDgQWBBT2d2rd
# P/0BE/8WoWyCAi/QCj0UJTAOBgNVHQ8BAf8EBAMCAYYwDwYDVR0TAQH/BAUwAwEB
# /zATBgNVHSUEDDAKBggrBgEFBQcDCDARBgNVHSAECjAIMAYGBFUdIAAwUAYDVR0f
# BEkwRzBFoEOgQYY/aHR0cDovL2NybC51c2VydHJ1c3QuY29tL1VTRVJUcnVzdFJT
# QUNlcnRpZmljYXRpb25BdXRob3JpdHkuY3JsMDUGCCsGAQUFBwEBBCkwJzAlBggr
# BgEFBQcwAYYZaHR0cDovL29jc3AudXNlcnRydXN0LmNvbTANBgkqhkiG9w0BAQwF
# AAOCAgEADr5lQe1oRLjlocXUEYfktzsljOt+2sgXke3Y8UPEooU5y39rAARaAdAx
# UeiX1ktLJ3+lgxtoLQhn5cFb3GF2SSZRX8ptQ6IvuD3wz/LNHKpQ5nX8hjsDLRhs
# yeIiJsms9yAWnvdYOdEMq1W61KE9JlBkB20XBee6JaXx4UBErc+YuoSb1SxVf7nk
# NtUjPfcxuFtrQdRMRi/fInV/AobE8Gw/8yBMQKKaHt5eia8ybT8Y/Ffa6HAJyz9g
# vEOcF1VWXG8OMeM7Vy7Bs6mSIkYeYtddU1ux1dQLbEGur18ut97wgGwDiGinCwKP
# yFO7ApcmVJOtlw9FVJxw/mL1TbyBns4zOgkaXFnnfzg4qbSvnrwyj1NiurMp4pmA
# WjR+Pb/SIduPnmFzbSN/G8reZCL4fvGlvPFk4Uab/JVCSmj59+/mB2Gn6G/UYOy8
# k60mKcmaAZsEVkhOFuoj4we8CYyaR9vd9PGZKSinaZIkvVjbH/3nlLb0a7SBIkiR
# zfPfS9T+JesylbHa1LtRV9U/7m0q7Ma2CQ/t392ioOssXW7oKLdOmMBl14suVFBm
# bzrt5V5cQPnwtd3UOTpS9oCG+ZZheiIvPgkDmA8FzPsnfXW5qHELB43ET7HHFHeR
# PRYrMBKjkb8/IN7Po0d0hQoF4TeMM+zYAJzoKQnVKOLg8pZVPT8wgganMIIEj6AD
# AgECAhEAkKwIciD9xafEa1zHDfc9BjANBgkqhkiG9w0BAQwFADBXMQswCQYDVQQG
# EwJHQjEYMBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMS4wLAYDVQQDEyVTZWN0aWdv
# IFB1YmxpYyBUaW1lIFN0YW1waW5nIFJvb3QgUjQ2MB4XDTI2MDMyNTAwMDAwMFoX
# DTQxMDMyNDIzNTk1OVowVTELMAkGA1UEBhMCR0IxGDAWBgNVBAoTD1NlY3RpZ28g
# TGltaXRlZDEsMCoGA1UEAxMjU2VjdGlnbyBQdWJsaWMgVGltZSBTdGFtcGluZyBD
# QSBSNDEwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCu5EqiAa2CHGL5
# Zi1bmgPM8NUXwYZJ+BtQqHps43GLTC+sjVLypsBh+8uv+TLkgtVGD//vSmA0qrzE
# Lf9YRCh2MTAA/aGaQZKGg0BRCmziR3pbCnvgWjtGXBDUyn3j3K2lZAO8KxgFtlxw
# OYEAkL+CCqK4v9zzTl8ZwzDpPMiDIFa5THk8an1ieF5I09cXNrPQw+1ER1liThaG
# 0z6FrOpqwxZWmPRZQBw2E32878UB1bL0Zp91vuWZgsMpNNiPCoBj0/1F+LE8+NRo
# kfqacFI0F2tftrRB2W7HQClLR9zjxFbWb5be2rceIfNyHUUfKGIvMI2NzoxSlxXn
# FqUG887D8W1Cj8DFok688JKxWvHR/9aQykSbd+9Vutj36ij2sgq/125wTpUZ/AgC
# 0ph50bRs7gFrUyaXE9wSsOqMvCCC+sEm7vd/BemSG0TSHNXSmyCba+FCzekeWX03
# TRIcF3Laqd0Rw24OH7jpei4zaGhcI7nfdhBA4c8RScxNY6jeHLHHmSMMTk9Wqn7H
# 4dLhUBP5YEwbgbN4uv1i9ltTnHli8t1xHV0StX9BFgrnmunTX19kUXY1H5ORJbRZ
# yZDdvm1oZyteDj0SnMozr+YSmdIleDUTXdfoY7b2taz8s2+QbOxLxcahEIYGWzqu
# 6h955tKwcANHcZ4gTmAhT3btuOiQsQIDAQABo4IBbjCCAWowHwYDVR0jBBgwFoAU
# 9ndq3T/9ARP/FqFsggIv0Ao9FCUwHQYDVR0OBBYEFDp0pQxnxkJQwv21/Me7KTSC
# 9Hq5MA4GA1UdDwEB/wQEAwIBhjASBgNVHRMBAf8ECDAGAQH/AgEAMBMGA1UdJQQM
# MAoGCCsGAQUFBwMIMCMGA1UdIAQcMBowCAYGZ4EMAQQCMA4GDCsGAQQBsjEBAgED
# CDBMBgNVHR8ERTBDMEGgP6A9hjtodHRwOi8vY3JsLnNlY3RpZ28uY29tL1NlY3Rp
# Z29QdWJsaWNUaW1lU3RhbXBpbmdSb290UjQ2LmNybDB8BggrBgEFBQcBAQRwMG4w
# RwYIKwYBBQUHMAKGO2h0dHA6Ly9jcnQuc2VjdGlnby5jb20vU2VjdGlnb1B1Ymxp
# Y1RpbWVTdGFtcGluZ1Jvb3RSNDYucDdjMCMGCCsGAQUFBzABhhdodHRwOi8vb2Nz
# cC5zZWN0aWdvLmNvbTANBgkqhkiG9w0BAQwFAAOCAgEAMt5SR2bxngNm+N8oc6Gq
# 76Gx1c235fkX7jw8Ho9MAkJGADerHE7dhsBXttqmzgr/7ZZahZSykGRPhPY1crj0
# 28kB8KzO0dKC2qQBAwtfgqMLKkkX/6bYq2uT33eD6ByAp2/XKD0LcmZh0kKecvSB
# r6ln9ajX6u1dnx2fA7xEKy1M3qBhfQSUWLtjs2nFt0ELVLptzTlX9ID0cL+iOPfd
# boZ3CelT+JXKVKR2Sge0d4YiFAtPZkfSo8z1Z1x7y/Z9mwMIlBAnyuWXs4YsNuxd
# rYIt/QxE31PDOJ9DesS4Bc7H9OTORlEV/AvfiF/VepKZpira1MzLYuCw+uoLZn/p
# kpvd+CvNTS+mEHjBJNa6WK1j8qXFu+jIq+sG9QILHiyB6p/xpHrkJu8zkw393+Vq
# F9eKlTY2VjRxdycZLrVemZ4Yp3wi33b+W58CllH3HqjmowlZ7SOrgmx8YwYOkgrH
# sXOQHyBp6O4FRb8In0+FzjT7ElGie9V7CfhL3IlVFZ4zjuKsZtH1iU3fGu4z/JnO
# GT6sCb0BbTqe/uhvpFCQBdH5xPGIA/LrbQUXjU2tWJgHhTIqnN/HvHyOHi5tM4zP
# 3nhgh2rJ6Kqq2xsHBeNYs/R18xQ8DeIg+c90Eoaeh0YlN1KU8AyYol3K9M+qY5ez
# 8syd/7ZlrRnoVewgH3P1pcswggbiMIIEyqADAgECAhEA507yVbBQT/rbpt/3/Iuj
# FTANBgkqhkiG9w0BAQwFADBVMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2VjdGln
# byBMaW1pdGVkMSwwKgYDVQQDEyNTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1waW5n
# IENBIFI0MTAeFw0yNjAzMjUwMDAwMDBaFw0zNzA2MjQyMzU5NTlaMHIxCzAJBgNV
# BAYTAkdCMRcwFQYDVQQIEw5HcmVhdGVyIExvbmRvbjEYMBYGA1UEChMPU2VjdGln
# byBMaW1pdGVkMTAwLgYDVQQDEydTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1waW5n
# IFNpZ25lciBSMzcwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCy/8Nt
# S9xQ2UUtBRF32bj7VK3n4m50Uqjk/zTciSziYV40H1LKah0/oEklYG42E4VCP3Dv
# sBUB6DmpCkDZ0jCnZBPIEevaH15ZJOQwFWP2ZXr5YjlJpb68Nlbs+ElNvKx32/1Y
# Hde3qqUSLybjulxPLz6T85+HOIqK7M1Bep8LspyhEP/q6nw5kGxTSrGvufmeH+JF
# 8CnVBcVMFA40FlIYh0cDJVFhhfTfdWgLy/vWuLMQoKkf3s/FvByf16r0rtbyHm/i
# emwxSioJL9zyZDDKUNAbHXl0dhXo2VxUV2NcPXWXuoKsjL+6cfk6Vm2DHnxAlFdF
# saBDIF1JOkSnC6PeLlBznZn2buF3vIIYJcq6N/zeFRCk4/HXDz7zgRsRRMdUB+rh
# yk5FoZaBjw0nLq3GZ3fClLUx5es5pUAxzNODMBn7JkFYip2BAGBPER5eV0ROhk6t
# GTG+fUiMiV+vgjg1YnP5FvnYWyEtWeQD/B2hp3vz0RvtdkM0p3igyadzrfpOBq5p
# pVk/YsuhTQkP99ivneHAGfi5e7lmxJ+meoBPrRLuzMmb81rzzbESjJHMsn5RVtc6
# Ucs7rcMqQC13PUIO7BbGBETV2ufCmV6lPTp3P7XJOvmnUCRTPbVvMTpxP/z+SOHg
# 4/OCBhiqs4FA9+4oQvlkk9w32NGASli9GWrm5wIDAQABo4IBjjCCAYowHwYDVR0j
# BBgwFoAUOnSlDGfGQlDC/bX8x7spNIL0erkwHQYDVR0OBBYEFGEQ6XoSr1HEhdTy
# z6R0D1DNIK/4MA4GA1UdDwEB/wQEAwIGwDAMBgNVHRMBAf8EAjAAMBYGA1UdJQEB
# /wQMMAoGCCsGAQUFBwMIMEoGA1UdIARDMEEwCAYGZ4EMAQQCMDUGDCsGAQQBsjEB
# AgEDCDAlMCMGCCsGAQUFBwIBFhdodHRwczovL3NlY3RpZ28uY29tL0NQUzBKBgNV
# HR8EQzBBMD+gPaA7hjlodHRwOi8vY3JsLnNlY3RpZ28uY29tL1NlY3RpZ29QdWJs
# aWNUaW1lU3RhbXBpbmdDQVI0MS5jcmwwegYIKwYBBQUHAQEEbjBsMEUGCCsGAQUF
# BzAChjlodHRwOi8vY3J0LnNlY3RpZ28uY29tL1NlY3RpZ29QdWJsaWNUaW1lU3Rh
# bXBpbmdDQVI0MS5jcnQwIwYIKwYBBQUHMAGGF2h0dHA6Ly9vY3NwLnNlY3RpZ28u
# Y29tMA0GCSqGSIb3DQEBDAUAA4ICAQAD6j2N0azN+hl6k6bKB5/U6VuSOs93ZBb3
# Pczy9VtBIKu4947Z5GwL0aFngIxl+GSuLFrJgPruBCRvKJEJsm7kv+LQ1COVCEG9
# tZ+IRtr4ocUoa53lgdFaENlS0N4wgkZkbQEPv+x+1lSjYh+T4JeL9mUznT7Erc6S
# p5dWLka5sMP/m3GZi6oJPdPcsCKWagH7m2H2xDGIyHJC5PdH9phvi/KmhkktiSVT
# NNqVeV5bWdX2zhRE6UTfz0IcMoCL996lFIydXxOCE4MNDHDM0as4lnTiT/KHMccO
# 6l8c9TnUVgmpci9ar1IABZ2U1XUkYjGGSn9MC3EHDP9V39VuBVvZ33/BEV/EWSRr
# f07T7jFplKX+gQr/UOqPGMlE7ZJ72UaUkNJy7bVl3bcLKzdpjIHzLkf/4MVa1V7w
# 8wqCv5W4gOnRGTlud5UMARbRM8BPxR/CXYXoMmIOD8pmTk2axgRL4LG8XtuchISd
# CHRmtacAmLGq5XSYSVTHTXADlO48iDKh3HM2r98LSF6f0sG12d8V9Jn7C3wDUieO
# xuKj4MdWrW+hiJU2kF87v6eH00HgCFFc2V0+CvfOCMn7juzS41jLaINcBlKWQ/fK
# b/uDLfWOW73z1I2lFY7Xj8tQ1XYtK5eREjWItM8jpl1cbQOc88btR+0XS2TmboE/
# 141+va2PWzCCBvUwggTdoAMCAQICEAaH+JY14oSaZgqqrdpoQFswDQYJKoZIhvcN
# AQELBQAweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdI
# b3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIGA1UEAwwrU1NMLmNvbSBDb2Rl
# IFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBSMTAeFw0yNjEwMTMwMjQ4MDJa
# Fw0yNzEwMTMwMjQ4MDJaMFwxCzAJBgNVBAYTAkZSMRswGQYDVQQHDBJDaGFudGVs
# b3VwLUVuLUJyaWUxFzAVBgNVBAoMDk5pY29sYXMgRmFiZXJ0MRcwFQYDVQQDDA5O
# aWNvbGFzIEZhYmVydDCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBALIO
# gk9JhUOIwVdqZSEuLlhUqFakR3fNmO12GeAlE3v+5zwUVJV13Sk2TDB8xoIhvHRF
# zRPCtV3vdA4JfxZ6K8wBZazVksH+rdu1AFMPcZKrUQ1VaVYKYsaVpAMI3EHixvmD
# KgZBmxYt+Uxr0tt5TxVry6eA8QEa79eTLWfzYzUwgABlJTD9oRVQZJxJq52IxBsn
# ifd7JdtEUll0ECzapXpwXZBgq0FuF4x7UYyQBKgAuvITep1nr6KUkPAi1FewNURX
# xxWqw686y869PzYyHUsiHzPYUoZZ99TQ65LQelKbNlyMq7TwzQe345FuI6S5TqkB
# n2CrFPRKxOEpxbIdMjjo4rXoModUb2fcB/vtwxeApiX05YuZf4BCJvMQgq8sSPiu
# RKIFt8LtcrvDU9oXLx43YezqUcj8hQLi2fDH1+5DwCaZ7gnjrpLc2P9tHlQ/Gw4J
# Y/uM4Ks7J3Ef7ek/+8Nfx8aUcq1aCrxMkcfpqYWIeYzHRGtAY8Ti9LwCaXRmUn1x
# pj5v8j6kZ+Uk05DLc5FUFz23L4CjNJbsxXECjx5N6nRyxF2vIH/d5LWA2yxOVndl
# B61890mcTVERz3SFwq9aoK6kL3u9ONZDKc65AyOQ5xtpb0RuNdPIKdNmxxtJrism
# ZQ3Qjq2u4WaJ7tpzu/bBWpZa7s8zYtKPfeD6FpLFAgMBAAGjggGVMIIBkTAMBgNV
# HRMBAf8EAjAAMB8GA1UdIwQYMBaAFFTC/hCVAJPNavXnwNfZsku4jwzjMHoGCCsG
# AQUFBwEBBG4wbDBIBggrBgEFBQcwAoY8aHR0cDovL2NlcnQuc3NsLmNvbS9TU0xj
# b20tU3ViQ0EtQ29kZVNpZ25pbmctUlNBLTQwOTYtUjEuY2VyMCAGCCsGAQUFBzAB
# hhRodHRwOi8vb2NzcHMuc3NsLmNvbTBRBgNVHSAESjBIMAgGBmeBDAEEATA8Bgwr
# BgEEAYKpMAEDAwEwLDAqBggrBgEFBQcCARYeaHR0cHM6Ly93d3cuc3NsLmNvbS9y
# ZXBvc2l0b3J5MBMGA1UdJQQMMAoGCCsGAQUFBwMDME0GA1UdHwRGMEQwQqBAoD6G
# PGh0dHA6Ly9jcmxzLnNzbC5jb20vU1NMY29tLVN1YkNBLUNvZGVTaWduaW5nLVJT
# QS00MDk2LVIxLmNybDAdBgNVHQ4EFgQUaFMd+t9JfcANX1KZCpMNhlCMZf4wDgYD
# VR0PAQH/BAQDAgeAMA0GCSqGSIb3DQEBCwUAA4ICAQBN6I+nDbsJQ06ItQcI4LAO
# XY30TeAyIgWAxWSEWGiEXv6xHZyLc92qkEHRbsF5yQPzEBJotlgBnpPBnmRfkeNb
# PBW3A8QVBAaErffE7gRPtMYMUFg4j4YV2l9QMPVdBheGZ5XwksNXrtiogEmip+wa
# NDy2xAF33737UV6H/5MqrcPIiA+iOEYa3+QyN1lWUKHWpFFJlp2584lrxGTlmzTn
# 88D/uwcBLe40ADX25hH2+Ke+a38uXUFcJ4kw0r3aOsZK23tQq/dxku3CbWtfCBuQ
# qCFVJnSvrFt/AdbC7svDItDLLTF1d9NOMmkbsy3TWgDNH/VgBXq8XpokAtJHZgOO
# P5Vld5VZDFiUsJBwZJEoPBIdIcXBs0x9sZrQ4SyRzTS0cJCPbtlK/h2ywredKAYE
# lfAXArP9YqovPOIgv8rl/hyL/WIE1DWfHOJS2quFbpYiaVy7tm7hyLE5DtL9PuaA
# jPdc401WZlC3h9/DdFa/N6bIiVbgUsUMreZ0Va6WM+xQAquYLVxC5MlYqv6xjpSS
# mka4EOllqnqCF6ioVRQHT/4wBJtjPHs6FWLFID8imNjnLnnFfXKLpQHMVCFMnceq
# mIjn7Bo+bg8u5eGmI7we+9cJFDM1EMMc3A2FybTDE2lkXup/RHpkeu43O97uQich
# YNz3wOVkdcGYrJXHQmbkujGCBmYwggZiAgEBMIGMMHgxCzAJBgNVBAYTAlVTMQ4w
# DAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENv
# cnAxNDAyBgNVBAMMK1NTTC5jb20gQ29kZSBTaWduaW5nIEludGVybWVkaWF0ZSBD
# QSBSU0EgUjECEAaH+JY14oSaZgqqrdpoQFswDQYJYIZIAWUDBAIBBQCggYQwGAYK
# KwYBBAGCNwIBDDEKMAigAoAAoQKAADAZBgkqhkiG9w0BCQMxDAYKKwYBBAGCNwIB
# BDAcBgorBgEEAYI3AgELMQ4wDAYKKwYBBAGCNwIBFTAvBgkqhkiG9w0BCQQxIgQg
# +ed6hsUspA1nio84MD5KEg7aOjYueTH73qAdP6KSNr0wDQYJKoZIhvcNAQEBBQAE
# ggIAQ227ivA8HzkTXoB/b/1GM3RzaYKUPNXrxiygZYxRjpFqyeGWetKnDtdZ6g1A
# 40+oAtTghwScwxsPUMqH2lVhgox1752EeBXh600OlxuPdDuWaMSirZt+khKLGS+A
# 5KvKkEOZytbz8Do77/xgIgpDiHyNXCIHGnsZvK8QiZ/z/+6Ke87JJ5/zLY1uEnlF
# z+cNmV8Yl8mR3+5C51d8Ly5BnQv6yFyaLR/XSAjtukRgs9jnrPwZ4Fn4J0t+e5RX
# akniTU2QT+n08M3r8aKhI3TuY0M1SMlj7tnh/lhAUBpGDPew5z9GlOLRsauPHxM1
# pUdztGnEostAB9TwSHulJM4LS4iE0KnFVUsct332YgE7550mxDQFVP5Ml5Bi7N8y
# WOI68y0jGxtbOecWH1W8agXlPlGcrnZb/1RD3v49ArtCLu3WRGAq6NxqMVeKA52A
# dCFmwJXnO74J5K0oxQPiYLmHyvj78Gc6CIH3FsabuxQX5MvDKBiTiw+kAh9erXNM
# tPvi12erQspm+3Xp6bANIV3a78Dvdke/T3Hcm5jpjf4xCVzQwZAdp803e3oSYXZ9
# 5gKfuEfEtdUaZOFdh3XDr8iCSZ6PtoIAHHHMBzglWHAgMOcRMBYHKxYIMoilbOjw
# tJHQsraFOd3hewDy4qoAWR3GbqlE/Ynd76muC1fIVFjqCAChggMjMIIDHwYJKoZI
# hvcNAQkGMYIDEDCCAwwCAQEwajBVMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2Vj
# dGlnbyBMaW1pdGVkMSwwKgYDVQQDEyNTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1w
# aW5nIENBIFI0MQIRAOdO8lWwUE/626bf9/yLoxUwDQYJYIZIAWUDBAICBQCgeTAY
# BgkqhkiG9w0BCQMxCwYJKoZIhvcNAQcBMBwGCSqGSIb3DQEJBTEPFw0yNjExMzAw
# NTA2MjRaMD8GCSqGSIb3DQEJBDEyBDB9JpAt6sDA6Q+LMEmy3mi31O/WhLIhlJ+q
# rzFtGkwZY7V2netUftBUKS6s4UlSDjkwDQYJKoZIhvcNAQEBBQAEggIAoZfGs6YI
# ozm7kqH4kPmHC5b+3aZFtaPIFpr5yo+nL4XvQwYY4EHzXerkq/j/SLjt+R+7/LgA
# 4JksMA2Y/q/Q+i2wnTxOARMEdeqlD0Qe4kyb/y7dueaKj7R7WluR0XLBaVRXrYU8
# W1Mmeu55CftE6lVEMZSdDh7r5t03OJWtA3SBJghmJocplV52tQwCpMZISBLGemMs
# b3XJmJYlpMROuJV0zGmzSEx9rJljwC63226WZgsFkhOYJVn2KqUpVMX1qGWeo3du
# /wRdPPxhObt1lHjemml4Z30+fh7ddGk1owm51eu2HMc9FeQd4bONUqOzv893IQqT
# onEPcgX150rrrg5etHQfQXGXycXVSXej0HdHU82WyCMUbnRaqnTP0rSSjMHN373R
# jSVBnrncjrAuxyN1iodsr2zCceIbP0mEofARkx/ftI55UBbVkFUs8ugV0dGWUN+H
# iwxWmi0mYAvZzc9/yaCbjRjNVC9AY25YY+b6wHMymBKZSS21U/lagQddlTCd94L3
# d6GjLFX3V6ZASNv6UqsePVfl6cxCLkMIskYYcmExH36FoG6OmSR73C/YZMFHDQ7L
# 4cA4BmcLgESQiyPyHIq6nR68nXzwKGErpMba3apuDtfvxQtMrRjVSFJAGjMLlM1H
# SnW8z1VYpnHCLJWesxlxE0USKe2CnseaEDM=
# SIG # End signature block
