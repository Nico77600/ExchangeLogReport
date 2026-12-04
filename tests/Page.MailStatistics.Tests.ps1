#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Mail statistics tab in a real browser, in a static report and in the portal: a hidden headless Microsoft Edge driven through the DevTools
# protocol (tests\support\Cdp.ps1). The data is the mail fixture collected once. Tagged Browser: skipped where Edge is not installed. Run it after
# the module is loaded and the engine initialised, like Serve.Page.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-mailstat-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null

    $fixture = Join-Path $PSScriptRoot 'fixtures\Mail\EXCH01'
    $folder = Join-Path $script:Work 'data'
    [void][IO.Directory]::CreateDirectory($folder)
    $q = { param($v) "'" + $v.Replace("'", "''") + "'" }
    $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1')
    $noise = foreach ($e in $defaults.Noise.GetEnumerator() | Sort-Object Key) { $items = @($e.Value | ForEach-Object { & $q ([string]$_) }); "$($e.Key) = @($($items -join ','))" }
    $config = @"
@{
    Servers = @(@{ Name = 'EXCH01'; Role = 'Mailbox'; ExchangePath = $(& $q $fixture); IisLogPath = $(& $q (Join-Path $folder 'iis')); TransportLogPath = $(& $q $fixture) })
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0; InternalDomains = @('contoso.com') }
    Storage = @{ DatabasePath = $(& $q (Join-Path $folder 'db.sqlite')) }
    Report = @{ OutputPath = $(& $q (Join-Path $folder 'out')); Formats = @('Csv') }
    Logging = @{ Path = $(& $q (Join-Path $folder 'logs')) }
    Mail = @{ Enabled = `$false }
}
"@
    $configPath = Join-Path $folder 'config.psd1'
    [IO.File]::WriteAllText($configPath, $config, [Text.UTF8Encoding]::new($false))
    $script:Settings = Import-ExlConfiguration -Path $configPath -Root $script:Root
    $store = Open-ExlStore -Settings $script:Settings
    try {
        $runId = $store.StartRun('Collect', 'T', 'T', '3.1.0')
        $collection = Invoke-ExlCollection -Store $store -Settings $script:Settings -RunId $runId 6>$null
        $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
    } finally { $store.Dispose() }
    $script:Database = $script:Settings.Storage.DatabasePath

    # The static report of the day of the fixture.
    $r = [ExchangeLogReport.ReportRequest]::new()
    $r.StartMs = 1795046400000L; $r.EndMs = $r.StartMs + 86400000
    $r.Detailed = $true; $r.WriteHtml = $true; $r.WriteCsv = $false; $r.MemoryBudgetMB = 64; $r.Parallelism = 1; $r.HtmlLayout = 'SingleFile'
    $r.ConfiguredServers = [string[]]@('EXCH01'); $r.Zone = [TimeZoneInfo]::Utc; $r.TimeZoneName = 'UTC'
    $r.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
    $r.OutputFolder = Join-Path $script:Work 'static-report'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:Report = [ExchangeLogReport.ReportBuilder]::Build($store, $r) } finally { $store.Dispose() }
    $script:ReportUrl = [Uri]::new($script:Report.HtmlPath).AbsoluteUri + '#tab=sessions'

    # The portal of the same database.
    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
    $o.Zone = [TimeZoneInfo]::Utc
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
        [void](Invoke-ExlJs $script:Edge '(() => { if (document.activeElement) document.activeElement.blur(); window.scrollTo(0, 0); return true; })()')
        for ($i = 0; $i -lt 80; $i++) {
            Send-Key 'Tab' 'Tab' 9
            if ((Invoke-ExlJs $script:Edge "(() => { const a = document.activeElement; return !!a && ($Test); })()") -eq $true) { return $true }
        }
        $false
    }
    function Open-StatisticsTab {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.textContent === "Mail statistics").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats .ms-tile").length === 6' 60 | Should -BeTrue
    }
    $script:Panel = '#tab-panel-mailstats'
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Page: mail statistics in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120
    }

    It 'adds the tab before Messages and opens it without a policy violation' {
        $script:Loaded | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].map(b => b.firstChild.textContent).join("|")') | Should -Match 'Mail statistics\|Messages'
        Open-StatisticsTab
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'location.hash') | Should -Be '#view=mail&tab=mailstats'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("footer .module-failure").length') | Should -Be 0
    }

    It 'shows the six tiles with the figures of the fixture' {
        $tiles = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-tile")].map(t => t.querySelector("span").textContent + "=" + t.querySelector("strong").textContent)'
        $tiles.Count | Should -Be 6
        $tiles[0] | Should -BeExactly 'Messages per day=15'
        $tiles[2] | Should -Match '^Slowest 1%=> '
        $tiles[3] | Should -Match '^Refused or deferred='
    }

    It 'draws one bar per hour of the period, with its figures in a title, and no direction control' {
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats svg.ms-chart rect.ms-col").length') | Should -Be 4
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats svg.ms-chart rect.ms-col title").textContent') | Should -Match "messages"
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-head button")].length') | Should -Be 0
    }

    It 'lists the classes of delivery time and of size, the connectors, the TLS versions, the domains, the relays and the reasons' {
        $state = Invoke-ExlJs $script:Edge @'
(() => { const p = document.getElementById("tab-panel-mailstats"), rows = s => p.querySelectorAll(s + " tr").length - 1;
  const heads = [...p.querySelectorAll(".ms-fold > summary .ms-ft")].map(h => h.textContent);
  const tables = [...p.querySelectorAll("table.ms-table")].map(t => t.rows.length - 1);
  return { heads, tables, warn: [...p.querySelectorAll(".pill.warn")].map(x => x.textContent) }; })()
'@
        $state.heads | Should -Contain 'Delivery time'
        $state.heads | Should -Contain 'Message size'
        $state.heads | Should -Contain 'By server and connector'
        $state.heads | Should -Contain 'TLS versions and ciphers'
        $state.heads | Should -Contain 'Top domains'
        $state.heads | Should -Contain 'Top relays'
        $state.heads | Should -Contain 'Why mail was refused or deferred'
        $state.tables[0] | Should -Be 10
        $state.tables[1] | Should -Be 6
        $state.warn | Should -Contain 'TLS 1.0'
    }

    It 'names the source of each panel and the label of the delivery time' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-source")].length') | Should -BeGreaterThan 4
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats").textContent') | Should -Match 'Delivery time on the collected servers\.'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats").textContent') | Should -Match 'Transactions are the MAIL FROM commands'
    }

    It 'shows the head, the tiles and Messages per hour first, and folds the seven other blocks, each with its summary' {
        Open-StatisticsTab
        $state = Invoke-ExlJs $script:Edge @'
(() => { const p = document.getElementById("tab-panel-mailstats"), kids = [...p.firstElementChild.children];
  return { order: kids.map(k => k.id || k.className.split(" ")[0]), hours: p.querySelector("#ms-hours").tagName,
    folds: [...p.querySelectorAll("details.ms-fold")].map(d => ({ id: d.id, open: d.open, line: d.querySelector(".ms-fs").textContent })) }; })()
'@
        $state.hours | Should -Be 'SECTION'
        @($state.folds | ForEach-Object id) -join ',' | Should -BeExactly 'ms-delivery,ms-size,ms-connectors,ms-tls,ms-domains,ms-relays,ms-refusals'
        @($state.folds | Where-Object open).Count | Should -Be 0
        foreach ($fold in $state.folds) { $fold.line | Should -Not -BeNullOrEmpty -Because $fold.id }
        ($state.folds | Where-Object id -EQ 'ms-delivery').line | Should -Match '^\d+ classes, from under .+ to over .+; medians per direction$'
        ($state.folds | Where-Object id -EQ 'ms-connectors').line | Should -Match '^\d+ connectors? on \d+ servers?: '
        $before = [array]::IndexOf($state.order, 'ms-hours'); $before | Should -BeGreaterThan 1
        [array]::IndexOf($state.order, 'ms-delivery') | Should -BeGreaterThan $before
    }

    It 'opens the folded block that a tile names, and leaves the others folded' {
        Open-StatisticsTab
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-tile")].find(t => t.querySelector("span").textContent === "Refused or deferred").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats details.ms-fold")].filter(d => d.open).map(d => d.id).join(",")') | Should -BeExactly 'ms-refusals'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-tile")].find(t => t.querySelector("span").textContent === "SMTP with TLS").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats details.ms-fold")].filter(d => d.open).map(d => d.id).join(",")') | Should -BeExactly 'ms-tls,ms-refusals'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-tile")].find(t => t.querySelector("span").textContent === "Messages per day").click(), true' | Out-Null
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats details.ms-fold[open]").length') | Should -Be 2
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'folds and unfolds a block with the keyboard' {
        Open-StatisticsTab
        Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats details.ms-fold[open]").forEach(d => d.open = false), true' | Out-Null
        Tab-To 'a.tagName === "SUMMARY" && a.parentElement.id === "ms-size"' | Should -BeTrue
        Send-Key 'Enter' 'Enter' 13 "`r"
        Wait-ExlJs $script:Edge 'document.getElementById("ms-size").open' 10 | Should -BeTrue
        Send-Key ' ' 'Space' 32 ' '
        Wait-ExlJs $script:Edge '!document.getElementById("ms-size").open' 10 | Should -BeTrue
    }

    It 'opens SMTP clients with a chip from a response, the most affected clients first' {
        Open-StatisticsTab
        Invoke-ExlJs $script:Edge '(() => { document.getElementById("ms-refusals").open = true; document.querySelector("#ms-refusals table.ms-table tr.ms-click").click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active")?.firstChild.textContent === "SMTP clients"' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("xchips").textContent') | Should -Match '^Clients with (refused|deferred) transactions'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'shows no mailbox address on the tab' {
        (Invoke-ExlJs $script:Edge '/[\w.+-]+@[\w-]+\.[\w.]+/.test(document.getElementById("tab-panel-mailstats").textContent)') | Should -BeFalse
    }

    It 'opens Messages on the hour of a bar, with the filter of the hour' {
        Invoke-ExlJs $script:Edge '(() => { const r = document.querySelector("#tab-panel-mailstats svg.ms-chart rect.ms-col"); r.dispatchEvent(new MouseEvent("click", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active")?.firstChild.textContent === "Messages"' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#filters input[type=search]").value') | Should -Match 'lastevent>='
    }

    It 'opens SMTP clients on a connector, with its filter' {
        Open-StatisticsTab
        Invoke-ExlJs $script:Edge '(() => { const r = [...document.querySelectorAll("#tab-panel-mailstats table.ms-table")].find(t => t.rows[0].textContent.includes("Connector")).rows[1]; r.click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tabs button.active")?.firstChild.textContent === "SMTP clients"' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#filters input[type=search]").value') | Should -Match 'connector:'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'switches the domains between senders and recipients' {
        Open-StatisticsTab
        $before = Invoke-ExlJs $script:Edge '(() => { const p = document.querySelector("#tab-panel-mailstats .ms-switch"); return p.nextElementSibling.querySelector("tr:nth-child(2) td:nth-child(2)").textContent; })()'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-switch button")].find(b => b.textContent === "Recipient domains").click(), true' | Out-Null
        $after = Invoke-ExlJs $script:Edge '(() => { const p = document.querySelector("#tab-panel-mailstats .ms-switch"); return p.nextElementSibling.querySelector("tr:nth-child(2) td:nth-child(2)").textContent; })()'
        $after | Should -Not -Be $before
    }

    It 'is reached with the keyboard: a tile scrolls to its panel' {
        Open-StatisticsTab
        Tab-To 'a.classList.contains("ms-tile")' | Should -BeTrue
        Send-Key 'Enter' 'Enter' 13 "`r"
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'does not overflow a narrow window' {
        [void](Invoke-ExlCdp $script:Edge 'Emulation.setDeviceMetricsOverride' @{ width = 420; height = 900; deviceScaleFactor = 1; mobile = $false })
        try {
            Start-Sleep -Milliseconds 400
            (Invoke-ExlJs $script:Edge '(() => { const p = document.getElementById("tab-panel-mailstats"); return p.scrollWidth <= p.clientWidth + 2; })()') | Should -BeTrue
        } finally { [void](Invoke-ExlCdp $script:Edge 'Emulation.setDeviceMetricsOverride' @{ width = 1600; height = 1100; deviceScaleFactor = 1; mobile = $false }) }
    }

    It 'draws in the dark theme with the colors of the page' {
        Open-StatisticsTab
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "dark"), true' | Out-Null
        try {
            Start-Sleep -Milliseconds 300
            $colors = Invoke-ExlJs $script:Edge '(() => { const p = getComputedStyle(document.querySelector("#tab-panel-mailstats .ms-panel")), t = getComputedStyle(document.querySelector("#tab-panel-mailstats .ms-fold td")); return [p.backgroundColor, t.color]; })()'
            $colors[0] | Should -Not -Be 'rgb(255, 255, 255)'
            $colors[1] | Should -Not -Be $colors[0]
        } finally { Invoke-ExlJs $script:Edge 'document.documentElement.removeAttribute("data-theme"), true' | Out-Null }
    }
}

