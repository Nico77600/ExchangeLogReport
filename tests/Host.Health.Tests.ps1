#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    Health of the host: the scheduled tasks of the tool and their guided creation, the age of the Discover directory, the free space of the volume of the database,
    and the lines of the module that go with them: unresolved security identifiers in -Mode Status, warnings of the report, the upgrade announcement.

    Tasks are judged from plain records (the numbers of the task scheduler), so every state and result code runs without a task on this computer.
    The whole file runs under the French culture: no value is parsed or printed with the culture of the computer.
#>

BeforeDiscovery {
    $script:Cultures = @('fr-FR', 'en-US')
    # The test that runs the entry script with -CreateTasks would create real tasks in an elevated window: it runs in a window that is not elevated only.
    $script:Elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Module = Get-Module ExchangeLogReport
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Entry = Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'
    $script:Now = [datetime]::new(2026, 11, 20, 12, 0, 0, [DateTimeKind]::Utc)

    function Set-FrenchCulture { [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR') }
    function New-Rec {
        param([AllowNull()]$LastRun, [AllowNull()]$NextRun, $Result = [uint32]0, [bool]$Enabled = $true, $Interval = 3600, [string]$Account = 'SYSTEM', [bool]$Found = $true, [bool]$Readable = $true)
        [pscustomobject]@{ Name = 'x'; Found = $Found; Readable = $Readable; Enabled = $Enabled; LastRunUtc = $LastRun; NextRunUtc = $NextRun; LastResult = $Result; Account = $Account; IntervalSeconds = $Interval }
    }
    function Get-Entry {
        param([AllowNull()]$Record, [bool]$Collector = $true, [bool]$CollectionTask = $true, [string]$Name = 'Exchange Log Report - collect', [int]$MissedHours = 3, [string]$ZoneId = 'UTC', [datetime]$At = $script:Now)
        $zone = [TimeZoneInfo]::FindSystemTimeZoneById($ZoneId)
        & $script:Module { param($n, $r, $c, $t, $now, $z, $h) Get-ExlTaskHealthEntry -Name $n -Record $r -Collector $c -CollectionTask $t -NowUtc $now -Zone $z -MissedRunHours $h } $Name $Record $Collector $CollectionTask $At $zone $MissedHours
    }
    function Get-Utc([string]$Time) { [datetime]::SpecifyKind([datetime]::ParseExact("2026-11-20 $Time", 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture), [DateTimeKind]::Utc) }

    # A configuration file of the sections that are required; one Edge Transport server whose message tracking folder exists (no IIS, so a clean
    # collection ends with exit code 0).
    function New-HealthConfig {
        param([string]$Name, [hashtable]$Replace = @{}, [string]$Health = '')
        $dir = Join-Path $TestDrive $Name
        $edge = Join-Path $dir 'logs\EDGE01\Exchange'
        [void][IO.Directory]::CreateDirectory((Join-Path $edge 'TransportRoles\Logs\MessageTracking'))
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $servers = "Servers = @(`r`n        @{ Name = 'EDGE01'; Role = 'Edge'; ExchangePath = '$edge' }`r`n    )"
        $text = [regex]::Replace($text, "(?ms)^    Servers = @\(.*?^    \)", $servers.Replace('$', '$$'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'").Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0')
        foreach ($k in $Replace.Keys) { $text = $text.Replace($k, $Replace[$k]) }
        if ($Health) { $text = [regex]::Replace($text, "(?ms)^    Health = @\{.*?^    \}", $Health.Replace('$', '$$')) }
        $path = Join-Path $dir 'test.config.psd1'
        [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($true))
        return $path
    }
    function Invoke-Entry {
        param([string[]]$Arguments, [string]$Config)
        $output = & $script:Pwsh -NoLogo -NoProfile -File $script:Entry -DevelopmentMode @Arguments -ConfigPath $Config 2>&1 | Out-String
        [pscustomobject]@{ Exit = $LASTEXITCODE; Output = $output }
    }
    function Get-LogText([string]$Config) {
        $dir = Join-Path (Split-Path $Config -Parent) 'toollogs'
        (Get-ChildItem -LiteralPath $dir -Filter 'ExchangeLogReport_*.log' | Sort-Object Name | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    }
}

AfterAll {
    [Threading.Thread]::CurrentThread.CurrentCulture = $script:Previous
}

Describe 'Scheduled task: state and sentence' {
    BeforeEach { Set-FrenchCulture }

    It 'is ok after a successful run, with its next run' {
        $e = Get-Entry (New-Rec (Get-Utc '11:10') (Get-Utc '12:10') ([uint32]0))
        $e.case | Should -BeExactly 'Ok'
        $e.state | Should -BeExactly 'Ok'
        $e.text | Should -BeExactly 'Task "Exchange Log Report - collect": last run 2026-11-20 11:10, success. Next run 2026-11-20 12:10.'
        $e.advice | Should -BeNullOrEmpty
        $e.exists | Should -BeTrue
        $e.enabled | Should -BeTrue
        $e.lastResult | Should -Be 0
        $e.lastResultHex | Should -BeExactly '0x0'
        $e.lastRunUtc | Should -BeExactly '2026-11-20T11:10:00Z'
        $e.nextRunUtc | Should -BeExactly '2026-11-20T12:10:00Z'
        $e.missedRuns | Should -Be 0
    }

    It 'is ok without a next run, and gives the time of the report zone' {
        (Get-Entry (New-Rec (Get-Utc '11:10') $null ([uint32]0))).text | Should -BeExactly 'Task "Exchange Log Report - collect": last run 2026-11-20 11:10, success.'
        $e = Get-Entry (New-Rec (Get-Utc '11:10') (Get-Utc '12:10') ([uint32]0)) -ZoneId 'Romance Standard Time'
        $e.text | Should -BeExactly 'Task "Exchange Log Report - collect": last run 2026-11-20 12:10, success. Next run 2026-11-20 13:10.'
        $e.lastRunUtc | Should -BeExactly '2026-11-20T11:10:00Z'
    }

    It 'says what a result of <Result> (<Hex>) means: <Case>' -ForEach @(
        @{ Result = [uint32]1; Hex = '0x1'; Case = 'Result1'; State = 'Fail'; Text = 'Task "T": the last run failed (2026-11-20 11:10).'; Advice = 'Read the red line in the log file of that day in `logs\`.' }
        @{ Result = [uint32]2; Hex = '0x2'; Case = 'Result2'; State = 'Warn'; Text = 'Task "T": the last run finished with warnings (2026-11-20 11:10).'; Advice = 'Read the yellow lines in the log file of that day in `logs\`.' }
        @{ Result = [uint32]2147942402; Hex = '0x80070002'; Case = 'Code80070002'; State = 'Fail'; Text = 'Task "T" could not start: the file it runs was not found. The folder of the tool was probably moved or renamed.'; Advice = 'Create the task again from the current folder (user guide, chapter 3, step 3).' }
        @{ Result = [uint32]2147943785; Hex = '0x80070569'; Case = 'Code80070569'; State = 'Fail'; Text = 'Task "T" could not start: its account (CONTOSO\svc-elr) is not allowed to run scheduled tasks on this computer. The right Log on as a batch job is missing or removed by a policy.'; Advice = 'Give this right to the account, or ask who manages the policies of this server. A task that runs as SYSTEM does not need it.' }
        @{ Result = [uint32]3221225819; Hex = '0xC000015B'; Case = 'Code80070569'; State = 'Fail'; Text = 'Task "T" could not start: its account (CONTOSO\svc-elr) is not allowed to run scheduled tasks on this computer. The right Log on as a batch job is missing or removed by a policy.'; Advice = 'Give this right to the account, or ask who manages the policies of this server. A task that runs as SYSTEM does not need it.' }
        @{ Result = [uint32]2147943726; Hex = '0x8007052E'; Case = 'Code8007052E'; State = 'Fail'; Text = 'Task "T" could not start: the user name or the password saved in the task is wrong. The password was probably changed.'; Advice = 'Open the task in Task Scheduler and enter the password again.' }
        @{ Result = [uint32]2147500037; Hex = '0x80004005'; Case = 'OtherCode'; State = 'Warn'; Text = 'Task "T": last result 0x80004005 (2026-11-20 11:10). The tool does not know this code.'; Advice = 'Search the code in the Microsoft documentation, and read the history of the task.' }
        @{ Result = [uint32]267014; Hex = '0x41306'; Case = 'OtherCode'; State = 'Warn'; Text = 'Task "T": last result 0x41306 (2026-11-20 11:10). The tool does not know this code.'; Advice = 'Search the code in the Microsoft documentation, and read the history of the task.' }
    ) {
        $e = Get-Entry (New-Rec (Get-Utc '11:10') (Get-Utc '12:10') $Result -Account 'CONTOSO\svc-elr') -Name 'T'
        $e.case | Should -BeExactly $Case
        $e.state | Should -BeExactly $State
        $e.text | Should -BeExactly $Text
        $e.advice | Should -BeExactly $Advice
        $e.lastResultHex | Should -BeExactly $Hex
        $e.lastResult | Should -Be ([long]$Result)
    }

    It 'reads the code of the scheduler as the unsigned number it stands for, whatever the sign it comes in' {
        & $script:Module { ConvertTo-ExlUInt32 -2147024894 } | Should -Be ([uint32]2147942402)
        & $script:Module { ConvertTo-ExlUInt32 -1073741477 } | Should -Be ([uint32]3221225819)
        & $script:Module { ConvertTo-ExlUInt32 2 } | Should -Be ([uint32]2)
        & $script:Module { ConvertTo-ExlUInt32 0 } | Should -Be ([uint32]0)
        & $script:Module { ConvertTo-ExlUInt32 267011 } | Should -Be ([uint32]267011)
    }

    It 'maps the codes of the mapped cases to a sentence by number only: the same entry in every culture (<_>)' -ForEach $script:Cultures {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($_)
        $e = Get-Entry (New-Rec (Get-Utc '06:05') (Get-Utc '12:10') ([uint32]3221225819) -Account 'CONTOSO\svc-elr')
        ($e | ConvertTo-Json -Compress) | Should -BeExactly '{"name":"Exchange Log Report - collect","exists":true,"enabled":true,"lastRunUtc":"2026-11-20T06:05:00Z","nextRunUtc":"2026-11-20T12:10:00Z","lastResult":3221225819,"lastResultHex":"0xC000015B","missedRuns":5,"state":"Fail","advice":"Give this right to the account, or ask who manages the policies of this server. A task that runs as SYSTEM does not need it.","case":"Code80070569","text":"Task \"Exchange Log Report - collect\" could not start: its account (CONTOSO\\svc-elr) is not allowed to run scheduled tasks on this computer. The right Log on as a batch job is missing or removed by a policy."}'
    }

    It 'warns of a disabled task before anything else' {
        $e = Get-Entry (New-Rec (Get-Utc '08:00') (Get-Utc '12:10') ([uint32]2147942402) -Enabled $false)
        $e.case | Should -BeExactly 'Disabled'
        $e.state | Should -BeExactly 'Warn'
        $e.enabled | Should -BeFalse
        $e.text | Should -BeExactly 'Task "Exchange Log Report - collect" is disabled: it will not run.'
        $e.advice | Should -BeExactly 'Enable it in Task Scheduler.'
    }

    It 'counts a missed run from the planned time of the next one, after MissedRunHours (<Last>, every <Every> s, <Hours> h)' -ForEach @(
        @{ Last = '06:00'; Every = 3600; Hours = 3; Case = 'Missed'; Missed = 6; Since = 6 }
        @{ Last = '10:00'; Every = 3600; Hours = 3; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '08:00'; Every = 3600; Hours = 3; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '07:59'; Every = 3600; Hours = 3; Case = 'Missed'; Missed = 4; Since = 4 }
        @{ Last = '06:00'; Every = 3600; Hours = 6; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '07:00'; Every = 86400; Hours = 3; Case = 'Ok'; Missed = 0; Since = 0 }
    ) {
        $e = Get-Entry (New-Rec (Get-Utc $Last) (Get-Utc '13:00') ([uint32]0) -Interval $Every) -MissedHours $Hours
        $e.case | Should -BeExactly $Case
        $e.missedRuns | Should -Be $Missed
        if ($Case -eq 'Missed') {
            $e.state | Should -BeExactly 'Warn'
            $e.text | Should -BeExactly "Task `"Exchange Log Report - collect`" has not run for $Since hours."
            $e.advice | Should -BeExactly 'Open Task Scheduler and read its history.'
        }
    }

    It 'judges a collection that runs every 2, 12 or 24 hours from its own interval (last run <Last>, every <Every> s)' -ForEach @(
        @{ Last = '2026-11-20 06:00'; Every = 7200; Case = 'Missed'; Missed = 3; Since = 6 }
        @{ Last = '2026-11-20 08:00'; Every = 7200; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '2026-11-20 00:00'; Every = 43200; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '2026-11-19 12:00'; Every = 43200; Case = 'Missed'; Missed = 2; Since = 24 }
        @{ Last = '2026-11-19 10:00'; Every = 86400; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '2026-11-19 09:00'; Every = 86400; Case = 'Ok'; Missed = 0; Since = 0 }
        @{ Last = '2026-11-19 08:59'; Every = 86400; Case = 'Missed'; Missed = 1; Since = 27 }
        @{ Last = '2026-11-17 06:00'; Every = 86400; Case = 'Missed'; Missed = 3; Since = 78 }
    ) {
        $last = [datetime]::SpecifyKind([datetime]::ParseExact($Last, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture), [DateTimeKind]::Utc)
        $e = Get-Entry (New-Rec $last (Get-Utc '13:00') ([uint32]0) -Interval $Every)
        $e.case | Should -BeExactly $Case
        $e.missedRuns | Should -Be $Missed
        if ($Case -eq 'Missed') { $e.text | Should -BeExactly "Task `"Exchange Log Report - collect`" has not run for $Since hours." }
    }

    It 'counts the daily task that did not run yesterday, and ignores a task without a schedule' {
        $yesterday = (Get-Utc '07:00').AddDays(-2)
        $e = Get-Entry (New-Rec $yesterday (Get-Utc '13:00') ([uint32]0) -Interval 86400) -Name 'Exchange Log Report - daily report' -CollectionTask $false
        $e.case | Should -BeExactly 'Missed'
        $e.text | Should -BeExactly 'Task "Exchange Log Report - daily report" has not run for 53 hours.'
        (Get-Entry (New-Rec $yesterday (Get-Utc '13:00') ([uint32]0) -Interval $null)).case | Should -BeExactly 'Ok'
    }

    It 'says that a failed start is a failed start even when runs were missed, and a missed run before a mere warning' {
        (Get-Entry (New-Rec (Get-Utc '06:00') (Get-Utc '13:00') ([uint32]2147942402))).case | Should -BeExactly 'Code80070002'
        (Get-Entry (New-Rec (Get-Utc '06:00') (Get-Utc '13:00') ([uint32]1))).case | Should -BeExactly 'Result1'
        (Get-Entry (New-Rec (Get-Utc '06:00') (Get-Utc '13:00') ([uint32]2))).case | Should -BeExactly 'Missed'
        (Get-Entry (New-Rec (Get-Utc '06:00') (Get-Utc '13:00') ([uint32]2147500037))).case | Should -BeExactly 'Missed'
    }

    It 'does not call a running task failed or missed, and says nothing of it' {
        $e = Get-Entry (New-Rec (Get-Utc '03:00') (Get-Utc '13:00') ([uint32]267009))
        $e.case | Should -BeExactly 'Running'
        $e.state | Should -BeExactly 'Ok'
        $e.text | Should -BeNullOrEmpty
        $e.lastResult | Should -Be 267009
    }

    It 'tells a task that never ran, with or without a next run' {
        $e = Get-Entry (New-Rec $null (Get-Utc '13:00') ([uint32]267011))
        $e.case | Should -BeExactly 'NeverRan'
        $e.state | Should -BeExactly 'Unknown'
        $e.text | Should -BeExactly 'Task "Exchange Log Report - collect" has not run yet.'
        $e.advice | Should -BeExactly 'Wait for its next run (2026-11-20 13:00), or start it once by hand.'
        $e.lastRunUtc | Should -BeNullOrEmpty
        $e.lastResult | Should -BeNullOrEmpty
        $e.lastResultHex | Should -BeNullOrEmpty
        $e.missedRuns | Should -Be 0
        $n = Get-Entry (New-Rec $null $null ([uint32]267011))
        $n.case | Should -BeExactly 'NeverRanNoNext'
        $n.advice | Should -BeExactly 'Start it once by hand.'
    }

    It 'warns of a missing task on the collector, informs elsewhere, and says nothing of a missing task of the reports' {
        $collection = Get-Entry $null -Collector $true -CollectionTask $true
        $collection.case | Should -BeExactly 'NotFoundCollector'
        $collection.state | Should -BeExactly 'Warn'
        $collection.exists | Should -BeFalse
        $collection.text | Should -BeExactly 'Task "Exchange Log Report - collect" does not exist on this computer. Nothing collects the logs by itself.'
        $collection.advice | Should -BeExactly 'Create it: user guide, chapter 3, step 3.'
        $elsewhere = Get-Entry (New-Rec $null $null $null -Found $false) -Collector $false -CollectionTask $true
        $elsewhere.case | Should -BeExactly 'NotFoundElsewhere'
        $elsewhere.state | Should -BeExactly 'Unknown'
        $elsewhere.text | Should -BeExactly 'No task "Exchange Log Report - collect" on this computer. This is normal if the collection runs on another computer.'
        $elsewhere.advice | Should -BeNullOrEmpty
        $optional = Get-Entry $null -Collector $true -CollectionTask $false -Name 'Exchange Log Report - daily report'
        $optional.case | Should -BeExactly 'NotFoundOptional'
        $optional.state | Should -BeExactly 'Unknown'
        $optional.text | Should -BeNullOrEmpty
        $null -eq $optional.text | Should -BeTrue
        $null -eq $optional.advice | Should -BeTrue
    }

    It 'does not judge a task that this account cannot read' {
        $e = Get-Entry (New-Rec $null $null $null -Found $false -Readable $false) -Collector $true
        $e.case | Should -BeExactly 'Unreadable'
        $e.state | Should -BeExactly 'Unknown'
        $e.text | Should -BeNullOrEmpty
        $e.exists | Should -BeFalse
    }

    It 'neutralises control characters of a name, and never leaves a placeholder' {
        $e = Get-Entry (New-Rec (Get-Utc '11:10') (Get-Utc '12:10') ([uint32]0)) -Name "Exchange`e[31m collect`r`nforged"
        $e.name | Should -BeExactly 'Exchange?[31m collect??forged'
        $e.text | Should -Not -Match "[\x00-\x1F]"
        foreach ($case in & $script:Module { $script:TaskCases.Keys }) { & $script:Module { param($c) $script:TaskCases[$c].Text } $case | Should -Not -Match '\{(?!task\}|collection\}|time\}|next\}|h\}|account\}|hex\})' }
    }
}

Describe 'Scheduled tasks of the configuration' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Settings = Import-ExlConfiguration -Path (New-HealthConfig 'tasks') -Root $script:Root
        function Get-Record([string]$Name, [bool]$Found = $true, $Last = $null, $Result = [uint32]0) {
            [pscustomobject]@{ Name = $Name; Found = $Found; Readable = $true; Enabled = $true; LastRunUtc = $Last; NextRunUtc = $null; LastResult = $Result; Account = 'SYSTEM'; IntervalSeconds = 3600 }
        }
    }

    It 'checks the three documented tasks by default, the collection task is the one that is a warning when it is missing' {
        $script:Settings.Health.Tasks.Check | Should -BeTrue
        $script:Settings.Health.Tasks.MissedRunHours | Should -Be 3
        @($script:Settings.Health.Tasks.Names) | Should -Be @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report')
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Found = $false; Readable = $true; Enabled = $false; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $null } } }
        $collector = @(& $script:Module { param($s, $now) Get-ExlTaskHealth -Settings $s -Collector $true -NowUtc $now } $script:Settings $script:Now)
        @($collector | ForEach-Object case) | Should -Be @('NotFoundCollector', 'NotFoundOptional', 'NotFoundOptional')
        $other = @(& $script:Module { param($s, $now) Get-ExlTaskHealth -Settings $s -Collector $false -NowUtc $now } $script:Settings $script:Now)
        @($other | ForEach-Object case) | Should -Be @('NotFoundElsewhere', 'NotFoundElsewhere', 'NotFoundElsewhere')
    }

    It 'judges that something collects the logs from the first task that says collect, and says of another such name only that it is not created' {
        $s = Import-ExlConfiguration -Path (New-HealthConfig 'two-collect' -Health "    Health = @{`r`n        Tasks = @{ Names = @('ELR collect', 'ELR collect again', 'ELR monthly') }`r`n    }") -Root $script:Root
        $now = $script:Now
        $global:ExlFirstFound = $true
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Found = ($global:ExlFirstFound -and $n -eq 'ELR collect'); Readable = $true; Enabled = $true; LastRunUtc = [datetime]::UtcNow.AddMinutes(-20); NextRunUtc = $null; LastResult = [uint32]0; Account = 'SYSTEM'; IntervalSeconds = 3600 } } }
        $entries = @(& $script:Module { param($s, $now) Get-ExlTaskHealth -Settings $s -Collector $true -NowUtc $now } $s ([datetime]::UtcNow))
        @($entries | ForEach-Object case) | Should -Be @('OkNoNext', 'NotFoundAnother', 'NotFoundOptional')
        $entries[1].text | Should -BeExactly 'Task "ELR collect again" is not created: "ELR collect" is the collection task, and there is one.'
        $entries[1].text | Should -Not -Match 'Nothing collects'
        $entries[1].state | Should -Be 'Unknown'
        $global:ExlFirstFound = $false
        $missing = @(& $script:Module { param($s, $now) Get-ExlTaskHealth -Settings $s -Collector $true -NowUtc $now } $s ([datetime]::UtcNow))
        @($missing | ForEach-Object case) | Should -Be @('NotFoundCollector', 'NotFoundAnother', 'NotFoundOptional')
        $missing[0].text | Should -Match 'Nothing collects the logs by itself\.'
        Remove-Variable ExlFirstFound -Scope Global
    }

    It 'asks for each name once whatever its letter case, and finds the task of the first name when none says collect' {
        $s = Import-ExlConfiguration -Path (New-HealthConfig 'names' -Health "    Health = @{`r`n        Tasks = @{ Names = @('ELR hourly', 'elr HOURLY', 'ELR monthly') }`r`n    }") -Root $script:Root
        $script:Asked = $null
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { $global:ExlAsked = @($Name); foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Found = $false; Readable = $true; Enabled = $false; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $null } } }
        $entries = @(& $script:Module { param($s, $now) Get-ExlTaskHealth -Settings $s -Collector $true -NowUtc $now } $s $script:Now)
        @($global:ExlAsked) | Should -Be @('ELR hourly', 'ELR monthly')
        @($entries | ForEach-Object case) | Should -Be @('NotFoundCollector', 'NotFoundOptional')
        Remove-Variable ExlAsked -Scope Global
    }

    It 'matches the record of a name whatever the case of the name the scheduler gives back' {
        $s = Import-ExlConfiguration -Path (New-HealthConfig 'case' -Health "    Health = @{`r`n        Tasks = @{ Names = @('Exchange Log Report - COLLECT') }`r`n    }") -Root $script:Root
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { [pscustomobject]@{ Name = 'Exchange Log Report - COLLECT'; Found = $true; Readable = $true; Enabled = $true; LastRunUtc = $null; NextRunUtc = $null; LastResult = [uint32]0; Account = 'SYSTEM'; IntervalSeconds = 3600 } }
        $entries = @(& $script:Module { param($s, $now) Get-ExlTaskHealth -Settings $s -Collector $true -NowUtc $now } $s $script:Now)
        $entries.Count | Should -Be 1
        $entries[0].exists | Should -BeTrue
    }

    It 'reads a configuration in any letter case and keeps the defaults of the rest' {
        $s = Import-ExlConfiguration -Path (New-HealthConfig 'mixed' -Health "    Health = @{`r`n        Tasks = @{ Check = `$false; MissedRunHours = 12 }`r`n    }") -Root $script:Root
        $s.Health.Tasks.Check | Should -BeFalse
        $s.Health.Tasks.MissedRunHours | Should -Be 12
        @($s.Health.Tasks.Names).Count | Should -Be 3
    }
}

