#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# Health in a real browser, static report and portal: the overview and the door of the header, Hour by hour, Counters and Databases drawn from the performance counters, the
# server that has none, and the measured back pressure with its links from Queues over time and the Mail flow overview. A hidden headless Microsoft Edge driven through the
# DevTools protocol (tests\support\Cdp.ps1) on the demonstration data, which ends at the fixed instant of tests\support\DemoEnd.ps1; the counters are written by hand.
# Tagged Browser: skipped where Edge is not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-health-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:EndMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds() + 3600000
    $last = $script:EndMs - 3600000
    $hour = 3600000L

    # Forty-eight hours of counters (times in UTC). DEMO01 goes over its thresholds at 07:00 (the database reads at more than twice the limit, the directory, a slow client access)
    # and at 06:00, is near the limit at 05:00, and is under back pressure at 07:00 and 08:00. DEMO02 stays well within. DEMO03 has no counter.
    $store = Open-ExlStore -Settings $script:Settings
    try {
        $db1 = Add-HealthInstance $store 'DB01'; $db2 = Add-HealthInstance $store 'DB02'
        $rows = [Collections.Generic.List[object]]::new()
        $stat = { param($h, $server, $counter, $max) $rows.Add(@(($last - $h * $hour), $server, $counter, 0, 60, ($max / 2 * 60), ($max / 2), $max)) }
        foreach ($h in 0..47) {
            $reads = switch ($h) { 5 { 45 } 6 { 25 } 7 { 16 } default { 8 } }
            & $stat $h 'DEMO01' 39 $reads
            & $stat $h 'DEMO01' 22 $(if ($h -eq 5) { 310 } else { 30 })
            & $stat $h 'DEMO01' 42 $(if ($h -eq 5) { 62 } else { 6 })
            & $stat $h 'DEMO01' 37 $(if ($h -eq 5) { 44 } else { 12 })
            & $stat $h 'DEMO01' 13 $(switch ($h) { 5 { 540 } 4 { 420 } default { 0 } })
            & $stat $h 'DEMO02' 39 6; & $stat $h 'DEMO02' 22 20; & $stat $h 'DEMO02' 42 5; & $stat $h 'DEMO02' 13 0
        }
        Add-HealthRows $store 'perf_stat_hour' 'hour_ms,server,counter,instance,n,sum,min,max' $rows.ToArray()
        Add-HealthRows $store 'perf_detail_hour' 'hour_ms,server,counter,instance,n,sum,min,max' @(
            @(($last - 5 * $hour), 'DEMO01', 39, $db1, 60, 1500, 20, 45), @(($last - 5 * $hour), 'DEMO01', 39, $db2, 60, 900, 10, 28), @(($last - 6 * $hour), 'DEMO01', 39, $db1, 60, 900, 10, 25),
            @(($last - 5 * $hour), 'DEMO01', 45, $db1, 60, 120, 1, 3))
        $bell = foreach ($m in 0..59) { [Math]::Round(5 + 40 * [Math]::Exp(-[Math]::Pow(($m - 40) / 9.0, 2)), 1) }
        Add-HealthMinutes $store ($last - 5 * $hour) 'DEMO01' 39 $db1 $bell
        Add-HealthMinutes $store ($last - 6 * $hour) 'DEMO01' 39 $db1 @(1, 2, 24, 25, $null, 22)
        foreach ($server in 'DEMO01', 'DEMO02') { Set-HealthMetadata $store $server $last }
        Set-HealthMetadata $store 'DEMO01' $last '2 of 46 planned counters have no column (Netlogon)'
    }
    finally { $store.Dispose() }

    function New-StaticReport([string]$Name, [string[]]$Listed = @()) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $script:EndMs; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $q.DecommissionServers = [string[]]$Listed
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    }
    $script:ReportUrl = [Uri]::new((New-StaticReport 'static').HtmlPath).AbsoluteUri
    $script:ListedUrl = [Uri]::new((New-StaticReport 'listed' @('DEMO03')).HtmlPath).AbsoluteUri

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true; $o.Zone = $script:Settings.Zone
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
    $o.Notices = [ExchangeLogReport.ServeNotices]::new()
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
    $lastDay = [DateTimeOffset]::FromUnixTimeMilliseconds($script:EndMs - 1).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $script:Days = "day=$lastDay&days=3"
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
    function Open-Door([string]$Label) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#doors .door')].find(d => d.querySelector('.tile-label').textContent === '$Label').click(), true" | Out-Null }
    function Open-Sub([string]$Label) { Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tabs button')].find(b => b.firstChild.textContent === '$Label').click(), true" | Out-Null }
    $script:Ready = 'document.querySelectorAll("#doors .door").length >= 4 && document.querySelectorAll("#tabs button").length > 0'
    $script:Panel = '.tab-panel:not([hidden])'
    # The tiles of the open overview, label to value.
    $script:ReadTiles = 'JSON.stringify(Object.fromEntries([...document.querySelectorAll(".tab-panel:not([hidden]) .hl-tiles .tile")].map(t => [t.querySelector(".tile-label").textContent, t.querySelector("strong").textContent])))'
    # The state classes of the 24 squares of a server on the day shown.
    $script:ReadRow = 'JSON.stringify((server => { const label = [...document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-s")].find(s => s.textContent === server); if (!label) return null; const cells = []; for (let n = label.nextElementSibling; n && cells.length < 24; n = n.nextElementSibling) cells.push(n.className.replace("hl-cell ", "").replace(" sel", "")); return cells; })("__SERVER__"))'
    function Get-Row([string]$Server) { Invoke-ExlJs $script:Edge $script:ReadRow.Replace('__SERVER__', $Server) | ConvertFrom-Json }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Health in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
    }

    It 'shows the hours over a threshold on the door of the header, under the Content-Security-Policy with no violation' {
        Wait-ExlJs $script:Edge '(() => { const d = [...document.querySelectorAll("#doors .door")].find(x => x.querySelector(".tile-label").textContent === "Health"); return d && d.querySelector("strong").textContent !== "-"; })()' 60 | Should -BeTrue
        $door = Invoke-ExlJs $script:Edge '(() => { const d = [...document.querySelectorAll("#doors .door")].find(x => x.querySelector(".tile-label").textContent === "Health"); return d.querySelector("strong").textContent + "|" + d.querySelector("small").textContent; })()'
        $door | Should -Be '2 h|server hours over a threshold'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'draws the six tiles of the overview and the hours over a threshold of each server for each day, and says no counter is collected on DEMO03' {
        Open-Door 'Health'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-tiles .tile").length > 0' 60 | Should -BeTrue
        $tiles = Invoke-ExlJs $script:Edge $script:ReadTiles | ConvertFrom-Json -AsHashtable
        $tiles['Servers within thresholds'] | Should -Be '1 / 2'
        $tiles['Counters over a threshold'] | Should -Be '2'
        $tiles['Client access latency (MAPI over HTTP)'] | Should -Be '310 ms'
        $tiles['Slowest database'] | Should -Be '45 ms'
        $tiles['LDAP search time'] | Should -Be '62 ms'
        $rows = Invoke-ExlJs $script:Edge 'JSON.stringify([...document.querySelectorAll(".tab-panel:not([hidden]) .hl-panel tr")].slice(1).map(r => [...r.cells].map(c => c.textContent)))' | ConvertFrom-Json
        $demo1 = @($rows | Where-Object { $_[0] -eq 'DEMO01' })[0]
        $demo1[$demo1.Count - 1] | Should -Be '2'
        $demo3 = @($rows | Where-Object { $_[0] -eq 'DEMO03' })[0]
        $demo3[1] | Should -Be 'No performance counter is collected on this server.'
        (Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden])").textContent') | Should -Match 'DEMO01: 2 of 46 planned counters have no column \(Netlogon\)'
    }

    It 'draws one square for each hour of a day, the state of each server, and no state for the hours after the end of the data' {
        Open-Sub 'Hour by hour'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-cell").length > 0' 60 | Should -BeTrue
        # The report is in the time zone of the demonstration (one hour after UTC): the data ends at 13:00 on the day shown.
        $one = Get-Row 'DEMO01'
        @($one).Count | Should -Be 24
        @($one[0..5] | Select-Object -Unique) | Should -Be @('a')
        @($one[6..8]) | Should -Be @('b', 'c', 'd')
        @($one[9..13] | Select-Object -Unique) | Should -Be @('a')
        @($one[14..23] | Select-Object -Unique) | Should -Be @('empty')
        @((Get-Row 'DEMO02')[0..13] | Select-Object -Unique) | Should -Be @('a')
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-none")].map(n => n.textContent).join("|")') | Should -Be 'No performance counter is collected on this server.'
    }

    It 'reads a server at an hour: its state, the worst series minute by minute with its threshold, the counters of the hour and where to go from there' {
        Invoke-ExlJs $script:Edge '(() => { const s = [...document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-s")].find(x => x.textContent === "DEMO01"); const cells = []; for (let n = s.nextElementSibling; n && cells.length < 24; n = n.nextElementSibling) cells.push(n); cells[8].click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#hl-focus .hl-chart svg path.hl-line")' 30 | Should -BeTrue
        $state = Invoke-ExlJs $script:Edge '(() => { const f = document.getElementById("hl-focus"); return { head: f.querySelector(".hl-head").textContent, rows: [...f.querySelectorAll("table tr")].slice(1).map(r => [...r.cells].map(c => c.textContent)), buttons: [...f.querySelectorAll(".hl-around button")].map(b => b.textContent), label: f.querySelector("svg").getAttribute("aria-label"), sel: document.querySelectorAll(".hl-cell.sel").length }; })()'
        $state.head | Should -Match '^DEMO01 at 2026-12-02 08:00Over twice a threshold$'
        $state.label | Should -Match 'I/O Database Reads \(Attached\) Average Latency minute by minute$'
        $state.sel | Should -Be 1
        $reads = @($state.rows | Where-Object { $_[1] -match 'Database Reads' })[0]
        $reads[2] | Should -Be '22.5 ms'
        $reads[3] | Should -Be '45 ms'
        $reads[4] | Should -Be 'under 20 ms'
        $reads[5] | Should -Be 'Over threshold'
        @($state.buttons) | Should -Contain 'Queues at that hour'
        @($state.buttons) | Should -Contain 'Databases of DEMO01'
    }

    It 'says what a report keeps: the counters of the hours over a threshold, not of every hour' {
        Invoke-ExlJs $script:Edge '(() => { const s = [...document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-s")].find(x => x.textContent === "DEMO02"); s.nextElementSibling.click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("hl-focus") && /DEMO02 at/.test(document.getElementById("hl-focus").textContent)' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("hl-focus").textContent') | Should -Match 'This report keeps the counters of the hours over a threshold only'
    }

    It 'lists the counters of each server with their state, narrows to the ones over a threshold, and draws the curve of one with its minutes' {
        Open-Sub 'Counters'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open").length > 0' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open").length') | Should -Be 9
        Invoke-ExlJs $script:Edge '(() => { const b = document.querySelector(".tab-panel:not([hidden]) .hl-filters input[type=checkbox]"); b.click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open").length === 2' 30 | Should -BeTrue
        $names = Invoke-ExlJs $script:Edge 'JSON.stringify([...document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open")].map(r => r.cells[2].textContent + "|" + r.cells[8].textContent))' | ConvertFrom-Json
        @($names | Sort-Object) | Should -Be @('MSExchange ADAccess Domain Controllers: LDAP Search Time|Over threshold', 'MSExchange Database ==> Instances: I/O Database Reads (Attached) Average Latency|Over threshold')
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open")].find(r => /Database Reads/.test(r.cells[2].textContent)).click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) tr.hl-detail svg path")' 30 | Should -BeTrue
        $detail = Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) tr.hl-detail").textContent'
        $detail | Should -Match 'under 20 ms'
        $detail | Should -Match 'Minutes over the threshold'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'adds the latency of the databases to Databases, from the databases that the counters kept' {
        Open-Sub 'Databases'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .db-table tbody tr").length > 0' 60 | Should -BeTrue
        $table = Invoke-ExlJs $script:Edge 'JSON.stringify({ head: [...document.querySelectorAll(".tab-panel:not([hidden]) .db-table th")].map(h => h.textContent), rows: [...document.querySelectorAll(".tab-panel:not([hidden]) .db-table tbody tr:not(.db-detail)")].map(r => [...r.cells].map(c => c.textContent)) })' | ConvertFrom-Json
        $table.head[2] | Should -Be 'Store RPC latency (worst hour)'
        $table.head[3] | Should -Be 'Database reads (worst hour)'
        $one = @($table.rows | Where-Object { $_[0] -eq 'DB01' })[0]
        $one[1] | Should -Be 'DEMO01'
        $one[3] | Should -Be '45'
        $one[5] | Should -Be '3'
        $one[$one.Count - 1] | Should -Be 'Over threshold'
        $two = @($table.rows | Where-Object { $_[0] -eq 'DB02' })[0]
        $two[3] | Should -Be '28'
        $two[2] | Should -Be '-'
    }

    It 'fits the table of the databases, its state included, in its container at the widths of the page, and never scrolls the page sideways' {
        $measure = 'JSON.stringify((() => { const t = document.querySelector(".tab-panel:not([hidden]) .db-table"), w = t.parentElement, r = w.getBoundingClientRect(), pills = [...t.querySelectorAll("tbody tr:not(.db-detail) td:last-child .pill")].map(p => p.getBoundingClientRect()); return { fit: t.scrollWidth <= w.clientWidth + 1, pills: pills.length > 0 && pills.every(p => p.left >= r.left - 1 && p.right <= r.right + 1), page: document.documentElement.scrollWidth <= innerWidth + 1 }; })())'
        try {
            foreach ($width in 1600, 1280) {
                [void](Invoke-ExlCdp $script:Edge 'Emulation.setDeviceMetricsOverride' @{ width = $width; height = 900; deviceScaleFactor = 1; mobile = $false })
                Wait-ExlJs $script:Edge "innerWidth === $width" 30 | Should -BeTrue
                $m = Invoke-ExlJs $script:Edge $measure | ConvertFrom-Json
                $m.fit | Should -BeTrue -Because "the table fits in its container at $width"
                $m.pills | Should -BeTrue -Because "the state of every row is inside its container at $width"
                $m.page | Should -BeTrue -Because "the page does not scroll sideways at $width"
            }
            foreach ($width in 900, 420) {
                [void](Invoke-ExlCdp $script:Edge 'Emulation.setDeviceMetricsOverride' @{ width = $width; height = 900; deviceScaleFactor = 1; mobile = $false })
                Wait-ExlJs $script:Edge "innerWidth === $width" 30 | Should -BeTrue
                (Invoke-ExlJs $script:Edge $measure | ConvertFrom-Json).page | Should -BeTrue -Because "the page does not scroll sideways at $width"
            }
        } finally { [void](Invoke-ExlCdp $script:Edge 'Emulation.setDeviceMetricsOverride' @{ width = 1600; height = 1100; deviceScaleFactor = 1; mobile = $false }) }
    }

    It 'says the sentence of Hour by hour once, and shows the name of a listed server with its pill in the label of its line' {
        Open-Fresh $script:ListedUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        Open-Door 'Health'
        Open-Sub 'Hour by hour'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-cell").length > 0' 60 | Should -BeTrue
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .hl-heat .hl-s[data-server=DEMO03] .pill.decom")' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '(document.body.innerText.match(/One line per server, one square per hour/g) || []).length') | Should -Be 1
        $label = Invoke-ExlJs $script:Edge '(() => { const l = document.querySelector(".tab-panel:not([hidden]) .hl-heat .hl-s[data-server=DEMO03]"), r = l.getBoundingClientRect(), p = l.querySelector(".pill").getBoundingClientRect(), n = getComputedStyle(l); return { text: l.firstChild.textContent, whole: l.scrollWidth <= l.clientWidth + 1, pill: p.right <= r.right + 1 && p.left >= r.left, cut: n.textOverflow === "ellipsis" }; })()'
        $label.text | Should -Be 'DEMO03'
        $label.whole | Should -BeTrue
        $label.pill | Should -BeTrue
        $label.cut | Should -BeFalse
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'says measured on the back pressure of a server that has counters, in the queues and in the Mail flow overview, with the link to its health at that hour' {
        Open-Door 'Mail flow'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .mf-tiles .tile").length >= 4' 60 | Should -BeTrue
        Wait-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) .mf-tiles .tile")].some(t => t.querySelector(".tile-label").textContent === "Back pressure" && t.querySelector("strong").textContent !== "...")' 60 | Should -BeTrue
        $tile = Invoke-ExlJs $script:Edge '(() => { const t = [...document.querySelectorAll(".tab-panel:not([hidden]) .mf-tiles .tile")].find(x => x.querySelector(".tile-label").textContent === "Back pressure"); return t.querySelector("small").textContent; })()'
        $tile | Should -Match '^DEMO01, 2026-12-02 08:00 to 10:00, measured$'
        Open-Sub 'Queues over time'
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) #qs-demo01")' 60 | Should -BeTrue
        $pill = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo01 > summary .pill")].map(p => p.textContent).join("|")'
        $pill | Should -Match 'Back pressure 12-02 08:00 to 09:59, measured'
        Invoke-ExlJs $script:Edge 'document.getElementById("qs-demo01").open = true, true' | Out-Null
        $link = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo01 .q-link")].map(b => b.textContent).join("|")'
        $link | Should -Match 'Health of DEMO01 at that hour'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo01 .q-link")].find(b => /Health of/.test(b.textContent)).click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.getElementById("hl-focus") && /^DEMO01 at 2026-12-02 08:00/.test(document.getElementById("hl-focus").textContent)' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'location.hash') | Should -Match 'view=health&tab=hours'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'follows the light and the dark scheme' {
        $light = Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector("#hl-focus .hl-chart .hl-line")).stroke'
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "dark"), true' | Out-Null
        $dark = Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector("#hl-focus .hl-chart .hl-line")).stroke'
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "light"), true' | Out-Null
        $light | Should -Not -BeNullOrEmpty
        $dark | Should -Not -Be $light
    }
}

