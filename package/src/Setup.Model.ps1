#Requires -Version 7.4
<#
.SYNOPSIS
    Exchange Log Report - setup console, the model (state, rules, summaries; no window).

.DESCRIPTION
    Dot-sourced by the entry script of the setup console, after the module and Setup.Config.ps1. It holds the state of the configuration that the operator is
    building, the rules of each screen, the plain-words summaries, the wrappers of the checks that the Check screen and Start-Setup.cmd -Check use, the diff of the
    Review screen, the one function that starts a command, and the text of -Check. It loads no assembly that draws, opens no window and has no WPF type: a test
    runs it as it is, and the window (Setup.Gui.ps1) only shows what it returns.

    What it owns
      State          New-SetupModel, Close-SetupModel, Get-SetupSetting, Set-SetupSetting, Set-SetupNumber, the servers (Add-SetupServer ...), the sources, the tasks, the mail
      Rules          Get-SetupVerdict (the module's own check of the candidate, with a real time limit), Get-SetupProblem, Get-SetupScreenInfo, Get-SetupView, Get-SetupSummary
      Checks         Get-SetupFacts, Get-SetupCheck, Get-SetupLaunchDecision, Get-SetupPathFinding, Get-SetupRollbackFinding
      Review, save   Get-SetupDiff, Save-SetupModel, Update-SetupFromDisk
      Commands       Get-SetupCommandLine and Start-SetupCommand: the only function that starts a process
      Text           Invoke-SetupCheckText (Start-Setup.cmd -Check)

    The time limit of a validation. The writer checks the clock after the module returned. Here the check of a candidate runs in a runspace of its own in the same
    process (Invoke-SetupLimited): it imports the module and dot-sources Setup.Config.ps1 from the package, both compared with the signed manifest first, loads no
    other assembly and no module from anywhere else, and the caller waits for it at most SetupValidationSeconds: when the time is up the work is stopped, the runspace
    is abandoned (closed in the background, never waited for) and the answer is TimedOut. No thread of the process is ever waited for without a limit.

    Nothing here reads a path outside the package folder or contacts a server, except Test-SetupServerAccess, which runs on its button only, for one host name that
    passed Get-ExlServerNameProblem.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.3.1
#>

$script:SetupSourceFolder = $PSScriptRoot
$script:SetupDeliveredServers = @('EXCH01', 'EXCH02')
$script:SetupShownMax = 200
$script:SetupDemoRoot = 'C:\Program Files\ExchangeLogReport'
$script:SetupDemoBackup = 'C:\Program Files\ExchangeLogReport\config\backup\ExchangeLogReport.config.20260115T093000Z.psd1'
$script:SetupDemoZone = 'GMT Standard Time'
$script:SetupWorkerSeconds = 60
$script:SetupCountsMax = 24
# The window may offer these as the number of days read by the first collection.
$script:SetupBackfillChoices = @(7, 14, 30)
$script:SetupHistoryPresets = [ordered]@{ Short = @(30, 7); Standard = @(60, 14); Long = @(180, 14) }
$script:SetupHostNamePattern = '^[A-Za-z0-9_]([A-Za-z0-9_.-]{0,253}[A-Za-z0-9_])?$'
# What a module that is not the one of this package would never have: the files named by the configuration are shown, never opened, when they are outside the package folder.
$script:SetupPathKeys = [ordered]@{
    'Storage.DatabasePath' = 'the database'; 'Report.OutputPath' = 'the reports folder'; 'Logging.Path' = 'the log folder'; 'Storage.TempFolder' = 'the temporary folder'
    'Report.ScratchFolder' = 'the work folder of the reports'; 'Report.TemplatePath' = 'the report template'; 'Mail.CredentialFile' = 'the e-mail credential file'
}

# The sources as the operator reads them: a title, what they give, what is lost without them, a note. The order is the order of the screen; a source of the
# module's catalogue that is not here is shown with the words of the catalogue, after the others of its group.
$script:SetupSourceWords = [ordered]@{
    SmtpReceive = @{ Title = 'SMTP receive log'; Gives = 'The SMTP clients that send through your servers, TLS, session transcripts, mail refused at the door.'; Off = 'SMTP clients and TLS statistics stay empty, refused mail is not seen, and the SMTP side of Servers to decommission cannot be judged.'; Note = 'Needs protocol logging set to Verbose on the connectors.' }
    SmtpSend = @{ Title = 'SMTP send log'; Gives = 'What your servers send out, to which destination, with which TLS.'; Off = 'Outgoing connections and TLS to destinations are not shown.' }
    MessageTracking = @{ Title = 'Message tracking'; Gives = 'Messages and their route, delivery times, mail statistics, results.'; Off = 'No Messages list, no Mail statistics, no delivery times: the largest loss of the Mail flow view.' }
    QueueLog = @{ Title = 'Queue log'; Gives = 'How full the queues were, hour by hour.'; Off = 'Queues over time loses its figures (it needs this log and the connectivity log).'; Needs = 'ConnectivityLog' }
    ConnectivityLog = @{ Title = 'Connectivity log'; Gives = 'Destinations and next hops, connection failures.'; Off = 'Queues over time and the destinations lose their figures (it needs this log and the queue log).'; Needs = 'QueueLog' }
    QueueDatabaseSize = @{ Title = 'Size of the queue database (mail.que)'; Gives = 'Size of mail.que and free space of its volume, as a curve in each queue card.'; Off = 'The mail.que curve is not drawn.'; New = $true }
    HttpProxy = @{ Title = 'Client requests (HttpProxy log)'; Gives = 'Who uses which server and with what: users, devices, sessions, failures, slow requests, sign-in methods.'; Off = 'Client access and Usage have nothing to show, and Servers to decommission cannot say whether clients still use a server.' }
    IisFrontEnd = @{ Title = 'IIS front-end log'; Gives = 'Why a request failed before Exchange saw it.'; Off = 'Failure reasons lose the IIS status codes, and requests rejected before the proxy are invisible.' }
    MapiBackEnd = @{ Title = 'Outlook (MAPI over HTTP) back-end log'; Gives = 'Outlook version and mode, and failures hidden behind a successful HTTP answer.'; Off = 'Outlook clients appear without version or mode, and hidden MAPI failures are not counted.' }
    EasBackEnd = @{ Title = 'ActiveSync back-end log'; Gives = 'The real result of an ActiveSync request and the mailbox of the device.'; Off = 'ActiveSync failures behind a successful answer are not seen and fewer devices are matched.' }
    EwsBackEnd = @{ Title = 'EWS log, only to name accounts'; Gives = 'Names the account behind a sign-in with a token. Read only when needed, within a size limit.'; Off = 'Some token sign-ins show a security identifier instead of a name.' }
    PopImap = @{ Title = 'IMAP and POP logs'; Gives = 'IMAP and POP sessions.'; Off = 'IMAP and POP sessions are not shown.'; Note = 'Off by default. Needs protocol logging on the IMAP and POP services.' }
    PerformanceCounters = @{ Title = 'Performance counters (collector set)'; Gives = 'Measured latency, queues, back pressure, directory and database counters per hour: the Health view.'; Off = 'Health shows "No performance counter collected". Back pressure stays an estimate from the queue logs.'; Note = 'Needs a Windows collector set on each server. The last screen prints the commands that create it.'; New = $true }
    DatabaseSize = @{ Title = 'Database size and free space'; Gives = 'Size, growth and free space per database, with a "full in about N days" projection.'; Off = 'Health, Databases loses size, growth and free space.'; New = $true }
}
$script:SetupGroupTitles = [ordered]@{ mail = 'Mail flow'; client = 'Client access'; health = 'Health and capacity' }
$script:SetupDetailWords = [ordered]@{
    'Collection.SmtpConnectionCounts' = @{ Title = 'Count SMTP connections per hour'; Gives = 'By direction, connector, TLS and outcome. Counters only.' }
    'Collection.TlsDetail' = @{ Title = 'Keep the TLS cipher of each SMTP session'; Gives = 'Off: the TLS version is still shown, the cipher is not.' }
    'Collection.TrackingCustomData' = @{ Title = 'Keep transport rule details'; Gives = 'Off: the rule that touched a message is not named.' }
}
$script:SetupScreens = [ordered]@{
    Check = 'Check'; Servers = 'Servers'; Roles = 'What they do'; Collection = 'Collection'; Storage = 'Storage'; Schedule = 'Schedule'; Mail = 'E-mail'; Review = 'Review'
}
$script:SetupTaskClasses = [ordered]@{ Collect = '(?i)collect'; Daily = '(?i)daily'; Monthly = '(?i)month' }
$script:SetupFunctionWords = [ordered]@{ Both = 'Mail flow and client access'; Transport = 'Mail flow only'; ClientAccess = 'Client access only' }

# The commands that the console may start: a closed list of names. Style Capture runs without a window and shows its output in the page; Window opens a console window
# of its own (the operator reads the progress there); Elevate asks Windows for an administrator copy of the console, with no argument. Server: the one value that a command line
# may carry besides its constant words, a host name (Optional or No).
$script:SetupCommands = [ordered]@{
    CreateTasks = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'Status', '-CreateTasks'); Style = 'Capture'; Server = 'No'; Startable = $true }
    CreateTasksEvery2Hours = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'Status', '-CreateTasks', '-CollectionIntervalHours', '2'); Style = 'Capture'; Server = 'No'; Startable = $false }
    CounterSetBlocks = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'Status', '-CounterSetCommands'); Style = 'Capture'; Server = 'No'; Startable = $true }
    Collect = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'Collect'); Style = 'Window'; Server = 'No'; Startable = $true }
    Status = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'Status'); Style = 'Capture'; Server = 'No'; Startable = $true }
    MailCheck = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'MailCheck'); Style = 'Capture'; Server = 'No'; Startable = $true }
    Discover = @{ Launcher = 'Run-Collector.cmd'; Arguments = @('-Mode', 'Discover'); ServerArgument = '-ConnectTo'; Style = 'Window'; Server = 'Optional'; Startable = $true }
    RestartElevated = @{ Launcher = 'Start-Setup.cmd'; Arguments = @(); Style = 'Elevate'; Server = 'No'; Startable = $true }
}
# Null outside the tests and the demonstration: a script block that receives the command that would be started and returns what a started command returns.
$script:SetupRunner = $null

# ---- text that comes from data ------------------------------------------------------------------------------------------------------------------------------

function ConvertTo-SetupShown {
    <# A text from data, safe to show as plain text: control, line, bidirectional and invisible characters replaced as the console of the module does, a tab as a space, capped with a visible mark. #>
    param([AllowNull()][AllowEmptyString()][string]$Text, [int]$Max = $script:SetupShownMax)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $safe = ConvertTo-ExlSafeText $Text
    $safe = [regex]::Replace($safe, '[\t\p{Cc}\p{Cf}\p{Co}\p{Cs}\p{Cn}\u2028\u2029]', { param($m) if ($m.Value -eq "`t") { ' ' } else { '?' } })
    if ($safe.Length -gt $Max) { $safe = $safe.Substring(0, $Max).TrimEnd() + [string][char]0x2026 }
    return $safe
}

function ConvertTo-SetupCount {
    param([int]$Count, [string]$One, [string]$Many)
    return "$Count $(if ($Count -eq 1) { $One } else { $Many })"
}

# ---- the facts that the checks read --------------------------------------------------------------------------------------------------------------------------

function Get-SetupFacts {
    <# What this computer says, read once: elevation, Windows edition, session, language mode, the package and its folders. Nothing is contacted. Settings (validated) add the tasks and the free space. #>
    param([Parameter(Mandatory)][string]$Root, $Settings, [string[]]$AlsoRead = @())
    $module = Get-SetupModule
    $rootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    $facts = [ordered]@{
        Root = $rootPath; Elevated = $false; Account = ''; InstallationType = ''; ProductName = ''; Apartment = [string][Threading.Thread]::CurrentThread.GetApartmentState(); Interactive = [Environment]::UserInteractive
        Remote = ($null -ne (Get-Variable -Name PSSenderInfo -ValueOnly -ErrorAction Ignore)); LanguageMode = [string]$ExecutionContext.SessionState.LanguageMode
        PwshVersion = $PSVersionTable.PSVersion.ToString(); PwshFromPackage = $false; PackageVerified = $false; PackageFiles = 0; PackageDistribution = $false
        Findings = @(); Tasks = @(); TasksRead = $false; Discover = $null; FreeSpace = $null; FreeSpaceNote = ''
    }
    try { $facts.Elevated = [bool](& $module { Test-ExlElevated }) } catch { $facts.Elevated = $false }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $facts.Account = try { [string]$identity.Name } catch { [string]$identity.User.Value }
    $facts.InstallationType = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion', 'InstallationType', '')
    $facts.ProductName = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion', 'ProductName', '')
    $bundled = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath((Join-Path $rootPath 'powershell'))) + [IO.Path]::DirectorySeparatorChar
    $facts.PwshFromPackage = ([IO.Path]::GetFullPath($PSHOME) + [IO.Path]::DirectorySeparatorChar).StartsWith($bundled, [StringComparison]::OrdinalIgnoreCase)
    $verification = & $module { param($r) Get-ExlVerificationOf -Root $r } $rootPath
    if ($null -ne $verification) { $facts.PackageVerified = $true; $facts.PackageFiles = @($verification.Files).Count; $facts.PackageDistribution = [bool]$verification.Distribution }
    try { $facts.Findings = @(Get-SetupFolderFinding -Root $rootPath) } catch { $facts.Findings = @([pscustomobject]@{ Sid = ''; Path = $rootPath; Rights = 'unreadable' }) }
    if ($null -ne $Settings) {
        $names = @(@(@($Settings.Health.Tasks.Names) + @($AlsoRead)) | Where-Object { $_ } | Sort-Object -Unique)
        if ($names.Count) {
            try { $facts.Tasks = @(& $module { param($n) Read-ExlScheduledTask -Name $n } $names); $facts.TasksRead = $true } catch { $facts.Tasks = @() }
        }
        try { $facts.Discover = & $module { param($s, $now) Get-ExlDiscoverHealth -Settings $s -Store $null -NowUtc $now } $Settings ([datetime]::UtcNow) } catch { $facts.Discover = $null }
        $facts.FreeSpace = Get-SetupFreeSpace -Settings $Settings -Root $rootPath
    }
    return [pscustomobject]$facts
}

function Get-SetupFreeSpace {
    <# The free space of the volume of the database through the module's own function, only for a local fixed drive: a share, a mapped network drive or an unreadable path is not opened. #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Root)
    $path = [string]$Settings.Storage.DatabasePath
    $result = [pscustomobject]@{ Known = $false; Note = ''; FreeBytes = -1L; FloorBytes = [long]$Settings.Storage.MinFreeSpaceMB * 1MB; Volume = ''; Low = $false }
    try {
        $full = [IO.Path]::GetFullPath($path)
        $volume = [IO.Path]::GetPathRoot($full)
        if ($volume.StartsWith('\\', [StringComparison]::Ordinal)) { $result.Note = 'The database is on a network share: its free space is not read.'; return $result }
        $drive = [IO.DriveInfo]::new($volume)
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { $result.Note = 'The database is not on a local fixed drive: its free space is not read.'; return $result }
        $read = & (Get-SetupModule) { param($s) Get-ExlFreeSpace -Settings $s } $Settings
        $result.Known = [bool]$read.Known; $result.FreeBytes = [long]$read.FreeBytes; $result.Volume = [string]$read.Volume; $result.Low = [bool]$read.Low
    }
    catch { $result.Note = 'The free space could not be read.' }
    return $result
}