Describe 'Scheduled tasks of this computer' {
    BeforeEach { Set-FrenchCulture }

    It 'reports a task that does not exist as not found, and a name that has a folder the same way' {
        $names = @("ExlTest-missing-$([guid]::NewGuid().ToString('N'))", "\ExlTest-no-folder-$([guid]::NewGuid().ToString('N'))\task")
        $records = @(& $script:Module { param($n) Read-ExlScheduledTask -Name $n } $names)
        $records.Count | Should -Be 2
        foreach ($r in $records) { $r.Found | Should -BeFalse; $r.Readable | Should -BeTrue }
        $records[0].Name | Should -BeExactly $names[0]
    }

    It 'reads a task registered here: found in any letter case, enabled, never run, with its planned interval' {
        $name = "ExlTest-$([guid]::NewGuid().ToString('N'))"
        $registered = $false
        try {
            $action = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument '/c exit 0'
            $trigger = New-ScheduledTaskTrigger -Once -At ([datetime]::Now.AddDays(1)) -RepetitionInterval ([TimeSpan]::FromHours(1))
            [void](Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -ErrorAction Stop)
            $registered = $true
        }
        catch { Set-ItResult -Skipped -Because "a task cannot be registered here: $($_.Exception.GetType().Name)"; return }
        try {
            $r = @(& $script:Module { param($n) Read-ExlScheduledTask -Name $n } $name.ToUpperInvariant())[0]
            $r.Found | Should -BeTrue
            $r.Readable | Should -BeTrue
            $r.Enabled | Should -BeTrue
            $r.LastRunUtc | Should -BeNullOrEmpty
            $r.IntervalSeconds | Should -Be 3600
            $r.Account | Should -Not -BeNullOrEmpty
            $r.NextRunUtc.Kind | Should -Be ([DateTimeKind]::Utc)
            $e = Get-Entry $r -Name $name
            $e.case | Should -BeExactly 'NeverRan'
            $e.exists | Should -BeTrue
        }
        finally { if ($registered) { Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue } }
    }

    It 'reads the shortest interval of the triggers of a definition' {
        $trigger = { param($type, $repeat, $days, $weeks, $enabled = $true) [pscustomobject]@{ Enabled = $enabled; Type = $type; Repetition = [pscustomobject]@{ Interval = $repeat }; DaysInterval = $days; WeeksInterval = $weeks } }
        $interval = { param($triggers) & $script:Module { param($t) Get-ExlTriggerInterval ([pscustomobject]@{ Triggers = $t }) } $triggers }
        & $interval @(& $trigger 1 'PT1H' 0 0) | Should -Be 3600
        & $interval @(& $trigger 2 '' 1 0) | Should -Be 86400
        & $interval @(& $trigger 2 'PT30M' 1 0) | Should -Be 1800
        & $interval @(& $trigger 3 '' 0 2) | Should -Be (14 * 86400)
        & $interval @(& $trigger 4 '' 0 0) | Should -Be (31 * 86400)
        & $interval @(& $trigger 2 '' 1 0), (& $trigger 1 'PT1H' 0 0) | Should -Be 3600
        & $interval @(& $trigger 1 'PT1H' 0 0 $false) | Should -BeNullOrEmpty
        & $interval @(& $trigger 8 '' 0 0) | Should -BeNullOrEmpty
        & $interval @(& $trigger 1 'not a duration' 0 0) | Should -BeNullOrEmpty
        & $script:Module { Get-ExlTriggerInterval $null } | Should -BeNullOrEmpty
    }
}

Describe 'Discover: age of the directory' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        function New-DiscoverSettings([string]$Name, $When = $null, [int]$MaxAge = 30) {
            $dir = Join-Path $TestDrive $Name
            [void][IO.Directory]::CreateDirectory((Join-Path $dir 'discovery'))
            [pscustomobject]@{
                PathsFile = Join-Path $dir 'ExchangeLogReport.paths.psd1'
                Discovery = $(if ($When) { [pscustomobject]@{ When = $When } })
                Collection = [pscustomobject]@{ DiscoverMaxAgeDays = $MaxAge }
            }
        }
        function Add-Snapshot($Settings, [string]$Stamp, [string]$Name = 'ExchangeLogReport.directory.{0}.json') {
            [IO.File]::WriteAllText((Join-Path (Join-Path (Split-Path $Settings.PathsFile -Parent) 'discovery') ($Name -f $Stamp)), '{}')
        }
        function Get-Discover($Settings, $Store = $null) { & $script:Module { param($s, $st, $now) Get-ExlDiscoverHealth -Settings $s -Store $st -NowUtc $now } $Settings $Store $script:Now }
    }

    It 'says that no directory was recorded when Discover never ran' {
        $d = Get-Discover (New-DiscoverSettings 'none')
        $d.lastUtc | Should -BeNullOrEmpty
        $d.ageDays | Should -BeNullOrEmpty
        $d.stale | Should -BeFalse
        @($d.unknown).Count | Should -Be 0
        @($d.messages).Count | Should -Be 1
        $d.messages[0].case | Should -BeExactly 'NoDirectory'
        $d.messages[0].text | Should -BeExactly 'Discover has not recorded the connectors, transport rules and Edge servers yet. Rejections show the identifier of the rule, and "Sent to Edge" is never shown. Run `.\Run-Collector.cmd -Mode Discover` once with this version.'
    }

    It 'still says it when only the paths file of an earlier version exists, and gives its date' {
        $d = Get-Discover (New-DiscoverSettings 'paths' '2026-11-10T08:00:00.0000000+00:00')
        $d.lastUtc | Should -BeExactly '2026-11-10T08:00:00Z'
        $d.ageDays | Should -Be 10
        $d.messages[0].case | Should -BeExactly 'NoDirectory'
    }

    It 'is silent for a snapshot that is recent, and for one exactly at the limit' {
        $s = New-DiscoverSettings 'recent' '2026-10-01T00:00:00Z'
        Add-Snapshot $s '20261120T080000Z'
        $d = Get-Discover $s
        $d.lastUtc | Should -BeExactly '2026-11-20T08:00:00Z'
        $d.ageDays | Should -Be 0
        $d.stale | Should -BeFalse
        @($d.messages).Count | Should -Be 0
        $edge = New-DiscoverSettings 'limit'
        Add-Snapshot $edge '20261021T120000Z'
        $e = Get-Discover $edge
        $e.ageDays | Should -Be 30
        $e.stale | Should -BeFalse
        @($e.messages).Count | Should -Be 0
    }

    It 'warns of a snapshot older than Collection.DiscoverMaxAgeDays, and reads the file name in any letter case' {
        $s = New-DiscoverSettings 'old'
        Add-Snapshot $s '20261001T100000Z' 'EXCHANGELOGREPORT.DIRECTORY.{0}.JSON'
        Add-Snapshot $s '20260915T100000Z'
        $d = Get-Discover $s
        $d.ageDays | Should -Be 50
        $d.stale | Should -BeTrue
        $d.messages[0].case | Should -BeExactly 'Older'
        $d.messages[0].text | Should -BeExactly 'The last Discover is 50 days old (2026-10-01). Names of connectors and transport rules may have changed since. Run `.\Run-Collector.cmd -Mode Discover` again.'
        $limit = New-DiscoverSettings 'old-limit' -MaxAge 60
        Add-Snapshot $limit '20261001T100000Z'
        (Get-Discover $limit).stale | Should -BeFalse
    }

    It 'ignores files that are not snapshots, and uses the date the database imported' {
        $s = New-DiscoverSettings 'noise'
        foreach ($name in 'notes.txt', 'ExchangeLogReport.directory.old.json', 'ExchangeLogReport.directory.99999999T999999Z.json') { Add-Snapshot $s 'x' ($name.Replace('{', '{{')) }
        $store = [pscustomobject]@{}
        $imported = [string][DateTimeOffset]::new($script:Now).ToUnixTimeMilliseconds()
        $store | Add-Member -MemberType ScriptMethod -Name Query -Value { param($sql, $p) [pscustomobject]@{ Rows = @(, @($imported)) } }.GetNewClosure()
        $d = Get-Discover $s $store
        $d.lastUtc | Should -BeExactly '2026-11-20T12:00:00Z'
        @($d.messages).Count | Should -Be 0
        $broken = [pscustomobject]@{}
        $broken | Add-Member -MemberType ScriptMethod -Name Query -Value { param($sql, $p) throw 'no such table' }
        (Get-Discover $s $broken).messages[0].case | Should -BeExactly 'NoDirectory'
    }
}

