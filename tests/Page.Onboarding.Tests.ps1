#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The onboarding module in a real browser, static report and portal: a hidden headless Microsoft Edge driven through the DevTools protocol
# (tests\support\Cdp.ps1), with the real template and help file. Tagged Browser: skipped where Edge is not installed. Run it after the module is
# loaded and the engine initialised, like Page.Modules.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-onboarding-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Help = [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Report.help.json')) | ConvertFrom-Json -AsHashtable -Depth 30

    # The synthetic logs span two days up to a fixed hour of the UTC day, not up to the hour of the run.
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $endMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Days = 'day=' + [TimeZoneInfo]::ConvertTime([DateTimeOffset]::new($end, [TimeSpan]::Zero), $script:Settings.Zone).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) + '&days=3'

    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.EndMs = $endMs + 3600000; $q.StartMs = $q.EndMs - 5 * 86400000
    $q.DetailCutoffMs = $endMs - 14 * 86400000L
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
    $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
    $q.OutputFolder = Join-Path $script:Work 'static-report'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:Report = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    $script:ReportUrl = [Uri]::new($script:Report.HtmlPath).AbsoluteUri + '#tab=sessions'

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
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
    function Send-Key([string]$Key, [string]$Code, [int]$VirtualKey) {
        [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyDown'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey })
        [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyUp'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey })
    }
    function Tab-To([string]$Test) {
        [void](Invoke-ExlJs $script:Edge '(() => { if (document.activeElement) document.activeElement.blur(); window.scrollTo(0, 0); return true; })()')
        for ($i = 0; $i -lt 40; $i++) {
            Send-Key 'Tab' 'Tab' 9
            if ((Invoke-ExlJs $script:Edge "(() => { const a = document.activeElement; return !!a && ($Test); })()") -eq $true) { return $true }
        }
        $false
    }
    $script:Ready = 'window.__exlStats && __exlStats.seq > 0 && document.getElementById("top-panel-how-to-read")'
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Onboarding in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        $script:Loaded = Wait-ExlJs $script:Edge $script:Ready 120
    }

    It 'opens under its Content-Security-Policy with no violation and no page exception, and draws the two panels in reading order' {
        $script:Loaded | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panels > section")].map(s => s.id).join(",")') | Should -BeExactly 'top-panel-summary,top-panel-how-to-read'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].map(b => b.textContent).join("|")') | Should -BeExactly 'Help|Glossary'
        (Invoke-ExlJs $script:Edge 'document.querySelector(".module-failure") === null') | Should -BeTrue
    }

    It 'writes the summary: one sentence per view, the label in bold, each fact a link to its place, and the caution' {
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences li").length') | Should -Be 5
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-sentences li > b")].map(b => b.textContent).join("|")') | Should -BeExactly 'What was read:|Mail flow:|Client access:|Usage:|Health:'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences .exl-link").length') | Should -BeGreaterThan 3
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary .exl-caution").textContent') | Should -Match '^Before you decide anything about DEMO03:'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary details").open') | Should -BeTrue
    }

    It 'follows a link of the summary to its place, and the links of the how-to-read steps open a view' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-summary .exl-link")].find(b => b.textContent === "What the data covers").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelector("#tabs button.active").firstChild.textContent === "What the data covers" && document.querySelector("#doors .door[aria-current=true]").querySelector(".tile-label").textContent === "Health"' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panel-how-to-read .exl-steps b button")][1].click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelector("#tabs button.active").firstChild.textContent === "Users and devices"' 30 | Should -BeTrue
    }

    It 'shows what the data covers in Health: the requested period, the days with data, one line per server and family, the first and last line, and a line of counters per server' {
        Open-Fresh ($script:ReportUrl -replace '#tab=sessions$', '#view=health&tab=coverage')
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-coverage svg")' 60 | Should -BeTrue
        $text = Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-coverage").textContent'
        $text | Should -Match 'Requested period: \d{4}-\d\d-\d\d .* to \d{4}-\d\d-\d\d .*\(\d+ calendar days, the first and the last may be partial\)\. Days with data: \d+\.'
        $text | Should -Match 'First line: \d{4}-\d\d-\d\d \d\d:\d\d \(DEMO0\d, (client access|mail)\)\. Last line: '
        $text | Should -Match 'Days without data: \d+ of the \d+ calendar days of the period\.'
        $text | Should -Match 'Connections are counted since \d{4}-\d\d-\d\d\.'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-label").length') | Should -Be 9
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-coverage svg .exl-cov-label")].map(t => t.textContent).join("|")') | Should -Match 'DEMO03 — client access \(probes only\)'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-coverage svg .exl-cov-label")].filter(t => t.textContent.includes("performance counters")).length') | Should -Be 3
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-none").length') | Should -Be 3
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-data").length') | Should -BeGreaterThan 0
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-track").length') | Should -Be 9
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-coverage svg").getAttribute("role")') | Should -BeExactly 'img'
        # The period of the strip is the requested one: as many cells as days, the last day of the period is the last column.
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-coverage svg .exl-cov-grid").length') | Should -BeGreaterThan 5
        (Invoke-ExlJs $script:Edge 'document.getElementById("top-panel-coverage") === null') | Should -BeTrue
    }

    It 'opens the how-to-read panel the first time and closes it from then on, and the Help button opens it again' {
        # The browser profile of this session is new: the first page of the Describe was the first visit.
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-how-to-read details").open') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-how-to-read .exl-steps > div").length') | Should -Be 4
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].find(b => b.textContent === "Help").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-how-to-read details").open') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'localStorage.getItem("exl-module:onboarding:howToRead.seen")') | Should -BeExactly 'true'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'opens the panel on the first visit of a browser whose storage is empty' {
        Invoke-ExlJs $script:Edge 'localStorage.clear(), true' | Out-Null
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-how-to-read details").open') | Should -BeTrue
    }

    It 'works when the storage is blocked: no exception, the panel is open at every visit' {
        $source = 'Object.defineProperty(window, "localStorage", { get() { throw new DOMException("blocked", "SecurityError"); } });'
        $id = (Invoke-ExlCdp $script:Edge 'Page.addScriptToEvaluateOnNewDocument' @{ source = $source }).identifier
        try {
            foreach ($visit in 1..2) {
                Open-Fresh $script:ReportUrl
                Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
                (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-how-to-read details").open') | Should -BeTrue
                (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-summary .exl-sentences li").length') | Should -Be 5
            }
            @(Get-PageFaults).Count | Should -Be 0
        } finally { [void](Invoke-ExlCdp $script:Edge 'Page.removeScriptToEvaluateOnNewDocument' @{ identifier = $id }) }
    }

    It 'collapses the summary and remembers the choice across a reload' {
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary details").open = false, true' | Out-Null
        Start-Sleep -Milliseconds 300
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary details").open') | Should -BeFalse
        Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-summary details").open = true, true' | Out-Null
    }

    It 'opens the glossary with every term, searches it, and opens it at the term that was clicked' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].find(b => b.textContent === "Glossary").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("detail").open' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("detail-title").textContent') | Should -BeExactly 'Glossary'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body dt").length') | Should -Be 40
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body dt")].map(d => d.textContent).includes("Delay (deferral)")') | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const i = document.querySelector("#detail-body input[type=search]"); i.value = "smart host"; i.dispatchEvent(new Event("input")); return true; })()' | Out-Null
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body dt")].filter(d => !d.hidden).map(d => d.textContent).includes("Smart host")') | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body dt")].filter(d => !d.hidden).length') | Should -BeLessThan 10
        Invoke-ExlJs $script:Edge 'document.getElementById("detail").close(), true' | Out-Null
        # A dotted word of the how-to-read panel opens the glossary at its entry.
        Invoke-ExlJs $script:Edge '(() => { document.querySelector("#top-panel-how-to-read details").open = true; document.querySelector("#top-panel-how-to-read .exl-term").click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("detail").open && document.querySelector("#detail-body dt.exl-focus")' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.getElementById("detail").close(), true' | Out-Null
    }

    It 'shows the definition of a term on keyboard focus, and hides it when the focus leaves' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#top-panel-how-to-read .exl-term").focus(), true' | Out-Null
        (Invoke-ExlJs $script:Edge '!document.getElementById("exl-tip").hidden') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("exl-tip").textContent.length') | Should -BeGreaterThan 20
        (Invoke-ExlJs $script:Edge 'document.activeElement.getAttribute("aria-describedby")') | Should -BeExactly 'exl-tip'
        Invoke-ExlJs $script:Edge 'document.activeElement.blur(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.getElementById("exl-tip").hidden') | Should -BeTrue
    }

    It 'reaches Help, Glossary, a panel and a dotted word with the keyboard' {
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        Tab-To 'a.tagName === "BUTTON" && a.textContent === "Help"' | Should -BeTrue
        Tab-To 'a.tagName === "BUTTON" && a.textContent === "Glossary"' | Should -BeTrue
        Tab-To 'a.tagName === "SUMMARY" && a.textContent === "What this report says"' | Should -BeTrue
        Tab-To 'a.classList.contains("exl-term")' | Should -BeTrue
    }

    It 'shortens a caption to its first sentence with More, underlines its terms, and gives the column heads a tooltip' {
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-caption .exl-more")' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-caption span").textContent') | Should -BeExactly 'One row = what one device did for one account until it went idle.'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-caption .exl-term").length') | Should -BeGreaterThan 0
        Invoke-ExlJs $script:Edge 'document.querySelector("#tab-caption .exl-more").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-caption span").textContent') | Should -Match 'Front-end \(HttpProxy, IIS\) and back-end logs'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-caption .exl-more").getAttribute("aria-expanded")') | Should -BeExactly 'true'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div.exl-has-term")].map(d => d.textContent).includes("Protocol")') | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div")].find(d => d.textContent === "Protocol").title') | Should -Match '^The way a client talks to the server'
    }

    It 'explains an empty list that the filters emptied, naming the filters' {
        Invoke-ExlJs $script:Edge '(() => { const i = document.querySelector("#filters input[type=search]"); i.value = "zzzz-no-such-text"; i.dispatchEvent(new Event("input")); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge '!document.getElementById("empty").hidden && document.getElementById("empty").textContent.startsWith("No client sessions match.")' 30 | Should -BeTrue
        $text = Invoke-ExlJs $script:Edge 'document.getElementById("empty").textContent'
        $text | Should -Match 'Filters in use: Search all fields: zzzz-no-such-text\. Remove a filter, or click Clear filters\. Details are kept \d+ days; this report starts \d{4}-\d\d-\d\d\.$'
        Invoke-ExlJs $script:Edge 'document.getElementById("clear-filters").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("empty").hidden' 30 | Should -BeTrue
    }

    It 'starts the detail of a session with when and from where, and tags a long-running request' {
        $result = Invoke-ExlJs $script:Edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), dialog = document.getElementById("detail");
  for (let i = 0; i < 100 && !document.querySelector("#spacer .grid-row"); i++) await sleep(100);
  document.querySelector("#spacer .grid-row").click();
  for (let i = 0; i < 100 && !(dialog.open && document.querySelector("#detail-body dl")); i++) await sleep(100);
  const first = document.querySelector("#detail-body .exl-note")?.textContent;
  dialog.close();
  return first;
})()
'@
        $result | Should -Match '^Started \d{4}-\d\d-\d\d \d\d:\d\d from .+, ended \d{4}-\d\d-\d\d \d\d:\d\d, [\d,]+ requests?\.$'
    }

    It 'says in the detail of a server without real usage how many lines were read and set aside' {
        $note = Invoke-ExlJs $script:Edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), dialog = document.getElementById("detail");
  const card = [...document.querySelectorAll("#servers .card, .cards .card")].find(c => c.textContent.includes("No real usage"));
  if (!card) return "no card";
  card.click();
  for (let i = 0; i < 100 && !(dialog.open && document.querySelector("#detail-body .exl-note")); i++) await sleep(100);
  const text = document.querySelector("#detail-body .exl-note")?.textContent;
  dialog.close();
  return text;
})()
'@
        $note | Should -Match '^DEMO03 — No real usage\. [\d,]+ client lines were read and all of them were probes\. Mail logs: [\d,]+ lines, all system messages\. Last real activity: none in the period\.$'
    }
}

