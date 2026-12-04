#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The format of what the person reads: the console of MailCheck and of the portal, the counts and the words of the numbers, and, in a real browser
# (a hidden headless Microsoft Edge driven through tests\support\Cdp.ps1, skipped where Edge is not installed), the dialog of a message, the list of
# messages, the width of the columns of the dialogs, the axis of the queues and the header of the portal. Synthetic data only.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
}

BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-ux-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Entry = Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'
    $script:Edge = $null; $script:Portal = $null

    . (Join-Path $PSScriptRoot 'support\DemoEnd.ps1')
    $demoEndMs = [DateTimeOffset]::new((Get-DemoEnd), [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') -End (Get-DemoEnd) -Days 3 | ConvertFrom-Json
    $script:Database = $demo.Database
    $script:BaseConfig = [IO.File]::ReadAllText($demo.Config)

    # A copy of the configuration of the demonstration with another Mail section.
    function New-MailConfig([string]$Name, [string]$Mail) {
        $text = [regex]::Replace($script:BaseConfig, 'Mail = @\{ Enabled = \$false \}', { param($m) $Mail })
        if ($text -eq $script:BaseConfig -and $Mail -ne 'Mail = @{ Enabled = $false }') { throw 'The Mail section of the demonstration configuration was not found.' }
        $path = Join-Path $script:Work "$Name.config.psd1"
        [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
        $path
    }
    function Invoke-Entry([string[]]$Arguments) {
        $text = & pwsh -NoProfile -File $script:Entry @Arguments -DevelopmentMode 2>&1 | Out-String
        [pscustomobject]@{ Text = [regex]::Replace($text, '\x1b\[[0-9;]*m', ''); Code = $LASTEXITCODE }
    }
    function Get-FreePort {
        $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        try { $probe.Start(); ([Net.IPEndPoint]$probe.LocalEndpoint).Port } finally { $probe.Stop() }
    }
    $script:ClosedPort = Get-FreePort
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root

    if (-not (Get-ExlEdgePath)) { return }
    # The cases below need a mail refused during the SMTP conversation: one session whose only recipient is unknown is appended to the newest
    # receive log of DEMO01, after its last line, and collected.
    $receive = @(Get-ChildItem -LiteralPath (Join-Path $script:Work 'demo\synthetic-logs\DEMO01') -Recurse -Filter 'RECV*.LOG' | Sort-Object Name -Descending)[0]
    $receiveLines = @([IO.File]::ReadAllLines($receive.FullName) | Where-Object { $_ -and -not $_.StartsWith('#') })
    $last = $receiveLines[-1].Split(',')
    $at = [DateTimeOffset]::Parse($last[0], [Globalization.CultureInfo]::InvariantCulture).AddSeconds(5)
    $session = 'UXREFUSED00000001'
    $refused = [Collections.Generic.List[string]]::new()
    $steps = @(
        @('+', '', ''), @('*', 'SMTPSubmit SMTPAcceptAnyRecipient SMTPAcceptAnySender SMTPAcceptAuthoritativeDomainSender AcceptRoutingHeaders', 'Set Session Permissions'),
        @('>', '220 DEMO01 Microsoft ESMTP MAIL Service ready', ''), @('<', 'EHLO app01.contoso.com', ''), @('>', '250  DEMO01 Hello [10.30.1.20] SIZE 37748736 PIPELINING', ''),
        @('<', 'MAIL FROM:<noreply-app1@contoso.com> SIZE=4096', ''), @('*', '08DE000000000000;' + $at.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture) + ';1', 'receiving message'),
        @('>', '250 2.1.0 Sender OK', ''), @('<', 'RCPT TO:<nobody1@contoso.com>', ''),
        @('>', '550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup', ''), @('<', 'RSET', ''), @('>', '250 2.0.0 Resetting', ''),
        @('<', 'QUIT', ''), @('>', '221 2.0.0 Service closing transmission channel', ''), @('-', '', 'Local'))
    for ($i = 0; $i -lt $steps.Count; $i++) {
        $data = [string]$steps[$i][1]; if ($data -match '[,"]') { $data = '"' + $data.Replace('"', '""') + '"' }
        $refused.Add(($at.AddMilliseconds(10 * $i).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)) + ',' + $last[1] + ',' + $session + ',' + $i + ',' + $last[4] + ',10.30.1.20:45000,' + $steps[$i][0] + ',' + $data + ',' + $steps[$i][2])
    }
    [IO.File]::AppendAllText($receive.FullName, ($refused -join "`r`n") + "`r`n")
    $collect = Open-ExlStore -Settings $script:Settings
    try {
        $run = $collect.StartRun('Collect', 'SYNTHETIC', 'SYNTHETIC', '3.2.0')
        $collection = Invoke-ExlCollection -Store $collect -Settings $script:Settings -RunId $run
        $collect.EndRun($run, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
    } finally { $collect.Dispose() }
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.EndMs = $demoEndMs + 86400000; $q.StartMs = $q.EndMs - 5 * 86400000
    $q.DetailCutoffMs = $demoEndMs - 14 * 86400000L
    $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $true; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
    $q.ConfiguredServers = [string[]]@($script:Settings.Servers.Name); $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
    $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
    $q.OutputFolder = Join-Path $script:Work 'static-report'
    $store = Open-ExlStore -Settings $script:Settings -ReadOnly
    try { $script:Report = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
    $script:ReportUrl = [Uri]::new($script:Report.HtmlPath).AbsoluteUri

    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Database; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60
    $o.Zone = $script:Settings.Zone
    $o.Notices = [ExchangeLogReport.ServeNotices]::new()
    $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
        Start-Sleep -Milliseconds 50
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Portal = [pscustomobject]@{ Task = $task; Url = ([string]$ready.url).TrimEnd('/'); Token = [string]$ready.token }
    $script:Edge = Start-ExlEdge -WorkFolder $script:Work -Width 1600 -Height 1100

    function Open-Fresh([string]$Url) {
        Open-ExlPage $script:Edge 'about:blank'
        Wait-ExlJs $script:Edge 'location.href === "about:blank"' 30 | Should -BeTrue
        Open-ExlPage $script:Edge $Url
    }
    $script:ViewOf = @{ 'Messages' = 'Mail flow'; 'SMTP clients' = 'Mail flow'; 'Queues over time' = 'Mail flow'; 'Client sessions' = 'Client access'; 'Users' = 'Client access' }
    function Open-TabNamed([string]$Title) {
        Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#views .vbtn')].find(b => b.textContent === '$($script:ViewOf[$Title])').click(), true" | Out-Null
        Wait-ExlJs $script:Edge "[...document.querySelectorAll('#tabs button')].some(b => !b.hidden && !b.disabled && b.textContent.startsWith('$Title'))" 60 | Should -BeTrue -Because "the tab $Title is enabled"
        Invoke-ExlJs $script:Edge "[...document.querySelectorAll('#tabs button')].find(b => !b.hidden && b.textContent.startsWith('$Title')).click(), true" | Out-Null
        Wait-ExlJs $script:Edge "(() => { const a = document.querySelector('#tabs button.active'); return !!a && a.textContent.startsWith('$Title') && (!!document.querySelector('#filters input[type=search]') || !!document.querySelector('.tab-panel:not([hidden])')); })()" 60 | Should -BeTrue -Because "the tab $Title is open"
        Start-Sleep -Milliseconds 800
    }
    # Opens the first row of the grid whose text matches, and returns the text of the dialog (empty when there is none).
    function Search-Grid([string]$Text) {
        Invoke-ExlJs $script:Edge "(() => { const i = document.querySelector('#filters input[type=search]'); i.value = '$Text'; i.dispatchEvent(new Event('input', { bubbles: true })); return true; })()" | Out-Null
        Start-Sleep -Milliseconds 1200
    }
    function Open-RowMatching([string]$Pattern, [string]$Search = '') {
        if ($Search) { Search-Grid $Search }
        $opened = Invoke-ExlJs $script:Edge "(() => { const r = [...document.querySelectorAll('.grid-row')].find(x => /$Pattern/.test(x.textContent)); if (!r) return false; r.click(); return true; })()"
        if ($opened -ne $true) { return $null }
        Wait-ExlJs $script:Edge 'document.getElementById("detail").open' 20 | Should -BeTrue
        Start-Sleep -Milliseconds 500
        Invoke-ExlJs $script:Edge 'document.getElementById("detail-body").innerText'
    }
    function Close-Dialog { Invoke-ExlJs $script:Edge 'document.getElementById("detail").close(), true' | Out-Null }
    $script:Ready = 'window.__exlStats && document.querySelectorAll("#views .vbtn").length > 1 && document.querySelectorAll("#tabs button:not([disabled])").length > 5'
}

AfterAll {
    if ($script:Edge) { Stop-ExlEdge $script:Edge }
    if ($script:Portal -and -not $script:Portal.Task.IsCompleted) {
        try { Invoke-WebRequest -Uri "$($script:Portal.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        [void]$script:Portal.Task.Wait(15000)
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Counts with their noun' {
    It 'says one in the singular and the rest in the plural, with the thousands separated' {
        InModuleScope ExchangeLogReport {
            Format-ExlCount 1 'file' | Should -BeExactly '1 file'
            Format-ExlCount 0 'file' | Should -BeExactly '0 files'
            Format-ExlCount 1435 'request' | Should -BeExactly '1,435 requests'
            Format-ExlCount 2 'daily usage row' | Should -BeExactly '2 daily usage rows'
            Format-ExlCount 1 'person' 'people' | Should -BeExactly '1 person'
            Format-ExlCount 3 'person' 'people' | Should -BeExactly '3 people'
        }
    }

    It 'does not use the plural for a count of one in the console of the collection and of the report' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'))
        $text | Should -Not -Match '\{\d\} files \{'
        $text | Should -Not -Match '\{\d\} rows \{'
        $text | Should -Not -Match '\{\d\} lines '
        $text | Should -Match 'Format-ExlCount \$collection\.Files ''file'''
    }
}

Describe 'Messages counted in the console and in the summary' {
    It 'counts the messages without the mail refused before it had a Message-ID, and says how many were refused' {
        $config = New-MailConfig 'counts' 'Mail = @{ Enabled = $false }'
        $run = Invoke-Entry @('-Mode', 'Report', '-ReportType', 'Detailed', '-Range', 'Last7Days', '-NoCollect', '-ConfigPath', $config, '-OutputPath', (Join-Path $script:Work 'counted'))
        $run.Code | Should -BeIn 0, 2
        $line = @($run.Text -split "`r?`n" | Where-Object { $_ -match '^\s+\S+\s+Mail flow\s' })
        $line.Count | Should -Be 1
        $csv = @(Get-ChildItem -LiteralPath (Join-Path $script:Work 'counted') -Recurse -Filter '*-Messages.csv' | Select-Object -First 1)
        $csv.Count | Should -Be 1
        $rows = @(Import-Csv -LiteralPath $csv[0].FullName -Delimiter ';')
        $refused = @($rows | Where-Object { -not $_.'Message ID' }).Count
        $messages = $rows.Count - $refused
        $line[0] | Should -Match ('Mail flow\s+{0:N0} message' -f $messages).Replace('.', '\.').Replace(' ', '\s')
        if ($refused -gt 0) { $line[0] | Should -Match "$refused refused during SMTP" }
        else { $line[0] | Should -Not -Match 'refused during SMTP' }
    }

    It 'keeps Status, Family and the word of the earlier rules in the CSV file' {
        $csv = Get-ChildItem -LiteralPath (Join-Path $script:Work 'counted') -Recurse -Filter '*-Messages.csv' | Select-Object -First 1
        $names = ([IO.File]::ReadAllLines($csv.FullName, [Text.Encoding]::UTF8)[0].TrimStart([char]0xFEFF) -split ';').ForEach({ $_.Trim('"') })
        $names | Should -Contain 'Result'
        $names | Should -Contain 'Status'
        $names | Should -Contain 'Family'
        $names | Should -Contain 'Status (3.1)'
    }
}

Describe 'MailCheck output' {
    It 'unwraps a closed port: one cause, the system message once, no TLS warning, Next steps' {
        $config = New-MailConfig 'closed' "Mail = @{ SmtpServer = 'localhost'; Port = $($script:ClosedPort); Encryption = 'None'; Authentication = 'Anonymous'; From = 'elr@contoso.com'; To = @('team@contoso.com') }"
        $run = Invoke-Entry @('-Mode', 'MailCheck', '-ConfigPath', $config)
        $run.Code | Should -Be 1
        $run.Text | Should -Match 'Test message not sent'
        $run.Text | Should -Match "Nothing is listening on localhost:$($script:ClosedPort): the connection was refused\."
        $run.Text | Should -Not -Match 'AggregateException'
        $run.Text | Should -Not -Match 'One or more errors occurred'
        $run.Text | Should -Not -Match 'travels in clear'
        $run.Text | Should -Match 'Next steps\s+1\. Check Mail\.SmtpServer \(localhost\) and Mail\.Port'
        $run.Text | Should -Match 'Test-NetConnection localhost -Port'
        $detail = @($run.Text -split "`r?`n" | Where-Object { $_ -match '^\s+\S+\s+Detail\s' })
        $detail.Count | Should -Be 1
    }

    It 'names an unknown server as a name that cannot be resolved' {
        $config = New-MailConfig 'dns' "Mail = @{ SmtpServer = 'smtp.nonexistent.invalid'; Port = 25; Encryption = 'None'; Authentication = 'Anonymous'; From = 'elr@contoso.com'; To = @('team@contoso.com') }"
        $run = Invoke-Entry @('-Mode', 'MailCheck', '-ConfigPath', $config)
        $run.Code | Should -Be 1
        $run.Text | Should -Match 'The name smtp\.nonexistent\.invalid cannot be resolved\.'
        $run.Text | Should -Match 'Resolve-DnsName smtp\.nonexistent\.invalid'
        $run.Text | Should -Not -Match 'AggregateException'
    }

    It 'gives the engine a cause that does not depend on the language of Windows' {
        $mail = [ExchangeLogReport.MailSettings]::new()
        $mail.Server = 'localhost'; $mail.Port = $script:ClosedPort; $mail.Encryption = 'None'; $mail.Authentication = 'Anonymous'; $mail.From = 'a@contoso.com'; $mail.To = [string[]]@('b@contoso.com'); $mail.TimeoutSeconds = 5
        $content = [ExchangeLogReport.MailContent]::new(); $content.Subject = 'test'; $content.Text = 'test'
        $result = [ExchangeLogReport.SmtpSender]::Send($mail, $content)
        $result.Sent | Should -BeFalse
        $result.Connected | Should -BeFalse
        $result.Cause | Should -BeExactly 'Refused'
        $result.Error | Should -Not -Match 'AggregateException'
        $result.Error | Should -Not -Match '\(\s*\)'
    }

    It 'shows an incomplete Mail section in the error block, with the banner saying not set' {
        $config = New-MailConfig 'empty' "Mail = @{ SmtpServer = ''; From = ''; To = @() }"
        $run = Invoke-Entry @('-Mode', 'MailCheck', '-ConfigPath', $config)
        $run.Code | Should -Be 1
        $run.Text | Should -Match 'Server\s+not set'
        $run.Text | Should -Match 'From\s+not set'
        $run.Text | Should -Match 'To\s+not set'
        $run.Text | Should -Not -Match '(?m)^\s*ERROR:'
        $run.Text | Should -Match 'Test message not sent'
        $run.Text | Should -Match 'Next steps\s+1\. Set Mail\.SmtpServer, Mail\.From, Mail\.To in the section Mail'
        $run.Text | Should -Match 'User guide, chapter 3, step 7'
    }
}

Describe 'Portal console' {
    It 'starts with the banner, two steps and a summary, never prints the token, and ends with a stop line' {
        $config = New-MailConfig 'portal' 'Mail = @{ Enabled = $false }'
        $ready = Join-Path $script:Work 'console-portal.ready.json'
        $run = Invoke-Entry @('-Mode', 'Portal', '-ConfigPath', $config, '-NoBrowser', '-Port', '0', '-IdleMinutes', '0.05', '-ReadyFile', $ready)
        $run.Code | Should -Be 0
        $run.Text | Should -Match 'the portal: the detailed report on demand'
        $run.Text | Should -Match '1/2\s+\S+\s+Opening the database'
        $run.Text | Should -Match '2/2\s+\S+\s+Starting the server'
        $run.Text | Should -Match 'Portal running'
        $run.Text | Should -Match 'Address\s+http://127\.0\.0\.1:\d+/'
        $run.Text | Should -Match 'Access\s+read-only'
        $run.Text | Should -Match 'Idle stop\s+after 0\.05 minute\(s\) without a request'
        $run.Text | Should -Match '(?m)^\s+\S+\s+Data\s+collected until \d{4}-\d\d-\d\d \d\d:\d\d \(.+ ago\)\r?$'
        $run.Text.IndexOf('collected until') | Should -BeLessThan $run.Text.IndexOf('1/2')
        ([regex]::Matches($run.Text, 'collected until')).Count | Should -Be 1
        $run.Text | Should -Match '(?m)Address\s+http://127\.0\.0\.1:\d+/  \(private address: do not share it\)\r?$'
        $run.Text | Should -Match '(?m)Stop\s+the button Stop portal, Ctrl\+C in this window, or wait for the idle stop\r?$'
        $run.Text | Should -Match 'Portal stopped: idle for'
        $run.Text | Should -Not -Match '[0-9a-f]{64}'
        $run.Text | Should -Not -Match '#token'
        Test-Path -LiteralPath $ready | Should -BeFalse
    }

    It 'says how to reach the portal when no browser is opened, and answers a missing database with the error block' {
        $config = New-MailConfig 'portal2' 'Mail = @{ Enabled = $false }'
        $run = Invoke-Entry @('-Mode', 'Portal', '-ConfigPath', $config, '-DatabasePath', (Join-Path $script:Work 'no-such.sqlite'), '-NoBrowser', '-Port', '0')
        $run.Code | Should -Be 1
        $run.Text | Should -Match 'Portal not started'
        $run.Text | Should -Match 'There is no database at this path\.'
        $run.Text | Should -Match 'Next steps\s+1\. Collect first'
        $run.Text | Should -Not -Match '(?m)^\s*ERROR:'
        $run.Text | Should -Not -Match 'collected until'
    }

    It 'says without a time that nothing was collected, and says nothing of the data when the database cannot be read' {
        $zone = [TimeZoneInfo]::Utc
        $empty = Join-Path $script:Work 'empty-portal.sqlite'
        $emptyConfig = Join-Path $script:Work 'empty-portal.config.psd1'
        [IO.File]::WriteAllText($emptyConfig, $script:BaseConfig.Replace($script:Database, $empty), [Text.UTF8Encoding]::new($false))
        $store = Open-ExlStore -Settings (Import-ExlConfiguration -Path $emptyConfig -Root $script:Root)
        $store.Dispose()
        $none = & (Get-Module ExchangeLogReport) { param($d, $z) Get-ExlCollectedUntil -DatabasePath $d -Zone $z } $empty $zone
        $none.Ms | Should -BeNullOrEmpty
        $none.Text | Should -Be 'no collection recorded yet'
        $bad = Join-Path $script:Work 'not-a-database.sqlite'
        [IO.File]::WriteAllText($bad, 'this is not a database')
        $unread = & (Get-Module ExchangeLogReport) { param($d, $z) Get-ExlCollectedUntil -DatabasePath $d -Zone $z } $bad $zone
        $unread.Text | Should -BeNullOrEmpty
        $now = [DateTimeOffset]::new(2026, 12, 2, 12, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $read = & (Get-Module ExchangeLogReport) { param($d, $z, $n) Get-ExlCollectedUntil -DatabasePath $d -Zone $z -NowMs $n } $script:Database $zone $now
        $read.Ms | Should -BeGreaterThan 0
        $read.Text | Should -Be ('collected until {0} ({1} ago)' -f ([DateTimeOffset]::FromUnixTimeMilliseconds($read.Ms).ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)), (Format-ExlDuration (($now - $read.Ms) / 1000.0)))
    }

    It 'opens the database once before the portal starts: one read-only connection for the line of the data, none in the entry script or in the start of the server' {
        $entry = [IO.File]::ReadAllText($script:Entry)
        $branch = $entry.Substring($entry.IndexOf('if ($Mode -eq ''Portal'') {'))
        $branch = $branch.Substring(0, $branch.IndexOf('# ---- configuration, then command-line overrides'))
        ([regex]::Matches($branch, 'Get-ExlCollectedUntil')).Count | Should -Be 1
        $branch | Should -Not -Match 'Open-ExlStore|SqliteConnection'
        $module = [IO.File]::ReadAllText((Join-Path $script:Root 'ExchangeLogReport.psm1'))
        $function = [regex]::Match($module, '(?ms)^function Get-ExlCollectedUntil \{.*?^\}').Value
        $function | Should -Not -BeNullOrEmpty
        ([regex]::Matches($function, '\.Open\(\)')).Count | Should -Be 1
        ([regex]::Matches($function, 'SqliteConnection\]::new')).Count | Should -Be 1
        $function | Should -Not -Match 'Open-ExlStore'
        $serve = [regex]::Match($module, '(?ms)^function Start-ExlServe \{.*?^\}').Value
        $serve | Should -Not -Match 'Get-ExlCollectedUntil|Open-ExlStore|SqliteConnection'
    }
}

Describe 'Messages in a real browser' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Set-StrictMode -Version Latest
        Open-Fresh $script:ReportUrl
        $script:Loaded = Wait-ExlJs $script:Edge $script:Ready 120
        Open-TabNamed 'Messages'
    }

    It 'shows Result and no Family or Status column, offers the Result list above the grid and no list of the earlier status, and says what the tab counts' {
        $script:Loaded | Should -BeTrue
        $heads = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#grid-head div")].map(d => d.textContent).join("|")'
        $heads | Should -Match '(^|\|)Result(\||$)'
        $heads | Should -Not -Match '(^|\|)Family(\||$)'
        $heads | Should -Not -Match '(^|\|)Status(\||$)'
        $heads | Should -Match 'Sendings'
        $labels = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#filters label")].map(l => l.firstChild.textContent).join("|")'
        $labels | Should -Match '(^|\|)Result(\||$)'
        $labels | Should -Not -Match 'Status'
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#tabs button")].find(b => b.textContent.startsWith("Messages")).title') | Should -Match 'plus one row for each mail refused during the SMTP conversation'
    }

    It 'offers the fixed vocabulary of the result, without a count, and keeps the rows whose result code has the chosen word' {
        $words = @(Invoke-ExlJs $script:Edge '(() => { [...document.querySelectorAll("#filters label")].find(l => l.firstChild.textContent === "Result").querySelector("button").click(); return [...document.querySelectorAll(".multi-panel > div:not(.bar) > label")].map(l => l.querySelector("span").textContent); })()')
        $words | Should -Be @('Delivered', 'Sent to next hop', 'Sent to Edge', 'No later event', 'Pending', 'Not delivered', 'Not sent, by design', 'Refused (SMTP)')
        (Invoke-ExlJs $script:Edge 'document.querySelectorAll(".multi-panel .n").length') | Should -Be 0
        # The oracle is the CSV file of the same report: the word of the pill of each result code, from the reasons file.
        $pills = (Get-Content -LiteralPath (Join-Path $script:Root 'templates\Report.reasons.json') -Raw | ConvertFrom-Json).results.pills
        $csv = Get-ChildItem -LiteralPath (Join-Path $script:Work 'static-report') -Recurse -Filter '*-Messages.csv' | Select-Object -First 1
        $rows = @(Import-Csv -LiteralPath $csv.FullName -Delimiter ';')
        $wordOf = { param($row) $code = [string]$row.'Result code'; if ($code -and $null -ne $pills.PSObject.Properties[$code]) { [string]$pills.$code } else { '' } }
        $counts = $rows | Group-Object { & $wordOf $_ } -AsHashTable -AsString
        $word = @('Delivered', 'Not delivered', 'Sent to next hop', 'Pending', 'No later event') | Where-Object { $counts.ContainsKey($_) } | Select-Object -First 1
        $word | Should -Not -BeNullOrEmpty
        Invoke-ExlJs $script:Edge "[...document.querySelectorAll('.multi-panel > div:not(.bar) > label')].find(l => l.querySelector('span').textContent === '$word').querySelector('input').click(), true" | Out-Null
        Wait-ExlJs $script:Edge "new RegExp('Result in $word').test(document.getElementById('result-state').textContent)" 60 | Should -BeTrue
        $text = Invoke-ExlJs $script:Edge 'document.getElementById("result-state").textContent'
        $shown = [long](([regex]::Match($text, '^([\d,]+) of ')).Groups[1].Value -replace ',', '')
        $shown | Should -Be @($counts[$word]).Count -Because $text
        (Invoke-ExlJs $script:Edge ('(() => { const l = [...document.querySelectorAll(".grid-row .msg-pill .msg-label")]; return l.length > 0 && l.every(x => x.textContent === "' + $word + '"); })()')) | Should -BeTrue
        Wait-ExlJs $script:Edge '/m\.Result=/.test(location.hash)' 10 | Should -BeTrue -Because 'the address keeps the selection'
        Invoke-ExlJs $script:Edge 'document.getElementById("clear-filters").click(), true' | Out-Null
    }

    It 'still filters on the stored status of an address (m.Status) in the static report, without a list for it' {
        Open-Fresh ($script:ReportUrl + '#tab=messages&m.Status=Delivered')
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        Wait-ExlJs $script:Edge "/Status in Delivered/.test(document.getElementById('result-state').textContent)" 60 | Should -BeTrue
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#filters label")].map(l => l.firstChild.textContent).join("|")') | Should -Not -Match 'Status'
        $text = Invoke-ExlJs $script:Edge 'document.getElementById("result-state").textContent'
        $shown = [long](([regex]::Match($text, '^([\d,]+) of ')).Groups[1].Value -replace ',', '')
        $shown | Should -BeGreaterThan 0
        $csv = Get-ChildItem -LiteralPath (Join-Path $script:Work 'static-report') -Recurse -Filter '*-Messages.csv' | Select-Object -First 1
        $shown | Should -Be @(Import-Csv -LiteralPath $csv.FullName -Delimiter ';' | Where-Object { $_.Status -ceq 'Delivered' }).Count -Because $text
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        Open-TabNamed 'Messages'
    }

    It 'draws a delivered message and a refused one in one layout: headline and pill, recipients, steps, technical details on request' {
        foreach ($pattern in 'Delivered', 'Refused') {
            Close-Dialog
            $text = Open-RowMatching $pattern $pattern
            $text | Should -Not -BeNullOrEmpty
            $text | Should -Match 'Final result for each recipient'
            $text | Should -Match 'What happened, step by step'
            $text | Should -Match 'Show technical details'
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .msg-chrono").length') | Should -Be 1
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .msg-head .msg-pill").length') | Should -Be 1
            # Nothing of the flat field list: neither its fields nor the headings of the cells the page draws itself.
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body dl:not(.msg-kv)").length') | Should -Be 0
            $text | Should -Not -Match 'Message ID'
            $text | Should -Not -Match '(?m)^Recipient results$'
            $text | Should -Not -Match '(?m)^Route \('
            $text | Should -Not -Match '(?m)^Status \(3\.1\)'
        }
    }

    It 'shows each fact once: the Message-ID and the sendings are in one block, and the technical cells only when asked' {
        Close-Dialog
        Open-RowMatching 'Delivered' 'Delivered' | Out-Null
        (Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body dt")].filter(d => d.getClientRects().length > 0).map(d => d.textContent).join("|")') | Should -BeExactly 'Message-ID|Sendings|Seen on|Direction'
        (Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-tech-only").getClientRects().length === 0') | Should -BeTrue
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-head button").click(), true' | Out-Null
        $labels = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body .msg-tech-only dt")].map(d => d.textContent).join("|")'
        $labels | Should -Match 'Result code'
        $labels | Should -Match 'Family'
        $labels | Should -Match 'Status \(3\.1\)'
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-head button").click(), true' | Out-Null
    }

    It 'uses one label column width in every block of the dialog' {
        Close-Dialog
        Open-RowMatching 'Delivered' 'Delivered' | Out-Null
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-head button").click(), true' | Out-Null
        $widths = Invoke-ExlJs $script:Edge '[...new Set([...document.querySelectorAll("#detail-body .msg-kv")].map(d => d.querySelector("dd").getBoundingClientRect().left - d.getBoundingClientRect().left))].length'
        $widths | Should -Be 1
        Invoke-ExlJs $script:Edge 'document.querySelector("#detail-body .msg-head button").click(), true' | Out-Null
    }

    It 'breaks the words of a narrow column only where the text has a break' {
        Close-Dialog
        Open-RowMatching 'Delivered' 'Delivered' | Out-Null
        $style = Invoke-ExlJs $script:Edge '(() => { const c = getComputedStyle(document.querySelector("#detail-body .msg-table td")); return c.overflowWrap + "|" + c.wordBreak; })()'
        $style | Should -BeExactly 'break-word|normal'
        # Every cell whose text is one word stays on one line at the width of the dialog.
        $broken = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body td")].filter(td => td.textContent.trim() && !/\s/.test(td.textContent.trim()) && td.getBoundingClientRect().height > parseFloat(getComputedStyle(td).lineHeight || 20) * 2.2).length'
        $broken | Should -Be 0
        Close-Dialog
    }
}

Describe 'Dialogs of sessions and users in a real browser' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Set-StrictMode -Version Latest
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
    }

    It 'writes one request in the singular and the session id without a thousands separator' {
        Open-TabNamed 'Client sessions'
        $text = Open-RowMatching 'Owa|Mapi|Eas|Ews'
        $text | Should -Not -BeNullOrEmpty
        $text | Should -Not -Match '\b1 requests\b'
        $text | Should -Match '(?m)^Session ID\s+\d+$'
        Close-Dialog
    }

    It 'keeps the words of the Client column whole in the sessions of a user' {
        Open-TabNamed 'Users'
        $text = Open-RowMatching 'contoso'
        $text | Should -Not -BeNullOrEmpty
        # A Client cell holds at most two words: it takes at most two lines when its words are not broken.
        $broken = Invoke-ExlJs $script:Edge '[...document.querySelectorAll("#detail-body table.mini")].flatMap(t => { const i = [...t.rows[0].cells].findIndex(c => c.textContent === "Client"); if (i < 0) return []; return [...t.rows].slice(1).filter(r => r.cells.length > i).map(r => { const range = document.createRange(); range.selectNodeContents(r.cells[i]); return new Set([...range.getClientRects()].map(x => Math.round(x.top))).size; }); }).filter(n => n > 2).length'
        $broken | Should -Be 0
        (Invoke-ExlJs $script:Edge 'getComputedStyle(document.querySelector("#detail-body table.mini td")).wordBreak') | Should -BeExactly 'normal'
        Close-Dialog
    }

    It 'never formats an identifier as a number' {
        $source = [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Report.template.js'))
        $source | Should -Match 'c\.kind === "num"\) return /\(\^\|\\s\)ID\$/\.test\(c\.name\) \? String\(v\) : number\(v\)'
    }
}

Describe 'Queues over time in a real browser' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Set-StrictMode -Version Latest
        Open-Fresh $script:ReportUrl
        Wait-ExlJs $script:Edge $script:Ready 120 | Should -BeTrue
        Open-TabNamed 'Queues over time'
        Start-Sleep -Seconds 1
    }

    It 'labels each day or each hour of the time axis once' {
        $labels = Invoke-ExlJs $script:Edge '(() => { const svg = document.querySelector(".q-chart svg"); const ts = [...svg.querySelectorAll("text")]; const y = Math.max(...ts.map(t => Number(t.getAttribute("y")))); return ts.filter(t => Number(t.getAttribute("y")) === y).map(t => t.textContent).join("|"); })()'
        $items = @($labels -split '\|')
        $items.Count | Should -BeGreaterThan 1
        @($items | Select-Object -Unique).Count | Should -Be $items.Count
        $labels | Should -Match '\d{1,2} [A-Z][a-z]{2}'
    }

    It 'draws the day-by-day chart as large as the other charts: its text is read at the size of the main chart text' {
        $ratio = Invoke-ExlJs $script:Edge '(() => { const k = s => { const n = s.querySelector("text"); const r = s.getBoundingClientRect().width / s.viewBox.baseVal.width; return r; }; const all = [...document.querySelectorAll(".q-chart svg")]; const days = all.find(s => s.getAttribute("aria-label") && s.getAttribute("aria-label").startsWith("Day by day")); return days ? k(days) : -1; })()'
        [double]$ratio | Should -BeGreaterThan 0.9
        $labels = Invoke-ExlJs $script:Edge '(() => { const s = [...document.querySelectorAll(".q-chart svg")].find(s => (s.getAttribute("aria-label") || "").startsWith("Day by day")); const ts = [...s.querySelectorAll("text")]; const y = Math.max(...ts.map(t => Number(t.getAttribute("y")))); return ts.filter(t => Number(t.getAttribute("y")) === y).map(t => t.textContent).join("|"); })()'
        $items = @($labels -split '\|')
        @($items | Select-Object -Unique).Count | Should -Be $items.Count
    }
}

