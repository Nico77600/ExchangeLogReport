# Queue log and connectivity log samples in the shapes seen on a Mailbox server, with unknown event ids,
# unknown and reordered columns, and hostile content. Dot-sourced by New-FixtureFiles.ps1.

$queueFields = 'Timestamp,SequenceNumber,EventId,QueueIdentity,Status,DeliveryType,NextHopDomain,NextHopKey,MessageCount,DeferredMessageCount,LockedMessageCount,IncomingRate,OutgoingRate,Velocity,NextHopCategory,RiskLevel,OutboundIPPool,NextHopConnector,TlsDomain,LastError,Data,CustomData'
$queueNames = $queueFields.Split(',')
$noConnector = '00000000-0000-0000-0000-000000000000'

function New-QueueCells {
    # A row of the queue log by column name; every column not named stays empty.
    param([hashtable]$Values, [string[]]$Names = $queueNames)
    $cells = New-Object string[] $Names.Count
    foreach ($key in $Values.Keys) {
        $index = [Array]::IndexOf($Names, $key)
        if ($index -lt 0) { throw "Unknown queue log column $key" }
        $cells[$index] = [string]$Values[$key]
    }
    , $cells
}

function Get-QueueHeader {
    param([string]$Fields = $queueFields, [string]$Date = "$($script:Day)T00:00:00.000Z")
    @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Transport Queue Log', "#Date: $Date", "#Fields: $Fields")
}

# ---- A healthy hour and a backlog, as the study recorded the shapes ---------------------------------------------------------
$rows = [Collections.Generic.List[string]]::new()
$expectedSummary = [Collections.Generic.List[object]]::new()
$expectedQueues = [Collections.Generic.List[object]]::new()
$null = $rows.Add((ConvertTo-CsvLine (New-QueueCells @{ Timestamp = "$($script:Day)T00:00:01.100Z"; EventId = 'START'; Data = 'Transport service started' })))
$totals = 0, 0, 2, 5, 12, 40, 80, 80, 35, 0
$poison = 0, 0, 0, 0, 0, 0, 0, 1, 1, 0
for ($m = 0; $m -lt 10; $m++) {
    $t = "$($script:Day)T08:{0:D2}:28.640Z" -f $m
    $null = $rows.Add((ConvertTo-CsvLine (New-QueueCells @{ Timestamp = $t; EventId = 'SUMMARY'; Data = "TotalMessageCount = $($totals[$m]); PoisonMessageCount = $($poison[$m])" })))
    $expectedSummary.Add([ordered]@{ timestamp = $t; total = $totals[$m]; poison = $poison[$m] })
    if ($m -eq 2 -or $m -eq 6) {
        $seq = 100 + $m
        $q = [ordered]@{
            Timestamp = "$($script:Day)T08:{0:D2}:28.700Z" -f $m; SequenceNumber = $seq; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\Submission'; Status = 'Ready'; DeliveryType = 'Undefined'; NextHopDomain = 'Submission'
            NextHopKey = '(submission)::0:0:000000:0::0:0::False;'; MessageCount = $totals[$m]; DeferredMessageCount = 0; LockedMessageCount = 1; IncomingRate = 3; OutgoingRate = 2; Velocity = 1
            NextHopCategory = 'Internal'; RiskLevel = 'Normal'; OutboundIPPool = 0; NextHopConnector = $noConnector
        }
        $null = $rows.Add((ConvertTo-CsvLine (New-QueueCells ([hashtable]$q))))
        $expectedQueues.Add([ordered]@{ timestamp = $q.Timestamp; queue = 'EXCH01\Submission'; status = 'Ready'; messages = $totals[$m]; deferred = 0; locked = 1; lastError = '' })
    }
    if ($m -ge 5 -and $m -le 8) {
        $q = [ordered]@{
            Timestamp = "$($script:Day)T08:{0:D2}:28.720Z" -f $m; SequenceNumber = 200 + $m; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\3001'; Status = 'Retry'; DeliveryType = 'DnsConnectorDelivery'; NextHopDomain = 'fabrikam.example'
            NextHopKey = 'fabrikam.example::1:0:000000:0::0:0::False;'; MessageCount = ($totals[$m] - 5); DeferredMessageCount = ($totals[$m] - 5); LockedMessageCount = 0; IncomingRate = 0; OutgoingRate = 0; Velocity = -2
            NextHopCategory = 'External'; RiskLevel = 'Normal'; OutboundIPPool = 0; NextHopConnector = (Get-FixtureGuid 'send-connector'); TlsDomain = ''
            LastError = '451 4.4.0 Primary target IP address responded with: "421 4.4.2 Connection dropped"'
        }
        $null = $rows.Add((ConvertTo-CsvLine (New-QueueCells ([hashtable]$q))))
        $expectedQueues.Add([ordered]@{ timestamp = $q.Timestamp; queue = 'EXCH01\3001'; status = 'Retry'; messages = $q.MessageCount; deferred = $q.DeferredMessageCount; locked = 0; lastError = $q.LastError })
    }
    if ($m -eq 7) {
        $q = [ordered]@{
            Timestamp = "$($script:Day)T08:07:28.740Z"; SequenceNumber = 270; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\Poison'; Status = 'Ready'; DeliveryType = 'Undefined'; NextHopDomain = 'Poison Message'
            NextHopKey = '(poison)::0:0:000000:0::0:0::False;'; MessageCount = 1; DeferredMessageCount = 0; LockedMessageCount = 0; IncomingRate = 0; OutgoingRate = 0; Velocity = 0
            NextHopCategory = 'Internal'; RiskLevel = 'Normal'; OutboundIPPool = 0; NextHopConnector = $noConnector
        }
        $null = $rows.Add((ConvertTo-CsvLine (New-QueueCells ([hashtable]$q))))
        $expectedQueues.Add([ordered]@{ timestamp = $q.Timestamp; queue = 'EXCH01\Poison'; status = 'Ready'; messages = 1; deferred = 0; locked = 0; lastError = '' })
    }
}
$healthy = Get-QueueHeader
Write-FixtureText 'Transport/QueueLog/TRANSPORTQUEUE20261119-1.LOG' ($healthy + $rows)

