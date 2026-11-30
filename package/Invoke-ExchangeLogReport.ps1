#Requires -Version 7.4

<#
.SYNOPSIS
    Exchange Log Report - usage and troubleshooting reports from the IIS / HTTP Proxy, SMTP
    protocol and message tracking logs of Exchange Server SE (on-premises).

.DESCRIPTION
    The tool works in two stages:

      1. COLLECT  Log files of every configured server -> local SQLite database.
                  Only the new part of each file is read. System mailboxes, health probes,
                  load balancer checks and other noise are removed BEFORE storage and
                  counted by reason. Schedule it every hour: -Mode Collect. The first
                  collection reads the last Collection.BackfillDays days.
      2. REPORT   SQLite database -> CSV + HTML files in a local folder, in seconds or minutes.
                  The report reads the new log lines first only when the last collection is
                  older than Report.MaxDataAgeMinutes (90 min) and does not cover the period.
                  Usage     : is each server really used, by whom, with which protocols,
                              clients, devices and operations (latency per operation).
                  Detailed  : + one row per client session with its timeline across the front-end
                              and back-end logs (Outlook MAPI, ActiveSync, OWA, EWS, IMAP, POP),
                              failed and slow requests (recovered or not), one row per message
                              with its route, SMTP sessions with their transcript.

    Everything is set in config\ExchangeLogReport.config.psd1. The tool reads Exchange logs
    and settings without changing any Exchange setting. It writes its database, reports and
    execution logs locally. Report e-mail is disabled in the delivered configuration:
    -SendMail or Mail.Enabled enables it, and -SendMail:$false suppresses it for one report.
    -Mode MailCheck sends a test message independently of Mail.Enabled.

    Edge Transport servers (detected, or Role = 'Edge' in the Servers block): only their SMTP
    protocol logs and message tracking are read, without IIS, HttpProxy, MAPI, ActiveSync, POP3 or IMAP4.
    Run the tool on the Edge itself (SYSTEM or a local administrator).

.PARAMETER Mode
    Report  (default) Writes the report from the database. When the last collection is older than
                      Report.MaxDataAgeMinutes (90 min) and the period ends after it, the lines written since
                      are read first. No collection yet: the report stops (run -Mode Collect first).
    Collect           Collects what is new (scheduled task). No report.
    Status            Shows what the database contains, then the scheduled tasks of the tool, the age of the Discover
                      directory and the free space of the volume of the database. Reads no log file.
    Portal            On-demand, loopback-only read-only API and the Detailed report's own page (the portal).
                      Never collects, generates a report, sends mail or upgrades the source database.
                      Use -Port, -DatabasePath and -NoBrowser as needed.
    Discover          Reads the real log folders of every Exchange server (Exchange cmdlets in Windows
                      PowerShell 5.1: local Exchange Management Shell or Exchange remote PowerShell,
                      View-Only Organization Management is enough) and the IIS log folder of every
                      Exchange web site, custom OWA/ECP sites included (virtual directories read from
                      applicationHost.config). Writes config\ExchangeLogReport.paths.psd1. Run it once
                      on the collector with an administrator account (SYSTEM has no Exchange role), and
                      again after a CU or a change of the log paths.
                      Every collection checks the IIS sites again and follows a moved IIS log folder.
                      On an Edge Transport server: its local Exchange Management Shell (SYSTEM is
                      accepted), SMTP log folders and message tracking only.
    MailCheck         Checks the Mail section of the configuration: connects to the SMTP server, shows the
                      conversation (TLS, certificate, authentication) and sends a test message. With
                      -Credential, first saves the account of the SMTP server to Mail.CredentialFile (Basic
                      authentication, or Kerberos with another account), protected by DPAPI.
    Serve, MailTest   Former names of Portal and MailCheck. They still work and print a warning: they will be
                      removed in 4.0 at the earliest.

.PARAMETER Range
    Period of the report (-Mode Report). Default: Report.DefaultRange.
      Last24Hours, Last7Days, Last30Days : rolling windows ending now
      PreviousMonth                      : the previous calendar month
      Month  -Month 2026-09              : a calendar month
      Day    -Date 2026-09-28            : a calendar day
      Custom -Start '2026-09-01 08:00' -End '2026-09-01 12:00'
    -Month, -Date and -Start / -End select their range on their own: -Range can be left out. They cannot be
    combined with each other (parameter sets) nor with another -Range (error). A collection, -Mode Status and
    -Mode Discover do not use a period: a period given with them is reported as ignored, with the reason.

.PARAMETER Month
    Calendar month of the report, yyyy-MM (-Range Month).

.PARAMETER Date
    Calendar day of the report, yyyy-MM-dd (-Range Day).

.PARAMETER Start
    Start of a custom period, included (-Range Custom, with -End): yyyy-MM-dd or 'yyyy-MM-dd HH:mm' in the
    time zone of the report (Report.TimeZone), or an ISO 8601 value with an offset.

.PARAMETER End
    End of a custom period, excluded (-Range Custom, with -Start). Same formats as -Start; a time later
    than now is replaced by now.

.PARAMETER ReportType
    Usage (default from the configuration) or Detailed. When every server of the report is an Edge
    Transport server, the report is an Edge report: mail flow only (messages, SMTP clients, SMTP destinations).

.PARAMETER User
    One or more users (part of domain\sam, UPN or SMTP address). Filters every view; with
    -ReportType Detailed the successful requests kept for these users are shown as well.

.PARAMETER Server
    One or more servers of the configuration. Filters the report and, with -Mode Collect, the collection.

.PARAMETER IncludeRoutingDetails
    Overrides Report.IncludeRoutingDetails: message route and SMTP transcripts in the CSV files.

.PARAMETER IncludeSessionDetails
    Overrides Report.IncludeSessionDetails: timeline of each client session in the CSV files.

.PARAMETER ConfigPath
    Configuration file. Default: config\ExchangeLogReport.config.psd1 next to this script.

.PARAMETER OutputPath
    Report mode: folder of the report files, instead of Report.OutputPath.

.PARAMETER HtmlLayout
    Report mode: Overrides Report.HtmlLayout for this run. SingleFile: one self-contained HTML file. Folder: a small
    HTML page and its <FilePrefix>_data folder (keep them together). Auto: one file while the data to put in it
    is at most Report.SingleFileMaxMB, else page and folder. Every row of every table is in the report either way.

.PARAMETER DatabasePath
    Portal mode: absolute path of the SQLite database to read. Default: Storage.DatabasePath of the
    configuration. The database must have the current schema; the portal never migrates it.

.PARAMETER Port
    Portal mode: local port of the loopback listener (127.0.0.1). Default: 8765; 0 picks a free port.

.PARAMETER NoBrowser
    Portal mode: does not open the default browser. An elevated portal (it must be, to read the database) has the desktop shell open the
    browser without administrator rights (Security.PortalBrowser); where that is not possible it opens none and says why.

.PARAMETER ReadyFile
    Portal mode: new, unused private file in which the listener writes its status ("ready" or "blocked")
    once started. An existing file is never replaced.

.PARAMETER ReadyFileWithToken
    Portal mode: also writes the access token to the ReadyFile (local automation only; never share that file).

.PARAMETER RequestTimeoutSeconds
    Portal mode: time limit of one list, detail or export request, 1 to 120 seconds. Default: 15.

.PARAMETER AggregateTimeoutSeconds
    Portal mode: time limit of one Overview request (one day of the portal), 1 to 120 seconds. Default: 60.

.PARAMETER MmapMB
    Portal mode: SQLite memory-mapped I/O per read connection, 0 to 256 MB. Default: 0 (none).

.PARAMETER ClientRowsMax
    Portal mode: the largest list (client sessions, failed and slow requests, messages) the portal page loads whole,
    10000 to 1000000. A larger list is browsed on the server, every row reachable. Default: 50000.

.PARAMETER ScanBudgetMs
    Portal mode: time budget of one scan request of the portal, 100 to 120000 milliseconds (never more than the
    request deadline). Default: 2000.

.PARAMETER IdleMinutes
    Portal mode: the portal stops, shutting down cleanly and removing its ReadyFile, after this many minutes without a
    request. Default: 0 (no limit).

.PARAMETER DevelopmentMode
    Allows a source checkout without a package manifest, and a package whose built binaries (PowerShell runtime,
    SQLite tools) are not verified. A present PackageIntegrity.psd1 is always verified
    for the PowerShell scripts and the hashed sources, and the verifier must carry the owner signature.

.PARAMETER Collect
    Report mode: reads the new log lines first, whatever the age of the data (the first collection reads the last
    Collection.BackfillDays days).

.PARAMETER NoCollect
    Report mode: uses only the data already in the database, whatever its age.

.PARAMETER SendMail
    Report mode: sends the report by e-mail (Mail section of the configuration), or with -SendMail:$false does not,
    whatever Mail.Enabled says.

.PARAMETER Anonymised
    Report mode: writes the anonymised export of the report (Report.Anonymise). A build that cannot write it stops with
    "not available in this build" before anything is collected or written: a report asked as anonymised never comes out in clear.

.PARAMETER CreateTasks
    Status mode: after the status, creates the scheduled tasks of Health.Tasks.Names that do not exist yet (the collection every hour,
    the daily report at 07:00, the monthly report on the 1st at 07:00), as SYSTEM, from this folder. A task that exists is never
    changed. It needs a PowerShell window run as administrator; where it cannot create a task it changes nothing and shows the
    schtasks command that does. Off unless asked.

