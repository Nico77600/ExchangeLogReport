#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The data of the first-visit help: the help file (glossary, steps, texts), the coverage and the options that the engine writes to ext.onboarding,
# and the guide section that renders the glossary. The sentences of the summary are tested in Views.Summary.Tests.ps1.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Repo = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-onboarding-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:HelpPath = Join-Path $script:Root 'templates\Report.help.json'
    $script:Help = [IO.File]::ReadAllText($script:HelpPath) | ConvertFrom-Json -AsHashtable -Depth 30

    $demo = & (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination (Join-Path $script:Work 'demo') | ConvertFrom-Json
    $script:Settings = Import-ExlConfiguration -Path $demo.Config -Root $script:Root
    $script:Database = $demo.Database

    # The onboarding data of a report of the demonstration store (a period of five days ending tomorrow, so that days without data exist).
    function Get-Onboarding {
        param([bool]$Detailed = $true, [bool]$Edge = $false, [string[]]$Servers = $null, [string]$Culture = 'en-US', $Database = $script:Database, [int]$Days = 5)
        $previous = [Threading.Thread]::CurrentThread.CurrentCulture
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Culture)
        try {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.EndMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 86400000; $q.StartMs = $q.EndMs - $Days * 86400000
            $q.Detailed = $Detailed; $q.WriteHtml = $true; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.HtmlLayout = 'SingleFile'
            $names = if ($Servers) { $Servers } else { @($script:Settings.Servers.Name) }
            $q.ConfiguredServers = [string[]]$names; $q.Zone = $script:Settings.Zone; $q.TimeZoneName = $script:Settings.Report.TimeZone
            $q.Edge = $Edge; if ($Edge) { $q.EdgeServers = [string[]]$names }
            $q.TemplatePath = Join-Path $script:Root 'templates\Report.template.html'
            $q.OutputFolder = Join-Path $script:Work ('r' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            $settings = $script:Settings.PSObject.Copy(); $settings.Storage.DatabasePath = $Database
            $store = [ExchangeLogReport.Store]::new($Database, $true, 'synthetic')
            try { $result = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
            [pscustomobject]@{ Result = $result; Data = $result.Ext['onboarding']; Warnings = @($result.Warnings) }
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    }
    $script:Demo = Get-Onboarding
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The help file' {
    It 'is approved wording, no longer a draft' {
        $script:Help.ContainsKey('draft') | Should -BeFalse
        $script:Help.version | Should -Be 1
        [IO.File]::ReadAllText($script:HelpPath) | Should -Not -Match '"draft"|DRAFT'
    }

    It 'holds the glossary of the owner decisions: forty entries, four dropped, two renamed' {
        $terms = @($script:Help.terms)
        $terms.Count | Should -Be 40
        ($terms.id | Select-Object -Unique).Count | Should -Be 40
        foreach ($t in $terms) { foreach ($k in 'id', 'term', 'definition') { $t[$k] | Should -Not -BeNullOrEmpty -Because "$($t.id) $k" } }
        foreach ($dropped in 'User agent', 'Collected server', 'SMTP conversation', 'Connection') { $terms.term | Should -Not -Contain $dropped }
        foreach ($kept in 'Poison message', 'IMAP / POP', 'Delay (deferral)') { $terms.term | Should -Contain $kept }
        $terms.term | Should -Not -Contain 'Deferral'
        @($terms | Where-Object { $_.term -eq 'Relay' }).definition | Should -Match 'for example an application, a printer or a scanner'
    }

    It 'uses the labels of the owner decisions and none of the replaced ones' {
        $all = [IO.File]::ReadAllText($script:HelpPath)
        $all | Should -Not -Match 'Refused at the door|End not visible|Handed off'
        $all | Should -Match 'accounts'
        $all | Should -Not -Match '\bpeople\b'
        $script:Help.summary.caution | Should -Match 'user guide, chapter 4, step 6'
        $script:Help.howToReadClosing | Should -Match 'user guide'
    }

    It 'has four reading steps, each with a place to open, and the empty states, coverage and chronology texts' {
        @($script:Help.howToRead).Count | Should -Be 4
        foreach ($s in $script:Help.howToRead) { $s.nav.view | Should -Not -BeNullOrEmpty; $s.ContainsKey('tab') | Should -BeFalse; $s.title | Should -Not -BeNullOrEmpty; $s.text | Should -Not -BeNullOrEmpty }
        foreach ($k in 'filters', 'notCollected', 'noRealUsage', 'moduleNotAvailable', 'timelineCut') { $script:Help.emptyStates[$k] | Should -Not -BeNullOrEmpty -Because $k }
        foreach ($k in 'intro', 'legendData', 'legendNoData', 'requested', 'firstLast', 'gaps', 'sinceConnections', 'sinceTls', 'sinceCustomData') { $script:Help.coverage[$k] | Should -Not -BeNullOrEmpty -Because $k }
        foreach ($k in 'sessionStarted', 'longRunning', 'longRunningHelp') { $script:Help.chronology[$k] | Should -Not -BeNullOrEmpty -Because $k }
    }

    It 'holds the warnings of Discover and of the scheduled tasks, with the code that shares the text of another' {
        $h = $script:Help.health
        foreach ($k in 'discoverOld', 'discoverUnknown', 'discoverNone', 'discoverRefused') { $h[$k] | Should -Not -BeNullOrEmpty -Because $k }
        $h.taskCodes['0xc000015b'].text | Should -Be $h.taskCodes['0x80070569'].text
        foreach ($code in '0x80070002', '0x80070569', '0x8007052e') { $h.taskCodes[$code].todo | Should -Not -BeNullOrEmpty -Because $code }
    }

    It 'gives an alias or the term itself to every dotted word of the captions of the tabs' {
        # The dotted words are the terms and aliases found in the captions: each one must resolve to exactly one entry.
        $phrases = @{}
        foreach ($t in $script:Help.terms) { foreach ($p in @($t.term) + @($t.aliases)) { $k = $p.ToLowerInvariant(); if ($phrases.ContainsKey($k)) { $phrases[$k] | Should -Be $t.id -Because "the phrase '$p' belongs to one entry" } else { $phrases[$k] = $t.id } } }
        $phrases.ContainsKey('front end') | Should -BeTrue
        $phrases.ContainsKey('httpproxy') | Should -BeTrue
        $phrases.ContainsKey('recovered') | Should -BeTrue
    }
}

Describe 'The data of the help panels of a report' {
    It 'is written to ext.onboarding with the period, the options and the coverage, and holds no sentence' {
        $d = $script:Demo.Data
        $script:Demo.Warnings.Count | Should -Be 0
        $d.available | Should -BeTrue
        $d.periodDays | Should -BeGreaterThan 1
        $d.options.summary | Should -BeTrue
        $d.options.howToRead | Should -Be 'FirstVisit'
        $d.coverage.Count | Should -Be 6
        $d.ContainsKey('summary') | Should -BeFalse
        $d.ContainsKey('caution') | Should -BeFalse
    }

    It 'keeps the days with data against the days requested' {
        $d = $script:Demo.Data
        $d.daysWithoutData | Should -BeGreaterThan 0
        $d.daysWithoutData | Should -BeLessThan $d.periodDays
    }

    It 'matches the casing of the servers of the configuration whatever the case of the source files' {
        $lower = Get-Onboarding -Servers @('demo01', 'demo02', 'demo03')
        @($lower.Data.coverage | Where-Object { $_.server -eq 'demo01' -and $_.family -eq 'Mail' })[0].lines | Should -BeGreaterThan 0
    }

    It 'has no mail line of the Edge report in the client access family' {
        $edge = Get-Onboarding -Edge $true -Servers @('DEMO01')
        @($edge.Data.coverage | Where-Object { $_.family -eq 'ClientAccess' }).Count | Should -Be 0
    }

    It 'covers a store without files with no line and every day without data' {
        $empty = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'empty.sqlite'), $false, 'synthetic')
        $path = $empty.FilePath; $empty.Dispose()
        $r = Get-Onboarding -Database $path -Servers @('EX1')
        $r.Data.daysWithoutData | Should -Be $r.Data.periodDays
        @($r.Data.coverage).Count | Should -Be 2
        @($r.Data.coverage | Where-Object { $null -ne $_.first }).Count | Should -Be 0
    }
}

