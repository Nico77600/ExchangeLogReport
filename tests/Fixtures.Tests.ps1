#Requires -Version 7.4
# The synthetic fixtures of tests\fixtures and the generator options that feed the demonstration data: structure, expected files against the
# result vocabulary, the honesty rules of the result model, determinism of the builder, synthetic names only,
# the multi-device cast of the generator and the demonstration database.
#
# The two profiles of the generator must stay byte-identical when the new options are absent: tests\fixtures\Synthetic\profiles.json holds the
# fingerprint of the logs written by the generator as it was before the new options existed, for two small runs. It is recorded once, never refreshed to make a test pass.
BeforeDiscovery {
    $script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures'
    $script:ResultCases = @(Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot 'Results') -Directory | Sort-Object Name | ForEach-Object { @{ Id = $_.Name; Folder = $_.FullName } })
}

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Split-Path $PSScriptRoot -Parent
    $script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures'
    $script:Generator = Join-Path $PSScriptRoot 'support\New-ExlSyntheticLogs.ps1'
    $script:Builder = Join-Path $script:FixtureRoot 'New-FixtureFiles.ps1'
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:ResultCases = @(Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot 'Results') -Directory | Sort-Object Name | ForEach-Object { @{ Id = $_.Name; Folder = $_.FullName } })
    $script:OwnFolders = 'Mail', 'Results', 'Transport', 'Identity', 'Ui'

    # The result vocabulary: the numbers are stored in the database and are never renumbered or reused (Contracts.Tests.ps1 checks the product itself).
    $script:Codes = [ordered]@{
        Unknown = 0; DeliveredToMailbox = 100; DuplicateIgnored = 101; NextHop = 200; NextHopOutside = 201; NextHopExchangeOnline = 202; NextHopEdge = 210
        CollectedServerNoEvent = 300; ReceivedNoLaterEvent = 301; DelayedInQueue = 400; AwaitingModeration = 401; InProgress = 402
        RejectedByTransportRule = 500; RejectedByDestination = 501; RecipientNotFound = 502; MailboxFull = 503; NotAllowed = 504; Expired = 505; ModeratorRejected = 506
        ModerationExpired = 507; DeletedByRuleOrAgent = 508; Poison = 509; CouldNotBeDelivered = 599; SuppressedByDesign = 600
        SmtpRejected = 700; SmtpRetryAsked = 701; SmtpNotCompleted = 702; ListExpanded = 800; AddressResolved = 801; Redirected = 802
    }
    $script:Families = [ordered]@{ None = 0; Delivered = 1; SentToNextHop = 2; EndNotVisible = 3; Pending = 4; NotDelivered = 5; NotSentByDesign = 6; RefusedAtTheDoor = 7; NotARecipient = 8 }
    $script:Marks = [ordered]@{ None = 0; SeveralSendings = 1; DifferentMessages = 2; NotSure = 4; ContradictoryEvents = 8; CutInStorage = 16; SmtpLinkedIgnoringCase = 32; NonDeliveryReport = 256; DelayReport = 512; JournalReport = 1024; ApprovalRequest = 2048; HasReport = 4096 }
    $script:HeadlineOrder = @('NotDelivered', 'Pending', 'EndNotVisible', 'SentToNextHop', 'Delivered', 'NotSentByDesign')
    $script:InternalConnectors = @('^Intra-Organization SMTP Send Connector$', '^EdgeSync - Inbound to ', '^Inbound Proxy ', '^Outbound to Office 365')

    function Read-Json { param([string]$Path) Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json -Depth 40 }

    function Read-LogRows {
        # The rows of a log with a #Fields line: objects by field name (comment lines skipped, the header row after #Fields skipped).
        param([string]$Path)
        $lines = [IO.File]::ReadAllLines($Path)
        $fields = ($lines | Where-Object { $_.StartsWith('#Fields:') } | Select-Object -First 1).Substring(8).Trim()
        $names = $fields.Split(',')
        $data = @($lines | Where-Object { $_ -and -not $_.StartsWith('#') -and $_ -ne $fields })
        if ($data.Count -eq 0) { return @() }
        @($data | ConvertFrom-Csv -Header $names)
    }

    # ConvertFrom-Json turns an ISO time into a date: these give the UTC time back, whatever the form.
    function Get-UtcTime { param($Value) if ($Value -is [datetime]) { $Value.ToUniversalTime() } else { [datetime]::Parse([string]$Value, $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal) } }
    function Get-IsoText { param($Value) (Get-UtcTime $Value).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv) }

    function Read-TextNormalised{ param([string]$Path) [IO.File]::ReadAllText($Path).Replace("`r`n", "`n") }

    # Runs the generator once per distinct argument set in this process (the compiled generator is kept by the process).
    function Invoke-Generator {
        param([string]$Path, [string[]]$Server, [int]$Days = 1, [double]$Scale = 0.002, [int]$Users = 30, [string]$Profile = 'Production', [switch]$MultiDevice, [switch]$TokenAccounts, [switch]$TransportLogs, [string[]]$Only = @())
        $arguments = @{ Path = $Path; Server = $Server; Days = $Days; Scale = $Scale; Users = $Users; Profile = $Profile; End = [datetime]::SpecifyKind([datetime]'2026-11-10T12:00:00', [DateTimeKind]::Utc) }
        if ($MultiDevice) { $arguments.MultiDevice = $true }
        if ($TokenAccounts) { $arguments.TokenAccounts = $true }
        if ($TransportLogs) { $arguments.TransportLogs = $true }
        if ($Only.Count) { $arguments.Only = $Only }
        & $script:Generator @arguments *> $null
    }

    function Get-FolderFingerprint {
        # SHA-256 of the sorted list "relative path TAB file hash": the same definition as the recorded fingerprints.
        param([string]$Folder)
        $table = @{}
        foreach ($file in Get-ChildItem -LiteralPath $Folder -Recurse -File) {
            $table[$file.FullName.Substring($Folder.Length + 1).Replace('\', '/')] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        }
        [string[]]$keys = @($table.Keys)
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        $text = [Text.StringBuilder]::new()
        foreach ($key in $keys) { [void]$text.Append($key).Append("`t").Append($table[$key]).Append("`n") }
        [pscustomobject]@{ Files = $keys.Count; Sha256 = ([BitConverter]::ToString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text.ToString()))) -replace '-', '').ToLowerInvariant() }
    }
}

