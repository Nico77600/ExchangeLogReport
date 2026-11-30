#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The chronology composed by the page against the one the engine composed before: the sentences, the labels, the times, the folded steps and the marks of
# every message of the fixtures and of a few hundred messages made from a seed (tests\support\ChronologyHarness.cs), word for word. The golden files
# (tests\fixtures\Chronology) hold what the engine wrote when it composed the chronology itself; the test runs the cases through the engine as it is,
# which writes the compact data of the events, and composes that data in the test browser (a hidden headless Edge, tests\support\Cdp.ps1) with the module
# of the package. Tagged Browser: skipped where Edge is not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    . (Join-Path $PSScriptRoot 'support\ChronologyBrowser.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-chronology-golden-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null
    $script:Golden = Join-Path $PSScriptRoot 'fixtures\Chronology'
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Parameters = Get-Content -LiteralPath (Join-Path $script:Golden 'golden.json') -Raw | ConvertFrom-Json
    $pwsh = (Get-Process -Id $PID).Path
    $support = Join-Path $PSScriptRoot 'support'

    function Read-Gzip {
        param([string]$Path)
        $stream = [IO.File]::OpenRead($Path)
        try { $gzip = [IO.Compression.GZipStream]::new($stream, [IO.Compression.CompressionMode]::Decompress); $reader = [IO.StreamReader]::new($gzip, [Text.UTF8Encoding]::new($false)); $reader.ReadToEnd().Split("`n", [StringSplitOptions]::RemoveEmptyEntries) }
        finally { $stream.Dispose() }
    }

    # The cases through the engine of the package: what it writes for each of them.
    $cases = Join-Path $script:Work 'fixtures.cases.jsonl'
    & $pwsh -NoProfile -File (Join-Path $support 'New-ChronologyFixtureCases.ps1') -PackageRoot $script:Root -OutFile $cases | Out-Null
    & $pwsh -NoProfile -File (Join-Path $support 'Invoke-ChronologyCases.ps1') -PackageRoot $script:Root -OutFile (Join-Path $script:Work 'fixtures.tsv') -CasesFile $cases
    & $pwsh -NoProfile -File (Join-Path $support 'Invoke-ChronologyCases.ps1') -PackageRoot $script:Root -OutFile (Join-Path $script:Work 'synthetic.tsv') -Seed $script:Parameters.seed -Count $script:Parameters.count

    $script:Edge = Start-ExlEdge -WorkFolder $script:Work
    Start-ExlChronologyPage -Root $script:Root -Work $script:Work

    function Invoke-Comparison {
        param([string]$Name)
        $new = [IO.File]::ReadAllLines((Join-Path $script:Work "$Name.tsv"))
        $golden = Read-Gzip (Join-Path $script:Golden "golden-$Name.tsv.gz")
        Write-ExlChronologyCases -Work $script:Work -NewLines $new -GoldenLines $golden
        Open-ExlPage -Session $script:Edge -Url ([Uri]::new((Join-Path $script:Work 'compose.html')).AbsoluteUri)
        (Wait-ExlJs -Session $script:Edge -Expression 'window.__compare && document.readyState === "complete"') | Should -BeTrue
        $result = (Invoke-ExlJs -Session $script:Edge -Expression 'window.__compare(5)' -TimeoutSeconds 300) | ConvertFrom-Json
        [pscustomobject]@{ Result = $result; Golden = $golden.Count; New = $new.Count }
    }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Chronology composed by the page' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'tells every message of the fixtures word for word as the engine did' {
        $c = Invoke-Comparison 'fixtures'
        $c.Result.total | Should -BeGreaterThan 80
        $c.New | Should -Be $c.Golden
        if ($c.Result.failed) { $c.Result.bad | ConvertTo-Json -Depth 5 | Write-Host }
        $c.Result.failed | Should -Be 0
    }

    It 'tells every message of the seeded cases word for word as the engine did' {
        $c = Invoke-Comparison 'synthetic'
        $c.Result.total | Should -Be $script:Parameters.count
        $c.New | Should -Be $c.Golden
        if ($c.Result.failed) { $c.Result.bad | ConvertTo-Json -Depth 5 | Write-Host }
        $c.Result.failed | Should -Be 0
    }

    It 'knows the events of the engine by the same numbers' {
        $field = [ExchangeLogReport.ReportBuilder].GetNestedType('RouteBuilder', 'NonPublic').GetField('ChronologyEvents', [Reflection.BindingFlags]'NonPublic,Static')
        $engine = @($field.GetValue($null))
        $page = @((Invoke-ExlJs -Session $script:Edge -Expression 'JSON.stringify(__exl.chronology.EVENTS)') | ConvertFrom-Json)
        ($page -join ',') | Should -Be ($engine -join ',')
    }
}
