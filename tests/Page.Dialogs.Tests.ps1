#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The links from a dialog to the other views in a real browser, static reports and portal: Around this session, user, message and SMTP client, one button
# per view in the dialog of a server, the link to Health only for a server with counters, each fact of a message once, and the Messages grid without Family.
# A hidden headless Microsoft Edge driven through the DevTools protocol (tests\support\Cdp.ps1), with the real template and help file. Tagged Browser:
# skipped where Edge is not installed. Run it after the module is loaded and the engine initialised, like Page.Modules.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-dialogs-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null; $script:PrefixPortal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)

    # The synthetic logs span two days up to a fixed hour of the UTC day, not up to the hour of the run.
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $endMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Days = 'day=' + [TimeZoneInfo]::ConvertTime([DateTimeOffset]::new($end, [TimeSpan]::Zero), $script:Settings.Zone).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) + '&days=3'
    $script:Listed = 'DEMO03'

    function New-StaticReport([string]$Name, [bool]$Detailed, [bool]$Edge = $false, [bool]$Csv = $false, $Settings = $script:Settings, [string[]]$Listed = @($script:Listed)) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $endMs + 3600000; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.DetailCutoffMs = $endMs - 14 * 86400000L
        $q.Detailed = $Detailed; $q.Edge = $Edge; $q.WriteHtml = $true; $q.WriteCsv = $Csv; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $names = if ($Edge) { @($Settings.Servers.Name)[0..0] } else { @($Settings.Servers.Name) }
        $q.ConfiguredServers = [string[]]$names; $q.Zone = $Settings.Zone; $q.TimeZoneName = $Settings.Report.TimeZone
        if ($Edge) { $q.EdgeServers = [string[]]$names; $q.Servers = [string[]]$names } elseif ($Listed.Count) { $q.DecommissionServers = [string[]]$Listed }
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $store = Open-ExlStore -Settings $Settings -ReadOnly
        try { ([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath } finally { $store.Dispose() }
    }
    $detailedPath = New-StaticReport 'detailed' $true $false $true
    $script:DetailedUrl = [Uri]::new($detailedPath).AbsoluteUri
    $script:CsvFolder = Split-Path $detailedPath -Parent
    $script:UsageUrl = [Uri]::new((New-StaticReport 'usage' $false)).AbsoluteUri
    $script:EdgeUrl = [Uri]::new((New-StaticReport 'edge' $true $true)).AbsoluteUri
    # The same report with the counters of DEMO01 collected, as the overview of the Health view says it (the first server entry of that overview is DEMO01).
    $text = [IO.File]::ReadAllText($detailedPath)
    $marker = '"health":{"available":true,"collected":false,'
    $entry = '{"server":"DEMO01","collected":false,'
    $at = $text.IndexOf($marker)
    if ($at -lt 0) { throw 'The overview of the Health view was not found in the report.' }
    $first = $text.IndexOf($entry, $at)
    if ($first -lt 0) { throw 'The entry of DEMO01 was not found in the overview of the Health view.' }
    $text = $text.Substring(0, $at) + '"health":{"available":true,"collected":true,' + $text.Substring($at + $marker.Length, $first - $at - $marker.Length) + '{"server":"DEMO01","collected":true,' + $text.Substring($first + $entry.Length)
    $counted = Join-Path $script:Work 'counted'; [void][IO.Directory]::CreateDirectory($counted)
    [IO.File]::WriteAllText((Join-Path $counted 'report.html'), $text, [Text.UTF8Encoding]::new($false))
    $script:CountedUrl = [Uri]::new((Join-Path $counted 'report.html')).AbsoluteUri

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 60; $o.AggregateTimeoutSeconds = 120
    $o.Zone = $script:Settings.Zone; $o.DecommissionServers = [string[]]@($script:Listed); $o.CollectedServers = [string[]]@($script:Settings.Servers.Name)
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
        Start-Sleep -Milliseconds 50
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }

    # Two servers whose names start the same, one of them the start of the other. A second portal answers the same search on the server.
    $made = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'prefix') -End $end.ToString('o') -ServerName 'MBX1,MBX10,MBX2,MBX3' 2>&1
    $prefix = [regex]::Match(($made | Out-String), '(?s)\{\s*"Database".*\}').Value | ConvertFrom-Json
    $prefixSettings = Import-ExlConfiguration -Path $prefix.Config -Root $script:Root
    $prefixPath = New-StaticReport 'prefix' $true $false $true $prefixSettings @()
    $script:PrefixUrl = [Uri]::new($prefixPath).AbsoluteUri
    $csv = @(Get-ChildItem -LiteralPath (Split-Path $prefixPath -Parent) -Recurse -Filter '*-Messages.csv' | Select-Object -First 1)
    $script:PrefixMessages = @(Import-Csv -LiteralPath $csv[0].FullName -Delimiter ';')
    $o2 = [ExchangeLogReport.ServeOptions]::new()
    $o2.DatabasePath = $prefix.Database; $o2.WebRoot = Join-Path $script:Root 'templates'; $o2.Port = 0; $o2.NoBrowser = $true
    $o2.ReadyFile = Join-Path $script:Work 'ready-prefix.json'; $o2.ReadyFileWithToken = $true; $o2.RequestTimeoutSeconds = 60; $o2.AggregateTimeoutSeconds = 120
    $o2.Zone = $prefixSettings.Zone
    $task2 = [ExchangeLogReport.ServeHost]::RunAsync($o2, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o2.ReadyFile)) {
        if ($task2.IsCompleted) { $task2.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
        Start-Sleep -Milliseconds 50
    }
    $ready2 = Get-Content -LiteralPath $o2.ReadyFile -Raw | ConvertFrom-Json
    $script:PrefixPortal = [pscustomobject]@{ Task = $task2; Url = $ready2.url.TrimEnd('/'); Token = $ready2.token }
    $script:Edge = Start-ExlEdge -WorkFolder $script:Work -Width 1600 -Height 1100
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
    $script:Loaded = 'document.querySelector("#doors .door") && document.querySelectorAll("#views .vbtn").length > 1 && document.querySelector("#tab-panel-overview-mail .mf-tiles .tile, #tab-panel-overview-usage .tile")'
    function Open-Place([string]$View, [string]$Sub = '') {
        Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#views .vbtn')].find(b => b.textContent === '$View').click(), true" | Out-Null
        if (-not $Sub) { return }
        # The tab is chosen again while the first place of the page may still be opening over it.
        $condition = "(() => { const a = document.querySelector('#tabs button.active'); return !!a && a.firstChild.textContent === '$Sub' && document.querySelectorAll('.grid-row').length > 0 && !document.querySelector('.grid-row.loading') && !/^Loading/.test(document.getElementById('tab-caption').textContent); })()"
        $drawn = $false
        for ($attempt = 0; $attempt -lt 3 -and -not $drawn; $attempt++) {
            Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tabs button')].find(b => !b.hidden && b.firstChild.textContent === '$Sub').click(), true" | Out-Null
            $drawn = Wait-ExlJs $script:Edge $condition 20
        }
        $drawn | Should -BeTrue -Because "$View > $Sub has rows"
    }
    # Opens the first row whose text matches; returns when the dialog holds its block of links.
    function Open-Row([string]$Pattern = '.') {
        Invoke-ExlJs $script:Edge "(() => { const r = [...document.querySelectorAll('.grid-row')].find(x => /$Pattern/.test(x.textContent)); if (!r) return false; r.focus(); r.click(); return true; })()" | Should -BeTrue -Because $Pattern
        Wait-ExlJs $script:Edge 'document.getElementById("detail").open && document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
    }
    function Close-Dialog { Invoke-ExlJs $script:Edge 'document.getElementById("detail").open && document.getElementById("detail").close(), true' | Out-Null }
    function Get-Around {
        Invoke-ExlJs $script:Edge '(() => { const s = document.querySelector("#detail-body .exl-around"); return s ? { title: s.querySelector("h3").textContent, buttons: [...s.querySelectorAll("button")].map(b => b.textContent).join("|"), group: s.querySelector("[role=group]").getAttribute("aria-labelledby") === s.querySelector("h3").id } : null; })()'
    }
    function Press([string]$Label) {
        Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#detail-body .exl-around button')].find(b => b.textContent === '$Label').click(), true" | Out-Null
    }
    function Get-Place {
        Invoke-ExlJs $script:Edge '(() => ({ open: document.getElementById("detail").open, view: (document.querySelector("#views .vbtn.active") || {}).textContent, tab: [...document.querySelectorAll("#tabs button.active")].map(b => b.firstChild.textContent).join(), chips: [...document.querySelectorAll("#xchips .server-chip")].map(c => c.firstChild.textContent).join(" + "), back: document.querySelector("#views .back").hidden ? "" : document.querySelector("#views .back").textContent }))()'
    }
    function Send-Key([string]$Key, [int]$Code) {
        foreach ($type in 'rawKeyDown', 'keyUp') { [void](Invoke-ExlCdp $script:Edge 'Input.dispatchKeyEvent' @{ type = $type; key = $Key; code = $Key; windowsVirtualKeyCode = $Code }) }
    }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:PrefixPortal -and -not $script:PrefixPortal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:PrefixPortal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:PrefixPortal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:PrefixPortal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The dialogs of a detailed static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:DetailedUrl
        $script:Ready = Wait-ExlJs $script:Edge $script:Loaded 120
    }

    It 'opens under its policy and no page module failed' {
        $script:Ready | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelector(".module-failure") === null') | Should -BeTrue
    }

    It 'draws Around this session under the fields, and opens the sessions of the user and of the server in that hour with chips and Back' {
        Open-Place 'Client access' 'Client sessions'
        Open-Row
        $a = Get-Around
        $a.title | Should -BeExactly 'Around this session'
        $a.group | Should -BeTrue
        $a.buttons | Should -Match '^Sessions of this user\|(Its failed and slow requests\|)?Other sessions on DEMO0\d that hour$'
        $a.buttons | Should -Not -Match 'Health'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around").previousElementSibling.tagName') | Should -BeIn 'DL', 'P'
        Press 'Sessions of this user'
        $p = Get-Place
        $p.open | Should -BeFalse
        $p.view | Should -BeExactly 'Client access'
        $p.tab | Should -BeExactly 'Client sessions'
        $p.chips | Should -Match '^User .+'
        $p.back | Should -Match 'Back to'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Open-Row
        Press ((Get-Around).buttons -split '\|' | Where-Object { $_ -like 'Other sessions on*' })
        $p = Get-Place
        $p.chips | Should -Match '^Server DEMO0\d \+ Hour \d{4}-\d\d-\d\d \d\d:00$'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
    }

    It 'offers the failed and slow requests of the session when it had failures or slow requests, in the hours of the session' {
        Open-Place 'Client access' 'Client sessions'
        Invoke-ExlJs $script:Edge '(() => { const s = document.querySelector("#filters input[type=search]"); s.value = "failures>0"; s.dispatchEvent(new Event("input", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge '(() => { const i = [...document.querySelectorAll("#grid-head div")].findIndex(d => d.textContent === "Failures"), r = document.querySelector(".grid-row"); return !!r && Number(r.children[i].textContent.replace(/[^0-9]/g, "")) > 0; })()' 30 | Should -BeTrue
        Open-Row
        (Get-Around).buttons | Should -Match 'Its failed and slow requests'
        Press 'Its failed and slow requests'
        $p = Get-Place
        $p.tab | Should -BeExactly 'Failed and slow requests'
        $p.chips | Should -Match '^User .+ \+ From \d{4}-\d\d-\d\d \d\d:\d\d to \d{4}-\d\d-\d\d \d\d:\d\d$'
        $p.open | Should -BeFalse
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0 || !document.getElementById("empty").hidden' 30 | Should -BeTrue
    }

    It 'closes with Escape and gives the focus back to the row, and reaches the buttons with the Tab key' {
        Open-Place 'Client access' 'Client sessions'
        Open-Row
        Send-Key 'Escape' 27
        Wait-ExlJs $script:Edge '!document.getElementById("detail").open' 10 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.activeElement.classList.contains("grid-row")') | Should -BeTrue
        Open-Row
        $reached = $false
        for ($i = 0; $i -lt 40 -and -not $reached; $i++) {
            Send-Key 'Tab' 9
            $reached = [bool](Invoke-ExlJs $script:Edge '!!document.activeElement.closest("#detail-body .exl-around")')
        }
        $reached | Should -BeTrue
        Close-Dialog
    }

    It 'draws Around this user, with the sessions, the messages sent and the way the user signs in' {
        Open-Place 'Client access' 'Users and devices'
        Open-Row 'contoso'
        $a = Get-Around
        $a.title | Should -BeExactly 'Around this user'
        $a.buttons | Should -BeExactly 'Client sessions|Messages sent|Modern against legacy authentication'
        Press 'Client sessions'
        (Get-Place).chips | Should -Match '^User .+'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Open-Row 'contoso'
        Press 'Messages sent'
        $p = Get-Place
        $p.tab | Should -BeExactly 'Messages'
        $p.chips | Should -Match '^Sender .+@.+'
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Open-Row 'contoso'
        Press 'Modern against legacy authentication'
        (Get-Place).view | Should -BeExactly 'Usage'
    }

    It 'draws Around this message between the result of each recipient and the steps, shows each fact once, and opens the queues of the hour' {
        Open-Place 'Mail flow' 'Messages'
        Open-Row 'Delivered'
        $a = Get-Around
        $a.title | Should -BeExactly 'Around this message'
        $a.buttons | Should -Match '^Queues of DEMO0\d at \d\d:00\|Other messages on DEMO0\d that hour\|Messages of this sender$'
        $order = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body .msg-chrono > h3, #detail-body .msg-chrono > .exl-around")].map(n => n.tagName === "H3" ? n.textContent : "around").join("|")'
        $order | Should -BeExactly 'Final result for each recipient|around|What happened, step by step|Is it one message? (identity)'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body dt")].filter(d => d.getClientRects().length > 0).map(d => d.textContent).join("|")') | Should -BeExactly 'Message-ID|Sendings|Seen on|Direction'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body dl:not(.msg-kv)").length') | Should -Be 0
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .exl-around").length') | Should -Be 1
        Press ((($a.buttons -split '\|') | Where-Object { $_ -like 'Queues of*' }) | Select-Object -First 1)
        $p = Get-Place
        $p.open | Should -BeFalse
        $p.view | Should -BeExactly 'Mail flow'
        $p.tab | Should -BeExactly 'Queues over time'
        Wait-ExlJs $script:Edge 'document.querySelector(".q-server")' 30 | Should -BeTrue
    }

    It 'opens the other messages of the hour on the server as chips' {
        Open-Place 'Mail flow' 'Messages'
        Open-Row 'Delivered'
        Press ((Get-Around).buttons -split '\|' | Where-Object { $_ -like 'Other messages on*' })
        $p = Get-Place
        $p.tab | Should -BeExactly 'Messages'
        $p.chips | Should -Match '^Hour \d{4}-\d\d-\d\d \d\d:00 \+ Server DEMO0\d$'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
    }

    It 'draws the dialog of a mail refused during the SMTP conversation with its block too' {
        Open-Place 'Mail flow' 'Messages'
        Invoke-ExlJs $script:Edge '(() => { const s = document.querySelector("#filters input[type=search]"); s.value = "direction:smtp"; s.dispatchEvent(new Event("input", { bubbles: true })); return true; })()' | Out-Null
        if (Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 15) {
            Open-Row
            (Get-Around).title | Should -BeExactly 'Around this message'
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body dl:not(.msg-kv)").length') | Should -Be 0
        }
    }

    It 'draws Around this SMTP client with the messages and the queues of its servers, and the view of a server to decommission' {
        Open-Place 'Mail flow' 'SMTP clients'
        Open-Row
        $a = Get-Around
        $a.title | Should -BeExactly 'Around this SMTP client'
        $a.buttons | Should -Match '^Messages through DEMO0\d\|Queues of DEMO0\d'
        Press ((($a.buttons -split '\|') | Where-Object { $_ -like 'Messages through*' }) | Select-Object -First 1)
        $p = Get-Place
        $p.tab | Should -BeExactly 'Messages'
        $p.chips | Should -Match '^Server DEMO0\d$'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
    }

    It 'draws one button per view in the dialog of a server, with the decommission view only for a listed server' {
        Open-Place 'Usage'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#cards [data-server]").length === 3' 30 | Should -BeTrue
        foreach ($server in 'DEMO01', 'DEMO03') {
            Invoke-ExlJs $script:Edge "document.querySelector('#cards [data-server=$server]').click(), true" | Out-Null
            Wait-ExlJs $script:Edge 'document.getElementById("detail").open && document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
            $a = Get-Around
            $a.title | Should -BeExactly 'This server in each view'
            if ($server -eq $script:Listed) { $a.buttons | Should -BeExactly 'Mail flow: its queues|Mail flow: its SMTP clients|Client access: its users|Usage: who and what still uses it' }
            else { $a.buttons | Should -BeExactly 'Mail flow: its queues|Mail flow: its SMTP clients|Client access: its users' }
            Close-Dialog
        }
        Invoke-ExlJs $script:Edge 'document.querySelector("#cards [data-server=DEMO03]").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
        Press 'Usage: who and what still uses it'
        $p = Get-Place
        $p.open | Should -BeFalse
        $p.view | Should -BeExactly 'Servers to decommission'
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Invoke-ExlJs $script:Edge 'document.querySelector("#cards [data-server=DEMO01]").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
        Press 'Client access: its users'
        $p = Get-Place
        $p.tab | Should -BeExactly 'Users and devices'
        $p.chips | Should -BeExactly 'Server DEMO01'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
    }

    It 'offers no link to Health in any dialog, no performance counter being collected' {
        foreach ($case in @(@('Mail flow', 'Messages', 'Delivered'), @('Client access', 'Client sessions', '.'))) {
            Open-Place $case[0] $case[1]
            Open-Row $case[2]
            Start-Sleep -Milliseconds 300
            (Get-Around).buttons | Should -Not -Match 'Health'
            Close-Dialog
        }
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'shows the Messages grid without Family and keeps Family and Status (3.1) in the CSV file' {
        Open-Place 'Mail flow' 'Messages'
        $heads = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div")].map(d => d.textContent).join("|")'
        $heads | Should -Not -Match '(^|\|)Family(\||$)'
        $heads | Should -Match '(^|\|)Result(\||$)'
        $csv = @(Get-ChildItem -LiteralPath $script:CsvFolder -Recurse -Filter '*-Messages.csv' | Select-Object -First 1)
        $csv.Count | Should -Be 1
        $names = ([IO.File]::ReadAllLines($csv[0].FullName, [Text.Encoding]::UTF8)[0].TrimStart([char]0xFEFF) -split ';').ForEach({ $_.Trim('"') })
        $names | Should -Contain 'Family'
        $names | Should -Contain 'Status (3.1)'
    }
}

