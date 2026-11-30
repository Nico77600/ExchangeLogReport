# The mail fixture: SMTP protocol logs and message tracking logs of one server (EXCH01) with known delivery times, sizes,
# TLS versions and ciphers, refusal codes, mixed-case and internationalised domains, an empty sender, and the reference figures.
# Dot-sourced by New-FixtureFiles.ps1.

function Get-UtcText {
    param([string]$Start, [double]$AddMs = 0)
    $t = [datetime]::Parse((Get-IsoTime $Start), $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal).AddMilliseconds($AddMs)
    $t.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv)
}

$tlsSet = @{
    Tls12 = @{ Protocol = 'TLS1_2'; Display = 'TLS 1.2'; Cipher = 'CALG_AES_256'; Bits = 256; Hash = 'CALG_SHA_384'; HashBits = 384; Kex = 'CALG_ECDH_EPHEM'; KexBits = 384 }
    Tls12Gcm128 = @{ Protocol = 'TLS1_2'; Display = 'TLS 1.2'; Cipher = 'CALG_AES_128'; Bits = 128; Hash = 'CALG_SHA_256'; HashBits = 256; Kex = 'CALG_ECDH_EPHEM'; KexBits = 256 }
    Tls13 = @{ Protocol = 'TLS1_3'; Display = 'TLS 1.3'; Cipher = 'CALG_AES_256'; Bits = 256; Hash = 'CALG_SHA_384'; HashBits = 384; Kex = 'CALG_ECDH_EPHEM'; KexBits = 384 }
    Tls10 = @{ Protocol = 'TLS1_0'; Display = 'TLS 1.0'; Cipher = 'CALG_AES_128'; Bits = 128; Hash = 'CALG_SHA1'; HashBits = 160; Kex = 'CALG_ECDH_EPHEM'; KexBits = 256 }
    Tls12Weak = @{ Protocol = 'TLS1_2'; Display = 'TLS 1.2'; Cipher = 'CALG_3DES'; Bits = 168; Hash = 'CALG_SHA1'; HashBits = 160; Kex = 'CALG_RSA_KEYX'; KexBits = 2048 }
}

$mailSessions = [Collections.Generic.List[object]]::new()
$mailMessages = [Collections.Generic.List[object]]::new()
$recvLines = [Collections.Generic.List[string]]::new()
$sendLines = [Collections.Generic.List[string]]::new()
$mailRows = [Collections.Generic.List[object]]::new()
$mailCounter = 0