Describe 'Result fixtures: result vocabulary' {
    BeforeAll { $script:Vocabulary = Read-Json (Join-Path $script:FixtureRoot 'Results\vocabulary.json') }

    It 'carries every family, code and mark with the stored numbers' {
        foreach ($family in $script:Families.Keys) { ($script:Vocabulary.families | Where-Object name -eq $family).value | Should -Be $script:Families[$family] }
        @($script:Vocabulary.families).Count | Should -Be $script:Families.Count
        foreach ($code in $script:Codes.Keys) {
            $entry = $script:Vocabulary.codes | Where-Object name -eq $code
            $entry.value | Should -Be $script:Codes[$code]
            $entry.family | Should -Be ([int][Math]::Floor($script:Codes[$code] / 100))
        }
        @($script:Vocabulary.codes).Count | Should -Be $script:Codes.Count
        foreach ($mark in $script:Marks.Keys) { if ($mark -ne 'None') { ($script:Vocabulary.marks | Where-Object name -eq $mark).value | Should -Be $script:Marks[$mark] } }
        @($script:Vocabulary.marks).Count | Should -Be ($script:Marks.Count - 1)
        @($script:Vocabulary.headlineOrder) | Should -Be $script:HeadlineOrder
    }

    It 'has one set of tracking per result code, per step of the chronology and per identity case' {
        $covered = @{}
        foreach ($case in $script:ResultCases) {
            $expected = Read-Json (Join-Path $case.Folder 'expected.json')
            foreach ($message in $expected.messages) {
                $covered["code:$($message.code)"] = $true
                foreach ($recipient in $message.recipients) { $covered["code:$($recipient.code)"] = $true }
                foreach ($mark in $message.marks) { $covered["mark:$mark"] = $true }
                foreach ($step in $message.chronology) { $covered["step:$($step.Split(':')[1])"] = $true }
            }
            foreach ($session in $expected.smtpSessions) { if ($session.PSObject.Properties['code']) { $covered["code:$($session.code)"] = $true } }
        }
        foreach ($code in $script:Codes.Keys) { if ($code -ne 'Unknown') { $covered["code:$code"] | Should -BeTrue -Because "no fixture shows the result $code" } }
        foreach ($mark in $script:Marks.Keys) { if ($mark -ne 'None') { $covered["mark:$mark"] | Should -BeTrue -Because "no fixture shows the mark $mark" } }
        foreach ($step in $script:Vocabulary.steps) { $covered["step:$($step.id)"] | Should -BeTrue -Because "no fixture shows the chronology step $($step.id)" }
    }
}

Describe 'Result fixtures: <Id>' -ForEach $script:ResultCases {
    BeforeAll {
        $script:Expected = Read-Json (Join-Path $Folder 'expected.json')
        $script:Rows = @()
        foreach ($file in $script:Expected.files) {
            if ($file -match 'MSGTRK') { $script:Rows += @(Read-LogRows (Join-Path $Folder $file) | ForEach-Object { $_ | Add-Member -NotePropertyName Folder -NotePropertyValue ($file.Split('/')[0]) -PassThru }) }
        }
    }

    It 'is described by an expected file that follows the schema of the result vocabulary' {
        $script:Expected.schema | Should -Be 1
        $script:Expected.id | Should -Be $Id
        $script:Expected.kind | Should -BeIn @('result', 'sentence', 'identity', 'precedence')
        $script:Expected.source | Should -BeIn @('documented', 'recorded')
        $script:Expected.context.endOfLogsUtc | Should -Not -BeNullOrEmpty
        $script:Expected.context.expiryHours | Should -BeGreaterThan 0
        foreach ($file in $script:Expected.files) { Join-Path $Folder $file | Should -Exist }
        (@($script:Expected.messages).Count + @($script:Expected.smtpSessions).Count) | Should -BeGreaterThan 0
        foreach ($message in $script:Expected.messages) {
            $message.codeValue | Should -Be $script:Codes[[string]$message.code]
            $message.familyValue | Should -Be ([int][Math]::Floor($script:Codes[[string]$message.code] / 100))
            $message.family | Should -Be (@($script:Families.Keys | Where-Object { $script:Families[$_] -eq $message.familyValue })[0])
            $message.sendings | Should -BeGreaterOrEqual 1
            $message.rows | Should -Be 1
            $sum = 0
            foreach ($mark in $message.marks) { $script:Marks.Keys | Should -Contain $mark; $sum += $script:Marks[[string]$mark] }
            $message.marksValue | Should -Be $sum
            foreach ($recipient in $message.recipients) {
                $recipient.codeValue | Should -Be $script:Codes[[string]$recipient.code]
                $recipient.family | Should -Be (@($script:Families.Keys | Where-Object { $script:Families[$_] -eq [int][Math]::Floor($script:Codes[[string]$recipient.code] / 100) })[0])
            }
            foreach ($step in $message.chronology) { $step | Should -Match '^[A-Z0-9]+:[A-Za-z]+$' }
        }
    }

    It 'gives every message the code of its worst counted recipient (worst family first)' {
        foreach ($message in $script:Expected.messages) {
            $counted = @($message.recipients | Where-Object { $_.counted })
            if ($counted.Count -eq 0) { continue }
            $worst = $counted | Sort-Object { $order = [Array]::IndexOf($script:HeadlineOrder, [string]$_.family); if ($order -lt 0) { 99 } else { $order } } -Stable | Select-Object -First 1
            $message.code | Should -Be $worst.code -Because "the headline of $($message.messageId) follows its worst recipient"
        }
    }

    It 'names only messages that the tracking files hold, by exact identifier' {
        foreach ($message in $script:Expected.messages) {
            @($script:Rows | Where-Object { $_.'message-id' -ceq $message.messageId }).Count | Should -BeGreaterThan 0 -Because "$($message.messageId) must be in the logs"
        }
    }

    It 'never promises more than its events prove' {
        foreach ($message in $script:Expected.messages) {
            $events = @($script:Rows | Where-Object { $_.'message-id' -ceq $message.messageId })
            $names = @($events | ForEach-Object { $_.'event-id' })
            $family = [string]$message.family
            if ($family -eq 'Delivered' -and $message.code -ne 'ListExpanded') {
                ($names -contains 'DELIVER' -or $names -contains 'DUPLICATEDELIVER') | Should -BeTrue -Because 'Delivered needs a delivery event on a collected server'
                $delivering = @($events | Where-Object { $_.'event-id' -in 'DELIVER', 'DUPLICATEDELIVER' })
                foreach ($event in $delivering) { $script:Expected.context.collectedServers | Should -Contain $event.Folder }
            }
            if ($family -eq 'NotDelivered') { @($names | Where-Object { $_ -in 'FAIL', 'DROP', 'POISONMESSAGE', 'MODERATORREJECT', 'MODERATIONEXPIRE', 'BADMAIL', 'SUBMITFAIL' }).Count | Should -BeGreaterThan 0 }
            if ($family -in 'SentToNextHop', 'EndNotVisible') { $names | Should -Not -Contain 'DELIVER' -Because 'a hand-off is not a delivery' }
            if ($family -eq 'SentToNextHop') { ($names -contains 'SEND' -or $names -contains 'SENDEXTERNAL') | Should -BeTrue }
            if ($message.code -eq 'NextHopOutside') {
                $proof = @($events | Where-Object {
                    $event = $_
                    $internal = @($script:InternalConnectors | Where-Object { $event.'connector-id' -match $_ }).Count -gt 0
                    $event.'event-id' -eq 'SENDEXTERNAL' -and $event.'recipient-status' -match '^2\d\d\b' -and -not $internal -and
                    @($message.recipients | Where-Object { ($_.address -split '@')[1] -notin $script:Expected.context.internalDomains }).Count -gt 0
                })
                $proof.Count | Should -BeGreaterThan 0 -Because 'Sent outside needs a SENDEXTERNAL accepted by the remote server for a foreign recipient, through a connector that is not internal'
            }
            if ($message.code -eq 'NextHopEdge') { $script:Expected.context.edgeServers.Count | Should -BeGreaterThan 0 }
        }
    }

    It 'never lets a host name decide an Edge result' {
        foreach ($message in $script:Expected.messages) {
            if ($message.code -ne 'NextHopEdge') { continue }
            $sends = @($script:Rows | Where-Object { $_.'message-id' -ceq $message.messageId -and $_.'event-id' -in 'SEND', 'SENDEXTERNAL' })
            foreach ($send in $sends) { $script:Expected.context.edgeServers | Should -Contain $send.'server-hostname' }
        }
    }
}

