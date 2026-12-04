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
                  counted by reason. Schedule it every hour: -Mode Collect (another rhythm: -CreateTasks with -CollectionIntervalHours). The first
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
    or at the rhythm of -CollectionIntervalHours, the daily report at 07:00, the monthly report on the 1st at 07:00), as SYSTEM, from this
    folder. A task that exists is never changed. It needs a PowerShell window run as administrator; where it cannot create a task it changes
    nothing and shows the schtasks command that does. Off unless asked.

.PARAMETER CollectionIntervalHours
    Status mode, with -CreateTasks: how often the collection task runs, in hours: 1, 2, 3, 4, 6, 8, 12 or 24 (they divide a day, so the
    collection runs at the same hours every day; 24 is once a day at 06:00). Default: 1. There is still one collection task, with another
    repetition. A collection task that exists is never changed: with another rhythm, the commands that delete it and create it again are
    shown. Reports and the Portal then show data up to that many hours old; Report.MaxDataAgeMinutes is best set to the interval in
    minutes plus 30 (developer guide, chapter 7).

.PARAMETER CounterSetCommands
    Status mode: prints, and does nothing else, the text that creates the collector set of the performance counters on each Exchange server: the servers of the
    configuration with their role, then the blocks to paste in Windows PowerShell, run as administrator, on each server (Create, Check, and the two steps of Remove).
    The tool creates nothing, changes nothing and contacts no server. Needed once per server before Sources.PerformanceCounters is turned on.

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
    .\Invoke-ExchangeLogReport.ps1 -Mode Status -CreateTasks -CollectionIntervalHours 2
    Creates the tasks that do not exist yet, with the collection every 2 hours instead of every hour.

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
    .\Invoke-ExchangeLogReport.ps1 -Mode Status -CounterSetCommands
    Prints the blocks that create the collector set of the performance counters, to paste on each Exchange server (nothing is created, no server is contacted).

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Mode MailCheck
    Checks the Mail section: TLS, authentication and a test message to Mail.To.

.EXAMPLE
    .\Invoke-ExchangeLogReport.ps1 -Range PreviousMonth -SendMail
    Usage report of the previous month, sent by e-mail (monthly scheduled task).

