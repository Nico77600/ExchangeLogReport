#Requires -Version 7.4
<#
.SYNOPSIS
    Verifies the authenticated Exchange Log Report package before any of its code runs.

.DESCRIPTION
    Invoked by the launchers, by Invoke-ExchangeLogReport.ps1, by Database-Storage.ps1, by the module (import and
    engine initialization) and by the package builder. It requires a valid, timestamped owner signature on this
    script, on PackageIntegrity.psd1 and on every PowerShell file of the inventory, then compares the SHA256 of every
    inventory file (C# sources, SQLite libraries, report template, HTML guides, README, notices, launchers) with the
    signed manifest. Missing, changed or unknown files fail closed, and so does a reparse point whose type redirects to another
    path or is not known; OneDrive, data deduplication and WOF (CompactOS) reparse points are accepted and still hashed.

    The manifest has two lists. Files are present in the source tree and in the package. DistributionFiles are the
    built binaries (powershell\, sqlite-tools\) that exist in the package only; they are hash-protected by the
    signed manifest, not signed by the owner.

    Not protected, by design: config\ExchangeLogReport.config.psd1, config\ExchangeLogReport.paths.psd1,
    config\ExchangeLogReport.mail.credential, the signing key of the integrity ledger (config\ExchangeLogReport.seal.key and
    config\ExchangeLogReport.seal.pub) and the key file of the anonymised export (config\ExchangeLogReport.anonymise.key), edited or written by
    the administrator or the tool, and the generated folders bin\, data\ (with its tmp folder), logs\ and reports\ (never executed: no compiled
    cache is loaded).

.PARAMETER Root
    Package folder to verify, not its src subfolder. This script must belong to that package's src folder.

.PARAMETER Distribution
    Verifies a release package: the files copied by the package builder are required and every file of
    DistributionFiles is hashed. A file under powershell\ or sqlite-tools\ that the manifest does not list is
    refused. Refused together with -DevelopmentMode.

.PARAMETER DevelopmentMode
    For an unsigned continuous-integration build or a developer package: the files and the six PowerShell
    signatures are still enforced, the built binaries are not verified (a warning says so).
    Without -Distribution and -DevelopmentMode only Files are verified; the built binaries are not examined.

.PARAMETER SuppressTrustWarning
    The caller prints the warning of the result itself: the verifier does not write it. See Get-OwnerSignatureVerdict.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.2.0
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root, [switch]$Distribution, [switch]$DevelopmentMode, [switch]$SuppressTrustWarning)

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
# Every refusal of the package is an event when the configuration asks for it; the error goes on.
trap { Write-PackageRefusalEvent -ConfigFile ([IO.Path]::Combine($Root, 'config', 'ExchangeLogReport.config.psd1')) -Message $_.Exception.Message; break }
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Distribution -and $DevelopmentMode) { throw 'Package integrity: -Distribution and -DevelopmentMode cannot be combined.' }
$signer = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'
# What to do, at the end of the two refusals an unsigned or re-saved package meets first.
$releaseHint = 'Use the complete release ZIP (https://github.com/Nico77600/ExchangeLogReport/releases/latest): extract it again and unblock it. A modified, re-saved or unsigned file cannot be started by the launchers. A development or CI build is started from its folder with powershell\pwsh.exe -NoLogo -NoProfile -File Invoke-ExchangeLogReport.ps1 <parameters> -DevelopmentMode (or Database-Storage.ps1 -DevelopmentMode <arguments>).'
$rootPath = [IO.Path]::GetFullPath($Root).TrimEnd('\')
$signed = @(
    'Invoke-ExchangeLogReport.ps1'
    'Database-Storage.ps1'
    'ExchangeLogReport.psm1'
    'ExchangeLogReport.psd1'
    'src\Test-PackageIntegrity.ps1'
    'src\Get-ExlExchangeSettings.ps1'
)
$required = @($signed) + @(
    'src\Engine.Anonymise.cs'
    'src\Engine.Chronology.cs'
    'src\Engine.CollectEws.cs'
    'src\Engine.CollectPerfLog.cs'
    'src\Engine.CollectSmtpStats.cs'
    'src\Engine.CollectTransport.cs'
    'src\Engine.Collector.cs'
    'src\Engine.Device.cs'
    'src\Engine.Directory.cs'
    'src\Engine.Integrity.cs'
    'src\Engine.Mail.cs'
    'src\Engine.MailStatHour.cs'
    'src\Engine.Pipeline.cs'
    'src\Engine.Protection.cs'
    'src\Engine.Report.cs'
    'src\Engine.ReportDevices.cs'
    'src\Engine.ReportExecution.cs'
    'src\Engine.ReportHealth.cs'
    'src\Engine.ReportHtml.cs'
    'src\Engine.ReportMailStatistics.cs'
    'src\Engine.ReportOnboarding.cs'
    'src\Engine.ReportQueues.cs'
    'src\Engine.ReportRoute.cs'
    'src\Engine.ReportRows.cs'
    'src\Engine.ReportSessions.cs'
    'src\Engine.ReportTranscripts.cs'
    'src\Engine.ResultModel.cs'
    'src\Engine.Schema14.cs'
    'src\Engine.Serve.cs'
    'src\Engine.ServeAggregates.cs'
    'src\Engine.ServeBrowser.cs'
    'src\Engine.ServeDevices.cs'
    'src\Engine.ServeDiagnostics.cs'
    'src\Engine.ServeFilterExpression.cs'
    'src\Engine.ServeQuery.cs'
    'src\Engine.ServeQueues.cs'
    'src\Engine.ServeRollup.cs'
    'src\Engine.ServeScan.cs'
    'src\Engine.ServeStatistics.cs'
    'src\Engine.ServeUsage.cs'
    'src\Engine.ServeVerification.cs'
    'src\Engine.Sessions.cs'
    'src\Engine.SmtpAuth.cs'
    'src\Engine.SmtpClients.cs'
    'src\Engine.Store.cs'
    'src\Engine.Text.cs'
    'src\Engine.Vocabulary.cs'
    'src\Storage.Audit.cs'
    'src\Storage.Cli.cs'
    'src\Storage.Fingerprint.cs'
    'src\Storage.Integrity.cs'
    'src\Storage.LegacyRollup.cs'
    'src\Storage.Maintenance.cs'
    'src\Storage.RollupVerification.cs'
    'src\Storage.Safety.cs'
    'src\Storage.Schema14Verification.cs'
    'lib\sqlite\Microsoft.Data.Sqlite.dll'
    'lib\sqlite\SQLitePCLRaw.core.dll'
    'lib\sqlite\SQLitePCLRaw.provider.e_sqlite3.dll'
    'lib\sqlite\SQLitePCLRaw.batteries_v2.dll'
    'lib\sqlite\runtimes\win-x64\e_sqlite3.dll'
    'lib\sqlite\runtimes\win-arm64\e_sqlite3.dll'
    'templates\Report.template.html'
    'templates\Report.template.js'
    'templates\Report.module.devices.js'
    'templates\Report.module.onboarding.js'
    'templates\Report.module.mailstats.js'
    'templates\Report.module.chronology.js'
    'templates\Report.module.messages.js'
    'templates\Report.module.queues.js'
    'templates\Report.help.json'
    'templates\Report.reasons.json'
    'docs\ExchangeLogReport-Guide.html'
    'docs\ExchangeLogReport-UserGuide.html'
    'README.md'
    'THIRD-PARTY-NOTICES.md'
    'Run-Collector.cmd'
    'Start-Portal.cmd'
    'Database-Storage.cmd'
)
# Copied from the repository root or produced by the package build: hashed, required only in a distribution.
$distributionOnly = @(
    'CHANGELOG.md'
    'LICENSE'
    'SECURITY.md'
    'product.json'
    'sqlite-tools\NOTICE.txt'
)
# Folders that exist in a built package only; their files are listed in DistributionFiles.
$binaryFolders = @('powershell', 'sqlite-tools')
$binaryRequired = @('powershell\pwsh.exe', 'sqlite-tools\sqlite3.exe')
# Repository-only documents are not loaded by the engine or copied into the distribution.
# These exact names (not an extension or directory wildcard) are the only unhashed source extras.
$sourceDocuments = @(
    'docs\ExchangeLogReport-Guide.md'
    'docs\ExchangeLogReport-UserGuide.md'
    'docs\images\console-report.png'
    'docs\images\mail-daily-problems.png'
    'docs\images\portal-authentication.png'
    'docs\images\portal-authentication-row.png'
    'docs\images\portal-export.png'
    'docs\images\portal-message-route.png'
    'docs\images\portal-overview.png'
    'docs\images\portal-overview-dark.png'
    'docs\images\portal-server-selection.png'
    'docs\images\portal-session-timeline.png'
    'docs\images\portal-sessions-remote.png'
    'docs\images\readme-banner-dark.svg'
    'docs\images\readme-banner-light.svg'
    'docs\images\readme-console-report.png'
    'docs\images\readme-how-dark.png'
    'docs\images\readme-how-light.png'
    'docs\images\readme-mail-daily.png'
    'docs\images\readme-noise-dark.png'
    'docs\images\readme-noise-light.png'
    'docs\images\readme-path-dark.png'
    'docs\images\readme-path-light.png'
    'docs\images\readme-report-message.png'
    'docs\images\readme-report-overview.png'
    'docs\images\readme-report-session.png'
    'docs\images\readme-report-smtp-client.png'
    'docs\images\readme-sessions-dark.png'
    'docs\images\readme-sessions-light.png'
    'docs\images\readme-why-dark.png'
    'docs\images\readme-why-light.png'
    'docs\images\report-client-sessions.png'
    'docs\images\report-message-route.png'
    'docs\images\report-overview.png'
    'docs\images\report-session-step.png'
    'docs\images\report-session-timeline.png'
    'docs\images\report-smtp-clients.png'
    'docs\images\usage-decommission.png'
)
# Written or edited by the administrator; they are data, never executed.
$editableFiles = @(
    'config\ExchangeLogReport.config.psd1'
    'config\ExchangeLogReport.paths.psd1'
    'config\ExchangeLogReport.mail.credential'
    'config\ExchangeLogReport.seal.key'
    'config\ExchangeLogReport.seal.pub'
    'config\ExchangeLogReport.anonymise.key'
)
# The work file of a credential being saved again (Save-ExlMailCredential): a dot, the name of the credential file, 32 hexadecimal digits, .tmp.
$credentialWorkFile = '^config\\\.[^\\]+\.[0-9a-f]{32}\.tmp$'
# Directory snapshots written by -Mode Discover (Save-ExlDirectorySnapshot): data only, never executed.
$directorySnapshotFile = '^config\\discovery\\ExchangeLogReport\.directory\.\d{8}T\d{6}Z\.json(?:\.tmp)?$'
$inventory = @($required) + @($distributionOnly)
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
function Test-CloudReadErrorCode {
    <#
        Whether a Windows error code (winerror.h) means that a cloud file is not downloaded and cannot be downloaded now: 362 ERROR_CLOUD_FILE_PROVIDER_NOT_RUNNING,
        369 ERROR_FILE_SYSTEM_VIRTUALIZATION_UNAVAILABLE, 386 ERROR_CLOUD_FILE_AUTHENTICATION_FAILED, 388 ERROR_CLOUD_FILE_NETWORK_UNAVAILABLE, 389 ERROR_CLOUD_FILE_UNSUCCESSFUL,
        393 ERROR_CLOUD_FILE_REQUEST_ABORTED, 398 ERROR_CLOUD_FILE_REQUEST_CANCELED, 404 ERROR_CLOUD_FILE_PROVIDER_TERMINATED, 426 ERROR_CLOUD_FILE_REQUEST_TIMEOUT.
    #>
    param([int]$Code)
    return $Code -in 362, 369, 386, 388, 389, 393, 398, 404, 426
}
function Get-ReadFailureCode {
    <# The Windows error code carried by an exception (NativeErrorCode, or the code of a Win32 HRESULT, 0x8007xxxx), looking through the inner exceptions; 0 when there is none. Never reads message text. #>
    param($Exception)
    for ($depth = 0; $null -ne $Exception -and $depth -lt 8; $depth++) {
        if ($Exception -is [ComponentModel.Win32Exception]) { return [int]$Exception.NativeErrorCode }
        $hresult = [long]$Exception.HResult -band 0xFFFFFFFFL
        if (($hresult -shr 16) -eq 0x8007) { return [int]($hresult -band 0xFFFFL) }
        $Exception = $Exception.InnerException
    }
    return 0
}
function Get-PackageFileHash([string]$Path) {
    try { (Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash }
    catch {
        $code = Get-ReadFailureCode $_.Exception
        if (Test-CloudReadErrorCode $code) {
            throw "Package integrity: this cloud file (OneDrive) is not downloaded and cannot be downloaded now (Windows error $code): $Path. Reconnect this computer to the network so that the file can be downloaded, then start the tool again, or install the tool outside OneDrive."
        }
        throw
    }
}
function Assert-PlainPath([string]$Path, [bool]$Directory = $false) {
    $item = Microsoft.PowerShell.Management\Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    $refused = Get-RefusedReparseTag $item
    if ($refused) { throw "Package integrity: reparse point that is not accepted (tag 0x$refused): $Path" }
    if ($item.PSIsContainer -ne $Directory) {
        throw "Package integrity: unsafe path or unexpected type: $Path"
    }
    $parent = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))
    while ($parent) {
        $ancestor = Microsoft.PowerShell.Management\Get-Item -LiteralPath $parent -Force -ErrorAction Stop
        $refused = Get-RefusedReparseTag $ancestor
        if ($refused) {
            throw "Package integrity: reparse-point ancestor that is not accepted (tag 0x$refused): $parent"
        }
        $parent = [IO.Path]::GetDirectoryName($parent)
    }
}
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
$rootNotTrusted = $false
function Assert-OwnerSignature([string]$Path) {
    $verdict = Get-OwnerSignatureVerdict -Signature (Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop) -Pinned $signer
    if (-not $verdict.Accepted) { throw "Package integrity: expected trusted, timestamped owner signature: $Path ($($verdict.Reason)). $releaseHint" }
    if ($verdict.Relaxed) { $script:rootNotTrusted = $true }
}
function Test-Entry($Entry) {
    $Entry -is [hashtable] -and $Entry.Count -eq 2 -and $Entry.ContainsKey('Path') -and $Entry.ContainsKey('Sha256') -and
        $Entry.Path -is [string] -and $Entry.Sha256 -is [string] -and $Entry.Sha256 -cmatch '^[0-9A-F]{64}$'
}
Assert-PlainPath $rootPath $true
if (-not [string]::Equals([IO.Path]::GetFullPath($PSCommandPath),
    [IO.Path]::Combine($rootPath, 'src', 'Test-PackageIntegrity.ps1'), [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Package integrity: verifier must belong to this package root.'
}
Assert-PlainPath $PSCommandPath
Assert-OwnerSignature $PSCommandPath
$manifestPath = [IO.Path]::Combine($rootPath, 'PackageIntegrity.psd1')
if (-not [IO.File]::Exists($manifestPath)) { throw "Package integrity: PackageIntegrity.psd1 is missing. $releaseHint" }
Assert-PlainPath $manifestPath
# Read first, so that a cloud file that cannot be downloaded is named as such before its signature is judged.
$manifestHash = Get-PackageFileHash $manifestPath
Assert-OwnerSignature $manifestPath
# Authenticate the raw PSD1 before parsing its restricted data language.
$manifest = Microsoft.PowerShell.Utility\Import-PowerShellDataFile -LiteralPath $manifestPath -ErrorAction Stop
if ((Get-PackageFileHash $manifestPath) -cne $manifestHash) { throw 'Package integrity: PackageIntegrity.psd1 changed while it was verified.' }
if ($manifest.Count -ne 6 -or -not $manifest.ContainsKey('SchemaVersion') -or
    -not $manifest.ContainsKey('Algorithm') -or -not $manifest.ContainsKey('SignerThumbprint') -or
    -not $manifest.ContainsKey('Version') -or -not $manifest.ContainsKey('Files') -or
    -not $manifest.ContainsKey('DistributionFiles') -or $manifest.SchemaVersion -isnot [int] -or
    $manifest.SchemaVersion -ne 1 -or $manifest.Algorithm -cne 'SHA256' -or
    $manifest.SignerThumbprint -cne $signer -or $manifest.Version -isnot [string] -or
    $manifest.Files -isnot [array] -or $manifest.DistributionFiles -isnot [array]) {
    throw 'Package integrity: unsupported or incomplete manifest schema.'
}
if ($manifest.Files.Count -ne $inventory.Count) {
    throw "Package integrity: the manifest lists $($manifest.Files.Count) files, $($inventory.Count) expected."
}
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($entry in $manifest.Files) {
    if (-not (Test-Entry $entry) -or $entry.Path -cnotin $inventory -or -not $seen.Add($entry.Path)) {
        throw 'Package integrity: invalid, duplicate or unapproved inventory path/hash.'
    }
    $path = [IO.Path]::Combine($rootPath, $entry.Path)
    if ($entry.Path -cin $distributionOnly -and -not $Distribution -and
        -not (Microsoft.PowerShell.Management\Test-Path -LiteralPath $path)) { continue }
    Assert-PlainPath $path
    $hash = Get-PackageFileHash $path
    if ($hash -cne $entry.Sha256) { throw "Package integrity: SHA256 mismatch: $($entry.Path)" }
    if ($entry.Path -cmatch '\.ps(m1|d1|1)$') { Assert-OwnerSignature $path }
}
foreach ($path in $inventory) {
    if (-not $seen.Contains($path)) { throw "Package integrity: missing inventory path: $path" }
}
# Built binaries: validated as a list in every mode, hashed only in a distribution.
$binary = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($entry in $manifest.DistributionFiles) {
    if (-not (Test-Entry $entry)) { throw 'Package integrity: invalid binary inventory entry.' }
    $parts = $entry.Path.Split('\')
    if ($parts.Count -lt 2 -or $parts[0] -cnotin $binaryFolders -or $entry.Path.StartsWith('\') -or $entry.Path.Contains('/') -or
        $entry.Path.Contains(':') -or ($parts | Where-Object { $_ -eq '' -or $_ -eq '.' -or $_ -eq '..' })) {
        throw "Package integrity: binary path outside powershell and sqlite-tools: $($entry.Path)"
    }
    if (-not $binary.TryAdd($entry.Path, $entry.Sha256)) { throw "Package integrity: duplicate binary inventory path: $($entry.Path)" }
}
foreach ($path in $binaryRequired) {
    if (-not $binary.ContainsKey($path)) { throw "Package integrity: missing binary inventory path: $path" }
}
$status = 'Valid (files only)'
if ($Distribution) {
    foreach ($pair in $binary.GetEnumerator()) {
        $path = [IO.Path]::Combine($rootPath, $pair.Key)
        Assert-PlainPath $path
        $hash = Get-PackageFileHash $path
        if ($hash -cne $pair.Value) { throw "Package integrity: SHA256 mismatch: $($pair.Key)" }
    }
    $runtime = Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath ([IO.Path]::Combine($rootPath, 'powershell', 'pwsh.exe')) -ErrorAction Stop
    if ([string]$runtime.Status -cne 'Valid' -or $null -eq $runtime.SignerCertificate -or $runtime.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
        throw 'Package integrity: powershell\pwsh.exe must carry a valid Microsoft signature.'
    }
    $product = Microsoft.PowerShell.Management\Get-Content -LiteralPath ([IO.Path]::Combine($rootPath, 'product.json')) -Raw | Microsoft.PowerShell.Utility\ConvertFrom-Json
    if (($binary['sqlite-tools\sqlite3.exe']) -cne ([string]$product.sqliteTools.executableSha256).ToUpperInvariant()) {
        throw 'Package integrity: sqlite-tools\sqlite3.exe is not the pinned SQLite command-line tool.'
    }
    $status = 'Valid'
} elseif ($DevelopmentMode) {
    Write-Warning 'Package integrity: DevelopmentMode: the built binaries (powershell, sqlite-tools) are not verified; the files and the PowerShell signatures are.'
    $status = 'Valid (binaries not verified: DevelopmentMode)'
}
$queue = [Collections.Generic.Queue[string]]::new()
$queue.Enqueue($rootPath)
while ($queue.Count) {
    $directory = $queue.Dequeue()
    foreach ($item in Microsoft.PowerShell.Management\Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop) {
        $relative = [IO.Path]::GetRelativePath($rootPath, $item.FullName)
        if ($directory -ceq $rootPath -and $item.PSIsContainer -and $item.Name -cin @('bin', 'data', 'logs', 'reports')) {
            continue
        }
        if ($directory -ceq $rootPath -and $item.PSIsContainer -and $item.Name -cin $binaryFolders -and -not $Distribution) {
            # Built binaries are listed in DistributionFiles; they are examined only by -Distribution.
            $refused = Get-RefusedReparseTag $item
            if ($refused) { throw "Package integrity: protected reparse point that is not accepted (tag 0x$refused): $relative" }
            continue
        }
        $refused = Get-RefusedReparseTag $item
        if ($refused) {
            throw "Package integrity: protected reparse point that is not accepted (tag 0x$refused): $relative"
        }
        if ($item.PSIsContainer) { $queue.Enqueue($item.FullName); continue }
        # The owner-signed manifest itself (authenticated above, before it was parsed).
        if ($relative -ceq 'PackageIntegrity.psd1') { continue }
        if ($relative -cin $editableFiles -or $relative -cin $sourceDocuments -or $relative -cmatch $credentialWorkFile -or $relative -cmatch $directorySnapshotFile) { continue }
        if ($relative -cin $inventory) { continue }
        if ($Distribution -and $binary.ContainsKey($relative)) { continue }
        throw "Package integrity: unexpected stable file: $relative"
    }
}
$warnings = @(if ($rootNotTrusted) { 'The publisher root certificate is not trusted on this server, or an intermediate certificate is missing; the package was accepted on the pinned publisher certificate and the file hashes of the signed manifest.' })
if ($warnings.Count -and -not $SuppressTrustWarning) { Write-Warning "Package integrity: $($warnings[0])" }
[pscustomobject]@{
    Name              = 'ExchangeLogReport'
    Version           = $manifest.Version
    Files             = $manifest.Files.Count
    DistributionFiles = $manifest.DistributionFiles.Count
    Status            = $status
    Signer            = $signer
    Warnings          = $warnings
    ManifestSha256    = $manifestHash
    Verified          = @($manifest.Files | ForEach-Object { [pscustomobject]@{ Path = $_.Path; Sha256 = $_.Sha256 } })
}
# SIG # Begin signature block
# MIIolgYJKoZIhvcNAQcCoIIohzCCKIMCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCBqj+TlBjCpLF5D
# CRtUmyvy/B5eSGi9r8RGDiQgx88eGKCCIYYwggZyMIIEWqADAgECAghkM1HTxzif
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
# pQi8u8yxDEAKeMWrBRFP5054bfzCQNo9C1AnxpZB5iAwDQYJKoZIhvcNAQEBBQAE
# ggIAifS/2f91idbbADBwL5RBmd4Vr1NslkISIea1hqy1wKDOcsZWCIyXSRBhZ+ar
# yMbZNvT2aLMdPQfCkiOdQ/mWp8oY7MOls38P1YTU8ohClFiGnsNOc4p9Anu7yWr+
# w5XSA3HzbeNrMLXiQ7pHcSUWqziz1abV+ouyRevQf1xLF317S6dclWERWBM+0ObA
# 6v1JrEgyJlx9cyd38k2KBDI7nxO6GaNy73bjAdoXFpMN62LIxNlBLcOoKOmpjUMw
# HZstWQsRIDlZNAA1ykXjoT9eX9Q+poASDzkTOLEgKhjn+v3CIVX3zMri0rFO/sG7
# Ef8EQ3W3c5siZo+/U0oh1pPjH5Xeg4S4lpcprAZiAe+7os/m0fZdQUl+pJsV2fby
# UgLF7yEn1qC2qlaHsaEtXZRycu23oE7pfsd8t9ZvRzje504glqPxtLXQAXvYCwj/
# cOsFSP4xUkfN/CuQXdKKIaugchUlAw9k7w++EbVJzq70ajZzDfHSFTONPGtjTD5p
# 07XSUBBtyQ0C76w6kdOFp5Rggvl01XdZoOG4bEcIUVpBz0vlwylZb3a/N/otyVwI
# 4ite4mSi8T4m7J9EnyRItHABlQPWoljnMiks9IMlpLZWwY7lAxSrgqeEGYwVWi5g
# +6/hpr1eyJaSPgp/xEIJGgnlIhtr+11TwsBM8RU7i/vTTfOhggMjMIIDHwYJKoZI
# hvcNAQkGMYIDEDCCAwwCAQEwajBVMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2Vj
# dGlnbyBMaW1pdGVkMSwwKgYDVQQDEyNTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1w
# aW5nIENBIFI0MQIRAOdO8lWwUE/626bf9/yLoxUwDQYJYIZIAWUDBAICBQCgeTAY
# BgkqhkiG9w0BCQMxCwYJKoZIhvcNAQcBMBwGCSqGSIb3DQEJBTEPFw0yNjExMzAw
# NTA2MjFaMD8GCSqGSIb3DQEJBDEyBDBmMpokL8NiD6P9QpGiDpS5qEJRa8NmpZjG
# fa5G400NtOSmtbIEcXIDi92T6ZMyiwowDQYJKoZIhvcNAQEBBQAEggIAiXgxN6RK
# SjctQI+9rFzlNZdyA1tqTD7uksnoCCdX4Fj8w0mUq8hW00asoqBBWhn6OYBLzro/
# UJoe+zkGrvsGbnkY/W31DfWKfNoiL3rzyyMRAwckITXd9KhDgbtCrhA8PwKIgr9i
# 9dpuwuLh51c6Tw/bJiyE8wWhoJAlfhCZr8yzrrg2/PJ3XtC1bNEFWebBDWctiZfT
# G3ccoMnwyus2Cv+bKdDtOGviNupQ89RyW4ysOLUZU1oDbCN9LAs5Qligfxm9Du23
# 0x2AytfxioyUMKHAQ60PUvZtG8ivLiamdfE2Mm+s6DgorrtIOwkH0tpNGuhmNhu4
# XSkCx66eHML3Et4ceLE3eimj702fp3kzVBaQcRBTYNBzMYuaN43FMiXr66L5DyjF
# 0LiZMdoeY6RWbtmM1WYw4IsXQQGncPg/XEz75DAPbYdyqUIODmCBXmaNezC11NvB
# Z35YSuKnEJg+9EyW+XGBWcvrJEtbyefTNmxyeD0HKRmw+CurQIajmDeKopDnhWo6
# FNfCxtH06ALptcOt3AFPAc5CFQsALY0J4GbABx6xkzZIo+YF6cCUT93gxu77rzSI
# ydAbbZcHWhmiJL4FAayT3zQezW+TZn+PbmDrgQ1jcMobgoLSOT3Q5w58aCemUbK4
# cKjCWfl6Wj6guv2uQoQTLWdnjK/dGBs/Wcc=
# SIG # End signature block
