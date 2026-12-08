#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The engine assembly in the package builder (tools\Build-Standalone.ps1): what is signed is what was built, and what is listed in the manifest is what was signed.
      - the signing step hashes the file in front of it and requires the SHA-256 that the build printed, the record and the sources of the package, before the
        certificate is used; the owner certificate alone is accepted; the file is judged again after the signature;
      - the manifest phase requires the signature of the owner on the assembly, the assembly without its signature to be the one its record describes, and the
        record to describe the sources, the libraries, the compiler and the reference assemblies of the folder: a stale assembly, a changed assembly and an assembly
        built by another PowerShell are refused;
      - the signing inventory is twelve signatures, in the verifier, the builder and the release checks alike;
      - the assembly is never committed.
    The certificate is a test certificate that exists in memory only. The owner signature and its timestamp are judged by Assert-OwnerSigned, which these tests run
    on signatures that they describe; the signature of the owner is not available here.
#>

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\PinnedArchive.ps1')
    $script:SkipEngineBuild = (Get-PinnedArchiveState (Split-Path $PSScriptRoot -Parent)).Skip
    if ($script:SkipEngineBuild) { Write-Warning 'The engine build tests are skipped: the pinned PowerShell archive is not in .cache and this is not the packaged runtime.' }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\PinnedArchive.ps1')
    $archive = Get-PinnedArchiveState (Split-Path $PSScriptRoot -Parent)
    if ($archive.Skip) { return }
    if (-not $archive.Available) { throw $archive.Message }
    Set-StrictMode -Version Latest
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Package = Join-Path $script:RepoRoot 'package'
    $script:Builder = Join-Path $script:RepoRoot 'tools\Build-Standalone.ps1'
    $script:Tool = Join-Path $script:RepoRoot 'tools\Build-Engine.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path
    $product = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'product.json') -Raw | ConvertFrom-Json
    $signedLibrary = 'engine\ExchangeLogReport.Engine.dll'
    $engineRecord = 'engine\ExchangeLogReport.Engine.json'
    $script:EngineLibraryFile = $signedLibrary
    $script:EngineRecordFile = $engineRecord

    function Get-FunctionText([string]$Path, [string]$Name) {
        $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $found = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $Name }, $true))
        if ($found.Count -ne 1) { throw "$Name is defined $($found.Count) times in $Path." }
        $found[0].Extent.Text
    }
    foreach ($name in 'Get-ExlEngineRecipe', 'Get-ExlOrdinalOrder', 'Get-ExlImageWithoutSignature', 'ConvertFrom-ExlEngineRecord', 'Assert-ExlEngineRecordMatchesManifest') {
        . ([scriptblock]::Create((Get-FunctionText (Join-Path $script:Package 'ExchangeLogReport.psm1') $name)))
    }
    foreach ($name in 'Get-EngineFiles', 'Get-PackageSourceHashes', 'Assert-EngineDescribedByRecord', 'Invoke-EngineSigning', 'Assert-OwnerSigned', 'Test-EngineAgainstCommittedManifest') {
        . ([scriptblock]::Create((Get-FunctionText $script:Builder $name)))
    }

    function New-TestCertificate([string]$Name, [switch]$WithoutKey) {
        $key = [Security.Cryptography.RSA]::Create(2048)
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$Name", $key, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $usage = [Security.Cryptography.OidCollection]::new(); [void]$usage.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new([Security.Cryptography.X509Certificates.X509KeyUsageFlags]::DigitalSignature, $true))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($usage, $false))
        $self = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddDays(-1), [DateTimeOffset]::UtcNow.AddDays(2))
        if ($WithoutKey) { return [Security.Cryptography.X509Certificates.X509Certificate2]::new($self.RawData) }
        [Security.Cryptography.X509Certificates.X509Certificate2]::new($self.Export('Pfx', 't'), 't', 'Exportable')
    }
    $script:Certificate = New-TestCertificate 'Engine build test signer'
    $script:OtherCertificate = New-TestCertificate 'Engine build other signer'
    $signer = $script:Certificate.Thumbprint

    # A package folder that has what the engine build reads and what the checks of the builder compare: the module, the sources, the SQLite libraries, and from this
    # PowerShell its compiler and its reference assemblies, which are the ones of the pinned archive when the tests run under the packaged runtime.
    $script:Base = Join-Path $TestDrive 'base'
    $source = Join-Path $script:Base 'src'
    [void][IO.Directory]::CreateDirectory($source)
    foreach ($file in 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1') { Copy-Item -LiteralPath (Join-Path $script:Package $file) -Destination $script:Base }
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:Package 'src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' }) { Copy-Item -LiteralPath $file.FullName -Destination $source }
    Copy-Item -LiteralPath (Join-Path $script:Package 'lib') -Destination $script:Base -Recurse
    [void][IO.Directory]::CreateDirectory((Join-Path $script:Base 'powershell'))
    Copy-Item -LiteralPath (Join-Path $PSHOME 'ref') -Destination (Join-Path $script:Base 'powershell\ref') -Recurse
    foreach ($file in 'Microsoft.CodeAnalysis.dll', 'Microsoft.CodeAnalysis.CSharp.dll') { Copy-Item -LiteralPath (Join-Path $PSHOME $file) -Destination (Join-Path $script:Base 'powershell') }

    $script:Built = Join-Path $TestDrive 'built'
    $output = & $script:Pwsh -NoLogo -NoProfile -Command "& '$($script:Tool)' -PackageRoot '$($script:Base)' -OutputFolder '$($script:Built)' | Out-Null" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Build-Engine.ps1 failed: $($output -join ' ')" }
    $script:Image = [IO.File]::ReadAllBytes((Join-Path $script:Built 'ExchangeLogReport.Engine.dll'))
    $script:RecordText = [IO.File]::ReadAllText((Join-Path $script:Built 'ExchangeLogReport.Engine.json'))
    $script:Sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:Image))

    function Get-SignedImage([Security.Cryptography.X509Certificates.X509Certificate2]$Certificate, [byte[]]$Bytes = $script:Image) {
        $path = Join-Path $TestDrive ('sign-' + [guid]::NewGuid().ToString('N') + '.dll')
        [IO.File]::WriteAllBytes($path, $Bytes)
        [void](Set-AuthenticodeSignature -LiteralPath $path -Certificate $Certificate -HashAlgorithm SHA256)
        if ([string](Get-AuthenticodeSignature -LiteralPath $path).Status -ceq 'NotSigned') { throw 'The test certificate could not sign the assembly.' }
        , [IO.File]::ReadAllBytes($path)
    }
    $script:SignedImage = Get-SignedImage $script:Certificate

    # A copy of the base folder with engine\ in it: the assembly as built, or as signed by the test certificate.
    function New-EnginePackage([string]$Name, [switch]$Signed, [byte[]]$Image) {
        $folder = Join-Path $TestDrive $Name
        Copy-Item -LiteralPath $script:Base -Destination $folder -Recurse
        $engine = Join-Path $folder 'engine'
        [void][IO.Directory]::CreateDirectory($engine)
        if (-not $Image) { $Image = if ($Signed) { $script:SignedImage } else { $script:Image } }
        [IO.File]::WriteAllBytes((Join-Path $engine 'ExchangeLogReport.Engine.dll'), $Image)
        [IO.File]::WriteAllText((Join-Path $engine 'ExchangeLogReport.Engine.json'), $script:RecordText, [Text.UTF8Encoding]::new($false))
        $folder
    }
    function Set-Record([string]$Folder, [scriptblock]$Change) {
        $record = $script:RecordText | ConvertFrom-Json
        & $Change $record
        [IO.File]::WriteAllText((Join-Path $Folder $engineRecord), ((($record | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n"), [Text.UTF8Encoding]::new($false))
    }
    function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
}

AfterAll {
    foreach ($name in 'Certificate', 'OtherCertificate') { $certificate = Get-Variable -Name $name -Scope Script -ValueOnly -ErrorAction Ignore; if ($certificate) { $certificate.Dispose() } }
}

Describe 'Signing the engine assembly' -Skip:$script:SkipEngineBuild {
    It 'signs the assembly the build printed, with the certificate it is handed, and judges the file again: only the signature, the check sum and the table entry change' {
        $folder = New-EnginePackage 'sign-ok'
        function Assert-OwnerSigned([string]$Path, [switch]$WithoutTimestamp) {
            $signature = Get-AuthenticodeSignature -LiteralPath $Path
            if ($null -eq $signature.SignerCertificate -or $signature.SignerCertificate.Thumbprint -cne $signer) { throw 'not signed by the test certificate' }
        }
        $result = Invoke-EngineSigning -Package $folder -ExpectedSha256 $script:Sha256.ToLowerInvariant() -Certificate $script:Certificate -TimestampServer ''
        $result.Stripped.Signed | Should -BeTrue
        $result.Sha256 | Should -Not -BeExactly $script:Sha256
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($result.Stripped.Image)) | Should -BeExactly $script:Sha256
        $result.Facts.UnsignedSha256 | Should -BeExactly $script:Sha256
        (Get-Hash (Join-Path $folder $signedLibrary)) | Should -BeExactly $result.Sha256
        (Get-Hash (Join-Path $folder $engineRecord)) | Should -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($script:RecordText))))
    }

    It 'refuses a file that is not the one the build printed, before the certificate is used' {
        $folder = New-EnginePackage 'sign-hash'
        $withoutKey = New-TestCertificate 'No key' -WithoutKey
        try { { Invoke-EngineSigning -Package $folder -ExpectedSha256 ('0' * 64) -Certificate $withoutKey -TimestampServer '' } | Should -Throw '*nothing was signed*' } finally { $withoutKey.Dispose() }
        (Get-Hash (Join-Path $folder $signedLibrary)) | Should -BeExactly $script:Sha256
    }

    It 'refuses an assembly whose sources are not the sources of the package, before the certificate is used' {
        $folder = New-EnginePackage 'sign-stale'
        [IO.File]::AppendAllText((Join-Path $folder 'src\Engine.Text.cs'), "`r`n// changed after the build`r`n")
        $withoutKey = New-TestCertificate 'No key' -WithoutKey
        try { { Invoke-EngineSigning -Package $folder -ExpectedSha256 $script:Sha256 -Certificate $withoutKey -TimestampServer '' } | Should -Throw '*not built from the sources*' } finally { $withoutKey.Dispose() }
        (Get-Hash (Join-Path $folder $signedLibrary)) | Should -BeExactly $script:Sha256
    }

    It 'refuses an assembly that is not the one its record describes, whatever hash is asked for' {
        $changed = [byte[]]$script:Image.Clone()
        $changed[$changed.Length - 9] = $changed[$changed.Length - 9] -bxor 1
        $folder = New-EnginePackage 'sign-image' -Image $changed
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($changed))
        { Invoke-EngineSigning -Package $folder -ExpectedSha256 $hash -Certificate $script:Certificate -TimestampServer '' } | Should -Throw '*not the assembly that its record describes*'
    }

    It 'refuses a certificate that is not the one of the owner, and an assembly that already carries a signature' {
        $folder = New-EnginePackage 'sign-other'
        { Invoke-EngineSigning -Package $folder -ExpectedSha256 $script:Sha256 -Certificate $script:OtherCertificate -TimestampServer '' } | Should -Throw '*is not the owner certificate*nothing was signed*'
        (Get-Hash (Join-Path $folder $signedLibrary)) | Should -BeExactly $script:Sha256
        $signed = New-EnginePackage 'sign-twice' -Signed
        { Invoke-EngineSigning -Package $signed -ExpectedSha256 (Get-Hash (Join-Path $signed $signedLibrary)) -Certificate $script:Certificate -TimestampServer '' } | Should -Throw '*already signed*'
    }

    It 'refuses a folder whose engine folder holds anything else, and a missing record' {
        $folder = New-EnginePackage 'sign-extra'
        Set-Content -LiteralPath (Join-Path $folder 'engine\ExchangeLogReport.Engine.pdb') -Value 'x'
        { Invoke-EngineSigning -Package $folder -ExpectedSha256 $script:Sha256 -Certificate $script:Certificate -TimestampServer '' } | Should -Throw '*and nothing else*'
        Remove-Item -LiteralPath (Join-Path $folder 'engine\ExchangeLogReport.Engine.pdb')
        Remove-Item -LiteralPath (Join-Path $folder $engineRecord)
        { Invoke-EngineSigning -Package $folder -ExpectedSha256 $script:Sha256 -Certificate $script:Certificate -TimestampServer '' } | Should -Throw
    }

    It 'uses the certificate in its last step: every check precedes the call that signs, and nothing but the thumbprint of the certificate is read before it' {
        $function = [Management.Automation.Language.Parser]::ParseInput((Get-FunctionText $script:Builder 'Invoke-EngineSigning'), [ref]$null, [ref]$null)
        $calls = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))
        $sign = @($calls | Where-Object { $_.GetCommandName() -ceq 'Set-AuthenticodeSignature' })
        $sign.Count | Should -Be 1
        foreach ($name in 'Get-EngineFiles', 'Assert-EngineDescribedByRecord') {
            @($calls | Where-Object { $_.GetCommandName() -ceq $name } | Select-Object -First 1).Extent.StartOffset | Should -BeLessThan $sign[0].Extent.StartOffset
        }
        $text = $function.Extent.Text
        $hashCheck = $text.IndexOf('-cne $ExpectedSha256.ToUpperInvariant()', [StringComparison]::Ordinal)
        $signCall = $text.IndexOf('Set-AuthenticodeSignature', [StringComparison]::Ordinal)
        $hashCheck | Should -BeGreaterThan 0
        $hashCheck | Should -BeLessThan $signCall
        $text.IndexOf('is not the owner certificate', [StringComparison]::Ordinal) | Should -BeLessThan $signCall
        $members = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.MemberExpressionAst] -and $n.Expression.Extent.Text -ceq '$Certificate' }, $true) | ForEach-Object { $_.Member.Extent.Text })
        $members | Should -Be @('Thumbprint', 'Thumbprint')
        # The one other mention before the call that signs is the entry of the argument table that the call receives.
        $early = @($function.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.UserPath -ceq 'Certificate' -and $n.Extent.StartOffset -lt $sign[0].Extent.StartOffset }, $true) |
            Where-Object { $_.Parent -isnot [Management.Automation.Language.MemberExpressionAst] -and $_.Parent -isnot [Management.Automation.Language.ParameterAst] })
        $early.Count | Should -Be 1
        $early[0].Parent.Parent.Parent -is [Management.Automation.Language.HashtableAst] | Should -BeTrue
    }

    It 'takes the certificate, the file, the printed hash and the timestamp server as the parameters of one phase, the timestamp server being optional, and signs nothing in the other phases' {
        $ast = [Management.Automation.Language.Parser]::ParseFile($script:Builder, [ref]$null, [ref]$null)
        $parameters = @($ast.ParamBlock.Parameters | Where-Object { @($_.Attributes | Where-Object { $_.TypeName.Name -ceq 'Parameter' -and $_.Extent.Text -match "ParameterSetName = 'SignEngine'" }).Count })
        @($parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) | Should -Be @('SignEngine', 'EngineSha256', 'TimestampServer', 'Certificate')
        foreach ($parameter in $parameters) {
            if ($parameter.Name.VariablePath.UserPath -ceq 'TimestampServer') { $parameter.Extent.Text | Should -Not -Match 'Mandatory'; $parameter.Extent.Text | Should -Match 'ValidatePattern' }
            else { $parameter.Extent.Text | Should -Match 'Mandatory' }
        }
        $signCalls = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ceq 'Set-AuthenticodeSignature' }, $true))
        $signCalls.Count | Should -Be 1
        $text = [IO.File]::ReadAllText($script:Builder)
        $text | Should -Not -Match 'dotnet|signtool|\.pfx|Cert:\\|Export\(|ExportPkcs|GetRSAPrivateKey|PrivateKey'
    }
}