Describe 'Health in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$script:Days"
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
    }

    It 'draws the door, the overview and the squares from the routes of the portal, with no violation' {
        Wait-ExlJs $script:Edge '(() => { const d = [...document.querySelectorAll("#doors .door")].find(x => x.querySelector(".tile-label").textContent === "Health"); return d && d.querySelector("strong").textContent === "2 h"; })()' 60 | Should -BeTrue
        Open-Door 'Health'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-tiles .tile").length > 0' 60 | Should -BeTrue
        $tiles = Invoke-ExlJs $script:Edge $script:ReadTiles | ConvertFrom-Json -AsHashtable
        $tiles['Servers within thresholds'] | Should -Be '1 / 2'
        $tiles['Slowest database'] | Should -Be '45 ms'
        Open-Sub 'Hour by hour'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-cell").length > 0' 60 | Should -BeTrue
        @((Get-Row 'DEMO01')[6..8]) | Should -Be @('b', 'c', 'd')
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'reads any hour of a server from the portal: every counter of the hour, not only the ones over a threshold' {
        Invoke-ExlJs $script:Edge '(() => { const s = [...document.querySelectorAll(".tab-panel:not([hidden]) .hl-heat .hl-s")].find(x => x.textContent === "DEMO02"); s.nextElementSibling.click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#hl-focus table tr").length > 4' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("hl-focus").textContent') | Should -Match 'MSExchange MapiHttp Emsmdb: Averaged Latency'
    }

    It 'draws the hourly curve of a counter from the portal' {
        Open-Sub 'Counters'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open").length === 9' 60 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) tr.hl-open")].find(r => /Database Reads/.test(r.cells[2].textContent) && r.cells[0].textContent === "DEMO01").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) tr.hl-detail svg path.hl-line")' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) tr.hl-detail").textContent') | Should -Match 'Solid line: the hourly average'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'says measured on the back pressure of the queues of a server that has counters' {
        Open-Door 'Mail flow'
        Open-Sub 'Queues over time'
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) #qs-demo01")' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#qs-demo01 > summary .pill")].map(p => p.textContent).join("|")') | Should -Match 'Back pressure .*, measured'
    }
}
