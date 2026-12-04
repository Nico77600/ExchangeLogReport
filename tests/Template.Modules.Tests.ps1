#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The page script and its modules: the engine builds one text (the page modules in a fixed order, then the core script), which the static report
# copies into its one nonced script element and the portal serves as report.js. Neither Content-Security-Policy changes.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
    $script:ModuleNames = 'devices', 'onboarding', 'mailstats', 'chronology', 'messages', 'queues', 'views', 'mailflow', 'clientaccess', 'usage', 'decommission', 'health'
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:ModuleNames = 'devices', 'onboarding', 'mailstats', 'chronology', 'messages', 'queues', 'views', 'mailflow', 'clientaccess', 'usage', 'decommission', 'health'
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Builder = [ExchangeLogReport.ReportBuilder]
    $script:Flags = [Reflection.BindingFlags]'NonPublic,Public,Static'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-template-modules-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Copies = 0
    $script:Hosts = [Collections.Generic.List[object]]::new()

    # An internal static method of the report builder; the error of the method itself is thrown, not the reflection wrapper.
    function Invoke-Builder([string]$Name, [object[]]$Arguments) {
        $plain = [object[]]::new($Arguments.Count)
        for ($i = 0; $i -lt $plain.Length; $i++) { $plain[$i] = if ($null -eq $Arguments[$i]) { $null } else { $Arguments[$i].psobject.BaseObject } }
        try { $script:Builder.GetMethod($Name, $script:Flags).Invoke($null, $plain) }
        catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    function New-TemplateCopy {
        $script:Copies++
        $folder = Join-Path $script:Work ('templates-{0:D3}' -f $script:Copies)
        Copy-Item -LiteralPath (Join-Path $script:Root 'templates') -Destination $folder -Recurse
        $folder
    }
    function Read-Text([string]$Path) { [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false)) }
    # A store with no rows: enough for the page, which only needs the report description and its scripts.
    function New-EmptyStore([string]$Name) {
        $path = Join-Path $script:Work ($Name + '.sqlite')
        $store = [ExchangeLogReport.Store]::new($path, $false, 'synthetic')
        $store.Dispose()
        $path
    }
    function New-ReportRequest([string]$TemplatePath, [string]$Folder) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = [DateTimeOffset]::Parse('2030-01-01T00:00:00Z').ToUnixTimeMilliseconds(); $q.StartMs = $q.EndMs - 86400000
        $q.Detailed = $true; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
        $q.ConfiguredServers = [string[]]@('EX1'); $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
        $q.TemplatePath = $TemplatePath; $q.OutputFolder = $Folder
        $q
    }
    function Build-StaticPage([string]$Name, [string]$TemplatePath = (Join-Path $script:Root 'templates\Report.template.html')) {
        $store = [ExchangeLogReport.Store]::new((New-EmptyStore $Name), $false, 'synthetic')
        try { $report = [ExchangeLogReport.ReportBuilder]::Build($store, (New-ReportRequest $TemplatePath (Join-Path $script:Work $Name))) } finally { $store.Dispose() }
        Read-Text $report.HtmlPath
    }
    function Start-Portal([string]$Name, [string]$WebRoot = (Join-Path $script:Root 'templates')) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = New-EmptyStore $Name; $o.WebRoot = $WebRoot; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ($Name + '.ready.json'); $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 5; $o.AggregateTimeoutSeconds = 5
        $o.Zone = [TimeZoneInfo]::Utc
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
            if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
            if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
            Start-Sleep -Milliseconds 50
        }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $portal = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($portal)
        $portal
    }
    function Get-Static($Portal, [string]$Path) { Invoke-WebRequest -Uri ($Portal.Url + $Path) -SkipHttpErrorCheck -TimeoutSec 15 }
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($h.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $h.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$h.Task.Wait(15000)
        }
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The page script' {
    It 'lists the modules in the order of concatenation' {
        ($script:Builder.GetField('TemplateModules', $script:Flags).GetValue($null) -join ',') | Should -BeExactly 'devices,onboarding,mailstats,chronology,messages,queues,views,mailflow,clientaccess,usage,decommission,health'
    }

    It 'names the file of module <_> next to the template, and ships it' -ForEach $script:ModuleNames {
        $path = Invoke-Builder 'TemplateModulePath' @((Join-Path $script:Root 'templates\Report.template.html'), [string]$_)
        $path | Should -BeExactly (Join-Path $script:Root "templates\Report.module.$_.js")
        Test-Path -LiteralPath $path | Should -BeTrue
    }

    It 'is the modules in order, then the core script, byte for byte' {
        $template = Join-Path $script:Root 'templates\Report.template.html'
        $text = Invoke-Builder 'TemplateScript' @($template)
        $expected = ''
        foreach ($name in $script:ModuleNames) {
            $part = Read-Text (Join-Path $script:Root "templates\Report.module.$name.js")
            $expected += $part + $(if ($part.EndsWith("`n")) { '' } else { "`r`n" })
        }
        $expected += Read-Text (Join-Path $script:Root 'templates\Report.template.js')
        $text | Should -BeExactly $expected
        $at = foreach ($name in $script:ModuleNames) { $text.IndexOf("name: `"$name`"", [StringComparison]::Ordinal) }
        $at | Should -Not -Contain -1
        @($at | Sort-Object) | Should -Be @($at)
        $text.IndexOf('async () =>', [StringComparison]::Ordinal) | Should -BeGreaterThan ($at[-1])
    }

    It 'registers module <_> in __exl.modules and holds no end of script element' -ForEach $script:ModuleNames {
        $text = Read-Text (Join-Path $script:Root "templates\Report.module.$_.js")
        $text | Should -Match ([regex]::Escape('(__exl.modules = __exl.modules || []).push({ name: "' + $_ + '"'))
        $text | Should -Not -Match '(?i)</script'
    }

    It 'refuses an end of script element in module <_>, and names the file' -ForEach $script:ModuleNames {
        $folder = New-TemplateCopy
        $file = Join-Path $folder "Report.module.$_.js"
        [IO.File]::AppendAllText($file, "// </SCRIPT>`r`n")
        { Invoke-Builder 'TemplateScript' @((Join-Path $folder 'Report.template.html')) } | Should -Throw "*must not contain </script*Report.module.$_.js*"
    }

    It 'refuses a missing module <_>, and names the file' -ForEach $script:ModuleNames {
        $folder = New-TemplateCopy
        Remove-Item -LiteralPath (Join-Path $folder "Report.module.$_.js")
        { Invoke-Builder 'TemplateScript' @((Join-Path $folder 'Report.template.html')) } | Should -Throw "*Report.module.$_.js*"
        { Build-StaticPage "missing-$_" (Join-Path $folder 'Report.template.html') } | Should -Throw "*Report.module.$_.js*"
    }

    It 'checks the combined script as the template always did: the markers and the end of a script element' {
        $folder = New-TemplateCopy
        [IO.File]::WriteAllText((Join-Path $folder 'Report.template.js'), 'const x = "</SCRIPT>";')
        { Build-StaticPage 'bad-core' (Join-Path $folder 'Report.template.html') } | Should -Throw '*must not contain </script*'
    }

    It 'ships the module and data files as CRLF text without a byte order mark' {
        foreach ($name in (Get-ChildItem -LiteralPath (Join-Path $script:Root 'templates') -File | Where-Object { $_.Name -like 'Report.module.*.js' -or $_.Name -like 'Report.*.json' }).FullName) {
            $bytes = [IO.File]::ReadAllBytes($name)
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse -Because $name
            $bare = 0; for ($i = 0; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -eq 10 -and ($i -eq 0 -or $bytes[$i - 1] -ne 13)) { $bare++ } }
            $bare | Should -Be 0 -Because "$name has a line feed without a carriage return"
        }
    }
}

Describe 'The help and reasons data of the page' {
    It 'hold the structure the page reads, and neither is a draft' {
        $help = (Read-Text (Join-Path $script:Root 'templates\Report.help.json')) | ConvertFrom-Json -AsHashtable
        $help.version | Should -Be 1
        $help.ContainsKey('draft') | Should -BeFalse
        foreach ($key in 'terms', 'howToRead', 'captions', 'emptyStates') { $help.ContainsKey($key) | Should -BeTrue -Because $key }
        $reasons = (Read-Text (Join-Path $script:Root 'templates\Report.reasons.json')) | ConvertFrom-Json -AsHashtable
        $reasons.version | Should -Be 1
        $reasons.ContainsKey('draft') | Should -BeFalse
        foreach ($key in 'codes', 'results', 'events') { $reasons.ContainsKey($key) | Should -BeTrue -Because $key }
    }

    It 'are read as one JSON object each, and refused when missing or not valid' {
        $template = Join-Path $script:Root 'templates\Report.template.html'
        (Invoke-Builder 'TemplateData' @($template, 'Report.help.json')) | Should -Match '"howToRead"'
        (Invoke-Builder 'TemplateData' @($template, 'Report.reasons.json')) | Should -Match '"results"'
        $folder = New-TemplateCopy
        $page = Join-Path $folder 'Report.template.html'
        Remove-Item -LiteralPath (Join-Path $folder 'Report.help.json')
        { Invoke-Builder 'TemplateData' @($page, 'Report.help.json') } | Should -Throw '*next to its template*Report.help.json*'
        [IO.File]::WriteAllText((Join-Path $folder 'Report.reasons.json'), '{ "version": ')
        { Invoke-Builder 'TemplateData' @($page, 'Report.reasons.json') } | Should -Throw '*not valid JSON*Report.reasons.json*'
        [IO.File]::WriteAllText((Join-Path $folder 'Report.reasons.json'), '[ 1 ]')
        { Invoke-Builder 'TemplateData' @($page, 'Report.reasons.json') } | Should -Throw '*one JSON object*'
    }

    It 'cannot end the script element that holds the report description' {
        $folder = New-TemplateCopy
        [IO.File]::WriteAllText((Join-Path $folder 'Report.help.json'), '{ "version": 1, "draft": true, "terms": [ "</script><script>window.__injected = 1</script>" ], "howToRead": [], "captions": {}, "emptyStates": {} }')
        $page = Build-StaticPage 'hostile-help' (Join-Path $folder 'Report.template.html')
        $meta = [regex]::Match($page, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        $meta | Should -Not -Match '(?i)</script|<script'
        ($meta | ConvertFrom-Json -Depth 50).help.terms[0] | Should -BeExactly '</script><script>window.__injected = 1</script>'
    }
}

Describe 'The static report' {
    BeforeAll {
        $script:Page = Build-StaticPage 'static'
        $script:Nonce = [regex]::Match($script:Page, 'script-src ''nonce-([^'']+)''').Groups[1].Value
        $script:TemplateText = Read-Text (Join-Path $script:Root 'templates\Report.template.html')
        $script:PageScript = Invoke-Builder 'TemplateScript' @((Join-Path $script:Root 'templates\Report.template.html'))
    }

    It 'holds exactly one main script element, with the nonce, and no script that is loaded' {
        $script:Nonce | Should -Not -BeNullOrEmpty
        $elements = [regex]::Matches($script:Page, '<script\b([^>]*)>(.*?)</script>', 'Singleline')
        @($elements | Where-Object { $_.Groups[1].Value -match '\bsrc=' }).Count | Should -Be 0
        @($elements | Where-Object { $_.Groups[2].Value.Contains('__exl.modules') }).Count | Should -Be 1
        @($elements | Where-Object { $_.Groups[2].Value.Contains('async () =>') }).Count | Should -Be 1
        foreach ($e in $elements) {
            if ($e.Groups[1].Value -match 'type="application/json"') { continue }
            $e.Groups[1].Value | Should -BeExactly " nonce=`"$script:Nonce`""
        }
    }

    It 'puts the modules and then the core script in that element, and nothing else in the page changes' {
        $meta = [regex]::Match($script:Page, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value
        # The template around its markers: the data files of the report (script elements) where CHUNKS stood, the description and the page script elsewhere.
        $at = $script:TemplateText.IndexOf('%%CHUNKS%%', [StringComparison]::Ordinal)
        $head = $script:TemplateText.Substring(0, $at).Replace('%%NONCE%%', $script:Nonce)
        $tail = $script:TemplateText.Substring($at + '%%CHUNKS%%'.Length).Replace('%%NONCE%%', $script:Nonce).Replace('%%META%%', $meta).Replace('%%SCRIPT%%', $script:PageScript)
        $script:Page.StartsWith($head) | Should -BeTrue
        $script:Page.EndsWith($tail) | Should -BeTrue
        $chunks = $script:Page.Substring($head.Length, $script:Page.Length - $head.Length - $tail.Length)
        $chunks | Should -Match ('^(<script nonce="' + [regex]::Escape($script:Nonce) + '">[^<]*</script>\n)*$')
        $script:Page.EndsWith("<script nonce=`"$script:Nonce`">`r`n" + $script:PageScript + "</script>`r`n</body></html>`r`n") | Should -BeTrue
    }

    It 'keeps the Content-Security-Policy of the template' {
        $policy = { param($Text) [regex]::Match($Text, '<meta http-equiv="Content-Security-Policy" content="([^"]*)"').Groups[1].Value }
        (& $policy $script:Page) | Should -BeExactly ((& $policy $script:TemplateText).Replace('%%NONCE%%', $script:Nonce))
        (& $policy $script:Page) | Should -Be "default-src 'none'; script-src 'nonce-$script:Nonce' 'strict-dynamic'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'; object-src 'none'"
    }

    It 'carries the help and reasons and the summaries of the modules in the report description' {
        $meta = [regex]::Match($script:Page, '<script id="report-meta" type="application/json">(.*?)</script>', 'Singleline').Groups[1].Value | ConvertFrom-Json -AsHashtable -Depth 50
        $meta.help.ContainsKey('draft') | Should -BeFalse
        $meta.reasons.ContainsKey('draft') | Should -BeFalse
        $meta.ContainsKey('ext') | Should -BeTrue
        $meta.ext.Count | Should -BeLessOrEqual 6
        foreach ($key in $meta.ext.Keys) { $key | Should -BeIn 'devices', 'onboarding', 'mailStatistics', 'queues', 'health', 'views' }
        $meta.ContainsKey('longRunningPatterns') | Should -BeTrue
        # Every key a reader of the description already relies on is still there.
        foreach ($key in 'title', 'toolVersion', 'generated', 'timeZone', 'periodStart', 'periodEnd', 'detailed', 'edge', 'includeRouting', 'includeSessions', 'slowRequestMs', 'users', 'servers', 'configuredServers', 'notes', 'datasets', 'data') {
            $meta.ContainsKey($key) | Should -BeTrue -Because $key
        }
    }
}

Describe 'The portal' {
    BeforeAll {
        $script:Portal = Start-Portal 'portal'
        $script:PageScript = Invoke-Builder 'TemplateScript' @((Join-Path $script:Root 'templates\Report.template.html'))
    }

    It 'serves / and /report.js only, and report.js holds the modules and then the core script' {
        $page = Get-Static $script:Portal '/'
        $page.StatusCode | Should -Be 200
        $page.Content | Should -Match ([regex]::Escape('<script id="report-meta" type="application/json">{"served":true}</script>'))
        $page.Content | Should -Match ([regex]::Escape('<script src="report.js"></script>'))
        $page.Content | Should -Not -Match 'nonce='
        $page.Content | Should -Not -Match '<meta http-equiv="Content-Security-Policy"'
        $page.Content | Should -Not -Match 'async \(\) =>'
        $js = Get-Static $script:Portal '/report.js'
        $js.StatusCode | Should -Be 200
        $js.Headers['Content-Type'] | Should -Match '^text/javascript'
        $js.Content | Should -BeExactly $script:PageScript
        foreach ($name in $script:ModuleNames) { $js.Content | Should -Match ([regex]::Escape("name: `"$name`"")) }
        $others = @('/Report.template.js', '/Report.template.html', '/Report.help.json', '/Report.reasons.json', '/report.help.json', '/api/report.js') + @($script:ModuleNames | ForEach-Object { "/Report.module.$_.js" })
        foreach ($path in $others) {
            (Get-Static $script:Portal $path).StatusCode | Should -Not -Be 200 -Because $path
        }
    }

    It 'sends the policy it always sent: the hashes of the inline scripts of the page and nothing else' {
        $page = Get-Static $script:Portal '/'
        $hashes = foreach ($m in [regex]::Matches($page.Content, '<script\b(?<a>[^>]*)>(?<b>.*?)</script\s*>', 'Singleline')) {
            if ($m.Groups['a'].Value -match '(?:^|\s)(?:src|type)\s*=') { continue }
            $body = $m.Groups['b'].Value.Replace("`r`n", "`n").Replace("`r", "`n")
            "'sha256-" + [Convert]::ToBase64String([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($body))) + "'"
        }
        @($hashes).Count | Should -Be 2
        $expected = "default-src 'self'; script-src 'self' $(@($hashes) -join ' '); style-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' data:; font-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'"
        [string]($page.Headers['Content-Security-Policy']) | Should -BeExactly $expected
        [string]((Get-Static $script:Portal '/report.js').Headers['Content-Security-Policy']) | Should -BeExactly $expected
    }

    It 'does not start with a module file or a data file missing, and says which' {
        $folder = New-TemplateCopy
        Remove-Item -LiteralPath (Join-Path $folder 'Report.module.queues.js')
        { Start-Portal 'portal-missing-module' $folder } | Should -Throw '*Report.module.queues.js*'
        $folder = New-TemplateCopy
        Remove-Item -LiteralPath (Join-Path $folder 'Report.reasons.json')
        { Start-Portal 'portal-missing-data' $folder } | Should -Throw '*Report.reasons.json*'
    }
}

Describe 'The mount points of the views' {
    BeforeAll {
        $script:Html = Read-Text (Join-Path $script:Root 'templates\Report.template.html')
        $script:Core = Read-Text (Join-Path $script:Root 'templates\Report.template.js')
    }

    It 'holds each mount point once: the doors, the row of views, the crumb, the scope bar, the chips of the filters and the tab row' {
        foreach ($id in 'doors', 'views', 'crumb', 'scope-bar', 'scope-server', 'scope-user', 'period-from', 'period-to', 'clear-period', 'xchips', 'tabs', 'tab-panels', 'top-panels',
            'metric-servers-tile', 'metric-users-tile', 'metric-requests-tile', 'metric-messages-tile') {
            [regex]::Matches($script:Html, "\sid=`"$id`"").Count | Should -Be 1 -Because $id
        }
        $script:Html | Should -Not -Match 'metric-auth'
        $script:Core | Should -Not -Match 'metric-auth|authTile'
    }
    It 'puts the scope bar under the header and the views, the crumb and the tabs in the block of the data, with the period inputs in the scope bar only' {
        $script:Html.IndexOf('</header>') | Should -BeLessThan $script:Html.IndexOf('id="scope-bar"')
        $script:Html.IndexOf('id="scope-bar"') | Should -BeLessThan $script:Html.IndexOf('id="top-panels"')
        $data = $script:Html.Substring($script:Html.IndexOf('id="data"'))
        $data.IndexOf('id="views"') | Should -BeLessThan $data.IndexOf('id="crumb"')
        $data.IndexOf('id="crumb"') | Should -BeLessThan $data.IndexOf('id="tabs"')
        $data.IndexOf('id="tabs"') | Should -BeLessThan $data.IndexOf('id="xchips"')
        $data | Should -Not -Match 'id="period-from"'
        $bar = $script:Html.Substring($script:Html.IndexOf('id="scope-bar"'), $script:Html.IndexOf('id="top-panels"') - $script:Html.IndexOf('id="scope-bar"'))
        $bar | Should -Match 'id="period-from"'
    }
    It 'names the five views in the order of the doors, and gives the api of the modules the members for the views' {
        $views = [regex]::Matches(($script:Core -split 'const VIEWS = \[', 2)[1].Split(']', 2)[0], '\bid: "([a-z]+)"') | ForEach-Object { $_.Groups[1].Value }
        $views -join ',' | Should -BeExactly 'mail,client,usage,health,decommission'
        foreach ($member in 'addOverview', 'adoptLegacy', 'setDoor', 'nav', 'back', 'route', 'onRoute', 'scope', 'onScope') {
            $script:Core | Should -Match "\s$member`: " -Because $member
        }
    }
    It 'reaches the filters of an address only through the search of the page: no evaluation of a label or an expression' {
        $script:Core | Should -Not -Match '\beval\s*\('
        $script:Core | Should -Not -Match 'new Function\s*\('
        $script:Core | Should -Not -Match 'innerHTML\s*='
    }
}

Describe 'The folded blocks of Mail statistics and Queues over time' {
    BeforeAll {
        $script:Stats = Read-Text (Join-Path $script:Root 'templates\Report.module.mailstats.js')
        $script:Queues = Read-Text (Join-Path $script:Root 'templates\Report.module.queues.js')
    }

    It 'gives each folded block of Mail statistics a fixed identifier that a link can name' {
        foreach ($id in 'ms-hours', 'ms-delivery', 'ms-size', 'ms-connectors', 'ms-tls', 'ms-domains', 'ms-relays', 'ms-refusals') {
            $script:Stats | Should -Match ('"' + $id + '"') -Because $id
        }
    }
    It 'gives each card of Queues over time, and each folded block of a card, an identifier made from the server in lower case' {
        foreach ($prefix in 'qs', 'qw', 'qk', 'qd', 'qp') { $script:Queues | Should -Match ('`' + $prefix + '-\$\{key\}`') -Because $prefix }
    }
    It 'draws the folds as details elements with a summary, in the page and not by markup in text' {
        foreach ($text in $script:Stats, $script:Queues) {
            $text | Should -Match '(el|api\.make)\("details"'
            $text | Should -Not -Match 'innerHTML\s*='
            $text | Should -Not -Match '\beval\s*\('
            $text | Should -Not -Match 'new Function\s*\('
        }
    }
    It 'reaches the other sub-views only through the navigation of the page, with the filters of a link as chips' {
        $script:Stats | Should -Match 'api\.nav\('
        $script:Stats | Should -Match 'extra: \[\{ label: '
        $script:Queues | Should -Match 'api\.nav\('
        $script:Queues | Should -Match 'extra: \[\{ label: `Hour '
    }
    It 'names a server in a filter by its exact name, never as a part of the name of another' {
        $script:Queues | Should -Match 'servers:\$\{quote\("=" \+ server\.server\)\}'
        $script:Queues | Should -Not -Match 'servers:\$\{quote\(server\.server\)\}'
        $views = Read-Text (Join-Path $script:Root 'templates\Report.module.views.js')
        $views | Should -Match 'exact\("servers?", '
        $views | Should -Not -Match 'servers?:"\$\{'
    }
}

Describe 'The syntax of the page script' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        $script:Edge = Start-ExlEdge -WorkFolder $script:Work
        [void](Invoke-ExlCdp $script:Edge 'Runtime.enable')
        # The script engine of the browser compiles a text without running it: a function cut in two or a name declared twice stops the page, so it stops here.
        function Test-Syntax([string]$Text, [string]$Name) {
            $answer = Invoke-ExlCdp $script:Edge 'Runtime.compileScript' @{ expression = $Text; sourceURL = $Name; persistScript = $false }
            if ($answer.PSObject.Properties['exceptionDetails'] -and $answer.exceptionDetails) {
                $d = $answer.exceptionDetails
                return "$Name line $($d.lineNumber + 1): $(if ($d.exception) { $d.exception.description } else { $d.text })"
            }
            ''
        }
    }
    AfterAll { Stop-ExlEdge $script:Edge }

    It 'compiles the core script and each page module' {
        $errors = foreach ($name in @('Report.template') + @($script:ModuleNames | ForEach-Object { "Report.module.$_" })) {
            Test-Syntax (Read-Text (Join-Path $script:Root "templates\$name.js")) "$name.js"
        }
        @($errors | Where-Object { $_ }) | Should -Be @()
    }
    It 'compiles the modules and the core script as the one text the page runs' {
        $text = Invoke-Builder 'TemplateScript' @((Join-Path $script:Root 'templates\Report.template.html'))
        Test-Syntax $text 'page script' | Should -BeExactly ''
    }
    It 'finds a function cut in two and a name declared twice' {
        (Test-Syntax "const a = 1;`r`nfunction f() {`r`n  const b = 2;" 'cut.js') | Should -Match 'cut.js line'
        (Test-Syntax "const a = 1; const a = 2;" 'twice.js') | Should -Match 'twice.js line'
    }
}