function Add-MailSession {
    param(
        [ValidateSet('Receive', 'Send')][string]$Kind, [string]$Start, [string]$Remote, [string]$Helo = 'mx1.fabrikam.example', $Tls = $null,
        $Messages = @(), $Refusal = $null, [string]$Connector = '', [int]$Outcome = 1, [string]$Style = 'negotiated', [string]$Port = '25', [bool]$Authenticated = $false, [string]$Note = ''
    )
    $script:mailCounter++
    $n = $script:mailCounter
    $sid = '08DE000000{0:X6}' -f (0x100 + $n)
    $inbound = $Kind -eq 'Receive'
    if (-not $Connector) { $Connector = if ($inbound) { 'EXCH01\Default EXCH01' } else { 'Outbound to Internet' } }
    $remoteIp = $Remote.Split(':')[0]
    $steps = [Collections.Generic.List[object]]::new()
    $add = { param($e, $d, $c) [void]$steps.Add(@($e, $d, $c)) }
    & $add '+' '' ''
    if ($inbound) {
        & $add '*' 'SMTPSubmit SMTPAcceptAnyRecipient SMTPAcceptAnySender SMTPAcceptAuthoritativeDomainSender AcceptRoutingHeaders' 'Set Session Permissions'
        & $add '>' 'XXXX' ''
        $steps[$steps.Count - 1][1] = "220 exch01.contoso.com Microsoft ESMTP MAIL Service ready at Thu, 19 Nov 2026 $(([datetime]::Parse((Get-IsoTime $Start), $script:Inv, 'AdjustToUniversal')).ToString('HH:mm:ss', $script:Inv)) +0000"
        & $add '<' "EHLO $Helo" ''
        & $add '>' "250  exch01.contoso.com Hello [$remoteIp] SIZE 37748736 PIPELINING DSN ENHANCEDSTATUSCODES STARTTLS 8BITMIME BINARYMIME CHUNKING SMTPUTF8" ''
    } else {
        & $add '<' '220 mx1.fabrikam.example Microsoft ESMTP MAIL Service ready' ''
        & $add '>' 'EHLO exch01.contoso.com' ''
        & $add '<' '250  mx1.fabrikam.example Hello [10.20.0.11] SIZE PIPELINING DSN ENHANCEDSTATUSCODES STARTTLS 8BITMIME SMTPUTF8' ''
    }
    $side = if ($inbound) { 'SERVER' } else { 'CLIENT' }
    if ($Style -eq 'negotiated' -and $Tls) {
        if ($inbound) { & $add '<' 'STARTTLS' ''; & $add '>' '220 2.0.0 SMTP server ready' '' } else { & $add '>' 'STARTTLS' ''; & $add '<' '220 2.0.0 SMTP server ready' '' }
        & $add '*' '' 'Sending certificate'
        & $add '*' 'CN=mail.contoso.com' 'Certificate subject'
        & $add '*' '' (Get-TlsText -Protocol $Tls.Protocol -Cipher $Tls.Cipher -Bits $Tls.Bits -Hash $Tls.Hash -HashBits $Tls.HashBits -Kex $Tls.Kex -KexBits $Tls.KexBits -Side $side)
        if ($inbound) { & $add '<' "EHLO $Helo" ''; & $add '>' '250  exch01.contoso.com Hello PIPELINING DSN ENHANCEDSTATUSCODES AUTH LOGIN 8BITMIME CHUNKING SMTPUTF8' '' }
        else { & $add '>' 'EHLO exch01.contoso.com' ''; & $add '<' '250  mx1.fabrikam.example Hello PIPELINING DSN ENHANCEDSTATUSCODES 8BITMIME SMTPUTF8' '' }
    }
    elseif ($Style -eq 'starttls-no-negotiation') {
        & $add '<' 'STARTTLS' ''; & $add '>' '220 2.0.0 SMTP server ready' ''
    }
    if ($Authenticated) { & $add '<' 'AUTH LOGIN' ''; & $add '>' '334 VXNlcm5hbWU6' ''; & $add '>' '235 2.7.0 Authentication successful' '' }
    $accepted = @()
    if ($Style -eq 'starttls-no-negotiation') {
        & $add '-' '' 'Remote(SocketError)'
    } else {
        $m = 0
        foreach ($msg in $Messages) {
            $m++
            $utf8 = if ($msg.Utf8) { ' SMTPUTF8' } else { '' }
            if ($inbound) {
                & $add '<' "MAIL FROM:<$($msg.From)> SIZE=$($msg.Size)$utf8" ''
                & $add '>' '250 2.1.0 Sender OK' ''
                foreach ($r in $msg.Rcpts) { & $add '<' "RCPT TO:<$r>" ''; & $add '>' '250 2.1.5 Recipient OK' '' }
                & $add '<' "BDAT $($msg.Size) LAST" ''
                & $add '*' '' 'Proxy destination(s) obtained from OnProxyInboundMessage event'
            } else {
                & $add '*' '' "sending message with RecordId $(100000 + $n * 10 + $m) and InternetMessageId <mail.$sid.$m@contoso.com>"
                & $add '>' "MAIL FROM:<$($msg.From)> SIZE=$($msg.Size)$utf8" ''
                & $add '<' '250 2.1.0 Sender OK' ''
                foreach ($r in $msg.Rcpts) { & $add '>' "RCPT TO:<$r>" ''; & $add '<' '250 2.1.5 Recipient OK' '' }
                & $add '>' "BDAT $($msg.Size) LAST" ''
            }
            $mid = "<mail.$sid.$m@" + $(if ($inbound) { 'fabrikam.example' } else { 'contoso.com' }) + '>'
            $acceptMs = 30 * $steps.Count
            $text = "250 2.6.0 $mid [InternalId=$(5000000 + $n * 10 + $m), Hostname=exch01.contoso.com] $($msg.Size) bytes in 0.100, 40.000 KB/sec Queued mail for delivery"
            if ($inbound) { & $add '>' $text '' } else { & $add '<' $text '' }
            $accepted += [pscustomobject]@{ Msg = $msg; Mid = $mid; AcceptMs = $acceptMs; Number = $m }
        }
        if ($Refusal) {
            $first = $steps.Count
            if ($Refusal.At -eq 'MAIL') {
                if ($inbound) { & $add '<' 'MAIL FROM:<sender@fabrikam.example> SIZE=2048' ''; & $add '>' $Refusal.Text '' } else { & $add '>' 'MAIL FROM:<exch01@contoso.com> SIZE=2048' ''; & $add '<' $Refusal.Text '' }
            } else {
                if ($inbound) {
                    & $add '<' 'MAIL FROM:<sender@fabrikam.example> SIZE=2048' ''; & $add '>' '250 2.1.0 Sender OK' ''
                    & $add '<' "RCPT TO:<$($Refusal.Rcpt)>" ''; & $add '>' $Refusal.Text ''
                } else {
                    & $add '>' 'MAIL FROM:<alice@contoso.com> SIZE=2048' ''; & $add '<' '250 2.1.0 Sender OK' ''
                    & $add '>' "RCPT TO:<$($Refusal.Rcpt)>" ''; & $add '<' $Refusal.Text ''
                }
            }
        }
        if ($Style -ne 'probe') {
            if ($inbound) { & $add '<' 'QUIT' ''; & $add '>' '221 2.0.0 Service closing transmission channel' '' } else { & $add '>' 'QUIT' ''; & $add '<' '221 2.0.0 Service closing transmission channel' '' }
            & $add '-' '' 'Local'
        } else {
            $steps.Clear()
            & $add '+' '' ''
            & $add '>' '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready' ''
            & $add '-' '' 'Remote(SocketError)'
        }
    }
    $local = if ($inbound) { "10.20.0.11:$Port" } else { '10.20.0.11:49820' }
    $remoteEndpoint = $Remote
    $lines = New-SmtpSession -Id $sid -Connector $Connector -Local $local -Remote $remoteEndpoint -Start $Start -Steps $steps
    if ($inbound) { $script:recvLines.AddRange([string[]]@($lines)) } else { $script:sendLines.AddRange([string[]]@($lines)) }

    $tlsObject = $null
    if ($Tls -and $Style -eq 'negotiated') {
        $tlsObject = [ordered]@{
            version = $Tls.Display; raw = "SP_PROT_$($Tls.Protocol)_$side"; cipher = $Tls.Cipher; bits = $Tls.Bits; hash = $Tls.Hash; hashBits = $Tls.HashBits; kex = $Tls.Kex; kexBits = $Tls.KexBits
            tlsDetail = "cipher=$($Tls.Cipher);bits=$($Tls.Bits);kex=$($Tls.Kex);hash=$($Tls.Hash)"
        }
    }
    $sessionMessages = @()
    foreach ($a in $accepted) {
        $msg = $a.Msg
        $acceptedUtc = Get-UtcText $Start $a.AcceptMs
        $doneUtc = Get-UtcText $acceptedUtc $msg.DeliveryMs
        $rcptLower = @($msg.Rcpts | ForEach-Object { $_.ToLowerInvariant() })
        $iid = [string](5000000 + $n * 10 + $a.Number)
        $net = Get-FixtureGuid "mail-net-$sid-$($a.Number)"
        if ($inbound) {
            $script:mailRows.Add((New-TrackRow -Server EXCH01 -Time $acceptedUtc -Event RECEIVE -Source SMTP -Mid $a.Mid -Iid $iid -Net $net -Rcpt ($rcptLower -join ';') -Size $msg.Size -From $msg.From `
                -ClientIp $remoteIp -ClientHost $Helo -Connector $Connector -Context "$sid;$acceptedUtc;0" -Direction Incoming -Subject $msg.Subject))
            $script:mailRows.Add((New-TrackRow -Server EXCH01 -Time $doneUtc -Event DELIVER -Source STOREDRIVER -Mid $a.Mid -Iid $iid -Net $net -Rcpt ($rcptLower -join ';') -Status '250 2.0.0 Delivered' -Size $msg.Size `
                -From $msg.From -Direction Incoming -Subject $msg.Subject -Context "MDB:$(Get-FixtureGuid 'mdb'), Mailbox:$(Get-FixtureGuid 'mbx'), Event:1, MessageClass:IPM.Note, ClientType:User"))
        } else {
            $script:mailRows.Add((New-TrackRow -Server EXCH01 -Time (Get-UtcText $acceptedUtc (-1 * $msg.DeliveryMs)) -Event RECEIVE -Source STOREDRIVER -Mid $a.Mid -Iid $iid -Net $net -Rcpt ($rcptLower -join ';') -Size $msg.Size -From $msg.From `
                -Direction Originating -Subject $msg.Subject -Context "MDB:$(Get-FixtureGuid 'mdb'), Mailbox:$(Get-FixtureGuid 'mbx'), Event:1, MessageClass:IPM.Note, ClientType:MOMT"))
            $script:mailRows.Add((New-TrackRow -Server EXCH01 -Time $acceptedUtc -Event SEND -Source SMTP -Mid $a.Mid -Iid $iid -Net $net -Rcpt ($rcptLower -join ';') -Status '250 2.6.0 Queued mail for delivery' -Size $msg.Size -From $msg.From `
                -Connector $Connector -PeerIp $remoteIp -PeerHost $Helo -Direction Originating -Subject $msg.Subject))
        }
        $record = [ordered]@{
            messageId = $a.Mid; session = $sid; direction = if ($inbound) { 'Inbound' } else { 'Outbound' }; sender = $msg.From; recipients = @($msg.Rcpts); sizeBytes = $msg.Size
            startUtc = if ($inbound) { $acceptedUtc } else { (Get-UtcText $acceptedUtc (-1 * $msg.DeliveryMs)) }; endUtc = if ($inbound) { $doneUtc } else { $acceptedUtc }; durationMs = $msg.DeliveryMs
            tls = if ($tlsObject) { $tlsObject.version } else { '' }
        }
        $script:mailMessages.Add($record)
        $sessionMessages += $record
    }
    $script:mailSessions.Add([ordered]@{
        id = $sid; log = if ($inbound) { 'SmtpReceive' } else { 'SmtpSend' }; connector = $Connector; direction = if ($inbound) { 'Inbound' } else { 'Outbound' }; startUtc = (Get-UtcText $Start); remote = $Remote
        helo = $Helo; authenticated = $Authenticated; tls = $tlsObject; starttlsWithoutNegotiation = ($Style -eq 'starttls-no-negotiation'); tlsVersion = $(if ($tlsObject) { $tlsObject.version } elseif ($Style -eq 'starttls-no-negotiation') { 'STARTTLS' } else { '' }); outcome = $Outcome
        refusal = if ($Refusal) { [ordered]@{ code = $Refusal.Code; enhanced = $Refusal.Enhanced; at = $Refusal.At } } else { $null }
        messages = @($sessionMessages | ForEach-Object { $_.messageId }); note = $Note
    })
}

