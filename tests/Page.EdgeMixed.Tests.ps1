#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The page of a report of Mailbox servers and Edge Transport servers in a real browser: the Mailbox structure, the Edge servers as lines of Mail flow, absent from
# the server cards and the figures of usage, the SMTP destinations of the Edge servers. A hidden headless Microsoft Edge driven through the DevTools protocol
# (tests\support\Cdp.ps1) on the Edge fixture with a Mailbox server (tests\support\EdgeFixture.ps1). Tagged Browser: skipped where Edge is not installed.
# The figures are checked in Edge.Mixed.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-mixed-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'mixed') -MailboxServer 'DEMO01' -Root $script:Root
    $script:Settings = Import-ExlConfiguration -Path $script:Fixture.Config -Root $script:Root
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.StartMs = $script:From; $q.EndMs = $script:From + 2 * 86400000L; $q.Edge = $false; $q.EdgeServers = [string[]]@('EDGE01', 'EDGE02'); $q.ConfiguredServers = [string[]]@('DEMO01', 'EDGE01', 'EDGE02')
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
    $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'; $q.OutputFolder = Join-Path $script:Work 'report'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:Url = [Uri]::new(([ExchangeLogReport.ReportBuilder]::Build($store, $q)).HtmlPath).AbsoluteUri } finally { $store.Dispose() }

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
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'A report of Mailbox servers and Edge Transport servers in the page' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-ExlPage $script:Edge 'about:blank'
        Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
        $script:Edge.Events.Clear()
        Open-ExlPage $script:Edge "$($script:Url)#view=usage&tab=overview"
        Wait-ExlJs $script:Edge 'document.getElementById("progress").hidden && document.querySelector("#tab-panel-overview-usage .card")' 180 | Should -BeTrue
        $script:Usage = Invoke-ExlJs $script:Edge @'
(() => ({
  views: [...document.querySelectorAll("#views .vbtn")].map(b => b.textContent).join("|"),
  doors: [...document.querySelectorAll("#doors .door")].map(d => d.querySelector(".tile-label").textContent + "=" + d.querySelector("strong").textContent).join("|"),
  cards: [...document.querySelectorAll("#tab-panel-overview-usage #cards .card")].filter(c => !c.hidden).map(c => c.dataset.server).join("|"),
  userFilter: !document.getElementById("scope-user-label").hidden,
  scope: [...document.querySelectorAll("#scope-server option")].map(o => o.value).join("|")
}))()
'@
    }
    It 'keeps the structure of the Mailbox report: four views, the user filter' {
        $script:Usage.views | Should -Match '^Mail flow\|Client access\|Usage\*?\|Health'
        $script:Usage.userFilter | Should -BeTrue
        $script:Usage.scope | Should -Be '|DEMO01|EDGE01|EDGE02'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'draws a server card for the Mailbox server only, and counts the servers really used without the Edge servers' {
        $script:Usage.cards | Should -Be 'DEMO01'
        $script:Usage.doors | Should -Match 'Usage=1 / 1'
    }
    It 'lists the Edge servers in By server of Mail flow, with the link to their SMTP destinations, and the Mailbox server without it' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(d => d.querySelector(".tile-label").textContent === "Mail flow").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr").length === 4 && !document.querySelector("#tab-panel-overview-mail .tile.mf-wait")' 120 | Should -BeTrue
        $rows = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr")].slice(1).map(r => r.children[0].textContent + "=" + r.children[r.children.length - 1].textContent)'
        $rows[0] | Should -Match '^DEMO01=Queues( · Health)? · SMTP clients$'
        @($rows[1..2]) | Should -Be @('EDGE01=Queues · SMTP clients · SMTP destinations', 'EDGE02=Queues · SMTP clients · SMTP destinations')
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].filter(b => !b.hidden).map(b => b.firstChild.textContent).join("|")') | Should -Be 'Overview|Mail statistics|Messages|SMTP clients|SMTP destinations|Queues over time'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .mf-tiles .tile-label")].map(l => l.textContent).join("|")') | Should -Be 'Slower than 5 min|Refused, not delivered or pending|Deferred|Back pressure|Highest queue'
    }
    It 'has the SMTP destinations of the Edge servers only, and the side of the clients' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => !b.hidden && b.firstChild.textContent === "SMTP destinations").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && /^SMTP destinations/.test(document.querySelector("#tabs button.active").textContent)' 60 | Should -BeTrue
        $servers = Invoke-ExlJs $script:Edge '[...new Set([...document.querySelectorAll("#spacer .grid-row")].flatMap(r => r.children[3].textContent.split(",").map(s => s.trim())))].sort()'
        @($servers) | Should -Be @('EDGE01', 'EDGE02')
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => !b.hidden && b.firstChild.textContent === "SMTP clients").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#spacer .grid-row").length > 0 && /^SMTP clients/.test(document.querySelector("#tabs button.active").textContent)' 60 | Should -BeTrue
        $heads = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div")].map(d => d.textContent.replace(/[^A-Za-z ]/g, "").trim())'
        @($heads) | Should -Contain 'Side'
        @(Get-PageFaults).Count | Should -Be 0
    }
}
