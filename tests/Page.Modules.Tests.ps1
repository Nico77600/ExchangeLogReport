#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The page modules in a real browser, static report and portal: a hidden headless Microsoft Edge driven through the DevTools protocol
# (tests\support\Cdp.ps1). The template folder is copied and three of its module files are replaced by test modules that use every extension
# point of the api. Tagged Browser: skipped where Edge is not installed. Run it after the module is loaded and the engine initialised, like
# Serve.Page.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-modules-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)

    # The template folder with the test modules. "devices" uses every member of the api; "mailstats" throws in init; "queues" replaces a detail.
    $script:Templates = Join-Path $script:Work 'templates'
    Copy-Item -LiteralPath (Join-Path $script:Root 'templates') -Destination $script:Templates -Recurse
    $devices = @'
(__exl.modules = __exl.modules || []).push({ name: "devices", init(api) {
  const t = window.__test = { inits: ["devices"], calls: {}, api: Object.keys(api).sort() };
  const hit = k => { t.calls[k] = (t.calls[k] || 0) + 1; };
  api.css(".probe-chip { border: 1px solid currentColor; padding: 0 6px; border-radius: 6px; }");
  api.addHeaderButton("Probe help", () => hit("button"));
  const body = api.addTopPanel("probe", "Probe panel", { collapsible: true, open: true, remember: true });
  body.append(api.make("p", "probe-panel-body", "panel body"));
  api.addTab("probe-tab", "Probe tab", { before: "users", caption: "Probe caption.", render(b) { hit("tab"); b.append(api.make("p", "probe-tab-body", "tab body")); } });
  api.addTab("probe-edge", "Probe edge only", { edge: true, render() { hit("edge-tab"); } });
  api.onDetail("users", (row, b, ctx) => { hit("detail"); ctx.setTitle("Probe user"); ctx.after((r, bb) => { hit("after"); bb.append(api.make("p", "probe-after", "after")); }); return false; });
  api.onColumn("users", "User", (value) => { hit("column"); return api.make("span", "probe-chip", value); });
  api.onCaption("users", node => { hit("caption"); node.append(" Probe caption added."); });
  api.onEmptyState(ctx => { hit("empty"); return ctx.filtered ? "Probe: nothing matches." : null; });
  api.columns("users", { after: "User", names: ["Servers"] });
  api.remember("k", { a: 1 }); t.remember = api.recall("k");
  api.ext("devices").then(x => { t.ext = x; });
  api.get("/api/report-meta").then(x => { t.get = { ok: true, keys: Object.keys(x) }; }, e => { t.get = { ok: false, message: e.message }; });
  api.get("/elsewhere").then(x => { t.getOther = { ok: true }; }, e => { t.getOther = { ok: false, message: e.message }; });
  t.helpers = [api.bytes(1536), api.bytes(5), api.duration(90061000), api.duration(450), api.duration(2500), api.number(1234567)];
  t.opened = api.openTab("no-such-tab");
  t.meta = { served: api.served, help: api.help.draft === true, reasons: api.reasons.draft === true };
} });
'@
    $mailstats = @'
(__exl.modules = __exl.modules || []).push({ name: "mailstats", init(api) { window.__test.inits.push("mailstats"); throw new Error("probe failure"); } });
'@
    $queues = @'