function New-MailMessage {
    param([string]$From, [string[]]$Rcpts, [int]$Size, [int]$DeliveryMs, [bool]$Utf8 = $false, [string]$Subject = 'Fixture message')
    [pscustomobject]@{ From = $From; Rcpts = $Rcpts; Size = $Size; DeliveryMs = $DeliveryMs; Utf8 = $Utf8; Subject = $Subject }
}

# ---- Inbound (SmtpReceive of the front end) -------------------------------------------------------------------------
# Sizes and delivery times sit on, just under and just over the class bounds of the delivery-time and size classes (the rule for a value that sits on a bound is left to the statistics code).
Add-MailSession -Kind Receive -Start '08:00:10.000' -Remote '198.51.100.10:50001' -Tls $tlsSet.Tls12 -Messages @(
    (New-MailMessage 'bob@Fabrikam.Example' @('alice@contoso.com') 10240 850 -Subject 'Mixed-case sender domain')
) -Note 'TLS 1.2, AES-256; sender domain in mixed case; size 10 KB; 850 ms.'
Add-MailSession -Kind Receive -Start '08:10:20.000' -Remote '198.51.100.11:50002' -Helo 'mx2.northwind.example' -Tls $tlsSet.Tls13 -Messages @(
    (New-MailMessage 'carol@northwind.example' @('bob@contoso.com') 102400 4200 -Subject 'TLS 1.3')
) -Note 'TLS 1.3; size 100 KB; 4.2 s.'
Add-MailSession -Kind Receive -Start '09:00:30.000' -Remote '203.0.113.20:50003' -Helo 'old.fabrikam.example' -Tls $tlsSet.Tls10 -Messages @(
    (New-MailMessage 'sales@fabrikam.example' @('alice@contoso.com', 'carol@contoso.com') 5242880 30000 -Subject 'TLS 1.0, two recipients'),
    (New-MailMessage 'sales@fabrikam.example' @('bob@contoso.com') 1048576 29999 -Subject 'TLS 1.0, second message')
) -Note 'TLS 1.0 (old); two messages in one session; 5 MB at 30 s; 1 MB at 29.999 s.'
Add-MailSession -Kind Receive -Start '09:20:40.000' -Remote '203.0.113.21:50004' -Helo 'legacy.fabrikam.example' -Tls $tlsSet.Tls12Weak -Messages @(
    (New-MailMessage 'archive@fabrikam.example' @('alice@contoso.com') 26214400 61000 -Subject 'Weak cipher, 25 MB')
) -Note 'TLS 1.2 with 3DES and RSA key exchange (weak cipher); 25 MB; 61 s.'
Add-MailSession -Kind Receive -Start '10:00:05.000' -Remote '10.30.9.50:50005' -Helo 'scan-legacy01.contoso.com' -Style none -Messages @(
    (New-MailMessage 'scanner@contoso.com' @('alice@contoso.com') 2048 299999 -Subject 'Scanner without TLS')
) -Note 'No TLS (a scanner); 2 KB; 299.999 s.'
Add-MailSession -Kind Receive -Start '10:10:15.000' -Remote '198.51.100.12:50006' -Helo 'mail.xn--bcher-kva.example' -Tls $tlsSet.Tls12Gcm128 -Messages @(
    (New-MailMessage 'info@xn--bcher-kva.example' @('alice@contoso.com') 3072 900000 -Subject 'Internationalised domain, ASCII form')
) -Note 'Sender domain in its ASCII (punycode) form; 15 min.'
Add-MailSession -Kind Receive -Start '10:20:25.000' -Remote '198.51.100.13:50007' -Helo 'mail.xn--bcher-kva.example' -Tls $tlsSet.Tls12Gcm128 -Messages @(
    (New-MailMessage ([string]::Concat('j', [char]0x00FC, 'rgen@b', [char]0x00FC, 'cher.example')) @('bob@contoso.com') 3000 3600001 -Utf8 $true -Subject 'Internationalised domain, Unicode form')
) -Note 'SMTPUTF8: the sender address and domain in Unicode; 1 h and 1 ms.'
Add-MailSession -Kind Receive -Start '10:30:35.000' -Remote '198.51.100.14:50008' -Helo 'mx1.fabrikam.example' -Tls $tlsSet.Tls12 -Messages @(
    (New-MailMessage '' @('alice@contoso.com') 2500 1000 -Subject 'Bounce with an empty sender')
) -Note 'Empty sender (MAIL FROM:<>): a bounce; 1 s.'
Add-MailSession -Kind Receive -Start '11:00:45.000' -Remote '198.51.100.15:50009' -Helo 'client.fabrikam.example' -Tls $tlsSet.Tls12 -Connector 'EXCH01\Client Frontend EXCH01' -Port '587' -Authenticated $true -Messages @(
    (New-MailMessage 'alice@contoso.com' @('partner@fabrikam.example') 20480 700 -Subject 'Client submission')
) -Note 'Client submission on the Client Frontend connector (port 587), authenticated; counted as any session that carried mail.'