Describe 'Result fixtures: precedence of terminal events' {
    It 'lets the later of two different terminal events decide and marks the message contradictory' {
        $expected = Read-Json (Join-Path $script:FixtureRoot 'Results\t-precedence-pairs\expected.json')
        $rows = @(Read-LogRows (Join-Path $script:FixtureRoot 'Results\t-precedence-pairs\EXCH01\MSGTRK2026111910-1.LOG'))
        @($expected.messages).Count | Should -Be 20
        $terminalCode = @{ DELIVER = 'DeliveredToMailbox'; POISONMESSAGE = 'Poison' }
        $pairs = @{}
        foreach ($message in $expected.messages) {
            $events = @($rows | Where-Object { $_.'message-id' -ceq $message.messageId } | Sort-Object 'date-time' -Stable)
            $terminals = @($events | Where-Object { $_.'event-id' -in 'DELIVER', 'FAIL', 'DROP', 'POISONMESSAGE' })
            $terminals.Count | Should -Be 2
            $last = $terminals[-1]
            $code = switch ($last.'event-id') {
                'DELIVER' { 'DeliveredToMailbox' }
                'FAIL' { 'RecipientNotFound' }
                'POISONMESSAGE' { 'Poison' }
                'DROP' { if ($last.'recipient-status' -match 'RESOLVER\.OOF') { 'SuppressedByDesign' } else { 'DeletedByRuleOrAgent' } }
            }
            $message.code | Should -Be $code
            $message.marks | Should -Contain 'ContradictoryEvents'
            $pairs["$($message.chronology[1])>$($message.chronology[2])"] = $true
        }
        $pairs.Count | Should -Be 20 -Because 'every ordered pair of the five terminal results is present once'
    }
}

Describe 'Result fixtures: special shapes' {
    It 'holds a status text longer than the 2,000 characters that are stored and a recipient list longer than 8,000' {
        $rows = @(Read-LogRows (Join-Path $script:FixtureRoot 'Results\i-cut-in-storage\EXCH01\MSGTRK2026111910-1.LOG'))
        ($rows | Where-Object { $_.'event-id' -eq 'FAIL' }).'recipient-status'.Length | Should -BeGreaterThan 2000
        (($rows | Where-Object { $_.'event-id' -eq 'EXPAND' }).'recipient-address').Length | Should -BeGreaterThan 8000
        @((($rows | Where-Object { $_.'event-id' -eq 'EXPAND' }).'recipient-address') -split ';').Count | Should -Be 5000
    }

    It 'holds events without a Message-ID and a protocol log that names the identifier in another letter case' {
        $rows = @(Read-LogRows (Join-Path $script:FixtureRoot 'Results\i-no-message-id\EXCH01\MSGTRK2026111910-1.LOG'))
        @($rows | Where-Object { -not $_.'message-id' }).Count | Should -Be 2
        $smtp = [IO.File]::ReadAllText((Join-Path $script:FixtureRoot 'Results\i-case-only-differs\EXCH01\FrontEnd\ProtocolLog\SmtpReceive\RECV2026111910-1.LOG'))
        $smtp | Should -Match 'CASETEST\.1@MAIL\.FABRIKAM\.EXAMPLE'
    }

    It 'writes a protocol log without any tracking event for the results refused at the door' {
        foreach ($id in 'r-smtp-rejected', 'r-smtp-retry-asked', 'r-smtp-not-completed') {
            Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot "Results\$id") -Recurse -File -Filter 'MSGTRK*' | Should -BeNullOrEmpty
            $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$id\expected.json")
            @($expected.smtpSessions).Count | Should -Be 1
        }
    }
}

