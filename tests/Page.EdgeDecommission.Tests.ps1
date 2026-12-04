#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Servers to decommission view of an Edge Transport report in a real browser: the door and the button of the view, the two lines of an Edge server (the mail
# from the Internet and the mail from your organization), the logs, who still uses it. A hidden headless Microsoft Edge driven through the DevTools protocol
# (tests\support\Cdp.ps1) on the Edge fixture (tests\support\EdgeFixture.ps1). Tagged Browser: skipped where Edge is not installed. The figures are checked in
# Edge.Decommission.Tests.ps1.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-page-edgedecom-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null
    if (-not (Get-ExlEdgePath)) { return }
    [void][IO.Directory]::CreateDirectory($script:Work)
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\EdgeFixture.ps1')
    $script:Fixture = New-ExlEdgeFixture -Destination (Join-Path $script:Work 'edge') -Idle 'EDGE03' -Root $script:Root
    $script:Settings = Import-ExlConfiguration -Path $script:Fixture.Config -Root $script:Root
    $script:From = [DateTimeOffset]::new($script:Fixture.FirstDay).ToUnixTimeMilliseconds()
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.StartMs = $script:From; $q.EndMs = $script:From + 2 * 86400000L; $q.Edge = $true; $q.EdgeServers = [string[]]$script:Fixture.Servers; $q.ConfiguredServers = [string[]]$script:Fixture.Servers
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'; $q.DecommissionServers = [string[]]@('EDGE01', 'EDGE03')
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

Describe 'Servers to decommission in an Edge Transport report' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Open-ExlPage $script:Edge 'about:blank'
        Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
        $script:Edge.Events.Clear()
        Open-ExlPage $script:Edge "$($script:Url)#view=decommission&tab=overview"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-decommission .dc-server").length === 2 && document.getElementById("progress").hidden' 180 | Should -BeTrue
        $script:State = Invoke-ExlJs $script:Edge @'
(() => {
  const panel = document.getElementById("tab-panel-overview-decommission");
  const block = name => panel.querySelector(`.dc-server[data-decommission="${name}"]`);
  const read = b => ({ pills: [...b.querySelectorAll(".dc-head .pill")].map(p => p.textContent), why: b.querySelector(".dc-why").textContent, rows: [...b.querySelector(":scope > .scroll table.mini").querySelectorAll("tr")].slice(1).map(r => [...r.children].map(c => c.textContent)), who: b.querySelector(".dc-who summary") ? b.querySelector(".dc-who summary").textContent : "" });
  return { doors: [...document.querySelectorAll("#doors .door")].map(d => d.querySelector(".tile-label").textContent + "=" + d.querySelector("strong").textContent).join("|"), views: [...document.querySelectorAll("#views .vbtn")].map(b => b.textContent).join("|"),
    caption: document.getElementById("tab-caption").textContent, intro: panel.querySelector(".caption").textContent, one: read(block("EDGE01")), three: read(block("EDGE03")), blocks: [...panel.querySelectorAll(".dc-server")].map(b => b.dataset.decommission).join("|") };
})()
'@
    }
    It 'has a door and a button for the view next to Mail flow and Health, with the servers ready out of the servers listed' {
        $script:State.views | Should -Be 'Mail flow|Health|Servers to decommission'
        $script:State.doors | Should -Match '^Mail flow=.*\|Health=.*\|Servers to decommission=1 / 2$'
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'says in its opening sentence that an Edge server has two questions: the mail from the Internet and the mail from your organization' {
        $script:State.intro | Should -Be 'The servers listed in Report.DecommissionServers of the configuration file. For each Edge Transport server, two questions: is mail from the Internet no longer received, and is mail from your organization no longer handed over.'
        $script:State.blocks | Should -Be 'EDGE01|EDGE03'
    }
    It 'draws a server that is still used with a state, the figures of each side and the logs' {
        $one = $script:State.one
        $one.pills[0] | Should -Be 'Not ready'
        $one.why | Should -Be 'mail from the Internet and mail from your organization still used'
        @($one.rows | ForEach-Object { $_[0] }) | Should -Be @('Mail from the Internet', 'Mail from your organization', 'Logs')
        $one.rows[0][1] | Should -Be 'Still used'
        $one.rows[0][2] | Should -Match '^\d+ SMTP clients; \d+ transactions; 16 messages\. Last message 2026-12-0'
        $one.rows[1][1] | Should -Be 'Still used'
        $one.rows[1][2] | Should -Match '^1 SMTP client; 8 transactions; 8 messages\.'
        $one.rows[2][2] | Should -Be 'SMTP receive, SMTP send and message tracking logs cover the period'
        $one.who | Should -Match 'Who and what still uses it\s+\d+ SMTP clients from the Internet, 1 SMTP client from your organization'
    }
    It 'draws a server that is ready: no mail from either side, the logs cover the period, evidence and not an authorisation' {
        $three = $script:State.three
        $three.pills[0] | Should -Be 'Ready'
        $three.why | Should -Match 'Evidence, not an authorisation\.$'
        $three.rows[0][1] | Should -Match '^No longer used'
        $three.rows[1][1] | Should -Match '^No longer used'
        $three.rows[0][2] | Should -Be 'No SMTP client of this side, no message accepted from the Internet'
        $three.rows[1][2] | Should -Be 'No SMTP client of this side, no message handed over by your organization'
        $three.who | Should -Be ''
    }
    It 'opens the SMTP clients of one side, from the server, and goes back' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll(".dc-server[data-decommission=EDGE01] button.dc-link")].find(b => b.textContent === "SMTP clients").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '/^SMTP clients/.test(document.querySelector("#tabs button.active").textContent)' 60 | Should -BeTrue
        Wait-ExlJs $script:Edge '/m\.Side=Internet/.test(location.hash)' 30 | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#views .back").click(), true' | Out-Null
        Wait-ExlJs $script:Edge '!document.getElementById("tab-panel-overview-decommission").hidden' 30 | Should -BeTrue
        @(Get-PageFaults).Count | Should -Be 0
    }
    It 'puts the pill to decommission beside a listed server in By server of Mail flow' {
        Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#doors .door")].find(d => d.querySelector(".tile-label").textContent === "Mail flow").click(), true' | Out-Null
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .mf-panel table.mini tr").length >= 3' 120 | Should -BeTrue
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tab-panel-overview-mail .pill.decom").length === 2' 30 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tab-panel-overview-mail .pill.decom")].map(p => p.closest("tr").children[0].textContent.replace("to decommission", "")).join("|")') | Should -Be 'EDGE01|EDGE03'
    }
}
