#Requires -Version 7.4
<#
.SYNOPSIS
    Exchange Log Report - PowerShell module.

.DESCRIPTION
    Helper functions used by Invoke-ExchangeLogReport.ps1, organised in regions in the
    order of an execution:

        1. Console and log        Write-Exl* functions (what the administrator sees)
        2. Configuration          Import-ExlConfiguration (reads and checks the .psd1 file)
        3. Engine                 Initialize-ExlEngine (SQLite + compiled C# engine)
        4. Command line, periods  Resolve-ExlRange, Resolve-ExlPeriod, Get-ExlIgnoredParameter
        5. Sources                Get-ExlSources (log folders of each Exchange server)
        6. Collection             Invoke-ExlCollection (log files -> SQLite)
        7. Report                 New-ExlReport (SQLite -> CSV / HTML)
        8. Status and maintenance Show-ExlStatus, Invoke-ExlRetention, Enter-ExlLock

    Reading and parsing the log files, the database and the report files are handled by
    the C# engine (src\Engine.*.cs), compiled on first use.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.2.0
    History : see CHANGELOG.md

    This Script is a Personal project.
    It's provided "AS-IS". It's not an official Microsoft product so no support can be expected from Microsoft.

    As any scripts you must read carefully the documentation and test it first in a Test environment before any run in Production.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ToolVersion = '3.2.0'
$script:ToolRoot = $PSScriptRoot
# The owner certificate pinned by the verifier (src\Test-PackageIntegrity.ps1) and by the entry script; PackageVerified is set once the
# verifier has accepted the tree in this process. VerifiedManifest then holds what the verifier returned: the root, the SHA256 that the signed
# manifest lists for each file and the SHA256 of the manifest itself. The verifier runs once in a process; every later user of a file compares
# the bytes it uses with these hashes (Assert-ExlVerifiedPowerShellFiles, Lock-ExlEngineSources, Lock-ExlPackageFiles, Get-ExlManifestFileState).
$script:OwnerThumbprint = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'
$script:PackageVerified = $false
$script:VerifiedManifest = $null
# The PowerShell files that run in the process of a start. After the verifier accepted the tree they are compared with the signed manifest again by
# their bytes, without a new signature check: the signature belongs to the bytes, and the bytes are the ones the manifest lists.
$script:VerifiedPowerShellFiles = @('Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src\Test-PackageIntegrity.ps1', 'src\Get-ExlExchangeSettings.ps1')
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
# Package integrity. A package carries the owner-signed PackageIntegrity.psd1 manifest; when it is present, the signed
# verifier (src\Test-PackageIntegrity.ps1) must accept the tree before any engine code is compiled. A source tree
# without a manifest is an unverified development tree: the entry scripts refuse it unless -DevelopmentMode is given.
# The verifier checks the whole tree once in a process: the entry script runs it and hands the result to the module it imports
# (Use-ExlVerifiedStart), or the module runs it itself when it is imported without that hand-over. What is checked again later is
# what the process is about to use, by its bytes (Assert-ExlVerifiedPowerShellFiles and the locks of the engine sources and of the SQLite libraries).
function Get-ExlFileSha256 {
    <# The SHA256 of a file as read now, in capitals as the manifest writes it. #>
    param([Parameter(Mandatory)][string]$Path)
    $stream = [IO.File]::OpenRead($Path)
    try { return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) }
    finally { $stream.Dispose() }
}
function Assert-ExlVerifiedPowerShellFiles {
    <#
        The PowerShell files of the package and the manifest, as they are on disk now, against what the verifier accepted in this process: the SHA256
        that the signed manifest lists for each file, and the SHA256 of the manifest. A file that differs, that the manifest does not list or that cannot
        be read stops the caller, and the process no longer counts as verified.
    #>
    param([Parameter(Mandatory)]$Verified)
    $listed = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $Verified.Files) { $listed[[string]$entry.Path] = [string]$entry.Sha256 }
    $expectations = [Collections.Generic.List[object]]::new()
    foreach ($relative in $script:VerifiedPowerShellFiles) {
        $expected = $null
        [void]$listed.TryGetValue($relative, [ref]$expected)
        $expectations.Add(@($relative, $expected))
    }
    $expectations.Add(@('PackageIntegrity.psd1', [string]$Verified.ManifestSha256))
    foreach ($pair in $expectations) {
        $actual = $null
        try { $actual = Get-ExlFileSha256 -Path (Join-Path $Verified.Root $pair[0]) } catch { $actual = $null }
        if (-not $pair[1] -or $null -eq $actual -or $actual -cne $pair[1]) {
            $script:PackageVerified = $false
            $script:VerifiedManifest = $null
            throw "Package integrity: $($pair[0]) is not the file the signed manifest lists; engine initialization is blocked."
        }
    }
}
function Use-ExlVerifiedStart {
    <#
        The entry script verified the package at the start of this process and left its result in the process (AppDomain data 'ExchangeLogReport.VerifiedStart').
        It is taken once: removed here, whether it is accepted or not. Accepted when it names this package root, the pinned signer, and the SHA256 of the
        manifest and of the files in the form the verifier returns them; then the module counts the package as verified, and the files that are used from now
        on are compared with these hashes. Returns $true when it was accepted, $false when the caller must run the verifier.
    #>
    param([Parameter(Mandatory)][string]$PackageRoot, [switch]$Distribution)
    $domain = [AppDomain]::CurrentDomain
    $handed = $domain.GetData('ExchangeLogReport.VerifiedStart')
    if ($null -eq $handed) { return $false }
    $domain.SetData('ExchangeLogReport.VerifiedStart', $null)
    try {
        if (-not [string]::Equals([string]$handed.Root, $PackageRoot, [StringComparison]::OrdinalIgnoreCase) -or [string]$handed.Signer -cne $script:OwnerThumbprint -or
            [string]$handed.ManifestSha256 -cnotmatch '^[0-9A-F]{64}$' -or @($handed.Files).Count -eq 0 -or ($Distribution -and -not [bool]$handed.Distribution)) { return $false }
        $verified = [pscustomobject]@{ Root = $PackageRoot; Files = @($handed.Files | ForEach-Object { [pscustomobject]@{ Path = [string]$_.Path; Sha256 = [string]$_.Sha256 } }); ManifestSha256 = [string]$handed.ManifestSha256; Distribution = [bool]$handed.Distribution }
    }
    catch { return $false }
    Assert-ExlVerifiedPowerShellFiles -Verified $verified
    $script:VerifiedManifest = $verified
    $script:PackageVerified = $true
    return $true
}
function Assert-ExlPackageIntegrity {
    [CmdletBinding()]
    param(
        [string]$Root = $script:ToolRoot,
        [switch]$Distribution,
        [switch]$DevelopmentMode,
        [switch]$RequireManifest
    )
    $packageRoot = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    $manifest = Join-Path $packageRoot 'PackageIntegrity.psd1'
    if ((Test-Path -LiteralPath $manifest) -and -not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
        throw 'Package integrity: PackageIntegrity.psd1 must be a file.'
    }
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
        if ($RequireManifest -and -not $DevelopmentMode) {
            throw 'Package integrity: PackageIntegrity.psd1 is missing. This command requires the verified package; use -DevelopmentMode explicitly for an unverified source checkout.'
        }
        # Without a manifest nothing is verified: say so once in every process that imports the module (an unverified source tree), not only for
        # the commands that require it. The flag lives in the process, so a repeated import or check in the same process does not repeat it.
        if (-not [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.UnverifiedTreeWarned')) {
            [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.UnverifiedTreeWarned', $true)
            Write-Warning 'Package integrity: no PackageIntegrity.psd1; this is an unverified source tree (package byte integrity and publisher authentication are not established).'
        }
        return
    }
    # Verified in this process already: not the whole tree again. The entry script's result is taken, or the files this process runs are compared with
    # the hashes of the verification that was made.
    if ($script:PackageVerified -and $script:VerifiedManifest -and [string]::Equals($script:VerifiedManifest.Root, $packageRoot, [StringComparison]::OrdinalIgnoreCase) -and (-not $Distribution -or $script:VerifiedManifest.Distribution)) {
        Assert-ExlVerifiedPowerShellFiles -Verified $script:VerifiedManifest
        return
    }
    if (Use-ExlVerifiedStart -PackageRoot $packageRoot -Distribution:$Distribution) { return }
    $verifier = Join-Path $packageRoot 'src\Test-PackageIntegrity.ps1'
    $cursor = [IO.Path]::GetFullPath($verifier)
    while ($cursor) {
        if (-not (Test-Path -LiteralPath $cursor)) { throw 'Package integrity: the verifier is missing; no engine or SQLite library was loaded.' }
        $item = Microsoft.PowerShell.Management\Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        $refused = Get-RefusedReparseTag $item
        if ($refused) {
            throw "Package integrity: reparse point that is not accepted (tag 0x$refused): $cursor"
        }
        $cursor = [IO.Path]::GetDirectoryName($cursor)
    }
    $signature = Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $verifier -ErrorAction Stop
    if (-not (Get-OwnerSignatureVerdict -Signature $signature -Pinned $script:OwnerThumbprint).Accepted) {
        throw 'Package integrity: verifier must have the trusted, timestamped owner signature.'
    }
    # The warning of a root certificate that is not trusted here is written once by the entry script, not by every check.
    $arguments = @{ Root = $packageRoot; SuppressTrustWarning = $true }
    if ($Distribution) { $arguments.Distribution = $true }
    if ($DevelopmentMode) { $arguments.DevelopmentMode = $true }
    $result = @(& $verifier @arguments)
    if ($result.Count -ne 1 -or -not $result[0].PSObject.Properties['Status'] -or $result[0].Status -notlike 'Valid*') {
        throw 'Package integrity: the verifier did not return an explicit Valid result; engine initialization is blocked.'
    }
    # The hashes the signed manifest listed when the verifier accepted the tree, as the verifier returned them: the files are compared with these, not with a
    # manifest read again later.
    $script:VerifiedManifest = $null
    $script:PackageVerified = $true
    if ($result[0].PSObject.Properties['Verified'] -and $result[0].PSObject.Properties['ManifestSha256'] -and $result[0].PSObject.Properties['Signer'] -and [string]$result[0].Signer -ceq $script:OwnerThumbprint -and
        [string]$result[0].ManifestSha256 -cmatch '^[0-9A-F]{64}$' -and @($result[0].Verified).Count) {
        $script:VerifiedManifest = [pscustomobject]@{
            Root = $packageRoot; Files = @($result[0].Verified | ForEach-Object { [pscustomobject]@{ Path = [string]$_.Path; Sha256 = [string]$_.Sha256 } })
            ManifestSha256 = [string]$result[0].ManifestSha256; Distribution = [bool]$Distribution
        }
    }
}
Assert-ExlPackageIntegrity
$script:LogWriter = $null
$script:LogPath = $null
# Per-server settings of the configuration. Root keys only serve to derive the path keys that are
# neither in the Servers block nor in the file written by -Mode Discover (PathsFileName).
$script:ServerRootKeys = @('ExchangePath', 'IisLogPath', 'LoggingPath', 'TransportLogPath')
$script:ServerPathKeys = @('HttpProxyPath', 'MapiHttpPath', 'ImapLogPath', 'PopLogPath', 'IisFrontEndPath', 'IisBackEndPath',
    'FrontEndReceivePath', 'FrontEndSendPath', 'HubReceivePath', 'HubSendPath', 'MailboxReceivePath', 'MailboxSendPath',
    'EdgeReceivePath', 'EdgeSendPath', 'MessageTrackingPath', 'QueueLogPath', 'ConnectivityLogPath', 'EwsLogPath', 'PerformanceLogPath')
$script:PathsFileName = 'ExchangeLogReport.paths.psd1'
# NT SERVICE\TrustedInstaller: owns the system folders and is never an unexpected writer.
$script:TrustedInstallerSid = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
# Mail.CredentialFile. Format 2 files carry a random entropy of their own for the DPAPI protection of the password; files without a Format
# field (format 1) were protected with this fixed entropy and are still read with it.
$script:MailCredentialFormat = 2
$script:MailEntropy = [Text.Encoding]::UTF8.GetBytes('Exchange Log Report - mail credential')
$script:MailEntropyBytes = 32
Add-Type -AssemblyName System.Security.Cryptography.ProtectedData -ErrorAction SilentlyContinue
# Role of a server (Servers block, -Mode Discover or detected at collection time). An Edge Transport server has
# no client access (no IIS, HttpProxy, MAPI, ActiveSync, POP3 or IMAP4): only its SMTP protocol logs
# (TransportRoles\Logs\Edge\ProtocolLog) and its message tracking are read.
$script:ServerRoles = @('Mailbox', 'Edge')
$script:EdgeRoleKey = 'HKLM:\SOFTWARE\Microsoft\ExchangeServer\v15\EdgeTransportRole'
# Default report title: an Edge report gets its own title unless Report.Title was changed.
$script:DefaultReportTitle = 'Exchange Server usage and troubleshooting'
# Requests that stay open on purpose while a client waits for news (Collection.LongRunningPatterns): never slow, named by the report page.
$script:DefaultLongRunningPatterns = @('^Mapi\|NotificationWait\|', '^Eas\|Ping\|', '^RpcHttp\|', '^Owa\|.*(notificationchannel|/ev\.owa)', '^PowerShell\|', '^Imap4\|IDLE\|')
# Sources that Exchange itself writes all the time (health probes hit every web site within minutes):
# a newest file older than Collection.StaleSourceHours means that logging stopped or that the logs were
# moved. Not message tracking nor SMTP: a server without mail flow writes nothing there for months.
$script:AlwaysActiveKinds = @('HttpProxy', 'Iis', 'EasBackEnd')
# Sources whose folder exists only where the logging is enabled or has been used.
$script:OptionalKinds = @('SmtpReceive', 'SmtpSend', 'Imap4', 'Pop3', 'MapiBackEnd', 'QueueLog', 'Connectivity', 'PerfLog', 'EwsBackEnd')
# Transport history and EWS kinds. A missing folder is a warning in the log file only: the run, its table and its exit code are
# those of a server that never had the log.
$script:AdditionalKinds = @('QueueLog', 'Connectivity', 'PerfLog', 'EwsBackEnd')
# The anonymised export is refused until the engine can write it: a report asked with -Anonymised never comes out in clear.
$script:AnonymisationAvailable = $false
# IIS sites created by Exchange setup. Any other site hosting Exchange virtual directories (a second
# OWA/ECP site for instance) is a custom site: found in applicationHost.config and read as well.
$script:ExchangeSites = [ordered]@{ IisFrontEndPath = 'Default Web Site'; IisBackEndPath = 'Exchange Back End' }
# ---------------------------------------------------------------------------------------------
# Console theme (same rules as Purview DLP Report):
#   - ANSI colours are disabled when the output is redirected (scheduled task) or NO_COLOR is
#     set; EXL_FORCE_COLOR=1 forces them.
#   - Icons: emoji in Windows Terminal / VS Code, symbols of the classic console fonts elsewhere.
#     EXL_ICONS = Emoji | Symbols | Ascii forces a style.
# ---------------------------------------------------------------------------------------------
$script:C = @{ Reset = ''; Bold = ''; Dim = ''; Accent = ''; AccentBg = ''; Cyan = ''; Green = ''; Yellow = ''; Red = ''; White = '' }
if ($env:EXL_FORCE_COLOR -eq '1' -or (-not [Console]::IsOutputRedirected -and -not $env:NO_COLOR)) {
    $e = [char]27
    $script:C = @{
        Reset = "$e[0m"; Bold = "$e[1m"; Dim = "$e[90m"; White = "$e[97m"
        Accent = "$e[38;2;214;62;115m"; AccentBg = "$e[48;2;177;31;75m$e[97m"
        Cyan = "$e[38;2;97;214;214m"; Green = "$e[38;2;80;200;120m"; Yellow = "$e[38;2;240;200;90m"; Red = "$e[38;2;240;90;90m"
    }
}
$script:IconStyle = if ($env:EXL_ICONS -in 'Emoji', 'Symbols', 'Ascii') { $env:EXL_ICONS }
    elseif ([Console]::IsOutputRedirected) { 'Symbols' }
    elseif ($env:WT_SESSION -or $env:TERM_PROGRAM -eq 'vscode') { 'Emoji' }
    else { 'Symbols' }

function Get-ExlIconSet {
    <# Icons of one console style. Symbols: only characters of the classic console fonts. #>
    param([Parameter(Mandatory)][ValidateSet('Emoji', 'Symbols', 'Ascii')][string]$Style)
    $u = { param([int]$Code) [char]::ConvertFromUtf32($Code) }
    switch ($Style) {
        'Emoji' { return @{
                Logo = & $u 0x1F4EC; Ok = & $u 0x2705; Warn = (& $u 0x26A0) + [char]0xFE0F; Fail = & $u 0x274C; Info = & $u 0x1F539; Skip = & $u 0x23E9
                Database = & $u 0x1F4BE; Plan = & $u 0x1F50E; Server = & $u 0x1F5A5; Download = & $u 0x1F4E5; Report = & $u 0x1F4CA; Calendar = & $u 0x1F4C5
                File = & $u 0x1F4C4; Folder = & $u 0x1F4C1; Clock = & $u 0x23F3; Mail = & $u 0x1F4E8; Target = & $u 0x1F3AF; Log = & $u 0x1F4DD
                Done = & $u 0x1F389; People = & $u 0x1F465; Chart = & $u 0x1F4C8; Broom = & $u 0x1F9F9; Filter = & $u 0x1F9F9
            } }
        'Symbols' { return @{
                Logo = & $u 0x2666; Ok = & $u 0x221A; Warn = & $u 0x25B2; Fail = & $u 0x00D7; Info = & $u 0x2022; Skip = & $u 0x00BB
                Database = & $u 0x25A0; Plan = & $u 0x25BA; Server = & $u 0x2261; Download = & $u 0x2193; Report = & $u 0x2261; Calendar = & $u 0x263C
                File = & $u 0x25AC; Folder = & $u 0x2302; Clock = & $u 0x25CB; Mail = '@'; Target = & $u 0x25D9; Log = & $u 0x00B6
                Done = & $u 0x221A; People = & $u 0x2192; Chart = & $u 0x2191; Broom = & $u 0x00F7; Filter = & $u 0x00F7
            } }
        default { return @{
                Logo = '*'; Ok = '+'; Warn = '!'; Fail = 'x'; Info = '-'; Skip = '>'; Database = '#'; Plan = '?'; Server = '='; Download = 'v'; Report = '='
                Calendar = ':'; File = '-'; Folder = '>'; Clock = '~'; Mail = '@'; Target = 'o'; Log = '='; Done = '*'; People = '&'; Chart = '^'; Broom = '/'; Filter = '/'
            } }
    }
}

function Get-ExlFrameSet {
    <# Frame characters: rounded corners, square with the fonts that lack them (Lucida Console, raster font). #>
    param([Parameter(Mandatory)][ValidateSet('Emoji', 'Symbols', 'Ascii')][string]$Style, [AllowNull()][string]$FontName)
    if ($Style -eq 'Ascii') { return @{ TopLeft = [char]'+'; TopRight = [char]'+'; BottomLeft = [char]'+'; BottomRight = [char]'+'; Horizontal = [char]'-'; Vertical = [char]'|' } }
    if ($Style -eq 'Symbols' -and $FontName -in 'Lucida Console', 'Terminal') {
        return @{ TopLeft = [char]0x250C; TopRight = [char]0x2510; BottomLeft = [char]0x2514; BottomRight = [char]0x2518; Horizontal = [char]0x2500; Vertical = [char]0x2502 }
    }
    return @{ TopLeft = [char]0x256D; TopRight = [char]0x256E; BottomLeft = [char]0x2570; BottomRight = [char]0x256F; Horizontal = [char]0x2500; Vertical = [char]0x2502 }
}

function Get-ExlFrame {
    if ($script:Frame) { return $script:Frame }
    $engine = [bool]('ExchangeLogReport.ConsoleFont' -as [type])
    $font = if ($script:IconStyle -eq 'Symbols' -and $engine) { [ExchangeLogReport.ConsoleFont]::FaceName() }
    $frame = Get-ExlFrameSet $script:IconStyle $font
    if ($script:IconStyle -ne 'Symbols' -or $engine) { $script:Frame = $frame }
    return $frame
}

$script:Icons = Get-ExlIconSet $script:IconStyle
$script:Frame = $null
$script:IconPad = if ($script:IconStyle -eq 'Emoji') { ' ' } else { '  ' }

#region 1. Console and log ---------------------------------------------------------------

function Get-ExlIcon { param([Parameter(Mandatory)][string]$Name) return $script:Icons[$Name] + $script:IconPad }

function Format-ExlNumber {
    param([Parameter(Mandatory)][AllowNull()]$Value)
    if ($null -eq $Value) { return '-' }
    return ([long]$Value).ToString('N0', [Globalization.CultureInfo]::GetCultureInfo('en-US'))
}

function Format-ExlCount {
    <# A count with its noun in the right number: "1 file", "2 files", "1,435 files". #>
    param([Parameter(Mandatory)][AllowNull()]$Value, [Parameter(Mandatory)][string]$Singular, [string]$Plural)
    if (-not $Plural) { $Plural = $Singular + 's' }
    if ($null -eq $Value) { return "- $Plural" }
    return '{0} {1}' -f (Format-ExlNumber $Value), $(if ([long]$Value -eq 1) { $Singular } else { $Plural })
}

function Format-ExlDuration {
    param([Parameter(Mandatory)][double]$Seconds)
    $t = [TimeSpan]::FromTicks([long]([Math]::Max(0.0, $Seconds) * 10000000))
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    if ($t.TotalDays -ge 2) { return [string]::Format($invariant, '{0} d {1:00} h', [int][Math]::Floor($t.TotalDays), $t.Hours) }
    if ($t.TotalHours -ge 1) { return [string]::Format($invariant, '{0} h {1:00} min', [int][Math]::Floor($t.TotalHours), $t.Minutes) }
    if ($t.TotalMinutes -ge 1) { return [string]::Format($invariant, '{0} min {1:00} s', $t.Minutes, $t.Seconds) }
    return [string]::Format($invariant, '{0:0.0} s', $t.TotalSeconds)
}

function Format-ExlBytes {
    param([Parameter(Mandatory)][double]$Bytes)
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -ge 1GB) { return [string]::Format($invariant, '{0:0.00} GB', $Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return [string]::Format($invariant, '{0:0.0} MB', $Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return [string]::Format($invariant, '{0:0} KB', $Bytes / 1KB) }
    return [string]::Format($invariant, '{0:0} B', $Bytes)
}

function Format-ExlLocalTime {
    param([Parameter(Mandatory)][long]$UnixMs, [Parameter(Mandatory)][TimeZoneInfo]$Zone, [string]$Format = 'yyyy-MM-dd HH:mm')
    return [TimeZoneInfo]::ConvertTime([DateTimeOffset]::FromUnixTimeMilliseconds($UnixMs), $Zone).ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
}

function Format-ExlRange {
    param([long]$StartMs, [long]$EndMs, [TimeZoneInfo]$Zone)
    return '{0} {2} {1}' -f (Format-ExlLocalTime $StartMs $Zone), (Format-ExlLocalTime $EndMs $Zone), [char]0x2192
}

function Start-ExlLog {
    <# Opens (or continues) today's log file and deletes the log files older than the retention. #>
    param([Parameter(Mandatory)][string]$Directory, [int]$RetentionDays = 14, [switch]$EventLog)
    $script:EventLogEnabled = [bool]$EventLog
    [void][IO.Directory]::CreateDirectory($Directory)
    $script:LogPath = Join-Path $Directory ('ExchangeLogReport_{0:yyyyMMdd}.log' -f (Get-Date))
    $stream = [IO.FileStream]::new($script:LogPath, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
    $script:LogWriter = [IO.StreamWriter]::new($stream, [Text.UTF8Encoding]::new($false))
    $script:LogWriter.AutoFlush = $true
    $limit = (Get-Date).AddDays(-$RetentionDays)
    Get-ChildItem -LiteralPath $Directory -Filter 'ExchangeLogReport_*.log' -File -ErrorAction SilentlyContinue |
        Where-Object LastWriteTime -lt $limit | Remove-Item -Force -ErrorAction SilentlyContinue
    return $script:LogPath
}

function Stop-ExlLog { if ($script:LogWriter) { $script:LogWriter.Dispose(); $script:LogWriter = $null }; $script:EventLogEnabled = $false }

function ConvertTo-ExlSafeText {
    <#
        Text that came from a log file, the command line or the network, made safe to print: the control characters (C0 and C1, ESC, DEL) and the
        Unicode line separators become '?', so that a value cannot move the cursor, recolour the console or forge a line. A tab is kept.
        -KeepLineBreaks keeps CR and LF (the log writes each line of a message with its own time stamp and level).
    #>
    param([AllowNull()][AllowEmptyString()][string]$Text, [switch]$KeepLineBreaks)
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $pattern = if ($KeepLineBreaks) { '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F\u2028\u2029]' } else { '[\x00-\x08\x0A-\x1F\x7F-\x9F\u2028\u2029]' }
    return [regex]::Replace($Text, $pattern, '?')
}

function Write-ExlLog {
    <# One line in the log file only. The log never contains colours or icons. #>
    param([ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'STEP', 'DEBUG')][string]$Level = 'INFO', [Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    if (-not $script:LogWriter) { return }
    foreach ($line in [regex]::Split((ConvertTo-ExlSafeText $Message -KeepLineBreaks), '\r\n|\r|\n')) {
        $script:LogWriter.WriteLine(('{0:yyyy-MM-ddTHH:mm:ss.fffzzz} [{1,-5}] {2}' -f (Get-Date), $Level, $line))
    }
}

# Windows event log (Logging.EventLog, off by default): one source in the Application log, fixed ids, invariant English text, no personal data
# (no address, no account name: security identifiers and counts only).
#   1000 Information  run started (mode, version, account SID)
#   1001 Information  run ended (mode, exit code, seconds); Warning when the exit code is 2, Error when it is 1
#   2000 Error        package refused by the verifier
#   2001 Warning      package folder can be changed by a non-administrator (security identifier, folder)
#   2002 Warning      package accepted without the publisher root certificate
#   2003 Warning      discovery helper started with -ExecutionPolicy Bypass
#   2004 Warning      data, logs or report folder differs from the rule (security identifiers, shares, date of the correction); written once per deviation
#   2006 Warning      integrity ledger: a run could not be sealed
#   3000 Information  mail credential file written
#   3001 Information  e-mail sent (server, recipient count, TLS)
#   3002 Information  key file written (kind, scope, key id)
#   3004 Warning      permissions of a folder set back (folder, identifiers removed): written even when Logging.EventLog is off
#   4000 Information  portal started
#   4001 Information  portal stopped
#   5000 Information  integrity seal written (number, first 16 hexadecimal digits of its hash): the anchor outside the database; written even when Logging.EventLog is off
#   5001 Information  integrity signing key created (fingerprint): written even when Logging.EventLog is off
$script:EventSource = 'ExchangeLogReport'
$script:EventLogEnabled = $false
$script:EventLogWarned = $false

function Set-ExlEventLog {
    <# Turns the Windows event log on or off for this process (Logging.EventLog of the configuration). #>
    param([Parameter(Mandatory)][bool]$Enabled)
    $script:EventLogEnabled = $Enabled
}

function Write-ExlEventEntry {
    <# The one call that writes to the Windows event log; the source is registered here when it does not exist and this account may do it. #>
    param([Parameter(Mandatory)][int]$Id, [Parameter(Mandatory)][ValidateSet('Information', 'Warning', 'Error')][string]$Level, [Parameter(Mandatory)][string]$Message)
    $exists = try { [Diagnostics.EventLog]::SourceExists($script:EventSource) } catch { $true }
    if (-not $exists) { [Diagnostics.EventLog]::CreateEventSource($script:EventSource, 'Application') }
    [Diagnostics.EventLog]::WriteEntry($script:EventSource, $Message, [Diagnostics.EventLogEntryType]$Level, $Id)
}

function Write-ExlEvent {
    <# One event when Logging.EventLog is on, or always with -Always (security events). A failure (no right to register the source, a full log) is a warning once and never stops the run. #>
    param([Parameter(Mandatory)][int]$Id, [Parameter(Mandatory)][ValidateSet('Information', 'Warning', 'Error')][string]$Level, [Parameter(Mandatory)][string]$Message, [switch]$Always)
    if (-not $script:EventLogEnabled -and -not $Always) { return }
    try {
        $text = ConvertTo-ExlSafeText $Message -KeepLineBreaks
        if ($text.Length -gt 8000) { $text = $text.Substring(0, 8000) }
        Write-ExlEventEntry -Id $Id -Level $Level -Message $text
    }
    catch {
        Write-ExlLog 'DEBUG' "Windows event log: event $Id not written: $($_.Exception.Message)"
        if (-not $script:EventLogWarned -and $script:EventLogEnabled) {
            $script:EventLogWarned = $true
            Write-ExlItem Warn ("Windows event log: the events are not written (the source cannot be registered or the log cannot be written, HRESULT 0x{0:X8}). Register the event source '{1}' once as an administrator, or set Logging.EventLog to `$false." -f $_.Exception.HResult, $script:EventSource)
        }
    }
}

function Write-ExlBanner {
    <# Title card at the start of an execution, followed by the context rows (label -> @(Icon, Text)). #>
    param([Parameter(Mandatory)][string]$Title, [string]$Subtitle, [System.Collections.Specialized.OrderedDictionary]$Details)
    $C = $script:C; $F = Get-ExlFrame; $width = 74
    $Title = ConvertTo-ExlSafeText $Title; $Subtitle = ConvertTo-ExlSafeText $Subtitle
    $right = "v$($script:ToolVersion) $([char]0x00B7) Nicolas Fabert"
    $iconWidth = if ($script:IconStyle -eq 'Emoji') { 2 } else { 1 }
    $left = "  $($script:Icons.Logo)  $Title"
    $gap = [Math]::Max(1, $width - ($left.Length - $script:Icons.Logo.Length + $iconWidth) - $right.Length - 2)
    Write-Host ''
    Write-Host ("  {0}{1}{2}{3}{4}" -f $C.Accent, $F.TopLeft, [string]::new($F.Horizontal, $width), $F.TopRight, $C.Reset)
    Write-Host ("  {0}{1}{2}{3}{4}{5}{6}{7}{8}{9}{10}{11}" -f $C.Accent, $F.Vertical, $C.Reset, $C.Bold, $left, $C.Reset, [string]::new(' ', $gap), $C.Dim, $right, '  ', ($C.Accent + $F.Vertical), $C.Reset)
    if ($Subtitle) {
        $sub = "     $Subtitle"
        if ($sub.Length -gt $width - 2) { $sub = $sub.Substring(0, $width - 5) + '...' }
        Write-Host ("  {0}{1}{2}{3}{4}{5}{0}{6}{2}" -f $C.Accent, $F.Vertical, $C.Reset, $C.Dim, $sub.PadRight($width), $C.Reset, $F.Vertical)
    }
    Write-Host ("  {0}{1}{2}{3}{4}" -f $C.Accent, $F.BottomLeft, [string]::new($F.Horizontal, $width), $F.BottomRight, $C.Reset)
    if ($Details) {
        foreach ($key in $Details.Keys) {
            $value = $Details[$key]
            $icon, $text = if ($value -is [array]) { (Get-ExlIcon $value[0]), $value[1] } else { '   ', $value }
            $text = ConvertTo-ExlSafeText ([string]$text)
            Write-Host ("     {0}{1}{2,-10}{3} {4}" -f $icon, $C.Dim, $key, $C.Reset, $text)
        }
    }
    Write-ExlLog 'STEP' "=== $Title v$($script:ToolVersion) ==="
    if ($Details) { foreach ($key in $Details.Keys) { $v = $Details[$key]; Write-ExlLog 'INFO' ("{0}: {1}" -f $key, $(if ($v -is [array]) { $v[1] } else { $v })) } }
}

function Write-ExlStep {
    <# Step header with a coloured number pill and an icon:  ─ 3/5 ─ 📥  Reading the logs #>
    param([Parameter(Mandatory)][int]$Number, [Parameter(Mandatory)][int]$Total, [Parameter(Mandatory)][string]$Title, [string]$Icon = 'Info')
    $C = $script:C
    $Title = ConvertTo-ExlSafeText $Title
    Write-Host ''
    Write-Host ("  {0} {1}/{2} {3} {4}{5}{6}{3}" -f $C.AccentBg, $Number, $Total, $C.Reset, (Get-ExlIcon $Icon), $C.Bold, $Title)
    Write-ExlLog 'STEP' "[$Number/$Total] $Title"
}

function Write-ExlItem {
    <# One indented result line with a status icon, also written to the log. #>
    param([ValidateSet('Ok', 'Warn', 'Fail', 'Info', 'Skip')][string]$Status = 'Info', [Parameter(Mandatory)][AllowEmptyString()][string]$Text, [string]$Icon)
    $Text = ConvertTo-ExlSafeText $Text
    $color = @{ Ok = $script:C.Green; Warn = $script:C.Yellow; Fail = $script:C.Red; Info = ''; Skip = $script:C.Dim }[$Status]
    $level = @{ Ok = 'OK'; Warn = 'WARN'; Fail = 'ERROR'; Info = 'INFO'; Skip = 'INFO' }[$Status]
    $symbol = Get-ExlIcon $(if ($Icon) { $Icon } else { $Status })
    $textColor = if ($Status -in 'Warn', 'Fail', 'Skip') { $color } else { '' }
    Write-Host ("      {0}{1}{2}{3}{4}{2}" -f $color, $symbol, $script:C.Reset, $textColor, $Text)
    Write-ExlLog $level $Text
}

function Write-ExlDetail {
    <# A dimmed detail line under an item (an SMTP conversation for instance), also written to the log. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $Text = ConvertTo-ExlSafeText $Text
    Write-Host ("          {0}{1}{2}" -f $script:C.Dim, $Text, $script:C.Reset)
    Write-ExlLog 'INFO' $Text
}

function Write-ExlTableRow {
    <# One aligned row of the collection table: server, source, files, read, lines, kept, noise, duration, rate. #>
    param([switch]$Header, [ValidateSet('Ok', 'Warn', 'Fail', 'Skip')][string]$Status = 'Ok', [string]$Server, [string]$Source, [string]$Files,
        [string]$Read, $Lines, $Kept, [string]$Noise, [string]$Duration, [string]$Rate)
    $C = $script:C
    $Server = ConvertTo-ExlSafeText $Server; $Source = ConvertTo-ExlSafeText $Source
    if ($Header) {
        Write-Host ("      {0}{1}{2,-10} {3,-19} {4,9} {5,10} {6,12} {7,10} {8,7} {9,10} {10,10}{11}" -f $C.Dim, ('  ' + $script:IconPad), 'Server', 'Source', 'Files', 'Read', 'Lines', 'Kept', 'Noise', 'Duration', 'Rate', $C.Reset)
        return
    }
    $color = @{ Ok = $C.Green; Warn = $C.Yellow; Fail = $C.Red; Skip = $C.Dim }[$Status]
    $keptText = Format-ExlNumber $Kept
    $keptColor = if ([long]$Kept -gt 0) { $C.White + $C.Bold } else { $C.Dim }
    Write-Host ("      {0}{1}{2}{3,-10} {4,-19} {5,9} {6,10} {7,12} {8}{9,10}{2} {10,7} {11,10} {12}{13,10}{2}" -f $color, (Get-ExlIcon $Status), $C.Reset, $Server, $Source, $Files, $Read,
        (Format-ExlNumber $Lines), $keptColor, $keptText, $Noise, $Duration, $C.Dim, $Rate)
    Write-ExlLog $(if ($Status -eq 'Ok' -or $Status -eq 'Skip') { 'OK' } else { 'WARN' }) ("{0} {1}: files {2}, read {3}, {4} lines, {5} kept, noise {6}, {7}, {8}" -f $Server, $Source, $Files, $Read, (Format-ExlNumber $Lines), $keptText, $Noise, $Duration, $Rate)
}

function Write-ExlSummary {
    <# Final summary card (label -> @(Icon, Text)). #>
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][System.Collections.Specialized.OrderedDictionary]$Values, [ValidateSet('Ok', 'Warn', 'Fail')][string]$Status = 'Ok')
    $C = $script:C; $F = Get-ExlFrame; $width = 74
    $color = @{ Ok = $C.Green; Warn = $C.Yellow; Fail = $C.Red }[$Status]
    $icon = $script:Icons[@{ Ok = 'Done'; Warn = 'Warn'; Fail = 'Fail' }[$Status]]
    $iconWidth = if ($script:IconStyle -eq 'Emoji') { 2 } else { 1 }
    $head = " $icon  $Title "
    $rest = [Math]::Max(2, $width - 1 - ($head.Length - $icon.Length + $iconWidth))
    Write-Host ''
    Write-Host ("  {0}{1}{2}{3}{4}{0}{5}{6}{7}" -f $color, $F.TopLeft, $F.Horizontal, $C.Bold, $head, ($C.Reset + $color), ([string]::new($F.Horizontal, $rest) + $F.TopRight), $C.Reset)
    foreach ($key in $Values.Keys) {
        $value = $Values[$key]
        $rowIcon, $text = if ($value -is [array]) { (Get-ExlIcon $value[0]), $value[1] } else { '   ', $value }
        $text = ConvertTo-ExlSafeText ([string]$text)
        Write-Host ("    {0}{1}{2,-10}{3} {4}" -f $rowIcon, $C.Dim, $key, $C.Reset, $text)
        Write-ExlLog 'INFO' ("Summary - {0}: {1}" -f $key, $text)
    }
    Write-Host ("  {0}{1}{2}{3}{4}" -f $color, $F.BottomLeft, [string]::new($F.Horizontal, $width), $F.BottomRight, $C.Reset)
    Write-Host ''
}

function Write-ExlErrorBlock {
    <#
        The error block of the house output: a red card that says what failed in one line (Error), gives the detail the system reported once (Detail)
        and lists what to check (Next steps), one numbered line each. -Values are the rows that come before them (the server, the settings used).
    #>
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][string]$Cause, [string]$Detail, [string[]]$NextSteps, [System.Collections.Specialized.OrderedDictionary]$Values)
    $rows = [ordered]@{}
    if ($Values) { foreach ($key in $Values.Keys) { $rows[$key] = $Values[$key] } }
    $rows['Error'] = @('Fail', $Cause)
    if ($Detail -and $Detail -ne $Cause) { $rows['Detail'] = @('Info', $Detail) }
    $number = 0
    foreach ($step in @($NextSteps | Where-Object { $_ })) {
        $number++
        $key = if ($number -eq 1) { 'Next steps' } else { [string]::new(' ', $number - 1) }
        $rows[$key] = if ($number -eq 1) { @('Info', ("{0}. {1}" -f $number, $step)) } else { "{0}. {1}" -f $number, $step }
    }
    Write-ExlSummary -Title $Title -Values $rows -Status Fail
}

#endregion

#region 2. Configuration ------------------------------------------------------------------

#region 1b. Package folder permissions ------------------------------------------------------

function Test-ExlElevated {
    <# The account that runs the tool is an administrator (an elevated token) or SYSTEM. #>
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return $identity.IsSystem -or [Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ExlAccountText {
    <# A security identifier with the name of its account when Windows knows it (the name is for reading only: nothing is compared by name). #>
    param([Parameter(Mandatory)][string]$Sid)
    $name = try { [Security.Principal.SecurityIdentifier]::new($Sid).Translate([Security.Principal.NTAccount]).Value } catch { $null }
    if ($name) { return "$name ($Sid)" }
    return $Sid
}

function Get-ExlFolderWriters {
    <#
        The allow entries of one folder that let an account outside the trusted set change what the folder holds (-Parent: replace the folder itself).
        Compared by security identifier. An entry that only applies to the children of the folder (inherit only) is not an access to the folder.
    #>
    param([Parameter(Mandatory)][string]$Path, [switch]$Parent, [Parameter(Mandatory)][string[]]$TrustedSid)
    # CreateFiles, CreateDirectories, DeleteSubdirectoriesAndFiles, Delete, ChangePermissions, TakeOwnership, GenericWrite, GenericAll
    $mask = if ($Parent) { 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 } else { 0x2 -bor 0x4 -bor 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x40000000 -bor 0x10000000 }
    $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($Path))
    foreach ($rule in $security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        $sid = $rule.IdentityReference.Value
        if ($rule.AccessControlType -ne 'Allow' -or ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly)) { continue }
        if ($sid -in $TrustedSid -or $sid -match '^S-1-5-21-\d+-\d+-\d+-(500|512|519)$') { continue }
        $granted = [int]$rule.FileSystemRights -band $mask
        if ($granted) { [pscustomobject]@{ Sid = $sid; Path = $Path; Rights = [string][Security.AccessControl.FileSystemRights]$granted } }
    }
}

function Get-ExlPackageFolderFindings {
    <#
        The accounts that are not administrators and can change the package folder, one of its code folders (src, lib, templates, config...) or
        a parent folder (which would let them replace the package). Empty when the account running the tool is not elevated: the check is about
        what an elevated run executes. -Elevated and -StopAt are for the tests.
    #>
    param([Parameter(Mandatory)][string]$Root, [Nullable[bool]]$Elevated, [string]$StopAt)
    if ($null -eq $Elevated) { $Elevated = Test-ExlElevated }
    if (-not $Elevated) { return }
    $trusted = @('S-1-5-18', 'S-1-5-32-544', $script:TrustedInstallerSid, 'S-1-3-0', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
    $rootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    $generated = 'bin', 'data', 'logs', 'reports'
    $folders = @([pscustomobject]@{ Path = $rootPath; Parent = $false })
    foreach ($d in [IO.Directory]::EnumerateDirectories($rootPath)) {
        if ([IO.Path]::GetFileName($d) -notin $generated) { $folders += [pscustomobject]@{ Path = $d; Parent = $false } }
    }
    $cursor = [IO.Path]::GetDirectoryName($rootPath)
    $stop = if ($StopAt) { [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($StopAt)) } else { $null }
    while ($cursor) {
        $folders += [pscustomobject]@{ Path = $cursor; Parent = $true }
        if ($stop -and [string]::Equals([IO.Path]::TrimEndingDirectorySeparator($cursor), $stop, [StringComparison]::OrdinalIgnoreCase)) { break }
        $cursor = [IO.Path]::GetDirectoryName($cursor)
    }
    foreach ($folder in $folders) {
        try { Get-ExlFolderWriters -Path $folder.Path -Parent:$folder.Parent -TrustedSid $trusted | ForEach-Object { $_ | Add-Member -NotePropertyName Parent -NotePropertyValue $folder.Parent -PassThru } }
        catch { Write-ExlLog 'DEBUG' "Permissions of $($folder.Path) not readable: $($_.Exception.Message)" }
    }
}

function Test-ExlPackageFolderSecurity {
    <#
        The warnings of Get-ExlPackageFolderFindings as text, one per account and kind of access (the first folder, and how many more).
        What it does not see: only the first level of folders under the package folder is read; an access control entry on a single file, or one that
        is inherit-only for files, is not read; an administrator known only through a domain group other than Domain Admins (512) and Enterprise
        Admins (519) is reported as an account that can write.
    #>
    param([Parameter(Mandatory)][string]$Root, [Nullable[bool]]$Elevated, [string]$StopAt)
    $findings = @(Get-ExlPackageFolderFindings -Root $Root -Elevated $Elevated -StopAt $StopAt)
    foreach ($group in ($findings | Group-Object { '{0}|{1}' -f $_.Sid, $_.Parent })) {
        $first = $group.Group[0]
        Write-ExlEvent 2001 Warning ("Package folder: the security identifier {0} can {1} {2} ({3})." -f $first.Sid, $(if ($first.Parent) { 'delete or replace the parent folder' } else { 'change the package folder' }), $first.Path, $first.Rights)
        $more = if ($group.Count -gt 1) { " and $($group.Count - 1) more folder(s) of the package" } else { '' }
        if ($first.Parent) {
            "Package folder: $(Get-ExlAccountText $first.Sid) can delete or replace $($first.Path), a parent of the package folder ($($first.Rights)). This tool runs elevated: restrict write access to the administrators and SYSTEM (installation chapter of the guide)."
        }
        else {
            "Package folder: $(Get-ExlAccountText $first.Sid) can change $($first.Path)$more ($($first.Rights)). This tool runs elevated, so an account that can change its files can run code with these rights: restrict write access to the administrators and SYSTEM (installation chapter of the guide)."
        }
    }
}

#endregion

#region 1c. Data folder protection ---------------------------------------------------------------

# One rule, the same on every server and in every language of Windows: the folders of the database (data) and of the logs (logs) belong to the
# local administrators (S-1-5-32-544) and SYSTEM (S-1-5-18), plus the account that collects when it is neither. The tool looks at the permissions and
# at the SMB shares of these folders at every start, says what it found, and after a notice period (Security.DataFolderNoticeDays) sets the permissions
# back, saving the previous security descriptor first. It never removes a share, never changes a folder that also holds other files, a link, a drive
# root or a network path, and never touches the package folder. Everything is compared by security identifier, never by name.
$script:AdministratorsSid = 'S-1-5-32-544'
$script:SystemSid = 'S-1-5-18'
$script:ProtectionStateName = '.exl-protection.json'
# Set by Import-ExlConfiguration: the Security keys of the protection of the configuration this process loaded last.
$script:ProtectionDefaults = $null
$script:FolderMarkName = '.exl-folder'
# Days during which the line "permissions were set back" stays in -Mode Status.
$script:ProtectionAckDays = 30
# Never an account that collects, so never kept when the collector is not known: Everyone, Authenticated Users, Users, application packages, Creator Owner.
$script:BroadSidPattern = '^(S-1-1-0|S-1-5-11|S-1-5-32-545|S-1-3-0|S-1-15-2-.*)$'
# CreateFiles, CreateDirectories, DeleteSubdirectoriesAndFiles, Delete, ChangePermissions, TakeOwnership, GenericWrite, GenericAll
$script:WriteRightsMask = 0x2 -bor 0x4 -bor 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x40000000 -bor 0x10000000

function Get-ExlMember {
    <# A member of a settings block, whether it is a dictionary (the loaded configuration) or an object; $null when it is not there. #>
    param($Object, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [Collections.IDictionary]) { if ($Object.Contains($Name)) { return $Object[$Name] } return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function ConvertTo-ExlSid {
    <# A security identifier (any letter case) or an account name as a security identifier; $null when Windows does not know the name. #>
    param([AllowNull()][AllowEmptyString()][string]$Account)
    if ([string]::IsNullOrWhiteSpace($Account)) { return $null }
    $text = $Account.Trim()
    if ($text -match '^[Ss]-1-\d+(-\d+){1,14}$') { return $text.ToUpperInvariant() }
    try { return ([Security.Principal.NTAccount]::new($text)).Translate([Security.Principal.SecurityIdentifier]).Value } catch { return $null }
}

function Get-ExlShareList {
    <#
        The disk shares of this computer: Name, Path, Source. The registry key of the server service (no service call, no privilege, no text that depends
        on the language of Windows) cross-checked with Win32_Share; a share either source lists is a share. The administrative shares (C$, ADMIN$: only
        the administrators use them, which is the model) and the shares that are not disk shares are left out. Shares of a failover cluster role and DFS
        links to another server are not seen.
    #>
    $shares = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services\LanmanServer\Shares')
        if ($key) {
            try {
                foreach ($name in $key.GetValueNames()) {
                    $path = $null; $type = 0L
                    foreach ($line in @($key.GetValue($name))) {
                        if ($line -match '^Path=(.*)$') { $path = $Matches[1] }
                        elseif ($line -match '^Type=(\d+)$') { $type = [long]$Matches[1] }
                    }
                    if ($path -and (($type -band 0x80000000) -eq 0) -and (($type -band 0xFF) -eq 0)) { $shares[$name] = [pscustomobject]@{ Name = $name; Path = $path; Source = 'registry' } }
                }
            }
            finally { $key.Dispose() }
        }
    }
    catch { Write-ExlLog 'DEBUG' "Shares: the registry could not be read: $($_.Exception.Message)" }
    try {
        foreach ($share in @(Get-CimInstance -ClassName Win32_Share -ErrorAction Stop)) {
            if ([long]$share.Type -eq 0 -and $share.Path -and -not $shares.ContainsKey([string]$share.Name)) { $shares[[string]$share.Name] = [pscustomobject]@{ Name = [string]$share.Name; Path = [string]$share.Path; Source = 'cim' } }
        }
    }
    catch { Write-ExlLog 'DEBUG' "Shares: Win32_Share could not be read: $($_.Exception.Message)" }
    return @($shares.Values)
}

function Get-ExlNormalPath {
    <# A full path without a trailing separator (a drive root keeps its backslash). #>
    param([Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) { return $full.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) }
    return $full
}

function Test-ExlPathWithin {
    <# $Inner is $Outer or inside it (Windows paths: the case is ignored). #>
    param([Parameter(Mandatory)][string]$Inner, [Parameter(Mandatory)][string]$Outer)
    $a = Get-ExlNormalPath $Inner; $b = Get-ExlNormalPath $Outer
    if ([string]::Equals($a, $b, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $prefix = if ($b.EndsWith('\')) { $b } else { $b + '\' }
    return $a.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-ExlFolderShare {
    <# The shares whose path is the folder, a parent of it or a folder inside it. #>
    param([Parameter(Mandatory)][string]$Path, [AllowNull()][object[]]$ShareList)
    if ($null -eq $ShareList) { $ShareList = @(Get-ExlShareList) }
    foreach ($share in $ShareList) {
        try { $related = (Test-ExlPathWithin -Inner $Path -Outer $share.Path) -or (Test-ExlPathWithin -Inner $share.Path -Outer $Path) } catch { $related = $false }
        if ($related) { $share }
    }
}

function Get-ExlOwnFolderProblem {
    <#
        Why a folder must not be changed by this tool, or $null when it is the tool's own: a drive root, a link, a network path, or a folder that holds
        something other than the files of the tool (the database and its companions, the lock, the temporary files, the mark and state files, the
        execution logs, the saved permissions). $Own is a pattern list of the names that belong to the tool in this folder.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Own)
    $full = Get-ExlNormalPath $Path
    if ($full.StartsWith('\\')) { return 'a network path' }
    $root = [IO.Path]::GetPathRoot($full)
    if ([string]::Equals($full, $root, [StringComparison]::OrdinalIgnoreCase)) { return 'a drive root' }
    try { if (([IO.DriveInfo]::new($root)).DriveType -eq [IO.DriveType]::Network) { return 'a network path' } } catch { }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return $null }
    $item = Get-Item -LiteralPath $full -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return 'a link to another folder' }
    foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($full)) {
        $name = [IO.Path]::GetFileName($child)
        $mine = $false
        foreach ($pattern in $Own) { if ($name -imatch $pattern) { $mine = $true; break } }
        if (-not $mine) { return 'a folder that also holds other files' }
    }
    return $null
}

function Get-ExlFolderDeviation {
    <#
        What differs between a folder and the rule: allow entries for a security identifier outside the allowed set (whatever the right: read is
        enough), inheritance from the parent still on, an owner outside the allowed set, files of the tool with an explicit entry for an account outside
        the set, and the SMB shares of the folder. Deny entries are listed, never removed. Allowed: the identifiers that keep their access (administrators,
        SYSTEM, the collector, the accounts the operator listed). Signature: the same text for the same deviations, so that a new one is told from an old one.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Allowed, [int]$MaxFiles = 2000, [AllowNull()][object[]]$ShareList)
    $allowed = [Collections.Generic.HashSet[string]]::new([string[]](@($Allowed) + @($script:AdministratorsSid, $script:SystemSid, $script:TrustedInstallerSid)), [StringComparer]::OrdinalIgnoreCase)
    $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($Path))
    $widened = [Collections.Generic.Dictionary[string, long]]::new([StringComparer]::OrdinalIgnoreCase)
    $denied = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($rule in $security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        $sid = $rule.IdentityReference.Value
        if ($rule.AccessControlType -eq 'Deny') { [void]$denied.Add($sid); continue }
        if ($allowed.Contains($sid)) { continue }
        $before = 0L
        [void]$widened.TryGetValue($sid, [ref]$before)
        $widened[$sid] = $before -bor [long]$rule.FileSystemRights
    }
    $owner = try { $security.GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { $null }
    $ownerOutside = $owner -and -not $allowed.Contains($owner)
    $files = [Collections.Generic.List[string]]::new()
    $seen = 0
    foreach ($file in [IO.Directory]::EnumerateFiles($Path)) {
        if (++$seen -gt $MaxFiles) { break }
        try {
            $fileSecurity = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($file))
            foreach ($rule in $fileSecurity.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier])) {
                if ($rule.AccessControlType -eq 'Allow' -and -not $allowed.Contains($rule.IdentityReference.Value)) { $files.Add($file); break }
            }
        }
        catch { Write-ExlLog 'DEBUG' "Permissions of $file not readable: $($_.Exception.Message)" }
    }
    $shares = @(Get-ExlFolderShare -Path $Path -ShareList $ShareList)
    $parts = @(@($widened.Keys | Sort-Object) | ForEach-Object { "A:$_" }) + $(if (-not $security.AreAccessRulesProtected) { 'I' }) + $(if ($ownerOutside) { "O:$owner" }) +
        @($files | ForEach-Object { 'F:' + [IO.Path]::GetFileName($_).ToLowerInvariant() } | Sort-Object) + @($shares | ForEach-Object { 'S:' + $_.Name.ToLowerInvariant() } | Sort-Object)
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($parts -join '|')))).Substring(0, 16).ToLowerInvariant()
    $widenedList = @($widened.Keys | Sort-Object | ForEach-Object {
            [pscustomobject]@{ Sid = $_; CanWrite = [bool]($widened[$_] -band $script:WriteRightsMask); Rights = [string][Security.AccessControl.FileSystemRights]([int]($widened[$_] -band 0x1FFFFF)) }
        })
    [pscustomobject]@{
        Path = $Path; Widened = $widenedList; Denied = @($denied | Sort-Object); Inherits = (-not $security.AreAccessRulesProtected); Owner = $owner; OwnerOutside = [bool]$ownerOutside
        Files = $files.ToArray(); Shares = $shares; Signature = $hash
        Any = ($widened.Count -gt 0 -or -not $security.AreAccessRulesProtected -or [bool]$ownerOutside -or $files.Count -gt 0 -or $shares.Count -gt 0)
    }
}

function ConvertTo-ExlEpoch {
    <# A date as whole seconds since 1970 (UTC): the state file holds numbers, which a JSON reader never turns into a date of the culture. #>
    param([Parameter(Mandatory)][datetime]$Date)
    return [DateTimeOffset]::new($Date.ToUniversalTime()).ToUnixTimeSeconds()
}

function ConvertFrom-ExlEpoch {
    param([Parameter(Mandatory)][long]$Seconds)
    return [DateTimeOffset]::FromUnixTimeSeconds($Seconds).UtcDateTime
}

function Read-ExlProtectionState {
    <# The state file of a folder ($null when there is none or it is not readable). #>
    param([Parameter(Mandatory)][string]$Path)
    $file = Join-Path $Path $script:ProtectionStateName
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    try { return Get-Content -LiteralPath $file -Raw -Encoding utf8 | ConvertFrom-Json } catch { Write-ExlLog 'DEBUG' "Protection state of $Path not readable: $($_.Exception.Message)"; return $null }
}

function Write-ExlProtectionState {
    <# Writes the state file of a folder; false when the folder cannot be written by this account (the next run tries again). #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$State)
    try {
        [IO.File]::WriteAllText((Join-Path $Path $script:ProtectionStateName), ($State | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
        return $true
    }
    catch { Write-ExlLog 'DEBUG' "Protection state of $Path not written: $($_.Exception.Message)"; return $false }
}

function Read-ExlCollectorTask {
    <# The scheduled tasks whose action starts Run-Collector.cmd of this package: Name and Account (the principal as stored: a user, or a group). #>
    param([Parameter(Mandatory)][string]$Root, [string[]]$Name = @(), [switch]$Scan)
    $runner = [IO.Path]::Combine([IO.Path]::GetFullPath($Root), 'Run-Collector.cmd')
    $service = $null
    try { $service = New-Object -ComObject 'Schedule.Service'; $service.Connect() } catch { Write-ExlLog 'DEBUG' "The task scheduler could not be opened: $($_.Exception.Message)"; return }
    # The tasks the guide names are read first (a few milliseconds); the whole scheduler is walked only when none of them starts this package and -Scan asks for it.
    $found = $false
    foreach ($taskName in @($Name | Where-Object { $_ })) {
        try {
            $path = if ($taskName.StartsWith('\')) { $taskName } else { '\' + $taskName }
            $cut = $path.LastIndexOf('\')
            $task = $service.GetFolder($(if ($cut -eq 0) { '\' } else { $path.Substring(0, $cut) })).GetTask($path.Substring($cut + 1))
            foreach ($action in $task.Definition.Actions) {
                if ($action.Type -ne 0 -or -not [string]::Equals(([string]$action.Path).Trim().Trim('"'), $runner, [StringComparison]::OrdinalIgnoreCase)) { continue }
                $account = [string]$task.Definition.Principal.UserId
                if (-not $account) { $account = [string]$task.Definition.Principal.GroupId }
                $found = $true
                [pscustomobject]@{ Name = [string]$task.Name; Account = $account }
                break
            }
        }
        catch { }
    }
    if ($found -or -not $Scan) { return }
    $folders = [Collections.Generic.Queue[object]]::new()
    $folders.Enqueue($service.GetFolder('\'))
    while ($folders.Count) {
        $folder = $folders.Dequeue()
        try { foreach ($sub in $folder.GetFolders(0)) { $folders.Enqueue($sub) } } catch { }
        try {
            foreach ($task in $folder.GetTasks(1)) {
                try {
                    $definition = $task.Definition
                    foreach ($action in $definition.Actions) {
                        if ($action.Type -ne 0) { continue }
                        $command = ([string]$action.Path).Trim().Trim('"')
                        if (-not [string]::Equals($command, $runner, [StringComparison]::OrdinalIgnoreCase)) { continue }
                        $account = [string]$definition.Principal.UserId
                        if (-not $account) { $account = [string]$definition.Principal.GroupId }
                        [pscustomobject]@{ Name = [string]$task.Name; Account = $account }
                        break
                    }
                }
                catch { }
            }
        }
        catch { }
    }
}

function Get-ExlCollectorSid {
    <#
        The accounts that collect, as security identifiers, from four sources in this order: the account running this collection, the accounts of
        the last collecting runs of the database, the principal of every scheduled task that starts this package's Run-Collector.cmd, and
        Security.DataFolderAccounts. Known: at least one source named a collector (SYSTEM and administrators count: they need no entry). Sids: the
        accounts that need an entry (not SYSTEM, not an administrator, not the current elevated account). Unresolved: the names no source could resolve.
        The runs are read with the engine: when none is loaded yet, -CollectionEngine loads the smaller engine of a collection, otherwise the whole engine.
    #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Root, [switch]$Collecting, [Nullable[bool]]$Elevated, [switch]$CollectionEngine)
    if ($null -eq $Elevated) { $Elevated = Test-ExlElevated }
    $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $sids = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $known = $false
    $unresolved = [Collections.Generic.List[string]]::new()
    $needsEntry = { param([string]$Sid) $Sid -and $Sid -ne $script:SystemSid -and $Sid -ne $script:AdministratorsSid -and $Sid -notmatch '^S-1-5-21-\d+-\d+-\d+-(500|512|519)$' }
    if ($Collecting) {
        $known = $true
        if (-not $Elevated -and (& $needsEntry $self)) { [void]$sids.Add($self) }
    }
    try {
        $path = [string]$Settings.Storage.DatabasePath
        if (-not ('ExchangeLogReport.Store' -as [type])) { Initialize-ExlEngine -Root $Root -Collection:$CollectionEngine }
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            foreach ($account in @([ExchangeLogReport.Store]::RecentCollectorAccounts($path, 10))) {
                $known = $true
                # A computer account (SYSTEM of a scheduled task before the identifier was recorded) is SYSTEM.
                if ($account -match '\$$') { continue }
                $sid = ConvertTo-ExlSid $account
                if ($sid -and (& $needsEntry $sid)) { [void]$sids.Add($sid) }
            }
        }
    }
    catch { Write-ExlLog 'DEBUG' "Protection: the accounts of the last runs could not be read: $($_.Exception.Message)" }
    $taskNames = @(Get-ExlMember (Get-ExlMember (Get-ExlMember $Settings 'Health') 'Tasks') 'Names')
    if (-not $taskNames.Count) { $taskNames = @('Exchange Log Report - collect') }
    $collectorTasks = @(Read-ExlCollectorTask -Root $Root -Name $taskNames)
    # The whole scheduler is walked (over a second) only when no run and no named task says who collects.
    if (-not $collectorTasks.Count -and -not $known) { $collectorTasks = @(Read-ExlCollectorTask -Root $Root -Name $taskNames -Scan) }
    foreach ($task in $collectorTasks) {
        $known = $true
        $sid = if ($task.Account -imatch '^(SYSTEM|NT AUTHORITY\\SYSTEM|LocalSystem)$') { $script:SystemSid } else { ConvertTo-ExlSid $task.Account }
        if ($sid -and (& $needsEntry $sid)) { [void]$sids.Add($sid) }
    }
    foreach ($account in @((Get-ExlProtectionSetting -Settings $Settings).Accounts)) {
        if ([string]::IsNullOrWhiteSpace([string]$account)) { continue }
        $sid = ConvertTo-ExlSid ([string]$account)
        if ($sid) { if (& $needsEntry $sid) { [void]$sids.Add($sid) } }
        else { $unresolved.Add([string]$account) }
    }
    [pscustomobject]@{ Sids = @($sids | Sort-Object); Known = $known; Unresolved = $unresolved.ToArray() }
}

function New-ExlProtectedSecurity {
    <# The access control of a protected folder: no inheritance, Full control for the administrators and SYSTEM, Modify for the accounts that collect, all inherited by what the folder holds. #>
    param([string[]]$CollectorSid = @())
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
    $none = [Security.AccessControl.PropagationFlags]::None
    foreach ($sid in $script:AdministratorsSid, $script:SystemSid) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid), 'FullControl', $inherit, $none, 'Allow'))
    }
    foreach ($sid in @($CollectorSid | Where-Object { $_ -and $_ -ne $script:SystemSid -and $_ -ne $script:AdministratorsSid } | Sort-Object -Unique)) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid), 'Modify', $inherit, $none, 'Allow'))
    }
    return $acl
}

function Get-ExlProtectionSetting {
    <# The Security keys of the protection with their defaults (a settings object from an older load, or a test, may not carry them). #>
    param([Parameter(Mandatory)]$Settings)
    $security = Get-ExlMember $Settings 'Security'
    $read = {
        param([string]$Name, $Default)
        $value = Get-ExlMember $security $Name
        if ($null -eq $value) { return $Default }
        return $value
    }
    [pscustomobject]@{
        Mode = [string](& $read 'DataFolderProtection' 'Enforce'); NoticeDays = [int](& $read 'DataFolderNoticeDays' 7)
        Accounts = @(& $read 'DataFolderAccounts' @()); ProtectReports = [bool](& $read 'ProtectReports' $false)
    }
}

function New-ExlProtectedFolder {
    <#
        Creates a folder of the tool already protected (a new installation): no inheritance, the administrators and SYSTEM, the collector (the current
        account when it is neither) and the accounts of Security.DataFolderAccounts; with a mark file. A folder that exists is left as it is (the check
        of the next start announces what differs). Never fails the run: a folder that cannot be created protected is created as before.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][ValidateSet('data', 'logs')][string]$Kind, $Settings, [Nullable[bool]]$Elevated)
    if (Test-Path -LiteralPath $Path) { return $false }
    if ($null -eq $Elevated) { $Elevated = Test-ExlElevated }
    # Without a settings object (the lock) the choice of the last configuration loaded by this process counts.
    $setting = if ($Settings) { Get-ExlProtectionSetting -Settings $Settings } else { $script:ProtectionDefaults }
    if ($setting -and $setting.Mode -ieq 'Off') { return $false }
    try {
        $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $collectors = [Collections.Generic.List[string]]::new()
        if (-not $Elevated -and $self -ne $script:SystemSid) { $collectors.Add($self) }
        if ($setting) { foreach ($account in $setting.Accounts) { $sid = ConvertTo-ExlSid ([string]$account); if ($sid) { $collectors.Add($sid) } } }
        $parent = [IO.Path]::GetDirectoryName((Get-ExlNormalPath $Path))
        if ($parent) { [void][IO.Directory]::CreateDirectory($parent) }
        [void][IO.FileSystemAclExtensions]::CreateDirectory((New-ExlProtectedSecurity -CollectorSid $collectors.ToArray()), $Path)
        $mark = [ordered]@{ Tool = 'Exchange Log Report'; Purpose = $Kind; Created = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) }
        [IO.File]::WriteAllText((Join-Path $Path $script:FolderMarkName), ($mark | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        Write-ExlLog 'INFO' "Folder created with its access restricted to the administrators and SYSTEM: $Path"
        return $true
    }
    catch {
        Write-ExlLog 'DEBUG' "Protected folder $Path not created: $($_.Exception.Message)"
        try { [void][IO.Directory]::CreateDirectory($Path) } catch { }
        return $false
    }
}

function Save-ExlPermissionBackup {
    <# Writes the security descriptors (SDDL: security identifiers, no names) of a folder and of its files with an explicit entry before they are changed. Returns the path of the file. #>
    param([Parameter(Mandatory)][string]$LogFolder, [Parameter(Mandatory)][string]$Folder, [string[]]$File = @(), [Parameter(Mandatory)][datetime]$Now)
    [void][IO.Directory]::CreateDirectory($LogFolder)
    $name = 'permissions-before-{0}Z.txt' -f $Now.ToUniversalTime().ToString('yyyyMMdd-HHmm', [Globalization.CultureInfo]::InvariantCulture)
    $target = Join-Path $LogFolder $name
    $suffix = 1
    while (Test-Path -LiteralPath $target) { $suffix++; $target = Join-Path $LogFolder ('permissions-before-{0}Z-{1}.txt' -f $Now.ToUniversalTime().ToString('yyyyMMdd-HHmm', [Globalization.CultureInfo]::InvariantCulture), $suffix) }
    $sections = [Security.AccessControl.AccessControlSections]'Access,Owner,Group'
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('# Exchange Log Report: permissions before the correction of ' + $Now.ToUniversalTime().ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) + ' UTC (security identifiers only).')
    $lines.Add('# Put them back: .\Run-Collector.cmd -Mode Status -RestorePermissions "' + $target + '"')
    $lines.Add('Folder' + "`t" + $Folder + "`t" + [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($Folder), $sections).GetSecurityDescriptorSddlForm($sections))
    foreach ($f in $File) { $lines.Add('File' + "`t" + $f + "`t" + [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($f), $sections).GetSecurityDescriptorSddlForm($sections)) }
    [IO.File]::WriteAllLines($target, $lines, [Text.UTF8Encoding]::new($false))
    return $target
}

function Set-ExlFolderProtection {
    <#
        Sets a folder back to the rule. The previous descriptors are saved first; the access control becomes the one of New-ExlProtectedSecurity
        (windows propagates it to what the folder holds); the explicit entries of the files that had one are removed so that they inherit again; the owner
        becomes the administrators when it was another account. Needs an elevated run. Returns the saved file, the identifiers removed and what is left over.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Deviation, [string[]]$Keep = @(), [Parameter(Mandatory)][string]$LogFolder, [Parameter(Mandatory)][datetime]$Now)
    $keepSet = [Collections.Generic.HashSet[string]]::new([string[]]@($Keep), [StringComparer]::OrdinalIgnoreCase)
    $removed = @($Deviation.Widened | Where-Object { -not $keepSet.Contains($_.Sid) } | ForEach-Object Sid)
    $saved = Save-ExlPermissionBackup -LogFolder $LogFolder -Folder $Path -File @($Deviation.Files) -Now $Now
    $security = New-ExlProtectedSecurity -CollectorSid @($Keep)
    if ($Deviation.OwnerOutside) { $security.SetOwner([Security.Principal.SecurityIdentifier]::new($script:AdministratorsSid)) }
    [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($Path), $security)
    foreach ($file in @($Deviation.Files)) {
        try {
            $info = [IO.FileInfo]::new($file)
            $fileSecurity = [IO.FileSystemAclExtensions]::GetAccessControl($info)
            $fileSecurity.SetAccessRuleProtection($false, $false)
            foreach ($rule in @($fileSecurity.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]))) { [void]$fileSecurity.RemoveAccessRuleSpecific($rule) }
            [IO.FileSystemAclExtensions]::SetAccessControl($info, $fileSecurity)
        }
        catch { Write-ExlLog 'WARN' "Permissions of $file could not be reset: $($_.Exception.Message)" }
    }
    [pscustomobject]@{ Saved = $saved; Removed = $removed; InheritanceRemoved = [bool]$Deviation.Inherits }
}

function Restore-ExlFolderPermission {
    <# -RestorePermissions: puts the security descriptors of a file saved by a correction back, as they were. Needs an elevated run. Returns the number of paths restored. #>
    param([Parameter(Mandatory)][string]$File)
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw "The file of saved permissions does not exist: $File" }
    if (-not (Test-ExlElevated)) { throw 'Putting permissions back needs an elevated console: start this command from a PowerShell window run as administrator.' }
    $count = 0
    foreach ($line in [IO.File]::ReadAllLines($File)) {
        if ($line.StartsWith('#') -or -not $line.Trim()) { continue }
        $parts = $line -split "`t", 3
        if ($parts.Count -ne 3 -or $parts[0] -notin 'Folder', 'File') { throw "The line '$(ConvertTo-ExlSafeText $line)' is not a saved permission." }
        # The access control and the owner as they were; where the owner cannot be set back (this account may not give it), the access control alone is.
        foreach ($sections in 'Access,Owner,Group', 'Access') {
            $security = if ($parts[0] -eq 'Folder') { [Security.AccessControl.DirectorySecurity]::new() } else { [Security.AccessControl.FileSecurity]::new() }
            $security.SetSecurityDescriptorSddlForm($parts[2], [Security.AccessControl.AccessControlSections]$sections)
            try {
                if ($parts[0] -eq 'Folder') { [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($parts[1]), $security) }
                else { [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($parts[1]), $security) }
                break
            }
            catch [UnauthorizedAccessException] { if ($sections -eq 'Access') { throw } }
        }
        $count++
    }
    return $count
}

function Get-ExlAccountList {
    <# Accounts for a sentence: the name when Windows knows it, and the identifier. #>
    param([string[]]$Sid)
    return (@($Sid | ForEach-Object { Get-ExlAccountText $_ }) -join ', ')
}

function Get-ExlProtectionLabel {
    param([Parameter(Mandatory)][string]$Kind)
    switch ($Kind) { 'data' { 'Data folder' } 'logs' { 'Logs folder' } default { 'Report folder' } }
}

function Invoke-ExlDataFolderProtection {
    <#
        The protection of the data, logs and (warning only, unless Security.ProtectReports) reports folders at the start of a run. Returns the notes to
        show with the other start notes. Security.DataFolderProtection: Enforce (announce, then set back after Security.DataFolderNoticeDays), Warn (announce
        every run, never change), Off. Nothing is changed before the date of the notice, and only by an elevated run; a deviation that appears again later
        gets a new notice. Settings: Storage.DatabasePath, Logging.Path, Report.OutputPath, Report.FilePrefix, Security.*.
        -CollectionEngine: the run that follows compiles only the engine of a collection, so this check, when it has to load the engine, loads that one.
    #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Root, [switch]$Collecting, [Nullable[bool]]$Elevated, [datetime]$Now = [datetime]::UtcNow, [switch]$CollectionEngine)
    $setting = Get-ExlProtectionSetting -Settings $Settings
    if ($setting.Mode -ieq 'Off') { return }
    if ($null -eq $Elevated) { $Elevated = Test-ExlElevated }
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $dbPath = [string]$Settings.Storage.DatabasePath
    $dbLeaf = [IO.Path]::GetFileName($dbPath)
    # The names that belong to the tool in each kind of folder; anything else in a folder is not the tool's.
    $mark = '^' + [regex]::Escape($script:FolderMarkName) + '$'
    $stateName = '^' + [regex]::Escape($script:ProtectionStateName) + '$'
    $database = '^' + [regex]::Escape($dbLeaf) + '(-wal|-shm|-journal|\.lock)?$'
    $prefix = '^' + [regex]::Escape([string]$Settings.Report.FilePrefix)
    $own = @{
        data    = @($database, '^\.report-[0-9a-f]+\.tmp(-wal|-shm|-journal)?$', $mark, $stateName, '^tmp$')
        logs    = @('^ExchangeLogReport_\d{8}\.log$', '^permissions-before-.*\.txt$', $mark, $stateName)
        reports = @($prefix, $mark, $stateName, '^\.report-[0-9a-f]+\.tmp')
    }
    $folders = [Collections.Generic.List[object]]::new()
    $seenFolders = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in @(
            [pscustomobject]@{ Kind = 'data'; Path = [IO.Path]::GetDirectoryName((Get-ExlNormalPath $dbPath)) }
            [pscustomobject]@{ Kind = 'logs'; Path = [string]$Settings.Logging.Path }
            [pscustomobject]@{ Kind = 'reports'; Path = [string]$Settings.Report.OutputPath })) {
        if (-not $candidate.Path) { continue }
        $normal = Get-ExlNormalPath $candidate.Path
        if (-not (Test-Path -LiteralPath $normal -PathType Container)) { continue }
        if ($seenFolders.Add($normal)) { $folders.Add([pscustomobject]@{ Kind = $candidate.Kind; Path = $normal }) }
    }
    if (-not $folders.Count) { return }
    $collector = $null
    $logFolder = [string]$Settings.Logging.Path
    # The shares of this computer are read once for all the folders, and so are the accounts known without looking: the ones the operator listed,
    # and the account running this collection when it is not elevated.
    $shareList = @(Get-ExlShareList)
    $knownSids = [Collections.Generic.List[string]]::new()
    foreach ($account in $setting.Accounts) { $listed = ConvertTo-ExlSid ([string]$account); if ($listed) { $knownSids.Add($listed) } }
    if ($Collecting -and -not $Elevated) { $knownSids.Add([Security.Principal.WindowsIdentity]::GetCurrent().User.Value) }
    foreach ($folder in $folders) {
        $label = Get-ExlProtectionLabel $folder.Kind
        $enforce = $setting.Mode -ieq 'Enforce' -and ($folder.Kind -ne 'reports' -or $setting.ProtectReports)
        try {
            # The accounts that are known without looking: the ones the operator listed, and the account running this collection when it is not elevated.
            $allowed = [Collections.Generic.List[string]]::new($knownSids)
            $unknownKept = @()
            $deviation = Get-ExlFolderDeviation -Path $folder.Path -Allowed $allowed.ToArray() -ShareList $shareList
            # The accounts that collect are looked for only when a folder differs from the rule: a folder that follows it costs one read of its permissions.
            if ($deviation.Any -and -not $collector) {
                $collector = Get-ExlCollectorSid -Settings $Settings -Root $Root -Collecting:$Collecting -Elevated $Elevated -CollectionEngine:$CollectionEngine
                foreach ($name in $collector.Unresolved) { "Data folder: Security.DataFolderAccounts lists '$(ConvertTo-ExlSafeText $name)', which Windows does not know: it is ignored." }
            }
            if ($collector) {
                $allowed.AddRange([string[]]@($collector.Sids))
                $deviation = Get-ExlFolderDeviation -Path $folder.Path -Allowed $allowed.ToArray() -ShareList $shareList
            }
            # Nobody is known to collect: an entry that can change the folder may be the collector and is kept, named in the notice.
            if ($collector -and -not $collector.Known) {
                $unknownKept = @($deviation.Widened | Where-Object { $_.CanWrite -and $_.Sid -notmatch $script:BroadSidPattern } | ForEach-Object Sid)
                if ($unknownKept.Count) {
                    $allowed.AddRange([string[]]$unknownKept)
                    $deviation = Get-ExlFolderDeviation -Path $folder.Path -Allowed $allowed.ToArray() -ShareList $shareList
                }
            }
        }
        catch { Write-ExlLog 'DEBUG' "Permissions of $($folder.Path) not readable: $($_.Exception.Message)"; continue }
        $state = Read-ExlProtectionState -Path $folder.Path
        $pending = if ($state -and $state.PSObject.Properties['Pending']) { $state.Pending } else { $null }
        if ($unknownKept.Count) {
            "$label`: $($folder.Path): no account is known to collect with this package (no run recorded, no scheduled task found), so the accounts that can change the folder are kept: $(Get-ExlAccountList $unknownKept). Run -Mode Collect once as the collecting account, or list it in Security.DataFolderAccounts."
        }
        if (-not $deviation.Any) {
            if ($pending) {
                $state.PSObject.Properties.Remove('Pending')
                [void](Write-ExlProtectionState -Path $folder.Path -State $state)
            }
            continue
        }
        $problem = Get-ExlOwnFolderProblem -Path $folder.Path -Own $own[$folder.Kind]
        $what = [Collections.Generic.List[string]]::new()
        $readers = @($deviation.Widened | Where-Object { -not $_.CanWrite } | ForEach-Object Sid)
        $writers = @($deviation.Widened | Where-Object CanWrite | ForEach-Object Sid)
        if ($readers.Count) { $what.Add("can be read by $(Get-ExlAccountList $readers)") }
        if ($writers.Count) { $what.Add("can be changed by $(Get-ExlAccountList $writers)") }
        if ($deviation.Inherits) { $what.Add('inherits the permissions of its parent folder') }
        if ($deviation.OwnerOutside) { $what.Add("is owned by $(Get-ExlAccountText $deviation.Owner)") }
        if ($deviation.Files.Count) { $what.Add("holds $($deviation.Files.Count) file(s) with permissions of their own for other accounts") }
        $shared = @($deviation.Shares | ForEach-Object { "\\$([Environment]::MachineName)\$($_.Name) (share path $($_.Path))" })
        $text = "$label`: $($folder.Path) " + ($what -join ', ') + $(if ($shared.Count) { $(if ($what.Count) { ', and it is shared as ' } else { 'is shared as ' }) + ($shared -join ', ') } else { '' }) + '.'
        $sidsText = (@($deviation.Widened | ForEach-Object Sid) -join ', ')
        if ($problem) {
            Write-ExlEvent 2004 Warning ("{0}: {1} differs from the rule (security identifiers: {2}) and is not changed: it is {3}." -f $label, $folder.Path, $(if ($sidsText) { $sidsText } else { 'none' }), $problem)
            $why = if ($problem -like '*other files*') { "also holds files that are not this tool's" } else { "is $problem" }
            "$label`: $($folder.Path) ${why}: its permissions are not changed. Move it to its own folder ($(if ($folder.Kind -eq 'data') { 'Storage.DatabasePath' } elseif ($folder.Kind -eq 'logs') { 'Logging.Path' } else { 'Report.OutputPath' })) and restrict it to Administrators and SYSTEM."
            continue
        }
        if (-not $enforce) {
            Write-ExlEvent 2004 Warning ("{0}: {1} differs from the rule (security identifiers: {2}; shares: {3}); nothing is changed." -f $label, $folder.Path, $(if ($sidsText) { $sidsText } else { 'none' }), $(if ($deviation.Shares.Count) { (@($deviation.Shares | ForEach-Object Name) -join ', ') } else { 'none' }))
            $text + $(if ($folder.Kind -eq 'reports' -and $setting.Mode -ieq 'Enforce') { ' Nothing is changed: the reports folder is changed only with Security.ProtectReports = $true (a report must stay readable by the browser of its reader). Guide 5.2.' } else { " Nothing is changed (Security.DataFolderProtection = 'Warn'). Guide 5.2." })
            continue
        }
        if (-not $pending -or [string]$pending.Signature -ne $deviation.Signature) {
            $pending = [pscustomobject]@{ Signature = $deviation.Signature; FirstSeen = (ConvertTo-ExlEpoch $Now); CorrectAfter = (ConvertTo-ExlEpoch $Now.AddDays($setting.NoticeDays)) }
            $stateOut = if ($state) { $state } else { [pscustomobject]@{} }
            $stateOut | Add-Member -NotePropertyName Pending -NotePropertyValue $pending -Force
            [void](Write-ExlProtectionState -Path $folder.Path -State $stateOut)
            Write-ExlEvent 2004 Warning ("{0}: {1} differs from the rule (security identifiers: {2}; shares: {3}); the permissions are set back after {4}." -f $label, $folder.Path, $(if ($sidsText) { $sidsText } else { 'none' }),
                $(if ($deviation.Shares.Count) { (@($deviation.Shares | ForEach-Object Name) -join ', ') } else { 'none' }), (ConvertFrom-ExlEpoch $pending.CorrectAfter).ToString('yyyy-MM-dd', $invariant))
        }
        $correctAfter = ConvertFrom-ExlEpoch $pending.CorrectAfter
        if ($Now -lt $correctAfter) {
            $text + " From $($correctAfter.ToString('yyyy-MM-dd', $invariant)) this tool sets its permissions back to Administrators and SYSTEM only. Nothing was changed today. To keep an account: Security.DataFolderAccounts. To keep the permissions as they are: Security.DataFolderProtection = 'Warn'. Guide 5.2."
            continue
        }
        if (-not $Elevated) {
            $text + " This run cannot set them back (it is not elevated). Run -Mode Status once from an elevated console."
            continue
        }
        try {
            $done = Set-ExlFolderProtection -Path $folder.Path -Deviation $deviation -Keep $allowed.ToArray() -LogFolder $logFolder -Now $Now
        }
        catch {
            Write-ExlLog 'ERROR' "Permissions of $($folder.Path) could not be set back: $($_.Exception.Message)"
            "$label`: the permissions of $($folder.Path) could not be set back ($(ConvertTo-ExlSafeText $_.Exception.Message)). Nothing was changed that could not be restored."
            continue
        }
        $stateOut = if ($state) { $state } else { [pscustomobject]@{} }
        if ($stateOut.PSObject.Properties['Pending']) { $stateOut.PSObject.Properties.Remove('Pending') }
        $stateOut | Add-Member -NotePropertyName LastCorrection -NotePropertyValue ([pscustomobject]@{ When = (ConvertTo-ExlEpoch $Now); SavedAs = [IO.Path]::GetFileName($done.Saved); Removed = @($done.Removed) }) -Force
        [void](Write-ExlProtectionState -Path $folder.Path -State $stateOut)
        Write-ExlEvent 3004 Warning ("{0}: the permissions of {1} were set back to Administrators and SYSTEM only. Removed: {2}{3}. Saved as {4}." -f $label, $folder.Path, $(if ($done.Removed.Count) { $done.Removed -join ', ' } else { 'none' }),
            $(if ($done.InheritanceRemoved) { ', inheritance from the parent folder' } else { '' }), [IO.Path]::GetFileName($done.Saved)) -Always
        $shareNote = if ($deviation.Shares.Count) {
            ' ' + (@($deviation.Shares | ForEach-Object { "The share \\$([Environment]::MachineName)\$($_.Name) still exists: this tool does not remove shares. Accounts that are not administrators can no longer read the folder through it. To remove it: Remove-SmbShare -Name '$($_.Name)'." }) -join ' ')
        } else { '' }
        "$label`: the permissions of $($folder.Path) were set back to Administrators and SYSTEM only. Removed: $(if ($done.Removed.Count) { Get-ExlAccountList $done.Removed } else { 'no account' })$(if ($done.InheritanceRemoved) { ', and the inheritance from the parent folder' } else { '' }). The previous permissions are saved in $([IO.Path]::GetFileName($done.Saved)) in the logs folder (put them back with -Mode Status -RestorePermissions <file>).$shareNote"
    }
}

function New-ExlProtectionSettings {
    <#
        The settings the protection and the portal need, from the raw data of the configuration file: the portal does not load the whole configuration.
        A value that is not valid takes its default (the full load of the other modes refuses it with a message).
    #>
    param([Parameter(Mandatory)][hashtable]$Data, [Parameter(Mandatory)][string]$DatabasePath, [Parameter(Mandatory)][string]$Root)
    $section = { param([string]$Name) if ($Data.ContainsKey($Name) -and $Data[$Name] -is [hashtable]) { $Data[$Name] } else { @{} } }
    $sec = & $section 'Security'; $log = & $section 'Logging'; $rep = & $section 'Report'
    $choice = { param([string]$Key, [string[]]$Allowed) $hit = @($Allowed | Where-Object { $sec.ContainsKey($Key) -and $_ -ieq [string]$sec[$Key] }); if ($hit.Count -eq 1) { $hit[0] } else { $Allowed[0] } }
    $days = 7
    if ($sec.ContainsKey('DataFolderNoticeDays') -and [int]::TryParse([string]$sec['DataFolderNoticeDays'], [ref]$days) -and $days -ge 0 -and $days -le 90) { } else { $days = 7 }
    $logPath = if ($log.ContainsKey('Path') -and $log['Path']) { [string]$log['Path'] } else { '.\logs' }
    $reportPath = if ($rep.ContainsKey('OutputPath') -and $rep['OutputPath']) { [string]$rep['OutputPath'] } else { '.\reports' }
    $prefix = if ($rep.ContainsKey('FilePrefix') -and $rep['FilePrefix']) { [string]$rep['FilePrefix'] } else { 'ExchangeLogs' }
    [pscustomobject]@{
        ConfigPath = $null
        Security   = [ordered]@{
            DataFolderProtection = & $choice 'DataFolderProtection' @('Enforce', 'Warn', 'Off'); DataFolderNoticeDays = $days
            DataFolderAccounts   = [string[]]@(@($(if ($sec.ContainsKey('DataFolderAccounts')) { $sec['DataFolderAccounts'] })) | Where-Object { $_ -is [string] -and $_.Trim() })
            ProtectReports       = ($sec.ContainsKey('ProtectReports') -and $sec['ProtectReports'] -eq $true)
            PortalBrowser        = & $choice 'PortalBrowser' @('Unelevated', 'AsIs')
            IntegrityLedger      = (-not $sec.ContainsKey('IntegrityLedger') -or $sec['IntegrityLedger'] -ne $false); IntegrityKeyScope = & $choice 'IntegrityKeyScope' @('Computer', 'User')
        }
        Storage    = [pscustomobject]@{ DatabasePath = $DatabasePath }
        Logging    = [pscustomobject]@{ Path = Resolve-ExlPath $logPath $Root }
        Report     = [pscustomobject]@{ OutputPath = Resolve-ExlPath $reportPath $Root; FilePrefix = $prefix }
    }
}

function Get-ExlProtectionStatus {
    <# The lines of -Mode Status about the protection: a correction announced and not made yet, or made in the last 30 days. #>
    param([Parameter(Mandatory)]$Settings, [datetime]$Now = [datetime]::UtcNow)
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $setting = Get-ExlProtectionSetting -Settings $Settings
    if ($setting.Mode -ieq 'Off') { 'Data folder protection: off (Security.DataFolderProtection = ''Off'').'; return }
    foreach ($candidate in @(
            [pscustomobject]@{ Kind = 'data'; Path = [IO.Path]::GetDirectoryName((Get-ExlNormalPath ([string]$Settings.Storage.DatabasePath))) }
            [pscustomobject]@{ Kind = 'logs'; Path = [string]$Settings.Logging.Path })) {
        if (-not $candidate.Path -or -not (Test-Path -LiteralPath $candidate.Path -PathType Container)) { continue }
        $state = Read-ExlProtectionState -Path $candidate.Path
        $label = Get-ExlProtectionLabel $candidate.Kind
        if ($state -and $state.PSObject.Properties['Pending']) {
            "$label`: the permissions of $($candidate.Path) differ from the rule; they are set back on $((ConvertFrom-ExlEpoch $state.Pending.CorrectAfter).ToString('yyyy-MM-dd', $invariant)) unless Security.DataFolderAccounts or Security.DataFolderProtection says otherwise."
        }
        if ($state -and $state.PSObject.Properties['LastCorrection']) {
            $when = ConvertFrom-ExlEpoch $state.LastCorrection.When
            if ($Now - $when -lt [TimeSpan]::FromDays($script:ProtectionAckDays)) {
                "$label`: the permissions of $($candidate.Path) were set back on $($when.ToString('yyyy-MM-dd', $invariant)) (saved in $($state.LastCorrection.SavedAs) in the logs folder)."
            }
        }
    }
}

#endregion

function Resolve-ExlPath {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Root)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if ([IO.Path]::IsPathRooted($expanded)) { return [IO.Path]::GetFullPath($expanded) }
    return [IO.Path]::GetFullPath((Join-Path $Root $expanded))
}

function Get-ExlTimeZone {
    <# Accepts an IANA name (Europe/Paris) or a Windows name (Romance Standard Time). #>
    param([Parameter(Mandatory)][string]$Id)
    try { return [TimeZoneInfo]::FindSystemTimeZoneById($Id) } catch [TimeZoneNotFoundException] { }
    # Windows without ICU uses native registry IDs; the delivered default must not depend on IANA conversion.
    if ($IsWindows -and $Id -ieq 'Europe/Paris') { return [TimeZoneInfo]::FindSystemTimeZoneById('Romance Standard Time') }
    $windowsId = $null
    if ([TimeZoneInfo]::TryConvertIanaIdToWindowsId($Id, [ref]$windowsId)) { return [TimeZoneInfo]::FindSystemTimeZoneById($windowsId) }
    throw "Unknown time zone '$Id' (Report.TimeZone). On Windows without IANA support, use a Windows ID such as 'Romance Standard Time' (Paris); otherwise an IANA ID such as 'Europe/Paris'."
}

function Get-ExlServerNameProblem {
    <# Why a configured server name is not a plain host name (it is used in \\<name>\c$\ paths and for remote PowerShell); $null when it is one. #>
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -match '^\s*\[?[0-9a-fA-F:.]*:[0-9a-fA-F:.]*\]?\s*$' -or $Name -match '^\s*\d{1,3}(\.\d{1,3}){3}\s*$') { return 'is an IP address' }
    if ($Name -match '[\\/:]') { return 'contains a slash, a backslash or a colon (a path, a UNC name or an address with a port)' }
    if ($Name -notmatch '^[A-Za-z0-9_]([A-Za-z0-9_.-]{0,253}[A-Za-z0-9_])?$') { return 'is not a host name (letters, digits, hyphen and dots, 255 characters at most)' }
    return $null
}

function Import-ExlConfiguration {
    <#
    .SYNOPSIS
        Reads the configuration file, checks every value and returns it with absolute paths.
        All problems are reported together so that they can be fixed in one go.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [string]$Root = $script:ToolRoot)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Configuration file not found: $Path" }
    try { $config = Import-PowerShellDataFile -LiteralPath $Path }
    catch { throw "The configuration file is not valid PowerShell data ($Path): $($_.Exception.Message)" }

    $errors = [Collections.Generic.List[string]]::new()
    $warnings = [Collections.Generic.List[string]]::new()
    foreach ($section in 'Sources', 'Noise', 'Collection', 'Storage', 'Report', 'Logging') {
        if (-not $config.ContainsKey($section) -or $config[$section] -isnot [hashtable]) { $errors.Add("Section '$section' is missing.") }
    }
    if (-not $config.ContainsKey('Servers') -or @($config.Servers).Count -eq 0) { $errors.Add("Section 'Servers' must list at least one Exchange server.") }
    if ($errors.Count) { throw ("Invalid configuration ($Path):`n - " + ($errors -join "`n - ")) }

    function Get-Value([hashtable]$Section, [string]$SectionName, [string]$Key, $Default, [switch]$Required) {
        if ($Section.ContainsKey($Key) -and $null -ne $Section[$Key] -and "$($Section[$Key])" -ne '') { return $Section[$Key] }
        if ($Required) { $errors.Add("$SectionName.$Key is required.") }
        return $Default
    }
    function Test-Int($Value, [string]$Name, [long]$Min, [long]$Max) {
        $n = 0L
        if (-not [long]::TryParse("$Value", [ref]$n) -or $n -lt $Min -or $n -gt $Max) { $errors.Add("$Name must be a whole number between $Min and $Max (current value: '$Value').") }
        return [int]$n
    }
    function Test-Bool($Value, [string]$Name) {
        if ($Value -isnot [bool]) { $errors.Add("$Name must be `$true or `$false (current value: '$Value').") ; return $false }
        return $Value
    }
    function Test-Choice($Value, [string]$Name, [string[]]$Allowed) {
        $match = @($Allowed | Where-Object { $_ -ieq "$Value" })
        if ($match.Count -ne 1) { $errors.Add("$Name must be one of: $($Allowed -join ', ') (current value: '$Value')."); return $Allowed[0] }
        return [string]$match[0]
    }
    function Get-Block([hashtable]$Section, [string]$SectionName, [string]$Key, [string[]]$Allowed) {
        $block = @{}
        if ($Section.ContainsKey($Key) -and $null -ne $Section[$Key]) {
            if ($Section[$Key] -isnot [hashtable]) { $errors.Add("$SectionName.$Key must be a @{ } block."); return $block }
            $block = $Section[$Key]
            foreach ($k in $block.Keys) { if ($k -notin $Allowed) { $errors.Add("$SectionName.$Key.$k is not a known setting. Allowed: $($Allowed -join ', ').") } }
        }
        return $block
    }
    function Test-Patterns($Value, [string]$Name) {
        $list = @($Value | Where-Object { $_ })
        foreach ($p in $list) { try { [void][regex]::new($p) } catch { $errors.Add("$Name contains an invalid regular expression: '$p'.") } }
        return [string[]]$list
    }
    function Test-Domains($Value, [string]$Name) {
        $list = @($Value | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        foreach ($d in $list) { if ($d -notmatch '^@?[^\s@;,<>"'']+$' -or $d.TrimStart('@').StartsWith('.') -or $d.EndsWith('.')) { $errors.Add("$Name must list domain names such as 'contoso.com' (current value: '$d').") } }
        return [string[]]$list
    }

    # ---- servers (paths are resolved once the sources are known) ----------------------------------
    $blocks = [Collections.Generic.List[hashtable]]::new()
    $index = 0
    $allowed = @('Name', 'Role') + $script:ServerRootKeys + $script:ServerPathKeys
    foreach ($s in @($config.Servers)) {
        $index++
        if ($s -isnot [hashtable]) { $errors.Add("Servers[$index] must be a @{ } block."); continue }
        if (-not [string]$s['Name']) { $errors.Add("Servers[$index].Name is required."); continue }
        foreach ($key in $s.Keys) { if ($key -notin $allowed) { $errors.Add("Servers[$index].$key is not a known setting. Allowed: $($allowed -join ', ').") } }
        $nameProblem = Get-ExlServerNameProblem ([string]$s['Name'])
        if ($nameProblem) { $warnings.Add("Servers[$index].Name '$($s['Name'])' $nameProblem. Check it: the logs are read from this name and the tool connects to it.") }
        if ($s.ContainsKey('Role') -and [string]$s['Role'] -notin $script:ServerRoles) { $errors.Add("Servers[$index].Role must be $($script:ServerRoles -join ' or ') (current value: '$($s['Role'])').") }
        $blocks.Add($s)
    }
    $duplicates = @($blocks | ForEach-Object { ([string]$_['Name']).ToUpperInvariant() } | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
    foreach ($d in $duplicates) { $errors.Add("Server '$d' is listed more than once.") }
    $pathsFile = Join-Path (Split-Path ([IO.Path]::GetFullPath($Path)) -Parent) $script:PathsFileName
    $discovery = $null
    if (Test-Path -LiteralPath $pathsFile -PathType Leaf) {
        try { $discovery = Import-PowerShellDataFile -LiteralPath $pathsFile }
        catch { $errors.Add("The paths file written by -Mode Discover is not valid ($pathsFile): $($_.Exception.Message). Run -Mode Discover again.") }
    }

    $src = $config.Sources; $n = $config.Noise; $c = $config.Collection; $st = $config.Storage; $r = $config.Report; $l = $config.Logging
    $mailStats = Get-Block $r 'Report' 'MailStatistics' @('Enabled', 'TopDomains', 'MinDomainMessages', 'MaxDomains', 'TopAddresses')
    $anonymise = Get-Block $r 'Report' 'Anonymise' @('KeyFile', 'ExternalDomains', 'KeyMode', 'Ipv4Bits', 'Ipv6Bits')
    $settings = [ordered]@{
        ConfigPath = [IO.Path]::GetFullPath($Path)
        PathsFile  = $pathsFile
        Discovery  = if ($discovery) { [pscustomobject]@{ When = [string]$discovery['Discovered']; By = [string]$discovery['By']; Via = [string]$discovery['Via']; Collector = [string]$discovery['Collector'] } } else { $null }
        Servers    = @()
        Sources    = [ordered]@{
            HttpProxy       = Test-Bool (Get-Value $src 'Sources' 'HttpProxy' $true) 'Sources.HttpProxy'
            IisFrontEnd     = Test-Bool (Get-Value $src 'Sources' 'IisFrontEnd' $true) 'Sources.IisFrontEnd'
            SmtpReceive     = Test-Bool (Get-Value $src 'Sources' 'SmtpReceive' $true) 'Sources.SmtpReceive'
            SmtpSend        = Test-Bool (Get-Value $src 'Sources' 'SmtpSend' $true) 'Sources.SmtpSend'
            MessageTracking = Test-Bool (Get-Value $src 'Sources' 'MessageTracking' $true) 'Sources.MessageTracking'
            TransportRoles  = [string[]]@(Get-Value $src 'Sources' 'TransportRoles' @('FrontEnd', 'Hub', 'Mailbox'))
            IisSite         = [string](Get-Value $src 'Sources' 'IisSite' 'W3SVC1')
            MapiBackEnd     = Test-Bool (Get-Value $src 'Sources' 'MapiBackEnd' $true) 'Sources.MapiBackEnd'
            EasBackEnd      = Test-Bool (Get-Value $src 'Sources' 'EasBackEnd' $true) 'Sources.EasBackEnd'
            IisBackEndSite  = [string](Get-Value $src 'Sources' 'IisBackEndSite' 'W3SVC2')
            PopImap         = Test-Bool (Get-Value $src 'Sources' 'PopImap' $false) 'Sources.PopImap'
            QueueLog        = Test-Bool (Get-Value $src 'Sources' 'QueueLog' $true) 'Sources.QueueLog'
            ConnectivityLog = Test-Bool (Get-Value $src 'Sources' 'ConnectivityLog' $true) 'Sources.ConnectivityLog'
            PerformanceLog  = Test-Bool (Get-Value $src 'Sources' 'PerformanceLog' $false) 'Sources.PerformanceLog'
            EwsBackEnd      = Test-Choice (Get-Value $src 'Sources' 'EwsBackEnd' 'Auto') 'Sources.EwsBackEnd' @('Auto', 'Never')
        }
        Noise      = [ordered]@{
            SystemUserPatterns     = Test-Patterns (Get-Value $n 'Noise' 'SystemUserPatterns' @()) 'Noise.SystemUserPatterns'
            ProbeUserAgentPatterns = Test-Patterns (Get-Value $n 'Noise' 'ProbeUserAgentPatterns' @()) 'Noise.ProbeUserAgentPatterns'
            ProbeUrlPatterns       = Test-Patterns (Get-Value $n 'Noise' 'ProbeUrlPatterns' @()) 'Noise.ProbeUrlPatterns'
            ProbeSenderPatterns    = Test-Patterns (Get-Value $n 'Noise' 'ProbeSenderPatterns' @()) 'Noise.ProbeSenderPatterns'
            ExcludedClientIps      = [string[]]@(Get-Value $n 'Noise' 'ExcludedClientIps' @() | Where-Object { $_ })
            IgnoredTrackingEvents  = [string[]]@(Get-Value $n 'Noise' 'IgnoredTrackingEvents' @() | Where-Object { $_ })
        }
        Collection = [ordered]@{
            BackfillDays           = Test-Int (Get-Value $c 'Collection' 'BackfillDays' 14) 'Collection.BackfillDays' 1 365
            RecoveryWindowMinutes  = Test-Int (Get-Value $c 'Collection' 'RecoveryWindowMinutes' 30) 'Collection.RecoveryWindowMinutes' 1 1440
            SmtpSessionIdleMinutes = Test-Int (Get-Value $c 'Collection' 'SmtpSessionIdleMinutes' 10) 'Collection.SmtpSessionIdleMinutes' 1 120
            FullDetailUsers        = [string[]]@(Get-Value $c 'Collection' 'FullDetailUsers' @() | Where-Object { $_ })
            StoreAllRequests       = Test-Bool (Get-Value $c 'Collection' 'StoreAllRequests' $false) 'Collection.StoreAllRequests'
            SessionIdleMinutes     = Test-Int (Get-Value $c 'Collection' 'SessionIdleMinutes' 30) 'Collection.SessionIdleMinutes' 1 720
            SlowRequestMs          = Test-Int (Get-Value $c 'Collection' 'SlowRequestMs' 5000) 'Collection.SlowRequestMs' 0 3600000
            LongRunningPatterns    = Test-Patterns (Get-Value $c 'Collection' 'LongRunningPatterns' $script:DefaultLongRunningPatterns) 'Collection.LongRunningPatterns'
            SessionDetailRequests  = Test-Int (Get-Value $c 'Collection' 'SessionDetailRequests' 40) 'Collection.SessionDetailRequests' 0 100000
            MaxSessionSteps        = Test-Int (Get-Value $c 'Collection' 'MaxSessionSteps' 80) 'Collection.MaxSessionSteps' 10 100000
            StaleSourceHours       = Test-Int (Get-Value $c 'Collection' 'StaleSourceHours' 24) 'Collection.StaleSourceHours' 0 8760
            Parallelism            = Test-Int (Get-Value $c 'Collection' 'Parallelism' 0) 'Collection.Parallelism' 0 64
            MaxFilesPerServer      = Test-Int (Get-Value $c 'Collection' 'MaxFilesPerServer' 4) 'Collection.MaxFilesPerServer' 0 64
            DeferRollups           = Test-Choice (Get-Value $c 'Collection' 'DeferRollups' 'Never') 'Collection.DeferRollups' @('Auto', 'Never', 'Always')
            ResolveSids            = Test-Bool (Get-Value $c 'Collection' 'ResolveSids' $true) 'Collection.ResolveSids'
            IdentityMapFile        = ([string](Get-Value $c 'Collection' 'IdentityMapFile' '')).Trim()
            EvidenceRescanMBPerRun = Test-Int (Get-Value $c 'Collection' 'EvidenceRescanMBPerRun' 2048) 'Collection.EvidenceRescanMBPerRun' 1 1048576
            InternalDomains        = Test-Domains (Get-Value $c 'Collection' 'InternalDomains' @()) 'Collection.InternalDomains'
            InternalConnectors     = Test-Patterns (Get-Value $c 'Collection' 'InternalConnectors' @()) 'Collection.InternalConnectors'
            SmtpConnectionCounts   = Test-Bool (Get-Value $c 'Collection' 'SmtpConnectionCounts' $true) 'Collection.SmtpConnectionCounts'
            TlsDetail              = Test-Bool (Get-Value $c 'Collection' 'TlsDetail' $true) 'Collection.TlsDetail'
            TrackingCustomData     = Test-Bool (Get-Value $c 'Collection' 'TrackingCustomData' $true) 'Collection.TrackingCustomData'
            EwsEvidenceMBPerRun    = Test-Int (Get-Value $c 'Collection' 'EwsEvidenceMBPerRun' 512) 'Collection.EwsEvidenceMBPerRun' 1 1048576
            MessageExpiryHours     = Test-Int (Get-Value $c 'Collection' 'MessageExpiryHours' 48) 'Collection.MessageExpiryHours' 1 8760
            DiscoverMaxAgeDays     = Test-Int (Get-Value $c 'Collection' 'DiscoverMaxAgeDays' 30) 'Collection.DiscoverMaxAgeDays' 1 3650
            IdentityMap            = $null
        }
        Storage    = [ordered]@{
            DatabasePath        = Resolve-ExlPath ([string](Get-Value $st 'Storage' 'DatabasePath' '.\data\ExchangeLogReport.sqlite')) $Root
            RetentionDays       = Test-Int (Get-Value $st 'Storage' 'RetentionDays' 60) 'Storage.RetentionDays' 1 3650
            DetailRetentionDays = Test-Int (Get-Value $st 'Storage' 'DetailRetentionDays' 14) 'Storage.DetailRetentionDays' 1 3650
            QueueDetailRetentionDays = Test-Int (Get-Value $st 'Storage' 'QueueDetailRetentionDays' 35) 'Storage.QueueDetailRetentionDays' 1 3650
            QueueRetentionDays  = Test-Int (Get-Value $st 'Storage' 'QueueRetentionDays' 400) 'Storage.QueueRetentionDays' 1 3650
            MinFreeSpaceMB      = Test-Int (Get-Value $st 'Storage' 'MinFreeSpaceMB' 1024) 'Storage.MinFreeSpaceMB' 0 104857600
            FreeSpaceAction     = Test-Choice (Get-Value $st 'Storage' 'FreeSpaceAction' 'Warn') 'Storage.FreeSpaceAction' @('Warn', 'Stop', 'Off')
            TempFolder          = ([string](Get-Value $st 'Storage' 'TempFolder' '')).Trim()
        }
        Report     = [ordered]@{
            DefaultRange          = [string](Get-Value $r 'Report' 'DefaultRange' 'Last7Days')
            DefaultType           = [string](Get-Value $r 'Report' 'DefaultType' 'Usage')
            TimeZone              = [string](Get-Value $r 'Report' 'TimeZone' 'Romance Standard Time')
            OutputPath            = Resolve-ExlPath ([string](Get-Value $r 'Report' 'OutputPath' '.\reports')) $Root
            FilePrefix            = [string](Get-Value $r 'Report' 'FilePrefix' 'ExchangeLogs')
            Formats               = [string[]]@(Get-Value $r 'Report' 'Formats' @('Csv', 'Html'))
            IncludeRoutingDetails = Test-Bool (Get-Value $r 'Report' 'IncludeRoutingDetails' $true) 'Report.IncludeRoutingDetails'
            IncludeSessionDetails = Test-Bool (Get-Value $r 'Report' 'IncludeSessionDetails' $true) 'Report.IncludeSessionDetails'
            CsvDelimiter          = [string](Get-Value $r 'Report' 'CsvDelimiter' ';')
            HtmlLayout            = Test-Choice (Get-Value $r 'Report' 'HtmlLayout' 'Auto') 'Report.HtmlLayout' @('Auto', 'SingleFile', 'Folder')
            SingleFileMaxMB       = Test-Int (Get-Value $r 'Report' 'SingleFileMaxMB' 200) 'Report.SingleFileMaxMB' 1 4096
            MaxHtmlRows           = Test-Int (Get-Value $r 'Report' 'MaxHtmlRows' 0) 'Report.MaxHtmlRows' 0 2000000
            ScratchFolder         = ([string](Get-Value $r 'Report' 'ScratchFolder' '')).Trim()
            MemoryBudgetMB        = Test-Int (Get-Value $r 'Report' 'MemoryBudgetMB' 512) 'Report.MemoryBudgetMB' 64 16384
            Parallelism           = Test-Int (Get-Value $r 'Report' 'Parallelism' 0) 'Report.Parallelism' 0 16
            RetentionDays         = Test-Int (Get-Value $r 'Report' 'RetentionDays' 0) 'Report.RetentionDays' 0 36500
            MaxDataAgeMinutes     = Test-Int (Get-Value $r 'Report' 'MaxDataAgeMinutes' 90) 'Report.MaxDataAgeMinutes' 0 525600
            Title                 = [string](Get-Value $r 'Report' 'Title' $script:DefaultReportTitle)
            TemplatePath          = Join-Path $Root 'templates\Report.template.html'
            Devices               = Test-Bool (Get-Value $r 'Report' 'Devices' $true) 'Report.Devices'
            Queues                = Test-Bool (Get-Value $r 'Report' 'Queues' $true) 'Report.Queues'
            Summary               = Test-Bool (Get-Value $r 'Report' 'Summary' $true) 'Report.Summary'
            HowToRead             = Test-Choice (Get-Value $r 'Report' 'HowToRead' 'FirstVisit') 'Report.HowToRead' @('FirstVisit', 'Closed', 'Off')
            MailStatistics        = [ordered]@{
                Enabled           = Test-Bool (Get-Value $mailStats 'Report.MailStatistics' 'Enabled' $true) 'Report.MailStatistics.Enabled'
                TopDomains        = Test-Int (Get-Value $mailStats 'Report.MailStatistics' 'TopDomains' 20) 'Report.MailStatistics.TopDomains' 1 1000
                MinDomainMessages = Test-Int (Get-Value $mailStats 'Report.MailStatistics' 'MinDomainMessages' 5) 'Report.MailStatistics.MinDomainMessages' 1 1000000
                MaxDomains        = Test-Int (Get-Value $mailStats 'Report.MailStatistics' 'MaxDomains' 50000) 'Report.MailStatistics.MaxDomains' 100 1000000
                TopAddresses      = Test-Bool (Get-Value $mailStats 'Report.MailStatistics' 'TopAddresses' $false) 'Report.MailStatistics.TopAddresses'
            }
            Anonymise             = [ordered]@{
                KeyFile           = Resolve-ExlPath ([string](Get-Value $anonymise 'Report.Anonymise' 'KeyFile' '.\config\ExchangeLogReport.anonymise.key')) $Root
                ExternalDomains   = Test-Choice (Get-Value $anonymise 'Report.Anonymise' 'ExternalDomains' 'Group') 'Report.Anonymise.ExternalDomains' @('Group', 'Pseudonym', 'Keep')
                KeyMode           = Test-Choice (Get-Value $anonymise 'Report.Anonymise' 'KeyMode' 'PerExport') 'Report.Anonymise.KeyMode' @('PerExport', 'File', 'CreateFile')
                Ipv4Bits          = Test-Int (Get-Value $anonymise 'Report.Anonymise' 'Ipv4Bits' 24) 'Report.Anonymise.Ipv4Bits' 8 32
                Ipv6Bits          = Test-Int (Get-Value $anonymise 'Report.Anonymise' 'Ipv6Bits' 48) 'Report.Anonymise.Ipv6Bits' 16 128
            }
        }
        Logging    = [ordered]@{
            EventLog      = Test-Bool (Get-Value $l 'Logging' 'EventLog' $false) 'Logging.EventLog'
            Path          = Resolve-ExlPath ([string](Get-Value $l 'Logging' 'Path' '.\logs')) $Root
            RetentionDays = Test-Int (Get-Value $l 'Logging' 'RetentionDays' 14) 'Logging.RetentionDays' 1 3650
        }
    }
    # ---- e-mail (optional section) ------------------------------------------------------------------------
    $ml = if ($config.ContainsKey('Mail') -and $config.Mail -is [hashtable]) { $config.Mail } else { @{} }
    if ($config.ContainsKey('Mail') -and $config.Mail -isnot [hashtable]) { $errors.Add('Mail must be a @{ } block.') }
    $mail = [ordered]@{
        Enabled               = Test-Bool (Get-Value $ml 'Mail' 'Enabled' $false) 'Mail.Enabled'
        SmtpServer            = ([string](Get-Value $ml 'Mail' 'SmtpServer' '')).Trim()
        Port                  = Test-Int (Get-Value $ml 'Mail' 'Port' 0) 'Mail.Port' 0 65535
        Encryption            = [string](Get-Value $ml 'Mail' 'Encryption' 'StartTls')
        Authentication        = [string](Get-Value $ml 'Mail' 'Authentication' 'Anonymous')
        CredentialFile        = Resolve-ExlPath ([string](Get-Value $ml 'Mail' 'CredentialFile' '.\config\ExchangeLogReport.mail.credential')) $Root
        CredentialScope       = [string](Get-Value $ml 'Mail' 'CredentialScope' 'User')
        TargetName            = ([string](Get-Value $ml 'Mail' 'TargetName' '')).Trim()
        CertificateThumbprint = ([string](Get-Value $ml 'Mail' 'CertificateThumbprint' '')).Replace(' ', '').ToUpperInvariant()
        CheckRevocation       = Test-Bool (Get-Value $ml 'Mail' 'CheckRevocation' $false) 'Mail.CheckRevocation'
        MinimumTls            = [string](Get-Value $ml 'Mail' 'MinimumTls' 'None')
        AllowedRecipientDomains = [string[]]@(Test-Domains (Get-Value $ml 'Mail' 'AllowedRecipientDomains' @()) 'Mail.AllowedRecipientDomains' | ForEach-Object { $_.TrimStart('@').ToLowerInvariant() })
        HeloName              = ([string](Get-Value $ml 'Mail' 'HeloName' '')).Trim()
        From                  = ([string](Get-Value $ml 'Mail' 'From' '')).Trim()
        FromName              = [string](Get-Value $ml 'Mail' 'FromName' 'Exchange Log Report')
        To                    = [string[]]@(Get-Value $ml 'Mail' 'To' @() | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() })
        Cc                    = [string[]]@(Get-Value $ml 'Mail' 'Cc' @() | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() })
        Bcc                   = [string[]]@(Get-Value $ml 'Mail' 'Bcc' @() | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() })
        Subject               = [string](Get-Value $ml 'Mail' 'Subject' '{Title} - {Type} report - {Period}')
        Attach                = [string](Get-Value $ml 'Mail' 'Attach' 'Html')
        MaxAttachmentMB       = Test-Int (Get-Value $ml 'Mail' 'MaxAttachmentMB' 7) 'Mail.MaxAttachmentMB' 1 150
        TimeoutSeconds        = Test-Int (Get-Value $ml 'Mail' 'TimeoutSeconds' 60) 'Mail.TimeoutSeconds' 5 600
    }
    foreach ($key in $ml.Keys) { if ($key -notin $mail.Keys) { $errors.Add("Mail.$key is not a known setting. Allowed: $($mail.Keys -join ', ').") } }
    $enum = @{ Encryption = 'None', 'StartTls', 'Tls'; Authentication = 'Anonymous', 'Basic', 'Kerberos'; CredentialScope = 'User', 'Computer'; Attach = 'Html', 'Zip', 'None'; MinimumTls = 'None', 'Tls12', 'Tls13' }
    foreach ($key in $enum.Keys) {
        $match = @($enum[$key] | Where-Object { $_ -eq $mail[$key] }) | Select-Object -First 1
        if ($match) { $mail[$key] = $match } else { $errors.Add("Mail.$key must be $($enum[$key] -join ', ') (current value: '$($mail[$key])').") }
    }
    if ($mail.MinimumTls -ne 'None' -and $mail.Encryption -eq 'None') { $errors.Add("Mail.MinimumTls = '$($mail.MinimumTls)' needs Mail.Encryption = 'StartTls' or 'Tls'.") }
    if ($mail.Port -eq 0) { $mail.Port = if ($mail.Encryption -eq 'Tls') { 465 } else { 25 } }
    if ($mail.Authentication -eq 'Basic' -and $mail.Encryption -eq 'None') { $errors.Add("Mail.Authentication = 'Basic' sends a password: it needs Mail.Encryption = 'StartTls' or 'Tls'.") }
    if ($mail.CertificateThumbprint -and $mail.CertificateThumbprint -notmatch '^[0-9A-F]{40}$') { $errors.Add('Mail.CertificateThumbprint must be the 40 hexadecimal characters of the SHA-1 thumbprint of the certificate of the SMTP server.') }
    if ($mail.SmtpServer -and $mail.SmtpServer -match '\s|/') { $errors.Add("Mail.SmtpServer must be a host name (current value: '$($mail.SmtpServer)').") }
    foreach ($a in @(@($mail.From | Where-Object { $_ }) + $mail.To + $mail.Cc + $mail.Bcc)) {
        try { $parsed = [Net.Mail.MailAddress]::new($a); if ($parsed.Address -ne $a) { throw 'display name' } } catch { $errors.Add("Mail: '$a' is not an e-mail address (write the address only, for example 'team@contoso.com').") }
    }
    if ($mail.AllowedRecipientDomains.Count) {
        foreach ($a in @($mail.To + $mail.Cc + $mail.Bcc)) {
            $recipientDomain = try { [Net.Mail.MailAddress]::new($a).Host } catch { $null }
            if ($recipientDomain -and -not @($mail.AllowedRecipientDomains | Where-Object { [string]::Equals($_, $recipientDomain, [StringComparison]::OrdinalIgnoreCase) }).Count) {
                $errors.Add("Mail: '$a' is not in a domain of Mail.AllowedRecipientDomains ($($mail.AllowedRecipientDomains -join ', ')).")
            }
        }
    }
    if ($mail.Enabled) { foreach ($p in @(Test-ExlMailReady -Settings ([pscustomobject]@{ Mail = $mail }))) { $errors.Add("Mail.Enabled is `$true but $p") } }
    $settings['Mail'] = $mail
    # ---- security (optional section) ----------------------------------------------------------------------
    $sec = if ($config.ContainsKey('Security') -and $config.Security -is [hashtable]) { $config.Security } else { @{} }
    if ($config.ContainsKey('Security') -and $config.Security -isnot [hashtable]) { $errors.Add('Security must be a @{ } block.') }
    $security = [ordered]@{
        RequireProtectedFolder = Test-Bool (Get-Value $sec 'Security' 'RequireProtectedFolder' $false) 'Security.RequireProtectedFolder'
        DataFolderProtection   = Test-Choice (Get-Value $sec 'Security' 'DataFolderProtection' 'Enforce') 'Security.DataFolderProtection' @('Enforce', 'Warn', 'Off')
        DataFolderNoticeDays   = Test-Int (Get-Value $sec 'Security' 'DataFolderNoticeDays' 7) 'Security.DataFolderNoticeDays' 0 90
        DataFolderAccounts     = [string[]]@(Get-Value $sec 'Security' 'DataFolderAccounts' @() | Where-Object { $null -ne $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        ProtectReports         = Test-Bool (Get-Value $sec 'Security' 'ProtectReports' $false) 'Security.ProtectReports'
        PortalBrowser          = Test-Choice (Get-Value $sec 'Security' 'PortalBrowser' 'Unelevated') 'Security.PortalBrowser' @('Unelevated', 'AsIs')
        IntegrityLedger        = Test-Bool (Get-Value $sec 'Security' 'IntegrityLedger' $true) 'Security.IntegrityLedger'
        IntegrityKeyScope      = Test-Choice (Get-Value $sec 'Security' 'IntegrityKeyScope' 'Computer') 'Security.IntegrityKeyScope' @('User', 'Computer')
    }
    foreach ($key in $sec.Keys) { if ($key -notin $security.Keys) { $errors.Add("Security.$key is not a known setting. Allowed: $($security.Keys -join ', ').") } }
    $settings['Security'] = $security
    $script:ProtectionDefaults = Get-ExlProtectionSetting -Settings ([pscustomobject]@{ Security = $security })
    # ---- health (optional section) ------------------------------------------------------------------------
    $hl = if ($config.ContainsKey('Health') -and $config.Health -is [hashtable]) { $config.Health } else { @{} }
    if ($config.ContainsKey('Health') -and $config.Health -isnot [hashtable]) { $errors.Add('Health must be a @{ } block.') }
    foreach ($key in $hl.Keys) { if ($key -notin 'Tasks') { $errors.Add("Health.$key is not a known setting. Allowed: Tasks.") } }
    $taskBlock = Get-Block $hl 'Health' 'Tasks' @('Check', 'Names', 'MissedRunHours')
    $taskNames = [string[]]@(Get-Value $taskBlock 'Health.Tasks' 'Names' @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report') | Where-Object { $null -ne $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    foreach ($taskName in $taskNames) { if ($taskName.Length -gt 256 -or $taskName.IndexOfAny([char[]]':*?[]"<>|') -ge 0 -or $taskName -match '[\x00-\x1F\x7F-\x9F]') { $errors.Add("Health.Tasks.Names: '$(ConvertTo-ExlSafeText $taskName)' is not a scheduled task name.") } }
    $settings['Health'] = [ordered]@{
        Tasks = [ordered]@{
            Check          = Test-Bool (Get-Value $taskBlock 'Health.Tasks' 'Check' $true) 'Health.Tasks.Check'
            Names          = $taskNames
            MissedRunHours = Test-Int (Get-Value $taskBlock 'Health.Tasks' 'MissedRunHours' 3) 'Health.Tasks.MissedRunHours' 1 720
        }
    }
    if ($settings.Storage.DetailRetentionDays -gt $settings.Storage.RetentionDays) { $errors.Add('Storage.DetailRetentionDays cannot be greater than Storage.RetentionDays.') }
    if ($settings.Storage.QueueDetailRetentionDays -gt $settings.Storage.QueueRetentionDays) { $errors.Add('Storage.QueueDetailRetentionDays cannot be greater than Storage.QueueRetentionDays.') }
    foreach ($role in $settings.Sources.TransportRoles) { if ($role -notin 'FrontEnd', 'Hub', 'Mailbox') { $errors.Add("Sources.TransportRoles accepts FrontEnd, Hub and Mailbox (current value: '$role').") } }
    if ($settings.Report.DefaultRange -notin 'Last24Hours', 'Last7Days', 'Last30Days', 'PreviousMonth') { $errors.Add('Report.DefaultRange must be Last24Hours, Last7Days, Last30Days or PreviousMonth.') }
    if ($settings.Report.DefaultType -notin 'Usage', 'Detailed') { $errors.Add("Report.DefaultType must be 'Usage' or 'Detailed'.") }
    if (-not $settings.Report.Formats.Count -or @($settings.Report.Formats | Where-Object { $_ -notin 'Csv', 'Html' }).Count) { $errors.Add("Report.Formats must contain 'Csv', 'Html' or both.") }
    if ($settings.Report.CsvDelimiter -notin ';', ',', "`t", '|') { $errors.Add("Report.CsvDelimiter must be ';', ',', '|' or a tab.") }
    # A cap below 1000 rows makes no sense for a table (0 = every row).
    if ($settings.Report.MaxHtmlRows -ne 0 -and $settings.Report.MaxHtmlRows -lt 1000) { $errors.Add("Report.MaxHtmlRows must be 0 (every row) or between 1000 and 2000000 (current value: '$($settings.Report.MaxHtmlRows)').") }
    if ($settings.Report.ScratchFolder) { $settings.Report.ScratchFolder = Resolve-ExlPath $settings.Report.ScratchFolder $Root }
    if ($settings.Storage.TempFolder) { $settings.Storage.TempFolder = Resolve-ExlPath $settings.Storage.TempFolder $Root }
    # The optional mapping file of the security identifiers the logs cannot name: @{ 'S-1-5-21-...' = 'DOMAIN\sam' }.
    if ($settings.Collection.IdentityMapFile) {
        $mapPath = Resolve-ExlPath $settings.Collection.IdentityMapFile $Root
        $settings.Collection.IdentityMapFile = $mapPath
        $entries = $null
        if (-not (Test-Path -LiteralPath $mapPath -PathType Leaf)) { $errors.Add("Collection.IdentityMapFile: the file $mapPath does not exist.") }
        else {
            try { $entries = Import-PowerShellDataFile -LiteralPath $mapPath }
            catch { $errors.Add("Collection.IdentityMapFile is not a valid PowerShell data file ($mapPath): $($_.Exception.Message)") }
        }
        if ($null -ne $entries) {
            $map = [ordered]@{}
            foreach ($key in @($entries.Keys | Sort-Object)) {
                $value = $entries[$key]
                if ("$key" -notmatch '^[Ss]-1-\d+(-\d+){1,14}$') { $errors.Add("Collection.IdentityMapFile: '$key' is not a security identifier (S-1-5-21-...)."); continue }
                if ($value -isnot [string] -or -not $value.Trim() -or $value.Contains('|') -or $value.Trim() -match '^[Ss]-1-\d') {
                    $errors.Add("Collection.IdentityMapFile: the account of '$key' must be an account name such as 'DOMAIN\sam' (current value: '$value')."); continue
                }
                $map[([string]$key).ToLowerInvariant()] = $value.Trim()
            }
            $settings.Collection.IdentityMap = $map
        }
    }
    if (-not $settings.Report.FilePrefix -or$settings.Report.FilePrefix.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { $errors.Add('Report.FilePrefix must be a valid file name part.') }
    try { $settings['Zone'] = Get-ExlTimeZone $settings.Report.TimeZone } catch { $errors.Add($_.Exception.Message) }
    $found = if ($discovery -and $discovery['Servers'] -is [hashtable]) { $discovery['Servers'] } else { @{} }
    if ($found.Count) {
        $firstLabel = { param([string]$n) $n.Trim().Split('.')[0] }
        $known = @($found.Keys | ForEach-Object { & $firstLabel ([string]$_) })
        $index = 0
        foreach ($b in $blocks) {
            $index++
            $label = & $firstLabel ([string]$b['Name'])
            if (-not @($known | Where-Object { [string]::Equals($_, $label, [StringComparison]::OrdinalIgnoreCase) }).Count) {
                $warnings.Add("Servers[$index].Name '$($b['Name'])' was not found by the last -Mode Discover (servers found: $(@($found.Keys | Sort-Object) -join ', ')): its log folders are the default ones. Check the name, or run -Mode Discover again.")
            }
        }
    }
    $settings.Servers = @(foreach ($b in $blocks) {
            $name = ([string]$b['Name']).ToUpperInvariant()
            $match = @($found.Keys | Where-Object { $_ -eq $name })
            Resolve-ExlServerPaths -Name $name -Configured $b -Discovered $(if ($match.Count) { $found[$match[0]] }) -Sources $settings.Sources
        })
    if ($errors.Count) { throw ("Invalid configuration ($Path):`n - " + ($errors -join "`n - ")) }
    $settings['Warnings'] = $warnings.ToArray()
    return $settings
}

function Join-ExlPath {
    <# Joins two path parts as text: unlike Join-Path, the drive does not need to exist on this computer (D:\ of another server). #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$ChildPath)
    if (-not $ChildPath) { return $Path.TrimEnd('\') }
    return $Path.TrimEnd('\') + '\' + $ChildPath.TrimStart('\')
}

function Resolve-ExlServerPaths {
    <#
    .SYNOPSIS
        Folder of each log source of one server, with where it comes from (Origin):
          Configuration      a path key of the Servers block (always wins)
          ConfigurationRoot  derived from a root key of the Servers block (ExchangePath, IisLogPath,
                             LoggingPath, TransportLogPath)
          Discover           config\ExchangeLogReport.paths.psd1, written by -Mode Discover from the
                             real Exchange and IIS settings
          Default            derived from the roots found by Discover, or from the default
                             installation folders on C:
          IIS                set during a collection from applicationHost.config (Test-ExlIisSites)
        Role (Mailbox or Edge) comes from the Servers block or the paths file (RoleOrigin Configuration
        or Discover); otherwise it is Mailbox until Resolve-ExlServerRole detects an Edge Transport server.
    #>
    param([Parameter(Mandatory)][string]$Name, [hashtable]$Configured = @{}, [hashtable]$Discovered, [Parameter(Mandatory)]$Sources)
    $origin = [ordered]@{}
    $rootOrigin = @{}
    $root = {
        param([string]$Key, [string]$Default, [string]$Parent)
        if ($Configured[$Key]) { $rootOrigin[$Key] = 'Configuration'; return ([string]$Configured[$Key]).TrimEnd('\') }
        if ($Discovered -and $Discovered[$Key]) { $rootOrigin[$Key] = 'Discover'; return ([string]$Discovered[$Key]).TrimEnd('\') }
        $rootOrigin[$Key] = if ($Parent) { $rootOrigin[$Parent] } else { 'Default' }
        return $Default
    }
    $exchange = & $root 'ExchangePath' "\\$Name\c$\Program Files\Microsoft\Exchange Server\V15"
    $iis = & $root 'IisLogPath' "\\$Name\c$\inetpub\logs\LogFiles"
    $logging = & $root 'LoggingPath' (Join-ExlPath $exchange 'Logging') 'ExchangePath'
    $transport = & $root 'TransportLogPath' (Join-ExlPath $exchange 'TransportRoles\Logs') 'ExchangePath'
    $defaults = [ordered]@{
        HttpProxyPath       = Join-ExlPath $logging 'HttpProxy'
        MapiHttpPath        = Join-ExlPath $logging 'MapiHttp\Mailbox'
        ImapLogPath         = Join-ExlPath $logging 'Imap4'
        PopLogPath          = Join-ExlPath $logging 'Pop3'
        IisFrontEndPath     = Join-ExlPath $iis $Sources.IisSite
        IisBackEndPath      = Join-ExlPath $iis $Sources.IisBackEndSite
        FrontEndReceivePath = Join-ExlPath $transport 'FrontEnd\ProtocolLog\SmtpReceive'
        FrontEndSendPath    = Join-ExlPath $transport 'FrontEnd\ProtocolLog\SmtpSend'
        HubReceivePath      = Join-ExlPath $transport 'Hub\ProtocolLog\SmtpReceive'
        HubSendPath         = Join-ExlPath $transport 'Hub\ProtocolLog\SmtpSend'
        MailboxReceivePath  = Join-ExlPath $transport 'Mailbox\ProtocolLog\SmtpReceive'
        MailboxSendPath     = Join-ExlPath $transport 'Mailbox\ProtocolLog\SmtpSend'
        EdgeReceivePath     = Join-ExlPath $transport 'Edge\ProtocolLog\SmtpReceive'
        EdgeSendPath        = Join-ExlPath $transport 'Edge\ProtocolLog\SmtpSend'
        MessageTrackingPath = Join-ExlPath $transport 'MessageTracking'
        QueueLogPath        = Join-ExlPath $transport 'Hub\QueueViewer'
        ConnectivityLogPath = Join-ExlPath $transport 'Hub\Connectivity'
        EwsLogPath          = Join-ExlPath $logging 'Ews'
        PerformanceLogPath  = Join-ExlPath $logging 'Diagnostics\DailyPerformanceLogs'
    }
    $canonical = { param($Value) @($script:ServerRoles | Where-Object { $_ -eq [string]$Value }) | Select-Object -First 1 }
    $role = 'Mailbox'; $roleOrigin = 'Default'
    if ($Configured['Role'] -and (& $canonical $Configured['Role'])) { $role = & $canonical $Configured['Role']; $roleOrigin = 'Configuration' }
    elseif ($Discovered -and $Discovered['Role'] -and (& $canonical $Discovered['Role'])) { $role = & $canonical $Discovered['Role']; $roleOrigin = 'Discover' }
    $server = [ordered]@{ Name = $Name; Role = $role; RoleOrigin = $roleOrigin; ExchangePath = $exchange; IisLogPath = $iis; TransportLogPath = $transport; Discovered = [bool]$Discovered }
    foreach ($key in $script:ServerPathKeys) {
        if ($Configured[$key]) { $server[$key] = ([string]$Configured[$key]).TrimEnd('\'); $origin[$key] = 'Configuration' }
        elseif ($Discovered -and $Discovered[$key]) { $server[$key] = ([string]$Discovered[$key]).TrimEnd('\'); $origin[$key] = 'Discover' }
        else {
            $server[$key] = $defaults[$key]
            if ($key -eq 'ConnectivityLogPath' -and $role -eq 'Edge') { $server[$key] = Join-ExlPath $transport 'Edge\Connectivity' }
            $parent = if ($key -in 'HttpProxyPath', 'MapiHttpPath', 'ImapLogPath', 'PopLogPath', 'EwsLogPath', 'PerformanceLogPath') { 'LoggingPath' } elseif ($key -like 'Iis*') { 'IisLogPath' } else { 'TransportLogPath' }
            $origin[$key] = if ($rootOrigin[$parent] -eq 'Configuration') { 'ConfigurationRoot' } else { 'Default' }
        }
    }
    $server['ImapProtocolLog'] = if ($Discovered -and $Discovered.ContainsKey('ImapProtocolLog')) { [bool]$Discovered['ImapProtocolLog'] } else { $null }
    $server['PopProtocolLog'] = if ($Discovered -and $Discovered.ContainsKey('PopProtocolLog')) { [bool]$Discovered['PopProtocolLog'] } else { $null }
    # Other IIS sites hosting Exchange virtual directories (found by -Mode Discover, checked by every collection).
    $server['IisCustomSites'] = @(if ($Discovered -and $Discovered['IisCustomSites']) {
            foreach ($c in @($Discovered['IisCustomSites'])) {
                if ($c -and $c.Name -and $c.Folder) { [pscustomobject]@{ Name = [string]$c.Name; Id = [string]$c.Id; Role = [string]$c.Role; Vdirs = [string]$c.Vdirs; Folder = ([string]$c.Folder).TrimEnd('\') } }
            }
        })
    $server['ApplicationLogSources'] = @(if ($Discovered -and $Discovered['ApplicationLogSources']) {
            foreach ($a in $Discovered['ApplicationLogSources']) {
                if ($a.Kind -notin 'HttpProxy', 'MapiBackEnd' -or -not $a.Folder -or -not $a.Application -or -not $a.Site) {
                    throw "Invalid ApplicationLogSources entry for $Name in the paths file. Run -Mode Discover again."
                }
                [pscustomobject]@{ Kind = [string]$a.Kind; Protocol = [string]$a.Protocol; Site = [string]$a.Site; Application = [string]$a.Application
                    Folder = [string]$a.Folder; DefaultFolder = [string]$a.DefaultFolder; ConfigFile = [string]$a.ConfigFile; Setting = [string]$a.Setting; Customized = [bool]$a.Customized }
            }
        })
    $server['ApplicationLogForcedKinds'] = @(
        if ($Configured['HttpProxyPath'] -or $Configured['LoggingPath']) { 'HttpProxy' }
        if ($Configured['MapiHttpPath'] -or $Configured['LoggingPath']) { 'MapiBackEnd' }
    )
    $server['Origin'] = $origin
    return [pscustomobject]$server
}

#endregion

#region 3. Engine (SQLite + compiled C#) ------------------------------------------------------

function Get-ExlVerifiedSourceHashes {
    <#
        The SHA256 of each file of the package as the signed manifest lists it, by path relative to the package, from the copy read when the
        verifier accepted the package. $null when this package has no manifest (a source tree: nothing was verified). A manifest that is there
        but whose verified copy is not available stops the caller: it is never read again here.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $packageRoot = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    if (-not $script:PackageVerified -or -not (Test-Path -LiteralPath (Join-Path $packageRoot 'PackageIntegrity.psd1') -PathType Leaf)) { return $null }
    if (-not $script:VerifiedManifest -or -not [string]::Equals($script:VerifiedManifest.Root, $packageRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Package integrity: the manifest that was verified for this package is not available; engine initialization is blocked.'
    }
    $hashes = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $script:VerifiedManifest.Files) { $hashes[[string]$entry.Path] = [string]$entry.Sha256 }
    return $hashes
}

function Lock-ExlEngineSources {
    <#
        Opens every engine source once, for reading only, sharing it with readers but not with writers, and hashes the bytes read through that
        handle. The files stay open until Unlock-ExlEngineSources, so nothing can change, replace or rename them between the hash and the compiler
        reading them: the compiler reads the bytes that were hashed. In a package with a verified manifest, each hash must be the one the manifest
        lists; a file that cannot be locked or that differs stops the caller. Returns the paths, the streams to release, the hash of each file
        (Entries, as Name=Hash) and the hash of the whole set (what identifies the compiled engine in the process).
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string[]]$Filters)
    $sourceFolder = Join-Path $Root 'src'
    $files = @($Filters | ForEach-Object { Get-ChildItem -LiteralPath $sourceFolder -Filter $_ -File } | Sort-Object Name)
    if (-not $files.Count) { throw "Engine source files not found in $sourceFolder." }
    $listed = Get-ExlVerifiedSourceHashes -Root $Root
    $streams = [Collections.Generic.List[IO.FileStream]]::new()
    $entries = [Collections.Generic.List[string]]::new()
    try {
        $all = [Text.StringBuilder]::new()
        foreach ($f in $files) {
            $relative = [IO.Path]::GetRelativePath($Root, $f.FullName)
            $refusedTag = Get-RefusedReparseTag $f
            if ($refusedTag) { throw "Package integrity: $relative is a reparse point that is not accepted (tag 0x$refusedTag), so it cannot be compiled." }
            try { $stream = [IO.FileStream]::new($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4096, [IO.FileOptions]::None) }
            catch { throw "Package integrity: $relative cannot be locked for reading, so it cannot be compiled ($($_.Exception.Message))." }
            $streams.Add($stream)
            $fileHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))
            if ($null -ne $listed) {
                $expected = $null
                if (-not $listed.TryGetValue($relative, [ref]$expected) -or $fileHash -cne $expected) {
                    throw "Package integrity: $relative is not the file the signed manifest lists; engine initialization is blocked."
                }
            }
            [void]$all.Append($f.Name).Append($fileHash)
            $entries.Add("$($f.Name)=$fileHash")
        }
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($all.ToString())))
    }
    catch {
        foreach ($s in $streams) { $s.Dispose() }
        throw
    }
    return [pscustomobject]@{ Files = [string[]]@($files.FullName); Streams = $streams; Hash = $hash; Entries = $entries.ToArray() }
}

function Unlock-ExlEngineSources {
    param($Locked)
    if ($Locked) { foreach ($s in $Locked.Streams) { $s.Dispose() } }
}

# The engine sources a plain collection compiles (-Mode Collect): the other sources are report, portal and mail code that a collection never calls.
$script:CollectionEngineSources = @('Engine.CollectEws.cs', 'Engine.CollectPerfLog.cs', 'Engine.CollectSmtpStats.cs', 'Engine.CollectTransport.cs', 'Engine.Collector.cs', 'Engine.Device.cs',
    'Engine.Directory.cs', 'Engine.Integrity.cs', 'Engine.MailStatHour.cs', 'Engine.Pipeline.cs', 'Engine.Protection.cs', 'Engine.ReportRows.cs', 'Engine.ResultModel.cs', 'Engine.Schema14.cs',
    'Engine.ServeRollup.cs', 'Engine.Sessions.cs', 'Engine.SmtpAuth.cs', 'Engine.SmtpClients.cs', 'Engine.Store.cs', 'Engine.Text.cs', 'Engine.Vocabulary.cs')

function Initialize-ExlEngine {
    <#
    .SYNOPSIS
        Loads SQLite (lib\sqlite) and compiles src\Engine.*.cs into memory.
        With -WithStorage the storage maintenance sources (src\Storage.*.cs) are compiled in the same assembly.
        With -Collection only the sources the collection needs are compiled (no report, portal, chronology or mail code), in the same way: locked, hashed and compiled in memory.
        A process holds one compiled engine. A request is served by the engine already compiled when it was compiled from the same sources, or from a set that
        contains every requested file with the same hash (the whole engine serves a collection); a different file is refused.
        Compiled engine assemblies on disk (bin\) are never loaded or created.
        The sources are locked and hashed before they are compiled, and stay locked until the compiler is done (Lock-ExlEngineSources).
    #>
    [CmdletBinding()]
    param([string]$Root = $script:ToolRoot, [switch]$WithStorage, [switch]$Collection)
    Assert-ExlPackageIntegrity -Root $Root
    $filters = if ($WithStorage) { @('Engine.*.cs', 'Storage.*.cs') } elseif ($Collection) { $script:CollectionEngineSources } else { @('Engine.*.cs') }
    $locked = Lock-ExlEngineSources -Root $Root -Filters $filters
    try { Import-ExlEngineAssembly -Root $Root -Locked $locked }
    finally { Unlock-ExlEngineSources $locked }
}

function Lock-ExlPackageFiles {
    <#
        Opens each named file of the package once, for reading only, sharing it with readers but not with writers, and hashes the bytes read through that handle.
        In a package with a verified manifest each hash must be the one the manifest lists; a file that cannot be locked, that is not listed or that differs stops
        the caller. The files stay open until the caller disposes the streams, so the loader reads the bytes that were hashed.
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string[]]$Relative)
    $listed = Get-ExlVerifiedSourceHashes -Root $Root
    $streams = [Collections.Generic.List[IO.FileStream]]::new()
    try {
        foreach ($name in $Relative) {
            $file = Microsoft.PowerShell.Management\Get-Item -LiteralPath (Join-Path $Root $name) -Force -ErrorAction Stop
            $refusedTag = Get-RefusedReparseTag $file
            if ($refusedTag) { throw "Package integrity: $name is a reparse point that is not accepted (tag 0x$refusedTag), so it cannot be loaded." }
            try { $stream = [IO.FileStream]::new($file.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4096, [IO.FileOptions]::None) }
            catch { throw "Package integrity: $name cannot be locked for reading, so it cannot be loaded ($($_.Exception.Message))." }
            $streams.Add($stream)
            if ($null -ne $listed) {
                $expected = $null
                if (-not $listed.TryGetValue($name, [ref]$expected) -or [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) -cne $expected) {
                    throw "Package integrity: $name is not the file the signed manifest lists; engine initialization is blocked."
                }
            }
        }
    }
    catch {
        foreach ($s in $streams) { $s.Dispose() }
        throw
    }
    return $streams
}

function Assert-ExlVerifiedFolder {
    <#
        The files of a folder of the package that the signed manifest lists (Folder, relative to Root), as they are on disk now, against their hashes: the
        files that the portal reads from the package when it starts are the ones that were verified. Nothing is compared in a source tree without a manifest.
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Folder, [string]$Consequence = 'the portal is not started.')
    $listed = Get-ExlVerifiedSourceHashes -Root $Root
    if ($null -eq $listed) { return }
    $prefix = $Folder.TrimEnd('\') + '\'
    foreach ($entry in $listed.GetEnumerator()) {
        if (-not $entry.Key.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $actual = $null
        try { $actual = Get-ExlFileSha256 -Path (Join-Path $Root $entry.Key) } catch { $actual = $null }
        if ($null -eq $actual -or $actual -cne $entry.Value) { throw "Package integrity: $($entry.Key) is not the file the signed manifest lists; $Consequence" }
    }
}

function Set-ExlVerifiedTemplates {
    <#
        The engine reads the template files through a check of their bytes: the SHA256 that the signed manifest lists for each file of templates\, by full path.
        Nothing is set in a source tree without a manifest. Needs the engine; Consequence ends the message of a refused file.
    #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Consequence)
    $listed = Get-ExlVerifiedSourceHashes -Root $Root
    $hashes = $null
    if ($null -ne $listed) {
        $hashes = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in $listed.GetEnumerator()) { if ($entry.Key.StartsWith('templates\', [StringComparison]::OrdinalIgnoreCase)) { $hashes[(Join-Path $Root $entry.Key)] = $entry.Value } }
    }
    [ExchangeLogReport.ReportBuilder]::SetVerifiedTemplates((Join-Path $Root 'templates'), $hashes, $Consequence)
}

function Test-ExlLoadedEngineCovers {
    <#
        Does the engine this process compiled already hold the sources just locked? Yes when it was compiled from exactly this set, or from a larger
        set that contains every one of these files with the very hash read now (a collection asks for fewer sources than the report or the portal,
        so whichever of them loaded first, the others still run). A file that differs from the compiled one, or that the compiled engine does not
        have, is not covered.
    #>
    param([Parameter(Mandatory)]$Locked)
    $domain = [AppDomain]::CurrentDomain
    if ([string]$domain.GetData('ExchangeLogReport.EngineSourceHash') -ceq $Locked.Hash) { return $true }
    $compiled = [string]$domain.GetData('ExchangeLogReport.EngineSourceFiles')
    if (-not $compiled) { return $false }
    $known = [Collections.Generic.HashSet[string]]::new([string[]]@($compiled -split "`n"), [StringComparer]::Ordinal)
    foreach ($entry in $Locked.Entries) { if (-not $known.Contains($entry)) { return $false } }
    return $true
}

function Import-ExlEngineAssembly {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)]$Locked)
    $existing = 'ExchangeLogReport.Store' -as [type]
    if ($existing) {
        if ($existing.Assembly.Location -or -not (Test-ExlLoadedEngineCovers -Locked $Locked)) {
            throw 'An engine from disk or different source is already loaded. Restart PowerShell; only the current in-memory engine is used.'
        }
        return
    }
    $lib = Join-Path $Root 'lib\sqlite'
    $arch = if ([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -eq 'Arm64') { 'win-arm64' } else { 'win-x64' }
    $native = Join-Path $lib "runtimes\$arch\e_sqlite3.dll"
    if (-not (Test-Path -LiteralPath $native)) { throw "SQLite native library not found: $native" }
    $managed = 'SQLitePCLRaw.core', 'SQLitePCLRaw.provider.e_sqlite3', 'SQLitePCLRaw.batteries_v2', 'Microsoft.Data.Sqlite'
    # The libraries are hashed and held open while they are loaded: the loader reads the bytes that the signed manifest lists.
    $libraryLocks = Lock-ExlPackageFiles -Root $Root -Relative (@("lib\sqlite\runtimes\$arch\e_sqlite3.dll") + @($managed | ForEach-Object { "lib\sqlite\$_.dll" }))
    try {
        [void][Runtime.InteropServices.NativeLibrary]::Load($native)
        foreach ($name in $managed) {
            Add-Type -LiteralPath (Join-Path $lib "$name.dll")
        }
        [SQLitePCL.Batteries_V2]::Init()
        $references = @(
                (Join-Path $lib 'Microsoft.Data.Sqlite.dll'), (Join-Path $lib 'SQLitePCLRaw.core.dll'), 'System.IO.Compression', 'System.Text.Json', 'System.Text.Encodings.Web', 'System.Data.Common', 'System.Linq',
                'System.Collections', 'System.Text.RegularExpressions', 'System.Runtime', 'System.Memory', 'System.ComponentModel.Primitives', 'System.ComponentModel',
                'System.Transactions.Local', 'System.Text.Encoding.Extensions', 'System.Runtime.Extensions', 'System.IO', 'System.Runtime.InteropServices', 'System.Console',
                'System.Collections.NonGeneric', 'System.Diagnostics.Process', 'System.Linq.Expressions', 'System.Collections.Concurrent', 'System.Threading',
                'System.Threading.Thread', 'System.Threading.Tasks.Parallel', 'System.IO.FileSystem', 'System.IO.FileSystem.DriveInfo', 'System.Net.Primitives', 'System.Net.Security', 'System.Net.Sockets',
                'System.Net.NetworkInformation', 'System.Security.Cryptography', 'System.Security.Cryptography.X509Certificates', 'Microsoft.Win32.Primitives', 'System.IO.Compression.ZipFile',
                'System.Net.HttpListener', 'System.Net.WebHeaderCollection', 'System.Threading.Tasks', 'System.Security.AccessControl', 'System.Security.Claims', 'System.IO.FileSystem.AccessControl', 'System.Security.Principal.Windows', 'System.Security.Principal', 'System.ObjectModel', 'System.Collections.Specialized', 'System.IO.Pipelines', 'netstandard')
        Add-Type -LiteralPath $Locked.Files -ReferencedAssemblies $references -IgnoreWarnings -WarningAction SilentlyContinue
        [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.EngineSourceFiles', ($Locked.Entries -join "`n"))
        [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.EngineSourceHash', $Locked.Hash)
    }
    finally { foreach ($s in $libraryLocks) { $s.Dispose() } }
}

function Start-ExlServe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$DatabasePath,
        # The folder of the report template (Report.template.html and its script): the package's templates\. The portal serves its page only.
        [string]$WebRoot = (Join-Path $script:ToolRoot 'templates'),
        # The time zone of the days of the daily tables (Report.TimeZone of the collection); default: this computer's.
        [TimeZoneInfo]$TimeZone,
        [ValidateRange(0, 65535)][int]$Port = 8765,
        [switch]$NoBrowser,
        # Security.PortalBrowser: Unelevated (an elevated portal has the desktop shell open the browser without administrator rights) or AsIs.
        [ValidateSet('Unelevated', 'AsIs')][string]$BrowserMode = 'Unelevated',
        [string]$ReadyFile,
        [switch]$ReadyFileWithToken,
        [ValidateRange(1, 120)][int]$RequestTimeoutSeconds = 15,
        [ValidateRange(1, 120)][int]$AggregateTimeoutSeconds = 60,
        [ValidateRange(0, 256)][int]$MmapMB = 0,
        # The largest list the portal page loads whole (a larger one is browsed on the server).
        [ValidateRange(10000, 1000000)][int]$ClientRowsMax = 50000,
        # The time budget of one scan request of the portal, in milliseconds.
        [ValidateRange(100, 120000)][int]$ScanBudgetMs = 2000,
        # The portal stops after this many minutes without a request (0: no limit).
        [ValidateRange(0, 10080)][double]$IdleMinutes = 0,
        # Collection.LongRunningPatterns, for the page to name the requests that stay open on purpose (null: the defaults).
        [AllowNull()][string[]]$LongRunningPatterns,
        # Logging.EventLog of the configuration: the portal writes its start and stop to the Windows event log.
        [switch]$EventLog,
        [switch]$DevelopmentMode,
        # The number of this step and of the steps of the run, for the step header (the entry script opens the database as the step before).
        [int]$StepNumber = 1,
        [int]$StepTotal = 1
    )
    $script:EventLogEnabled = [bool]$EventLog
    Assert-ExlPackageIntegrity -Root $script:ToolRoot -RequireManifest -DevelopmentMode:$DevelopmentMode
    Initialize-ExlEngine
    # The page of the portal is built from the template files when it starts: they are the files that were verified.
    if ([string]::Equals([IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($WebRoot)), [IO.Path]::Combine([IO.Path]::GetFullPath($script:ToolRoot), 'templates'), [StringComparison]::OrdinalIgnoreCase)) {
        Assert-ExlVerifiedFolder -Root $script:ToolRoot -Folder 'templates'
        Set-ExlVerifiedTemplates -Root $script:ToolRoot -Consequence 'the portal does not serve it.'
    }
    $options = [ExchangeLogReport.ServeOptions]::new()
    $options.DatabasePath = [IO.Path]::GetFullPath($DatabasePath)
    $options.WebRoot = [IO.Path]::GetFullPath($WebRoot)
    $options.Port = $Port
    $options.NoBrowser = [bool]$NoBrowser
    $options.BrowserMode = $BrowserMode
    if ($ReadyFile) { $options.ReadyFile = [IO.Path]::GetFullPath($ReadyFile) }
    $options.ReadyFileWithToken = [bool]$ReadyFileWithToken
    $options.RequestTimeoutSeconds = $RequestTimeoutSeconds
    $options.AggregateTimeoutSeconds = $AggregateTimeoutSeconds
    $options.MmapMB = $MmapMB
    $options.ClientRowsMax = $ClientRowsMax
    $options.ScanBudgetMs = $ScanBudgetMs
    if ($TimeZone) { $options.Zone = $TimeZone }
    $options.IdleMinutes = $IdleMinutes
    $options.LongRunningPatterns = [string[]]@($(if ($null -ne $LongRunningPatterns) { $LongRunningPatterns } else { $script:DefaultLongRunningPatterns }) | Where-Object { $_ })
    $notices = [ExchangeLogReport.ServeNotices]::new()
    $options.Notices = $notices
    $idleText = if ($IdleMinutes -gt 0) { "$($IdleMinutes.ToString('0.##', [Globalization.CultureInfo]::InvariantCulture)) minute(s) without a request" } else { $null }
    Write-ExlEvent 4000 Information ("The portal started (loopback only{0})." -f $(if ($IdleMinutes -gt 0) { ", idle limit $($IdleMinutes.ToString([Globalization.CultureInfo]::InvariantCulture)) minute(s)" } else { '' }))
    Write-ExlStep $StepNumber $StepTotal 'Starting the server' -Icon Server
    $cancel = [Threading.CancellationTokenSource]::new()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $stopReason = $null
    # Notices of the portal while it runs: what needs the operator's eye is shown at once; the rest is in the summary.
    $show = {
        $kind = $null; $text = $null
        while ($notices.TryTake([ref]$kind, [ref]$text)) {
            switch ($kind) {
                'idle-stop' { $script:ServeStopReason = $text }
                'ready' { }
                'no-browser' { }
                default { Write-ExlItem Warn $text }
            }
        }
    }
    $script:ServeStopReason = $null
    $task = $null
    try {
        $task = [ExchangeLogReport.ServeHost]::RunAsync($options, $cancel.Token)
        while (-not $notices.Started.Wait(100) -and -not $task.IsCompleted) { }
        if ($task.IsCompleted) { [void]$task.GetAwaiter().GetResult() }
        else {
            Write-ExlItem Ok ("Listening on {0} {1} this computer only" -f $notices.Address, [char]0x00B7)
            $values = [ordered]@{}
            $values['Address'] = @('Server', $notices.Address)
            $values['Access'] = @('Info', 'read-only: the portal never changes the database')
            $values['Token'] = @('Info', 'inside the address that the browser opens; never shown or logged')
            $values['Browser'] = if ($NoBrowser) { @('Skip', 'not opened (-NoBrowser)') } else { @('Info', 'opened by the portal (the address with its token)') }
            if ($NoBrowser -and -not ($ReadyFile -and $ReadyFileWithToken)) { $values['Reach it'] = @('Info', 'restart with -ReadyFile <new private file> -ReadyFileWithToken') }
            if ($ReadyFile) { $values['Ready file'] = @('File', ([IO.Path]::GetFullPath($ReadyFile) + $(if ($ReadyFileWithToken) { ' (holds the token: keep it private)' } else { '' }))) }
            $values['Idle stop'] = @('Clock', $(if ($idleText) { "after $idleText" } else { 'none: the portal runs until it is stopped' }))
            $values['Stop'] = @('Info', $(if ($idleText) { 'press Ctrl+C in this window, or wait for the idle stop' } else { 'press Ctrl+C in this window' }))
            Write-ExlSummary -Title 'Portal running' -Values $values -Status Ok
            while (-not $task.Wait(400)) { & $show }
            & $show
            [void]$task.GetAwaiter().GetResult()
        }
    }
    finally {
        $cancel.Cancel()
        if ($task) { try { [void]$task.Wait(15000) } catch { } }
        try { & $show } catch { }
        try {
            $up = Format-ExlDuration $clock.Elapsed.TotalSeconds
            if ($script:ServeStopReason) { Write-ExlItem Ok ("Portal stopped: idle for {0} {1} up {2}" -f $idleText.Replace(' without a request', ''), [char]0x00B7, $up) }
            elseif ($notices.Started.IsSet) { Write-ExlItem Ok ("Portal stopped by the operator {0} up {1}" -f [char]0x00B7, $up) }
        } catch { }
        $cancel.Dispose()
        Write-ExlEvent 4001 Information 'The portal stopped.'
    }
}

function Resolve-ExlReportCollection {
    <#
    .SYNOPSIS
        Report mode: does the report read the new log lines first? The age of the data is the end of the last
        collection recorded in the database (scheduled task or not, any account).
          -Collect                                         yes (first collection: the last BackfillDays days)
          no collection in the database (or no database)   no: the report stops, run -Mode Collect first
          -NoCollect                                       no
          the period ends before the last collection       no: the data of the period is complete
          last collection younger than MaxDataAgeMinutes   no (an hourly scheduled collection keeps it fresh)
          Report.MaxDataAgeMinutes = 0                     no, the age is shown
          otherwise                                        yes: only the lines written since the last collection
        Returns Collect, NoData, LastMs and Text (banner and log).
    #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Period, [switch]$Collect, [switch]$NoCollect, [long]$NowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    if ($Collect -and $NoCollect) { throw '-Collect and -NoCollect cannot be used together.' }
    $last = $null
    if (Test-Path -LiteralPath $Settings.Storage.DatabasePath) {
        $store = Open-ExlStore -Settings $Settings -ReadOnly
        try {
            $v = $store.Query("SELECT MAX(ended_ms) FROM run WHERE status IN ('Completed', 'Incomplete');", $null).Rows[0][0]
            if ($null -ne $v -and $v -isnot [DBNull]) { $last = [long]$v }
        }
        finally { $store.Dispose() }
    }
    $maxAge = [int]$Settings.Report.MaxDataAgeMinutes
    $when = if ($null -ne $last) { 'collected until {0} ({1} ago)' -f (Format-ExlLocalTime $last $Settings.Zone), (Format-ExlDuration ([Math]::Max(0, $NowMs - $last) / 1000.0)) }
    $r = [pscustomobject]@{ Collect = $false; NoData = $false; LastMs = $last; Text = $when }
    if ($Collect) {
        $r.Collect = $true
        $r.Text = '-Collect: the new log lines are read first' + $(if ($null -ne $last) { " (last collection $(Format-ExlLocalTime $last $Settings.Zone))" } else { " (first collection: the last $($Settings.Collection.BackfillDays) days)" })
    }
    elseif ($null -eq $last) { $r.NoData = $true; $r.Text = 'no collection in the database yet' }
    elseif ($NoCollect) { $r.Text = "$when $([char]0x00B7) -NoCollect" }
    elseif ($Period.EndMs -le $last) { $r.Text = "$when $([char]0x00B7) the period is complete" }
    elseif ($NowMs - $last -le [long]$maxAge * 60000) { }
    elseif ($maxAge -eq 0) { $r.Text = "$when $([char]0x00B7) add -Collect to read the new log lines first" }
    else { $r.Collect = $true; $r.Text = "$when, more than $maxAge min (Report.MaxDataAgeMinutes): the new log lines are read first" }
    return $r
}

$script:UpgradeLockWaitSeconds = 120

function Write-ExlUpgradeAnnouncement {
    <#
    .SYNOPSIS
        Before a writable open: what the upgrade of an older database will do, in the console and the log (the changes, the size, an estimate).
        Nothing is asked and nothing changes: the run goes on and upgrades the database once. Store.PendingUpgrade answers without writing;
        an engine without it, a current database or a plan that cannot be read print nothing.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $method = [ExchangeLogReport.Store].GetMethod('PendingUpgrade', [Reflection.BindingFlags]'Public,Static', $null, [Type[]]@([string]), $null)
    if (-not $method) { return }
    try { $plan = $method.Invoke($null, @($Path)) }
    catch { Write-ExlLog 'WARN' "The pending upgrade of the database could not be read: $($_.Exception.InnerException.Message ?? $_.Exception.Message)"; return }
    if ($null -eq $plan) { return }
    $text = Get-ExlUpgradeAnnouncement -Plan $plan
    Write-ExlItem Info $text.Title -Icon Database
    foreach ($line in $text.Details) { Write-ExlDetail $line }
    Write-ExlDetail 'Nothing is asked: the run goes on by itself, and a run interrupted during the upgrade resumes where it stopped.'
}

function Get-ExlUpgradeAnnouncement {
    <# The text of the announcement for one UpgradePlan of the engine: a title (schemas, size, messages, estimate) and one line per change. #>
    param([Parameter(Mandatory)]$Plan)
    $read = { param([string]$Name) $p = $Plan.PSObject.Properties[$Name]; if ($p) { $p.Value } }
    $from = & $read 'From'; $to = & $read 'To'
    $bytes = [long](& $read 'DatabaseBytes'); $messages = [long](& $read 'Messages'); $seconds = [long](& $read 'EstimatedSeconds')
    $parts = @(
        $(if ($bytes -gt 0) { Format-ExlBytes $bytes })
        $(if ($messages -gt 0) { '{0} message(s) to reconcile' -f (Format-ExlNumber $messages) })
        $(if ($seconds -gt 0) { 'about ' + (Format-ExlDuration $seconds) })
    ) | Where-Object { $_ }
    $finishing = $from -and $to -and [int]$from -eq [int]$to
    $title = if ($finishing) { 'The recomputation of the message results, interrupted by an earlier run, is finished before this run goes on' }
        elseif ($from -and $to) { "The database is upgraded from schema $from to $to before this run goes on" }
        else { 'The database is upgraded before this run goes on' }
    return [pscustomobject]@{
        Title   = $title + $(if ($parts) { ' (' + ($parts -join " $([char]0x00B7) ") + ')' } else { '' }) + '.'
        Details = [string[]]@(@(& $read 'Changes') | Where-Object { $_ } | ForEach-Object { [string]$_ })
    }
}

function Open-ExlStore {
    <#
    .SYNOPSIS
        Opens the database. -ReadOnly (reports, -Mode Status): a database of an older version is upgraded once first, as a collection would do it;
        that upgrade takes the collector lock, so it never runs beside a collection: it waits for a running collection up to
        $script:UpgradeLockWaitSeconds (120 s), then stops with a message.
    #>
    param([Parameter(Mandatory)]$Settings, [switch]$ReadOnly)
    $path = $Settings.Storage.DatabasePath
    if ($ReadOnly -and -not (Test-Path -LiteralPath $path)) { throw "The database does not exist yet: $path. Run a collection first (-Mode Collect)." }
    # The recomputation that follows an in-place upgrade honours Collection.DeferRollups, like the message rollups.
    $defer = [ExchangeLogReport.Store].GetField('DeferSchema14Recompute', [Reflection.BindingFlags]'Public,Static')
    if ($defer -and $Settings.PSObject.Properties['Collection'] -and $Settings.Collection -and $Settings.Collection.PSObject.Properties['DeferRollups']) {
        $defer.SetValue($null, [string]$Settings.Collection.DeferRollups -ne 'Never')
    }
    elseif ($defer -and $Settings -is [System.Collections.IDictionary] -and $Settings['Collection']) {
        $defer.SetValue($null, [string]$Settings['Collection']['DeferRollups'] -ne 'Never')
    }
    if (-not $ReadOnly -and (Test-Path -LiteralPath $path -PathType Leaf)) { Write-ExlUpgradeAnnouncement -Path $path }
    # A new installation: the folder of the database is created already restricted to the administrators and SYSTEM (and the collector).
    if (-not $ReadOnly) { [void](New-ExlProtectedFolder -Path ([IO.Path]::GetDirectoryName($path)) -Kind data -Settings $Settings) }
    # The temporary files of SQLite go inside that protected folder (Storage.TempFolder), not to the temporary folder of the account.
    $tempField = [ExchangeLogReport.Store].GetField('TempDirectory', [Reflection.BindingFlags]'Public,Static')
    if ($tempField) { $tempField.SetValue($null, (Get-ExlTempFolder -Settings $Settings)) }
    if ($ReadOnly -and [ExchangeLogReport.Store]::RequiresUpgrade($path)) {
        $wait = $script:UpgradeLockWaitSeconds
        Write-ExlUpgradeAnnouncement -Path $path
        Write-ExlLog 'INFO' "The database was written by an earlier version: it is upgraded once before it is read (collector lock, waiting up to $wait s for a running collection)."
        $lock = Enter-ExlLock -Path ($path + '.lock') -TimeoutSeconds $wait -BusyMessage ('The database must be upgraded once for this version before it can be read, and a collection is running ({0}). Run this command again when the collection has finished.')
        try { return [ExchangeLogReport.Store]::new($path, $true, $script:ToolVersion) }
        finally { Exit-ExlLock $lock }
    }
    $store = [ExchangeLogReport.Store]::new($path, [bool]$ReadOnly, $script:ToolVersion)
    # The expiry time of a waiting message is kept in the database: the collection, the portal and the report read the results with the same one.
    if (-not $ReadOnly) {
        $hours = if ($Settings -is [System.Collections.IDictionary]) { if ($Settings['Collection']) { $Settings['Collection']['MessageExpiryHours'] } }
                 elseif ($Settings.PSObject.Properties['Collection'] -and $Settings.Collection -and $Settings.Collection.PSObject.Properties['MessageExpiryHours']) { $Settings.Collection.MessageExpiryHours }
        if ($hours) { $store.SetMessageExpiry([long]$hours * 3600000L) }
    }
    return $store
}

function Resolve-ExlFailureMessage {
    <#
        The text of a failure for the console and the log. A full disk is recognised by its error code, never by its message: SQLite error 13
        (SQLITE_FULL) and the Windows errors ERROR_DISK_FULL (HRESULT 0x80070070) and ERROR_HANDLE_DISK_FULL (0x80070027) in the chain of
        inner exceptions. Any other failure keeps its own message.
    #>
    param([Parameter(Mandatory)][Exception]$Exception, [string]$DatabasePath)
    $current = $Exception
    for ($depth = 0; $null -ne $current -and $depth -lt 8; $depth++) {
        $code = $current.PSObject.Properties['SqliteErrorCode']
        if ($code -and ([int]$code.Value -band 0xFF) -eq 13) {
            $where = if ($DatabasePath) { " ($DatabasePath)" } else { '' }
            return "The volume that holds the database is full$where. Free some space on it and run again: the database is not damaged and the next run resumes where this one stopped."
        }
        if ($current -is [IO.IOException] -and $current.HResult -in -2147024784, -2147024857) {
            return 'The disk is full: a file could not be written. Free some space on the volume of the database, the logs or the reports and run again.'
        }
        $current = $current.InnerException
    }
    # The folder of the database is restricted to the administrators and this console is not elevated: say so, rather than "unable to open database file".
    if ($DatabasePath -and -not (Test-ExlElevated)) {
        $folder = try { [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($DatabasePath)) } catch { $null }
        $denied = $false
        if ($folder -and (Test-Path -LiteralPath $folder -PathType Container -ErrorAction SilentlyContinue)) {
            try { [void][IO.Directory]::EnumerateFileSystemEntries($folder).GetEnumerator().MoveNext() } catch [UnauthorizedAccessException] { $denied = $true } catch { }
        }
        if ($denied) { return "This folder is restricted to administrators: start this command from an elevated console. ($folder)" }
    }
    return $Exception.Message
}

#endregion

#region 4. Command line and periods ---------------------------------------------------------------

function Get-ExlIgnoredParameter {
    <#
    .SYNOPSIS
        Parameters of the command line that the mode does not use, one sentence per group with the reason:
        a parameter is never ignored silently (the script shows these sentences as warnings).
          period      -Range -Month -Date -Start -End        -Mode Report only
          report      -ReportType -User -Include*Details      -Mode Report only
                      -OutputPath -HtmlLayout -Collect -NoCollect -Anonymised
          servers     -Server                                 -Mode Report and Collect
          discovery   -ConnectTo                              -Mode Discover only
          credential  -Credential                             -Mode Discover and MailCheck
          tasks       -CreateTasks                            -Mode Status only
          mail        -SendMail                               -Mode Report only
    #>
    param([Parameter(Mandatory)][ValidateSet('Report', 'Collect', 'Status', 'Discover', 'MailCheck', 'MailTest')][string]$Mode, [string[]]$Name)
    # MailTest is the deprecated name of MailCheck.
    if ($Mode -eq 'MailTest') { $Mode = 'MailCheck' }
    $groups = @(
        @{ Names = 'Range', 'Month', 'Date', 'Start', 'End'; Modes = @('Report'); Why = @{
                Collect  = 'a collection reads every new log line, whatever its date; the period only selects what the report shows (-Mode Report)'
                Status   = '-Mode Status describes the whole database, whatever the period'
                Discover = '-Mode Discover reads no log line, it only finds the log folders'
                MailCheck = '-Mode MailCheck only sends a test message' } }
        @{ Names = 'ReportType', 'User', 'IncludeRoutingDetails', 'IncludeSessionDetails', 'OutputPath', 'HtmlLayout', 'Collect', 'NoCollect', 'SendMail', 'Anonymised'; Modes = @('Report'); Why = 'used by -Mode Report only' }
        @{ Names = 'Server'; Modes = 'Report', 'Collect'; Why = @{
                Status   = '-Mode Status describes the whole database'
                Discover = '-Mode Discover reads the settings of every Exchange server'
                MailCheck = '-Mode MailCheck reads no log' } }
        @{ Names = @('CreateTasks', 'VerifyIntegrity', 'RestorePermissions'); Modes = @('Status'); Why = 'used by -Mode Status only' }
        @{ Names = @('ConnectTo'); Modes = @('Discover'); Why = 'used by -Mode Discover only' }
        @{ Names = @('Credential'); Modes = 'Discover', 'MailCheck'; Why = 'used by -Mode Discover (remote PowerShell) and -Mode MailCheck (account of the SMTP server) only' }
    )
    foreach ($g in $groups) {
        if ($Mode -in $g.Modes) { continue }
        $hit = @($g.Names | Where-Object { $_ -in $Name })
        if (-not $hit.Count) { continue }
        $why = if ($g.Why -is [hashtable]) { $g.Why[$Mode] } else { $g.Why }
        '{0} ignored with -Mode {1}: {2}.' -f (($hit | ForEach-Object { "-$_" }) -join ', '), $Mode, $why
    }
}

function Resolve-ExlRange {
    <#
    .SYNOPSIS
        Range of the report from the command line. A period parameter selects its range on its own:
        -Start / -End Custom, -Month Month, -Date Day. Without one: -Range, else the default range.
        A period parameter is never ignored: with another -Range, or with the parameter of another range,
        it is an error.
    #>
    param([string]$Range, [string]$Month, [string]$Date, [string]$Start, [string]$End, [Parameter(Mandatory)][string]$Default)
    $given = [ordered]@{}
    if ($Start -or $End) { $given['Custom'] = '-Start / -End' }
    if ($Month) { $given['Month'] = '-Month' }
    if ($Date) { $given['Day'] = '-Date' }
    if ($given.Count -gt 1) { throw ('{0} each define the period of the report: use only one of them.' -f (@($given.Values) -join ' and ')) }
    if (-not $given.Count) { return $(if ($Range) { $Range } else { $Default }) }
    $implied = @($given.Keys)[0]
    if ($Range -and $Range -ne $implied) {
        $verb = if ($implied -eq 'Custom') { 'define' } else { 'defines' }
        throw ('{0} {1} the period of the report (-Range {2}) and cannot be combined with -Range {3}: remove -Range {3}.' -f $given[$implied], $verb, $implied, $Range)
    }
    return $implied
}

function ConvertTo-ExlUnixMs {
    <# Text date -> Unix ms. Without an explicit offset (Z, +02:00) the date is read in the report time zone. #>
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][TimeZoneInfo]$Zone)
    $culture = [Globalization.CultureInfo]::InvariantCulture
    if ($Text -match '(Z|[+-]\d{2}:?\d{2})$') { return [DateTimeOffset]::Parse($Text, $culture).ToUnixTimeMilliseconds() }
    $formats = [string[]]@('yyyy-MM-dd', 'yyyy-MM-dd HH:mm', 'yyyy-MM-ddTHH:mm', 'yyyy-MM-dd HH:mm:ss', 'yyyy-MM-ddTHH:mm:ss')
    $local = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Text, $formats, $culture, [Globalization.DateTimeStyles]::None, [ref]$local)) {
        throw "Invalid date '$Text'. Use yyyy-MM-dd, 'yyyy-MM-dd HH:mm' or an ISO 8601 value with an offset."
    }
    return [ExchangeLogReport.TimeUtil]::LocalToUnixMs($local, $Zone)
}

function Resolve-ExlPeriod {
    <#
    .SYNOPSIS
        Converts a range name into a [start, end) period in Unix milliseconds. The end is never later than now.
        Last24Hours / Last7Days / Last30Days, PreviousMonth, Month (-Month yyyy-MM), Day (-Date yyyy-MM-dd), Custom (-Start / -End).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Last24Hours', 'Last7Days', 'Last30Days', 'PreviousMonth', 'Month', 'Day', 'Custom')][string]$Range,
        [string]$Month, [string]$Date, [string]$Start, [string]$End,
        [Parameter(Mandatory)][TimeZoneInfo]$Zone,
        [DateTimeOffset]$Now = [DateTimeOffset]::UtcNow
    )
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $nowMs = $Now.ToUnixTimeMilliseconds(); $nowMs -= $nowMs % 1000
    $day = 86400000L
    switch ($Range) {
        'Last24Hours' { $s = $nowMs - $day; $e = $nowMs }
        'Last7Days' { $s = $nowMs - 7 * $day; $e = $nowMs }
        'Last30Days' { $s = $nowMs - 30 * $day; $e = $nowMs }
        'PreviousMonth' {
            $local = [TimeZoneInfo]::ConvertTime($Now, $Zone).DateTime
            $first = [datetime]::new($local.Year, $local.Month, 1).AddMonths(-1)
            $s = [ExchangeLogReport.TimeUtil]::LocalToUnixMs($first, $Zone)
            $e = [ExchangeLogReport.TimeUtil]::LocalToUnixMs($first.AddMonths(1), $Zone)
        }
        'Month' {
            $first = [datetime]::MinValue
            if (-not $Month -or -not [datetime]::TryParseExact($Month, 'yyyy-MM', $culture, 'None', [ref]$first)) { throw '-Range Month requires -Month in the format yyyy-MM (for example -Month 2026-09).' }
            $s = [ExchangeLogReport.TimeUtil]::LocalToUnixMs($first, $Zone)
            $e = [ExchangeLogReport.TimeUtil]::LocalToUnixMs($first.AddMonths(1), $Zone)
        }
        'Day' {
            $d = [datetime]::MinValue
            if (-not $Date -or -not [datetime]::TryParseExact($Date, 'yyyy-MM-dd', $culture, 'None', [ref]$d)) { throw '-Range Day requires -Date in the format yyyy-MM-dd.' }
            $s = [ExchangeLogReport.TimeUtil]::LocalToUnixMs($d, $Zone)
            $e = [ExchangeLogReport.TimeUtil]::LocalToUnixMs($d.AddDays(1), $Zone)
        }
        'Custom' {
            if (-not $Start -or -not $End) { throw '-Range Custom requires -Start and -End.' }
            $s = ConvertTo-ExlUnixMs $Start $Zone
            $e = ConvertTo-ExlUnixMs $End $Zone
        }
    }
    if ($e -gt $nowMs) { $e = $nowMs }
    if ($e -le $s) { throw "The requested period is empty or in the future ($Range)." }
    [pscustomobject]@{ Range = $Range; StartMs = [long]$s; EndMs = [long]$e }
}

#endregion

#region 5. Sources --------------------------------------------------------------------------------

function Get-ExlSources {
    <#
    .SYNOPSIS
        Lists the log folders to read for one server, as (Kind, Role, Label, Folder, Filter, Recurse, PathKey, Optional) entries.
          HttpProxy    <HttpProxyPath>\<protocol>\*.log
          Iis          <IisFrontEndPath>\*.log (front end: Default Web Site, W3SVC1 by default)
                       + the folder of each custom IIS site hosting front-end Exchange virtual directories
          SmtpReceive  <FrontEnd|Hub|Mailbox>ReceivePath (Mailbox: with the Delivery and Submission sub-folders)
          SmtpSend     <FrontEnd|Hub|Mailbox>SendPath
          Tracking     <MessageTrackingPath>\MSGTRK*.log (hub, delivery, submission, moderation)
          MapiBackEnd  <MapiHttpPath>\*.log (Outlook MAPI over HTTP, back end)
          EasBackEnd   <IisBackEndPath>\*.log (Exchange Back End web site: ActiveSync results)
                       + the folder of each custom back-end IIS site hosting ActiveSync
          Imap4, Pop3  <ImapLogPath>, <PopLogPath> (optional: protocol logging must be enabled)
          QueueLog     <QueueLogPath>\TRANSPORTQUEUE*.LOG (Sources.QueueLog)
          Connectivity <ConnectivityLogPath>\CONNECTLOG*.LOG (Sources.ConnectivityLog)
          PerfLog      <PerformanceLogPath>\*.blg (Sources.PerformanceLog, off by default)
          EwsBackEnd   <EwsLogPath>\*.log (Sources.EwsBackEnd = Auto; Conditional: planned only while Collection.ResolveSids is on, and read by the engine only when it needs the evidence)
        Edge Transport server (Role Edge): SmtpReceive <EdgeReceivePath>, SmtpSend <EdgeSendPath>,
        Tracking and Connectivity (<TransportLogPath>\Edge\Connectivity) only; it has no client access, and
        Sources.TransportRoles does not apply to it.
        Optional: the folder may not exist yet (logging off or never used, custom site without traffic).
    #>
    param([Parameter(Mandatory)]$Server, [Parameter(Mandatory)]$Settings)
    $src = $Settings.Sources
    $list = [Collections.Generic.List[object]]::new()
    $add = { param($Kind, $Role, $Label, $Key, $Filter, $Recurse, $Folder = $null, [bool]$Conditional = $false) $list.Add([pscustomobject]@{ Kind = $Kind; Role = $Role; Label = $Label; Folder = $(if ($Folder) { $Folder } else { $Server.$Key }); Filter = $Filter; Recurse = $Recurse; PathKey = $Key; Optional = $Kind -in $script:OptionalKinds; Conditional = $Conditional }) }
    # The connectivity log of an Edge Transport server is in its own folder; a role detected after the paths were derived changes the default.
    $connectivityFolder = {
        $derived = $Server.PSObject.Properties['Origin'] -and $Server.Origin -and $Server.Origin['ConnectivityLogPath'] -in 'Default', 'ConfigurationRoot'
        if ((Test-ExlEdgeServer $Server) -and $derived -and $Server.PSObject.Properties['TransportLogPath']) { return Join-ExlPath $Server.TransportLogPath 'Edge\Connectivity' }
        return $Server.ConnectivityLogPath
    }
    if (Test-ExlEdgeServer $Server) {
        if ($src.SmtpReceive) { & $add 'SmtpReceive' 'Edge' 'SMTP in (Edge)' 'EdgeReceivePath' '*.log' $true }
        if ($src.SmtpSend) { & $add 'SmtpSend' 'Edge' 'SMTP out (Edge)' 'EdgeSendPath' '*.log' $true }
        if ($src.MessageTracking) { & $add 'Tracking' $null 'Tracking' 'MessageTrackingPath' 'MSGTRK*.log' $false }
        if ($src.ConnectivityLog) { & $add 'Connectivity' 'Edge' 'Connectivity (Edge)' 'ConnectivityLogPath' 'CONNECTLOG*.LOG' $false (& $connectivityFolder) }
        if ($src.PerformanceLog) { & $add 'PerfLog' $null 'Performance log' 'PerformanceLogPath' '*.blg' $false }
        return $list.ToArray()
    }
    $custom = {
        param($Kind, $Role, [scriptblock]$Where)
        foreach ($c in @($Server.IisCustomSites | Where-Object { $_ -and $_.Role -eq $Role } | Where-Object $Where)) {
            $label = 'IIS ' + $(if ($c.Name.Length -gt 15) { $c.Name.Substring(0, 14) + [char]0x2026 } else { $c.Name })
            $list.Add([pscustomobject]@{ Kind = $Kind; Role = $null; Label = $label; Folder = $c.Folder; Filter = '*.log'; Recurse = $false; PathKey = 'IisCustomSites'; Optional = $true; Site = $c.Name })
        }
    }
    $appSources = @($Server.ApplicationLogSources)
    $folderKey = { param([string]$Folder) (ConvertTo-ExlRemotePath -Server $Server.Name -Path $Folder).TrimEnd('\') }
    if ($src.HttpProxy) {
        & $add 'HttpProxy' $null 'HttpProxy' 'HttpProxyPath' '*.log' $true
        if ('HttpProxy' -notin $Server.ApplicationLogForcedKinds) {
            $apps = @($appSources | Where-Object Kind -eq 'HttpProxy')
            if ($apps.Count -and -not @($apps | Where-Object { -not $_.Customized }).Count) { $list[$list.Count - 1].Optional = $true }
            foreach ($a in $apps | Sort-Object { $_.Folder.Length }) {
                $key = & $folderKey $a.Folder
                $covered = @($list | Where-Object {
                    $_.Kind -eq 'HttpProxy' -and ($key -eq (& $folderKey $_.Folder) -or
                        ($_.Recurse -and $key.StartsWith((& $folderKey $_.Folder) + '\', [StringComparison]::OrdinalIgnoreCase)))
                })
                if ($covered.Count) { continue }
                # A customized parent folder covers a previously added child folder too.
                for ($i = $list.Count - 1; $i -ge 0; $i--) {
                    if ($list[$i].Kind -eq 'HttpProxy' -and (& $folderKey $list[$i].Folder).StartsWith($key + '\', [StringComparison]::OrdinalIgnoreCase)) { $list.RemoveAt($i) }
                }
                $list.Add([pscustomobject]@{ Kind = 'HttpProxy'; Role = $null; Label = "HttpProxy $($a.Protocol)"; Folder = $a.Folder
                        Filter = '*.log'; Recurse = $true; PathKey = 'ApplicationLogSources'; Optional = -not $a.Customized })
            }
        }
    }
    if ($src.IisFrontEnd) {
        & $add 'Iis' $null 'IIS front end' 'IisFrontEndPath' '*.log' $false
        & $custom 'Iis' 'FrontEnd' { $_.Folder -ne $Server.IisFrontEndPath }
    }
    if ($src.MapiBackEnd) {
        & $add 'MapiBackEnd' $null 'MAPI back end' 'MapiHttpPath' '*.log' $false
        if ('MapiBackEnd' -notin $Server.ApplicationLogForcedKinds) {
            foreach ($a in $appSources | Where-Object Kind -eq 'MapiBackEnd') {
                $existing = @($list | Where-Object { $_.Kind -eq 'MapiBackEnd' -and (& $folderKey $_.Folder) -eq (& $folderKey $a.Folder) })
                if ($existing.Count) { if ($a.Customized) { $existing[0].Optional = $false }; continue }
                $list.Add([pscustomobject]@{ Kind = 'MapiBackEnd'; Role = $null; Label = 'MAPI ' + $a.Application.TrimEnd('/').Split('/')[-1]; Folder = $a.Folder
                        Filter = '*.log'; Recurse = $false; PathKey = 'ApplicationLogSources'; Optional = -not $a.Customized })
            }
        }
    }
    if ($src.EasBackEnd) {
        & $add 'EasBackEnd' $null 'EAS back end (IIS)' 'IisBackEndPath' '*.log' $false
        & $custom 'EasBackEnd' 'BackEnd' { $_.Folder -ne $Server.IisBackEndPath -and $_.Vdirs -match '(^|, )Microsoft-Server-ActiveSync(,|$)' }
    }
    if ($src.PopImap) {
        & $add 'Imap4' $null 'IMAP4' 'ImapLogPath' '*.log' $false
        & $add 'Pop3' $null 'POP3' 'PopLogPath' '*.log' $false
    }
    foreach ($role in $src.TransportRoles) {
        if ($src.SmtpReceive) { & $add 'SmtpReceive' $role "SMTP in ($role)" "$($role)ReceivePath" '*.log' $true }
        if ($src.SmtpSend) { & $add 'SmtpSend' $role "SMTP out ($role)" "$($role)SendPath" '*.log' $true }
    }
    if ($src.MessageTracking) { & $add 'Tracking' $null 'Tracking' 'MessageTrackingPath' 'MSGTRK*.log' $false }
    if ($src.QueueLog) { & $add 'QueueLog' $null 'Queue log' 'QueueLogPath' 'TRANSPORTQUEUE*.LOG' $false }
    if ($src.ConnectivityLog) { & $add 'Connectivity' $null 'Connectivity log' 'ConnectivityLogPath' 'CONNECTLOG*.LOG' $false }
    if ($src.PerformanceLog) { & $add 'PerfLog' $null 'Performance log' 'PerformanceLogPath' '*.blg' $false }
    # Auto: a conditional source, read only for the identities that need it. The collection plans it while Collection.ResolveSids is on.
    if ($src.EwsBackEnd -eq 'Auto') { & $add 'EwsBackEnd' $null 'EWS back end' 'EwsLogPath' '*.log' $false $null $true }
    return $list.ToArray()
}

function Test-ExlStaleSource {
    <#
    .SYNOPSIS
        Age of the newest file of a source that Exchange writes all the time (HttpProxy, IIS front and
        back end), when it is older than Collection.StaleSourceHours: logging stopped, or the logs were
        moved and the tool still reads the old folder. Returns $null when the source is not stale.
    #>
    param([Parameter(Mandatory)]$Source, [Parameter(Mandatory)]$Plan, [Parameter(Mandatory)]$Settings)
    $hours = $Settings.Collection.StaleSourceHours
    if ($hours -le 0 -or $Source.Kind -notin $script:AlwaysActiveKinds -or ($Source.PSObject.Properties['Optional'] -and $Source.Optional)) { return $null }
    if (-not $Plan.Total) { return 'no log file' }
    $age = [DateTime]::UtcNow - $Plan.Newest
    if ($age.TotalHours -lt $hours) { return $null }
    return 'newest file ' + (Format-ExlDuration $age.TotalSeconds) + ' old'
}

function Test-ExlServerAccess {
    <# Checks that the log folders of a server can be read; returns the list of problems. #>
    param([Parameter(Mandatory)]$Server, [Parameter(Mandatory)]$Settings)
    $problems = [Collections.Generic.List[string]]::new()
    foreach ($s in Get-ExlSources $Server $Settings) {
        if (-not (Test-Path -LiteralPath $s.Folder -PathType Container -ErrorAction SilentlyContinue) -and -not $s.Optional) {
            $problems.Add("$($s.Label): folder not found or not readable ($($s.Folder))")
        }
    }
    return $problems.ToArray()
}

function Get-ExlPathOrigin {
    <# One phrase telling where the log paths of a server come from (shown by the access check). #>
    param([Parameter(Mandatory)]$Server)
    $origins = @($Server.Origin.Values)
    $configured = 'Configuration' -in $origins -or 'ConfigurationRoot' -in $origins
    if ('Discover' -in $origins) { return 'paths from -Mode Discover' + $(if ($configured) { ' and the configuration' } else { '' }) }
    if ($configured) { return 'paths set in the configuration' }
    if ('IIS' -in $origins) { return 'IIS folders from applicationHost.config, other default paths: run -Mode Discover to check them' }
    return 'default paths: run -Mode Discover to check them'
}

function Test-ExlEdgeServer {
    <# $true for an Edge Transport server (Role Edge): SMTP protocol logs and message tracking only. #>
    param([Parameter(Mandatory)]$Server)
    return [bool]($Server.PSObject.Properties['Role'] -and $Server.Role -eq 'Edge')
}

function Resolve-ExlServerRole {
    <#
    .SYNOPSIS
        Exchange role of a server for the collection and the report: Mailbox, or Edge (Edge Transport server: no IIS,
        HttpProxy, MAPI, ActiveSync, POP3 or IMAP4, only the SMTP protocol logs and message tracking).
        A Role set in the Servers block or recorded by -Mode Discover is kept. Otherwise it is detected:
          this computer     registry key HKLM:\SOFTWARE\Microsoft\ExchangeServer\v15\EdgeTransportRole
          another server    AD LDS folder of the Edge role (<ExchangePath>\TransportRoles\data\Adam)
                            and no client access folder (<ExchangePath>\FrontEnd\HttpProxy)
          -Store (report)   the other servers are not contacted: Edge SMTP logs already collected
                            (role Edge in smtp_transaction, or files of an Edge\ProtocolLog folder)
                            and no client access log collected for the server.
        A folder that cannot be read counts as absent (Mailbox). Sets Role and RoleOrigin (Detected)
        on the server object and returns the role.
    #>
    param([Parameter(Mandatory)]$Server, [switch]$Local, $Store)
    if ($Server.RoleOrigin -in 'Configuration', 'Discover') { return $Server.Role }
    $how = $null
    if ($Local) {
        if (Test-Path -LiteralPath $script:EdgeRoleKey) { $how = "registry key $script:EdgeRoleKey" }
    }
    elseif ($Store) {
        $sql = "SELECT (SELECT COUNT(*) FROM smtp_transaction WHERE server = @s AND role = 'Edge') + " +
               "(SELECT COUNT(*) FROM source_file WHERE server = @s AND kind IN ('SmtpReceive', 'SmtpSend') AND path LIKE '%\Edge\ProtocolLog\%'), " +
               "(SELECT COUNT(*) FROM source_file WHERE server = @s AND kind IN ('HttpProxy', 'Iis', 'MapiBackEnd', 'EasBackEnd', 'Imap4', 'Pop3'))"
        $row = $Store.Query($sql, @{ s = $Server.Name }).Rows[0]
        if ([long]$row[0] -gt 0 -and [long]$row[1] -eq 0) { $how = 'Edge SMTP logs and no client access log in the database' }
    }
    elseif ((Test-Path -LiteralPath (Join-ExlPath $Server.ExchangePath 'TransportRoles\data\Adam') -PathType Container -ErrorAction SilentlyContinue) -and
            -not (Test-Path -LiteralPath (Join-ExlPath $Server.ExchangePath 'FrontEnd\HttpProxy') -PathType Container -ErrorAction SilentlyContinue)) {
        $how = "$($Server.ExchangePath)\TransportRoles\data\Adam without FrontEnd\HttpProxy"
    }
    if ($how) {
        $Server.Role = 'Edge'
        $Server.RoleOrigin = 'Detected'
        Write-ExlLog 'INFO' "$($Server.Name): Edge Transport server detected ($how)."
    }
    return $Server.Role
}

#endregion

#region 6. Collection -----------------------------------------------------------------------------

function New-ExlCollector {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][long]$RunId)
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $o = [ExchangeLogReport.CollectorOptions]::new()
    $o.Zone = $Settings.Zone
    $o.RunId = $RunId
    $o.NowMs = $now
    $o.RetentionCutoffMs = $now - [long]$Settings.Storage.RetentionDays * 86400000
    $o.DetailCutoffMs = $now - [long]$Settings.Storage.DetailRetentionDays * 86400000
    $o.RecoveryWindowMs = [long]$Settings.Collection.RecoveryWindowMinutes * 60000
    $o.SmtpIdleMs = [long]$Settings.Collection.SmtpSessionIdleMinutes * 60000
    $o.StoreAllRequests = $Settings.Collection.StoreAllRequests
    $o.FullDetailUsers = $Settings.Collection.FullDetailUsers
    $o.SystemUserPatterns = $Settings.Noise.SystemUserPatterns
    $o.ProbeUserAgentPatterns = $Settings.Noise.ProbeUserAgentPatterns
    $o.ProbeUrlPatterns = $Settings.Noise.ProbeUrlPatterns
    $o.ProbeSenderPatterns = $Settings.Noise.ProbeSenderPatterns
    $o.ExcludedClientIps = $Settings.Noise.ExcludedClientIps
    $o.IgnoredTrackingEvents = $Settings.Noise.IgnoredTrackingEvents
    $o.SessionIdleMs = [long]$Settings.Collection.SessionIdleMinutes * 60000
    $o.SlowRequestMs = [long]$Settings.Collection.SlowRequestMs
    $o.LongRunningPatterns = $Settings.Collection.LongRunningPatterns
    $o.SessionDetailRequests = $Settings.Collection.SessionDetailRequests
    $o.MaxSegmentSteps = $Settings.Collection.MaxSessionSteps
    $o.Parallelism = $Settings.Collection.Parallelism
    $o.MaxFilesPerServer = $Settings.Collection.MaxFilesPerServer
    $o.DeferRollups = [ExchangeLogReport.DeferRollupsMode]$Settings.Collection.DeferRollups
    if ($null -ne $Settings.Collection.ResolveSids) { $o.ResolveSids = [bool]$Settings.Collection.ResolveSids }
    if ($null -ne $Settings.Collection.EvidenceRescanMBPerRun) { $o.EvidenceRescanBytesPerRun = [long]$Settings.Collection.EvidenceRescanMBPerRun * 1MB }
    # The external status of a message: the domains and Send connectors that stay inside, and every configured server (collected servers).
    if ($Settings.Collection.InternalDomains) { $o.InternalDomains = [string[]]@($Settings.Collection.InternalDomains) }
    if ($Settings.Collection.InternalConnectors) { $o.InternalConnectors = [string[]]@($Settings.Collection.InternalConnectors) }
    $o.ConfiguredServers = [string[]]@($Settings.Servers | ForEach-Object Name)
    if ($Settings.Collection.IdentityMap -and $Settings.Collection.IdentityMap.Count) {
        $manual = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
        foreach ($k in $Settings.Collection.IdentityMap.Keys) { $manual[$k] = $Settings.Collection.IdentityMap[$k] }
        $o.ManualIdentities = $manual
    }
    # Options of the transport history, the SMTP statistics and the message results: set when this engine has the field (see Set-ExlOption).
    $extra = Get-ExlCollectorOption -Settings $Settings -NowMs $now
    foreach ($name in $extra.Keys) { [void](Set-ExlOption -Options $o -Name $name -Value $extra[$name]) }
    return [ExchangeLogReport.Collector]::new($Store, $o)
}

function Get-ExlCollectorOption {
    <# The collector options that the transport history, SMTP statistics and message results read from the configuration, by the name of the CollectorOptions field. #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][long]$NowMs)
    return [ordered]@{
        SmtpConnectionCounts    = [bool]$Settings.Collection.SmtpConnectionCounts
        TlsDetail               = [bool]$Settings.Collection.TlsDetail
        TrackingCustomData      = [bool]$Settings.Collection.TrackingCustomData
        EwsEvidenceBytesPerRun  = [long]$Settings.Collection.EwsEvidenceMBPerRun * 1MB
        MessageExpiryMs         = [long]$Settings.Collection.MessageExpiryHours * 3600000L
        QueueDetailCutoffMs     = $NowMs - [long]$Settings.Storage.QueueDetailRetentionDays * 86400000L
        QueueCutoffMs           = $NowMs - [long]$Settings.Storage.QueueRetentionDays * 86400000L
        PerfLogWorkFolder       = Get-ExlTempFolder -Settings $Settings
    }
}

function Set-ExlOption {
    <#
    .SYNOPSIS
        Sets one field of an engine options object (CollectorOptions, ReportRequest) when this engine has that field, and returns
        whether it did. An option that the engine does not know is left alone: the host and the engine are compiled apart, and a host
        setting must not stop a run on an engine that predates the field.
    #>
    param([Parameter(Mandatory)]$Options, [Parameter(Mandatory)][string]$Name, [AllowNull()]$Value)
    $property = $Options.PSObject.Properties[$Name]
    if (-not $property -or -not $property.IsSettable) { return $false }
    $property.Value = $Value
    return $true
}

function Invoke-ExlCollection {
    <#
    .SYNOPSIS
        Reads the new part of the log files of every server into the database. The folders of every server are
        listed in parallel, then the files are read by Collection.Parallelism threads at the same time (every
        server and source together) and written by one thread in batched transactions. One table row per server
        and source, printed when its last file is saved; a progress bar for the whole collection. Returns the totals.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][long]$RunId, [object[]]$Servers)
    if (-not $Servers) { $Servers = $Settings.Servers }
    $collector = New-ExlCollector -Store $Store -Settings $Settings -RunId $RunId
    $identityLog = { foreach ($l in $collector.TakeMessages()) { $level, $text = $l.Split('|', 2); Write-ExlLog $level $text } }
    $since = [DateTime]::UtcNow.AddDays(-$Settings.Collection.BackfillDays)
    $totals = [ordered]@{ Files = 0L; Bytes = 0L; Lines = 0L; Kept = 0L; Noise = 0L; Stored = 0L; Errors = 0L; Recovered = 0L; Seconds = 0.0; Threads = 0; Statistics = $null; Unreachable = [Collections.Generic.List[string]]::new(); Stale = [Collections.Generic.List[string]]::new(); Warnings = [Collections.Generic.List[string]]::new(); NoiseReasons = @{} }
    $clock = [Diagnostics.Stopwatch]::StartNew()

    # ---- plan: the folders of every server, listed in parallel ------------------------------------------------
    $jobs = [Collections.Generic.List[ExchangeLogReport.SourceJob]]::new()
    $sourceOf = @{}
    foreach ($server in $Servers) {
        foreach ($source in Get-ExlSources $server $Settings) {
            if ($source.PSObject.Properties['Conditional'] -and $source.Conditional -and -not $Settings.Collection.ResolveSids) { continue }
            $job = [ExchangeLogReport.SourceJob]::new()
            $job.Index = $jobs.Count; $job.Server = $server.Name; $job.Kind = $source.Kind; $job.Role = $source.Role; $job.Label = $source.Label
            $job.Folder = $source.Folder; $job.Filter = $source.Filter; $job.Recurse = [bool]$source.Recurse
            $sourceOf[$job.Index] = [pscustomobject]@{ Server = $server; Source = $source }
            $jobs.Add($job)
        }
    }
    Write-Progress -Id 1 -Activity 'Reading the new log lines' -Status ("Listing {0} log folder(s) of {1} server(s)" -f $jobs.Count, @($Servers).Count)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $collector.Plan($jobs.ToArray(), $since)
    $listedFiles = 0; $filesToRead = 0
    foreach ($job in $jobs) { $listedFiles += $job.Total; $filesToRead += $job.Files.Count }
    Write-ExlLog 'INFO' ("Listing: {0} folder(s), {1} file(s), {2} to read, in {3:0.0} s" -f $jobs.Count, $listedFiles, $filesToRead, $watch.Elapsed.TotalSeconds)
    Write-Progress -Id 1 -Activity 'Reading the new log lines' -Completed
    # The SIDs stored as logged that the logs name: the next part of the evidence scan of the lines collected while no evidence was gathered (only
    # in the log folders the listing found), then their rows renamed, before the new lines.
    $collector.PrepareIdentities()
    & $identityLog

    Write-ExlTableRow -Header
    $staleOf = @{}
    $toRead = [Collections.Generic.List[ExchangeLogReport.SourceJob]]::new()
    foreach ($job in $jobs) {
        $server = $sourceOf[$job.Index].Server; $source = $sourceOf[$job.Index].Source
        if (-not $job.FolderFound) {
            # SMTP, MAPI, POP and IMAP protocol log folders exist only where protocol logging is enabled (or has been used);
            # IIS creates the folder of a site at its first request.
            if ($source.Optional) {
                Write-ExlLog $(if ($source.Kind -in $script:AdditionalKinds -and $source.Kind -ne 'EwsBackEnd') { 'WARN' } else { 'INFO' }) "$($server.Name) $($source.Label): no folder ($($source.Folder))"
                $disabled = ($source.Kind -eq 'Imap4' -and $server.ImapProtocolLog -eq $false) -or ($source.Kind -eq 'Pop3' -and $server.PopProtocolLog -eq $false)
                if (-not $disabled) { Write-ExlTableRow -Status Skip -Server $server.Name -Source $source.Label -Files '-' -Read '-' -Lines 0 -Kept 0 -Noise '-' -Duration 'no folder' -Rate '' }
                continue
            }
            Write-ExlTableRow -Status Fail -Server $server.Name -Source $source.Label -Files '-' -Read '-' -Lines 0 -Kept 0 -Noise '-' -Duration 'not found' -Rate ''
            $totals.Unreachable.Add("$($server.Name) $($source.Label): $($source.Folder)")
            continue
        }
        if ($job.ListError) { Write-ExlLog 'WARN' "$($server.Name) $($source.Label): $($source.Folder) could not be listed completely: $($job.ListError)" }
        $stale = Test-ExlStaleSource -Source $source -Plan ([pscustomobject]@{ Total = $job.Total; Newest = $job.Newest }) -Settings $Settings
        if ($stale) { $staleOf[$job.Index] = $stale; $totals.Stale.Add("$($server.Name) $($source.Label): $stale ($($source.Folder))") }
        if (-not $job.Files.Count) {
            if ($stale) { Write-ExlTableRow -Status Warn -Server $server.Name -Source $source.Label -Files "0/$($job.Total)" -Read '-' -Lines 0 -Kept 0 -Noise '-' -Duration 'stale' -Rate '' }
            elseif ($job.Total) { Write-ExlTableRow -Status Skip -Server $server.Name -Source $source.Label -Files "0/$($job.Total)" -Read '-' -Lines 0 -Kept 0 -Noise '-' -Duration 'up to date' -Rate '' }
            else { Write-ExlTableRow -Status Skip -Server $server.Name -Source $source.Label -Files '0' -Read '-' -Lines 0 -Kept 0 -Noise '-' -Duration 'no file' -Rate '' }
            continue
        }
        $toRead.Add($job)
    }

    # ---- read: one row per source as soon as its last file is saved -------------------------------------------------
    $row = {
        param($job)
        $stale = $staleOf[$job.Index]
        foreach ($kv in $job.NoiseReasons.GetEnumerator()) { $totals.NoiseReasons[$kv.Key] = [long]$totals.NoiseReasons[$kv.Key] + $kv.Value }
        if ($job.NoiseReasons.ContainsKey([ExchangeLogReport.LogLine]::TooLong)) {
            $text = "{0} line(s) longer than {1} skipped on {2} ({3}): they are not read, the collection goes on." -f (Format-ExlNumber $job.NoiseReasons[[ExchangeLogReport.LogLine]::TooLong]), (Format-ExlBytes ([ExchangeLogReport.LogLine]::MaxBytes)), $job.Server, $job.Label
            Write-ExlItem Warn $text
            $totals.Warnings.Add($text)
        }
        $totals.Stored += $job.Stored; $totals.Errors += $job.Errors
        if (-not $job.FilesRead -and -not $job.Errors) {
            # Only empty files, or files not grown since the listing (IIS writes its buffer every minute).
            Write-ExlTableRow -Status $(if ($stale) { 'Warn' } else { 'Skip' }) -Server $job.Server -Source $job.Label -Files "0/$($job.Total)" -Read '-' -Lines 0 -Kept 0 -Noise '-' -Duration $(if ($stale) { 'stale' } else { 'up to date' }) -Rate ''
            return
        }
        $noisePercent = if ($job.Lines) { '{0:0}%' -f (100.0 * $job.Noise / $job.Lines) } else { '-' }
        $seconds = $job.Seconds
        $rate = if ($seconds -gt 0) { '{0}/s' -f (Format-ExlBytes ($job.Bytes / $seconds)) } else { '' }
        Write-ExlTableRow -Status $(if ($job.Errors -or $stale) { 'Warn' } else { 'Ok' }) -Server $job.Server -Source $job.Label -Files ("{0}/{1}" -f $job.FilesRead, $job.Total) `
            -Read (Format-ExlBytes $job.Bytes) -Lines $job.Lines -Kept $job.Kept -Noise $noisePercent -Duration (Format-ExlDuration $seconds) -Rate $rate
        if ($job.Errors) { Write-ExlItem Warn ("{0} file(s) could not be read on {1} ({2}); see the log file." -f $job.Errors, $job.Server, $job.Label) }
        $totals.Files += $job.FilesRead; $totals.Bytes += $job.Bytes; $totals.Lines += $job.Lines; $totals.Kept += $job.Kept; $totals.Noise += $job.Noise
    }
    $log = { param($run) foreach ($l in $run.TakeLog()) { $level, $text = $l.Split('|', 2); Write-ExlLog $level $text } }
    if ($toRead.Count) {
        $run = $collector.Start($toRead.ToArray())
        $totals.Threads = $collector.EffectiveParallelism
        Write-ExlLog 'INFO' ("Reading {0} file(s), {1}, with {2} thread(s)" -f ($toRead | ForEach-Object { $_.Files.Count } | Measure-Object -Sum).Sum, (Format-ExlBytes (($toRead | Measure-Object PlannedBytes -Sum).Sum)), $run.Progress().Workers)
        try {
            while (-not $run.Wait(400)) {
                foreach ($job in $run.TakeFinished()) { & $row $job }
                & $log $run
                $p = $run.Progress()
                $percent = if ($p.BytesPlanned -gt 0) { [int][Math]::Min(100, 100.0 * $p.BytesDone / $p.BytesPlanned) } else { 0 }
                $speed = if ($p.Seconds -gt 0) { $p.BytesDone / $p.Seconds } else { 0 }
                $left = if ($speed -gt 0 -and $p.BytesDone -gt 0) { ' ' + [char]0x00B7 + ' ' + (Format-ExlDuration (($p.BytesPlanned - $p.BytesDone) / $speed)) + ' left' } else { '' }
                Write-Progress -Id 1 -Activity ("Reading the new log lines ({0} threads)" -f $p.Workers) -PercentComplete $percent `
                    -Status ("{0} of {1} files {2} {3} of {4} {2} {5}/s{6}" -f (Format-ExlNumber $p.FilesDone), (Format-ExlNumber $p.FilesPlanned), [char]0x00B7, (Format-ExlBytes $p.BytesDone), (Format-ExlBytes $p.BytesPlanned), (Format-ExlBytes $speed), $left) `
                    -CurrentOperation (@($p.Reading | Select-Object -First 3) -join '   ')
            }
        }
        finally {
            # Ctrl+C or an error of this loop: stop the threads before the database is closed.
            if (-not $run.Wait(0)) { $run.Stop(); [void]$run.Wait(-1) }
            Write-Progress -Id 1 -Activity 'Reading the new log lines' -Completed
        }
        foreach ($job in $run.TakeFinished()) { & $row $job }
        & $log $run
        $totals.Statistics = $run.Statistics
        Write-ExlLog 'INFO' ("Collection threads: {0}; WAL {1}" -f $run.Statistics, (Format-ExlBytes $Store.WalBytes))
        if ($run.Error) { throw ("The collection stopped: {0}" -f $run.Error.Message) }
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $totals.Recovered = $collector.Complete()
    if ($collector.RegexTimeouts) {
        $text = "{0} match(es) of the regular expressions of {1} exceeded the time limit twice: those lines were not tested by them (counted as no match, not remembered)." -f (Format-ExlNumber $collector.RegexTimeouts), (@($collector.RegexTimeoutSources) -join ', ')
        if (@($collector.RegexDroppedSources).Count) { $text += " The expression of {0} was dropped for the rest of this collection: simplify it." -f (@($collector.RegexDroppedSources) -join ', ') }
        Write-ExlItem Warn $text
        $totals.Warnings.Add($text)
    }
    Write-ExlLog 'INFO' ("Back-end IMAP/POP connections, recoveries ({0}) and identities written in {1:0.0} s; WAL {2}" -f $totals.Recovered, $watch.Elapsed.TotalSeconds, (Format-ExlBytes $Store.WalBytes))
    & $identityLog
    $identityText = Get-ExlIdentityCountText -Store $Store
    if ($identityText) { Write-ExlLog 'INFO' $identityText }
    $totals.Seconds = $clock.Elapsed.TotalSeconds
    return [pscustomobject]$totals
}

#endregion

#region 7. Report ---------------------------------------------------------------------------------

function New-ExlReport {
    <#
    .SYNOPSIS
        Builds the CSV and HTML files of a period into a new sub-folder of Report.OutputPath.
        Edge report when every server of the report (-Server, or the configuration) is an Edge Transport
        server: mail flow only (SMTP clients and destinations, messages), no client access view.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Period,
        [ValidateSet('Usage', 'Detailed')][string]$ReportType = 'Usage', [string[]]$User, [string[]]$Server, [bool]$IncludeRoutingDetails = $true, [bool]$IncludeSessionDetails = $true,
        [switch]$Anonymised, [AllowNull()]$Health)
    # Refused before anything is created: a report asked as anonymised never comes out in clear, whatever the engine supports.
    if ($Anonymised) { Assert-ExlAnonymisedAvailable }
    $zone = $Settings.Zone
    $ReportType = if ($ReportType -ieq 'Detailed') { 'Detailed' } else { 'Usage' }
    $scope = @($Settings.Servers | Where-Object { -not $Server -or $_.Name -in $Server })
    $edge = $scope.Count -gt 0 -and @($scope | Where-Object { -not (Test-ExlEdgeServer $_) }).Count -eq 0
    $stamp = (Format-ExlLocalTime $Period.StartMs $zone 'yyyyMMdd-HHmm') + '_' + (Format-ExlLocalTime $Period.EndMs $zone 'yyyyMMdd-HHmm')
    $folderName = '{0}_{1}{2}_{3}' -f $Settings.Report.FilePrefix, $(if ($edge) { 'Edge' } else { '' }), $ReportType, $stamp
    # The folder of an anonymised export is sent away with the report: it never carries the account the report was limited to.
    if ($User -and -not $Anonymised) { $folderName += '_' + (($User | ForEach-Object { ($_ -replace '[^\w@.-]', '_') }) -join '+') }
    $folderName += '_' + (Get-Date -Format 'HHmmss') + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.StartMs = $Period.StartMs; $q.EndMs = $Period.EndMs
    $q.DetailCutoffMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [long]$Settings.Storage.DetailRetentionDays * 86400000
    $q.Zone = $zone; $q.TimeZoneName = $Settings.Report.TimeZone
    $q.Users = [string[]]@($User | Where-Object { $_ }); $q.Servers = [string[]]@($Server | Where-Object { $_ })
    $q.ConfiguredServers = [string[]]@($Settings.Servers | ForEach-Object Name)
    $q.Detailed = $ReportType -eq 'Detailed'
    $q.IncludeRoutingDetails = $IncludeRoutingDetails
    $q.IncludeSessionDetails = $IncludeSessionDetails
    $q.SlowRequestMs = [long]$Settings.Collection.SlowRequestMs
    $q.WriteCsv = 'Csv' -in $Settings.Report.Formats
    $q.WriteHtml = 'Html' -in $Settings.Report.Formats
    $q.OutputFolder = Join-Path $Settings.Report.OutputPath $folderName
    $q.FilePrefix = $Settings.Report.FilePrefix
    $q.CsvDelimiter = $Settings.Report.CsvDelimiter
    $q.TemplatePath = $Settings.Report.TemplatePath
    # The templates are the verified ones when the report reads them, which can be long after the start (after a collection): compared now, and by the bytes the builder reads.
    $templateFolder = [IO.Path]::GetFullPath((Join-Path $script:ToolRoot 'templates')).TrimEnd('\') + '\'
    if ($q.TemplatePath -and [IO.Path]::GetFullPath($q.TemplatePath).StartsWith($templateFolder, [StringComparison]::OrdinalIgnoreCase)) {
        Assert-ExlVerifiedFolder -Root $script:ToolRoot -Folder 'templates' -Consequence 'the report is not written.'
        Set-ExlVerifiedTemplates -Root $script:ToolRoot -Consequence 'the report is not written.'
    }
    $q.Title = $Settings.Report.Title
    $q.Edge = $edge
    $q.EdgeServers = [string[]]@($scope | Where-Object { Test-ExlEdgeServer $_ } | ForEach-Object Name)
    if ($edge -and $q.Title -eq $script:DefaultReportTitle) { $q.Title = 'Edge Transport mail flow' }
    $q.ToolVersion = $script:ToolVersion
    $q.Generated = Format-ExlLocalTime ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) $zone 'yyyy-MM-dd HH:mm'
    $q.RecoveryWindowMs = [long]$Settings.Collection.RecoveryWindowMinutes * 60000
    $q.MaxHtmlRows = $Settings.Report.MaxHtmlRows
    $q.HtmlLayout = $Settings.Report.HtmlLayout
    $q.SingleFileMaxMB = $Settings.Report.SingleFileMaxMB
    # The work file of an anonymised report holds the rows before they are transformed: it never goes in the folder that is sent away.
    $q.ScratchFolder = if ($Anonymised -and -not $Settings.Report.ScratchFolder) { Get-ExlTempFolder -Settings $Settings } else { $Settings.Report.ScratchFolder }
    $q.MemoryBudgetMB = $Settings.Report.MemoryBudgetMB
    $q.Parallelism = $Settings.Report.Parallelism
    # Options of the new panels and of the anonymised export: set when this engine has the field (see Set-ExlOption).
    $extra = Get-ExlReportOption -Settings $Settings -Anonymised:$Anonymised
    foreach ($name in $extra.Keys) { [void](Set-ExlOption -Options $q -Name $name -Value $extra[$name]) }
    # The health of the computer for the header of the report, as the JSON text of ext.health; null when the host did not read it.
    $q.Health = if ($Health -and $Health.PSObject.Properties['Json']) { [string]$Health.Json } else { $null }
    $q.LongRunningPatterns = [string[]]@($Settings.Collection.LongRunningPatterns | Where-Object { $_ })
    $q.Progress =[Action[string]]{ param($stage) Write-ExlLog 'INFO' "Report stage: $stage" }
    try { $result = [ExchangeLogReport.ReportBuilder]::Build($Store, $q) }
    catch {
        # A report that failed leaves no folder behind: the one this call named (a unique name, under the report folder) is removed, never one that holds a reparse point.
        $failure = $_
        try {
            $created = [IO.Path]::GetFullPath($q.OutputFolder)
            $parent = [IO.Path]::GetFullPath([string]$Settings.Report.OutputPath).TrimEnd('\') + '\'
            if ($created.StartsWith($parent, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $created -PathType Container) -and
                -not (Get-ChildItem -LiteralPath $created -Force -Recurse -Attributes ReparsePoint -ErrorAction SilentlyContinue | Select-Object -First 1) -and
                -not ([IO.File]::GetAttributes($created) -band [IO.FileAttributes]::ReparsePoint)) {
                Remove-Item -LiteralPath $created -Recurse -Force -ErrorAction Stop
            }
        }
        catch { Write-ExlLog 'DEBUG' "The folder of the failed report was not removed: $($_.Exception.Message)" }
        throw $failure
    }
    foreach ($w in @($result.Warnings)) { if ($w) { Write-ExlItem Warn $w } }
    # The slowest steps in the execution log: what to look at when a report is slow.
    foreach ($s in @($result.Steps | Select-Object -First 8)) { Write-ExlLog 'INFO' "Report step: $s" }
    Write-ExlLog 'INFO' ("Report buffers: budget {0} MB including SQLite caches (source {4} MB, temporary 8 MB), estimated row/worker peak {1:0.0} MB, {2} CPU worker(s), {3} rows spooled to disk (process RAM includes other allocations)." -f
        $result.MemoryBudgetMB, ($result.PeakBufferBytes / 1MB), $result.Parallelism, $result.SpilledRows, $result.DatabaseCacheMB)
    Write-ExlLog 'INFO' ("Report I/O: {0} transcript value(s) decoded ({1}); work file in {2} ({3} free at the start), scratch peak {4}." -f
        $result.TranscriptReads, (Format-ExlBytes $result.TranscriptBytes), $result.ScratchFolder,
        $(if ($result.ScratchFreeBytes -ge 0) { Format-ExlBytes $result.ScratchFreeBytes } else { 'unknown' }), (Format-ExlBytes $result.ScratchPeakBytes))
    if ($result.HtmlCutTables.Count) {
        Write-ExlLog 'WARN' ("Report.MaxHtmlRows = {0} cut the HTML tables {1}; the CSV files are complete. Set Report.MaxHtmlRows = 0 for every row (a configuration written by an earlier version still says 200000)." -f
            $Settings.Report.MaxHtmlRows, ($result.HtmlCutTables -join ', '))
    }
    if ($result.HtmlPreviousDataFolder) { Write-ExlLog 'WARN' ("The data folder of the earlier report could not be removed: delete {0}. The new report is complete." -f $result.HtmlPreviousDataFolder) }
    if ($result.HtmlDataFolder) { Write-ExlLog 'INFO' ("HTML data: {0} file(s), {1} in {2} (keep it next to the page)." -f $result.HtmlDataFiles, (Format-ExlBytes $result.HtmlDataBytes), $result.HtmlDataFolder) }
    return $result
}

#endregion

#region 8. Status and maintenance ------------------------------------------------------------------

function Get-ExlReportOption {
    <# The report options that the new panels and the anonymised export read from the configuration, by the name of the ReportRequest field. #>
    param([Parameter(Mandatory)]$Settings, [switch]$Anonymised)
    $options = [ordered]@{
        Devices                         = [bool]$Settings.Report.Devices
        Queues                          = [bool]$Settings.Report.Queues
        Summary                         = [bool]$Settings.Report.Summary
        HowToRead                       = [string]$Settings.Report.HowToRead
        MailStatistics                  = [bool]$Settings.Report.MailStatistics.Enabled
        MailStatisticsTopDomains        = [int]$Settings.Report.MailStatistics.TopDomains
        MailStatisticsMinDomainMessages = [int]$Settings.Report.MailStatistics.MinDomainMessages
        MailStatisticsMaxDomains        = [int]$Settings.Report.MailStatistics.MaxDomains
        MailStatisticsTopAddresses      = [bool]$Settings.Report.MailStatistics.TopAddresses
        MessageExpiryMs                 = [long]$Settings.Collection.MessageExpiryHours * 3600000L
    }
    if ($Anonymised) {
        $options['Anonymise'] = $true
        $options['AnonymiseKeyFile'] = [string]$Settings.Report.Anonymise.KeyFile
        $options['AnonymiseExternalDomains'] = [string]$Settings.Report.Anonymise.ExternalDomains
        $options['AnonymiseKeyMode'] = [string]$Settings.Report.Anonymise.KeyMode
        $options['AnonymiseIpv4Bits'] = [int]$Settings.Report.Anonymise.Ipv4Bits
        $options['AnonymiseIpv6Bits'] = [int]$Settings.Report.Anonymise.Ipv6Bits
    }
    return $options
}

function Assert-ExlAnonymisedAvailable {
    <# Stops a report asked with -Anonymised while this build cannot write the anonymised export. Nothing is written. #>
    param()
    if (-not $script:AnonymisationAvailable) { throw 'The anonymised export (-Anonymised) is not available in this build. No report was written.' }
}

function Invoke-ExlReportRetention {
    <#
        Report.RetentionDays (0: never): removes the report folders of Report.OutputPath that this tool created and that are older than the limit.
        A folder counts only with the name this tool gives (Report.FilePrefix, type, period, time, 8 hexadecimal digits) and the mark file written
        when it was created; its age is the creation time in that mark. Old folders without a mark are never removed (said once in the log). A folder
        that holds a reparse point, or is one, is left alone. Each removal is logged; a failure is a warning and never stops the run.
    #>
    param([Parameter(Mandatory)]$Settings, [datetime]$Now = [datetime]::UtcNow)
    $days = [int]$Settings.Report.RetentionDays
    $root = $Settings.Report.OutputPath
    if ($days -le 0 -or -not (Test-Path -LiteralPath $root -PathType Container)) { return }
    $pattern = '^' + [regex]::Escape($Settings.Report.FilePrefix) + '_(?:Edge)?(?:Usage|Detailed)_\d{8}-\d{4}_\d{8}-\d{4}_(?:.+_)?\d{6}_[0-9a-f]{8}$'
    $limit = $Now.ToUniversalTime().AddDays(-$days)
    $unmarked = 0
    foreach ($folder in [IO.Directory]::EnumerateDirectories($root)) {
        $name = [IO.Path]::GetFileName($folder)
        if ($name -notmatch $pattern) { continue }
        try {
            if ([IO.File]::GetAttributes($folder) -band [IO.FileAttributes]::ReparsePoint) { continue }
            $mark = Join-Path $folder '.exl-report'
            if (-not [IO.File]::Exists($mark) -or (Get-Item -LiteralPath $mark -Force).LinkType -in 'SymbolicLink', 'Junction') { $unmarked++; continue }
            $created = [regex]::Match([IO.File]::ReadAllText($mark), '(?m)^Created=(\S+)\s*$')
            $when = [datetime]::MinValue
            if (-not $created.Success -or -not [datetime]::TryParse($created.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$when)) { continue }
            if ($when -ge $limit) { continue }
            # A link (junction or symbolic link, or any directory reparse point) is a reason to keep the folder; a file that a deduplicated volume
            # optimised is a reparse point too, and is not one.
            $hasLink = @(Get-ChildItem -LiteralPath $folder -Recurse -Force -Attributes ReparsePoint -ErrorAction Stop | Where-Object { $_.PSIsContainer -or $_.LinkType -in 'SymbolicLink', 'Junction' }).Count -gt 0
            if ($hasLink) { Write-ExlItem Warn "Report folder $name holds a reparse point: it is not removed."; continue }
            [IO.Directory]::Delete($folder, $true)
            Write-ExlItem Info ("Report folder removed: {0} (created {1:yyyy-MM-dd}, Report.RetentionDays {2})." -f $name, $when, $days) -Icon Broom
        }
        catch { Write-ExlItem Warn "Report folder $name could not be removed: $($_.Exception.Message)" }
    }
    if ($unmarked) { Write-ExlLog 'INFO' "Report.RetentionDays: $unmarked report folder(s) without the mark of this tool are never removed." }
}

function Show-ExlStatus {
    <# Database content per server and source, and the noise set aside by the last collection. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings)
    $zone = $Settings.Zone; $K = $script:C; $dot = [char]0x00B7
    $counts = $Store.Query("SELECT (SELECT COUNT(*) FROM access_usage), (SELECT COUNT(*) FROM access_event), (SELECT COUNT(*) FROM smtp_transaction), (SELECT COUNT(*) FROM message_event), (SELECT COUNT(DISTINCT message_id) FROM message_event), (SELECT COUNT(DISTINCT user) FROM access_usage)", $null).Rows[0]
    Write-ExlItem Info ('{0}  ({1})' -f $Store.FilePath, (Format-ExlBytes $Store.FileBytes)) -Icon Database
    Write-ExlItem Info ('{0} {6} {1} {6} {2} kept {6} {3} {6} {4} ({5})' -f
        (Format-ExlCount $counts[5] 'real user'), (Format-ExlCount $counts[0] 'daily usage row'), (Format-ExlCount $counts[1] 'failed request'), (Format-ExlCount $counts[2] 'SMTP transaction'), (Format-ExlCount $counts[3] 'tracking event'), (Format-ExlCount $counts[4] 'message'), $dot) -Icon Chart
    $rows = $Store.Query("SELECT server, kind, COUNT(*), SUM(offset), SUM(lines), SUM(kept), SUM(noise), MIN(first_ms), MAX(last_ms), MAX(updated_ms) FROM source_file GROUP BY server, kind ORDER BY server, kind", $null).Rows
    if (-not $rows.Count) { Write-ExlItem Warn 'Nothing has been collected yet. Run: .\Run-Collector.cmd -Mode Collect'; return }
    Write-Host ''
    Write-Host ('      {0}{1}{2,-10} {3,-12} {4,7} {5,10} {6,13} {7,11} {8,6}  {9,-33} {10}{11}' -f $K.Dim, ('  ' + $script:IconPad), 'Server', 'Source', 'Files', 'Read', 'Lines', 'Kept', 'Noise', 'Data from - to', 'Last read', $K.Reset)
    $staleMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [long]$Settings.Collection.StaleSourceHours * 3600000
    $stale = [Collections.Generic.List[string]]::new()
    foreach ($r in $rows) {
        $noise = if ($r[4]) { '{0:0}%' -f (100.0 * $r[6] / $r[4]) } else { '-' }
        $range = if ($r[7]) { '{0} {1} {2}' -f (Format-ExlLocalTime $r[7] $zone 'yyyy-MM-dd HH:mm'), [char]0x2192, (Format-ExlLocalTime $r[8] $zone 'MM-dd HH:mm') } else { '-' }
        $last = if ($r[9]) { Format-ExlLocalTime $r[9] $zone 'yyyy-MM-dd HH:mm' } else { '-' }
        $old = $Settings.Collection.StaleSourceHours -gt 0 -and [string]$r[1] -in $script:AlwaysActiveKinds -and $null -ne $r[8] -and [long]$r[8] -lt $staleMs
        if ($old) { $stale.Add("$($r[0]) $($r[1])") }
        $state = if ($old) { 'Warn' } else { 'Ok' }
        Write-Host ('      {0}{1}{2}{3,-10} {4,-12} {5,7} {6,10} {7,13} {8,11} {9,6}  {10,-33} {11}' -f $(if ($old) { $K.Yellow } else { $K.Green }), (Get-ExlIcon $state), $K.Reset, (ConvertTo-ExlSafeText ([string]$r[0])), (ConvertTo-ExlSafeText ([string]$r[1])), (Format-ExlNumber $r[2]), (Format-ExlBytes ([double]$r[3])), (Format-ExlNumber $r[4]), (Format-ExlNumber $r[5]), $noise, $range, $last)
        Write-ExlLog 'INFO' ("Status {0} {1}: {2} files, {3} lines, {4} kept, noise {5}, {6}" -f $r[0], $r[1], $r[2], $r[4], $r[5], $noise, $range)
    }
    if ($stale.Count) { Write-ExlItem Warn ("No log line newer than {0} h for {1}: the scheduled collection stopped, the logging stopped or the logs were moved (run -Mode Discover)." -f $Settings.Collection.StaleSourceHours, ($stale -join ', ')) }
    $configured = @($Settings.Servers | ForEach-Object Name)
    $collected = @($rows | ForEach-Object { [string]$_[0] } | Select-Object -Unique)
    foreach ($n in $configured) { if ($n -notin $collected) { Write-ExlItem Warn "$n is in the configuration but nothing has been collected from it yet." } }
    $last = $Store.Query("SELECT id, started_ms, status FROM run WHERE mode IN ('Collect','Report') AND files > 0 ORDER BY id DESC LIMIT 1", $null).Rows
    if ($last.Count) {
        $noise = $Store.Query("SELECT reason, SUM(lines) FROM noise WHERE run_id = @r GROUP BY reason ORDER BY 2 DESC LIMIT 12", @{ r = $last[0][0] }).Rows
        if ($noise.Count) {
            Write-Host ''
            Write-ExlItem Info ('Noise set aside by the last collection ({0}):' -f (Format-ExlLocalTime $last[0][1] $zone 'yyyy-MM-dd HH:mm')) -Icon Filter
            foreach ($n in $noise) { Write-Host ('          {0}{1,12}{2}  {3}' -f $K.Dim, (Format-ExlNumber $n[1]), $K.Reset, (ConvertTo-ExlSafeText ([string]$n[0]))) }
        }
    }
    Show-ExlIdentityStatus -Store $Store -Settings $Settings
    Show-ExlMailFlowStatus -Store $Store
}

function Show-ExlMailFlowStatus {
    <#
        The rules of the proof "outside the organization" (metadata mailflow_rules and mailflow_accepted_domains): on or off and why, and the domains the
        collector learnt from the logs as yours (every one in the log file, the first 40 on the screen); the domains and server addresses a
        collection learnt and has not applied yet (it applies them at its end; an interrupted one leaves them to the next).
    #>
    param([Parameter(Mandatory)]$Store)
    $rules = $Store.ReadMailFlowRules()
    $learnt = @($rules.LearnedDomains)
    $configured = @($rules.InternalDomains)
    $pendingDomains = $null; $pendingServers = $null
    [ExchangeLogReport.MailFlowRules]::ParsePending($Store.ReadPendingMailFlow($null), [ref]$pendingDomains, [ref]$pendingServers)
    $count = Format-ExlNumber $learnt.Count
    Write-Host ''
    if ($rules.Saturated) {
        Write-ExlItem Warn ("Outside the organization: not shown. The list of your domains learnt from the logs is full ({0} domains), so it may miss one of yours: no message is shown as sent outside the organization; messages handed to another server stay Sent to next hop." -f (Format-ExlNumber ([ExchangeLogReport.MailFlowRules]::MaxLearnedDomains))) -Icon Mail
    }
    elseif (-not $rules.HasDomains) {
        Write-ExlItem Info 'Outside the organization: not yet. No domain of yours is known yet (the collector learns them from the mail your servers deliver and send, or list them in Collection.InternalDomains).' -Icon Mail
    }
    else {
        Write-ExlItem Info ("Outside the organization: the tool can tell. {0} domain(s) of yours learnt from the logs{1}." -f $count, $(if ($configured.Count) { ", $($configured.Count) in Collection.InternalDomains ($($configured -join ', '))" } else { '' })) -Icon Mail
    }
    if ($learnt.Count) {
        $shown = @($learnt | Select-Object -First 40)
        Write-Host ('          {0}{1}{2}{3}' -f $script:C.Dim, (ConvertTo-ExlSafeText ($shown -join ', ')), $(if ($learnt.Count -gt $shown.Count) { " and $(Format-ExlNumber ($learnt.Count - $shown.Count)) more (the log file lists every domain)" } else { '' }), $script:C.Reset)
    }
    Write-ExlLog 'INFO' ("Status outside the organization: {0}; learnt domains ({1}): {2}; configured domains: {3}; collected servers: {4}" -f
        $(if ($rules.Saturated) { 'off (the list of learnt domains is full)' } elseif ($rules.HasDomains) { 'on' } else { 'no domain known' }), $learnt.Count, ($learnt -join ', '), ($configured -join ', '), (@($rules.Servers) -join ', '))
    if (@($pendingDomains).Count + @($pendingServers).Count) {
        Write-ExlItem Info ("Learnt by a collection and not applied yet: {0} domain(s) and {1} server address(es). The end of that collection, or the next collection, applies them." -f @($pendingDomains).Count, @($pendingServers).Count) -Icon Mail
        Write-ExlLog 'INFO' ("Status outside the organization: not applied yet: domains {0}; server addresses {1}" -f (@($pendingDomains) -join ', '), (@($pendingServers) -join ', '))
    }
}

# Security identifiers listed one by one on the screen (the log file lists every one).
$script:IdentityLinesShown = 10

function Show-ExlIdentityStatus {
    <#
        The security identifiers Exchange logged as the user of token (OAuth) requests: resolved (requests stored under the SID were merged),
        paired in advance (named before any token request: nothing to merge), unresolved (with the evidence that waits for a second day and the
        hints), ambiguous; and, for a SID no longer resolved, the account its rows of earlier collections were merged with.
    #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings)
    if (-not $Store.Query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='identity_map'", $null).Rows.Count) { return }
    $rows = $Store.Query("SELECT sid, user, status, names, hints, lines, last_ms FROM identity_map ORDER BY lines DESC, sid", $null).Rows
    if (-not $rows.Count) { return }
    $zone = $Settings.Zone
    # names: "kind:name=lines;...;days:kind=first-last" (the days are not evidence).
    $evidence = { param([string]$Names) @($Names.Split(';', [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $_ -notlike 'days:*' }) }
    $kindOf = { param([string]$Names) foreach ($k in 'anchor', 'mapi-backend', 'eas-mailbox', 'ews-backend', 'file') { if ($Names -match "(^|;)$k`:") { return $k } }; return '' }
    $namesOf = { param([string]$Names, [string[]]$Kinds)
        @(& $evidence $Names | Where-Object { -not $Kinds -or $_.Substring(0, $_.IndexOf(':')) -in $Kinds } |
            ForEach-Object { $_.Substring($_.IndexOf(':') + 1, $_.LastIndexOf('=') - $_.IndexOf(':') - 1) } | Select-Object -Unique) }
    $resolved = @($rows | Where-Object { [string]$_[2] -eq 'resolved' -and [long]$_[5] -gt 0 })
    $paired = @($rows | Where-Object { [string]$_[2] -eq 'resolved' -and [long]$_[5] -eq 0 })
    $kinds = @($resolved | ForEach-Object { & $kindOf ([string]$_[3]) } | Group-Object | Sort-Object Name | ForEach-Object { '{0} {1}' -f $_.Name, $_.Count })
    $unresolved = @($rows | Where-Object { [string]$_[2] -eq 'unresolved' }); $ambiguous = @($rows | Where-Object { [string]$_[2] -eq 'ambiguous' })
    Write-Host ''
    Write-ExlItem Info ('Security identifiers (accounts Exchange logged by SID on token requests): {0} resolved{1}, {2}{3} unresolved, {4} ambiguous' -f
        $resolved.Count, $(if ($kinds.Count) { ' (' + ($kinds -join ', ') + ')' } else { '' }), $(if ($paired.Count) { "$($paired.Count) paired in advance, " } else { '' }),
        $unresolved.Count, $ambiguous.Count) -Icon People
    # A database that holds thousands of unresolved identifiers shows the first ones: the log file lists every one.
    $shown = 0; $more = 0
    foreach ($r in @($unresolved + $ambiguous)) {
        $hints = @(([string]$r[4]).Split(';', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Substring(0, $_.LastIndexOf('=')) })
        $merged = [string]$r[1]
        $backEnd = @(& $namesOf ([string]$r[3]) 'mapi-backend')
        if ([string]$r[2] -eq 'ambiguous') {
            $what = 'ambiguous, the logs name ' + ((& $namesOf ([string]$r[3]) 'anchor', 'mapi-backend', 'eas-mailbox', 'ews-backend') -join ', ')
            $todo = 'check which of these accounts uses the SID'
        } elseif ($backEnd.Count) {
            $what = 'unresolved, the MAPI back end names ' + ($backEnd -join ', ') + ' on one day only (two days are needed)'
            $todo = 'it resolves when the back end names it again on another day, or add it to Collection.IdentityMapFile'
        } else {
            $what = 'unresolved'
            $todo = 'add it to Collection.IdentityMapFile to name it'
        }
        if ($merged) { $what += ', rows of earlier collections merged with ' + $merged; $todo = "check the requests of $merged" }
        $line = '{0}: {1}, {2}{3}, last seen {4} - {5}' -f $r[0], $what, (Format-ExlCount ([long]$r[5]) 'request'),
            $(if ($hints.Count) { ', hints ' + ($hints -join ', ') } else { '' }), (Format-ExlLocalTime ([long]$r[6]) $zone 'yyyy-MM-dd HH:mm'), $todo
        if ($shown -lt $script:IdentityLinesShown) { Write-ExlItem Warn $line; $shown++ }
        else { Write-ExlLog 'WARN' (ConvertTo-ExlSafeText $line); $more++ }
    }
    if ($more) { Write-ExlItem Info ('{0} more security identifier(s) not shown: the log file of this run lists each one.' -f (Format-ExlNumber $more)) -Icon People }
    $shown = 0; $more = 0
    if ($Settings.Collection.IdentityMap) {
        foreach ($sid in $Settings.Collection.IdentityMap.Keys) {
            $row = @($rows | Where-Object { [string]$_[0] -eq $sid }) | Select-Object -First 1
            if (-not $row -or (& $kindOf ([string]$row[3])) -in 'file', 'eas-mailbox', 'ews-backend', '') { continue }
            $named = ([string]$Settings.Collection.IdentityMap[$sid]).ToLowerInvariant()
            $user = if ([string]$row[2] -eq 'resolved') { [string]$row[1] } else { '' }
            $logs = if ($user) { $user } else { (& $namesOf ([string]$row[3]) 'anchor', 'mapi-backend') -join ', ' }
            $bare = { param([string]$n) $n = $n.Substring($n.LastIndexOf('\') + 1); if ($n.IndexOf('@') -gt 0) { $n.Substring(0, $n.IndexOf('@')) } else { $n } }
            $domain = { param([string]$n) if ($n.IndexOf('\') -gt 0) { $n.Substring(0, $n.IndexOf('\')) } else { '' } }
            $same = $user -and (& $bare $named) -eq (& $bare $user) -and (-not (& $domain $named) -or -not (& $domain $user) -or (& $domain $named) -eq (& $domain $user))
            $ignored = if ([string]$row[2] -eq 'ambiguous') { "Mapping file entry for $sid ignored: the logs name more than one account." }
                elseif (-not $same) { "Mapping file entry for $sid ignored: the logs name $logs." }
            if (-not $ignored) { continue }
            if ($shown -lt $script:IdentityLinesShown) { Write-ExlItem Warn $ignored; $shown++ }
            else { Write-ExlLog 'WARN' (ConvertTo-ExlSafeText $ignored); $more++ }
        }
        if ($more) { Write-ExlItem Info ('{0} more security identifier line(s) not shown: the log file of this run lists each one.' -f (Format-ExlNumber $more)) -Icon People }
    }
}

function Invoke-ExlRetention {
    <# Deletes what is older than Storage.RetentionDays (aggregates, messages) and DetailRetentionDays (request details, transcripts). #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings)
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $cutoff = $now - [long]$Settings.Storage.RetentionDays * 86400000
    $detail = $now - [long]$Settings.Storage.DetailRetentionDays * 86400000
    $day = Format-ExlLocalTime $cutoff $Settings.Zone 'yyyy-MM-dd'
    $queueRetention = $Store.GetType().GetMethod('Purge', [Type[]]@([long], [string], [long], [long], [long]))
    $result = if ($queueRetention) {
        $Store.Purge($cutoff, $day, $detail, $now - [long]$Settings.Storage.QueueDetailRetentionDays * 86400000, $now - [long]$Settings.Storage.QueueRetentionDays * 86400000)
    }
    else { $Store.Purge($cutoff, $day, $detail) }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $wal = $Store.WalBytes
    $Store.Checkpoint()
    Write-ExlLog 'INFO' ("Retention: deletes {0:0.0} s, vacuum {1:0.0} s, statistics {2:0.0} s, WAL {3} written into the database in {4:0.0} s" -f $result.DeleteSeconds, $result.VacuumSeconds, $result.OptimizeSeconds, (Format-ExlBytes $wal), $watch.Elapsed.TotalSeconds)
    return $result
}

function Get-ExlIdentityCountText {
    <# One line for the collection log: the security identifiers by state; $null when the database has none (or no such table). #>
    param([Parameter(Mandatory)]$Store)
    try {
        if (-not $Store.Query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='identity_map'", $null).Rows.Count) { return $null }
        $count = @{ resolved = 0L; unresolved = 0L; ambiguous = 0L }
        foreach ($r in $Store.Query('SELECT status, COUNT(*) FROM identity_map GROUP BY status', $null).Rows) { $count[[string]$r[0]] = [long]$r[1] }
        if (-not ($count.resolved + $count.unresolved + $count.ambiguous)) { return $null }
        return 'Security identifiers: {0} resolved, {1} unresolved, {2} ambiguous (-Mode Status lists them).' -f (Format-ExlNumber $count.resolved), (Format-ExlNumber $count.unresolved), (Format-ExlNumber $count.ambiguous)
    }
    catch { return $null }
}

#region 8b. Health of the host ---------------------------------------------------------------------------

# What a run says about the computer it runs on: the scheduled tasks of the tool, the age of the Discover directory and the free space of the
# volume of the database. Nothing here changes an exit code, and a check that cannot be made is a line in the log file, never a failure.
# A task is read from the task scheduler objects (the numbers of its state and of its last result), never from text that Windows translates.

# Last result of a task (a number) -> the case of its sentence. Key: the code as 8 hexadecimal digits.
$script:TaskResultCases = @{ '80070002' = 'Code80070002'; '80070569' = 'Code80070569'; 'C000015B' = 'Code80070569'; '8007052E' = 'Code8007052E' }
$script:TaskNeverRanResult = [uint32]267011     # SCHED_S_TASK_HAS_NOT_RUN
$script:TaskRunningResult = [uint32]267009      # SCHED_S_TASK_RUNNING
# The sentences of the report header and of the status lines: State is the state of the entry (Ok, Warn, Fail, Unknown), Advice what to do.
$script:TaskCases = @{
    Ok                = @{ State = 'Ok'; Text = 'Task "{task}": last run {time}, success. Next run {next}.'; Advice = $null }
    OkNoNext          = @{ State = 'Ok'; Text = 'Task "{task}": last run {time}, success.'; Advice = $null }
    Result2           = @{ State = 'Warn'; Text = 'Task "{task}": the last run finished with warnings ({time}).'; Advice = 'Read the yellow lines in the log file of that day in `logs\`.' }
    Result1           = @{ State = 'Fail'; Text = 'Task "{task}": the last run failed ({time}).'; Advice = 'Read the red line in the log file of that day in `logs\`.' }
    NotFoundCollector = @{ State = 'Warn'; Text = 'Task "{task}" does not exist on this computer. Nothing collects the logs by itself.'; Advice = 'Create it: user guide, chapter 3, step 3.' }
    NotFoundElsewhere = @{ State = 'Unknown'; Text = 'No task "{task}" on this computer. This is normal if the collection runs on another computer.'; Advice = $null }
    NotFoundOptional  = @{ State = 'Unknown'; Text = $null; Advice = $null }
    Disabled          = @{ State = 'Warn'; Text = 'Task "{task}" is disabled: it will not run.'; Advice = 'Enable it in Task Scheduler.' }
    Missed            = @{ State = 'Warn'; Text = 'Task "{task}" has not run for {h} hours.'; Advice = 'Open Task Scheduler and read its history.' }
    NeverRan          = @{ State = 'Unknown'; Text = 'Task "{task}" has not run yet.'; Advice = 'Wait for its next run ({next}), or start it once by hand.' }
    NeverRanNoNext    = @{ State = 'Unknown'; Text = 'Task "{task}" has not run yet.'; Advice = 'Start it once by hand.' }
    Code80070002      = @{ State = 'Fail'; Text = 'Task "{task}" could not start: the file it runs was not found. The folder of the tool was probably moved or renamed.'; Advice = 'Create the task again from the current folder (user guide, chapter 3, step 3).' }
    Code80070569      = @{ State = 'Fail'; Text = 'Task "{task}" could not start: its account ({account}) is not allowed to run scheduled tasks on this computer. The right Log on as a batch job is missing or removed by a policy.'; Advice = 'Give this right to the account, or ask who manages the policies of this server. A task that runs as SYSTEM does not need it.' }
    Code8007052E      = @{ State = 'Fail'; Text = 'Task "{task}" could not start: the user name or the password saved in the task is wrong. The password was probably changed.'; Advice = 'Open the task in Task Scheduler and enter the password again.' }
    OtherCode         = @{ State = 'Warn'; Text = 'Task "{task}": last result {hex} ({time}). The tool does not know this code.'; Advice = 'Search the code in the Microsoft documentation, and read the history of the task.' }
    Running           = @{ State = 'Ok'; Text = $null; Advice = $null }
    Unreadable        = @{ State = 'Unknown'; Text = $null; Advice = $null }
}
$script:DiscoverCases = @{
    Older       = 'The last Discover is {n} days old ({date}). Names of connectors and transport rules may have changed since. Run `.\Run-Collector.cmd -Mode Discover` again.'
    NoDirectory = 'Discover has not recorded the connectors, transport rules and Edge servers yet. Rejections show the identifier of the rule, and "Sent to Edge" is never shown. Run `.\Run-Collector.cmd -Mode Discover` once with this version.'
}
# The refusal of Windows to create a task (guided creation): a policy of the computer does not allow it.
$script:TaskPolicyRefusal = @{ Text = 'Windows refused to create the task: a policy of this computer does not allow it. Nothing was changed.'; Advice = 'Ask who manages the policies of this server to allow the task, or to create it for you with the command shown.' }
$script:TaskPolicyRefusalCodes = @('80070005', '80070569', 'C000015B', '800710E0')   # access denied, batch logon refused, the operator or the policy refused the request

function ConvertTo-ExlUInt32 {
    <# The 32 bits of a result code as an unsigned number (the scheduler reports 0x80070002 as -2147024894). #>
    param([Parameter(Mandatory)][long]$Value)
    return [uint32]($Value -band 4294967295L)
}

function Format-ExlTaskText {
    <# A sentence of the table above with its {values} put in. #>
    param([AllowNull()][string]$Template, [Parameter(Mandatory)][hashtable]$Values)
    if ([string]::IsNullOrEmpty($Template)) { return $null }
    $text = $Template
    foreach ($key in $Values.Keys) { $text = $text.Replace('{' + $key + '}', [string]$Values[$key]) }
    return ConvertTo-ExlSafeText $text
}

function Get-ExlTriggerInterval {
    <# The shortest planned interval, in seconds, of the triggers of a task definition (COM): a repetition, a daily, weekly or monthly schedule. $null: none. #>
    param([AllowNull()]$Definition)
    $best = $null
    if ($null -eq $Definition) { return $null }
    try { $triggers = @($Definition.Triggers) } catch { return $null }
    foreach ($trigger in $triggers) {
        try {
            if (-not $trigger.Enabled) { continue }
            $seconds = @()
            $repeat = [string]$trigger.Repetition.Interval
            if ($repeat) { $seconds += [Xml.XmlConvert]::ToTimeSpan($repeat).TotalSeconds }
            switch ([int]$trigger.Type) {
                2 { $seconds += [double]$trigger.DaysInterval * 86400 }
                3 { $seconds += [double]$trigger.WeeksInterval * 7 * 86400 }
                { $_ -in 4, 5 } { $seconds += 31 * 86400 }
            }
            foreach ($s in $seconds) { if ($s -gt 0 -and ($null -eq $best -or $s -lt $best)) { $best = [long]$s } }
        }
        catch { continue }
    }
    return $best
}

function Read-ExlScheduledTask {
    <#
    .SYNOPSIS
        The scheduled tasks of the given names (any letter case, in the root folder of the task scheduler unless the name has a folder), read through the
        task scheduler objects: Found, Readable, Enabled, LastRunUtc and NextRunUtc ($null: never, none planned), LastResult (a number),
        Account (as stored in the task) and IntervalSeconds (the shortest planned interval). A task that does not exist is Found = $false; one this
        account may not read, or a scheduler that does not answer, is Readable = $false. One record per name, in the order given.
    #>
    param([Parameter(Mandatory)][string[]]$Name)
    $service = $null
    try { $service = New-Object -ComObject 'Schedule.Service'; $service.Connect() } catch { $service = $null; Write-ExlLog 'DEBUG' "The task scheduler could not be opened: $($_.Exception.Message)" }
    $never = { param($d) if ($null -eq $d -or [datetime]$d -lt [datetime]'2000-01-01') { $null } else { [DateTime]::SpecifyKind([datetime]$d, [DateTimeKind]::Local).ToUniversalTime() } }
    foreach ($n in $Name) {
        $record = [ordered]@{ Name = $n; Found = $false; Readable = $true; Enabled = $false; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $null }
        if (-not $service) { $record.Readable = $false; [pscustomobject]$record; continue }
        try {
            $path = if ($n.StartsWith('\')) { $n } else { '\' + $n }
            $cut = $path.LastIndexOf('\')
            $task = $service.GetFolder($(if ($cut -eq 0) { '\' } else { $path.Substring(0, $cut) })).GetTask($path.Substring($cut + 1))
            $record.Found = $true
            $record.Enabled = [bool]$task.Enabled
            $record.LastRunUtc = & $never $task.LastRunTime
            $record.NextRunUtc = & $never $task.NextRunTime
            $record.LastResult = ConvertTo-ExlUInt32 ([long]$task.LastTaskResult)
            try {
                $definition = $task.Definition
                $account = [string]$definition.Principal.UserId
                $record.Account = if ($account) { $account } else { [string]$definition.Principal.GroupId }
                $record.IntervalSeconds = Get-ExlTriggerInterval $definition
            }
            catch { Write-ExlLog 'DEBUG' "Scheduled task '$n': its definition could not be read." }
        }
        catch {
            $e = $_.Exception; $code = $null
            for ($depth = 0; $null -ne $e -and $depth -lt 4 -and $null -eq $code; $depth++) { if ($e.HResult -in -2147024894, -2147024893) { $code = 'missing' }; $e = $e.InnerException }
            if ($code -eq 'missing') { $record.Found = $false }
            else { $record.Readable = $false; Write-ExlLog 'DEBUG' ("Scheduled task '{0}' could not be read (HRESULT 0x{1:X8})." -f $n, $_.Exception.HResult) }
        }
        [pscustomobject]$record
    }
}

function Get-ExlTaskHealthEntry {
    <#
    .SYNOPSIS
        The health of one task, as the entry of ext.health (name, exists, enabled, lastRunUtc, nextRunUtc, lastResult, lastResultHex, missedRuns, state, advice)
        and the case and the sentence of the entry. $Record is what Read-ExlScheduledTask returned ($null: the task does not exist).
        Order of the verdicts: disabled; a start that Windows refused (a code with its own sentence); the last run failed (1); a run missed for
        more than $MissedRunHours hours after its planned time; finished with warnings (2); a code the tool does not know; never ran; ok.
        A missing task is a warning on the collector (the computer that collects), information elsewhere, and nothing for a task of the reports,
        which is optional.
    #>
    param([Parameter(Mandatory)][string]$Name, [AllowNull()]$Record, [bool]$Collector, [bool]$CollectionTask = $true,
        [Parameter(Mandatory)][datetime]$NowUtc, [Parameter(Mandatory)][TimeZoneInfo]$Zone, [int]$MissedRunHours = 3)
    $iso = { param($u) if ($null -eq $u) { $null } else { ([datetime]$u).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) } }
    $local = { param($u) if ($null -eq $u) { '-' } else { Format-ExlLocalTime ([DateTimeOffset]::new([DateTime]::SpecifyKind(([datetime]$u).ToUniversalTime(), [DateTimeKind]::Utc)).ToUnixTimeMilliseconds()) $Zone 'yyyy-MM-dd HH:mm' } }
    $exists = $null -ne $Record -and [bool]$Record.Found
    $readable = $null -eq $Record -or [bool]$Record.Readable
    $enabled = $exists -and [bool]$Record.Enabled
    $lastRun = if ($exists) { $Record.LastRunUtc } else { $null }
    $nextRun = if ($exists) { $Record.NextRunUtc } else { $null }
    $result = if ($exists -and $null -ne $Record.LastResult) { [uint32]$Record.LastResult } else { $null }
    $hex = if ($null -ne $result) { '0x{0:X}' -f $result } else { $null }
    $running = $null -ne $result -and $result -eq $script:TaskRunningResult
    $neverRan = $null -eq $lastRun -or ($null -ne $result -and $result -eq $script:TaskNeverRanResult)
    $missed = 0; $hours = 0
    if ($exists -and $enabled -and -not $running -and -not $neverRan -and $Record.IntervalSeconds -gt 0) {
        $interval = [TimeSpan]::FromSeconds([double]$Record.IntervalSeconds)
        $late = $NowUtc - (([datetime]$lastRun).ToUniversalTime() + $interval)
        if ($late.TotalHours -gt $MissedRunHours) {
            $missed = [int][Math]::Floor($late.TotalSeconds / $interval.TotalSeconds) + 1
            $hours = [int][Math]::Floor(($NowUtc - ([datetime]$lastRun).ToUniversalTime()).TotalHours)
        }
    }
    $case = if (-not $readable) { 'Unreadable' }
        elseif (-not $exists) { if (-not $Collector) { 'NotFoundElsewhere' } elseif ($CollectionTask) { 'NotFoundCollector' } else { 'NotFoundOptional' } }
        elseif (-not $enabled) { 'Disabled' }
        elseif ($running) { 'Running' }
        elseif ($null -ne $result -and -not $neverRan -and $script:TaskResultCases.ContainsKey(('{0:X8}' -f $result))) { $script:TaskResultCases[('{0:X8}' -f $result)] }
        elseif (-not $neverRan -and $result -eq 1) { 'Result1' }
        elseif ($missed) { 'Missed' }
        elseif (-not $neverRan -and $result -eq 2) { 'Result2' }
        elseif (-not $neverRan -and $null -ne $result -and $result -ne 0) { 'OtherCode' }
        elseif ($neverRan) { if ($null -ne $nextRun) { 'NeverRan' } else { 'NeverRanNoNext' } }
        elseif ($null -ne $nextRun) { 'Ok' }
        else { 'OkNoNext' }
    $row = $script:TaskCases[$case]
    $values = @{ task = $Name; time = (& $local $lastRun); next = (& $local $nextRun); h = $hours; hex = $hex; account = $(if ($exists -and $Record.Account) { [string]$Record.Account } else { '-' }) }
    return [ordered]@{
        name          = ConvertTo-ExlSafeText $Name
        exists        = $exists
        enabled       = $enabled
        lastRunUtc    = & $iso $lastRun
        nextRunUtc    = & $iso $nextRun
        lastResult    = $(if ($null -ne $result -and -not $neverRan) { [long]$result } else { $null })
        lastResultHex = $(if (-not $neverRan) { $hex } else { $null })
        missedRuns    = $missed
        state         = $row.State
        advice        = Format-ExlTaskText $row.Advice $values
        case          = $case
        text          = Format-ExlTaskText $row.Text $values
    }
}

function Test-ExlCollectorHost {
    <# Whether this computer is the collector: the database records a collection run by this computer (a run that is starting counts). #>
    param([Parameter(Mandatory)]$Store)
    try { return $Store.Query("SELECT 1 FROM run WHERE mode = 'Collect' AND host = @h COLLATE NOCASE LIMIT 1", @{ h = [Environment]::MachineName }).Rows.Count -gt 0 }
    catch { return $false }
}

function Get-ExlTaskHealth {
    <# The entries of every task of Health.Tasks.Names (each name once, whatever its letter case), in the order of the configuration. #>
    param([Parameter(Mandatory)]$Settings, [bool]$Collector, [Parameter(Mandatory)][datetime]$NowUtc)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $names = @(@($Settings.Health.Tasks.Names) | Where-Object { $_ -and $seen.Add([string]$_) })
    if (-not $names.Count) { return @() }
    $collection = @($names | Where-Object { $_ -match '(?i)collect' })
    if (-not $collection.Count) { $collection = @($names[0]) }
    $records = @(Read-ExlScheduledTask -Name $names)
    for ($i = 0; $i -lt $names.Count; $i++) {
        $record = $records | Where-Object { $_.Name -eq $names[$i] } | Select-Object -First 1
        Get-ExlTaskHealthEntry -Name $names[$i] -Record $record -Collector $Collector -CollectionTask ($names[$i] -in $collection) -NowUtc $NowUtc -Zone $Settings.Zone -MissedRunHours ([int]$Settings.Health.Tasks.MissedRunHours)
    }
}

function Get-ExlDiscoverHealth {
    <#
    .SYNOPSIS
        When Discover last ran and whether the connectors, transport rules and Edge servers it recorded are older than Collection.DiscoverMaxAgeDays:
        lastUtc, ageDays, stale, unknown and messages (case and text). The date is the newest of the paths file, the snapshot files that Discover
        wrote and the snapshot the database imported; a directory that no snapshot recorded is the NoDirectory case. The identifiers that the logs name
        and the snapshot does not know are added by the engine, which holds them.
    #>
    param([Parameter(Mandatory)]$Settings, $Store, [Parameter(Mandatory)][datetime]$NowUtc)
    $dates = [Collections.Generic.List[datetime]]::new()
    $recorded = [Collections.Generic.List[datetime]]::new()
    $zero = [datetime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
    if ($Settings.PSObject.Properties['Discovery'] -and $Settings.Discovery -and $Settings.Discovery.When) {
        $when = [datetimeoffset]::MinValue
        if ([datetimeoffset]::TryParse([string]$Settings.Discovery.When, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$when)) { $dates.Add($when.UtcDateTime) }
    }
    if ($Store) {
        try {
            $value = $Store.Query("SELECT value FROM metadata WHERE key = 'discover_last_ms'", $null).Rows
            $ms = 0L
            if ($value.Count -and [long]::TryParse([string]$value[0][0], [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$ms) -and $ms -gt 0) { $recorded.Add($zero.AddMilliseconds($ms)) }
        }
        catch { Write-ExlLog 'DEBUG' "The date of the last Discover snapshot could not be read: $($_.Exception.Message)" }
    }
    try {
        if ($Settings.PSObject.Properties['PathsFile'] -and $Settings.PathsFile) {
            $folder = Join-Path (Split-Path ([string]$Settings.PathsFile) -Parent) 'discovery'
            if (Test-Path -LiteralPath $folder -PathType Container) {
                foreach ($file in [IO.Directory]::EnumerateFiles($folder, 'ExchangeLogReport.directory.*.json')) {
                    $m = [regex]::Match([IO.Path]::GetFileName($file), '^ExchangeLogReport\.directory\.(\d{8}T\d{6}Z)\.json$', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
                    $taken = [datetime]::MinValue
                    if ($m.Success -and [datetime]::TryParseExact($m.Groups[1].Value.ToUpperInvariant(), "yyyyMMdd'T'HHmmss'Z'", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$taken)) { $recorded.Add($taken) }
                }
            }
        }
    }
    catch { Write-ExlLog 'DEBUG' "The Discover snapshot files could not be listed: $($_.Exception.Message)" }
    $last = $null
    foreach ($d in @($dates) + @($recorded)) { if ($null -eq $last -or $d -gt $last) { $last = $d } }
    $age = if ($null -ne $last) { [int][Math]::Max(0, [Math]::Floor(($NowUtc - $last).TotalDays)) } else { $null }
    $stale = $null -ne $age -and $age -gt [int]$Settings.Collection.DiscoverMaxAgeDays
    $messages = [Collections.Generic.List[object]]::new()
    $text = { param([string]$Key, [hashtable]$Values) $t = $script:DiscoverCases[$Key]; foreach ($k in $Values.Keys) { $t = $t.Replace('{' + $k + '}', [string]$Values[$k]) }; $t }
    if (-not $recorded.Count) { $messages.Add([ordered]@{ case = 'NoDirectory'; text = (& $text 'NoDirectory' @{}) }) }
    elseif ($stale) {
        $newest = ($recorded | Sort-Object -Descending | Select-Object -First 1)
        $messages.Add([ordered]@{ case = 'Older'; text = (& $text 'Older' @{ n = [int][Math]::Floor(($NowUtc - $newest).TotalDays); date = $newest.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }) })
    }
    return [ordered]@{
        lastUtc  = $(if ($null -ne $last) { $last.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) } else { $null })
        ageDays  = $age
        stale    = $stale
        unknown  = @()
        messages = @($messages)
    }
}

function Get-ExlDirectoryEngine {
    <# The engine type that imports the Discover snapshots and answers from them, or $null while this engine does not have it. #>
    return 'ExchangeLogReport.DiscoverDirectory' -as [type]
}

function Split-ExlEngineMessage {
    <# One "INFO|text" or "WARN|text" line of the engine (the format of the collector messages) as Level and Text; a line without a level is information. #>
    param([AllowNull()][string]$Line)
    if ([string]::IsNullOrEmpty($Line)) { return $null }
    $level, $text = $Line.Split('|', 2)
    if ($null -eq $text) { return [pscustomobject]@{ Level = 'INFO'; Text = $Line } }
    return [pscustomobject]@{ Level = $(if ($level -ieq 'WARN') { 'WARN' } else { 'INFO' }); Text = $text }
}

function Import-ExlDirectorySnapshot {
    <#
    .SYNOPSIS
        Collection, after the writable open and before anything is read: the Discover snapshot files that are newer than the last one imported go
        into the database (the engine does it, and says what it did). A warning of the engine is a warning on the screen and in the log file, the
        rest is in the log file. Never changes an exit code; a failure is one warning.
    #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings)
    $engine = Get-ExlDirectoryEngine
    if (-not $engine -or -not $Settings.PSObject.Properties['PathsFile'] -or -not $Settings.PathsFile) { return }
    try {
        $import = $engine::Import($Store, [IO.Path]::Combine([IO.Path]::GetDirectoryName([string]$Settings.PathsFile), 'discovery'))
        foreach ($line in @($import.Messages)) {
            $m = Split-ExlEngineMessage $line
            if (-not $m) { continue }
            if ($m.Level -eq 'WARN') { Write-ExlItem Warn $m.Text } else { Write-ExlLog 'INFO' (ConvertTo-ExlSafeText $m.Text) }
        }
    }
    catch { Write-ExlItem Warn "The Discover snapshots could not be imported: $($_.Exception.Message)" }
}

function Get-ExlEngineDiscoverHealth {
    <#
    .SYNOPSIS
        The Discover entry of the health from the engine (one call: it reads the logs of the last days): lastUtc, ageDays, stale, unknown and one
        message per warning of the engine, with its case. $null while the engine does not have it, or when it fails (one line in the log file).
    #>
    param([Parameter(Mandatory)]$Settings, $Store)
    $engine = Get-ExlDirectoryEngine
    if (-not $engine -or $null -eq $Store) { return $null }
    try {
        $status = $engine::Status($Store, [int]$Settings.Collection.DiscoverMaxAgeDays)
        $entry = [ordered]@{ lastUtc = $null; ageDays = $null; stale = $false; unknown = @(); messages = @() }
        $document = [Text.Json.JsonDocument]::Parse([string]$status.ToJson())
        try {
            $root = $document.RootElement
            $text = { param($name) $v = [Text.Json.JsonElement]::new(); if ($root.TryGetProperty($name, [ref]$v) -and $v.ValueKind -eq [Text.Json.JsonValueKind]::String) { $v.GetString() } }
            $entry.lastUtc = & $text 'lastUtc'
            $days = [Text.Json.JsonElement]::new()
            if ($root.TryGetProperty('ageDays', [ref]$days) -and $days.ValueKind -eq [Text.Json.JsonValueKind]::Number) { $entry.ageDays = $days.GetInt32() }
            $stale = [Text.Json.JsonElement]::new()
            if ($root.TryGetProperty('stale', [ref]$stale)) { $entry.stale = ($stale.ValueKind -eq [Text.Json.JsonValueKind]::True) }
            $unknown = [Text.Json.JsonElement]::new()
            if ($root.TryGetProperty('unknown', [ref]$unknown) -and $unknown.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
                $entry.unknown = @($unknown.EnumerateArray() | Where-Object { $_.ValueKind -eq [Text.Json.JsonValueKind]::String } | ForEach-Object { ConvertTo-ExlSafeText $_.GetString() })
            }
        }
        finally { $document.Dispose() }
        $cases = @(
            @{ Start = 'The last Discover is'; Case = 'Older' }, @{ Start = 'Discover has not recorded'; Case = 'NoDirectory' }
            @{ Start = 'The logs name'; Case = 'UnknownObjects' }, @{ Start = 'Discover could not read'; Case = 'NotRead' })
        $entry.messages = @(foreach ($w in @($status.Warnings)) {
                $hit = $cases | Where-Object { ([string]$w).StartsWith($_.Start, [StringComparison]::Ordinal) } | Select-Object -First 1
                $case = if ($hit) { $hit.Case }
                [ordered]@{ case = $(if ($case) { $case } else { 'Directory' }); text = ConvertTo-ExlSafeText ([string]$w) }
            })
        return $entry
    }
    catch { Write-ExlLog 'WARN' "What Discover knows could not be read from the database: $($_.Exception.Message)"; return $null }
}

function Get-ExlHostHealth {
    <#
    .SYNOPSIS
        The health of this computer for a run: the tasks (Health.Tasks.Check), Discover, and the same as the JSON text that the report header carries
        (shape of ext.health). -Collecting: this run collects, so this computer is the collector. $null when it cannot be read (one warning in the
        log file): a health check never stops a run.
    #>
    param([Parameter(Mandatory)]$Settings, $Store, [switch]$Collecting, [datetime]$NowUtc = [datetime]::UtcNow)
    try {
        $collector = [bool]$Collecting -or ($null -ne $Store -and (Test-ExlCollectorHost -Store $Store))
        $tasks = if ($Settings.Health.Tasks.Check) { @(Get-ExlTaskHealth -Settings $Settings -Collector $collector -NowUtc $NowUtc) } else { @() }
        $discover = Get-ExlEngineDiscoverHealth -Settings $Settings -Store $Store
        if ($null -eq $discover) { $discover = Get-ExlDiscoverHealth -Settings $Settings -Store $Store -NowUtc $NowUtc }
        $document = [ordered]@{
            checkedUtc = $NowUtc.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
            checkedOn  = [Environment]::MachineName
            tasks      = @($tasks)
            discover   = $discover
        }
        return [pscustomobject]@{ Collector = $collector; Tasks = @($tasks); Discover = $discover; Json = ($document | ConvertTo-Json -Depth 6 -Compress) }
    }
    catch { Write-ExlLog 'WARN' "The health of the computer could not be read: $($_.Exception.Message)"; return $null }
}

function Write-ExlHostHealth {
    <#
    .SYNOPSIS
        The lines of a health result: console and log file, one line per task and per Discover message, with what to do under a problem.
        -OnlyProblems: the console shows the warnings only, the log file every line (a collection). -LogOnly: the log file only (a report).
    #>
    param([AllowNull()]$Health, [switch]$OnlyProblems, [switch]$LogOnly)
    if ($null -eq $Health) { return }
    $statusOf = @{ Ok = 'Ok'; Warn = 'Warn'; Fail = 'Warn'; Unknown = 'Info' }
    $lines = [Collections.Generic.List[object]]::new()
    foreach ($t in @($Health.Tasks)) { if ($t.text) { $lines.Add(@{ Status = $statusOf[[string]$t.state]; Text = [string]$t.text; Advice = [string]$t.advice; Problem = ([string]$t.state -in 'Warn', 'Fail') }) } }
    foreach ($m in @($Health.Discover.messages)) { $lines.Add(@{ Status = 'Warn'; Text = [string]$m.text; Advice = ''; Problem = $true }) }
    foreach ($line in $lines) {
        if ($LogOnly -or ($OnlyProblems -and -not $line.Problem)) {
            Write-ExlLog $(if ($line.Problem) { 'WARN' } else { 'INFO' }) (ConvertTo-ExlSafeText ($line.Text + $(if ($line.Advice) { ' ' + $line.Advice } else { '' })))
            continue
        }
        Write-ExlItem $line.Status $line.Text -Icon $(if ($line.Status -eq 'Info') { 'Calendar' })
        if ($line.Advice) { Write-ExlDetail $line.Advice }
    }
}

function Get-ExlFreeSpace {
    <# The free space of the volume of the database against Storage.MinFreeSpaceMB: Action, FloorBytes, FreeBytes (-1: not known), Volume, Known and Low. #>
    param([Parameter(Mandatory)]$Settings)
    $result = [pscustomobject]@{ Action = [string]$Settings.Storage.FreeSpaceAction; FloorBytes = [long]$Settings.Storage.MinFreeSpaceMB * 1MB; FreeBytes = -1L; Volume = $null; Known = $false; Low = $false }
    try {
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath([string]$Settings.Storage.DatabasePath)))
        $result.FreeBytes = [long]$drive.AvailableFreeSpace; $result.Volume = [string]$drive.Name; $result.Known = $true
        $result.Low = $result.FloorBytes -gt 0 -and $result.FreeBytes -lt $result.FloorBytes
    }
    catch { }
    return $result
}

function Test-ExlFreeSpace {
    <#
    .SYNOPSIS
        Before a collection: the free space of the volume of the database against Storage.MinFreeSpaceMB. FreeSpaceAction Warn (the default) says
        so and goes on, Stop ends the run with a message before anything is read or written (the error of the run, exit code 1), Off does not
        look. A volume that cannot be measured (a network path) is not checked. Returns what Get-ExlFreeSpace read.
    #>
    param([Parameter(Mandatory)]$Settings)
    $space = Get-ExlFreeSpace -Settings $Settings
    if ($space.Action -ieq 'Off' -or $space.FloorBytes -le 0) { return $space }
    if (-not $space.Known) { Write-ExlLog 'DEBUG' 'Free space: the volume of the database cannot be measured (a network path?): not checked.'; return $space }
    if (-not $space.Low) { Write-ExlLog 'INFO' ("Free space on {0}: {1} (Storage.MinFreeSpaceMB {2})." -f $space.Volume, (Format-ExlBytes $space.FreeBytes), (Format-ExlBytes $space.FloorBytes)); return $space }
    $what = "The volume of the database ({0}) has {1} free, below Storage.MinFreeSpaceMB ({2})." -f $space.Volume, (Format-ExlBytes $space.FreeBytes), (Format-ExlBytes $space.FloorBytes)
    $todo = 'Free some space on it, move the data folder to a larger volume that Exchange and the system do not use, or lower Storage.RetentionDays.'
    if ($space.Action -ieq 'Stop') { throw "$what Storage.FreeSpaceAction is Stop: the collection did not start and nothing was changed. $todo" }
    Write-ExlItem Warn "$what A full volume stops the collection. $todo"
    return $space
}

function Show-ExlHostHealth {
    <# -Mode Status: the scheduled tasks, Discover and the free space, with what to do about each problem. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings)
    $health = Get-ExlHostHealth -Settings $Settings -Store $Store
    $space = $null
    try { $space = Get-ExlFreeSpace -Settings $Settings } catch { Write-ExlLog 'DEBUG' "Free space could not be read: $($_.Exception.Message)" }
    if (-not $health -and -not $space) { return }
    Write-Host ''
    if ($health) {
        if (@($health.Tasks).Count -and $Settings.Health.Tasks.Check) { Write-ExlItem Info ('Scheduled tasks (read on {0}):' -f [Environment]::MachineName) -Icon Calendar }
        Write-ExlHostHealth -Health $health
        if (-not @($health.Discover.messages).Count -and $health.Discover.lastUtc) {
            Write-ExlItem Info ('Discover: last run {0}, {1} day(s) ago.' -f $health.Discover.lastUtc.Substring(0, 10), $health.Discover.ageDays) -Icon Calendar
        }
    }
    if ($space -and $space.Known -and $space.Action -ine 'Off' -and $space.FloorBytes -gt 0) {
        Write-ExlItem $(if ($space.Low) { 'Warn' } else { 'Ok' }) ('Free space on {0}: {1} (Storage.MinFreeSpaceMB {2}, Storage.FreeSpaceAction {3}).' -f $space.Volume, (Format-ExlBytes $space.FreeBytes), (Format-ExlBytes $space.FloorBytes), $space.Action) -Icon Database
    }
}

# Guided creation of the tasks (-Mode Status -CreateTasks, off unless asked): the tasks that do not exist, as the guide creates them (SYSTEM, highest run
# level, through Run-Collector.cmd). An existing task is never changed. Where this account or a policy refuses, the command of the guide is shown.

function Get-ExlTaskSchedule {
    <# How often a task of the tool runs and with which arguments, from its name; $null for a name this tool has no schedule for. #>
    param([Parameter(Mandatory)][string]$Name)
    if ($Name -match '(?i)collect') { return [pscustomobject]@{ Kind = 'Hourly'; Arguments = '-Mode Collect'; Text = 'every hour' } }
    if ($Name -match '(?i)daily') { return [pscustomobject]@{ Kind = 'Daily'; Arguments = '-Range Last24Hours -ReportType Detailed'; Text = 'every day at 07:00' } }
    if ($Name -match '(?i)month') { return [pscustomobject]@{ Kind = 'Monthly'; Arguments = '-Range PreviousMonth'; Text = 'the 1st of every month at 07:00' } }
    return $null
}

function Get-ExlTaskCommand {
    <# The schtasks command of the guide that creates one task, for an administrator to run when this tool cannot. #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Schedule, [Parameter(Mandatory)][string]$Root)
    $when = switch ($Schedule.Kind) { 'Hourly' { '/SC HOURLY' } 'Daily' { '/SC DAILY /ST 07:00' } 'Monthly' { '/SC MONTHLY /D 1 /ST 07:00' } }
    return 'schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "{0}" {1} /TR "\"{2}\" {3}"' -f $Name, $when, [IO.Path]::Combine($Root, 'Run-Collector.cmd'), $Schedule.Arguments
}

function Get-ExlHResultText {
    <# The code of the innermost exception of a chain (the COM error under the wrappers of PowerShell), as 8 hexadecimal digits; $null when there is none. #>
    param([Parameter(Mandatory)][Exception]$Exception)
    $code = $null
    for ($e = $Exception; $null -ne $e; $e = $e.InnerException) { if ($e.HResult) { $code = $e.HResult } }
    if ($null -eq $code) { return $null }
    return '{0:X8}' -f (ConvertTo-ExlUInt32 ([long]$code))
}

function Register-ExlScheduledTask {
    <#
    .SYNOPSIS
        Creates one task through the task scheduler objects; an existing task is never replaced. Created, and Code (the error as 8 hexadecimal digits) when it
        was not. The default is the task of the guide: SYSTEM (a service account, no password), highest run level.
    #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Schedule, [Parameter(Mandatory)][string]$Root,
        [string]$UserId = 'SYSTEM', [int]$LogonType = 5, [int]$RunLevel = 1, [datetime]$Now = [datetime]::Now)
    $result = [pscustomobject]@{ Created = $false; Code = $null }
    try {
        $invariant = [Globalization.CultureInfo]::InvariantCulture
        $service = New-Object -ComObject 'Schedule.Service'
        $service.Connect()
        $task = $service.NewTask(0)
        $task.RegistrationInfo.Description = 'Exchange Log Report'
        $task.Principal.LogonType = $LogonType
        $task.Principal.RunLevel = $RunLevel
        $task.Settings.Enabled = $true
        $task.Settings.StartWhenAvailable = $true
        $task.Settings.DisallowStartIfOnBatteries = $false
        $task.Settings.StopIfGoingOnBatteries = $false
        $task.Settings.MultipleInstances = 2
        switch ($Schedule.Kind) {
            'Hourly' {
                $trigger = $task.Triggers.Create(1)
                $trigger.StartBoundary = $Now.Date.AddHours($Now.Hour + 1).ToString("yyyy-MM-dd'T'HH:mm:ss", $invariant)
                $trigger.Repetition.Interval = 'PT1H'
            }
            'Daily' {
                $trigger = $task.Triggers.Create(2)
                $trigger.StartBoundary = $Now.Date.AddHours(7).ToString("yyyy-MM-dd'T'HH:mm:ss", $invariant)
                $trigger.DaysInterval = 1
            }
            'Monthly' {
                $trigger = $task.Triggers.Create(4)
                $trigger.StartBoundary = $Now.Date.AddHours(7).ToString("yyyy-MM-dd'T'HH:mm:ss", $invariant)
                $trigger.DaysOfMonth = 1
                $trigger.MonthsOfYear = 4095
            }
            default { throw "No schedule for $($Schedule.Kind)." }
        }
        $trigger.Enabled = $true
        $action = $task.Actions.Create(0)
        $action.Path = [IO.Path]::Combine($Root, 'Run-Collector.cmd')
        $action.Arguments = [string]$Schedule.Arguments
        $action.WorkingDirectory = $Root
        [void]$service.GetFolder('\').RegisterTaskDefinition($Name, $task, 2, $UserId, $null, $LogonType)
        $result.Created = $true
    }
    catch { $result.Code = Get-ExlHResultText $_.Exception }
    return $result
}

function Invoke-ExlTaskSetup {
    <#
    .SYNOPSIS
        -Mode Status -CreateTasks: creates the tasks of Health.Tasks.Names that do not exist and for which the tool knows a schedule (a name with
        collect: every hour; daily: every day at 07:00; month: the 1st of every month at 07:00), as SYSTEM. It needs an administrator window.
        Where it cannot create a task (not elevated, or Windows refuses: a policy of the computer) it changes nothing and shows the command that does it.
        Returns the number of tasks created. Never changes an exit code.
    #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Root)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $names = @(@($Settings.Health.Tasks.Names) | Where-Object { $_ -and $seen.Add([string]$_) })
    Write-Host ''
    Write-ExlItem Info 'Scheduled tasks to create (-CreateTasks): the tasks that do not exist yet. An existing task is never changed.' -Icon Calendar
    if (-not $names.Count) { Write-ExlItem Info 'Health.Tasks.Names is empty: there is no task to create.'; return 0 }
    $elevated = Test-ExlElevated
    $records = @(Read-ExlScheduledTask -Name $names)
    $created = 0
    foreach ($name in $names) {
        $record = $records | Where-Object { $_.Name -eq $name } | Select-Object -First 1
        $shown = ConvertTo-ExlSafeText $name
        $schedule = Get-ExlTaskSchedule -Name $name
        if ($null -ne $record -and -not $record.Readable) { Write-ExlItem Warn ('Task "{0}" could not be read: nothing was created for it.' -f $shown); continue }
        if ($null -ne $record -and $record.Found) { Write-ExlItem Info ('Task "{0}" already exists: left as it is.' -f $shown); continue }
        if ($null -eq $schedule) { Write-ExlItem Info ('No schedule is known for the task "{0}": create it yourself (developer guide, chapter 7).' -f $shown); continue }
        $command = Get-ExlTaskCommand -Name $name -Schedule $schedule -Root $Root
        if (-not $elevated) {
            Write-ExlItem Warn ('Task "{0}" was not created: creating a task needs a PowerShell window run as administrator. Nothing was changed.' -f $shown)
            Write-ExlDetail $command
            continue
        }
        $made = Register-ExlScheduledTask -Name $name -Schedule $schedule -Root $Root
        if ($made.Created) { $created++; Write-ExlItem Ok ('Task "{0}" created: {1}, as SYSTEM.' -f $shown, $schedule.Text); continue }
        if ($made.Code -in $script:TaskPolicyRefusalCodes) {
            Write-ExlItem Warn $script:TaskPolicyRefusal.Text
            Write-ExlDetail $script:TaskPolicyRefusal.Advice
        }
        else { Write-ExlItem Warn ('Task "{0}" could not be created{1}. Nothing was changed.' -f $shown, $(if ($made.Code) { " (error 0x$($made.Code))" } else { '' })) }
        Write-ExlDetail $command
    }
    return $created
}

#endregion

#region 8b. Integrity ledger -----------------------------------------------------------------------

# Every run that wrote closes with one signed seal in the database (Engine.Integrity.cs). The signing key is a file of the configuration folder, protected
# by DPAPI (the scope of Security.IntegrityKeyScope) and created with its final access control in one step, like the mail credential; its public part is
# next to it. What the ledger cannot do: it does not stop an administrator, nor anyone who holds the key file and can use it.
$script:IntegrityKeyName = 'ExchangeLogReport.seal.key'
$script:IntegrityPublicKeyName = 'ExchangeLogReport.seal.pub'
$script:IntegrityKeyFormat = 1
$script:IntegrityEntropyBytes = 32
$script:IntegrityWarned = $false

function Get-ExlIntegrityPath {
    <# The signing key file and its public key file: in the folder of the configuration file (or of the package, without a settings object). #>
    param($Settings, [string]$Root = $script:ToolRoot)
    $configPath = Get-ExlMember $Settings 'ConfigPath'
    $folder = if ($configPath) { Split-Path ([string]$configPath) -Parent } else { Join-Path $Root 'config' }
    [pscustomobject]@{ Key = Join-Path $folder $script:IntegrityKeyName; Public = Join-Path $folder $script:IntegrityPublicKeyName }
}

function Read-ExlIntegrityKey {
    <# The signing key of a key file; $null when there is no file. A file this account cannot read (written by another account in scope User, or on another computer) is an error with its reason. #>
    param([Parameter(Mandatory)][string]$KeyFile)
    if (-not (Test-Path -LiteralPath $KeyFile -PathType Leaf)) { return $null }
    $data = Get-Content -LiteralPath $KeyFile -Raw -Encoding utf8 | ConvertFrom-Json
    if (-not $data.PSObject.Properties['Format'] -or [int]$data.Format -gt $script:IntegrityKeyFormat) { throw "The signing key file $KeyFile is in a format this version does not read." }
    $scope = if ([string]$data.Scope -ieq 'Computer') { [Security.Cryptography.DataProtectionScope]::LocalMachine } else { [Security.Cryptography.DataProtectionScope]::CurrentUser }
    try { $pkcs8 = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String([string]$data.Key), [Convert]::FromBase64String([string]$data.Entropy), $scope) }
    catch { throw ("The signing key file {0} cannot be read by {1} on {2}: it was written by {3} on {4} (DPAPI scope {5}). Set Security.IntegrityKeyScope = 'Computer' for a key that the task account and the administrators must share." -f $KeyFile, [Security.Principal.WindowsIdentity]::GetCurrent().Name, [Environment]::MachineName, $data.WrittenBy, $data.Computer, $data.Scope) }
    try { return [ExchangeLogReport.IntegrityLedger]::FromPkcs8($pkcs8) }
    finally { [Array]::Clear($pkcs8, 0, $pkcs8.Length) }
}

function New-ExlIntegrityKey {
    <# Creates the signing key and its public key file; the private file is created with its final access control in one operation (SYSTEM, the administrators and this account). Returns the key. #>
    param([Parameter(Mandatory)]$Paths, [ValidateSet('User', 'Computer')][string]$Scope = 'Computer')
    $key = [ExchangeLogReport.IntegrityLedger]::NewKey()
    $dpapiScope = if ($Scope -eq 'Computer') { [Security.Cryptography.DataProtectionScope]::LocalMachine } else { [Security.Cryptography.DataProtectionScope]::CurrentUser }
    $entropy = [byte[]]::new($script:IntegrityEntropyBytes)
    [Security.Cryptography.RandomNumberGenerator]::Fill($entropy)
    $protected = [Security.Cryptography.ProtectedData]::Protect($key.Pkcs8, $entropy, $dpapiScope)
    $content = [ordered]@{
        Tool = 'Exchange Log Report'; Format = $script:IntegrityKeyFormat; Purpose = 'integrity ledger'; Scope = $Scope; KeyId = $key.KeyId
        Key = [Convert]::ToBase64String($protected); Entropy = [Convert]::ToBase64String($entropy)
        WrittenBy = [Security.Principal.WindowsIdentity]::GetCurrent().Name; Computer = [Environment]::MachineName; Written = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
    } | ConvertTo-Json
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes($content)
    $directory = Split-Path $Paths.Key -Parent
    [void][IO.Directory]::CreateDirectory($directory)
    $target = if (Test-Path -LiteralPath $Paths.Key) { Join-Path $directory ('.{0}.{1}.tmp' -f $script:IntegrityKeyName, [guid]::NewGuid().ToString('N')) } else { $Paths.Key }
    $written = $false
    try {
        $stream = [IO.FileSystemAclExtensions]::Create([IO.FileInfo]::new($target), [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::FullControl,
            [IO.FileShare]::None, 4096, [IO.FileOptions]::None, (New-ExlCredentialSecurity))
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush() } finally { $stream.Dispose() }
        if ($target -ne $Paths.Key) { [IO.File]::Move($target, $Paths.Key, $true) }
        $written = $true
    }
    finally { if (-not $written -and (Test-Path -LiteralPath $target)) { Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue } }
    [IO.File]::WriteAllText($Paths.Public, [ExchangeLogReport.IntegrityLedger]::PublicKeyText($key), [Text.UTF8Encoding]::new($false))
    Write-ExlLog 'INFO' ("Integrity: signing key created, fingerprint {0} (DPAPI scope {1}), written to {2}" -f $key.KeyId, $Scope, $Paths.Key)
    Write-ExlEvent 3002 Information ("A key file was written (kind integrity ledger, DPAPI scope {0}, key id {1})." -f $Scope, $key.KeyId.Substring(0, 16))
    Write-ExlEvent 5001 Information ("Integrity signing key created (fingerprint {0})." -f $key.KeyId) -Always
    return $key
}

function Get-ExlIntegritySetting {
    param([Parameter(Mandatory)]$Settings)
    $security = Get-ExlMember $Settings 'Security'
    $read = {
        param([string]$Name, $Default)
        $value = Get-ExlMember $security $Name
        if ($null -eq $value) { return $Default }
        return $value
    }
    [pscustomobject]@{ Enabled = [bool](& $read 'IntegrityLedger' $true); Scope = [string](& $read 'IntegrityKeyScope' 'Computer') }
}

function Invoke-ExlIntegritySeal {
    <#
        Closes a run that wrote: one signed seal with the rows the run added. The first seal creates the signing key. Never fails the run and never changes
        its exit code: a failure is one note, the run stays unsealed, and the next seal says so. Returns the notes (strings) and the result of the seal.
    #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][long]$RunId, [hashtable]$Counters = @{})
    $setting = Get-ExlIntegritySetting -Settings $Settings
    if (-not $setting.Enabled) { return [pscustomobject]@{ Info = @(); Warnings = @(); Result = $null } }
    $info = [Collections.Generic.List[string]]::new()
    $warnings = [Collections.Generic.List[string]]::new()
    $result = $null
    try {
        $paths = Get-ExlIntegrityPath -Settings $Settings
        $key = Read-ExlIntegrityKey -KeyFile $paths.Key
        if (-not $key) { $key = New-ExlIntegrityKey -Paths $paths -Scope $setting.Scope; $info.Add("Integrity: the signing key was created ($($paths.Key)); its fingerprint is $($key.KeyId). Keep $($script:IntegrityPublicKeyName) with the configuration: it is the copy a verification compares with.") }
        $result = $Store.Seal($key, $RunId, [Security.Principal.WindowsIdentity]::GetCurrent().User.Value, $script:ToolVersion, $Counters)
        Write-ExlLog 'INFO' ("Integrity: seal {0} written ({1}): {2} message event(s) and {3} SMTP transaction(s) sealed in {4:0.0} s, {5} range(s), hash {6}" -f $result.Seq, $result.Reason, $result.NewMessages, $result.NewSmtp, $result.Seconds, $result.Ranges, $result.Hash.Substring(0, 16))
        Write-ExlEvent 5000 Information ("Integrity seal {0} written (hash {1})." -f $result.Seq, $result.Hash.Substring(0, 16)) -Always
        if ($result.Reason -eq 'key-change') { $warnings.Add("Integrity: the signing key changed: the chain restarted at seal $($result.Seq). The seals before it verify with the old public key kept in the database.") }
        if ($result.Reason -eq 'gap') { $warnings.Add("Integrity: an earlier run was not sealed; this seal covers what it wrote.") }
        if ($result.Reason -eq 'genesis' -and $result.Adopted -gt 0) { $info.Add("Integrity: the ledger starts with this run. The $(Format-ExlNumber $result.Adopted) row(s) the database already held are adopted, not vouched for.") }
    }
    catch {
        Write-ExlLog 'WARN' ("Integrity: the run could not be sealed: {0}" -f $_.Exception.Message)
        Write-ExlEvent 2006 Warning 'Integrity: the run could not be sealed; the next run seals again.'
        $warnings.Add("Integrity: this run could not be sealed ($(ConvertTo-ExlSafeText $_.Exception.Message)). Nothing else is affected: the next run seals again and says that one run was not sealed.")
    }
    [pscustomobject]@{ Info = $info.ToArray(); Warnings = $warnings.ToArray(); Result = $result }
}

function Get-ExlTempFolder {
    <# Storage.TempFolder, or a tmp folder next to the database (inside its protected folder). #>
    param([Parameter(Mandatory)]$Settings)
    $storage = if ($Settings -is [Collections.IDictionary]) { $Settings['Storage'] } else { $Settings.Storage }
    $configured = if ($storage -is [Collections.IDictionary]) { if ($storage.Contains('TempFolder')) { [string]$storage['TempFolder'] } } elseif ($storage.PSObject.Properties['TempFolder']) { [string]$storage.TempFolder }
    if ($configured) { return $configured }
    $database = if ($storage -is [Collections.IDictionary]) { [string]$storage['DatabasePath'] } else { [string]$storage.DatabasePath }
    return Join-Path ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($database))) 'tmp'
}

function Remove-ExlStaleWorkFile {
    <#
        The work file of a report (.report-<32 hexadecimal digits>.tmp and the journal files SQLite adds) that a process killed during a large report left
        in the report folder, in Report.ScratchFolder, in the folder of the database or in the temporary folder of the database: removed when it is more than
        two hours old and nothing holds it open. Only that name; any other file is never touched. Returns the number removed.
    #>
    param([Parameter(Mandatory)]$Settings, [datetime]$Now = [datetime]::UtcNow, [int]$MinAgeHours = 2)
    $folders = [Collections.Generic.List[string]]::new()
    foreach ($candidate in @([string]$Settings.Report.OutputPath, [string]$Settings.Report.ScratchFolder, [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath([string]$Settings.Storage.DatabasePath)), (Get-ExlTempFolder -Settings $Settings))) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Container) -and -not @($folders | Where-Object { [string]::Equals($_, $candidate, [StringComparison]::OrdinalIgnoreCase) }).Count) { $folders.Add($candidate) }
    }
    $removed = 0
    foreach ($folder in $folders) {
        try {
            foreach ($file in [IO.Directory]::EnumerateFiles($folder)) {
                if ([IO.Path]::GetFileName($file) -cnotmatch '^\.report-[0-9a-f]{32}\.tmp(-journal|-wal|-shm)?$') { continue }
                try {
                    if ([IO.File]::GetLastWriteTimeUtc($file) -gt $Now.AddHours(-$MinAgeHours)) { continue }
                    if ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint) { continue }
                    [IO.File]::Delete($file)
                    $removed++
                    Write-ExlLog 'INFO' "Work file of an interrupted report removed: $file"
                }
                catch { Write-ExlLog 'DEBUG' "Work file $file not removed: $($_.Exception.Message)" }
            }
        }
        catch { Write-ExlLog 'DEBUG' "Folder $folder not read for work files: $($_.Exception.Message)" }
    }
    return $removed
}

function Get-ExlOldReportNote {
    <#
        Report.RetentionDays is 0 (reports are kept for ever) and reports older than the database retention (Storage.RetentionDays) are still in the report
        folder: one sentence with their number and the oldest date. They hold the same personal data as the database, in clear. Nothing is deleted.
    #>
    param([Parameter(Mandatory)]$Settings, [datetime]$Now = [datetime]::UtcNow)
    if ([int]$Settings.Report.RetentionDays -gt 0) { return }
    $root = [string]$Settings.Report.OutputPath
    if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { return }
    $limit = $Now.ToUniversalTime().AddDays(-[int]$Settings.Storage.RetentionDays)
    $prefix = [regex]::Escape([string]$Settings.Report.FilePrefix)
    $folderPattern = '^' + $prefix + '_(?:Edge)?(?:Usage|Detailed)_\d{8}-\d{4}_\d{8}-\d{4}_(?:.+_)?\d{6}_[0-9a-f]{8}$'
    $filePattern = '^' + $prefix + '_(?:Edge)?(?:Usage|Detailed)_.+\.(html|csv|zip)$'
    $count = 0; $oldest = [datetime]::MaxValue
    try {
        foreach ($entry in [IO.Directory]::EnumerateFileSystemEntries($root)) {
            $name = [IO.Path]::GetFileName($entry)
            $isFolder = [IO.Directory]::Exists($entry)
            if (-not ($isFolder -and $name -cmatch $folderPattern) -and -not (-not $isFolder -and $name -cmatch $filePattern)) { continue }
            $when = if ($isFolder) { [IO.Directory]::GetCreationTimeUtc($entry) } else { [IO.File]::GetLastWriteTimeUtc($entry) }
            if ($when -ge $limit) { continue }
            $count++
            if ($when -lt $oldest) { $oldest = $when }
        }
    }
    catch { Write-ExlLog 'DEBUG' "Old reports not counted: $($_.Exception.Message)"; return }
    if (-not $count) { return }
    return ("Report folder: {0} report(s) in {1} are older than the database ({2} days of retention; the oldest is from {3}) and Report.RetentionDays is 0, so they are never removed. They hold the same personal data as the database, in clear. Nothing is deleted: set Report.RetentionDays to remove them." -f $count, $root, $Settings.Storage.RetentionDays, $oldest.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture))
}

function Show-ExlProtectionStatus {
    <# -Mode Status: what the protection of the folders and the integrity ledger say; -VerifyIntegrity reads every seal and every sealed row again. Never changes an exit code. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings, [switch]$VerifyIntegrity)
    Write-Host ''
    foreach ($line in @(Get-ExlProtectionStatus -Settings $Settings)) { Write-ExlItem Info $line }
    $state = Get-ExlIntegrityState -Store $Store -Settings $Settings -Anchor
    foreach ($line in $state.Lines) { Write-ExlItem $(if ($state.Valid) { 'Info' } else { 'Warn' }) $line }
    if (-not $VerifyIntegrity) { return }
    Write-ExlItem Info 'Integrity: reading every seal and every sealed row again (Ctrl+C stops it, the priority is lowered)...'
    $result = Invoke-ExlIntegrityVerification -Store $Store -Settings $Settings
    if ($result.Cancelled) { Write-ExlItem Warn 'Integrity: the verification was stopped before the end.'; return }
    $problems = @($result.Findings | Where-Object { $_.Code -notin 'Adopted', 'ChainRestarted' })
    if ($result.Valid) {
        Write-ExlItem Ok ("Integrity: verified {0} seal(s) and {1} row(s) in {2} range(s) in {3}: all valid." -f (Format-ExlNumber $result.Seals), (Format-ExlNumber $result.Rows), (Format-ExlNumber $result.Ranges), (Format-ExlDuration $result.Seconds))
    }
    else { foreach ($finding in $problems) { Write-ExlItem Warn $finding.Text } }
    foreach ($finding in @($result.Findings | Where-Object { $_.Code -in 'Adopted', 'ChainRestarted' })) { Write-ExlItem Info $finding.Text }
}

function Get-ExlIntegrityAnchor {
    <# The highest seal number the tool wrote to the Application log (event 5000), or 0 when there is none or the log cannot be read. Only the numbers: nothing else is read from the event. #>
    try {
        $event = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = $script:EventSource; Id = 5000 } -MaxEvents 1 -ErrorAction Stop
        if ($event -and $event.Properties.Count -and [string]$event.Properties[0].Value -match 'seal (\d+) written') { return [long]$Matches[1] }
    }
    catch { Write-ExlLog 'DEBUG' "Integrity: the anchor events could not be read: $($_.Exception.Message)" }
    return 0
}

function Get-ExlIntegrityState {
    <# The cheap check of the ledger: the notes to show (empty when all is well and -Quiet), the state object. -Anchor also compares with the last event 5000. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings, [switch]$Anchor)
    $setting = Get-ExlIntegritySetting -Settings $Settings
    if (-not $setting.Enabled) { return [pscustomobject]@{ State = $null; Lines = @('Integrity: the ledger is off (Security.IntegrityLedger = $false).'); Valid = $true } }
    $paths = Get-ExlIntegrityPath -Settings $Settings
    $expected = $null
    if (Test-Path -LiteralPath $paths.Public -PathType Leaf) { try { $expected = [ExchangeLogReport.IntegrityLedger]::KeyIdOfText([IO.File]::ReadAllText($paths.Public)) } catch { $expected = $null } }
    $lines = [Collections.Generic.List[string]]::new()
    try { $state = $Store.CheckIntegrity($expected) }
    catch { return [pscustomobject]@{ State = $null; Lines = @("Integrity: the ledger could not be checked ($(ConvertTo-ExlSafeText $_.Exception.Message))."); Valid = $true } }
    $valid = $state.Valid
    if (-not $state.Started) { $lines.Add($state.Summary) }
    else {
        foreach ($note in $state.Notes) { $lines.Add($note.Text) }
        if ($state.Valid) { $lines.Add($state.Summary + ' (' + [DateTimeOffset]::FromUnixTimeMilliseconds($state.LastTimeMs).UtcDateTime.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) + ' UTC)') }
        if ($Anchor) {
            $anchored = Get-ExlIntegrityAnchor
            if ($anchored -gt $state.LastSeq) {
                $valid = $false
                $lines.Add("Integrity: the last seal written by this tool (event 5000: seal $anchored) is newer than the database (seal $($state.LastSeq)): an older file was restored.")
            }
        }
    }
    [pscustomobject]@{ State = $state; Lines = $lines.ToArray(); Valid = $valid }
}

function Invoke-ExlIntegrityVerification {
    <# -Mode Status -VerifyIntegrity: every seal and every range read again. Read-only, interruptible (Ctrl+C), below-normal priority. Returns the result. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)]$Settings)
    $paths = Get-ExlIntegrityPath -Settings $Settings
    $expected = $null
    if (Test-Path -LiteralPath $paths.Public -PathType Leaf) { try { $expected = [ExchangeLogReport.IntegrityLedger]::KeyIdOfText([IO.File]::ReadAllText($paths.Public)) } catch { $expected = $null } }
    $process = [Diagnostics.Process]::GetCurrentProcess()
    $priority = $process.PriorityClass
    try {
        try { $process.PriorityClass = [Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
        return $Store.VerifyIntegrityInteractive($expected)
    }
    finally { try { $process.PriorityClass = $priority } catch { } }
}
#endregion

function Enter-ExlLock {
    <#
        Prevents two executions from collecting (or upgrading the database) at the same time. Release with Exit-ExlLock. -NoWait: $null when the
        lock is taken. -BusyMessage: the error when the wait ends, {0} the owner of the lock.
    #>
    param([Parameter(Mandatory)][string]$Path, [int]$TimeoutSeconds = 30, [switch]$NoWait, [string]$BusyMessage)
    # The lock is the first file of a new installation: its folder (the data folder) is created already protected.
    [void](New-ExlProtectedFolder -Path (Split-Path $Path -Parent) -Kind data)
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ($true) {
        try {
            $stream = [IO.FileStream]::new($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
            $stream.SetLength(0)
            $bytes = [Text.Encoding]::UTF8.GetBytes(("{0} pid {1} since {2:o}" -f [Environment]::MachineName, $PID, (Get-Date)))
            $stream.Write($bytes, 0, $bytes.Length); $stream.Flush()
            return $stream
        } catch [IO.IOException] {
            if ($NoWait) { return $null }
            if ([DateTime]::UtcNow -ge $deadline) {
                $owner = try { [IO.File]::ReadAllText($Path) } catch { 'unknown' }
                if ($BusyMessage) { throw ($BusyMessage -f $owner) }
                throw "Another execution is already collecting ($owner). Wait for it to finish, or build the report without -Collect: it uses the data already collected."
            }
            Start-Sleep -Seconds 2
        }
    }
}

function Exit-ExlLock { param($Lock) if ($Lock) { $Lock.Dispose() } }

#endregion


#region 9. Discovery of the log paths ------------------------------------------------------------

function ConvertTo-ExlRemotePath {
    <#
    .SYNOPSIS
        Folder of a server as seen from the collector: unchanged on the collector itself (a local path is
        faster), administrative share of its drive for the other servers (D:\Logs -> \\EXCH01\D$\Logs).
    #>
    param([Parameter(Mandatory)][string]$Server, [AllowEmptyString()][AllowNull()][string]$Path, [switch]$Local)
    if (-not $Path) { return $null }
    $p = $Path.Trim().TrimEnd('\')
    if ($Local -or $p.StartsWith('\\')) { return $p }
    if ($p -match '^([A-Za-z]):(\\.*)?$') { return '\\{0}\{1}${2}' -f $Server, $Matches[1].ToUpperInvariant(), $Matches[2] }
    return $p
}

function Get-ExlIisLogFolders {
    <#
    .SYNOPSIS
        Log folder (directory\W3SVC<id>), format, target and Exchange role of each IIS site of a server,
        read from its applicationHost.config (through \\<server>\ADMIN$: local administrator rights are
        needed). Returns $null when the file cannot be read.
        A site is an Exchange site when one of its virtual directories points to the Exchange front end
        (...\FrontEnd\HttpProxy\...) or back end (...\ClientAccess\...), or runs in an MSExchange* pool:
        Exchange itself is not queried, so a custom OWA/ECP site is found the same way as the default ones.
    #>
    param([Parameter(Mandatory)][string]$Server, [switch]$Local, [string]$File)
    $drive = 'C:'
    if (-not $File) {
        if ($Local) { $File = Join-ExlPath $env:SystemRoot 'System32\inetsrv\config\applicationHost.config'; $drive = $env:SystemDrive }
        else {
            $File = "\\$Server\ADMIN`$\System32\inetsrv\config\applicationHost.config"
            if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $null }
            foreach ($letter in 'C', 'D', 'E', 'F') { if (Test-Path -LiteralPath "\\$Server\$letter`$\Windows\System32\inetsrv" -PathType Container) { $drive = "$($letter):"; break } }
        }
    }
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $null }
    $xml = [xml]::new()
    $stream = [IO.FileStream]::new($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { $xml.Load($stream) } finally { $stream.Dispose() }
    $attribute = { param($Node, [string]$Name, [string]$Default) if ($null -ne $Node -and $Node.GetAttribute($Name)) { $Node.GetAttribute($Name) } else { $Default } }
    $expand = { param([string]$Directory) ($Directory -replace '(?i)%SystemDrive%', $drive) -replace '(?i)%(SystemRoot|windir)%', "$drive\Windows" }
    $defaults = $xml.SelectSingleNode('/configuration/system.applicationHost/sites/siteDefaults/logFile')
    $directory = & $attribute $defaults 'directory' '%SystemDrive%\inetpub\logs\LogFiles'
    $format = & $attribute $defaults 'logFormat' 'W3C'
    $target = & $attribute $defaults 'logTargetW3C' 'File'
    $enabled = (& $attribute $defaults 'enabled' 'true') -ne 'false'
    $sites = foreach ($site in @($xml.SelectNodes('/configuration/system.applicationHost/sites/site'))) {
        $node = $site.SelectSingleNode('logFile')
        $id = $site.GetAttribute('id')
        $roles = [Collections.Generic.List[string]]::new()
        $vdirs = [Collections.Generic.List[string]]::new()
        $applications = [Collections.Generic.List[object]]::new()
        foreach ($app in @($site.SelectNodes('application'))) {
            $path = $app.GetAttribute('path')
            $physical = & $attribute $app.SelectSingleNode("virtualDirectory[@path='/']") 'physicalPath' ''
            $role = if ($physical -match '(?i)\\FrontEnd\\HttpProxy(\\|$)') { 'FrontEnd' } elseif ($physical -match '(?i)\\ClientAccess(\\|$)') { 'BackEnd' } elseif ($app.GetAttribute('applicationPool') -like 'MSExchange*') { 'Exchange' }
            $applications.Add([pscustomobject]@{ Site = $site.GetAttribute('name'); Path = $path; PhysicalPath = & $expand $physical; Role = $role })
            if (-not $role) { continue }
            $roles.Add($role)
            $top = $path.Trim('/').Split('/')[0]
            if ($top -and -not $vdirs.Contains($top)) { $vdirs.Add($top) }
        }
        $siteName = $site.GetAttribute('name')
        $exchangeRole = if ($roles -contains 'FrontEnd') { 'FrontEnd' } elseif ($roles -contains 'BackEnd') { 'BackEnd' } elseif ($vdirs.Count) { if ($siteName -eq $script:ExchangeSites.IisBackEndPath) { 'BackEnd' } else { 'FrontEnd' } }
        foreach ($a in $applications) { if ($a.Role -eq 'Exchange') { $a.Role = $exchangeRole } }
        [pscustomobject]@{
            Name    = $siteName
            Id      = $id
            Folder  = Join-ExlPath (& $expand (& $attribute $node 'directory' $directory)) "W3SVC$id"
            Format  = & $attribute $node 'logFormat' $format
            Target  = & $attribute $node 'logTargetW3C' $target
            Enabled = (& $attribute $node 'enabled' $(if ($enabled) { 'true' } else { 'false' })) -ne 'false'
            Role    = $exchangeRole
            Vdirs   = $vdirs -join ', '
            Applications = $applications.ToArray()
        }
    }
    [pscustomobject]@{ Central = & $attribute $xml.SelectSingleNode('/configuration/system.applicationHost/log') 'centralLogFileMode' 'Site'; Sites = @($sites)
        SystemDrive = $drive; File = $File; Xml = $xml }
}

function Get-ExlIisSiteMap {
    <#
    .SYNOPSIS
        Exchange IIS sites of a server, from its applicationHost.config: the folders of Default Web Site
        and Exchange Back End (IisFrontEndPath, IisBackEndPath), the other sites hosting Exchange virtual
        directories (Custom) and the settings that leave holes in the data (Problems).
        Folders are as seen from this computer. $null when applicationHost.config cannot be read.
    #>
    param([Parameter(Mandatory)][string]$Server, [switch]$Local, [string]$File)
    $iis = Get-ExlIisLogFolders -Server $Server -Local:$Local -File $File
    if (-not $iis) { return $null }
    $map = [ordered]@{ Central = $iis.Central; IisFrontEndPath = $null; IisBackEndPath = $null; Custom = [Collections.Generic.List[object]]::new(); Problems = [Collections.Generic.List[string]]::new()
        Applications = @($iis.Sites | Where-Object Role | ForEach-Object { $_.Applications }); SystemDrive = $iis.SystemDrive; File = $iis.File; Xml = $iis.Xml }
    foreach ($site in @($iis.Sites | Where-Object Role)) {
        $folder = ConvertTo-ExlRemotePath -Server $Server -Path $site.Folder -Local:$Local
        $key = @($script:ExchangeSites.Keys | Where-Object { $script:ExchangeSites[$_] -eq $site.Name }) | Select-Object -First 1
        if ($key) { $map[$key] = $folder }
        else { $map.Custom.Add([pscustomobject]@{ Name = $site.Name; Id = $site.Id; Role = $site.Role; Vdirs = $site.Vdirs; Folder = $folder }) }
        $what = "IIS site '$($site.Name)'" + $(if ($key) { '' } else { " ($($site.Vdirs))" })
        if (-not $site.Enabled) { $map.Problems.Add("$what has logging disabled: its traffic is not in the reports.") }
        elseif ($site.Target -notmatch 'File') { $map.Problems.Add("$what logs to $($site.Target) only (no log file): its traffic is not in the reports.") }
        elseif ($site.Format -ne 'W3C') { $map.Problems.Add("$what logs in $($site.Format) format; the tool reads W3C logs only.") }
    }
    if ($map.Central -ne 'Site') { $map.Problems.Add("IIS central logging ($($map.Central)) is not supported: the tool reads one log folder per site.") }
    return [pscustomobject]$map
}

function Test-ExlIisSites {
    <#
    .SYNOPSIS
        Collection check of the IIS log folders of a server against its applicationHost.config (read
        at every collection: the IIS settings are the reference). A folder changed since -Mode Discover,
        a new or removed custom Exchange site: the server object is updated so that the new folders
        are read by this collection, and the change is reported (Drift: run -Mode Discover again).
        A folder set in the Servers block of the configuration is kept.
        Returns the findings as (Status, Text, Drift) entries. -File: an applicationHost.config to check
        instead of the server's own (tests).
    #>
    param([Parameter(Mandatory)]$Server, [switch]$Local, [string]$File, $Sources)
    $notes = [Collections.Generic.List[object]]::new()
    $note = { param($Status, $Text, [bool]$Drift) $notes.Add([pscustomobject]@{ Status = $Status; Text = $Text; Drift = $Drift }) }
    $map = $null
    try { $map = Get-ExlIisSiteMap -Server $Server.Name -Local:$Local -File $File } catch { Write-ExlLog 'WARN' "$($Server.Name): applicationHost.config: $($_.Exception.Message)" }
    if (-not $map) {
        & $note 'Warn' "IIS settings not readable (\\$($Server.Name)\ADMIN`$\System32\inetsrv\config\applicationHost.config): the IIS log folders could not be checked." $false
        return $notes.ToArray()
    }
    $same = { param($A, $B) [string]::Equals((ConvertTo-ExlRemotePath -Server $Server.Name -Path $A), (ConvertTo-ExlRemotePath -Server $Server.Name -Path $B), [StringComparison]::OrdinalIgnoreCase) }
    foreach ($key in $script:ExchangeSites.Keys) {
        $live = $map.$key
        if (-not $live -or (& $same $live $Server.$key)) { continue }
        $site = $script:ExchangeSites[$key]
        switch ($Server.Origin[$key]) {
            { $_ -in 'Configuration', 'ConfigurationRoot' } { & $note 'Info' "IIS site '$site' logs to $live; the configuration sets $($Server.$key) (kept: the configuration wins)." $false }
            'Discover' { & $note 'Warn' "IIS logs of '$site' moved to $live (was $($Server.$key)): read from the new folder. Run -Mode Discover to record it." $true }
            default { Write-ExlLog 'INFO' "$($Server.Name): IIS site '$site' logs to $live (from applicationHost.config)." }
        }
        if ($Server.Origin[$key] -notin 'Configuration', 'ConfigurationRoot') { $Server.$key = $live; $Server.Origin[$key] = 'IIS' }
    }
    $known = @($Server.IisCustomSites | Where-Object { $_ })
    foreach ($c in $map.Custom) {
        $before = @($known | Where-Object Name -eq $c.Name) | Select-Object -First 1
        $what = "custom IIS site '$($c.Name)' ($($c.Vdirs), $(if ($c.Role -eq 'BackEnd') { 'back end' } else { 'front end' }))"
        if (-not $before) {
            if ($Server.Discovered) { & $note 'Warn' "New $what since -Mode Discover: read from now on ($($c.Folder)). Run -Mode Discover to record it." $true }
            else { & $note 'Info' "$what found in applicationHost.config: its logs are read too ($($c.Folder))." $false }
        }
        elseif (-not (& $same $c.Folder $before.Folder)) { & $note 'Warn' "IIS logs of the $what moved to $($c.Folder) (was $($before.Folder)): read from the new folder. Run -Mode Discover to record it." $true }
    }
    foreach ($k in $known) {
        if (-not @($map.Custom | Where-Object Name -eq $k.Name).Count) { & $note 'Warn' "Custom IIS site '$($k.Name)' no longer hosts Exchange virtual directories (or was removed). Run -Mode Discover to record it." $true }
    }
    $Server.IisCustomSites = @($map.Custom)
    foreach ($p in $map.Problems) { & $note 'Warn' $p $false }
    foreach ($n in Update-ExlApplicationLogPaths -Server $Server -Map (Get-ExlApplicationLogMap -Server $Server -IisMap $map -Local:$Local -Sources $Sources)) {
        $notes.Add($n)
    }
    return $notes.ToArray()
}

function Read-ExlConfigurationXml {
    param([Parameter(Mandatory)][string]$Path)
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $stream = [IO.FileStream]::new($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    $reader = $null
    try {
        $reader = [Xml.XmlReader]::Create($stream, $settings)
        $xml = [xml]::new()
        $xml.XmlResolver = $null
        $xml.Load($reader)
        return , $xml
    }
    finally { if ($reader) { $reader.Dispose() }; $stream.Dispose() }
}

function Get-ExlApplicationLogMap {
    <# Only settings of the formats parsed by this tool: not MAPI LogPath / LogFilePath, nor native EWS logs. #>
    param([Parameter(Mandatory)]$Server, [Parameter(Mandatory)]$IisMap, [switch]$Local, $Sources)
    $entries = [Collections.Generic.List[object]]::new()
    $failed = [Collections.Generic.List[object]]::new()
    $problems = [Collections.Generic.List[string]]::new()
    $cache = @{}
    $protocols = @{ autodiscover = 'Autodiscover'; ews = 'Ews'; mapi = 'Mapi'; oab = 'Oab'; owa = 'Owa'; ecp = 'Ecp'
        rpc = 'RpcHttp'; powershell = 'PowerShell'; 'microsoft-server-activesync' = 'Eas'; 'owa/calendar' = 'OwaCalendar' }
    $apps = @(if ($IisMap.PSObject.Properties['Applications']) { $IisMap.Applications })
    $expand = {
        param([string]$Path, [string]$Installation = $Server.ExchangePath)
        $variables = @{ ExchangeInstallPath = $Installation.TrimEnd('\') + '\'; SystemDrive = $IisMap.SystemDrive
            SystemRoot = "$($IisMap.SystemDrive)\Windows"; windir = "$($IisMap.SystemDrive)\Windows" }
        foreach ($m in [regex]::Matches($Path, '%([^%]+)%')) {
            if (-not $variables.ContainsKey($m.Groups[1].Value)) { throw [FormatException]::new("Unresolved path variable $($m.Value).") }
        }
        $text = [regex]::Replace($Path.Trim(), '%([^%]+)%', {
                param($m)
                return $variables[$m.Groups[1].Value]
            })
        if (-not [IO.Path]::IsPathFullyQualified($text)) { throw [FormatException]::new('The configured log path must be absolute.') }
        ConvertTo-ExlRemotePath -Server $Server.Name -Path ([IO.Path]::GetFullPath($text)) -Local:$Local
    }
    $read = {
        param([string]$Path, [bool]$Required)
        if ($cache.ContainsKey($Path)) {
            if ($Required -and $null -eq $cache[$Path]) { throw [IO.FileNotFoundException]::new('Application configuration file not found.', $Path) }
            return , $cache[$Path]
        }
        try { $xml = Read-ExlConfigurationXml -Path $Path }
        catch [IO.FileNotFoundException] { if ($Required) { throw }; $xml = $null }
        catch [IO.DirectoryNotFoundException] { if ($Required) { throw }; $xml = $null }
        $cache[$Path] = $xml
        return , $xml
    }
    $applyElements = {
        param($Node, $Values)
        foreach ($child in $Node.ChildNodes) {
            switch ($child.Name) {
                'clear' { $Values.Clear() }
                'remove' { [void]$Values.Remove($child.GetAttribute('key')) }
                'add' { $Values[$child.GetAttribute('key')] = $child.GetAttribute('value') }
            }
        }
    }
    $apply = {
        param($Node, [string]$File, $Values)
        if (-not $Node) { return }
        if ($Node.GetAttribute('configProtectionProvider')) { throw [IO.InvalidDataException]::new('Encrypted appSettings cannot be read by the collector.') }
        $external = $Node.GetAttribute('configSource')
        if ($external) {
            if ([IO.Path]::IsPathRooted($external)) { throw [IO.InvalidDataException]::new('configSource must be relative to its configuration file.') }
            $otherFile = [IO.Path]::GetFullPath((Join-ExlPath (Split-Path $File -Parent) $external))
            $other = & $read $otherFile $true
            if ($other.DocumentElement.Name -ne 'appSettings') { throw [IO.InvalidDataException]::new('configSource must contain an appSettings element.') }
            $Node = $other.DocumentElement
            $File = $otherFile
        }
        & $applyElements $Node $Values
        $external = $Node.GetAttribute('file')
        if ($external) {
            if ([IO.Path]::IsPathRooted($external)) { throw [IO.InvalidDataException]::new('The appSettings file must be relative to its configuration file.') }
            $otherFile = [IO.Path]::GetFullPath((Join-ExlPath (Split-Path $File -Parent) $external))
            $other = & $read $otherFile $false
            if ($other) {
                if ($other.DocumentElement.Name -ne 'appSettings') { throw [IO.InvalidDataException]::new('The external settings file must contain an appSettings element.') }
                & $applyElements $other.DocumentElement $Values
            }
        }
    }
    foreach ($app in $apps) {
        $kind = $null; $protocol = $null; $setting = $null
        $path = $app.Path.Trim('/').ToLowerInvariant()
        if ($app.Role -eq 'FrontEnd' -and $path) {
            $kind = 'HttpProxy'
            $protocol = if ($protocols.ContainsKey($path)) { $protocols[$path] }
                        elseif ($protocols.ContainsKey($path.Split('/')[0])) { $protocols[$path.Split('/')[0]] }
                        else { [IO.Path]::GetFileName($app.PhysicalPath.TrimEnd('\')) }
            $setting = 'RequestDetailsLogger.HttpProxyProtocolLogFolder'
        }
        elseif ($app.Role -eq 'BackEnd' -and $path -in 'mapi/emsmdb', 'mapi/nspi') {
            $kind = 'MapiBackEnd'; $protocol = 'Mapi'; $setting = 'RequestDetailsLogger.MapiHttpMailboxLogFolder'
        }
        if (-not $kind) { continue }
        if ($Sources -and (($kind -eq 'HttpProxy' -and -not $Sources.HttpProxy) -or ($kind -eq 'MapiBackEnd' -and -not $Sources.MapiBackEnd))) { continue }
        $configFile = $null
        $default = $null
        try {
            $physical = & $expand $app.PhysicalPath
            $configFile = Join-ExlPath $physical 'web.config'
            $install = $Server.ExchangePath
            if ($physical -match '^(.*)\\(?:FrontEnd\\HttpProxy|ClientAccess)(?:\\|$)') { $install = $Matches[1] }
            $default = Join-ExlPath $install $(if ($kind -eq 'HttpProxy') { "Logging\HttpProxy\$protocol" } else { 'Logging\MapiHttp\Mailbox' })
            $values = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
            if ($IisMap.PSObject.Properties['Xml'] -and $IisMap.Xml) {
                & $apply $IisMap.Xml.SelectSingleNode('/configuration/appSettings') $IisMap.File $values
                foreach ($location in $IisMap.Xml.SelectNodes('/configuration/location')) {
                    $target = $app.Site + '/' + $app.Path.Trim('/')
                    $scope = $location.GetAttribute('path').TrimEnd('/')
                    if ($scope -eq $target.TrimEnd('/') -or ($location.GetAttribute('inheritInChildApplications') -ne 'false' -and
                            ($scope -eq '' -or $scope -eq '.' -or $target.StartsWith($scope + '/', [StringComparison]::OrdinalIgnoreCase)))) {
                        & $apply $location.SelectSingleNode('appSettings') $IisMap.File $values
                    }
                }
            }
            # ASP.NET inheritance follows virtual paths, not the physical parent of a relocated application.
            $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $prefixes = @('/') + @(for ($n = 1; $n -le $path.Split('/').Count; $n++) { '/' + ($path.Split('/')[0..($n - 1)] -join '/') })
            foreach ($prefix in $prefixes) {
                $parent = @($apps | Where-Object { $_.Site -eq $app.Site -and ($_.Path -eq '/' -or
                            $prefix -eq $_.Path -or $prefix.StartsWith($_.Path.TrimEnd('/') + '/', [StringComparison]::OrdinalIgnoreCase)) } |
                    Sort-Object { $_.Path.Length } -Descending | Select-Object -First 1)
                if (-not $parent.Count) { continue }
                $suffix = $prefix.Substring($parent[0].Path.TrimEnd('/').Length).Trim('/').Replace('/', '\')
                $file = Join-ExlPath (Join-ExlPath (& $expand $parent[0].PhysicalPath) $suffix) 'web.config'
                if (-not $seen.Add($file)) { continue }
                $xml = & $read $file ($file -eq $configFile)
                if ($xml) {
                    & $apply $xml.SelectSingleNode('/configuration/appSettings') $file $values
                    $target = $app.Path.Substring($prefix.TrimEnd('/').Length).Trim('/')
                    foreach ($location in $xml.SelectNodes('/configuration/location')) {
                        $scope = $location.GetAttribute('path').Trim('/')
                        $exact = $scope -eq $target -or (($scope -eq '' -or $scope -eq '.') -and $target -eq '')
                        if ($exact -or ($location.GetAttribute('inheritInChildApplications') -ne 'false' -and
                                ($scope -eq '' -or $scope -eq '.' -or $target.StartsWith($scope + '/', [StringComparison]::OrdinalIgnoreCase)))) {
                            & $apply $location.SelectSingleNode('appSettings') $file $values
                        }
                    }
                }
            }
            if (-not $seen.Contains($configFile)) { $xml = & $read $configFile $true; & $apply $xml.SelectSingleNode('/configuration/appSettings') $configFile $values }
            $customized = $values.ContainsKey($setting) -and -not [string]::IsNullOrWhiteSpace($values[$setting])
            $folder = if ($customized) { & $expand $values[$setting] $install } else { ConvertTo-ExlRemotePath -Server $Server.Name -Path $default -Local:$Local }
            $entries.Add([pscustomobject]@{ Kind = $kind; Protocol = $protocol; Site = $app.Site; Application = $app.Path
                    Folder = $folder.TrimEnd('\'); DefaultFolder = $default.TrimEnd('\'); ConfigFile = $configFile; Setting = $setting; Customized = $customized })
        }
        catch [IO.IOException], [IO.InvalidDataException], [UnauthorizedAccessException], [Xml.XmlException], [FormatException], [ArgumentException] {
            $failed.Add([pscustomobject]@{ Kind = $kind; Protocol = $protocol; Site = $app.Site; Application = $app.Path; ConfigFile = $configFile; DefaultFolder = $default })
            $problems.Add("Application '$($app.Site)$($app.Path)': log settings could not be read ($configFile): $($_.Exception.Message)")
        }
    }
    [pscustomobject]@{ Entries = $entries.ToArray(); Failed = $failed.ToArray(); Problems = $problems.ToArray()
        CheckedKinds = @(
            if ($IisMap.PSObject.Properties['Applications']) {
                if (-not $Sources -or $Sources.HttpProxy) { 'HttpProxy' }
                if (-not $Sources -or $Sources.MapiBackEnd) { 'MapiBackEnd' }
            }
        ) }
}

function Update-ExlApplicationLogPaths {
    param([Parameter(Mandatory)]$Server, [Parameter(Mandatory)]$Map)
    $notes = [Collections.Generic.List[object]]::new()
    $before = @($Server.ApplicationLogSources)
    $next = [Collections.Generic.List[object]]::new()
    $key = { param([string]$Folder) (ConvertTo-ExlRemotePath -Server $Server.Name -Path $Folder).TrimEnd('\') }
    foreach ($p in $Map.Problems) { $notes.Add([pscustomobject]@{ Status = 'Warn'; Text = $p; Drift = $false }) }
    foreach ($a in $Map.Entries) {
        $next.Add($a)
        $pathKey = if ($a.Kind -eq 'HttpProxy') { 'HttpProxyPath' } else { 'MapiHttpPath' }
        $forced = $a.Kind -in $Server.ApplicationLogForcedKinds
        $old = @($before | Where-Object { $_.Kind -eq $a.Kind -and $_.Site -eq $a.Site -and $_.Application -eq $a.Application } | Select-Object -First 1)
        $was = if ($old.Count) { $old[0].Folder } elseif ($a.Kind -eq 'MapiBackEnd') { $Server.MapiHttpPath } else { $a.DefaultFolder }
        if ($forced) {
            if ($a.Customized) { $notes.Add([pscustomobject]@{ Status = 'Info'; Text = "Application '$($a.Site)$($a.Application)' logs to $($a.Folder); $pathKey is forced in the configuration (kept)."; Drift = $false }) }
        }
        elseif ((& $key $was) -ne (& $key $a.Folder)) {
            $drift = $Server.Discovered -or $old.Count -gt 0
            $notes.Add([pscustomobject]@{ Status = $(if ($drift) { 'Warn' } else { 'Info' })
                    Text = "Application logs of '$($a.Site)$($a.Application)' moved to $($a.Folder) (was $was): read from the new folder. Run -Mode Discover to record it."
                    Drift = [bool]$drift })
        }
    }
    foreach ($f in $Map.Failed) {
        $known = @($before | Where-Object { $_.Kind -eq $f.Kind -and $_.Site -eq $f.Site -and $_.Application -eq $f.Application })
        foreach ($a in $known) { $next.Add($a) }
        if (-not $known.Count) {
            $default = if ($f.DefaultFolder) { $f.DefaultFolder } elseif ($f.Kind -eq 'MapiBackEnd') { Join-ExlPath $Server.ExchangePath 'Logging\MapiHttp\Mailbox' } else { Join-ExlPath $Server.HttpProxyPath $f.Protocol }
            $folder = if ($f.Kind -eq 'MapiBackEnd' -and $Server.Origin.MapiHttpPath -in 'Discover', 'WebConfig', 'Configuration') { $Server.MapiHttpPath } else { $default }
            $next.Add([pscustomobject]@{ Kind = $f.Kind; Protocol = $f.Protocol; Site = $f.Site; Application = $f.Application
                    Folder = $folder; DefaultFolder = $default; ConfigFile = $f.ConfigFile; Setting = ''; Customized = ((& $key $folder) -ne (& $key $default)) })
        }
    }
    $checked = @(if ($Map.PSObject.Properties['CheckedKinds']) { $Map.CheckedKinds } else {
            foreach ($a in $Map.Entries) { $a.Kind }
            foreach ($a in $Map.Failed) { $a.Kind }
        }) | Select-Object -Unique
    foreach ($a in $before) {
        if ($a.Kind -notin $checked) { $next.Add($a); continue }
        if (-not @($next | Where-Object { $_.Kind -eq $a.Kind -and $_.Site -eq $a.Site -and $_.Application -eq $a.Application }).Count) {
            $forced = $a.Kind -in $Server.ApplicationLogForcedKinds
            $notes.Add([pscustomobject]@{ Status = $(if ($forced) { 'Info' } else { 'Warn' })
                    Text = "Application '$($a.Site)$($a.Application)' no longer supplies its log folder $($a.Folder). Run -Mode Discover to record it."
                    Drift = -not $forced })
        }
    }
    if ($Map.Entries.Count -or $Map.Failed.Count -or $before.Count) {
        $Server.ApplicationLogSources = $next.ToArray()
        if ('MapiBackEnd' -notin $Server.ApplicationLogForcedKinds) {
            $mapi = @($next | Where-Object Kind -eq 'MapiBackEnd' | Sort-Object { $_.Application -notmatch '/emsmdb$' } | Select-Object -First 1)
            if ($mapi.Count) { $Server.MapiHttpPath = $mapi[0].Folder; $Server.Origin.MapiHttpPath = 'WebConfig' }
            elseif ('MapiBackEnd' -in $checked -and @($before | Where-Object Kind -eq 'MapiBackEnd').Count) {
                $Server.MapiHttpPath = Join-ExlPath $Server.ExchangePath 'Logging\MapiHttp\Mailbox'
                $Server.Origin.MapiHttpPath = 'Default'
            }
        }
        if ('HttpProxy' -notin $Server.ApplicationLogForcedKinds) {
            $roots = @($Map.Entries | Where-Object Kind -eq 'HttpProxy' |
                ForEach-Object { [IO.Path]::GetDirectoryName($_.DefaultFolder) } | Sort-Object -Unique)
            if ($roots.Count -eq 1) { $Server.HttpProxyPath = $roots[0]; $Server.Origin.HttpProxyPath = 'WebConfig' }
        }
    }
    return $notes.ToArray()
}

function Get-ExlManifestFileState {
    <#
        Is this file, as it is on disk now, the file the signed manifest lists? Accepted: its SHA256 is the one of PackageIntegrity.psd1, which
        the verifier authenticated when the module was imported. Mismatch: it is not. None: no verified manifest in this process (a source tree).
        Only the hashes the verifier returned are used: a manifest read again from disk is never trusted, so a package whose verified hashes are not held here refuses.
    #>
    param([Parameter(Mandatory)][string]$Path, [string]$Root = $script:ToolRoot)
    $manifestPath = Join-Path $Root 'PackageIntegrity.psd1'
    if (-not $script:PackageVerified -or -not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return 'None' }
    if (-not $script:VerifiedManifest -or -not [string]::Equals($script:VerifiedManifest.Root, [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root)), [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Package integrity: the hashes that the signed manifest listed when this package was verified are not held by this process; the file cannot be compared with them. Start the command again.'
    }
    $files = $script:VerifiedManifest.Files
    $relative = [IO.Path]::GetRelativePath($Root, $Path)
    $entry = @($files | Where-Object { [string]::Equals($_.Path, $relative, [StringComparison]::OrdinalIgnoreCase) })
    if ($entry.Count -ne 1) { return 'Mismatch' }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ceq $entry[0].Sha256) { return 'Accepted' }
    return 'Mismatch'
}

function Get-ExlWindowsPowerShellPolicy {
    <# The execution policy that Windows PowerShell 5.1, which runs the helper, applies to this account: the answer of that host itself (group policy, machine and user scopes and the default of the edition included). Unknown when it cannot be read. #>
    $host51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $host51 -PathType Leaf)) { return 'Unknown' }
    $answer = try { (& $host51 -NoLogo -NoProfile -NonInteractive -Command '[string](Get-ExecutionPolicy)' 2>$null | Select-Object -First 1) } catch { $null }
    if ($answer -and ([string]$answer).Trim() -cin 'Restricted', 'AllSigned', 'RemoteSigned', 'Unrestricted', 'Bypass') { return ([string]$answer).Trim() }
    return 'Unknown'
}

function Get-ExlExecutionPolicyGroupScope {
    <# The Group Policy scopes (MachinePolicy, UserPolicy) that set an execution policy for Windows PowerShell 5.1 on this computer, from its own Get-ExecutionPolicy -List. A policy set there wins over every other scope, the process scope (-ExecutionPolicy) included. Empty when none is set or when it cannot be read. #>
    $host51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $host51 -PathType Leaf)) { return @() }
    $command = "Get-ExecutionPolicy -List | Where-Object { [string]`$_.ExecutionPolicy -ne 'Undefined' } | ForEach-Object { [string]`$_.Scope }"
    $answer = try { @(& $host51 -NoLogo -NoProfile -NonInteractive -Command $command 2>$null) } catch { @() }
    return @($answer | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -cin 'MachinePolicy', 'UserPolicy' })
}

function Get-ExlUrlZone {
    <# The zone that the Windows URL security manager maps a path to (0 this computer, 1 intranet, 2 trusted sites, 3 Internet, 4 restricted sites): the zone that Windows PowerShell applies to a script by where it is. -1 when it cannot be read. #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not ('ExchangeLogReport.ZoneMapper' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
namespace ExchangeLogReport
{
    [ComImport, Guid("79eac9ee-baf9-11ce-8c82-00aa004ba90b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IInternetSecurityManager
    {
        [PreserveSig] int SetSecuritySite(IntPtr site);
        [PreserveSig] int GetSecuritySite(out IntPtr site);
        [PreserveSig] int MapUrlToZone([MarshalAs(UnmanagedType.LPWStr)] string url, out uint zone, uint flags);
    }

    public static class ZoneMapper
    {
        [DllImport("urlmon.dll")] static extern int CoInternetCreateSecurityManager(IntPtr site, out IInternetSecurityManager manager, uint reserved);
        [DllImport("mpr.dll", CharSet = CharSet.Unicode)] static extern int WNetGetConnection(string local, StringBuilder remote, ref int length);

        public static int UrlZone(string path)
        {
            IInternetSecurityManager manager;
            if (CoInternetCreateSecurityManager(IntPtr.Zero, out manager, 0) != 0 || manager == null) return -1;
            try { uint zone; return manager.MapUrlToZone(path, out zone, 0) == 0 ? (int)zone : -1; }
            finally { Marshal.ReleaseComObject(manager); }
        }

        public static string NetworkPath(string drive)
        {
            var remote = new StringBuilder(1024); int length = remote.Capacity;
            return WNetGetConnection(drive, remote, ref length) == 0 ? remote.ToString() : null;
        }
    }
}
"@
    }
    return [ExchangeLogReport.ZoneMapper]::UrlZone($Path)
}

function Resolve-ExlDrivePath {
    <# The UNC path behind a mapped network drive ('Z:'), or $null when the drive is not a mapped network drive. #>
    param([Parameter(Mandatory)][string]$Drive)
    if (-not ('ExchangeLogReport.ZoneMapper' -as [type])) { [void](Get-ExlUrlZone -Path $env:SystemRoot) }
    return [ExchangeLogReport.ZoneMapper]::NetworkPath($Drive)
}

function Get-ExlMappedZone {
    <# The zone of the place of a file, a mapped drive being resolved to its UNC path first; $null when it cannot be determined. #>
    param([Parameter(Mandatory)][string]$Path)
    try {
        $full = [IO.Path]::GetFullPath($Path)
        if ($full -match '^[A-Za-z]:\\') {
            $remote = Resolve-ExlDrivePath -Drive $full.Substring(0, 2)
            if ($remote) { $full = $remote.TrimEnd('\') + $full.Substring(2) }
        }
        $zone = Get-ExlUrlZone -Path $full
        if ($zone -ge 0) { return [int]$zone }
    }
    catch { Write-ExlLog 'DEBUG' "Zone of $Path not read: $($_.Exception.Message)" }
    return $null
}

function Get-ExlZoneMark {
    <# The text of the Zone.Identifier stream that a download left on a file; empty when the file carries none. #>
    param([Parameter(Mandatory)][string]$Path)
    return (@(Get-Content -LiteralPath $Path -Stream Zone.Identifier -ErrorAction SilentlyContinue) -join "`n")
}

function Get-ExlZoneId {
    <#
        The security zone that Windows PowerShell applies to a file: the larger of the mark that a download left on it (Zone.Identifier: 3 Internet,
        4 Untrusted) and the zone of its place (a UNC path with a host name or an address is the Internet zone, a short name is the intranet, a mapped
        drive is its UNC path). $null when the place cannot be mapped and the file carries no mark of the Internet: the zone is then not known.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $found = [regex]::Match((Get-ExlZoneMark -Path $Path), '(?m)^ZoneId=(\d+)\s*$')
    $stream = if ($found.Success) { [int]$found.Groups[1].Value } else { 0 }
    $mapped = Get-ExlMappedZone -Path $Path
    if ($null -eq $mapped) { if ($stream -ge 3) { return $stream }; return $null }
    return [Math]::Max($stream, $mapped)
}
function Test-ExlTrustedPublisher {
    <# Is the certificate with this thumbprint in a Trusted Publishers store of this computer or of this account. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Thumbprint)
    if ($Thumbprint -notmatch '^[0-9A-Fa-f]{40}$') { return $false }
    foreach ($store in 'LocalMachine', 'CurrentUser') {
        if (Test-Path -LiteralPath "Cert:\$store\TrustedPublisher\$Thumbprint") { return $true }
    }
    return $false
}

function Resolve-ExlHelperPolicyPrediction {
    <#
        Will Windows PowerShell run a script file in a non-interactive child under this execution policy: Allowed, Blocked, or Unknown. A script
        that needs a prompt (a file from the Internet under RemoteSigned or Unrestricted, a publisher that is not trusted under AllSigned) is Blocked:
        the child cannot answer. A signature counts only when its status is Valid and its publisher is in a Trusted Publishers store.
    #>
    param([Parameter(Mandatory)][string]$Policy, [Parameter(Mandatory)][int]$ZoneId, [Parameter(Mandatory)][bool]$SignatureValid, [Parameter(Mandatory)][bool]$PublisherTrusted)
    $remote = $ZoneId -ge 3
    $signedAndTrusted = $SignatureValid -and $PublisherTrusted
    switch ($Policy) {
        'Bypass' { return 'Allowed' }
        'Restricted' { return 'Blocked' }
        'Unrestricted' { return $(if ($remote) { 'Blocked' } else { 'Allowed' }) }
        'RemoteSigned' { return $(if (-not $remote -or $signedAndTrusted) { 'Allowed' } else { 'Blocked' }) }
        'AllSigned' { return $(if ($signedAndTrusted) { 'Allowed' } else { 'Blocked' }) }
        default { return 'Unknown' }
    }
}

function Resolve-ExlHelperExecutionPolicy {
    <#
        How to start the discovery helper (src\Get-ExlExchangeSettings.ps1) in Windows PowerShell. Without -ExecutionPolicy Bypass when the policy of
        the machine will let it run. When it would not (or the policy cannot be read), Bypass only if the file is the one the signed manifest lists
        and its signature is the owner's (Get-OwnerSignatureVerdict: Valid, or valid with a certificate chain that this computer cannot build),
        with a warning that says how to avoid it. A file that is not the manifest file, whose signature does not match or whose signer is not the
        owner's is refused; in any other case the helper starts under the policy and may fail, with the reason in a warning.
        A policy that comes from Group Policy (GroupPolicyScope) cannot be overridden by -ExecutionPolicy: Bypass is never used for it, and the
        helper starts under that policy.
        Statuses and verdict reasons are names, never message text.
    #>
    param(
        [Parameter(Mandatory)]$Verdict,
        [Parameter(Mandatory)][ValidateSet('Accepted', 'Mismatch', 'None')][string]$ManifestState,
        [Parameter(Mandatory)][ValidateSet('Allowed', 'Blocked', 'Unknown')][string]$Prediction,
        [string[]]$GroupPolicyScope = @()
    )
    $result = { param([bool]$Bypass, [bool]$Refuse, [string]$Reason, [string]$Warning) [pscustomobject]@{ Bypass = $Bypass; Refuse = $Refuse; Reason = $Reason; Warning = $Warning } }
    if ($ManifestState -eq 'Mismatch') {
        return & $result $false $true 'ManifestMismatch' 'The discovery helper is not the file listed by the signed manifest: it was modified. It is not started. Extract the release again.'
    }
    if ($Verdict.Status -ceq 'HashMismatch') {
        return & $result $false $true 'HashMismatch' 'The signature of the discovery helper does not match its content: it was modified. It is not started. Extract the release again.'
    }
    if ($ManifestState -eq 'Accepted' -and $Verdict.Reason -ceq 'UnknownSigner') {
        return & $result $false $true 'UnknownSigner' 'The discovery helper is signed by a certificate other than the owner certificate. It is not started. Extract the release again.'
    }
    if ($ManifestState -eq 'Accepted' -and $Verdict.Status -ceq 'NotSigned') {
        return & $result $false $true 'NotSigned' 'The discovery helper has no signature although the signed manifest lists it as signed. It is not started. Extract the release again.'
    }
    if ($Prediction -eq 'Allowed') { return & $result $false $false 'PolicyAllows' $null }
    if (@($GroupPolicyScope).Count) {
        return & $result $false $false 'GroupPolicy' ("The execution policy of this computer is set by Group Policy ($($GroupPolicyScope[0])): -ExecutionPolicy Bypass cannot override it and is not used. The discovery helper starts under that policy and fails if it refuses the package files. " +
            'If the policy is RemoteSigned, unblock the files of the package (Unblock-File). Otherwise ask for a policy that accepts them, or write the log folders in the Servers block of the configuration instead of running -Mode Discover (guide, 5.4 and 6.1).')
    }
    $why =if ($Prediction -eq 'Blocked') { 'The execution policy of this computer would not let the discovery helper run (a file from the Internet that is not signed by a trusted publisher, or a policy that forbids scripts)' } else { 'The execution policy of this computer could not be read' }
    $how = 'To avoid it, unblock the files of the package (Unblock-File) or make the owner certificate a trusted publisher on this computer.'
    if ($ManifestState -eq 'Accepted' -and $Verdict.Accepted) {
        return & $result $true $false $(if ($Prediction -eq 'Blocked') { 'PolicyBlocks' } else { 'PolicyUnknown' }) "$why. The helper is the file of the signed manifest and its signer is the owner certificate: it starts with -ExecutionPolicy Bypass. $how"
    }
    return & $result $false $false 'NotEligible' "$why, and the helper is not confirmed by the signed manifest and the owner signature ($($Verdict.Reason)): it starts under that policy and may fail. $how"
}

function Get-ExlFileSignature {
    <# The Authenticode signature of a file (one call, so that the checks of the launch can be tested without a signed file). #>
    param([Parameter(Mandatory)][string]$Path)
    return Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $Path
}

function Get-ExlHelperLaunch {
    <#
        What Resolve-ExlHelperExecutionPolicy decides for this file now, before the helper is started: its signature, the signed manifest, and the
        policy, zone and trusted publishers that decide whether Windows PowerShell would run it. A zone that cannot be determined leaves the prediction
        Unknown. Fallback is the decision for a policy that blocks the file: what a retry with -ExecutionPolicy Bypass would be after a policy refusal.
    #>
    param([Parameter(Mandatory)][string]$Path, [string]$Root = $script:ToolRoot)
    $signature = Get-ExlFileSignature -Path $Path
    $verdict = Get-OwnerSignatureVerdict -Signature $signature -Pinned $script:OwnerThumbprint
    $thumbprint = if ($signature.SignerCertificate) { $signature.SignerCertificate.Thumbprint } else { '' }
    $zone = Get-ExlZoneId -Path $Path
    $policy = ''
    $prediction = if ($null -eq $zone) { 'Unknown' } else {
        $policy = Get-ExlWindowsPowerShellPolicy
        Resolve-ExlHelperPolicyPrediction -Policy $policy -ZoneId $zone -SignatureValid ($verdict.Status -ceq 'Valid') -PublisherTrusted (Test-ExlTrustedPublisher -Thumbprint $thumbprint)
    }
    $groupScope = @(if ($prediction -ne 'Allowed') { Get-ExlExecutionPolicyGroupScope })
    $manifest = Get-ExlManifestFileState -Path $Path -Root $Root
    $decision = Resolve-ExlHelperExecutionPolicy -Verdict $verdict -ManifestState $manifest -Prediction $prediction -GroupPolicyScope $groupScope
    $decision | Add-Member -NotePropertyName Policy -NotePropertyValue $policy
    $decision | Add-Member -NotePropertyName GroupPolicyScope -NotePropertyValue $groupScope
    $decision | Add-Member -NotePropertyName Fallback -NotePropertyValue (Resolve-ExlHelperExecutionPolicy -Verdict $verdict -ManifestState $manifest -Prediction 'Blocked' -GroupPolicyScope $groupScope) -PassThru
}

function Get-ExlHelperFailureKind {
    <#
        What the output of a discovery helper that failed says, by error id and never by message text. HelperRefused: Windows PowerShell refused
        to start the helper file (its error record names UnauthorizedAccess or PSSecurityException). ExchangeRefused: the helper started and
        reported, in its ErrorId line, a security error raised by the Exchange Management Shell or the remote session. Other: anything else.
    #>
    param([AllowEmptyCollection()][string[]]$Output = @())
    $text = @($Output) -join "`n"
    $security = 'UnauthorizedAccess\b|AuthorizationManager|PSSecurityException'
    $marker = [regex]::Match($text, '(?m)^ErrorId:[ \t]*(?<id>[^\r\n]*)$')
    if ($marker.Success) { return $(if ($marker.Groups['id'].Value -cmatch $security) { 'ExchangeRefused' } else { 'Other' }) }
    if ($text -cmatch 'FullyQualifiedErrorId\s*:\s*UnauthorizedAccess|PSSecurityException') { return 'HelperRefused' }
    return 'Other'
}

function Get-ExlHelperFailureMessage {
    <# The message of a failed discovery helper: what failed, and only the advice that fits its cause. Detail is the output of the helper. #>
    param(
        [Parameter(Mandatory)][ValidateSet('HelperRefused', 'ExchangeRefused', 'Other')][string]$Kind,
        [Parameter(Mandatory)][string]$Detail,
        [string]$Policy = '',
        [string[]]$GroupPolicyScope = @(),
        [bool]$Bypass = $false
    )
    $allSigned = 'The execution policy of this computer is AllSigned, which is not supported for -Mode Discover: the Exchange Management Shell does not run under it. Use a policy such as RemoteSigned, the Windows Server default (guide, 5.4).'
    switch ($Kind) {
        'HelperRefused' {
            if (@($GroupPolicyScope).Count) {
                return "-Mode Discover cannot start its helper: the execution policy of this computer is set by Group Policy ($($GroupPolicyScope[0])) and refuses it, and -ExecutionPolicy Bypass cannot override a Group Policy. " +
                    "Run -Mode Discover on a computer whose policy accepts the package files, ask for the policy to be changed, or write the log folders in the Servers block of the configuration (guide, 5.4 and 6.1). $Detail"
            }
            if ($Bypass) { return $Detail }
            return "$Detail The helper was started under the execution policy of this computer, which refused it: unblock the files of the package (Unblock-File) or make the owner certificate a trusted publisher on this computer (guide, 5.4)."
        }
        'ExchangeRefused' {
            return "The Exchange Management Shell was refused by the execution policy of this computer: the package files are not the cause. -Mode Discover needs an execution policy under which the Exchange Management Shell runs; RemoteSigned is the Windows Server default and AllSigned is not supported for it. The collection, the report and the portal are not affected (guide, 5.4). $Detail"
        }
        default { return $(if ($Policy -ceq 'AllSigned') { "$Detail $allSigned" } else { $Detail }) }
    }
}
function Get-ExlHelperArguments {
    <# The command line of the discovery helper; -ExecutionPolicy Bypass only when Resolve-ExlHelperExecutionPolicy decided it. #>
    param([Parameter(Mandatory)]$Launch, [Parameter(Mandatory)][string]$Helper, [Parameter(Mandatory)][string]$OutFile)
    return @('-NoLogo', '-NoProfile', '-NonInteractive') + $(if ($Launch.Bypass) { @('-ExecutionPolicy', 'Bypass') }) + @('-File', $Helper, '-OutFile', $OutFile)
}

function Get-ExlExchangeSettings {
    <#
    .SYNOPSIS
        Log settings of the Exchange organisation, read by src\Get-ExlExchangeSettings.ps1 in Windows
        PowerShell 5.1: the Exchange cmdlets are supported in Windows PowerShell only. Exchange
        Management Shell on an Exchange server, Exchange remote PowerShell (Kerberos) elsewhere.
    #>
    param([string[]]$ConnectTo, [pscredential]$Credential, [scriptblock]$Warn = { param([string]$Text) Write-ExlItem Warn $Text })
    $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $windowsPowerShell -PathType Leaf)) { throw "Windows PowerShell 5.1 is needed for -Mode Discover (the Exchange cmdlets run in Windows PowerShell only): $windowsPowerShell not found." }
    $helper = Join-Path $script:ToolRoot 'src\Get-ExlExchangeSettings.ps1'
    $out = Join-Path ([IO.Path]::GetTempPath()) ("elr-discover-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $credentialFile = $null
    $launch = Get-ExlHelperLaunch -Path $helper
    if ($launch.Refuse) { throw $launch.Warning }
    if ($launch.Warning) { & $Warn $launch.Warning }
    if ($launch.Bypass) { Write-ExlEvent 2003 Warning 'The discovery helper was started with -ExecutionPolicy Bypass: the execution policy of this computer would not let it run.' }
    $arguments = Get-ExlHelperArguments -Launch $launch -Helper $helper -OutFile $out
    if ($ConnectTo) { $arguments += @('-ConnectTo', ($ConnectTo -join ',')) }
    try {
        if ($Credential) {
            # DPAPI-protected file: readable only by this account on this computer, deleted right after.
            $credentialFile = Join-Path ([IO.Path]::GetTempPath()) ("elr-discover-{0}.xml" -f [guid]::NewGuid().ToString('N'))
            $Credential | Export-Clixml -LiteralPath $credentialFile
            $arguments += @('-CredentialFile', $credentialFile)
        }
        $output = @(& $windowsPowerShell @arguments 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        $code = $LASTEXITCODE
        foreach ($line in $output) { Write-ExlLog 'INFO' "Windows PowerShell: $line" }
        $failed = $code -ne 0 -or -not (Test-Path -LiteralPath $out)
        $kind = if ($failed) { Get-ExlHelperFailureKind -Output $output } else { 'Other' }
        $groupScope = @(if ($launch.PSObject.Properties['GroupPolicyScope']) { $launch.GroupPolicyScope })
        $policy = if ($launch.PSObject.Properties['Policy']) { [string]$launch.Policy } else { '' }
        # Safety net: the policy refused the helper although the prediction said it would run. The refusal is recognised by its error id
        # (UnauthorizedAccess, PSSecurityException), never by its message; the same guarded Bypass as for a blocked policy is then used once,
        # unless the policy comes from Group Policy, which no Bypass overrides.
        if ($failed -and $kind -eq 'HelperRefused' -and -not $launch.Bypass -and -not $groupScope.Count -and $launch.Fallback -and $launch.Fallback.Bypass) {
            $groupScope = @(Get-ExlExecutionPolicyGroupScope)
        }
        if ($failed -and $kind -eq 'HelperRefused' -and -not $launch.Bypass -and -not $groupScope.Count -and $launch.Fallback -and $launch.Fallback.Bypass) {
            & $Warn $launch.Fallback.Warning
            Write-ExlEvent 2003 Warning 'The discovery helper was started again with -ExecutionPolicy Bypass: the execution policy of this computer refused it.'
            $launch = $launch.Fallback
            $arguments = @(Get-ExlHelperArguments -Launch $launch -Helper $helper -OutFile $out)
            if ($ConnectTo) { $arguments += @('-ConnectTo', ($ConnectTo -join ',')) }
            if ($credentialFile) { $arguments += @('-CredentialFile', $credentialFile) }
            $output = @(& $windowsPowerShell @arguments 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
            $code = $LASTEXITCODE
            foreach ($line in $output) { Write-ExlLog 'INFO' "Windows PowerShell: $line" }
            $failed = $code -ne 0 -or -not (Test-Path -LiteralPath $out)
            $kind = if ($failed) { Get-ExlHelperFailureKind -Output $output } else { 'Other' }
        }
        if ($failed) {
            $lines = @($output | Where-Object { $_ -cnotmatch '^ErrorId:' })
            $detail = $(if ($lines.Count) { $lines -join ' ' } else { "Windows PowerShell ended with code $code." })
            throw (Get-ExlHelperFailureMessage -Kind $kind -Detail $detail -Policy $policy -GroupPolicyScope $groupScope -Bypass ([bool]$launch.Bypass))
        }
        $text = Get-Content -LiteralPath $out -Raw -Encoding utf8
        $result = $text | ConvertFrom-Json
        # The organisation directory (when the helper reads it) is kept as written: parsing and writing it again would change dates and numbers.
        $directoryText = try { Get-ExlJsonPropertyText -Json $text -Name 'Directory' } catch { $null }
        if ($directoryText) { Add-Member -InputObject $result -NotePropertyName DirectoryJson -NotePropertyValue $directoryText -Force }
        return $result
    }
    finally {
        foreach ($f in $out, $credentialFile) { if ($f -and (Test-Path -LiteralPath $f)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } }
    }
}

function Get-ExlJsonPropertyText {
    <# The text of one property of the root object of a JSON document, exactly as written, or $null when there is none. The name is matched without regard to case. #>
    param([Parameter(Mandatory)][string]$Json, [Parameter(Mandatory)][string]$Name)
    $document = [Text.Json.JsonDocument]::Parse($Json)
    try {
        if ($document.RootElement.ValueKind -ne [Text.Json.JsonValueKind]::Object) { return $null }
        foreach ($property in $document.RootElement.EnumerateObject()) {
            if ($property.Name -ieq $Name) { return $property.Value.GetRawText() }
        }
        return $null
    }
    finally { $document.Dispose() }
}

function Save-ExlDirectorySnapshot {
    <#
    .SYNOPSIS
        Writes the organisation directory read by -Mode Discover, as it came, to <Folder>\ExchangeLogReport.directory.<yyyyMMddTHHmmssZ>.json
        (UTF-8, no byte order mark) and keeps the newest -Keep files of that name. The folder and the file inherit the permissions of the
        configuration folder, like the paths file. Returns the path written. Discover never opens the database: the next collection imports the file.
    #>
    param([Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$Json, [datetime]$Now = [datetime]::UtcNow, [ValidateRange(1, 1000)][int]$Keep = 12)
    $text = $Json.Trim()
    if (-not $text.StartsWith('{')) { throw 'the directory is not a JSON object.' }
    if ($text.Length -gt 16MB) { throw 'the directory is larger than 16 MB.' }
    [void][IO.Directory]::CreateDirectory($Folder)
    $name = 'ExchangeLogReport.directory.{0}.json' -f $Now.ToUniversalTime().ToString("yyyyMMdd'T'HHmmss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $path = Join-Path $Folder $name
    $temp = $path + '.tmp'
    [IO.File]::WriteAllText($temp, $text, [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temp -Destination $path -Force
    $pattern = '^ExchangeLogReport\.directory\.\d{8}T\d{6}Z\.json$'
    $files = @([IO.Directory]::EnumerateFiles($Folder) | Where-Object { [IO.Path]::GetFileName($_) -match $pattern } | Sort-Object { [IO.Path]::GetFileName($_) } -Descending)
    foreach ($old in @($files | Select-Object -Skip $Keep)) {
        try {
            if ([IO.File]::GetAttributes($old) -band [IO.FileAttributes]::ReparsePoint) { continue }
            [IO.File]::Delete($old)
        }
        catch { Write-ExlLog 'WARN' "Directory snapshot $([IO.Path]::GetFileName($old)) could not be removed: $($_.Exception.Message)" }
    }
    return $path
}

function Invoke-ExlDiscovery {
    <#
    .SYNOPSIS
        -Mode Discover. Reads the real log settings of every Exchange mailbox server (Exchange cmdlets in
        Windows PowerShell 5.1, View-Only Organization Management is enough) and the IIS log folders
        (applicationHost.config through \\<server>\ADMIN$), checks every folder from this computer and
        writes config\ExchangeLogReport.paths.psd1. Changes nothing on the servers.
        On an Edge Transport server, reads its own transport settings (local Exchange Management Shell,
        local administrator; SYSTEM is accepted): SMTP protocol logs and message tracking, no IIS.
        From the organisation, a configured server that is a subscribed Edge Transport server is recorded
        with its role only (its log settings are not in Active Directory).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Settings, [string]$ConnectTo, [pscredential]$Credential)
    $dot = [char]0x00B7
    $here = [Environment]::MachineName.ToUpperInvariant()
    $isExchange = [bool]$env:ExchangeInstallPath -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\ExchangeServer\v15\Setup')
    $isEdge = Test-Path -LiteralPath $script:EdgeRoleKey
    $warnings = [Collections.Generic.List[string]]::new()
    $warn = { param([string]$Text) $warnings.Add($Text); Write-ExlItem Warn $Text }
    $prop = { param($Object, [string]$Name) if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { $Object.$Name } }
    $account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    # An Edge Transport server has no RBAC: its local Exchange Management Shell needs a local administrator, SYSTEM included.
    if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem -and -not $Credential -and -not ($isEdge -and -not $ConnectTo)) {
        throw 'SYSTEM has no Exchange role: run -Mode Discover with an administrator account that is a member of View-Only Organization Management (or use -Credential). The scheduled collection can keep running as SYSTEM.'
    }
    # Exchange Management Shell on an Exchange server; elsewhere remote PowerShell on the first configured server that answers.
    $targets = if ($ConnectTo) { @($ConnectTo) } elseif ($isExchange -and -not $Credential) { @() } else { @($Settings.Servers | ForEach-Object Name) }

    # ---- 1. Exchange (Windows PowerShell 5.1) --------------------------------------------------------
    Write-ExlStep 1 4 'Reading the Exchange settings (Windows PowerShell 5.1)' -Icon Server
    $exchange = Get-ExlExchangeSettings -ConnectTo $targets -Credential $Credential -Warn $warn
    $discovered = @($exchange.Servers)
    $edgeEntries = @($discovered | Where-Object { (& $prop $_ 'Role') -eq 'Edge' })
    if ($edgeEntries.Count) {
        Write-ExlItem Ok ("{0} on {1} {2} {3} {2} Edge Transport server {4}" -f $exchange.Method, $exchange.Via, $dot, $exchange.Account, (($edgeEntries | ForEach-Object Name) -join ', '))
    }
    else {
        Write-ExlItem Ok ("{0} on {1} {2} {3} {2} {4} Exchange server(s), {5} mailbox server(s)" -f $exchange.Method, $exchange.Via, $dot, $exchange.Account, $exchange.ExchangeCount, $discovered.Count)
    }
    if (-not $discovered.Count) { throw 'No Exchange mailbox server found in the organisation.' }

    # ---- 2. log folders of each server -----------------------------------------------------------------
    Write-ExlStep 2 4 $(if ($edgeEntries.Count -eq $discovered.Count) { 'Locating the log folders (Edge Transport)' } else { 'Locating the log folders (Exchange and IIS)' }) -Icon Plan
    $labels = [ordered]@{ HttpProxyPath = 'HttpProxy'; MapiHttpPath = 'MAPI back end'; ImapLogPath = 'IMAP4'; PopLogPath = 'POP3'; IisFrontEndPath = 'IIS front end'; IisBackEndPath = 'IIS back end'
        FrontEndReceivePath = 'SMTP in (FrontEnd)'; FrontEndSendPath = 'SMTP out (FrontEnd)'; HubReceivePath = 'SMTP in (Hub)'; HubSendPath = 'SMTP out (Hub)'
        MailboxReceivePath = 'SMTP in (Mailbox)'; MailboxSendPath = 'SMTP out (Mailbox)'; EdgeReceivePath = 'SMTP in (Edge)'; EdgeSendPath = 'SMTP out (Edge)'; MessageTrackingPath = 'Message tracking' }
    $found = [ordered]@{}
    foreach ($x in $discovered) {
        $name = ([string]$x.Name).ToUpperInvariant()
        $local = $name -eq $here
        $edge = (& $prop $x 'Role') -eq 'Edge'
        foreach ($w in @($x.Warnings)) { if ($w) { & $warn "${name}: $w" } }
        $raw = [ordered]@{}
        $map = $null
        $appServer = $null
        if ($edge) {
            # Edge Transport: no client access, no IIS; SMTP protocol logs of the Edge folder and message tracking.
            if (& $prop $x 'InstallPath') { $raw.ExchangePath = ([string]$x.InstallPath).TrimEnd('\') }
            else { & $warn "${name}: installation folder unknown: default folders kept for what Exchange did not return." }
            foreach ($key in 'EdgeReceivePath', 'EdgeSendPath', 'MessageTrackingPath') { if (& $prop $x $key) { $raw[$key] = [string]$x.$key } }
        }
        else {
            if ($x.DataPath) {
                $install = [IO.Path]::GetDirectoryName(([string]$x.DataPath).TrimEnd('\'))
                $raw.ExchangePath = $install
                $raw.HttpProxyPath = Join-ExlPath $install 'Logging\HttpProxy'
                $raw.MapiHttpPath = Join-ExlPath $install 'Logging\MapiHttp\Mailbox'
            } else { & $warn "${name}: installation folder unknown (empty DataPath): default HttpProxy and MAPI folders kept." }
            foreach ($key in 'ImapLogPath', 'PopLogPath', 'FrontEndReceivePath', 'FrontEndSendPath', 'HubReceivePath', 'HubSendPath', 'MailboxReceivePath', 'MailboxSendPath', 'MessageTrackingPath') {
                if ($x.$key) { $raw[$key] = [string]$x.$key }
            }
            try { $map = Get-ExlIisSiteMap -Server $name -Local:$local } catch { Write-ExlLog 'WARN' "${name}: applicationHost.config: $($_.Exception.Message)" }
            if (-not $map) { & $warn "${name}: IIS settings not readable (\\$name\ADMIN`$, local administrator rights are needed): default IIS folders kept." }
            else {
                foreach ($key in $script:ExchangeSites.Keys) {
                    if ($map.$key) { $raw[$key] = $map.$key } else { & $warn "${name}: IIS site '$($script:ExchangeSites[$key])' not found: default folder kept." }
                }
                foreach ($p in $map.Problems) { & $warn "${name}: $p" }
                $appServer = Resolve-ExlServerPaths -Name $name -Discovered $raw -Sources $Settings.Sources
                $appMap = Get-ExlApplicationLogMap -Server $appServer -IisMap $map -Local:$local -Sources $Settings.Sources
                foreach ($p in $appMap.Problems) { & $warn "${name}: $p" }
                [void]@(Update-ExlApplicationLogPaths -Server $appServer -Map $appMap)
                if ($appServer.ApplicationLogSources.Count) {
                    $raw.HttpProxyPath = $appServer.HttpProxyPath
                    $raw.MapiHttpPath = $appServer.MapiHttpPath
                    foreach ($a in $appServer.ApplicationLogSources | Where-Object Customized) {
                        Write-ExlItem Info "${name}: $($a.Site)$($a.Application), $($a.Setting) = $($a.Folder)" -Icon Folder
                    }
                }
            }
        }
        $e = [ordered]@{ Version = [string]$x.Version; Site = [string]$x.Site; Role = $(if ($edge) { 'Edge' } else { 'Mailbox' }) }
        foreach ($key in $raw.Keys) { $e[$key] = ConvertTo-ExlRemotePath -Server $name -Path $raw[$key] -Local:$local }
        if (-not $edge) {
            $e.ImapProtocolLog = [bool]$x.ImapProtocolLog
            $e.PopProtocolLog = [bool]$x.PopProtocolLog
        }
        if ($map -and $map.Custom.Count) { $e.IisCustomSites = @($map.Custom) }
        if (-not $edge -and $appServer -and $appServer.ApplicationLogSources.Count) { $e.ApplicationLogSources = @($appServer.ApplicationLogSources) }

        # Folders that are not where a default installation puts them (the reason for this mode).
        $default = Resolve-ExlServerPaths -Name $name -Configured @{ ExchangePath = 'C:\Program Files\Microsoft\Exchange Server\V15'; IisLogPath = 'C:\inetpub\logs\LogFiles' } -Sources $Settings.Sources
        $moved = @($labels.Keys | Where-Object { $raw.Contains($_) -and -not [string]::Equals((ConvertTo-ExlRemotePath -Server $name -Path $raw[$_]), (ConvertTo-ExlRemotePath -Server $name -Path $default.$_), [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { $labels[$_] })
        $where = if ($moved.Count) { 'not in the default folder: ' + ($moved -join ', ') } else { 'default folders' }
        if ($edge) { Write-ExlItem Ok ("{0} {1} {2} {1} Edge Transport (SMTP and message tracking only) {1} {3}" -f $name, $dot, $e.Version, $where) -Icon Server }
        else { Write-ExlItem Ok ("{0} {1} {2} {1} site {3} {1} {4}" -f $name, $dot, $e.Version, $e.Site, $where) -Icon Server }
        foreach ($c in @($e['IisCustomSites'] | Where-Object { $_ })) {
            $read = if ($c.Role -eq 'FrontEnd') { 'read with the IIS front end' } elseif ($c.Vdirs -match '(^|, )Microsoft-Server-ActiveSync(,|$)') { 'read with the EAS back end' } else { 'not read (back end without ActiveSync)' }
            Write-ExlItem Info ("{0}: custom IIS site '{1}' {2} {3} {2} {4} {2} {5} {2} {6}" -f $name, $c.Name, $dot, $c.Vdirs, $(if ($c.Role -eq 'BackEnd') { 'back end' } else { 'front end' }), $c.Folder, $read) -Icon Folder
        }

        # Settings that leave holes in the data.
        if ($Settings.Sources.MessageTracking -and $x.MessageTrackingEnabled -eq $false) { & $warn "${name}: message tracking is disabled (Set-TransportService $name -MessageTrackingLogEnabled `$true)." }
        if ($Settings.Sources.PopImap -and -not $edge) {
            if (-not $e.ImapProtocolLog) { & $warn "${name}: IMAP4 protocol logging is off (Set-ImapSettings -Server $name -ProtocolLogEnabled `$true, then restart the IMAP4 services)." }
            if (-not $e.PopProtocolLog) { & $warn "${name}: POP3 protocol logging is off (Set-PopSettings -Server $name -ProtocolLogEnabled `$true, then restart the POP3 services)." }
        }
        $off = @($x.LoggingOff | Where-Object { $_ })
        if (($Settings.Sources.SmtpReceive -or $Settings.Sources.SmtpSend) -and $off.Count) { & $warn ("{0}: SMTP protocol logging is off on {1}: this SMTP traffic is not in the reports." -f $name, ($off -join ', ')) }
        $found[$name] = $e
    }
    # Subscribed Edge Transport servers seen from the organisation: their log settings are in their own AD LDS
    # instance, not in Active Directory. A configured one is recorded with its role so that no client access is
    # looked for; its folders are the default ones unless -Mode Discover is run on it.
    foreach ($n in @(& $prop $exchange 'EdgeServers')) {
        $name = ([string]$n).ToUpperInvariant()
        if (-not $name -or $found.Contains($name) -or $name -notin @($Settings.Servers | ForEach-Object Name)) { continue }
        $found[$name] = [ordered]@{ Role = 'Edge' }
        Write-ExlItem Info ("{0} {1} Edge Transport server (Edge subscription): SMTP protocol logs and message tracking only. Its log settings are not in Active Directory: default folders kept; run -Mode Discover on {0} itself if they were moved." -f $name, $dot) -Icon Server
    }

    # ---- 3. folders, as seen by the account running this mode ---------------------------------------
    Write-ExlStep 3 4 "Checking the folders from $here ($account)" -Icon Folder
    $configured = @($Settings.Servers | ForEach-Object Name)
    foreach ($name in $found.Keys) {
        $current = @($Settings.Servers | Where-Object Name -eq $name) | Select-Object -First 1
        $explicit = @{}
        if ($current) {
            foreach ($k in $current.Origin.Keys) { if ($current.Origin[$k] -eq 'Configuration') { $explicit[$k] = $current.$k } }
            if ($current.RoleOrigin -eq 'Configuration') { $explicit['Role'] = $current.Role }
        }
        $server = Resolve-ExlServerPaths -Name $name -Configured $explicit -Discovered $found[$name] -Sources $Settings.Sources
        $missing = [Collections.Generic.List[string]]::new(); $notYet = [Collections.Generic.List[string]]::new(); $ok = 0
        foreach ($s in Get-ExlSources $server $Settings) {
            if (Test-Path -LiteralPath $s.Folder -PathType Container -ErrorAction SilentlyContinue) { $ok++ }
            elseif ($s.Optional) { $notYet.Add($s.Label) }
            else { $missing.Add("$($s.Label) ($($s.Folder))") }
        }
        if ($missing.Count) { & $warn ("{0}: not found or not readable by {1}: {2}" -f $name, $account, ($missing -join ', ')) }
        else { Write-ExlItem Ok ("{0}: {1} folder(s) readable" -f $name, $ok) -Icon Folder }
        if ($notYet.Count) { Write-ExlItem Info ("{0}: no folder yet for {1} (created once the logging is on and used)" -f $name, ($notYet -join ', ')) }
    }

    # ---- 4. paths file ------------------------------------------------------------------------------
    Write-ExlStep 4 4 'Writing the paths file' -Icon File
    $q = { param($Value) if ($Value -is [bool]) { if ($Value) { '$true' } else { '$false' } } else { "'" + ([string]$Value).Replace("'", "''") + "'" } }
    $now = Get-Date
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('#')
    $lines.Add('#  Exchange Log Report - log paths found by -Mode Discover')
    $lines.Add('#  --------------------------------------------------------------------------')
    $lines.Add(("#  Written on {0:yyyy-MM-dd HH:mm} by {1} on {2} ({3} on {4})." -f $now, $account, $here, $exchange.Method, $exchange.Via))
    $lines.Add('#  Do not edit: run -Mode Discover again after a CU or a change of the log paths.')
    $lines.Add('#  A path key set in a Servers block of the configuration wins over this file.')
    $lines.Add("#  Paths are as seen from $here (administrative shares for the other servers).")
    $lines.Add('#')
    $lines.Add('@{')
    $lines.Add(('    Discovered = {0}' -f (& $q $now.ToString('yyyy-MM-ddTHH:mm:sszzz'))))
    $lines.Add(('    By         = {0}' -f (& $q $account)))
    $lines.Add(('    Via        = {0}' -f (& $q "$($exchange.Method) on $($exchange.Via)")))
    $lines.Add(('    Collector  = {0}' -f (& $q $here)))
    $lines.Add('    Servers    = @{')
    foreach ($name in $found.Keys) {
        $lines.Add(('        {0} = @{{' -f (& $q $name)))
        foreach ($key in $found[$name].Keys) {
            $value = $found[$name][$key]
            if ($key -eq 'IisCustomSites') {
                $lines.Add(('            {0,-19} = @(' -f $key))
                foreach ($c in @($value)) { $lines.Add(('                @{{ Name = {0}; Id = {1}; Role = {2}; Vdirs = {3}; Folder = {4} }}' -f (& $q $c.Name), (& $q $c.Id), (& $q $c.Role), (& $q $c.Vdirs), (& $q $c.Folder))) }
                $lines.Add('            )')
            }
            elseif ($key -eq 'ApplicationLogSources') {
                $lines.Add(('            {0,-19} = @(' -f $key))
                foreach ($a in $value) {
                    $parts = foreach ($field in 'Kind', 'Protocol', 'Site', 'Application', 'Folder', 'DefaultFolder', 'ConfigFile', 'Setting', 'Customized') { '{0} = {1}' -f $field, (& $q $a.$field) }
                    $lines.Add('                @{ ' + ($parts -join '; ') + ' }')
                }
                $lines.Add('            )')
            }
            else { $lines.Add(('            {0,-19} = {1}' -f $key, (& $q $value))) }
        }
        $lines.Add('        }')
    }
    $lines.Add('    }')
    $lines.Add('}')
    $temp = $Settings.PathsFile + '.tmp'
    [IO.File]::WriteAllLines($temp, $lines, [Text.UTF8Encoding]::new($true))
    Move-Item -LiteralPath $temp -Destination $Settings.PathsFile -Force
    Write-ExlItem Ok $Settings.PathsFile -Icon File
    # The organisation directory, when the helper read it: one dated file, imported by the next collection.
    $snapshot = $null
    foreach ($w in @(& $prop $exchange 'DirectoryWarnings')) { if ($w) { & $warn "Directory: $w" } }
    $directoryJson = & $prop $exchange 'DirectoryJson'
    if (-not $directoryJson) { $directory = & $prop $exchange 'Directory'; if ($null -ne $directory) { $directoryJson = $directory | ConvertTo-Json -Depth 32 } }
    if ($directoryJson) {
        try {
            $snapshot = Save-ExlDirectorySnapshot -Folder (Join-Path (Split-Path $Settings.PathsFile -Parent) 'discovery') -Json ([string]$directoryJson)
            Write-ExlItem Ok $snapshot -Icon File
        }
        catch { & $warn "The directory snapshot was not written: $($_.Exception.Message)" }
    }

    [pscustomobject]@{
        Found       = @($found.Keys)
        Edge        = @($found.Keys | Where-Object { $found[$_]['Role'] -eq 'Edge' })
        NotInConfig = @($found.Keys | Where-Object { $_ -notin $configured })
        NotFound    = @($configured | Where-Object { $_ -notin $found.Keys })
        Warnings    = $warnings.ToArray()
        File        = $Settings.PathsFile
        Snapshot    = $snapshot
        Via         = "$($exchange.Method) on $($exchange.Via)"
    }
}

#endregion

#region 10. E-mail -------------------------------------------------------------------------------------

function Test-ExlMailReady {
    <# Problems that prevent sending (missing server, sender, recipients); empty when the Mail section can be used. #>
    param([Parameter(Mandatory)]$Settings)
    $m = $Settings.Mail
    @(
        if (-not $m.SmtpServer) { 'Mail.SmtpServer is not set.' }
        if (-not $m.From) { 'Mail.From is not set.' }
        if (-not @($m.To).Count) { 'Mail.To has no recipient.' }
    )
}

function Save-ExlMailCredential {
    <#
    .SYNOPSIS
        Writes Mail.CredentialFile: the account and its password protected by DPAPI. Scope User: only this Windows
        account on this computer can read the password (write it with the account of the scheduled task). Scope
        Computer: any account of this computer can read it; the file is then restricted to SYSTEM, Administrators
        and the account that writes it.
    #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][pscredential]$Credential)
    $m = $Settings.Mail
    $scope = if ($m.CredentialScope -eq 'Computer') { [Security.Cryptography.DataProtectionScope]::LocalMachine } else { [Security.Cryptography.DataProtectionScope]::CurrentUser }
    $plain = [Text.Encoding]::UTF8.GetBytes($Credential.GetNetworkCredential().Password)
    $entropy = [byte[]]::new($script:MailEntropyBytes)
    [Security.Cryptography.RandomNumberGenerator]::Fill($entropy)
    try { $protected = [Security.Cryptography.ProtectedData]::Protect($plain, $entropy, $scope) }
    finally { [Array]::Clear($plain, 0, $plain.Length) }
    $content = [ordered]@{
        Tool = 'Exchange Log Report'; Format = $script:MailCredentialFormat; UserName = $Credential.UserName; Scope = [string]$m.CredentialScope
        Password = [Convert]::ToBase64String($protected); Entropy = [Convert]::ToBase64String($entropy)
        WrittenBy = [Security.Principal.WindowsIdentity]::GetCurrent().Name; Computer = [Environment]::MachineName; Written = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
    } | ConvertTo-Json
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes($content)
    $directory = Split-Path $m.CredentialFile -Parent
    [void][IO.Directory]::CreateDirectory($directory)
    # The file is created with its final access control in one operation: it never exists with the permissions of the folder. A file already
    # there is replaced by the new one, which carries its own access control.
    # The work file is named .<file>.<32 hexadecimal digits>.tmp in the folder of the credential file: the package verifier accepts exactly that
    # name in config\, so a process that dies before the file is moved never stops the next start. A work file left that way is removed here.
    $leaf = [IO.Path]::GetFileName($m.CredentialFile)
    foreach ($old in @(Get-ChildItem -LiteralPath $directory -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -cmatch ('^\.' + [regex]::Escape($leaf) + '\.[0-9a-f]{32}\.tmp$') -and $_.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddMinutes(-10) })) {
        Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue
    }
    $replace = Test-Path -LiteralPath $m.CredentialFile
    $target = if ($replace) { Join-Path $directory ('.{0}.{1}.tmp' -f $leaf, [guid]::NewGuid().ToString('N')) } else { $m.CredentialFile }
    $written = $false
    try {
        try {
            $stream = [IO.FileSystemAclExtensions]::Create([IO.FileInfo]::new($target), [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::FullControl,
                [IO.FileShare]::None, 4096, [IO.FileOptions]::None, (New-ExlCredentialSecurity))
        }
        catch { throw "The password was not saved: the file $($m.CredentialFile) could not be created with its access restricted to SYSTEM, the administrators and this account ($($_.Exception.Message))." }
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush() } finally { $stream.Dispose() }
        if ($replace) { [IO.File]::Move($target, $m.CredentialFile, $true) }
        $written = $true
    }
    finally {
        if (-not $written -and (Test-Path -LiteralPath $target)) { Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue }
    }
    Write-ExlLog 'INFO' ("Mail credential written to {0} for {1} (DPAPI scope {2})" -f $m.CredentialFile, $Credential.UserName, $m.CredentialScope)
    Write-ExlEvent 3000 Information ("The mail credential file was written (DPAPI scope {0})." -f $m.CredentialScope)
}

function New-ExlCredentialSecurity {
    <# Access control of Mail.CredentialFile: SYSTEM, the administrators and the account that writes it, no inheritance. Security identifiers only: the names of these accounts depend on the language of Windows. #>
    $acl = [Security.AccessControl.FileSecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sid in 'S-1-5-18', 'S-1-5-32-544', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid), 'FullControl', 'Allow'))
    }
    return $acl
}

function Test-ExlCredentialFileAccess {
    <#
        An existing Mail.CredentialFile that other accounts can read or change: the problems as text (empty when the access is restricted).
        Expected: SYSTEM, the administrators, TrustedInstaller, the account that wrote the file (WrittenBy), the account that runs the tool and the
        owner of the file; a file written again by Save-ExlMailCredential has exactly these. Only an inherited access control or another security
        identifier is a problem. Compared by security identifier; the file keeps working either way.
    #>
    param([Parameter(Mandatory)][string]$Path)
    try { $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($Path)) }
    catch { Write-ExlLog 'DEBUG' "Access of $Path not readable: $($_.Exception.Message)"; return @() }
    $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $owner = try { $security.GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { $null }
    # The account that wrote the file is named in it (WrittenBy): its own entry is expected, so that a file written by an administrator for a task that
    # runs as SYSTEM (scope Computer) does not warn at every send.
    $writer = try { [Security.Principal.NTAccount]::new([string](Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json).WrittenBy).Translate([Security.Principal.SecurityIdentifier]).Value } catch { $null }
    $allowed = @('S-1-5-18', 'S-1-5-32-544', $script:TrustedInstallerSid, $self, $owner, $writer) | Where-Object { $_ }
    $problems = [Collections.Generic.List[string]]::new()
    if (-not $security.AreAccessRulesProtected) { $problems.Add('it inherits the permissions of its folder') }
    foreach ($rule in $security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -ne 'Allow' -or $rule.IdentityReference.Value -in $allowed) { continue }
        $problems.Add("it grants access to $(Get-ExlAccountText $rule.IdentityReference.Value) ($($rule.FileSystemRights))")
    }
    return $problems.ToArray()
}

$script:CredentialAccessWarned = [Collections.Generic.HashSet[string]]::new()

function Read-ExlMailCredential {
    <# The account and password of Mail.CredentialFile ($null when the file does not exist). #>
    param([Parameter(Mandatory)]$Settings)
    $m = $Settings.Mail
    if (-not (Test-Path -LiteralPath $m.CredentialFile -PathType Leaf)) { return $null }
    $problems = [Collections.Generic.List[string]]::new()
    $problems.AddRange([string[]]@(Test-ExlCredentialFileAccess -Path $m.CredentialFile))
    $data = Get-Content -LiteralPath $m.CredentialFile -Raw -Encoding utf8 | ConvertFrom-Json
    $format = 1
    $formatField = $data.PSObject.Properties['Format']
    if ($formatField -and -not [int]::TryParse([string]$formatField.Value, [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$format)) {
        throw ("The mail credential file {0} has a Format field that is not a number. Write it again with -Mode MailCheck -Credential, with the account that runs the tool." -f $m.CredentialFile)
    }
    if ($format -gt $script:MailCredentialFormat) {
        throw ("The mail credential file {0} is in format {1}, which this version of the tool does not read. Write it again with -Mode MailCheck -Credential, with the account that runs the tool." -f $m.CredentialFile, $format)
    }
    if ($format -lt 2) { $problems.Add('its password is protected the way the previous file format did') }
    $key = [IO.Path]::GetFullPath($m.CredentialFile).ToUpperInvariant()
    if ($problems.Count -and $script:CredentialAccessWarned.Add($key)) {
        Write-ExlItem Warn ("Mail credential file: {0}: {1}. It still works. Write it again once, with the account that runs the tool: .\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential). The new file is restricted to SYSTEM, the administrators and the account that writes it." -f $m.CredentialFile, ($problems -join '; '))
    }
    $entropy = $script:MailEntropy
    if ($format -ge 2) {
        $entropy = try { [Convert]::FromBase64String([string]$data.Entropy) } catch { $null }
        if ($null -eq $entropy -or $entropy.Length -ne $script:MailEntropyBytes) {
            throw ("The mail credential file {0} is damaged (its Entropy field is missing or not valid). Write it again with -Mode MailCheck -Credential, with the account that runs the tool." -f $m.CredentialFile)
        }
    }
    $scope = if ($data.Scope -eq 'Computer') { [Security.Cryptography.DataProtectionScope]::LocalMachine } else { [Security.Cryptography.DataProtectionScope]::CurrentUser }
    try { $plain = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($data.Password), $entropy, $scope) }
    catch {
        $who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        throw ("The password of {0} cannot be read by {1} on {2}: it was written by {3} on {4} (DPAPI scope {5}). Write it again with -Mode MailCheck -Credential, with the account that runs the tool, or set Mail.CredentialScope = 'Computer'." -f $m.CredentialFile, $who, [Environment]::MachineName, $data.WrittenBy, $data.Computer, $data.Scope)
    }
    try { $password = [Text.Encoding]::UTF8.GetString($plain) } finally { [Array]::Clear($plain, 0, $plain.Length) }
    [pscustomobject]@{ UserName = [string]$data.UserName; Password = $password; Scope = [string]$data.Scope; WrittenBy = [string]$data.WrittenBy; Format = $format }
}

function New-ExlMailSettings {
    <# SMTP settings of the engine from the Mail section (and the credential file for Basic, or Kerberos with another account). #>
    param([Parameter(Mandatory)]$Settings)
    $m = $Settings.Mail
    $s = [ExchangeLogReport.MailSettings]::new()
    $s.Server = $m.SmtpServer; $s.Port = $m.Port; $s.Encryption = $m.Encryption; $s.Authentication = $m.Authentication
    $s.From = $m.From; $s.FromName = $m.FromName; $s.To = [string[]]@($m.To); $s.Cc = [string[]]@($m.Cc); $s.Bcc = [string[]]@($m.Bcc)
    $s.TargetName = $m.TargetName; $s.CertificateThumbprint = $m.CertificateThumbprint; $s.TimeoutSeconds = $m.TimeoutSeconds; $s.HeloName = $m.HeloName
    $s.CheckRevocation = $m['CheckRevocation'] -eq $true
    if ($m['MinimumTls']) { $s.MinimumTls = [string]$m['MinimumTls'] }
    if ($m.Authentication -in 'Basic', 'Kerberos') {
        $credential = Read-ExlMailCredential -Settings $Settings
        if ($credential) { $s.UserName = $credential.UserName; $s.Password = $credential.Password }
        elseif ($m.Authentication -eq 'Basic') { throw "Basic authentication needs Mail.CredentialFile ($($m.CredentialFile)): run once .\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential), with the account of the scheduled task." }
    }
    return $s
}

function Format-ExlMailSubject {
    <# Mail.Subject with its fields: {Title} {Type} {Period} {Range} {Servers} {Computer}. #>
    param([Parameter(Mandatory)][string]$Template, [hashtable]$Values)
    $text = $Template
    foreach ($k in $Values.Keys) { $text = $text.Replace('{' + $k + '}', [string]$Values[$k]) }
    return $text
}

function Write-ExlMailOutcome {
    <# What a send leaves besides its result: the warnings of the session (console and log), and the event of a message that was sent. #>
    param([Parameter(Mandatory)]$Smtp, [Parameter(Mandatory)]$Result)
    foreach ($w in @($Result.Warnings)) { Write-ExlItem Warn $w }
    if ($Result.Sent) {
        $count = @(@($Smtp.To) + @($Smtp.Cc) + @($Smtp.Bcc) | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Select-Object -Unique).Count
        Write-ExlEvent 3001 Information ("E-mail sent through {0}:{1} to {2} recipient(s); TLS: {3}." -f $Smtp.Server, $Smtp.Port, $count, $(if ($Result.Tls) { $Result.Tls } else { 'none' }))
    }
}

function Write-ExlMailRecipients {
    <# Every recipient of a message about to be sent, Bcc included, and the server it goes through: one line in the log per send. #>
    param([Parameter(Mandatory)]$Smtp, [string]$Subject)
    $list = { param($Addresses) $items = @($Addresses | Where-Object { $_ }); if ($items.Count) { $items -join ', ' } else { '-' } }
    Write-ExlLog 'INFO' ("Mail: sending '{0}' from {1} through {2}:{3}; To: {4}; Cc: {5}; Bcc: {6}" -f $Subject, $Smtp.From, $Smtp.Server, $Smtp.Port, (& $list $Smtp.To), (& $list $Smtp.Cc), (& $list $Smtp.Bcc))
}

function Send-ExlReportMail {
    <#
    .SYNOPSIS
        Sends a report by e-mail (Mail section): summary of the report in the body, the report attached
        (Mail.Attach). Returns the engine result (Sent, Error, Tls, AuthenticationUsed, Refused, Transcript), plus Attached
        (name and size of each attachment) and OmittedBytes (report too large for Mail.MaxAttachmentMB, not attached).
    #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Report, [Parameter(Mandatory)][string]$Period, [Parameter(Mandatory)][string]$ReportType, [Parameter(Mandatory)][string]$Range, [string]$Title)
    $m = $Settings.Mail
    $smtp = New-ExlMailSettings -Settings $Settings
    $subject = Format-ExlMailSubject -Template $m.Subject -Values @{ Title = $Title; Type = $ReportType; Period = $Period; Range = $Range; Servers = (@($Settings.Servers | ForEach-Object Name) -join ', '); Computer = [Environment]::MachineName }
    $content = [ExchangeLogReport.ReportMail]::Build($Report, $subject, $Title, $Period, $ReportType, [Environment]::MachineName, $m.Attach, [long]$m.MaxAttachmentMB * 1MB)
    Write-ExlMailRecipients -Smtp $smtp -Subject $subject
    $result = [ExchangeLogReport.SmtpSender]::Send($smtp, $content)
    foreach ($l in $result.Transcript) { Write-ExlLog 'DEBUG' "SMTP $l" }
    Write-ExlMailOutcome -Smtp $smtp -Result $result
    $attached = @($content.Attachments | ForEach-Object { '{0} ({1})' -f $_.Name, (Format-ExlBytes $_.Content.LongLength) })
    $result | Add-Member -NotePropertyName Attached -NotePropertyValue $attached -Force
    $result | Add-Member -NotePropertyName OmittedBytes -NotePropertyValue $content.OmittedBytes -Force
    return $result
}

function Send-ExlTestMail {
    <# -Mode MailCheck: a short message with the settings used, to check the Mail section before scheduling reports. #>
    param([Parameter(Mandatory)]$Settings)
    $m = $Settings.Mail
    $smtp = New-ExlMailSettings -Settings $Settings
    $content = [ExchangeLogReport.MailContent]::new()
    $content.Subject = Format-ExlMailSubject -Template 'Exchange Log Report - test message from {Computer}' -Values @{ Computer = [Environment]::MachineName }
    $who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $lines = @(
        "This message was sent by Exchange Log Report $script:ToolVersion from $([Environment]::MachineName) ($who) to check its Mail settings."
        "Server: $($m.SmtpServer):$($m.Port), encryption $($m.Encryption), authentication $($m.Authentication)."
        'The reports will be sent the same way.'
    )
    $content.Text = $lines -join "`r`n"
    $content.Html = '<html><body style="font-family:Segoe UI,Arial,sans-serif;font-size:14px">' + (($lines | ForEach-Object { '<p>' + [Net.WebUtility]::HtmlEncode($_) + '</p>' }) -join '') + '</body></html>'
    Write-ExlMailRecipients -Smtp $smtp -Subject $content.Subject
    $result = [ExchangeLogReport.SmtpSender]::Send($smtp, $content)
    foreach ($l in $result.Transcript) { Write-ExlLog 'DEBUG' "SMTP $l" }
    Write-ExlMailOutcome -Smtp $smtp -Result $result
    return $result
}

function Get-ExlMailFailureAdvice {
    <#
        What a failed send means and what to check, from the cause the engine named (SmtpSender: it does not depend on the language of Windows).
        Returns Cause (one line) and NextSteps. The text of the system is shown apart, once, by the caller.
    #>
    param([Parameter(Mandatory)]$Settings, [string]$Cause, [string]$Error)
    $m = $Settings.Mail
    $target = '{0}:{1}' -f $m.SmtpServer, $m.Port
    $guide = 'User guide, chapter 3, step 7 (Option: receive the reports by e-mail).'
    $steps = switch ($Cause) {
        'Refused' {
            "Nothing is listening on ${target}: the connection was refused."
            ,@("Check Mail.SmtpServer ($($m.SmtpServer)) and Mail.Port ($($m.Port)): they must name a server that accepts mail.",
              'Check that the SMTP service of that server listens on this port (a Receive connector) and that no firewall blocks it.',
              "From this computer: Test-NetConnection $($m.SmtpServer) -Port $($m.Port)")
        }
        'Name' {
            "The name $($m.SmtpServer) cannot be resolved."
            ,@('Check the spelling of Mail.SmtpServer in the configuration.',
              "From this computer: Resolve-DnsName $($m.SmtpServer)",
              'If the DNS of this computer cannot answer, give the address of the server in Mail.SmtpServer.')
        }
        'Unreachable' {
            "There is no network route to ${target}."
            ,@('Check the network connection of this computer and the address in Mail.SmtpServer.',
              'Check the firewall and the routing between this computer and the server.')
        }
        'Timeout' {
            "${target} did not answer in time."
            ,@('Check Mail.SmtpServer and Mail.Port.',
              'Check that a firewall does not drop the connection without a refusal: nothing answers, not even an error.',
              "Raise Mail.TimeoutSeconds ($($m.TimeoutSeconds)) only if the server is slow to answer.")
        }
        'Closed' {
            'The server closed the connection.'
            ,@("Check Mail.Encryption ($($m.Encryption)) against Mail.Port ($($m.Port)): a port that expects TLS from the start (465) needs 'Tls', the others 'StartTls' or 'None'.",
              'Check the connector of the server: it may accept only some client addresses.')
        }
        'Tls' {
            "The encrypted connection (TLS) to $($m.SmtpServer) could not be set up."
            ,@("Check Mail.Encryption ($($m.Encryption)) against Mail.Port ($($m.Port)): 'StartTls' for 25 and 587, 'Tls' for 465, 'None' for no encryption.",
              'Check that the certificate of the server is valid, trusted by this computer and issued for the name in Mail.SmtpServer.',
              "Check Mail.MinimumTls ($($m.MinimumTls)): the server must offer at least that version.")
        }
        'Authentication' {
            'The server did not accept the sign-in.'
            ,@("Check Mail.Authentication ($($m.Authentication)) against what the connector of the server accepts.",
              'For Basic, save the account again: .\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential)',
              'Check that the account may send through this connector.')
        }
        'Server' {
            'The server refused the message.'
            ,@('Read the answer of the server above: the SMTP conversation is also in the log file.',
              'Check Mail.From and Mail.To: the server must accept them.',
              'A server that does not relay needs a connector that lets this computer send to those recipients.')
        }
        'Settings' {
            'The Mail settings cannot be used as they are.'
            ,@('Correct the setting named in the detail, then run -Mode MailCheck again.')
        }
        default {
            'The test message could not be sent.'
            ,@('Read the detail above and the log file: it holds the SMTP conversation.')
        }
    }
    [pscustomobject]@{ Cause = $steps[0]; NextSteps = @(@($steps[1]) + $guide) }
}

#endregion

# SIG # Begin signature block
# MIIolgYJKoZIhvcNAQcCoIIohzCCKIMCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCDSlc3EC25eZfiz
# svfGAf/UaHJnoZt3JqxE/1yFpW/Ot6CCIYYwggZyMIIEWqADAgECAghkM1HTxzif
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
# nqV2yzADhqJ5UE1thYF7Lj+xR6wSWSRgiQUH7qYZzDUwDQYJKoZIhvcNAQEBBQAE
# ggIALRSqiGGO8oNS1QMYnuGxfIE6G060U2Z1J8y5QVX1Dh3JYH8VN2g6Tw0dzf1Q
# im26lgnOWItrftJQ2Qnz/ZBqVtRFvN0G02SbaGBNvr18mSkrHdx5D/qkAOcA/Y7S
# Q3NmMfkhTUmNPHdmoXyVKE0AKqvqoOLfP+8ot4t6jUTZHj108MC9TJ/3TRVBwgai
# aeCBkU8sXrcgL2ph6zdBmhb0nlUkG83mGId5haBvVPJae1av/re1bQrERGVxp3Cp
# sSnoGAwypVCrUDZa6cEQeIOGj4SWyrUunPARPz5gOK4gGG4NGfgapflKOcGRuEx1
# ZvP1UrcZq9es3z19z612NAg2RGOK4Zhslku6s+xzASEjOgnSr1OOGEGj59Q/HKG4
# lZmURp9LjJ621oLlVhblNcGFi/ef9WeBLEdRkVJSD/ITub2WJMoBWdtfBljX7JJ2
# LOqp8YpYhO4q6TH19LDI9BVT8Al2KA+qWSz/pX4Omd0sGwYIKaNebe4X5+zCF1sg
# FwbdpjrFfXTbBEZTCkf2LqqS1H3ds25MQl07mlPiFD4Ov3fEE+uWKsuUtp5IrYVh
# IPvbUxcyRTBapzgFlioHGFVFg7ZmIGXdqULexh3cjECWEwdj5kRCMfkdlkPyF2CY
# xCpDGBYfUZ7xHxc7iNjxTwFEnyJmfmiD5sPPjie+crgjy7OhggMjMIIDHwYJKoZI
# hvcNAQkGMYIDEDCCAwwCAQEwajBVMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2Vj
# dGlnbyBMaW1pdGVkMSwwKgYDVQQDEyNTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1w
# aW5nIENBIFI0MQIRAOdO8lWwUE/626bf9/yLoxUwDQYJYIZIAWUDBAICBQCgeTAY
# BgkqhkiG9w0BCQMxCwYJKoZIhvcNAQcBMBwGCSqGSIb3DQEJBTEPFw0yNjExMzAw
# NTA2MTRaMD8GCSqGSIb3DQEJBDEyBDBt95C7rQAmzPp/a35ZqGjtr/3PoP2Uthig
# ukPbHWVgxc0jwxoYsXe4I3+0zEsB8F0wDQYJKoZIhvcNAQEBBQAEggIAsJeUzimq
# nq1lyU1fCTHHGjxEIbIINowvMdmk64kEVSNzkDSmkeJd8IQaFP+ySznyi/G0oa3P
# aa/+oQLs7V5ITGb/jxSg6B0P2sWmc+DfURTmVCjidNBjhzktb+8gK54bX6PUSLpN
# u+cNCB3gwh0Vwb4KT63IefTvkjve3EQYXXv5MVkxgQ6FIvHeGc6bGTd46B+WiXjY
# 5nHXYPv5IFGsSV71GIi6hFD3sqCFWafzGOUrf/6GIhcnKdrf6jI9ojo8G/0UcEIB
# bCWQF9kE/MR1IY3IeENskN7XHUFkP+HmVKkvGA+3wsXnlq4ojDrCeiyM1hZ+vsgU
# Je7UdOm7DM1r4YiUPfRUaz3ZenKyx1IBbLNkLwaF+W/lcDAcCSnWIYlx/3ODjP/K
# lq7RSaIHT9tLmPUg3C6/fgm+dtfoKvFT7T5DnpBjcRusXlv+JmWwrl0dS1n2HzoV
# P/taxjxzaSSkGfl1Qe/XG0dRtkoJWenKbN8Y1RdCd+6ZnAZUa9yJuKhkJFdd4keY
# ADR2m5RrKT0PrHMD2HFIJjBEXEyGw1nhQMmtv8JZofFoGM79pbyHoi6ahuRjUMCo
# mFGCQY0BJQb4PTCtgLRq4WX6NxA8yMsIK8O6Z35ZJ3YkwQfRbcWKMQQzof9bT0ZS
# 7dALmPJMQ6D6iWOd9wA19LzZoubp7FF0Q4I=
# SIG # End signature block