Describe 'Mail fixture' {
    BeforeAll {
        $script:Mail = Read-Json (Join-Path $script:FixtureRoot 'Mail\expected.json')
        $script:MailRoot = Join-Path $script:FixtureRoot 'Mail'
        $script:Recv = @(Read-LogRows (Join-Path $script:MailRoot 'EXCH01\FrontEnd\ProtocolLog\SmtpReceive\RECV2026111908-1.LOG'))
        $script:Send = @(Read-LogRows (Join-Path $script:MailRoot 'EXCH01\FrontEnd\ProtocolLog\SmtpSend\SEND2026111908-1.LOG'))
        $script:Track = @(Read-LogRows (Join-Path $script:MailRoot 'EXCH01\MessageTracking\MSGTRK2026111908-1.LOG'))
        $script:AllSmtp = $script:Recv + $script:Send
    }

    It 'has the sessions, TLS versions, ciphers, refusals and outcomes of the reference file' {
        @($script:AllSmtp | Group-Object 'session-id').Count | Should -Be $script:Mail.totals.sessions
        foreach ($session in $script:Mail.sessions) {
            $rows = @($script:AllSmtp | Where-Object { $_.'session-id' -eq $session.id })
            $rows.Count | Should -BeGreaterThan 2
            $negotiation = @($rows | Where-Object { $_.context -like 'TLS protocol SP_PROT_*' })
            if ($session.tls) {
                $negotiation.Count | Should -Be 1
                $negotiation[0].context | Should -Match "SP_PROT_$($session.tls.raw.Substring(8))"
                $negotiation[0].context | Should -Match "bulk encryption algorithm $($session.tls.cipher) with strength $($session.tls.bits) bits"
                $negotiation[0].context | Should -Match "key exchange algorithm $($session.tls.kex) with strength $($session.tls.kexBits) bits"
                $session.tls.tlsDetail | Should -Be "cipher=$($session.tls.cipher);bits=$($session.tls.bits);kex=$($session.tls.kex);hash=$($session.tls.hash)"
                $session.tls.tlsDetail.Length | Should -BeLessOrEqual 120
            } else { $negotiation.Count | Should -Be 0 }
            if ($session.refusal) { ($rows | Where-Object { $_.event -in '>', '<' -and $_.data -match "^$($session.refusal.code) $([regex]::Escape($session.refusal.enhanced))" }).Count | Should -BeGreaterThan 0 }
            if ($session.starttlsWithoutNegotiation) { @($rows | Where-Object { $_.data -eq 'STARTTLS' }).Count | Should -Be 1 }
        }
        @($script:Mail.sessions | Where-Object { $_.note -like 'Load balancer probe*' -and $_.outcome -eq 2 }).Count | Should -Be 1
        @($script:Mail.sessions | Where-Object { $_.outcome -notin 1, 2 }).Count | Should -Be 0
        @($script:Mail.sessions | Where-Object { $_.outcome -eq 2 -and -not $_.refusal }).Count | Should -BeGreaterThan 0
    }

    It 'covers TLS 1.0, 1.2, 1.3, a weak cipher, no TLS, and a STARTTLS that is never negotiated' {
        $versions = @($script:Mail.sessions | Where-Object tls | ForEach-Object { $_.tls.version } | Sort-Object -Unique)
        $versions | Should -Be @('TLS 1.0', 'TLS 1.2', 'TLS 1.3')
        @($script:Mail.sessions | Where-Object { $_.tls -and $_.tls.cipher -eq 'CALG_3DES' }).Count | Should -Be 1
        @($script:Mail.sessions | Where-Object { -not $_.tls -and $_.messages.Count -gt 0 }).Count | Should -BeGreaterThan 1
        @($script:Mail.sessions | Where-Object starttlsWithoutNegotiation).Count | Should -Be 1
    }

    It 'has delivery times and sizes that the tracking rows reproduce' {
        foreach ($message in $script:Mail.messages) {
            $events = @($script:Track | Where-Object { $_.'message-id' -ceq $message.messageId })
            $events.Count | Should -BeGreaterOrEqual 2
            $first = Get-UtcTime $message.startUtc
            $last = Get-UtcTime $message.endUtc
            ($last - $first).TotalMilliseconds | Should -Be $message.durationMs
            ($events | ForEach-Object { [int]$_.'total-bytes' } | Select-Object -Unique) | Should -Be $message.sizeBytes
            $stamps = @($events | ForEach-Object { [datetime]::Parse($_.'date-time', $script:Inv, 'AdjustToUniversal') } | Sort-Object)
            ($stamps[-1] - $stamps[0]).TotalMilliseconds | Should -Be $message.durationMs
        }
        $durations = @($script:Mail.messages | ForEach-Object { [double]$_.durationMs } | Sort-Object)
        $durations[0] | Should -Be $script:Mail.totals.durationMs.min
        $durations[-1] | Should -Be $script:Mail.totals.durationMs.max
        $total = 0; foreach ($message in $script:Mail.messages) { $total += [long]$message.sizeBytes }
        $total | Should -Be $script:Mail.totals.bytes
        @($script:Mail.messages).Count | Should -Be $script:Mail.totals.messages
    }

    It 'sits on both sides of the class bounds of the statistics' {
        $durations = @($script:Mail.messages | ForEach-Object { $_.durationMs })
        foreach ($bound in 1000, 30000, 900000) { $durations | Should -Contain $bound -Because "a delivery time exactly on $bound ms" }
        $durations | Should -Contain 29999
        $durations | Should -Contain 3600001
        $sizes = @($script:Mail.messages | ForEach-Object { $_.sizeBytes })
        foreach ($bound in 10240, 102400, 1048576, 5242880, 26214400) { $sizes | Should -Contain $bound -Because "a size exactly on $bound bytes" }
    }

    It 'has mixed-case and internationalised domains and an empty sender' {
        ($script:AllSmtp | Where-Object { $_.data -ceq 'MAIL FROM:<bob@Fabrikam.Example> SIZE=10240' }).Count | Should -Be 1
        ($script:AllSmtp | Where-Object { $_.data -ceq 'RCPT TO:<DAN@NORTHWIND.EXAMPLE>' }).Count | Should -Be 1
        ($script:AllSmtp | Where-Object { $_.data -like '*xn--bcher-kva.example*' }).Count | Should -BeGreaterThan 1
        ($script:AllSmtp | Where-Object { $_.data -like '*SMTPUTF8' -and $_.data -like 'MAIL FROM:*' }).Count | Should -Be 1
        ($script:AllSmtp | Where-Object { $_.data -like 'MAIL FROM:<> SIZE=*' }).Count | Should -Be 2
        @($script:Track | Where-Object { $_.'sender-address' -eq '' -and $_.'event-id' -in 'RECEIVE', 'SEND' }).Count | Should -BeGreaterThan 1
        $script:Mail.totals.senderDomainsInbound.PSObject.Properties.Name | Should -Contain 'fabrikam.example'
        @($script:Mail.totals.senderDomainsInbound.PSObject.Properties.Name | Where-Object { $_ -ceq 'Fabrikam.Example' }).Count | Should -Be 0 -Because 'domains are counted without case'
    }
}

