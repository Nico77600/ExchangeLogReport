#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The host side of the performance counters: the sources of the configuration, the stage of the collection that reads them and the line of the status. The engine is tested in Collect.Counters.Tests.ps1.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-counters-host-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Collector = [ExchangeLogReport.CounterCollector]
    $script:Statics = [Reflection.BindingFlags]'NonPublic,Static'
    function New-Case {
        $dir = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 10))
        [void][IO.Directory]::CreateDirectory($dir)
        [pscustomobject]@{ Dir = $dir; Store = [ExchangeLogReport.Store]::new((Join-Path $dir 'db.sqlite'), $false, 'synthetic') }
    }
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The host' {
    BeforeAll {
        $script:Module = Get-Module ExchangeLogReport
        function New-HostSettings([bool]$On, [object[]]$Servers, [bool]$Databases = $true) {
            [pscustomobject]@{ Sources = [pscustomobject]@{ PerformanceCounters = $On; PerformanceCounterDatabases = $Databases }; Servers = $Servers; Zone = [TimeZoneInfo]::Utc }
        }
        function Get-Counted { [pscustomobject]@{ Listings = $script:Collector.GetField('Listings', $script:Statics).GetValue($null); Opened = $script:Collector.GetField('FilesOpened', $script:Statics).GetValue($null) } }
    }

    It 'lists no folder and reads no file while the source is off' {
        $case = New-Case
        try {
            $before = Get-Counted
            $result = Invoke-ExlCounterCollection -Store $case.Store -Settings (New-HostSettings $false @([pscustomobject]@{ Name = 'SRV1'; Role = 'Mailbox' }, [pscustomobject]@{ Name = 'SRV2'; Role = 'Edge' }))
            $result.Servers | Should -Be 0
            $result.Warnings | Should -Be 0
            $after = Get-Counted
            $after.Listings | Should -Be $before.Listings
            $after.Opened | Should -Be $before.Opened
            [long]$case.Store.Scalar('SELECT COUNT(*) FROM source_file;', $null) | Should -Be 0
        } finally { $case.Store.Dispose() }
    }

    It 'asks each server when the source is on, and a name that is not a server name is a warning and lists nothing' {
        $case = New-Case
        try {
            $before = Get-Counted
            $result = Invoke-ExlCounterCollection -Store $case.Store -Settings (New-HostSettings $true @([pscustomobject]@{ Name = 'bad\name'; Role = 'Mailbox' }))
            $result.Servers | Should -Be 1
            $result.Warnings | Should -Be 1
            (Get-Counted).Listings | Should -Be $before.Listings
        } finally { $case.Store.Dispose() }
    }

    It 'gives the engine the retention of the queue history (Storage) of the configuration, which is a dictionary' {
        $case = New-Case
        try {
            $global:ExlAsked = @{}
            Mock -ModuleName ExchangeLogReport Set-ExlOption { $global:ExlAsked[$Name] = $Value; $true }
            $settings = [ordered]@{ Sources = [pscustomobject]@{ PerformanceCounters = $true; PerformanceCounterDatabases = $true }; Servers = @([pscustomobject]@{ Name = 'bad\name'; Role = 'Mailbox' })
                Storage = [ordered]@{ QueueRetentionDays = 30; QueueDetailRetentionDays = 7 }; Zone = [TimeZoneInfo]::Utc }
            $now = 1795000000000
            [void](Invoke-ExlCounterCollection -Store $case.Store -Settings $settings -NowMs $now)
            $global:ExlAsked['QueueCutoffMs'] | Should -Be ($now - 30L * 86400000)
            $global:ExlAsked['QueueDetailCutoffMs'] | Should -Be ($now - 7L * 86400000)
        } finally { $case.Store.Dispose(); Remove-Variable ExlAsked -Scope Global }
    }

    It 'shows one line per server: the age of the newest sample, or no measurement, and says when the source is off' {
        $case = New-Case
        try {
            $servers = @([pscustomobject]@{ Name = 'SRV1' }, [pscustomobject]@{ Name = 'SRV2' })
            $newest = [DateTimeOffset]::UtcNow.AddMinutes(-12).ToUnixTimeMilliseconds()
            $case.Store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv1','$newest');")
            $case.Store.Exec("INSERT INTO perf_stat_hour(hour_ms,server,counter,instance,n,sum,min,max) VALUES($($newest - $newest % 3600000),'SRV1',1,0,1,1,1,1);")
            $status = { param($store, $settings) Show-ExlCounterStatus -Store $store -Settings $settings }
            $on = (& $script:Module $status $case.Store (New-HostSettings $true $servers) 6>&1 | Out-String)
            $on | Should -BeLike '*SRV1: newest sample 12 min*newest hour stored*'
            $on | Should -BeLike '*SRV2: no measurement*'
            $off = (& $script:Module $status $case.Store (New-HostSettings $false $servers) 6>&1 | Out-String)
            $off | Should -BeLike '*not collected*Sources.PerformanceCounters is off*'
            $off | Should -Not -BeLike '*SRV1*'
        } finally { $case.Store.Dispose() }
    }

    It 'names the time zone of the report next to the newest hour stored, so that it can be compared with the clock of the server: <Label>' -ForEach @(
        @{ Hours = 1.0; Label = 'UTC+01:00'; Local = '2026-12-03 07:00' }
        @{ Hours = 0.0; Label = 'UTC+00:00'; Local = '2026-12-03 06:00' }
        @{ Hours = -5.5; Label = 'UTC-05:30'; Local = '2026-12-03 00:30' }
    ) {
        $case = New-Case
        try {
            $hour = [DateTimeOffset]::new(2026, 12, 3, 6, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
            $newest = [DateTimeOffset]::UtcNow.AddMinutes(-12).ToUnixTimeMilliseconds()
            $case.Store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv1','$newest');")
            $case.Store.Exec("INSERT INTO perf_stat_hour(hour_ms,server,counter,instance,n,sum,min,max) VALUES($hour,'SRV1',1,0,1,1,1,1);")
            $settings = New-HostSettings $true @([pscustomobject]@{ Name = 'SRV1' })
            $settings.Zone = [TimeZoneInfo]::CreateCustomTimeZone('Test', [TimeSpan]::FromHours($Hours), 'Test', 'Test')
            $status = { param($store, $settings) Show-ExlCounterStatus -Store $store -Settings $settings }
            $text = (& $script:Module $status $case.Store $settings 6>&1 | Out-String)
            $text | Should -BeLike "*newest hour stored $Local ($Label, the time zone of the report)*"
        } finally { $case.Store.Dispose() }
    }
}
