# One tracking set per result code, per sentence of the chronology and per message-identity case.
# Dot-sourced by New-FixtureFiles.ps1: uses its helpers. Every message gets an identifier built from the set name.

$A = 'alice@contoso.com'; $B = 'bob@contoso.com'; $C = 'carol@contoso.com'; $LIST = 'all-staff@contoso.com'
$P = 'partner@fabrikam.example'; $N = 'dan@northwind.example'

function Mid { param([string]$Id, [int]$Number = 1) "<$Id.$Number@mail.fabrikam.example>" }
function Nid { param([string]$Id, [int]$Number = 1) Get-FixtureGuid "network-$Id-$Number" }
function Iid {
    # A stable internal message number: derived from the set name (no randomised hash code), the number of the message and the server.
    param([string]$Id, [int]$Number = 1, [int]$Server = 1)
    $sum = 0
    foreach ($c in $Id.ToCharArray()) { $sum = ($sum * 31 + [int]$c) % 80000 }
    [string](10000000 + $sum * 100 + $Number * 10 + $Server)
}

# A message that arrives from outside by SMTP on a collected server.
function Rx {
    param([string]$T, [string]$Id, [string]$Rcpt, [int]$Number = 1, [string]$Server = 'EXCH01', [int]$Size = 4096, [string]$From = $P, [string]$Subject = 'Fixture message', [string]$Iid = '', [string]$Net = '<auto>')
    if (-not $Iid) { $Iid = Iid $Id $Number }
    if ($Net -eq '<auto>') { $Net = Nid $Id $Number }
    New-TrackRow -Server $Server -Time $T -Event RECEIVE -Source SMTP -Mid (Mid $Id $Number) -Iid $Iid -Net $Net -Rcpt $Rcpt -Size $Size -From $From -Subject $Subject `
        -ClientIp '198.51.100.10' -ClientHost 'mx1.fabrikam.example' -Connector "$Server\Default $Server" -Context "08DE$((Get-FixtureGuid "ctx$Id$Number").Replace('-', '').Substring(0, 12).ToUpperInvariant());$(Get-IsoTime $T);0" -Direction Incoming
}

# A message that a mailbox submits (outbound): SUBMIT then RECEIVE by the store driver.
function Sub {
    param([string]$T, [string]$Id, [string]$Rcpt, [int]$Number = 1, [string]$Server = 'EXCH01', [int]$Size = 4096, [string]$From = $A, [string]$Subject = 'Fixture message', [string]$Iid = '', [string]$Net = '<auto>')
    if (-not $Iid) { $Iid = Iid $Id $Number }
    if ($Net -eq '<auto>') { $Net = Nid $Id $Number }
    $ctx = "MDB:$(Get-FixtureGuid "mdb$Id"), Mailbox:$(Get-FixtureGuid "mbx$From"), Event:1001, MessageClass:IPM.Note, CreationTime:$(Get-IsoTime $T), ClientType:MOMT"
    New-TrackRow -Server $Server -Time $T -Event SUBMIT -Source STOREDRIVER -Mid (Mid $Id $Number) -Iid $Iid -Net $Net -Rcpt $Rcpt -Size $Size -From $From -Subject $Subject -Context $ctx -Direction Originating
    $t2 = ([datetime]::Parse((Get-IsoTime $T), $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal)).AddMilliseconds(120).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv)
    New-TrackRow -Server $Server -Time $t2 -Event RECEIVE -Source STOREDRIVER -Mid (Mid $Id $Number) -Iid $Iid -Net $Net -Rcpt $Rcpt -Size $Size -From $From -Subject $Subject -Context $ctx -Direction Originating
}

# Any event of one message.
function Ev {
    param([string]$T, [string]$Id, [string]$Event, [string]$Source = 'SMTP', [string]$Rcpt = '', [string]$Status = '', [int]$Number = 1, [string]$Server = 'EXCH01', [string]$From = $P,
        [string]$Related = '', [string]$Ref = '', [string]$Connector = '', [string]$Context = '', [string]$Custom = '', [string]$PeerIp = '', [string]$PeerHost = '', [string]$Direction = 'Incoming',
        [string]$Iid = '', [string]$Net = '<auto>', [string]$Subject = 'Fixture message', [int]$Size = 4096, [string]$MessageId = '<auto>')
    if (-not $Iid) { $Iid = Iid $Id $Number }
    if ($Net -eq '<auto>') { $Net = Nid $Id $Number }
    if ($MessageId -eq '<auto>') { $MessageId = Mid $Id $Number }
    New-TrackRow -Server $Server -Time $T -Event $Event -Source $Source -Mid $MessageId -Iid $Iid -Net $Net -Rcpt $Rcpt -Status $Status -Size $Size -From $From -Subject $Subject -Related $Related -Ref $Ref `
        -Connector $Connector -Context $Context -Custom $Custom -PeerIp $PeerIp -PeerHost $PeerHost -Direction $Direction
}