# ---- Unknown event ids and unknown columns (names are read, never positions) -------------------------------------------------
$names2 = @('Timestamp', 'EventId', 'SequenceNumber', 'QueueIdentity', 'Status', 'ExtraColumnA', 'MessageCount', 'DeferredMessageCount', 'Data', 'ExtraColumnB')
$lines2 = @(
    (ConvertTo-CsvLine (New-QueueCells -Names $names2 @{ Timestamp = "$($script:Day)T09:00:28.640Z"; EventId = 'SUMMARY'; Data = 'TotalMessageCount = 3; PoisonMessageCount = 0'; ExtraColumnA = 'a' })),
    (ConvertTo-CsvLine (New-QueueCells -Names $names2 @{ Timestamp = "$($script:Day)T09:01:28.640Z"; EventId = 'CHECKPOINT'; Data = 'a future event id'; ExtraColumnB = 'b' })),
    (ConvertTo-CsvLine (New-QueueCells -Names $names2 @{ Timestamp = "$($script:Day)T09:01:30.000Z"; EventId = 'QUEUE'; SequenceNumber = 1; QueueIdentity = 'EXCH01\Submission'; Status = 'Ready'; MessageCount = 3; DeferredMessageCount = 0 })),
    (ConvertTo-CsvLine (New-QueueCells -Names $names2 @{ Timestamp = "$($script:Day)T09:02:28.640Z"; EventId = 'SUMMARY'; Data = 'TotalMessageCount = 1; PoisonMessageCount = 0; NewCounter = 7' }))
)
Write-FixtureText 'Transport/QueueLog/unknown-events-and-columns.LOG' ((Get-QueueHeader -Fields ($names2 -join ',')) + $lines2)

