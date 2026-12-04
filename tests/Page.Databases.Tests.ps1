#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# Health, Databases in a real browser, static report and portal: the table of the databases read from the daily sizes of the collection (no performance
# counter), its order, the mark of low free space, the estimate of the time left, the curve of a database, and what the view says when nothing was read.
# A hidden headless Microsoft Edge driven through the DevTools protocol (tests\support\Cdp.ps1) on the demonstration data. Tagged Browser: skipped where
# Edge is not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-databases-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $end = Get-DemoEnd
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End $end | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:EndMs = [DateTimeOffset]::new($end, [TimeSpan]::Zero).ToUnixTimeMilliseconds() + 3600000
    $script:LastDay = [DateTimeOffset]::new($end.Date, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $day = 86400000L

    # Forty daily readings on two servers: DB01 grows 1 GB a day on a volume that has 140 GB free of 1000 GB (low, full in about 140 days), DB02 does not grow,
    # DB03 has three readings (no estimate), DB04 grows slowly on a large volume (more than a year), DB05 is on the second server and its volume was not read.
    $rows = [Collections.Generic.List[string]]::new()
    $add = {
        param([int]$d, $server, $name, [long]$bytes, [Nullable[long]]$free, [Nullable[long]]$total)
        $text = '({0},''{1}'',''{2}'',{3},{4},{5},{6},{7})' -f ($script:LastDay - $d * $day), $server, $name, $bytes, $(if ($null -eq $free) { 'NULL' } else { $free }), $(if ($null -eq $total) { 'NULL' } else { $total }), $(if ($null -eq $free) { 'NULL' } else { 40GB }), $(if ($null -eq $free) { 'NULL' } else { 100GB })
        $rows.Add($text)
    }
    foreach ($d in 0..39) {
        & $add $d 'DEMO01' 'DB01' (100GB - $d * 1GB) (140GB + $d * 1GB) 1000GB
        & $add $d 'DEMO01' 'DB02' 80GB (600GB) 1000GB
        & $add $d 'DEMO02' 'DB04' (50GB - $d * 100MB) (800GB + $d * 100MB) 1000GB
        & $add $d 'DEMO02' 'DB05' (20GB - $d * 1GB / 10) $null $null
    }
    foreach ($d in 0..2) { & $add $d 'DEMO01' 'DB03' (5GB - $d * 1GB) (500GB) 1000GB }
    $store = Open-ExlStore -Settings $script:Settings
    try { $store.Exec('INSERT INTO database_size_day(day_ms, server, database, bytes, volume_free, volume_total, log_volume_free, log_volume_total) VALUES' + ($rows -join ',') + ';') }
    finally { $store.Dispose() }

    function New-StaticReport([string]$Name) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = $script:EndMs; $q.StartMs = $q.EndMs - 5 * 86400000
        $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
        $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
        $q.OutputFolder = Join-Path $script:Work $Name
        $store = Open-ExlStore -Settings $script:Settings -ReadOnly
        try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    }
    $script:ReportUrl = [Uri]::new((New-StaticReport 'static').HtmlPath).AbsoluteUri

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true; $o.Zone = $script:Settings.Zone
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
    $o.Notices = [ExchangeLogReport.ServeNotices]::new()
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    if (-not $o.Notices.Started.Wait(30000)) { throw 'The portal did not start.' }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
    $last = [DateTimeOffset]::FromUnixTimeMilliseconds($script:EndMs - 1).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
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
    function Show-Databases {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(d => d.querySelector(".tile-label").textContent === "Health").click(), true' | Out-Null
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Databases").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .db-table tbody tr, .tab-panel:not([hidden]) .db-empty").length > 0' 60 | Should -BeTrue
    }
    # The rows of the table of the open sub-view: database, server, size, growth, free space, time left, state.
    $script:ReadRows = 'JSON.stringify([...document.querySelectorAll(".tab-panel:not([hidden]) .db-table tbody tr:not(.db-detail)")].map(r => [...r.cells].map(c => c.textContent)))'
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Health, Databases in a static report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#doors .door").length >= 4 && document.querySelectorAll("#tabs button").length > 0' 120 | Should -BeTrue
        Show-Databases
    }

    It 'opens under the Content-Security-Policy with no violation and no page exception' {
        @(Get-PageFaults).Count | Should -Be 0
        (Invoke-ExlJs $script:Edge 'location.hash') | Should -Be '#view=health&tab=databases'
    }

    It 'draws one row for each database, the least free space first, with its size, its growth, the free space of its volume and the time left, with no performance counter' {
        $rows = Invoke-ExlJs $script:Edge $script:ReadRows | ConvertFrom-Json
        @($rows | ForEach-Object { $_[0] }) | Should -Be @('DB01', 'DB03', 'DB02', 'DB04', 'DB05')
        $one = $rows[0]
        $one[1] | Should -Be 'DEMO01'
        $one[2] | Should -Be '100 GB'
        $one[3] | Should -Be '+7 GB'
        $one[4] | Should -Be '140 GB (14 %)'
        $one[5] | Should -Be 'about 140 days'
        $one[6] | Should -Be 'Low free space'
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .hl-servers").length') | Should -Be 0
    }

    It 'marks a database whose volume has less free space than the threshold, and gives no growth before seven readings' {
        $rows = Invoke-ExlJs $script:Edge $script:ReadRows | ConvertFrom-Json
        $three = @($rows | Where-Object { $_[0] -eq 'DB03' })[0]
        $three[3] | Should -Be '-'
        $three[5] | Should -Be 'needs 7 daily readings'
        ($rows | Where-Object { $_[0] -eq 'DB02' })[3] | Should -Be '0 B'
        ($rows | Where-Object { $_[0] -eq 'DB02' })[5] | Should -Be 'does not grow'
        ($rows | Where-Object { $_[0] -eq 'DB04' })[5] | Should -Be 'more than a year'
        ($rows | Where-Object { $_[0] -eq 'DB04' })[6] | Should -Be 'Within threshold'
        $five = @($rows | Where-Object { $_[0] -eq 'DB05' })[0]
        $five[4] | Should -Be '-'
        $five[5] | Should -Be 'volume not read'
        $five[6] | Should -Be 'Volume not read'
    }

    It 'opens the detail of a database with its curve, and closes it again, with the keyboard' {
        Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .db-table .db-open").focus(), true' | Out-Null
        Invoke-ExlJs $script:Edge 'document.activeElement.click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) tr.db-detail")' 30 | Should -BeTrue
        $state = Invoke-ExlJs $script:Edge @'
(() => { const d = document.querySelector(".tab-panel:not([hidden]) tr.db-detail");
  return { facts: [...d.querySelectorAll("dt")].map(t => t.textContent), paths: [...d.querySelectorAll("svg path")].map(p => p.getAttribute("class")), limit: d.querySelectorAll("svg .db-limit").length,
    label: d.querySelector("svg").getAttribute("aria-label"), at: d.querySelector("dl").textContent, expanded: document.querySelector(".tab-panel:not([hidden]) .db-open").getAttribute("aria-expanded") }; })()
'@
        $state.facts | Should -Contain 'Free space, log volume'
        $state.facts | Should -Contain 'At this rate'
        @($state.paths) | Should -Contain 'db-size'
        @($state.paths) | Should -Contain 'db-room'
        $state.limit | Should -Be 1
        $state.label | Should -Match '^DB01 on DEMO01: size of the file and free space of its volume, 40 days, from \d{4}-\d\d-\d\d\.$'
        $state.at | Should -Match 'full in about 140 days'
        $state.expanded | Should -Be 'true'
        Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .db-open").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '!document.querySelector(".tab-panel:not([hidden]) tr.db-detail")' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'sorts by a column, in both directions, and keeps the open detail with its database' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) .db-table th button")].find(b => b.textContent === "Size").click(), true' | Out-Null
        $rows = Invoke-ExlJs $script:Edge $script:ReadRows | ConvertFrom-Json
        @($rows | ForEach-Object { $_[0] }) | Should -Be @('DB03', 'DB05', 'DB04', 'DB02', 'DB01')
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".tab-panel:not([hidden]) .db-table th button")].find(b => b.textContent === "Size").click(), true' | Out-Null
        $rows = Invoke-ExlJs $script:Edge $script:ReadRows | ConvertFrom-Json
        @($rows | ForEach-Object { $_[0] }) | Should -Be @('DB01', 'DB02', 'DB04', 'DB05', 'DB03')
        (Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .db-table th button[aria-sort]").textContent') | Should -Be 'Size'
    }

    It 'narrows to the server of the scope' {
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = [...s.options].find(o => o.value && /demo02/i.test(o.value)).value; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .db-table tbody tr:not(.db-detail)").length === 2' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '(() => { const s = document.getElementById("scope-server"); s.value = ""; s.dispatchEvent(new Event("change", { bubbles: true })); return true; })()' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll(".tab-panel:not([hidden]) .db-table tbody tr:not(.db-detail)").length === 5' 30 | Should -BeTrue
    }

    It 'states the estimate and the threshold under the table' {
        $note = Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) p.hl-note").textContent'
        $note | Should -Match '^5 databases, 1 with low free space \(under 15 % of the volume\)\. Read since \d{4}-\d\d-\d\d, once a day\. An estimate for the volume: the free space of the volume divided by its growth'
    }

    It 'follows the light and the dark scheme' {
        Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .db-open").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) tr.db-detail svg .db-size")' 30 | Should -BeTrue
        $light = Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector(".tab-panel:not([hidden]) .db-detail .db-size")).stroke'
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "dark"), true' | Out-Null
        $dark = Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector(".tab-panel:not([hidden]) .db-detail .db-size")).stroke'
        Invoke-ExlJs $script:Edge 'document.documentElement.setAttribute("data-theme", "light"), true' | Out-Null
        $light | Should -Not -BeNullOrEmpty
        $dark | Should -Not -Be $light
    }
}

