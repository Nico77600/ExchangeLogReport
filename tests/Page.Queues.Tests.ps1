#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The "Queues over time" tab in a real browser, static report and portal: a hidden headless Microsoft Edge driven through the DevTools protocol
# (tests\support\Cdp.ps1) on the demonstration data. Tagged Browser: skipped where Edge is not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-queues-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    # The synthetic logs end at the fixed instant of the tests and span three days, whatever its hour: a series that starts at midnight and ends before the third
    # midnight touches only two days, and the day by day chart needs three.
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end -Days 3 | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root

    # A destination whose name is markup, to see it drawn as text; and periods of back pressure: one on the first server, two on the second.
    $store = Open-ExlStore -Settings $script:Settings
    try {
        $hour = [long]$store.Query('SELECT MAX(hour_ms) FROM queue_stat_hour', $null).Rows[0][0]
        $store.Exec("INSERT INTO queue_nexthop_hour VALUES($hour,'DEMO01','<img src=x onerror=alert(1)>.example',5,1,5,100,999,999);")
        foreach ($period in @(@('DEMO01', ($hour + 600000)), @('DEMO02', ($hour - 7200000)), @('DEMO02', ($hour + 600000)))) {
            $store.Exec("INSERT INTO transport_episode(server,kind,start_ms,end_ms,source) VALUES('$($period[0])','BackPressure',$($period[1]),$($period[1] + 120000),1);")
        }
        # The size of mail.que: thirty hourly readings on the first server (growing, on a volume that shrinks), one on the second, none on the others.
        $sizes = @(foreach ($h in 0..29) { '({0},''DEMO01'',''QueueDatabase'',''mail.que'',{1},{2},{3})' -f ($hour - (29 - $h) * 3600000), (2GB + $h * 64MB), (80GB - $h * 100MB), 200GB }) + @('({0},''DEMO02'',''QueueDatabase'',''mail.que'',{1},NULL,NULL)' -f $hour, 300MB)
        $store.Exec('INSERT INTO size_hour(hour_ms,server,kind,name,bytes,volume_free,volume_total) VALUES' + ($sizes -join ',') + ';')
    } finally { $store.Dispose() }
    $script:Hour = $hour

    function New-StaticReport([string]$Name) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $script:Hour + 3600000; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name + 'EDGE01'); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    }
    $script:Report = New-StaticReport 'static-report'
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
    $last = [DateTimeOffset]::FromUnixTimeMilliseconds($script:Hour).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $script:Days = "day=$last&days=3"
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
    function Show-QueuesTab {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Queues over time").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues .q-server").length > 0' 60 | Should -BeTrue
    }
    function Open-QueuesTab {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Queues over time").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues .q-server").length > 0' 60 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelectorAll(".q-server").forEach(d => d.open = true), true' | Out-Null
    }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The queues tab in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
        Open-QueuesTab
    }

    It 'opens under the Content-Security-Policy with no violation and no page exception' {
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.getElementById("tab-panel-queues").hidden') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'location.hash') | Should -Be '#view=mail&tab=queues'
    }
    It 'draws a panel per server: the measured ones with their three views, and the one without a measurement with its reason' {
        $names = Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".q-server > summary")].map(s => s.firstChild.textContent).join(",")'
        $names | Should -BeExactly 'DEMO01,DEMO02,DEMO03,EDGE01'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll(".q-server")[0].querySelectorAll("svg").length') | Should -BeGreaterOrEqual 3
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll(".q-server")[0].querySelector("summary .pill").textContent') | Should -Be 'Measured'
        $empty = Invoke-ExlJs $script:Edge 'document.querySelectorAll(".q-server")[3].querySelector(".q-empty").textContent'
        $empty | Should -Match '^No queue measurement for this server\. No queue log was collected'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll(".q-server")[3].querySelectorAll("svg").length') | Should -Be 0
    }
    It 'draws the estimates apart, labelled' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".q-server")[0].querySelectorAll("h4")].filter(h => h.querySelector(".pill") && h.querySelector(".pill").textContent === "Estimate").length') | Should -BeGreaterThan 0
    }
    It 'draws a destination that is markup as text' {
        $state = Invoke-ExlJs $script:Edge '(() => { const body = document.getElementById("tab-panel-queues"); return { img: body.querySelectorAll("img").length, text: body.textContent.includes("<img src=x onerror=alert(1)>.example") }; })()'
        $state.img | Should -Be 0
        $state.text | Should -BeTrue
    }
    It 'shows the figures of a point under the keyboard cursor' {
        Invoke-ExlJs $script:Edge '(() => { const s = document.querySelector(".q-server svg[tabindex]"); s.focus(); return document.activeElement === s; })()' | Should -BeTrue
        $dispatch = 'document.activeElement.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true })), true'
        Invoke-ExlJs $script:Edge $dispatch | Out-Null
        (Invoke-ExlJs $script:Edge 'document.activeElement.parentElement.querySelector(".q-tip").hidden') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'document.activeElement.parentElement.querySelector(".q-tip").textContent') | Should -Match 'Maximum \d+'
    }
    It 'follows the light and the dark scheme' {
        $light = Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector(".q-server .q-max")).stroke'
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "dark"), true' | Out-Null
        $dark = Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector(".q-server .q-max")).stroke'
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "light"), true' | Out-Null
        $light | Should -Not -BeNullOrEmpty
        $dark | Should -Not -Be $light
    }
    It 'gives the tab back to the grids when another tab opens' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Users and devices").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("tab-panel-queues").hidden && !document.querySelector(".grid").hidden' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The cards of the queues in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
        Show-QueuesTab
    }

    It 'opens one card, the one with the highest queue' {
        $state = Invoke-ExlJs $script:Edge @'
(() => { const cards = [...document.querySelectorAll("#tab-panel-queues .q-server")];
  const highest = c => { const svg = c.querySelector("svg"), m = svg && /highest ([\d,]+)/.exec(svg.getAttribute("aria-label") || ""); return m ? Number(m[1].replace(/,/g, "")) : 0; };
  const best = cards.reduce((b, c) => highest(c) > highest(b) ? c : b, cards[0]);
  return { open: cards.filter(c => c.open).map(c => c.firstElementChild.firstChild.textContent), best: best.firstElementChild.firstChild.textContent, count: cards.length }; })()
'@
        $state.count | Should -BeGreaterThan 1
        @($state.open).Count | Should -Be 1
        $state.open[0] | Should -BeExactly $state.best
    }

    It 'shows the chart first and folds Profiles, Peaks, Destinations and Pressure indicators, each with a summary' {
        $state = Invoke-ExlJs $script:Edge @'
(() => { const card = document.getElementById("qs-demo01");
  return { open: card.open, chartFolded: !!card.querySelector("svg").closest("details.q-fold"),
    folds: [...card.querySelectorAll("details.q-fold")].map(d => ({ id: d.id, open: d.open, title: d.querySelector(".q-ft").textContent, line: d.querySelector(".q-fs").textContent })) }; })()
'@
        $state.chartFolded | Should -BeFalse
        @($state.folds | ForEach-Object id) -join ',' | Should -BeExactly 'qm-demo01,qw-demo01,qk-demo01,qd-demo01,qp-demo01'
        @($state.folds | ForEach-Object title) -join ',' | Should -BeExactly 'Queue database (mail.que),Profiles,Peaks,Destinations,Pressure indicators'
        @($state.folds | Where-Object open).Count | Should -Be 0
        foreach ($fold in $state.folds) { $fold.line | Should -Not -BeNullOrEmpty -Because $fold.id }
        ($state.folds | Where-Object id -EQ 'qd-demo01').line | Should -Match '^\d+ next hops?, \d+ failed connections?$'
    }

    It 'folds the queue database block with the size now and the free space of its volume, the one reading of a server, or that nothing was read' {
        $summary = { param($id) Invoke-ExlJs $script:Edge "(() => { const d = document.getElementById('$id'); return d ? d.querySelector('.q-fs').textContent : null; })()" }
        & $summary 'qm-demo01' | Should -BeExactly 'now 3.8 GB, 77 GB free of 200 GB'
        & $summary 'qm-demo02' | Should -BeExactly 'now 300 MB'
        & $summary 'qm-demo03' | Should -BeExactly 'No size collected yet'
        & $summary 'qm-edge01' | Should -BeExactly 'No size collected yet'
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo01").open') | Should -BeFalse
    }

    It 'draws the size of the file and the free space of its volume as two curves, with a cursor, and says what is missing for the others' {
        Invoke-ExlJs $script:Edge '(() => { document.getElementById("qs-demo01").open = true; document.getElementById("qm-demo01").open = true; document.getElementById("qs-demo02").open = true; document.getElementById("qm-demo02").open = true; document.getElementById("qs-demo03").open = true; document.getElementById("qm-demo03").open = true; return true; })()' | Out-Null
        $state = Invoke-ExlJs $script:Edge @'
(() => { const d = document.getElementById("qm-demo01");
  return { labels: [...d.querySelectorAll("svg")].map(s => s.getAttribute("aria-label")), lines: [...d.querySelectorAll("path.q-size, path.q-room")].map(p => p.getAttribute("class")), help: d.querySelector(".q-fb > p").textContent, tab: d.querySelectorAll("svg[tabindex]").length }; })()
'@
        @($state.lines) | Should -Be @('q-size', 'q-room')
        $state.labels[0] | Should -Match '^Size of mail\.que, DEMO01: from 2 GB to 3\.8 GB, '
        $state.labels[1] | Should -Match '^Free space of its volume, DEMO01: from 80 GB to 77 GB, '
        $state.help | Should -Match '^Size of the file at each hourly collection'
        $state.tab | Should -Be 2
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo02").querySelectorAll("svg").length') | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo02").textContent') | Should -Match 'Only one reading so far'
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo03").textContent') | Should -Match 'Nothing was read for this server yet'
        $keys = 'document.getElementById("qm-demo01").querySelector("svg[tabindex]").focus(), document.activeElement.dispatchEvent(new KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true })), true'
        Invoke-ExlJs $script:Edge $keys | Out-Null
        (Invoke-ExlJs $script:Edge 'document.activeElement.parentElement.querySelector(".q-tip").textContent') | Should -Match '^\d{4}-\d\d-\d\d \d\d:\d\d\s[\d.]+ [KMGT]B$'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-queues details.q-fold[id^=qm-]")].forEach(d => d.open = false), true' | Out-Null
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'says in the card of a server that it was under back pressure, as an estimate' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo01 > summary .pill.warn")].map(p => p.textContent).filter(t => t.startsWith("Back pressure")).join("|")') | Should -Match '^Back pressure \d\d-\d\d \d\d:\d\d to \d\d:\d\d, estimate$'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo02 > summary .pill.warn")].map(p => p.textContent).filter(t => t.startsWith("Back pressure")).join("|")') | Should -BeExactly 'Back pressure: 2 periods, estimate'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo03 > summary .pill.warn")].filter(p => p.textContent.startsWith("Back pressure")).length') | Should -Be 0
    }

    It 'opens the card around a block that a link opens' {
        Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues .q-server").forEach(c => c.open = false), true' | Out-Null
        Invoke-ExlJs $script:Edge 'document.querySelector("#qs-demo03 details.q-fold").open = true, true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("qs-demo03").open' 10 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#qs-demo03 details.q-fold").open') | Should -BeTrue
    }

    It 'folds and unfolds a block with the keyboard' {
        Invoke-ExlJs $script:Edge '(() => { document.getElementById("qs-demo01").open = true; document.querySelectorAll("#qs-demo01 details.q-fold").forEach(d => d.open = false); const s = document.querySelector("#qk-demo01 > summary"); s.focus(); return document.activeElement === s; })()' | Out-Null
        $send = {
            param([string]$Key, [string]$Code, [int]$VirtualKey, [string]$Text)
            [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyDown'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey; text = $Text })
            [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyUp'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey })
        }
        & $send 'Enter' 'Enter' 13 "`r"
        Wait-ExlJs $script:Edge 'document.getElementById("qk-demo01").open' 10 | Should -BeTrue
        & $send ' ' 'Space' 32 ' '
        Wait-ExlJs $script:Edge '!document.getElementById("qk-demo01").open' 10 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'opens the messages of the hour of a peak, with the hour and the server as filters' {
        Invoke-ExlJs $script:Edge '(() => { const c = document.getElementById("qs-demo01"); c.open = true; document.getElementById("qk-demo01").open = true; return true; })()' | Out-Null
        $rows = Invoke-ExlJs $script:Edge 'document.querySelectorAll("#qk-demo01 tr.q-click").length'
        $rows | Should -BeGreaterThan 0
        (Invoke-ExlJs $script:Edge 'document.querySelector("#qk-demo01 tr.q-click td:first-child button.q-link").textContent') | Should -Match '^\d{4}-\d\d-\d\d \d\d:\d\d$'
        Invoke-ExlJs $script:Edge 'document.querySelector("#qk-demo01 tr.q-click").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active")?.firstChild.textContent === "Messages"' 30 | Should -BeTrue
        $chips = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#xchips .server-chip")].map(c => c.firstChild.textContent)'
        @($chips).Count | Should -Be 2
        $chips[0] | Should -Match '^Hour \d{4}-\d\d-\d\d \d\d:\d\d$'
        $chips[1] | Should -BeExactly 'Server DEMO01'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The queues tab in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$script:Days"
        Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
        Open-QueuesTab
    }
    It 'draws the same tab from the description of the portal, with no violation' {
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues .q-server").length') | Should -BeGreaterOrEqual 3
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues .q-server")[0].querySelectorAll("svg").length') | Should -BeGreaterOrEqual 3
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the block of the queue database from /api/queues/database, in the portal too' {
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo01").querySelector(".q-fs").textContent') | Should -BeExactly 'now 3.8 GB, 77 GB free of 200 GB'
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo03").querySelector(".q-fs").textContent') | Should -BeExactly 'No size collected yet'
        Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo01").open = true, true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.getElementById("qm-demo01").querySelectorAll("path.q-size, path.q-room").length') | Should -Be 2
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens the card of the server of the scope, and no other' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=mail&tab=queues&server=DEMO03&$script:Days"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-queues .q-server").length > 0' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-queues .q-server")].filter(c => c.open).map(c => c.id).join(",")') | Should -BeExactly 'qs-demo03'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens the messages of the hour of a peak on its server in the portal' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$script:Days"
        Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
        Open-QueuesTab
        Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-queues .q-fold[id^=qk-] > summary").click(), true' | Out-Null
        Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-queues .q-fold[id^=qk-] tr.q-click").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active")?.firstChild.textContent === "Messages"' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("xchips").textContent') | Should -Match '^Hour \d{4}-\d\d-\d\d \d\d:\d\d.*Server DEMO0\d'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens the destinations of a server from a line of mail sent in the mail statistics, though the queues were not opened before' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=mailstats&$script:Days"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats .ms-tile").length === 6' 120 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#ms-connectors > summary").click(), true' | Out-Null
        $server = Invoke-ExlJs $script:Edge '(() => { const r = [...document.querySelectorAll("#ms-connectors table.ms-table tr.ms-click")].find(x => x.cells[2].textContent === "Send"); if (!r) return null; const name = r.cells[0].textContent; r.click(); return name; })()'
        $server | Should -Not -BeNullOrEmpty
        $id = "qd-$($server.ToLowerInvariant())"
        Wait-ExlJs $script:Edge "(() => { const d = document.getElementById('$id'); return !!d && d.open && d.closest('.q-server').open; })()" 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tabs button.active")?.firstChild.textContent') | Should -Be 'Queues over time'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The axes of the queue charts' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        # The labels of the two axes of a chart of the first server: the chart over time (the first one) or the one of the days.
        $script:ReadAxes = {
            param([string]$Chart)
            $find = if ($Chart -eq 'days') { '[...document.querySelectorAll("#tab-panel-queues .q-server")[0].querySelectorAll(".q-block")].find(b => b.querySelector("h4") && b.querySelector("h4").textContent === "Day by day").querySelector("svg")' }
                    else { 'document.querySelector("#tab-panel-queues .q-server svg")' }
            Invoke-ExlJs $script:Edge "(() => { const s = $find, h = s.viewBox.baseVal.height, t = [...s.querySelectorAll(':scope > text')]; return { time: t.filter(n => +n.getAttribute('y') === h - 6).map(n => n.textContent), count: t.filter(n => n.getAttribute('x') === '40').map(n => n.textContent) }; })()"
        }
    }
    Context 'in the portal, over one day' {
        BeforeAll {
            Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$($script:Days -replace 'days=3', 'days=1')"
            Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
            Open-QueuesTab
            $script:OneDay = & $script:ReadAxes 'time'
        }
        It 'puts the time ticks on round hours, with the day and the hour' {
            @($script:OneDay.time).Count | Should -BeGreaterThan 1
            foreach ($label in $script:OneDay.time) { $label | Should -Match '^\d{1,2} [A-Z][a-z]{2} \d{2}:00$' }
        }
        It 'spaces the time ticks by a whole number of hours of one step' {
            $hours = @($script:OneDay.time | ForEach-Object { [int]($_ -replace '^.* (\d{2}):00$', '$1') })
            $steps = @(for ($i = 1; $i -lt $hours.Count; $i++) { ($hours[$i] - $hours[$i - 1] + 24) % 24 }) | Select-Object -Unique
            @($steps).Count | Should -Be 1
            $steps | Should -BeIn 1, 2, 3, 6, 12
        }
        It 'counts the queue in whole numbers' {
            @($script:OneDay.count).Count | Should -BeGreaterOrEqual 2
            foreach ($label in $script:OneDay.count) { $label | Should -Match '^[\d,]+$' }
            $script:OneDay.count[0] | Should -BeExactly '0'
        }
    }
    Context 'in the portal, over three days' {
        BeforeAll {
            Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$script:Days"
            Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
            Open-QueuesTab
            $script:ThreeDays = & $script:ReadAxes 'time'
            $script:DayChart = & $script:ReadAxes 'days'
        }
        It 'labels the time ticks with a day and an hour on the hour, or with a day alone, and never with a minute' {
            @($script:ThreeDays.time).Count | Should -BeGreaterThan 1
            foreach ($label in $script:ThreeDays.time) { $label | Should -Match '^\d{1,2} [A-Z][a-z]{2}( \d{2}:00)?$' }
        }
        It 'gives the chart of the days one tick per day, and whole numbers on its vertical axis' {
            @($script:DayChart.time).Count | Should -BeGreaterThan 1
            foreach ($label in $script:DayChart.time) { $label | Should -Match '^\d{1,2} [A-Z][a-z]{2}$' }
            @($script:DayChart.time | Select-Object -Unique).Count | Should -Be @($script:DayChart.time).Count
            foreach ($label in $script:DayChart.count) { $label | Should -Match '^[\d,]+$' }
        }
    }
    Context 'in a static report' {
        BeforeAll {
            Open-Fresh $script:ReportUrl
            Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
            Open-QueuesTab
            $script:FiveDays = & $script:ReadAxes 'time'
            $script:FiveDayChart = & $script:ReadAxes 'days'
        }
        It 'labels the ticks with the day, and with the hour on the hour when the series is short, and counts in whole numbers' {
            @($script:FiveDays.time).Count | Should -BeGreaterThan 1
            foreach ($label in $script:FiveDays.time) { $label | Should -Match '^\d{1,2} [A-Z][a-z]{2}( \d{2}:00)?$' }
            foreach ($label in @($script:FiveDays.count) + @($script:FiveDayChart.count)) { $label | Should -Match '^[\d,]+$' }
        }
    }
}
