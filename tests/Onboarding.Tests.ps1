#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The data of the first-visit help: the help file (glossary, steps, texts), the summary sentences and the coverage that the engine writes to
# ext.onboarding, and the guide section that renders the glossary.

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
    function Get-Sentence($Data, [string]$Id) { @($Data.summary | Where-Object { $_['id'] -eq $Id })[0] }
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

    It 'has four reading steps, each with a tab, and the empty states, coverage and chronology texts' {
        @($script:Help.howToRead).Count | Should -Be 4
        foreach ($s in $script:Help.howToRead) { $s.tab | Should -Not -BeNullOrEmpty; $s.title | Should -Not -BeNullOrEmpty; $s.text | Should -Not -BeNullOrEmpty }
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

Describe 'The summary of a report' {
    It 'is written to ext.onboarding with the periods, the options, the sentences and the coverage' {
        $d = $script:Demo.Data
        $script:Demo.Warnings.Count | Should -Be 0
        $d.available | Should -BeTrue
        $d.periodDays | Should -BeGreaterThan 1
        $d.options.summary | Should -BeTrue
        $d.options.howToRead | Should -Be 'FirstVisit'
        ($d.summary.id) -join ',' | Should -Be 'read,who,clients,mail,problems'
        $d.coverage.Count | Should -Be 6
    }

    It 'says what was read, with the real data period against the requested one' {
        $d = $script:Demo.Data
        $s = Get-Sentence $d 'read'
        $s.text | Should -Match '^What was read: the logs of 3 servers \(DEMO01, DEMO02, DEMO03\), from \d{4}-\d\d-\d\d \d\d:\d\d to \d{4}-\d\d-\d\d \d\d:\d\d\. Days with data: \d+ of the \d+ calendar days of the period \(the first and the last may be partial\)\. Days without data: \d+\.$'
        $d.daysWithoutData | Should -BeGreaterThan 0
        $d.daysWithoutData | Should -BeLessThan $d.periodDays
        $s.links[0].text | Should -Be '3 servers'
        $s.links[0].tab | Should -Be 'overview'
        $s.text | Should -Not -Match '\*\*'
    }

    It 'names the servers that serve accounts and the one that serves nobody, and cautions about it' {
        $d = $script:Demo.Data
        (Get-Sentence $d 'who').text | Should -Match '^Who uses them: \d+ accounts made [\d,]+ requests\. DEMO01 serves \d+ of them, DEMO02 serves \d+ of them, DEMO03 serves nobody \(No real usage\)\.$'
        $d.caution | Should -Match '^Before you decide anything about DEMO03: "No real usage" is evidence, not an authorisation\.'
        $d.caution | Should -Match '\(user guide, chapter 4, step 6\)\.$'
        (Get-Sentence $d 'who').links[0].tab | Should -Be 'users'
    }

    It 'leaves out the parts with a zero count and writes the clients, mail and problems sentences' {
        $d = $script:Demo.Data
        (Get-Sentence $d 'clients').text | Should -Match '^With what: .+\.$'
        (Get-Sentence $d 'clients').text | Should -Match 'phones? or tablets? \(ActiveSync\)'
        (Get-Sentence $d 'mail').text | Should -Match '^Mail: [\d,]+ messages; [\d,]+ received and [\d,]+ sent over SMTP; [\d,]+ refused\.$'
        (Get-Sentence $d 'mail').links[0].tab | Should -Be 'messages'
        (Get-Sentence $d 'problems').text | Should -Match '^Problems: \d+\.\d % of the client requests failed; \d+ failures? (were|was) not followed by a success: see Failed and slow requests\.$'
        (Get-Sentence $d 'problems').links[0].tab | Should -Be 'issues'
    }

    It 'links only to tabs that exist: no issues link and no messages link in a Usage report' {
        $usage = Get-Onboarding -Detailed $false
        $p = Get-Sentence $usage.Data 'problems'
        $p.text | Should -Match 'not followed by a success\.$'
        @($p.links).Count | Should -Be 0
        @((Get-Sentence $usage.Data 'mail').links).Count | Should -Be 0
    }

    It 'gives the Edge report its own sentence and leaves out the clients and the problems' {
        $edge = Get-Onboarding -Edge $true -Servers @('DEMO01')
        ($edge.Data.summary.id) -join ',' | Should -Be 'read,who,mail'
        (Get-Sentence $edge.Data 'who').text | Should -Be 'Who uses them: This is an Edge server: it has mail logs only, no client access.'
        $edge.Data.caution | Should -BeNullOrEmpty
        @($edge.Data.coverage | Where-Object { $_.family -eq 'ClientAccess' }).Count | Should -Be 0
    }

    It 'says that no mail log was read, and that no account used the servers, on a store without files' {
        $empty = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'empty.sqlite'), $false, 'synthetic')
        $path = $empty.FilePath; $empty.Dispose()
        $r = Get-Onboarding -Database $path -Servers @('EX1')
        (Get-Sentence $r.Data 'who').text | Should -Be 'Who uses them: No account used these servers in the logs that were read.'
        (Get-Sentence $r.Data 'mail').text | Should -Be 'Mail: No mail log was read for these servers, so this report cannot say whether they carry mail.'
        (Get-Sentence $r.Data 'problems').text | Should -Be 'Problems: No failed client request in the logs that were read.'
        $r.Data.daysWithoutData | Should -Be $r.Data.periodDays
        @($r.Data.coverage).Count | Should -Be 2
        @($r.Data.coverage | Where-Object { $null -ne $_.first }).Count | Should -Be 0
    }

    It 'agrees the word with the number one and writes a before a vowel sound correctly' {
        $agree = $script:Assembly.GetType('ExchangeLogReport.OnboardingData').GetMethod('Agree', $script:Internal)
        $doc = [Text.Json.JsonDocument]::Parse(($script:Help.summary | ConvertTo-Json -Depth 10))
        $one = $agree.Invoke($null, @('1 failures were not followed. 1 SMTP clients send mail without TLS; 1 still send a password; 11 accounts; 1 calendar days of data in a 8-day period.', $doc.RootElement))
        $one | Should -Be '1 failure was not followed. 1 SMTP client sends mail without TLS; 1 still sends a password; 11 accounts; 1 calendar day of data in an 8-day period.'
        $agree.Invoke($null, @('a 7-day, a 11-day, a 18-day, a 80-day, a 28-day', $doc.RootElement)) | Should -Be 'a 7-day, an 11-day, an 18-day, an 80-day, a 28-day'
    }

    It 'writes the same text under the French culture (decimal point, grouping)' {
        $fr = Get-Onboarding -Culture 'fr-FR'
        (Get-Sentence $fr.Data 'problems').text | Should -Match '^Problems: \d+\.\d % of the client requests failed'
        (Get-Sentence $fr.Data 'who').text | Should -Match 'made [\d,]+ requests'
        (Get-Sentence $fr.Data 'read').text | Should -Be (Get-Sentence $script:Demo.Data 'read').text
    }

    It 'matches the casing of the servers of the configuration whatever the case of the source files' {
        $lower = Get-Onboarding -Servers @('demo01', 'demo02', 'demo03')
        @($lower.Data.coverage | Where-Object { $_.server -eq 'demo01' -and $_.family -eq 'Mail' })[0].lines | Should -BeGreaterThan 0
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