Describe 'Transport fixtures' {
    BeforeAll {
        $script:Transport = Read-Json (Join-Path $script:FixtureRoot 'Transport\expected.json')
        $script:TransportRoot = Join-Path $script:FixtureRoot 'Transport'
        function Read-QueueRows { param([string]$Path) $lines = [IO.File]::ReadAllLines($Path); $fields = ($lines | Where-Object { $_.StartsWith('#Fields:') }).Substring(8).Trim(); @($lines | Where-Object { $_ -and -not $_.StartsWith('#') } | ConvertFrom-Csv -Header $fields.Split(',') -ErrorAction SilentlyContinue) }
    }

    It 'reads the healthy queue log by field name with the rows the reference file lists' {
        $file = 'QueueLog/TRANSPORTQUEUE20261119-1.LOG'
        $rows = Read-QueueRows (Join-Path $script:TransportRoot $file)
        $reference = $script:Transport.queueLog.$file
        foreach ($name in 'START', 'SUMMARY', 'QUEUE') { @($rows | Where-Object EventId -eq $name).Count | Should -Be $reference.eventIds.$name }
        $summaries = @($rows | Where-Object EventId -eq 'SUMMARY')
        for ($i = 0; $i -lt $summaries.Count; $i++) {
            $summaries[$i].Timestamp | Should -Be (Get-IsoText $reference.summary[$i].timestamp)
            $summaries[$i].Data | Should -Be "TotalMessageCount = $($reference.summary[$i].total); PoisonMessageCount = $($reference.summary[$i].poison)"
        }
        $queues = @($rows | Where-Object EventId -eq 'QUEUE')
        for ($i = 0; $i -lt $queues.Count; $i++) {
            $queues[$i].QueueIdentity | Should -Be $reference.queues[$i].queue
            $queues[$i].LastError | Should -Be $reference.queues[$i].lastError
            [int]$queues[$i].MessageCount | Should -Be $reference.queues[$i].messages
        }
        (Get-Content (Join-Path $script:TransportRoot $file) | Where-Object { $_ -like '#Fields:*' }).Split(',').Count | Should -Be 22
    }

    It 'has unknown event ids and unknown or reordered columns, and hostile rows' {
        $file = 'QueueLog/unknown-events-and-columns.LOG'
        $rows = Read-QueueRows (Join-Path $script:TransportRoot $file)
        @($rows | Where-Object EventId -eq 'CHECKPOINT').Count | Should -Be 1
        $rows[0].PSObject.Properties.Name | Should -Contain 'ExtraColumnA'
        $rows[0].PSObject.Properties.Name | Should -Contain 'ExtraColumnB'
        [IO.File]::ReadAllText((Join-Path $script:TransportRoot 'QueueLog/hostile.LOG')) | Should -Match '<script>alert\(1\)</script>'
        [IO.File]::ReadAllText((Join-Path $script:TransportRoot 'Connectivity/hostile.LOG')) | Should -Match '=HYPERLINK'
    }

    It 'has the connectivity rows of the study: plus, minus, established, failover, service start and shadow redundancy' {
        $file = 'Connectivity/CONNECTLOG20261119-1.LOG'
        $rows = @(Read-LogRows (Join-Path $script:TransportRoot $file))
        $sessions = @($script:Transport.connectivityLog.$file.sessions)
        foreach ($session in $sessions) {
            $mine = @($rows | Where-Object session -eq $session.session)
            $mine.Count | Should -BeGreaterThan 0
            $plus = $mine | Where-Object direction -eq '+' | Select-Object -First 1
            if ($plus -and $session.queueLength -ne $null) { $plus.description | Should -Match "QueueLength=TQ=$($session.queueLength);" }
            $minus = $mine | Where-Object direction -eq '-' | Select-Object -Last 1
            $minus.description | Should -Match "Messages: $($session.messages) Bytes: $($session.bytes) "
        }
        @($rows | Where-Object direction -eq '*').Count | Should -BeGreaterOrEqual 2
        @($rows | Where-Object { $_.source -eq 'Transport' -and $_.description -like 'service started*' }).Count | Should -Be $script:Transport.connectivityLog.$file.transportRows
        @($rows | Where-Object destination -eq 'shadowredundancy').Count | Should -BeGreaterThan 0
        ($rows | Where-Object session -eq '08DF000000000001' | Select-Object -First 1).Destination | Should -Be 'exch02.contoso.com,exch03.contoso.com'
    }
}

Describe 'Identity fixtures (token-only accounts)' {
    BeforeAll {
        $script:Identity = Read-Json (Join-Path $script:FixtureRoot 'Identity\expected.json')
        $script:IdentityRoot = Join-Path $script:FixtureRoot 'Identity'
        $script:Proxy = @()
        foreach ($protocol in 'Eas', 'Ews', 'Owa') { $script:Proxy += @(Read-LogRows (Join-Path $script:IdentityRoot "EXCH01\Exchange\Logging\HttpProxy\$protocol\HttpProxy_2026111910-1.LOG")) }
        $script:BackEnd = Get-Content -LiteralPath (Join-Path $script:IdentityRoot 'EXCH02\inetpub\logs\LogFiles\W3SVC2\u_ex261119.log') | Where-Object { $_ -and -not $_.StartsWith('#') }
        $script:EwsBack = @(Read-LogRows (Join-Path $script:IdentityRoot 'EXCH02\Exchange\Logging\Ews\Ews_2026111910-1.LOG'))
    }

    It 'has one security identifier per scenario, with the lines of a token-only account' {
        @($script:Identity.scenarios).Count | Should -BeGreaterOrEqual 9
        foreach ($scenario in $script:Identity.scenarios) {
            @($script:Proxy | Where-Object { $_.AuthenticatedUser -eq $scenario.sid -or $_.AuthenticatedUser -ieq $scenario.sid -or $_.AnchorMailbox -ieq "Sid~$($scenario.sid)" }).Count | Should -BeGreaterThan 0 -Because $scenario.sid
        }
        ($script:Proxy | Where-Object AuthenticationType -eq 'Bearer').Count | Should -BeGreaterThan 8
        (@($script:BackEnd | Where-Object { $_ -match 'SmtpAdrs:' }).Count) | Should -BeGreaterThan 8
    }

    It 'has back-end lines that name an address, with an underscore and capital letters, with two addresses for one SID, and an EWS back end that joins on RequestId' {
        ($script:BackEnd | Where-Object { $_ -match 'SmtpAdrs:First_Last%40Contoso\.com_Fet:' }).Count | Should -BeGreaterThan 0
        $four = @($script:BackEnd | Where-Object { $_ -match '-9004 ' } | ForEach-Object { [regex]::Match($_, 'SmtpAdrs:([^_]+)').Groups[1].Value } | Sort-Object -Unique)
        $four.Count | Should -Be 2
        $joined = @($script:Identity.scenarios | Where-Object { $_.case -eq 9 })
        $joined.Count | Should -Be 3
        foreach ($scenario in $joined) {
            $inProxy = @($script:Proxy | Where-Object { $_.RequestId -eq $scenario.requestId -and $_.AuthenticatedUser -eq $scenario.sid })
            $inProxy.Count | Should -Be 1
            $inBack = @($script:EwsBack | Where-Object { $_.RequestId -eq $scenario.requestId })
            if ($scenario.expectedAddress) { $inBack.Count | Should -Be 1; $inBack[0].AuthenticatedUser | Should -Be $scenario.expectedAddress }
        }
        @($script:EwsBack | Where-Object { -not $_.AuthenticatedUser }).Count | Should -Be 1
    }
}