# ---- Hostile content: every value is text, nothing is executed or interpreted -------------------------------------------------
$hostileCells = @(
    (New-QueueCells @{ Timestamp = "$($script:Day)T10:00:28.640Z"; EventId = 'SUMMARY'; Data = 'TotalMessageCount = 2; PoisonMessageCount = 0' }),
    (New-QueueCells @{ Timestamp = "$($script:Day)T10:01:00.000Z"; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\4001'; Status = 'Retry'; NextHopDomain = '<script>alert(1)</script>.example'; MessageCount = 1; DeferredMessageCount = 1
        LastError = '<img src=x onerror=alert(1)>"><b>bold</b> & more' }),
    (New-QueueCells @{ Timestamp = "$($script:Day)T10:02:00.000Z"; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\4002'; Status = 'Retry'; NextHopDomain = '=HYPERLINK("http://203.0.113.9/x","click")'; MessageCount = 1; DeferredMessageCount = 1
        LastError = '+cmd|'' /C calc''!A0' }),
    (New-QueueCells @{ Timestamp = "$($script:Day)T10:03:00.000Z"; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\4003'; Status = 'Retry'; NextHopDomain = '@SUM(1+1)'; MessageCount = 99999999999999999999; DeferredMessageCount = -5
        LastError = ('x' * 6000) }),
    (New-QueueCells @{ Timestamp = 'not a time'; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\4004'; MessageCount = 'many' })
)
$hostileLines = @($hostileCells | ForEach-Object { ConvertTo-CsvLine $_ })
$hostileLines += ''
$hostileLines += 'a row that is far too short,SUMMARY'
$hostileLines += (ConvertTo-CsvLine (New-QueueCells @{ Timestamp = "$($script:Day)T10:05:00.000Z"; EventId = 'QUEUE'; QueueIdentity = 'EXCH01\4005'; LastError = "line one`nline two" }))
Write-FixtureText 'Transport/QueueLog/hostile.LOG' ((Get-QueueHeader) + $hostileLines)

# ---- Connectivity log ---------------------------------------------------------------------------------------------------------------
$connectFields = 'date-time,session,source,Destination,direction,description'
function Get-ConnectHeader { param([string]$Fields = $connectFields) @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Transport Connectivity Log', "#Date: $($script:Day)T08:00:00.000Z", "#Fields: $Fields") }
$conn = [Collections.Generic.List[string]]::new()
$sh = Get-FixtureGuid 'smart-host-connector'; $dns = Get-FixtureGuid 'dns-connector'; $sr = Get-FixtureGuid 'shadow'
$c1 = '08DF000000000001'; $c2 = '08DF000000000002'; $c3 = '08DF000000000003'; $c4 = '08DF000000000004'; $c5 = '08DF000000000005'
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:00:00.100Z", '', 'Transport', '', '*', 'service started; MaxConcurrentSubmissions=40; MaxConcurrentDeliveries=20; MaxSmtpOutConnections=1000')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:05:00.000Z", $c1, 'SMTP', 'exch02.contoso.com,exch03.contoso.com', '+', "SmartHostConnectorDelivery $sh;QueueLength=TQ=1;RN=1;.")))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:05:00.040Z", $c1, 'SMTP', 'exch02.contoso.com,exch03.contoso.com', '>', 'Established connection to 10.20.0.12')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:05:00.900Z", $c1, 'SMTP', 'exch02.contoso.com,exch03.contoso.com', '-', 'Messages: 0 Bytes: 0 (Attempting next target)')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:05:00.950Z", $c2, 'SMTP', 'exch02.contoso.com,exch03.contoso.com', '*', "Session Failover; previous session id = $c1; reason = SocketError")))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:05:01.400Z", $c2, 'SMTP', 'exch02.contoso.com,exch03.contoso.com', '-', 'Messages: 1 Bytes: 29662 ()')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:10:00.000Z", $c3, 'SMTP', 'fabrikam.example', '+', "DnsConnectorDelivery $dns;QueueLength=TQ=3;AN=0;RN=2;.")))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:10:00.050Z", $c3, 'SMTP', 'fabrikam.example', '>', 'Established connection to 198.51.100.10')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:10:02.000Z", $c3, 'SMTP', 'fabrikam.example', '-', 'Messages: 3 Bytes: 182400 ()')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:12:00.000Z", $c4, 'SMTP', 'northwind.example', '+', "DnsConnectorDelivery $dns;QueueLength=TQ=42;RN=1;.")))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:12:30.000Z", $c4, 'SMTP', 'northwind.example', '-', 'Messages: 0 Bytes: 0 (Unable to connect to the remote server)')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:15:00.000Z", $c5, 'SMTP', 'shadowredundancy', '+', "ShadowRedundancy $sr;QueueLength=<no priority counts>.")))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:15:00.500Z", $c5, 'SMTP', 'shadowredundancy', '-', 'Messages: 2 Bytes: 5120 ()')))
# What the documentation does not describe: an unknown source, an unknown direction character, an unknown description shape.
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:20:00.000Z", '08DF000000000006', 'FutureSource', 'fabrikam.example', '?', 'a description that the parser does not know')))
$conn.Add((ConvertTo-CsvLine @("$($script:Day)T08:21:00.000Z", '08DF000000000007', 'SMTP', 'fabrikam.example', '+', "DnsConnectorDelivery $dns;QueueLength=TQ=notanumber;RN=;.")))
Write-FixtureText 'Transport/Connectivity/CONNECTLOG20261119-1.LOG' ((Get-ConnectHeader) + $conn)

