#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The query plans of the SQL statements of the engine on a synthetic database, compared with the golden of tests\fixtures\QueryPlans\plans.golden.json.
# A change of SQLite, of an index or of a statement shows here as a plan difference. To accept an intended change, run tests\support\New-QueryPlanGolden.ps1
# and review the difference of the golden: it records the SQLite version and the rows of the fixture it was recorded on.

BeforeDiscovery {
    $golden = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures\QueryPlans\plans.golden.json') -Raw -Encoding utf8 | ConvertFrom-Json -Depth 20
    $script:DiagnosticCases = @($golden.diagnostics | ForEach-Object { @{ Name = [string]$_.name } })
}

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Golden = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures\QueryPlans\plans.golden.json') -Raw -Encoding utf8 | ConvertFrom-Json -Depth 20
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-plans-' + [guid]::NewGuid().ToString('N'))
    $builder = Join-Path $PSScriptRoot 'support\New-QueryPlanFixture.ps1'
    $output = & (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile -File $builder -Root $script:Root -Work $script:Work
    if ($LASTEXITCODE -ne 0) { throw "The plan fixture was not built (exit code $LASTEXITCODE)." }
    $script:Fixture = @($output)[-1] | ConvertFrom-Json
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\QueryPlans.ps1')
    $script:Store = [ExchangeLogReport.Store]::new($script:Fixture.Database, $true, 'plans')
    $script:Diagnostics = $null
}

AfterAll {
    if ($script:Store) { $script:Store.Dispose() }
    [Microsoft.Data.Sqlite.SqliteConnection]::ClearAllPools()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Query plans' {
    It 'is recorded on a golden with statements and diagnostics' {
        @($script:Golden.statements).Count | Should -BeGreaterThan 300
        @($script:Golden.diagnostics).Count | Should -BeGreaterThan 10
        foreach ($statement in $script:Golden.statements) { $statement.plan.Count | Should -BeGreaterThan 0 -Because $statement.id }
    }

    It 'runs on the fixture the golden was recorded on: the rows of the main tables within 5 percent' {
        $facts = Get-QueryPlanFixtureFact -Store $script:Store
        foreach ($table in $script:Golden.fixture.rows.PSObject.Properties) {
            [Math]::Abs($facts.rows[$table.Name] - [long]$table.Value) | Should -BeLessOrEqual ([Math]::Ceiling([long]$table.Value * 0.05)) -Because "rows of $($table.Name)"
        }
        Get-QueryPlanUser -Store $script:Store | Should -BeExactly $script:Golden.window.user
    }

    It 'gives the recorded plan for the diagnostic <Name>' -ForEach $script:DiagnosticCases {
        if (-not $script:Diagnostics) {
            $script:Diagnostics = @{}
            foreach ($item in Get-QueryPlanDiagnostic -Database $script:Fixture.Database -From $script:Fixture.From -To $script:Fixture.To -Server ([string]$script:Golden.window.server) -User ([string]$script:Golden.window.user)) {
                $script:Diagnostics[$item.name] = @($item.plan)
            }
        }
        $expected = @(@($script:Golden.diagnostics | Where-Object { $_.name -ceq $Name })[0].plan)
        ($script:Diagnostics[$Name] -join "`n") | Should -BeExactly ($expected -join "`n")
    }

    It 'gives the recorded plan for every statement of the engine' {
        $different = [Collections.Generic.List[string]]::new()
        foreach ($statement in $script:Golden.statements) {
            $actual = @(Get-QueryPlanText -Store $script:Store -Sql ([string]$statement.sql))
            if (($actual -join "`n") -cne (@($statement.plan) -join "`n")) {
                $different.Add("[$($statement.id)] $((([string]$statement.sql) -replace '\s+', ' ').Substring(0, [Math]::Min(110, ([string]$statement.sql).Length)))`n   expected: $(@($statement.plan) -join ' | ')`n   actual:   $($actual -join ' | ')")
            }
        }
        $different.Count | Should -Be 0 -Because ("$($different.Count) of $(@($script:Golden.statements).Count) plans differ (golden recorded with SQLite $($script:Golden.sqliteVersion)):`n" + (($different | Select-Object -First 25) -join "`n"))
    }
}