Describe 'Ui fixtures' {
    It 'has one description fragment per page module, in the shape the page modules read' {
        foreach ($module in 'devices', 'onboarding', 'mailstats', 'messages', 'queues') {
            $json = Read-Json (Join-Path $script:FixtureRoot "Ui\$module.json")
            $json.module | Should -Be $module
            $json.source | Should -BeIn @('documented', 'recorded')
            $json.fragment | Should -Not -BeNullOrEmpty
        }
        $devices = (Read-Json (Join-Path $script:FixtureRoot 'Ui\devices.json')).fragment.accounts[0]
        @($devices.devices).Count | Should -Be 5
        @($devices.devices.letter) | Should -Be @('A', 'B', 'C', 'D', 'E')
        foreach ($device in $devices.devices) { $device.id | Should -Match '^[0-9a-f]{12}$' }
        @($devices.devices.id | Sort-Object -Unique).Count | Should -Be 5
        $mail = (Read-Json (Join-Path $script:FixtureRoot 'Ui\mailstats.json')).fragment
        $mail.available | Should -BeTrue
        @($mail.delivery.counts).Count | Should -Be (@($mail.delivery.bounds).Count + 1)
        @($mail.size.counts).Count | Should -Be (@($mail.size.bounds).Count + 1)
        ($mail.delivery.counts | Measure-Object -Sum).Sum | Should -Be $mail.tiles.messages
        $queues = (Read-Json (Join-Path $script:FixtureRoot 'Ui\queues.json')).fragment
        ($queues.servers | Where-Object { -not $_.measured }).reason | Should -Not -BeNullOrEmpty
        $onboarding = (Read-Json (Join-Path $script:FixtureRoot 'Ui\onboarding.json')).fragment
        $onboarding.help.draft | Should -BeTrue
        $onboarding.ext.health.tasks[1].lastResultHex | Should -Be '0x80070002'
        $messages = (Read-Json (Join-Path $script:FixtureRoot 'Ui\messages.json')).fragment
        $messages.messages[0].chronology.sendings[0].blocks[0].kind | Should -Be 'server'
        $messages.messages[1].chronology.sendings[0].blocks[2].kind | Should -Be 'notCollected'
    }
}

Describe 'Fixtures are synthetic and deterministic' {
    It 'uses Contoso and .example names and documentation or private addresses only' {
        $allowedHost = '(^|\.)(contoso\.com|[a-z0-9-]+\.example|outlook\.com)$'
        $text = [Collections.Generic.List[string]]::new()
        foreach ($folder in $script:OwnFolders) { foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot $folder) -Recurse -File | Where-Object { $_.Extension -in '.LOG', '.log', '.json' }) { $text.Add([IO.File]::ReadAllText($file.FullName)) } }
        foreach ($file in $script:Generator, (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1')) { $text.Add([IO.File]::ReadAllText($file)) }
        $all = ($text -join "`n").Replace('%40', '@')
        foreach ($match in [regex]::Matches($all, '(?i)\b((?:[a-z0-9][a-z0-9-]*\.)+(?:com|net|org|eu|fr|de|uk|lab|local|test|example|info|biz|us|be|nl|ch))\b')) {
            $name = $match.Groups[1].Value.ToLowerInvariant()
            if ($name -in 'exchange.asmx', 'oab.xml') { continue }
            $name | Should -Match $allowedHost -Because "$name is not a synthetic name"
        }
        foreach ($match in [regex]::Matches($all, '(?<!Version: )(?<![\d./])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\d.])')) {
            $a = [int]$match.Groups[1].Value; $b = [int]$match.Groups[2].Value; $c = [int]$match.Groups[3].Value
            if ($a -gt 255 -or $b -gt 255 -or $c -gt 255) { continue }
            $ok = $a -eq 10 -or $a -eq 127 -or $a -eq 0 -or $a -eq 255 -or ($a -eq 192 -and $b -eq 0 -and $c -eq 2) -or ($a -eq 198 -and $b -eq 51 -and $c -eq 100) -or ($a -eq 203 -and $b -eq 0 -and $c -eq 113)
            if (-not $ok) { $match.Value | Should -BeNullOrEmpty -Because "$($match.Value) is not a documentation or private address" }
        }
    }

    It 'is exactly what the builder writes' {
        $target = Join-Path $TestDrive 'rebuilt'
        & $script:Builder -Destination $target *> $null
        $committed = @(Get-ChildItem -LiteralPath $script:FixtureRoot -Recurse -File | Where-Object { $_.FullName -notmatch '\\(builders|Synthetic|VulnerabilityWatch|Chronology|F3|P03|P04|P06|P10|QueryPlans|CounterSet)\\' -and $_.Name -notin 'New-FixtureFiles.ps1' } | ForEach-Object { $_.FullName.Substring($script:FixtureRoot.Length + 1) } | Sort-Object)
        $rebuilt = @(Get-ChildItem -LiteralPath $target -Recurse -File | ForEach-Object { $_.FullName.Substring($target.Length + 1) } | Sort-Object)
        $rebuilt | Should -Be $committed
        foreach ($relative in $rebuilt) {
            (Read-TextNormalised (Join-Path $target $relative)) | Should -BeExactly (Read-TextNormalised (Join-Path $script:FixtureRoot $relative)) -Because "$relative must be regenerated with tests\fixtures\New-FixtureFiles.ps1, not edited"
        }
    }
}