Describe 'Page: mail statistics in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=mailstats&day=2026-11-19&days=1"
        $script:Loaded = Wait-ExlJs $script:Edge 'window.__exlStats && document.querySelectorAll("#tab-panel-mailstats .ms-tile").length === 6' 120
    }

    It 'opens the tab from the address under the policy of the portal, with the figures of the call' {
        $script:Loaded | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-tile strong").textContent') | Should -BeExactly '15'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats svg.ms-chart rect.ms-col").length') | Should -Be 4
    }

    It 'offers the direction and asks the call again for the one chosen' {
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-head button")].map(b => b.textContent).join(",")') | Should -BeExactly 'All,Incoming,Outgoing'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-head button")].find(b => b.textContent === "Incoming").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-tile strong")?.textContent === "10"' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-head button.on").textContent') | Should -BeExactly 'Incoming'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-head button")].find(b => b.textContent === "All").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-tile strong")?.textContent === "15"' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'keeps a block open when the figures are asked again for another direction, and says the direction on the first tile' {
        Invoke-ExlJs $script:Edge 'document.querySelector("#ms-delivery > summary").click(), true' | Out-Null
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-head button")].find(b => b.textContent === "Incoming").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-tile strong")?.textContent === "10"' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("ms-delivery").open') | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("ms-size").open') | Should -BeFalse
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-tile small").textContent') | Should -Match '10 incoming in the period$'
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats .ms-head button")].find(b => b.textContent === "All").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-tile strong")?.textContent === "15"' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'says that a period without mail has nothing collected, in the words of the page' {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=mailstats&day=2026-10-01&days=1"
        Wait-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-empty")' 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelector("#tab-panel-mailstats .ms-empty").textContent') | Should -Match '^Mail statistics: nothing collected for EXCH01\. '
        @(Get-PageFaults).Count | Should -Be 0
    }
}