function Get-SetupDemoFacts {
    <# The facts of a made-up computer for -Demo: nothing is read from this one. #>
    param([Parameter(Mandatory)][string]$Root, [bool]$Elevated = $true, [string]$InstallationType = 'Server', [bool]$Remote = $false)
    $now = [datetime]::new(2026, 1, 15, 9, 30, 0, [DateTimeKind]::Utc)
    [pscustomobject]@{
        Root = $Root; Elevated = $Elevated; Account = 'contoso\exchange-admin'; InstallationType = $InstallationType; ProductName = 'Windows Server 2025 with Desktop Experience'
        Interactive = $true; Remote = $Remote; LanguageMode = 'FullLanguage'; Apartment = 'STA'; PwshVersion = '7.6.10'; PwshFromPackage = $true; PackageVerified = $true; PackageFiles = 214; PackageDistribution = $true
        Findings = @(); TasksRead = $true
        Tasks = @(
            [pscustomobject]@{ Name = 'Exchange Log Report - collect'; Found = $true; Readable = $true; Enabled = $true; LastRunUtc = $now.AddMinutes(-35); NextRunUtc = $now.AddMinutes(25); LastResult = [uint32]0; Account = 'SYSTEM'; IntervalSeconds = 3600 }
            [pscustomobject]@{ Name = 'Exchange Log Report - daily report'; Found = $true; Readable = $true; Enabled = $true; LastRunUtc = $now.AddHours(-9); NextRunUtc = $now.AddHours(15); LastResult = [uint32]0; Account = 'SYSTEM'; IntervalSeconds = 86400 }
            [pscustomobject]@{ Name = 'Exchange Log Report - monthly report'; Found = $false; Readable = $true; Enabled = $false; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $null }
        )
        Discover = [ordered]@{ lastUtc = '2025-12-05T09:30:00Z'; ageDays = 41; stale = $true; unknown = @(); messages = @() }
        FreeSpace = [pscustomobject]@{ Known = $true; Note = ''; FreeBytes = 212GB; FloorBytes = 1024MB; Volume = 'C:\'; Low = $false }; FreeSpaceNote = ''
    }
}

function Get-SetupSessionFact {
    <# What decides window or text, of the session that runs now (also for a demonstration, whose other facts are made up). #>
    [pscustomobject]@{
        InstallationType = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion', 'InstallationType', '')
        Interactive = [Environment]::UserInteractive; Remote = ($null -ne (Get-Variable -Name PSSenderInfo -ValueOnly -ErrorAction Ignore)); LanguageMode = [string]$ExecutionContext.SessionState.LanguageMode
        Apartment = [string][Threading.Thread]::CurrentThread.GetApartmentState()
    }
}

function Get-SetupLaunchDecision {
    <#
        Window or text, from the facts of the session (Get-SetupSessionFact, or made-up ones in a test). Mode is Window or Text; Id is the reason (never matched by text). The order is
        fixed and each answer is the first that applies: how this process was started comes first (the apartment: nothing else is worth saying when the launcher was bypassed, and
        the answer does not depend on the computer), then what the computer is (Server Core, a remote session, no desktop), then what the process may do (language mode), then whether
        the window system could be loaded. Not being an administrator is not a reason for text: the window opens read-only.
    #>
    param([Parameter(Mandatory)]$Facts, [string]$LoadError)
    $answer = { param([string]$Mode, [string]$Id, [string]$Reason) [pscustomobject]@{ Mode = $Mode; Id = $Id; Reason = $Reason } }
    if ($Facts.Apartment -cne 'STA') { return & $answer 'Text' 'NotSingleThreaded' 'The console was not started by Start-Setup.cmd: a window needs a single-threaded apartment.' }
    if ($Facts.InstallationType -and $Facts.InstallationType -cnotin 'Client', 'Server') { return & $answer 'Text' 'ServerCore' 'Windows Server Core has no desktop, so no window can be shown.' }
    if ($Facts.Remote) { return & $answer 'Text' 'Remote' 'A remote PowerShell session cannot show a window on your screen.' }
    if (-not $Facts.Interactive) { return & $answer 'Text' 'NotInteractive' 'This session has no desktop (a service or a scheduled task), so no window can be shown.' }
    if ($Facts.LanguageMode -cne 'FullLanguage') { return & $answer 'Text' 'LanguageMode' "PowerShell runs in $($Facts.LanguageMode) mode (an application control policy), which a window cannot use." }
    if ($LoadError) { return & $answer 'Text' 'WpfUnavailable' "The window system could not be loaded ($LoadError)." }
    return & $answer 'Window' 'Desktop' ''
}

function Test-SetupHostName {
    <# $null when a text is a plain host name for a command line or an access test; otherwise why not. Never an exception. #>
    param([AllowNull()][AllowEmptyString()][string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return 'The name is empty.' }
    $trimmed = $Name.Trim()
    $problem = & (Get-SetupModule) { param($n) Get-ExlServerNameProblem -Name $n } $trimmed
    if ($problem) { return "The name $problem." }
    if ($trimmed -cnotmatch $script:SetupHostNamePattern) { return 'The name is not a host name.' }
    return $null
}

# ---- the verified window definition --------------------------------------------------------------------------------------------------------------------------

function Read-SetupVerifiedFile {
    <#
        A file of the package, read once through a handle that denies writing, and compared with the hash that the verifier returned to this process for the file (what the
        module holds for the root: the manifest is never read again). Returns the bytes that were hashed. A file the manifest does not list, or that differs, is refused;
        so is a package this process holds no verification for, unless AllowUnverified (a development tree).
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Relative, [switch]$AllowUnverified)
    $rootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    $full = [IO.Path]::GetFullPath((Join-Path $rootPath $Relative))
    if (-not (Test-SetupWithin $full $rootPath)) { throw (New-SetupError 'FileOutsidePackage' 'A file outside the package folder is not loaded.') }
    Assert-SetupNotReparse $full "The file $Relative"
    $verification = & (Get-SetupModule) { param($r) Get-ExlVerificationOf -Root $r } $rootPath
    $stream = $null
    try {
        try { $stream = [IO.FileStream]::new($full, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4096, [IO.FileOptions]::SequentialScan) }
        catch { throw (New-SetupError 'ReadFailed' "The file $Relative cannot be opened for reading only (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) }
        if ($stream.Length -gt 4MB) { throw (New-SetupError 'TooLarge' "The file $Relative is larger than 4 MB.") }
        $bytes = [byte[]]::new([int]$stream.Length)
        $read = 0
        while ($read -lt $bytes.Length) { $count = $stream.Read($bytes, $read, $bytes.Length - $read); if ($count -le 0) { break }; $read += $count }
        if ($read -ne $bytes.Length) { throw (New-SetupError 'ReadFailed' "The file $Relative could not be read completely.") }
    }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
    if ($null -ne $verification) {
        $listed = @($verification.Files | Where-Object { [string]::Equals([string]$_.Path, $Relative, [StringComparison]::OrdinalIgnoreCase) })
        if ($listed.Count -ne 1 -or $hash -cne [string]$listed[0].Sha256) { throw (New-SetupError 'NotVerified' "The file $Relative is not the file that the signed manifest lists.") }
    }
    elseif (-not $AllowUnverified) { throw (New-SetupError 'NotVerified' 'This process holds no verification of the package: the window definition is not loaded.') }
    return [pscustomobject]@{ Relative = $Relative; Bytes = $bytes; Sha256 = $hash; Verified = ($null -ne $verification) }
}

function Get-SetupAssemblyProblem {
    <# The loaded assemblies of the window system (Presentation, WindowsBase, System.Xaml, UI Automation) that are not inside Folder: empty when they all are. #>
    param([Parameter(Mandatory)][string]$Folder)
    $prefix = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Folder)) + [IO.Path]::DirectorySeparatorChar
    foreach ($assembly in [AppDomain]::CurrentDomain.GetAssemblies()) {
        $name = $assembly.GetName().Name
        if ($name -cnotmatch '^(Presentation|WindowsBase$|System\.Xaml$|UIAutomation|ReachFramework$)') { continue }
        $location = try { [string]$assembly.Location } catch { '' }
        if (-not $location -or -not $location.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { [pscustomobject]@{ Name = $name; Location = (ConvertTo-SetupShown $location) } }
    }
}

# ---- a configuration that is not a file on disk ---------------------------------------------------------------------------------------------------------------

function New-SetupVirtualSnapshot {
    <# A snapshot of configuration text that is not on disk (the demonstration, the tests): the same fields as Open-SetupConfig gives, read as data from the syntax tree. #>
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string]$Path)
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    if (@($errors).Count) { throw (New-SetupError 'SyntaxError' 'The configuration text is not valid PowerShell data.') }
    $table = Get-SetupRootTable $ast
    $data = $table.SafeGetValue()
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes($Text)
    [pscustomobject]@{
        Path = $Path; Directory = [IO.Path]::GetDirectoryName($Path); Length = [long]$bytes.Length; LastWriteTimeUtc = [datetime]::UtcNow
        Sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)); Bytes = $bytes; Text = $Text; Preamble = [byte[]]::new(0)
        Encoding = [Text.UTF8Encoding]::new($false); NewLine = (Get-SetupNewLine $Text); Data = $data; Ast = $ast; Virtual = $true
    }
}

# ---- the time limit ------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupWorker {
    <# The runspace in which a candidate is checked, made once per model: the module and Setup.Config.ps1 of the package, each compared with the signed manifest first. #>
    param([Parameter(Mandatory)]$Model)
    if ($null -ne $Model.Worker) { return $Model.Worker }
    $module = Get-SetupModule
    $moduleBase = [string]$module.ModuleBase
    $verification = & $module { param($r) Get-ExlVerificationOf -Root $r } $moduleBase
    if ($null -ne $verification) { & $module { param($v) Assert-ExlVerifiedPowerShellFiles -Verified $v } $verification }
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    try { $iss.ExecutionPolicy = Get-ExecutionPolicy } catch { }
    $runspace = [Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
    $runspace.Open()
    $steps = @(
        @{ Command = 'Import-Module'; Parameters = @{ Name = (Join-Path $moduleBase 'ExchangeLogReport.psd1'); WarningAction = 'SilentlyContinue' }; Local = $true }
        @{ Command = (Join-Path $script:SetupSourceFolder 'Setup.Config.ps1'); Parameters = @{}; Local = $false }
    )
    foreach ($step in $steps) {
        $ps = [powershell]::Create($runspace)
        try {
            [void]$ps.AddCommand($step.Command, $step.Local)
            foreach ($key in $step.Parameters.Keys) { [void]$ps.AddParameter($key, $step.Parameters[$key]) }
            $async = $ps.BeginInvoke()
            if (-not $async.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($script:SetupWorkerSeconds))) {
                [void]$ps.BeginStop($null, $null)
                $runspace.CloseAsync()
                throw (New-SetupError 'WorkerStart' 'The checking runspace did not start in time.')
            }
            [void]$ps.EndInvoke($async)
        }
        catch {
            try { $runspace.CloseAsync() } catch { }
            if ($_.Exception.Data.Contains('Code')) { throw }
            throw (New-SetupError 'WorkerStart' 'The checking runspace could not start.' -Inner $_.Exception)
        }
        finally { $ps.Dispose() }
    }
    $Model.Worker = [pscustomobject]@{ Runspace = $runspace }
    return $Model.Worker
}

function Invoke-SetupLimited {
    <#
        Runs one command in the worker runspace of the model and waits for it at most Seconds. Returns TimedOut, Output and Errors (messages). On a time out the work is
        stopped, the runspace is closed in the background and forgotten (the next call makes a new one); nothing waits for it.
    #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Command, [hashtable]$Parameters = @{}, [double]$Seconds = $script:SetupValidationSeconds)
    $worker = Get-SetupWorker -Model $Model
    $ps = [powershell]::Create($worker.Runspace)
    $stopped = $false
    try {
        [void]$ps.AddCommand($Command)
        foreach ($key in $Parameters.Keys) { [void]$ps.AddParameter($key, $Parameters[$key]) }
        $async = $ps.BeginInvoke()
        if (-not $async.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($Seconds))) {
            $stopped = $true
            [void]$ps.BeginStop($null, $null)
            try { $worker.Runspace.CloseAsync() } catch { }
            $Model.Worker = $null
            return [pscustomobject]@{ TimedOut = $true; Output = @(); Errors = @(); Code = ''; Detail = @() }
        }
        try { $output = @($ps.EndInvoke($async)) }
        catch {
            $code = ''; $detail = @(); $message = $_.Exception.Message
            for ($e = $_.Exception; $null -ne $e; $e = $e.InnerException) {
                if ($e.Data.Contains('Code')) { $code = [string]$e.Data['Code']; $message = $e.Message -replace '^\[[A-Za-z]+\]\s*', ''; if ($e.Data.Contains('Detail')) { $detail = @($e.Data['Detail']) }; break }
            }
            return [pscustomobject]@{ TimedOut = $false; Output = @(); Errors = @(ConvertTo-SetupShown $message 400); Code = $code; Detail = $detail }
        }
        $errors = @($ps.Streams.Error | ForEach-Object { ConvertTo-SetupShown $_.Exception.Message 400 })
        return [pscustomobject]@{ TimedOut = $false; Output = $output; Errors = $errors; Code = ''; Detail = @() }
    }
    finally { if (-not $stopped) { $ps.Dispose() } }
}

function Get-SetupBoundedPatch {
    <# The writer's patch (Get-SetupPatch: the candidate checked by the module, the new text) computed in the checking runspace within the time limit, so that the check of the Review screen and of Save is stopped, not measured afterwards. Throws the writer's error, or ValidationTimeout. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][hashtable]$Changes)
    $call = Invoke-SetupLimited -Model $Model -Command 'Get-SetupPatch' -Parameters @{ Snapshot = $Model.Snapshot; Changes = $Changes; Root = $Model.Root; PathsFile = $Model.PathsFile }
    if ($call.TimedOut) { throw (New-SetupError 'ValidationTimeout' "The check of the settings took more than $($script:SetupValidationSeconds.ToString([Globalization.CultureInfo]::InvariantCulture)) seconds and was stopped.") }
    if ($call.Output.Count -ne 1) { throw (New-SetupError $(if ($call.Code) { $call.Code } else { 'CandidateInvalid' }) $(if ($call.Errors.Count) { $call.Errors[0] } else { 'The check of the settings gave no answer.' }) -Detail @($call.Detail)) }
    return $call.Output[0]
}

function Enter-SetupModelLock {
    <# Holds the lock of the package folder for as long as the console is open (the named mutex of the writer, taken by the thread of the window and released by it at close). A second console on the same folder opens read-only: Busy. Not taken in a demonstration. #>
    param([Parameter(Mandatory)]$Model)
    if ($Model.Demo -or $null -ne $Model.Lock) { return }
    try { $Model.Lock = Enter-SetupLock -Root $Model.Root }
    catch {
        if ($_.Exception.Data.Contains('Code') -and $_.Exception.Data['Code'] -eq 'ConsoleBusy') { $Model.Busy = $true } else { throw }
    }
}

function Close-SetupModel {
    <# Ends what the model holds open: the worker runspace and the lock of the package folder. The password of the e-mail account is never in the model, so there is nothing else to clear. #>
    param([Parameter(Mandatory)]$Model)
    if ($null -ne $Model.Worker) { try { $Model.Worker.Runspace.CloseAsync() } catch { }; $Model.Worker = $null }
    if ($null -ne $Model.Lock) { Exit-SetupLock $Model.Lock; $Model.Lock = $null }
}

# ---- the model -----------------------------------------------------------------------------------------------------------------------------------------------