# Refusals and sessions without mail.
Add-MailSession -Kind Receive -Start '08:40:00.000' -Remote '198.51.100.30:51001' -Helo 'spam1.fabrikam.example' -Tls $tlsSet.Tls12 -Outcome 2 -Refusal @{ At = 'RCPT'; Rcpt = 'someone@northwind.example'; Text = '550 5.7.1 Unable to relay'; Code = '550'; Enhanced = '5.7.1' } -Note 'Relay denied at RCPT TO.'
Add-MailSession -Kind Receive -Start '09:40:00.000' -Remote '198.51.100.31:51002' -Helo 'spam2.fabrikam.example' -Outcome 2 -Style none -Refusal @{ At = 'MAIL'; Text = '554 5.7.1 Service unavailable; Client host [198.51.100.31] blocked'; Code = '554'; Enhanced = '5.7.1' } -Note 'Sender refused at MAIL FROM (blocked host).'
Add-MailSession -Kind Receive -Start '10:40:00.000' -Remote '198.51.100.32:51003' -Helo 'busy.fabrikam.example' -Tls $tlsSet.Tls12 -Outcome 2 -Refusal @{ At = 'MAIL'; Text = '451 4.7.0 Temporary server error. Please try again later. PRX4'; Code = '451'; Enhanced = '4.7.0' } -Note 'Asked to retry later.'
Add-MailSession -Kind Receive -Start '11:10:00.000' -Remote '198.51.100.33:51004' -Helo 'anon.fabrikam.example' -Tls $tlsSet.Tls12 -Outcome 2 -Connector 'EXCH01\Client Frontend EXCH01' -Port '587' -Refusal @{ At = 'MAIL'; Text = '530 5.7.57 Client was not authenticated to send anonymous mail during MAIL FROM'; Code = '530'; Enhanced = '5.7.57' } -Note 'Authentication required.'
Add-MailSession -Kind Receive -Start '11:20:00.000' -Remote '198.51.100.34:51005' -Helo 'idle.fabrikam.example' -Tls $tlsSet.Tls12 -Outcome 2 -Note 'Connected, negotiated TLS, said QUIT: a session without mail and without refusal.'
Add-MailSession -Kind Receive -Start '11:30:00.000' -Remote '198.51.100.35:51006' -Helo 'broken.fabrikam.example' -Style starttls-no-negotiation -Outcome 2 -Note 'STARTTLS accepted, no negotiation line, then the connection drops.'
Add-MailSession -Kind Receive -Start '11:40:00.000' -Remote '10.20.0.5:51007' -Helo '' -Style probe -Outcome 2 -Note 'Load balancer probe: connection, banner, disconnection.'

