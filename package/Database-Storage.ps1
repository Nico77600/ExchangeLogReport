#Requires -Version 7.4
<#
.SYNOPSIS
    Database storage maintenance: a read-only audit of what takes space, or a new compacted, migrated or repacked copy.

.DESCRIPTION
    Runs the storage commands of the Exchange Log Report package in the bundled PowerShell (Database-Storage.cmd
    starts it). The source database is never changed: a copy is written to a new file and verified. Without argument
    the three usual commands are printed. The engine and the storage sources (src\Engine.*.cs, src\Storage.*.cs)
    are compiled in memory at start; the start takes a few seconds.

.PARAMETER DevelopmentMode
    Allows a source checkout without a package manifest, and a package whose compiled binaries are not verified.

.PARAMETER Arguments
    The storage options: --storage-audit, --storage-copy, --verify-integrity, --database, --destination, --output,
    --confirm-copy, --migrate, --repack, --vacuum, --sqlite-tool, --public-key.

.NOTES
    Author  : Nicolas Fabert
    Version : 3.2.0
    Exit codes : 0 = done, 2 = refused or failed (the message is on the error stream and in the JSON on stdout).

    This Script is a Personal project.
    It's provided "AS-IS". It's not an official Microsoft product so no support can be expected from Microsoft.

    As any scripts you must read carefully the documentation and test it first in a Test environment before any run in Production.
#>
[CmdletBinding()]
param(
    [switch]$DevelopmentMode,
    [Parameter(ValueFromRemainingArguments)][string[]]$Arguments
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
        throw 'Package integrity: verifier must have the trusted, timestamped owner signature. Use the complete release ZIP (https://github.com/Nico77600/ExchangeLogReport/releases/latest): extract it again and unblock it. A development or CI build is started from its folder with powershell\pwsh.exe -NoLogo -NoProfile -File Database-Storage.ps1 -DevelopmentMode <arguments>.'
    }
    $integrityResult = @(if ($DevelopmentMode) { & $integrityVerifier -Root $PSScriptRoot -DevelopmentMode -SuppressTrustWarning } else { & $integrityVerifier -Root $PSScriptRoot -Distribution -SuppressTrustWarning })
    foreach ($w in @($integrityResult | ForEach-Object { $_.Warnings } | Where-Object { $_ })) { Write-Warning "Package integrity: $w" }
    # The module imported below takes this result once instead of verifying the package again in this process.
    if ($integrityResult.Count -eq 1 -and $integrityResult[0].PSObject.Properties['Verified'] -and [string]$integrityResult[0].Status -like 'Valid*') {
        [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.VerifiedStart', [pscustomobject]@{
            Root = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($PSScriptRoot)); Signer = [string]$integrityResult[0].Signer; ManifestSha256 = [string]$integrityResult[0].ManifestSha256
            Files = @($integrityResult[0].Verified); Distribution = (-not $DevelopmentMode) })
    }
} elseif (-not $DevelopmentMode) {
    throw 'Package integrity: PackageIntegrity.psd1 is missing. Use the complete release ZIP (https://github.com/Nico77600/ExchangeLogReport/releases/latest): extract it again and unblock it. A development or CI build is started from its folder with powershell\pwsh.exe -NoLogo -NoProfile -File Database-Storage.ps1 -DevelopmentMode <arguments>.'
} else {
    Write-Warning 'DevelopmentMode: no package manifest; package byte integrity and publisher authentication are not established.'
    # The module does not repeat this warning in the same process.
    [AppDomain]::CurrentDomain.SetData('ExchangeLogReport.UnverifiedTreeWarned', $true)
}

if (-not $Arguments -or $Arguments.Count -eq 0) {
    Write-Output 'Read-only audit:'
    Write-Output '  Database-Storage.cmd --storage-audit --database "D:\Copy\ExchangeLogReport.sqlite"'
    Write-Output 'New compacted copy, without schema change:'
    Write-Output '  Database-Storage.cmd --storage-copy --database "D:\Copy\ExchangeLogReport.sqlite" --destination "D:\Copy\Compacted.sqlite" --output "D:\Copy\Compacted.audit.json" --confirm-copy --vacuum'
    Write-Output 'New optimized copy for this version:'
    Write-Output '  Database-Storage.cmd --storage-copy --database "D:\Copy\ExchangeLogReport.sqlite" --destination "D:\Copy\Optimized.sqlite" --output "D:\Copy\Optimized.audit.json" --confirm-copy --migrate --repack --vacuum'
    Write-Output 'Full verification of the integrity ledger (reads every seal and every sealed row again, read-only):'
    Write-Output '  Database-Storage.cmd --verify-integrity --database "D:\Copy\ExchangeLogReport.sqlite" --public-key "C:\Program Files\ExchangeLogReport\config\ExchangeLogReport.seal.pub"'
    Write-Output 'Read the "Database maintenance" chapter of the user guide (docs\ExchangeLogReport-UserGuide.html) before running maintenance. Original files are never replaced.'
    exit 0
}