(__exl.modules = __exl.modules || []).push({ name: "queues", init(api) {
  window.__test.inits.push("queues");
  api.onDetail("operations", (row, b) => { b.append(api.make("p", "probe-replaced", "replaced")); return true; });
} });
'@
    $record = { param([string]$Name) "(__exl.modules = __exl.modules || []).push({ name: `"$Name`", init(api) { window.__test.inits.push(`"$Name`"); } });`r`n" }
    foreach ($pair in @(@('devices', $devices), @('mailstats', $mailstats), @('queues', $queues), @('onboarding', (& $record 'onboarding')), @('messages', (& $record 'messages')))) {
        [IO.File]::WriteAllText((Join-Path $script:Templates "Report.module.$($pair[0]).js"), ($pair[1] -replace "`r?`n", "`r`n"), [Text.UTF8Encoding]::new($false))
    }

    # The synthetic logs span two days up to a fixed hour of the UTC day, not up to the hour of the run.
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $endMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Days = 'day=' + [TimeZoneInfo]::ConvertTime([DateTimeOffset]::new($end, [TimeSpan]::Zero), $script:Settings.Zone).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) + '&days=3'

    # The static report of the same store, from the copied template.
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.EndMs = $endMs + 3600000; $q.StartMs = $q.EndMs - 5 * 86400000
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
    $q.TemplatePath = Join-Path $script:Templates 'Report.template.html'
    $q.OutputFolder = Join-Path $script:Work 'static-report'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:Report = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    $script:ReportUrl = [Uri]::new($script:Report.HtmlPath).AbsoluteUri

    # The portal of the same store, with the same template folder as its web root.
    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = $script:Templates; $o.Port = 0; $o.NoBrowser = $true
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
    # CSP violations and exceptions of the page since it was opened.
    function Get-PageFaults {
        [void](Invoke-ExlCdp $script:Edge 'Runtime.evaluate' @{ expression = '0'; returnByValue = $true })
        @($script:Edge.Events | Where-Object {
            ($_.method -eq 'Log.entryAdded' -and $_.params.entry.text -match 'Content Security Policy') -or $_.method -eq 'Runtime.exceptionThrown' })
    }
    function Send-Key([string]$Key, [string]$Code, [int]$VirtualKey, [string]$Text = '') {
        $down = @{ type = 'keyDown'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey }
        if ($Text) { $down.text = $Text }
        [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' $down)
        [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyUp'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey })
    }
    # The Tab key until the focused element satisfies a test (a JavaScript expression over document.activeElement).
    function Tab-To([string]$Test) {
        [void](Invoke-ExlJs $script:Edge '(() => { if (document.activeElement) document.activeElement.blur(); window.scrollTo(0, 0); return true; })()')
        for ($i = 0; $i -lt 40; $i++) {
            Send-Key 'Tab' 'Tab' 9
            if ((Invoke-ExlJs $script:Edge "(() => { const a = document.activeElement; return !!a && ($Test); })()") -eq $true) { return $true }
        }
        $false
    }
    $script:ApiMembers = 'addHeaderButton', 'addTab', 'addTopPanel', 'bytes', 'columns', 'css', 'duration', 'el', 'ext', 'get', 'help', 'make', 'meta', 'number', 'onCaption',
        'onColumn', 'onDetail', 'onEmptyState', 'openDetail', 'openTab', 'reasons', 'recall', 'remember', 'served', 'stamp'
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The page modules in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        # The page opens on the overview of Mail flow, which is not a table: the first table is opened once its rows are in.
        $messages = '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild && b.firstChild.textContent === "Messages")'
        Wait-ExlJs $script:Edge "window.__test && !!($messages) && !($messages).disabled" 120 | Should -BeTrue
        Invoke-ExlJs $script:Edge "($messages).click(), true" | Out-Null
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && window.__test' 120
    }

    It 'opens under its Content-Security-Policy with no violation and no page exception' {
        $script:Loaded | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("meta[http-equiv=Content-Security-Policy]").content') | Should -Match "^default-src 'none'; script-src 'nonce-[^']+' 'strict-dynamic'"
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("script:not([type])").length >= 1 && ![...document.scripts].some(s => s.src)') | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        [int](Invoke-ExlJs $script:Edge 'document.querySelectorAll("#viewport .grid-row").length') | Should -BeGreaterThan 0
    }

    It 'calls the init of each module once, in order, and hands the registry over' {
        (Invoke-ExlJs $script:Edge 'window.__test.inits.join(",")') | Should -BeExactly 'devices,onboarding,mailstats,messages,queues'
        (Invoke-ExlJs $script:Edge '__exl.modules.length') | Should -Be 0
    }

    It 'gives every member of the api' {
        $members = @(Invoke-ExlJs $script:Edge 'window.__test.api')
        foreach ($name in $script:ApiMembers) { $members | Should -Contain $name }
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__test.meta)') | Should -BeExactly '{"served":false,"help":false,"reasons":false}'
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__test.helpers)') | Should -BeExactly '["1.5 KB","5 B","25 h 1 min","450 ms","2.5 s","1,234,567"]'
    }

    It 'reports a module that throws in init in the footer, and the page goes on' {
        $text = Invoke-ExlJs $script:Edge 'document.querySelector("footer .module-failure").textContent'
        $text | Should -BeExactly 'The page module "mailstats" failed (init): probe failure'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 1
        [int](Invoke-ExlJs $script:Edge 'document.querySelectorAll("#viewport .grid-row").length') | Should -BeGreaterThan 0
    }

    It 'draws a header button that the keyboard reaches and runs' {
        (Invoke-ExlJs $script:Edge '(() => { const box = document.getElementById("header-actions"); return !box.hidden && [...box.querySelectorAll("button")].map(b => b.textContent).join(",") })()') | Should -BeExactly 'Probe help'
        Tab-To 'a.textContent === "Probe help"' | Should -BeTrue
        Send-Key 'Enter' 'Enter' 13 "`r"
        Wait-ExlJs $script:Edge 'window.__test.calls.button === 1' 10 | Should -BeTrue
    }

    It 'draws a top panel under the tiles that the keyboard reaches, and remembers whether it is open' {
        (Invoke-ExlJs $script:Edge '(() => { const p = document.getElementById("top-panel-probe"), h = document.querySelector("header"), s = document.getElementById("servers-block");
          return !!p && h.compareDocumentPosition(p) & Node.DOCUMENT_POSITION_FOLLOWING && p.compareDocumentPosition(s) & Node.DOCUMENT_POSITION_FOLLOWING && p.querySelector("details").open && p.querySelector(".probe-panel-body").textContent === "panel body"; })()') | Should -BeTrue
        Tab-To 'a.tagName === "SUMMARY" && a.textContent === "Probe panel"' | Should -BeTrue
        Send-Key ' ' 'Space' 32 ' '
        Wait-ExlJs $script:Edge '!document.querySelector("#top-panel-probe details").open' 10 | Should -BeTrue
        Wait-ExlJs $script:Edge 'localStorage.getItem("exl-module:devices:panel:probe") === "false"' 10 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__test.remember)') | Should -BeExactly '{"a":1}'
    }

    It 'adds a tab that is a panel, before the tab it names, and gives the grid back when another tab opens' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].map(b => b.firstChild.textContent).join("|")') | Should -Match 'Probe tab\|Users'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].some(b => b.textContent === "Probe edge only")') | Should -BeFalse
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.textContent === "Probe tab").click(), true' | Out-Null
        $state = Invoke-ExlJs $script:Edge @'