# ---- Outbound (SmtpSend of the front end) -------------------------------------------------------------------------------
Add-MailSession -Kind Send -Start '08:20:00.000' -Remote '198.51.100.10:25' -Helo 'mx1.fabrikam.example' -Tls $tlsSet.Tls12 -Messages @(
    (New-MailMessage 'alice@contoso.com' @('Bob@Fabrikam.Example') 20480 1500 -Subject 'Outbound, recipient domain in mixed case')
) -Note 'Recipient domain in mixed case.'
Add-MailSession -Kind Send -Start '09:10:00.000' -Remote '203.0.113.40:25' -Helo 'mail.northwind.example' -Tls $tlsSet.Tls12Gcm128 -Messages @(
    (New-MailMessage 'bob@contoso.com' @('DAN@NORTHWIND.EXAMPLE') 51200 2500 -Subject 'Outbound, upper-case address')
) -Note 'Upper-case recipient address and domain.'
Add-MailSession -Kind Send -Start '10:15:00.000' -Remote '198.51.100.12:25' -Helo 'mail.xn--bcher-kva.example' -Tls $tlsSet.Tls12 -Messages @(
    (New-MailMessage 'carol@contoso.com' @('info@xn--bcher-kva.example') 7168 120000 -Subject 'Outbound to an internationalised domain')
) -Note 'Recipient domain in its ASCII form; 2 min.'
Add-MailSession -Kind Send -Start '10:50:00.000' -Remote '198.51.100.10:25' -Helo 'mx1.fabrikam.example' -Tls $tlsSet.Tls12 -Messages @(
    (New-MailMessage '' @('partner@fabrikam.example') 3000 500 -Subject 'Outbound bounce')
) -Note 'Empty sender: a bounce going out.'
Add-MailSession -Kind Send -Start '11:05:00.000' -Remote '203.0.113.40:25' -Helo 'relay.northwind.example' -Style none -Messages @(
    (New-MailMessage 'alice@contoso.com' @('dan@northwind.example') 1024 1200000 -Subject 'Outbound without TLS')
) -Note 'No TLS to a relay; 20 min.'
Add-MailSession -Kind Send -Start '11:15:00.000' -Remote '198.51.100.10:25' -Helo 'mx1.fabrikam.example' -Tls $tlsSet.Tls12 -Outcome 2 -Refusal @{ At = 'RCPT'; Rcpt = 'blocked@fabrikam.example'; Text = '550 5.7.1 Recipient address rejected: Access denied'; Code = '550'; Enhanced = '5.7.1' } -Note 'The remote server refuses the recipient.'
Add-MailSession -Kind Send -Start '11:25:00.000' -Remote '198.51.100.10:25' -Helo 'mx1.fabrikam.example' -Tls $tlsSet.Tls12 -Outcome 2 -Refusal @{ At = 'MAIL'; Text = '451 4.4.0 Primary target IP address responded with: "421 4.4.2 Connection dropped"'; Code = '451'; Enhanced = '4.4.0' } -Note 'The remote server defers.'

