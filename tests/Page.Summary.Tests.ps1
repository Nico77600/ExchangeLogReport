#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The summary of the views, the Health view without counters and What the data covers in a real browser, static report and portal: a hidden headless
# Microsoft Edge driven through the DevTools protocol (tests\support\Cdp.ps1), with the real template and help file. Tagged Browser: skipped where Edge is
# not installed. Run it after the module is loaded and the engine initialised, like Page.Modules.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-summary-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)

    # The synthetic logs span two days up to a fixed hour of the UTC day, not up to the hour of the run.
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $endMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Days = 'day=' + [TimeZoneInfo]::ConvertTime([DateTimeOffset]::new($end, [TimeSpan]::Zero), $script:Settings.Zone).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) + '&days=3'

    function New-StaticReport([string]$Name, [bool]$Detailed, [bool]$Edge = $false) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $endMs + 3600000; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.DetailCutoffMs = $endMs - 14 * 86400000L
        $q.Detailed = $Detailed; $q.Edge = $Edge; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $names = if ($Edge) { @($script:Settings.Servers.Name)[0..0] } else { @($script:Settings.Servers.Name) }
        $q.ConfiguredServers = [string[]]$names; $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
        if ($Edge) { $q.EdgeServers = [string[]]$names; $q.Servers = [string[]]$names }
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }
    }
    $script:DetailedUrl = New-StaticReport 'detailed' $true
    $script:UsageUrl = New-StaticReport 'usage' $false
    $script:EdgeUrl = New-StaticReport 'edge' $true $true

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 60; $o.AggregateTimeoutSeconds = 120
    $o.Zone = $script:Settings.Zone
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
        Start-Sleep -Milliseconds 50
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
    $script:Edge = Start-ExlEdge -WorkFolder $script:Work
    [void](Invoke-ExlCdp $script:Edge 'Log.enable')
    [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')

    function Open-Fresh([string]$Url) {
        Open-ExlPage $script:Edge 'about:blank'
        Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
        $script:Edge.Events.Clear()
        Open-ExlPage $script:Edge $Url
    }
    function Get-PageFaults {
        [void](Invoke-ExlCdp $script:Edge 'Runtime.evaluate' @{ expression = '0'; returnByValue = $true })
        @($script:Edge.Events | Where-Object {
            ($_.method -eq 'Log.entryAdded' -and $_.params.entry.text -match 'Content Security Policy') -or $_.method -eq 'Runtime.exceptionThrown' })
    }
    $script:Loaded = 'document.getElementById("top-panel-how-to-read") && document.getElementById("top-panel-summary") && document.querySelector("#doors .door") && document.querySelector("#tab-panel-overview-mail .mf-tiles .tile, #tab-panel-overview-usage #cards .card")'
    $script:State = @'
(() => ({
  doors: [...document.querySelectorAll("#doors .door")].map(b => b.querySelector(".tile-label").textContent + (b.getAttribute("aria-current") === "true" ? "*" : "")).join("|"),
  views: [...document.querySelectorAll("#views .vbtn")].map(b => b.textContent).join("|"),
  tabs: [...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent + (b.classList.contains("active") ? "*" : "")).join("|"),
  caption: document.getElementById("tab-caption").textContent,
  back: document.querySelector("#views .back").hidden ? "" : document.querySelector("#views .back").textContent
}))()
'@
    function Get-State { Invoke-ExlJs $script:Edge $script:State }
    function Open-Sub([string]$Name) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tabs button')].find(b => !b.hidden && b.firstChild.textContent === '$Name').click(), true" | Out-Null }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The summary and Health in a detailed static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:DetailedUrl
        $script:Ready = Wait-ExlJs $script:Edge $script:Loaded 120
    }

    It 'opens under its policy, with the summary open above the how-to-read panel, and no page module failed' {
        $script:Ready | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelector(".module-failure") === null') | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panels > section")].map(s => s.id).join(",")') | Should -BeExactly 'top-panel-summary,top-panel-how-to-read'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary summary").textContent') | Should -BeExactly 'What this report says'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary details").open') | Should -BeTrue
    }

    It 'writes one sentence per view with no figure outside the dates and the names of the servers, and a caution about the server without real usage' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-sentences li > b")].map(b => b.textContent).join("|")') | Should -BeExactly 'What was read:|Mail flow:|Client access:|Usage:|Health:'
        $sentences = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-sentences li")].slice(1).map(li => li.textContent).join(" ")'
        ($sentences -replace 'DEMO0\d', '') | Should -Not -Match '\d'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary .exl-caution").textContent') | Should -Match '^Before you decide anything about DEMO03:'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences .exl-link").length') | Should -BeGreaterThan 3
    }

    It 'opens the place of every link of the summary, with Back to return to the page' {
        $count = [int](Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences .exl-link").length')
        for ($i = 0; $i -lt $count; $i++) {
            $label = Invoke-ExlJs $script:Edge "document.querySelectorAll('#top-panel-summary .exl-sentences .exl-link')[$i].textContent"
            Invoke-ExlJs $script:Edge "document.querySelectorAll('#top-panel-summary .exl-sentences .exl-link')[$i].click(), true" | Out-Null
            $v = Get-State
            $v.back | Should -Match 'Back to ' -Because $label
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        }
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'opens the server without real usage from its sentence, on the Usage overview' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-link")].find(b => /has no real usage/.test(b.textContent)).click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#doors .door[aria-current=true]") && document.querySelector("#doors .door[aria-current=true]").querySelector(".tile-label").textContent === "Usage"' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
    }

    It 'has a Health door and view with no counter: the figure is a dash and the note says that no counter is collected' {
        $v = Get-State
        $v.doors | Should -BeExactly 'Mail flow*|Client access|Usage|Health'
        (Invoke-ExlJs $script:Edge '(() => { const d = [...document.querySelectorAll("#doors .door")][3]; return d.querySelector("strong").textContent + "|" + d.querySelector("small").textContent; })()') | Should -BeExactly '-|No counter collected'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")][3].click(), true' | Out-Null
        $v = Get-State
        $v.tabs | Should -BeExactly 'Overview*|Hour by hour|Counters|Databases|What the data covers'
        $v.doors | Should -BeExactly 'Mail flow|Client access|Usage|Health*'
    }

    It 'says on the overview, in Hour by hour and in Counters that no counter is collected on each server' {
        foreach ($sub in 'Overview', 'Hour by hour', 'Counters') {
            Open-Sub $sub
            Wait-ExlJs $script:Edge "document.querySelector('#tabs button.active').firstChild.textContent === '$sub'" 30 | Should -BeTrue
            $lines = Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) .hl-servers li")].map(li => li.textContent).join("|")'
            $lines | Should -BeExactly 'DEMO01 — No performance counter is collected on this server.|DEMO02 — No performance counter is collected on this server.|DEMO03 — No performance counter is collected on this server.' -Because $sub
            (Invoke-ExlJs $script:Edge 'document.getElementById("tab-caption").textContent.length') | Should -BeGreaterThan 20
        }
    }

    It 'narrows the lines to the server of the scope' {
        Open-Sub 'Overview'
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = [...s.options].find(o => o.value && /demo02/i.test(o.value)).value; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-servers li").length === 1' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .hl-servers li b").textContent') | Should -BeExactly 'DEMO02'
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = ""; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-servers li").length === 3' 30 | Should -BeTrue
    }

    It 'links the overview of Health to What the data covers, which draws the coverage and a line of counters per server' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) .hl-link")].find(b => b.textContent === "What the data covers").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-coverage svg")' 30 | Should -BeTrue
        (Get-State).tabs | Should -Match 'What the data covers\*$'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-none").length') | Should -Be 3
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-track").length') | Should -Be 9
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-coverage").textContent') | Should -Match 'Requested period: '
    }

    It 'is the place that the decommission view and the how-to-read steps name: the four steps open a view' {
        Open-Fresh $script:DetailedUrl
        Wait-ExlJs $script:Edge $script:Loaded 120 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].find(b => b.textContent === "Help").click(), true' | Out-Null
        $steps = [int](Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-how-to-read .exl-steps > div").length')
        $steps | Should -Be 4
        $expected = @('Usage*', 'Users and devices*', 'Overview*', 'Failed and slow requests*')
        for ($i = 0; $i -lt 4; $i++) {
            Invoke-ExlJs $script:Edge "document.querySelectorAll('#top-panel-how-to-read .exl-steps b button')[$i].click(), true" | Out-Null
            $v = Get-State
            if ($i -eq 0) { $v.doors | Should -Match 'Usage\*' } else { $v.tabs | Should -Match ([regex]::Escape($expected[$i]).Replace('\*', '\*')) -Because "step $($i + 1)" }
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        }
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The summary and Health in a usage static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:UsageUrl
        $script:Ready = Wait-ExlJs $script:Edge $script:Loaded 120
    }

    It 'writes the five sentences and links only to places that the report has' {
        $script:Ready | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences li").length') | Should -Be 5
        $count = [int](Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences .exl-link").length')
        $count | Should -BeGreaterThan 1
        for ($i = 0; $i -lt $count; $i++) {
            Invoke-ExlJs $script:Edge "document.querySelectorAll('#top-panel-summary .exl-sentences .exl-link')[$i].click(), true" | Out-Null
            (Get-State).tabs | Should -Not -Match 'Messages|Client sessions|Failed and slow requests'
            Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        }
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'has the same Health view' {
        (Get-State).doors | Should -Match '\|Health$'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")][3].click(), true' | Out-Null
        (Get-State).tabs | Should -BeExactly 'Overview*|Hour by hour|Counters|Databases|What the data covers'
    }
}

Describe 'The summary and the coverage in an Edge Transport static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:EdgeUrl
        $script:Ready = Wait-ExlJs $script:Edge 'document.getElementById("top-panel-summary") && document.querySelectorAll("#doors .door").length === 2' 120
    }

    It 'says what was read, the mail flow and Health, with no sentence of client access, and puts What the data covers in Health' {
        $script:Ready | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelector(".module-failure") === null') | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panels > section")].map(s => s.id).join(",")') | Should -Match '^top-panel-summary,top-panel-how-to-read(,top-panel-warnings)?$'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door .tile-label")].map(b => b.textContent).join("|")') | Should -BeExactly 'Mail flow|Health'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-sentences li > b")].map(b => b.textContent).join("|")') | Should -BeExactly 'What was read:|Mail flow:|Health:'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary .exl-sentences").textContent') | Should -Match 'They are Edge Transport servers: they have mail logs only, no client access\.'
        (Invoke-ExlJs $script:Edge '/Client access/.test(document.getElementById("top-panel-summary").textContent)') | Should -BeFalse
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(b => b.querySelector(".tile-label").textContent === "Health").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'location.hash.startsWith("#view=health")' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => !b.hidden && b.textContent === "What the data covers").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-coverage svg") !== null' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-data").length') | Should -BeGreaterThan 0
        (Invoke-ExlJs $script:Edge '/Client access/.test(document.querySelector("#tab-panel-coverage svg").textContent)') | Should -BeFalse
    }
}