function New-SetupModel {
    <#
        The state of a console: the configuration as it is on disk, what the operator changed since (Pending, the paths of the closed list of the writer), the server
        list in the form that the screens edit, the verdict of the module on the candidate. Demo: a made-up computer and configuration, nothing read or written.
        A file that cannot be read is not an exception: LoadError says why and the console stays read-only.
    #>
    param([Parameter(Mandatory)][string]$Root, [string]$ConfigPath, [switch]$Demo, $Facts, [string]$DemoText)
    $rootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    # A demonstration shows nothing of this computer: its folder, its paths and its dates are constants.
    if ($Demo) { $rootPath = $script:SetupDemoRoot; $ConfigPath = Join-Path $rootPath 'config\ExchangeLogReport.config.psd1' }
    if (-not $ConfigPath) { $ConfigPath = Join-Path $rootPath 'config\ExchangeLogReport.config.psd1' }
    $model = [ordered]@{
        Root = $rootPath; ConfigPath = [IO.Path]::GetFullPath($ConfigPath); PathsFile = (Join-Path ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($ConfigPath))) 'ExchangeLogReport.paths.psd1')
        Demo = [bool]$Demo; Facts = $null; Snapshot = $null; LoadError = $null; Baseline = $null; Pending = [ordered]@{}; Drafts = [ordered]@{}; Servers = [Collections.Generic.List[object]]::new()
        ServersLockedReason = ''; Lock = $null; Busy = $false; Mode = $null; Revision = 0; Cache = $null; Worker = $null; MailAccount = ''; Visited = @{}; Saved = $false; SaveResult = $null; Resolution = @{}
    }
    $model = [pscustomobject]$model
    try {
        if ($Demo) {
            $text = if ($DemoText) { $DemoText } else { Get-SetupDemoConfigText }
            $model.Snapshot = New-SetupVirtualSnapshot -Text $text -Path $model.ConfigPath
        }
        else { $model.Snapshot = Open-SetupConfig -Path $model.ConfigPath }
    }
    catch {
        $code = if ($_.Exception.Data.Contains('Code')) { [string]$_.Exception.Data['Code'] } else { 'ReadFailed' }
        $detail = if ($_.Exception.Data.Contains('Detail')) { @($_.Exception.Data['Detail']) } else { @() }
        $model.LoadError = [pscustomobject]@{ Code = $code; Message = (ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '')); Detail = @($detail | ForEach-Object { ConvertTo-SetupShown ([string]$_) }) }
    }
    try { $model.Baseline = Get-SetupBaseline -Root $rootPath } catch { $model.Baseline = $null }
    if ($null -ne $model.Snapshot) { Initialize-SetupServerList -Model $model }
    if ($Facts) { $model.Facts = $Facts }
    elseif ($Demo) { $model.Facts = Get-SetupDemoFacts -Root $rootPath }
    else {
        $settings = $null
        if ($null -ne $model.Snapshot) { $verdict = Get-SetupVerdict -Model $model; if ($verdict.Valid) { $settings = $verdict.Settings } }
        $defaults = if ($null -ne $model.Baseline) { @($model.Baseline.Health.Tasks.Names) } else { @() }
        $model.Facts = Get-SetupFacts -Root $rootPath -Settings $settings -AlsoRead $defaults
    }
    return $model
}

