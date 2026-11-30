#Requires -Version 7.4
<#
.SYNOPSIS
    Writes the committed synthetic fixtures of tests\fixtures (Mail, Results, Transport, Identity, Ui).

.DESCRIPTION
    Every file is deterministic: the same script always writes the same bytes. tests\Fixtures.Tests.ps1 runs it into a
    temporary folder and compares the result with the committed files, so a fixture is changed here and regenerated, never
    edited by hand. Names are Contoso and .example only; addresses come from the documentation ranges and the private
    10.x ranges. Results fixtures are written from the documentation of Exchange and of the design documents and carry
    "source": "documented" until a lab recording replaces them ("recorded").

.PARAMETER Destination
    The tests\fixtures folder to write into (the committed one, or a temporary copy for the comparison).
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Destination)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:Root = [IO.Path]::GetFullPath($Destination)
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:Utf8 = [Text.UTF8Encoding]::new($false)
$script:Day = '2026-11-19'

# ---------------------------------------------------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------------------------------------------------

function Write-FixtureText {
    param([string]$Path, [string[]]$Lines)
    $full = Join-Path $script:Root $Path
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
    [IO.File]::WriteAllText($full, (($Lines -join "`r`n") + "`r`n"), $script:Utf8)
}

function Write-FixtureJson {
    param([string]$Path, $Value)
    $json = $Value | ConvertTo-Json -Depth 30
    Write-FixtureText -Path $Path -Lines @(($json -split "`r?`n"))
}

function ConvertTo-CsvLine {
    param([string[]]$Cells)
    ($Cells | ForEach-Object {
        $v = [string]$_
        if ($v.Contains(',') -or $v.Contains('"') -or $v.Contains("`n") -or $v.Contains("`r")) { '"' + $v.Replace('"', '""') + '"' } else { $v }
    }) -join ','
}

function Get-IsoTime {
    param([string]$Time)
    if ($Time -match '^\d{4}-') { return $Time }
    if ($Time -match '^\d\d:\d\d:\d\d$') { $Time += '.000' }
    return "$($script:Day)T$($Time)Z"
}

function Get-FixtureGuid {
    param([string]$Seed)
    $hash = [Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes($Seed))
    return ([Guid]::new([byte[]]$hash[0..15])).ToString('D')
}

# ---------------------------------------------------------------------------------------------------------------
# Result vocabulary (the numbers are stored in the database: never renumbered or reused)
# ---------------------------------------------------------------------------------------------------------------

$script:Families = [ordered]@{ None = 0; Delivered = 1; SentToNextHop = 2; EndNotVisible = 3; Pending = 4; NotDelivered = 5; NotSentByDesign = 6; RefusedAtTheDoor = 7; NotARecipient = 8 }
$script:Codes = [ordered]@{
    Unknown = 0
    DeliveredToMailbox = 100; DuplicateIgnored = 101
    NextHop = 200; NextHopOutside = 201; NextHopExchangeOnline = 202; NextHopEdge = 210
    CollectedServerNoEvent = 300; ReceivedNoLaterEvent = 301
    DelayedInQueue = 400; AwaitingModeration = 401; InProgress = 402
    RejectedByTransportRule = 500; RejectedByDestination = 501; RecipientNotFound = 502; MailboxFull = 503; NotAllowed = 504
    Expired = 505; ModeratorRejected = 506; ModerationExpired = 507; DeletedByRuleOrAgent = 508; Poison = 509; CouldNotBeDelivered = 599
    SuppressedByDesign = 600
    SmtpRejected = 700; SmtpRetryAsked = 701; SmtpNotCompleted = 702
    ListExpanded = 800; AddressResolved = 801; Redirected = 802
}
$script:Marks = [ordered]@{
    SeveralSendings = 1; DifferentMessages = 2; NotSure = 4; ContradictoryEvents = 8; CutInStorage = 16; SmtpLinkedIgnoringCase = 32
    NonDeliveryReport = 256; DelayReport = 512; JournalReport = 1024; ApprovalRequest = 2048; HasReport = 4096
}
# Order of the families in the headline of a message: worst first.
$script:HeadlineOrder = @('NotDelivered', 'Pending', 'EndNotVisible', 'SentToNextHop', 'Delivered', 'NotSentByDesign')

