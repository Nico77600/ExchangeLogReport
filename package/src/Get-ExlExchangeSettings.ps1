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

    The result (one entry per mailbox server, paths as Exchange returns them, the mailbox databases of each
    server with the file and the log folder of each, and the names of the subscribed Edge Transport servers)
    is written as JSON to -OutFile. The databases are read without -Status. From an Exchange server or
    through remote PowerShell the result also has a Directory property: the transport rules, the
    Send connectors and the Edge Transport servers of the organisation (identifier, name and the
    few settings that qualify a next hop), and DirectoryWarnings, one line per cmdlet that could not
    be read. A kind of object that could not be read is absent from Directory (an empty list means
    that none exists). Errors are written to the error stream and the exit code is 1.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.3.1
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
    $directoryCommands = 'Get-TransportRule', 'Get-EdgeSubscription', 'Get-MailboxDatabase'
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
        # The mailbox databases, read once for the organisation without -Status (which asks each server for the state of each database and takes minutes): the
        # name, the file and the folder of the logs, listed under every server that holds a copy. Nothing here is a size: the collection reads it from the files.
        $databaseOf = @{}
        $databaseRead = Read-DirectoryCmdlet 'Get-MailboxDatabase' { Get-MailboxDatabase }
        if ($databaseRead.Read) {
            foreach ($database in $databaseRead.Items) {
                $databaseName = ([string](Get-Prop $database 'Name')).Trim()
                if (-not $databaseName) { continue }
                $holders = @(Get-TextList (Get-Prop $database 'Servers') -Leaf)
                if (-not $holders.Count) { $holders = @(Get-TextList (Get-Prop $database 'Server') -Leaf) }
                foreach ($holder in $holders) {
                    if (-not $databaseOf.ContainsKey($holder)) { $databaseOf[$holder] = New-Object Collections.Generic.List[object] }
                    $databaseOf[$holder].Add((New-Object PSObject -Property ([ordered]@{ Name = $databaseName; EdbFilePath = Get-PathText (Get-Prop $database 'EdbFilePath'); LogFolderPath = Get-PathText (Get-Prop $database 'LogFolderPath') })))
                }
            }
        }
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
            if (-not $databaseRead.Read) { $warnings += "The mailbox databases were not read ($($databaseRead.ErrorId)): their size is not collected." }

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
                    Databases              = @(if ($databaseOf.ContainsKey($name)) { $databaseOf[$name].ToArray() })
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
# MIImKgYJKoZIhvcNAQcCoIImGzCCJhcCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCBgnrQx/Ln8a0hm
# HO5EFVCErxw+256TAanQBQj9yQkYOKCCDW8wggZyMIIEWqADAgECAghkM1HTxzif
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
# MIIG9TCCBN2gAwIBAgIQBof4ljXihJpmCqqt2mhAWzANBgkqhkiG9w0BAQsFADB4
# MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24x
# ETAPBgNVBAoMCFNTTCBDb3JwMTQwMgYDVQQDDCtTU0wuY29tIENvZGUgU2lnbmlu
# ZyBJbnRlcm1lZGlhdGUgQ0EgUlNBIFIxMB4XDTI2MTAxMzAyNDgwMloXDTI3MTAx
# MzAyNDgwMlowXDELMAkGA1UEBhMCRlIxGzAZBgNVBAcMEkNoYW50ZWxvdXAtRW4t
# QnJpZTEXMBUGA1UECgwOTmljb2xhcyBGYWJlcnQxFzAVBgNVBAMMDk5pY29sYXMg
# RmFiZXJ0MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAsg6CT0mFQ4jB
# V2plIS4uWFSoVqRHd82Y7XYZ4CUTe/7nPBRUlXXdKTZMMHzGgiG8dEXNE8K1Xe90
# Dgl/FnorzAFlrNWSwf6t27UAUw9xkqtRDVVpVgpixpWkAwjcQeLG+YMqBkGbFi35
# TGvS23lPFWvLp4DxARrv15MtZ/NjNTCAAGUlMP2hFVBknEmrnYjEGyeJ93sl20RS
# WXQQLNqlenBdkGCrQW4XjHtRjJAEqAC68hN6nWevopSQ8CLUV7A1RFfHFarDrzrL
# zr0/NjIdSyIfM9hShln31NDrktB6Ups2XIyrtPDNB7fjkW4jpLlOqQGfYKsU9ErE
# 4SnFsh0yOOjitegyh1RvZ9wH++3DF4CmJfTli5l/gEIm8xCCryxI+K5EogW3wu1y
# u8NT2hcvHjdh7OpRyPyFAuLZ8MfX7kPAJpnuCeOuktzY/20eVD8bDglj+4zgqzsn
# cR/t6T/7w1/HxpRyrVoKvEyRx+mphYh5jMdEa0BjxOL0vAJpdGZSfXGmPm/yPqRn
# 5STTkMtzkVQXPbcvgKM0luzFcQKPHk3qdHLEXa8gf93ktYDbLE5Wd2UHrXz3SZxN
# URHPdIXCr1qgrqQve7041kMpzrkDI5DnG2lvRG4108gp02bHG0muKyZlDdCOra7h
# Zonu2nO79sFallruzzNi0o994PoWksUCAwEAAaOCAZUwggGRMAwGA1UdEwEB/wQC
# MAAwHwYDVR0jBBgwFoAUVML+EJUAk81q9efA19myS7iPDOMwegYIKwYBBQUHAQEE
# bjBsMEgGCCsGAQUFBzAChjxodHRwOi8vY2VydC5zc2wuY29tL1NTTGNvbS1TdWJD
# QS1Db2RlU2lnbmluZy1SU0EtNDA5Ni1SMS5jZXIwIAYIKwYBBQUHMAGGFGh0dHA6
# Ly9vY3Nwcy5zc2wuY29tMFEGA1UdIARKMEgwCAYGZ4EMAQQBMDwGDCsGAQQBgqkw
# AQMDATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3JlcG9zaXRv
# cnkwEwYDVR0lBAwwCgYIKwYBBQUHAwMwTQYDVR0fBEYwRDBCoECgPoY8aHR0cDov
# L2NybHMuc3NsLmNvbS9TU0xjb20tU3ViQ0EtQ29kZVNpZ25pbmctUlNBLTQwOTYt
# UjEuY3JsMB0GA1UdDgQWBBRoUx3630l9wA1fUpkKkw2GUIxl/jAOBgNVHQ8BAf8E
# BAMCB4AwDQYJKoZIhvcNAQELBQADggIBAE3oj6cNuwlDToi1BwjgsA5djfRN4DIi
# BYDFZIRYaIRe/rEdnItz3aqQQdFuwXnJA/MQEmi2WAGek8GeZF+R41s8FbcDxBUE
# BoSt98TuBE+0xgxQWDiPhhXaX1Aw9V0GF4ZnlfCSw1eu2KiASaKn7Bo0PLbEAXff
# vftRXof/kyqtw8iID6I4Rhrf5DI3WVZQodakUUmWnbnziWvEZOWbNOfzwP+7BwEt
# 7jQANfbmEfb4p75rfy5dQVwniTDSvdo6xkrbe1Cr93GS7cJta18IG5CoIVUmdK+s
# W38B1sLuy8Mi0MstMXV3004yaRuzLdNaAM0f9WAFerxemiQC0kdmA44/lWV3lVkM
# WJSwkHBkkSg8Eh0hxcGzTH2xmtDhLJHNNLRwkI9u2Ur+HbLCt50oBgSV8BcCs/1i
# qi884iC/yuX+HIv9YgTUNZ8c4lLaq4VuliJpXLu2buHIsTkO0v0+5oCM91zjTVZm
# ULeH38N0Vr83psiJVuBSxQyt5nRVrpYz7FACq5gtXELkyViq/rGOlJKaRrgQ6WWq
# eoIXqKhVFAdP/jAEm2M8ezoVYsUgPyKY2OcuecV9coulAcxUIUydx6qYiOfsGj5u
# Dy7l4aYjvB771wkUMzUQwxzcDYXJtMMTaWRe6n9EemR67jc73u5CJyFg3PfA5WR1
# wZislcdCZuS6MYIYETCCGA0CAQEwgYwweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgM
# BVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIG
# A1UEAwwrU1NMLmNvbSBDb2RlIFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBS
# MQIQBof4ljXihJpmCqqt2mhAWzANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3
# AgEMMQowCKACgAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCC50UuSSMkU
# iB9E8QeiXUbJm9pn5R/qZbukEGw9BHLCDzANBgkqhkiG9w0BAQEFAASCAgCZI15k
# lnp099sL/v5e24YJNB+5n56jldWPSvvP/+S7AOlHtEo1ZO6z7wEVQQykbz9WEo8Q
# iOhfeVf7PoGnSWEpFnOYOau9c5szQZnoGbKbbF6iNQTiJVcW0JtN/iCtnErETuSl
# DMudi5IHcW+3V3iNN87ao4AuGQ+SCV2YnOKteEsvTtkYcFWkwZELpaWTQyDKwGTg
# GJEgQSit93PAs26QUt4w8eHCF8VoXrA9LLl75YilZlEsovEIjSl0RGNI6hA6Zuzw
# AlPUsmuIZHtOA96u5sEo2RvBRmaadSZtiTAF1DxTua+z8/c/h7nSIzla7u7SKKqZ
# 6IY1oC69PK16tFrylDk5zKshDbv5aiixLZeOHsHzMExUomllheJVXPO+CD/mqMC/
# IHCMzztDrTE3dWC4xM06GWHDY7a1IfbtTupxEJU0Z3PZx0ab7+nI2yAQv5Odjyau
# XGQOlYCNUUFg0OFLcvEB3ioTg4Nuw3nd2IeyEMrh9+zC0eZv4ttr2CsWfQPgCiH0
# 0+A/3KUKtbZeTiutsPFWT/94774uBqKqCEqYo7WsNY8k8njC+GieMhPlbuRX7m2J
# jH/CYSKBz9huy5jWBTBTDi3aeeZCvIRwIjHA/LM7EYxotfBObpF4JKQaWIhhcnzq
# 6GEiPMRfJroYDxsnnVeCdw+ZgnPiyC2QfdzeKaGCFM4wghTKBgorBgEEAYI3AwMB
# MYIUujCCFLYGCSqGSIb3DQEHAqCCFKcwghSjAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEILjzBtHwtgNJYuPVYcuRb9ZIehsRkGvjSgBQND1GYBefAggvcAAoHTZE
# URgPMjAyNjEyMDgxMjIxMjFaMAMCAQECEBfuFAJXkFUG5EgE8KX0Sf+gghGnMIIE
# 8zCCAtugAwIBAgIQVEP4N71a7hgBhHK4XNqO4zANBgkqhkiG9w0BAQsFADByMQsw
# CQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24xETAP
# BgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFtcGluZyBJ
# c3N1aW5nIFJTQSBDQSAyMB4XDTI2MDYxMjE3MjI0NloXDTM2MDYwOTE3MjI0NVow
# bjELMAkGA1UEBhMCVVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9u
# MREwDwYDVQQKDAhTU0wgQ29ycDEqMCgGA1UEAwwhU1NMLmNvbSBUaW1lc3RhbXBp
# bmcgVW5pdCAyMDI2IEUxMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE6CWLuGYT
# LkiSOPMLNskOBthXsIhRSA46feOQwvSLcDaNh6vxUzBKEx1KdFBRFs7OHrnH/K0V
# A6MbDQIFpUg0PaOCAVIwggFOMB8GA1UdIwQYMBaAFHCaZcFDgKP86bFkiW7xMJwJ
# Icl8ME0GCCsGAQUFBwEBBEEwPzA9BggrBgEFBQcwAoYxaHR0cDovL2NlcnQuc3Ns
# LmNvbS9TU0wuY29tLXRpbWVTdGFtcGluZy1JLVIyLmNlcjBRBgNVHSAESjBIMDwG
# DCsGAQQBgqkwAQMGATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29t
# L3JlcG9zaXRvcnkwCAYGZ4EMAQQCMBYGA1UdJQEB/wQMMAoGCCsGAQUFBwMIMEIG
# A1UdHwQ7MDkwN6A1oDOGMWh0dHA6Ly9jcmxzLnNzbC5jb20vU1NMLmNvbS10aW1l
# U3RhbXBpbmctSS1SMi5jcmwwHQYDVR0OBBYEFCesA1a6KGq6FzuDPUB/eagk7MM8
# MA4GA1UdDwEB/wQEAwIHgDANBgkqhkiG9w0BAQsFAAOCAgEAT3ZuzvwDnsIZTXBn
# +hjmuBXgzB12fbYxT9uYe6ZvhvpbZWKcyDQgacETkPw8k6yeqnYCYyFZ063lMPEq
# AhAD2nMG614Zh7PtHW9DWqfsgivxbPYBeN+t7UxgkYT3expbWMdPEqBtWVyHOvLc
# KvMxgJWfJjANwVkwVDfky/j7cf28+iimN8PKc7S/u8/LenRRnV2W2YfncRnkz9Cf
# s5nRDzaZguiHrrp2GxwgnNQSH4GBjHOl3PzLsnVbGoZKi4ZEjgXups4mGGOK7+GB
# 2HAlQn+OS944cHqlkH0gElt2WezoCNRpELph9qaxuBnjSEqXWWfgE6yGBwO0uxKN
# qpWVTHmAwr6SvBPofxubXIuEn9ivR4CLOuAxUSrJ41ZBg/qqG0oJjF6GkRKbxq7c
# yWSkEZYJhmKCg2Hg5fXHagOxiwbmn5JPZ1vhWCrbk3v/dTx2gvTK5+erC5H9/rTc
# ljUI776yd2rfhjfkpvyAsbtXs4D7nrnw8i9wor5+fdtRSJBVxqzLmykFftoL0Up2
# Q++tyKCUdribdcnrB4HKS3s+t3AjdcbA06DCL8GifQi9fL0yRBRNlA4o6BP+Sr75
# 5MaCNjURYZDvDyxJHBBT7cqjZIwsiR8s+6860noFbBBtdge2Iw7CPC/1Q31I27hV
# olS7B0yao3v8X2MtWy3msZlXTcEwggXdMIIDxaADAgECAgh7LJvTFoAymTANBgkq
# hkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNV
# BAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8GA1UEAwwo
# U1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAeFw0xNjAy
# MTIxNzM5MzlaFw00MTAyMTIxNzM5MzlaMHwxCzAJBgNVBAYTAlVTMQ4wDAYDVQQI
# DAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjEYMBYGA1UECgwPU1NMIENvcnBvcmF0
# aW9uMTEwLwYDVQQDDChTU0wuY29tIFJvb3QgQ2VydGlmaWNhdGlvbiBBdXRob3Jp
# dHkgUlNBMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA+Q/doyt9y9Aq
# /uxnhabnLhu6d+Hj9a+k7PpKXZHEV0drGHdrdvL9k+Q9D8IWngtmw1aUnheDhc5W
# 7/IW/QBi9SIJVOhlF05BueBPRpeqG8i4bmJeabFf2yoCfvxsyvNB2O3Q6Pw/YUjt
# sAMUHRAOSxngu07shmX/NvNeZwILnYZVYf16OO3+4hkAt2+hUGJ1dDyg+sglkrRu
# eiLH+B6h47LdkTGrKx0E/6VKBDfphaQzK/3i1lU0fBmkSmjHsqjTt8qhk4jrwZe8
# jPkd2SKEJHTHBD1qqSmTzOu4W+H+XyWqNFjIwSNUnRuYEcM4nH49hmylD0CGfAL0
# XAJPKMuucZ8POsgz/hElNer8usVgPdl8GNWyqdN1eANyIso6wx/vLOUuqfqeLLZR
# Rv2vA9bqYGjqhRY2a4XpHsCz3cQk3IAqgUFtlD7I4MmBQQCeXr9/xQiYohgsQkCz
# +W84J0tOgPQ9gUfgiHzqHM61dVxRLhwrfxpyKOcAtdF0xtfkn60Hk7ZTNTX8N+TD
# 9l0WviFz3pIK+KBjaryWkmo++LxlVZve9Q2JJgT8JRqmJWnLwm3KfOJZX5es6+8u
# yLzXG1k8K8zyGciTaydjGc/86Sb4ynGbf5P+NGeETpnr/LN4CTNwumamdu0bc+sa
# pQ3EIhMglFYKTixsTrH9z5wJuqIz7YcCAwEAAaNjMGEwHQYDVR0OBBYEFN0ECQei
# 9Xp9UlMSkpXuOIAlDaZZMA8GA1UdEwEB/wQFMAMBAf8wHwYDVR0jBBgwFoAU3QQJ
# B6L1en1SUxKSle44gCUNplkwDgYDVR0PAQH/BAQDAgGGMA0GCSqGSIb3DQEBCwUA
# A4ICAQAgGBGUKfsmnRweHnBh8ZVyk3EkrWiTWI4yrxuzcAP8JSt0hZA9eGr0uYul
# lzu1GJG7Hqf5QFuR+VWZrx4R0Fwdp2bjsZQHDDI5puobsHnYHZxwROOK3cT5lR+K
# OEM/AYWlR6c9RrK85SJo93uc2Cw+CiHILTOsv8WBmTF0wXVxxb6x8CNF9J1r/Blj
# naO8BMYYCyW7U4kPs4BQ3kXuRH+rlHhkmNP2KN2H2HBldPsOuRPrpw9hqTKWzN67
# 7WNMGLupQPegVG4giHF1GOp6tDRy4CMnd1y2kOqGJUCr7zMPy5+CvqIg+/a1LRrm
# woWxdA/7yGUCpFIBR91JIsG/2OtrrH7e7GMzFbcjCI/GD41BWt2OxbmP5UU/eNu6
# 0htAsf5xTT/ggaK6XrTsFeCT3QgffuFVmQsh3pOeCvvmo0m9NjD+53eyoHWXtS2B
# iBdlIPfakACfyVLMMso1fPU9D9gr1/UmbMkGNJYW6nBZGjJ5eQu2iH8PUkg9v2zY
# okQu0U63cljTiROV/kSr+NeLG26cvCygW9VqAK9fN+HV+hALmJyG5yaPzvDsbopX
# C4DjTrLAoGNhkLpVaDd0araS25+hhiK2ZScO7LafQmDkZ8K12kELxNOLYRu8+h+R
# K9dEB166KazZxenvU0ha64DxKFghzbAGVfsnP1OQcKkEHlcnuTCCBsswggSzoAMC
# AQICEFKdu8K4iYf1g4DgsOuiBjYwDQYJKoZIhvcNAQELBQAwfDELMAkGA1UEBhMC
# VVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMRgwFgYDVQQKDA9T
# U0wgQ29ycG9yYXRpb24xMTAvBgNVBAMMKFNTTC5jb20gUm9vdCBDZXJ0aWZpY2F0
# aW9uIEF1dGhvcml0eSBSU0EwHhcNMjYwNjEyMTY0MjE1WhcNNDEwMjEyMTczOTM5
# WjByMQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0
# b24xETAPBgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFt
# cGluZyBJc3N1aW5nIFJTQSBDQSAyMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIIC
# CgKCAgEAny+r5nNNkLwxRps2B3laUGNU9y7vWiJ5013yf0iXz65bQdwa9bjj8l/S
# keXqHGqfSh2Foae+80E8mDEf93oIwjsy2CX2cXmKxqtF8HJGYB4f6yRhKED50wkb
# OysL02IXf+/EZna44jffhhVz4OU/k52xQ/PnIg/uFhc2Wk+Sc/CHqAr+lYVkPz7L
# y5RqB9f1RKGr9JC37W1LgVdHC50dNIdsa3QXPhltYZubR3npE4Bbfi0joUW5n5O0
# ayweN45R/YVLxA0YGlp1OHVfVnsqXq8bhnw1Lc4kjJ6XOgXlOlw/a8ze57TvbduZ
# l3ehewTmvO0Aky/nqOWDS9IPPxdxdG6vprBbSuHlxNANBAbHTiFgkfZmf0dZYlT/
# AnZIoFxAq0HILPolf4OgWgET76SiWSlm2XYRIXwVjpeqG0plvXwRIQBzSiEJj7Qe
# QFnCvHx4gQMINvN3+yG/1rxhEbajGve0tTP3lX4PPOHVAE0QJp4ZzPI1YYJkhVRr
# iVVxVRU4Fsg4BPwP6I+YLmHb1tZ4RLwOFNLh/gJYDgPlChCoxOogFxXgwPZZrDyE
# RYB0aeOexW0OKacN4RRu9cqF2KKu/Ab5AL7eYDLVGUPrEEyYbIMApVKqpebc0/jD
# QniC+3rkauRAjgVc8m1ip/CQgG1Dw4Z9ulVRAY9VR6Za26LsTbUCAwEAAaOCAVEw
# ggFNMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKS
# le44gCUNplkwTQYIKwYBBQUHAQEEQTA/MD0GCCsGAQUFBzAChjFodHRwOi8vY2Vy
# dC5zc2wuY29tL1NTTGNvbS1Sb290Q0EtUlNBLTQwOTYtUjEuY2VyMD8GA1UdIAQ4
# MDYwNAYEVR0gADAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3Jl
# cG9zaXRvcnkwEwYDVR0lBAwwCgYIKwYBBQUHAwgwQgYDVR0fBDswOTA3oDWgM4Yx
# aHR0cDovL2NybHMuc3NsLmNvbS9TU0xjb20tUm9vdENBLVJTQS00MDk2LVIxLmNy
# bDAdBgNVHQ4EFgQUcJplwUOAo/zpsWSJbvEwnAkhyXwwDgYDVR0PAQH/BAQDAgGG
# MA0GCSqGSIb3DQEBCwUAA4ICAQBlFFvNMemA6iBiBYo56IKQjWhWuQaYKuo4qpf0
# KJNERAt1gz+HsA2SL3xA/V+EA8SRPNP9SvX0is+5mDsppYvpKyYGqYP36YFW0mbF
# 1F0ZtXxumCUUO/ZV5mBNKDf5Q4PY7Qb0eWAepUc0rNJr/Mvn5ZiXfJPxDb2xmcg8
# aRD652/nr+Ork2UBP0E43iJdI4LF7Vs29R3SGRLYZOxM15DI4QebsKRl0KDlf4Om
# YGCKc7umTxibkZtN1C1KWgnf9jadU/JwnySaYEBgx6/v+FVC6SGONziY7TcvI9MV
# +qYxHUPlOm6AaQP2dS4bjWXnm86ldCbUkxtOACumSfT97077JNiVa7PZ1IBkd/2P
# E1AC8gs7U+/Yk1BN9XRPIi15k/uA1xF9oeee5KGjyiGKkqIT7W8QkgUT5zeCinFK
# kcKafZMcROSVYpXtmtQqGGR2g4uPYqJ0K1hms6gJXrHt/34p8M9PrV8oNWe0Zl1E
# rDMtXndUg3qhJL4pA3ZUlo7w5lM5ml+A7ijr/3Gk2v4QRoDeE2ShmTXdHgtqo8L/
# fT119mYcETycE2NYGRXsBl3N0rzDsHRr8P3TrprqhRrX04iS0P7eQ+lDxgS3yhGn
# 3OzWGhDt9Gf2x1qe0/qdhFAVOkXxzMZz4Uat6xsAfzX0+/m8GEKW5Ojw/HY+kLvV
# wzSPOzGCAlYwggJSAgEBMIGGMHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhh
# czEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMM
# JVNTTC5jb20gVGltZXN0YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4Y
# AYRyuFzajuMwCwYJYIZIAWUDBAIBoIIBYDAaBgkqhkiG9w0BCQMxDQYLKoZIhvcN
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIwODEyMjEyMVowKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEIBOx
# gNYb5vYO1W8kzYnRWEP8ikP4uarivwaTTn1F/k2yMIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIERzBFAiEA/+AWT7H1WpO2aMAVzqk3cu6y6BZE5CLlKSXjxAzKXX0CIATq
# ATLexkAdDdyGI2Nw1FPw4MCEn881pK5/8nhiP6MS
# SIG # End signature block
