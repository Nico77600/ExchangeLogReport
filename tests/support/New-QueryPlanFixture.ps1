#Requires -Version 7.4
<#
.SYNOPSIS
    Builds the database that the query-plan tests and the plan golden are recorded on: synthetic logs of three servers collected into a new store, then a full ANALYZE.

.DESCRIPTION
    The content of the logs depends on the weekday and the hour of each log hour and on nothing else, so the end of the window is the most recent Monday at
    12:00 UTC at least three days ago: the rows are the same on every run, only their time stamps move by whole weeks. The result holds the path of the
    database and the window, as JSON. The database is new: an existing path is refused.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Work,
    [datetime]$Now = [datetime]::UtcNow
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
[Threading.Thread]::CurrentThread.CurrentCulture = $inv
[Threading.Thread]::CurrentThread.CurrentUICulture = $inv

$Root = [IO.Path]::GetFullPath($Root)
$Work = [IO.Path]::GetFullPath($Work)
if (Test-Path -LiteralPath $Work) { throw "Use a new work folder: $Work" }
[void][IO.Directory]::CreateDirectory($Work)

$end = $Now.ToUniversalTime().Date.AddDays(-3).AddHours(12)
while ($end.DayOfWeek -ne [DayOfWeek]::Monday) { $end = $end.AddDays(-1) }
$end = [datetime]::SpecifyKind($end, [DateTimeKind]::Utc)
$days = 2
$servers = 'PLAN01', 'PLAN02', 'PLAN03'

$logs = Join-Path $Work 'logs'
& (Join-Path $PSScriptRoot 'New-ExlSyntheticLogs.ps1') -Path $logs -Server $servers -Days $days -Scale 0.1 -Users 40 -Profile Decommission -MultiDevice -TransportLogs -End $end | Out-Null

$quote = { param([string]$Value) "'" + $Value.Replace("'", "''") + "'" }
$entries = foreach ($server in $servers) {
    "@{ Name = '$server'; Role = 'Mailbox'; ExchangePath = $(& $quote (Join-Path $logs "$server\Exchange")); IisLogPath = $(& $quote (Join-Path $logs "$server\inetpub\logs\LogFiles")) }"
}
$database = Join-Path $Work 'plans.sqlite'
$defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $Root 'config\ExchangeLogReport.config.psd1')
$noise = foreach ($entry in $defaults.Noise.GetEnumerator() | Sort-Object Key) {
    "$($entry.Key) = @($((@($entry.Value | ForEach-Object { & $quote ([string]$_) })) -join ','))"
}
$config = Join-Path $Work 'plans.config.psd1'
[IO.File]::WriteAllText($config, @"
@{
    Servers = @($($entries -join ','))
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0 }
    Storage = @{ DatabasePath = $(& $quote $database) }
    Report = @{ OutputPath = $(& $quote (Join-Path $Work 'reports')); Formats = @('Csv') }
    Logging = @{ Path = $(& $quote (Join-Path $Work 'logging')) }
    Mail = @{ Enabled = `$false }
}
"@, [Text.UTF8Encoding]::new($false))

Import-Module (Join-Path $Root 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $Root 3>$null
$settings = Import-ExlConfiguration -Path $config -Root $Root
$store = Open-ExlStore -Settings $settings
try {
    $runId = $store.StartRun('Collect', 'PLAN', 'PLAN', '3.3.1')
    $collection = Invoke-ExlCollection -Store $store -Settings $settings -RunId $runId
    if ($collection.Errors -or $collection.Unreachable.Count) { throw 'The synthetic collection did not complete.' }
    $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
    $store.Exec('ANALYZE;')
} finally { $store.Dispose() }

[pscustomobject]@{
    Database = $database
    From = [DateTimeOffset]::new($end.AddDays(-$days)).ToUnixTimeMilliseconds()
    To = [DateTimeOffset]::new($end).ToUnixTimeMilliseconds()
    End = $end.ToString('o', $inv)
} | ConvertTo-Json -Compress
