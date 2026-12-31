# A database of Edge Transport servers, collected from synthetic logs that end at a fixed hour (tests\support\DemoEnd.ps1): what the Edge reports, the mixed
# report and the Portal tests count. Dot-source it after the module is imported and the engine initialised.
#
# Each Edge server writes, for the two days before the end: mail accepted from Internet hosts and handed to the organization, mail accepted from the
# organization and handed to the Internet, a message that stays seven minutes on the server, sessions refused with the answers of the filters (some of them
# identify who refused, some do not), deferrals at the destinations, and on the first server a back pressure of three sessions answered 452 4.3.1.
# The counts below are the fixed figures of the fixture; the tests read the database for their references and use them only to check the fixture itself.

. (Join-Path $PSScriptRoot 'DemoEnd.ps1')

# The figures of one Edge server and one day of the fixture.
$script:EdgeFixtureDay = [pscustomobject]@{
    Inbound = 8; Outbound = 4; Late = 1; Deferred = 2
    Refused = [ordered]@{
        'Message rejected as spam by Content Filtering.' = @{ Code = '550 5.7.1'; Count = 3; Host = 'spam' }
        'Sender denied' = @{ Code = '554 5.1.0'; Count = 2; Host = 'sender' }
        'Service unavailable; Client host [203.0.113.9] blocked using zen.example.test' = @{ Code = '550 5.7.1'; Count = 2; Host = 'blocked' }
        'User unknown' = @{ Code = '550 5.1.1'; Count = 2; Host = 'recipient' }
        'SMTP; Unable to relay recipient in non-accepted domain' = @{ Code = '550 5.7.54'; Count = 1; Host = 'relay' }
        'Delivery not authorized, message refused' = @{ Code = '550 5.7.1'; Count = 2; Host = 'rule' }
        'Blocked by policy 4711' = @{ Code = '550 5.7.1'; Count = 1; Host = 'policy' }
    }
}