Describe 'The manifest phase and the engine assembly' -Skip:$script:SkipEngineBuild {
    It 'accepts the assembly that was signed, once the compiler and the references of its record are the ones of the folder' {
        $folder = New-EnginePackage 'manifest-ok' -Signed
        { Assert-EngineDescribedByRecord (Get-EngineFiles $folder) $folder -Signed } | Should -Not -Throw
    }

    It 'refuses an assembly that is not signed, and a signature on an assembly that was expected unsigned' {
        $unsigned = New-EnginePackage 'manifest-unsigned'
        { Assert-EngineDescribedByRecord (Get-EngineFiles $unsigned) $unsigned -Signed } | Should -Throw '*is not signed*'
        $signed = New-EnginePackage 'manifest-signed' -Signed
        { Assert-EngineDescribedByRecord (Get-EngineFiles $signed) $signed } | Should -Throw '*already signed*'
    }

    It 'refuses a signed assembly whose code is not the code of its record: a byte changed, and an assembly of other sources signed in its place' {
        $changed = [byte[]]$script:SignedImage.Clone()
        $changed[2048] = $changed[2048] -bxor 1
        $folder = New-EnginePackage 'manifest-changed' -Image $changed
        { Assert-EngineDescribedByRecord (Get-EngineFiles $folder) $folder -Signed } | Should -Throw '*not the assembly that its record describes*'
        $otherSource = Join-Path $TestDrive 'other-source'
        Copy-Item -LiteralPath $script:Base -Destination $otherSource -Recurse
        [IO.File]::AppendAllText((Join-Path $otherSource 'src\Engine.Text.cs'), "`r`nnamespace ExchangeLogReport { public static class OtherSource { public static int Marker() { return 7; } } }`r`n")
        $otherOut = Join-Path $TestDrive 'other-out'
        $built = & $script:Pwsh -NoLogo -NoProfile -Command "& '$($script:Tool)' -PackageRoot '$otherSource' -OutputFolder '$otherOut' | Out-Null" 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($built -join ' ')
        $signedOther = Get-SignedImage $script:Certificate ([IO.File]::ReadAllBytes((Join-Path $otherOut 'ExchangeLogReport.Engine.dll')))
        $folder = New-EnginePackage 'manifest-swapped' -Image $signedOther
        { Assert-EngineDescribedByRecord (Get-EngineFiles $folder) $folder -Signed } | Should -Throw '*not the assembly that its record describes*'
    }

    It 'refuses a stale assembly: a source changed, added or removed after the build' {
        $changed = New-EnginePackage 'stale-changed' -Signed
        [IO.File]::AppendAllText((Join-Path $changed 'src\Storage.Cli.cs'), "`r`n// changed`r`n")
        { Assert-EngineDescribedByRecord (Get-EngineFiles $changed) $changed -Signed } | Should -Throw '*not built from the sources*'
        $added = New-EnginePackage 'stale-added' -Signed
        Set-Content -LiteralPath (Join-Path $added 'src\Engine.Added.cs') -Value 'namespace A { }'
        { Assert-EngineDescribedByRecord (Get-EngineFiles $added) $added -Signed } | Should -Throw '*not built from the sources*set of sources differs*'
        $removed = New-EnginePackage 'stale-removed' -Signed
        Remove-Item -LiteralPath (Join-Path $removed 'src\Engine.Text.cs')
        { Assert-EngineDescribedByRecord (Get-EngineFiles $removed) $removed -Signed } | Should -Throw '*not built from the sources*'
    }

    It 'refuses a record of another version, of another assembly name, and one that names another PowerShell archive' {
        $cases = @(
            @{ Change = { param($r) $r.version = '0.0.1' }; Expected = '*record of version 0.0.1*' }
            @{ Change = { param($r) $r.assemblyName = 'Other.Engine' }; Expected = '*describes the assembly Other.Engine*' }
            @{ Change = { param($r) $r.runtime.powerShellArchiveSha256 = ('0' * 64) }; Expected = '*does not name the PowerShell archive that product.json pins*' }
            @{ Change = { param($r) $r.runtime.powerShellVersion = '7.0.0' }; Expected = '*does not name the PowerShell archive that product.json pins*' }
        )
        foreach ($case in $cases) {
            $folder = New-EnginePackage ('record-' + [guid]::NewGuid().ToString('N')) -Signed
            Set-Record $folder $case.Change
            { Assert-EngineDescribedByRecord (Get-EngineFiles $folder) $folder -Signed } | Should -Throw $case.Expected
        }
    }

    It 'refuses an assembly built by another compiler or against other reference assemblies than the PowerShell of the folder' {
        $compiler = New-EnginePackage 'compiler' -Signed
        [IO.File]::AppendAllBytes((Join-Path $compiler 'powershell\Microsoft.CodeAnalysis.CSharp.dll'), [byte[]](0))
        { Assert-EngineDescribedByRecord (Get-EngineFiles $compiler) $compiler -Signed } | Should -Throw '*another compiler or other reference assemblies*Microsoft.CodeAnalysis.CSharp.dll*'
        $reference = New-EnginePackage 'reference' -Signed
        [IO.File]::AppendAllBytes((Join-Path $reference 'powershell\ref\System.Runtime.dll'), [byte[]](0))
        { Assert-EngineDescribedByRecord (Get-EngineFiles $reference) $reference -Signed } | Should -Throw '*another compiler or other reference assemblies*System.Runtime.dll*'
        $library = New-EnginePackage 'library' -Signed
        [IO.File]::AppendAllBytes((Join-Path $library 'lib\sqlite\SQLitePCLRaw.core.dll'), [byte[]](0))
        { Assert-EngineDescribedByRecord (Get-EngineFiles $library) $library -Signed } | Should -Throw '*not built from the sources and the libraries*'
    }

    It 'refuses an image whose certificate table is not alone at the end of the file' {
        $appended = New-EnginePackage 'appended' -Image ([byte[]]($script:SignedImage + [byte[]](1, 2, 3, 4, 5, 6, 7, 8)))
        { Get-EngineFiles $appended } | Should -Throw '*certificate table is not alone at the end*'
    }

    It 'asks the builder for the same twelve signatures that the verifier and the release checks name' {
        $builder = [IO.File]::ReadAllText($script:Builder)
        $scripts = @([regex]::Match($builder, '\$signedScripts = @\(([^)]*)\)').Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ })
        $scripts.Count | Should -Be 10
        $builder | Should -Match "\`$signedLibrary = 'engine\\ExchangeLogReport\.Engine\.dll'"
        $verifier = [IO.File]::ReadAllText((Join-Path $script:Package 'src\Test-PackageIntegrity.ps1'))
        $listed = @([regex]::Match($verifier, '(?s)\$signed = @\((.*?)\r?\n\)').Groups[1].Value -split '\r?\n' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ })
        $listed | Should -Be $scripts
        $verifier | Should -Match "\`$signedLibrary = 'engine\\ExchangeLogReport\.Engine\.dll'"
        $builder | Should -Match 'twelve owner signatures'
        $checks = [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.github\security\release-checks.md'))
        $checks | Should -Match 'twelve signatures'
        $position = -1
        foreach ($name in $scripts + 'engine\ExchangeLogReport.Engine.dll' + 'PackageIntegrity.psd1') {
            $next = $checks.IndexOf($name, $position + 1, [StringComparison]::Ordinal)
            $next | Should -BeGreaterThan $position -Because "the checklist names $name after the previous file"
            $position = $next
        }
    }
}