Describe 'The coverage of the sources' {
    It 'has one entry per server and family, one flag per day of the requested period, clamped to it' {
        $d = $script:Demo.Data
        foreach ($c in $d.coverage) { @($c.days).Count | Should -Be $d.periodDays }
        $dev1 = @($d.coverage | Where-Object { $_.server -eq 'DEMO01' -and $_.family -eq 'ClientAccess' })[0]
        @($dev1.days | Where-Object { $_ -eq 1 }).Count | Should -BeGreaterThan 0
        $dev1.first | Should -BeLessOrEqual $dev1.last
        $dev1.lines | Should -BeGreaterThan 0
        $dev1.noiseOnly | Should -BeFalse
        $d.firstDay | Should -Match '^\d{4}-\d\d-\d\d$'
        $d.firstLine.server | Should -Not -BeNullOrEmpty
    }

    It 'marks a server whose lines are all probes or all system messages' {
        $three = @($script:Demo.Data.coverage | Where-Object { $_.server -eq 'DEMO03' })
        @($three | Where-Object { $_.family -eq 'ClientAccess' })[0].noiseOnly | Should -BeTrue
        @($three | Where-Object { $_.family -eq 'Mail' })[0].noiseOnly | Should -BeTrue
    }

    It 'counts the days without data of the union of the sources' {
        $d = $script:Demo.Data
        $union = 0
        for ($i = 0; $i -lt $d.periodDays; $i++) { if (@($d.coverage | Where-Object { $_.days[$i] -eq 1 }).Count) { $union++ } }
        ($d.periodDays - $union) | Should -Be $d.daysWithoutData
    }

    It 'notes the counters that start at the upgrade only when the period reaches back before it' {
        @($script:Demo.Data.since).Count | Should -Be 3
        ($script:Demo.Data.since.id | Sort-Object) -join ',' | Should -Be 'connections,customData,tlsDetail'
    }

    It 'carries no data in a report without a page' {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.EndMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); $q.StartMs = $q.EndMs - 86400000
        $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1; $q.OutputFolder = Join-Path $script:Work 'nohtml'
        $q.ConfiguredServers = [string[]]@('DEMO01'); $q.Zone = $script:Settings.Zone
        $store = [ExchangeLogReport.Store]::new($script:Database, $true, 'synthetic')
        try { $r = [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
        $r.Ext.ContainsKey('onboarding') | Should -BeFalse
    }
}

Describe 'The options of the panels' {
    It 'default to the summary on and the how-to-read panel open on the first visit when the request has no such field' {
        $option = $script:Assembly.GetType('ExchangeLogReport.OnboardingData').GetMethod('Option', $script:Internal)
        $q = [ExchangeLogReport.ReportRequest]::new()
        $option.MakeGenericMethod([bool]).Invoke($null, @($q, 'Summary', $true)) | Should -BeTrue
        $option.MakeGenericMethod([string]).Invoke($null, @($q, 'HowToRead', 'FirstVisit')) | Should -Be 'FirstVisit'
        $option.MakeGenericMethod([bool]).Invoke($null, @($null, 'Summary', $true)) | Should -BeTrue
    }
}

Describe 'The words of the report in the user guide' {
    It 'renders every term of the help file into the generated section, and the Markdown names the marker' {
        $guide = [IO.File]::ReadAllText((Join-Path $script:Root 'docs\ExchangeLogReport-UserGuide.md'))
        $guide | Should -Match '<!-- words-of-the-report -->'
        $out = Join-Path $script:Work 'guide'
        [void][IO.Directory]::CreateDirectory($out)
        Copy-Item -LiteralPath (Join-Path $script:Root 'docs') -Destination (Join-Path $out 'docs') -Recurse
        $copy = Join-Path $out 'docs\ExchangeLogReport-UserGuide.md'
        $html = Join-Path $out 'guide.html'
        & (Join-Path $script:Repo 'tools\Build-Documentation.ps1') -Source $copy -Destination $html -HelpFile $script:HelpPath
        $text = [IO.File]::ReadAllText($html)
        foreach ($t in $script:Help.terms) { $text | Should -Match ([regex]::Escape([Net.WebUtility]::HtmlEncode($t.term))) -Because $t.id }
        $text | Should -Match 'Words of the report'
    }
}
