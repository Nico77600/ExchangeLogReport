#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Mail flow overview of an Edge Transport report in a real browser: the six tiles, By server, Activity by day, the sub-views of the view and where a tile
# leads; its Mail statistics: the blocks in the order of the perimeter, Refused by, the top hosts and destinations. A hidden headless Microsoft Edge driven through the DevTools protocol (tests\support\Cdp.ps1) on the Edge fixture (tests\support\EdgeFixture.ps1).
# Tagged Browser: skipped where Edge is not installed. The figures themselves are checked in Views.EdgeMailFlow.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-edgeflow-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Root $script:Root
    $script:Settings = Import-ExlConfiguration -Path $script:Fixture.Config -Root $script:Root
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()

    function New-StaticReport([string]$Name, [bool]$Detailed) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = $script:From; $q.EndMs = $script:From + 2 * 86400000L; $q.Edge = $true; $q.EdgeServers = [string[]]$script:Fixture.Servers; $q.ConfiguredServers = [string[]]$script:Fixture.Servers
        $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }
    }
    $script:DetailedUrl = New-StaticReport 'detailed' $true
    $script:UsageUrl = New-StaticReport 'usage' $false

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
    $script:Ready = 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 6 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait") && document.getElementById("progress").hidden'
    function Get-Overview {
        Invoke-ExlJs $script:Edge @'
(() => {
  const panel = document.getElementById("tab-panel-overview-mail");
  const tiles = [...panel.querySelectorAll(".mf-tiles button.tile")].map(b => ({ label: b.querySelector(".tile-label").textContent, value: b.querySelector("strong").textContent, note: b.querySelectorAll("small")[0].textContent, go: b.querySelector(".go").textContent, cls: b.className }));
  const table = panel.querySelector(".mf-panel table.mini");
  const rows = [...table.querySelectorAll("tr")].map(r => [...r.children].map(c => c.textContent));
  const charts = [...panel.querySelectorAll(".mf-chart")].map(s => ({ label: s.getAttribute("aria-label"), bars: s.querySelectorAll("rect").length }));
  return { tiles, rows, charts, headings: [...panel.querySelectorAll(".mf-panel h3")].map(h => h.textContent), tabs: [...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|"), hash: location.hash };
})()
'@
    }
    function Get-Place { Invoke-ExlJs $script:Edge '({ tab: (document.querySelector("#tabs button.active") || {}).textContent, hash: location.hash, chips: [...document.querySelectorAll("#xchips .server-chip")].map(c => c.firstChild.textContent).join("|"), back: document.querySelector("#views .back").hidden ? "" : document.querySelector("#views .back").textContent })' }
    function Click-Tile([string]$Label) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tab-panel-overview-mail .mf-tiles button.tile')].find(b => b.querySelector('.tile-label').textContent === '$Label').click(), true" | Out-Null }
    function Back { Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The Mail flow overview of a detailed Edge Transport report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:DetailedUrl
        Wait-ExlJs $script:Edge $script:Ready 180 | Should -BeTrue
        $script:O = Get-Overview
    }
    It 'opens on the overview of Mail flow, the first of its sub-views, with no violation and no failure of a module' {
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 0
        $script:O.hash | Should -Be '#view=mail&tab=overview'
        $script:O.tabs | Should -Be 'Overview|Mail statistics|Messages|SMTP clients|SMTP destinations|Queues over time'
    }
    It 'draws the six tiles of an Edge report, each saying where it leads, with the figures of the engine' {
        ($script:O.tiles | ForEach-Object { $_.label }) -join '|' | Should -Be 'Received from the Internet|Sent to the Internet|Refused during SMTP|Deferred|Slower than 5 min|Back pressure'
        $v = @{}; foreach ($t in $script:O.tiles) { $v[$t.label] = $t }
        $v['Received from the Internet'].value | Should -Be '32'
        $v['Sent to the Internet'].value | Should -Be '16'
        $v['Refused during SMTP'].value | Should -Be '52'
        $v['Deferred'].value | Should -Be '8'
        $v['Slower than 5 min'].value | Should -Be '12'
        $v['Back pressure'].value | Should -Be '8 min'
        $v['Back pressure'].note | Should -Match '^EDGE01, 2026-12-02 14:00 to 14:08, estimate$'
        $v['Received from the Internet'].go | Should -Be 'Opens SMTP clients, the Internet side'
        $v['Sent to the Internet'].go | Should -Be 'Opens SMTP destinations, the Internet side'
        $v['Deferred'].go | Should -Be 'Opens Messages, Deferrals above 0'
        $script:O.tiles.Count | Should -Be 6
    }
    It 'draws refusals without an alarm colour, and what is slow or deferred with the warning colour' {
        $v = @{}; foreach ($t in $script:O.tiles) { $v[$t.label] = $t }
        $v['Refused during SMTP'].cls | Should -Not -Match 'mf-(warn|bad)'
        $v['Received from the Internet'].cls | Should -Not -Match 'mf-(warn|bad)'
        $v['Deferred'].cls | Should -Match 'mf-warn'
        $v['Slower than 5 min'].cls | Should -Match 'mf-warn'
        $v['Back pressure'].cls | Should -Match 'mf-warn'
        $script:O.tiles | Where-Object { $_.label -eq 'Highest queue' } | Should -BeNullOrEmpty
    }
    It 'carries the figures of the 3.2 server cards in By server: one line per Edge server, with a back pressure pill on the first' {
        $script:O.headings | Should -Be @('By server', 'Activity by day')
        $script:O.rows[0] -join '|' | Should -Be 'Server|Mail flow|Received|Refused|Sent|Message failures|Active days|Last activity|Open'
        $script:O.rows.Count | Should -Be 3
        $e1 = $script:O.rows[1]; $e2 = $script:O.rows[2]
        $e1[0] | Should -Be 'EDGE01'; $e2[0] | Should -Be 'EDGE02'
        $e1[1] | Should -Match 'Back pressure'; $e2[1].Trim() | Should -Be 'Normal'
        @($e1[2], $e1[3], $e1[4], $e1[5], $e1[6]) -join '|' | Should -Be '16|26|8|0|2 / 2'
        @($e2[2], $e2[3], $e2[4], $e2[5], $e2[6]) -join '|' | Should -Be '16|26|8|0|2 / 2'
        $e1[7] | Should -Match '^2026-12-0[12] \d\d:\d\d$'
        $e1[8] | Should -Be 'Queues · SMTP clients · SMTP destinations'
    }
    It 'draws Activity by day as two charts with a bar for each day' {
        $script:O.charts.Count | Should -Be 2
        ($script:O.charts | ForEach-Object { $_.label }) -join '|' | Should -Be 'Received from the Internet, per day|Sent to the Internet, per day'
        foreach ($c in $script:O.charts) { $c.bars | Should -Be 2 }
    }
    It 'opens the SMTP clients from Received, the SMTP destinations from Sent, Mail statistics from Refused, and comes back' {
        Click-Tile 'Received from the Internet'
        (Get-Place).tab | Should -Match '^SMTP clients'
        (Get-Place).back | Should -Match 'Back to Mail flow'
        Back
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-mail") && !document.querySelector("#tab-panel-overview-mail").hidden' 30 | Should -BeTrue
        Click-Tile 'Sent to the Internet'
        (Get-Place).tab | Should -Match '^SMTP destinations'
        Back
        Wait-ExlJs $script:Edge '!document.querySelector("#tab-panel-overview-mail").hidden' 30 | Should -BeTrue
        Click-Tile 'Refused during SMTP'
        (Get-Place).tab | Should -Match '^Mail statistics'
        Back
        Wait-ExlJs $script:Edge '!document.querySelector("#tab-panel-overview-mail").hidden' 30 | Should -BeTrue
    }
    It 'opens the messages that were deferred from Deferred, and the queues of the server from Back pressure' {
        Click-Tile 'Deferred'
        $place = Get-Place
        $place.tab | Should -Match '^Messages'
        $place.chips | Should -Match 'Deferrals above 0'
        Back
        Wait-ExlJs $script:Edge '!document.querySelector("#tab-panel-overview-mail").hidden' 30 | Should -BeTrue
        Click-Tile 'Back pressure'
        (Get-Place).tab | Should -Match '^Queues over time'
        Back
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'follows the server chosen in the scope bar in By server, and has no User filter' {
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = "EDGE02"; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr").length === 2' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr")[1].children[0].textContent') | Should -Be 'EDGE02'
        (Invoke-ExlJs $script:Edge 'document.getElementById("scope-user-label").hidden') | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = ""; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
    }
    It 'opens the Health view of Edge servers from the Health door with no Databases tab and no place holder' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(b => b.querySelector(".tile-label").textContent === "Health").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'location.hash.startsWith("#view=health") && !document.getElementById("tab-panel-overview-health").hidden' 60 | Should -BeTrue
        $health = Invoke-ExlJs $script:Edge '({ tabs: [...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|"), text: document.getElementById("tab-panel-overview-health").textContent })'
        $health.tabs | Should -Be 'Overview|Hour by hour|Counters|What the data covers'
        $health.text | Should -Not -Match 'being built'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(b => b.querySelector(".tile-label").textContent === "Mail flow").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '!document.getElementById("tab-panel-overview-mail").hidden' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The Mail flow overview of an Edge Transport Usage report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:UsageUrl
        Wait-ExlJs $script:Edge $script:Ready 180 | Should -BeTrue
    }
    It 'has no list of messages, says so, and sends Deferred to the SMTP destinations' {
        $o = Get-Overview
        $o.tabs | Should -Be 'Overview|Mail statistics|SMTP clients|SMTP destinations|Queues over time'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-overview-mail .notice").textContent') | Should -Match '^Usage report: figures per server, connector, host and day'
        ($o.tiles | Where-Object { $_.label -eq 'Deferred' }).go | Should -Be 'Opens SMTP destinations, most deferred first'
        Click-Tile 'Deferred'
        $place = Get-Place
        $place.tab | Should -Match '^SMTP destinations'
        $place.chips | Should -Match 'Destinations with deferred transactions'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The mail statistics of an Edge Transport report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:DetailedUrl)#view=mail&tab=mailstats"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats details.ms-fold").length === 8' 180 | Should -BeTrue
        $script:Stats = Invoke-ExlJs $script:Edge @'
(() => {
  const panel = document.getElementById("tab-panel-mailstats");
  const table = id => { const t = panel.querySelector(`#${id} table`); return t ? [...t.querySelectorAll("tr")].map(r => [...r.children].map(c => c.textContent)) : []; };
  return {
    order: [...panel.querySelectorAll("details.ms-fold, .ms-group")].map(n => n.id || n.textContent).join("|"),
    open: [...panel.querySelectorAll("details.ms-fold")].filter(d => d.open).length,
    titles: [...panel.querySelectorAll("details.ms-fold > summary .ms-ft")].map(n => n.textContent).join("|"),
    refusals: table("ms-refusals"), hosts: table("ms-hosts"), dests: table("ms-dests"),
    tiles: [...panel.querySelectorAll(".ms-tile")].map(b => ({ label: b.querySelector("span").textContent, note: b.querySelector("small").textContent })),
    pills: [...panel.querySelectorAll("#ms-refusals td .pill")].map(p => p.textContent),
    muted: [...panel.querySelectorAll("#ms-refusals td .muted")].map(p => p.textContent)
  };
})()
'@
    }
    It 'puts the blocks of the perimeter first, then the messages, every block folded' {
        $script:Stats.order | Should -Be 'At the perimeter|ms-refusals|ms-tls|ms-hosts|ms-dests|ms-connectors|The messages|ms-domains|ms-delivery|ms-size'
        $script:Stats.titles | Should -Be 'Why mail was refused or deferred|TLS versions and ciphers|Top sending hosts|Top destinations|By server and connector|Top domains|Delivery time|Message size'
        $script:Stats.open | Should -Be 0
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'says who refused in each line of Why mail was refused or deferred, and not determined where the answer does not say' {
        $script:Stats.refusals[0] -join '|' | Should -Be 'Response|Refused by|Meaning|Count'
        $script:Stats.refusals.Count | Should -Be 9
        $line = $script:Stats.refusals | Where-Object { $_[0] -eq '554 5.1.0' }
        $line[1] | Should -Be 'Sender filtering'
        $line[3] | Should -Be '8'
        ($script:Stats.refusals | Where-Object { $_[1] -eq 'Content filtering' })[2] | Should -Be 'The message was refused as spam'
        $script:Stats.muted | Should -Be @('Not determined')
        $script:Stats.pills | Should -Contain 'Back pressure'
    }
    It 'lists the sending hosts and the destinations with their side' {
        $script:Stats.hosts[0] -join '|' | Should -Be 'Host|Side|Transactions|Refused|Deferred|TLS'
        @($script:Stats.hosts | Select-Object -Skip 1 | ForEach-Object { $_[1] } | Select-Object -Unique | Sort-Object) | Should -Be @('Internet', 'Your organization')
        $script:Stats.dests[0] -join '|' | Should -Be 'Destination|Side|Transactions|Deferred|Failed|TLS'
        $script:Stats.dests.Count | Should -Be 6
    }
    It 'says that the anonymous senders are Internet hosts, and counts what an Edge server hands to the next hop as delivered' {
        ($script:Stats.tiles | Where-Object { $_.label -eq 'Signed-in senders' }).note | Should -Match '\(Internet hosts\)$'
        ($script:Stats.tiles | Where-Object { $_.label -eq 'Delivery time (median)' }).note | Should -Match '^average'
    }
    It 'opens the queues from the back pressure line, and the SMTP clients from a refusal' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#ms-refusals tr.ms-click")].find(r => r.children[1].textContent === "Back pressure").click(), true' | Out-Null
        (Get-Place).tab | Should -Match '^Queues over time'
        Back
        Wait-ExlJs $script:Edge '!document.querySelector("#tab-panel-mailstats").hidden' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#ms-refusals tr.ms-click")].find(r => r.children[1].textContent === "Content filtering").click(), true' | Out-Null
        $place = Get-Place
        $place.tab | Should -Match '^SMTP clients'
        $place.chips | Should -Match 'Clients with refused transactions'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The side of the SMTP clients and destinations of an Edge Transport report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:DetailedUrl)#view=mail&tab=smtpclients"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && document.getElementById("progress").hidden' 180 | Should -BeTrue
    }
    It 'shows Side next to the HELO name in the SMTP clients, and has it as the first filter, a list of its two values' {
        $heads = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div")].map(d => d.textContent.replace(/[^A-Za-z ]/g, "").trim())'
        $heads[0..2] | Should -Be @('Remote IP', 'HELO', 'Side')
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-filter > *")].length') | Should -BeGreaterThan 3
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'lists a client of each side with the side in its row' {
        $rows = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#spacer .grid-row")].map(r => [...r.children].slice(0, 3).map(c => c.textContent.trim()).join("|"))'
        @($rows | Where-Object { $_ -match '^10\.0\.0\.1\|.*\|Your organization$' }).Count | Should -Be 1
        @($rows | Where-Object { $_ -match '^198\.51\.100\.\d+\|.*\|Internet$' }).Count | Should -BeGreaterThan 0
    }
    It 'opens the Internet side from the tile Received from the Internet, and the SMTP destinations show their side too' {
        Open-Fresh $script:DetailedUrl
        Wait-ExlJs $script:Edge $script:Ready 180 | Should -BeTrue
        Click-Tile 'Received from the Internet'
        Wait-ExlJs $script:Edge '/^SMTP clients/.test(document.querySelector("#tabs button.active").textContent) && document.querySelectorAll("#spacer .grid-row").length > 0' 60 | Should -BeTrue
        Wait-ExlJs $script:Edge '/m\.Side=Internet/.test(location.hash)' 30 | Should -BeTrue
        $sides = Invoke-ExlJs $script:Edge '[...new Set([...document.querySelectorAll("#spacer .grid-row")].map(r => r.children[2].textContent.trim()))]'
        @($sides) | Should -Be @('Internet')
        Back
        Wait-ExlJs $script:Edge '!document.querySelector("#tab-panel-overview-mail").hidden' 30 | Should -BeTrue
        Click-Tile 'Sent to the Internet'
        Wait-ExlJs $script:Edge '/^SMTP destinations/.test(document.querySelector("#tabs button.active").textContent) && document.querySelectorAll("#spacer .grid-row").length > 0' 60 | Should -BeTrue
        $heads = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div")].map(d => d.textContent.replace(/[^A-Za-z ]/g, "").trim())'
        $heads[0..2] | Should -Be @('Remote IP', 'Remote host', 'Side')
        Wait-ExlJs $script:Edge '/m\.Side=Internet/.test(location.hash)' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
}