.NOTES
    Author  : Nicolas Fabert
    Version : 3.3.0
    Exit codes : 0 = success, 1 = failure, 2 = finished with warnings (a server, a folder or a file could not
                 be read, a source is stale, the IIS log folders changed since -Mode Discover, or the report
                 could not be sent by e-mail).
    Documentation : docs\ExchangeLogReport-UserGuide.html (user guide: prerequisites, everyday commands) and
                    docs\ExchangeLogReport-Guide.html (developer guide)
    Runtime : every start by the bundled PowerShell (powershell\pwsh.exe) has the settings that the package writes into
              powershell\pwsh.runtimeconfig.json: tiered profile-guided optimization off, a generation 0 budget of 32 MB
              for the garbage collector, and startup hooks off (DOTNET_STARTUP_HOOKS is ignored). A start by another
              PowerShell has none of them.
    Launcher : Run-Collector.cmd starts this script with the server garbage collector (DOTNET_gcServer=1,
               DOTNET_GCHeapCount=4, DOTNET_GCNoAffinitize=1) and leaves the generation 0 budget to that collector
               (DOTNET_GCgen0MaxBudget=0). Start-Portal.cmd sets nothing more.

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
    # -Mode Status -CreateTasks: how often the collection task runs, in hours.
    [ValidateSet(1, 2, 3, 4, 6, 8, 12, 24)][int]$CollectionIntervalHours = 1,
    # -Mode Status: print the blocks that create, check and remove the collector set of the performance counters on a server (nothing is created, no server is contacted).
    [switch]$CounterSetCommands,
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
$script:VerifiedPowerShellFiles = @('Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src\Test-PackageIntegrity.ps1', 'src\Get-ExlExchangeSettings.ps1',
    'Start-Setup.ps1', 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1')
function Lock-PackageFiles {
    <#
        Holds the verifier, the PowerShell files that the signed manifest lists and the manifest itself, from before the signature of the verifier is judged until the process
        ends. Each is opened for reading with a sharing that denies writing and deleting, its final path on the volume is compared with the path under the package root
        (GetFinalPathNameByHandleW against GetLongPathNameW, so a junction or symlink cannot redirect the open to another folder), and the streams are committed to the process
        (application-domain data 'ExchangeLogReport.HeldFiles') only once every file is open and verified: on any failure every stream opened by this call is disposed.
        A file that another process holds for a moment is tried again after 25, 50, 100, 200, 400, 400 and 400 ms, only for access denied (0x80070005) and a sharing
        violation (0x80070020): the bounds of Invoke-ExlWorkStep in the module, which is not loaded yet. Every refusal carries an identifier (PackageFileMissing,
        PackageFileLocked, PackageFileRedirected). The same text is in the three entry scripts and in the module.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $api = Get-Variable -Name FinalPathApi -Scope Script -ValueOnly -ErrorAction Ignore
    if ($null -eq $api) {
        $module = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly([Reflection.AssemblyName]::new('FinalPath'), [Reflection.Emit.AssemblyBuilderAccess]::Run).DefineDynamicModule('FinalPath')
        $native = $module.DefineType('Native', 'Public, Abstract, Sealed')
        foreach ($call in @(@('GetFinalPathNameByHandleW', [uint32], @([IntPtr], [IntPtr], [uint32], [uint32])), @('GetLongPathNameW', [uint32], @([string], [IntPtr], [uint32])))) {
            $method = $native.DefinePInvokeMethod($call[0], 'kernel32.dll', $call[0], 'Public, Static, PinvokeImpl', 'Standard', $call[1], [type[]]$call[2], 'Winapi', 'Unicode')
            $method.SetImplementationFlags('PreserveSig')
        }
        $api = $native.CreateType()
        Set-Variable -Name FinalPathApi -Scope Script -Value $api
    }
    $domain = [AppDomain]::CurrentDomain
    $table = $domain.GetData('ExchangeLogReport.HeldFiles')
    if ($null -eq $table) {
        $table = [Collections.Concurrent.ConcurrentDictionary[string, IO.FileStream]]::new([StringComparer]::OrdinalIgnoreCase)
        $domain.SetData('ExchangeLogReport.HeldFiles', $table)
    }
    $delays = 25, 50, 100, 200, 400, 400, 400
    $opened = [Collections.Generic.List[object]]::new()
    try {
        foreach ($name in @($script:VerifiedPowerShellFiles) + 'PackageIntegrity.psd1') {
            $path = [IO.Path]::GetFullPath([IO.Path]::Combine($Root, $name))
            if ($table.ContainsKey($path)) { continue }
            $stream = $null
            for ($attempt = 0; ; $attempt++) {
                try { $stream = [IO.FileStream]::new($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4096, [IO.FileOptions]::None); break }
                catch {
                    $cause = $_.Exception
                    while ($cause.InnerException -and $cause -isnot [IO.IOException] -and $cause -isnot [UnauthorizedAccessException]) { $cause = $cause.InnerException }
                    $code = [int]($cause.HResult -band 0xFFFF)
                    if ($cause -is [IO.FileNotFoundException] -or $cause -is [IO.DirectoryNotFoundException]) { throw "Package integrity [PackageFileMissing]: $name is not there (Windows error $code), so the package cannot be verified." }
                    if (($cause -is [IO.IOException] -or $cause -is [UnauthorizedAccessException]) -and ($cause.HResult -in -2147024891, -2147024864) -and $attempt -lt $delays.Count) { Start-Sleep -Milliseconds $delays[$attempt]; continue }
                    throw "Package integrity [PackageFileLocked]: $name cannot be held open for reading (Windows error $code), so the package cannot be verified."
                }
            }
            $opened.Add(@($path, $stream))
            $handle = $stream.SafeFileHandle.DangerousGetHandle()
            $chars = $api::GetFinalPathNameByHandleW($handle, [IntPtr]::Zero, 0u, 0u)
            if ($chars -eq 0u) { throw "Package integrity [PackageFileRedirected]: the final path of $name cannot be read (Windows error $([Runtime.InteropServices.Marshal]::GetLastSystemError())), so the package cannot be verified." }
            $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal([int]($chars * 2u))
            try {
                $written = $api::GetFinalPathNameByHandleW($handle, $buf, $chars, 0u)
                if ($written -eq 0u -or $written -ge $chars) { throw "Package integrity [PackageFileRedirected]: the final path of $name cannot be read (Windows error $([Runtime.InteropServices.Marshal]::GetLastSystemError())), so the package cannot be verified." }
                $final = [Runtime.InteropServices.Marshal]::PtrToStringUni($buf, [int]$written)
            }
            finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($buf) }
            if ($final.StartsWith('\\?\UNC\', [StringComparison]::OrdinalIgnoreCase)) { $final = '\\' + $final.Substring(8) }
            elseif ($final.StartsWith('\\?\', [StringComparison]::Ordinal)) { $final = $final.Substring(4) }
            $expected = $path
            $longChars = $api::GetLongPathNameW($path, [IntPtr]::Zero, 0u)
            if ($longChars -gt 0u) {
                $longBuf = [Runtime.InteropServices.Marshal]::AllocHGlobal([int]($longChars * 2u))
                try {
                    $longWritten = $api::GetLongPathNameW($path, $longBuf, $longChars)
                    if ($longWritten -gt 0u -and $longWritten -lt $longChars) { $expected = [Runtime.InteropServices.Marshal]::PtrToStringUni($longBuf, [int]$longWritten) }
                }
                finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($longBuf) }
            }
            if (-not [string]::Equals($final, $expected, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Package integrity [PackageFileRedirected]: $name resolves to another path, so the package cannot be verified."
            }
        }
        foreach ($pair in $opened) { if (-not $table.TryAdd($pair[0], $pair[1])) { $pair[1].Dispose() } }
    }
    catch {
        foreach ($pair in $opened) { $pair[1].Dispose() }
        throw
    }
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
            # The files that are checked are held first and until the process ends: what is judged below is what is executed and imported afterwards.
            try { Lock-PackageFiles -Root $PSScriptRoot }
            catch { Write-PackageRefusalEvent -ConfigFile $ConfigPath -Message $_.Exception.Message; throw }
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
                    Files = @($integrityResult[0].Verified); Hashed = @($integrityResult[0].Hashed); Distribution = (-not $DevelopmentMode) })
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
                $portalNotes = @(Invoke-ExlDataFolderProtection -Settings $protection -Root $PSScriptRoot -PortalEngine)
            }
            catch { Write-Warning ("Data folder protection: the permissions could not be checked ({0})." -f $_.Exception.Message) }
            $zoneId = 'Romance Standard Time'
            if ($data.ContainsKey('Report') -and $data.Report.ContainsKey('TimeZone') -and $data.Report.TimeZone) { $zoneId = [string]$data.Report.TimeZone }
            $longRunning = $null
            if ($data.ContainsKey('Collection') -and $data.Collection -is [hashtable] -and $data.Collection.ContainsKey('LongRunningPatterns')) { $longRunning = [string[]]@($data.Collection.LongRunningPatterns | Where-Object { $_ -is [string] }) }
            $decommissionServers = $null
            if ($data.ContainsKey('Report') -and $data.Report -is [hashtable] -and $data.Report.ContainsKey('DecommissionServers')) { $decommissionServers = $data.Report.DecommissionServers }
            $databaseLowFreeSpace = 15
            if ($data.ContainsKey('Report') -and $data.Report -is [hashtable] -and $data.Report.ContainsKey('DatabaseLowFreeSpacePercent') -and $data.Report.DatabaseLowFreeSpacePercent -is [int] -and $data.Report.DatabaseLowFreeSpacePercent -ge 1 -and $data.Report.DatabaseLowFreeSpacePercent -le 90) { $databaseLowFreeSpace = $data.Report.DatabaseLowFreeSpacePercent }
            $collectedServers = @(if ($data.ContainsKey('Servers')) { $data.Servers | Where-Object { $_ -is [hashtable] -and $_['Name'] } | ForEach-Object { ([string]$_['Name']).ToUpperInvariant() } })
            $dot = [char]0x00B7
            # The one read of the database before the portal starts: the end of the last collection, for the banner (the portal itself opens the database when a page asks for it).
            $portalZone = $null
            try { $portalZone = Get-ExlTimeZone $zoneId } catch { }
            $dataLine = if ($portalZone -and (Microsoft.PowerShell.Management\Test-Path -LiteralPath $DatabasePath -PathType Leaf)) { (Get-ExlCollectedUntil -DatabasePath $DatabasePath -Zone $portalZone).Text }
            $banner = [ordered]@{}
            $banner['Mode'] = @('Info', ('Portal {0} read-only, this computer only' -f $dot))
            $banner['Database'] = @('Database', $DatabasePath)
            if ($dataLine) { $banner['Data'] = @($(if ($dataLine -like 'no collection*') { 'Warn' } else { 'Clock' }), $dataLine) }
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
                -ClientRowsMax $ClientRowsMax -ScanBudgetMs $ScanBudgetMs -IdleMinutes $IdleMinutes -LongRunningPatterns $longRunning -DecommissionServers $decommissionServers -CollectedServers $collectedServers -DatabaseLowFreeSpacePercent $databaseLowFreeSpace -EventLog:$eventLog -DevelopmentMode:$DevelopmentMode -StepNumber 2 -StepTotal 2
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
        $ignored = @(Get-ExlIgnoredParameter -Mode $Mode -Name @($PSBoundParameters.Keys) -CreateTasks:$CreateTasks)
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
        # A status, and a report that certainly reads the database as it is, need none of the collection stages of the engine.
        $reportNowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        $withoutCollection = $Mode -eq 'Status' -or ($Mode -eq 'Report' -and (Test-ExlReportUsesDataAsCollected -Settings $settings -Collect:$Collect -NoCollect:$NoCollect -NowMs $reportNowMs))
        # The permissions and the shares of the data, logs and reports folders (every mode, elevated or not): what differs from the rule is announced, and set back after the notice.
        $protectionNotes = @()
        if ($Mode -ne 'Status' -or -not $RestorePermissions) {
            try { $protectionNotes = @(Invoke-ExlDataFolderProtection -Settings $settings -Root $PSScriptRoot -Collecting:($Mode -eq 'Collect' -or $Collect) -CollectionEngine:($Mode -eq 'Collect') -ReportEngine:$withoutCollection) }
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
        # ---- the blocks of the collector set of the performance counters (no database, no log file read, no server contacted) ------
        if ($Mode -eq 'Status' -and $CounterSetCommands) {
            $banner = [ordered]@{}
            $banner['Mode'] = @('Info', 'Status')
            $banner['Servers'] = @('Server', ($settings.Servers.Name -join ', '))
            $banner['Log'] = @('Log', $logPath)
            Write-ExlBanner -Title 'Exchange Log Report' -Subtitle "Exchange Server SE $dot commands for the performance counters" -Details $banner
            foreach ($n in @($ignored) + $startNotes) { Write-ExlItem Warn $n }
            Initialize-ExlEngine -Root $PSScriptRoot -Report
            $printed = Invoke-ExlCounterSetCommand -Settings $settings
            $values = [ordered]@{}
            $values['Servers'] = @('Server', ("{0} {1} {2} Mailbox, {3} Edge Transport" -f (Format-ExlCount $printed.Servers 'server'), $dot, $printed.Mailbox, $printed.Edge))
            $values['Changed'] = @('Ok', 'nothing: this command creates nothing, changes nothing and contacts no server')
            $values['Next steps'] = @('Info', '1. On each server, in Windows PowerShell run as administrator: paste Create, then Check.')
            $values[' '] = '2. In the configuration, set Sources.PerformanceCounters = $true.'
            $values['  '] = '3. After the next full hour of the servers, run .\Run-Collector.cmd -Mode Status: each server shows the age of its newest sample.'
            & $addNotes $values
            Write-ExlSummary -Title 'Commands for the collector set printed' -Values $values -Status Ok
            $exitCode = 0; $runStatus = 'Completed'
            break
        }
        Initialize-ExlEngine -Root $PSScriptRoot -Collection:($Mode -eq 'Collect') -Report:$withoutCollection

        $period = if ($Mode -eq 'Report') { Resolve-ExlPeriod -Range $Range -Month $Month -Date $Date -Start $Start -End $End -Zone $zone }
        # A report reads the database; it reads the new log lines first only when the data is too old for the period
        # (Report.MaxDataAgeMinutes), or with -Collect. The scheduled collection keeps the data fresh.
        $collecting = $Mode -eq 'Collect'
        $data = $null
        if ($Mode -eq 'Report') {
            $data = if ($withoutCollection) { Resolve-ExlReportCollection -Settings $settings -Period $period -Collect:$Collect -NoCollect:$NoCollect -NowMs $reportNowMs } else { Resolve-ExlReportCollection -Settings $settings -Period $period -Collect:$Collect -NoCollect:$NoCollect }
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
            # Creating the tasks does not need the database.
            if ($Mode -eq 'Status' -and $CreateTasks) {
                Write-ExlStep 2 $totalSteps 'Scheduled tasks' -Icon Calendar
                [void](Invoke-ExlTaskSetup -Settings $settings -Root $PSScriptRoot -CollectionIntervalHours $(if ($PSBoundParameters.ContainsKey('CollectionIntervalHours')) { $CollectionIntervalHours } else { 0 }))
            }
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
            if ($CreateTasks) { [void](Invoke-ExlTaskSetup -Settings $settings -Root $PSScriptRoot -CollectionIntervalHours $(if ($PSBoundParameters.ContainsKey('CollectionIntervalHours')) { $CollectionIntervalHours } else { 0 })) }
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
                elseif ('ClientAccess' -notin @(Get-ExlServerFunction $s)) {
                    # Declared as a transport server: no web log is read, so the IIS settings are not looked at.
                    Write-ExlItem Info "$($s.Name): read for transport only (Servers[].Functions): its client access logs are not read." -Icon Server
                }
                else {
                    # The IIS settings are read at every collection: a log folder moved since -Mode Discover is followed.
                    $notes = @(Test-ExlIisSites -Server $s -Local:$local -Sources (Get-ExlServerSource -Server $s -Settings $settings))
                    foreach ($n in $notes) { Write-ExlItem $n.Status "$($s.Name): $($n.Text)" }
                    if (@($notes | Where-Object { $_.Drift -or $_.Status -eq 'Warn' }).Count) { $incomplete = $true }
                }
                $problems = @(Test-ExlServerAccess -Server $s -Settings $settings)
                if ($problems.Count) { foreach ($p in $problems) { Write-ExlItem Warn "$($s.Name): $p" }; $incomplete = $true }
                else { Write-ExlItem Ok "$($s.Name): log folders readable ($(Get-ExlPathOrigin $s))" }
            }
            # What each server is read for, kept in the database for the reports and the portal (a row only when it changed).
            [void](Save-ExlServerProfile -Store $store -Settings $settings -Servers $servers)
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
            # The sizes of the files of the servers: a warning of theirs never changes the exit code.
            $answering = @(Select-ExlAnsweringServer -Settings $settings -Servers $servers -Collection $collection)
            if ($answering.Count) { [void](Invoke-ExlSizeCollection -Store $store -Settings $settings -Servers $answering) }
            # The performance counters of the servers: a warning of theirs never changes the exit code.
            if ($answering.Count) { [void](Invoke-ExlCounterCollection -Store $store -Settings $settings -Servers $answering) }
            # Once a day, a server that is read for one function only: do its other logs show activity? A note, never an exit code.
            [void](Invoke-ExlFunctionCheck -Store $store -Settings $settings -Servers $servers)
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
        $byView = Get-ExlReportSummaryValue -Report $report -ReportType $ReportType -DecommissionServers $settings.Report.DecommissionServers
        foreach ($key in $byView.Keys) { $values[$key] = $byView[$key] }
        $values['Folder'] = @('Folder', $report.Folder)
        if ($report.HtmlPath) { $values['Open'] = @('Report', $report.HtmlPath) }
        if ($mail) { $values['Mail'] = @($(if ($mail.Sent) { 'Mail' } else { 'Warn' }), $(if ($mail.Sent) { 'sent to ' + ((@($settings.Mail.To) + @($settings.Mail.Cc)) -join ', ') } else { 'not sent' })) }
        $values['Duration'] = @('Clock', (Format-ExlDuration $clock.Elapsed.TotalSeconds))
        & $addNotes $values
        $mailFailed = $mailing -and -not ($mail -and $mail.Sent -and -not @($mail.Refused).Count)
        $title = if ($collectionWarnings -and $mailFailed) { 'Report ready (collection incomplete, e-mail not sent)' } elseif ($collectionWarnings) { 'Report ready (collection incomplete)' } elseif ($mailFailed) { 'Report ready (e-mail not sent)' } else { 'Report ready' }
        Write-ExlSummary -Title $title -Values $values -Status $(if ($incomplete) { 'Warn' } else { 'Ok' }) -LabelWidth 13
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
# MIImKwYJKoZIhvcNAQcCoIImHDCCJhgCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCAyiicCcXZgckFq
# i9XcHFcpRQN0k82xPYaK8haMcoZvOqCCDW8wggZyMIIEWqADAgECAghkM1HTxzif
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
# wZislcdCZuS6MYIYEjCCGA4CAQEwgYwweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgM
# BVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIG
# A1UEAwwrU1NMLmNvbSBDb2RlIFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBS
# MQIQBof4ljXihJpmCqqt2mhAWzANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3
# AgEMMQowCKACgAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCDOY1Y4inVR
# Flg6nG2PVpiDkui2aBTqqqVLO11mSCpaUTANBgkqhkiG9w0BAQEFAASCAgBb8Dz4
# om4lFaX4t8C6aPIlzDupLzosPJoapwI9APecq62LkpthU8+jQ2r7CLYnwPFC6xGJ
# EVoFfoOeR7YgSXW3rOFPDuoLXHfpvbhBBEdogSKY1uiXMSdx62S+M8+yIlzR1QTl
# SKRRYAxlRJaHuA/VgQNTVcPBcT2bFmEk0DReTLbxdf6cBa5lLOLXkv0DXvRazsQF
# V18Y1uMeAN1f0RnlgKuAgmqOVpnV1RSuZi67+wRNT7/RqTjlvN4o3RvJP0jbkRDU
# /EZoHiNPYdj+HkGmKCm8URDwveXPgV42KbSy2Iw8lJghDN8wVM/84AOkv1+pAM81
# 2OEtKl99wnojgmmymJBVK03weA1+advj/dsLfrvf5TXyI8GooKmDWq7mOnuKLL4j
# rBX+0zRy0IIF/m2gaGuAsYhUbOMnwm1tPQ1GpyZhQcvIKo0PG1YzCWs219VxKfck
# /SJeY0ANG2PlMfPxszTaGtsbYRnaoXDnfu1otDzVQ3rAcGD6Sa/7l/JHZvun92fy
# uQxkb5BjAheK9MeTDLT03m7ylZWkfrjvI5o+vQs3CRidbvD1OcPu8/udWbbh0Nhd
# rppRpyVSTNFVB7vBABKDG3PS6ysBaG+8xcsxU9oRcZ3IJsuml+lD+iBj6N0FjYD1
# hypZCoyb4+XHO2H8lMy/bO3rqWTjfHXjwcrEW6GCFM8wghTLBgorBgEEAYI3AwMB
# MYIUuzCCFLcGCSqGSIb3DQEHAqCCFKgwghSkAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEINT4sSk+dhrMaKBX3h72cT40K2Qk8HlS9KDe/WkyklNqAghc9Ci0BeAW
# rRgPMjAyNjEyMDQxMzM0NTdaMAMCAQECEB0hv928eVrnxyrUPwqqs02gghGnMIIE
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
# wzSPOzGCAlcwggJTAgEBMIGGMHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhh
# czEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMM
# JVNTTC5jb20gVGltZXN0YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4Y
# AYRyuFzajuMwCwYJYIZIAWUDBAIBoIIBYDAaBgkqhkiG9w0BCQMxDQYLKoZIhvcN
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIwNDEzMzQ1N1owKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEINMg
# bhw4428ck7C57+8Qea/aBMqMhL4WCk7oOq3r3pFOMIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIESDBGAiEAmDcC0j5XNrbD6m1ii91gwpYSvBPWQvxqHaLs/NagAVACIQD/
# 3oeb8lRoPcbpcxBOo1OMGUHY1m/wr2VJ64NScuCTpQ==
# SIG # End signature block