function New-ExlEdgeFixture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Destination,
        [datetime]$End = (Get-DemoEnd),
        [string[]]$Server = @('EDGE01', 'EDGE02'),
        # A Mailbox server of the synthetic generator (client access, transport) in the same database: the mixed organization.
        [string]$MailboxServer,
        # Edge servers whose logs are there for both days and hold no mail.
        [string[]]$Idle = @(),
        [string]$Root = (Join-Path (Split-Path $PSScriptRoot -Parent | Split-Path -Parent) 'package')
    )
    Set-StrictMode -Version Latest
    $Destination = [IO.Path]::GetFullPath($Destination)
    if (Test-Path -LiteralPath $Destination) { throw 'Use a new empty destination for the Edge fixture.' }
    [void][IO.Directory]::CreateDirectory($Destination)
    $logs = Join-Path $Destination 'logs'
    $endUtc = [datetime]::SpecifyKind($End, [DateTimeKind]::Utc)
    $firstDay = $endUtc.Date.AddDays(-1)
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $script:EdgeCounter = 0
    $stamp = { param([datetime]$Day, [double]$Minute) $Day.AddMinutes($Minute).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $invariant) }
    $guid = { param([string]$Text) [guid]::new([Security.Cryptography.MD5]::HashData([Text.Encoding]::UTF8.GetBytes($Text))).ToString() }
    $next = { $script:EdgeCounter++; $script:EdgeCounter }
    $write = {
        param([string]$Path, [string[]]$Lines)
        [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
        [IO.File]::WriteAllText($Path, ($Lines -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        $last = $Lines | Where-Object { $_ -match '^\d{4}-\d\d-\d\dT' } | Select-Object -Last 1
        $time = if ($last) { [datetime]::Parse($last.Substring(0, 24), $invariant, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal) } else { [datetime]::Parse(($Lines | Where-Object { $_ -like '#Date: *' } | Select-Object -First 1).Substring(7), $invariant, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal).AddHours(22) }
        [IO.File]::SetLastWriteTimeUtc($Path, $time.AddMinutes(1))
    }
    $protocolFields = '#Fields: date-time,connector-id,session-id,sequence-number,local-endpoint,remote-endpoint,event,data,context'
    $trackingFields = '#Fields: date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data,transport-traffic-type,log-id,schema-version'
    $names = @($Server + $Idle | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

    $serverIndex = 0
    foreach ($name in $names) {
        $serverIndex++
        $exchange = Join-Path $logs "$name\Exchange"
        [void][IO.Directory]::CreateDirectory((Join-Path $exchange 'TransportRoles\data\Adam'))
        $receiveConnector = "$name\Default internal receive connector $name"
        $localIp = "192.0.2.$(10 + $serverIndex)"
        foreach ($dayNumber in 0, 1) {
            $day = $firstDay.AddDays($dayNumber)
            $receive = [Collections.Generic.List[string]]::new(); $send = [Collections.Generic.List[string]]::new(); $tracking = [Collections.Generic.List[string]]::new()
            $quiet = $name -in $Idle
            $hour = { param([int]$n) 8 * 60 + $n * 37 }
            $session = {
                param([System.Collections.Generic.List[string]]$Log, [string]$Connector, [double]$Minute, [string]$Remote, [string[]]$Steps)
                $id = '08DE{0:X12}' -f (& $next)
                $n = 0
                $Log.Add("$(& $stamp $day $Minute),$Connector,$id,$n,$localIp`:25,$Remote,+,,"); $n++
                foreach ($step in $Steps) { $Log.Add("$(& $stamp $day ($Minute + 0.01 * $n)),$Connector,$id,$n,$localIp`:25,$Remote,$step"); $n++ }
                $Log.Add("$(& $stamp $day ($Minute + 0.01 * $n)),$Connector,$id,$n,$localIp`:25,$Remote,-,,Local")
            }
            $event = {
                param([double]$Minute, [string]$Kind, [string]$Id, [string]$Client, [string]$ClientHost, [string]$ServerIp, [string]$ServerHost, [string]$Connector, [string]$Recipient, [string]$Status, [string]$Sender, [string]$Direction, [string]$Subject)
                $k = & $next
                "$(& $stamp $day $Minute),$Client,$ClientHost,$ServerIp,$ServerHost,,$Connector,SMTP,$Kind,$(5000 + $k),<$Id@$name.test>,net-$Id,$Recipient,$Status,4096,1,,,$Subject,$Sender,$Sender,,$Direction,,,,,Email,$(& $guid "$name-$dayNumber-$k"),15.02.2562.045"
            }
            # Mail from the Internet, handed to the organization.
            for ($i = 0; $i -lt $(if ($quiet) { 0 } else { $script:EdgeFixtureDay.Inbound }); $i++) {
                $minute = (& $hour $i); $client = "198.51.100.$(10 + $i % 3)"; $helo = "mail$($i % 3).fabrikam.example"; $id = "in-$name-$dayNumber-$i"
                $steps = @("<,EHLO $helo,", '<,STARTTLS,', '*,,"TLS protocol SP_PROT_TLS1_2_SERVER negotiation succeeded using bulk encryption algorithm CALG_AES_256"',
                    "<,MAIL FROM:<sender$i@fabrikam.example> SIZE=4096,", '<,RCPT TO:<alice@contoso.test>,', '<,BDAT 4096 LAST,', ">,""250 2.6.0 <$id@fabrikam.example> [InternalId=$(5000 + $i), Hostname=$name.perimeter.test] Queued mail for delivery"",")
                & $session $receive $receiveConnector $minute "$client`:$(51000 + $i)" $steps
                $late = $i -eq 0
                $tracking.Add((& $event $minute 'RECEIVE' $id $client $helo $localIp $name $receiveConnector 'alice@contoso.test' '' "sender$i@fabrikam.example" 'Incoming' "Order $i"))
                $handover = $minute + $(if ($late) { 7 } else { 0.2 })
                $tracking.Add((& $event $handover 'SENDEXTERNAL' $id $localIp $name '10.0.0.1' 'EXCH01.contoso.test' 'EdgeSync - Inbound to Default-First-Site-Name' 'alice@contoso.test' '250 2.6.0 Queued' "sender$i@fabrikam.example" 'Incoming' "Order $i"))
                $sendSteps = @('<,220 exch01.contoso.test Microsoft ESMTP MAIL Service ready,', '>,EHLO edge.contoso.test,', '>,STARTTLS,', '*,,"TLS protocol SP_PROT_TLS1_2_CLIENT negotiation succeeded using bulk encryption algorithm CALG_AES_256"',
                    ">,MAIL FROM:<sender$i@fabrikam.example> SIZE=4096,", '>,RCPT TO:<alice@contoso.test>,', '>,BDAT 4096 LAST,',
                    "<,""250 2.6.0 <$id@fabrikam.example> [InternalId=$(7000 + $i), Hostname=EXCH01.contoso.test] Queued mail for delivery"",")
                & $session $send 'EdgeSync - Inbound to Default-First-Site-Name' ($handover + 0.05) '10.0.0.1:25' $sendSteps
            }
            # Mail from the organization, handed to the Internet; the first two are deferred once by their destination.
            for ($i = 0; $i -lt $(if ($quiet) { 0 } else { $script:EdgeFixtureDay.Outbound }); $i++) {
                $minute = (& $hour (20 + $i)); $id = "out-$name-$dayNumber-$i"; $remote = "203.0.113.$(25 + $i % 2)"
                $steps = @('<,EHLO exch01.contoso.test,', "<,MAIL FROM:<user$i@contoso.test> SIZE=2048,", '<,RCPT TO:<partner@northwind.example>,', '<,BDAT 2048 LAST,', ">,""250 2.6.0 <$id@contoso.test> [InternalId=$(6000 + $i), Hostname=$name.perimeter.test] Queued mail for delivery"",")
                & $session $receive $receiveConnector $minute "10.0.0.1:$(52000 + $i)" $steps
                $tracking.Add((& $event $minute 'RECEIVE' $id '10.0.0.1' 'EXCH01.contoso.test' $localIp $name $receiveConnector 'partner@northwind.example' '' "user$i@contoso.test" 'Originating' "Quote $i"))
                $deferredFirst = $i -lt $script:EdgeFixtureDay.Deferred
                if ($deferredFirst) {
                    $tracking.Add((& $event ($minute + 1) 'DEFER' $id $localIp $name $remote 'mx.northwind.example' 'Partner MX' 'partner@northwind.example' '451 4.4.0 Primary target IP address responded with: 421 4.4.2 Connection dropped' "user$i@contoso.test" 'Originating' "Quote $i"))
                    & $session $send 'Partner MX' ($minute + 1) "$remote`:25" @('<,220 mx.northwind.example ESMTP,', '>,EHLO edge.contoso.test,', ">,MAIL FROM:<user$i@contoso.test>,", '>,RCPT TO:<partner@northwind.example>,', '<,451 4.7.1 Greylisted: try again later,')
                }
                $when = $minute + $(if ($deferredFirst) { 6 } else { 0.3 })
                $tracking.Add((& $event $when 'SENDEXTERNAL' $id $localIp $name $remote 'mx.northwind.example' 'Internet via EXO' 'partner@northwind.example' '250 2.1.5 Recipient OK' "user$i@contoso.test" 'Originating' "Quote $i"))
                & $session $send 'Internet via EXO' ($when + 0.05) "$remote`:25" @('<,220 mx.northwind.example ESMTP,', '>,EHLO edge.contoso.test,', '>,STARTTLS,', '*,,"TLS protocol SP_PROT_TLS1_3_CLIENT negotiation succeeded using bulk encryption algorithm CALG_AES_256"',
                    ">,MAIL FROM:<user$i@contoso.test> SIZE=2048,", '>,RCPT TO:<partner@northwind.example>,', '>,BDAT 2048 LAST,', "<,""250 2.6.0 <$id@contoso.test> [InternalId=$(8000 + $i), Hostname=mx.northwind.example] Queued mail for delivery"",")
            }
            # Sessions refused at the door, with the answer of the filter or the connector that refused them.
            $n = 0
            foreach ($text in $(if ($quiet) { @() } else { $script:EdgeFixtureDay.Refused.Keys })) {
                $entry = $script:EdgeFixtureDay.Refused[$text]
                for ($i = 0; $i -lt $entry.Count; $i++) {
                    $n++; $minute = 6 * 60 + $n * 11
                    $steps = @('>,220 edge.contoso.test Microsoft ESMTP MAIL Service ready,', "<,EHLO zz$($entry.Host).example.test,", '>,"250 edge.contoso.test Hello",', "<,MAIL FROM:<$($entry.Host)$i@bad.example> SIZE=1024,",
                        '<,RCPT TO:<alice@contoso.test>,', ">,""$($entry.Code) $text"",", '<,QUIT,', '>,221 2.0.0 Service closing transmission channel,')
                    & $session $receive $receiveConnector $minute "203.0.113.$(100 + $n):$(53000 + $n)" $steps
                }
            }
            # Back pressure: three sessions answered 452 4.3.1, less than ten minutes apart, on the first server of the second day.
            if ($serverIndex -eq 1 -and $dayNumber -eq 1) {
                foreach ($minute in @((14 * 60), (14 * 60 + 3), (14 * 60 + 7))) {
                    $steps = @('>,220 edge.contoso.test Microsoft ESMTP MAIL Service ready,', '<,EHLO busy.fabrikam.example,', '>,"250 edge.contoso.test Hello",', '<,MAIL FROM:<busy@fabrikam.example> SIZE=2048,', '>,452 4.3.1 Insufficient system resources,', '<,QUIT,', '>,221 2.0.0 Service closing transmission channel,')
                    & $session $receive $receiveConnector $minute "198.51.100.99:$(54000 + [int]$minute)" $steps
                }
            }
            $date = $day.ToString('yyyyMMdd', $invariant)
            & $write (Join-Path $exchange "TransportRoles\Logs\Edge\ProtocolLog\SmtpReceive\RECV${date}00-1.LOG") (@('#Software: Microsoft Exchange Server', '#Version: 15.0.0.0', '#Log-type: SMTP Receive Protocol Log', "#Date: $(& $stamp $day 0)", $protocolFields) + @($receive | Sort-Object))
            & $write (Join-Path $exchange "TransportRoles\Logs\Edge\ProtocolLog\SmtpSend\SEND${date}00-1.LOG") (@('#Software: Microsoft Exchange Server', '#Version: 15.0.0.0', '#Log-type: SMTP Send Protocol Log', "#Date: $(& $stamp $day 0)", $protocolFields) + @($send | Sort-Object))
            & $write (Join-Path $exchange "TransportRoles\Logs\MessageTracking\MSGTRK${date}00-1.LOG") (@('#Software: Microsoft Exchange Server', '#Version: 15.02.2562.045', '#Log-type: Message Tracking Log', "#Date: $(& $stamp $day 0)", $trackingFields) + @($tracking | Sort-Object))
        }
    }

    $quote = { param([string]$Value) "'" + $Value.Replace("'", "''") + "'" }
    $servers = foreach ($name in $names) { "@{ Name = '$name'; Role = 'Edge'; ExchangePath = $(& $quote (Join-Path $logs "$name\Exchange")) }" }
    if ($MailboxServer) {
        & (Join-Path $PSScriptRoot 'New-ExlSyntheticLogs.ps1') -Path (Join-Path $logs 'mailbox') -Server $MailboxServer -Days 2 -Scale 0.001 -Users 20 -End $endUtc -TransportLogs | Out-Null
        $servers = @("@{ Name = '$MailboxServer'; Role = 'Mailbox'; ExchangePath = $(& $quote (Join-Path $logs "mailbox\$MailboxServer\Exchange")); IisLogPath = $(& $quote (Join-Path $logs "mailbox\$MailboxServer\inetpub\logs\LogFiles")) }") + $servers
    }
    $defaults = Import-PowerShellDataFile -LiteralPath (Join-Path $Root 'config\ExchangeLogReport.config.psd1')
    $noise = foreach ($entry in $defaults.Noise.GetEnumerator() | Sort-Object Key) { $items = @($entry.Value | ForEach-Object { & $quote ([string]$_) }); "$($entry.Key) = @($($items -join ','))" }
    $database = Join-Path $Destination 'ExchangeLogReport.sqlite'
    $config = @"
@{
    Servers = @($($servers -join ','))
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0; BackfillDays = 365; InternalDomains = @('contoso.test') }
    Storage = @{ DatabasePath = $(& $quote $database); RetentionDays = 3650; DetailRetentionDays = 3650; QueueDetailRetentionDays = 3650; QueueRetentionDays = 3650 }
    Report = @{ OutputPath = $(& $quote (Join-Path $Destination 'reports')); Formats = @('Csv','Html'); TimeZone = 'UTC' }
    Logging = @{ Path = $(& $quote (Join-Path $Destination 'logs')) }
    Mail = @{ Enabled = `$false }
}
"@
    $configPath = Join-Path $Destination 'edge.config.psd1'
    [IO.File]::WriteAllText($configPath, $config, [Text.UTF8Encoding]::new($false))
    $settings = Import-ExlConfiguration -Path $configPath -Root $Root
    $store = Open-ExlStore -Settings $settings
    try {
        $runId = $store.StartRun('Collect', 'SYNTHETIC', 'SYNTHETIC', '3.1.0')
        $collection = Invoke-ExlCollection -Store $store -Settings $settings -RunId $runId 6>$null
        if ($collection.Errors -or $collection.Unreachable.Count) { throw 'The collection of the Edge fixture did not complete.' }
        $store.EndRun($runId, 'Completed', $collection.Files, $collection.Bytes, $collection.Lines, $collection.Kept, $collection.Noise, $null)
        foreach ($name in $names) { [void]$store.SaveServerProfile($name, 'Edge', '', [DateTimeOffset]::new($endUtc).AddDays(-2).ToUnixTimeMilliseconds()) }
    } finally { $store.Dispose() }
    [pscustomobject]@{ Database = $database; Config = $configPath; Servers = $names; FirstDay = $firstDay; End = $endUtc }
}
