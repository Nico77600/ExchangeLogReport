#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The device cards, the timeline, the device filter and the chips in a real browser, static report and portal: a hidden headless Microsoft Edge
# driven through the DevTools protocol (tests\support\Cdp.ps1), over the synthetic store of tests\fixtures\P04. Tagged Browser: skipped where
# Edge is not installed. Run it after the module is loaded and the engine initialised, like Serve.Page.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-devices-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    if (-not ('ExchangeLogReport.ServeOptions' -as [type])) {
        Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
        Initialize-ExlEngine -Root $script:Root 3>$null
    }
    [void][IO.Directory]::CreateDirectory($script:Work)
    . (Join-Path $PSScriptRoot 'fixtures\P04\New-DeviceStore.ps1')
    $script:Store = New-DeviceStore -Path (Join-Path $script:Work 'devices.sqlite') -BulkSessions 4000
    $template = Join-Path $script:Root 'templates\Report.template.html'
    $script:Detailed = Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'detailed') -Html $true -Template $template
    $script:Usage = Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'usage') -Detailed $false -Html $true -Template $template
    $script:Off = Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'off') -Devices $false -Html $true -Template $template
    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Store.FilePath; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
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
    # Opens the detail of an account from the Users tab (a static report or the portal, once loaded).
    function Open-User([string]$User) {
        $User = $User.Replace('\', '\\')
        Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0' 120 | Should -BeTrue
        [void](Invoke-ExlJs $script:Edge '(() => { const t = Array.from(document.querySelectorAll("#tabs button")).find(b => /^Users/.test(b.textContent)); t.click(); return true; })()')
        Wait-ExlJs $script:Edge "Array.from(document.querySelectorAll('.grid-row')).some(r => r.textContent.includes('$User'))" 60 | Should -BeTrue
        [void](Invoke-ExlJs $script:Edge "(() => { Array.from(document.querySelectorAll('.grid-row')).find(r => r.textContent.includes('$User')).click(); return true; })()")
    }
    function Send-Key([string]$Key, [string]$Code, [int]$VirtualKey) {
        [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyDown'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey })
        [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = 'keyUp'; key = $Key; code = $Code; windowsVirtualKeyCode = $VirtualKey })
    }
    $script:Hash = '#tab=users'
    $script:PortalUrl = "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=users&day=2026-10-14&days=1"
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Store) { $script:Store.Dispose() }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Page: devices in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\alice'
        $script:Ready = Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length > 0 && document.querySelectorAll("#detail-body tr.dx-day").length > 0' 30
    }

    It 'draws one card per device, lettered by activity, with how it was identified' {
        $script:Ready | Should -BeTrue
        $cards = Invoke-ExlJs $script:Edge 'Array.from(document.querySelectorAll("#detail-body .dx-card")).map(c => ({ letter: c.querySelector(".dx-dot").textContent, text: c.innerText }))'
        @($cards).Count | Should -Be 5
        ($cards | ForEach-Object { $_.letter }) | Should -Be @('A', 'B', 'C', 'D', 'E')
        $cards[0].text | Should -Match 'Windows PC - Outlook 16.0'
        $cards[0].text | Should -Match 'Identified by\s+address \+ Outlook build'
        $cards[1].text | Should -Match 'Identified by\s+ActiveSync device ID'
        $cards[1].text | Should -Match 'Basic'
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body").innerText.includes("Computers are told apart by their address.")' | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body").innerText.includes("5 devices used this account between")' | Should -BeTrue
    }

    It 'leaves the data columns out of the detail and keeps the 3.1 table under "Show as table"' {
        Invoke-ExlJs $script:Edge 'Array.from(document.querySelectorAll("#detail-body h3")).some(h => h.textContent === "Devices" || h.textContent === "Device timeline")' | Should -BeFalse
        Invoke-ExlJs $script:Edge '(() => { const d = document.querySelector("#detail-body details.dx-fold"); return !!d && d.querySelector("summary").textContent === "Show as table" && d.querySelectorAll("table.mini tr").length > 5 && !d.open; })()' | Should -BeTrue
    }

    It 'draws the timeline with one line per device and one block per session, and a diamond for each session with failures' {
        $t = Invoke-ExlJs $script:Edge '(() => { const s = document.querySelector("#detail-body svg.dx-lanes"); return { lanes: s.querySelectorAll("g").length, blocks: s.querySelectorAll("rect.dx-bar").length, diamonds: s.querySelectorAll("path.dx-fail").length, label: s.getAttribute("aria-label") }; })()'
        $t.lanes | Should -Be 5
        $t.blocks | Should -Be 35
        $t.diamonds | Should -Be 4
        $t.label | Should -Match 'Sessions of contoso\\alice per device'
    }

    It 'puts a device chip in each line of the list, with a day separator, and agrees with the cards on the counts' {
        $list = Invoke-ExlJs $script:Edge '(() => { const rows = Array.from(document.querySelectorAll("#detail-body tr[data-dx-device]")); const by = {}; for (const r of rows) { const l = r.querySelector(".dx-dot").textContent; by[l] = (by[l] || 0) + 1; } return { rows: rows.length, by, days: document.querySelectorAll("#detail-body tr.dx-day").length, head: Array.from(document.querySelector("#detail-body tr[data-dx-device]").closest("table").rows[0].children).slice(0, 3).map(c => c.textContent) }; })()'
        $list.rows | Should -Be 35
        $list.by.A | Should -Be 14
        $list.by.B | Should -Be 9
        $list.by.C | Should -Be 7
        $list.by.D | Should -Be 3
        $list.by.E | Should -Be 2
        $list.days | Should -BeGreaterThan 1
        $list.head | Should -Be @('Start', 'Device', 'Duration')
    }

    It 'filters the list and the timeline together when a card is clicked, and by failures only' {
        [void](Invoke-ExlJs $script:Edge '(() => { document.querySelectorAll("#detail-body .dx-card")[1].click(); return true; })()')
        $on = Invoke-ExlJs $script:Edge '(() => ({ shown: Array.from(document.querySelectorAll("#detail-body tr[data-dx-device]")).filter(r => !r.hidden).length, pressed: document.querySelectorAll("#detail-body .dx-card[aria-pressed=true]").length, dimmed: document.querySelectorAll("#detail-body svg.dx-lanes g[opacity]").length, count: Array.from(document.querySelectorAll("#detail-body .dx-pick .muted")).pop().textContent }))()'
        $on.shown | Should -Be 9
        $on.pressed | Should -Be 1
        $on.dimmed | Should -Be 4
        $on.count | Should -Match '^9 of 35 sessions, oldest first'
        [void](Invoke-ExlJs $script:Edge '(() => { Array.from(document.querySelectorAll("#detail-body .dx-pick button")).find(b => b.textContent === "All devices").click(); Array.from(document.querySelectorAll("#detail-body .dx-pick button")).find(b => b.textContent === "Failures only").click(); return true; })()')
        (Invoke-ExlJs $script:Edge 'Array.from(document.querySelectorAll("#detail-body tr[data-dx-device]")).filter(r => !r.hidden).length') | Should -Be 4
        [void](Invoke-ExlJs $script:Edge '(() => { Array.from(document.querySelectorAll("#detail-body .dx-pick button")).find(b => b.textContent === "Failures only").click(); return true; })()')
        (Invoke-ExlJs $script:Edge 'Array.from(document.querySelectorAll("#detail-body tr[data-dx-device]")).filter(r => !r.hidden).length') | Should -Be 35
    }

    It 'opens the detail of a session from its block of the timeline' {
        [void](Invoke-ExlJs $script:Edge '(() => { document.querySelector("#detail-body svg.dx-lanes rect.dx-bar.click").dispatchEvent(new MouseEvent("click", { bubbles: true })); return true; })()')
        Wait-ExlJs $script:Edge 'document.getElementById("detail-title").textContent.includes("contoso\\alice - ")' 20 | Should -BeTrue
    }

    It 'draws the zoom of the timeline, one day and six hours, with a slider' {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\alice'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body svg.dx-lanes rect.dx-bar").length === 35' 30 | Should -BeTrue
        [void](Invoke-ExlJs $script:Edge '(() => { Array.from(document.querySelectorAll("#detail-body .dx-zoom button")).find(b => b.textContent === "6 hours").click(); return true; })()')
        $zoom = Invoke-ExlJs $script:Edge '(() => ({ blocks: document.querySelectorAll("#detail-body svg.dx-lanes rect.dx-bar").length, slider: !document.querySelector("#detail-body .dx-zoom input").hidden }))()'
        $zoom.slider | Should -BeTrue
        $zoom.blocks | Should -BeLessThan 35
    }

    It 'draws one cell per device and hour for an account above 2,000 sessions, within a time limit' {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + $script:Hash)
        $watch = [Diagnostics.Stopwatch]::StartNew()
        Open-User 'contoso\service'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body svg.dx-lanes rect.dx-bar").length > 0' 30 | Should -BeTrue
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 30
        $t = Invoke-ExlJs $script:Edge '(() => ({ blocks: document.querySelectorAll("#detail-body svg.dx-lanes rect.dx-bar").length, text: document.querySelector("#detail-body .dx").innerText }))()'
        $t.blocks | Should -BeLessThan 100
        $t.text | Should -Match 'one hour of one device'
    }

    It 'shows the device as a chip in the Device column of the client sessions, after the user, and filters on it' {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + '#tab=sessions&q=device%3AiPhone')
        Wait-ExlJs $script:Edge 'window.__exlStats && __exlStats.seq > 0 && document.querySelectorAll(".grid-row").length > 0' 120 | Should -BeTrue
        $head = Invoke-ExlJs $script:Edge 'Array.from(document.querySelectorAll("#grid-head > div")).slice(0, 8).map(d => d.textContent)'
        $head[0] | Should -Be 'Start'
        $head | Should -Contain 'Device'
        $head.IndexOf('Device') | Should -Be ($head.IndexOf('User') + 1)
        # The filter of the address is applied once the table is complete.
        Wait-ExlJs $script:Edge '(() => { const c = Array.from(document.querySelectorAll(".grid-row .dx-chip")); return c.length > 0 && c.every(x => /iPhone/.test(x.textContent)); })()' 60 | Should -BeTrue
    }

    It 'raises no CSP violation and no exception' {
        Get-PageFaults | Should -BeNullOrEmpty
    }

    It 'shows a user agent made of HTML as text' {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\eve'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length === 1' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .dx-card").innerText.includes("<img")' | Should -BeTrue
        Invoke-ExlJs $script:Edge '!document.querySelector("#detail-body img") && window.__pwned === undefined' | Should -BeTrue
        Get-PageFaults | Should -BeNullOrEmpty
    }

    It 'reaches the cards, the filter buttons and the zoom with the keyboard' {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\alice'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length === 5' 30 | Should -BeTrue
        $reached = @{}
        for ($i = 0; $i -lt 60; $i++) {
            Send-Key 'Tab' 'Tab' 9
            $kind = Invoke-ExlJs $script:Edge '(() => { const a = document.activeElement; return a && a.matches(".dx-card") ? "card" : a && a.closest(".dx-pick") ? "filter" : a && a.closest(".dx-zoom") ? "zoom" : ""; })()'
            if ($kind) { $reached[$kind] = $true }
        }
        $reached.Keys | Should -Contain 'card'
        $reached.Keys | Should -Contain 'filter'
        $reached.Keys | Should -Contain 'zoom'
    }
}

