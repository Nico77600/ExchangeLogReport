#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
# A collection that runs every few hours, or once a day, reads the same log lines as the hourly ones: the read position of each file and the plan of the
# files that are new since the last run do not depend on the time between two runs.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:Fields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data,transport-traffic-type,log-id,schema-version'
    $script:Head = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', '#Date: 2026-11-19T10:00:00.100Z', "#Fields: $script:Fields")

    function New-Setup {
        param([string]$Name, [string]$Tracking, [hashtable]$Collection = @{})
        $dir = Join-Path $TestDrive $Name
        [void][IO.Directory]::CreateDirectory($dir)
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $servers = "Servers = @(`r`n        @{ Name = 'EXCH01'; MessageTrackingPath = '$Tracking' }`r`n    )"
        $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', $servers.Replace('$', '$$'))
        foreach ($k in 'HttpProxy', 'IisFrontEnd', 'MapiBackEnd', 'EasBackEnd', 'QueueLog', 'ConnectivityLog', 'SmtpReceive', 'SmtpSend') { $text = [regex]::Replace($text, "(?m)^(\s+$k\s+= )\`$true", '${1}$false') }
        $text = $text.Replace("TransportRoles  = @('FrontEnd', 'Hub', 'Mailbox')", "TransportRoles  = @('FrontEnd')")
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'")
        $text = $text.Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0').Replace('RetentionDays       = 60', 'RetentionDays       = 3650')
        foreach ($k in $Collection.Keys) { $text = [regex]::Replace($text, "(?m)^(\s+$k\s+=\s)[^#\r\n]*", { param($m) $m.Groups[1].Value + $Collection[$k] + ' ' }) }
        $config = Join-Path $dir 'test.config.psd1'
        [IO.File]::WriteAllText($config, $text, [Text.UTF8Encoding]::new($true))
        return Import-ExlConfiguration -Path $config -Root $script:Root
    }

    function Invoke-Collect($Settings) {
        $store = Open-ExlStore -Settings $Settings
        try {
            $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
            $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r -Servers @($s.Servers[0]) 6>$null } $Settings $store $run
            $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
            return $result
        } finally { $store.Dispose() }
    }

    function Read-Rows($Settings, [string]$Sql) {
        $store = Open-ExlStore -Settings $Settings -ReadOnly
        try { return , $store.Query($Sql, $null).Rows } finally { $store.Dispose() }
    }

    function New-Line([datetime]$Time, [string]$Id) {
        $values = @{
            'date-time' = $Time.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv); 'server-ip' = '10.20.0.11'; 'server-hostname' = 'exch01.contoso.com'; 'source-context' = 'Transport Rule Agent'
            'source' = 'AGENT'; 'event-id' = 'AGENTINFO'; 'internal-message-id' = '14070611'; 'message-id' = "<$Id@fabrikam.example>"; 'network-message-id' = 'a2d77241-6548-fd8d-dfbf-0d9b222252d8'
            'recipient-address' = 'alice@contoso.com'; 'total-bytes' = '4096'; 'recipient-count' = '1'; 'message-subject' = 'Fixture message'; 'sender-address' = 'partner@fabrikam.example'
            'return-path' = 'partner@fabrikam.example'; 'directionality' = 'Incoming'; 'transport-traffic-type' = 'Email'; 'log-id' = [guid]::NewGuid().ToString(); 'schema-version' = '15.02.1544.004'
        }
        return ($script:Fields.Split(',') | ForEach-Object { [string]$values[$_] }) -join ','
    }

    # A tracking log of $Count lines, one every 30 seconds from $First, written at the time of its last line.
    function Write-Log([string]$Folder, [string]$Name, [datetime]$First, [int]$Count, [string]$Prefix) {
        [void][IO.Directory]::CreateDirectory($Folder)
        $path = Join-Path $Folder $Name
        $lines = 0..($Count - 1) | ForEach-Object { New-Line $First.AddSeconds(30 * $_) "$Prefix-$_" }
        [IO.File]::WriteAllText($path, (($script:Head + $lines) -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        [IO.File]::SetLastWriteTimeUtc($path, $First.AddSeconds(30 * ($Count - 1)))
        return $path
    }

    function Add-Lines([string]$Path, [datetime]$First, [int]$Count, [string]$Prefix) {
        $lines = 0..($Count - 1) | ForEach-Object { New-Line $First.AddSeconds(30 * $_) "$Prefix-$_" }
        [IO.File]::AppendAllText($Path, ($lines -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        [IO.File]::SetLastWriteTimeUtc($Path, $First.AddSeconds(30 * ($Count - 1)))
    }

    function Get-Ids($Settings) { @((Read-Rows $Settings 'SELECT message_id FROM message_event ORDER BY message_id') | ForEach-Object { $_[0] }) }
}

Describe 'A collection after a gap of 24 hours' {
    BeforeAll {
        $script:Now = [datetime]::UtcNow
        $script:Folder = Join-Path $TestDrive 'gap-logs'
        # The state before the gap: one log read to its end by the run of 30 hours ago.
        $script:Base = Write-Log $script:Folder 'MSGTRK-base-1.LOG' $script:Now.AddHours(-31) 10 'base'
        $script:Settings = New-Setup -Name 'gap' -Tracking $script:Folder -Collection @{ BackfillDays = 2 }
        $script:First = Invoke-Collect $script:Settings
        $script:RowsAfterFirst = (Read-Rows $script:Settings 'SELECT COUNT(*) FROM message_event')[0][0]
        # The gap: the log that was open gets more lines, and Exchange writes 24 new logs, one per hour, the last one closed just before the run.
        Add-Lines $script:Base $script:Now.AddHours(-30) 5 'base-more'
        foreach ($hour in 1..24) { [void](Write-Log $script:Folder ("MSGTRK-h{0:00}-1.LOG" -f $hour) $script:Now.AddHours($hour - 25).AddMinutes(1) 7 ("h{0:00}" -f $hour)) }
        $script:Second = Invoke-Collect $script:Settings
    }

    It 'reads the first collection as it is' {
        $script:First.Errors | Should -Be 0
        $script:First.Files | Should -Be 1
        $script:RowsAfterFirst | Should -Be 10
    }

    It 'reads the end of the log that was open and the 24 new logs, and nothing is lost' {
        $script:Second.Errors | Should -Be 0
        $script:Second.Files | Should -Be 25
        (Read-Rows $script:Settings 'SELECT COUNT(*) FROM message_event')[0][0] | Should -Be (10 + 5 + 24 * 7)
        @(Get-Ids $script:Settings | Select-Object -Unique).Count | Should -Be (10 + 5 + 24 * 7)
    }

    It 'reads nothing more at the next run' {
        $third = Invoke-Collect $script:Settings
        $third.Files | Should -Be 0
        $third.Lines | Should -Be 0
        (Read-Rows $script:Settings 'SELECT COUNT(*) FROM message_event')[0][0] | Should -Be (10 + 5 + 24 * 7)
    }

    It 'stores what one collection of the whole tree stores' {
        $once = New-Setup -Name 'gap-once' -Tracking $script:Folder -Collection @{ BackfillDays = 2 }
        $result = Invoke-Collect $once
        $result.Files | Should -Be 25
        Get-Ids $once | Should -Be (Get-Ids $script:Settings)
    }

    It 'does not read a new log whose last line is older than Collection.BackfillDays, which is why the command warns when that value is not longer than the rhythm' {
        $folder = Join-Path $TestDrive 'edge-logs'
        [void](Write-Log $folder 'MSGTRK-first-1.LOG' $script:Now.AddHours(-2) 4 'first')
        $settings = New-Setup -Name 'edge' -Tracking $folder -Collection @{ BackfillDays = 1 }
        (Invoke-Collect $settings).Files | Should -Be 1
        [void](Write-Log $folder 'MSGTRK-late-1.LOG' $script:Now.AddHours(-25) 4 'late')
        [void](Write-Log $folder 'MSGTRK-recent-1.LOG' $script:Now.AddHours(-23) 4 'recent')
        (Invoke-Collect $settings).Files | Should -Be 1
        (Read-Rows $settings 'SELECT COUNT(*) FROM message_event')[0][0] | Should -Be 8
    }
}