Describe 'The link to Health in the dialogs of a report whose counters are collected' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:CountedUrl
        $script:Ready = Wait-ExlJs $script:Edge $script:Loaded 120
    }

    It 'offers Health for the server that has counters and for no other, in the dialogs of a session, a message and a server' {
        $script:Ready | Should -BeTrue
        Open-Place 'Client access' 'Client sessions'
        Invoke-ExlJs $script:Edge '(() => { const s = document.querySelector("#filters input[type=search]"); s.value = "server:DEMO01"; s.dispatchEvent(new Event("input", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const r = [...document.querySelectorAll(".grid-row")].find(x => /DEMO01/.test(x.textContent)); r.click(); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around button")' 30 | Should -BeTrue
        Wait-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body .exl-around button")].some(b => /^Health of/.test(b.textContent))' 10 | Should -BeTrue
        ((Get-Around).buttons -split '\|')[0] | Should -Match '^Health of DEMO01 at \d\d:\d\d$'
        Close-Dialog
        Open-Place 'Usage'
        Invoke-ExlJs $script:Edge 'document.querySelector("#cards [data-server=DEMO01]").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body .exl-around button")].some(b => b.textContent === "Health: its counters")' 15 | Should -BeTrue
        Close-Dialog
        Invoke-ExlJs $script:Edge 'document.querySelector("#cards [data-server=DEMO02]").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
        Start-Sleep -Milliseconds 500
        (Get-Around).buttons | Should -Not -Match 'Health'
    }
}