Write-FixtureText 'Mail/EXCH01/FrontEnd/ProtocolLog/SmtpReceive/RECV2026111908-1.LOG' (Get-SmtpFileLines -Kind Receive -FirstTime '08:00:00.000' -Lines ($recvLines | Sort-Object { $_.Substring(0, 24) } -Stable))
Write-FixtureText 'Mail/EXCH01/FrontEnd/ProtocolLog/SmtpSend/SEND2026111908-1.LOG' (Get-SmtpFileLines -Kind Send -FirstTime '08:00:00.000' -Lines ($sendLines | Sort-Object { $_.Substring(0, 24) } -Stable))
$trackFile = Get-TrackFile -Server EXCH01 -Rows @($mailRows)
Write-FixtureText "Mail/EXCH01/MessageTracking/$($trackFile.Name)" $trackFile.Lines

# ---- Reference figures, computed from the same rows ----------------------------------------------------------------------
function ConvertTo-SortedMap { param($Map) [string[]]$keys = @($Map.Keys); [Array]::Sort($keys, [StringComparer]::Ordinal); $sorted = [ordered]@{}; foreach ($k in $keys) { $sorted[$k] = $Map[$k] }; $sorted }
function Get-Percentile { param([double[]]$Sorted, [double]$P) $rank = [Math]::Ceiling($P * $Sorted.Count); $Sorted[[Math]::Max(0, [int]$rank - 1)] }
$allMessages = @($mailMessages)
$totalBytes = [long]0
foreach ($m in $allMessages) { $totalBytes += [long]$m.sizeBytes }
$durations = @($allMessages | ForEach-Object { [double]$_.durationMs } | Sort-Object)
$sizes = @($allMessages | ForEach-Object { [double]$_.sizeBytes } | Sort-Object)
$domainOf = { param($a) if ($a -match '@(.+)$') { $Matches[1].ToLowerInvariant() } else { '' } }
$senderDomains = @{}; $recipientDomains = @{}; $emptySenders = 0
foreach ($m in $allMessages) {
    if ($m.direction -eq 'Inbound') { $d = & $domainOf $m.sender; if ($d) { $senderDomains[$d] = 1 + [int]$senderDomains[$d] } else { $emptySenders++ } }
    else { foreach ($r in $m.recipients) { $d = & $domainOf $r; $recipientDomains[$d] = 1 + [int]$recipientDomains[$d] } }
}
$tlsCounts = [ordered]@{}
foreach ($s in $mailSessions) { if ($s.tls) { $key = "$($s.direction)|$($s.tls.version)|$($s.tls.cipher)|$($s.tls.kex)"; $tlsCounts[$key] = 1 + [int]$tlsCounts[$key] } }
$connections = [ordered]@{}
foreach ($s in $mailSessions) {
    $hour = $s.startUtc.Substring(0, 13) + ':00:00Z'
    $version = $s.tlsVersion
    $key = "$hour|$($s.direction)|$($s.connector)|$version|$($s.outcome)"
    $connections[$key] = 1 + [int]$connections[$key]
}
$refusals = [ordered]@{}
foreach ($s in $mailSessions) { if ($s.refusal) { $key = "$($s.direction)|$($s.refusal.code)|$($s.refusal.enhanced)"; $refusals[$key] = 1 + [int]$refusals[$key] } }
$outcomes = [ordered]@{}
foreach ($s in $mailSessions) { $key = "$($s.direction)|$($s.outcome)"; $outcomes[$key] = 1 + [int]$outcomes[$key] }