(() => ({ body: document.getElementById("tab-panel-probe-tab").hidden, text: document.querySelector("#tab-panel-probe-tab .probe-tab-body")?.textContent,
  grid: document.querySelector(".grid").hidden, filters: document.getElementById("filters").hidden, caption: document.getElementById("tab-caption").textContent,
  active: document.querySelector("#tabs button.active").textContent, hash: location.hash, calls: window.__test.calls.tab }))()
'@
        $state.body | Should -BeFalse
        $state.text | Should -BeExactly 'tab body'
        $state.grid | Should -BeTrue
        $state.filters | Should -BeTrue
        $state.caption | Should -BeExactly 'Probe caption.'
        $state.active | Should -BeExactly 'Probe tab'
        $state.hash | Should -Be '#view=client&tab=probe-tab'
        $state.calls | Should -Be 1
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Users and devices").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("tab-panel-probe-tab").hidden && !document.querySelector(".grid").hidden && document.querySelectorAll("#viewport .grid-row").length > 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.textContent === "Probe tab").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'window.__test.calls.tab') | Should -Be 1
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Users and devices").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("tab-panel-probe-tab").hidden && document.querySelectorAll("#viewport .grid-row").length > 0' 30 | Should -BeTrue
    }

    It 'renders a cell through its handler, places an appended column, and extends the caption' {
        $state = Invoke-ExlJs $script:Edge @'
(() => ({ heads: [...document.querySelectorAll("#grid-head div")].map(d => d.textContent).slice(0, 3), chips: document.querySelectorAll("#spacer .grid-row .probe-chip").length,
  first: document.querySelector("#spacer .grid-row").children[0].textContent, caption: document.getElementById("tab-caption").textContent, calls: window.__test.calls }))()
'@
        ($state.heads -join ',') | Should -Match '^User,Servers,'
        $state.chips | Should -BeGreaterThan 0
        $state.caption | Should -Match 'Probe caption added\.$'
        $state.calls.column | Should -BeGreaterThan 0
        $state.calls.caption | Should -BeGreaterThan 0
    }

    It 'lets a handler add to a detail, set its title and draw after it, and another replace it' {
        $result = Invoke-ExlJs $script:Edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), dialog = document.getElementById("detail");
  document.querySelector("#spacer .grid-row").click();
  for (let i = 0; i < 100 && !(dialog.open && document.querySelector("#detail-body dl")); i++) await sleep(100);
  const users = { title: document.getElementById("detail-title").textContent, standard: !!document.querySelector("#detail-body dl"), after: document.querySelector("#detail-body .probe-after")?.textContent,
    chip: !!document.querySelector("#detail-body dl .probe-chip") };
  dialog.close();
  [...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Operations").click();
  for (let i = 0; i < 100 && !document.querySelector("#spacer .grid-row"); i++) await sleep(100);
  await sleep(300);
  document.querySelector("#spacer .grid-row").click();
  for (let i = 0; i < 100 && !(dialog.open && document.querySelector("#detail-body .probe-replaced")); i++) await sleep(100);
  const replaced = { text: document.querySelector("#detail-body .probe-replaced")?.textContent, standard: !!document.querySelector("#detail-body dl") };
  dialog.close();
  return { users, replaced, calls: window.__test.calls };
})()
'@
        $result.users.title | Should -BeExactly 'Probe user'
        $result.users.standard | Should -BeTrue
        $result.users.after | Should -BeExactly 'after'
        $result.users.chip | Should -BeTrue
        $result.replaced.text | Should -BeExactly 'replaced'
        $result.replaced.standard | Should -BeFalse
        $result.calls.detail | Should -BeGreaterThan 0
        $result.calls.after | Should -BeGreaterThan 0
    }

    It 'asks the empty state handler when a filter leaves no row, and the standard message otherwise' {
        $result = Invoke-ExlJs $script:Edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  [...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Users and devices").click();
  for (let i = 0; i < 100 && !document.querySelector("#spacer .grid-row"); i++) await sleep(100);
  const input = document.querySelector("#filters input[type=search]"), before = __exlStats.seq;
  input.value = "zzz-no-such-user-zzz"; input.dispatchEvent(new Event("input"));
  for (let i = 0; i < 100 && __exlStats.seq === before; i++) await sleep(100);
  const empty = { hidden: document.getElementById("empty").hidden, text: document.getElementById("empty").textContent };
  const mid = __exlStats.seq; input.value = ""; input.dispatchEvent(new Event("input"));
  for (let i = 0; i < 100 && __exlStats.seq === mid; i++) await sleep(100);
  await sleep(200);
  return { empty, after: document.getElementById("empty").hidden, rows: document.querySelectorAll("#spacer .grid-row").length };
})()
'@
        $result.empty.hidden | Should -BeFalse
        $result.empty.text | Should -BeExactly 'Probe: nothing matches.'
        $result.after | Should -BeTrue
        $result.rows | Should -BeGreaterThan 0
    }

    It 'rejects a call of the local API in a static report and answers ext with the summary of the devices that the report carries' {
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__test.get)') | Should -Match '"ok":false.*portal'
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__test.getOther)') | Should -Match '"ok":false'
        (Invoke-ExlJs $script:Edge 'window.__test.ext.available') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'window.__test.opened') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'window.__test.calls["edge-tab"] || 0') | Should -Be 0
    }

    It 'opens the panel tab named in the address, and the modules still run with no module data in the description' {
        Open-Fresh "$script:ReportUrl#tab=probe-tab"
        Wait-ExlJs $script:Edge 'window.__test && document.getElementById("tab-panel-probe-tab") && !document.getElementById("tab-panel-probe-tab").hidden' 120 | Should -BeTrue
        # The tables load behind the panel: the first one that is ready does not take the grid area back.
        Wait-ExlJs $script:Edge 'window.__exlTiming && window.__exlTiming.complete' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-probe-tab").hidden') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'document.querySelector(".grid").hidden') | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The page modules in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=users&$script:Days"
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && window.__test' 120
    }

    It 'opens under the portal policy with no violation and no page exception, and serves report.js to a script element of its own origin' {
        $script:Loaded | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge '[...document.scripts].filter(s => s.src).map(s => new URL(s.src).pathname).join(",")') | Should -BeExactly '/report.js'
        (Invoke-ExlJs $script:Edge 'window.__test.inits.join(",")') | Should -BeExactly 'devices,onboarding,mailstats,messages,queues'
        (Invoke-ExlJs $script:Edge 'document.querySelector("footer .module-failure").textContent') | Should -BeExactly 'The page module "mailstats" failed (init): probe failure'
    }

    It 'puts the buttons of the modules before the theme and Stop portal buttons in the same container' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#header-actions button")].map(b => b.textContent).join("|")') | Should -Match '^Probe help\|(Dark|Light) theme\|Stop portal$'
        (Invoke-ExlJs $script:Edge 'document.getElementById("header-actions").hidden') | Should -BeFalse
    }

    It 'calls the local API through api.get, only for /api/ paths, and answers ext with the summary of the devices that the portal sends' {
        (Invoke-ExlJs $script:Edge 'window.__test.meta.served') | Should -BeTrue
        Wait-ExlJs $script:Edge 'window.__test.get' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'window.__test.get.ok') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'window.__test.get.keys.includes("datasets")') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'window.__test.getOther.ok') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'window.__test.ext.available') | Should -BeTrue
    }

    It 'draws the top panel under the day bar, adds the panel tab, and keeps the selection in the address' {
        (Invoke-ExlJs $script:Edge '(() => { const bar = document.getElementById("day-bar"), p = document.getElementById("top-panel-probe"); return bar.compareDocumentPosition(p) & Node.DOCUMENT_POSITION_FOLLOWING; })()') | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.textContent === "Probe tab").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-probe-tab").hidden') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'location.hash') | Should -Match '^#view=client&tab=probe-tab&.*day='
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Users and devices").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("tab-panel-probe-tab").hidden && document.querySelectorAll("#spacer .grid-row").length > 0' 30 | Should -BeTrue
    }

    It 'renders a cell, places a column, and runs the detail handlers on a row read from the API' {
        $result = Invoke-ExlJs $script:Edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), dialog = document.getElementById("detail");
  const heads = [...document.querySelectorAll("#grid-head div")].map(d => d.textContent).slice(0, 2), chips = document.querySelectorAll("#spacer .grid-row .probe-chip").length;
  document.querySelector("#spacer .grid-row").click();
  for (let i = 0; i < 100 && !(dialog.open && document.querySelector("#detail-body dl")); i++) await sleep(100);
  const detail = { title: document.getElementById("detail-title").textContent, after: document.querySelector("#detail-body .probe-after")?.textContent };
  dialog.close();
  return { heads, chips, detail };
})()
'@
        ($result.heads -join ',') | Should -BeExactly 'User,Servers'
        $result.chips | Should -BeGreaterThan 0
        $result.detail.title | Should -BeExactly 'Probe user'
        $result.detail.after | Should -BeExactly 'after'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'opens the panel tab named in the address' {
        Open-Fresh "$($script:Portal.Url)/#tab=probe-tab&$script:Days"
        Wait-ExlJs $script:Edge 'window.__test && document.getElementById("tab-panel-probe-tab") && !document.getElementById("tab-panel-probe-tab").hidden' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector(".grid").hidden') | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
}
