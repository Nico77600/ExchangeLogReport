#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Health module on the page of Edge Transport servers, in a real browser (a hidden headless Microsoft Edge driven through the DevTools protocol, tests\support\Cdp.ps1): the answers
# of the engine for three Edge servers are handed to the module through a minimal page fixture, a core that offers the api the module uses and nothing of the page. It checks the sub-views
# the module registers (no Databases), the tiles of the overview and where they lead, the thresholds and the families of Counters, and the hour by hour view. Tagged Browser: skipped where
# Edge is not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-health-edge-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
    $o = $script:HealthOrigin; $h = $script:HealthHour
    $path = New-HealthStore (Join-Path $script:Work 'edge.sqlite')
    $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
    try {
        foreach ($name in 'EDGE01', 'EDGE02', 'EDGE03') {
            $store.Exec("INSERT INTO server_profile(server,since_ms,role,functions) VALUES('$name',0,'Edge','');")
            $store.Exec("INSERT INTO source_file(server,kind,path) VALUES('$name','MessageTracking','t');")
        }
        $cpu = 50, 70, 82; $memory = 60, 85, 70; $disk = 0.01, 0.03, 0.012
        for ($i = 0; $i -lt 3; $i++) {
            Add-HealthHour $store ($o + $i * $h) 'EDGE01' 14 -Average $cpu[$i] -Max 99
            Add-HealthHour $store ($o + $i * $h) 'EDGE01' 17 -Average ($memory[$i] - 5) -Max $memory[$i]
            Add-HealthHour $store ($o + $i * $h) 'EDGE01' 20 -Average $disk[$i] -Max 0.2
        }
        Add-HealthHour $store ($o + 3 * $h) 'EDGE01' 2 -Average 0.5 -Max 1
        Add-HealthHour $store $o 'EDGE01' 16 -Average 4000 -Max 4100
        Add-HealthHour $store $o 'EDGE02' 14 -Average 30 -Max 40
        foreach ($i in 0..2) { $store.Exec("INSERT INTO size_hour(hour_ms,server,kind,name,bytes,volume_free,volume_total) VALUES($($o + $i * $h),'EDGE01','QueueDatabase','mail.que',1000000000,$(@(30e9, 20e9, 10e9)[$i]),100000000000);") }
        Set-HealthMetadata $store 'EDGE01' ($o + 3 * $h)
    } finally { $store.Dispose() }
    $ext = (Get-HealthReportExt -Path $path -Start $o -End ($o + 5 * $h) -Configured @('EDGE01', 'EDGE02', 'EDGE03') -Servers @() -Edge $true -EdgeServers @('EDGE01', 'EDGE02', 'EDGE03') -Work $script:Work).Ext
    $views = $ext['views']
    $answers = [ordered]@{ health = $views['health']; healthHours = $views['healthHours']; healthCounters = $views['healthCounters'] }
    $data = $answers | ConvertTo-Json -Depth 30 -Compress
    $module = (Get-Content -LiteralPath (Join-Path $script:Root 'templates\Report.module.health.js') -Raw) | ConvertTo-Json -Compress
    $script:Script = @'
(async () => {
  const DATA = __DATA__;
  window.__exl = {};
  const tabs = [], overviews = [], doors = [], navs = [];
  const NS = "http://www.w3.org/2000/svg";
  const api = {
    make(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; },
    css() {}, served: false, meta: { edge: true, periodStart: "2026-11-02", periodEnd: "2026-11-02" }, help: { panels: {}, coverage: {}, emptyStates: {} },
    ext: async key => key === "views" ? DATA : null, get: async () => { throw new Error("no portal"); }, scope: () => ({ server: "" }), onScope() {},
    nav: target => { navs.push(target); }, number: (v, d) => Number(v).toLocaleString("en-GB", { maximumFractionDigits: d == null ? 1 : d }), bytes: v => `${Math.round(v / 1e9)} GB`,
    stamp: s => new Date(s * 1000).toISOString().replace("T", " ").slice(0, 19), functions: () => "",
    addTab(id, label, o) { tabs.push({ id, label, o }); }, addOverview(id, fn, o) { overviews.push({ id, fn, o }); }, setDoor(id, d) { doors.push({ id, d }); }
  };
  (0, eval)(__MODULE__);
  for (const m of window.__exl.modules) await m.init(api);
  await new Promise(r => setTimeout(r, 0));
  const out = { tabs: tabs.map(t => t.label), doors: doors.map(d => d.d.value + "|" + d.d.note) };
  const body = document.createElement("div"); document.body.append(body);
  await overviews[0].fn(body);
  const tile = label => [...body.querySelectorAll(".hl-tiles .tile")].find(t => t.querySelector(".tile-label").textContent === label);
  out.tiles = Object.fromEntries([...body.querySelectorAll(".hl-tiles .tile")].map(t => [t.querySelector(".tile-label").textContent, [t.querySelector("strong").textContent, t.querySelector("small").textContent, t.className]]));
  tile("Processor").click(); out.processorNav = navs[navs.length - 1];
  tile("Least free space, queue database volume").click(); out.queueNav = navs[navs.length - 1];
  tile("Slowest disk writes").click(); out.diskNav = navs[navs.length - 1];
  out.overviewText = body.textContent;
  const find = id => tabs.find(t => t.id === id);
  const counters = document.createElement("div"); document.body.append(counters); await find("counters").o.render(counters);
  out.families = [...counters.querySelectorAll("select")][1] ? [...[...counters.querySelectorAll("select")][1].options].map(o => o.value) : [];
  out.rows = [...counters.querySelectorAll("table.hl-table tr.hl-open")].map(r => ({ server: r.dataset.server, counter: r.dataset.counter, threshold: r.cells[3].textContent, state: r.cells[r.cells.length - 1].textContent }));
  const hours = document.createElement("div"); document.body.append(hours); await find("hours").o.render(hours);
  out.cells = [...hours.querySelectorAll(".hl-heat .hl-cell")].map(c => c.className.replace("hl-cell ", ""));
  const cell = hours.querySelector(".hl-cell.c, .hl-cell.d"); if (cell) cell.click();
  out.detail = hours.querySelector("#hl-focus") ? hours.querySelector("#hl-focus").textContent : null;
  out.around = [...hours.querySelectorAll(".hl-around button")].map(b => b.textContent);
  return JSON.stringify(out);
})()
'@.Replace('__DATA__', $data).Replace('__MODULE__', $module)
    $script:Edge = Start-ExlEdge -WorkFolder $script:Work
    $script:Result = (Invoke-ExlJs $script:Edge $script:Script -TimeoutSeconds 120) | ConvertFrom-Json -AsHashtable
}