# The steps of the chronology, one identifier per sentence. The wording is not fixed yet: fixtures name the step, never its text.
$script:StepVocabulary = [ordered]@{
    SubmittedByMailbox = @('SUBMIT', 'RECEIVE(STOREDRIVER)')
    ReceivedFromOutside = @('RECEIVE(SMTP)')
    ReceivedFromServer = @('RECEIVE(SMTP)')
    NewCopyCreated = @('RECEIVE(AGENT)', 'RECEIVE(ROUTING)', 'RESUBMIT')
    RuleApplied = @('AGENTINFO')
    ListExpanded = @('EXPAND', 'DROP')
    ListEmpty = @('EXPAND')
    AddressResolved = @('RESOLVE')
    Redirected = @('REDIRECT')
    SplitIntoCopies = @('TRANSFER')
    PassedToServer = @('SEND', 'RECEIVE(SMTP)')
    HandedToUncollectedServer = @('SEND')
    SentOutsideAccepted = @('SENDEXTERNAL')
    Deferred = @('DEFER')
    Delivered = @('DELIVER')
    DuplicateIgnored = @('DUPLICATEDELIVER')
    Failed = @('FAIL')
    ReportSent = @('DSN')
    DeletedByRuleOrAgent = @('DROP')
    NotSentByDesign = @('DROP')
    AwaitingModerator = @('INITMESSAGECREATED')
    ModeratorApproved = @('MODERATORAPPROVE')
    ModeratorRejected = @('MODERATORREJECT')
    ModerationExpired = @('MODERATIONEXPIRE')
    PoisonSetAside = @('POISONMESSAGE')
    BadMail = @('BADMAIL')
    MailboxSubmitDelayed = @('SUBMITDEFER', 'RESUBMITDEFER')
    MailboxSubmitFailed = @('SUBMITFAIL', 'RESUBMITFAIL')
    Throttled = @('THROTTLE')
    FoldedTechnical = @('PROCESS', 'PROCESSMEETINGMESSAGE', 'NOTIFYMAPI', 'LOAD', 'SUPPRESSED')
    UnknownEvent = @('(any event the model does not know)')
    SmtpSessionLinked = @('SMTP session of the protocol log')
}

# ---------------------------------------------------------------------------------------------------------------
# Message tracking rows
# ---------------------------------------------------------------------------------------------------------------

$script:TrackFields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data,transport-traffic-type,log-id,schema-version'
$script:ServerIp = @{ EXCH01 = '10.20.0.11'; EXCH02 = '10.20.0.12'; EDGE01 = '10.20.1.5' }
$script:RowCounter = 0

function New-TrackRow {
    # One tracking row. Server: short name (the file it goes to). Time: 'HH:mm:ss.fff' of the day of the fixtures, or a full ISO time.
    param(
        [Parameter(Mandatory)][string]$Server, [Parameter(Mandatory)][string]$Time, [Parameter(Mandatory)][string]$Event, [string]$Source = 'SMTP',
        [string]$Mid, [string]$Iid, [string]$Net, [string]$Rcpt = '', [string]$Status = '', [int]$Size = 4096, [int]$Count = -1,
        [string]$Related = '', [string]$Ref = '', [string]$Subject = 'Fixture message', [string]$From = 'partner@fabrikam.example',
        [string]$ClientIp = '', [string]$ClientHost = '', [string]$Connector = '', [string]$Context = '', [string]$Info = '',
        [string]$Direction = 'Incoming', [string]$Custom = '', [string]$PeerIp = '', [string]$PeerHost = ''
    )
    $script:RowCounter++
    if ($Count -lt 0) { $Count = @($Rcpt -split ';' | Where-Object { $_ }).Count }
    $name = $Server.ToLowerInvariant() + '.contoso.com'
    $cells = New-Object string[] 30
    $cells[0] = Get-IsoTime $Time
    $cells[1] = $ClientIp; $cells[2] = $ClientHost
    $cells[3] = if ($PeerIp) { $PeerIp } else { $script:ServerIp[$Server] }
    $cells[4] = if ($PeerHost) { $PeerHost } else { $name }
    $cells[5] = $Context; $cells[6] = $Connector; $cells[7] = $Source; $cells[8] = $Event; $cells[9] = $Iid; $cells[10] = $Mid; $cells[11] = $Net
    $cells[12] = $Rcpt; $cells[13] = $Status; $cells[14] = [string]$Size; $cells[15] = [string]$Count; $cells[16] = $Related; $cells[17] = $Ref
    $cells[18] = $Subject; $cells[19] = $From; $cells[20] = $From; $cells[21] = $Info; $cells[22] = $Direction; $cells[23] = ''
    $cells[26] = $Custom; $cells[27] = 'Email'; $cells[28] = (Get-FixtureGuid ("row$($script:RowCounter)")); $cells[29] = '15.02.1544.004'
    [pscustomobject]@{ Server = $Server; Time = $cells[0]; Line = (ConvertTo-CsvLine $cells) }
}

