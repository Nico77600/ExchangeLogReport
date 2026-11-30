#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
# The custom-data field of the agent events of message tracking: only the rule identifier, the action and the mode of the transport rule entries
# are kept (message_event.custom_data, at most 400 characters), and nothing else of the field.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:Results = Join-Path $PSScriptRoot 'fixtures\Results'
    $script:Collector = [ExchangeLogReport.Collector]
    $script:Static = [Reflection.BindingFlags]'NonPublic,Static'
    $script:Fields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data,transport-traffic-type,log-id,schema-version'
    $script:Rule = '4faae377-6649-1c30-b880-ab56bcb15b2b'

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
        $text = $text.Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0').Replace('BackfillDays           = 14', 'BackfillDays           = 365').Replace('RetentionDays       = 60', 'RetentionDays       = 3650')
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

    function Read-Value($Settings, [string]$Sql) { $rows = Read-Rows $Settings $Sql; if ($rows.Count) { $rows[0][0] } }

    function Get-IsoTime([datetime]$Time) { $Time.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv) }

    function ConvertTo-Cell([string]$Value) { if ($Value -match '[,"]') { '"' + $Value.Replace('"', '""') + '"' } else { $Value } }

    # One tracking line with the fields of $script:Fields (or of the header given).
    function New-TrackingLine {
        param([datetime]$Time, [string]$Source = 'AGENT', [string]$Event = 'AGENTINFO', [string]$Id = 'tracking-1', [string]$Custom = '', [string]$Recipient = 'alice@contoso.com', [string[]]$Header = $script:Fields.Split(','))
        $values = @{
            'date-time' = (Get-IsoTime $Time); 'server-ip' = '10.20.0.11'; 'server-hostname' = 'exch01.contoso.com'; 'source-context' = 'Transport Rule Agent'; 'source' = $Source; 'event-id' = $Event
            'internal-message-id' = '14070611'; 'message-id' = "<$Id@fabrikam.example>"; 'network-message-id' = 'a2d77241-6548-fd8d-dfbf-0d9b222252d8'; 'recipient-address' = $Recipient
            'total-bytes' = '4096'; 'recipient-count' = '1'; 'message-subject' = 'Fixture message'; 'sender-address' = 'partner@fabrikam.example'; 'return-path' = 'partner@fabrikam.example'
            'directionality' = 'Incoming'; 'custom-data' = $Custom; 'transport-traffic-type' = 'Email'; 'log-id' = [guid]::NewGuid().ToString(); 'schema-version' = '15.02.1544.004'
        }
        return ($Header | ForEach-Object { ConvertTo-Cell ([string]$values[$_]) }) -join ','
    }

    function Write-TrackingLog([string]$Folder, [string]$Name, [string[]]$Lines, [string]$Fields = $script:Fields) {
        [void][IO.Directory]::CreateDirectory($Folder)
        $path = Join-Path $Folder $Name
        $head = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', '#Date: 2026-11-19T10:00:00.100Z', "#Fields: $Fields")
        [IO.File]::WriteAllText($path, (($head + $Lines) -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        return $path
    }

    function Get-RuleData([string]$Text) { $script:Collector.GetMethod('RuleDataOf', $script:Static).Invoke($null, @($Text)) }
}

Describe 'Rule data of a custom-data field' {
    It 'keeps the rule identifier, the action and the mode of a transport rule entry' {
        Get-RuleData "S:TRA=ETR|ruleId=$($script:Rule)|st=2026-11-19T09:00:00.000Z|action=RejectMessage|sev=0|mode=Enforce" | Should -Be "ruleId=$($script:Rule);action=RejectMessage;mode=Enforce"
    }

    It 'leaves the other entries of the field out' {
        Get-RuleData "S:DeliveryPriority=Normal;S:TRA=ETR|ruleId=$($script:Rule)|st=2026-11-19T09:00:00.000Z|action=SetHeader|sev=2|mode=Audit;S:AccountForest=contoso.example;S:Secret=ruleId=12" |
            Should -Be "ruleId=$($script:Rule);action=SetHeader;mode=Audit"
        Get-RuleData 'S:DeliveryPriority=Normal;S:AccountForest=contoso.example' | Should -BeNullOrEmpty
    }

    It 'reads names and prefixes in any letter case' {
        Get-RuleData "s:tra=etr|RULEID=$($script:Rule)|ACTION=Quarantine|Mode=Enforce" | Should -Be "ruleId=$($script:Rule);action=Quarantine;mode=Enforce"
        Get-RuleData "TRA=ETR|ruleid=abc-1" | Should -Be 'ruleId=abc-1'
    }

    It 'keeps every rule entry of the field, separated by a bar' {
        Get-RuleData "S:TRA=ETR|ruleId=aaa|action=SetHeader|mode=Enforce;S:TRA=ETR|ruleId=bbb|action=RejectMessage|mode=Audit" | Should -Be 'ruleId=aaa;action=SetHeader;mode=Enforce|ruleId=bbb;action=RejectMessage;mode=Audit'
    }

    It 'ignores an entry without a rule identifier and a field without any' {
        Get-RuleData 'S:TRA=ETR|action=RejectMessage|mode=Enforce' | Should -BeNullOrEmpty
        Get-RuleData 'S:Other=ruleId=abc' | Should -BeNullOrEmpty
        Get-RuleData '' | Should -BeNullOrEmpty
        Get-RuleData $null | Should -BeNullOrEmpty
    }

    It 'leaves out a value that is not a name, and a name longer than its limit' {
        Get-RuleData 'S:TRA=ETR|ruleId=abc|action="Reject;Message"|mode=Enforce' | Should -Be 'ruleId=abc'
        Get-RuleData 'S:TRA=ETR|ruleId=abc|action=<b>x</b>|mode=Enf0rce' | Should -Be 'ruleId=abc'
        Get-RuleData "S:TRA=ETR|ruleId=ab`u{7}c|action=Reject" | Should -BeNullOrEmpty
        Get-RuleData ('S:TRA=ETR|ruleId=' + ('a' * 65)) | Should -BeNullOrEmpty
        Get-RuleData ('S:TRA=ETR|ruleId=' + ('a' * 64) + '|action=' + ('b' * 65) + '|mode=' + ('c' * 33)) | Should -Be ('ruleId=' + ('a' * 64))
        Get-RuleData 'S:TRA=ETR|ruleId=abc def|action=Reject' | Should -BeNullOrEmpty
        Get-RuleData 'S:TRA=ETR|ruleId= abc |action= Reject | mode = Enforce ' | Should -Be 'ruleId=abc;action=Reject;mode=Enforce'
    }

    It 'is cut at the cap, on a whole entry' {
        $entry = "S:TRA=ETR|ruleId=$($script:Rule)|st=2026-11-19T09:00:00.000Z|action=RejectMessage|sev=0|mode=Enforce"
        $result = Get-RuleData ((1..30 | ForEach-Object { $entry }) -join ';')
        $result.Length | Should -BeLessOrEqual 400
        ($result -split '\|').Count | Should -Be 5
        ($result -split '\|') | ForEach-Object { $_ | Should -Be "ruleId=$($script:Rule);action=RejectMessage;mode=Enforce" }
    }

    It 'does not read further than its scan limit, nor spend time on a field without a rule' {
        Get-RuleData ('x' * 1MB) | Should -BeNullOrEmpty
        Get-RuleData (('S:A=b;' * 200000) + 'S:TRA=ETR|ruleId=abc') | Should -BeNullOrEmpty
        Get-RuleData (('|' * 1MB) + 'ruleId=') | Should -BeNullOrEmpty
        Get-RuleData ('S:TRA=ETR|' * 100000 + 'ruleId=abc') | Should -BeNullOrEmpty
    }
}

Describe 'Rule data of the tracking fixtures' {
    BeforeAll {
        $script:Folder = Join-Path $TestDrive 'rule-logs'
        [void][IO.Directory]::CreateDirectory($script:Folder)
        Copy-Item (Join-Path $script:Results 'r-rejected-by-transport-rule\EXCH01\MSGTRK2026111910-1.LOG') $script:Folder
        $script:Settings = New-Setup -Name 'rule' -Tracking $script:Folder
        $script:Result = Invoke-Collect $script:Settings
    }

    It 'keeps the rule of the agent event and nothing on the other events' {
        $script:Result.Errors | Should -Be 0
        $rows = Read-Rows $script:Settings 'SELECT event_id, source, custom_data FROM message_event ORDER BY time_ms'
        $rows.Count | Should -Be 3
        $rows[1][0] | Should -Be 'AGENTINFO'
        $rows[1][2] | Should -Be "ruleId=$($script:Rule);action=RejectMessage;mode=Enforce"
        $rows[0][2] | Should -BeNullOrEmpty
        $rows[2][2] | Should -BeNullOrEmpty
    }

    It 'keeps the rejection text where it was, in the recipient status' {
        (Read-Value $script:Settings "SELECT recipient_status FROM message_event WHERE event_id='FAIL'") | Should -Match 'TRANSPORT.RULES.RejectMessage'
    }

    It 'keeps no custom data when the key is off, and the same rows otherwise' {
        $off = New-Setup -Name 'rule-off' -Tracking $script:Folder -Collection @{ TrackingCustomData = '$false' }
        $result = Invoke-Collect $off
        $result.Kept | Should -Be $script:Result.Kept
        (Read-Value $off 'SELECT COUNT(*) FROM message_event WHERE custom_data IS NOT NULL') | Should -Be 0
        (Read-Value $off 'SELECT COUNT(*) FROM message_event') | Should -Be 3
    }
}

Describe 'Rule data in logs that are not what they should be' {
    BeforeAll { $script:T0 = [datetime]::UtcNow.AddHours(-5) }

    It 'keeps rule data of agent events only, and only where the log has the column' {
        $folder = Join-Path $TestDrive 'kinds-logs'
        $rule = "S:TRA=ETR|ruleId=$($script:Rule)|action=SetHeader|mode=Enforce"
        [void](Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' @(
            (New-TrackingLine -Time $script:T0 -Id 'm1' -Custom $rule),
            (New-TrackingLine -Time $script:T0.AddSeconds(1) -Source 'SMTP' -Event 'RECEIVE' -Id 'm2' -Custom $rule),
            (New-TrackingLine -Time $script:T0.AddSeconds(2) -Source 'agent' -Event 'AGENTINFO' -Id 'm3' -Custom $rule),
            (New-TrackingLine -Time $script:T0.AddSeconds(3) -Id 'm4' -Custom 'S:DeliveryPriority=Normal'),
            (New-TrackingLine -Time $script:T0.AddSeconds(4) -Id 'm5' -Custom '')))
        $settings = New-Setup -Name 'kinds' -Tracking $folder
        $result = Invoke-Collect $settings
        $result.Errors | Should -Be 0
        $rows = Read-Rows $settings "SELECT message_id, custom_data FROM message_event ORDER BY message_id"
        $byId = @{}; foreach ($r in $rows) { $byId[$r[0]] = $r[1] }
        $byId['<m1@fabrikam.example>'] | Should -Be "ruleId=$($script:Rule);action=SetHeader;mode=Enforce"
        $byId['<m2@fabrikam.example>'] | Should -BeNullOrEmpty
        $byId['<m3@fabrikam.example>'] | Should -Be "ruleId=$($script:Rule);action=SetHeader;mode=Enforce"
        $byId['<m4@fabrikam.example>'] | Should -BeNullOrEmpty
        $byId['<m5@fabrikam.example>'] | Should -BeNullOrEmpty
    }

    It 'reads a quoted field with commas and doubled quotes' {
        $folder = Join-Path $TestDrive 'quoted-logs'
        $custom = "S:Comment=a,b`"c;S:TRA=ETR|ruleId=$($script:Rule)|action=RejectMessage|mode=Enforce;S:Last=`"x`",y"
        [void](Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' @((New-TrackingLine -Time $script:T0 -Id 'q1' -Custom $custom)))
        $settings = New-Setup -Name 'quoted' -Tracking $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT custom_data FROM message_event') | Should -Be "ruleId=$($script:Rule);action=RejectMessage;mode=Enforce"
    }

    It 'finds the rule of a field whatever its letter case, and after a text that is not ASCII, and nothing in a field that holds no rule' {
        $folder = Join-Path $TestDrive 'case-logs'
        [void](Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' @(
            (New-TrackingLine -Time $script:T0 -Id 'k1' -Custom "S:TRA=ETR|RULEID=$($script:Rule)|ACTION=SetHeader|MODE=Enforce"),
            (New-TrackingLine -Time $script:T0.AddSeconds(1) -Id 'k2' -Custom "S:Note=caf$([char]0xE9) $([char]0x4E2D);S:TRA=ETR|ruleId=$($script:Rule)|action=SetHeader|mode=Enforce"),
            (New-TrackingLine -Time $script:T0.AddSeconds(2) -Id 'k3' -Custom "S:Note=ruleI;S:Other=rule"),
            (New-TrackingLine -Time $script:T0.AddSeconds(3) -Id 'k4' -Custom 'ruleId')))
        $settings = New-Setup -Name 'case' -Tracking $folder
        [void](Invoke-Collect $settings)
        $byId = @{}; foreach ($r in (Read-Rows $settings 'SELECT message_id, custom_data FROM message_event')) { $byId[$r[0]] = $r[1] }
        $byId['<k1@fabrikam.example>'] | Should -Be "ruleId=$($script:Rule);action=SetHeader;mode=Enforce"
        $byId['<k2@fabrikam.example>'] | Should -Be "ruleId=$($script:Rule);action=SetHeader;mode=Enforce"
        $byId['<k3@fabrikam.example>'] | Should -BeNullOrEmpty
        $byId['<k4@fabrikam.example>'] | Should -BeNullOrEmpty
    }

    It 'stores nothing, and does not fail, for a log without the custom-data column' {
        $folder = Join-Path $TestDrive 'nocolumn-logs'
        $header = @($script:Fields.Split(',') | Where-Object { $_ -ne 'custom-data' })
        [void](Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' @((New-TrackingLine -Time $script:T0 -Id 'n1' -Header $header)) -Fields ($header -join ','))
        $settings = New-Setup -Name 'nocolumn' -Tracking $folder
        $result = Invoke-Collect $settings
        $result.Errors | Should -Be 0
        (Read-Value $settings 'SELECT COUNT(*) FROM message_event') | Should -Be 1
        (Read-Value $settings 'SELECT COUNT(*) FROM message_event WHERE custom_data IS NOT NULL') | Should -Be 0
    }

    It 'follows a header that changes inside the file' {
        $folder = Join-Path $TestDrive 'changing-logs'
        $second = @($script:Fields.Split(',') | Where-Object { $_ -ne 'custom-data' })
        $second = @('custom-data') + $second
        $rule = "S:TRA=ETR|ruleId=$($script:Rule)|action=SetHeader|mode=Enforce"
        [void](Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' @(
            (New-TrackingLine -Time $script:T0 -Id 'c1' -Custom $rule),
            "#Fields: $($second -join ',')",
            (New-TrackingLine -Time $script:T0.AddSeconds(1) -Id 'c2' -Custom $rule -Header $second)))
        $settings = New-Setup -Name 'changing' -Tracking $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings "SELECT COUNT(*) FROM message_event WHERE custom_data = 'ruleId=$($script:Rule);action=SetHeader;mode=Enforce'") | Should -Be 2
    }

    It 'survives hostile content in the field and keeps only names' {
        $folder = Join-Path $TestDrive 'hostile-logs'
        $good = "S:TRA=ETR|ruleId=$($script:Rule)|action=RejectMessage|mode=Enforce"
        $lines = @(
            (New-TrackingLine -Time $script:T0 -Id 'h1' -Custom ('S:Big=' + ('A' * 1MB) + ';' + $good)),
            (New-TrackingLine -Time $script:T0.AddSeconds(1) -Id 'h2' -Custom "S:TRA=ETR|ruleId=<script>alert(1)</script>|action=<img src=x onerror=1>|mode=Enforce"),
            (New-TrackingLine -Time $script:T0.AddSeconds(2) -Id 'h3' -Custom "S:TRA=ETR|ruleId=abc$([char]7)$([char]27)[31m|action=Reject"),
            (New-TrackingLine -Time $script:T0.AddSeconds(3) -Id 'h4' -Custom ('S:TRA=ETR|ruleId=' + ('9' * 5000))),
            (New-TrackingLine -Time $script:T0.AddSeconds(4) -Id 'h5' -Custom ('"' * 100)),
            (New-TrackingLine -Time $script:T0.AddSeconds(5) -Id 'h6' -Custom "=cmd|' /C calc'!A0;S:TRA=ETR|ruleId=$($script:Rule)|action=@SUM(1+1)|mode=Enforce"),
            (New-TrackingLine -Time $script:T0.AddSeconds(6) -Id 'h7' -Custom $good))
        $path = Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' $lines
        $bytes = [Collections.Generic.List[byte]]::new()
        $bytes.AddRange([Text.Encoding]::UTF8.GetBytes((New-TrackingLine -Time $script:T0.AddSeconds(7) -Id 'h8' -Custom 'S:TRA=ETR|ruleId=PLACE')))
        $bytes.AddRange([byte[]](0xFF, 0xFE, 0xC0, 0x80))
        $bytes.AddRange([Text.Encoding]::UTF8.GetBytes("|action=Reject`r`n"))
        $stream = [IO.File]::Open($path, 'Append'); try { $stream.Write($bytes.ToArray(), 0, $bytes.Count) } finally { $stream.Dispose() }
        $settings = New-Setup -Name 'hostile' -Tracking $folder
        $result = Invoke-Collect $settings
        $result.Errors | Should -Be 0
        $rows = Read-Rows $settings 'SELECT message_id, custom_data FROM message_event ORDER BY message_id'
        $pattern = '^ruleId=[A-Za-z0-9_.\-]{1,64}(;action=[A-Za-z0-9_.\-]{1,64})?(;mode=[A-Za-z]{1,32})?(\|ruleId=[A-Za-z0-9_.\-]{1,64}(;action=[A-Za-z0-9_.\-]{1,64})?(;mode=[A-Za-z]{1,32})?)*$'
        foreach ($r in $rows) {
            if ($null -ne $r[1] -and $r[1] -ne [DBNull]::Value) { $r[1] | Should -Match $pattern -Because $r[0]; $r[1].Length | Should -BeLessOrEqual 400 }
        }
        $byId = @{}; foreach ($r in $rows) { $byId[$r[0]] = $r[1] }
        $byId['<h1@fabrikam.example>'] | Should -BeNullOrEmpty
        $byId['<h2@fabrikam.example>'] | Should -BeNullOrEmpty
        $byId['<h3@fabrikam.example>'] | Should -BeNullOrEmpty
        $byId['<h6@fabrikam.example>'] | Should -Be "ruleId=$($script:Rule);mode=Enforce"
        $byId['<h7@fabrikam.example>'] | Should -Be "ruleId=$($script:Rule);action=RejectMessage;mode=Enforce"
    }

    It 'gives the same rows under the French culture' {
        $folder = Join-Path $TestDrive 'culture-logs'
        $rule = "S:TRA=ETR|ruleId=$($script:Rule)|action=SetHeader|mode=Enforce"
        [void](Write-TrackingLog $folder 'MSGTRK2026112001-1.LOG' @((New-TrackingLine -Time $script:T0 -Id 'f1' -Custom $rule)))
        $previous = [Threading.Thread]::CurrentThread.CurrentCulture
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
        try {
            $settings = New-Setup -Name 'culture' -Tracking $folder
            [void](Invoke-Collect $settings)
            (Read-Value $settings 'SELECT custom_data FROM message_event') | Should -Be "ruleId=$($script:Rule);action=SetHeader;mode=Enforce"
            Get-RuleData "S:TRA=ETR|ruleId=$($script:Rule)|st=1,5|action=RejectMessage|mode=Enforce" | Should -Be "ruleId=$($script:Rule);action=RejectMessage;mode=Enforce"
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    }
}