function Get-SetupDemoConfigText {
    <# A made-up configuration for -Demo and the tests: four servers of contoso.com, two of them with a use of their own; every other setting is a default. -First: the file of a package that was never set up (two example servers). #>
    param([switch]$First)
    if ($First) {
        return @"
@{
    Servers = @(
        @{ Name = 'EXCH01' }
        @{ Name = 'EXCH02' }
    )
    Sources = @{}
    Noise = @{}
    Collection = @{}
    Storage = @{}
    Report = @{ TimeZone = 'GMT Standard Time' }
    Logging = @{}
}
"@ -replace "`r?`n", "`r`n"
    }
    @"
@{
    Servers = @(
        @{ Name = 'EX-MBX-01' }
        @{ Name = 'EX-MBX-02' }
        @{ Name = 'EX-MBX-03'; Functions = @('Transport') }
        @{ Name = 'EX-MBX-04'; Functions = @('ClientAccess') }
    )
    Sources = @{
        PerformanceCounters = `$true
    }
    Noise = @{}
    Collection = @{ BackfillDays = 14 }
    Storage = @{
        RetentionDays = 90
        DetailRetentionDays = 14
    }
    Report = @{
        TimeZone = 'GMT Standard Time'
        DecommissionServers = @()
    }
    Logging = @{}
    Health = @{ Tasks = @{ Names = @('Exchange Log Report - collect', 'Exchange Log Report - daily report') } }
}
"@ -replace "`r?`n", "`r`n"
}

function Get-SetupSetting {
    <# The value that the screen shows for a setting of the closed list: what the operator set, else what the file holds, else the default that the module gives. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Path)
    $row = Resolve-SetupKey $Path
    if ($Model.Pending.Contains($row.Path)) { return $Model.Pending[$row.Path] }
    if ($null -ne $Model.Snapshot) {
        $file = Get-SetupDataValue $Model.Snapshot.Data $row.Path
        if ($file.Exists) { return $file.Value }
    }
    if ($null -ne $Model.Baseline) {
        $default = Get-SetupSettingValue $Model.Baseline $row.Path
        if ($default.Exists) { return $default.Value }
    }
    return $null
}

function Test-SetupDefault {
    <# Whether a value is what the module gives when the file does not set the key. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Path, [AllowNull()]$Value)
    if ($null -eq $Model.Baseline) { return $false }
    $default = Get-SetupSettingValue $Model.Baseline $Path
    return $default.Exists -and (Test-SetupSame $default.Value $Value)
}

function Set-SetupSetting {
    <# Sets a setting of the closed list. Returns $null, or why the value is refused (the type and the characters: the module judges the rest, with the whole candidate). A value equal to what the file holds is no change. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Path, [AllowNull()]$Value)
    try {
        $row = Resolve-SetupKey $Path
        $checked = ConvertTo-SetupValue $row.Kind $Value $row.Path
    }
    catch { return (ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '')) }
    $file = if ($null -ne $Model.Snapshot) { Get-SetupDataValue $Model.Snapshot.Data $row.Path } else { [pscustomobject]@{ Exists = $false; Value = $null } }
    $same = if ($file.Exists) { Test-SetupSame $file.Value $checked } else { Test-SetupDefault -Model $Model -Path $row.Path -Value $checked }
    if ($same) { [void]$Model.Pending.Remove($row.Path) } else { $Model.Pending[$row.Path] = $checked }
    [void]$Model.Drafts.Remove($row.Path)
    $Model.Revision++
    return $null
}

function Set-SetupNumber {
    <# A whole number typed in a box. A text that is not one is kept as a draft (the screen cannot be left) and returned as the problem; the range is the module's. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Path, [AllowNull()][string]$Text)
    $row = Resolve-SetupKey $Path
    $number = 0
    $trimmed = if ($null -eq $Text) { '' } else { $Text.Trim() }
    if (-not [int]::TryParse($trimmed, [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        $Model.Drafts[$row.Path] = [pscustomobject]@{ Text = (ConvertTo-SetupShown $Text 40); Problem = 'Enter a whole number.' }
        $Model.Revision++
        return 'Enter a whole number.'
    }
    return Set-SetupSetting -Model $Model -Path $row.Path -Value $number
}

function Get-SetupLabel {
    param([string]$Path)
    $labels = @{
        'Storage.RetentionDays' = 'Days of usage kept'; 'Storage.DetailRetentionDays' = 'Days of detail kept'; 'Storage.QueueDetailRetentionDays' = 'Days of fine queue figures'
        'Storage.QueueRetentionDays' = 'Days of hourly queue figures'; 'Storage.MinFreeSpaceMB' = 'Minimum free space'; 'Collection.BackfillDays' = 'Days of logs read the first time'
        'Mail.Port' = 'Port'; 'Report.DatabaseLowFreeSpacePercent' = 'Free space warning'
    }
    if ($labels.ContainsKey($Path)) { return $labels[$Path] }
    return $Path
}

# ---- the servers ---------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupUseOf {
    <# Both, Transport or ClientAccess from the Functions of a server block (absent: both). Returns $null for a list that the screens cannot express. #>
    param($Functions)
    if ($null -eq $Functions) { return 'Both' }
    $set = @(@($Functions) | ForEach-Object { if ($_ -is [string]) { $_.Trim() } else { $null } })
    if ($set -contains $null -or -not $set.Count) { return $null }
    $transport = @($set | Where-Object { $_ -ieq 'Transport' }).Count -gt 0
    $client = @($set | Where-Object { $_ -ieq 'ClientAccess' }).Count -gt 0
    if (@($set | Where-Object { $_ -ine 'Transport' -and $_ -ine 'ClientAccess' }).Count) { return $null }
    if ($transport -and $client) { return 'Both' }
    if ($transport) { return 'Transport' }
    return 'ClientAccess'
}

function Initialize-SetupServerList {
    <# The server list of the screens, from the data of the file with the changes of the operator. A server block that the console cannot write back (a setting outside its list) locks the list: it is shown, not edited. #>
    param([Parameter(Mandatory)]$Model)
    $Model.Servers.Clear()
    $Model.ServersLockedReason = ''
    $data = Copy-SetupData $Model.Snapshot.Data
    if ($Model.Pending.Contains('Servers')) {
        $resolved = Resolve-SetupServer -Desired (ConvertTo-SetupServerList $Model.Pending['Servers']) -Snapshot $Model.Snapshot
        $data['Servers'] = [object[]]$resolved.Entries
    }
    $decommission = if ($Model.Pending.Contains('Report.DecommissionServers')) { @($Model.Pending['Report.DecommissionServers']) } else { @((Get-SetupSetting $Model 'Report.DecommissionServers')) }
    $sourceKeys = @(Get-SetupKeyList | Where-Object { $_.Path -like 'Sources.*' } | ForEach-Object { $_.Path.Substring(8) })
    $baselineServers = if ($null -ne $Model.Baseline) { @($Model.Baseline.Servers) } else { @() }
    foreach ($entry in @($data['Servers'])) {
        if ($entry -isnot [Collections.IDictionary] -or $entry['Name'] -isnot [string]) { $Model.ServersLockedReason = 'The servers of the file are not written as the console reads them: edit them by hand.'; continue }
        $use = Get-SetupUseOf $(if ($entry.Contains('Functions')) { $entry['Functions'] } else { $null })
        if ($null -eq $use) { $Model.ServersLockedReason = 'A server of the file has a Functions value that the console cannot show: edit the servers by hand.'; $use = 'Both' }
        $overrides = [ordered]@{}
        if ($entry.Contains('Sources')) {
            if ($entry['Sources'] -isnot [Collections.IDictionary]) { $Model.ServersLockedReason = 'The sources of a server are not a block of settings: edit the servers by hand.' }
            else {
                foreach ($key in $entry['Sources'].Keys) {
                    $known = @($sourceKeys | Where-Object { $_ -ieq [string]$key })
                    if ($known.Count -ne 1) { $Model.ServersLockedReason = 'A server has a source setting that the console does not edit: edit the servers by hand.'; continue }
                    $overrides[$known[0]] = $entry['Sources'][$key]
                }
            }
        }
        $kind = 'Mailbox'
        $base = @($baselineServers | Where-Object { [string]::Equals([string]$_.Name, $entry['Name'], [StringComparison]::OrdinalIgnoreCase) })
        if ($entry.Contains('Role') -and [string]$entry['Role'] -ieq 'Edge') { $kind = 'Edge' }
        $explicit = if ($entry.Contains('Functions')) { @($entry['Functions']) } else { $null }
        $Model.Servers.Add([pscustomobject]@{
                Name = [string]$entry['Name']; Kind = $kind; Use = $use; Overrides = $overrides; ExplicitFunctions = $explicit
                Decommission = [bool](@($decommission | Where-Object { [string]::Equals([string]$_, [string]$entry['Name'], [StringComparison]::OrdinalIgnoreCase) }).Count)
            })
    }
}

function Sync-SetupServerList {
    <# Writes the server list of the screens back into Pending (Servers, Report.DecommissionServers) when it differs from the file. #>
    param([Parameter(Mandatory)]$Model)
    $entries = [Collections.Generic.List[object]]::new()
    foreach ($server in $Model.Servers) {
        $entry = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        $entry['Name'] = $server.Name
        if ($server.Use -ne 'Both') { $entry['Functions'] = [object[]]@($server.Use) }
        elseif ($null -ne $server.ExplicitFunctions -and (Get-SetupUseOf $server.ExplicitFunctions) -eq 'Both') { $entry['Functions'] = [object[]]@($server.ExplicitFunctions) }
        if ($server.Overrides.Count) {
            $block = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($key in $server.Overrides.Keys) { $block[$key] = $server.Overrides[$key] }
            $entry['Sources'] = $block
        }
        $entries.Add($entry)
    }
    $fileView = Get-SetupServerView $Model.Snapshot.Data
    $ourView = [ordered]@{}
    foreach ($entry in $entries) { $ourView[([string]$entry['Name']).ToUpperInvariant()] = $entry }
    $fileKeys = @($fileView.Keys); $ourKeys = @($ourView.Keys)
    $same = $fileKeys.Count -eq $ourKeys.Count
    for ($i = 0; $same -and $i -lt $fileKeys.Count; $i++) {
        if ($fileKeys[$i] -cne $ourKeys[$i] -or -not (Test-SetupSame $fileView[$fileKeys[$i]] $ourView[$ourKeys[$i]])) { $same = $false }
    }
    if ($same) { [void]$Model.Pending.Remove('Servers') } else { $Model.Pending['Servers'] = [object[]]$entries.ToArray() }
    $fileList = @(Get-SetupDataValue $Model.Snapshot.Data 'Report.DecommissionServers' | ForEach-Object { if ($_.Exists) { @($_.Value) } })
    $kept = @($fileList | Where-Object { $name = [string]$_; -not @($Model.Servers | Where-Object { [string]::Equals($_.Name, $name, [StringComparison]::OrdinalIgnoreCase) }).Count })
    $wanted = @(@($Model.Servers | Where-Object Decommission | ForEach-Object Name) + $kept)
    $wasSet = @($fileList | ForEach-Object { ([string]$_).ToUpperInvariant() } | Sort-Object)
    $nowSet = @($wanted | ForEach-Object { ([string]$_).ToUpperInvariant() } | Sort-Object)
    if (($wasSet -join "`n") -ceq ($nowSet -join "`n")) { [void]$Model.Pending.Remove('Report.DecommissionServers') } else { $Model.Pending['Report.DecommissionServers'] = [object[]]$wanted }
    $Model.Revision++
}

function Get-SetupServer {
    <# The servers of the screens, in order: Name, Kind (Mailbox or Edge), Use (Both, Transport, ClientAccess), Decommission, Overrides, Locked (Use cannot be changed: an Edge server does mail flow only). #>
    param([Parameter(Mandatory)]$Model)
    foreach ($server in $Model.Servers) {
        [pscustomobject]@{
            Name = $server.Name; Kind = $server.Kind; Use = $(if ($server.Kind -eq 'Edge') { 'Transport' } else { $server.Use }); Decommission = $server.Decommission
            Overrides = $server.Overrides; Locked = ($server.Kind -eq 'Edge'); Problem = (Get-SetupServerNameNote $server.Name)
        }
    }
}

function Get-SetupServerNameNote {
    <# What the module warns about a server name that is not a plain host name (it warns, never refuses). #>
    param([string]$Name)
    $problem = & (Get-SetupModule) { param($n) Get-ExlServerNameProblem -Name $n } $Name
    if ($problem) { return "$(ConvertTo-SetupShown $Name 80) $problem. Check it: the logs are read from this name." }
    return ''
}

function Find-SetupServer {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name)
    @($Model.Servers | Where-Object { [string]::Equals($_.Name, $Name.Trim(), [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
}

function Assert-SetupServersEditable {
    param([Parameter(Mandatory)]$Model)
    if ($Model.ServersLockedReason) { return $Model.ServersLockedReason }
    if ($null -eq $Model.Snapshot) { return 'The configuration file was not read: nothing can be changed.' }
    return $null
}

function Add-SetupServer {
    <# Adds a server by its host name. Returns $null, or why not: empty, already listed (any letter case), not a text that can be written. A name that is not a plain host name is added (the module warns, as the screen does). #>
    param([Parameter(Mandatory)]$Model, [AllowNull()][string]$Name)
    $locked = Assert-SetupServersEditable $Model
    if ($locked) { return $locked }
    $trimmed = if ($null -eq $Name) { '' } else { $Name.Trim() }
    if (-not $trimmed) { return 'Write the name of a server.' }
    $problem = Test-SetupSafeText $trimmed
    if ($problem) { return "The name cannot be used: it has $problem." }
    if (Find-SetupServer -Model $Model -Name $trimmed) { return "$(ConvertTo-SetupShown $trimmed 80) is already in the list." }
    $Model.Servers.Add([pscustomobject]@{ Name = $trimmed; Kind = 'Mailbox'; Use = 'Both'; Overrides = [ordered]@{}; ExplicitFunctions = $null; Decommission = $false })
    Sync-SetupServerList -Model $Model
    return $null
}

function Remove-SetupServer {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name)
    $locked = Assert-SetupServersEditable $Model
    if ($locked) { return $locked }
    $server = Find-SetupServer -Model $Model -Name $Name
    if ($null -eq $server) { return 'This server is not in the list.' }
    [void]$Model.Servers.Remove($server)
    Sync-SetupServerList -Model $Model
    return $null
}

function Set-SetupServerUse {
    <# What a server does: Both, Transport or ClientAccess (any letter case). Returns $null or why not. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Use)
    $locked = Assert-SetupServersEditable $Model
    if ($locked) { return $locked }
    $server = Find-SetupServer -Model $Model -Name $Name
    if ($null -eq $server) { return 'This server is not in the list.' }
    $canonical = @($script:SetupFunctionWords.Keys | Where-Object { $_ -ieq $Use })
    if ($canonical.Count -ne 1) { return 'Choose mail flow and client access, mail flow only or client access only.' }
    if ($server.Kind -eq 'Edge' -and $canonical[0] -ne 'Transport') { return 'An Edge Transport server does mail flow only.' }
    $server.Use = $canonical[0]
    if ($server.Use -ne 'Both') { $server.ExplicitFunctions = $null }
    Sync-SetupServerList -Model $Model
    return $null
}

function Set-SetupServerDecommission {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][bool]$Value)
    $locked = Assert-SetupServersEditable $Model
    if ($locked) { return $locked }
    $server = Find-SetupServer -Model $Model -Name $Name
    if ($null -eq $server) { return 'This server is not in the list.' }
    $server.Decommission = $Value
    Sync-SetupServerList -Model $Model
    return $null
}

function Set-SetupServerSource {
    <# The setting of one source for one server only: Default (the general one), On or Off. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][ValidateSet('Default', 'On', 'Off')][string]$State)
    $locked = Assert-SetupServersEditable $Model
    if ($locked) { return $locked }
    $server = Find-SetupServer -Model $Model -Name $Name
    if ($null -eq $server) { return 'This server is not in the list.' }
    $row = @(Get-SetupSourceRow -Model $Model | Where-Object { $_.Key -ieq $Key }) | Select-Object -First 1
    if ($null -eq $row) { return 'This source is not one that the console edits.' }
    if ($State -eq 'Default') { [void]$server.Overrides.Remove($row.Key) }
    elseif ($row.Kind -eq 'Choice') { $server.Overrides[$row.Key] = $(if ($State -eq 'On') { 'Auto' } else { 'Never' }) }
    else { $server.Overrides[$row.Key] = ($State -eq 'On') }
    Sync-SetupServerList -Model $Model
    return $null
}

function Get-SetupServerSourceState {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Key)
    $server = Find-SetupServer -Model $Model -Name $Name
    if ($null -eq $server -or -not $server.Overrides.Contains($Key)) { return 'Default' }
    $value = $server.Overrides[$Key]
    if ($value -is [string]) { return $(if ($value -ieq 'Never') { 'Off' } else { 'On' }) }
    return $(if ($value) { 'On' } else { 'Off' })
}

# ---- the sources and the details -----------------------------------------------------------------------------------------------------------------------------

function Get-SetupSourceRow {
    <# The sources of the Collection screen, from the catalogue of the module and the keys that the writer knows: a row appears when both know its key. Group is mail, client or health. #>
    param([Parameter(Mandatory)]$Model)
    $writable = @(Get-SetupKeyList | Where-Object { $_.Path -like 'Sources.*' } | ForEach-Object { $_.Path.Substring(8) })
    $catalogue = @(Get-ExlSourceCatalogue | Where-Object { $_.Entry -eq 'Source' -and $_.Console -and $_.Key -in $writable })
    $order = @($script:SetupSourceWords.Keys)
    $rows = foreach ($item in $catalogue) {
        $key = [string]$item.Key
        $words = if ($script:SetupSourceWords.Contains($key)) { $script:SetupSourceWords[$key] } else { @{ Title = [string]$item.Label; Gives = [string]$item.Feeds } }
        $group = switch ($item.Function) { 'Transport' { 'mail' } 'ClientAccess' { 'client' } default { 'health' } }
        $value = Get-SetupSetting $Model "Sources.$key"
        $on = if ($item.Type -eq 'Choice') { [string]$value -ine 'Never' } else { [bool]$value }
        $rank = [array]::IndexOf($order, $key)
        [pscustomobject]@{
            Key = $key; Title = [string]$words.Title; Gives = [string]$words.Gives; Off = $(if ($words.ContainsKey('Off')) { [string]$words.Off } else { '' }); Note = $(if ($words.ContainsKey('Note')) { [string]$words.Note } else { '' })
            Needs = $(if ($words.ContainsKey('Needs')) { [string]$words.Needs } else { '' }); IsNew = $words.ContainsKey('New'); Group = $group; Function = [string]$item.Function; Kind = $(if ($item.Type -eq 'Choice') { 'Choice' } else { 'Bool' })
            On = $on; Rank = $(if ($rank -ge 0) { $rank } else { 1000 + [array]::IndexOf(@($catalogue), $item) })
        }
    }
    @($rows | Sort-Object { [array]::IndexOf(@('mail', 'client', 'health'), $_.Group) }, Rank)
}

function Set-SetupSource {
    <# Switches a source on or off for every server. The EWS back end is Auto or Never. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][bool]$On)
    $row = @(Get-SetupSourceRow -Model $Model | Where-Object { $_.Key -ieq $Key }) | Select-Object -First 1
    if ($null -eq $row) { return 'This source is not one that the console edits.' }
    $value = if ($row.Kind -eq 'Choice') { $(if ($On) { 'Auto' } else { 'Never' }) } else { $On }
    return Set-SetupSetting -Model $Model -Path "Sources.$($row.Key)" -Value $value
}

function Get-SetupDetailRow {
    param([Parameter(Mandatory)]$Model)
    foreach ($path in $script:SetupDetailWords.Keys) {
        [pscustomobject]@{ Path = $path; Title = $script:SetupDetailWords[$path].Title; Gives = $script:SetupDetailWords[$path].Gives; On = [bool](Get-SetupSetting $Model $path) }
    }
}

function Set-SetupDetail {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][bool]$On)
    if (-not $script:SetupDetailWords.Contains($Path)) { return 'This setting is not one that the console edits.' }
    return Set-SetupSetting -Model $Model -Path $Path -Value $On
}

# ---- the candidate and the module's verdict -------------------------------------------------------------------------------------------------------------------

function Get-SetupCandidateData {
    <# The data of the file with every change of the operator applied: what the module is asked to check. Nothing is validated here. #>
    param([Parameter(Mandatory)]$Model)
    $data = Copy-SetupData $Model.Snapshot.Data
    foreach ($path in $Model.Pending.Keys) {
        $row = Resolve-SetupKey $path
        if ($row.Kind -eq 'Servers') {
            $resolved = Resolve-SetupServer -Desired (ConvertTo-SetupServerList $Model.Pending[$path]) -Snapshot $Model.Snapshot
            $data['Servers'] = [object[]]$resolved.Entries
        }
        else { Set-SetupDataValue $data $row.Path (ConvertTo-SetupValue $row.Kind $Model.Pending[$path] $row.Path) }
    }
    return $data
}

function Get-SetupVerdict {
    <#
        The module's check of the candidate (the file with the changes), with a real time limit. Valid, Errors and Warnings (the module's lines), Settings (validated, with
        absolute paths), NotRead (named files outside the package folder, not opened), TimedOut. The answer is kept until the next change.
    #>
    param([Parameter(Mandatory)]$Model, [switch]$Refresh)
    if (-not $Refresh -and $null -ne $Model.Cache -and $Model.Cache.Revision -eq $Model.Revision) { return $Model.Cache.Result }
    if ($null -eq $Model.Snapshot) {
        $result = [pscustomobject]@{ Valid = $false; Errors = @($Model.LoadError.Message); Warnings = @(); Settings = $null; NotRead = @(); TimedOut = $false }
    }
    else {
        try {
            $data = Get-SetupCandidateData -Model $Model
            $call = Invoke-SetupLimited -Model $Model -Command 'Invoke-SetupValidation' -Parameters @{ Data = $data; Root = $Model.Root; Path = $Model.Snapshot.Path; PathsFile = $Model.PathsFile }
            if ($call.TimedOut) { $result = [pscustomobject]@{ Valid = $false; Errors = @("The check of the settings took more than $($script:SetupValidationSeconds.ToString([Globalization.CultureInfo]::InvariantCulture)) seconds and was stopped."); Warnings = @(); Settings = $null; NotRead = @(); TimedOut = $true } }
            elseif ($call.Output.Count -ne 1) { $result = [pscustomobject]@{ Valid = $false; Errors = @($(if ($call.Errors.Count) { $call.Errors[0] } else { 'The check of the settings gave no answer.' })); Warnings = @(); Settings = $null; NotRead = @(); TimedOut = $false } }
            else { $result = $call.Output[0] }
        }
        catch {
            $text = if ($_.Exception.Data.Contains('Code')) { ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '') } else { 'The settings could not be checked.' }
            $result = [pscustomobject]@{ Valid = $false; Errors = @(ConvertTo-SetupShown $text 300); Warnings = @(); Settings = $null; NotRead = @(); TimedOut = $false }
        }
    }
    $Model.Cache = [pscustomobject]@{ Revision = $Model.Revision; Result = $result }
    return $result
}

function Get-SetupScreenOfKey {
    <# The screen where a setting is changed, from the start of its key path. #>
    param([string]$Text)
    switch -Regex ($Text) {
        '^Servers?\b|^Section .Servers' { return 'Servers' }
        '^Sources\b|^Collection\.(SmtpConnectionCounts|TlsDetail|TrackingCustomData)' { return 'Collection' }
        '^Collection\.BackfillDays|^Health\b' { return 'Schedule' }
        '^Storage\b|^Report\b' { return 'Storage' }
        '^Mail\b' { return 'Mail' }
        default { return 'Review' }
    }
}

function ConvertTo-SetupProblem {
    <# One line of the module as a problem of the screens: Screen, Key (the path it starts with), Plain (words for the operator) and Tech (the module's own text, shown small). #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Line, [ValidateSet('Error', 'Warning')][string]$Level = 'Error')
    $tech = ConvertTo-SetupShown $Line 400
    $key = [regex]::Match($Line, '^(Section ''[A-Za-z]+''|[A-Za-z]+(\[\d+\])?(\.[A-Za-z]+(\[\d*\])?)*)').Value
    $screen = Get-SetupScreenOfKey $Line
    $value = { param([string]$Path) $v = Get-SetupSetting $Model $Path; if ($null -eq $v) { '?' } else { ConvertTo-SetupShown ([string]$v) 20 } }
    $plain = $tech
    switch -Regex ($Line) {
        '^Section ''Servers'' must list at least one' { $plain = 'Add at least one Exchange server.' }
        '^Storage\.DetailRetentionDays cannot be greater than Storage\.RetentionDays' { $plain = "Detail cannot be kept longer than usage: $(& $value 'Storage.DetailRetentionDays') days of detail is more than $(& $value 'Storage.RetentionDays') days of usage. Lower the detail or raise the usage." }
        '^Storage\.QueueDetailRetentionDays cannot be greater than Storage\.QueueRetentionDays' { $plain = "Fine queue figures cannot be kept longer than the hourly ones ($(& $value 'Storage.QueueDetailRetentionDays') against $(& $value 'Storage.QueueRetentionDays') days)." }
        '^(?<k>(Storage|Collection|Mail|Report)\.[A-Za-z]+) must be a whole number between (?<lo>\d+) and (?<hi>\d+)' {
            $m = [regex]::Match($Line, '^(?<k>(Storage|Collection|Mail|Report)\.[A-Za-z]+) must be a whole number between (?<lo>\d+) and (?<hi>\d+)')
            $plain = "$(Get-SetupLabel $m.Groups['k'].Value): enter a whole number from $([long]$m.Groups['lo'].Value | ForEach-Object { $_.ToString('N0', [Globalization.CultureInfo]::InvariantCulture) }) to $([long]$m.Groups['hi'].Value | ForEach-Object { $_.ToString('N0', [Globalization.CultureInfo]::InvariantCulture) })."
        }
        '^Report\.Formats ' { $plain = 'Tick CSV, HTML or both.' }
        '^Mail\.Enabled is \$true but Mail\.SmtpServer' { $plain = 'Write the name of the SMTP server.' }
        '^Mail\.Enabled is \$true but Mail\.From' { $plain = 'Write the sender address.' }
        '^Mail\.Enabled is \$true but Mail\.To' { $plain = 'Write at least one recipient.' }
        '^Mail\.Authentication = ''Basic'' sends a password' { $plain = 'A password cannot be sent without encryption. Choose STARTTLS or TLS, or another sign-in.' }
        '^Mail: ''(?<a>.*)'' is not an e-mail address' { $plain = "'$(ConvertTo-SetupShown ([regex]::Match($Line, '^Mail: ''(?<a>.*)'' is not an e-mail address').Groups['a'].Value) 60)' is not an e-mail address. Write the address only." }
        '^Servers\[\d+\]\.Name ''(?<n>.*)'' (?<why>is an IP address|contains a slash|is not a host name)' {
            $m = [regex]::Match($Line, '^Servers\[\d+\]\.Name ''(?<n>.*)'' (?<why>.*?)\. Check it')
            if ($m.Success) { $plain = "$(ConvertTo-SetupShown $m.Groups['n'].Value 80) $($m.Groups['why'].Value). Check it: the logs are read from this name." }
        }
    }
    [pscustomobject]@{ Level = $Level; Screen = $screen; Key = (ConvertTo-SetupShown $key 80); Plain = $plain; Tech = $tech }
}

function Get-SetupProblem {
    <# Every problem of the candidate for the screens: the numbers that are not numbers, then the module's errors, then its warnings. Screen limits them to one screen. #>
    param([Parameter(Mandatory)]$Model, [string]$Screen)
    $problems = [Collections.Generic.List[object]]::new()
    foreach ($path in $Model.Drafts.Keys) {
        $problems.Add([pscustomobject]@{ Level = 'Error'; Screen = (Get-SetupScreenOfKey $path); Key = $path; Plain = "$(Get-SetupLabel $path): $($Model.Drafts[$path].Problem)"; Tech = '' })
    }
    if ($null -ne $Model.LoadError) {
        $problems.Add([pscustomobject]@{ Level = 'Error'; Screen = 'Check'; Key = ''; Plain = $Model.LoadError.Message; Tech = $Model.LoadError.Code })
    }
    else {
        $verdict = Get-SetupVerdict -Model $Model
        foreach ($line in @($verdict.Errors)) { $problems.Add((ConvertTo-SetupProblem -Model $Model -Line ([string]$line) -Level Error)) }
        foreach ($line in @($verdict.Warnings)) { $problems.Add((ConvertTo-SetupProblem -Model $Model -Line ([string]$line) -Level Warning)) }
        if (-not @(Get-SetupFormat -Model $Model).Count) {
            $problems.Add([pscustomobject]@{ Level = 'Error'; Screen = 'Storage'; Key = 'Report.Formats'; Plain = 'Tick CSV, HTML or both.'; Tech = "Report.Formats must contain 'Csv', 'Html' or both." })
        }
    }
    if ($Screen) { return @($problems | Where-Object { $_.Screen -eq $Screen }) }
    return $problems.ToArray()
}

function Get-SetupChangeCount {
    param([Parameter(Mandatory)]$Model)
    return @($Model.Pending.Keys).Count
}

function Get-SetupScreenInfo {
    <# Whether the operator may go on from a screen, its problems, and the line of the footer (always what is true now). #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Screen, [bool]$Acknowledged)
    $problems = @(Get-SetupProblem -Model $Model)
    $errors = @($problems | Where-Object { $_.Level -eq 'Error' -and $_.Screen -eq $Screen })
    $changes = Get-SetupChangeCount $Model
    $save = Get-SetupSavePolicy -Model $Model
    $can = $true
    $footer = ''
    switch ($Screen) {
        'Servers' {
            $can = ($Model.Servers.Count -gt 0) -and $errors.Count -eq 0
            if (-not $Model.Servers.Count) { $footer = 'Add at least one server to continue.' }
        }
        'Storage' { $can = $errors.Count -eq 0 }
        'Mail' { $can = $errors.Count -eq 0 }
        'Collection' { $can = $errors.Count -eq 0 }
        'Schedule' { $can = $errors.Count -eq 0 }
        'Review' {
            $all = @($problems | Where-Object Level -eq 'Error')
            $can = $save.CanSave -and $Acknowledged -and $all.Count -eq 0
            $footer = if ($all.Count) { 'The module refuses this configuration: go back to fix it.' } elseif (-not $save.CanSave) { Get-SetupSaveReason $save } elseif ($Acknowledged) { 'Ready to save.' } else { 'Tick the box to enable Save.' }
        }
    }
    if (-not $footer) {
        if ($errors.Count) { $footer = 'Fix the red message to continue.' }
        elseif ($Model.Saved) { $footer = '' }
        elseif ($changes) { $footer = "$(ConvertTo-SetupCount $changes 'setting' 'settings') to change. Nothing is written until the Review screen." }
        else { $footer = 'Nothing is written until the Review screen.' }
    }
    [pscustomobject]@{ Screen = $Screen; CanContinue = $can; Problems = $problems; Errors = $errors; Footer = $footer }
}

# ---- saving ---------------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupSavePolicy {
    <# Whether Save and the elevated restart may be on: elevated, nobody but the administrators, SYSTEM and TrustedInstaller can write the folders, the file was read, nothing is a demonstration. #>
    param([Parameter(Mandatory)]$Model)
    $reasons = [Collections.Generic.List[string]]::new()
    if ($Model.Demo) { $reasons.Add('Demonstration') }
    if (-not $Model.Facts.Elevated) { $reasons.Add('NotElevated') }
    if (@($Model.Facts.Findings).Count) { $reasons.Add('WritableFolder') }
    if ($null -eq $Model.Snapshot) { $reasons.Add('NotRead') }
    if ($Model.Busy) { $reasons.Add('ConsoleBusy') }
    [pscustomobject]@{ CanSave = ($reasons.Count -eq 0); Reasons = $reasons.ToArray(); Findings = @($Model.Facts.Findings); CanRestart = ((-not $Model.Facts.Elevated) -and -not @($Model.Facts.Findings).Count) }
}

function Get-SetupSaveReason {
    param([Parameter(Mandatory)]$Policy)
    if ($Policy.Reasons -contains 'NotRead') { return 'The configuration file was not read: nothing can be saved.' }
    if ($Policy.Reasons -contains 'ConsoleBusy') { return 'Another setup console is open on this package folder: this one is read-only.' }
    if ($Policy.Reasons -contains 'NotElevated') { return 'Saving needs an administrator.' }
    if ($Policy.Reasons -contains 'WritableFolder') { return 'Saving is off: an account that is not an administrator can change the package folder.' }
    if ($Policy.Reasons -contains 'Demonstration') { return 'This is a demonstration: nothing can be saved.' }
    return ''
}

function Get-SetupDiff {
    <#
        What Save would write, through the writer (Get-SetupPatch), for the Review screen: one row for each setting that changes, with the literal as it is now in the
        file and the literal exactly as it will be written; the settings that only repeat their default and are not written; the keys of the file that the console does not know.
        Nothing is written. Valid is false (and Rows empty) when the module refuses the candidate.
    #>
    param([Parameter(Mandatory)]$Model)
    $empty = [pscustomobject]@{ Valid = $false; Rows = @(); NotWritten = @(); Unknown = @(); Warnings = @(); Errors = @(); NotRead = @() }
    if ($null -eq $Model.Snapshot) { return $empty }
    $verdict = Get-SetupVerdict -Model $Model
    if (-not $verdict.Valid) { $empty.Errors = @($verdict.Errors); return $empty }
    if (-not $Model.Pending.Count) { return [pscustomobject]@{ Valid = $true; Rows = @(); NotWritten = @(); Unknown = @(Get-SetupUnknownKey -Model $Model); Warnings = @($verdict.Warnings); Errors = @(); NotRead = @($verdict.NotRead) } }
    $changes = @{}
    foreach ($path in $Model.Pending.Keys) { $changes[$path] = $Model.Pending[$path] }
    try { $patch = Get-SetupBoundedPatch -Model $Model -Changes $changes }
    catch {
        $detail = if ($_.Exception.Data.Contains('Detail')) { @($_.Exception.Data['Detail']) } else { @() }
        $empty.Errors = @(@(ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '') 300) + @($detail | ForEach-Object { ConvertTo-SetupShown ([string]$_) 300 }))
        return $empty
    }
    $rows = [Collections.Generic.List[object]]::new()
    $descriptions = @{ Servers = 'The Exchange servers read by the collection, and what each does.' }
    foreach ($item in @($patch.Applied)) {
        $row = Resolve-SetupKey $item.Path
        $was = Get-SetupDataValue $Model.Snapshot.Data $row.Path
        if ($row.Kind -eq 'Servers') {
            $resolved = Resolve-SetupServer -Desired (ConvertTo-SetupServerList $Model.Pending['Servers']) -Snapshot $Model.Snapshot
            $nowText = (@($resolved.Texts | ForEach-Object { ConvertTo-SetupShown $_ 400 })) -join "`n"
            $wasText = if ($was.Exists) { (@(Get-SetupServerFileText -Snapshot $Model.Snapshot | ForEach-Object { ConvertTo-SetupShown $_ 400 })) -join "`n" } else { '(not in the file)' }
        }
        else {
            $expected = Get-SetupDataValue $patch.Expected $row.Path
            $nowText = ConvertTo-SetupShown (ConvertTo-SetupLiteral $expected.Value) 400
            $wasText = if ($was.Exists) { ConvertTo-SetupShown (ConvertTo-SetupLiteral $was.Value) 400 } else { '(not in the file)' }
        }
        $why = if ($descriptions.ContainsKey($row.Path)) { $descriptions[$row.Path] } elseif ($row.Comment) { $row.Comment } else { Get-SetupKeyWords $row.Path }
        $rows.Add([pscustomobject]@{ Section = $(if ($row.Path -eq 'Servers') { 'Servers' } else { $row.Path.Split('.')[0] }); Key = $row.Path; Was = $wasText; Now = $nowText; Why = (ConvertTo-SetupShown ([string]$why) 160); Action = $item.Action })
    }
    [pscustomobject]@{
        Valid = $true; Rows = $rows.ToArray(); NotWritten = @($patch.Skipped); Unknown = @(Get-SetupUnknownKey -Model $Model); Warnings = @($patch.Warnings)
        Errors = @(); NotRead = @($patch.NotRead)
    }
}