Write-FixtureJson 'Mail/expected.json' ([ordered]@{
    schema = 1
    source = 'documented'
    description = 'Reference figures of the mail fixture, computed from the rows that were written. Outcome numbers are those of smtp_connection_hour (1 a session that carried mail, 2 a session that carried none, or only refused, deferred or unfinished mail, a probe included); the class of a delivery time or a size is deliberately not given: the statistics code fixes the rule for a value that sits on a bound.'
    server = 'EXCH01'
    files = @('EXCH01/FrontEnd/ProtocolLog/SmtpReceive/RECV2026111908-1.LOG', 'EXCH01/FrontEnd/ProtocolLog/SmtpSend/SEND2026111908-1.LOG', "EXCH01/MessageTracking/$($trackFile.Name)")
    sessions = @($mailSessions)
    messages = @($mailMessages)
    totals = [ordered]@{
        sessions = $mailSessions.Count
        sessionsByOutcome = (ConvertTo-SortedMap $outcomes)
        messages = $allMessages.Count
        inboundMessages = @($allMessages | Where-Object { $_.direction -eq 'Inbound' }).Count
        outboundMessages = @($allMessages | Where-Object { $_.direction -eq 'Outbound' }).Count
        bytes = $totalBytes
        durationMs = [ordered]@{ min = $durations[0]; median = (Get-Percentile $durations 0.5); p95 = (Get-Percentile $durations 0.95); max = $durations[-1]; method = 'nearest rank on the sorted values' }
        sizeBytes = [ordered]@{ min = $sizes[0]; median = (Get-Percentile $sizes 0.5); p95 = (Get-Percentile $sizes 0.95); max = $sizes[-1]; method = 'nearest rank on the sorted values' }
        senderDomainsInbound = (ConvertTo-SortedMap $senderDomains)
        inboundMessagesWithEmptySender = $emptySenders
        recipientDomainsOutbound = (ConvertTo-SortedMap $recipientDomains)
        tlsSessions = (ConvertTo-SortedMap $tlsCounts)
        connectionsByHour = (ConvertTo-SortedMap $connections)
        refusals = (ConvertTo-SortedMap $refusals)
    }
})