Describe 'The dialogs of a Usage report and of an Edge Transport report' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'draws the server dialog of a Usage report with the views it has, and no list it does not hold' {
        Open-Fresh $script:UsageUrl
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#views .vbtn").length > 1 && document.querySelector("#cards [data-server]")' 120 | Should -BeTrue
        Open-Place 'Usage'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#cards [data-server]").length > 0' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#cards [data-server=DEMO01]").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
        (Get-Around).buttons | Should -BeExactly 'Mail flow: its queues|Mail flow: its SMTP clients|Client access: its users'
        Press 'Mail flow: its queues'
        (Get-Place).tab | Should -BeExactly 'Queues over time'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'draws the dialogs of an Edge Transport report without the views it lacks' {
        Open-Fresh $script:EdgeUrl
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 6' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge 'document.getElementById("servers-block").hidden') | Should -BeTrue
        Open-Place 'Mail flow' 'SMTP clients'
        Open-Row
        $a = Get-Around
        $a.title | Should -BeExactly 'Around this SMTP client'
        $a.buttons | Should -Match 'Queues of '
        $a.buttons | Should -Not -Match 'Client access|Usage|Health'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'The dialogs of the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=client&$script:Days"
        $script:Ready = Wait-ExlJs $script:Edge 'window.__exlStats && document.querySelector("#doors .door") && document.querySelectorAll("#views .vbtn").length > 1' 120
    }

    It 'draws Around this session in the portal and opens the sessions of the user as a chip, with rows' {
        $script:Ready | Should -BeTrue
        Open-Place 'Client access' 'Client sessions'
        Open-Row
        (Get-Around).title | Should -BeExactly 'Around this session'
        Press 'Sessions of this user'
        (Get-Place).chips | Should -Match '^User .+'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0 && !document.querySelector(".grid-row.loading")' 60 | Should -BeTrue
    }

    It 'draws Around this message in the portal, once, and no field list of the earlier layout' {
        Open-Place 'Mail flow' 'Messages'
        Open-Row 'Delivered'
        (Get-Around).title | Should -BeExactly 'Around this message'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .exl-around").length') | Should -Be 1
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body dl:not(.msg-kv)").length') | Should -Be 0
        Press ((Get-Around).buttons -split '\|' | Where-Object { $_ -like 'Other messages on*' })
        (Get-Place).chips | Should -Match '^Hour \d{4}-\d\d-\d\d \d\d:00 \+ Server DEMO0\d$'
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".grid-row").length > 0 && !document.querySelector(".grid-row.loading")' 60 | Should -BeTrue
    }

    It 'draws the server dialog of the portal with the decommission button for the listed server' {
        Open-Place 'Usage'
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#cards [data-server]").length === 3' 60 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#cards [data-server=DEMO03]").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector("#detail-body .exl-around")' 30 | Should -BeTrue
        (Get-Around).buttons | Should -BeExactly 'Mail flow: its queues|Mail flow: its SMTP clients|Client access: its users|Usage: who and what still uses it'
        @(Get-PageFaults).Count | Should -Be 0
    }
}

