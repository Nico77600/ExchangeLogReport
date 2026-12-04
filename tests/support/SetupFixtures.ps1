#Requires -Version 7.4
<#
    Helpers of the tests of the setup console: a package folder with its configuration file, the code of an error, a text patch seen as the part of the file that
    changed, and a child process that runs a save and stops where it is told to.
#>

function Get-DeliveredConfigText {
    param([Parameter(Mandatory)][string]$Package)
    [IO.File]::ReadAllText((Join-Path $Package 'config\ExchangeLogReport.config.psd1'))
}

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

# What is new in a text, seen from the old one: the text of the old file with every run that was replaced, and what replaced it. A patch that only replaces
# values and adds lines is one in which the shared start and the shared end of both texts make up all but the places that changed.
function Get-TextChange {
    param([Parameter(Mandatory)][string]$Old, [Parameter(Mandatory)][string]$New)
    $start = 0
    $limit = [Math]::Min($Old.Length, $New.Length)
    while ($start -lt $limit -and $Old[$start] -ceq $New[$start]) { $start++ }
    $endOld = $Old.Length; $endNew = $New.Length
    while ($endOld -gt $start -and $endNew -gt $start -and $Old[$endOld - 1] -ceq $New[$endNew - 1]) { $endOld--; $endNew-- }
    [pscustomobject]@{ Start = $start; Removed = $Old.Substring($start, $endOld - $start); Added = $New.Substring($start, $endNew - $start) }
}

# The text of a file with the given runs taken out: the old file and the new one must be the same once the runs that changed are gone.
function Remove-TextRun {
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string[]]$Run)
    foreach ($item in $Run) {
        $at = $Text.IndexOf($item, [StringComparison]::Ordinal)
        if ($at -lt 0) { throw "The run is not in the text: $item" }
        $Text = $Text.Remove($at, $item.Length)
    }
    $Text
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
