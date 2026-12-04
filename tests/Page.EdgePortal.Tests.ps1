#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The portal of a database of Edge Transport servers in a real browser: the doors Mail flow and Health, the six tiles and By server of the overview, the lists
# of the mail, no User filter in the day bar. A hidden headless Microsoft Edge driven through the DevTools protocol (tests\support\Cdp.ps1) on the Edge fixture
# (tests\support\EdgeFixture.ps1). Tagged Browser: skipped where Edge is not installed. The figures are checked in Edge.Portal.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-edgeportal-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null; $script:Portal = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Root $script:Root
    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Fixture.Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
    $o.Zone = [TimeZoneInfo]::Utc; $o.CollectedServers = [string[]]$script:Fixture.Servers
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
        Start-Sleep -Milliseconds 50
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
    $last = $script:Fixture.FirstDay.AddDays(1).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $script:Days = "day=$last&days=2"

    $script:Edge = Start-ExlEdge -WorkFolder $script:Work
    [void](Invoke-ExlCdp $script:Edge 'Log.enable')
    [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')
    function Get-PageFaults {
        [void](Invoke-ExlCdp $script:Edge 'Runtime.evaluate' @{ expression = '0'; returnByValue = $true })
        @($script:Edge.Events | Where-Object { ($_.method -eq 'Log.entryAdded' -and $_.params.entry.text -match 'Content Security Policy') -or $_.method -eq 'Runtime.exceptionThrown' })
    }
}

AfterAll {
    Stop-ExlEdge $script:Edge
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The portal of Edge Transport servers in the page' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-ExlPage $script:Edge 'about:blank'
        Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
        $script:Edge.Events.Clear()
        Open-ExlPage $script:Edge "$($script:Portal.Url)/#token=$($script:Portal.Token)&view=mail&$script:Days"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile").length === 6 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' 180 | Should -BeTrue
        $script:State = Invoke-ExlJs $script:Edge @'
(() => {
  const panel = document.getElementById("tab-panel-overview-mail");
  return {
    doors: [...document.querySelectorAll("#doors .door .tile-label")].map(d => d.textContent).join("|"),
    tiles: [...panel.querySelectorAll(".mf-tiles button.tile")].map(b => b.querySelector(".tile-label").textContent + "=" + b.querySelector("strong").textContent + "|" + b.querySelector(".go").textContent),
    tabs: [...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|"),
    day: { user: !!document.getElementById("day-user"), server: !!document.getElementById("day-server") },
    rows: [...panel.querySelectorAll(".mf-panel table.mini tr")].slice(1).map(r => r.children[0].textContent + "=" + r.children[2].textContent + "|" + r.children[3].textContent + "|" + r.children[4].textContent),
    charts: panel.querySelectorAll(".mf-chart").length, summary: document.querySelector("#top-panel-summary summary").textContent
  };
})()
'@
    }
    It 'has the doors of an Edge report and no User filter in the day bar' {
        $script:State.doors | Should -Be 'Mail flow|Health'
        $script:State.day.user | Should -BeFalse
        $script:State.day.server | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the six tiles of an Edge report with the figures of the database' {
        @($script:State.tiles | ForEach-Object { ($_ -split '=')[0] }) | Should -Be @('Received from the Internet', 'Sent to the Internet', 'Refused during SMTP', 'Deferred', 'Slower than 5 min', 'Back pressure')
        $script:State.tiles[0] | Should -Be 'Received from the Internet=32|Opens SMTP clients, the mail received'
        $script:State.tiles[1] | Should -Be 'Sent to the Internet=16|Opens SMTP clients, the mail sent'
        $script:State.tiles[2] | Should -Match '^Refused during SMTP=52\|'
        $script:State.tiles[3] | Should -Match '^Deferred=8\|Opens Messages, Deferrals above 0$'
    }
    It 'has By server with the figures of each server and Activity by day, and the sub-views of the mail of the portal' {
        $script:State.rows[0] | Should -Match '^EDGE01=16\|26\|8$'
        $script:State.rows[1] | Should -Match '^EDGE02=16\|26\|8$'
        $script:State.charts | Should -Be 2
        $script:State.tabs | Should -Be 'Overview|Mail statistics|Messages|SMTP clients|Queues over time'
        $script:State.summary | Should -Be 'What this selection says'
    }
    It 'opens the lines of one direction of the SMTP clients from the tiles Received and Sent' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-tiles button.tile")].find(b => b.querySelector(".tile-label").textContent === "Received from the Internet").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '/^SMTP clients/.test(document.querySelector("#tabs button.active").textContent) && /m\.Direction=Receive/.test(location.hash)' 60 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '!document.getElementById("tab-panel-overview-mail").hidden' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-tiles button.tile")].find(b => b.querySelector(".tile-label").textContent === "Sent to the Internet").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '/^SMTP clients/.test(document.querySelector("#tabs button.active").textContent) && /m\.Direction=Send/.test(location.hash)' 60 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws the mail statistics of an Edge report with who refused' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => !b.hidden && b.firstChild.textContent === "Mail statistics").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-mailstats details.ms-fold").length === 8' 120 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-mailstats details.ms-fold > summary .ms-ft")].map(n => n.textContent).join("|")') | Should -Be 'Why mail was refused or deferred|TLS versions and ciphers|Top sending hosts|Top destinations|By server and connector|Top domains|Delivery time|Message size'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#ms-refusals table tr")].map(r => r.children[1].textContent).join("|")') | Should -Match 'Content filtering'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'opens the Health view of Edge servers from the Health door with no Databases tab and no place holder' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(b => b.querySelector(".tile-label").textContent === "Health").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'location.hash.startsWith("#view=health") && !document.getElementById("tab-panel-overview-health").hidden' 60 | Should -BeTrue
        $health = Invoke-ExlJs $script:Edge '({ tabs: [...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|"), text: document.getElementById("tab-panel-overview-health").textContent })'
        $health.tabs | Should -Be 'Overview|Hour by hour|Counters|What the data covers'
        $health.text | Should -Not -Match 'being built'
        @(Get-PageFaults).Count | Should -Be 0
    }
}