Describe 'The owner signature that the builder requires' -Skip:$script:SkipEngineBuild {
    It 'accepts a valid, timestamped signature of the pinned certificate, and nothing else' {
        $cases = @(
            @{ Status = 'Valid'; Signer = $signer; Timestamp = $true; Accepted = $true }
            @{ Status = 'UnknownError'; Signer = $signer; Timestamp = $true; Accepted = $false }
            @{ Status = 'HashMismatch'; Signer = $signer; Timestamp = $true; Accepted = $false }
            @{ Status = 'NotSigned'; Signer = $null; Timestamp = $false; Accepted = $false }
            @{ Status = 'Valid'; Signer = 'ABCDEF'; Timestamp = $true; Accepted = $false }
            @{ Status = 'Valid'; Signer = $signer; Timestamp = $false; Accepted = $false }
        )
        foreach ($case in $cases) {
            $script:Fake = [pscustomobject]@{
                Status = $case.Status
                SignerCertificate = $(if ($case.Signer) { [pscustomobject]@{ Thumbprint = $case.Signer } })
                TimeStamperCertificate = $(if ($case.Timestamp) { [pscustomobject]@{ Subject = 'timestamp' } })
            }
            function Get-AuthenticodeSignature { param($LiteralPath) $script:Fake }
            if ($case.Accepted) { { Assert-OwnerSigned 'x.dll' } | Should -Not -Throw -Because ($case | ConvertTo-Json -Compress) }
            else { { Assert-OwnerSigned 'x.dll' } | Should -Throw '*Not signed with the trusted, timestamped owner certificate*' -Because ($case | ConvertTo-Json -Compress) }
        }
    }
    It 'accepts a signature without a timestamp only when it is asked to, and still requires a valid signature of the pinned certificate' {
        $cases = @(
            @{ Status = 'Valid'; Signer = $signer; Timestamp = $false; Accepted = $true }
            @{ Status = 'Valid'; Signer = $signer; Timestamp = $true; Accepted = $true }
            @{ Status = 'HashMismatch'; Signer = $signer; Timestamp = $false; Accepted = $false }
            @{ Status = 'NotSigned'; Signer = $null; Timestamp = $false; Accepted = $false }
            @{ Status = 'Valid'; Signer = 'ABCDEF'; Timestamp = $false; Accepted = $false }
        )
        foreach ($case in $cases) {
            $script:Fake = [pscustomobject]@{
                Status = $case.Status
                SignerCertificate = $(if ($case.Signer) { [pscustomobject]@{ Thumbprint = $case.Signer } })
                TimeStamperCertificate = $(if ($case.Timestamp) { [pscustomobject]@{ Subject = 'timestamp' } })
            }
            function Get-AuthenticodeSignature { param($LiteralPath) $script:Fake }
            if ($case.Accepted) { { Assert-OwnerSigned 'x.dll' -WithoutTimestamp } | Should -Not -Throw -Because ($case | ConvertTo-Json -Compress) }
            else { { Assert-OwnerSigned 'x.dll' -WithoutTimestamp } | Should -Throw '*Not signed with the trusted, timestamped owner certificate*' -Because ($case | ConvertTo-Json -Compress) }
        }
    }
}