function Get-SetupServerFileText {
    <# The server blocks of the file as they are written there, one line each: the pairs in the order of the file, each with its own text. #>
    param([Parameter(Mandatory)]$Snapshot)
    $pair = Find-SetupPair (Get-SetupRootTable $Snapshot.Ast) 'Servers'
    if ($null -eq $pair) { return @() }
    foreach ($table in (Get-SetupServerTable (Get-SetupExpression $pair))) {
        $parts = foreach ($item in @(Get-SetupPairs $table $Snapshot.Text)) { "$($item.Key) = $(($item.Text -replace '\s*\r?\n\s*', ' '))" }
        '@{ ' + ($parts -join '; ') + ' }'
    }
}

function Get-SetupKeyWords {
    <# A few plain words for a key of the closed list that the writer gives no comment for. #>
    param([string]$Path)
    $words = @{
        'Storage.DatabasePath' = 'Where the database is'; 'Storage.RetentionDays' = 'Days of usage kept'; 'Storage.DetailRetentionDays' = 'Days of detail kept'
        'Storage.QueueDetailRetentionDays' = 'Days of fine queue figures'; 'Storage.QueueRetentionDays' = 'Days of hourly queue figures'
        'Report.OutputPath' = 'Where the reports are written'; 'Report.TimeZone' = 'Time zone of the days in the reports'; 'Report.DefaultType' = 'Report made when no type is asked'
        'Report.Formats' = 'Files written for a report'; 'Report.DecommissionServers' = 'Servers shown in Servers to decommission'; 'Health.Tasks.Names' = 'Tasks the health check expects'
        'Collection.BackfillDays' = 'Days of logs read by the first collection'; 'Collection.SmtpConnectionCounts' = 'SMTP connections counted per hour'
        'Collection.TlsDetail' = 'Cipher and key exchange of each SMTP session'; 'Collection.TrackingCustomData' = 'Transport rule details from tracking events'
        'Mail.Enabled' = 'Reports sent by e-mail'; 'Mail.SmtpServer' = 'SMTP server'; 'Mail.Port' = 'Port'; 'Mail.Encryption' = 'Encryption'; 'Mail.Authentication' = 'Sign-in to the SMTP server'
        'Mail.From' = 'Sender'; 'Mail.To' = 'Recipients'; 'Mail.Attach' = 'What is attached'; 'Mail.CredentialScope' = 'Who can read the stored password'
    }
    if ($words.ContainsKey($Path)) { return $words[$Path] }
    if ($Path -like 'Sources.*') {
        $key = $Path.Substring(8)
        if ($script:SetupSourceWords.Contains($key)) { return $script:SetupSourceWords[$key].Title }
    }
    return $Path
}

function Get-SetupUnknownKey {
    <# The keys of the file that the module does not know (a typo, or a key of a later version): the keys of each block of the raw file against the keys of the validated settings. They are kept as they are. #>
    param([Parameter(Mandatory)]$Model)
    if ($null -eq $Model.Snapshot) { return @() }
    $verdict = Get-SetupVerdict -Model $Model
    if (-not $verdict.Valid -or $null -eq $verdict.Settings) { return @() }
    $found = [Collections.Generic.List[string]]::new()
    foreach ($section in 'Sources', 'Collection', 'Storage', 'Report') {
        $raw = Get-SetupDataValue $Model.Snapshot.Data $section
        $known = $verdict.Settings[$section]
        if (-not $raw.Exists -or $raw.Value -isnot [Collections.IDictionary] -or $null -eq $known) { continue }
        foreach ($key in $raw.Value.Keys) {
            $has = if ($known -is [Collections.IDictionary]) { $known.Contains([string]$key) } else { $null -ne $known.PSObject.Properties[[string]$key] }
            if (-not $has) { $found.Add("$section.$(ConvertTo-SetupShown ([string]$key) 60)") }
        }
    }
    return $found.ToArray()
}

function Get-SetupKeptArea {
    <# What the file holds that the console does not edit, in words: for the Check and Review screens. #>
    param([Parameter(Mandatory)]$Model)
    $kept = [Collections.Generic.List[string]]::new()
    if ($null -eq $Model.Snapshot) { return @() }
    $data = $Model.Snapshot.Data
    $performance = Get-SetupDataValue $data 'Sources.PerformanceLog'
    if ($performance.Exists) { $kept.Add('Exchange performance logs (PerformanceLog)') }
    $noise = Get-SetupDataValue $data 'Noise'
    if ($noise.Exists -and $noise.Value -is [Collections.IDictionary] -and $noise.Value.Count) { $kept.Add("Noise ($(ConvertTo-SetupCount $noise.Value.Count 'list' 'lists'))") }
    $security = Get-SetupDataValue $data 'Security'
    if ($security.Exists -and $security.Value -is [Collections.IDictionary] -and $security.Value.Count) { $kept.Add("Security ($(ConvertTo-SetupCount $security.Value.Count 'setting' 'settings'))") }
    $kept.Add('Logging')
    $kept.Add('Report details')
    return $kept.ToArray()
}

function Test-SetupFileChanged {
    <# Whether the file on disk is no longer the one that was opened (a demonstration never changes). #>
    param([Parameter(Mandatory)]$Model)
    if ($Model.Demo -or $null -eq $Model.Snapshot) { return $false }
    return -not (Test-SetupSnapshotCurrent $Model.Snapshot)
}

function Update-SetupFromDisk {
    <#
        The file was edited meanwhile: reads it again and merges the operator's changes into it (the writer's three-way merge). Returns the merge: the collisions with
        the three values each, what is already applied, what changed on disk. With Apply the model takes the merged state (the new file as its base, the changes that
        remain as its pending changes, a collision resolved by Resolution: path to Ours or Theirs); without it nothing in the model changes.
    #>
    param([Parameter(Mandatory)]$Model, [hashtable]$Resolution = @{}, [switch]$Apply)
    $current = Open-SetupConfig -Path $Model.ConfigPath
    $pending = @{}
    foreach ($path in $Model.Pending.Keys) { $pending[$path] = $Model.Pending[$path] }
    $merge = Merge-SetupChange -Base $Model.Snapshot -Current $current -Pending $pending -Resolution $Resolution
    if ($Apply -and -not @($merge.Unresolved).Count) {
        $Model.Snapshot = $current
        $Model.Pending = [ordered]@{}
        foreach ($path in $merge.Changes.Keys) { $Model.Pending[$path] = $merge.Changes[$path] }
        $Model.Drafts = [ordered]@{}
        Initialize-SetupServerList -Model $Model
        $Model.Revision++
    }
    return $merge
}

function Update-SetupFromRefusal {
    <# The writer refused a save (SaveNotAllowed) for a reason that was not known when the window opened: the facts follow it, so that Save and the next steps are off from now on. Detail is the writer's: reason codes, then one line for each account that can write. #>
    param([Parameter(Mandatory)]$Model, [string[]]$Detail = @())
    if ($Detail -contains 'NotElevated') { $Model.Facts.Elevated = $false }
    if ($Detail -contains 'WritableFolder') {
        $Model.Facts.Findings = @($Detail | Where-Object { $_ -notin 'NotElevated', 'WritableFolder' } | ForEach-Object {
                $parts = ([string]$_).Split(' ', 2)
                [pscustomobject]@{ Sid = (ConvertTo-SetupShown $parts[0] 80); Path = $(if ($parts.Count -gt 1) { ConvertTo-SetupShown $parts[1] 200 } else { '' }); Rights = 'Write' }
            })
        if (-not @($Model.Facts.Findings).Count) { $Model.Facts.Findings = @([pscustomobject]@{ Sid = ''; Path = $Model.Root; Rights = 'unreadable' }) }
    }
}

function Save-SetupModel {
    <#
        Writes the changes: the writer's whole path (lock, patch checked by the module, backup, work file read back, replace, the module reads the result), then the mail
        account when a password was typed (MailCredential, handed once to Save-ExlMailCredential: never kept here). Returns Saved, Applied, BackupPath, CredentialSaved and
        CredentialError. Throws the writer's error (Data['Code']): FileChanged writes nothing, and Update-SetupFromDisk takes it from there.
    #>
    param([Parameter(Mandatory)]$Model, [pscredential]$MailCredential)
    $policy = Get-SetupSavePolicy -Model $Model
    if (-not $policy.CanSave) { throw (New-SetupError 'SaveNotAllowed' (Get-SetupSaveReason $policy)) }
    $verdict = Get-SetupVerdict -Model $Model -Refresh
    if (-not $verdict.Valid) { throw (New-SetupError 'CandidateInvalid' 'The module refuses these settings.' -Detail @($verdict.Errors)) }
    $refused = @(Get-SetupProblem -Model $Model | Where-Object Level -eq 'Error')
    if ($refused.Count) { throw (New-SetupError 'CandidateInvalid' 'Some settings are not complete.' -Detail @($refused | ForEach-Object Plain)) }
    $changes = @{}
    foreach ($path in $Model.Pending.Keys) { $changes[$path] = $Model.Pending[$path] }
    if ($changes.Count) { [void](Get-SetupBoundedPatch -Model $Model -Changes $changes) }
    $result = Save-SetupConfig -Snapshot $Model.Snapshot -Changes $changes -Root $Model.Root -PathsFile $Model.PathsFile
    $credentialSaved = $false
    $credentialError = ''
    if ($result.Saved -or -not $changes.Count) {
        $Model.Snapshot = $result.Snapshot
        $Model.Pending = [ordered]@{}
        $Model.Drafts = [ordered]@{}
        $Model.Revision++
        Initialize-SetupServerList -Model $Model
        $Model.Saved = $true
    }
    if ($null -ne $MailCredential) {
        try {
            $after = Get-SetupVerdict -Model $Model -Refresh
            if (-not $after.Valid) { throw 'The saved settings could not be read back.' }
            & (Get-SetupModule) { param($s, $c) Save-ExlMailCredential -Settings $s -Credential $c } $after.Settings $MailCredential
            $credentialSaved = $true
        }
        catch { $credentialError = ConvertTo-SetupShown ([string]$_.Exception.Message) 300 }
    }
    $Model.SaveResult = [pscustomobject]@{ Saved = [bool]$result.Saved; Applied = @($result.Applied); BackupPath = $result.BackupPath; CredentialSaved = $credentialSaved; CredentialError = $credentialError }
    return $Model.SaveResult
}

