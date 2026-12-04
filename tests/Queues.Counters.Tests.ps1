#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The queue history of a server that is measured by the performance counters of its collector set: which source an hour of a server is read from (the queue log, then the counters,
# then the performance log; never two for one hour), what the queue views say of it, and the back pressure that the counters measured on an Edge Transport server. The rows are
# written by hand (tests\support\HealthFixtures.ps1); the references are worked out here.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    . (Join-Path $PSScriptRoot 'support\HealthFixtures.ps1')
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-queues-counters-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Origin = $script:HealthOrigin
    $script:Hour = $script:HealthHour
    $script:End = $script:Origin + 12 * $script:Hour
    $script:Count = 0
    $script:Log = 1; $script:Performance = 2; $script:Counters = 5

    function Open-Db([string]$Path) { [ExchangeLogReport.Store]::new($Path, $false, 'synthetic') }
    function New-Db { $script:Count++; New-HealthStore (Join-Path $script:Work "db$script:Count.sqlite") }
    # One hour of one queue metric of one source: the highest value is Max, the average half of it.
    function Add-QueueHour($Store, [int]$Hour, [string]$Server, [int]$Source, [int]$Metric, [double]$Max) {
        Add-HealthRows $Store 'queue_stat_hour' 'hour_ms,server,metric,source,n,sum,min,max,hist' @(, @(($script:Origin + $Hour * $script:Hour), $Server, $Metric, $Source, 60, ($Max / 2 * 60), 0, $Max, $null))
    }
    function Add-QueueFive($Store, [int]$Minute, [string]$Server, [int]$Source, [int]$Metric, [double]$Max) {
        Add-HealthRows $Store 'queue_stat_5m' 'bucket_ms,server,metric,source,n,sum,min,max' @(, @(($script:Origin + $Minute * 60000L), $Server, $Metric, $Source, 5, ($Max * 5), $Max, $Max))
    }
    function Get-Ext([string]$Path, [string[]]$Servers, [bool]$Edge = $false, [string[]]$EdgeServers = @()) {
        (Get-HealthReportExt -Path $Path -Start $script:Origin -End $script:End -Configured $Servers -Servers $Servers -Edge $Edge -EdgeServers $EdgeServers -Work $script:Work).Ext
    }
    function Find-Server($Answer, [string]$Name) { $Answer['servers'] | Where-Object { $_['server'] -eq $Name } | Select-Object -First 1 }
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The source of the queue history of a server, hour by hour' {
    BeforeAll {
        # EDGE01: counters for hours 0 to 3 (highest 10 20 30 40), the performance log for hours 2 to 5 (100 200 300 400): the hours 2 and 3 belong to the counters.
        # MBX01: a queue log for hours 0 and 1, counters for hours 0 to 5, the performance log for hours 3 to 5: the queue log has it all.
        # EDGE02: counters only. MBX03: the performance log only. MBX04: counters for hours 0 and 1 (5 6), the performance log for hours 1 and 2 (900 90).
        $path = New-Db
        $store = Open-Db $path
        try {
            foreach ($h in 0..3) { Add-QueueHour $store $h 'EDGE01' $script:Counters 15 (10 * ($h + 1)) }
            foreach ($h in 2..5) { Add-QueueHour $store $h 'EDGE01' $script:Performance 15 (100 * ($h - 1)) }
            Add-QueueHour $store 1 'EDGE01' $script:Counters 3 7
            Add-QueueHour $store 1 'EDGE01' $script:Performance 3 70
            Add-QueueHour $store 1 'EDGE01' $script:Counters 2 3
            Add-QueueHour $store 1 'EDGE01' $script:Performance 2 9
            foreach ($h in 0..1) { Add-QueueHour $store $h 'MBX01' $script:Log 1 (50 + $h) }
            foreach ($h in 0..5) { Add-QueueHour $store $h 'MBX01' $script:Counters 15 (200 + $h) }
            foreach ($h in 3..5) { Add-QueueHour $store $h 'MBX01' $script:Performance 15 (300 + $h) }
            foreach ($h in 0..2) { Add-QueueHour $store $h 'EDGE02' $script:Counters 15 (80 - $h) }
            foreach ($h in 0..2) { Add-QueueHour $store $h 'MBX03' $script:Performance 15 (70 - $h) }
            Add-QueueHour $store 0 'MBX04' $script:Counters 15 5
            Add-QueueHour $store 1 'MBX04' $script:Counters 15 6
            Add-QueueHour $store 1 'MBX04' $script:Performance 15 900
            Add-QueueHour $store 2 'MBX04' $script:Performance 15 90
            foreach ($minute in 0, 5, 60, 65, 120) { Add-QueueFive $store $minute 'EDGE01' $script:Counters 15 ($minute + 1) }
            foreach ($minute in 60, 65, 120, 125, 180) { Add-QueueFive $store $minute 'EDGE01' $script:Performance 15 ($minute + 500) }
            foreach ($table in 'message_rollup_dirty', 'smtp_client_pending', 'smtp_client_dirty', 'mail_flow_dirty', 'smtp_tls_dirty', 'mail_stat_dirty') { $store.Exec("DELETE FROM $table;") }
        } finally { $store.Dispose() }
        $script:EdgeExt = Get-Ext $path @('EDGE01') $true @('EDGE01')
        $script:MixedExt = Get-Ext $path @('MBX01', 'EDGE02', 'MBX03', 'MBX04')
    }

    It 'reads an hour of a server that has no queue log from the counters first and from the performance log for the other hours' {
        $entry = Find-Server $script:EdgeExt['queues'] 'EDGE01'
        $entry['measured'] | Should -BeTrue
        @($entry['hourly'] | ForEach-Object { [double]$_[2] }) | Should -Be @(10, 20, 30, 40, 300, 400)
        $entry['source'] | Should -Be $script:Counters
        @($entry['sources']) | Should -Be @($script:Counters, $script:Performance)
    }

    It 'draws the five-minute figures of an hour from the source of that hour, and the highest poison queue from the same hours' {
        $entry = Find-Server $script:EdgeExt['queues'] 'EDGE01'
        # hours 1 and 2 have both: the counters win; hour 3 is an hour of the counters (its total), so the figure of the performance log at minute 180 is not drawn
        @($entry['fine'] | ForEach-Object { [double]$_[2] }) | Should -Be @(1, 6, 61, 66, 121)
        $entry['poisonMax'] | Should -Be 3
    }

    It 'gives the peaks of an hour from the source of that hour' {
        $entry = Find-Server $script:EdgeExt['queues'] 'EDGE01'
        $at = { param($h) ($script:Origin + $h * $script:Hour) / 1000 }
        # hour 1 is read from the counters (highest 20): its submission queue is the 7 of the counters, not the 70 of the performance log; hour 4 is read from the performance log, which has none
        (@($entry['peaks'] | Where-Object { $_['hour'] -eq (& $at 1) })[0])['max'] | Should -Be 20
        (@($entry['peaks'] | Where-Object { $_['hour'] -eq (& $at 1) })[0])['submission'] | Should -Be 7
        (@($entry['peaks'] | Where-Object { $_['hour'] -eq (& $at 4) })[0])['max'] | Should -Be 300
        (@($entry['peaks'] | Where-Object { $_['hour'] -eq (& $at 4) })[0])['submission'] | Should -BeNullOrEmpty
    }

    It 'reads every hour of a server that has a queue log from it, whatever the counters and the performance log hold, and says nothing of other sources' {
        $entry = Find-Server $script:MixedExt['queues'] 'MBX01'
        @($entry['hourly'] | ForEach-Object { [double]$_[2] }) | Should -Be @(50, 51)
        $entry['source'] | Should -Be $script:Log
        $entry.ContainsKey('sources') | Should -BeFalse
    }

    It 'keeps the source of a server that has one only, and does not list sources for it' {
        $edge = Find-Server $script:MixedExt['queues'] 'EDGE02'
        $edge['source'] | Should -Be $script:Counters
        $edge.ContainsKey('sources') | Should -BeFalse
        @($edge['hourly'] | ForEach-Object { [double]$_[2] }) | Should -Be @(80, 79, 78)
        $perf = Find-Server $script:MixedExt['queues'] 'MBX03'
        $perf['source'] | Should -Be $script:Performance
        $perf.ContainsKey('sources') | Should -BeFalse
    }

    It 'gives the Mail flow overview the highest queue of the hours it reads, one source for an hour' {
        $tile = $script:MixedExt['views']['mail']['tiles']['highestQueue']
        # MBX01 205 (queue log: 51), EDGE02 80, MBX03 70, MBX04 90 (counters 5 and 6, the performance log for hour 2 only): the queue log of MBX01 reads 51
        $tile['value'] | Should -Be 90
        $tile['server'] | Should -Be 'MBX04'
        $tile['hour'] | Should -Be (($script:Origin + 2 * $script:Hour) / 1000)
    }
}