Describe 'The engine record against the committed manifest' -Skip:$script:SkipEngineBuild {
    BeforeAll {
        $script:Built1 = [pscustomobject]@{ RecordSha256 = ('AB' * 32) }
        $record = Join-Path $TestDrive 'committed-record.json'
        [IO.File]::WriteAllText($record, $script:RecordText, [Text.UTF8Encoding]::new($false))
        $script:RecordFile = $record
        function Write-CommittedManifest([string]$Name, [string[]]$Extra = @(), [switch]$SourcesOfTheRecord, [string]$RecordHash = ('AB' * 32)) {
            $lines = [Collections.Generic.List[string]]::new()
            $lines.Add('@{'); $lines.Add('    Files = @(')
            if ($SourcesOfTheRecord) {
                foreach ($entry in ($script:RecordText | ConvertFrom-Json).sources) { $lines.Add("        @{ Path = 'src\$($entry.path.Substring(4))'; Sha256 = '$($entry.sha256)' }") }
                $lines.Add("        @{ Path = 'engine\ExchangeLogReport.Engine.json'; Sha256 = '$RecordHash' }")
            }
            foreach ($line in $Extra) { $lines.Add($line) }
            $lines.Add('    )'); $lines.Add('}')
            $path = Join-Path $TestDrive "$Name.psd1"
            [IO.File]::WriteAllText($path, ($lines -join "`r`n"))
            $path
        }
    }
    It 'says nothing when there is no committed manifest, when it does not list the record, and when it describes other sources' {
        (Test-EngineAgainstCommittedManifest (Join-Path $TestDrive 'missing.psd1') $script:RecordFile $script:Built1) | Should -BeLike 'NotApplicable*no committed manifest*'
        $without = Write-CommittedManifest 'without' -Extra @("        @{ Path = 'README.md'; Sha256 = '$('00' * 32)' }")
        (Test-EngineAgainstCommittedManifest $without $script:RecordFile $script:Built1) | Should -BeLike 'NotApplicable*does not list the engine record*'
        $other = Write-CommittedManifest 'other' -Extra @("        @{ Path = 'engine\ExchangeLogReport.Engine.json'; Sha256 = '$('11' * 32)' }", "        @{ Path = 'src\Engine.Text.cs'; Sha256 = '$('22' * 32)' }")
        (Test-EngineAgainstCommittedManifest $other $script:RecordFile $script:Built1) | Should -BeLike 'NotApplicable*other sources*'
    }
    It 'requires this build to give the record that the manifest lists for the same sources, and accepts it when it does' {
        $same = Write-CommittedManifest 'same' -SourcesOfTheRecord
        (Test-EngineAgainstCommittedManifest $same $script:RecordFile $script:Built1) | Should -BeExactly 'Matches the committed manifest'
        $differs = Write-CommittedManifest 'differs' -SourcesOfTheRecord -RecordHash ('CD' * 32)
        { Test-EngineAgainstCommittedManifest $differs $script:RecordFile $script:Built1 } | Should -Throw '*another engine record than the committed manifest lists*'
    }
}

