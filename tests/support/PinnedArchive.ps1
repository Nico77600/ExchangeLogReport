# Where the engine build tests find the pinned PowerShell archive, and what they do when it is not there.
# tools\Build-Engine.ps1 builds with the PowerShell of the archive that product.json pins and reads it from .cache of the repository, where tools\Build-Standalone.ps1
# keeps the archive that it used. A run under the packaged runtime (the standard CI run) has it, so a missing archive there is an error that says so. A developer
# tree that runs the tests with another PowerShell and no archive skips the suites that build the engine, with a warning.
function Get-PinnedArchiveState([Parameter(Mandatory)][string]$RepositoryRoot) {
    $product = Get-Content -LiteralPath (Join-Path $RepositoryRoot 'product.json') -Raw | ConvertFrom-Json
    $path = Join-Path $RepositoryRoot ".cache\PowerShell-$($product.powerShell.version)-win-x64.zip"
    $runtime = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($PSHOME))
    $packaged = (Split-Path $runtime -Leaf) -ceq 'powershell' -and (Test-Path -LiteralPath (Join-Path (Split-Path $runtime -Parent) 'src\Test-PackageIntegrity.ps1') -PathType Leaf)
    $available = Test-Path -LiteralPath $path -PathType Leaf
    [pscustomobject]@{
        Path = $path
        Available = $available
        Packaged = $packaged
        Skip = (-not $available) -and (-not $packaged)
        Message = "The pinned PowerShell archive is not at ${path}: the engine build tests need it. tools\Build-Standalone.ps1 keeps the archive that it used there."
    }
}