$hostileConn = @(
    (ConvertTo-CsvLine @("$($script:Day)T11:00:00.000Z", '08DF0000000000A1', 'SMTP', '<script>alert(1)</script>.example', '+', 'DnsConnectorDelivery <b>x</b>;QueueLength=TQ=1;RN=1;.')),
    (ConvertTo-CsvLine @("$($script:Day)T11:00:01.000Z", '08DF0000000000A1', 'SMTP', '=HYPERLINK("http://203.0.113.9/x","click")', '-', '+cmd|'' /C calc''!A0 Messages: 1 Bytes: 10 ()')),
    (ConvertTo-CsvLine @("$($script:Day)T11:00:02.000Z", '08DF0000000000A2', 'SMTP', 'fabrikam.example', '-', ('y' * 6000))),
    '',
    'too,short',
    (ConvertTo-CsvLine @('not a time', '08DF0000000000A3', 'SMTP', 'fabrikam.example', '+', 'DnsConnectorDelivery x;QueueLength=TQ=99999999999999999999;RN=1;.'))
)
Write-FixtureText 'Transport/Connectivity/hostile.LOG' ((Get-ConnectHeader) + $hostileConn)

Write-FixtureJson 'Transport/expected.json' ([ordered]@{
    schema = 1
    source = 'documented'
    shapesSeenOnServer = $true
    note = 'Header and row shapes are those seen on a Mailbox server; contents are synthetic. Whether QUEUE rows are written on a regular cadence under load has not been recorded. Columns are read by header name.'
    queueLog = [ordered]@{
        'QueueLog/TRANSPORTQUEUE20261119-1.LOG' = [ordered]@{
            eventIds = [ordered]@{ START = 1; SUMMARY = 10; QUEUE = $expectedQueues.Count }
            unknownEventIds = @(); unknownColumns = @()
            summary = @($expectedSummary)
            queues = @($expectedQueues)
        }
        'QueueLog/unknown-events-and-columns.LOG' = [ordered]@{
            eventIds = [ordered]@{ SUMMARY = 2; CHECKPOINT = 1; QUEUE = 1 }
            unknownEventIds = @('CHECKPOINT'); unknownColumns = @('ExtraColumnA', 'ExtraColumnB')
            summary = @([ordered]@{ timestamp = "$($script:Day)T09:00:28.640Z"; total = 3; poison = 0 }, [ordered]@{ timestamp = "$($script:Day)T09:02:28.640Z"; total = 1; poison = 0 })
            queues = @([ordered]@{ timestamp = "$($script:Day)T09:01:30.000Z"; queue = 'EXCH01\Submission'; status = 'Ready'; messages = 3; deferred = 0; locked = 0; lastError = '' })
        }
        'QueueLog/hostile.LOG' = [ordered]@{
            note = 'Nothing here may fail the run: text stays text, numbers out of range and rows too short or with a bad time are counted as noise.'
            dataRowsWithValidTime = 5; rowsToCountAsNoise = @('not a time', 'a row that is far too short,SUMMARY')
            textsThatMustStayText = @('<script>alert(1)</script>.example', '<img src=x onerror=alert(1)>"><b>bold</b> & more', '=HYPERLINK("http://203.0.113.9/x","click")', '@SUM(1+1)')
        }
    }
    connectivityLog = [ordered]@{
        'Connectivity/CONNECTLOG20261119-1.LOG' = [ordered]@{
            sessions = @(
                [ordered]@{ session = '08DF000000000001'; destination = 'exch02.contoso.com,exch03.contoso.com'; deliveryType = 'SmartHostConnectorDelivery'; queueLength = 1; messages = 0; bytes = 0; failure = 'Attempting next target' },
                [ordered]@{ session = '08DF000000000002'; destination = 'exch02.contoso.com,exch03.contoso.com'; failoverFrom = '08DF000000000001'; failoverReason = 'SocketError'; messages = 1; bytes = 29662; failure = '' },
                [ordered]@{ session = '08DF000000000003'; destination = 'fabrikam.example'; deliveryType = 'DnsConnectorDelivery'; queueLength = 3; messages = 3; bytes = 182400; failure = '' },
                [ordered]@{ session = '08DF000000000004'; destination = 'northwind.example'; deliveryType = 'DnsConnectorDelivery'; queueLength = 42; messages = 0; bytes = 0; failure = 'Unable to connect to the remote server' },
                [ordered]@{ session = '08DF000000000005'; destination = 'shadowredundancy'; deliveryType = 'ShadowRedundancy'; queueLength = $null; messages = 2; bytes = 5120; failure = '' }
            )
            transportRows = 1
            unknown = [ordered]@{ sources = @('FutureSource'); directions = @('?'); queueLengthNotANumber = @('08DF000000000007') }
        }
        'Connectivity/hostile.LOG' = [ordered]@{ note = 'Text stays text; rows too short, with a bad time or with a number out of range are noise.' }
    }
})