function Dl {
    param([string]$T, [string]$Id, [string]$Rcpt, [int]$Number = 1, [string]$Server = 'EXCH01', [string]$Event = 'DELIVER', [string]$From = $P, [string]$Iid = '', [string]$Net = '<auto>', [string]$Direction = 'Incoming', [string]$Subject = 'Fixture message', [string]$MessageId = '<auto>')
    Ev -T $T -Id $Id -Event $Event -Source STOREDRIVER -Rcpt $Rcpt -Status '250 2.0.0 Delivered' -Number $Number -Server $Server -From $From -Iid $Iid -Net $Net -Direction $Direction -Subject $Subject -MessageId $MessageId `
        -Context "MDB:$(Get-FixtureGuid "mdb$Server"), Mailbox:$(Get-FixtureGuid "mbx$Rcpt"), Event:2001, MessageClass:IPM.Note, CreationTime:$(Get-IsoTime $T), ClientType:User"
}

function Rule { param([string]$Id, [string]$Action = 'RejectMessage') "S:TRA=ETR|ruleId=$(Get-FixtureGuid "rule$Id")|st=$($script:Day)T09:00:00.000Z|action=$Action|sev=0|mode=Enforce" }
function Rc { param([string]$Address, [string]$Code, [string]$MemberOf = $null, [bool]$Counted = $true) New-Recipient -Address $Address -Code $Code -MemberOf $MemberOf -Counted $Counted }
function Xm { param([string]$Id, [int]$Number = 1, [string]$Code, $Recipients, [string[]]$Chronology = @(), [string[]]$Marks = @(), [int]$Sendings = 1, $Links = @(), [string]$Note = '', $Delay = $null) New-ExpectedMessage -MessageId (Mid $Id $Number) -Code $Code -Recipients $Recipients -Chronology $Chronology -Marks $Marks -Sendings $Sendings -Links $Links -Note $Note -Delay $Delay }

$outbound = 'Outbound to Internet'
$intra = 'Intra-Organization SMTP Send Connector'

# =============================================================================================================
# One set per result code (13.3)
# =============================================================================================================

$id = 'r-delivered-mailbox'
Write-ResultCase -Id $id -Kind result -Covers DeliveredToMailbox -CollectedServers EXCH01 -Description 'Mail from outside delivered to a mailbox of a collected server.' -Rows @(
    (Rx '10:00:00.100' $id $A), (Dl '10:00:00.400' $id $A)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $A DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Delivered'))
)

$id = 'r-duplicate-ignored'
Write-ResultCase -Id $id -Kind result -Covers DuplicateIgnored -CollectedServers EXCH01 -Description 'The recipient had the message already: the second delivery is ignored.' -Rows @(
    (Rx '10:00:00.100' $id $B), (Dl '10:00:00.400' $id $B -Event DUPLICATEDELIVER)
) -Messages @(
    (Xm $id -Code DuplicateIgnored -Recipients @((Rc $B DuplicateIgnored)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:DuplicateIgnored'))
)

$id = 'r-next-hop-uncollected'
Write-ResultCase -Id $id -Kind result -Covers NextHop -CollectedServers EXCH01 -Description 'Last event is a SEND to a server whose logs are not collected, with no proof that the mail left the organization.' -Rows @(
    (Sub '10:00:00.100' $id $P),
    (Ev '10:00:01.000' $id SEND -Rcpt $P -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $outbound -PeerIp '203.0.113.40' -PeerHost 'relay.northwind.example' -Direction Originating)
) -Messages @(
    (Xm $id -Code NextHop -Recipients @((Rc $P NextHop)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:HandedToUncollectedServer'))
)

$id = 'r-next-hop-outside'
Write-ResultCase -Id $id -Kind result -Covers NextHopOutside, NextHop -CollectedServers EXCH01 -Description 'SENDEXTERNAL accepted by the remote server for a foreign recipient: the existing proof rule. Message 2 has no proof (own domain); message 3 has no acceptance.' -Rows @(
    (Sub '10:00:00.100' $id $P),
    (Ev '10:00:01.000' $id SENDEXTERNAL -Rcpt $P -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $outbound -PeerIp '198.51.100.10' -PeerHost 'mx1.fabrikam.example' -Direction Originating),
    (Sub '10:05:00.100' $id $B -Number 2),
    (Ev '10:05:01.000' $id SENDEXTERNAL -Number 2 -Rcpt $B -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $outbound -PeerIp '198.51.100.10' -PeerHost 'mx1.fabrikam.example' -Direction Originating),
    (Sub '10:10:00.100' $id $N -Number 3),
    (Ev '10:10:01.000' $id SENDEXTERNAL -Number 3 -Rcpt $N -Status '' -From $A -Connector $outbound -PeerIp '203.0.113.40' -PeerHost 'mail.northwind.example' -Direction Originating)
) -Messages @(
    (Xm $id -Code NextHopOutside -Recipients @((Rc $P NextHopOutside)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:SentOutsideAccepted')),
    (Xm $id -Number 2 -Code NextHop -Recipients @((Rc $B NextHop)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:HandedToUncollectedServer') -Note 'The recipient is in an accepted domain of the organization: nothing proves that the mail left it.'),
    (Xm $id -Number 3 -Code NextHop -Recipients @((Rc $N NextHop)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:HandedToUncollectedServer') -Note 'The remote answer is missing: no acceptance, no proof.')
)

$id = 'r-next-hop-exchange-online'
Write-ResultCase -Id $id -Kind result -Covers NextHopExchangeOnline -CollectedServers EXCH01 -Description 'SEND through the connector of the hybrid configuration to Exchange Online.' -Rows @(
    (Sub '10:00:00.100' $id $C),
    (Ev '10:00:01.000' $id SEND -Rcpt $C -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector "Outbound to Office 365 - $(Get-FixtureGuid 'hybrid')" -PeerIp '203.0.113.60' -PeerHost 'contoso-com.mail.protection.outlook.com' -Direction Originating)
) -Messages @(
    (Xm $id -Code NextHopExchangeOnline -Recipients @((Rc $C NextHopExchangeOnline)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:HandedToUncollectedServer'))
)

$id = 'r-next-hop-edge'
Write-ResultCase -Id $id -Kind result -Covers NextHopEdge, NextHop -CollectedServers EXCH01 -EdgeServers 'edge01.contoso.com' -Description 'SEND to a server that Discover recorded as an Edge Transport server. Message 2 goes to a host whose name contains "edge" that Discover does not know: no Edge claim.' -Rows @(
    (Sub '10:00:00.100' $id $P),
    (Ev '10:00:01.000' $id SEND -Rcpt $P -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector 'EdgeSync - Default-First-Site-Name to Internet' -PeerIp '10.20.1.5' -PeerHost 'edge01.contoso.com' -Direction Originating),
    (Sub '10:05:00.100' $id $N -Number 2),
    (Ev '10:05:01.000' $id SEND -Number 2 -Rcpt $N -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $outbound -PeerIp '203.0.113.41' -PeerHost 'edge-relay.northwind.example' -Direction Originating)
) -Messages @(
    (Xm $id -Code NextHopEdge -Recipients @((Rc $P NextHopEdge)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:HandedToUncollectedServer')),
    (Xm $id -Number 2 -Code NextHop -Recipients @((Rc $N NextHop)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:HandedToUncollectedServer') -Note 'The mapping never assumes an Edge server from a host name.')
)

$id = 'r-collected-server-no-event'
Write-ResultCase -Id $id -Kind result -Covers CollectedServerNoEvent -CollectedServers EXCH01, EXCH02 -Description 'Hand-off to a collected server (its log folder exists) that has no event for the message.' -Rows @(
    (Sub '10:00:00.100' $id $B),
    (Ev '10:00:01.000' $id SEND -Rcpt $B -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $intra -PeerIp '10.20.0.12' -PeerHost 'exch02.contoso.com' -Direction Originating)
) -Messages @(
    (Xm $id -Code CollectedServerNoEvent -Recipients @((Rc $B CollectedServerNoEvent)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:PassedToServer'))
)

$id = 'r-received-no-later-event'
Write-ResultCase -Id $id -Kind result -Covers ReceivedNoLaterEvent -CollectedServers EXCH01 -EndOfLogs "$($script:Day)T16:00:00Z" -Description 'Received three days before the end of the logs, no later event: past the expiry time.' -Rows @(
    (Rx '2026-11-16T09:00:00.100Z' $id $A)
) -Messages @(
    (Xm $id -Code ReceivedNoLaterEvent -Recipients @((Rc $A ReceivedNoLaterEvent)) -Chronology @('EXCH01:ReceivedFromOutside'))
)

$id = 'r-delayed-in-queue'
$defer = '451 4.4.0 Primary target IP address responded with: "421 4.4.2 Connection dropped"'
Write-ResultCase -Id $id -Kind result -Covers DelayedInQueue -CollectedServers EXCH01 -EndOfLogs "$($script:Day)T15:00:00Z" -Description 'Four deferrals, the last one 10 minutes before the end of the logs: still in a queue.' -Rows @(
    (Sub '14:00:00.100' $id $P),
    (Ev '14:05:00.000' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '14:20:00.000' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '14:35:00.000' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '14:50:00.000' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating)
) -Messages @(
    (Xm $id -Code DelayedInQueue -Recipients @((Rc $P DelayedInQueue)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:Deferred') -Delay ([ordered]@{ deferrals = 4; firstUtc = "$($script:Day)T14:05:00Z"; lastUtc = "$($script:Day)T14:50:00Z"; ended = $false }))
)

$id = 'r-awaiting-moderation'
Write-ResultCase -Id $id -Kind result -Covers AwaitingModeration, AwaitingModerator -CollectedServers EXCH01 -Description 'A moderated list: the approval request was created and nobody decided yet.' -Rows @(
    (Rx '15:00:00.100' $id 'sales-list@contoso.com'),
    (Ev '15:00:00.900' $id INITMESSAGECREATED -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent')
) -Messages @(
    (Xm $id -Code AwaitingModeration -Recipients @((Rc 'sales-list@contoso.com' AwaitingModeration)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:AwaitingModerator'))
)

$id = 'r-in-progress'
Write-ResultCase -Id $id -Kind result -Covers InProgress -CollectedServers EXCH01 -EndOfLogs "$($script:Day)T16:00:00Z" -Description 'Received 90 seconds before the end of the logs of its server: no verdict yet.' -Rows @(
    (Rx '15:58:30.100' $id $A)
) -Messages @(
    (Xm $id -Code InProgress -Recipients @((Rc $A InProgress)) -Chronology @('EXCH01:ReceivedFromOutside'))
)

$id = 'r-rejected-by-transport-rule'
Write-ResultCase -Id $id -Kind result -Covers RejectedByTransportRule, RuleApplied -CollectedServers EXCH01 -Description 'A transport rule rejects the message with its own text; the rule identifier is in custom-data.' -Rows @(
    (Rx '10:00:00.100' $id $A),
    (Ev '10:00:00.300' $id AGENTINFO -Source AGENT -Rcpt $A -Context 'Transport Rule Agent' -Custom (Rule $id)),
    (Ev '10:00:00.400' $id FAIL -Source AGENT -Rcpt $A -Status '550 5.7.1 TRANSPORT.RULES.RejectMessage; the message was rejected by organization policy' -Context 'Transport Rule Agent')
) -Messages @(
    (Xm $id -Code RejectedByTransportRule -Recipients @((Rc $A RejectedByTransportRule)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:RuleApplied', 'EXCH01:Failed'))
) -Extra @{ ruleIds = @([ordered]@{ messageId = (Mid $id); ruleId = (Get-FixtureGuid "rule$id"); action = 'RejectMessage'; mode = 'Enforce' }) }

$id = 'r-rejected-by-destination'
Write-ResultCase -Id $id -Kind result -Covers RejectedByDestination -CollectedServers EXCH01 -Description 'FAIL after a 5xx answer of the next host.' -Rows @(
    (Sub '10:00:00.100' $id $P),
    (Ev '10:00:02.000' $id FAIL -Rcpt $P -Status '550 5.4.1 Recipient address rejected: Access denied' -From $A -Connector $outbound -PeerIp '198.51.100.10' -PeerHost 'mx1.fabrikam.example' -Direction Originating)
) -Messages @(
    (Xm $id -Code RejectedByDestination -Recipients @((Rc $P RejectedByDestination)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:Failed'))
)

$id = 'r-recipient-not-found'
Write-ResultCase -Id $id -Kind result -Covers RecipientNotFound -CollectedServers EXCH01 -Description 'Both spellings of the unknown-recipient code.' -Rows @(
    (Rx '10:00:00.100' $id 'nobody@contoso.com'),
    (Ev '10:00:00.500' $id FAIL -Source ROUTING -Rcpt 'nobody@contoso.com' -Status '550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup'),
    (Rx '10:05:00.100' $id 'nobody2@contoso.com' -Number 2),
    (Ev '10:05:00.500' $id FAIL -Source ROUTING -Number 2 -Rcpt 'nobody2@contoso.com' -Status '550 5.1.1 RESOLVER.ADR.ExRecipNotFound; not found')
) -Messages @(
    (Xm $id -Code RecipientNotFound -Recipients @((Rc 'nobody@contoso.com' RecipientNotFound)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed')),
    (Xm $id -Number 2 -Code RecipientNotFound -Recipients @((Rc 'nobody2@contoso.com' RecipientNotFound)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed'))
)

$id = 'r-mailbox-full'
Write-ResultCase -Id $id -Kind result -Covers MailboxFull -CollectedServers EXCH01 -Description 'The store refuses the delivery: quota exceeded.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.700' $id FAIL -Source STOREDRIVER -Rcpt $B -Status '552 5.2.2 STOREDRV.Deliver.Exception:QuotaExceededException.MapiExceptionShutoffQuotaExceeded; Failed to process message due to a permanent exception with message The quota was exceeded')
) -Messages @(
    (Xm $id -Code MailboxFull -Recipients @((Rc $B MailboxFull)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed'))
)

$id = 'r-not-allowed'
Write-ResultCase -Id $id -Kind result -Covers NotAllowed -CollectedServers EXCH01 -Description 'Restrictions of the recipient: a group that requires sign-in, a size limit, authentication required.' -Rows @(
    (Rx '10:00:00.100' $id $LIST),
    (Ev '10:00:00.500' $id FAIL -Source ROUTING -Rcpt $LIST -Status '550 5.7.133 RESOLVER.RST.SenderNotAuthenticatedForGroup; authentication required'),
    (Rx '10:05:00.100' $id $B -Number 2 -Size 41943040),
    (Ev '10:05:00.500' $id FAIL -Source ROUTING -Number 2 -Rcpt $B -Status '550 5.2.3 RESOLVER.RST.RecipSizeLimit; message too large for this recipient'),
    (Rx '10:10:00.100' $id $C -Number 3),
    (Ev '10:10:00.500' $id FAIL -Source ROUTING -Number 3 -Rcpt $C -Status '550 5.7.1 RESOLVER.RST.AuthRequired; authentication required')
) -Messages @(
    (Xm $id -Code NotAllowed -Recipients @((Rc $LIST NotAllowed)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed')),
    (Xm $id -Number 2 -Code NotAllowed -Recipients @((Rc $B NotAllowed)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed')),
    (Xm $id -Number 3 -Code NotAllowed -Recipients @((Rc $C NotAllowed)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed'))
)

$id = 'r-expired'
Write-ResultCase -Id $id -Kind result -Covers Expired, Deferred -CollectedServers EXCH01 -Description 'Three deferrals over two days, then the message expires (4.4.7).' -Rows @(
    (Sub '2026-11-17T09:00:00.100Z' $id $P),
    (Ev '2026-11-17T09:05:00.000Z' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '2026-11-18T09:00:00.000Z' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '2026-11-19T08:55:00.000Z' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '2026-11-19T09:00:00.000Z' $id FAIL -Rcpt $P -Status '550 4.4.7 QUEUE.Expired; message expired' -From $A -Direction Originating)
) -Messages @(
    (Xm $id -Code Expired -Recipients @((Rc $P Expired)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:Deferred', 'EXCH01:Failed') -Delay ([ordered]@{ deferrals = 3; firstUtc = '2026-11-17T09:05:00Z'; lastUtc = '2026-11-19T08:55:00Z'; ended = $true }))
)

$id = 'r-moderator-rejected'
Write-ResultCase -Id $id -Kind result -Covers ModeratorRejected, ModeratorRejected -CollectedServers EXCH01 -Description 'The moderator rejects the message.' -Rows @(
    (Rx '10:00:00.100' $id 'sales-list@contoso.com'),
    (Ev '10:00:00.900' $id INITMESSAGECREATED -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent'),
    (Ev '10:30:00.000' $id MODERATORREJECT -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent')
) -Messages @(
    (Xm $id -Code ModeratorRejected -Recipients @((Rc 'sales-list@contoso.com' ModeratorRejected)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:AwaitingModerator', 'EXCH01:ModeratorRejected'))
)

$id = 'r-moderation-expired'
Write-ResultCase -Id $id -Kind result -Covers ModerationExpired -CollectedServers EXCH01 -Description 'Nobody answered the approval request in time.' -Rows @(
    (Rx '2026-11-17T10:00:00.100Z' $id 'sales-list@contoso.com'),
    (Ev '2026-11-17T10:00:00.900Z' $id INITMESSAGECREATED -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent'),
    (Ev '2026-11-19T10:00:00.000Z' $id MODERATIONEXPIRE -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent')
) -Messages @(
    (Xm $id -Code ModerationExpired -Recipients @((Rc 'sales-list@contoso.com' ModerationExpired)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:AwaitingModerator', 'EXCH01:ModerationExpired'))
)

$id = 'r-deleted-by-rule-or-agent'
Write-ResultCase -Id $id -Kind result -Covers DeletedByRuleOrAgent -CollectedServers EXCH01 -Description 'A transport rule deletes the message without a reply.' -Rows @(
    (Rx '10:00:00.100' $id $A),
    (Ev '10:00:00.300' $id AGENTINFO -Source AGENT -Rcpt $A -Context 'Transport Rule Agent' -Custom (Rule $id 'DeleteMessage')),
    (Ev '10:00:00.400' $id DROP -Source AGENT -Rcpt $A -Context 'Transport Rule Agent')
) -Messages @(
    (Xm $id -Code DeletedByRuleOrAgent -Recipients @((Rc $A DeletedByRuleOrAgent)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:RuleApplied', 'EXCH01:DeletedByRuleOrAgent'))
)

$id = 'r-poison'
Write-ResultCase -Id $id -Kind result -Covers Poison, PoisonSetAside -CollectedServers EXCH01 -Description 'The server sets the message aside after repeated crashes.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:20:00.000' $id POISONMESSAGE -Source ROUTING -Rcpt $B -Status '')
) -Messages @(
    (Xm $id -Code Poison -Recipients @((Rc $B Poison)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:PoisonSetAside'))
)

$id = 'r-could-not-be-delivered'
Write-ResultCase -Id $id -Kind result -Covers CouldNotBeDelivered, BadMail -CollectedServers EXCH01 -Description 'A FAIL with a code the model does not know, and a BADMAIL.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.800' $id FAIL -Source SMTP -Rcpt $B -Status '554 5.6.0 Corrupt message content'),
    (Rx '10:05:00.100' $id $C -Number 2),
    (Ev '10:05:00.800' $id BADMAIL -Source SMTP -Number 2 -Rcpt $C -Status '')
) -Messages @(
    (Xm $id -Code CouldNotBeDelivered -Recipients @((Rc $B CouldNotBeDelivered)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed')),
    (Xm $id -Number 2 -Code CouldNotBeDelivered -Recipients @((Rc $C CouldNotBeDelivered)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:BadMail'))
)

$id = 'r-suppressed-by-design'
Write-ResultCase -Id $id -Kind result -Covers SuppressedByDesign, NotSentByDesign -CollectedServers EXCH01 -Description 'An automatic reply and an automatic forward that must not leave the organization: the suppression codes.' -Rows @(
    (Sub '10:00:00.100' $id $P -From $B),
    (Ev '10:00:00.600' $id DROP -Source AGENT -Rcpt $P -Status '250 2.1.5 RESOLVER.OOF.IntToExt; OOF message dropped' -From $B -Direction Originating),
    (Sub '10:05:00.100' $id $N -Number 2 -From $B),
    (Ev '10:05:00.600' $id DROP -Source AGENT -Number 2 -Rcpt $N -Status '250 2.1.5 RESOLVER.MSGTYPE.AF; automatic forward dropped' -From $B -Direction Originating)
) -Messages @(
    (Xm $id -Code SuppressedByDesign -Recipients @((Rc $P SuppressedByDesign)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:NotSentByDesign')),
    (Xm $id -Number 2 -Code SuppressedByDesign -Recipients @((Rc $N SuppressedByDesign)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:NotSentByDesign'))
)

# Refused at the door: no tracking event, only the protocol log.
function New-DoorSet {
    param([string]$Id, [string]$Code, [string]$Status, [string]$Detail, $Steps, [string]$Session, [string]$Description, [string]$Resp = '', [string]$Enhanced = '')
    $remote = '198.51.100.23:51234'
    $lines = New-SmtpSession -Id $Session -Connector 'EXCH01\Default EXCH01' -Local '10.20.0.11:25' -Remote $remote -Start '09:00:00.000' -Steps $Steps
    $file = 'EXCH01/FrontEnd/ProtocolLog/SmtpReceive/RECV2026111909-1.LOG'
    Write-FixtureText "Results/$Id/$file" (Get-SmtpFileLines -Kind Receive -FirstTime '09:00:00.000' -Lines $lines)
    Write-ResultCase -Id $Id -Kind result -Covers $Code -CollectedServers EXCH01 -Description $Description -SmtpFiles @($file) -SmtpSessions @(
        [ordered]@{ sessionId = $Session; status = $Status; response = $Resp; enhanced = $Enhanced; code = $Code; codeValue = $script:Codes[$Code]; detail = $Detail }
    )
}

function Get-Steps {
    param([object[]]$Prefix, [object[]]$More)
    $list = [Collections.Generic.List[object]]::new()
    foreach ($step in $Prefix) { $list.Add($step) }
    foreach ($step in $More) { $list.Add($step) }
    , $list.ToArray()
}
$ready = @('+', '', ''), @('>', '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready at Thu, 19 Nov 2026 09:00:00 +0000', ''), @('<', 'EHLO scan.fabrikam.example', ''), @('>', '250  exch01.contoso.com Hello [198.51.100.23] SIZE 37748736 PIPELINING DSN ENHANCEDSTATUSCODES STARTTLS 8BITMIME', '')
$quit = @('<', 'QUIT', ''), @('>', '221 2.0.0 Service closing transmission channel', ''), @('-', '', 'Local')
New-DoorSet -Id 'r-smtp-rejected' -Code SmtpRejected -Status refused -Resp '550' -Enhanced '5.7.1' -Detail 'RCPT TO answered with a permanent refusal' -Session '08DE000000000A01' -Description 'The recipient is refused during the SMTP conversation (relay denied).' -Steps (Get-Steps $ready (@(
    @('<', 'MAIL FROM:<sender@fabrikam.example> SIZE=2048', ''), @('>', '250 2.1.0 Sender OK', ''), @('<', 'RCPT TO:<someone@northwind.example>', ''), @('>', '550 5.7.1 Unable to relay', '')) + $quit))
New-DoorSet -Id 'r-smtp-retry-asked' -Code SmtpRetryAsked -Status retry -Resp '451' -Enhanced '4.7.0' -Detail 'MAIL FROM answered with a temporary error' -Session '08DE000000000A02' -Description 'The server asks the sender to try again later.' -Steps (Get-Steps $ready (@(
    @('<', 'MAIL FROM:<sender@fabrikam.example> SIZE=2048', ''), @('>', '451 4.7.0 Temporary server error. Please try again later. PRX4', '')) + $quit))
New-DoorSet -Id 'r-smtp-not-completed' -Code SmtpNotCompleted -Status incomplete -Resp '' -Enhanced '' -Detail 'the sender left after RCPT TO, before the data' -Session '08DE000000000A03' -Description 'The sender disconnects before the data: nothing was accepted.' -Steps (Get-Steps $ready @(
    @('<', 'MAIL FROM:<sender@fabrikam.example> SIZE=2048', ''), @('>', '250 2.1.0 Sender OK', ''), @('<', 'RCPT TO:<alice@contoso.com>', ''), @('>', '250 2.1.5 Recipient OK', ''), @('-', '', 'Remote(SocketError)')))

$id = 'r-list-expanded'
Write-ResultCase -Id $id -Kind result -Covers ListExpanded, ListExpanded -CollectedServers EXCH01 -Description 'A distribution list replaced by its members: shown, never counted as a recipient.' -Rows @(
    (Rx '10:00:00.100' $id $LIST),
    (Ev '10:00:00.300' $id EXPAND -Source ROUTING -Rcpt "$A;$B;$C" -Related $LIST -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded'),
    (Ev '10:00:00.310' $id DROP -Source ROUTING -Rcpt $LIST -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded'),
    (Dl '10:00:00.900' $id "$A;$B;$C")
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $LIST ListExpanded -Counted $false), (Rc $A DeliveredToMailbox $LIST), (Rc $B DeliveredToMailbox $LIST), (Rc $C DeliveredToMailbox $LIST)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:ListExpanded', 'EXCH01:Delivered'))
)

$id = 'r-address-resolved'
Write-ResultCase -Id $id -Kind result -Covers AddressResolved -CollectedServers EXCH01 -Description 'An alias address replaced by the primary address of the same recipient.' -Rows @(
    (Rx '10:00:00.100' $id 'a.smith@contoso.com'),
    (Ev '10:00:00.300' $id RESOLVE -Source ROUTING -Rcpt $A -Related 'a.smith@contoso.com' -Status '250 2.1.5 Resolved'),
    (Dl '10:00:00.900' $id $A)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc 'a.smith@contoso.com' AddressResolved -Counted $false), (Rc $A DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:AddressResolved', 'EXCH01:Delivered'))
)

$id = 'r-redirected'
Write-ResultCase -Id $id -Kind result -Covers Redirected -CollectedServers EXCH01 -Description 'A forwarding setting redirects the message to another recipient.' -Rows @(
    (Rx '10:00:00.100' $id $A),
    (Ev '10:00:00.300' $id REDIRECT -Source ROUTING -Rcpt $C -Related $A -Status '250 2.1.5 Redirected'),
    (Dl '10:00:00.900' $id $C)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $A Redirected -Counted $false), (Rc $C DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Redirected', 'EXCH01:Delivered'))
)

# =============================================================================================================
# Precedence (13.3): every pair of terminal events, in both orders
# =============================================================================================================

$terminals = [ordered]@{
    Delivered = @{ Code = 'DeliveredToMailbox'; Step = 'Delivered' }
    Failed = @{ Code = 'RecipientNotFound'; Step = 'Failed' }
    Suppressed = @{ Code = 'SuppressedByDesign'; Step = 'NotSentByDesign' }
    Deleted = @{ Code = 'DeletedByRuleOrAgent'; Step = 'DeletedByRuleOrAgent' }
    Poison = @{ Code = 'Poison'; Step = 'PoisonSetAside' }
}
function New-TerminalRow {
    param([string]$Kind, [string]$T, [string]$Id, [int]$Number, [string]$Rcpt)
    switch ($Kind) {
        'Delivered' { Dl $T $Id $Rcpt -Number $Number }
        'Failed' { Ev $T $Id FAIL -Source ROUTING -Number $Number -Rcpt $Rcpt -Status '550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup' }
        'Suppressed' { Ev $T $Id DROP -Source AGENT -Number $Number -Rcpt $Rcpt -Status '250 2.1.5 RESOLVER.OOF.ExtToInt; OOF message dropped' }
        'Deleted' { Ev $T $Id DROP -Source AGENT -Number $Number -Rcpt $Rcpt -Context 'Transport Rule Agent' }
        'Poison' { Ev $T $Id POISONMESSAGE -Source ROUTING -Number $Number -Rcpt $Rcpt }
    }
}
$id = 't-precedence-pairs'
$rows = @(); $messages = @(); $n = 0
foreach ($first in $terminals.Keys) {
    foreach ($second in $terminals.Keys) {
        if ($first -eq $second) { continue }
        $n++
        $rcpt = "pair$n@contoso.com"
        $rows += Rx "10:$('{0:D2}' -f $n):00.100" $id $rcpt -Number $n
        $rows += New-TerminalRow $first "10:$('{0:D2}' -f $n):01.000" $id $n $rcpt
        $rows += New-TerminalRow $second "10:$('{0:D2}' -f $n):02.000" $id $n $rcpt
        $messages += Xm $id -Number $n -Code $terminals[$second].Code -Recipients @((Rc $rcpt $terminals[$second].Code)) -Marks ContradictoryEvents `
            -Chronology @('EXCH01:ReceivedFromOutside', "EXCH01:$($terminals[$first].Step)", "EXCH01:$($terminals[$second].Step)") -Note "${first} then ${second}: the later terminal event is the result."
    }
}
Write-ResultCase -Id $id -Kind precedence -Covers ContradictoryEvents -CollectedServers EXCH01 -Description 'Twenty messages: every ordered pair of different terminal events on one recipient. The later one is the result; the message is marked contradictory.' -Rows $rows -Messages $messages