Describe 'Onboarding in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=users&$script:Days"
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && document.querySelector("#tabs button") && document.querySelectorAll("#spacer .grid-row").length > 0' 120
        $script:ServesHelp = [bool](Invoke-ExlJs $script:Edge 'fetch("/api/report-meta", { headers: { "X-Portal-Token": sessionStorage.getItem("exl-serve-token") || "" } }).then(r => r.json()).then(m => !!(m.help && m.help.terms && m.help.terms.length)).catch(() => false)')
    }

    It 'opens under the portal policy with no violation, no page exception and no failed module, whatever the portal serves' {
        $script:Loaded | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelector(".module-failure") === null') | Should -BeTrue
    }

    It 'leaves out every part whose words or figures the portal does not serve, and the page is the page of 3.1' {
        if ($script:ServesHelp) { Set-ItResult -Skipped -Because 'the portal serves the help file: see the next cases'; return }
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panels > section").length') | Should -Be 0
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].map(b => b.textContent).join("|")') | Should -Match '^(Dark|Light) theme\|Stop portal$'
    }

    It 'draws the buttons, the folded summary and the how-to-read panel, and opens the glossary, once the portal serves the help file' {
        if (-not $script:ServesHelp) { Set-ItResult -Skipped -Because 'the portal does not serve the help file'; return }
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].map(b => b.textContent).join("|")') | Should -Match '^Help\|Glossary\|(Dark|Light) theme\|Stop portal$'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#top-panels > section")].map(s => s.id).join(",")') | Should -BeExactly 'top-panel-summary,top-panel-how-to-read'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#top-panel-how-to-read .exl-steps > div").length') | Should -BeGreaterThan 0
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].find(b => b.textContent === "Glossary").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("detail").open && document.querySelectorAll("#detail-body dt").length === 40' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.getElementById("detail").close(), true' | Out-Null
        @(Get-PageFaults).Count | Should -Be 0
    }
}