Import-Module (Join-Path $PSScriptRoot 'ExchangeLogReport.psd1') -Force
Initialize-ExlEngine -Root $PSScriptRoot -WithStorage
$storageArguments = [string[]]$Arguments
# The full verification of the integrity ledger compares the last seal with the public key kept in the configuration folder.
if ($storageArguments -contains '--verify-integrity' -and $storageArguments -notcontains '--public-key') {
    $publicKey = Join-Path $PSScriptRoot 'config\ExchangeLogReport.seal.pub'
    if (Test-Path -LiteralPath $publicKey -PathType Leaf) { $storageArguments += @('--public-key', $publicKey) }
}
exit [ExchangeLogReport.Storage.StorageCli]::Run($storageArguments, (Get-Module ExchangeLogReport).Version.ToString(), (Join-Path $PSScriptRoot 'sqlite-tools\sqlite3.exe'))
# SIG # Begin signature block
# MIIolgYJKoZIhvcNAQcCoIIohzCCKIMCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCAPAKB50hBsalAo
# FkXNQojxwi79BlWKqVBi+wqmRwrpfaCCIYYwggZyMIIEWqADAgECAghkM1HTxzif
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
# k0qaWDeHfKKAdjjtRgt3fT726e8cc77w7JPE7scGRJ0wDQYJKoZIhvcNAQEBBQAE
# ggIApHvbxTwy0Rn09/wdtC2O7wnfqH3150O38S5pSSBC6B3LnrH+SNF8SZ+mxYGf
# 8X+cb9VKIYEa5H1cHA0rfuO9rBIdY7vj+DX+820KKmTTrFK+4iGd6hCMPzc9P16N
# ga5idTJJDGD6JwMRNobkU5YJ3A399zFKRmQfGaKELiwhr8EE/YUPYbsbl/C32jpw
# lU9qpslsavSKkHTFjB2+1f/tBTTS3DAf4UuMBdlQPhHyndkE9k+VUhSitbtZqr5i
# qUB6sgzDpiazvaA18iktKbc7DyMbfNcVVbFKsmELzv/IKSaJscJzXZv21bpmPTbW
# dc5L85yUAZYYG2JwaQWA6buwIG8hPeix814AiZIYpwVbpwDWg3HjV4l8A17LISGL
# eCo3HLmiRo3uVII+GX5GlcMCDuzd+wYRmjRSvkjkKH68QNwiUJE+U0bgFPiS1JeM
# 6muDxUBjAWZRhSOAmNfma6dbi7f8i6xbACqnGrPBSGcDRn4qXA12ZEdFSC1z//c3
# 73+3aSqUS0t/COgY4jYlF0N463oIy1IxK1Jm+x+adUrdSZkC1g+pbi23gYHUem9L
# 6PFFVkteVY49XGck7twtDUOE3cQMzf1nzX+LgEEx3+/uv4Glt+QXIB9ugAY6/YMg
# K0od30B05VRg1gycAXPL788BDYsnFszQVmafqSLPL3NlhkehggMjMIIDHwYJKoZI
# hvcNAQkGMYIDEDCCAwwCAQEwajBVMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2Vj
# dGlnbyBMaW1pdGVkMSwwKgYDVQQDEyNTZWN0aWdvIFB1YmxpYyBUaW1lIFN0YW1w
# aW5nIENBIFI0MQIRAOdO8lWwUE/626bf9/yLoxUwDQYJYIZIAWUDBAICBQCgeTAY
# BgkqhkiG9w0BCQMxCwYJKoZIhvcNAQcBMBwGCSqGSIb3DQEJBTEPFw0yNjExMzAw
# NTA2MTFaMD8GCSqGSIb3DQEJBDEyBDB+kUBhcB+IAMC4giXccmrvCBt5VVjEsxKS
# gLOeDKRsYwGw1Cm5BIsEyTrKUEoBi2wwDQYJKoZIhvcNAQEBBQAEggIAr2WYSUo4
# tlMRqciO5xIAs9uMlveMq2UiBHfvI1uWEnE+6fmzQ5Oz10Mb3EsXSOQ8OUO1YEK1
# Uqh/6Qwau+i2YO0LvloWjSG8iltN8X9PXLakMlMsJZ1XLGeXujn9F57wdE80q7TT
# iD77kd1Tun3jO386qs2OuU9b6OZKs+dRe3azdoTKEjYCodu5kd2jzypTvnGf7DSN
# Wco/RM5XlufhTGR1978gd8I8Q5YKfOvJpfdRhKbtNVkGFbS6ZgHoNGf5MU0NAZFi
# Bz5X78Gb+1yYDosJJ9k9zGHfH+Hpcr9HGZYMMQ8XCW8CybMx/Fpc7TCYWxjtofrf
# nFPfnru2ymUUnggTSkLHVhxtOgA5SQzRUo5uv3NgU9FtDGA1pyIKG+CWrOYGnqWA
# UwFev8AFvY0IMOplt0DqHNfIVSD5vnBqqirJQHPKbQap5qozOzIgT+0cU634SHhd
# O/b1fHiATq3M29BaYkUC4JOXg+MNAZifzkjdPc35VVj5sZXIc9txxGJysfOmYr1p
# OvBG9DVBnPA0H3+dTRoCUpdf4AmFQsyCqxJr4n6v7ecdgwZ1r6hJn0aXHVAvfM2p
# ZMLvooo/lR7rhJzXWJch4tKNsaP9vdOof2MQrPlXCmAfgcFjU1bghlWcjp+w2rV8
# rzMl4UX+RKSgCi/AMrqG33NAQ4ecgyTVGOo=
# SIG # End signature block