Describe 'Health, Databases in the portal' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$script:Days"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#doors .door").length >= 4 && document.querySelectorAll("#tabs button").length > 0' 120 | Should -BeTrue
        Show-Databases
    }

    It 'draws the same table from /api/health/databases, with no violation' {
        $rows = Invoke-ExlJs $script:Edge $script:ReadRows | ConvertFrom-Json
        @($rows | ForEach-Object { $_[0] }) | Should -Be @('DB01', 'DB03', 'DB02', 'DB04', 'DB05')
        $rows[0][5] | Should -Be 'about 140 days'
        @(Get-PageFaults).Count | Should -Be 0
    }

    It 'draws a database that is markup as text' {
        $state = Invoke-ExlJs $script:Edge '(() => { const body = document.querySelector(".tab-panel:not([hidden])"); return { img: body.querySelectorAll("img").length, rows: body.querySelectorAll(".db-table tbody tr").length }; })()'
        $state.img | Should -Be 0
        $state.rows | Should -BeGreaterThan 0
    }
}

Describe 'Health, Databases with nothing read' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'says that nothing was read, and what reads it, when the database holds no size' {
        $store = Open-ExlStore -Settings $script:Settings
        try { $store.Exec('DELETE FROM database_size_day;') } finally { $store.Dispose() }
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&tab=sessions&$script:Days"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#doors .door").length >= 4 && document.querySelectorAll("#tabs button").length > 0' 120 | Should -BeTrue
        Show-Databases
        (Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden]) .db-table")') | Should -BeNullOrEmpty
        (Invoke-ExlJs $script:Edge 'document.querySelector(".tab-panel:not([hidden])").textContent') | Should -Match 'No size of a database was read in this period\. They are read once a day at each collection, once -Mode Discover has recorded the databases'
        @(Get-PageFaults).Count | Should -Be 0
    }
}
