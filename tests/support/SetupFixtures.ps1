#Requires -Version 7.4
<#
    Helpers of the tests of the setup console: a package folder with its configuration file, the code of an error, and a child process that runs a save and stops where it is told to.
#>

# A package folder (a root with config\ in it) holding a configuration file made of text or bytes; the delivered file when neither is given.
function New-SetupFolder {
    param([Parameter(Mandatory)][string]$Base, [Parameter(Mandatory)][string]$Package, [string]$Text, [byte[]]$Bytes, [string]$Name = 'ExchangeLogReport.config.psd1')
    $root = Join-Path $Base ('pkg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $config = Join-Path $root 'config'
    [void][IO.Directory]::CreateDirectory($config)
    $path = Join-Path $config $Name
    if ($PSBoundParameters.ContainsKey('Bytes')) { [IO.File]::WriteAllBytes($path, $Bytes) }
    elseif ($PSBoundParameters.ContainsKey('Text')) { [IO.File]::WriteAllText($path, $Text, [Text.UTF8Encoding]::new($false)) }
    else { Copy-Item -LiteralPath (Join-Path $Package 'config\ExchangeLogReport.config.psd1') -Destination $path }
    [pscustomobject]@{ Root = $root; Config = $config; Path = $path }
}

# The code (Data['Code']) of the error that a script block throws, or $null when it throws none.
function Get-SetupErrorCode {
    param([Parameter(Mandatory)][scriptblock]$Script)
    try { & $Script | Out-Null } catch {
        for ($exception = $_.Exception; $null -ne $exception; $exception = $exception.InnerException) {
            if ($exception.Data.Contains('Code')) { return [string]$exception.Data['Code'] }
        }
        return "UNCODED: $($_.Exception.GetType().Name): $($_.Exception.Message)"
    }
    return $null
}

# A child process that opens the configuration, makes the changes and saves them, and kills itself when the save reaches the named step ('' = never).
function Invoke-SetupSave {
    param([Parameter(Mandatory)][string]$Package, [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ChangesCode, [string]$KillAt = '', [string]$Before = '')
    $code = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$Package\ExchangeLogReport.psd1' -Force 3>`$null
. '$Package\src\Setup.Config.ps1'
function Test-SetupSaveAllowed { [pscustomobject]@{ Allowed = `$true; Reasons = @(); Findings = @() } }
$Before
`$script:SetupStepHook = { param(`$Step) if (`$Step -eq '$KillAt') { [Diagnostics.Process]::GetCurrentProcess().Kill() } }
`$snapshot = Open-SetupConfig -Path '$Path'
try { `$result = Save-SetupConfig -Snapshot `$snapshot -Changes ($ChangesCode) -Root '$Root'; 'SAVED=' + `$result.Saved }
catch { 'ERROR=' + `$_.Exception.Data['Code'] }
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $output = & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -NonInteractive -EncodedCommand $encoded 2>&1 | ForEach-Object { "$_" }
    [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = ($output -join "`n") }
}