$id = 'p-deferral-ended'
Write-ResultCase -Id $id -Kind precedence -Covers Deferred -CollectedServers EXCH01 -Description 'A deferral that ended is not a result: the message is delivered after a delay, three retries.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:05:00.000' $id DEFER -Source SMTP -Rcpt $B -Status $defer),
    (Ev '10:20:00.000' $id DEFER -Source SMTP -Rcpt $B -Status $defer),
    (Ev '10:35:00.000' $id DEFER -Source SMTP -Rcpt $B -Status $defer),
    (Dl '10:40:00.000' $id $B)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Deferred', 'EXCH01:Delivered') -Delay ([ordered]@{ deferrals = 3; firstUtc = "$($script:Day)T10:05:00Z"; lastUtc = "$($script:Day)T10:35:00Z"; ended = $true }))
)

$id = 'p-hand-off-collected-with-events'
Write-ResultCase -Id $id -Kind precedence -Covers PassedToServer -CollectedServers EXCH01, EXCH02 -Description 'Hand-off to a collected server that has the events: the journey continues there and its own last event decides.' -Rows @(
    (Sub '10:00:00.100' $id $B),
    (Ev '10:00:01.000' $id SEND -Rcpt $B -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $intra -PeerIp '10.20.0.12' -PeerHost 'exch02.contoso.com' -Direction Originating),
    (New-TrackRow -Server EXCH02 -Time '10:00:01.300' -Event RECEIVE -Source SMTP -Mid (Mid $id) -Iid (Iid $id 1 2) -Net (Nid $id) -Rcpt $B -From $A -ClientIp '10.20.0.11' -ClientHost 'exch01.contoso.com' -Connector 'EXCH02\Default EXCH02' -Direction Originating),
    (Dl '10:00:02.000' $id $B -Server EXCH02 -From $A -Iid (Iid $id 1 2) -Direction Originating)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:PassedToServer', 'EXCH02:ReceivedFromServer', 'EXCH02:Delivered'))
)