Describe 'Synthetic log generator' {
    BeforeAll {
        $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-fixtures-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($script:Work)
        $script:Recorded = Read-Json (Join-Path $script:FixtureRoot 'Synthetic\profiles.json')
    }
    AfterAll { if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue } }

    It 'writes the Production profile byte-identical to the recorded logs when the new options are absent' {
        $folder = Join-Path $script:Work 'production'
        Invoke-Generator -Path $folder -Server EXCH01, EXCH02 -Profile Production
        $print = Get-FolderFingerprint $folder
        $print.Files | Should -Be $script:Recorded.profiles.Production.files
        $print.Sha256 | Should -Be $script:Recorded.profiles.Production.sha256
    }

    It 'writes the Decommission profile byte-identical to the recorded logs when the new options are absent' {
        $folder = Join-Path $script:Work 'decommission'
        Invoke-Generator -Path $folder -Server EXCH01, EXCH02, EXCH03 -Profile Decommission
        $print = Get-FolderFingerprint $folder
        $print.Files | Should -Be $script:Recorded.profiles.Decommission.files
        $print.Sha256 | Should -Be $script:Recorded.profiles.Decommission.sha256
    }

    Context 'with -MultiDevice, -TokenAccounts and -TransportLogs' {
        BeforeAll {
            # The same parameters as the Decommission run above, so that the lines of the profile can be compared with it.
            $script:Plain = Join-Path $script:Work 'decommission'
            if (-not (Test-Path -LiteralPath $script:Plain)) { Invoke-Generator -Path $script:Plain -Server EXCH01, EXCH02, EXCH03 -Profile Decommission }
            $script:Multi = Join-Path $script:Work 'multi'
            Invoke-Generator -Path $script:Multi -Server EXCH01, EXCH02, EXCH03 -Profile Decommission -MultiDevice -TokenAccounts -TransportLogs
            $script:MultiProxy = @()
            foreach ($file in Get-ChildItem -LiteralPath $script:Multi -Recurse -File -Filter 'HttpProxy_*.LOG') { $script:MultiProxy += @(Read-LogRows $file.FullName) }
            # The cast numbers follow the pool of 30 users: its accounts are user00131 and up.
            $script:UserLines = @($script:MultiProxy | Where-Object { $_.AuthenticatedUser -and $_.AuthenticatedUser -match '^contoso\\user0013\d$' })
        }

        It 'does not change the mail logs of the profile' {
            $plain = $script:Plain
            foreach ($file in Get-ChildItem -LiteralPath $plain -Recurse -File | Where-Object { $_.Name -like 'MSGTRK*.LOG' -or $_.Name -like 'RECV*.LOG' -or $_.Name -like 'SEND*.LOG' }) {
                $relative = $file.FullName.Substring($plain.Length + 1)
                (Get-FileHash (Join-Path $script:Multi $relative)).Hash | Should -Be (Get-FileHash $file.FullName).Hash -Because $relative
            }
        }

        It 'gives one account five devices: two PCs of one Outlook build, two phones, a browser' {
            $mine = @($script:UserLines | Where-Object { $_.AuthenticatedUser -ieq 'contoso\user00131' })
            $outlook = @($mine | Where-Object { $_.Protocol -in 'Mapi', 'Ews', 'Autodiscover', 'Oab' } | ForEach-Object { $_.ClientIpAddress } | Sort-Object -Unique)
            $outlook | Should -Be @('10.2.86.239', '10.3.220.61')
            @($mine | Where-Object Protocol -eq 'Mapi' | ForEach-Object { $_.UserAgent } | Sort-Object -Unique).Count | Should -Be 1
            $phones = @($mine | Where-Object Protocol -eq 'Eas' | ForEach-Object { [regex]::Match($_.UrlQuery, 'DeviceId=([^&]+)').Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
            $phones.Count | Should -Be 2
            @($mine | Where-Object Protocol -eq 'Owa' | ForEach-Object { $_.ClientIpAddress } | Sort-Object -Unique) | Should -Be @('10.8.121.179')
            $devices = $outlook.Count + $phones.Count + 1
            $devices | Should -Be 5
        }

        It 'gives one account two phones of the same model, device identifiers in mixed case, and a laptop that changes address with one Outlook instance' {
            $two = @($script:UserLines | Where-Object { $_.AuthenticatedUser -ieq 'contoso\user00132' -and $_.Protocol -eq 'Eas' })
            @($two | ForEach-Object { [regex]::Match($_.UrlQuery, 'DeviceId=([^&]+)').Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique).Count | Should -Be 2
            @($two | ForEach-Object { $_.UserAgent.ToLowerInvariant() } | Sort-Object -Unique).Count | Should -Be 1
            @($two | ForEach-Object { [regex]::Match($_.UrlQuery, 'DeviceId=([^&]+)').Groups[1].Value } | Sort-Object -Unique -CaseSensitive).Count | Should -BeGreaterThan 2 -Because 'one device identifier is written in two letter cases'
            $laptop = @($script:UserLines | Where-Object { $_.AuthenticatedUser -ieq 'contoso\user00133' -and $_.Protocol -eq 'Mapi' })
            @($laptop | ForEach-Object { $_.ClientIpAddress } | Sort-Object -Unique).Count | Should -Be 2
            @($laptop | ForEach-Object { [regex]::Match($_.ClientRequestId, 'CI:(\{[0-9A-F-]+\})').Groups[1].Value } | Sort-Object -Unique).Count | Should -Be 1
        }

        It 'gives two accounts one address and one Outlook build, with their own mailbox and instance' {
            $four = @($script:UserLines | Where-Object { $_.AuthenticatedUser -ieq 'contoso\user00134' -and $_.Protocol -eq 'Mapi' })
            $five = @($script:UserLines | Where-Object { $_.AuthenticatedUser -ieq 'contoso\user00135' -and $_.Protocol -eq 'Mapi' })
            ($four | Select-Object -First 1).ClientIpAddress | Should -Be ($five | Select-Object -First 1).ClientIpAddress
            ($four | Select-Object -First 1).UserAgent | Should -Be ($five | Select-Object -First 1).UserAgent
            ($four | Select-Object -First 1).AnchorMailbox | Should -Not -Be ($five | Select-Object -First 1).AnchorMailbox
            [regex]::Match(($four | Select-Object -First 1).ClientRequestId, 'CI:(\{[0-9A-F-]+\})').Groups[1].Value | Should -Not -Be ([regex]::Match(($five | Select-Object -First 1).ClientRequestId, 'CI:(\{[0-9A-F-]+\})').Groups[1].Value)
        }

        It 'writes token-only accounts as a security identifier in the proxy logs, the address in the back-end logs, and the Logging\Ews log' {
            $tokens = @($script:MultiProxy | Where-Object { $_.AuthenticatedUser -match '^S-1-5-21-\d+-\d+-\d+-110[67]$' })
            $tokens.Count | Should -BeGreaterThan 0
            @(($tokens + $script:UserLines) | Group-Object RequestId | Where-Object Count -gt 1).Count | Should -Be 0 -Because 'every request of the cast has its own identifier'
            @($tokens | ForEach-Object { $_.AuthenticationType } | Sort-Object -Unique) | Should -Be @('Bearer')
            $back = @(Get-ChildItem -LiteralPath $script:Multi -Recurse -File -Filter 'u_ex*.log' | Where-Object { $_.FullName -match 'W3SVC2' } | ForEach-Object { Get-Content -LiteralPath $_.FullName } | Where-Object { $_ -match 'SmtpAdrs:' })
            $back.Count | Should -BeGreaterThan 0
            ($back | Where-Object { $_ -match 'SmtpAdrs:First_Last%40Contoso\.com_' }).Count | Should -BeGreaterThan 0
            $ews = @(Get-ChildItem -LiteralPath $script:Multi -Recurse -File -Filter 'Ews_*.LOG' | ForEach-Object { Read-LogRows $_.FullName })
            $ews.Count | Should -BeGreaterThan 0
            $proxyEws = @($tokens | Where-Object Protocol -eq 'Ews')
            foreach ($line in $proxyEws) { @($ews | Where-Object RequestId -eq $line.RequestId).Count | Should -Be 1 }
        }

        It 'writes the queue log and the connectivity log of every server in the recorded shapes' {
            foreach ($server in 'EXCH01', 'EXCH02', 'EXCH03') {
                $queue = @(Get-ChildItem -LiteralPath (Join-Path $script:Multi "$server\Exchange\TransportRoles\Logs\Hub\QueueViewer") -File -Filter 'TRANSPORTQUEUE*.LOG' | Sort-Object Name)
                $queue.Count | Should -Be 2
                $fields = (Get-Content -LiteralPath $queue[0].FullName | Where-Object { $_ -like '#Fields:*' }).Substring(8).Trim()
                $fields | Should -Be 'Timestamp,SequenceNumber,EventId,QueueIdentity,Status,DeliveryType,NextHopDomain,NextHopKey,MessageCount,DeferredMessageCount,LockedMessageCount,IncomingRate,OutgoingRate,Velocity,NextHopCategory,RiskLevel,OutboundIPPool,NextHopConnector,TlsDomain,LastError,Data,CustomData'
                $rows = @(Read-LogRows $queue[1].FullName)
                @($rows | Where-Object EventId -eq 'SUMMARY').Count | Should -Be 720
                foreach ($row in ($rows | Where-Object EventId -eq 'SUMMARY' | Select-Object -First 5)) { $row.Data | Should -Match '^TotalMessageCount = \d+; PoisonMessageCount = \d+$' }
                $connect = @(Get-ChildItem -LiteralPath (Join-Path $script:Multi "$server\Exchange\TransportRoles\Logs\Hub\Connectivity") -File -Filter 'CONNECTLOG*.LOG' | Sort-Object Name)
                $connect.Count | Should -Be 2
                (Get-Content -LiteralPath $connect[0].FullName | Where-Object { $_ -like '#Fields:*' }).Substring(8).Trim() | Should -Be 'date-time,session,source,Destination,direction,description'
                @(Read-LogRows $connect[1].FullName | Where-Object { $_.description -like 'DnsConnectorDelivery *QueueLength=TQ=*' }).Count | Should -BeGreaterThan 0
            }
        }

        It 'writes the same lines on a server whether -Only names it or not' {
            $only = Join-Path $script:Work 'only'
            Invoke-Generator -Path $only -Server EXCH01, EXCH02, EXCH03 -Profile Decommission -MultiDevice -TokenAccounts -TransportLogs -Only EXCH01
            foreach ($file in Get-ChildItem -LiteralPath (Join-Path $only 'EXCH01') -Recurse -File) {
                $relative = $file.FullName.Substring($only.Length + 1)
                (Get-FileHash (Join-Path $script:Multi $relative)).Hash | Should -Be (Get-FileHash $file.FullName).Hash -Because $relative
            }
        }
    }
}

Describe 'Demonstration database' -Tag 'Slow' {
    It 'builds and shows one account with five devices' {
        $destination = Join-Path ([IO.Path]::GetTempPath()) ('exl-demo-' + [Guid]::NewGuid().ToString('N'))
        try {
            $end = [DateTime]::UtcNow.Date.AddHours(20)
            while ($end.DayOfWeek -ne [DayOfWeek]::Friday -or $end -gt [DateTime]::UtcNow) { $end = $end.AddDays(-1) }
            $output = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'New-DemoDatabase.ps1') -Destination $destination -End $end 2>&1
            $json = ($output | Out-String)
            $json.Substring($json.LastIndexOf('{')) | ConvertFrom-Json | ForEach-Object { $_.CollectionErrors } | Should -Be 0
            $database = Join-Path $destination 'ExchangeLogReport.sqlite'
            $database | Should -Exist
            $sqlite = Join-Path $script:Root 'lib\sqlite-tools\sqlite3.exe'
            $query = {
                param([string]$Sql)
                @(& $sqlite -readonly -separator '|' $database $Sql)
            }
            # Devices by the rule of the design: an ActiveSync device id (without case), an Outlook family at one address, a browser at one address.
            $devices = & $query "SELECT 'eas:' || lower(device_id) FROM access_client WHERE lower(user)='contoso\user00141' AND protocol='Eas' UNION SELECT 'outlook:' || client_ip FROM access_client WHERE lower(user)='contoso\user00141' AND protocol IN ('Mapi','Ews','Autodiscover','Oab') UNION SELECT 'browser:' || client_ip FROM access_client WHERE lower(user)='contoso\user00141' AND protocol='Owa'"
            $devices.Count | Should -Be 5
            @($devices | Where-Object { $_ -like 'eas:*' }).Count | Should -Be 2
            (& $query "SELECT count(*) FROM client_session WHERE lower(user)='contoso\user00141'")[0] -as [int] | Should -BeGreaterThan 20
        } finally { if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force -ErrorAction SilentlyContinue } }
    }
}