Describe 'Servers whose names start the same' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        function Get-Tokens($Row) { @(([string]$Row.Servers) -split '\s*(?:,|>)\s*' | Where-Object { $_ }) }
        $script:Exact1 = @($script:PrefixMessages | Where-Object { (Get-Tokens $_) -contains 'MBX1' }).Count
        $script:Contains1 = @($script:PrefixMessages | Where-Object { ([string]$_.Servers) -like '*MBX1*' }).Count
        $script:Exact10 = @($script:PrefixMessages | Where-Object { (Get-Tokens $_) -contains 'MBX10' }).Count
        # Searches the open list and returns the number of rows kept, as the page states it.
        function Search-Count([string]$Text) {
            Invoke-ExlJs $script:Edge "(() => { const s = document.querySelector('#filters input[type=search]'); s.value = '$($Text.Replace("'", "\'"))'; s.dispatchEvent(new Event('input', { bubbles: true })); return true; })()" | Out-Null
            $expression = "(() => { const m = /^([\d,]+) of ([\d,]+) rows?/.exec(document.getElementById('result-state').textContent); return m && document.querySelector('#filters input[type=search]').value === '$($Text.Replace("'", "\'"))' ? m[1].replace(/,/g, '') : null; })()"
            Start-Sleep -Milliseconds 1500
            Wait-ExlJs $script:Edge "$expression !== null" 60 | Should -BeTrue -Because $Text
            [int](Invoke-ExlJs $script:Edge $expression)
        }
    }

    It 'has messages on one of the servers and on the other, and some that name only the longer name' {
        $script:Exact1 | Should -BeGreaterThan 0
        $script:Exact10 | Should -BeGreaterThan 0
        $script:Contains1 | Should -BeGreaterThan $script:Exact1
    }

    It 'matches the exact name as one of the servers of a message in the page, and the name as a part only without the equal sign' {
        Open-Fresh $script:PrefixUrl
        Wait-ExlJs $script:Edge $script:Loaded 120 | Should -BeTrue
        Open-Place 'Mail flow' 'Messages'
        (Search-Count 'servers:"=MBX1"') | Should -Be $script:Exact1
        (Search-Count 'servers:"MBX1"') | Should -Be $script:Contains1
        (Search-Count 'servers:"=MBX10"') | Should -Be $script:Exact10
        (Search-Count 'servers:"=MBX"') | Should -Be 0
    }

    It 'opens the messages of the hour on one server from a message with that server only, not those of the server named like it' {
        Open-Fresh $script:PrefixUrl
        Wait-ExlJs $script:Edge $script:Loaded 120 | Should -BeTrue
        Open-Place 'Mail flow' 'Messages'
        Search-Count 'servers:"=MBX1" -servers:"=MBX10"' | Out-Null
        Open-Row
        $button = (Get-Around).buttons -split '\|' | Where-Object { $_ -like 'Other messages on MBX1 that hour' }
        $button | Should -Not -BeNullOrEmpty
        Press $button
        $chips = (Get-Place).chips
        $chips | Should -Match '^Hour (\d{4}-\d\d-\d\d \d\d):00 \+ Server MBX1$'
        $hour = [regex]::Match($chips, '^Hour (\d{4}-\d\d-\d\d \d\d):00').Groups[1].Value
        $expected = @($script:PrefixMessages | Where-Object { (Get-Tokens $_) -contains 'MBX1' -and ([string]$_.'First event').StartsWith($hour) }).Count
        $expected | Should -BeGreaterThan 0
        Wait-ExlJs $script:Edge "(() => { const m = /^([\d,]+) of /.exec(document.getElementById('result-state').textContent); return !!m && Number(m[1].replace(/,/g, '')) === $expected; })()" 30 | Should -BeTrue -Because "the hour $hour holds $expected messages on MBX1"
    }

    It 'matches the exact name in the answers of the portal, which reads the search on the server: the same count as the CSV file, day by day' {
        $end = Get-DemoEnd
        $first = $end.AddDays(-3)
        function Get-Total([string]$More) {
            $sum = 0
            foreach ($d in 0..3) {
                $from = $first.AddDays($d)
                $address = "$($script:PrefixPortal.Url)/api/messages/count?from=$([uri]::EscapeDataString($first.ToString('yyyy-MM-ddTHH:mm:ssZ')))&to=$([uri]::EscapeDataString($end.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ')))&orderFrom=$([uri]::EscapeDataString($from.ToString('yyyy-MM-ddTHH:mm:ssZ')))&orderTo=$([uri]::EscapeDataString($from.AddDays(1).ToString('yyyy-MM-ddTHH:mm:ssZ')))$More"
                $answer = Invoke-WebRequest -Uri $address -Headers @{ 'X-Portal-Token' = $script:PrefixPortal.Token } -SkipHttpErrorCheck
                $answer.StatusCode | Should -Be 200 -Because $answer.Content
                $sum += [int]($answer.Content | ConvertFrom-Json).total
            }
            $sum
        }
        (Get-Total '') | Should -Be $script:PrefixMessages.Count
        (Get-Total ('&q=' + [uri]::EscapeDataString('servers:"=MBX1"'))) | Should -Be $script:Exact1
        (Get-Total ('&f.Servers=' + [uri]::EscapeDataString('=MBX10'))) | Should -Be $script:Exact10
        (Get-Total ('&q=' + [uri]::EscapeDataString('servers:"MBX1"'))) | Should -Be $script:Contains1
    }
}