.PARAMETER VerifyIntegrity
    Status mode: reads every seal and every sealed row of the integrity ledger again and says whether the sealed mail-flow rows are
    unchanged. Read-only, runs at a lower priority, Ctrl+C stops it. Without it, Status only checks the last seal.

.PARAMETER RestorePermissions
    Status mode: puts back the permissions of the data or logs folder saved by a correction (logs\permissions-before-<time>Z.txt).
    It needs a PowerShell window run as administrator.

.PARAMETER ConnectTo
    Discover mode: Exchange server used for remote PowerShell (http://<server>/PowerShell/, Kerberos).
    Default: the Exchange Management Shell of this computer if it is an Exchange server, else the
    first server of the configuration that answers.

.PARAMETER Credential
    Discover mode: account for remote PowerShell, when it is not the account running the tool.
    MailCheck mode: account of the SMTP server, saved to Mail.CredentialFile (DPAPI) for the reports sent later.

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Mode Discover -ConnectTo EXCH01
    Finds the real log folders of every Exchange server (moved logs, Exchange on another drive...).

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Mode Collect
    Scheduled collection, every hour. The first one reads the last Collection.BackfillDays days.

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Range Last30Days
    Usage of every server over 30 days (which servers are really used).

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Range Day -Date 2026-09-30 -ReportType Detailed -User alice@contoso.com
    Everything about one user on one day: requests, failures, messages and their route.

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Start '2026-10-01 08:00' -End '2026-10-01 12:00' -ReportType Detailed -NoCollect
    An incident window (custom period, -Range Custom is implied) from the data already collected.

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Mode MailCheck
    Checks the Mail section: TLS, authentication and a test message to Mail.To.

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Range PreviousMonth -SendMail
    Usage report of the previous month, sent by e-mail (monthly scheduled task).

.NOTES
    Author  : Nicolas Fabert
    Version : 3.2.0
    Exit codes : 0 = success, 1 = failure, 2 = finished with warnings (a server, a folder or a file could not
                 be read, a source is stale, the IIS log folders changed since -Mode Discover, or the report
                 could not be sent by e-mail).
    Documentation : docs\ExchangeLogReport-UserGuide.html (user guide: prerequisites, everyday commands) and
                    docs\ExchangeLogReport-Guide.html (developer guide)
    Launcher : Run-Collector.cmd starts this script with the server garbage collector (DOTNET_gcServer=1,
               DOTNET_GCHeapCount=4, DOTNET_GCNoAffinitize=1). A direct pwsh.exe -File call keeps the
               workstation garbage collector unless it sets the same variables.

    This Script is a Personal project.
    It's provided "AS-IS". It's not an official Microsoft product so no support can be expected from Microsoft.

    As any scripts you must read carefully the documentation and test it first in a Test environment before any run in Production.
#>
[CmdletBinding(DefaultParameterSetName = 'Range')]
param(
    [Parameter(Position = 0)]
    [ArgumentCompleter({
        param($commandName, $parameterName, $wordToComplete)
        foreach ($name in 'Report', 'Collect', 'Status', 'Discover', 'MailCheck', 'Portal') {
            if ($name -like "$wordToComplete*") { [Management.Automation.CompletionResult]::new($name, $name, 'ParameterValue', $name) }
        }
    })]
    [ValidateScript({ $_ -in 'Report', 'Collect', 'Status', 'Discover', 'MailCheck', 'Portal', 'MailTest', 'Serve' }, ErrorMessage = "The mode '{0}' is not valid. Use Report, Collect, Status, Discover, MailCheck or Portal.")]
    [string]$Mode = 'Report',

    # Period of the report: one parameter set per kind of period, so that a period parameter is never ignored.
    [Parameter(ParameterSetName = 'Range', Position = 1)]
    [Parameter(ParameterSetName = 'Month', Position = 1)]
    [Parameter(ParameterSetName = 'Day', Position = 1)]
    [Parameter(ParameterSetName = 'Custom', Position = 1)]
    [ValidateSet('Last24Hours', 'Last7Days', 'Last30Days', 'PreviousMonth', 'Month', 'Day', 'Custom')]
    [string]$Range,
    [Parameter(ParameterSetName = 'Month', Mandatory)]
    [string]$Month,
    [Parameter(ParameterSetName = 'Day', Mandatory)]
    [string]$Date,
    [Parameter(ParameterSetName = 'Custom', Mandatory)]
    [string]$Start,
    [Parameter(ParameterSetName = 'Custom', Mandatory)]
    [string]$End,

    [ValidateSet('Usage', 'Detailed')]
    [string]$ReportType,
    [string[]]$User,
    [string[]]$Server,
    [switch]$IncludeRoutingDetails,
    [switch]$IncludeSessionDetails,

    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config\ExchangeLogReport.config.psd1'),
    [string]$OutputPath,
    [ValidateSet('Auto', 'SingleFile', 'Folder')][string]$HtmlLayout,
    [string]$DatabasePath,
    [ValidateRange(0, 65535)][int]$Port = 8765,
    [switch]$NoBrowser,
    [string]$ReadyFile,
    [switch]$ReadyFileWithToken,
    [ValidateRange(1, 120)][int]$RequestTimeoutSeconds = 15,
    [ValidateRange(1, 120)][int]$AggregateTimeoutSeconds = 60,
    [ValidateRange(0, 256)][int]$MmapMB = 0,
    [ValidateRange(10000, 1000000)][int]$ClientRowsMax = 50000,
    [ValidateRange(100, 120000)][int]$ScanBudgetMs = 2000,
    [ValidateRange(0, 10080)][double]$IdleMinutes = 0,
    [switch]$DevelopmentMode,
    [switch]$Collect,
    [switch]$NoCollect,
    [switch]$SendMail,
    [switch]$Anonymised,
    [switch]$CreateTasks,
    # -Mode Status: read every seal and every sealed row of the integrity ledger again (minutes on a large database).
    [switch]$VerifyIntegrity,
    # -Mode Status: put back the permissions saved by a correction of the data folder (the file named in the message of the correction).
    [string]$RestorePermissions,

    [string]$ConnectTo,
    [pscredential]$Credential
)

$ErrorActionPreference = 'Stop'
function Get-OwnerSignatureVerdict {
    <#
        Whether a PowerShell file of the package carries the owner's signature, from a Get-AuthenticodeSignature result. The same text is in
        the verifier, the module and both entry scripts: each judges the verifier before it runs, so none can borrow the code of another.
        Accepted when the signer is the pinned certificate, the signature is timestamped and either the status is Valid, or the status is
        UnknownError (what Windows reports when the certificate chain cannot be built on this computer; the signature itself still verifies,
        which Windows reports as HashMismatch otherwise) and the chain fails because the root or an intermediate certificate is missing
        (Relaxed). Never accepted: HashMismatch, NotSigned, NotTrusted (a certificate that an administrator explicitly distrusts), another
        signer, a missing timestamp, a chain that fails for any other reason (Revoked, NotSignatureValid, ExplicitDistrust...) or only because
        no revocation source is reachable. Only names of enumerations are read, never message text. -ChainFlags (names of
        X509ChainStatusFlags) replaces the chain built here.
    #>
    param([Parameter(Mandatory)]$Signature, [Parameter(Mandatory)][string]$Pinned, [string[]]$ChainFlags)
    $status = [string]$Signature.Status
    $certificate = $Signature.SignerCertificate
    $verdict = { param([bool]$Accepted, [bool]$Relaxed, [string]$Reason) [pscustomobject]@{ Accepted = $Accepted; Relaxed = $Relaxed; Reason = $Reason; Status = $status } }
    if ($status -cne 'Valid' -and $status -cne 'UnknownError') { return & $verdict $false $false $status }
    if ($null -eq $certificate -or $certificate.Thumbprint -cne $Pinned) { return & $verdict $false $false 'UnknownSigner' }
    if ($null -eq $Signature.TimeStamperCertificate) { return & $verdict $false $false 'NotTimestamped' }
    if ($status -ceq 'Valid') { return & $verdict $true $false 'Valid' }
    if ($null -eq $ChainFlags) {
        # Revocation is read from what this computer already holds and no certificate is downloaded: no network wait on a server without Internet access.
        $chain = [Security.Cryptography.X509Certificates.X509Chain]::new()
        try {
            $chain.ChainPolicy.RevocationMode = [Security.Cryptography.X509Certificates.X509RevocationMode]::Offline
            $chain.ChainPolicy.DisableCertificateDownloads = $true
            [void]$chain.Build($certificate)
            $ChainFlags = @($chain.ChainStatus | ForEach-Object { ([string]$_.Status) -split ',\s*' } | Where-Object { $_ -and $_ -cne 'NoError' } | Select-Object -Unique)
        }
        finally { $chain.Dispose() }
    }
    $allowed = 'UntrustedRoot', 'PartialChain', 'RevocationStatusUnknown', 'OfflineRevocation', 'NotTimeValid'
    if (-not @($ChainFlags | Where-Object { $_ -ceq 'UntrustedRoot' -or $_ -ceq 'PartialChain' }).Count -or @($ChainFlags | Where-Object { $_ -cnotin $allowed }).Count) { return & $verdict $false $false 'ChainStatus' }
    return & $verdict $true $true 'RootNotTrusted'
}
function Get-PathReparseTag {
    <#
        The tag of the reparse point at Path, or $null when Path is not one. WIN32_FIND_DATAW.dwReserved0 holds the tag when FILE_ATTRIBUTE_REPARSE_POINT
        is set; FindFirstFileW reads it from the directory entry without opening the item, so a cloud placeholder is not downloaded. The two calls are
        declared with Reflection.Emit: no C# is compiled, because this runs before the engine exists. Layout of the 592-byte structure: dwFileAttributes
        at offset 0, dwReserved0 at offset 36. The same text is in the verifier, the module and both entry scripts.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $api = Get-Variable -Name FindFileApi -Scope Script -ValueOnly -ErrorAction Ignore
    if ($null -eq $api) {
        $module = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly([Reflection.AssemblyName]::new('ReparseTag'), [Reflection.Emit.AssemblyBuilderAccess]::Run).DefineDynamicModule('ReparseTag')
        $native = $module.DefineType('Native', 'Public, Abstract, Sealed')
        foreach ($call in @(@('FindFirstFileW', [IntPtr], @([string], [IntPtr])), @('FindClose', [bool], @([IntPtr])))) {
            $method = $native.DefinePInvokeMethod($call[0], 'kernel32.dll', $call[0], 'Public, Static, PinvokeImpl', 'Standard', $call[1], [type[]]$call[2], 'Winapi', 'Unicode')
            $method.SetImplementationFlags('PreserveSig')
        }
        $api = $native.CreateType()
        Set-Variable -Name FindFileApi -Scope Script -Value $api
    }
    $full = [IO.Path]::GetFullPath($Path)
    $full = if ($full.StartsWith('\\?\', [StringComparison]::Ordinal)) { $full } elseif ($full.StartsWith('\\', [StringComparison]::Ordinal)) { '\\?\UNC\' + $full.Substring(2) } else { '\\?\' + $full }
    $data = [Runtime.InteropServices.Marshal]::AllocHGlobal(592)
    try {
        $handle = $api::FindFirstFileW($full, $data)
        if ($handle -eq [IntPtr]::new(-1)) { throw "Package integrity: the reparse tag of this path cannot be read (Windows error $([Runtime.InteropServices.Marshal]::GetLastSystemError())): $Path" }
        [void]$api::FindClose($handle)
        if (([Runtime.InteropServices.Marshal]::ReadInt32($data, 0) -band 0x400) -eq 0) { return $null }
        return [uint32]([long][Runtime.InteropServices.Marshal]::ReadInt32($data, 36) -band 0xFFFFFFFFL)
    }
    finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($data) }
}
function Test-ReparseTagAllowed {
    <#
        The rule for the tag of a reparse point, not for the bare attribute. Refused: every tag that redirects to another path, that is every tag with the
        name-surrogate bit 0x20000000 (symbolic link 0xA000000C, junction and mount point 0xA0000003, and the others), and every tag that is not in the closed
        list below (fail closed). Accepted, the Microsoft types that do not redirect: the cloud files of OneDrive (0x9000001A and its variants 0x9000101A to
        0x9000F01A, that is the tag with the bits 0x0000F000 cleared), data deduplication 0x80000013 and WOF (Windows Overlay Filter, CompactOS) 0x80000017.
        The SHA256 of the signed manifest still detects any change of content, including one made by a synchronisation.
    #>
    param([Parameter(Mandatory)][uint32]$Tag)
    if ($Tag -band 0x20000000u) { return $false }
    return (($Tag -band 0xFFFF0FFFu) -eq 0x9000001Au) -or $Tag -eq 0x80000013u -or $Tag -eq 0x80000017u
}
function Get-RefusedReparseTag {
    <# $null when the item (from Get-Item -Force) is not a reparse point or its tag is accepted by Test-ReparseTagAllowed; otherwise the refused tag as eight hexadecimal digits. #>
    param([Parameter(Mandatory)]$Item)
    if (-not ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
    $tag = [uint32](Get-PathReparseTag $Item.FullName)
    if (Test-ReparseTagAllowed $tag) { return $null }
    return $tag.ToString('X8')
}
function Write-PackageRefusalEvent {
    <# Event 2000 of the Windows event log when Logging.EventLog is on in the configuration file. Runs before the module exists: it reads that one setting itself and never fails. #>
    param([string]$ConfigFile, [string]$Message)
    try {
        $config = Import-PowerShellDataFile -LiteralPath $ConfigFile -ErrorAction Stop
        if ($config.Logging -isnot [hashtable] -or $config.Logging.EventLog -ne $true) { return }
    } catch { return }
    try {
        $exists = try { [Diagnostics.EventLog]::SourceExists('ExchangeLogReport') } catch { $true }
        if (-not $exists) { [Diagnostics.EventLog]::CreateEventSource('ExchangeLogReport', 'Application') }
        [Diagnostics.EventLog]::WriteEntry('ExchangeLogReport', "Package refused: $Message", [Diagnostics.EventLogEntryType]::Error, 2000)
    } catch { Write-Warning "Windows event log: the refusal of the package is not written ($($_.Exception.Message))." }
}
# -File (the launchers, a scheduled task) hands a comma-separated list over as one string: split it, as a PowerShell array would be.
foreach ($listName in 'User', 'Server') {
    $listValue = Get-Variable -Name $listName -ValueOnly -ErrorAction SilentlyContinue
    if ($null -ne $listValue) {
        Set-Variable -Name $listName -Value ([string[]]@($listValue | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }))
    }
}
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$previousCulture = [Threading.Thread]::CurrentThread.CurrentCulture
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-US')
$clock = [Diagnostics.Stopwatch]::StartNew()
$exitCode = 1
$runStatus = 'Failed'
$integrityWarnings = @()
$eventStarted = $false
$accountSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$store = $null; $lock = $null; $runId = $null; $collection = $null

# A mode is taken whatever its case. Serve and MailTest are deprecated names that still run the mode which replaced them, with one warning.
$modeNote = $null
$deprecatedModes = @{ Serve = 'Portal'; MailTest = 'MailCheck' }
$modeCanonical = @('Report', 'Collect', 'Status', 'Discover', 'MailCheck', 'Portal', 'Serve', 'MailTest') | Where-Object { $_ -ieq $Mode } | Select-Object -First 1
if ($modeCanonical) {
    $Mode = $modeCanonical
    if ($deprecatedModes.ContainsKey($Mode)) {
        $modeNote = "-Mode $Mode is deprecated and will be removed in 4.0 at the earliest: use -Mode $($deprecatedModes[$Mode])."
        $Mode = $deprecatedModes[$Mode]
    }
}

try {
    do {
        # The package is verified before any of its code runs: the verifier must carry the owner signature, then it
        # checks the signed manifest. A tree without a manifest is accepted only with -DevelopmentMode.
        $integrityManifest = Join-Path $PSScriptRoot 'PackageIntegrity.psd1'
        if (Microsoft.PowerShell.Management\Test-Path -LiteralPath $integrityManifest) {
            $integrityVerifier = Join-Path $PSScriptRoot 'src\Test-PackageIntegrity.ps1'
            $integrityCursor = [IO.Path]::GetFullPath($integrityVerifier)
            while ($integrityCursor) {
                $integrityItem = Microsoft.PowerShell.Management\Get-Item -LiteralPath $integrityCursor -Force -ErrorAction Stop
                $integrityRefused = Get-RefusedReparseTag $integrityItem
                if ($integrityRefused) {
                    throw "Package integrity: reparse point that is not accepted (tag 0x$integrityRefused): $integrityCursor"
                }
                $integrityCursor = [IO.Path]::GetDirectoryName($integrityCursor)
            }
            $integritySignature = Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $integrityVerifier -ErrorAction Stop
            if (-not (Get-OwnerSignatureVerdict -Signature $integritySignature -Pinned '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6').Accepted) {
                Write-PackageRefusalEvent -ConfigFile $ConfigPath -Message 'the signature of the verifier is not the owner signature.'
                throw 'Package integrity: verifier must have the trusted, timestamped owner signature. Use the complete release ZIP (https://github.com/Nico77600/ExchangeLogReport/releases/latest): extract it again and unblock it. A development or CI build is started from its folder with powershell\pwsh.exe -NoLogo -NoProfile -File Invoke-ExchangeLogReport.ps1 <parameters> -DevelopmentMode.'
            }
            $integrityResult = @(if ($DevelopmentMode) { & $integrityVerifier -Root $PSScriptRoot -DevelopmentMode -SuppressTrustWarning } else { & $integrityVerifier -Root $PSScriptRoot -Distribution -SuppressTrustWarning })
            # One warning per run, printed with the checks of the start (the module imported below does not repeat it).
            $integrityWarnings = @($integrityResult | ForEach-Object { $_.Warnings } | Where-Object { $_ })
            # The module imported below takes this result once instead of verifying the package again in this process.
            if ($integrityResult.Count -eq 1 -and $integrityResult[0].PSObject.Properties['Verified'] -and [string]$integrityResult[0].Status -like 'Valid*') {
                [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.VerifiedStart', [pscustomobject]@{
                    Root = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($PSScriptRoot)); Signer = [string]$integrityResult[0].Signer; ManifestSha256 = [string]$integrityResult[0].ManifestSha256
                    Files = @($integrityResult[0].Verified); Distribution = (-not $DevelopmentMode) })
            }
        } elseif (-not $DevelopmentMode) {
            throw 'Package integrity: PackageIntegrity.psd1 is missing. Use the complete release ZIP (https://github.com/Nico77600/ExchangeLogReport/releases/latest): extract it again and unblock it. A development or CI build is started from its folder with powershell\pwsh.exe -NoLogo -NoProfile -File Invoke-ExchangeLogReport.ps1 <parameters> -DevelopmentMode.'
        } else {
            Write-Warning 'DevelopmentMode: no package manifest; package byte integrity and publisher authentication are not established.'
            # The module does not repeat this warning in the same process.
            [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.UnverifiedTreeWarned', $true)
        }
        Import-Module (Join-Path $PSScriptRoot 'ExchangeLogReport.psd1') -Force

        if ($Mode -eq 'Portal') {
            foreach ($w in $integrityWarnings) { Write-Warning "Package integrity: $w" }
            $portalNotes = @()
            # Only the database and the time zone settings are needed (the days of the daily tables are days of Report.TimeZone). No log,
            # lock, collection, report or mail path is entered. Without a configuration file (-DatabasePath given) the zone is the default one.
            $data = @{}
            if ((-not $DatabasePath) -or (Microsoft.PowerShell.Management\Test-Path -LiteralPath $ConfigPath)) { $data = Import-PowerShellDataFile -LiteralPath $ConfigPath }
            if (-not $DatabasePath) {
                $DatabasePath = '.\data\ExchangeLogReport.sqlite'
                if ($data.ContainsKey('Storage') -and $data.Storage.ContainsKey('DatabasePath')) { $DatabasePath = [string]$data.Storage.DatabasePath }
                $DatabasePath = [IO.Path]::GetFullPath($DatabasePath, $PSScriptRoot)
            }
            $eventLog = $data.ContainsKey('Logging') -and $data.Logging -is [hashtable] -and $data.Logging.ContainsKey('EventLog') -and $data.Logging.EventLog -eq $true
            if ($eventLog) {
                Set-ExlEventLog -Enabled $true
                $eventStarted = $true
                Write-ExlEvent 1000 Information ("Run started: mode Portal, version {0}, account {1}." -f (Get-Module ExchangeLogReport).Version.ToString(3), $accountSid)
                foreach ($w in $integrityWarnings) { Write-ExlEvent 2002 Warning "Package integrity: $w" }
            }
            # The folders of the database and of the logs: what differs from the rule is announced (the portal is elevated, so it may also set it back after the notice).
            $browserMode = 'Unelevated'
            try {
                $protection = New-ExlProtectionSettings -Data $data -DatabasePath $DatabasePath -Root $PSScriptRoot
                $browserMode = $protection.Security.PortalBrowser
                $portalNotes = @(Invoke-ExlDataFolderProtection -Settings $protection -Root $PSScriptRoot)
            }
            catch { Write-Warning ("Data folder protection: the permissions could not be checked ({0})." -f $_.Exception.Message) }
            $zoneId = 'Romance Standard Time'
            if ($data.ContainsKey('Report') -and $data.Report.ContainsKey('TimeZone') -and $data.Report.TimeZone) { $zoneId = [string]$data.Report.TimeZone }
            $longRunning = $null
            if ($data.ContainsKey('Collection') -and $data.Collection -is [hashtable] -and $data.Collection.ContainsKey('LongRunningPatterns')) { $longRunning = [string[]]@($data.Collection.LongRunningPatterns | Where-Object { $_ -is [string] }) }
            $dot = [char]0x00B7
            $banner = [ordered]@{}
            $banner['Mode'] = @('Info', ('Portal {0} read-only, this computer only' -f $dot))
            $banner['Database'] = @('Database', $DatabasePath)
            $banner['Listen'] = @('Server', $(if ($Port -eq 0) { '127.0.0.1, a free port' } else { "127.0.0.1, port $Port" }))
            $banner['Idle stop'] = @('Clock', $(if ($IdleMinutes -gt 0) { "after $($IdleMinutes.ToString('0.##', [Globalization.CultureInfo]::InvariantCulture)) minute(s) without a request" } else { 'none' }))
            Write-ExlBanner -Title 'Exchange Log Report' -Subtitle "Exchange Server SE $dot the portal: the detailed report on demand" -Details $banner
            if ($modeNote) { Write-ExlItem Warn $modeNote }
            foreach ($note in $portalNotes) { Write-ExlItem Warn $note }
            Write-ExlStep 1 2 'Opening the database' -Icon Database
            if (-not (Microsoft.PowerShell.Management\Test-Path -LiteralPath $DatabasePath -PathType Leaf)) {
                $where = [ordered]@{}
                $where['Database'] = @('Database', $DatabasePath)
                Write-ExlErrorBlock -Title 'Portal not started' -Values $where -Cause 'There is no database at this path.' `
                    -NextSteps @('Collect first: .\Run-Collector.cmd -Mode Collect (then schedule it every hour).',
                        'Or give the database to read: -DatabasePath <path of ExchangeLogReport.sqlite>.',
                        'User guide, chapter 3 (Set up once), then chapter 6 (Investigate in the browser).')
                $exitCode = 1; $runStatus = 'Completed'
                break
            }
            Write-ExlItem Ok ("{0} {1} {2} {1} read-only" -f $DatabasePath, $dot, (Format-ExlBytes (Microsoft.PowerShell.Management\Get-Item -LiteralPath $DatabasePath).Length)) -Icon Database
            Start-ExlServe -DatabasePath $DatabasePath -TimeZone (Get-ExlTimeZone $zoneId) -Port $Port -NoBrowser:$NoBrowser -BrowserMode $browserMode `
                -ReadyFile $ReadyFile -ReadyFileWithToken:$ReadyFileWithToken -RequestTimeoutSeconds $RequestTimeoutSeconds -AggregateTimeoutSeconds $AggregateTimeoutSeconds -MmapMB $MmapMB `
                -ClientRowsMax $ClientRowsMax -ScanBudgetMs $ScanBudgetMs -IdleMinutes $IdleMinutes -LongRunningPatterns $longRunning -EventLog:$eventLog -DevelopmentMode:$DevelopmentMode -StepNumber 2 -StepTotal 2
            $exitCode = 0
            $runStatus = 'Completed'
            break
        }

        # ---- configuration, then command-line overrides -------------------------------------------
        $settings = Import-ExlConfiguration -Path $ConfigPath -Root $PSScriptRoot
        if ($Anonymised -and $Mode -eq 'Report') { Assert-ExlAnonymisedAvailable }
        # -Start / -End, -Month and -Date select their range on their own; with another -Range they are an error.
        if ($Mode -eq 'Report') { $Range = Resolve-ExlRange -Range $Range -Month $Month -Date $Date -Start $Start -End $End -Default $settings.Report.DefaultRange }
        # Parameters that this mode does not use: shown after the banner with the reason, never ignored silently.
        $ignored = @(Get-ExlIgnoredParameter -Mode $Mode -Name @($PSBoundParameters.Keys))
        if (-not $ReportType) { $ReportType = $settings.Report.DefaultType }
        $canonicalType = @('Usage', 'Detailed') | Where-Object { $_ -ieq $ReportType } | Select-Object -First 1
        if ($canonicalType) { $ReportType = $canonicalType }
        if ($PSBoundParameters.ContainsKey('IncludeRoutingDetails')) { $settings.Report.IncludeRoutingDetails = [bool]$IncludeRoutingDetails }
        if ($PSBoundParameters.ContainsKey('IncludeSessionDetails')) { $settings.Report.IncludeSessionDetails = [bool]$IncludeSessionDetails }
        if ($OutputPath) { $settings.Report.OutputPath = [IO.Path]::GetFullPath($OutputPath, (Get-Location).Path) }
        if ($HtmlLayout) { $settings.Report.HtmlLayout = $HtmlLayout }
        $servers = @($settings.Servers)
        if ($Server) {
            $unknown = @($Server | Where-Object { $_ -notin $servers.Name })
            if ($unknown.Count) { throw ("Unknown server(s): {0}. Servers of the configuration: {1}." -f (@($unknown | ForEach-Object { ConvertTo-ExlSafeText $_ }) -join ', '), ($servers.Name -join ', ')) }
            $servers = @($servers | Where-Object { $_.Name -in $Server })
        }
        $zone = $settings.Zone

        # A new installation: the folder of the logs is created already restricted to the administrators and SYSTEM (and the collector).
        [void](New-ExlProtectedFolder -Path $settings.Logging.Path -Kind logs -Settings $settings)
        $logPath = Start-ExlLog -Directory $settings.Logging.Path -RetentionDays $settings.Logging.RetentionDays -EventLog:$settings.Logging.EventLog
        $dot = [char]0x00B7
        if ($settings.Logging.EventLog) {
            $eventStarted = $true
            Write-ExlEvent 1000 Information ("Run started: mode {0}, version {1}, account {2}." -f $Mode, (Get-Module ExchangeLogReport).Version.ToString(3), $accountSid)
            foreach ($w in $integrityWarnings) { Write-ExlEvent 2002 Warning "Package integrity: $w" }
        }
        # Checks made before anything is read: the configuration, and the permissions of the package folder when this run is elevated.
        $folderNotes = @(Test-ExlPackageFolderSecurity -Root $PSScriptRoot)
        if ($folderNotes.Count -and $settings.Security.RequireProtectedFolder) { throw ('Security.RequireProtectedFolder is $true and the package folder is not protected. ' + ($folderNotes -join ' ')) }
        # The permissions and the shares of the data, logs and reports folders (every mode, elevated or not): what differs from the rule is announced, and set back after the notice.
        $protectionNotes = @()
        if ($Mode -ne 'Status' -or -not $RestorePermissions) {
            try { $protectionNotes = @(Invoke-ExlDataFolderProtection -Settings $settings -Root $PSScriptRoot -Collecting:($Mode -eq 'Collect' -or $Collect) -CollectionEngine:($Mode -eq 'Collect')) }
            catch { $protectionNotes = @("Data folder protection: the permissions could not be checked ($(ConvertTo-ExlSafeText $_.Exception.Message))."); Write-ExlLog 'WARN' $protectionNotes[0] }
        }
        # Work files of an interrupted report are swept, and reports that outlive the database are counted (nothing is deleted).
        $housekeepingNotes = @()
        if ($Mode -in 'Collect', 'Report') {
            try {
                [void](Remove-ExlStaleWorkFile -Settings $settings)
                $housekeepingNotes = @(Get-ExlOldReportNote -Settings $settings)
            }
            catch { Write-ExlLog 'WARN' "Housekeeping of the work files and old reports failed: $($_.Exception.Message)" }
        }
        $startNotes = @($integrityWarnings | ForEach-Object { "Package integrity: $_" }) + @($settings.Warnings) + $folderNotes + $protectionNotes + $housekeepingNotes
        $addNotes = { param($Values) if ($startNotes.Count) { $Values['Checks'] = @('Warn', ("{0} warning(s) at the start (see above and the log file)" -f $startNotes.Count)) } }

        # ---- test of the e-mail settings (no database, no log file read) ------------------------------
        if ($Mode -eq 'MailCheck') {
            $m = $settings.Mail
            $banner = [ordered]@{}
            $banner['Mode'] = @('Info', 'MailCheck')
            $serverText = if ($m.SmtpServer) { "{0}:{1}" -f $m.SmtpServer, $m.Port } else { 'not set' }
            $banner['Server'] = @('Mail', ("{0} {1} encryption {2} {1} authentication {3}" -f $serverText, $dot, $m.Encryption, $m.Authentication))
            $banner['From'] = @('People', $(if ($m.From) { $m.From } else { 'not set' }))
            $toText = @(@($m.To | Where-Object { $_ }) + @($m.Cc | Where-Object { $_ } | ForEach-Object { "$_ (Cc)" })) -join ', '
            $banner['To'] = @('People', $(if ($toText) { $toText } else { 'not set' }))
            $banner['Log'] = @('Log', $logPath)
            Write-ExlBanner -Title 'Exchange Log Report' -Subtitle "Exchange Server SE $dot test of the e-mail settings" -Details $banner
            if ($modeNote) { Write-ExlItem Warn $modeNote }
            foreach ($n in @($ignored) + $startNotes) { Write-ExlItem Warn $n }
            $problems = @(Test-ExlMailReady -Settings $settings)
            if ($problems.Count) {
                $missing = [ordered]@{}
                $missing['Missing'] = @('Fail', (($problems | ForEach-Object { $_ -replace '\.$' }) -join '; '))
                $keys = @('Mail.SmtpServer', 'Mail.From', 'Mail.To') | Where-Object { ($problems -join ' ').Contains($_ + ' ') }
                Write-ExlErrorBlock -Title 'Test message not sent' -Values $missing -Cause 'The Mail section of the configuration is not complete.' `
                    -NextSteps @("Set $($keys -join ', ') in the section Mail of $(Split-Path $ConfigPath -Leaf).",
                        'Mail.Enabled can stay $false: -Mode MailCheck sends its test message whatever Mail.Enabled says.',
                        'User guide, chapter 3, step 7 (Option: receive the reports by e-mail).')
                $exitCode = 1; $runStatus = 'Completed'
                break
            }
            Initialize-ExlEngine -Root $PSScriptRoot
            $total = if ($Credential) { 2 } else { 1 }
            $step = 0
            if ($Credential) {
                $step++
                Write-ExlStep $step $total 'Saving the account of the SMTP server' -Icon File
                Save-ExlMailCredential -Settings $settings -Credential $Credential
                $who = if ($m.CredentialScope -eq 'Computer') { 'any account of this computer' } else { "$([Environment]::UserDomainName)\$([Environment]::UserName) on this computer only" }
                Write-ExlItem Ok ("{0} {1} {2} {1} password protected by DPAPI, readable by {3}" -f $m.CredentialFile, $dot, $Credential.UserName, $who) -Icon File
                if ($m.Authentication -eq 'Anonymous') { Write-ExlItem Warn "Mail.Authentication is 'Anonymous': the account is saved but not used." }
            }
            $step++
            Write-ExlStep $step $total "Sending a test message through $($m.SmtpServer):$($m.Port)" -Icon Mail
            $mail = Send-ExlTestMail -Settings $settings
            foreach ($l in $mail.Transcript) { Write-ExlDetail $l }
            foreach ($r in $mail.Refused) { Write-ExlItem Warn "Recipient refused: $r" }
            $values = [ordered]@{}
            $values['Server'] = @('Server', ("{0}:{1}" -f $m.SmtpServer, $m.Port))
            if ($mail.Sent -or $mail.Tls) { $values['TLS'] = @($(if ($mail.Tls) { 'Ok' } else { 'Warn' }), $(if ($mail.Tls) { $mail.Tls } else { 'none: the message travels in clear' })) }
            if ($mail.Certificate) { $values['Certificate'] = @('File', $mail.Certificate) }
            if ($mail.AuthenticationUsed) { $values['Account'] = @('People', $mail.AuthenticationUsed) }
            & $addNotes $values
            if ($mail.Sent) {
                $values['Message'] = @('Ok', ("{0} {1} {2} bytes {1} {3}" -f $mail.MessageId, $dot, (Format-ExlNumber $mail.MessageBytes), $mail.Response))
                Write-ExlSummary -Title 'Test message sent' -Values $values -Status $(if ($mail.Refused.Count) { 'Warn' } else { 'Ok' })
                $exitCode = if ($mail.Refused.Count) { 2 } else { 0 }
            }
            else {
                $advice = Get-ExlMailFailureAdvice -Settings $settings -Cause $mail.Cause -Error $mail.Error
                Write-ExlErrorBlock -Title 'Test message not sent' -Values $values -Cause $advice.Cause -Detail $mail.Error -NextSteps $advice.NextSteps
                $exitCode = 1
            }
            $runStatus = 'Completed'
            break
        }

        # ---- discovery of the log paths (no database, no log file read) ------------------------------
        if ($Mode -eq 'Discover') {
            $banner = [ordered]@{}
            $banner['Mode'] = @('Info', 'Discover')
            $localExchange = [bool]$env:ExchangeInstallPath -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\ExchangeServer\v15\Setup')
            $banner['Exchange'] = @('Server', $(if ($ConnectTo) { "remote PowerShell on $ConnectTo" } elseif ($localExchange -and -not $Credential) { 'Exchange Management Shell of this server (Windows PowerShell 5.1)' } else { "remote PowerShell (Windows PowerShell 5.1) on the first of $($settings.Servers.Name -join ', ') that answers" }))
            $banner['Paths'] = @('File', $settings.PathsFile)
            $banner['Log'] = @('Log', $logPath)
            Write-ExlBanner -Title 'Exchange Log Report' -Subtitle "Exchange Server SE $dot discovery of the log folders" -Details $banner
            foreach ($n in @($ignored) + $startNotes) { Write-ExlItem Warn $n }
            $found = Invoke-ExlDiscovery -Settings $settings -ConnectTo $ConnectTo -Credential $Credential
            $values = [ordered]@{}
            $mailbox = @($found.Found | Where-Object { $_ -notin $found.Edge })
            $text = @(if ($mailbox.Count) { "{0} mailbox server(s): {1}" -f $mailbox.Count, ($mailbox -join ', ') }
                if ($found.Edge.Count) { "{0} Edge Transport server(s): {1}" -f $found.Edge.Count, ($found.Edge -join ', ') }) -join " $dot "
            $values['Servers'] = @('Server', $text)
            if ($found.NotInConfig.Count) { $values['Add'] = @('Info', ("not in the configuration: " + (($found.NotInConfig | ForEach-Object { "@{ Name = '$_' }" }) -join ' '))) }
            if ($found.NotFound.Count) { $values['Unknown'] = @('Warn', ("in the configuration but not found in Exchange: " + ($found.NotFound -join ', '))) }
            $values['Warnings'] = @($(if ($found.Warnings.Count) { 'Warn' } else { 'Ok' }), $(if ($found.Warnings.Count) { "$($found.Warnings.Count) (see above and the log file)" } else { 'none' }))
            $values['File'] = @('File', $found.File)
            $values['Next'] = @('Info', '.\Run-Collector.cmd -Mode Collect')
            & $addNotes $values
            Write-ExlSummary -Title 'Log paths discovered' -Values $values -Status $(if ($found.Warnings.Count -or $found.NotFound.Count) { 'Warn' } else { 'Ok' })
            $exitCode = 0; $runStatus = 'Completed'
            break
        }
        # ---- permissions saved by a correction put back (no database, no log file read) ---------------
        if ($Mode -eq 'Status' -and $RestorePermissions) {
            $banner = [ordered]@{}
            $banner['Mode'] = @('Info', 'Status')
            $banner['File'] = @('File', $RestorePermissions)
            $banner['Log'] = @('Log', $logPath)
            Write-ExlBanner -Title 'Exchange Log Report' -Subtitle "Exchange Server SE $dot permissions put back" -Details $banner
            foreach ($n in @($ignored) + $startNotes) { Write-ExlItem Warn $n }
            $restored = Restore-ExlFolderPermission -File $RestorePermissions
            $values = [ordered]@{}
            $values['Restored'] = @('Ok', ("{0} folder(s) and file(s) put back as they were" -f $restored))
            $values['Next'] = @('Info', 'Security.DataFolderProtection = ''Warn'' keeps the tool from setting them back again')
            & $addNotes $values
            Write-ExlSummary -Title 'Permissions put back' -Values $values -Status Ok
            $exitCode = 0; $runStatus = 'Completed'
            break
        }
        Initialize-ExlEngine -Root $PSScriptRoot -Collection:($Mode -eq 'Collect')

        $period = if ($Mode -eq 'Report') { Resolve-ExlPeriod -Range $Range -Month $Month -Date $Date -Start $Start -End $End -Zone $zone }
        # A report reads the database; it reads the new log lines first only when the data is too old for the period
        # (Report.MaxDataAgeMinutes), or with -Collect. The hourly scheduled collection keeps the data fresh.
        $collecting = $Mode -eq 'Collect'
        $data = $null
        if ($Mode -eq 'Report') {
            $data = Resolve-ExlReportCollection -Settings $settings -Period $period -Collect:$Collect -NoCollect:$NoCollect
            $collecting = $data.Collect
            if ($collecting -and -not $Collect) {
                # Decided by the age of the data: never wait for, nor fail on, a collection that is running.
                $lock = Enter-ExlLock -Path ($settings.Storage.DatabasePath + '.lock') -NoWait
                if (-not $lock) {
                    $collecting = $false
                    $owner = try { [IO.File]::ReadAllText($settings.Storage.DatabasePath + '.lock') } catch { 'another execution' }
                    $data.Text = "$($data.Text -replace ': the new log lines are read first', '') $dot a collection is running ($owner): the report uses the data already collected"
                }
            }
        }
        # The report is sent by e-mail when Mail.Enabled is $true, or when -SendMail says so (-SendMail:$false never sends).
        $mailing = $Mode -eq 'Report' -and $(if ($PSBoundParameters.ContainsKey('SendMail')) { [bool]$SendMail } else { $settings.Mail.Enabled })
        $totalSteps = switch ($Mode) { 'Status' { 2 } 'Collect' { 4 } default { $(if ($collecting) { 5 } else { 2 }) + $(if ($mailing) { 1 } else { 0 }) } }
        $banner = [ordered]@{}
        $banner['Mode'] = @('Info', ($Mode + $(if ($period) { " $dot $ReportType $dot $Range" } else { '' })))
        if ($period) { $banner['Period'] = @('Calendar', "$(Format-ExlRange $period.StartMs $period.EndMs $zone)  ($($settings.Report.TimeZone), end excluded)") }
        $banner['Servers'] = @('Server', ($servers.Name -join ', '))
        # The banner is also written to the execution log: an anonymised export never names the accounts there.
        if ($User) { $banner['Users'] = @('People', $(if ($Anonymised -and $Mode -eq 'Report') { "{0} account(s), not named in an anonymised export" -f @($User).Count } else { $User -join ', ' })) }
        $banner['Database'] = @('Database', $settings.Storage.DatabasePath)
        if ($data) { $banner['Data'] = @($(if ($data.NoData) { 'Warn' } elseif ($collecting) { 'Download' } else { 'Clock' }), $data.Text) }
        if ($mailing) { $banner['Mail'] = @('Mail', ("to {0} through {1}" -f (@($settings.Mail.To) -join ', '), $settings.Mail.SmtpServer)) }
        $banner['Paths'] = @('Folder', $(if ($settings.Discovery) { "found by -Mode Discover on $($settings.Discovery.When.Substring(0, [Math]::Min(16, $settings.Discovery.When.Length)).Replace('T', ' '))" } else { 'default folders (run -Mode Discover to check them)' }))
        $banner['Log'] = @('Log', $logPath)
        Write-ExlBanner -Title 'Exchange Log Report' -Subtitle "Exchange Server SE $dot usage and troubleshooting from the server logs" -Details $banner
        foreach ($n in @($ignored) + $startNotes) { Write-ExlItem Warn $n }
        if ($settings.Discovery -and $settings.Discovery.Collector -and $settings.Discovery.Collector -ne [Environment]::MachineName.ToUpperInvariant()) {
            Write-ExlItem Warn "The paths file was written on $($settings.Discovery.Collector): run -Mode Discover on this computer."
        }

        if ($data -and $data.NoData) {
            throw ("No collection in the database yet: run '.\Run-Collector.cmd -Mode Collect' first (it reads the last {0} days of logs; then schedule it every hour), or add -Collect to this command." -f $settings.Collection.BackfillDays)
        }

        # A collection needs room: below Storage.MinFreeSpaceMB it warns, or (Storage.FreeSpaceAction = 'Stop') stops before anything is read or written.
        if ($collecting) { [void](Test-ExlFreeSpace -Settings $settings) }

        # ---- step 1: database ------------------------------------------------------------------------
        $step = 1
        Write-ExlStep $step $totalSteps 'Opening the database' -Icon Database
        if (-not $collecting -and -not (Test-Path -LiteralPath $settings.Storage.DatabasePath)) {
            Write-ExlItem Info 'No database yet: the first collection (-Mode Collect) creates it.'
            $readyValues = [ordered]@{
                Config  = @('Ok', "valid $dot $($settings.Servers.Count) server(s)")
                Engine  = @('Ok', 'ready')
                Next    = @('Info', '.\Run-Collector.cmd -Mode Collect')
            }
            & $addNotes $readyValues
            Write-ExlSummary -Title 'Ready for the first collection' -Values $readyValues -Status Ok
            $exitCode = 0; $runStatus = 'Completed'
            break
        }
        if ($collecting -and -not $lock) { $lock = Enter-ExlLock -Path ($settings.Storage.DatabasePath + '.lock') }
        $store = Open-ExlStore -Settings $settings -ReadOnly:(-not $collecting)
        # The start of a report checks the last seal of the integrity ledger (milliseconds) and says so only when something is wrong.
        if ($Mode -eq 'Report') {
            $integrityState = Get-ExlIntegrityState -Store $store -Settings $settings
            if (-not $integrityState.Valid) { foreach ($line in $integrityState.Lines) { Write-ExlItem Warn $line } }
        }
        if ($collecting) {
            $closed = $store.CloseAbandonedRuns()
            if ($closed) { Write-ExlItem Warn "$closed earlier execution(s) had been interrupted; their files resume where they stopped." }
            # The account is recorded as a security identifier: the data folder protection finds the accounts that collect from it, whatever the language of Windows.
            $runId = $store.StartRun($Mode, [Environment]::MachineName, $accountSid, (Get-Module ExchangeLogReport).Version.ToString(3))
            # The snapshots that -Mode Discover wrote since the last collection go into the database before anything is read.
            Import-ExlDirectorySnapshot -Store $store -Settings $settings
        }
        Write-ExlItem Ok ("{0} {1} {2}" -f $settings.Storage.DatabasePath, $dot, (Format-ExlBytes $store.FileBytes))

        if ($Mode -eq 'Status') {
            Write-ExlStep 2 $totalSteps 'Collected data' -Icon Chart
            Show-ExlStatus -Store $store -Settings $settings
            Show-ExlProtectionStatus -Store $store -Settings $settings -VerifyIntegrity:$VerifyIntegrity
            Show-ExlHostHealth -Store $store -Settings $settings
            if ($CreateTasks) { [void](Invoke-ExlTaskSetup -Settings $settings -Root $PSScriptRoot) }
            $exitCode = 0; $runStatus = 'Completed'
            break
        }

        # The scheduled tasks and the Discover directory: warnings of the collection (screen and log file) or lines of the log file of a report, and the
        # header of the report. They never change the exit code.
        $health = Get-ExlHostHealth -Settings $settings -Store $store -Collecting:$collecting
        Write-ExlHostHealth -Health $health -OnlyProblems:$collecting -LogOnly:(-not $collecting)

        # ---- steps 2-3: access check and collection ---------------------------------------------------------
        $incomplete = $false
        if ($collecting) {
            $step++
            Write-ExlStep $step $totalSteps 'Checking access to the servers and their log folders' -Icon Server
            $here = [Environment]::MachineName.ToUpperInvariant()
            foreach ($s in $servers) {
                $local = $s.Name -eq $here
                if ((Resolve-ExlServerRole -Server $s -Local:$local) -eq 'Edge') {
                    # Edge Transport: no IIS, HttpProxy, MAPI, ActiveSync, POP3 or IMAP4 to check or read.
                    $how = @{ Configuration = 'set in the configuration'; Discover = 'recorded by -Mode Discover'; Detected = 'detected' }[$s.RoleOrigin]
                    Write-ExlItem Info "$($s.Name): Edge Transport server ($how): SMTP protocol logs and message tracking only." -Icon Server
                }
                else {
                    # The IIS settings are read at every collection: a log folder moved since -Mode Discover is followed.
                    $notes = @(Test-ExlIisSites -Server $s -Local:$local -Sources $settings.Sources)
                    foreach ($n in $notes) { Write-ExlItem $n.Status "$($s.Name): $($n.Text)" }
                    if (@($notes | Where-Object { $_.Drift -or $_.Status -eq 'Warn' }).Count) { $incomplete = $true }
                }
                $problems = @(Test-ExlServerAccess -Server $s -Settings $settings)
                if ($problems.Count) { foreach ($p in $problems) { Write-ExlItem Warn "$($s.Name): $p" }; $incomplete = $true }
                else { Write-ExlItem Ok "$($s.Name): log folders readable ($(Get-ExlPathOrigin $s))" }
            }
            $step++
            Write-ExlStep $step $totalSteps 'Reading the new log lines' -Icon Download
            $collection = Invoke-ExlCollection -Store $store -Settings $settings -RunId $runId -Servers $servers
            if ($collection.Errors -or $collection.Unreachable.Count -or $collection.Stale.Count -or $collection.Warnings.Count) { $incomplete = $true }
            foreach ($s in $collection.Stale) { Write-ExlItem Warn "$s. Logging stopped, or the logs were moved: run -Mode Discover." }
            $noisePercent = if ($collection.Lines) { 100.0 * $collection.Noise / $collection.Lines } else { 0 }
            Write-ExlItem Ok ("{0} {5} {1} read {5} {2} {5} {3} kept {5} noise removed {4:0.0}%" -f (Format-ExlCount $collection.Files 'file'), (Format-ExlBytes $collection.Bytes),
                (Format-ExlCount $collection.Lines 'line'), (Format-ExlNumber $collection.Kept), $noisePercent, $dot)
            if ($collection.Recovered) { Write-ExlItem Info ("{0} failed request(s) followed by a success of the same user: marked as recovered." -f (Format-ExlNumber $collection.Recovered)) }
            $top = @($collection.NoiseReasons.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5)
            if ($top.Count) { Write-ExlItem Info ('Main noise: ' + (($top | ForEach-Object { '{0} ({1})' -f $_.Key, (Format-ExlNumber $_.Value) }) -join ', ')) -Icon Filter }
            $step++
            Write-ExlStep $step $totalSteps 'Retention and maintenance' -Icon Broom
            $purge = Invoke-ExlRetention -Store $store -Settings $settings
            Write-ExlItem Ok ("Retention {0} (details {1}): {2} deleted {4} database {3}" -f (Format-ExlCount $settings.Storage.RetentionDays 'day'), (Format-ExlCount $settings.Storage.DetailRetentionDays 'day'), (Format-ExlCount ($purge.Total) 'row'), (Format-ExlBytes $store.FileBytes), $dot)
        }

        if ($Mode -eq 'Collect') {
            $store.EndRun($runId, $(if ($incomplete) { 'Incomplete' } else { 'Completed' }), $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
            # The run is closed with one signed seal of what it wrote; a failure is a note, never an exit code.
            $seal = Invoke-ExlIntegritySeal -Store $store -Settings $settings -RunId $runId -Counters @{ files = $collection.Files; bytes = $collection.Bytes; lines = $collection.Lines; kept = $collection.Kept; noise = $collection.Noise }
            foreach ($n in $seal.Info) { Write-ExlItem Info $n }
            foreach ($n in $seal.Warnings) { Write-ExlItem Warn $n }
            $runId = $null
            $collectValues = [ordered]@{
                Servers  = @('Server', ($servers.Name -join ', '))
                Read     = @('Download', ("{0} in {1}" -f (Format-ExlBytes $collection.Bytes), (Format-ExlCount $collection.Files 'file')))
                Kept     = @('Ok', ("{0} of real activity {1} {2} removed as noise" -f (Format-ExlCount $collection.Kept 'line'), $dot, (Format-ExlCount $collection.Noise 'line')))
                Database = @('Database', (Format-ExlBytes $store.FileBytes))
                Duration = @('Clock', (Format-ExlDuration $clock.Elapsed.TotalSeconds))
            }
            & $addNotes $collectValues
            Write-ExlSummary -Title $(if ($incomplete) { 'Collection finished with warnings' } else { 'Collection complete' }) -Values $collectValues -Status $(if ($incomplete) { 'Warn' } else { 'Ok' })
            $exitCode = if ($incomplete) { 2 } else { 0 }
            $runStatus = 'Completed'
            break
        }

        # ---- last step: report ------------------------------------------------------------------------
        $step++
        if (-not $collecting) {
            # Role of each server (an Edge report has its own layout); the collection has already resolved it.
            # Without collection the servers are not contacted: the role comes from the data already collected.
            $here = [Environment]::MachineName.ToUpperInvariant()
            foreach ($s in $servers) { [void](Resolve-ExlServerRole -Server $s -Local:($s.Name -eq $here) -Store $store) }
        }
        Write-ExlStep $step $totalSteps "Building the $($ReportType.ToLowerInvariant()) report" -Icon Report
        $report = New-ExlReport -Store $store -Settings $settings -Period $period -ReportType $ReportType -User $User -Server $Server -IncludeRoutingDetails $settings.Report.IncludeRoutingDetails -IncludeSessionDetails $settings.Report.IncludeSessionDetails -Anonymised:$Anonymised -Health $health
        foreach ($f in $report.Files) { Write-ExlItem Ok ("{0}  {1} {2} {3}" -f (Split-Path $f.Path -Leaf), (Format-ExlCount $f.Rows 'row'), $dot, (Format-ExlBytes $f.Bytes)) -Icon File }
        if ($report.HtmlDataFolder) { Write-ExlItem Ok ("{0}  {1} {2} {3}" -f (Split-Path $report.HtmlDataFolder -Leaf), (Format-ExlCount $report.HtmlDataFiles 'file'), $dot, (Format-ExlBytes $report.HtmlDataBytes)) -Icon File }
        if ($runId) {
            $store.EndRun($runId, $(if ($incomplete) { 'Incomplete' } else { 'Completed' }), $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
            $seal = Invoke-ExlIntegritySeal -Store $store -Settings $settings -RunId $runId -Counters @{ files = $collection.Files; bytes = $collection.Bytes; lines = $collection.Lines; kept = $collection.Kept; noise = $collection.Noise }
            foreach ($n in $seal.Info) { Write-ExlItem Info $n }
            foreach ($n in $seal.Warnings) { Write-ExlItem Warn $n }
            $runId = $null
        }
        try { Invoke-ExlReportRetention -Settings $settings } catch { Write-ExlItem Warn "Report retention: $($_.Exception.Message)" }
        $c = $report.Counts
        $edgeReport = $c.ContainsKey('smtpdestinations')
        # The messages dataset also holds one row per mail refused during the SMTP conversation, which has no Message-ID and is no message.
        $refusedNoMessage = if ($c.ContainsKey('messagesRefusedSmtp')) { [long]$c['messagesRefusedSmtp'] } else { 0L }
        $messageParts = @((Format-ExlCount ($c['messages'] - $refusedNoMessage) 'message')) + @(if ($refusedNoMessage) { "$(Format-ExlNumber $refusedNoMessage) refused during SMTP" }) + @(Format-ExlCount $c['smtp'] 'SMTP transaction')
        $periodText = Format-ExlRange $period.StartMs $period.EndMs $zone

        # ---- e-mail -------------------------------------------------------------------------------------
        $collectionWarnings = $incomplete
        $mail = $null
        if ($mailing) {
            $step++
            Write-ExlStep $step $totalSteps 'Sending the report by e-mail' -Icon Mail
            $problems = @(Test-ExlMailReady -Settings $settings)
            if ($problems.Count) { Write-ExlItem Warn ('The report is not sent: ' + ($problems -join ' ')); $incomplete = $true }
            else {
                try { $mail = Send-ExlReportMail -Settings $settings -Report $report -Period $periodText -ReportType $ReportType -Range $Range -Title $report.Title }
                catch { $mail = [pscustomobject]@{ Sent = $false; Error = $_.Exception.Message; Refused = @(); Tls = $null; AuthenticationUsed = $null } }
                if ($mail.Sent) {
                    $attached = if (@($mail.Attached).Count) { (@($mail.Attached) -join ', ') + ' attached' } elseif ($mail.OmittedBytes) { 'report not attached' } else { 'no attachment' }
                    Write-ExlItem Ok ("Sent to {0} {1} {2} {1} {3} {1} {4}" -f ((@($settings.Mail.To) + @($settings.Mail.Cc)) -join ', '), $dot, $(if ($mail.Tls) { $mail.Tls } else { 'no TLS' }), $mail.AuthenticationUsed, $attached) -Icon Mail
                    if ($mail.OmittedBytes) { Write-ExlItem Info ("The report ({0}) is larger than Mail.MaxAttachmentMB ({1} MB): not attached, the message gives its folder." -f (Format-ExlBytes $mail.OmittedBytes), $settings.Mail.MaxAttachmentMB) }
                    foreach ($r in $mail.Refused) { Write-ExlItem Warn "Recipient refused: $r"; $incomplete = $true }
                }
                else { Write-ExlItem Warn ("The report was not sent by e-mail: {0} (-Mode MailCheck shows the SMTP conversation)." -f $mail.Error); $incomplete = $true }
            }
        }
        $values = [ordered]@{}
        $values['Period'] = @('Calendar', $periodText)
        $values['Servers'] = @('Server', ("{0} in the report{1}" -f (Format-ExlNumber $c['servers']), $(if ($edgeReport) { " $dot Edge Transport (mail flow only)" } else { '' })))
        if ($edgeReport) {
            $values['Clients'] = @('Mail', ("{0} SMTP client(s) {1} {2} SMTP destination(s)" -f (Format-ExlNumber $c['smtpclients']), $dot, (Format-ExlNumber $c['smtpdestinations'])))
            if ($ReportType -eq 'Detailed') { $values['Messages'] = @('Mail', ($messageParts -join " $dot ")) }
        }
        else {
            $values['Users'] = @('People', ("{0} real user(s)" -f (Format-ExlNumber $c['users'])))
            if ($ReportType -eq 'Detailed') {
                $values['Sessions'] = @('People', ("{0} client session(s) {1} {2} with failures" -f (Format-ExlNumber $c['sessions']), $dot, (Format-ExlNumber $c['sessionsWithFailures'])))
                $values['Issues'] = @('Warn', ("{0} failed or slow request(s) kept" -f (Format-ExlNumber $c['issues'])))
                $values['Messages'] = @('Mail', (($messageParts -join " $dot ") + " from " + (Format-ExlCount $c['smtpclients'] 'SMTP client')))
            }
        }
        $values['Folder'] = @('Folder', $report.Folder)
        if ($report.HtmlPath) { $values['Open'] = @('Report', $report.HtmlPath) }
        if ($mail) { $values['Mail'] = @($(if ($mail.Sent) { 'Mail' } else { 'Warn' }), $(if ($mail.Sent) { 'sent to ' + ((@($settings.Mail.To) + @($settings.Mail.Cc)) -join ', ') } else { 'not sent' })) }
        $values['Duration'] = @('Clock', (Format-ExlDuration $clock.Elapsed.TotalSeconds))
        & $addNotes $values
        $mailFailed = $mailing -and -not ($mail -and $mail.Sent -and -not @($mail.Refused).Count)
        $title = if ($collectionWarnings -and $mailFailed) { 'Report ready (collection incomplete, e-mail not sent)' } elseif ($collectionWarnings) { 'Report ready (collection incomplete)' } elseif ($mailFailed) { 'Report ready (e-mail not sent)' } else { 'Report ready' }
        Write-ExlSummary -Title $title -Values $values -Status $(if ($incomplete) { 'Warn' } else { 'Ok' })
        $exitCode = if ($incomplete) { 2 } else { 0 }
        $runStatus = 'Completed'
    } while ($false)
}
catch {
    # The module may not be loaded yet (a package refused by its verifier): the control characters are replaced here, line breaks kept.
    $text = if (Get-Command Resolve-ExlFailureMessage -ErrorAction SilentlyContinue) { Resolve-ExlFailureMessage -Exception $_.Exception -DatabasePath $(if ($settings) { $settings.Storage.DatabasePath }) } else { $_.Exception.Message }
    $message = [regex]::Replace($text, '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F\u2028\u2029]', '?')
    Write-Host ''
    Write-Host ("  ERROR: {0}" -f $message) -ForegroundColor Red
    try { Write-ExlLog 'ERROR' ($message + [Environment]::NewLine + $_.ScriptStackTrace) } catch { }
    if ($runId -and $store) { try { $store.EndRun($runId, 'Failed', 0, 0, 0, 0, 0, $message) } catch { } }
    $exitCode = 1
}
finally {
    if ($store) { $store.Dispose() }
    if ($lock) { Exit-ExlLock $lock }
    try {
        if ($eventStarted) { Write-ExlEvent 1001 $(if ($exitCode -eq 0) { 'Information' } elseif ($exitCode -eq 2) { 'Warning' } else { 'Error' }) ("Run ended: mode {0}, exit code {1}, {2:0} s." -f $Mode, $exitCode, $clock.Elapsed.TotalSeconds) }
    } catch { }
    try { Write-ExlLog 'INFO' ("End: {0}, exit code {1}, {2:0.0} s" -f $runStatus, $exitCode, $clock.Elapsed.TotalSeconds); Stop-ExlLog } catch { }
    [Threading.Thread]::CurrentThread.CurrentCulture = $previousCulture
}
exit $exitCode

# SIG # Begin signature block
# MIIolgYJKoZIhvcNAQcCoIIohzCCKIMCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCCthpwSpC4g53j9
# 7gF2vNswNPAEdwBnyiUBojRXrNlW0aCCIYYwggZyMIIEWqADAgECAghkM1HTxzif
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
# hiGwQoxD024hcGo8lTZ3WXlCezi/ZYtJ6AhOCaOP1pEwDQYJKoZIhvcNAQEBBQAE
# ggIAjnIK9eF0VHN4LJyNybrWyEWMNeo19Cqbqcf5HOXPPEEUxWUY45tfXbWR29kN
# 1/C80WG80HSMZW+LQzj3VzCKPLZ4Il/YDDwHtwwTiDMBH+XB/F6REiUSRxFD0mSy
# Bw3VhsDPfsULSxbBrmMk6NTIAW0WlQyzJ1IyJ8nlnLaXzycUO9z84xjeev7u6+/9
# iATkMkjKicpbXgplhDSqfZTq9jAKCiN0lxYdXMGqLT1yioXJWAONOebBmfLlY8WZ
# RpTEqUchGso6YKH/0OrILyjsJ23qwV+xEODU5jx6ogJunXkjlzT6xOZyBgamXb64
# AYCbOA5cLTbG+dQ3SbNa2ulA0zlrE6xBKBDwSikukHlGgZTc24w0Ce+UOVz9/rv4
# 45yd62Ndm/UfnIsUCHdPuV33dGOrqqg6/lMcrCrTAetQBGgr/2mBHE+X8XYi21a4
# gytDEnM2J+wZRGw401pQEeYVkB1IpktfI/MRlozuE+e3xhXFYw9hfC9MNFY0/K1z
# OAz5uC16QYUfSyFRop8rFRdONkG0T8drbTzH8kkr1x8yybqlKIczcMQ+HxLdv44n
# 6fdfXuhAGBcwwCMdG4eHQKtf7n9vYzCSmjg+JZq2s4yMCeQVnYbHG/d03pQT/I19
# HZqliuL9WPkni5AYVWzbRpLsSvPGmr0F4Zrrw7Z0Y4QUO8ChggMjMIIDHwYJKoZI
# hvcNAQkGMYIDEDCCAwwCAQEwajBVMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2Vj
# dGlnbyBMaW1pdGVkMSwwKgYDVQQDEyNTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1w
# aW5nIENBIFI0MQIRAOdO8lWwUE/626bf9/yLoxUwDQYJYIZIAWUDBAICBQCgeTAY
# BgkqhkiG9w0BCQMxCwYJKoZIhvcNAQcBMBwGCSqGSIb3DQEJBTEPFw0yNjExMzAw
# NTA2MDhaMD8GCSqGSIb3DQEJBDEyBDAAaWJdnmUax264HllCzKQccNVxTsivGIr7
# gZCy2Nzv2bm9gN6h1NiD5LOoOIATGigwDQYJKoZIhvcNAQEBBQAEggIApakCBKVc
# dNaEcfCGz6j9F3+yGGCvjBClSjBGo0Q7bmQQo59RlK4fr5dLaf4Wu3hTwjMH7e7Y
# ORshKD010QE4iyjV7tWaN6nveiMFMmbyQvr/bi3zsl5fRCMCQzBuxbxg9YPdG6kh
# g4JEybwdSG5uieA3YYrikDDJdmTrUDPSdrlqU9ioEcjEmLJp0N4ij1rVeyuI15G8
# 4NxvIr5pe/Z0scY8UKjCEUBZ2EsdrZJp6hOiFqxJOKrArs3NVJlg8112w9Fp+9uH
# v8WJSheYNNRKoM48666SQSeMIjF+f62LasSmj+ioyLo8I8TpchLnH/mkRJTzgzXk
# MSvmbINsuHjvjC7KutCFYQdk/+PXwviIHnrassl0+CqYHNF68nW25SZPy8jYygbx
# jVUhx++vim1X7A52c+SC8/8VvKzk2wO8bhyuWeB1HqNiXfocRvZ+gHCXn6E95KtB
# yo4YCQwmbA5u1Hc4ZL8mvGGjWtOS+z6sFQTUYe8ATNonPe2TVFYu1sfhORpYqrND
# r4aoQ+LX75CM0j/f5xl2SQ/dN5mW31Sw4FmnQAHqEWb0TrkWGNMlmWzUQnaCBDNU
# dr2K4Ui34yaHY4Mk40/PMXjEy01eaxqzSnqa/19uzB+ITgKQhsJsrQn45Ka9k6PF
# vfdlaDfogQAH0+4jkQyZaC5FKTGOBS++QAY=
# SIG # End signature block
