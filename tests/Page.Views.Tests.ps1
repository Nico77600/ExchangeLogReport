#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The views of the page in a real browser, static report and portal: the doors of the header, the row of views, the tab row of the open view, the
# address (view=, tab=) and Back. A hidden headless Microsoft Edge driven through the DevTools protocol (tests\support\Cdp.ps1) on synthetic logs that
# end at a fixed hour of the UTC day. Tagged Browser: skipped where Edge is not installed. Run it after the module is loaded and the engine
# initialised, like Serve.Page.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-views-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    # The synthetic logs span two days up to a fixed hour of the UTC day, not up to the hour of the run.
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:EndMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds() + 3600000

    function New-StaticReport([string]$Name, [bool]$Detailed, [bool]$Edge = $false) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $script:EndMs; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.Detailed = $Detailed; $q.Edge = $Edge; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    }
    $script:DetailedUrl = [Uri]::new((New-StaticReport 'detailed' $true).HtmlPath).AbsoluteUri
    $script:UsageUrl = [Uri]::new((New-StaticReport 'usage' $false).HtmlPath).AbsoluteUri
    $script:EdgeUrl = [Uri]::new((New-StaticReport 'edge' $true $true).HtmlPath).AbsoluteUri

    # The template folder with two modules that draw a view each (health, decommission), as the modules of the later lots do.
    $script:Templates = Join-Path $script:Work 'templates'
    Copy-Item -LiteralPath (Join-Path $script:Root 'templates') -Destination $script:Templates -Recurse
    $health = @'
(__exl.modules = __exl.modules || []).push({ name: "health", init(api) {
  const t = window.__probe = { calls: [], route: [], scope: [], api: Object.keys(api).sort() };
  api.addOverview("health", body => { t.calls.push("overview"); body.append(api.make("p", "probe-overview", "Overview of health")); }, { caption: "Probe overview caption." });
  api.addTab("probe-hours", "Hour by hour", { view: "health", caption: "Probe hours caption.", render(body) { t.calls.push("hours"); body.append(api.make("p", "probe-hours", "hours")); } });
  api.setDoor("health", { value: "6 h", note: "server hours over a threshold" });
  api.onRoute(r => t.route.push(`${r.view}/${r.sub}`));
  api.onScope(s => t.scope.push(`${s.server}|${s.user}`));
  t.nav = target => api.nav(target); t.back = () => api.back(); t.where = () => api.route(); t.scoped = () => api.scope();
} });
'@
    $decommission = @'
(__exl.modules = __exl.modules || []).push({ name: "decommission", init(api) {
  api.addOverview("decommission", body => { body.append(api.make("p", "probe-decom", "Servers to decommission")); });
  api.setDoor("decommission", { value: "1 / 2", note: "ready to remove" });
} });
'@
    foreach ($pair in @(@('health', $health), @('decommission', $decommission))) {
        [IO.File]::WriteAllText((Join-Path $script:Templates "Report.module.$($pair[0]).js"), ($pair[1] -replace "`r?`n", "`r`n"), [Text.UTF8Encoding]::new($false))
    }
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.EndMs = $script:EndMs; $q.StartMs = $q.EndMs - 5 * 86400000
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
    $q.TemplatePath = Join-Path $script:Templates 'Report.template.html'; $q.OutputFolder = Join-Path $script:Work 'probe'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:ProbeUrl = [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }
    # The same modules in an Edge Transport report: the module of the health view takes the place of the place holder.
    $q.Edge = $true; $q.EdgeServers = [string[]]@($script:Settings.Servers.Name); $q.OutputFolder = Join-Path $script:Work 'probe-edge'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:EdgeProbeUrl = [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }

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
    $last = [DateTimeOffset]::FromUnixTimeMilliseconds($script:EndMs - 3600000).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $script:Days = "day=$last&days=3"
    # The three days of the day bar in UTC, as the page asks for them.
    $first = [DateTime]::SpecifyKind([DateTime]::ParseExact($last, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture).AddDays(-2), [DateTimeKind]::Unspecified)
    $script:PortalFrom = [Uri]::EscapeDataString([TimeZoneInfo]::ConvertTimeToUtc($first, $script:Settings.Zone).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture))
    $script:PortalTo = [Uri]::EscapeDataString([TimeZoneInfo]::ConvertTimeToUtc($first.AddDays(3), $script:Settings.Zone).ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture))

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
        @($script:Edge.Events | Where-Object { ($_.method -eq 'Log.entryAdded' -and $_.params.entry.text -match 'Content Security Policy') -or $_.method -eq 'Runtime.exceptionThrown' })
    }
    # The row of views, the doors and the tab row of the open view, as one line each.
    $script:Read = @'
(() => {
  const on = b => b.classList.contains("active");
  return {
    views: [...document.querySelectorAll("#views .vbtn")].map(b => b.textContent + (b.getAttribute("aria-current") === "true" ? "*" : "")).join("|"),
    doors: [...document.querySelectorAll("#doors .door")].map(b => b.querySelector(".tile-label").textContent + (b.getAttribute("aria-current") === "true" ? "*" : "")).join("|"),
    tabs: [...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent + (on(b) ? "*" : "")).join("|"),
    tabRowHidden: document.getElementById("tabs").hidden,
    crumb: document.getElementById("crumb").hidden ? "" : document.getElementById("crumb").textContent,
    back: document.querySelector("#views .back").hidden ? "" : document.querySelector("#views .back").textContent,
    hash: location.hash
  };
})()
'@
    function Get-Views { Invoke-ExlJs $script:Edge $script:Read }
    function Open-View([string]$Name) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#views .vbtn')].find(b => b.textContent === '$Name').click(), true" | Out-Null }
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