Describe 'Page: devices in a Usage report and without the devices' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'shows the cards without a timeline in a Usage report' {
        Open-Fresh ([Uri]::new($script:Usage.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\alice'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length === 5' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '!!document.querySelector("#detail-body svg.dx-lanes")' | Should -BeFalse
        $card = Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .dx-card").innerText'
        $card | Should -Match 'Requests\s+28'
        $card | Should -Not -Match 'Sessions'
        Get-PageFaults | Should -BeNullOrEmpty
    }

    It 'leaves the detail of 3.1 when the devices are off' {
        Open-Fresh ([Uri]::new($script:Off.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\alice'
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body") && Array.from(document.querySelectorAll("#detail-body h3")).some(h => /^Clients and devices \(/.test(h.textContent))' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length' | Should -Be 0
        Get-PageFaults | Should -BeNullOrEmpty
    }

    It 'keeps nothing in the storage of the browser' {
        Open-Fresh ([Uri]::new($script:Detailed.HtmlPath).AbsoluteUri + $script:Hash)
        Open-User 'contoso\alice'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length === 5' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'Object.keys(localStorage).filter(k => k.startsWith("exl-module:devices")).length' | Should -Be 0
    }
}

Describe 'Page: devices in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:PortalUrl
        Open-User 'contoso\alice'
        $script:PortalReady = Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length > 0 && document.querySelectorAll("#detail-body svg.dx-lanes rect.dx-bar").length > 0' 60
    }

    It 'draws the cards and the timeline read from the portal' {
        $script:PortalReady | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .dx-card").length') | Should -Be 5
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body svg.dx-lanes rect.dx-bar").length') | Should -Be 35
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body svg.dx-lanes path.dx-fail").length') | Should -Be 4
    }

    It 'puts a chip in each line of the list, newest first, once the sessions are read' {
        # A user opened before the client sessions are in the page says so (the page asks to open it again): open it again until they are.
        $found = $false
        for ($try = 0; $try -lt 12 -and -not $found; $try++) {
            $found = Wait-ExlJs $script:Edge 'document.querySelectorAll("#detail-body tr[data-dx-device]").length === 35' 15
            if (-not $found) {
                [void](Invoke-ExlJs $script:Edge '(() => { document.getElementById("detail").close(); return true; })()')
                Open-User 'contoso\alice'
            }
        }
        $found | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const r = document.querySelectorAll("#detail-body tr[data-dx-device]"); return Number(r[0].dataset.dxStart) > Number(r[r.length - 1].dataset.dxStart); })()' | Should -BeTrue
    }

    It 'raises no CSP violation and no exception' {
        Get-PageFaults | Should -BeNullOrEmpty
    }
}