Describe 'Health of the computer for a run' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Settings = Import-ExlConfiguration -Path (New-HealthConfig 'host') -Root $script:Root
    }

    It 'builds the JSON of ext.health with the keys of the contract' {
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Found = $true; Readable = $true; Enabled = $true; LastRunUtc = [datetime]::UtcNow.AddMinutes(-20); NextRunUtc = [datetime]::UtcNow.AddMinutes(40); LastResult = [uint32]0; Account = 'SYSTEM'; IntervalSeconds = 3600 } } }
        $h = & $script:Module { param($s) Get-ExlHostHealth -Settings $s -Collecting } $script:Settings
        $h.Collector | Should -BeTrue
        $json = $h.Json | ConvertFrom-Json
        $json.checkedOn | Should -BeExactly ([Environment]::MachineName)
        $h.Json | Should -Match '"checkedUtc":"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z"'
        @($json.tasks).Count | Should -Be 3
        foreach ($t in $json.tasks) {
            foreach ($key in 'name', 'exists', 'enabled', 'lastRunUtc', 'nextRunUtc', 'lastResult', 'lastResultHex', 'missedRuns', 'state', 'advice') { $t.PSObject.Properties.Name | Should -Contain $key }
            $t.state | Should -BeExactly 'Ok'
        }
        foreach ($key in 'lastUtc', 'ageDays', 'stale', 'unknown') { $json.discover.PSObject.Properties.Name | Should -Contain $key }
        $json.discover.unknown | Should -BeNullOrEmpty
    }

    It 'leaves the tasks out when Health.Tasks.Check is false, and never fails when the scheduler does' {
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Found = $true; Readable = $true; Enabled = $true; LastRunUtc = [datetime]::UtcNow.AddMinutes(-20); NextRunUtc = [datetime]::UtcNow.AddMinutes(40); LastResult = [uint32]0; Account = 'SYSTEM'; IntervalSeconds = 3600 } } }
        $off = Import-ExlConfiguration -Path (New-HealthConfig 'off' -Health "    Health = @{`r`n        Tasks = @{ Check = `$false }`r`n    }") -Root $script:Root
        $h = & $script:Module { param($s) Get-ExlHostHealth -Settings $s -Collecting } $off
        @(($h.Json | ConvertFrom-Json).tasks).Count | Should -Be 0
        Should -Invoke -ModuleName ExchangeLogReport Read-ExlScheduledTask -Times 0 -Exactly
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { throw 'the scheduler is gone' }
        Mock -ModuleName ExchangeLogReport Write-ExlLog { }
        & $script:Module { param($s) Get-ExlHostHealth -Settings $s -Collecting } $script:Settings | Should -BeNullOrEmpty
        Should -Invoke -ModuleName ExchangeLogReport Write-ExlLog -ParameterFilter { $Level -eq 'WARN' -and $Message -match 'could not be read' } -Times 1 -Exactly
    }

    It 'knows the collector from the runs of the database: a collection run on this computer, any letter case' {
        $store = [pscustomobject]@{}
        $store | Add-Member -MemberType ScriptMethod -Name Query -Value { param($sql, $p) $global:ExlHost = [string]$p['h']; [pscustomobject]@{ Rows = @(, @(1)) } }
        (& $script:Module { param($st) Test-ExlCollectorHost -Store $st } $store) | Should -BeTrue
        $global:ExlHost | Should -BeExactly ([Environment]::MachineName)
        $none = [pscustomobject]@{}
        $none | Add-Member -MemberType ScriptMethod -Name Query -Value { param($sql, $p) [pscustomobject]@{ Rows = @() } }
        (& $script:Module { param($st) Test-ExlCollectorHost -Store $st } $none) | Should -BeFalse
        $sql = ''
        $capture = [pscustomobject]@{}
        $capture | Add-Member -MemberType ScriptMethod -Name Query -Value { param($q, $p) $global:ExlSql = $q; [pscustomobject]@{ Rows = @() } }
        [void](& $script:Module { param($st) Test-ExlCollectorHost -Store $st } $capture)
        $global:ExlSql | Should -Match "(?i)host = @h COLLATE NOCASE"
        Remove-Variable ExlHost, ExlSql -Scope Global -ErrorAction SilentlyContinue
    }
}

Describe 'Lines of the health' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Health = [pscustomobject]@{
            Tasks    = @(
                [pscustomobject]@{ state = 'Ok'; text = 'Task "a": last run 2026-11-20 11:10, success.'; advice = $null }
                [pscustomobject]@{ state = 'Fail'; text = 'Task "b" could not start.'; advice = 'Create the task again.' }
                [pscustomobject]@{ state = 'Unknown'; text = 'No task "c" on this computer.'; advice = $null }
                [pscustomobject]@{ state = 'Unknown'; text = $null; advice = $null }
            )
            Discover = [pscustomobject]@{ messages = @([pscustomobject]@{ case = 'NoDirectory'; text = 'Discover has not recorded.' }) }
        }
    }

    It 'shows every line in a status, a warning for a problem and what to do under it' {
        $script:Items = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
        Mock -ModuleName ExchangeLogReport Write-ExlDetail { $global:ExlItems.Add("detail|$Text") }
        $global:ExlItems = $script:Items
        & $script:Module { param($h) Write-ExlHostHealth -Health $h } $script:Health
        $script:Items | Should -Be @('Ok|Task "a": last run 2026-11-20 11:10, success.', 'Warn|Task "b" could not start.', 'detail|Create the task again.', 'Info|No task "c" on this computer.', 'Warn|Discover has not recorded.')
        Remove-Variable ExlItems -Scope Global
    }

    It 'shows only the problems on the screen of a collection and writes every line to the log file' {
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
        Mock -ModuleName ExchangeLogReport Write-ExlDetail { $global:ExlItems.Add("detail|$Text") }
        Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlItems.Add("log-$Level|$Message") }
        & $script:Module { param($h) Write-ExlHostHealth -Health $h -OnlyProblems } $script:Health
        @($global:ExlItems) | Should -Be @('log-INFO|Task "a": last run 2026-11-20 11:10, success.', 'Warn|Task "b" could not start.', 'detail|Create the task again.', 'log-INFO|No task "c" on this computer.', 'Warn|Discover has not recorded.')
        Remove-Variable ExlItems -Scope Global
    }

    It 'writes the log file only for a report, a problem as a warning with what to do on the same line' {
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("screen|$Text") }
        Mock -ModuleName ExchangeLogReport Write-ExlDetail { $global:ExlItems.Add("screen|$Text") }
        Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlItems.Add("log-$Level|$Message") }
        & $script:Module { param($h) Write-ExlHostHealth -Health $h -LogOnly } $script:Health
        @($global:ExlItems) | Should -Be @('log-INFO|Task "a": last run 2026-11-20 11:10, success.', 'log-WARN|Task "b" could not start. Create the task again.', 'log-INFO|No task "c" on this computer.', 'log-WARN|Discover has not recorded.')
        & $script:Module { Write-ExlHostHealth -Health $null -LogOnly }
        Remove-Variable ExlItems -Scope Global
    }
}

Describe 'Free space of the volume of the database' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Space = { param([string]$Action, [long]$Free, [long]$Floor = 1GB, [bool]$Known = $true) [pscustomobject]@{ Action = $Action; FloorBytes = $Floor; FreeBytes = $Free; Volume = 'D:\'; Known = $Known; Low = ($Known -and $Floor -gt 0 -and $Free -lt $Floor) } }
        function Test-Space([string]$Action, [long]$Free, [long]$Floor = 1GB, [bool]$Known = $true) {
            $global:ExlSpace = & $script:Space $Action $Free $Floor $Known
            Mock -ModuleName ExchangeLogReport Get-ExlFreeSpace { $global:ExlSpace }
            $global:ExlItems = [Collections.Generic.List[string]]::new()
            Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
            Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlItems.Add("log-$Level|$Message") }
            $settings = [pscustomobject]@{ Storage = [pscustomobject]@{ DatabasePath = 'D:\data\x.sqlite' } }
            $thrown = $null
            try { [void](& $script:Module { param($s) Test-ExlFreeSpace -Settings $s } $settings) } catch { $thrown = $_.Exception.Message }
            [pscustomobject]@{ Thrown = $thrown; Items = @($global:ExlItems) }
        }
    }
    AfterAll { Remove-Variable ExlSpace, ExlItems -Scope Global -ErrorAction SilentlyContinue }

    It 'warns and goes on below the floor with the default action' {
        $r = Test-Space 'Warn' 500MB
        $r.Thrown | Should -BeNullOrEmpty
        $r.Items.Count | Should -Be 1
        $r.Items[0] | Should -Match '^Warn\|The volume of the database \(D:\\\) has 500\.0 MB free, below Storage\.MinFreeSpaceMB \(1\.00 GB\)\. A full volume stops the collection\. Free some space on it, move the data folder to a larger volume that Exchange and the system do not use, or lower Storage\.RetentionDays\.$'
    }

    It 'stops before anything is read below the floor with the action Stop, in any letter case' {
        foreach ($action in 'Stop', 'stop', 'STOP') {
            $r = Test-Space $action 500MB
            $r.Thrown | Should -Match '^The volume of the database \(D:\\\) has 500\.0 MB free, below Storage\.MinFreeSpaceMB \(1\.00 GB\)\. Storage\.FreeSpaceAction is Stop: the collection did not start and nothing was changed\. Free some space'
            @($r.Items | Where-Object { $_ -like 'Warn|*' }).Count | Should -Be 0
        }
    }

    It 'says nothing on the screen above the floor, at the floor, and with the action Off or a floor of 0' {
        foreach ($case in @(@('Warn', 2GB, 1GB), @('Stop', 2GB, 1GB), @('Stop', 1GB, 1GB), @('Off', 1MB, 1GB), @('off', 1MB, 1GB), @('Stop', 1MB, 0))) {
            $r = Test-Space $case[0] $case[1] $case[2]
            $r.Thrown | Should -BeNullOrEmpty -Because ($case -join ' ')
            @($r.Items | Where-Object { $_ -like 'Warn|*' }).Count | Should -Be 0
        }
        (Test-Space 'Warn' 2GB).Items[0] | Should -Match '^log-INFO\|Free space on D:\\: 2\.00 GB \(Storage\.MinFreeSpaceMB 1\.00 GB\)\.$'
    }

    It 'does not check a volume that cannot be measured, even with the action Stop' {
        $r = Test-Space 'Stop' -1 1GB $false
        $r.Thrown | Should -BeNullOrEmpty
        $r.Items | Should -Be @('log-DEBUG|Free space: the volume of the database cannot be measured (a network path?): not checked.')
    }

    It 'measures the volume of the database, and does not measure a network path' {
        $settings = [pscustomobject]@{ Storage = [pscustomobject]@{ FreeSpaceAction = 'Warn'; MinFreeSpaceMB = 1; DatabasePath = (Join-Path $TestDrive 'data\x.sqlite') } }
        $s = & $script:Module { param($s) Get-ExlFreeSpace -Settings $s } $settings
        $s.Known | Should -BeTrue
        $s.FreeBytes | Should -BeGreaterThan 0
        $s.FloorBytes | Should -Be 1MB
        $s.Low | Should -BeFalse
        $s.Volume | Should -Be ([IO.Path]::GetPathRoot($TestDrive))
        $settings.Storage.MinFreeSpaceMB = 104857600
        (& $script:Module { param($s) Get-ExlFreeSpace -Settings $s } $settings).Low | Should -BeTrue
        $settings.Storage.DatabasePath = '\\nohost.invalid\share\data\x.sqlite'
        $unc = & $script:Module { param($s) Get-ExlFreeSpace -Settings $s } $settings
        $unc.Known | Should -BeFalse
        $unc.Low | Should -BeFalse
    }

    It 'reads the action in any letter case from the configuration' {
        $s = Import-ExlConfiguration -Path (New-HealthConfig 'space' -Replace @{ "FreeSpaceAction     = 'Warn'" = "FreeSpaceAction     = 'sTOp'" }) -Root $script:Root
        $s.Storage.FreeSpaceAction | Should -BeExactly 'Stop'
        (Import-ExlConfiguration -Path (New-HealthConfig 'space-default') -Root $script:Root).Storage.FreeSpaceAction | Should -BeExactly 'Warn'
    }
}

