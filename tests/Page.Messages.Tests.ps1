#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The messages page module in a real browser, static report and portal: a hidden headless Microsoft Edge driven through the DevTools protocol
# (tests\support\Cdp.ps1). The report is built from the demonstration database with the real template folder; one module file of the copy is replaced
# by a shim that adds to a row the cells the result model and the chronology add (tests\fixtures\P06\messages.page.json), as the engine will.
# Tagged Browser: skipped where Edge is not installed. Run it after the module is loaded and the engine initialised, like Serve.Page.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-messages-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Captures = if ($env:EXL_CAPTURE_FOLDER) { $env:EXL_CAPTURE_FOLDER } else { Join-Path $script:Work 'captures' }
    [void][IO.Directory]::CreateDirectory($script:Captures)

    $script:Fixture = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures\P06\messages.page.json') -Raw
    # The template folder of the package; the devices module is replaced by a shim that runs before the messages module.
    $script:Templates = Join-Path $script:Work 'templates'
    Copy-Item -LiteralPath (Join-Path $script:Root 'templates') -Destination $script:Templates -Recurse
    $shim = @'
(__exl.modules = __exl.modules || []).push({ name: "devices", init(api) {
  const data = window.__fixture = __FIXTURE__;
  const state = window.__shim = { detail: null, list: false, calls: 0 };
  const columns = api.meta.datasets.messages.columns;
  const cellNames = ["Result", "Family", "Result code", "Sendings", "Marks", "Chronology", "Recipient results"];
  const addColumn = (name, grid) => { let k = columns.findIndex(c => c.name === name); if (k < 0) { columns.push({ name, kind: "text", grid, "class": "text" }); k = columns.length - 1; } return k; };
  // The cells of the list are added to the columns before the grid is drawn.
  if (new URLSearchParams(location.search).get("list") === "1" || location.hash.includes("shimlist")) {
    state.list = true;
    for (const name of ["Result", "Family", "Result code", "Sendings", "Marks"]) addColumn(name, true);
    const seen = new Map(), idAt = columns.findIndex(c => c.name === "Message ID");
    api.onColumn("messages", "Result", (value, row) => {
      const id = String(row[idAt]);
      if (!seen.has(id)) seen.set(id, seen.size);
      const sample = data.list[seen.get(id) % data.list.length];
      for (const name of ["Result", "Family", "Result code", "Sendings", "Marks"]) row[columns.findIndex(c => c.name === name)] = sample[name];
      return null;
    });
  }
  api.onDetail("messages", (row, body, context) => {
    const wanted = window.__shim.detail ? data[window.__shim.detail] : null;
    // Without a fixture the engine is taken to add no chronology: the cell the demonstration report holds is left out.
    if (!wanted) { const at = columns.findIndex(c => c.name === "Chronology"); if (at >= 0) row[at] = null; return false; }
    window.__shim.calls++;
    for (const name of cellNames) { const k = addColumn(name, !["Chronology", "Recipient results"].includes(name)); const v = wanted[name]; row[k] = v === undefined ? null : (name === "Chronology" && window.__shim.asText ? JSON.stringify(v) : v); }
    for (const name of ["Sender", "Subject", "First event", "Size (KB)", "Message ID", "Servers"]) { const k = columns.findIndex(c => c.name === name); if (k >= 0 && wanted[name] !== undefined) row[k] = wanted[name]; }
    return false;
  });
} });
'@
    # A module file never holds the end of a script element: the markup of the hostile case is written as escapes of the JavaScript strings.
    $shim = $shim.Replace('__FIXTURE__', $script:Fixture.Trim().Replace('<', '\u003c'))
    [IO.File]::WriteAllText((Join-Path $script:Templates 'Report.module.devices.js'), ($shim -replace "`r?`n", "`r`n"), [Text.UTF8Encoding]::new($false))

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
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
    $q.TemplatePath = Join-Path $script:Templates 'Report.template.html'
    $q.OutputFolder = Join-Path $script:Work 'static-report'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:Report = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    $script:ReportUrl = [Uri]::new($script:Report.HtmlPath).AbsoluteUri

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
    function Tab-To([string]$Test) {
        [void](Invoke-ExlJs $script:Edge '(() => { if (document.activeElement) document.activeElement.blur(); document.getElementById("detail-body").scrollTop = 0; return true; })()')
        for ($i = 0; $i -lt 80; $i++) {
            Send-Key 'Tab' 'Tab' 9
            if ((Invoke-ExlJs $script:Edge "(() => { const a = document.activeElement; return !!a && ($Test); })()") -eq $true) { return $true }
        }
        $false
    }
    # Opens the Messages tab and the detail of its first row with the given fixture as the cells the engine adds; returns once the detail is drawn.
    function Open-Message([string]$Fixture, [switch]$AsText) {
        $as = if ($AsText) { 'true' } else { 'false' }
        $ok = Invoke-ExlJs $script:Edge @"
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), dialog = document.getElementById("detail");
  if (dialog.open) dialog.close();
  window.__shim.detail = $(if ($Fixture) { "'$Fixture'" } else { 'null' }); window.__shim.asText = $as;
  const tab = [...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Messages");
  if (tab && !tab.classList.contains("active")) tab.click();
  for (let i = 0; i < 150 && !document.querySelector("#spacer .grid-row") && !document.querySelector("#filters input[type=search]"); i++) await sleep(100);
  const clear = document.getElementById("clear-filters");
  if (clear && !clear.disabled) { clear.click(); await sleep(300); }
  for (let i = 0; i < 150 && !document.querySelector("#spacer .grid-row"); i++) await sleep(100);
  await sleep(300);
  document.querySelector("#spacer .grid-row").click();
  for (let i = 0; i < 150 && !(dialog.open && document.querySelector("#detail-body dl")); i++) await sleep(100);
  await sleep(200);
  return dialog.open;
})()
"@
        $ok | Should -BeTrue
    }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work) -and -not $env:EXL_CAPTURE_FOLDER) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
    elseif ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Get-ChildItem -LiteralPath $script:Work -Exclude 'captures' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The messages module in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$script:ReportUrl#tab=messages"
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && window.__shim' 120
    }

    It 'loads under the Content-Security-Policy with no violation and no page exception' {
        $script:Loaded | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 0
    }

    It 'leaves the standard detail of a message alone when the report holds no chronology' {
        Open-Message $null
        $state = Invoke-ExlJs $script:Edge '({ chrono: !!document.querySelector("#detail-body .msg-chrono"), dl: !!document.querySelector("#detail-body dl"), route: [...document.querySelectorAll("#detail-body h3")].some(h => /^Route \(/.test(h.textContent)) })'
        $state.chrono | Should -BeFalse
        $state.dl | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'draws the message as a headline, the result of each recipient and one block per server, in travel order' {
        Open-Message 'rich'
        $s = Invoke-ExlJs $script:Edge @'
(() => {
  const root = document.querySelector("#detail-body .msg-chrono");
  const text = n => n ? n.textContent : null;
  return {
    present: !!root,
    head: text(root.querySelector(".msg-head p")),
    above: text(root.querySelector(".msg-head .msg-note")),
    pills: [...root.querySelectorAll(".msg-head .msg-pill .msg-label")].map(p => p.textContent),
    recipients: [...root.querySelectorAll("table.msg-table tr")].map(r => [...r.children].map(c => c.textContent)),
    recipientPills: [...root.querySelectorAll("table.msg-table .msg-pill .msg-label")].map(p => p.textContent),
    headers: [...root.querySelectorAll(".msg-hop-head")].map(h => h.textContent),
    dashed: [...root.querySelectorAll(".msg-hop.dashed")].length,
    steps: [...root.querySelectorAll(".msg-hop")][0] ? [...root.querySelectorAll(".msg-hop")[0].querySelectorAll(".msg-ev:not(.fold) p:not(.why)")].map(p => p.textContent) : [],
    marks: [...root.querySelectorAll(".msg-hop")[0].querySelectorAll(".msg-ev:not(.fold) .mark")].map(m => m.className.replace("mark ", "")),
    title: document.getElementById("detail-title").textContent
  };
})()
'@
        $s.present | Should -BeTrue
        $s.head | Should -BeLike 'From alice@contoso.com, 2025-11-19 16:02:10, 184 KB. ?Not delivered to 1 of 34 recipients: rejected by a transport rule. 32 delivered, 1 sent to next hop.'
        $s.above | Should -Be 'Received 16:02:10, not delivered 16:02:16 (6.0 s).'
        $s.pills | Should -Be @('Not delivered')
        @($s.recipients).Count | Should -Be 6 -Because 'the header, and five recipients: a member of a list is not a recipient'
        @($s.recipientPills) | Should -Be @('Delivered', 'Sent to next hop', 'Sent to Edge', 'Not delivered')
        $s.recipients[0] -join '|' | Should -Be 'Recipient|Final result|When|Where the proof is'
        # A recipient result that leaves its detail out (the standard sentence of its code) shows the sentence of the reasons file.
        $s.recipients[1][0] | Should -Be 'bob@contoso.com'
        $s.recipients[1][1] | Should -Match 'Delivered to the mailbox\.$'
        $s.recipients[3][0] | Should -Be 'carol@partner.example'
        $s.headers[0] | Should -Match '^1\. EXCH01 received the message \S+ 16:02:10, from the mailbox of alice@contoso.com$'
        $s.headers[1] | Should -Match '^2\. EXCH02 received it from EXCH01 \S+ 16:02:11$'
        $s.headers[2] | Should -Match '^mx.partner.example \S+ outside your organization, no logs$'
        $s.dashed | Should -Be 2
        $s.steps[0] | Should -Be 'The mailbox of alice@contoso.com submitted the message for 3 recipients.'
        $s.steps | Should -Contain 'Rejected by a transport rule for payroll-ext@contoso.com.'
        @($s.marks | Select-Object -Unique) | Should -Be @('done', 'problem', 'waiting')
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'cuts a long host name in a sentence and gives its full value to the hover text' {
        Open-Message 'rich'
        $s = Invoke-ExlJs $script:Edge @'
(() => { const p = [...document.querySelectorAll("#detail-body .msg-ev p:not(.why)")].find(x => x.textContent.includes("\u2026")); return { text: p.textContent, title: p.title, head: [...document.querySelectorAll("#detail-body .msg-hop-head")][1].title }; })()
'@
        $s.text | Should -BeLike ('Sent to relay-aaaa*' + [string][char]0x2026 + ' through the connector*')
        $s.text.Length | Should -BeLessThan 140
        $s.title | Should -BeLike 'Sent to relay-*.example.net through the connector*'
        $s.title | Should -Match 'relay-a{70}\.example\.net'
    }

    It 'keeps the technical details one click away, remembers the choice, and reaches the button with the keyboard' {
        Open-Message 'rich'
        $before = Invoke-ExlJs $script:Edge @'
(() => { const t = document.querySelector("#detail-body .msg-ev .tech"); return { shown: getComputedStyle(t).display, button: document.querySelector("#detail-body .msg-head button").textContent, folded: getComputedStyle(document.querySelector("#detail-body .msg-ev.fold")).display, stored: localStorage.getItem("exl-module:messages:tech") }; })()
'@
        $before.shown | Should -Be 'none'
        $before.folded | Should -Be 'none'
        $before.button | Should -Be 'Show technical details'
        Tab-To 'a.tagName === "BUTTON" && a.textContent === "Show technical details"' | Should -BeTrue
        Send-Key 'Enter' 'Enter' 13 "`r"
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-chrono").classList.contains("show-tech")' 10 | Should -BeTrue
        $after = Invoke-ExlJs $script:Edge @'
(() => { const root = document.querySelector("#detail-body .msg-chrono"), tech = [...root.querySelectorAll(".msg-ev .tech")][0];
  return { shown: getComputedStyle(tech).display, text: tech.textContent, button: root.querySelector(".msg-head button").textContent, pressed: root.querySelector(".msg-head button").getAttribute("aria-pressed"),
    folded: getComputedStyle(root.querySelector(".msg-ev.fold")).display, stored: localStorage.getItem("exl-module:messages:tech") }; })()
'@
        $after.shown | Should -Be 'block'
        $after.text | Should -BeLike 'SUBMIT STOREDRIVER | STOREDRIVER | alice@contoso.com | internal-message-id 5514291044*'
        $after.button | Should -Be 'Hide technical details'
        $after.pressed | Should -Be 'true'
        $after.folded | Should -Be 'grid'
        $after.stored | Should -Be 'true'
        Save-ExlScreenshot $script:Edge (Join-Path $script:Captures 'message-technical-light.png')
        # The choice is kept for the next message.
        Open-Message 'rich'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-chrono").classList.contains("show-tech")') | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-head button").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'localStorage.getItem("exl-module:messages:tech")') | Should -Be 'false'
    }

    It 'draws the fan-out of a list with its members one click away, from a bounded list' {
        Open-Message 'rich'
        $state = Invoke-ExlJs $script:Edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  const fan = document.querySelector("#detail-body .msg-fan"), list = document.querySelector("#detail-body .msg-members");
  const before = { text: fan.firstChild.textContent, hidden: list.hidden, button: fan.querySelector("button").textContent, expanded: fan.querySelector("button").getAttribute("aria-expanded") };
  fan.querySelector("button").click(); await sleep(100);
  return { before, after: { hidden: list.hidden, items: list.querySelectorAll("li").length, button: fan.querySelector("button").textContent } };
})()
'@
        $state.before.text | Should -BeLike 'all-staff@contoso.com * 31 mailboxes: 19 on EXCH01, 12 on EXCH02. The list itself receives nothing: this is normal.'
        $state.before.hidden | Should -BeTrue
        $state.before.button | Should -Be 'show them'
        $state.after.hidden | Should -BeFalse
        $state.after.items | Should -Be 31
        $state.after.button | Should -Be 'hide them'
    }

    It 'shows a banner for each mark and the report of the message, and opens the report in the list' {
        Open-Message 'rich'
        $s = Invoke-ExlJs $script:Edge @'
(() => ({ banners: [...document.querySelectorAll("#detail-body .msg-banner")].map(b => b.textContent), identity: [...document.querySelectorAll("#detail-body .msg-kv dt")].map(d => d.textContent + "=" + d.nextElementSibling.textContent), roles: [...document.querySelectorAll("#detail-body .msg-banner")].map(b => b.getAttribute("role")) }))()
'@
        $s.banners[0] | Should -Be 'This Message-ID was used for 2 sendings. They are shown separately.'
        $s.banners[1] | Should -Be 'The sender received a non-delivery report.Open it.'
        $s.identity | Should -Contain 'Message-ID=<58CD495F121E8A3585A76392@contoso.com>'
        $s.identity | Should -Contain 'Sendings=1'
        $s.roles | Should -Be @('note', 'note')
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body .msg-banner button")][0].click(), true' | Out-Null
        Wait-ExlJs $script:Edge '!document.getElementById("detail").open && document.querySelector("#filters input[type=search]") && document.querySelector("#filters input[type=search]").value === "<b41f0000@contoso.com>"' 20 | Should -BeTrue
    }

    It 'folds the route as logged and the earlier recipients under the new ones, and leaves out the flat list of fields that the blocks already say' {
        Open-Message 'rich'
        $s = Invoke-ExlJs $script:Edge @'
(() => { const body = document.getElementById("detail-body");
  return { legacy: !!body.querySelector("details.msg-legacy"), legacyOpen: body.querySelector("details.msg-legacy") ? body.querySelector("details.msg-legacy").open : null, summary: body.querySelector("details.msg-legacy summary")?.textContent,
    routeHeading: [...body.querySelectorAll(":scope > h3")].some(h => /^Route \(/.test(h.textContent)), oldRecipients: [...body.querySelectorAll(":scope > h3")].some(h => /^\d+ recipients?/.test(h.textContent)), dl: !!body.querySelector(":scope > dl:not(.msg-kv)"), raw: [...body.querySelectorAll(":scope > h3")].some(h => /^(Chronology|Recipient results)/.test(h.textContent)) || body.textContent.includes("[object Object]") }; })()
'@
        $s.routeHeading | Should -BeFalse
        $s.oldRecipients | Should -BeFalse
        $s.raw | Should -BeFalse -Because 'the cells that the module draws are not shown again as text'
        $s.dl | Should -BeFalse
        if ($s.legacy) { $s.legacyOpen | Should -BeFalse; $s.summary | Should -Be 'Route as logged' }
    }

    It 'keeps text from the logs as text: no element is made from it' {
        Open-Message 'hostile'
        $s = Invoke-ExlJs $script:Edge @'
(() => { const body = document.getElementById("detail-body");
  return { imgs: body.querySelectorAll("img, script, b").length, text: body.querySelector(".msg-chrono").textContent.includes("<img src=x onerror=alert(1)> & <b>bold</b>"), bold: [...body.querySelectorAll("b")].length,
    alert: window.__alerted === true }; })()
'@
        $s.imgs | Should -Be 0
        $s.text | Should -BeTrue
        $s.alert | Should -BeFalse
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'composes the chronology when the message is opened, from the compact data the engine writes, and keeps hostile values as text' {
        if (-not ('ChronologyHarness' -as [type])) { Add-Type -LiteralPath (Join-Path $PSScriptRoot 'support\ChronologyHarness.cs') -IgnoreWarnings -WarningAction SilentlyContinue }
        $harness = [ChronologyHarness]::new([ExchangeLogReport.ReportBuilder].Assembly, [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Report.reasons.json')), [TimeZoneInfo]::Utc)
        $when = [DateTimeOffset]::Parse('2026-11-19T10:00:00Z').ToUnixTimeMilliseconds()
        function Row($offset, $server, $event, $source, $recipients, $status, $client, $peer, $connector) {
            $r = [object[]]::new(23)
            $r[0] = '<hostile@x>'; $r[1] = [long]($when + $offset); $r[2] = $server; $r[3] = $event; $r[4] = $source; $r[5] = '1'; $r[6] = '<script>alert(1)</script>@contoso.com'; $r[7] = $recipients; $r[8] = $status
            $r[9] = [long]1; $r[10] = [long]1; $r[13] = $client; $r[14] = $peer; $r[15] = $connector; $r[17] = 'Incoming'
            , $r
        }
        $huge = 'h' * 1000000
        $evil = "rtl$([char]0x202E)evil@contoso.com;<b>bold</b>@contoso.com;$('r' * 300000)@contoso.com;<img src=x onerror=alert(1)>@fabrikam.example"
        $rows = @(
            (Row 0 'EXCH01' 'RECEIVE' 'SMTP' $evil $null '<img src=x onerror=alert(1)>.example' $null $null),
            (Row 1000 "<script>alert(1)</script>$huge" 'SEND' 'SMTP' $evil '250 2.6.0 Queued' $null "$huge.example.net" 'Outbound to <b>Internet</b>'),
            (Row 2000 'EXCH01' 'FAIL' 'SMTP' $evil "550 5.7.1 TRANSPORT.RULES.RejectMessage; <img src=x onerror=alert(1)>$huge" $null $null $null))
        $case = [ordered]@{ id = 'hostile'; events = $rows; sessions = @(); collected = @('EXCH01'); noRules = $true; domains = @('contoso.com'); servers = @('EXCH01'); edge = @(); ruleName = $null
            result = [ordered]@{ code = 'CouldNotBeDelivered'; family = 'NotDelivered'; marks = 0; sendings = 1; reportOf = $null; reportedBy = $null; sendingList = @() } }
        $data = $harness.Run(($case | ConvertTo-Json -Depth 8 -Compress))
        $data | Should -Not -Match '[<>]'
        $set = Invoke-ExlJs $script:Edge "(() => { window.__fixture.compact = Object.assign({}, window.__fixture.rich, { Chronology: $([Text.Json.JsonSerializer]::Serialize[string]($data)) }); return true; })()"
        $set | Should -BeTrue
        Open-Message 'compact'
        $s = Invoke-ExlJs $script:Edge @'
(() => { const body = document.getElementById("detail-body"), chrono = body.querySelector(".msg-chrono");
  const started = performance.now(); const text = chrono ? chrono.textContent : "";
  return { drawn: !!chrono, elements: body.querySelectorAll("img, script, b, i").length, literal: text.includes("<b>bold</b>@contoso.com") && text.includes("<img src=x onerror=alert(1)>"),
    rtl: text.includes("rtl‮evil@contoso.com"), length: text.length, steps: body.querySelectorAll(".msg-ev").length, alert: window.__alerted === true }; })()
'@
        $s.drawn | Should -BeTrue
        $s.elements | Should -Be 0
        $s.literal | Should -BeTrue
        $s.length | Should -BeLessThan 20000 -Because 'every value the page tells is cut'
        $s.steps | Should -BeGreaterThan 2
        $s.alert | Should -BeFalse
        # The time it took to compose the message does not grow with the size of the values.
        [double](Invoke-ExlJs $script:Edge '__exl.chronology.lastMs') | Should -BeLessThan 3000
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'draws the sendings of a message that was sent several times in a frame each' {
        Open-Message 'rich'
        # A chronology with two sendings, passed as the text the engine writes.
        $count = Invoke-ExlJs $script:Edge @'
(() => { const c = JSON.parse(JSON.stringify(window.__fixture.rich.Chronology)); const second = JSON.parse(JSON.stringify(c.sendings[0])); second.n = 2; c.sendings.push(second); window.__fixture.two = Object.assign({}, window.__fixture.rich, { Chronology: JSON.stringify(c) }); return c.sendings.length; })()
'@
        $count | Should -Be 2
        Open-Message 'two'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body .msg-sending")].map(s => s.textContent).join("|")') | Should -Match '^Sending 1 \S+ 2025-11-19 16:02:10\|Sending 2 \S+ 2025-11-19 16:02:10$'
    }

    It 'reads the chronology from the text the engine writes as well' {
        Open-Message 'rich' -AsText
        (Invoke-ExlJs $script:Edge '!!document.querySelector("#detail-body .msg-chrono") && document.querySelectorAll("#detail-body .msg-hop").length') | Should -Be 4
    }

    It 'draws the light and the dark capture of the message' {
        Open-Message 'rich'
        Save-ExlScreenshot $script:Edge (Join-Path $script:Captures 'message-light.png')
        Invoke-ExlJs $script:Edge '(() => { const b = document.getElementById("detail-body"); b.scrollTop = b.scrollHeight; return true; })()' | Out-Null
        Save-ExlScreenshot $script:Edge (Join-Path $script:Captures 'message-light-bottom.png')
        Invoke-ExlJs $script:Edge '(() => { document.getElementById("detail").close(); document.documentElement.setAttribute("data-theme", "dark"); return true; })()' | Out-Null
        Open-Message 'rich'
        Save-ExlScreenshot $script:Edge (Join-Path $script:Captures 'message-dark.png')
        Invoke-ExlJs $script:Edge '(() => { const b = document.getElementById("detail-body"); b.scrollTop = b.scrollHeight; return true; })()' | Out-Null
        Save-ExlScreenshot $script:Edge (Join-Path $script:Captures 'message-dark-bottom.png')
        (Get-Item (Join-Path $script:Captures 'message-light.png')).Length | Should -BeGreaterThan 20000
        (Get-Item (Join-Path $script:Captures 'message-dark.png')).Length | Should -BeGreaterThan 20000
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "light"), true' | Out-Null
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The messages module draws the result in the list' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$script:ReportUrl#shimlist&tab=messages"
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && window.__shim && window.__shim.list' 120
    }

    It 'places the result next to the first event, with a pill per family and the sentence after it' {
        $script:Loaded | Should -BeTrue
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row .msg-pill").length > 0' 60 | Should -BeTrue
        $s = Invoke-ExlJs $script:Edge @'
(() => ({ heads: [...document.querySelectorAll("#grid-head div")].map(d => d.textContent).slice(0, 4),
  cells: [...document.querySelectorAll("#spacer .grid-row")].map(r => { const p = r.querySelector(".msg-pill"); return p ? { pill: p.querySelector(".msg-label").textContent, tone: p.className.replace("msg-pill ", ""), sentence: r.querySelector(".msg-sentence")?.textContent ?? "", doubt: !!r.querySelector(".msg-doubt") } : null; }).filter(x => x) }))()
'@
        $s.heads[0] | Should -Be 'First event'
        $s.heads[1] | Should -Be 'Result'
        # Each row of the list has the pill, the tone and the doubt mark that its cells give, whatever its place.
        $expected = @{
            'to 31 mailboxes'                                        = @('Delivered', 'ok', $false)
            'to 1 of 3: rejected by a transport rule. 2 delivered'   = @('Not delivered', 'bad', $false)
            'to edge01.contoso.com. Its logs are not in this report' = @('Sent to Edge', 'out', $false)
            'to relay.example.net. Its logs are not collected'       = @('Sent to next hop', 'out', $false)
            'received; no later event'                               = @('No later event', 'unk', $false)
            'still in a queue on EXCH02 at the end of the logs'      = @('Pending', 'wait', $true)
            'automatic reply not sent outside the organization'      = @('Not sent, by design', 'des', $false)
            'relay denied for 10.30.9.50'                            = @('Refused (SMTP)', 'bad', $false)
            'delivered after a delay of 12 min (3 retries). Sent 3 times with this identifier' = @('Delivered', 'ok', $true)
        }
        @($s.cells).Count | Should -BeGreaterThan 3
        foreach ($c in @($s.cells)) {
            $e = $expected[$c.sentence]
            $e | Should -Not -BeNullOrEmpty -Because "the sentence '$($c.sentence)' of the row with the pill $($c.pill)"
            $c.pill | Should -Be $e[0] -Because $c.sentence
            $c.tone | Should -Be $e[1] -Because $c.sentence
            $c.doubt | Should -Be $e[2] -Because $c.sentence
        }
        @(@($s.cells).pill | Select-Object -Unique).Count | Should -BeGreaterThan 3
        @(Get-PageFaults).Count | Should -Be 0
        Invoke-ExlJs $script:Edge 'document.getElementById("viewport").scrollIntoView(), true' | Out-Null
        Save-ExlScreenshot $script:Edge (Join-Path $script:Captures 'messages-list-light.png')
    }

    It 'keeps the pill short: a host name is never in it' {
        $texts = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#spacer .msg-pill .msg-label")].map(p => p.textContent)'
        foreach ($t in @($texts)) { $t.Length | Should -BeLessThan 24; $t | Should -Not -Match '\.' }
    }
}

Describe 'The messages module in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=messages&$script:Days"
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && window.__shim' 120
    }

    It 'opens under the portal policy with no violation and no page exception' {
        $script:Loaded | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 0
    }

    It 'draws a message read from the API with the chronology the engine adds' {
        Open-Message 'rich'
        $s = Invoke-ExlJs $script:Edge '({ blocks: document.querySelectorAll("#detail-body .msg-hop").length, head: document.querySelector("#detail-body .msg-head p")?.textContent })'
        $s.blocks | Should -Be 4
        $s.head | Should -BeLike '*Not delivered to 1 of 34 recipients*'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'keeps the standard detail of a message when the portal sends no chronology' {
        Open-Message $null
        (Invoke-ExlJs $script:Edge '!!document.querySelector("#detail-body .msg-chrono")') | Should -BeFalse
        (Invoke-ExlJs $script:Edge '!!document.querySelector("#detail-body dl")') | Should -BeTrue
    }
}