# =============================================================================================================
# One set per sentence of the chronology (13.4) that no result set shows
# =============================================================================================================

$id = 's-submitted-passed-received'
Write-ResultCase -Id $id -Kind sentence -Covers SubmittedByMailbox, PassedToServer, ReceivedFromServer -CollectedServers EXCH01, EXCH02 -Description 'A mailbox submits for a recipient on another collected server: the block of the second server starts with its receipt from the first.' -Rows @(
    (Sub '10:00:00.100' $id $B),
    (Ev '10:00:01.000' $id SEND -Rcpt $B -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $intra -PeerIp '10.20.0.12' -PeerHost 'exch02.contoso.com' -Direction Originating),
    (New-TrackRow -Server EXCH02 -Time '10:00:01.300' -Event RECEIVE -Source SMTP -Mid (Mid $id) -Iid (Iid $id 1 2) -Net (Nid $id) -Rcpt $B -From $A -ClientIp '10.20.0.11' -ClientHost 'exch01.contoso.com' -Connector 'EXCH02\Default EXCH02' -Direction Originating),
    (Dl '10:00:02.000' $id $B -Server EXCH02 -From $A -Iid (Iid $id 1 2) -Direction Originating)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:PassedToServer', 'EXCH02:ReceivedFromServer', 'EXCH02:Delivered'))
)