Describe 'The health in the entry script' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:Missing = "Exchange Log Report - collect $([guid]::NewGuid().ToString('N').Substring(0, 8))"
        $script:HealthBlock = "    Health = @{`r`n        Tasks = @{ Names = @('$script:Missing') }`r`n    }"
        $script:Cfg = New-HealthConfig 'entry' -Health $script:HealthBlock
        $script:First = Invoke-Entry @('-Mode', 'Collect') $script:Cfg
    }

    It 'warns of the missing task of a collection on the screen and in the log file, and a clean collection still ends with exit code 0' {
        $script:First.Exit | Should -Be 0 -Because $script:First.Output
        $script:First.Output | Should -Match "Task `"$([regex]::Escape($script:Missing))`" does not exist on this computer\. Nothing collects the logs by itself\."
        $script:First.Output | Should -Match 'Create it: user guide, chapter 3, step 3\.'
        $script:First.Output | Should -Match 'Discover has not recorded the connectors'
        $script:First.Output | Should -Match 'Collection complete'
        $script:First.Output | Should -Not -Match 'finished with warnings'
        (Get-LogText $script:Cfg) | Should -Match "\[WARN \] Task `"$([regex]::Escape($script:Missing))`" does not exist"
    }

    It 'adds the lines to -Mode Status: the tasks, Discover and the free space, with exit code 0' {
        $r = Invoke-Entry @('-Mode', 'Status') $script:Cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Scheduled tasks \(read on '
        $r.Output | Should -Match "Task `"$([regex]::Escape($script:Missing))`" does not exist"
        $r.Output | Should -Match 'Discover has not recorded'
        $r.Output | Should -Match 'Free space on .*: .* \(Storage\.MinFreeSpaceMB 1\.00 GB, Storage\.FreeSpaceAction Warn\)'
    }

    It 'leaves the tasks out of -Mode Status when Health.Tasks.Check is false' {
        $cfg = New-HealthConfig 'entry-off' -Health "    Health = @{`r`n        Tasks = @{ Check = `$false }`r`n    }"
        (Invoke-Entry @('-Mode', 'Collect') $cfg).Exit | Should -Be 0
        $r = Invoke-Entry @('-Mode', 'Status') $cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Not -Match 'Scheduled tasks'
        $r.Output | Should -Not -Match 'does not exist on this computer'
        $r.Output | Should -Match 'Free space on'
    }

    It 'writes the health of a report to the log file only, and the report is made with exit code 0' {
        $r = Invoke-Entry @('-Range', 'Last24Hours', '-NoCollect') $script:Cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Report ready'
        $r.Output | Should -Not -Match 'does not exist on this computer'
        (Get-LogText $script:Cfg) | Should -Match "\[WARN \] Task `"$([regex]::Escape($script:Missing))`" does not exist"
    }

    It 'stops a collection below the floor with Storage.FreeSpaceAction = Stop: exit code 1, a clear message, nothing created' {
        $cfg = New-HealthConfig 'entry-stop' -Replace @{ "FreeSpaceAction     = 'Warn'" = "FreeSpaceAction     = 'stop'"; 'MinFreeSpaceMB      = 1024' = 'MinFreeSpaceMB      = 104857600' }
        $r = Invoke-Entry @('-Mode', 'Collect') $cfg
        $r.Exit | Should -Be 1
        $r.Output | Should -Match 'ERROR: The volume of the database \(.*\) has .* free, below Storage\.MinFreeSpaceMB \(102400\.00 GB\)\. Storage\.FreeSpaceAction is Stop: the collection did not start and nothing was changed\.'
        $r.Output | Should -Not -Match 'Reading the new log lines'
        Test-Path -LiteralPath (Join-Path $TestDrive 'entry-stop\data') | Should -BeFalse
    }

    It 'only warns below the floor with the default action, and the exit code stays 0' {
        $cfg = New-HealthConfig 'entry-warn' -Replace @{ 'MinFreeSpaceMB      = 1024' = 'MinFreeSpaceMB      = 104857600' }
        $r = Invoke-Entry @('-Mode', 'Collect') $cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'below Storage\.MinFreeSpaceMB \(102400\.00 GB\)\. A full volume stops the collection'
        $r.Output | Should -Match 'Collection complete'
        $off = New-HealthConfig 'entry-off-space' -Replace @{ "FreeSpaceAction     = 'Warn'" = "FreeSpaceAction     = 'OFF'"; 'MinFreeSpaceMB      = 1024' = 'MinFreeSpaceMB      = 104857600' }
        $q = Invoke-Entry @('-Mode', 'Collect') $off
        $q.Exit | Should -Be 0
        $q.Output | Should -Not -Match 'Storage\.MinFreeSpaceMB'
    }

    It 'does not look at the free space for a report that collects nothing' {
        $cfg = New-HealthConfig 'entry-report-stop' -Replace @{ 'MinFreeSpaceMB      = 1024' = 'MinFreeSpaceMB      = 104857600' }
        (Invoke-Entry @('-Mode', 'Collect') $cfg).Exit | Should -Be 0
        [IO.File]::WriteAllText($cfg, [IO.File]::ReadAllText($cfg).Replace("FreeSpaceAction     = 'Warn'", "FreeSpaceAction     = 'Stop'"), [Text.UTF8Encoding]::new($true))
        $r = Invoke-Entry @('-Range', 'Last24Hours', '-NoCollect') $cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Report ready'
        $r.Output | Should -Not -Match 'Storage\.FreeSpaceAction is Stop'
        (Invoke-Entry @('-Mode', 'Collect') $cfg).Exit | Should -Be 1
    }
}

Describe 'Health in the header of the report' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:HeaderCfg = New-HealthConfig 'header'
        $script:HeaderSettings = Import-ExlConfiguration -Path $script:HeaderCfg -Root $script:Root
        $script:Store = Open-ExlStore -Settings $script:HeaderSettings
        $script:Period = Resolve-ExlPeriod -Range Last24Hours -Zone $script:HeaderSettings.Zone
        function New-Report($Health) {
            & $script:Module { param($st, $s, $p, $h) New-ExlReport -Store $st -Settings $s -Period $p -ReportType Usage -Health $h 6>$null } $script:Store $script:HeaderSettings $script:Period $Health
        }
        $script:Parse = [ExchangeLogReport.ReportBuilder].GetMethod('ParseHostHealth', [Reflection.BindingFlags]'NonPublic,Static')
    }
    AfterAll { $script:Store.Dispose() }

    It 'carries the health of the host to ext.health, as the host built it' {
        $json = '{"checkedUtc":"2026-11-20T12:00:00Z","checkedOn":"EXCH01","tasks":[{"name":"Exchange Log Report - collect","exists":true,"enabled":true,"lastRunUtc":"2026-11-20T11:10:00Z","nextRunUtc":null,"lastResult":0,"lastResultHex":"0x0","missedRuns":0,"state":"Ok","advice":null}],"discover":{"lastUtc":null,"ageDays":null,"stale":false,"unknown":[]}}'
        $report = New-Report ([pscustomobject]@{ Json = $json })
        $health = $report.Ext['health']
        $health['checkedOn'] | Should -BeExactly 'EXCH01'
        @($health['tasks']).Count | Should -Be 1
        $health['tasks'][0]['name'] | Should -BeExactly 'Exchange Log Report - collect'
        $health['tasks'][0]['lastResult'] | Should -Be 0
        $health['tasks'][0]['advice'] | Should -BeNullOrEmpty
        $health['tasks'][0]['missedRuns'] | Should -BeOfType [long]
        $health['discover']['stale'] | Should -BeFalse
        @($report.Warnings | Where-Object { $_ -match 'health part' }).Count | Should -Be 0
    }

    It 'leaves ext.health out when the host gave nothing, and leaks nothing from the report before' {
        $report = New-Report ([pscustomobject]@{ Json = '{"checkedOn":"EXCH01","tasks":[],"discover":{}}' })
        $report.Ext['health']['checkedOn'] | Should -BeExactly 'EXCH01'
        $next = New-Report $null
        $next.Ext.ContainsKey('health') | Should -BeFalse
        @($next.Warnings).Count | Should -Be 0
    }

    It 'degrades to not available with one warning on the screen and in the log when the data is unusable' -ForEach @(
        @{ Name = 'text that is not JSON'; Json = 'not json' }
        @{ Name = 'an array'; Json = '[1,2]' }
        @{ Name = 'data nested too deeply'; Json = ('{"a":' * 12) + '1' + ('}' * 12) }
        @{ Name = 'data larger than 256 KB'; Json = '{"text":"' + ('x' * 270000) + '"}' }
    ) {
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
        $report = New-Report ([pscustomobject]@{ Json = $Json })
        $report.Ext['health']['available'] | Should -BeFalse -Because $Name
        $report.Ext['health']['reason'] | Should -Not -BeNullOrEmpty
        @($report.Warnings | Where-Object { $_ -match '^The health part of the report is not available' }).Count | Should -Be 1
        @($global:ExlItems | Where-Object { $_ -match '^Warn\|The health part of the report is not available' }).Count | Should -Be 1
        Should -Invoke -ModuleName ExchangeLogReport Write-ExlItem -ParameterFilter { $Status -eq 'Warn' -and $Text -match 'health part' } -Times 1 -Exactly
        Remove-Variable ExlItems -Scope Global
    }

    It 'rebuilds the data as plain bounded objects: control characters, long text and many items' {
        $evil = "Task `e[31mred`r`nline $([char]0x2028) $([char]0x85)<b>x</b>"
        $items = (1..300 | ForEach-Object { '"u' + $_ + '"' }) -join ','
        $text = '{"tasks":[{"name":' + (ConvertTo-Json $evil) + ',"text":"' + ('y' * 5000) + '","n":12345678901234,"f":1.5,"b":true,"z":null}],"discover":{"unknown":[' + $items + ']}}'
        $map = $script:Parse.Invoke($null, @($text))
        $task = $map['tasks'][0]
        $task['name'] | Should -BeExactly 'Task ?[31mred??line ? ?<b>x</b>'
        $task['text'].Length | Should -Be 2000
        $task['n'] | Should -Be 12345678901234
        $task['n'] | Should -BeOfType [long]
        $task['f'] | Should -Be 1.5
        $task['b'] | Should -BeTrue
        $task['z'] | Should -BeNullOrEmpty
        @($map['discover']['unknown']).Count | Should -Be 200
        $script:Parse.Invoke($null, @($null)) | Should -BeNullOrEmpty
        $script:Parse.Invoke($null, @('   ')) | Should -BeNullOrEmpty
    }

    It 'writes the report with the health in the page data, without the text of a task being read as markup' {
        $evil = '</script><img src=x onerror=alert(1)>'
        $json = '{"checkedOn":"EXCH01","tasks":[{"name":' + (ConvertTo-Json $evil) + ',"state":"Warn","text":' + (ConvertTo-Json "Task `"$evil`" is disabled") + '}],"discover":{}}'
        $report = New-Report ([pscustomobject]@{ Json = $json })
        $page = [IO.File]::ReadAllText($report.HtmlPath)
        $page | Should -Not -Match ([regex]::Escape($evil))
        $page | Should -Match '"health":\{'
        $page | Should -Match 'EXCH01'
    }
}

Describe 'Directory objects that the logs name and Discover does not know' {
    It 'adds nothing while no snapshot was imported (the lookup is empty)' {
        $add = [ExchangeLogReport.ReportBuilder].GetMethod('AddUnknownDirectoryObjects', [Reflection.BindingFlags]'NonPublic,Static')
        $add | Should -Not -BeNullOrEmpty
        $context = [Activator]::CreateInstance([ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ReportBuilder+ReportContext'), $true)
        $health = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
        $health['discover'] = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
        $add.Invoke($null, @($context, $health))
        $health['discover'].ContainsKey('messages') | Should -BeFalse
    }
}

Describe 'Security identifiers in -Mode Status' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        # identity_map rows: sid, user, status, names, hints, lines, last_ms
        function New-IdentityStore([object[]]$Rows) {
            $global:ExlIdentityRows = $Rows
            $store = [pscustomobject]@{}
            $store | Add-Member -MemberType ScriptMethod -Name Query -Value {
                param($sql, $p)
                if ($sql -match 'sqlite_master') { return [pscustomobject]@{ Rows = @(, @(1)) } }
                if ($sql -match 'GROUP BY status') {
                    $groups = $global:ExlIdentityRows | Group-Object { [string]$_[2] }
                    return [pscustomobject]@{ Rows = @($groups | ForEach-Object { , @($_.Name, [long]$_.Count) }) }
                }
                [pscustomobject]@{ Rows = $global:ExlIdentityRows }
            }
            return $store
        }
        function Get-Sid([int]$N) { 'S-1-5-21-1111111111-2222222222-3333333333-{0}' -f (1000 + $N) }
        $script:Day = [DateTimeOffset]::new(2026, 11, 20, 8, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $script:Settings = [pscustomobject]@{ Zone = [TimeZoneInfo]::Utc; Collection = [pscustomobject]@{ IdentityMap = $null } }
        function Invoke-IdentityStatus($Store, $Settings) {
            $global:ExlItems = [Collections.Generic.List[string]]::new()
            Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
            Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlItems.Add("log-$Level|$Message") }
            & $script:Module { param($st, $s) Show-ExlIdentityStatus -Store $st -Settings $s 6>$null } $Store $Settings
            , @($global:ExlItems)
        }
    }
    AfterAll { Remove-Variable ExlItems, ExlIdentityRows -Scope Global -ErrorAction SilentlyContinue }

    It 'counts the SIDs resolved by the mailbox of the ActiveSync back end as their own kind' {
        $rows = @(
            , @((Get-Sid 1), 'alice@contoso.example', 'resolved', 'eas-mailbox:alice@contoso.example=40', '', 40L, $script:Day)
            , @((Get-Sid 2), 'contoso\bob', 'resolved', 'anchor:contoso\bob=300;eas-mailbox:bob@contoso.example=4', '', 300L, $script:Day)
            , @((Get-Sid 3), 'contoso\eve', 'resolved', 'mapi-backend:eve@contoso.example=9;days:mapi-backend=20390-20391', '', 9L, $script:Day)
        )
        $items = Invoke-IdentityStatus (New-IdentityStore $rows) $script:Settings
        $items[0] | Should -Be 'Info|Security identifiers (accounts Exchange logged by SID on token requests): 3 resolved (anchor 1, eas-mailbox 1, mapi-backend 1), 0 unresolved, 0 ambiguous'
    }

    It 'names the mailboxes the ActiveSync back end logged for an ambiguous SID' {
        $rows = @(, @((Get-Sid 1), '', 'ambiguous', 'eas-mailbox:alice@contoso.example=4;eas-mailbox:bob@contoso.example=3', '', 7L, $script:Day))
        $items = Invoke-IdentityStatus (New-IdentityStore $rows) $script:Settings
        $items[1] | Should -Match 'ambiguous, the logs name alice@contoso\.example, bob@contoso\.example, 7 requests'
    }

    It 'shows the first 10 unresolved SIDs and counts the rest, while the log file keeps every one' {
        $rows = foreach ($n in 1..35) { , @((Get-Sid $n), '', 'unresolved', '', '', [long](1000 - $n), $script:Day) }
        $items = Invoke-IdentityStatus (New-IdentityStore $rows) $script:Settings
        @($items | Where-Object { $_ -like 'Warn|S-1-5-21-*' }).Count | Should -Be 10
        @($items | Where-Object { $_ -like 'log-WARN|S-1-5-21-*' }).Count | Should -Be 25
        @($items | Where-Object { $_ -like 'Info|25 more security identifier(s) not shown: the log file of this run lists each one.' }).Count | Should -Be 1
        ($items | Where-Object { $_ -like 'log-WARN|*' } | Select-Object -Last 1) | Should -Match (Get-Sid 35)
    }

    It 'shows 3 unresolved SIDs one by one and says nothing of a rest' {
        $rows = foreach ($n in 1..3) { , @((Get-Sid $n), '', 'unresolved', '', '', 5L, $script:Day) }
        $items = Invoke-IdentityStatus (New-IdentityStore $rows) $script:Settings
        @($items | Where-Object { $_ -like 'Warn|S-1-5-21-*' }).Count | Should -Be 3
        @($items | Where-Object { $_ -match 'not shown' }).Count | Should -Be 0
    }

    It 'does not report a mapping file entry that the mailbox evidence contradicts, and caps the entries it does report' {
        $rows = @(
            , @((Get-Sid 1), 'alice@contoso.example', 'resolved', 'eas-mailbox:alice@contoso.example=40', '', 40L, $script:Day)
        )
        $map = @{}; $map[(Get-Sid 1)] = 'CONTOSO\zoe'
        $settings = [pscustomobject]@{ Zone = [TimeZoneInfo]::Utc; Collection = [pscustomobject]@{ IdentityMap = $map } }
        $items = Invoke-IdentityStatus (New-IdentityStore $rows) $settings
        @($items | Where-Object { $_ -match 'Mapping file entry' }).Count | Should -Be 0
        $many = foreach ($n in 1..14) { , @((Get-Sid $n), "contoso\user$n", 'resolved', "anchor:contoso\user$n=5", '', 5L, $script:Day) }
        $map2 = @{}; foreach ($n in 1..14) { $map2[(Get-Sid $n)] = "CONTOSO\other$n" }
        $items2 = Invoke-IdentityStatus (New-IdentityStore $many) ([pscustomobject]@{ Zone = [TimeZoneInfo]::Utc; Collection = [pscustomobject]@{ IdentityMap = $map2 } })
        @($items2 | Where-Object { $_ -like 'Warn|Mapping file entry*' }).Count | Should -Be 10
        @($items2 | Where-Object { $_ -like 'log-WARN|Mapping file entry*' }).Count | Should -Be 4
        @($items2 | Where-Object { $_ -like 'Info|4 more security identifier line(s) not shown*' }).Count | Should -Be 1
    }

    It 'gives one line for the log of a collection with the number of unresolved SIDs' {
        $rows = @(
            , @((Get-Sid 1), 'contoso\a', 'resolved', 'anchor:contoso\a=5', '', 5L, $script:Day)
            , @((Get-Sid 2), '', 'unresolved', '', '', 5L, $script:Day)
            , @((Get-Sid 3), '', 'unresolved', '', '', 5L, $script:Day)
            , @((Get-Sid 4), '', 'ambiguous', 'anchor:contoso\a=1;anchor:contoso\b=1', '', 2L, $script:Day)
        )
        & $script:Module { param($st) Get-ExlIdentityCountText -Store $st } (New-IdentityStore $rows) | Should -BeExactly 'Security identifiers: 1 resolved, 2 unresolved, 1 ambiguous (-Mode Status lists them).'
        & $script:Module { param($st) Get-ExlIdentityCountText -Store $st } (New-IdentityStore @()) | Should -BeNullOrEmpty
        $broken = [pscustomobject]@{}
        $broken | Add-Member -MemberType ScriptMethod -Name Query -Value { param($sql, $p) throw 'database is locked' }
        & $script:Module { param($st) Get-ExlIdentityCountText -Store $st } $broken | Should -BeNullOrEmpty
        $noTable = [pscustomobject]@{}
        $noTable | Add-Member -MemberType ScriptMethod -Name Query -Value { param($sql, $p) [pscustomobject]@{ Rows = @() } }
        & $script:Module { param($st) Get-ExlIdentityCountText -Store $st } $noTable | Should -BeNullOrEmpty
    }

    It 'writes that line at the end of a collection' {
        $source = [IO.File]::ReadAllText((Join-Path $script:Root 'ExchangeLogReport.psm1'))
        $source | Should -Match '(?s)\$identityText = Get-ExlIdentityCountText -Store \$Store\s+if \(\$identityText\) \{ Write-ExlLog ''INFO'' \$identityText \}'
    }
}

Describe 'Announcement of the upgrade' {
    BeforeEach { Set-FrenchCulture }

    It 'says that an interrupted recomputation is finished, not that the database is upgraded from 14 to 14 (<_>)' -ForEach $script:Cultures {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($_)
        $plan = [pscustomobject]@{ From = 14; To = 14; DatabaseBytes = 1572864L; Messages = 12345L; EstimatedSeconds = 90L; Changes = @('Finishes the recomputation (12345 messages left).') }
        $text = & $script:Module { param($p) Get-ExlUpgradeAnnouncement -Plan $p } $plan
        $text.Title | Should -BeExactly "The recomputation of the message results, interrupted by an earlier run, is finished before this run goes on (1.5 MB $([char]0x00B7) 12,345 message(s) to reconcile $([char]0x00B7) about 1 min 30 s)."
        $text.Details | Should -Be @('Finishes the recomputation (12345 messages left).')
    }

    It 'prints the closing line that says that nothing is asked, after the changes' {
        $path = Join-Path $TestDrive 'announce\ExchangeLogReport.sqlite'
        $settings = [pscustomobject]@{ Storage = [pscustomobject]@{ DatabasePath = $path } }
        if (-not [ExchangeLogReport.Store].GetMethod('PendingUpgrade', [Reflection.BindingFlags]'Public,Static')) { Set-ItResult -Skipped -Because 'the engine has no upgrade plan'; return }
        $seed = Open-ExlStore -Settings $settings
        try { $seed.Exec("UPDATE metadata SET value = '13' WHERE key = 'schema_version';") } finally { $seed.Dispose() }
        $out = & $script:Module { param($p) Write-ExlUpgradeAnnouncement -Path $p 6>&1 } $path | Out-String
        $out | Should -Match 'The database is upgraded from schema 13 to 15 before this run goes on'
        $out | Should -Match 'Nothing is asked: the run goes on by itself, and a run interrupted during the upgrade resumes where it stopped\.'
        $out.IndexOf('Adds the hourly counters') | Should -BeLessThan $out.IndexOf('Nothing is asked')
    }
}

Describe 'Wording and exit codes' {
    It 'never lets a health check change an exit code: the entry script sets no exit code from them' {
        $entry = [IO.File]::ReadAllText($script:Entry)
        $entry | Should -Match 'Write-ExlHostHealth -Health \$health -OnlyProblems:\$collecting -LogOnly:\(-not \$collecting\)'
        $entry | Should -Not -Match '\$incomplete = \$true[^\r\n]*(Health|health)'
    }

    It 'keeps the module free of text read from the scheduler: only numbers decide' {
        $module = [IO.File]::ReadAllText((Join-Path $script:Root 'ExchangeLogReport.psm1'))
        $start = $module.IndexOf('function Read-ExlScheduledTask')
        $end = $module.IndexOf('function Test-ExlCollectorHost')
        $body = $module.Substring($start, $end - $start)
        $body | Should -Not -Match '-match\s+\$_\.Exception\.Message|\.Message\s+-(match|like|eq)'
    }
}

Describe 'Guided creation of the tasks' {
    BeforeEach { Set-FrenchCulture }

    It 'knows how often each task runs from its name, in any letter case, and nothing else' {
        $schedule = { param($n) & $script:Module { param($x) Get-ExlTaskSchedule -Name $x } $n }
        $c = & $schedule 'Exchange Log Report - COLLECT'
        $c.Kind | Should -BeExactly 'Hourly'
        $c.Arguments | Should -BeExactly '-Mode Collect'
        $c.Text | Should -BeExactly 'every hour'
        $d = & $schedule 'exchange log report - Daily report'
        $d.Kind | Should -BeExactly 'Daily'
        $d.Arguments | Should -BeExactly '-Range Last24Hours -ReportType Detailed'
        $m = & $schedule 'Exchange Log Report - monthly report'
        $m.Kind | Should -BeExactly 'Monthly'
        $m.Arguments | Should -BeExactly '-Range PreviousMonth'
        & $schedule 'ELR hourly' | Should -BeNullOrEmpty
    }

    It 'gives the schtasks command of the guide for each task' {
        $command = { param($n, $s) & $script:Module { param($x, $y) Get-ExlTaskCommand -Name $x -Schedule $y -Root 'C:\Program Files\ExchangeLogReport' } $n $s }
        $schedule = { param($n) & $script:Module { param($x) Get-ExlTaskSchedule -Name $x } $n }
        & $command 'Exchange Log Report - collect' (& $schedule 'collect') | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /TR "\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\" -Mode Collect"'
        & $command 'Exchange Log Report - daily report' (& $schedule 'daily') | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - daily report" /SC DAILY /ST 07:00 /TR "\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\" -Range Last24Hours -ReportType Detailed"'
        & $command 'Exchange Log Report - monthly report' (& $schedule 'month') | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - monthly report" /SC MONTHLY /D 1 /ST 07:00 /TR "\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\" -Range PreviousMonth"'
    }

    It 'knows the collection at every rhythm that divides a day, and refuses any other (<Hours> h)' -ForEach @(
        @{ Hours = 1; Kind = 'Hourly'; Text = 'every hour' }
        @{ Hours = 2; Kind = 'Hourly'; Text = 'every 2 hours' }
        @{ Hours = 3; Kind = 'Hourly'; Text = 'every 3 hours' }
        @{ Hours = 4; Kind = 'Hourly'; Text = 'every 4 hours' }
        @{ Hours = 6; Kind = 'Hourly'; Text = 'every 6 hours' }
        @{ Hours = 8; Kind = 'Hourly'; Text = 'every 8 hours' }
        @{ Hours = 12; Kind = 'Hourly'; Text = 'every 12 hours' }
        @{ Hours = 24; Kind = 'Daily'; Text = 'every day at 06:00' }
    ) {
        $s = & $script:Module { param($n, $h) Get-ExlTaskSchedule -Name $n -IntervalHours $h } 'Exchange Log Report - COLLECT' $Hours
        $s.Kind | Should -BeExactly $Kind
        $s.Text | Should -BeExactly $Text
        $s.Arguments | Should -BeExactly '-Mode Collect'
        $s.IntervalHours | Should -Be $Hours
        $s.Collection | Should -BeTrue
    }

    It 'refuses a rhythm that does not divide a day, and leaves the other tasks at their fixed schedule' {
        foreach ($bad in 0, -1, 5, 7, 9, 10, 25, 48) {
            { & $script:Module { param($h) Get-ExlTaskSchedule -Name 'Exchange Log Report - collect' -IntervalHours $h } $bad } | Should -Throw '*must be one of 1, 2, 3, 4, 6, 8, 12, 24 hours*'
        }
        $daily = & $script:Module { Get-ExlTaskSchedule -Name 'Exchange Log Report - daily report' -IntervalHours 2 }
        $daily.Text | Should -BeExactly 'every day at 07:00'
        $daily.Collection | Should -BeFalse
        (& $script:Module { Get-ExlTaskSchedule -Name 'Exchange Log Report - monthly report' -IntervalHours 2 }).Collection | Should -BeFalse
    }

    It 'gives the schtasks command of the collection at each rhythm, at the same hours every day' {
        $command = { param($h) $s = & $script:Module { param($x) Get-ExlTaskSchedule -Name 'Exchange Log Report - collect' -IntervalHours $x } $h; & $script:Module { param($y) Get-ExlTaskCommand -Name 'Exchange Log Report - collect' -Schedule $y -Root 'C:\Tool' } $s }
        & $command 1 | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
        & $command 2 | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 2 /ST 00:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
        & $command 12 | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 12 /ST 00:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
        & $command 24 | Should -BeExactly 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC DAILY /ST 06:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
    }

    It 'prints the command from the trigger that the task is registered with, at 1, 2, 12 and 24 hours, in any culture' -ForEach @(
        @{ Hours = 1; Fixture = 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'; Repeat = 'PT1H' }
        @{ Hours = 2; Fixture = 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 2 /ST 00:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'; Repeat = 'PT2H' }
        @{ Hours = 12; Fixture = 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 12 /ST 00:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'; Repeat = 'PT12H' }
        @{ Hours = 24; Fixture = 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC DAILY /ST 06:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'; Repeat = '' }
    ) {
        foreach ($culture in 'fr-FR', 'en-US', 'ar-SA') {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($culture)
            $made = & $script:Module { param($h) $s = Get-ExlTaskSchedule -Name 'Exchange Log Report - collect' -IntervalHours $h; [pscustomobject]@{ Command = (Get-ExlTaskCommand -Name 'Exchange Log Report - collect' -Schedule $s -Root 'C:\Tool'); Plan = (Get-ExlTaskTrigger -Schedule $s -Now ([datetime]::new(2026, 11, 20, 14, 35, 0))) } } $Hours
            $made.Command | Should -BeExactly $Fixture
            [string]$made.Plan.Repetition | Should -BeExactly $Repeat
            $made.Plan.StartBoundary | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:00:00$'
        }
        Set-FrenchCulture
    }

    It 'writes the trigger of the collection (<Hours> h, at <Now>) as <Start>, and the health check reads the same interval back' -ForEach @(
        @{ Hours = 1; Now = '2026-11-20 14:35'; Start = '2026-11-20T15:00:00'; Type = 1; Repeat = 'PT1H'; Seconds = 3600 }
        @{ Hours = 1; Now = '2026-11-20 23:59'; Start = '2026-11-21T00:00:00'; Type = 1; Repeat = 'PT1H'; Seconds = 3600 }
        @{ Hours = 2; Now = '2026-11-20 14:35'; Start = '2026-11-20T16:00:00'; Type = 1; Repeat = 'PT2H'; Seconds = 7200 }
        @{ Hours = 2; Now = '2026-11-20 15:00'; Start = '2026-11-20T16:00:00'; Type = 1; Repeat = 'PT2H'; Seconds = 7200 }
        @{ Hours = 2; Now = '2026-11-20 23:10'; Start = '2026-11-21T00:00:00'; Type = 1; Repeat = 'PT2H'; Seconds = 7200 }
        @{ Hours = 3; Now = '2026-11-20 01:00'; Start = '2026-11-20T03:00:00'; Type = 1; Repeat = 'PT3H'; Seconds = 10800 }
        @{ Hours = 12; Now = '2026-11-20 00:00'; Start = '2026-11-20T12:00:00'; Type = 1; Repeat = 'PT12H'; Seconds = 43200 }
        @{ Hours = 12; Now = '2026-11-20 13:00'; Start = '2026-11-21T00:00:00'; Type = 1; Repeat = 'PT12H'; Seconds = 43200 }
        @{ Hours = 24; Now = '2026-11-20 05:00'; Start = '2026-11-20T06:00:00'; Type = 2; Repeat = ''; Seconds = 86400 }
        @{ Hours = 24; Now = '2026-11-20 14:35'; Start = '2026-11-20T06:00:00'; Type = 2; Repeat = ''; Seconds = 86400 }
    ) {
        $now = [datetime]::ParseExact($Now, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $plan = & $script:Module { param($n, $h, $t) Get-ExlTaskTrigger -Schedule (Get-ExlTaskSchedule -Name $n -IntervalHours $h) -Now $t } 'Exchange Log Report - collect' $Hours $now
        $plan.StartBoundary | Should -BeExactly $Start
        $plan.Type | Should -Be $Type
        [string]$plan.Repetition | Should -BeExactly $Repeat
        $trigger = [pscustomobject]@{ Enabled = $true; Type = $plan.Type; Repetition = [pscustomobject]@{ Interval = [string]$plan.Repetition }; DaysInterval = $plan.DaysInterval; WeeksInterval = 0 }
        & $script:Module { param($t) Get-ExlTriggerInterval ([pscustomobject]@{ Triggers = @($t) }) } $trigger | Should -Be $Seconds
        $hour = [datetime]::ParseExact($Start, "yyyy-MM-dd'T'HH:mm:ss", [Globalization.CultureInfo]::InvariantCulture).Hour
        if ($Type -eq 1) { $hour % $Hours | Should -Be 0 }
    }

    It 'writes the same triggers as before for the other tasks, whatever the culture of the computer' {
        $now = [datetime]::new(2026, 11, 20, 14, 35, 0)
        $plan = { param($n) & $script:Module { param($x, $t) Get-ExlTaskTrigger -Schedule (Get-ExlTaskSchedule -Name $x) -Now $t } $n $now }
        $d = & $plan 'x daily'
        $d.Type | Should -Be 2; $d.StartBoundary | Should -BeExactly '2026-11-20T07:00:00'; $d.DaysInterval | Should -Be 1; $d.Repetition | Should -BeNullOrEmpty
        $m = & $plan 'x monthly'
        $m.Type | Should -Be 4; $m.StartBoundary | Should -BeExactly '2026-11-20T07:00:00'; $m.DaysOfMonth | Should -Be 1; $m.MonthsOfYear | Should -Be 4095
        { & $script:Module { Get-ExlTaskTrigger -Schedule ([pscustomobject]@{ Kind = 'Weekly' }) } } | Should -Throw 'No schedule for Weekly.'
    }

    It 'says a planned interval in words' -ForEach @(
        @{ Seconds = 3600; Text = 'every hour' }, @{ Seconds = 7200; Text = 'every 2 hours' }, @{ Seconds = 86400; Text = 'every day' }
        @{ Seconds = 172800; Text = 'every 2 days' }, @{ Seconds = 5400; Text = 'every 90 minutes' }, @{ Seconds = 60; Text = 'every minute' }, @{ Seconds = 45; Text = 'every 45 seconds' }
    ) {
        & $script:Module { param($s) Get-ExlIntervalText $s } $Seconds | Should -BeExactly $Text
    }

    It 'reads the error of a refusal from the innermost exception, as the number it is' {
        $code = { param($e) & $script:Module { param($x) Get-ExlHResultText $x } $e }
        & $code ([Runtime.InteropServices.COMException]::new('Zugriff verweigert', -2147024891)) | Should -BeExactly '80070005'
        & $code ([Management.Automation.MethodInvocationException]::new('wrapped', [Runtime.InteropServices.COMException]::new('Accès refusé', -2147020576))) | Should -BeExactly '800710E0'
        & $code ([Management.Automation.MethodInvocationException]::new('wrapped', [Runtime.InteropServices.COMException]::new('x', -1073741477))) | Should -BeExactly 'C000015B'
    }

    It 'creates the three kinds of task, with the action, the schedule and the account given, and never replaces a task that exists' {
        $names = foreach ($kind in 'collect', 'daily report', 'monthly report') { "ExlTest-$kind-$([guid]::NewGuid().ToString('N').Substring(0, 8))" }
        $user = "$env:USERDOMAIN\$env:USERNAME"
        $made = @()
        try {
            foreach ($n in $names) {
                $schedule = & $script:Module { param($x) Get-ExlTaskSchedule -Name $x } $n
                $r = & $script:Module { param($x, $s, $u) Register-ExlScheduledTask -Name $x -Schedule $s -Root 'C:\Program Files\ExchangeLogReport' -UserId $u -LogonType 3 -RunLevel 0 } $n $schedule $user
                if (-not $r.Created) { Set-ItResult -Skipped -Because "a task cannot be created here (error $($r.Code))"; return }
                $made += $n
            }
            $records = @(& $script:Module { param($n) Read-ExlScheduledTask -Name $n } $names)
            $records.Found | Should -Not -Contain $false
            $records.Enabled | Should -Not -Contain $false
            $records[0].IntervalSeconds | Should -Be 3600
            $records[1].IntervalSeconds | Should -Be 86400
            $records[2].IntervalSeconds | Should -Be (31 * 86400)
            $task = Get-ScheduledTask -TaskName $names[1]
            $task.Actions[0].Execute | Should -BeExactly 'C:\Program Files\ExchangeLogReport\Run-Collector.cmd'
            $task.Actions[0].Arguments | Should -BeExactly '-Range Last24Hours -ReportType Detailed'
            $task.Actions[0].WorkingDirectory | Should -BeExactly 'C:\Program Files\ExchangeLogReport'
            $task.Triggers[0].StartBoundary | Should -Match 'T07:00:00'
            $service = New-Object -ComObject 'Schedule.Service'; $service.Connect()
            $monthly = $service.GetFolder('\').GetTask($names[2]).Definition.Triggers.Item(1)
            [int]$monthly.Type | Should -Be 4
            [int]$monthly.DaysOfMonth | Should -Be 1
            [int]$monthly.MonthsOfYear | Should -Be 4095
            $schedule = & $script:Module { param($x) Get-ExlTaskSchedule -Name $x } $names[0]
            $again = & $script:Module { param($x, $s, $u) Register-ExlScheduledTask -Name $x -Schedule $s -Root 'D:\Other' -UserId $u -LogonType 3 -RunLevel 0 } $names[0] $schedule $user
            $again.Created | Should -BeFalse
            $again.Code | Should -BeExactly '800700B7'
            (Get-ScheduledTask -TaskName $names[0]).Actions[0].Execute | Should -BeExactly 'C:\Program Files\ExchangeLogReport\Run-Collector.cmd'
        }
        finally { foreach ($n in $made) { Unregister-ScheduledTask -TaskName $n -Confirm:$false -ErrorAction SilentlyContinue } }
    }

    Context 'the setup of the tasks' {
        BeforeAll {
            $script:SetupSettings = Import-ExlConfiguration -Path (New-HealthConfig 'setup') -Root $script:Root
            function Invoke-Setup([bool]$Elevated, [hashtable]$Found, $Register = $null, [int]$Hours = 0, [hashtable]$Interval = @{}, $Settings = $script:SetupSettings) {
                $global:ExlItems = [Collections.Generic.List[string]]::new()
                $global:ExlFound = $Found
                $global:ExlInterval = $Interval
                $global:ExlRegister = $Register
                $global:ExlRegistered = [Collections.Generic.List[string]]::new()
                Mock -ModuleName ExchangeLogReport Write-Host { }
                Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
                Mock -ModuleName ExchangeLogReport Write-ExlDetail { $global:ExlItems.Add("detail|$Text") }
                Mock -ModuleName ExchangeLogReport Test-ExlElevated { $Elevated }.GetNewClosure()
                Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask {
                    foreach ($n in $Name) {
                        $state = [string]$global:ExlFound[$n]
                        [pscustomobject]@{ Name = $n; Found = ($state -eq 'found'); Readable = ($state -ne 'unreadable'); Enabled = $true; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $global:ExlInterval[$n] }
                    }
                }
                Mock -ModuleName ExchangeLogReport Register-ExlScheduledTask { $global:ExlRegistered.Add("$Name|$($Schedule.Kind)|$Root"); $global:ExlRegister[$Name] }
                $created = & $script:Module { param($s, $h) Invoke-ExlTaskSetup -Settings $s -Root 'C:\Tool' -CollectionIntervalHours $h } $Settings $Hours
                [pscustomobject]@{ Created = $created; Items = @($global:ExlItems); Registered = @($global:ExlRegistered) }
            }
            $script:Names = @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report')
        }
        AfterAll { Remove-Variable ExlItems, ExlFound, ExlInterval, ExlRegister, ExlRegistered -Scope Global -ErrorAction SilentlyContinue }

        It 'creates nothing without an administrator window, and shows the command of each task' {
            $r = Invoke-Setup $false @{}
            $r.Created | Should -Be 0
            $r.Registered.Count | Should -Be 0
            $r.Items[0] | Should -Be 'Info|Scheduled tasks to create (-CreateTasks): the tasks that do not exist yet. An existing task is never changed.'
            $r.Items[1] | Should -Be 'Warn|Task "Exchange Log Report - collect" was not created: creating a task needs a PowerShell window run as administrator. Nothing was changed.'
            $r.Items[2] | Should -Be 'detail|schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
            @($r.Items | Where-Object { $_ -like 'detail|schtasks*' }).Count | Should -Be 3
        }

        It 'creates the tasks that do not exist, leaves the ones that exist, and names the refusal of a policy' {
            $register = @{
                'Exchange Log Report - daily report'   = [pscustomobject]@{ Created = $true; Code = $null }
                'Exchange Log Report - monthly report' = [pscustomobject]@{ Created = $false; Code = '80070005' }
            }
            $r = Invoke-Setup $true @{ 'Exchange Log Report - collect' = 'found' } $register
            $r.Created | Should -Be 1
            $r.Registered | Should -Be @('Exchange Log Report - daily report|Daily|C:\Tool', 'Exchange Log Report - monthly report|Monthly|C:\Tool')
            $r.Items | Should -Contain 'Info|Task "Exchange Log Report - collect" already exists: left as it is.'
            $r.Items | Should -Contain 'Ok|Task "Exchange Log Report - daily report" created: every day at 07:00, as SYSTEM.'
            $r.Items | Should -Contain 'Warn|Windows refused to create the task: a policy of this computer does not allow it. Nothing was changed.'
            $r.Items | Should -Contain 'detail|Ask who manages the policies of this server to allow the task, or to create it for you with the command shown.'
            $r.Items | Should -Contain 'detail|schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - monthly report" /SC MONTHLY /D 1 /ST 07:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Range PreviousMonth"'
        }

        It 'says what it could not do for an error it does not know, and for a task it cannot read' {
            $register = @{ 'Exchange Log Report - monthly report' = [pscustomobject]@{ Created = $false; Code = '80004005' }; 'Exchange Log Report - daily report' = [pscustomobject]@{ Created = $false; Code = $null } }
            $r = Invoke-Setup $true @{ 'Exchange Log Report - collect' = 'unreadable' } $register
            $r.Created | Should -Be 0
            $r.Items | Should -Contain 'Warn|Task "Exchange Log Report - collect" could not be read: nothing was created for it.'
            $r.Items | Should -Contain 'Warn|Task "Exchange Log Report - monthly report" could not be created (error 0x80004005). Nothing was changed.'
            $r.Items | Should -Contain 'Warn|Task "Exchange Log Report - daily report" could not be created. Nothing was changed.'
            $r.Registered.Count | Should -Be 2
        }

        It 'creates the collection at the rhythm asked, once, and says in plain words what it means' {
            $created = [pscustomobject]@{ Created = $true; Code = $null }
            $register = @{ 'Exchange Log Report - collect' = $created; 'Exchange Log Report - daily report' = $created; 'Exchange Log Report - monthly report' = $created }
            $r = Invoke-Setup $true @{} $register 2
            $r.Created | Should -Be 3
            $r.Registered | Should -Be @('Exchange Log Report - collect|Hourly|C:\Tool', 'Exchange Log Report - daily report|Daily|C:\Tool', 'Exchange Log Report - monthly report|Monthly|C:\Tool')
            $r.Items | Should -Contain 'Ok|Task "Exchange Log Report - collect" created: every 2 hours, as SYSTEM.'
            $r.Items | Should -Contain 'Ok|Task "Exchange Log Report - daily report" created: every day at 07:00, as SYSTEM.'
            $r.Items | Should -Contain 'detail|The reports and the Portal show the data of the last collection: up to 2 hours old. A failure in the last hours is seen at the next run.'
            $r.Items | Should -Contain 'detail|Each run reads 2 times more lines than an hourly run: it lasts longer and may use more memory (the total work is the same).'
            $r.Items | Should -Contain 'detail|A report made between two collections reads the new lines itself when the data is older than Report.MaxDataAgeMinutes (90): it is slower but complete. To avoid it, set that value to 150 (this command does not change the configuration).'
            $r.Items | Should -Contain 'detail|A collection that stops is reported as missed 3 hours after its planned time (Health.Tasks.MissedRunHours).'
            $r.Items | Should -Contain 'detail|To change the rhythm of a task that exists: delete it, then run this command again.'
            @($r.Items | Where-Object { $_ -like 'detail|The reports and the Portal*' }).Count | Should -Be 1
            @($r.Items | Where-Object { $_ -like 'Warn|*' }).Count | Should -Be 0
        }

        It 'creates the collection every day at 06:00 for 24 hours, and keeps the notes short of a MaxDataAgeMinutes that is already enough' {
            $settings = Import-ExlConfiguration -Path (New-HealthConfig 'setup-max2' -Replace @{ 'MaxDataAgeMinutes     = 90' = 'MaxDataAgeMinutes     = 1470' }) -Root $script:Root
            $created = [pscustomobject]@{ Created = $true; Code = $null }
            $r = Invoke-Setup $true @{ 'Exchange Log Report - daily report' = 'found'; 'Exchange Log Report - monthly report' = 'found' } @{ 'Exchange Log Report - collect' = $created } 24 @{} $settings
            $r.Created | Should -Be 1
            $r.Items | Should -Contain 'Ok|Task "Exchange Log Report - collect" created: every day at 06:00, as SYSTEM.'
            $r.Items | Should -Contain 'detail|The reports and the Portal show the data of the last collection: up to 24 hours old. A failure in the last hours is seen at the next run.'
            $r.Items | Should -Contain 'detail|Report.MaxDataAgeMinutes (1470) already lets a report use the data of the last collection.'
            @($r.Items | Where-Object { $_ -like '*set that value*' }).Count | Should -Be 0
            $r.Items | Should -Contain 'detail|Each run reads 24 times more lines than an hourly run: it lasts longer and may use more memory (the total work is the same).'
        }

        It 'prints the command with the rhythm when it cannot create the task, and says nothing more for an hourly rhythm' {
            $r = Invoke-Setup $false @{} $null 4
            $r.Created | Should -Be 0
            $r.Items | Should -Contain 'detail|schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 4 /ST 00:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
            $r.Items | Should -Contain 'detail|To change the rhythm of a task that exists: delete it, then run this command again.'
            $hourly = Invoke-Setup $false @{} $null 1
            @($hourly.Items | Where-Object { $_ -like 'detail|The reports and the Portal*' }).Count | Should -Be 0
            $hourly.Items | Should -Contain 'detail|schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
        }

        It 'leaves a collection task that exists with another rhythm, and shows the two commands that change it' {
            $r = Invoke-Setup $true @{ 'Exchange Log Report - collect' = 'found'; 'Exchange Log Report - daily report' = 'found'; 'Exchange Log Report - monthly report' = 'found' } $null 4 @{ 'Exchange Log Report - collect' = 3600 }
            $r.Created | Should -Be 0
            $r.Registered.Count | Should -Be 0
            $r.Items | Should -Contain 'Warn|Task "Exchange Log Report - collect" already exists and runs every hour, not every 4 hours: left as it is. To change its rhythm, delete it, then create it again:'
            $r.Items | Should -Contain 'detail|schtasks /Delete /F /TN "Exchange Log Report - collect"'
            $r.Items | Should -Contain 'detail|schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 4 /ST 00:00 /TR "\"C:\Tool\Run-Collector.cmd\" -Mode Collect"'
            $r.Items | Should -Contain 'Info|Task "Exchange Log Report - daily report" already exists: left as it is.'
        }

        It 'prints a create command that has no /F, so that pasted on a task that exists it fails instead of replacing it, and a delete command that has it' {
            foreach ($hours in 1, 2, 4, 12, 24) {
                foreach ($kind in 'collect', 'daily', 'month') {
                    $command = & $script:Module { param($k, $h) $s = Get-ExlTaskSchedule -Name $k -IntervalHours $h; Get-ExlTaskCommand -Name "Task $k" -Schedule $s -Root 'C:\Tool' } $kind $hours
                    $command | Should -Match '^schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Task '
                    $command | Should -Not -Match '/F\b' -Because "$kind $hours"
                }
            }
            $r = Invoke-Setup $true @{ 'Exchange Log Report - collect' = 'found'; 'Exchange Log Report - daily report' = 'found'; 'Exchange Log Report - monthly report' = 'found' } $null 4 @{ 'Exchange Log Report - collect' = 3600 }
            @($r.Items | Where-Object { $_ -like 'detail|schtasks /Create*' }).Count | Should -Be 1
            @($r.Items | Where-Object { $_ -like 'detail|schtasks /Create*' -and $_ -match '/F\b' }).Count | Should -Be 0
            $r.Items | Should -Contain 'detail|schtasks /Delete /F /TN "Exchange Log Report - collect"'
            $r.Registered.Count | Should -Be 0 -Because 'a task that exists is not registered again'
        }

        It 'creates one collection task, the first name of Health.Tasks.Names that contains collect, and applies the rhythm to it only' {
            $health = "    Health = @{`r`n        Tasks = @{ Names = @('Nightly COLLECTOR', 'Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Collect archive') }`r`n    }"
            $settings = Import-ExlConfiguration -Path (New-HealthConfig 'setup-one' -Health $health) -Root $script:Root
            $created = [pscustomobject]@{ Created = $true; Code = $null }
            $register = @{ 'Nightly COLLECTOR' = $created; 'Exchange Log Report - collect' = $created; 'Exchange Log Report - daily report' = $created; 'Collect archive' = $created }
            $r = Invoke-Setup $true @{} $register 4 @{} $settings
            $r.Created | Should -Be 2
            $r.Registered | Should -Be @('Nightly COLLECTOR|Hourly|C:\Tool', 'Exchange Log Report - daily report|Daily|C:\Tool')
            $r.Items | Should -Contain 'Ok|Task "Nightly COLLECTOR" created: every 4 hours, as SYSTEM.'
            $r.Items | Should -Contain 'Info|Task "Exchange Log Report - collect" is not created: "Nightly COLLECTOR" is the collection task, and there is one. An existing task is never changed.'
            $r.Items | Should -Contain 'Info|Task "Collect archive" is not created: "Nightly COLLECTOR" is the collection task, and there is one. An existing task is never changed.'
            @($r.Items | Where-Object { $_ -like '*every 4 hours*' }).Count | Should -Be 1
        }

        It 'creates no second collection task when the first exists, shows no command for the other, and changes nothing that exists' {
            $health = "    Health = @{`r`n        Tasks = @{ Names = @('Exchange Log Report - collect', 'Collect archive') }`r`n    }"
            $settings = Import-ExlConfiguration -Path (New-HealthConfig 'setup-two' -Health $health) -Root $script:Root
            foreach ($elevated in $true, $false) {
                $r = Invoke-Setup $elevated @{ 'Exchange Log Report - collect' = 'found' } @{} 2 @{ 'Exchange Log Report - collect' = 7200 } $settings
                $r.Created | Should -Be 0
                $r.Registered.Count | Should -Be 0
                $r.Items | Should -Contain 'Info|Task "Exchange Log Report - collect" already exists: left as it is.'
                $r.Items | Should -Contain 'Info|Task "Collect archive" is not created: "Exchange Log Report - collect" is the collection task, and there is one. An existing task is never changed.'
                @($r.Items | Where-Object { $_ -like 'detail|*' -or $_ -like 'Warn|*' }).Count | Should -Be 0
            }
            $existing = Invoke-Setup $true @{ 'Exchange Log Report - collect' = 'found'; 'Collect archive' = 'found' } @{} 4 @{ 'Exchange Log Report - collect' = 3600; 'Collect archive' = 3600 } $settings
            $existing.Registered.Count | Should -Be 0
            $existing.Items | Should -Contain 'Info|Task "Collect archive" already exists: left as it is.'
        }

        It 'leaves a collection task that already has the rhythm asked, or when no rhythm was asked, as it is' {
            $found = @{ 'Exchange Log Report - collect' = 'found'; 'Exchange Log Report - daily report' = 'found'; 'Exchange Log Report - monthly report' = 'found' }
            foreach ($case in @{ Hours = 12; Interval = 43200 }, @{ Hours = 24; Interval = 86400 }, @{ Hours = 0; Interval = 7200 }, @{ Hours = 2; Interval = 0 }) {
                $r = Invoke-Setup $true $found $null $case.Hours @{ 'Exchange Log Report - collect' = $case.Interval }
                $r.Items | Should -Contain 'Info|Task "Exchange Log Report - collect" already exists: left as it is.'
                @($r.Items | Where-Object { $_ -like 'Warn|*' -or $_ -like 'detail|*' }).Count | Should -Be 0
            }
        }

        It 'refuses a rhythm that does not divide a day before it creates anything' {
            foreach ($bad in 5, 7, 48, -3) {
                { Invoke-Setup $true @{} $null $bad } | Should -Throw '*must be one of 1, 2, 3, 4, 6, 8, 12, 24 hours*'
            }
            $global:ExlRegistered.Count | Should -Be 0
        }

        It 'warns when Collection.BackfillDays is not longer than the rhythm, which could skip a file that is closed between two runs' {
            $short = Import-ExlConfiguration -Path (New-HealthConfig 'setup-backfill' -Replace @{ 'BackfillDays           = 14' = 'BackfillDays           = 1' }) -Root $script:Root
            $created = [pscustomobject]@{ Created = $true; Code = $null }
            $day = Invoke-Setup $true @{} @{ 'Exchange Log Report - collect' = $created; 'Exchange Log Report - daily report' = $created; 'Exchange Log Report - monthly report' = $created } 24 @{} $short
            $day.Items | Should -Contain 'Warn|Collection.BackfillDays (1) is not longer than the interval: a log file that appears and is closed between two collections could be skipped. Set it to 2 or more.'
            $half = Invoke-Setup $true @{} @{ 'Exchange Log Report - collect' = $created; 'Exchange Log Report - daily report' = $created; 'Exchange Log Report - monthly report' = $created } 12 @{} $short
            @($half.Items | Where-Object { $_ -like 'Warn|*' }).Count | Should -Be 0
            $default = Invoke-Setup $true @{} @{ 'Exchange Log Report - collect' = $created; 'Exchange Log Report - daily report' = $created; 'Exchange Log Report - monthly report' = $created } 24
            @($default.Items | Where-Object { $_ -like 'Warn|*' }).Count | Should -Be 0
        }

        It 'does not create a task it has no schedule for' {
            $s = Import-ExlConfiguration -Path (New-HealthConfig 'setup-names' -Health "    Health = @{`r`n        Tasks = @{ Names = @('ELR hourly') }`r`n    }") -Root $script:Root
            $global:ExlItems = [Collections.Generic.List[string]]::new()
            Mock -ModuleName ExchangeLogReport Write-Host { }
            Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
            Mock -ModuleName ExchangeLogReport Test-ExlElevated { $true }
            Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { [pscustomobject]@{ Name = 'ELR hourly'; Found = $false; Readable = $true; Enabled = $false; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $null } }
            Mock -ModuleName ExchangeLogReport Register-ExlScheduledTask { throw 'must not be called' }
            (& $script:Module { param($x) Invoke-ExlTaskSetup -Settings $x -Root 'C:\Tool' } $s) | Should -Be 0
            $global:ExlItems | Should -Contain 'Info|No schedule is known for the task "ELR hourly": create it yourself (developer guide, chapter 7).'
        }
    }

    It 'is not a parameter of any other mode, and is off unless asked' {
        @(Get-ExlIgnoredParameter -Mode Collect -Name 'CreateTasks') | Should -Be @('-CreateTasks ignored with -Mode Collect: used by -Mode Status only.')
        @(Get-ExlIgnoredParameter -Mode Report -Name 'CreateTasks').Count | Should -Be 1
        @(Get-ExlIgnoredParameter -Mode Status -Name 'CreateTasks').Count | Should -Be 0
        (Get-Command $script:Entry).Parameters['CreateTasks'].SwitchParameter | Should -BeTrue
        $entry = [IO.File]::ReadAllText($script:Entry)
        $entry | Should -Match 'if \(\$CreateTasks\) \{ \[void\]\(Invoke-ExlTaskSetup'
    }

    It 'takes the rhythm as a parameter of the entry script that only 1, 2, 3, 4, 6, 8, 12 and 24 hours can fill, one hour unless it is given' {
        $parameter = (Get-Command $script:Entry).Parameters['CollectionIntervalHours']
        $parameter.ParameterType | Should -Be ([int])
        $set = $parameter.Attributes | Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] }
        @($set.ValidValues) | Should -Be @(1, 2, 3, 4, 6, 8, 12, 24)
        $entry = [IO.File]::ReadAllText($script:Entry)
        $entry | Should -Match '\[int\]\$CollectionIntervalHours = 1'
        (Get-Help $script:Entry -Parameter CollectionIntervalHours).description.Text -join ' ' | Should -Match 'Status mode, with -CreateTasks: how often the collection task runs, in hours: 1, 2, 3, 4, 6, 8, 12 or 24'
        (Get-Help $script:Entry -Full | Out-String) | Should -Match '-Mode Status -CreateTasks -CollectionIntervalHours 2'
        $entry | Should -Match "-CollectionIntervalHours \`$\(if \(\`$PSBoundParameters\.ContainsKey\('CollectionIntervalHours'\)\) \{ \`$CollectionIntervalHours \} else \{ 0 \}\)"
    }

    It 'lists the rhythm as ignored in every mode but -Mode Status -CreateTasks, with the reason' {
        foreach ($mode in 'Report', 'Collect', 'Discover', 'MailCheck') {
            @(Get-ExlIgnoredParameter -Mode $mode -Name 'CollectionIntervalHours') | Should -Be @("-CollectionIntervalHours ignored with -Mode ${mode}: used with -Mode Status -CreateTasks only.")
            @(Get-ExlIgnoredParameter -Mode $mode -Name 'CollectionIntervalHours' -CreateTasks) | Should -Be @("-CollectionIntervalHours ignored with -Mode ${mode}: used with -Mode Status -CreateTasks only.")
        }
        @(Get-ExlIgnoredParameter -Mode Status -Name 'CollectionIntervalHours') | Should -Be @('-CollectionIntervalHours ignored with -Mode Status: it sets the rhythm of the collection task that -CreateTasks creates: add -CreateTasks.')
        @(Get-ExlIgnoredParameter -Mode Status -Name 'CollectionIntervalHours', 'CreateTasks' -CreateTasks).Count | Should -Be 0
        @(Get-ExlIgnoredParameter -Mode Status -Name 'Mode', 'ConfigPath').Count | Should -Be 0
        @(Get-ExlIgnoredParameter -Mode Collect -Name 'CreateTasks', 'CollectionIntervalHours').Count | Should -Be 2
    }

    It 'with -Mode Status -CreateTasks in a window that is not an administrator: nothing created, the commands shown, exit code 0' -Skip:$script:Elevated {
        $cfg = New-HealthConfig 'entry-create' -Health "    Health = @{`r`n        Tasks = @{ Names = @('Exchange Log Report - collect ZZ-$([guid]::NewGuid().ToString('N').Substring(0, 6))') }`r`n    }"
        (Invoke-Entry @('-Mode', 'Collect') $cfg).Exit | Should -Be 0
        $r = Invoke-Entry @('-Mode', 'Status', '-CreateTasks') $cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Scheduled tasks to create \(-CreateTasks\)'
        $r.Output | Should -Match 'was not created: creating a task needs a PowerShell window run as administrator\. Nothing was changed\.'
        $r.Output | Should -Match 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect ZZ-'
        $r.Output | Should -Match ([regex]::Escape((Join-Path $script:Root 'Run-Collector.cmd')))
        $q = Invoke-Entry @('-Mode', 'Collect', '-CreateTasks') $cfg
        $q.Exit | Should -Be 0
        $q.Output | Should -Match '-CreateTasks ignored with -Mode Collect: used by -Mode Status only\.'
    }

    It 'with -Mode Status -CreateTasks before the first collection: no database yet, and the task step runs and reports all the same, exit code 0' -Skip:$script:Elevated {
        $cfg = New-HealthConfig 'entry-create-nodb' -Health "    Health = @{`r`n        Tasks = @{ Names = @('Exchange Log Report - collect ZZ-$([guid]::NewGuid().ToString('N').Substring(0, 6))') }`r`n    }"
        $r = Invoke-Entry @('-Mode', 'Status', '-CreateTasks') $cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'No database yet'
        $r.Output | Should -Match 'Scheduled tasks to create \(-CreateTasks\)'
        $r.Output | Should -Match 'was not created: creating a task needs a PowerShell window run as administrator\. Nothing was changed\.'
        $r.Output | Should -Match 'Scheduled tasks'
        $quiet = Invoke-Entry @('-Mode', 'Status') $cfg
        $quiet.Exit | Should -Be 0 -Because $quiet.Output
        $quiet.Output | Should -Match 'No database yet'
        $quiet.Output | Should -Not -Match 'Scheduled tasks to create'
    }

    It 'with -CollectionIntervalHours: the command of the rhythm is shown in a window that is not an administrator, the parameter is listed as ignored where it does nothing, and another value is refused' -Skip:$script:Elevated {
        $cfg = New-HealthConfig 'entry-rhythm' -Health "    Health = @{`r`n        Tasks = @{ Names = @('Exchange Log Report - collect ZZ-$([guid]::NewGuid().ToString('N').Substring(0, 6))') }`r`n    }"
        (Invoke-Entry @('-Mode', 'Collect') $cfg).Exit | Should -Be 0
        $r = Invoke-Entry @('-mode', 'status', '-createtasks', '-collectionintervalhours', '4') $cfg
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'schtasks /Create /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect ZZ-[0-9a-f]{6}" /SC HOURLY /MO 4 /ST 00:00 /TR '
        $r.Output | Should -Match 'up to 4 hours old'
        $r.Output | Should -Not -Match 'ignored with'
        $s = Invoke-Entry @('-Mode', 'Status', '-CollectionIntervalHours', '4') $cfg
        $s.Exit | Should -Be 0 -Because $s.Output
        $s.Output | Should -Match '-CollectionIntervalHours ignored with -Mode Status: it sets the rhythm of the collection task that -CreateTasks creates: add -CreateTasks\.'
        $q = Invoke-Entry @('-Mode', 'Collect', '-CollectionIntervalHours', '4') $cfg
        $q.Exit | Should -Be 0 -Because $q.Output
        $q.Output | Should -Match '-CollectionIntervalHours ignored with -Mode Collect: used with -Mode Status -CreateTasks only\.'
        $bad = Invoke-Entry @('-Mode', 'Status', '-CreateTasks', '-CollectionIntervalHours', '5') $cfg
        $bad.Exit | Should -Not -Be 0
        $bad.Output | Should -Match '1.2.3.4.6.8.12.24'
        $bad.Output | Should -Not -Match 'Scheduled tasks to create'
    }
}

Describe 'The evidence of the EWS back end in the plan of a collection' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        $script:EwsSettings = Import-ExlConfiguration -Path (New-HealthConfig 'ews') -Root $script:Root
        function Invoke-EwsPlan([bool]$ResolveSids) {
            $global:ExlLogged = [Collections.Generic.List[string]]::new()
            $global:ExlEwsFolder = Join-Path $TestDrive 'no-ews-here'
            $global:ExlEwsHere = Join-Path $TestDrive 'ews-tracking'
            [void][IO.Directory]::CreateDirectory($global:ExlEwsHere)
            $settings = Import-ExlConfiguration -Path (New-HealthConfig 'ews' -Replace @{ 'ResolveSids            = $true' = "ResolveSids            = `$$ResolveSids" }) -Root $script:Root
            $settings.Collection.ResolveSids | Should -Be $ResolveSids
            Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlLogged.Add("$Level|$Message") }
            Mock -ModuleName ExchangeLogReport Write-ExlTableRow { }
            Mock -ModuleName ExchangeLogReport Write-ExlItem { }
            Mock -ModuleName ExchangeLogReport Get-ExlSources {
                @([pscustomobject]@{ Kind = 'Tracking'; Role = $null; Label = 'Tracking'; Folder = $global:ExlEwsHere; Filter = '*.log'; Recurse = $false; Optional = $false; Conditional = $false }
                    [pscustomobject]@{ Kind = 'EwsBackEnd'; Role = $null; Label = 'EWS back end'; Folder = $global:ExlEwsFolder; Filter = '*.log'; Recurse = $false; Optional = $true; Conditional = $true })
            }
            $store = Open-ExlStore -Settings $settings
            try {
                $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
                [void](& $script:Module { param($st, $s, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r 6>$null } $store $settings $run)
            }
            finally { $store.Dispose() }
            , @($global:ExlLogged)
        }
    }
    AfterAll { Remove-Variable ExlLogged, ExlEwsFolder, ExlEwsHere -Scope Global -ErrorAction SilentlyContinue }

    It 'plans the conditional source while security identifiers are resolved: the engine decides what is read, and a missing folder is information' {
        $log = Invoke-EwsPlan $true
        @($log | Where-Object { $_ -like 'INFO|*EWS back end: no folder*' }).Count | Should -Be 1
        @($log | Where-Object { $_ -like 'WARN|*EWS back end*' }).Count | Should -Be 0
    }

    It 'does not plan it when Collection.ResolveSids is off' {
        $log = Invoke-EwsPlan $false
        @($log | Where-Object { $_ -like '*EWS back end*' }).Count | Should -Be 0
    }

    It 'still warns of a missing folder of the other new logs' {
        $source = [IO.File]::ReadAllText((Join-Path $script:Root 'ExchangeLogReport.psm1'))
        $source | Should -Match "-in \`$script:AdditionalKinds -and \`$source\.Kind -ne 'EwsBackEnd'\) \{ 'WARN' \}"
    }

    It 'knows the kind of an unresolved SID named by the EWS back end, and does not report a mapping file entry against it' {
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        $global:ExlIdentityRows = @(
            , @('S-1-5-21-1111111111-2222222222-3333333333-1001', 'alice@contoso.example', 'resolved', 'ews-backend:alice@contoso.example=40', '', 40L, 1795000000000L)
            , @('S-1-5-21-1111111111-2222222222-3333333333-1002', '', 'ambiguous', 'ews-backend:a@contoso.example=2;ews-backend:b@contoso.example=2', '', 4L, 1795000000000L)
        )
        $store = [pscustomobject]@{}
        $store | Add-Member -MemberType ScriptMethod -Name Query -Value {
            param($sql, $p)
            if ($sql -match 'sqlite_master') { return [pscustomobject]@{ Rows = @(, @(1)) } }
            [pscustomobject]@{ Rows = $global:ExlIdentityRows }
        }
        $map = @{ 'S-1-5-21-1111111111-2222222222-3333333333-1001' = 'CONTOSO\zoe' }
        $settings = [pscustomobject]@{ Zone = [TimeZoneInfo]::Utc; Collection = [pscustomobject]@{ IdentityMap = $map } }
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
        & $script:Module { param($st, $s) Show-ExlIdentityStatus -Store $st -Settings $s 6>$null } $store $settings
        $global:ExlItems[0] | Should -Match '1 resolved \(ews-backend 1\), 0 unresolved, 1 ambiguous'
        @($global:ExlItems | Where-Object { $_ -match 'ambiguous, the logs name a@contoso\.example, b@contoso\.example' }).Count | Should -Be 1
        @($global:ExlItems | Where-Object { $_ -match 'Mapping file entry' }).Count | Should -Be 0
        Remove-Variable ExlItems, ExlIdentityRows -Scope Global
    }
}