# ---- the history, the zone, the tasks, the first collection, the mail ----------------------------------------------------------------------------------------

function Get-SetupHistoryPreset {
    <# Short, Standard, Long or Custom from the days of usage and of detail. #>
    param([Parameter(Mandatory)]$Model)
    $ret = Get-SetupSetting $Model 'Storage.RetentionDays'
    $det = Get-SetupSetting $Model 'Storage.DetailRetentionDays'
    foreach ($name in $script:SetupHistoryPresets.Keys) {
        if ([long]$ret -eq $script:SetupHistoryPresets[$name][0] -and [long]$det -eq $script:SetupHistoryPresets[$name][1]) { return $name }
    }
    return 'Custom'
}

function Set-SetupHistoryPreset {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Preset)
    $name = @($script:SetupHistoryPresets.Keys | Where-Object { $_ -ieq $Preset }) | Select-Object -First 1
    if ($null -eq $name) { return $null }
    $values = $script:SetupHistoryPresets[$name]
    $first = Set-SetupSetting -Model $Model -Path 'Storage.DetailRetentionDays' -Value ([int]$values[1])
    $second = Set-SetupSetting -Model $Model -Path 'Storage.RetentionDays' -Value ([int]$values[0])
    return $(if ($first) { $first } else { $second })
}

function Get-SetupFormat {
    <# The files written for a report that the screen shows ticked: Csv, Html, both or (until the operator ticks one) none. #>
    param([Parameter(Mandatory)]$Model)
    @(@(Get-SetupSetting $Model 'Report.Formats') | Where-Object { $_ -in 'Csv', 'Html' } | ForEach-Object { [string]$_ })
}

function Set-SetupFormat {
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][ValidateSet('Csv', 'Html')][string]$Format, [Parameter(Mandatory)][bool]$On)
    $now = @(Get-SetupFormat -Model $Model | Where-Object { $_ -ne $Format })
    $list = @(@('Csv', 'Html') | Where-Object { $_ -in $now -or ($On -and $_ -eq $Format) })
    return Set-SetupSetting -Model $Model -Path 'Report.Formats' -Value ([object[]]$list)
}

function Get-SetupTimeZoneList {
    <# The time zones of this computer (id and name) and the id of the computer's own zone; the id of the file is added when Windows does not list it. #>
    param([Parameter(Mandatory)]$Model)
    $zones = @([TimeZoneInfo]::GetSystemTimeZones() | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Name = (ConvertTo-SetupShown $_.DisplayName 80) } })
    $current = [string](Get-SetupSetting $Model 'Report.TimeZone')
    if ($current -and -not @($zones | Where-Object { $_.Id -ieq $current }).Count) { $zones = @([pscustomobject]@{ Id = (ConvertTo-SetupShown $current 80); Name = (ConvertTo-SetupShown $current 80) }) + $zones }
    [pscustomobject]@{ Zones = $zones; Computer = $(if ($Model.Demo) { $script:SetupDemoZone } else { [TimeZoneInfo]::Local.Id }); Current = (ConvertTo-SetupShown $current 80) }
}

function Get-SetupTaskChoice {
    <# The tasks that the health check expects, as the Schedule screen shows them: the collection (always), the daily and the monthly report, with the real task when it was read. #>
    param([Parameter(Mandatory)]$Model)
    $names = @(@(Get-SetupSetting $Model 'Health.Tasks.Names') | Where-Object { $_ } | ForEach-Object { [string]$_ })
    $find = { param([string]$Class) @($names | Where-Object { $_ -match $script:SetupTaskClasses[$Class] }) | Select-Object -First 1 }
    $task = { param([string]$Name) if ($Name) { @($Model.Facts.Tasks | Where-Object { $_.Name -ieq $Name }) | Select-Object -First 1 } }
    $defaults = if ($null -ne $Model.Baseline) { @(@($Model.Baseline.Health.Tasks.Names) | ForEach-Object { [string]$_ }) } else { @() }
    $rows = foreach ($class in $script:SetupTaskClasses.Keys) {
        $name = & $find $class
        $record = & $task $(if ($name) { $name } else { @($defaults | Where-Object { $_ -match $script:SetupTaskClasses[$class] }) | Select-Object -First 1 })
        [pscustomobject]@{
            Class = $class; Name = $(if ($name) { ConvertTo-SetupShown $name 80 } else { '' }); Included = [bool]$name; Required = ($class -eq 'Collect'); Task = $record
            State = $(if ($null -eq $record) { 'Unknown' } elseif (-not $record.Readable) { 'Unreadable' } elseif (-not $record.Found) { 'NotCreated' } else { 'Created' })
        }
    }
    return @($rows)
}

function Set-SetupTask {
    <# Includes or leaves out the daily or the monthly report in the list of tasks that the health check expects. A name of the file that is none of the three kinds is kept. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][ValidateSet('Daily', 'Monthly')][string]$Class, [Parameter(Mandatory)][bool]$Included)
    $names = [Collections.Generic.List[string]]::new()
    foreach ($name in @(Get-SetupSetting $Model 'Health.Tasks.Names')) { if ($name) { $names.Add([string]$name) } }
    $matching = @($names | Where-Object { $_ -match $script:SetupTaskClasses[$Class] })
    if ($Included -and -not $matching.Count) {
        $default = if ($null -ne $Model.Baseline) { @(@($Model.Baseline.Health.Tasks.Names) | Where-Object { $_ -match $script:SetupTaskClasses[$Class] }) | Select-Object -First 1 } else { $null }
        if (-not $default) { $default = "Exchange Log Report - $($Class.ToLowerInvariant()) report" }
        $names.Add([string]$default)
    }
    elseif (-not $Included) { foreach ($name in $matching) { [void]$names.Remove($name) } }
    return Set-SetupSetting -Model $Model -Path 'Health.Tasks.Names' -Value ([object[]]$names.ToArray())
}

function Get-SetupMail {
    <# The mail settings as the screen shows them (To as one text, a line for each address). The account of a password-less sign-in is not here: the password never is. #>
    param([Parameter(Mandatory)]$Model)
    [pscustomobject]@{
        Enabled = [bool](Get-SetupSetting $Model 'Mail.Enabled'); Server = [string](Get-SetupSetting $Model 'Mail.SmtpServer'); Port = [string](Get-SetupSetting $Model 'Mail.Port')
        Encryption = [string](Get-SetupSetting $Model 'Mail.Encryption'); Authentication = [string](Get-SetupSetting $Model 'Mail.Authentication'); Attach = [string](Get-SetupSetting $Model 'Mail.Attach')
        From = [string](Get-SetupSetting $Model 'Mail.From'); To = (@(Get-SetupSetting $Model 'Mail.To') -join [Environment]::NewLine); Account = $Model.MailAccount
    }
}

function Set-SetupMailAddress {
    <# The recipients typed one for each line (a semicolon or a comma also separates them). #>
    param([Parameter(Mandatory)]$Model, [AllowNull()][string]$Text)
    $items = @(([string]$Text) -split '[\r\n;,]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    return Set-SetupSetting -Model $Model -Path 'Mail.To' -Value ([object[]]$items)
}

function Set-SetupMailEncryption {
    <# Sets the encryption and, as the screen does, moves the port between 25 and 465 when it still holds the usual one of the other kind. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Value)
    $problem = Set-SetupSetting -Model $Model -Path 'Mail.Encryption' -Value $Value
    if ($problem) { return $problem }
    $port = [long](Get-SetupSetting $Model 'Mail.Port')
    if ($Value -ieq 'Tls' -and ($port -eq 25 -or $port -eq 0)) { [void](Set-SetupSetting -Model $Model -Path 'Mail.Port' -Value 465) }
    elseif ($Value -ine 'Tls' -and $port -eq 465) { [void](Set-SetupSetting -Model $Model -Path 'Mail.Port' -Value 25) }
    return $null
}

# ---- what the reports will show --------------------------------------------------------------------------------------------------------------------------------

function Get-SetupView {
    <# The views of the reports and what each will show with these sources and these servers: Name, State (ok, warn, crit, idle) and Text. Empty while the candidate is refused. #>
    param([Parameter(Mandatory)]$Model)
    $verdict = Get-SetupVerdict -Model $Model
    if (-not $verdict.Valid -or $null -eq $verdict.Settings) { return @() }
    $settings = $verdict.Settings
    $module = Get-SetupModule
    $servers = @($settings.Servers)
    $functions = @{}
    $effective = @{}
    foreach ($server in $servers) {
        $functions[$server.Name] = @(& $module { param($s) Get-ExlServerFunction -Server $s } $server)
        $effective[$server.Name] = & $module { param($s, $c) Get-ExlServerSource -Server $s -Settings $c } $server $settings
    }
    $reads = {
        param([string]$Key, [string[]]$Among)
        foreach ($server in $servers) {
            if ($Among -and $server.Name -notin $Among) { continue }
            $value = $effective[$server.Name][$Key]
            if ($value -is [bool] -and $value) { return $true }
            if ($value -is [string] -and $value -ine 'Never' -and $value) { return $true }
        }
        return $false
    }
    $title = { param([string]$Key) $row = @(Get-SetupSourceRow -Model $Model | Where-Object Key -eq $Key) | Select-Object -First 1; if ($row) { $row.Title.ToLowerInvariant() } else { $Key } }
    $names = { param($list) (@($list | ForEach-Object { ConvertTo-SetupShown ([string]$_.Name) 60 }) -join ', ') }
    $view = [Collections.Generic.List[object]]::new()
    $add = { param([string]$Name, [string]$State, [string]$Text) $view.Add([pscustomobject]@{ Name = $Name; State = $State; Text = $Text }) }
    $transport = @($servers | Where-Object { 'Transport' -in $functions[$_.Name] })
    $client = @($servers | Where-Object { 'ClientAccess' -in $functions[$_.Name] })
    # Mail flow
    if (-not $transport.Count) { $state = 'idle'; $text = 'No server does mail flow: the view stays empty.' }
    elseif (-not (& $reads 'MessageTracking') -and -not (& $reads 'SmtpReceive') -and -not (& $reads 'SmtpSend')) { $state = 'crit'; $text = 'Nothing to show: message tracking and the SMTP logs are all off.' }
    else {
        $missing = @('SmtpReceive', 'SmtpSend', 'MessageTracking', 'QueueLog', 'ConnectivityLog', 'QueueDatabaseSize' | Where-Object { -not (& $reads $_) } | ForEach-Object { & $title $_ })
        $state = $(if ($missing.Count) { 'warn' } else { 'ok' }); $text = $(if ($missing.Count) { 'Partly: without ' + ($missing -join ', ') + '.' } else { 'Complete.' })
    }
    if ($transport.Count -and $transport.Count -lt $servers.Count) { $text += " Servers: $(& $names $transport)." }
    & $add 'Mail flow' $state $text
    # Client access
    if (-not $client.Count) { $state = 'idle'; $text = 'No server serves clients: the view stays empty.' }
    elseif (-not (& $reads 'HttpProxy')) { $state = 'crit'; $text = 'Nothing to show: client requests are off.' }
    else {
        $missing = @('IisFrontEnd', 'MapiBackEnd', 'EasBackEnd', 'EwsBackEnd' | Where-Object { -not (& $reads $_) } | ForEach-Object { & $title $_ })
        $state = $(if ($missing.Count) { 'warn' } else { 'ok' }); $text = $(if ($missing.Count) { 'Partly: without ' + ($missing -join ', ') + '.' } else { 'Complete.' })
    }
    if ($client.Count -and $client.Count -lt $servers.Count) { $text += " Servers: $(& $names $client)." }
    & $add 'Client access' $state $text
    # Usage
    $http = & $reads 'HttpProxy'; $tracking = & $reads 'MessageTracking'
    if (-not $http -and -not $tracking) { & $add 'Usage' 'crit' 'Nothing to show: client requests and message tracking are off.' }
    elseif (-not $http) { & $add 'Usage' 'warn' 'Mail volumes only: who uses which server needs client requests.' }
    else { & $add 'Usage' 'ok' 'Complete: real users, servers really used, sign-in methods.' }
    # Health
    $counters = & $reads 'PerformanceCounters'; $sizes = & $reads 'DatabaseSize'
    if (-not $counters -and -not $sizes) { & $add 'Health' 'idle' 'Empty: no counter and no database size is collected.' }
    elseif (-not $counters) { & $add 'Health' 'warn' 'Database sizes only: no latency or counter curves.' }
    elseif (-not $sizes) { & $add 'Health' 'warn' 'Counters only: no size, growth or free space of the databases.' }
    else { & $add 'Health' 'ok' 'Complete.' }
    # Servers to decommission
    $leaving = @($servers | Where-Object { $_.Decommission })
    if (-not $leaving.Count) { & $add 'To decommission' 'idle' 'Not shown: no server is marked for removal.' }
    else {
        $lost = @()
        if (-not $http) { $lost += 'client requests' }
        if (-not (& $reads 'SmtpReceive') -and -not $tracking) { $lost += 'SMTP and tracking' }
        $text = $(if ($lost.Count) { 'Cannot be judged without ' + ($lost -join ' and ') + '. ' } else { '' }) + "$($leaving.Count) server(s): $(& $names $leaving). Both client access and SMTP are read for them."
        & $add 'To decommission' $(if ($lost.Count) { 'warn' } else { 'ok' }) $text
    }
    return $view.ToArray()
}

function Get-SetupSourceUser {
    <# The servers that read a source with the settings as they are now, and how many servers there are. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Key)
    $verdict = Get-SetupVerdict -Model $Model
    if (-not $verdict.Valid -or $null -eq $verdict.Settings) { return $null }
    $module = Get-SetupModule
    $users = [Collections.Generic.List[string]]::new()
    foreach ($server in @($verdict.Settings.Servers)) {
        $value = (& $module { param($s, $c) Get-ExlServerSource -Server $s -Settings $c } $server $verdict.Settings)[$Key]
        if (($value -is [bool] -and $value) -or ($value -is [string] -and $value -and $value -ine 'Never')) { $users.Add((ConvertTo-SetupShown $server.Name 60)) }
    }
    [pscustomobject]@{ Users = $users.ToArray(); Total = @($verdict.Settings.Servers).Count }
}

function Get-SetupSummary {
    <# The whole setup in five lines of plain words (Servers, Collection, History, Schedule, E-mail), for the Review screen. #>
    param([Parameter(Mandatory)]$Model)
    $servers = @(Get-SetupServer -Model $Model)
    $count = { param([string]$Use) @($servers | Where-Object { $_.Use -eq $Use }).Count }
    $leaving = @($servers | Where-Object Decommission)
    $line = "$(ConvertTo-SetupCount $servers.Count 'server' 'servers'): $(& $count 'Both') with mail flow and client access, $(& $count 'Transport') mail flow only, $(& $count 'ClientAccess') client access only."
    if ($leaving.Count) { $line += ' To decommission: ' + (@($leaving | ForEach-Object { ConvertTo-SetupShown $_.Name 60 }) -join ', ') + '.' }
    $rows = @(Get-SetupSourceRow -Model $Model)
    $off = @($rows | Where-Object { -not $_.On } | ForEach-Object Title)
    $collection = "$(@($rows | Where-Object On).Count) of $($rows.Count) sources on"
    if ($off.Count) { $collection += '; off: ' + (@($off | Select-Object -First 3) -join ', ') + $(if ($off.Count -gt 3) { " and $($off.Count - 3) more" } else { '' }) }
    $tasks = @(Get-SetupTaskChoice -Model $Model | Where-Object Included | ForEach-Object { switch ($_.Class) { 'Collect' { 'collection every hour' } 'Daily' { 'daily report at 07:00' } 'Monthly' { 'monthly report on the 1st' } } })
    $mail = Get-SetupMail -Model $Model
    $mailLine = if ($mail.Enabled) { "Reports sent through $(if ($mail.Server) { ConvertTo-SetupShown $mail.Server 80 } else { '(server not set)' })." } else { 'Off.' }
    @(
        [pscustomobject]@{ Name = 'Servers'; Text = $line }
        [pscustomobject]@{ Name = 'Collection'; Text = "$collection." }
        [pscustomobject]@{ Name = 'History'; Text = "$(Get-SetupSetting $Model 'Storage.RetentionDays') days of usage, $(Get-SetupSetting $Model 'Storage.DetailRetentionDays') days of detail; days and hours in $(ConvertTo-SetupShown ([string](Get-SetupSetting $Model 'Report.TimeZone')) 60); database $(ConvertTo-SetupShown ([string](Get-SetupSetting $Model 'Storage.DatabasePath')) 120)." }
        [pscustomobject]@{ Name = 'Schedule'; Text = "$($tasks -join ', '). First collection reads $(Get-SetupSetting $Model 'Collection.BackfillDays') days." }
        [pscustomobject]@{ Name = 'E-mail'; Text = $mailLine }
    )
}

# ---- the checks ----------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupDiscovered {
    <# The mailbox servers that Discover recorded in its own file (inside the package folder, read as data), and those of them that are not in the list yet. A demonstration answers with made-up servers once Discover was run. #>
    param([Parameter(Mandatory)]$Model, [switch]$Ran)
    $names = [Collections.Generic.List[string]]::new()
    if ($Model.Demo) { if ($Ran) { foreach ($name in 'EX-MBX-01', 'EX-MBX-02', 'EX-MBX-03', 'EX-MBX-04') { $names.Add($name) } } }
    elseif ((Test-SetupWithin $Model.PathsFile $Model.Root) -and [IO.File]::Exists($Model.PathsFile) -and ([IO.FileInfo]::new($Model.PathsFile)).Length -le $script:SetupConfigMaxBytes) {
        try {
            $data = Import-PowerShellDataFile -LiteralPath $Model.PathsFile -ErrorAction Stop
            if ($data -is [hashtable] -and $data['Servers'] -is [hashtable]) {
                foreach ($key in @($data['Servers'].Keys | Sort-Object)) { if ($key -is [string] -and -not (Test-SetupHostName $key)) { $names.Add($key) } }
            }
        }
        catch { }
    }
    $missing = @($names | Where-Object { $name = $_; -not @($Model.Servers | Where-Object { [string]::Equals($_.Name, $name, [StringComparison]::OrdinalIgnoreCase) }).Count })
    [pscustomobject]@{ Found = ($names.Count -gt 0); Names = $names.ToArray(); Missing = $missing }
}