$id = 's-new-copy'
Write-ResultCase -Id $id -Kind sentence -Covers NewCopyCreated -CollectedServers EXCH01 -Description 'A resubmission by an agent creates a new copy with a new internal number: still one message, one sending.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.500' $id RESUBMIT -Source AGENT -Rcpt $B -Context 'Transport Rule Agent'),
    (Ev '10:00:00.510' $id RECEIVE -Source AGENT -Rcpt $B -Iid (Iid $id 1 9) -Context 'Transport Rule Agent'),
    (Dl '10:00:01.000' $id $B -Iid (Iid $id 1 9))
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:NewCopyCreated', 'EXCH01:Delivered'))
)

$id = 's-rule-applied'
Write-ResultCase -Id $id -Kind sentence -Covers RuleApplied -CollectedServers EXCH01 -Description 'AGENTINFO is folded unless a rule acted. Message 1: a rule added a disclaimer. Message 2: the rule agent ran and changed nothing.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.300' $id AGENTINFO -Source AGENT -Rcpt $B -Context 'Transport Rule Agent' -Custom (Rule $id 'AppendDisclaimer')),
    (Dl '10:00:00.900' $id $B),
    (Rx '10:05:00.100' $id $B -Number 2),
    (Ev '10:05:00.300' $id AGENTINFO -Source AGENT -Number 2 -Rcpt $B -Context 'Transport Rule Agent' -Custom "S:TRA=ETRP|ruleId=$(Get-FixtureGuid 'noaction')|ExecW=0|ExecC=0|ExecT=0"),
    (Dl '10:05:00.900' $id $B -Number 2)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:RuleApplied', 'EXCH01:Delivered')),
    (Xm $id -Number 2 -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:FoldedTechnical', 'EXCH01:Delivered') -Note 'The agent step stays folded: no rule acted.')
)

$id = 's-list-empty'
Write-ResultCase -Id $id -Kind sentence -Covers ListEmpty, SuppressedByDesign -CollectedServers EXCH01 -Description 'A distribution list without member: nobody receives the message, which is not a failure.' -Rows @(
    (Rx '10:00:00.100' $id 'empty-list@contoso.com'),
    (Ev '10:00:00.300' $id EXPAND -Source ROUTING -Rcpt '' -Related 'empty-list@contoso.com'),
    (Ev '10:00:00.310' $id DROP -Source ROUTING -Rcpt 'empty-list@contoso.com' -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded')
) -Messages @(
    (Xm $id -Code SuppressedByDesign -Recipients @((Rc 'empty-list@contoso.com' SuppressedByDesign)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:ListEmpty'))
)

$id = 's-transfer'
Write-ResultCase -Id $id -Kind sentence -Covers SplitIntoCopies -CollectedServers EXCH01 -Description 'The server splits the message into copies (recipient limits): one message, one sending.' -Rows @(
    (Rx '10:00:00.100' $id "$B;$C"),
    (Ev '10:00:00.400' $id TRANSFER -Source ROUTING -Rcpt $C -Iid (Iid $id 1 5) -Context 'recipient limits'),
    (Dl '10:00:00.900' $id $B),
    (Dl '10:00:01.000' $id $C -Iid (Iid $id 1 5))
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox), (Rc $C DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:SplitIntoCopies', 'EXCH01:Delivered'))
)

$id = 's-moderator-approved'
Write-ResultCase -Id $id -Kind sentence -Covers ModeratorApproved -CollectedServers EXCH01 -Description 'A moderator approves: the message continues to the members.' -Rows @(
    (Rx '10:00:00.100' $id 'sales-list@contoso.com'),
    (Ev '10:00:00.900' $id INITMESSAGECREATED -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent'),
    (Ev '10:30:00.000' $id MODERATORAPPROVE -Source AGENT -Rcpt 'sales-list@contoso.com' -Related 'sales-list@contoso.com' -Context 'Approval Agent'),
    (Dl '10:30:01.000' $id "$A;$B")
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc 'sales-list@contoso.com' ListExpanded -Counted $false), (Rc $A DeliveredToMailbox 'sales-list@contoso.com'), (Rc $B DeliveredToMailbox 'sales-list@contoso.com')) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:AwaitingModerator', 'EXCH01:ModeratorApproved', 'EXCH01:Delivered'))
)

$id = 's-submit-delayed'
Write-ResultCase -Id $id -Kind sentence -Covers MailboxSubmitDelayed -CollectedServers EXCH01 -EndOfLogs "$($script:Day)T10:20:00Z" -Description 'The mailbox server cannot hand the message to transport: delayed.' -Rows @(
    (Ev '10:00:00.100' $id SUBMITDEFER -Source STOREDRIVER -Rcpt $B -From $A -Direction Originating -Status '451 4.4.0 Transport is unavailable'),
    (Ev '10:10:00.100' $id RESUBMITDEFER -Source STOREDRIVER -Rcpt $B -From $A -Direction Originating -Status '451 4.4.0 Transport is unavailable')
) -Messages @(
    (Xm $id -Code DelayedInQueue -Recipients @((Rc $B DelayedInQueue)) -Chronology @('EXCH01:MailboxSubmitDelayed'))
)

$id = 's-submit-failed'
Write-ResultCase -Id $id -Kind sentence -Covers MailboxSubmitFailed -CollectedServers EXCH01 -Description 'The mailbox server gives up handing the message to transport.' -Rows @(
    (Ev '10:00:00.100' $id SUBMITFAIL -Source STOREDRIVER -Rcpt $B -From $A -Direction Originating -Status '554 5.2.0 Message submission failed')
) -Messages @(
    (Xm $id -Code CouldNotBeDelivered -Recipients @((Rc $B CouldNotBeDelivered)) -Chronology @('EXCH01:MailboxSubmitFailed'))
)

$id = 's-throttle'
Write-ResultCase -Id $id -Kind sentence -Covers Throttled -CollectedServers EXCH01 -Description 'The server slowed this sender down; the mail is delivered.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.300' $id THROTTLE -Source AGENT -Rcpt $B -Context 'Throttling'),
    (Dl '10:00:01.300' $id $B)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Throttled', 'EXCH01:Delivered'))
)

