#Requires -Version 7.4
<#
.SYNOPSIS
    Records the query-plan golden (tests\fixtures\QueryPlans\plans.golden.json): the plans of the SQL statements of the engine on the plan fixture.

.DESCRIPTION
    Run it when a plan change is intended, and review the difference of the file. It does not run when the golden is only checked: the test reads the
    SQL text from the golden, so the golden holds the statements as well as the plans.

    The statements are the SQL string literals of the engine assembly (-EngineDll, built by tools\Build-Engine.ps1): every literal that starts with SELECT,
    INSERT, UPDATE, DELETE, WITH or REPLACE is split into its statements with SQLite's own tokenizer, and each statement that SQLite prepares on the fixture
    and whose plan reads a table is kept. Statements built at run time from several pieces are reached through the diagnostics of the engine
    (ServeDiagnostics), which give the plans of the lists, the overview, the SMTP clients, the report datasets and the keyset pages.

    The fixture is built by tests\support\New-QueryPlanFixture.ps1 in a new folder under -Work.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$EngineDll,
    [Parameter(Mandatory)][string]$Work,
    [string]$FixtureJson,
    [string]$Root = (Join-Path (Split-Path $PSScriptRoot -Parent | Split-Path -Parent) 'package'),
    [string]$Output = (Join-Path (Split-Path $PSScriptRoot -Parent) 'fixtures\QueryPlans\plans.golden.json')
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
$Root = [IO.Path]::GetFullPath($Root)
$Work = [IO.Path]::GetFullPath($Work)

$fixtureText = if ($FixtureJson) { $FixtureJson } else { & (Join-Path $PSScriptRoot 'New-QueryPlanFixture.ps1') -Root $Root -Work $Work | Select-Object -Last 1 }
$fixture = $fixtureText | ConvertFrom-Json

Import-Module (Join-Path $Root 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $Root 3>$null
. (Join-Path $PSScriptRoot 'QueryPlans.ps1')

# The SQL literals of the engine assembly.
$bytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($EngineDll))
$peReader = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new($bytes, $false))
$literals = [Collections.Generic.List[string]]::new()
try {
    $metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($peReader)
    $handle = [Reflection.Metadata.Ecma335.MetadataTokens]::UserStringHandle(0)
    $handle = [Reflection.Metadata.Ecma335.MetadataReaderExtensions]::GetNextHandle($metadata, $handle)
    while (-not $handle.IsNil) {
        $literals.Add($metadata.GetUserString($handle))
        $handle = [Reflection.Metadata.Ecma335.MetadataReaderExtensions]::GetNextHandle($metadata, $handle)
    }
} finally { $peReader.Dispose() }
$candidates = @($literals | Where-Object { $_ -cmatch '^\s*(SELECT|INSERT|UPDATE|DELETE|WITH|REPLACE)\b' } | Sort-Object -Unique -CaseSensitive)

$store = [ExchangeLogReport.Store]::new($fixture.Database, $true, 'plans')
try {
    $handleOfStore = ([ExchangeLogReport.Store].GetProperty('Connection', [Reflection.BindingFlags]'Instance,NonPublic').GetValue($store)).Handle
    $statements = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($literal in $candidates) {
        $rest = $literal
        while ($rest.Trim().Length) {
            $stmt = $null; $tail = $null
            $rc = [SQLitePCL.raw]::sqlite3_prepare_v2($handleOfStore, $rest, [ref]$stmt, [ref]$tail)
            if ($rc -ne 0 -or $null -eq $stmt) { break }
            $text = $rest.Substring(0, $rest.Length - ([string]$tail).Length).Trim()
            [void][SQLitePCL.raw]::sqlite3_finalize($stmt)
            if ($text -cmatch '^(SELECT|INSERT|UPDATE|DELETE|WITH|REPLACE)\b') { $statements[$text] = $text }
            $rest = [string]$tail
        }
    }
    $kept = foreach ($text in $statements.Keys) {
        $plan = @(Get-QueryPlanText -Store $store -Sql $text)
        if ($plan.Count -eq 0 -or $plan[0] -cmatch '^ERROR') { continue }
        if (-not @($plan | Where-Object { $_ -cmatch '\b(SEARCH|SCAN) (?!CONSTANT ROW)' }).Count) { continue }
        $sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text))).Substring(0, 12).ToLowerInvariant()
        [pscustomobject][ordered]@{ id = $sha; sql = $text; plan = $plan }
    }
    $user = Get-QueryPlanUser -Store $store
    $facts = Get-QueryPlanFixtureFact -Store $store
    $sqliteVersion = [string]$store.Query('SELECT sqlite_version()', $null).Rows[0][0]
} finally { $store.Dispose() }
$diagnostics = @(Get-QueryPlanDiagnostic -Database $fixture.Database -From $fixture.From -To $fixture.To -Server 'PLAN01' -User $user)

$golden = [ordered]@{
    recordVersion = 1
    sqliteVersion = $sqliteVersion
    fixture       = $facts
    window        = [ordered]@{ server = 'PLAN01'; user = $user }
    diagnostics   = @($diagnostics)
    statements    = @($kept | Sort-Object id)
}
$text = (($golden | ConvertTo-Json -Depth 8) -replace "`r`n", "`n") + "`n"
[void][IO.Directory]::CreateDirectory((Split-Path $Output -Parent))
[IO.File]::WriteAllText($Output, $text, [Text.UTF8Encoding]::new($false))
"Golden: $Output  ($(@($kept).Count) statements of $($statements.Count) prepared, $($diagnostics.Count) diagnostics, SQLite $sqliteVersion)"