Describe 'Two seals of the same release' -Skip:$script:SkipEngineBuild {
    BeforeAll {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $script:Comparer = Join-Path $script:RepoRoot '.github\scripts\Compare-ReleaseZips.ps1'
        function New-Zip([string]$Name, [hashtable]$Entries) {
            $path = Join-Path $TestDrive "$Name.zip"
            $archive = [IO.Compression.ZipFile]::Open($path, 'Create')
            try {
                foreach ($entryName in $Entries.Keys) {
                    $entry = $archive.CreateEntry($entryName)
                    $stream = $entry.Open()
                    try { $stream.Write([byte[]]$Entries[$entryName], 0, ([byte[]]$Entries[$entryName]).Length) } finally { $stream.Dispose() }
                }
            } finally { $archive.Dispose() }
            $path
        }
        $script:ReSigned = Get-SignedImage $script:OtherCertificate
        $script:Text = [Text.Encoding]::UTF8.GetBytes('same text')
    }
    It 'sees the engine assembly signed twice as the same payload, and names it' {
        $first = New-Zip 'seal-1' @{ 'p/engine/ExchangeLogReport.Engine.dll' = $script:SignedImage; 'p/README.md' = $script:Text }
        $second = New-Zip 'seal-2' @{ 'p/engine/ExchangeLogReport.Engine.dll' = $script:ReSigned; 'p/README.md' = $script:Text }
        $script:SignedImage | Should -Not -Be $script:ReSigned
        $result = & $script:Comparer -ReferenceZip $first -DifferenceZip $second
        $result.Verdict | Should -BeExactly 'EquivalentPayload'
        @($result.SignatureOnlyEntries) | Should -Be @('p/engine/ExchangeLogReport.Engine.dll')
        @($result.DifferentEntries).Count | Should -Be 0
    }
    It 'sees an assembly that differs outside its signature, an unsigned one, and one with data after its signature as different' {
        $changed = [byte[]]$script:ReSigned.Clone()
        $changed[2048] = $changed[2048] -bxor 1
        $first = New-Zip 'diff-1' @{ 'p/engine/ExchangeLogReport.Engine.dll' = $script:SignedImage }
        foreach ($case in @(@{ Name = 'code'; Image = $changed }, @{ Name = 'unsigned'; Image = $script:Image }, @{ Name = 'appended'; Image = [byte[]]($script:ReSigned + [byte[]](1, 2, 3, 4, 5, 6, 7, 8)) })) {
            $other = New-Zip ('diff-' + $case.Name) @{ 'p/engine/ExchangeLogReport.Engine.dll' = $case.Image }
            $result = & $script:Comparer -ReferenceZip $first -DifferenceZip $other
            $result.Verdict | Should -BeExactly 'Different' -Because $case.Name
            @($result.DifferentEntries) | Should -Be @('p/engine/ExchangeLogReport.Engine.dll') -Because $case.Name
        }
    }
}