Describe 'The views in a detailed static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:DetailedUrl
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 5' 120 | Should -BeTrue
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden' 120 | Should -BeTrue
    }

    It 'registers the six modules after the queues module, and the page opens under its policy: no violation, no exception, no module failure' {
        @(Get-PageFaults).Count | Should -Be 0
        $script = Invoke-ExlJs $script:Edge '[...document.scripts].map(s => s.textContent).join("\n")'
        $at = foreach ($name in 'queues', 'views', 'mailflow', 'clientaccess', 'usage', 'decommission', 'health') { $script.IndexOf("push({ name: `"$name`"", [StringComparison]::Ordinal) }
        $at | Should -Not -Contain -1
        @($at | Sort-Object) | Should -Be @($at)
        (Invoke-ExlJs $script:Edge '__exl.modules.length') | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 0
    }
    It 'opens on Mail flow: four views and four doors, the open one marked, no door and no button for a view with nothing in it' {
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow*|Client access|Usage|Health'
        $v.doors | Should -BeExactly 'Mail flow*|Client access|Usage|Health'
        $v.tabs | Should -Match '^Overview\*\|Mail statistics\|Messages\|SMTP clients\|Queues over time$'
        $v.crumb | Should -Be 'Mail flow'
        $v.back | Should -Be ''
        $v.hash | Should -Be '#view=mail&tab=overview'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].every(b => b.tagName === "BUTTON" && !b.disabled && b.title.startsWith("Open "))') | Should -BeTrue
        (Invoke-ExlJs $script:Edge '/decommission/i.test(document.getElementById("views").textContent + document.getElementById("doors").textContent)') | Should -BeFalse
    }
    It 'keeps the figures of the 3.2 header on the doors, and the others tiles in the Usage overview' {
        $text = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].map(b => b.querySelector("strong").textContent + " " + b.querySelector("small").textContent).join(" || ")'
        $text | Should -Match '^[\d,]+ messages \|\| [\d,]+ client requests \|\| \d+ / \d+ servers really used'
        $text | Should -Not -Match 'failed|unresolved|SMTP'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#doors .tile, #doors article").length') | Should -Be 4
    }
    It 'opens the Usage overview from its door: its tiles, the servers and the activity by day are in it, and the tab row has its two sub-views' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#doors .door:nth-child(3)").click(), true' | Out-Null
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow|Client access|Usage*|Health'
        $v.doors | Should -BeExactly 'Mail flow|Client access|Usage*|Health'
        $v.tabRowHidden | Should -BeFalse
        $v.tabs | Should -BeExactly 'Overview*|Trends|Modern against legacy authentication'
        $v.back | Should -Be "$([char]0x2190) Back to Mail flow"
        $v.hash | Should -Be '#view=usage&tab=overview'
        $state = Invoke-ExlJs $script:Edge '(() => { const p = document.getElementById("tab-panel-overview-usage"); return { shown: !p.hidden, users: !!document.getElementById("metric-users-tile"), oauth: !!document.getElementById("metric-auth-tile"), servers: !!p.querySelector("#servers-block"), activity: !!p.querySelector("#activity-block"), cards: p.querySelectorAll("#cards .card").length, bars: p.querySelectorAll("#chart rect").length, above: !!document.querySelector("#top-panels #servers-block") }; })()'
        $state.shown | Should -BeTrue
        $state.users | Should -BeFalse
        $state.oauth | Should -BeFalse
        $state.servers | Should -BeTrue
        $state.activity | Should -BeTrue
        $state.cards | Should -BeGreaterThan 0
        $state.bars | Should -BeGreaterThan 0
        $state.above | Should -BeFalse
    }
    It 'goes to a detail with a door and comes back with Back, to the place and the filters it left' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#doors .door:nth-child(2)").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-client .ca-tile").length > 0' 60 | Should -BeTrue
        $v = Get-Views
        $v.tabs | Should -Match '^Overview\*\|Protocol statistics\|Client sessions\d*\|Failed and slow requests\d*\|Users and devices\d*\|Operations\d*\|Authentication\d*$'
        $v.back | Should -Be "$([char]0x2190) Back to Usage"
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow|Client access|Usage*|Health'
        $v.back | Should -Be "$([char]0x2190) Back to Mail flow"
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").focus(), document.querySelector("#views .back").click(), true' | Out-Null
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow*|Client access|Usage|Health'
        $v.back | Should -Be ''
        (Invoke-ExlJs $script:Edge 'document.activeElement.classList.contains("vbtn") && document.activeElement.classList.contains("active")') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-overview-mail").hidden') | Should -BeFalse
    }
    It 'restores the search and the sort of a list when Back returns to it' {
        Open-View 'Client access'
        Open-Sub 'Operations'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const i = document.querySelector("#filters input[type=search]"); i.value = "Mapi"; i.dispatchEvent(new Event("input", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge '/mapi/i.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        Open-View 'Usage'
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelector("#tabs button.active").firstChild.textContent === "Operations" && /mapi/i.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#filters input[type=search]").value') | Should -Be 'Mapi'
    }
    It 'keeps the 40 last places only' {
        Open-View 'Mail flow'
        $click = '(() => { const d = [...document.querySelectorAll("#doors .door")]; for (let i = 0; i < 45; i++) d[i % 2 === 0 ? 2 : 0].click(); let n = 0; const b = document.querySelector("#views .back"); while (!b.hidden && n < 100) { b.click(); n++; } return n; })()'
        (Invoke-ExlJs $script:Edge $click) | Should -Be 40
    }
    It 'opens the right view from an address of 3.2 (tab= alone) and from the new one (view= and tab=)' {
        foreach ($case in @(@('tab=users', 'Client access*', 'Users and devices'), @('tab=queues', 'Mail flow*', 'Queues over time'), @('tab=authentication', 'Client access*', 'Authentication'), @('view=usage&tab=overview', 'Usage*', ''), @('view=client', 'Client access*', 'Overview'))) {
            Open-Fresh "$($script:DetailedUrl)#$($case[0])"
            Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") || !document.getElementById("tab-panel-overview-usage").hidden' 120 | Should -BeTrue
            $v = Get-Views
            ($v.views -split '\|') | Should -Contain $case[1]
            if ($case[2]) { $v.tabs | Should -Match ([regex]::Escape($case[2]) + '\d*\*') }
        }
    }
    It 'reaches every table and panel of 3.2 from its view, and the three 3.2 tiles that moved' {
        Open-Fresh $script:DetailedUrl
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden' 120 | Should -BeTrue
        $names = [ordered]@{ 'Mail flow' = @('Overview', 'Mail statistics', 'Messages', 'SMTP clients', 'Queues over time'); 'Client access' = @('Overview', 'Protocol statistics', 'Client sessions', 'Failed and slow requests', 'Users and devices', 'Operations', 'Authentication') }
        foreach ($view in $names.Keys) {
            Open-View $view
            foreach ($sub in $names[$view]) {
                Open-Sub $sub
                Wait-ExlJs $script:Edge "(document.querySelector('#tabs button.active') || {}).firstChild && document.querySelector('#tabs button.active').firstChild.textContent === '$sub'" 30 | Should -BeTrue -Because "$view then $sub"
            }
        }
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The views in a usage static report' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'opens on the Usage overview, with the same doors' {
        Open-Fresh $script:UsageUrl
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#cards .card").length > 0 && document.getElementById("progress").hidden' 120 | Should -BeTrue
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow|Client access|Usage*|Health'
        $v.hash | Should -Be '#view=usage&tab=overview'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The Usage view in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
        Open-Fresh "$script:DetailedUrl#view=usage&tab=overview"
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".us-tile").length === 3 && document.getElementById("progress").hidden && !document.querySelector(".us-tile strong").textContent.includes("...")' 120 | Should -BeTrue
        $script:Figures = Invoke-ExlJs $script:Edge 'JSON.stringify(JSON.parse(document.getElementById("report-meta").textContent).ext.views.usage)' | ConvertFrom-Json
        $script:Tiles = { Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".us-tile")].map(t => t.querySelector(".us-label").textContent + "|" + t.querySelector("strong").textContent + "|" + t.querySelector("small").textContent + "|" + t.disabled).join("||")' }
        $script:Grid = @'
(() => {
  const heads = [...document.querySelectorAll("#grid-head div")].map(h => h.textContent), lines = [...document.querySelectorAll("#spacer .grid-row")];
  return { heads, rows: lines.map(r => [...r.children].map(c => c.textContent)) };
})()
'@
    }

    It 'draws three tiles from the figures of the engine, and has no tile of 3.2 left in the page' {
        $u = $script:Figures
        $u.available | Should -BeTrue
        $tiles = (& $script:Tiles) -split '\|\|'
        $tiles.Count | Should -Be 3
        $tiles[0] | Should -BeExactly "Real users|$($u.users.ToString('N0', [Globalization.CultureInfo]::InvariantCulture))|System mailboxes and probes excluded|false"
        $tiles[1] | Should -Match "^Users on legacy authentication\|$($u.authentication.legacy) / $($u.users)\|Basic $($u.authentication.basic) .* NTLM or Negotiate $($u.authentication.ntlm) .* Kerberos $($u.authentication.kerberos)\|false$"
        $tiles[2] | Should -Match "^Users on old protocols\|$($u.old.users)\|Outlook Anywhere \(RpcHttp\) or IMAP4\|(true|false)$"
        (Invoke-ExlJs $script:Edge '!document.querySelector("#tab-panel-overview-usage .metrics.legacy")') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector("#tab-panel-overview-usage .us-tiles")).display') | Should -BeExactly 'grid'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-usage").firstElementChild.classList.contains("us-tiles")') | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens Users and devices from the first tile, Modern against legacy authentication from the second and the users of the old protocols from the third, each with Back' {
        Invoke-ExlJs $script:Edge 'document.querySelectorAll(".us-tile")[0].click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'location.hash === "#view=client&tab=users"' 60 | Should -BeTrue
        (Get-Views).back | Should -Be "$([char]0x2190) Back to Usage"
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        (Get-Views).hash | Should -Be '#view=usage&tab=overview'
        Invoke-ExlJs $script:Edge 'document.querySelectorAll(".us-tile")[1].click(), true' | Out-Null
        $v = Get-Views
        $v.hash | Should -Be '#view=usage&tab=adoption'
        $v.tabs | Should -BeExactly 'Overview|Trends|Modern against legacy authentication*'
        $v.crumb | Should -Be "Usage $([char]0x203A) Modern against legacy authentication"
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        $script:Figures.old.users | Should -BeGreaterThan 0
        Invoke-ExlJs $script:Edge 'document.querySelectorAll(".us-tile")[2].click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelectorAll("#spacer .grid-row").length > 0' 60 | Should -BeTrue
        $grid = Invoke-ExlJs $script:Edge $script:Grid
        $at = [array]::IndexOf(@($grid.heads), 'Protocols')
        $at | Should -BeGreaterOrEqual 0
        @($grid.rows).Count | Should -Be $script:Figures.old.users
        foreach ($row in $grid.rows) { $row[$at] | Should -Match 'RpcHttp|Imap4' }
        Wait-ExlJs $script:Edge '/^#view=client&tab=users&m\.Protocols=/.test(location.hash)' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
    }
    It 'draws Modern against legacy authentication: the users, the legacy breakdown that opens its rows, and each protocol' {
        Open-Sub 'Modern against legacy authentication' 
        $u = $script:Figures
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-adoption .us-row").length > 1' 30 | Should -BeTrue
        $rows = (Invoke-ExlJs $script:Edge 'JSON.stringify([...document.querySelectorAll("#tab-panel-adoption .us-row")].map(r => r.querySelector(".us-name").textContent + "|" + r.querySelector(".us-n").textContent))' | ConvertFrom-Json)
        $rows[0] | Should -BeExactly "Modern|$($u.authentication.modern)"
        $rows[1] | Should -BeExactly "Legacy|$($u.authentication.legacy)"
        @($rows).Count | Should -Be (2 + @($u.protocols.PSObject.Properties).Count)
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-caption").textContent') | Should -Match '^Modern authentication is OAuth, a token\. Legacy authentication is Windows authentication \(Kerberos, NTLM, Negotiate\) and Basic'
        $legacy = Invoke-ExlJs $script:Edge 'JSON.stringify([...document.querySelectorAll("#tab-panel-adoption .us-table tr")].slice(1).map(r => r.firstChild.firstChild.textContent + "|" + r.lastChild.textContent + "|" + r.classList.contains("us-open")))' | ConvertFrom-Json
        $legacy[0] | Should -BeExactly "Basic|$($u.authentication.basic)|$(([int]$u.authentication.basic -gt 0).ToString().ToLowerInvariant())"
        $legacy[1] | Should -Match '^NTLM or Negotiate\|'
        $legacy[2] | Should -Match '^Kerberos\|'
        # A protocol opens its rows in Authentication.
        Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-adoption button.us-row").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelector("#tabs button.active").firstChild.textContent === "Authentication" && document.querySelectorAll("#spacer .grid-row").length > 0' 60 | Should -BeTrue
        $grid = Invoke-ExlJs $script:Edge $script:Grid
        $first = (@($u.protocols.PSObject.Properties) | Select-Object -First 1).Name
        foreach ($row in $grid.rows) { $row[0] | Should -BeExactly $first }
        Wait-ExlJs $script:Edge '/^#view=client&tab=authentication&m\.Protocol=/.test(location.hash)' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'adds the column Modern or legacy to the Authentication table in the page, after Authentication, with the rule of the engine, and a list of its values above the grid' {
        Open-Fresh "$script:DetailedUrl#view=client&tab=authentication"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && document.getElementById("progress").hidden' 120 | Should -BeTrue
        $grid = Invoke-ExlJs $script:Edge $script:Grid
        $heads = @($grid.heads)
        $heads[0..3] | Should -Be @('Protocol', 'Authentication', 'Modern or legacy', 'OAuth possible')
        $group = $script:Assembly.GetType('ExchangeLogReport.AuthenticationGroups', $true).GetMethod('Group', [Reflection.BindingFlags]'NonPublic,Static')
        @($grid.rows).Count | Should -BeGreaterThan 3
        foreach ($row in $grid.rows) { $row[2] | Should -BeExactly $group.Invoke($null, @($row[1])) -Because "$($row[0]) $($row[1])" }
        @($grid.rows | ForEach-Object { $_[2] } | Sort-Object -Unique) | Should -Contain 'Legacy'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".grid-filter .multi-button")].length') | Should -BeGreaterOrEqual 4
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'sorts the page rule as the engine does, for every spelling of a value' {
        $module = Get-Content -LiteralPath (Join-Path $script:Root 'templates\Report.module.usage.js') -Raw
        $rule = ([regex]::Match($module, '(?m)^\s*const GROUPS = .*$').Value + [regex]::Match($module, '(?m)^\s*const groupOf = .*$').Value)
        $rule | Should -Match 'groupOf'
        $cases = 'OAuth', 'oauth', 'OAUTH', 'Bearer', 'OAuth2', ' OAuth ', 'Kerberos', 'KERBEROS', 'NTLM', 'ntlm', 'Negotiate', 'negotiate', 'Basic', 'BASIC', 'LiveIdBasic', '', '   ', 'Unknown', 'Forms', 'FBA', 'Certificate', 'ADFS', 'Anonymous', 'Digest', 'NegotiateEx'
        $list = ($cases | ForEach-Object { "'" + $_ + "'" }) -join ','
        $inPage = Invoke-ExlJs $script:Edge "(() => { $rule return JSON.stringify([$list].map(groupOf)); })()" | ConvertFrom-Json
        $group = $script:Assembly.GetType('ExchangeLogReport.AuthenticationGroups', $true).GetMethod('Group', [Reflection.BindingFlags]'NonPublic,Static')
        for ($i = 0; $i -lt $cases.Count; $i++) { $inPage[$i] | Should -BeExactly $group.Invoke($null, @($cases[$i])) -Because "'$($cases[$i])'" }
    }
}

Describe 'The trends of the Usage view in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
    function Get-WeekTables([string]$Tab) {
        Invoke-ExlJs $script:Edge "JSON.stringify([...document.querySelectorAll('#tab-panel-$Tab .us-panel')].map(p => ({ title: p.querySelector('h3').textContent, charts: p.querySelectorAll('svg.us-ch').length, dots: p.querySelectorAll('circle.us-dot').length, partialBars: p.querySelectorAll('rect.us-bar.partial').length, rows: [...p.querySelectorAll('table.us-figures tr')].map(r => [...r.children].map(c => c.textContent)) })))" | ConvertFrom-Json
    }
    function Format-Count($Value) { if ($null -eq $Value) { '-' } else { ([long]$Value).ToString('N0', [Globalization.CultureInfo]::InvariantCulture) } }
    function Assert-WeekTable($Table, $Weeks, [string[]]$Names, $Columns) {
        @($Table.rows).Count | Should -Be (1 + @($Weeks).Count)
        (@($Table.rows[0]) -join '|') | Should -BeExactly ((@('Week') + $Names) -join '|')
        for ($i = 0; $i -lt @($Weeks).Count; $i++) {
            $row = @($Table.rows[$i + 1])
            $row[0] | Should -BeExactly "$($Weeks[$i].iso)$(if ($Weeks[$i].partial) { ' *' })"
            for ($c = 0; $c -lt $Columns.Count; $c++) { $row[$c + 1] | Should -BeExactly (Format-Count $Columns[$c][$i]) -Because "week $($Weeks[$i].iso), $($Names[$c])" }
        }
    }
    }
    It 'draws a chart and a table of figures for the users of each server, the requests and the messages, as the weeks of the description say, and marks the partial weeks' {
        Open-Fresh "$script:DetailedUrl#view=usage&tab=trends"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-trends svg.us-ch").length === 3 && document.getElementById("progress").hidden' 120 | Should -BeTrue
        $t = Invoke-ExlJs $script:Edge 'JSON.stringify(JSON.parse(document.getElementById("report-meta").textContent).ext.views.trends)' | ConvertFrom-Json
        $t.available | Should -BeTrue
        $weeks = @($t.weeks)
        $weeks.Count | Should -BeGreaterThan 0
        @($weeks | Where-Object partial).Count | Should -BeGreaterThan 0
        $tables = Get-WeekTables 'trends'
        $tables.Count | Should -Be 3
        $tables[0].title | Should -BeExactly 'Real users per server and week'
        Assert-WeekTable $tables[0] $weeks @($t.servers | ForEach-Object { $_.name }) @($t.servers | ForEach-Object { , @($_.users) })
        Assert-WeekTable $tables[1] $weeks @('Client requests per week') @(, @($weeks | ForEach-Object { $_.requests }))
        Assert-WeekTable $tables[2] $weeks @('Messages per week') @(, @($weeks | ForEach-Object { $_.messages }))
        $tables[0].dots | Should -BeGreaterThan 0
        $tables[1].partialBars | Should -Be @($weeks | Where-Object { $_.partial -and $_.requests -gt 0 }).Count
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-caption").textContent') | Should -Match '^Week by week, from the daily usage kept in the database'
        (Get-Views).crumb | Should -Be "Usage $([char]0x203A) Trends"
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the trend of Modern against legacy authentication in its sub-view, from the same weeks' {
        Open-Fresh "$script:DetailedUrl#view=usage&tab=adoption"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-adoption svg.us-ch").length === 1 && document.getElementById("progress").hidden' 120 | Should -BeTrue
        $t = Invoke-ExlJs $script:Edge 'JSON.stringify(JSON.parse(document.getElementById("report-meta").textContent).ext.views.trends)' | ConvertFrom-Json
        $weeks = @($t.weeks)
        $trend = (Get-WeekTables 'adoption') | Where-Object { $_.title -eq 'Trend' }
        $trend.charts | Should -Be 1
        Assert-WeekTable $trend $weeks @('Modern', 'Legacy', 'of which Basic') @(@($weeks | ForEach-Object { $_.modern }), @($weeks | ForEach-Object { $_.legacy }), @($weeks | ForEach-Object { $_.basic }))
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-adoption .us-two > .us-panel").length') | Should -Be 2
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The views in an Edge Transport static report' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'has two views, Mail flow and Health, with one door each, no tile of 3.2, no Servers cards above the views and no User filter' {
        Open-Fresh $script:EdgeUrl
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelector("#tabs button.active")' 120 | Should -BeTrue
        $state = Invoke-ExlJs $script:Edge '({ views: [...document.querySelectorAll("#views .vbtn")].map(b => b.textContent).join("|"), doors: [...document.querySelectorAll("#doors .door")].map(b => b.querySelector(".tile-label").textContent).join("|"), articles: document.querySelectorAll("#doors article.tile").length, servers: document.getElementById("servers-block").hidden, activity: document.getElementById("activity-block").hidden, user: document.getElementById("scope-user-label").hidden, server: !document.getElementById("scope-server").closest("label").hidden })'
        $state.views | Should -BeExactly 'Mail flow|Health'
        $state.doors | Should -BeExactly 'Mail flow|Health'
        $state.articles | Should -Be 0
        $state.servers | Should -BeTrue
        $state.activity | Should -BeTrue
        $state.user | Should -BeTrue
        $state.server | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens the Health view of Edge servers with Overview, Hour by hour, Counters and What the data covers, and no Databases or place holder' {
        Open-View 'Health'
        $v = Get-Views
        $v.hash | Should -Be '#view=health&tab=overview'
        $v.tabs | Should -BeExactly 'Overview*|Hour by hour|Counters|What the data covers'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panels .tab-panel")].filter(p => /being built/.test(p.textContent)).length') | Should -Be 0
        Open-View 'Mail flow'
        (Invoke-ExlJs $script:Edge 'document.getElementById("doors").querySelectorAll(".door").length') | Should -Be 2
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'replaces the place holder when a module draws the Health view, and keeps one Overview in it' {
        Open-Fresh $script:EdgeProbeUrl
        Wait-ExlJs $script:Edge 'window.__probe && document.getElementById("progress").hidden' 120 | Should -BeTrue
        Open-View 'Health'
        $v = Get-Views
        $v.tabs | Should -BeExactly 'Overview*|Hour by hour'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panels .tab-panel:not([hidden])").textContent') | Should -Be 'Overview of health'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panels .tab-panel")].filter(p => /being built/.test(p.textContent)).length') | Should -Be 0
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'A module that draws a view' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ProbeUrl
        Wait-ExlJs $script:Edge 'window.__probe && document.getElementById("progress").hidden' 120 | Should -BeTrue
    }

    It 'gets a door and a button for its view once it registers a sub-view, the fifth in its slot' {
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow*|Client access|Usage|Health|Servers to decommission'
        $v.doors | Should -BeExactly 'Mail flow*|Client access|Usage|Health|Servers to decommission'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].slice(3).map(b => b.querySelector("strong").textContent + " " + b.querySelector("small").textContent).join(" || ")') | Should -BeExactly '6 h server hours over a threshold || 1 / 2 ready to remove'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'gives the module the members of the api for the views, and draws its overview first and once, with its caption' {
        $members = @(Invoke-ExlJs $script:Edge 'window.__probe.api')
        foreach ($name in 'addOverview', 'adoptLegacy', 'setDoor', 'nav', 'back', 'route', 'onRoute', 'scope', 'onScope') { $members | Should -Contain $name }
        Open-View 'Health'
        $v = Get-Views
        $v.tabs | Should -BeExactly 'Overview*|Hour by hour'
        $v.hash | Should -Be '#view=health&tab=overview'
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-caption").textContent') | Should -BeExactly 'Probe overview caption.'
        Open-Sub 'Hour by hour'
        Open-Sub 'Overview'
        (Invoke-ExlJs $script:Edge 'window.__probe.calls.join(",")') | Should -BeExactly 'overview,hours'
        (Invoke-ExlJs $script:Edge 'window.__probe.route.join(",")') | Should -BeExactly 'health/overview,health/probe-hours,health/overview'
    }
    It 'opens a place from the module and goes back, and says the scope of the page' {
        Invoke-ExlJs $script:Edge 'window.__probe.nav({ view: "usage" }), true' | Out-Null
        (Get-Views).views | Should -BeExactly 'Mail flow|Client access|Usage*|Health|Servers to decommission'
        (Invoke-ExlJs $script:Edge 'window.__probe.nav({ view: "health", sub: "probe-hours" })') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'window.__probe.nav({ view: "health", sub: "nothing" })') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__probe.where())') | Should -BeExactly '{"view":"health","sub":"probe-hours"}'
        Invoke-ExlJs $script:Edge 'window.__probe.back(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__probe.where())') | Should -BeExactly '{"view":"usage","sub":"overview"}'
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = "DEMO01"; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        (Invoke-ExlJs $script:Edge 'window.__probe.scope.join(",")') | Should -BeExactly 'DEMO01|'
        (Invoke-ExlJs $script:Edge 'JSON.stringify(window.__probe.scoped())') | Should -Match '"server":"DEMO01","user":""'
    }
}

Describe 'The scope bar of a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:DetailedUrl
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#cards .card").length > 0' 120 | Should -BeTrue
    }

    It 'is one bar under the header with the period, the server and the user, and the period is no longer in the tab block' {
        $state = Invoke-ExlJs $script:Edge '({ shown: !document.getElementById("scope-bar").hidden, next: document.querySelector("header").nextElementSibling.id, labels: [...document.querySelectorAll("#scope-bar label")].map(l => l.firstChild.textContent).join("|"), servers: [...document.querySelectorAll("#scope-server option")].map(o => o.textContent).join("|"), inData: !!document.querySelector("#data #period-from"), clear: !!document.getElementById("clear-period"), portal: !!document.getElementById("day-bar") })'
        $state.shown | Should -BeTrue
        $state.next | Should -Be 'scope-bar'
        $state.labels | Should -BeExactly 'From|To|Server|User'
        $state.servers | Should -BeExactly 'All servers|DEMO01|DEMO02|DEMO03'
        $state.inData | Should -BeFalse
        $state.clear | Should -BeTrue
        $state.portal | Should -BeFalse
    }
    It 'narrows the server cards and says what it does not narrow' {
        Open-View 'Usage'
        $set = '(() => { const s = document.getElementById("scope-server"); s.value = "DEMO01"; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()'
        Invoke-ExlJs $script:Edge $set | Out-Null
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#cards .card")].filter(c => !c.hidden).map(c => c.querySelector("strong").textContent).join(",")') | Should -BeExactly 'DEMO01'
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-note").textContent') | Should -Match 'cover all servers of the report'
        (Invoke-ExlJs $script:Edge 'location.hash') | Should -Be '#view=usage&tab=overview&server=DEMO01'
        (Invoke-ExlJs $script:Edge 'document.getElementById("crumb").textContent') | Should -Be "Usage $([char]0xB7) DEMO01"
    }
    It 'narrows a list to the server and says so in the result line, and to the rows of a user' {
        Open-View 'Client access'
        Open-Sub 'Client sessions'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && /server DEMO01/.test(document.getElementById("result-state").textContent)' 60 | Should -BeTrue
        $line = Invoke-ExlJs $script:Edge 'document.getElementById("result-state").textContent'
        $line | Should -Match '^\d+ of \d+ rows - server DEMO01'
        [int]($line -replace '^(\d+) of .*', '$1') | Should -BeLessThan ([int]($line -replace '^\d+ of (\d+) rows.*', '$1'))
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#spacer .grid-row")].every(r => /DEMO01/.test(r.textContent))') | Should -BeTrue
        $user = Invoke-ExlJs $script:Edge '(() => { const h = [...document.querySelectorAll("#grid-head > div")].findIndex(d => d.textContent === "User"); return document.querySelector("#spacer .grid-row").children[h].textContent; })()'
        $user | Should -Not -BeNullOrEmpty
        $userJs = $user | ConvertTo-Json -Compress
        Invoke-ExlJs $script:Edge "(() => { const u = document.getElementById('scope-user'); u.value = $userJs; u.dispatchEvent(new Event('change', { bubbles: true })); return true; })()" | Out-Null
        Wait-ExlJs $script:Edge '/user contains/.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge "(() => { const h = [...document.querySelectorAll('#grid-head > div')].findIndex(d => d.textContent === 'User'); return [...document.querySelectorAll('#spacer .grid-row')].every(r => r.children[h].textContent === $userJs); })()") | Should -BeTrue
        Wait-ExlJs $script:Edge '/server=DEMO01&user=/.test(location.hash)' 30 | Should -BeTrue
    }
    It 'keeps its scope when Back returns to a place, and clears with the choice All servers and an empty user' {
        Open-View 'Mail flow'
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-server").value') | Should -Be 'DEMO01'
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-user").value') | Should -Not -BeNullOrEmpty
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"), u = document.getElementById("scope-user"); s.value = ""; u.value = ""; s.dispatchEvent(new Event("change", { bubbles: true })); u.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge '!/server|user contains/.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-note").textContent') | Should -BeExactly ''
    }
    It 'restores the scope from the address, whatever the case of the server' {
        Open-Fresh "$($script:DetailedUrl)#view=client&tab=sessions&server=demo02"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && /server DEMO02/.test(document.getElementById("result-state").textContent)' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-server").value') | Should -Be 'DEMO02'
        (Invoke-ExlJs $script:Edge 'document.getElementById("crumb").textContent') | Should -Match "$([char]0xB7) DEMO02"
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'Filters set by a link' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ProbeUrl
        Wait-ExlJs $script:Edge 'window.__probe && document.getElementById("progress").hidden' 120 | Should -BeTrue
        $script:Chips = '[...document.querySelectorAll("#xchips .server-chip")].map(c => c.firstChild.textContent).join("|")'
        $script:Line = 'document.getElementById("result-state").textContent'
        function Wait-Rows { Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && !/Loading/.test(document.getElementById("result-state").textContent)' 60 | Should -BeTrue }
    }

    It 'opens a list with a filter of its own, shown as a chip and named in the result line, and ANDs it with the search of the controls' {
        Invoke-ExlJs $script:Edge 'window.__probe.nav({ view: "client", sub: "sessions", extra: [{ label: "Server DEMO01", q: "server:=DEMO01" }] }), true' | Out-Null
        Wait-Rows
        (Invoke-ExlJs $script:Edge $script:Chips) | Should -BeExactly 'Server DEMO01'
        $line = Invoke-ExlJs $script:Edge $script:Line
        $line | Should -Match '^\d+ of \d+ rows - Server DEMO01$'
        $all = [int]($line -replace '^\d+ of (\d+) rows.*', '$1'); $one = [int]($line -replace '^(\d+) of .*', '$1')
        $one | Should -BeLessThan $all
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#spacer .grid-row")].every(r => /DEMO01/.test(r.textContent))') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#xchips button").getAttribute("aria-label")') | Should -BeExactly 'Remove the filter: Server DEMO01'
        Wait-ExlJs $script:Edge '/xq=Server/.test(location.hash)' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const i = document.querySelector("#filters input[type=search]"); i.value = "protocol:mapi"; i.dispatchEvent(new Event("input", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge '/protocol:mapi; Server DEMO01/.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
    }
    It 'reads the field server of the search box as the chip does, on the front ends and the back ends' {
        Invoke-ExlJs $script:Edge 'document.getElementById("clear-filters").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '!/Server DEMO01/.test(document.getElementById("result-state").textContent) && document.getElementById("xchips").children.length === 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const i = document.querySelector("#filters input[type=search]"); i.value = "server:=DEMO01"; i.dispatchEvent(new Event("input", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge '/server:=DEMO01/.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        $line = Invoke-ExlJs $script:Edge $script:Line
        $line | Should -Match '^\d+ of \d+ rows - server:=DEMO01$'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#spacer .grid-row")].every(r => /DEMO01/.test(r.textContent))') | Should -BeTrue
    }
    It 'removes a chip with its button and keeps the others, and restores the chips and the search when Back returns to the list' {
        Invoke-ExlJs $script:Edge 'window.__probe.nav({ view: "client", sub: "sessions", extra: [{ label: "Server DEMO01", q: "server:=DEMO01" }, { label: "Protocol Mapi", q: "protocol:=mapi" }], sort: ["Requests", -1] }), true' | Out-Null
        Wait-ExlJs $script:Edge '/Server DEMO01; Protocol Mapi/.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge $script:Chips) | Should -BeExactly 'Server DEMO01|Protocol Mapi'
        Open-Sub 'Operations'
        Wait-Rows
        (Invoke-ExlJs $script:Edge 'document.getElementById("xchips").children.length') | Should -Be 0
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Wait-Rows
        (Invoke-ExlJs $script:Edge $script:Chips) | Should -BeExactly 'Server DEMO01|Protocol Mapi'
        Invoke-ExlJs $script:Edge 'document.querySelector("#xchips .server-chip button").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '/ - Protocol Mapi$/.test(document.getElementById("result-state").textContent)' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge $script:Chips) | Should -BeExactly 'Protocol Mapi'
    }
    It 'opens from an address that carries a chip, draws a label as text, and keeps six chips of at most 120 and 100 characters' {
        $label = [uri]::EscapeDataString('<img src=x onerror=alert(1)>')
        $many = (1..8 | ForEach-Object { "&xq=" + [uri]::EscapeDataString("Chip $_`tuser:zz$_") }) -join ''
        Open-Fresh "$($script:ProbeUrl)#view=client&tab=sessions&xq=$label%09server%3A%3DDEMO01$many"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#spacer .grid-row, #empty:not([hidden])").length > 0' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#xchips .server-chip").length') | Should -Be 6
        (Invoke-ExlJs $script:Edge 'document.querySelector("#xchips .server-chip").firstChild.textContent') | Should -BeExactly '<img src=x onerror=alert(1)>'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#xchips img").length') | Should -Be 0
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The trends of the Usage view in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
    function Get-WeekTables([string]$Tab) {
        Invoke-ExlJs $script:Edge "JSON.stringify([...document.querySelectorAll('#tab-panel-$Tab .us-panel')].map(p => ({ title: p.querySelector('h3').textContent, charts: p.querySelectorAll('svg.us-ch').length, dots: p.querySelectorAll('circle.us-dot').length, partialBars: p.querySelectorAll('rect.us-bar.partial').length, rows: [...p.querySelectorAll('table.us-figures tr')].map(r => [...r.children].map(c => c.textContent)) })))" | ConvertFrom-Json
    }
    function Format-Count($Value) { if ($null -eq $Value) { '-' } else { ([long]$Value).ToString('N0', [Globalization.CultureInfo]::InvariantCulture) } }
    function Assert-WeekTable($Table, $Weeks, [string[]]$Names, $Columns) {
        @($Table.rows).Count | Should -Be (1 + @($Weeks).Count)
        (@($Table.rows[0]) -join '|') | Should -BeExactly ((@('Week') + $Names) -join '|')
        for ($i = 0; $i -lt @($Weeks).Count; $i++) {
            $row = @($Table.rows[$i + 1])
            $row[0] | Should -BeExactly "$($Weeks[$i].iso)$(if ($Weeks[$i].partial) { ' *' })"
            for ($c = 0; $c -lt $Columns.Count; $c++) { $row[$c + 1] | Should -BeExactly (Format-Count $Columns[$c][$i]) -Because "week $($Weeks[$i].iso), $($Names[$c])" }
        }
    }
    }
    It 'draws the weeks of /api/usage/trends for the day bar, in Trends and in the trend of Modern against legacy authentication' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=usage&tab=trends&$($script:Days)"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-trends svg.us-ch").length === 3' 120 | Should -BeTrue
        $t = Invoke-RestMethod -Uri "$($script:Portal.Url)/api/usage/trends?from=$($script:PortalFrom)&to=$($script:PortalTo)" -Headers @{ 'X-Portal-Token' = $script:Portal.Token }
        $t.available | Should -BeTrue
        $weeks = @($t.weeks)
        $tables = Get-WeekTables 'trends'
        Assert-WeekTable $tables[0] $weeks @($t.servers | ForEach-Object { $_.name }) @($t.servers | ForEach-Object { , @($_.users) })
        Assert-WeekTable $tables[1] $weeks @('Client requests per week') @(, @($weeks | ForEach-Object { $_.requests }))
        Assert-WeekTable $tables[2] $weeks @('Messages per week') @(, @($weeks | ForEach-Object { $_.messages }))
        Open-Sub 'Modern against legacy authentication'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-adoption svg.us-ch").length === 1' 60 | Should -BeTrue
        $trend = (Get-WeekTables 'adoption') | Where-Object { $_.title -eq 'Trend' }
        Assert-WeekTable $trend $weeks @('Modern', 'Legacy', 'of which Basic') @(@($weeks | ForEach-Object { $_.modern }), @($weeks | ForEach-Object { $_.legacy }), @($weeks | ForEach-Object { $_.basic }))
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'reads the weeks only when a sub-view that draws them opens' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=usage&tab=overview&$($script:Days)"
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".us-tile").length === 3 && !document.querySelector(".us-tile strong").textContent.includes("...")' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'performance.getEntriesByType("resource").some(e => e.name.includes("/api/usage/trends"))') | Should -BeFalse
        Open-Sub 'Trends'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-trends svg.us-ch").length === 3' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'performance.getEntriesByType("resource").filter(e => e.name.includes("/api/usage/trends")).length') | Should -Be 1
    }
}