function Get-TrackFile {
    param([string]$Server, $Rows)
    $first = ($Rows | Sort-Object Time | Select-Object -First 1).Time
    $stamp = ([datetime]::Parse($first, $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal)).ToString('yyyyMMddHH', $script:Inv)
    $lines = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', "#Date: $first", "#Fields: $($script:TrackFields)")
    $lines += @($Rows | Sort-Object -Property Time -Stable | ForEach-Object { $_.Line })
    @{ Name = "MSGTRK$stamp-1.LOG"; Lines = $lines }
}

function Write-TrackingSet {
    # Writes <Folder>\<SERVER>\MSGTRKyyyyMMddHH-1.LOG for every server of the rows (and an empty log for each extra collected server).
    param([string]$Folder, $Rows, [string[]]$CollectedServers = @())
    $files = [System.Collections.Generic.List[string]]::new()
    foreach ($group in ($Rows | Group-Object Server | Sort-Object Name)) {
        $file = Get-TrackFile -Server $group.Name -Rows $group.Group
        Write-FixtureText "$Folder/$($group.Name)/$($file.Name)" $file.Lines
        $files.Add("$($group.Name)/$($file.Name)")
    }
    foreach ($server in $CollectedServers) {
        if ($Rows | Where-Object { $_.Server -eq $server }) { continue }
        $stamp = ([datetime]::Parse((@($Rows)[0]).Time, $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal)).ToString('yyyyMMddHH', $script:Inv)
        $lines = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Message Tracking Log', "#Date: $(@($Rows)[0].Time)", "#Fields: $($script:TrackFields)")
        Write-FixtureText "$Folder/$server/MSGTRK$stamp-1.LOG" $lines
        $files.Add("$server/MSGTRK$stamp-1.LOG")
    }
    return @($files)
}

# ---------------------------------------------------------------------------------------------------------------
# SMTP protocol log rows
# ---------------------------------------------------------------------------------------------------------------

$script:SmtpFields = 'date-time,connector-id,session-id,sequence-number,local-endpoint,remote-endpoint,event,data,context'

function New-SmtpSession {
    # Returns the lines of one session. Steps: @( @('<'|'>'|'*'|'+'|'-', data, context), ... ) in order; time advances 30 ms per step.
    param([string]$Id, [string]$Connector, [string]$Local, [string]$Remote, [string]$Start, $Steps)
    $t = [datetime]::Parse((Get-IsoTime $Start), $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal)
    $n = 0
    foreach ($s in $Steps) {
        $cells = @($t.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv), $Connector, $Id, [string]$n, $Local, $Remote, $s[0], $s[1], $s[2])
        ConvertTo-CsvLine $cells
        $n++
        $t = $t.AddMilliseconds(30)
    }
}

function Get-SmtpFileLines {
    param([string]$Kind, [string]$FirstTime, $Lines)
    @('#Software: Microsoft Exchange Server', '#Version: 15.0.0.0', "#Log-type: SMTP $Kind Protocol Log", "#Date: $(Get-IsoTime $FirstTime)", "#Fields: $($script:SmtpFields)") + @($Lines)
}