Describe 'The engine assembly is never committed' -Skip:$script:SkipEngineBuild {
    It 'is ignored where a build could put it, and no tracked file is an engine assembly or a record' {
        $ignore = [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.gitignore')) -split '\r?\n'
        $ignore | Should -Contain 'package/engine/'
        $ignore | Should -Contain 'artifacts/'
        $git = Get-Command git -CommandType Application -ErrorAction Ignore
        if (-not $git -or -not (Test-Path -LiteralPath (Join-Path $script:RepoRoot '.git'))) { Set-ItResult -Skipped -Because 'this folder is not a git working tree'; return }
        $tracked = @(& git -C $script:RepoRoot ls-files)
        @($tracked | Where-Object { $_ -match '(^|/)ExchangeLogReport\.Engine\.(dll|json)$' -or $_ -like 'package/engine/*' }).Count | Should -Be 0
        @($tracked | Where-Object { $_ -match '\.dll$' -and $_ -notlike 'package/lib/sqlite/*' }).Count | Should -Be 0
        & git -C $script:RepoRoot check-ignore -q 'package/engine/ExchangeLogReport.Engine.dll'
        $LASTEXITCODE | Should -Be 0
    }
}

Describe 'The build phase of the builder' -Skip:$script:SkipEngineBuild {
    BeforeAll { $script:BuilderText = [IO.File]::ReadAllText($script:Builder) }
    It 'builds the assembly with the PowerShell that it extracted, from the built folder, into folders outside the package, and places it in a signed build only' {
        $script:BuilderText | Should -Match 'Invoke-EngineBuild -PowerShellExe \$powerShellExe -PackageRoot \$destination -OutputFolder \$engineStaging\[0\]'
        $script:BuilderText | Should -Match '\$engineStaging = @\("\$destination\.engine-1", "\$destination\.engine-2"\)'
        $script:BuilderText | Should -Match "(?s)if \(\`$Unsigned\) \{.*?Invoke-EngineBuild -PowerShellExe \`$powerShellExe -PackageRoot \`$source -OutputFolder \`$engineStaging\[1\].*?InPackage = \`$false.*?\} else \{.*?Move-Item -LiteralPath \`$first\.Dll"
        $script:BuilderText | Should -Match "Build-Engine\.ps1'\) -PackageRoot \`$PackageRoot -OutputFolder \`$OutputFolder -PowerShellArchive \`$Archive"
        $script:BuilderText | Should -Match "package\\engine exists in the source tree"
    }
    It 'prints the SHA-256 before signing and the two commands that follow, and requires the engine files of a signed build' {
        $script:BuilderText | Should -Match 'SHA-256 before signing: \$\(\$engineResult\.Sha256\)'
        $script:BuilderText | Should -Match '-SignEngine `"\$destination`" -EngineSha256 \$\(\$engineResult\.Sha256\)'
        $script:BuilderText | Should -Not -Match 'Build-Standalone\.ps1 -SignEngine [^\r\n]*<timestamp server URL>'
        $script:BuilderText | Should -Match 'The signature has no timestamp yet: add an RFC 3161 timestamp to it before -Manifest'
        $script:BuilderText | Should -Match 'foreach \(\$required in @\(\$signedLibrary, \$engineRecord\)\)'
    }
    It 'checks the engine in the manifest phase before it writes the manifest' {
        $phase = $script:BuilderText.Substring($script:BuilderText.IndexOf("if (`$PSCmdlet.ParameterSetName -eq 'Manifest') {", [StringComparison]::Ordinal))
        $write = $phase.IndexOf('Write-Manifest $Manifest', [StringComparison]::Ordinal)
        $phase.IndexOf('Assert-OwnerSigned $engine.Path', [StringComparison]::Ordinal) | Should -BeLessThan $write
        $phase.IndexOf('Assert-EngineDescribedByRecord $engine $Manifest -Signed', [StringComparison]::Ordinal) | Should -BeLessThan $write
    }
}