function Test-SetupDelivered {
    <# Whether the file still lists the two example servers of the delivered file (and nothing else): the file of a package that was never set up. #>
    param([Parameter(Mandatory)]$Model)
    if ($null -eq $Model.Snapshot) { return $false }
    $names = @(@($Model.Snapshot.Data['Servers']) | ForEach-Object { if ($_ -is [Collections.IDictionary]) { ([string]$_['Name']).ToUpperInvariant() } } | Sort-Object)
    return ($names -join ',') -ceq (($script:SetupDeliveredServers | ForEach-Object { $_.ToUpperInvariant() } | Sort-Object) -join ',')
}

function Get-SetupPathFinding {
    <# The paths of the configuration that are on a share, on a network drive or outside the package folder: shown as findings, never opened. #>
    param([Parameter(Mandatory)]$Model)
    $verdict = Get-SetupVerdict -Model $Model
    $found = [Collections.Generic.List[object]]::new()
    foreach ($external in @($verdict.NotRead)) { $found.Add([pscustomobject]@{ Key = [string]$external.Key; Path = [string]$external.Path; Kind = 'Outside'; Words = 'a file outside the package folder, not opened' }) }
    if (-not $verdict.Valid -or $null -eq $verdict.Settings) { return $found.ToArray() }
    foreach ($key in $script:SetupPathKeys.Keys) {
        $value = Get-SetupSettingValue $verdict.Settings $key
        if (-not $value.Exists -or $value.Value -isnot [string] -or -not $value.Value) { continue }
        $full = try { [IO.Path]::GetFullPath($value.Value) } catch { $value.Value }
        $kind = $null
        if ($full.StartsWith('\\', [StringComparison]::Ordinal)) { $kind = 'Share' }
        else {
            $volume = try { [IO.Path]::GetPathRoot($full) } catch { '' }
            $drive = try { if ($volume) { [IO.DriveInfo]::new($volume) } } catch { $null }
            if ($null -ne $drive -and $drive.DriveType -eq [IO.DriveType]::Network) { $kind = 'Share' }
        }
        if ($kind) { $found.Add([pscustomobject]@{ Key = $key; Path = (ConvertTo-SetupShown $full 200); Kind = 'Share'; Words = "$($script:SetupPathKeys[$key]) is on a network share, not opened" }) }
    }
    return $found.ToArray()
}

function Get-SetupRollbackFinding {
    <# What a 3.2 package would refuse in the file as it would be after Save: a per-server Functions or Sources (3.2 does not know them). A new key of the top-level Sources block is accepted by 3.2. #>
    param([Parameter(Mandatory)]$Model)
    if ($null -eq $Model.Snapshot) { return @() }
    $data = Get-SetupCandidateData -Model $Model
    foreach ($server in @($data['Servers'])) {
        if ($server -isnot [Collections.IDictionary]) { continue }
        foreach ($key in 'Functions', 'Sources') {
            if ($server.Contains($key)) { [pscustomobject]@{ Server = (ConvertTo-SetupShown ([string]$server['Name']) 60); Key = $key } }
        }
    }
}

function Get-SetupCheck {
    <# The checks of the Check screen and of -Check, as rows: Id, State (ok, warn, crit, info), Title, Text and Action (a screen to go to, or Restart). Reads the facts of the model only. #>
    param([Parameter(Mandatory)]$Model, [switch]$Edit)
    $facts = $Model.Facts
    $rows = [Collections.Generic.List[object]]::new()
    $add = { param([string]$Id, [string]$State, [string]$Title, [string]$Text, [string]$Action = '') $rows.Add([pscustomobject]@{ Id = $Id; State = $State; Title = $Title; Text = $Text; Action = $Action }) }
    if ($facts.PackageVerified) { & $add 'Package' 'ok' 'The package is genuine' "Signed by its owner, $($facts.PackageFiles) files unchanged. The launcher checked it before this window opened." }
    else { & $add 'Package' 'warn' 'The package is not verified' 'This is a source tree without a signed manifest: package integrity and the publisher are not established.' }
    if ($facts.PwshFromPackage) { & $add 'PowerShell' 'ok' "PowerShell $($facts.PwshVersion) from the package" 'Nothing to install: this window runs on the PowerShell inside the package folder.' }
    else { & $add 'PowerShell' 'warn' "PowerShell $($facts.PwshVersion), not the one of the package" 'The package carries its own PowerShell in its powershell folder; start the console with Start-Setup.cmd.' }
    if ($facts.InstallationType -cin 'Client', 'Server' -or -not $facts.InstallationType) { & $add 'Desktop' 'ok' 'Windows with a desktop' $(if ($facts.ProductName) { "$(ConvertTo-SetupShown $facts.ProductName 80). This window can open." } else { 'This window can open.' }) }
    else { & $add 'Desktop' 'crit' 'Windows without a desktop' 'No window can be shown here: Start-Setup.cmd -Check checks as text, and the file can be edited by hand.' }
    if ($facts.Elevated) { & $add 'Administrator' 'ok' 'Running as administrator' "$(ConvertTo-SetupShown $facts.Account 80), elevated. The configuration can be saved and the next steps started." }
    else { & $add 'Administrator' 'warn' 'Not running as administrator' 'You can look at the settings and check them. Saving, creating tasks and finding servers are turned off.' 'Restart' }
    $findings = @($facts.Findings)
    if ($findings.Count) {
        $sids = @($findings | ForEach-Object { if ($_.Sid) { $_.Sid } else { 'unreadable' } } | Select-Object -Unique | Select-Object -First 3) -join ', '
        & $add 'Folder' 'warn' 'The package folder is not protected' "An account that is not an administrator can change the package folder ($(ConvertTo-SetupShown $sids 120)). Saving is turned off until only administrators and SYSTEM can change it."
    }
    else { & $add 'Folder' 'ok' 'The package folder is protected' 'Only administrators and SYSTEM can change the package folder, config and config\backup.' }
    $verdict = Get-SetupVerdict -Model $Model
    if ($null -ne $Model.LoadError) { & $add 'File' 'crit' 'The configuration file cannot be read' "$($Model.LoadError.Message)" }
    elseif (-not $verdict.Valid) { & $add 'File' 'crit' 'The configuration file is refused by the module' (@($verdict.Errors | Select-Object -First 3 | ForEach-Object { ConvertTo-SetupShown ([string]$_) 200 }) -join ' ') }
    elseif (-not $Edit -and (Test-SetupDelivered $Model)) { & $add 'File' 'warn' 'The configuration file is the delivered one' 'It still lists the two example servers. You replace them on the next screen. Nothing is changed before the Review screen.' 'Servers' }
    else {
        $servers = @($verdict.Settings.Servers).Count
        & $add 'File' $(if (@($verdict.Warnings).Count) { 'warn' } else { 'ok' }) 'The configuration file is valid' "The module accepts it: $(ConvertTo-SetupCount $servers 'server' 'servers'), $(ConvertTo-SetupCount @($verdict.Errors).Count 'error' 'errors'), $(ConvertTo-SetupCount @($verdict.Warnings).Count 'warning' 'warnings')."
    }
    $space = $facts.FreeSpace
    if ($null -ne $space -and $space.Known) {
        $floor = ($space.FloorBytes / 1MB).ToString('N0', [Globalization.CultureInfo]::InvariantCulture)
        & $add 'Space' $(if ($space.Low) { 'warn' } else { 'ok' }) 'Room for the database' "$(([double]$space.FreeBytes / 1GB).ToString('N0', [Globalization.CultureInfo]::InvariantCulture)) GB free on $(ConvertTo-SetupShown $space.Volume 20). The guard asks for at least $floor MB."
    }
    elseif ($null -ne $space) { & $add 'Space' 'info' 'Room for the database' $(if ($space.Note) { $space.Note } else { 'The free space is not known.' }) }
    foreach ($finding in @(Get-SetupPathFinding -Model $Model)) { & $add 'Path' 'warn' 'A path is outside the package folder' "$(ConvertTo-SetupShown $finding.Key 60): $($finding.Words). It is shown here and never opened by this console." }
    if ($Edit -or $Model.Mode -eq 'Edit') {
        $tasks = @(Get-SetupTaskChoice -Model $Model)
        $unread = @($tasks | Where-Object { $_.State -eq 'Unreadable' })
        if (-not $facts.TasksRead -or $unread.Count) { & $add 'Tasks' 'info' 'Scheduled tasks' 'The tasks could not be read from this account: run the console as administrator to see them.' }
        else {
            $created = @($tasks | Where-Object { $_.State -eq 'Created' })
            $parts = foreach ($task in @($tasks | Where-Object Included)) {
                $label = switch ($task.Class) { 'Collect' { 'The collection task' } 'Daily' { 'The daily report' } 'Monthly' { 'The monthly report' } }
                if ($task.State -eq 'Created') {
                    $rhythm = if ($task.Task.IntervalSeconds) { ' (' + (& (Get-SetupModule) { param($s) Get-ExlIntervalText -Seconds ([long]$s) } $task.Task.IntervalSeconds) + ')' } else { '' }
                    "$label exists$rhythm"
                }
                else { "$label is not created" }
            }
            $missing = @($tasks | Where-Object { $_.Included -and $_.State -ne 'Created' -and $_.Required })
            & $add 'Tasks' $(if ($missing.Count) { 'warn' } else { 'ok' }) 'Scheduled tasks' (($parts -join '. ') + '.')
            $collect = @($tasks | Where-Object { $_.Class -eq 'Collect' -and $_.State -eq 'Created' -and $_.Task.IntervalSeconds }) | Select-Object -First 1
            if ($null -ne $collect -and $verdict.Valid) {
                $maxAge = [long]$verdict.Settings.Report.MaxDataAgeMinutes
                if ([long]$collect.Task.IntervalSeconds / 60 -gt $maxAge) {
                    & $add 'Rhythm' 'info' 'The collection runs less often than the reports expect' "A report made between two collections reads the new log lines itself when the data is older than Report.MaxDataAgeMinutes ($maxAge): it is slower, not wrong."
                }
            }
        }
        $discover = $facts.Discover
        if ($null -ne $discover -and $verdict.Valid) {
            if ($discover.stale) { & $add 'Discover' 'warn' 'Discover is old' "The log folders were last discovered $($discover.ageDays) days ago (limit $($verdict.Settings.Collection.DiscoverMaxAgeDays)). Run it again on the Servers screen." 'Servers' }
            elseif ($null -eq $discover.ageDays) { & $add 'Discover' 'info' 'Discover has not run' 'The default log folders are used. Run Discover on the Servers screen to read the real ones.' 'Servers' }
            else { & $add 'Discover' 'ok' 'Discover is recent' "The log folders were discovered $($discover.ageDays) days ago." }
        }
    }
    $rollback = @(Get-SetupRollbackFinding -Model $Model)
    if ($rollback.Count) {
        & $add 'Rollback' 'info' 'A 3.2 package would refuse this file' ("$(ConvertTo-SetupCount $rollback.Count 'server block sets' 'server blocks set') Functions or Sources of its own (for example $($rollback[0].Server)). Keep them only if you will not go back to version 3.2.")
    }
    & $add 'Access' 'info' 'Access to the Exchange servers' 'Checked on the Servers screen, one server at a time. The account must be local administrator of each Exchange server; finding the log folders also needs the role View-Only Organization Management.'
    return $rows.ToArray()
}

function Get-SetupCheckExitCode {
    <# 0 valid, 1 invalid or unreadable, 2 valid with warnings (a check that warns, or the module's warnings). #>
    param([Parameter(Mandatory)]$Model, $Checks)
    if ($null -eq $Checks) { $Checks = @(Get-SetupCheck -Model $Model -Edit) }
    $verdict = Get-SetupVerdict -Model $Model
    if ($null -ne $Model.LoadError -or -not $verdict.Valid) { return 1 }
    if (@($Checks | Where-Object { $_.State -in 'warn', 'crit' }).Count -or @($verdict.Warnings).Count) { return 2 }
    return 0
}