function Get-TlsText {
    param([string]$Protocol, [string]$Cipher, [int]$Bits, [string]$Hash, [int]$HashBits, [string]$Kex, [int]$KexBits, [string]$Side = 'SERVER')
    "TLS protocol SP_PROT_$($Protocol)_$Side negotiation succeeded using bulk encryption algorithm $Cipher with strength $Bits bits, MAC hash algorithm $Hash with strength $HashBits bits and key exchange algorithm $Kex with strength $KexBits bits"
}

# ---------------------------------------------------------------------------------------------------------------
# Expected results
# ---------------------------------------------------------------------------------------------------------------

function New-Recipient {
    param([string]$Address, [string]$Code, [string]$MemberOf = $null, [bool]$Counted = $true)
    [ordered]@{ address = $Address; code = $Code; codeValue = $script:Codes[$Code]; family = ($script:Families.Keys | Where-Object { $script:Families[$_] -eq [int][Math]::Floor($script:Codes[$Code] / 100) }); memberOf = $(if ($MemberOf) { $MemberOf } else { $null }); counted = $Counted }
}

function New-ExpectedMessage {
    param([string]$MessageId, [string]$Code, $Recipients, [string[]]$Marks = @(), [int]$Sendings = 1, [string[]]$Chronology = @(), [int]$Rows = 1, $Links = @(), [string]$Note = '', $Delay = $null)
    $familyValue = [int][Math]::Floor($script:Codes[$Code] / 100)
    $marksValue = 0
    foreach ($m in $Marks) { $marksValue += $script:Marks[$m] }
    $message = [ordered]@{
        messageId = $MessageId
        rows = $Rows
        family = ($script:Families.Keys | Where-Object { $script:Families[$_] -eq $familyValue })
        familyValue = $familyValue
        code = $Code
        codeValue = $script:Codes[$Code]
        sendings = $Sendings
        marks = @($Marks)
        marksValue = $marksValue
        recipients = @($Recipients)
        chronology = @($Chronology)
        links = @($Links)
    }
    if ($Delay) { $message.delay = $Delay }
    if ($Note) { $message.note = $Note }
    $message
}

function ConvertTo-FlatRows {
    # A list written with commas can hold the pair of rows that one helper returns as a nested array.
    param($Items)
    foreach ($item in $Items) { if ($item -is [array]) { ConvertTo-FlatRows $item } else { $item } }
}

function Write-ResultCase {
    param(
        [string]$Id, [ValidateSet('result', 'sentence', 'identity', 'precedence')][string]$Kind, [string]$Description,
        $Rows = @(), [string[]]$CollectedServers = @(), $Messages = @(), $SmtpSessions = @(), [string[]]$Covers = @(),
        [string]$EndOfLogs = "$($script:Day)T16:00:00Z", [string[]]$EdgeServers = @(), [int]$ExpiryHours = 48, $Extra = $null, [string[]]$SmtpFiles = @()
    )
    $folder = "Results/$Id"
    $Rows = @(ConvertTo-FlatRows $Rows)
    $files = @()
    if (@($Rows).Count -gt 0) { $files += Write-TrackingSet -Folder $folder -Rows $Rows -CollectedServers $CollectedServers }
    $files += $SmtpFiles
    $expected = [ordered]@{
        schema = 1
        id = $Id
        kind = $Kind
        source = 'documented'
        description = $Description
        covers = @($Covers)
        context = [ordered]@{
            endOfLogsUtc = $EndOfLogs
            expiryHours = $ExpiryHours
            internalDomains = @('contoso.com')
            collectedServers = @($CollectedServers | ForEach-Object { $_ })
            edgeServers = @($EdgeServers)
        }
        files = @($files)
        messages = @($Messages)
        smtpSessions = @($SmtpSessions)
    }
    if ($Extra) { foreach ($k in $Extra.Keys) { $expected[$k] = $Extra[$k] } }
    Write-FixtureJson "$folder/expected.json" $expected
}

# ---------------------------------------------------------------------------------------------------------------
# The builders
# ---------------------------------------------------------------------------------------------------------------

foreach ($part in 'Results', 'Mail', 'Transport', 'Identity', 'Ui') {
    . (Join-Path $PSScriptRoot "builders\$part.ps1")
}
