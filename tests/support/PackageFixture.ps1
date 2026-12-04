#Requires -Version 7.4
<#
    A copy of a package whose Authenticode checks are replaced by a recording stub, with a manifest written by the package builder, to run the real entry
    script, the real module and the real verifier of a start without the owner's signature. Everything but the signature check is the delivered code.

    What the stub changes, in the copy only:
    - the verifier (src\Test-PackageIntegrity.ps1): Assert-OwnerSignature accepts every file and records it;
    - the module and both entry scripts: Get-AuthenticodeSignature is a function that answers a valid, time-stamped signature of the pinned owner and records the file;
    - the verifier: a hook that runs the text of $env:EXL_TEST_AFTER_VERIFY right after the verification is complete and before its result is returned, to
      change a file at the instant between the check and the use.
    The record is the file named by $env:EXL_TEST_COUNTER: one line per signature check ("signature|<file>").
#>
function Add-EngineFilePlaceholder {
    <# The engine assembly and its record as the verifier needs them to exist: the same bytes every time, so that the hashes of a manifest written earlier still match. #>
    param([Parameter(Mandatory)][string]$Package)
    $engine = Join-Path $Package 'engine'
    [void][IO.Directory]::CreateDirectory($engine)
    [IO.File]::WriteAllBytes((Join-Path $engine 'ExchangeLogReport.Engine.dll'), [byte[]](77, 90, 1, 2, 3, 4, 5, 6))
    [IO.File]::WriteAllText((Join-Path $engine 'ExchangeLogReport.Engine.json'), "{}`n")
}
function New-StubbedPackage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoRoot, [Parameter(Mandatory)][string]$Destination, [string]$PackageFolder = 'package', [string]$ProductRoot = $RepoRoot)
    $signer = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'
    $product = Get-Content -LiteralPath (Join-Path $ProductRoot 'product.json') -Raw | ConvertFrom-Json
    $binaryFolders = @('powershell', 'sqlite-tools')
    $builder = Join-Path $RepoRoot 'tools\Build-Standalone.ps1'
    $ast = [Management.Automation.Language.Parser]::ParseFile($builder, [ref]$null, [ref]$null)
    foreach ($name in 'Get-RelativeFile', 'Write-Manifest') {
        $function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name }, $true)
        if ($null -eq $function) { throw "The builder function $name is missing." }
        . ([scriptblock]::Create($function.Extent.Text))
    }
    $source = Join-Path $RepoRoot $PackageFolder
    [void][IO.Directory]::CreateDirectory($Destination)
    foreach ($item in Get-ChildItem -LiteralPath $source -Force | Where-Object { $_.Name -cne 'bin' }) { Copy-Item -LiteralPath $item.FullName -Destination $Destination -Recurse }
    foreach ($folder in 'bin', 'data', 'logs', 'reports', 'powershell', 'sqlite-tools') {
        Remove-Item -LiteralPath (Join-Path $Destination $folder) -Recurse -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath (Join-Path $Destination 'PackageIntegrity.psd1') -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $Destination 'docs\images') -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem -LiteralPath (Join-Path $Destination 'docs') -Filter '*.md' -ErrorAction SilentlyContinue | Remove-Item
    foreach ($name in 'CHANGELOG.md', 'LICENSE', 'SECURITY.md', 'product.json') { Copy-Item -LiteralPath (Join-Path $ProductRoot $name) -Destination $Destination }
    [void][IO.Directory]::CreateDirectory((Join-Path $Destination 'sqlite-tools'))
    Set-Content -LiteralPath (Join-Path $Destination 'sqlite-tools\NOTICE.txt') -Value 'synthetic sqlite-tools\NOTICE.txt'
    [void][IO.Directory]::CreateDirectory((Join-Path $Destination 'powershell'))
    Copy-Item -LiteralPath (Join-Path $PSHOME 'pwsh.exe') -Destination (Join-Path $Destination 'powershell\pwsh.exe')
    Copy-Item -LiteralPath (Join-Path $ProductRoot 'lib\sqlite-tools\sqlite3.exe') -Destination (Join-Path $Destination 'sqlite-tools\sqlite3.exe')

    $record = '[IO.File]::AppendAllText($env:EXL_TEST_COUNTER, "signature|" + [IO.Path]::GetFileName($LeafPath) + "`n")'
    $verifier = Join-Path $Destination 'src\Test-PackageIntegrity.ps1'
    $text = [IO.File]::ReadAllText($verifier)
    $stubbed = [regex]::Replace($text, '(?s)function Assert-OwnerSignature\(\[string\]\$Path\) \{.*?\r?\n\}\r?\n', { "function Assert-OwnerSignature([string]`$Path) { if (`$env:EXL_TEST_COUNTER) { $($record.Replace('$LeafPath', '$Path')) } }`r`n" })
    if ($stubbed -ceq $text) { throw 'The owner-signature check was not found in the verifier.' }
    $hook = "if (`$env:EXL_TEST_AFTER_VERIFY) { & ([scriptblock]::Create(`$env:EXL_TEST_AFTER_VERIFY)) }`r`n"
    $anchor = [regex]::Match($stubbed, "(?m)^\[pscustomobject\]@\{\r?\n    Name              = 'ExchangeLogReport'")
    if (-not $anchor.Success) { throw 'The result of the verifier was not found.' }
    $stubbed = $stubbed.Insert($anchor.Index, $hook)
    [IO.File]::WriteAllText($verifier, $stubbed, [Text.UTF8Encoding]::new($false))

    $function = @"
function Get-ExlTestSignature {
    param(`$LiteralPath, `$ErrorAction)
    if (`$env:EXL_TEST_COUNTER) { $($record.Replace('$LeafPath', '$LiteralPath')) }
    [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Thumbprint = '$signer' }; TimeStamperCertificate = [pscustomobject]@{ Subject = 'test' } }
}

"@
    foreach ($relative in 'ExchangeLogReport.psm1', 'Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'Start-Setup.ps1') {
        $path = Join-Path $Destination $relative
        $text = [IO.File]::ReadAllText($path)
        $replaced = $text.Replace('Microsoft.PowerShell.Security\Get-AuthenticodeSignature', 'Get-ExlTestSignature')
        $at = $replaced.IndexOf('function Get-OwnerSignatureVerdict {', [StringComparison]::Ordinal)
        if ($replaced -ceq $text -or $at -lt 0) { throw "The signature check was not found in $relative." }
        [IO.File]::WriteAllText($path, $replaced.Insert($at, $function.Replace("`r`n", "`n").Replace("`n", "`r`n")), [Text.UTF8Encoding]::new($false))
    }
    # The manifest lists the engine assembly and its record, which the repository never holds: they exist while the manifest is written and are gone after it,
    # as in a source tree that carries the committed manifest.
    Add-EngineFilePlaceholder -Package $Destination
    [void](Write-Manifest $Destination)
    Remove-Item -LiteralPath (Join-Path $Destination 'engine') -Recurse -Force
    $Destination
}
