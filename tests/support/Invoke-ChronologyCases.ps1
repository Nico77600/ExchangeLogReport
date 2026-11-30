#Requires -Version 7.4
# Runs chronology cases through the engine of a package folder and writes one line per case: the case id, a tab, the collected servers of the case as JSON, a tab, and what the engine writes for the chronology
# (the JSON of the chronology of the build that composes it, the compact data of the build that does not; "null" when none). Cases are the seeded ones of
# tests\support\ChronologyHarness.cs, or the lines of a file of cases (-CasesFile).
param([Parameter(Mandatory)][string]$PackageRoot, [Parameter(Mandatory)][string]$OutFile, [ulong]$Seed = 1, [int]$First = 0, [int]$Count = 1000, [string]$CasesFile)
$ErrorActionPreference = 'Stop'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
Import-Module (Join-Path $PackageRoot 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $PackageRoot
if (-not ('ChronologyHarness' -as [type])) { Add-Type -LiteralPath (Join-Path $PSScriptRoot 'ChronologyHarness.cs') -IgnoreWarnings -WarningAction SilentlyContinue }
$assembly = [ExchangeLogReport.ReportBuilder].Assembly
$reasons = [IO.File]::ReadAllText((Join-Path $PackageRoot 'templates\Report.reasons.json'))
$zone = [TimeZoneInfo]::FindSystemTimeZoneById('Romance Standard Time')
$harness = [ChronologyHarness]::new($assembly, $reasons, $zone)
$writer = [IO.StreamWriter]::new($OutFile, $false, [Text.UTF8Encoding]::new($false))
try {
    $lines = if ($CasesFile) { [IO.File]::ReadLines($CasesFile) } else { for ($n = $First; $n -lt $First + $Count; $n++) { [ChronologyCases]::Make($Seed, $n) } }
    foreach ($line in $lines) {
        $id = $line.Substring(7, $line.IndexOf('","events"') - 7)
        $out = try { $harness.Run($line) } catch { 'ERROR ' + $_.Exception.Message.Replace("`n", ' ') }
        $collected = $line.Substring($line.IndexOf('"collected":') + 12); $collected = $collected.Substring(0, $collected.IndexOf(']') + 1)
        $writer.WriteLine($id + "`t" + $collected + "`t" + $(if ($null -eq $out) { 'null' } else { $out }))
    }
} finally { $writer.Dispose() }