function Test-SetupServerAccess {
    <#
        The access test of one server: the log folders that the collection would read, through the module's own check. It contacts the server (the folders are read through
        its administrative share) and is only called by the button of that server, after the host-name check, one server at a time, within the time limit.
    #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name)
    $problem = Test-SetupHostName $Name
    if ($problem) { return [pscustomobject]@{ Checked = $false; Problems = @($problem); TimedOut = $false } }
    $verdict = Get-SetupVerdict -Model $Model
    if (-not $verdict.Valid -or $null -eq $verdict.Settings) { return [pscustomobject]@{ Checked = $false; Problems = @('The settings are refused: fix them first.'); TimedOut = $false } }
    $server = @($verdict.Settings.Servers | Where-Object { [string]::Equals([string]$_.Name, $Name.Trim(), [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
    if ($null -eq $server) { return [pscustomobject]@{ Checked = $false; Problems = @('The server is not in the list yet.'); TimedOut = $false } }
    $call = Invoke-SetupLimited -Model $Model -Command 'Test-ExlServerAccess' -Parameters @{ Server = $server; Settings = $verdict.Settings } -Seconds 60
    if ($call.TimedOut) { return [pscustomobject]@{ Checked = $true; Problems = @('The server did not answer in time.'); TimedOut = $true } }
    $problems = @(@($call.Output) + @($call.Errors) | ForEach-Object { ConvertTo-SetupShown ([string]$_) 300 })
    [pscustomobject]@{ Checked = $true; Problems = $problems; TimedOut = $false }
}

# ---- the commands ---------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupCommandLine {
    <#
        A command of the closed list as it is started and as it is shown: the launcher path built from the package root, its fixed arguments, and the one host name that a
        command may take (checked again here, passed as an argument of its own). The text shown to the operator is made here too. Throws for a name that is not in the list.
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Name, [string]$Server)
    $key = @($script:SetupCommands.Keys | Where-Object { $_ -ceq $Name })
    if ($key.Count -ne 1) { throw (New-SetupError 'CommandNotAllowed' 'This command is not one that the console starts.') }
    $definition = $script:SetupCommands[$key[0]]
    $rootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    $arguments = [Collections.Generic.List[string]]::new()
    foreach ($argument in $definition.Arguments) { $arguments.Add([string]$argument) }
    $hostName = ''
    if ($Server) {
        if ($definition.Server -eq 'No') { throw (New-SetupError 'CommandNotAllowed' 'This command takes no server name.') }
        $problem = Test-SetupHostName $Server
        if ($problem) { throw (New-SetupError 'ServerNameRefused' $problem) }
        $hostName = $Server.Trim()
        $arguments.Add([string]$definition.ServerArgument)
        $arguments.Add($hostName)
    }
    $launcher = Join-Path $rootPath $definition.Launcher
    $display = '.\' + $definition.Launcher + $(if ($arguments.Count) { ' ' + ($arguments -join ' ') } else { '' })
    [pscustomobject]@{
        Name = [string]$key[0]; FileName = $launcher; ArgumentList = $arguments.ToArray(); WorkingDirectory = $rootPath; Style = [string]$definition.Style
        Display = $display; Startable = [bool]$definition.Startable; Server = $hostName
    }
}

function Get-SetupCommandRows {
    <# The steps of the Next steps page for this model: Name, Title, Description, Command (shown), Button, and whether the step applies. #>
    param([Parameter(Mandatory)]$Model)
    $mail = Get-SetupMail -Model $Model
    $counters = [bool](Get-SetupSetting $Model 'Sources.PerformanceCounters')
    $days = Get-SetupSetting $Model 'Collection.BackfillDays'
    $servers = $Model.Servers.Count
    $rows = [Collections.Generic.List[object]]::new()
    $rows.Add([pscustomobject]@{ Name = 'CreateTasks'; Title = 'Create the scheduled tasks'; Description = 'Creates the tasks that do not exist yet, as SYSTEM, in a window run as administrator. A task that exists is left as it is. Add -CollectionIntervalHours N for another rhythm than every hour.'; Button = 'Create the tasks' })
    if ($counters) { $rows.Add([pscustomobject]@{ Name = 'CounterSetBlocks'; Title = 'Print the commands of the performance collector set'; Description = 'Prints, for each server, the commands that create the Windows data collector set (one sample a minute). It creates nothing: you run the commands on each server, as administrator.'; Button = 'Print the commands' }) }
    $rows.Add([pscustomobject]@{ Name = 'Collect'; Title = 'Run the first collection'; Description = "Reads the last $days days of logs of $(ConvertTo-SetupCount $servers 'server' 'servers'), with your own account. It opens a window with the progress: do not close it. It is the only long run."; Button = 'Start the first collection' })
    $rows.Add([pscustomobject]@{ Name = 'Status'; Title = 'Check'; Description = 'Shows what the database holds, per server and source. Every server should have data.'; Button = 'Run the check' })
    if ($mail.Enabled) { $rows.Add([pscustomobject]@{ Name = 'MailCheck'; Title = 'Send a test message'; Description = "Connects to $(if ($mail.Server) { ConvertTo-SetupShown $mail.Server 80 } else { 'the SMTP server' }), shows the conversation and sends one message to the recipients."; Button = 'Send a test message' }) }
    foreach ($row in $rows) { $row | Add-Member -NotePropertyName Command -NotePropertyValue (Get-SetupCommandLine -Root $Model.Root -Name $row.Name).Display }
    return $rows.ToArray()
}

function Start-SetupCommand {
    <#
        THE function that starts a process, and the only one: a command of the closed list by its name (Get-SetupCommandLine), run from the package root. Capture runs
        without a window and returns a handle that Receive-SetupCommand reads; Window opens a console window of its own that stays open at the end; Elevate asks
        Windows for an administrator copy of the console. Refused when the console is not elevated (except Elevate), when the folder has another writer, when the
        launcher is not the file that the signed manifest lists, or in a demonstration (the made-up runner answers instead). SetupRunner replaces the start in the tests.
    #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)][string]$Name, [string]$Server)
    $command = Get-SetupCommandLine -Root $Model.Root -Name $Name -Server $Server
    if (-not $command.Startable) { throw (New-SetupError 'CommandNotAllowed' 'This command is shown, not started.') }
    $policy = Get-SetupSavePolicy -Model $Model
    if ($command.Style -eq 'Elevate') { if (-not $policy.CanRestart) { throw (New-SetupError 'NotAllowed' 'Restarting as administrator is off.') } }
    elseif ($policy.Reasons -contains 'ConsoleBusy') { throw (New-SetupError 'NotAllowed' (Get-SetupSaveReason $policy)) }
    elseif ($policy.Reasons -contains 'NotElevated') { throw (New-SetupError 'NotAllowed' 'The next steps need an administrator.') }
    elseif ($policy.Reasons -contains 'WritableFolder') { throw (New-SetupError 'NotAllowed' 'The next steps are off: an account that is not an administrator can change the package folder.') }
    if ($Model.Demo) { return Invoke-SetupDemoCommand -Model $Model -Command $command }
    if ($null -ne $script:SetupRunner) { return & $script:SetupRunner $command }
    $state = & (Get-SetupModule) { param($p, $r) Get-ExlManifestFileState -Path $p -Root $r } $command.FileName $Model.Root
    if ($state -eq 'Mismatch') { throw (New-SetupError 'NotVerified' 'The launcher is not the file that the signed manifest lists.') }
    Assert-SetupNotReparse $command.FileName 'The launcher'
    if (-not [IO.File]::Exists($command.FileName)) { throw (New-SetupError 'NotFound' 'The launcher is not in the package folder.') }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.WorkingDirectory = $command.WorkingDirectory
    switch ($command.Style) {
        'Capture' {
            $start.FileName = $command.FileName
            foreach ($argument in $command.ArgumentList) { $start.ArgumentList.Add($argument) }
            $start.UseShellExecute = $false; $start.CreateNoWindow = $true; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
            $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false); $start.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
            $process = [Diagnostics.Process]::Start($start)
            return [pscustomobject]@{ Name = $command.Name; Display = $command.Display; Style = 'Capture'; Process = $process; Out = $process.StandardOutput.ReadToEndAsync(); Err = $process.StandardError.ReadToEndAsync(); Fake = $false }
        }
        'Window' {
            if ($command.FileName -match '["%^&|<>!]') { throw (New-SetupError 'PathRefused' 'The package folder path has a character that cannot be passed to a window: run the command shown yourself.') }
            $start.FileName = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
            $start.Arguments = '/k ""' + $command.FileName + '"' + $(if ($command.ArgumentList.Count) { ' ' + ($command.ArgumentList -join ' ') } else { '' }) + '"'
            $start.UseShellExecute = $true
            $process = [Diagnostics.Process]::Start($start)
            return [pscustomobject]@{ Name = $command.Name; Display = $command.Display; Style = 'Window'; Process = $process; Out = $null; Err = $null; Fake = $false }
        }
        'Elevate' {
            $start.FileName = $command.FileName
            $start.UseShellExecute = $true; $start.Verb = 'runas'
            $process = [Diagnostics.Process]::Start($start)
            return [pscustomobject]@{ Name = $command.Name; Display = $command.Display; Style = 'Elevate'; Process = $process; Out = $null; Err = $null; Fake = $false }
        }
    }
}

function Receive-SetupCommand {
    <# The state of a started command, without waiting: Done, ExitCode and the lines of its output (safe text, capped). #>
    param([Parameter(Mandatory)]$Handle)
    if ($Handle.Fake) { return $Handle.Result }
    $done = $true
    try { $done = $Handle.Process.HasExited } catch { $done = $true }
    $lines = @()
    $code = $null
    if ($done) {
        try { $code = [int]$Handle.Process.ExitCode } catch { $code = $null }
        if ($null -ne $Handle.Out -and $Handle.Out.IsCompleted -and $null -ne $Handle.Err -and $Handle.Err.IsCompleted) {
            $text = [string]$Handle.Out.Result + $(if ($Handle.Err.Result) { "`n" + [string]$Handle.Err.Result } else { '' })
            $text = [regex]::Replace($text, '\x1B\[[0-9;]*[A-Za-z]', '')
            $lines = @($text -split "\r?\n" | ForEach-Object { ConvertTo-SetupShown $_ 300 } | Where-Object { $_.Trim() } | Select-Object -First 60)
        }
        elseif ($null -ne $Handle.Out) { $done = $false }
    }
    [pscustomobject]@{ Done = $done; ExitCode = $code; Lines = $lines; Style = $Handle.Style }
}

function Invoke-SetupDemoCommand {
    <# The made-up runner of -Demo: it starts nothing and answers with what the real command prints, for made-up servers. #>
    param([Parameter(Mandatory)]$Model, [Parameter(Mandatory)]$Command)
    $lines = switch ($Command.Name) {
        'CreateTasks' { @('Task "Exchange Log Report - collect" created: every hour, as SYSTEM.', 'Task "Exchange Log Report - daily report" created: every day at 07:00, as SYSTEM.') }
        'CounterSetBlocks' { @($Model.Servers | ForEach-Object { "$($_.Name)  the commands of the Windows data collector set (demonstration)" }) }
        'Collect' { @('Started in its own window (demonstration).') }
        'Status' { @($Model.Servers | ForEach-Object { "$($_.Name)  data until now" }) }
        'MailCheck' { @('Test message sent (demonstration).') }
        'Discover' { @('Discovered (demonstration).') }
        default { @('Demonstration.') }
    }
    [pscustomobject]@{ Name = $Command.Name; Display = $Command.Display; Style = $Command.Style; Process = $null; Out = $null; Err = $null; Fake = $true; Result = [pscustomobject]@{ Done = $true; ExitCode = 0; Lines = @($lines | ForEach-Object { ConvertTo-SetupShown ([string]$_) 300 }); Style = $Command.Style } }
}

# ---- Start-Setup.cmd -Check --------------------------------------------------------------------------------------------------------------------------------

function Invoke-SetupCheckText {
    <#
        The text of Start-Setup.cmd -Check, in the house format of the other commands: the banner, the checks, the module's verdict on the file, the summary and the next
        steps. It reads and never writes, loads no window and starts nothing. Returns the exit code: 0 valid, 1 invalid or unreadable, 2 valid with warnings.
    #>
    param([Parameter(Mandatory)]$Model, [string]$Reason)
    $module = Get-SetupModule
    $checks = @(Get-SetupCheck -Model $Model -Edit)
    $verdict = Get-SetupVerdict -Model $Model
    $code = Get-SetupCheckExitCode -Model $Model -Checks $checks
    if ($Reason) { $code = 1 }
    $status = @{ ok = 'Ok'; warn = 'Warn'; crit = 'Fail'; info = 'Info' }
    $subtitle = if ($Reason) { $Reason } else { 'Checks only: nothing is written.' }
    if ($Model.Demo) { $subtitle = 'DEMONSTRATION, made-up data: ' + $subtitle }
    & $module {
        param($checks, $verdict, $model, $status, $subtitle, $code, $reason)
        $console = if ($reason) { @('Fail', "not started: $reason") } else { @('Info', 'text only: no window') }
        Write-ExlBanner -Title 'Exchange Log Report setup' -Subtitle $subtitle -Details ([ordered]@{ Console = $console; Package = @('File', $model.Root) })
        Write-ExlStep -Number 1 -Total 2 -Title 'Is this computer ready?' -Icon Info
        foreach ($check in $checks) { Write-ExlItem -Status $status[$check.State] -Text "$($check.Title). $($check.Text)" }
        Write-ExlStep -Number 2 -Total 2 -Title 'The configuration file' -Icon File
        if ($null -ne $model.LoadError) { Write-ExlItem -Status Fail -Text $model.LoadError.Message }
        elseif (-not $verdict.Valid) { foreach ($line in @($verdict.Errors)) { Write-ExlItem -Status Fail -Text ([string]$line) } }
        else {
            Write-ExlItem -Status Ok -Text "Accepted by the module: $(@($verdict.Settings.Servers).Count) server(s), 0 errors, $(@($verdict.Warnings).Count) warning(s)."
            foreach ($line in @($verdict.Warnings)) { Write-ExlItem -Status Warn -Text ([string]$line) }
        }
        $next = @(
            'Check the configuration here, as text, without a window: .\Start-Setup.cmd -Check'
            'Change it with the console on a computer with a desktop that holds the same package (.\Start-Setup.cmd), then copy the saved file to config\ here.'
            'Or edit config\ExchangeLogReport.config.psd1 by hand, then check it again.'
            'The user guide, chapter 3, lists every step and every setting.'
        )
        if ($code -eq 1) {
            $cause = if ($reason) { $reason } elseif ($null -ne $model.LoadError) { $model.LoadError.Message } else { 'The module refuses this configuration.' }
            Write-ExlErrorBlock -Title $(if ($reason) { 'The console did not start' } else { 'The configuration is refused' }) -Cause $cause -NextSteps $next -Values ([ordered]@{ File = @('File', $model.ConfigPath) })
        }
        else {
            $values = [ordered]@{ File = @('File', $model.ConfigPath); Verdict = @($(if ($code -eq 2) { 'Warn' } else { 'Ok' }), $(if ($code -eq 2) { 'valid, with warnings' } else { 'valid' })); 'Exit code' = [string]$code }
            $number = 0
            foreach ($step in $next) { $number++; $values[$(if ($number -eq 1) { 'Next steps' } else { [string]::new(' ', $number - 1) })] = "$number. $step" }
            Write-ExlSummary -Title 'Setup check' -Values $values -Status $(if ($code -eq 2) { 'Warn' } else { 'Ok' }) -LabelWidth 10
        }
    } $checks $verdict $Model $status $subtitle $code $Reason
    return $code
}

# SIG # Begin signature block
# MIImKgYJKoZIhvcNAQcCoIImGzCCJhcCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCBic0pwtl4FiRHq
# nlaKkwUwRY8ne/jHBQ0OmT+9m4w+kaCCDW8wggZyMIIEWqADAgECAghkM1HTxzif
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
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCB0zpAkgPT6
# O1EAIsOWCidsLprA/4pdoo4pITD7DszroTANBgkqhkiG9w0BAQEFAASCAgAdD/ey
# hTuzsupd7LnIGv/6j6mesQnYjDZITL5zQmKd8ZwhTaPQJzDztJs+BTsGBblVpyOx
# K48vCbwXR9eeq/8IuJy3NZyt6Fbw2lZMAjUPLaKfSS2w5ZnPkqr6vlpcDunKctme
# mNtEGdoLDfz6oCLyIt/7A+hhgnuOt6BBelfMKYf/X3SyQ1hfIfW5pQUVuR5jou+R
# uFWxlO3KR1fgRgg/UdwUqdS+NC2vjG8Xwsh40BTYBAYBaWKP68mXwGC8u00ON28M
# vD+7OGdr1xtrsOEyWe4gpA6VsAkmdXB/EIsCNAiklOXppCU/CqKIkOry63ePaY33
# tafesfct+JYBgIJngBB1169tZFMeJgaaC3b8A/SOoNvHBFwngxgTFdZ6kXP9rnL7
# ZJCV32NCXwSe40Gu1UyrDfdnJF6hzfpHxsRlqakUeiQylkYsxKFCooYT+MzbEi0C
# Pfv2axN+i2B+iYCuZoLFZWdxfUDa9qMzKRzrqJXqa2ze84DyOcqgjBHJ1LYDn43J
# 7ACsZekiKEI0TuMFiMh+R6+XZ6cjzcmxVyKWo9eCoXtfAoNHtcjDLpYOlPXHzRvy
# pMbiSZYV9E/ea8U9oaRtQP4dylb4EJCD2RR8gfmnd2qfD19xvhlXEEYATpCatiLs
# 6tVozE1Rzeil0CSV/vJqcJIZzalR+MiJ/59ur6GCFM4wghTKBgorBgEEAYI3AwMB
# MYIUujCCFLYGCSqGSIb3DQEHAqCCFKcwghSjAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEIES7ajoABSqaChiE1SliTe9SVYxEPr+a9igR/Vqy8z6DAggP41tZFccB
# WRgPMjAyNjEyMDQxMzM1MjBaMAMCAQECEF8nwqYBRXrb0w6MSk2E2KSgghGnMIIE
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
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIwNDEzMzUyMFowKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEIA5W
# I6apJGhOUfIt29YduKqG3Xe66MVce5A2CkH1JgNaMIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIERzBFAiEAje/jJ/UScOWhB17ZyfQWGsM9/yYRCFyfMKutB/lN0akCIFLh
# S/TfiEZV1ZxfBmKLKHPVsicm89zxJ2pfhPwt+cOA
# SIG # End signature block