$id = 's-folded-technical'
Write-ResultCase -Id $id -Kind sentence -Covers FoldedTechnical -CollectedServers EXCH01 -Description 'Agent and store events that change nothing stay folded: technical details only.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.200' $id PROCESS -Source AGENT -Rcpt $B -Context 'Meeting Message Processing Agent'),
    (Ev '10:00:00.210' $id PROCESSMEETINGMESSAGE -Source AGENT -Rcpt $B -Context 'Meeting Message Processing Agent'),
    (Ev '10:00:00.220' $id LOAD -Source AGENT -Rcpt $B -Context 'Load'),
    (Ev '10:00:00.230' $id SUPPRESSED -Source AGENT -Rcpt $B -Context 'Suppressed'),
    (Dl '10:00:00.900' $id $B),
    (Ev '10:00:01.000' $id NOTIFYMAPI -Source STOREDRIVER -Rcpt $B -Context 'Notify')
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:FoldedTechnical', 'EXCH01:Delivered'))
) -Extra @{ folded =@('PROCESS', 'PROCESSMEETINGMESSAGE', 'LOAD', 'SUPPRESSED', 'NOTIFYMAPI') }

$id = 's-shadow-redundancy'
Write-ResultCase -Id $id -Kind sentence -Covers ShadowRedundancyRemoved -CollectedServers EXCH01 -Description 'Shadow-redundancy events are removed at collection (Noise.IgnoredTrackingEvents) and never decide a result.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.200' $id HARECEIVE -Source SMTP -Rcpt $B -Connector 'EXCH01\Default EXCH01'),
    (Dl '10:00:00.900' $id $B),
    (Ev '10:00:01.000' $id HADISCARD -Source SMTP -Rcpt $B)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Delivered'))
) -Extra @{ removedAtCollection = @('HARECEIVE', 'HADISCARD') }

$id = 's-unknown-event'
Write-ResultCase -Id $id -Kind sentence -Covers UnknownEvent -CollectedServers EXCH01 -Description 'An event the model does not know is shown under its own name, counted, and does not change the result.' -Rows @(
    (Rx '10:00:00.100' $id $B),
    (Ev '10:00:00.300' $id FUTUREEVENT -Source AGENT -Rcpt $B -Context 'Future Agent'),
    (Dl '10:00:00.900' $id $B)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:UnknownEvent', 'EXCH01:Delivered'))
) -Extra @{ unknownEvents = @('FUTUREEVENT') }

$id = 's-smtp-session-linked'
$mid = Mid $id
$smtpSteps = @(@('+', '', ''), @('>', '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready', ''), @('<', 'EHLO mx1.fabrikam.example', ''), @('>', '250  exch01.contoso.com Hello [198.51.100.10]', ''),
    @('<', 'MAIL FROM:<partner@fabrikam.example> SIZE=4096', ''), @('>', '250 2.1.0 Sender OK', ''), @('<', "RCPT TO:<$B>", ''), @('>', '250 2.1.5 Recipient OK', ''), @('<', 'BDAT 4096 LAST', ''),
    @('>', "250 2.6.0 $mid [InternalId=$(Iid $id), Hostname=exch01.contoso.com] 4096 bytes in 0.1, 40.0 KB/sec Queued mail for delivery", ''), @('<', 'QUIT', ''), @('>', '221 2.0.0 Service closing transmission channel', ''), @('-', '', 'Local'))
$smtpFile = 'EXCH01/FrontEnd/ProtocolLog/SmtpReceive/RECV2026111910-1.LOG'
Write-FixtureText "Results/$id/$smtpFile" (Get-SmtpFileLines -Kind Receive -FirstTime '10:00:00.000' -Lines (New-SmtpSession -Id '08DE000000000B01' -Connector 'EXCH01\Default EXCH01' -Local '10.20.0.11:25' -Remote '198.51.100.10:50000' -Start '10:00:00.000' -Steps $smtpSteps))
Write-ResultCase -Id $id -Kind sentence -Covers SmtpSessionLinked -CollectedServers EXCH01 -SmtpFiles @($smtpFile) -Description 'The SMTP session that carried the message is linked by its Message-ID (exact text) and folded into the first step.' -Rows @(
    (Rx '10:00:00.100' $id $B), (Dl '10:00:00.400' $id $B)
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:SmtpSessionLinked', 'EXCH01:Delivered'))
) -SmtpSessions @([ordered]@{ sessionId = '08DE000000000B01'; linkedMessageId = $mid; linkedBy = 'exact' })

# =============================================================================================================
# Message identity (13.5): the nine cases, plus the marks that need their own data
# =============================================================================================================