AfterAll {
    if ($script:Edge) { Stop-ExlEdge $script:Edge }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The Health module on the page of Edge Transport servers' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'registers Hour by hour, Counters and What the data covers, and no Databases, and the door of Health' {
        @($script:Result['tabs']) | Should -Be @('Hour by hour', 'Counters', 'What the data covers')
        @($script:Result['doors'])[-1] | Should -Be '3 h|server hours over a threshold'
    }

    It 'draws the tiles of the Edge role at the worst hour of each, by the figure the threshold judges, and none of the Mailbox role' {
        $tiles = $script:Result['tiles']
        @($tiles.Keys | Sort-Object) | Should -Be @('Counters over a threshold', 'Least free space, queue database volume', 'Memory in use', 'Processor', 'Servers within thresholds', 'Slowest disk writes')
        $tiles['Servers within thresholds'][0] | Should -Be '1 / 2'
        $tiles['Counters over a threshold'][0] | Should -Be '4'
        $tiles['Processor'][0] | Should -Be '82 %'
        $tiles['Processor'][1] | Should -Be 'Worst hour, hourly average, EDGE01'
        $tiles['Memory in use'][0] | Should -Be '85 %'
        $tiles['Slowest disk writes'][0] | Should -Be '30 ms'
        $tiles['Least free space, queue database volume'][0] | Should -Be '10 %'
        $tiles['Least free space, queue database volume'][1] | Should -Be 'EDGE01: 10 GB free of 100 GB'
        $tiles['Processor'][2] | Should -Match 'hl-warn'
        $script:Result['overviewText'] | Should -Not -Match 'Databases'
    }

    It 'leads each tile to its place: the hour of the worst figure, the counters of the machine, the queue database in Mail flow' {
        $at = ($script:HealthOrigin + 2 * $script:HealthHour) / 1000
        $script:Result['processorNav']['view'] | Should -Be 'health'
        $script:Result['processorNav']['sub'] | Should -Be 'hours'
        $script:Result['processorNav']['focus']['server'] | Should -Be 'EDGE01'
        $script:Result['processorNav']['focus']['hour'] | Should -Be $at
        $script:Result['diskNav']['sub'] | Should -Be 'counters'
        $script:Result['diskNav']['focus']['family'] | Should -Be 'Machine'
        $script:Result['queueNav']['view'] | Should -Be 'mail'
        $script:Result['queueNav']['sub'] | Should -Be 'queues'
        $script:Result['queueNav']['focus']['server'] | Should -Be 'EDGE01'
        $script:Result['queueNav']['focus']['part'] | Should -Be 'qm-edge01'
    }

    It 'lists the counters of the Edge role in two families, with the threshold each is judged on' {
        @($script:Result['families']) | Should -Be @('', 'Transport', 'Machine')
        $row = { param($id) $script:Result['rows'] | Where-Object { $_['server'] -eq 'EDGE01' -and $_['counter'] -eq [string]$id } | Select-Object -First 1 }
        (& $row 14)['threshold'] | Should -Be 'under 75 %, hourly average'
        (& $row 20)['threshold'] | Should -Be 'under 20 ms, hourly average'
        (& $row 2)['threshold'] | Should -Be 'none, 0 messages at any time'
        (& $row 17)['threshold'] | Should -Be 'under 80 %'
        (& $row 16)['threshold'] | Should -Be '-'
        (& $row 14)['state'] | Should -Be 'Over threshold'
        (& $row 16)['state'] | Should -Be 'No threshold'
    }

    It 'draws one square for each hour and, for an hour over a threshold, the counters of that hour without a link to databases' {
        @($script:Result['cells']).Count | Should -BeGreaterThan 0
        @($script:Result['cells'] | Where-Object { $_ -eq 'c' }).Count | Should -Be 3
        $script:Result['detail'] | Should -Match 'EDGE01 at '
        @($script:Result['around']) | Should -Contain 'Queues at that hour'
        @($script:Result['around'] | Where-Object { $_ -like 'Databases of*' }).Count | Should -Be 0
    }
}