Describe 'The summary and Health in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=mail&$script:Days"
        $script:Ready = Wait-ExlJs $script:Edge 'window.__exlStats && document.querySelector("#top-panel-summary") && document.querySelector("#doors .door")' 120
    }

    It 'folds the summary under What this selection says and asks the portal for it only when it is opened' {
        $script:Ready | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panels > section")].map(s => s.id).join(",")') | Should -BeExactly 'top-panel-summary,top-panel-how-to-read'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary summary").textContent') | Should -BeExactly 'What this selection says'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary details").open') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'performance.getEntriesByType("resource").filter(e => e.name.includes("/api/summary")).length') | Should -Be 0
        Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary summary").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences li").length === 5' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'performance.getEntriesByType("resource").filter(e => e.name.includes("/api/summary")).length') | Should -Be 1
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-sentences li > b")].map(b => b.textContent).join("|")') | Should -BeExactly 'What was read:|Mail flow:|Client access:|Usage:|Health:'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary .exl-caution").textContent') | Should -Match '^Before you decide anything about DEMO03:'
    }

    It 'opens a place from a sentence of the portal, and does not ask again when the panel is closed and opened' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-link")].find(b => b.textContent === "What the data covers").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-coverage svg")' 60 | Should -BeTrue
        (Get-State).doors | Should -Match 'Health\*$'
        Invoke-ExlJs $script:Edge '(() => { const d = document.querySelector("#top-panel-summary details"); d.open = false; return true; })()' | Out-Null
        Invoke-ExlJs $script:Edge '(() => { const d = document.querySelector("#top-panel-summary details"); d.open = true; return true; })()' | Out-Null
        Start-Sleep -Milliseconds 300
        (Invoke-ExlJs $script:Edge 'performance.getEntriesByType("resource").filter(e => e.name.includes("/api/summary")).length') | Should -Be 1
    }

    It 'draws What the data covers from the coverage of the selection, with a line of counters per server' {
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-track").length') | Should -Be 9
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-none").length') | Should -Be 3
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-coverage").textContent') | Should -Match 'Requested period: \d{4}-\d\d-\d\d .* Days with data: \d+\.'
        (Invoke-ExlJs $script:Edge 'performance.getEntriesByType("resource").filter(e => e.name.includes("/api/coverage")).length') | Should -Be 1
    }

    It 'says on the Health overview that no counter is collected on each server' {
        Open-Sub 'Overview'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-servers li").length === 3' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")][3].querySelector("small").textContent') | Should -BeExactly 'No counter collected'
    }
}