Describe 'The views in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'opens on Mail flow, goes to Client access with a door and comes back with Back' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&$($script:Days)"
        Wait-ExlJs $script:Edge 'document.getElementById("day-bar") && document.querySelectorAll("#doors .door").length === 4' 120 | Should -BeTrue
        $v = Get-Views
        $v.views | Should -BeExactly 'Mail flow*|Client access|Usage|Health'
        $v.hash | Should -Match '^#view=mail&tab=overview'
        Invoke-ExlJs $script:Edge 'document.querySelector("#doors .door:nth-child(2)").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active") && document.querySelectorAll("#tab-panel-overview-client .ca-tile").length > 0' 120 | Should -BeTrue
        (Get-Views).tabs | Should -Match '^Overview'
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        (Get-Views).views | Should -BeExactly 'Mail flow*|Client access|Usage|Health'
        (Invoke-ExlJs $script:Edge 'document.getElementById("day-bar").getBoundingClientRect().top < document.getElementById("views").getBoundingClientRect().top') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-bar").hidden') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("day-bar").getAttribute("aria-label")') | Should -Be 'Scope'
        (Invoke-ExlJs $script:Edge '!!document.getElementById("day-server") && !!document.getElementById("day-user")') | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'draws the Usage overview and the sub-view from /api/views/usage, for the days of the day bar, and adds the column Modern or legacy to Authentication' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=usage&tab=overview&$($script:Days)"
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".us-tile").length === 3 && !document.querySelector(".us-tile strong").textContent.includes("...")' 120 | Should -BeTrue
        $answer = Invoke-RestMethod -Uri "$($script:Portal.Url)/api/views/usage?from=$($script:PortalFrom)&to=$($script:PortalTo)" -Headers @{ 'X-Portal-Token' = $script:Portal.Token }
        $answer.available | Should -BeTrue
        $tiles = (Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".us-tile")].map(t => t.querySelector("strong").textContent).join("|")') -split '\|'
        $tiles[1] | Should -BeExactly "$($answer.authentication.legacy) / $($answer.users)"
        [int]($tiles[2] -replace ',', '') | Should -Be $answer.old.users
        (Get-Views).tabs | Should -BeExactly 'Overview*|Trends|Modern against legacy authentication'
        Open-Sub 'Modern against legacy authentication'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-adoption .us-row").length > 1' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-adoption .us-row .us-n").textContent') | Should -Be "$($answer.authentication.modern)"
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")][1].click(), true' | Out-Null
        Open-Sub 'Authentication'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && [...document.querySelectorAll("#grid-head div")].some(h => h.textContent === "Modern or legacy")' 120 | Should -BeTrue
        $heads = Invoke-ExlJs $script:Edge 'JSON.stringify([...document.querySelectorAll("#grid-head div")].map(h => h.textContent))' | ConvertFrom-Json
        $heads[0..3] | Should -Be @('Protocol', 'Authentication', 'Modern or legacy', 'OAuth possible')
        @(Get-PageFaults).Count | Should -Be 0
    }
}