Describe 'Header of the portal in a real browser' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        Set-StrictMode -Version Latest
        # The last three days of the data: the last day alone holds only the hours of the data that fall in it, whatever the hour of the run.
        Open-Fresh "$($script:Portal.Url)/#token=$($script:Portal.Token)&days=3"
        Wait-ExlJs $script:Edge 'document.querySelectorAll("#tabs button:not([disabled])").length > 3' 120 | Should -BeTrue
    }

    It 'describes the portal in its own words and not as the detailed report' {
        $text = Invoke-ExlJs $script:Edge 'document.getElementById("subtitle").textContent'
        $text | Should -Match '^The portal: the detailed report of this database, read on demand, read-only, from this computer only\.'
        $text | Should -Not -Match 'Detailed report: one row per client session'
        $text | Should -Not -Match 'Portal: read-only'
    }

    It 'draws a message and the mail refused during the SMTP conversation in the layout of the report, each fact once' {
        Open-TabNamed 'Messages'
        foreach ($search in 'direction:smtp', 'delivered') {
            Close-Dialog
            $text = Open-RowMatching '.' $search
            $text | Should -Not -BeNullOrEmpty -Because $search
            $text | Should -Match 'What happened, step by step'
            $text | Should -Match 'Final result for each recipient'
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body .msg-chrono").length') | Should -Be 1
            (Invoke-ExlJs $script:Edge 'document.querySelectorAll("#detail-body dl:not(.msg-kv)").length') | Should -Be 0
            $text | Should -Not -Match '(?m)^(Result|Family|Status \(3\.1\)|Chronology)$'
            $text | Should -Not -Match '(?m)^Route \('
        }
        Close-Dialog
    }
}

Describe 'Period wording' {
    It 'says calendar days, and that the first and the last day may be partial' {
        $help = [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Report.help.json')) | ConvertFrom-Json -AsHashtable -Depth 30
        $help.coverage.gaps | Should -Match 'calendar days of the period'
        $help.coverage.gaps | Should -Not -Match '-day period'
        $help.summary.read.gaps | Should -Not -Match '-day period'
        $help.coverage.requested | Should -Match 'calendar days, the first and the last may be partial'
    }
}