$id = 'i-reused-message-id'
$app = 'noreply-app@contoso.com'; $reuse = '<app-heartbeat@contoso.com>'
$rows = @(); $n = 0
foreach ($spec in @(@('08:00:00.100', 'Daily report', $A, 5000), @('11:00:00.100', 'Invoice status', $B, 90000), @('14:00:00.100', 'Reminder', $C, 1200))) {
    $n++
    $rows += Ev $spec[0] $id RECEIVE -Source SMTP -Number $n -MessageId $reuse -Rcpt $spec[2] -From $app -Subject $spec[1] -Size $spec[3] -Net (Nid $id $n) -Iid (Iid $id $n) -Connector 'EXCH01\Default EXCH01' -Direction Incoming
    $rows += Dl ('{0:D2}:00:01.000' -f (5 + 3 * $n)) $id $spec[2] -Number $n -From $app -MessageId $reuse -Subject $spec[1]
}
Write-ResultCase -Id $id -Kind identity -Covers SeveralSendings, DifferentMessages -CollectedServers EXCH01 -Description 'An application reuses one Message-ID for every mail: one row, three sendings, shown as different messages.' -Rows $rows -Messages @(
    (New-ExpectedMessage -MessageId $reuse -Code DeliveredToMailbox -Recipients @((Rc $C DeliveredToMailbox)) -Marks SeveralSendings, DifferentMessages -Sendings 3 -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Delivered') -Note 'The row shows the latest sending; each sending is its own block of the detail.')
)

$id = 'i-leaves-and-returns'
Write-ResultCase -Id $id -Kind identity -Covers SeveralSendings -CollectedServers EXCH01 -Description 'A message leaves to an external list and comes back with the same Message-ID: two entries into the organization, two sendings.' -Rows @(
    (Sub '09:00:00.100' $id $P),
    (Ev '09:00:01.000' $id SENDEXTERNAL -Rcpt $P -Status '250 2.6.0 Queued mail for delivery' -From $A -Connector $outbound -PeerIp '198.51.100.10' -PeerHost 'mx1.fabrikam.example' -Direction Originating),
    (Ev '09:30:00.100' $id RECEIVE -Source SMTP -Number 2 -Rcpt $B -From $A -Net (Nid $id 2) -Iid (Iid $id 2) -MessageId (Mid $id) -ClientIp '198.51.100.10' -ClientHost 'mx1.fabrikam.example' -Connector 'EXCH01\Default EXCH01'),
    (Dl '09:30:01.000' $id $B -Number 2 -From $A -Net (Nid $id 2) -Iid (Iid $id 2) -MessageId (Mid $id))
) -Messages @(
    (New-ExpectedMessage -MessageId (Mid $id) -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Marks SeveralSendings -Sendings 2 -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Delivered'))
)

$id = 'i-resubmission'
Write-ResultCase -Id $id -Kind identity -Covers Resubmission -CollectedServers EXCH01 -Description 'Safety Net resubmits a delivered message: same network identifier, new internal number, a second delivery that is not a contradiction.' -Rows @(
    (Rx '10:00:00.100' $id $B), (Dl '10:00:00.400' $id $B),
    (Ev '10:30:00.000' $id RESUBMIT -Source AGENT -Rcpt $B -Iid (Iid $id 1 7) -Context 'Safety Net'),
    (Dl '10:30:00.500' $id $B -Iid (Iid $id 1 7))
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Delivered', 'EXCH01:NewCopyCreated', 'EXCH01:Delivered'))
)

$id = 'i-copies-by-exchange'
Write-ResultCase -Id $id -Kind identity -Covers CopiesByExchange -CollectedServers EXCH01 -Description 'Bifurcation of one message: three internal numbers on one server, one network identifier. Correctly one message.' -Rows @(
    (Rx '10:00:00.100' $id "$A;$B" -Iid (Iid $id 1 1)),
    (Ev '10:00:00.300' $id TRANSFER -Source ROUTING -Rcpt $A -Iid (Iid $id 1 2) -Context 'bifurcation'),
    (Ev '10:00:00.310' $id TRANSFER -Source ROUTING -Rcpt $B -Iid (Iid $id 1 3) -Context 'bifurcation'),
    (Dl '10:00:01.000' $id $A -Iid (Iid $id 1 2)), (Dl '10:00:01.100' $id $B -Iid (Iid $id 1 3))
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $A DeliveredToMailbox), (Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:SplitIntoCopies', 'EXCH01:Delivered'))
)

$id = 'i-same-message-several-servers'
Write-ResultCase -Id $id -Kind identity -Covers JoinedByHops -CollectedServers EXCH01, EXCH02 -Description 'The same message on two servers with a different internal number on each: joined by the hop, one sending.' -Rows @(
    (Rx '10:00:00.100' $id $B -Iid '510001'),
    (Ev '10:00:00.500' $id SEND -Rcpt $B -Status '250 2.6.0 Queued mail for delivery' -Iid '510001' -Connector $intra -PeerIp '10.20.0.12' -PeerHost 'exch02.contoso.com'),
    (New-TrackRow -Server EXCH02 -Time '10:00:00.700' -Event RECEIVE -Source SMTP -Mid (Mid $id) -Iid '520001' -Net (Nid $id) -Rcpt $B -ClientIp '10.20.0.11' -ClientHost 'exch01.contoso.com' -Connector 'EXCH02\Default EXCH02'),
    (Dl '10:00:01.000' $id $B -Server EXCH02 -Iid '520001')
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:PassedToServer', 'EXCH02:ReceivedFromServer', 'EXCH02:Delivered'))
)

$id = 'i-non-delivery-report'
$ndr = '<ndr.i-non-delivery-report.1@exch01.contoso.com>'
Write-ResultCase -Id $id -Kind identity -Covers NonDeliveryReport, HasReport, ReportSent -CollectedServers EXCH01 -Description 'A non-delivery report is a new message with its own Message-ID whose reference names the original: both rows are kept and linked both ways.' -Rows @(
    (Sub '10:00:00.100' $id 'nobody@contoso.com'),
    (Ev '10:00:00.600' $id FAIL -Source ROUTING -Rcpt 'nobody@contoso.com' -From $A -Direction Originating -Status '550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup'),
    (Ev '10:00:00.700' $id DSN -Source DSN -Rcpt $A -From $A -Direction Originating -Status '250 2.1.5 Delivery report generated'),
    (New-TrackRow -Server EXCH01 -Time '10:00:00.900' -Event RECEIVE -Source ROUTING -Mid $ndr -Iid (Iid $id 2) -Net (Nid $id 2) -Rcpt $A -From 'postmaster@contoso.com' -Ref (Mid $id) -Subject 'Undeliverable: Fixture message' -Direction Originating),
    (Dl '10:00:01.200' $id $A -Number 2 -From 'postmaster@contoso.com' -MessageId $ndr -Iid (Iid $id 2) -Net (Nid $id 2) -Direction Originating -Subject 'Undeliverable: Fixture message')
) -Messages @(
    (Xm $id -Code RecipientNotFound -Recipients @((Rc 'nobody@contoso.com' RecipientNotFound)) -Marks HasReport -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:Failed', 'EXCH01:ReportSent') -Links @([ordered]@{ type = 'ReportedBy'; messageId = $ndr })),
    (New-ExpectedMessage -MessageId $ndr -Code DeliveredToMailbox -Recipients @((Rc $A DeliveredToMailbox)) -Marks NonDeliveryReport -Chronology @('EXCH01:Delivered') -Links @([ordered]@{ type = 'ReportOf'; messageId = (Mid $id) }))
)

$id = 'i-delay-report'
$dly = '<dly.i-delay-report.1@exch01.contoso.com>'
Write-ResultCase -Id $id -Kind identity -Covers DelayReport -CollectedServers EXCH01 -EndOfLogs "$($script:Day)T14:30:00Z" -Description 'A delay report (the message is still being retried) is linked to the original like a non-delivery report.' -Rows @(
    (Sub '10:00:00.100' $id $P),
    (Ev '10:05:00.000' $id DEFER -Rcpt $P -Status $defer -From $A -Connector $outbound -Direction Originating),
    (Ev '14:00:00.000' $id DSN -Source DSN -Rcpt $A -From $A -Direction Originating -Status '250 2.1.5 Delay report generated'),
    (New-TrackRow -Server EXCH01 -Time '14:00:00.200' -Event RECEIVE -Source ROUTING -Mid $dly -Iid (Iid $id 2) -Net (Nid $id 2) -Rcpt $A -From 'postmaster@contoso.com' -Ref (Mid $id) -Subject 'Delayed: Fixture message' -Direction Originating),
    (Dl '14:00:00.500' $id $A -Number 2 -From 'postmaster@contoso.com' -MessageId $dly -Iid (Iid $id 2) -Net (Nid $id 2) -Direction Originating -Subject 'Delayed: Fixture message')
) -Messages @(
    (Xm $id -Code DelayedInQueue -Recipients @((Rc $P DelayedInQueue)) -Marks HasReport -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:Deferred', 'EXCH01:ReportSent') -Links @([ordered]@{ type = 'ReportedBy'; messageId = $dly })),
    (New-ExpectedMessage -MessageId $dly -Code DeliveredToMailbox -Recipients @((Rc $A DeliveredToMailbox)) -Marks DelayReport -Chronology @('EXCH01:Delivered') -Links @([ordered]@{ type = 'ReportOf'; messageId = (Mid $id) }))
)

$id = 'i-journal-and-approval'
$jrn = '<journal.i-journal-and-approval.1@exch01.contoso.com>'; $apr = '<approval.i-journal-and-approval.1@exch01.contoso.com>'
Write-ResultCase -Id $id -Kind identity -Covers JournalReport, ApprovalRequest -CollectedServers EXCH01 -Description 'System-generated messages (a journal report, an approval request) are rows of their own with a type, so that statistics can leave them out.' -Rows @(
    (New-TrackRow -Server EXCH01 -Time '10:00:00.100' -Event RECEIVE -Source ROUTING -Mid $jrn -Iid (Iid $id 1) -Net (Nid $id 1) -Rcpt 'archive@contoso.com' -From 'journal@contoso.com' -Subject 'Journal report' -Direction Originating -Context 'Journaling Agent'),
    (Dl '10:00:00.500' $id 'archive@contoso.com' -MessageId $jrn -Iid (Iid $id 1) -Net (Nid $id 1) -From 'journal@contoso.com' -Direction Originating -Subject 'Journal report'),
    (New-TrackRow -Server EXCH01 -Time '10:05:00.100' -Event RECEIVE -Source AGENT -Mid $apr -Iid (Iid $id 2) -Net (Nid $id 2) -Rcpt 'moderator@contoso.com' -From 'postmaster@contoso.com' -Subject 'Approval request' -Direction Originating -Context 'Approval Agent'),
    (Dl '10:05:00.500' $id 'moderator@contoso.com' -MessageId $apr -Iid (Iid $id 2) -Net (Nid $id 2) -From 'postmaster@contoso.com' -Direction Originating -Subject 'Approval request')
) -Messages @(
    (New-ExpectedMessage -MessageId $jrn -Code DeliveredToMailbox -Recipients @((Rc 'archive@contoso.com' DeliveredToMailbox)) -Marks JournalReport -Chronology @('EXCH01:Delivered')),
    (New-ExpectedMessage -MessageId $apr -Code DeliveredToMailbox -Recipients @((Rc 'moderator@contoso.com' DeliveredToMailbox)) -Marks ApprovalRequest -Chronology @('EXCH01:Delivered'))
)

$id = 'i-no-message-id'
Write-ResultCase -Id $id -Kind identity -Covers NoMessageId -CollectedServers EXCH01 -Description 'Events without a Message-ID: attached to the sending that owns their internal number on that server when there is one, else counted as unattached and left out of the list.' -Rows @(
    (Rx '10:00:00.100' $id $B -Iid '610001'),
    (Ev '10:00:00.300' $id DEFER -Source SMTP -Rcpt $B -Iid '610001' -MessageId '' -Status $defer),
    (Dl '10:00:00.900' $id $B -Iid '610001'),
    (Ev '10:10:00.000' $id PROCESS -Source AGENT -Rcpt $B -Iid '619999' -MessageId '' -Net '' -Context 'System')
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Deferred', 'EXCH01:Delivered'))
) -Extra @{ coverage = [ordered]@{ unattachedEvents = 1; unattachedInternalIds = @('619999') } }

$id = 'i-case-only-differs'
$caseA = '<CaseTest.1@mail.fabrikam.example>'; $caseB = '<casetest.1@mail.fabrikam.example>'; $own = '<Ownable.1@mail.fabrikam.example>'
$steps = @(@('+', '', ''), @('>', '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready', ''), @('<', 'EHLO mx1.fabrikam.example', ''), @('>', '250  exch01.contoso.com Hello [198.51.100.10]', ''))
function New-CaseSession {
    param([string]$Session, [string]$Reply, [string]$Rcpt)
    $steps + @(@('<', 'MAIL FROM:<partner@fabrikam.example> SIZE=4096', ''), @('>', '250 2.1.0 Sender OK', ''), @('<', "RCPT TO:<$Rcpt>", ''), @('>', '250 2.1.5 Recipient OK', ''), @('<', 'BDAT 4096 LAST', ''),
        @('>', "250 2.6.0 $Reply [InternalId=1, Hostname=exch01.contoso.com] 4096 bytes in 0.1, 40.0 KB/sec Queued mail for delivery", ''), @('<', 'QUIT', ''), @('>', '221 2.0.0 Service closing transmission channel', ''), @('-', '', 'Local'))
}
$smtpLines = @()
$smtpLines += New-SmtpSession -Id '08DE000000000C01' -Connector 'EXCH01\Default EXCH01' -Local '10.20.0.11:25' -Remote '198.51.100.10:50001' -Start '10:00:00.000' -Steps (New-CaseSession '08DE000000000C01' $caseA $A)
$smtpLines += New-SmtpSession -Id '08DE000000000C02' -Connector 'EXCH01\Default EXCH01' -Local '10.20.0.11:25' -Remote '198.51.100.10:50002' -Start '10:10:00.000' -Steps (New-CaseSession '08DE000000000C02' $caseB.ToUpperInvariant() $B)
$smtpLines += New-SmtpSession -Id '08DE000000000C03' -Connector 'EXCH01\Default EXCH01' -Local '10.20.0.11:25' -Remote '198.51.100.10:50003' -Start '10:20:00.000' -Steps (New-CaseSession '08DE000000000C03' $own.ToLowerInvariant() $C)
$smtpFile = 'EXCH01/FrontEnd/ProtocolLog/SmtpReceive/RECV2026111910-1.LOG'
Write-FixtureText "Results/$id/$smtpFile" (Get-SmtpFileLines -Kind Receive -FirstTime '10:00:00.000' -Lines $smtpLines)
Write-ResultCase -Id $id -Kind identity -Covers CaseOnly, SmtpLinkedIgnoringCase -CollectedServers EXCH01 -SmtpFiles @($smtpFile) -Description 'Message-IDs that differ only by letter case are two rows. An SMTP session is linked by exact text first; ignoring case only when exactly one journey can own it (and then it is marked).' -Rows @(
    (Ev '10:00:00.100' $id RECEIVE -Rcpt $A -MessageId $caseA -Net (Nid $id 1) -Iid (Iid $id 1) -Connector 'EXCH01\Default EXCH01' -ClientIp '198.51.100.10'),
    (Dl '10:00:00.500' $id $A -MessageId $caseA -Net (Nid $id 1) -Iid (Iid $id 1)),
    (Ev '10:10:00.100' $id RECEIVE -Rcpt $B -MessageId $caseB -Net (Nid $id 2) -Iid (Iid $id 2) -Connector 'EXCH01\Default EXCH01' -ClientIp '198.51.100.10'),
    (Dl '10:10:00.500' $id $B -MessageId $caseB -Net (Nid $id 2) -Iid (Iid $id 2)),
    (Ev '10:20:00.100' $id RECEIVE -Rcpt $C -MessageId $own -Net (Nid $id 3) -Iid (Iid $id 3) -Connector 'EXCH01\Default EXCH01' -ClientIp '198.51.100.10'),
    (Dl '10:20:00.500' $id $C -MessageId $own -Net (Nid $id 3) -Iid (Iid $id 3))
) -Messages @(
    (New-ExpectedMessage -MessageId $caseA -Code DeliveredToMailbox -Recipients @((Rc $A DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:SmtpSessionLinked', 'EXCH01:Delivered')),
    (New-ExpectedMessage -MessageId $caseB -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Delivered') -Note 'Its session says the identifier in capitals: it matches both rows ignoring case, so it is linked to neither.'),
    (New-ExpectedMessage -MessageId $own -Code DeliveredToMailbox -Recipients @((Rc $C DeliveredToMailbox)) -Marks SmtpLinkedIgnoringCase -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:SmtpSessionLinked', 'EXCH01:Delivered'))
) -SmtpSessions @(
    [ordered]@{ sessionId = '08DE000000000C01'; linkedMessageId = $caseA; linkedBy = 'exact' },
    [ordered]@{ sessionId = '08DE000000000C02'; linkedMessageId = $null; linkedBy = 'none' },
    [ordered]@{ sessionId = '08DE000000000C03'; linkedMessageId = $own; linkedBy = 'ignoringCase' }
)

$id = 'i-not-sure'
Write-ResultCase -Id $id -Kind identity -Covers NotSure -CollectedServers EXCH01 -Description 'Two entries of one Message-ID three seconds apart with no network identifier: the separation is not possible, so it is read as one sending with a doubt mark.' -Rows @(
    (Sub '10:00:00.100' $id $B -Net ''), (Sub '10:00:03.100' $id $B -Iid (Iid $id 1 4) -Net ''),
    (Dl '10:00:04.000' $id $B -From $A -Direction Originating -Net '' -Iid (Iid $id 1 1)), (Dl '10:00:04.500' $id $B -From $A -Direction Originating -Net '' -Iid (Iid $id 1 4))
) -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc $B DeliveredToMailbox)) -Marks NotSure -Chronology @('EXCH01:SubmittedByMailbox', 'EXCH01:Delivered'))
)

$id = 'i-cut-in-storage'
$members = 1..5000 | ForEach-Object { 'member{0:D4}@contoso.com' -f $_ }
$rows = @(
    (Rx '10:00:00.100' $id 'big-list@contoso.com'),
    (Ev '10:00:00.300' $id EXPAND -Source ROUTING -Rcpt ($members -join ';') -Related 'big-list@contoso.com' -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' -Net (Nid $id)),
    (Ev '10:00:00.310' $id DROP -Source ROUTING -Rcpt 'big-list@contoso.com' -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded')
)
for ($k = 0; $k -lt 5; $k++) { $rows += Dl ('10:00:0{0}.000' -f (1 + $k)) $id (($members[($k * 1000)..($k * 1000 + 999)]) -join ';') }
$longReason = '550 5.7.1 TRANSPORT.RULES.RejectMessage; ' + ('The policy of the organization does not allow this kind of attachment. ' * 40)
$rows += Rx '11:00:00.100' $id $A -Number 2
$rows += Ev '11:00:00.400' $id FAIL -Source AGENT -Number 2 -Rcpt $A -Status $longReason -Context 'Transport Rule Agent'
Write-ResultCase -Id $id -Kind identity -Covers CutInStorage -CollectedServers EXCH01 -Description 'A list of 5,000 members (the recipient list is longer than the 8,000 characters that are stored) and a status text longer than the 2,000 that are stored.' -Rows $rows -Messages @(
    (Xm $id -Code DeliveredToMailbox -Recipients @((Rc 'big-list@contoso.com' ListExpanded -Counted $false)) -Marks CutInStorage -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:ListExpanded', 'EXCH01:Delivered') -Note 'Counts come from the recipient count of the server (5,000), not from the stored list.'),
    (Xm $id -Number 2 -Code RejectedByTransportRule -Recipients @((Rc $A RejectedByTransportRule)) -Marks CutInStorage -Chronology @('EXCH01:ReceivedFromOutside', 'EXCH01:Failed'))
) -Extra ([ordered]@{ listMembers = 5000; recipientsStoredLimit = 8000; statusStoredLimit = 2000 })

# =============================================================================================================
# The vocabulary the expected files use
# =============================================================================================================

Write-FixtureJson 'Results/vocabulary.json' ([ordered]@{
    schema = 1
    source = 'documented'
    note = 'The result vocabulary (the numbers are stored and never renumbered) and the step identifiers of the chronology fixtures. The wording of the sentences is not fixed yet and is never in a fixture. FoldedTechnical stands for a group of events that the chronology folds into the technical details; it has no sentence of its own.'
    families = @($script:Families.GetEnumerator() | ForEach-Object { [ordered]@{ name = $_.Key; value = $_.Value } })
    codes = @($script:Codes.GetEnumerator() | ForEach-Object { [ordered]@{ name = $_.Key; value = $_.Value; family = [int][Math]::Floor($_.Value / 100) } })
    marks = @($script:Marks.GetEnumerator() | ForEach-Object { [ordered]@{ name = $_.Key; value = $_.Value } })
    headlineOrder = @($script:HeadlineOrder)
    steps = @($script:StepVocabulary.GetEnumerator() | ForEach-Object { [ordered]@{ id = $_.Key; events = @($_.Value) } })
})