Describe 'What Discover knows, from the engine' {
    BeforeEach { Set-FrenchCulture }
    BeforeAll {
        if (-not ('ExlFake.Directory' -as [type])) {
            Add-Type -TypeDefinition @'
namespace ExlFake {
    public class ImportResult { public string[] Messages = new string[0]; }
    public class StatusResult {
        public string[] Warnings = new string[0]; public string Json = "{}";
        public string ToJson() { return Json; }
    }
    public static class Directory {
        public static int ImportCalls, StatusCalls; public static string Folder; public static int MaxAge;
        public static string[] ImportMessages = new string[0]; public static string[] StatusWarnings = new string[0]; public static string StatusJson = "{}"; public static bool Fail;
        public static ImportResult Import(object store, string folder) { ImportCalls++; Folder = folder; if (Fail) throw new System.InvalidOperationException("import failed"); return new ImportResult { Messages = ImportMessages }; }
        public static StatusResult Status(object store, int maxAgeDays) { StatusCalls++; MaxAge = maxAgeDays; if (Fail) throw new System.InvalidOperationException("status failed"); return new StatusResult { Warnings = StatusWarnings, Json = StatusJson }; }
    }
}
'@
        }
        $script:Fake = 'ExlFake.Directory' -as [type]
        $script:Settings = Import-ExlConfiguration -Path (New-HealthConfig 'engine') -Root $script:Root
        $script:Settings | Add-Member -NotePropertyName PathsFile -NotePropertyValue 'C:\Tool\config\ExchangeLogReport.paths.psd1' -Force
        function Reset-Fake { $script:Fake::ImportCalls = 0; $script:Fake::StatusCalls = 0; $script:Fake::Fail = $false; $script:Fake::ImportMessages = @(); $script:Fake::StatusWarnings = @(); $script:Fake::StatusJson = '{}' }
    }

    It 'reads an engine line as a level and a text' {
        $split = { param($l) & $script:Module { param($x) Split-ExlEngineMessage $x } $l }
        (& $split 'WARN|The snapshot x could not be imported.').Level | Should -BeExactly 'WARN'
        (& $split 'warn|a|b').Text | Should -BeExactly 'a|b'
        (& $split 'INFO|Imported 1.').Level | Should -BeExactly 'INFO'
        (& $split 'no level').Text | Should -BeExactly 'no level'
        & $split '' | Should -BeNullOrEmpty
    }

    It 'imports the snapshots before the collection: the engine gets the store and the folder next to the paths file, a warning shows, the rest is logged' {
        Reset-Fake
        $script:Fake::ImportMessages = @('INFO|Discover snapshot 2026-11-20 imported: 3 rules.', 'WARN|The Discover snapshot x.json could not be imported: FormatException: bad.')
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Get-ExlDirectoryEngine { 'ExlFake.Directory' -as [type] }
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
        Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlItems.Add("log-$Level|$Message") }
        & $script:Module { param($st, $s) Import-ExlDirectorySnapshot -Store $st -Settings $s } ([pscustomobject]@{}) $script:Settings
        $script:Fake::ImportCalls | Should -Be 1
        $script:Fake::Folder | Should -BeExactly 'C:\Tool\config\discovery'
        @($global:ExlItems) | Should -Be @('log-INFO|Discover snapshot 2026-11-20 imported: 3 rules.', 'Warn|The Discover snapshot x.json could not be imported: FormatException: bad.')
        Remove-Variable ExlItems -Scope Global
    }

    It 'makes one warning of an import that fails, and does nothing without the engine type or the paths file' {
        Reset-Fake
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Write-ExlItem { $global:ExlItems.Add("$Status|$Text") }
        Mock -ModuleName ExchangeLogReport Get-ExlDirectoryEngine { 'ExlFake.Directory' -as [type] }
        $script:Fake::Fail = $true
        & $script:Module { param($st, $s) Import-ExlDirectorySnapshot -Store $st -Settings $s } ([pscustomobject]@{}) $script:Settings
        @($global:ExlItems).Count | Should -Be 1
        $global:ExlItems[0] | Should -Match '^Warn\|The Discover snapshots could not be imported: .*import failed'
        Reset-Fake
        $noPaths = [pscustomobject]@{ Collection = $script:Settings.Collection }
        & $script:Module { param($st, $s) Import-ExlDirectorySnapshot -Store $st -Settings $s } ([pscustomobject]@{}) $noPaths
        Mock -ModuleName ExchangeLogReport Get-ExlDirectoryEngine { $null }
        & $script:Module { param($st, $s) Import-ExlDirectorySnapshot -Store $st -Settings $s } ([pscustomobject]@{}) $script:Settings
        $script:Fake::ImportCalls | Should -Be 0
        Remove-Variable ExlItems -Scope Global
    }

    It 'takes the Discover entry of the health from one call of the engine, with a case for each warning' {
        Reset-Fake
        $script:Fake::StatusJson = '{"lastUtc":"2026-11-10T08:00:00Z","ageDays":10,"stale":false,"unknown":["Rule X","Connector Y"]}'
        $script:Fake::StatusWarnings = @('The logs name 2 connectors or transport rules that the last Discover does not know: Rule X, Connector Y. Run `.\Run-Collector.cmd -Mode Discover` again.', 'Discover could not read the Edge servers: your account may not run that command. The reports work without them.', 'Something else.')
        Mock -ModuleName ExchangeLogReport Get-ExlDirectoryEngine { 'ExlFake.Directory' -as [type] }
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { foreach ($n in $Name) { [pscustomobject]@{ Name = $n; Found = $false; Readable = $true; Enabled = $false; LastRunUtc = $null; NextRunUtc = $null; LastResult = $null; Account = $null; IntervalSeconds = $null } } }
        $h = & $script:Module { param($s, $st) Get-ExlHostHealth -Settings $s -Store $st -Collecting } $script:Settings ([pscustomobject]@{})
        $script:Fake::StatusCalls | Should -Be 1
        $script:Fake::MaxAge | Should -Be 30
        $h.Discover.lastUtc | Should -BeExactly '2026-11-10T08:00:00Z'
        $h.Discover.ageDays | Should -Be 10
        @($h.Discover.unknown) | Should -Be @('Rule X', 'Connector Y')
        @($h.Discover.messages | ForEach-Object { $_['case'] }) | Should -Be @('UnknownObjects', 'NotRead', 'Directory')
        ($h.Json | ConvertFrom-Json).discover.messages[0].case | Should -BeExactly 'UnknownObjects'
    }

    It 'falls back to its own reading when the engine cannot answer, with one line in the log file' {
        Reset-Fake
        $script:Fake::Fail = $true
        $global:ExlItems = [Collections.Generic.List[string]]::new()
        Mock -ModuleName ExchangeLogReport Get-ExlDirectoryEngine { 'ExlFake.Directory' -as [type] }
        Mock -ModuleName ExchangeLogReport Write-ExlLog { $global:ExlItems.Add("log-$Level|$Message") }
        Mock -ModuleName ExchangeLogReport Read-ExlScheduledTask { @() }
        $h = & $script:Module { param($s, $st) Get-ExlHostHealth -Settings $s -Store $st -Collecting } $script:Settings ([pscustomobject]@{ })
        @($global:ExlItems | Where-Object { $_ -like 'log-WARN|What Discover knows could not be read from the database*' }).Count | Should -Be 1
        $h.Discover.messages[0].case | Should -BeExactly 'NoDirectory'
        Remove-Variable ExlItems -Scope Global
    }

    It 'imports in a collection after the run starts, and asks the engine once per run for the health' {
        $entry = [IO.File]::ReadAllText($script:Entry)
        $entry | Should -Match '(?s)\$runId = \$store\.StartRun.*?Import-ExlDirectorySnapshot -Store \$store -Settings \$settings'
        ([regex]::Matches($entry, 'Get-ExlHostHealth')).Count | Should -Be 1
    }

    It 'imports a real snapshot file and answers from it (runs when the engine has the directory import)' {
        if (-not ('ExchangeLogReport.DiscoverDirectory' -as [type])) { Set-ItResult -Skipped -Because 'the engine has no directory import yet'; return }
        $dir = Join-Path $TestDrive 'real-discover'
        $paths = Join-Path $dir 'config\ExchangeLogReport.paths.psd1'
        $folder = Join-Path $dir 'config\discovery'
        [void][IO.Directory]::CreateDirectory($folder)
        $taken = [datetime]::UtcNow.AddDays(-2)
        $json = '{"schema":1,"takenUtc":"' + $taken.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture) + '","by":"CONTOSO\\admin","via":"test","transportRules":[{"guid":"00000000-0000-0000-0000-000000000001","name":"Rule one","state":"Enabled","mode":"Enforce","priority":0}],"sendConnectors":[],"edgeServers":[]}'
        [IO.File]::WriteAllText((Join-Path $folder ('ExchangeLogReport.directory.{0}.json' -f $taken.ToString("yyyyMMdd'T'HHmmss'Z'", [Globalization.CultureInfo]::InvariantCulture))), $json)
        $settings = Import-ExlConfiguration -Path (New-HealthConfig 'real-discover-db') -Root $script:Root
        $settings | Add-Member -NotePropertyName PathsFile -NotePropertyValue $paths -Force
        $store = Open-ExlStore -Settings $settings
        try {
            & $script:Module { param($st, $s) Import-ExlDirectorySnapshot -Store $st -Settings $s 6>$null } $store $settings
            $h = & $script:Module { param($s, $st) Get-ExlHostHealth -Settings $s -Store $st -Collecting } $settings $store
            $h.Discover.ageDays | Should -Be 2
            $h.Discover.stale | Should -BeFalse
            $h.Discover.lastUtc | Should -Match '^\d{4}-\d{2}-\d{2}T'
            @($h.Discover.messages | Where-Object { $_['case'] -eq 'NoDirectory' }).Count | Should -Be 0
        }
        finally { $store.Dispose() }
    }
}
