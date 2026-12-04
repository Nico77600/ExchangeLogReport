#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The result of a message (lot P05, steps a and b): the result of each recipient and of the message, the precedence of the events, the honesty
# rules, the sentences, the sendings of one Message-ID, the report links, the system messages, the doubt marks, and the cells of the report.
#
# The fixtures are tests\fixtures\Results (documented rules, "source": "documented"): the engine reads the tracking logs of each one as the
# collector stores them (lower case recipients, the 8,000 and 2,000 character limits) and the answer is compared with its expected.json.

BeforeDiscovery {
    $script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures'
    $script:Cases = @(Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot 'Results') -Directory | Sort-Object Name |
        Where-Object { (Get-Content -LiteralPath (Join-Path $_.FullName 'expected.json') -Raw) -match '"messages"\s*:\s*\[\s*\{' } |
        ForEach-Object { @{ Id = $_.Name } })
    $script:SmtpCases = @(Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot 'Results') -Directory -Filter 'r-smtp-*' | Sort-Object Name | ForEach-Object { @{ Id = $_.Name } })
}

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures'
    $script:Cases = @(Get-ChildItem -LiteralPath (Join-Path $script:FixtureRoot 'Results') -Directory | Sort-Object Name |
        Where-Object { (Get-Content -LiteralPath (Join-Path $_.FullName 'expected.json') -Raw) -match '"messages"\s*:\s*\[\s*\{' } | ForEach-Object { @{ Id = $_.Name } })
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Internal = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:ModelType = $script:Assembly.GetType('ExchangeLogReport.ResultModel', $true)
    $script:JourneyType = $script:Assembly.GetType('ExchangeLogReport.ReportBuilder+Journey', $true)
    $script:ContextType = $script:Assembly.GetType('ExchangeLogReport.ResultContext', $true)

    function Invoke-Model([string]$Method, [object[]]$Arguments = @()) {
        $m = @($script:ModelType.GetMethods($script:Internal) | Where-Object { $_.Name -eq $Method -and $_.GetParameters().Count -eq $Arguments.Count })[0]
        if (-not $m) { throw "Method $Method of ResultModel not found." }
        try { $m.Invoke($null, $Arguments) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
    }
    function Get-ModelField([string]$Name) { $script:ModelType.GetField($Name, $script:Internal).GetValue($null) }

    function Read-Json { param([string]$Path) Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json -Depth 40 }
    function Get-Utc { param($Value) if ($Value -is [datetime]) { $Value.ToUniversalTime() } else { [datetime]::Parse([string]$Value, $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal) } }
    function Get-Ms { param($Value) [DateTimeOffset]::new((Get-Utc $Value)).ToUnixTimeMilliseconds() }

    $script:VocabularyMarks = @{ None = 0; SeveralSendings = 1; DifferentMessages = 2; NotSure = 4; ContradictoryEvents = 8; CutInStorage = 16; SmtpLinkedIgnoringCase = 32
        NonDeliveryReport = 256; DelayReport = 512; JournalReport = 1024; ApprovalRequest = 2048; HasReport = 4096 }

    # The custom-data of a tracking line as the collector stores it: "ruleId=<id>;action=<a>;mode=<m>", the rules separated by '|'.
    function ConvertTo-StoredCustomData([string]$Raw) {
        $id = $null; $action = $null; $mode = $null
        foreach ($pair in $Raw.Split('|')) {
            $kv = $pair.Split('=', 2)
            if ($kv.Count -lt 2) { continue }
            switch ($kv[0]) { 'ruleId' { $id = $kv[1] } 'action' { $action = $kv[1] } 'mode' { $mode = $kv[1] } }
        }
        if ($id) { "ruleId=$id;action=$action;mode=$mode" } else { $null }
    }
    # One tracking line as the collector stores it (lower case recipients and sender, the 8,000 and 2,000 character limits), in the order of the columns of
    # a journey: message_id, time_ms, server, event_id, source, internal_id, sender, recipients, recipient_status, recipient_count, total_bytes, subject,
    # client_ip, client_host, server_host, connector, source_context, directionality, related_recipient, reference, server_ip, network_id, custom_data.
    function ConvertTo-EventRow($Line, [string]$Server) {
        $null1 = { param($v) $t = [string]$v; if ($t.Length -eq 0) { $null } else { $t } }
        $recipients = ([string]$Line.'recipient-address').ToLowerInvariant()
        if ($recipients.Length -gt 8000) { $recipients = $recipients.Substring(0, 8000) + '...' }
        $status = [string]$Line.'recipient-status'
        if ($status.Length -gt 2000) { $status = $status.Substring(0, 2000) + '...' }
        $count = 0L; [void][long]::TryParse([string]$Line.'recipient-count', [ref]$count)
        $bytes = 0L; [void][long]::TryParse([string]$Line.'total-bytes', [ref]$bytes)
        , ([object[]]@(
            (& $null1 $Line.'message-id'), (Get-Ms $Line.'date-time'), $Server, ([string]$Line.'event-id').ToUpperInvariant(), (& $null1 $Line.source), (& $null1 $Line.'internal-message-id'),
            (& $null1 ([string]$Line.'sender-address').ToLowerInvariant()), (& $null1 $recipients), (& $null1 $status), $count, $bytes, (& $null1 $Line.'message-subject'),
            (& $null1 $Line.'client-ip'), (& $null1 $Line.'client-hostname'), (& $null1 $Line.'server-hostname'), (& $null1 $Line.'connector-id'), (& $null1 $Line.'source-context'),
            (& $null1 $Line.directionality), (& $null1 $Line.'related-recipient-address'), (& $null1 $Line.reference), (& $null1 $Line.'server-ip'),
            (& $null1 $Line.'network-message-id'), (& $null1 (ConvertTo-StoredCustomData ([string]$Line.'custom-data')))))
    }

    function Read-LogRows {
        param([string]$Path)
        $lines = [IO.File]::ReadAllLines($Path)
        $fields = ($lines | Where-Object { $_.StartsWith('#Fields:') } | Select-Object -First 1).Substring(8).Trim()
        $data = @($lines | Where-Object { $_ -and -not $_.StartsWith('#') -and $_ -ne $fields })
        if ($data.Count -eq 0) { return @() }
        @($data | ConvertFrom-Csv -Header $fields.Split(','))
    }

    # The journeys of one fixture folder: [ordered] message id -> journey (events of every server, with a Message-ID, in log order).
    function Read-Journeys([string]$Folder) {
        $journeys = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
        foreach ($serverFolder in Get-ChildItem -LiteralPath $Folder -Directory) {
            foreach ($file in Get-ChildItem -LiteralPath $serverFolder.FullName -Filter 'MSGTRK*' -File | Sort-Object Name) {
                foreach ($line in Read-LogRows $file.FullName) {
                    $row = ConvertTo-EventRow $line $serverFolder.Name
                    if ($null -eq $row[0]) { continue }
                    if (-not $journeys.Contains($row[0])) {
                        $j = [Activator]::CreateInstance($script:JourneyType)
                        $j.MessageId = $row[0]; $j.First = $row[1]
                        $journeys[$row[0]] = $j
                    }
                    $j = $journeys[$row[0]]
                    $j.Last = $row[1]
                    if (-not $j.Sender) { $j.Sender = $row[6] }
                    if (-not $j.Subject) { $j.Subject = $row[11] }
                    $j.Size = [Math]::Max($j.Size, $row[10]); $j.MaxCount = [Math]::Max($j.MaxCount, $row[9])
                    $j.Events.Add($row)
                }
            }
        }
        $journeys
    }

    function New-Context($Context, $Journeys) {
        $c = [Activator]::CreateInstance($script:ContextType)
        $rules = [ExchangeLogReport.MailFlowRules]::new().WithConfiguration([string[]]@($Context.internalDomains), [string[]]@(), [string[]]@($Context.collectedServers))
        $c.Rules = $rules
        $c.EndOfLogsMs = Get-Ms $Context.endOfLogsUtc
        $c.ExpiryMs = [long]$Context.expiryHours * 3600000L
        $edge = @($Context.edgeServers)
        if ($edge.Count) { $c.IsEdge = [Func[string, bool]]{ param($h) $edge -contains $h }.GetNewClosure() }
        $links = @{}
        foreach ($j in $Journeys.Values) { foreach ($e in $j.Events) { if ($e[19]) { $links[$e[19]] = $j.MessageId } } }
        $c.ReportedBy = [Func[string, string]]{ param($id) if ($links.ContainsKey($id)) { $links[$id] } else { $null } }.GetNewClosure()
        $c
    }

    function Invoke-Classify($Journey, $Context) { Invoke-Model 'ClassifyJourney' @($Journey, $Context) }

    function Get-MarkBits($Names) { $bits = 0; foreach ($n in @($Names)) { $bits += $script:VocabularyMarks[[string]$n] }; $bits }

    # A synthetic journey: lines as hashtables (t = seconds from 10:00:00, server, evt, source, id, net, rcpt, status, related, connector, host, ip, ctx, sender, subject, bytes, ref, custom).
    $script:Zero = [DateTimeOffset]::new(2026, 11, 19, 10, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
    function New-Journey([string]$Id, [hashtable[]]$Lines) {
        $j = [Activator]::CreateInstance($script:JourneyType)
        $j.MessageId = $Id; $j.Sender = $(if ($Lines[0].ContainsKey('sender')) { $Lines[0].sender } else { 'sender@fabrikam.example' }); $j.Subject = $(if ($Lines[0].ContainsKey('subject')) { $Lines[0].subject } else { 'Test' })
        $j.First = $script:Zero + [long]($Lines[0].t * 1000); $j.Last = $script:Zero + [long]($Lines[-1].t * 1000)
        foreach ($l in $Lines) {
            $n = { param($k, $d = $null) if ($l.ContainsKey($k)) { if ($l[$k]) { [string]$l[$k] } else { $null } } else { $d } }
            $row = [object[]]@($Id, ($script:Zero + [long]($l.t * 1000)), (& $n 'server' 'EXCH01'), $l.evt, (& $n 'source' 'SMTP'), (& $n 'id' '1001'), (& $n 'sender' 'sender@fabrikam.example'),
                (& $n 'rcpt'), (& $n 'status'), [long]$(if ($l.ContainsKey('count')) { $l['count'] } else { 1 }), [long]$(if ($l.ContainsKey('bytes')) { $l.bytes } else { 4096 }), (& $n 'subject' 'Test'),
                $null, $null, (& $n 'host'), (& $n 'connector'), (& $n 'ctx'), 'Incoming', (& $n 'related'), (& $n 'ref'), (& $n 'ip'), (& $n 'net' 'net-1'), (& $n 'custom'))
            $j.Events.Add($row)
        }
        $j
    }
    function New-Rules([string[]]$Servers = @('EXCH01'), [string[]]$Domains = @('contoso.com')) { [ExchangeLogReport.MailFlowRules]::new().WithConfiguration($Domains, [string[]]@(), $Servers) }
    function New-SynthContext([string[]]$Servers = @('EXCH01'), [long]$EndSeconds = 36000) {
        $c = [Activator]::CreateInstance($script:ContextType)
        $c.Rules = New-Rules $Servers
        $c.EndOfLogsMs = $script:Zero + $EndSeconds * 1000
        $c
    }
    function Get-Recipients($Result) { @($Result.SendingList[-1].All) }
}

Describe 'Message results: the fixtures' {
    It 'classifies <Id> as its expected.json says' -ForEach $script:Cases {
        $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$Id\expected.json")
        $journeys = Read-Journeys (Join-Path $script:FixtureRoot "Results\$Id")
        $context = New-Context $expected.context $journeys
        @($expected.messages).Count | Should -Be @($expected.messages).Count
        foreach ($m in @($expected.messages)) {
            $journeys.Contains([string]$m.messageId) | Should -BeTrue -Because "$($m.messageId) has events"
            [int]$m.rows | Should -Be 1
            $r = Invoke-Classify $journeys[[string]$m.messageId] $context
            $because = $m.messageId
            [string]$r.Family | Should -BeExactly $m.family -Because $because
            [int]$r.Family | Should -Be $m.familyValue -Because $because
            [string]$r.Code | Should -BeExactly $m.code -Because $because
            [int]$r.Code | Should -Be $m.codeValue -Because $because
            $r.Sendings | Should -Be $m.sendings -Because "$because sendings"
            # SmtpLinkedIgnoringCase is a property of the link between a session and a journey: the report builder sets it (see the report tests below).
            ([int]$r.Marks -band (-bnot 32)) | Should -Be ((Get-MarkBits $m.marks) -band (-bnot 32)) -Because "$because marks $($r.Marks)"
            $actual = @(Get-Recipients $r | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Address, [string]$_.Code, $_.MemberOf, $_.Counted })
            $wanted = @(@($m.recipients) | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.address, $_.code, $_.memberOf, $_.counted })
            if ($Id -eq 'i-cut-in-storage') {
                # The stored list is cut: the expected lists the lines that must be there, the counts come from the recipient count.
                foreach ($w in $wanted) { $actual | Should -Contain $w -Because $because }
            } else {
                $actual | Should -Be $wanted -Because "$because recipients"
            }
            $reportedBy = @(@($m.links) | Where-Object { $_.type -eq 'ReportedBy' })
            $reportOf = @(@($m.links) | Where-Object { $_.type -eq 'ReportOf' })
            if ($reportedBy.Count) { $r.ReportedBy | Should -BeExactly $reportedBy[0].messageId -Because $because } else { $r.ReportedBy | Should -BeNullOrEmpty -Because $because }
            if ($reportOf.Count) { $r.ReportOf | Should -BeExactly $reportOf[0].messageId -Because $because } else { $r.ReportOf | Should -BeNullOrEmpty -Because $because }
            $r.Headline | Should -Not -BeNullOrEmpty -Because "$because has a sentence"
        }
    }

    It 'gives the same family, code, sendings and marks when only the codes are wanted, <Id>' -ForEach $script:Cases {
        $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$Id\expected.json")
        $journeys = Read-Journeys (Join-Path $script:FixtureRoot "Results\$Id")
        $full = New-Context $expected.context $journeys
        $codes = New-Context $expected.context $journeys
        $codes.CodesOnly = $true
        foreach ($m in @($expected.messages)) {
            $a = Invoke-Classify $journeys[[string]$m.messageId] $full
            $b = Invoke-Classify $journeys[[string]$m.messageId] $codes
            [int]$b.Family | Should -Be ([int]$a.Family) -Because $m.messageId
            [int]$b.Code | Should -Be ([int]$a.Code) -Because $m.messageId
            $b.Sendings | Should -Be $a.Sendings -Because $m.messageId
            [int]$b.Marks | Should -Be ([int]$a.Marks) -Because $m.messageId
            $b.Headline | Should -BeNullOrEmpty -Because 'the sentences are not built'
        }
    }

    It 'classifies the mail refused during the SMTP conversation: <Id>' -ForEach $script:SmtpCases {
        $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$Id\expected.json")
        $s = $expected.smtpSessions
        $status = switch ([string]$s.status) { 'refused' { 'Rejected' } 'retry' { 'Deferred' } default { 'Incomplete' } }
        $r = Invoke-Model 'ClassifySmtp' @($status, [string]$s.response)
        [string]$r.Code | Should -BeExactly $s.code
        [int]$r.Code | Should -Be $s.codeValue
        [string]$r.Family | Should -BeExactly 'RefusedAtTheDoor'
        (Invoke-Model 'Label' @($r.Code)) | Should -BeExactly 'Refused (SMTP)'
        $r.Headline | Should -Not -BeNullOrEmpty
    }

    It 'never reads Delivered without a delivery event of a collected server, in any fixture' {
        $checked = 0
        foreach ($case in $script:Cases) {
            $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$($case.Id)\expected.json")
            $journeys = Read-Journeys (Join-Path $script:FixtureRoot "Results\$($case.Id)")
            $context = New-Context $expected.context $journeys
            foreach ($j in $journeys.Values) {
                $r = Invoke-Classify $j $context
                foreach ($rc in Get-Recipients $r) {
                    if ([string]$rc.Code -in 'DeliveredToMailbox', 'DuplicateIgnored') {
                        $events = @($j.Events | Where-Object { $_[3] -in 'DELIVER', 'DUPLICATEDELIVER' -and ($_[7] -split ';') -contains $rc.Address })
                        $events.Count | Should -BeGreaterThan 0 -Because "$($j.MessageId) $($rc.Address)"
                        $checked++
                    }
                }
            }
        }
        $checked | Should -BeGreaterThan 30
    }

    It 'never reads a hand-off as outside without the proof, in any fixture' {
        foreach ($case in $script:Cases) {
            $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$($case.Id)\expected.json")
            $journeys = Read-Journeys (Join-Path $script:FixtureRoot "Results\$($case.Id)")
            $context = New-Context $expected.context $journeys
            foreach ($j in $journeys.Values) {
                $r = Invoke-Classify $j $context
                foreach ($rc in Get-Recipients $r) {
                    if ([string]$rc.Code -eq 'NextHopOutside') {
                        $send = @($j.Events | Where-Object { $_[3] -eq 'SENDEXTERNAL' -and ($_[7] -split ';') -contains $rc.Address })
                        $send.Count | Should -BeGreaterThan 0
                        [string]$send[-1][8] | Should -Match '^2\d\d'
                        $rc.Detail | Should -Match 'outside the organization'
                    } elseif ([string]$rc.Code -eq 'NextHop') { $rc.Detail | Should -Not -Match 'outside the organization' }
                }
            }
        }
    }
}

Describe 'Message results: precedence' {
    BeforeAll {
        # The terminal events a recipient can have: the event, and the result it gives.
        $script:Terminals = [ordered]@{
            Delivered = @{ evt = 'DELIVER'; source = 'STOREDRIVER'; status = '250 2.0.0 Delivered'; code = 'DeliveredToMailbox' }
            NotFound = @{ evt = 'FAIL'; source = 'ROUTING'; status = '550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found'; code = 'RecipientNotFound' }
            Full = @{ evt = 'FAIL'; source = 'STOREDRIVER'; status = '552 5.2.2 STOREDRV.Deliver.Exception:QuotaExceededException; quota'; code = 'MailboxFull' }
            Suppressed = @{ evt = 'DROP'; source = 'AGENT'; status = '250 2.1.5 RESOLVER.OOF.ExtToInt; OOF message dropped'; code = 'SuppressedByDesign' }
            Deleted = @{ evt = 'DROP'; source = 'AGENT'; status = ''; code = 'DeletedByRuleOrAgent' }
            Poison = @{ evt = 'POISONMESSAGE'; source = 'ROUTING'; status = ''; code = 'Poison' }
            Rejected = @{ evt = 'MODERATORREJECT'; source = 'AGENT'; status = ''; code = 'ModeratorRejected' }
            Expired = @{ evt = 'MODERATIONEXPIRE'; source = 'AGENT'; status = ''; code = 'ModerationExpired' }
        }
    }
    It 'gives the later of two different terminal events, in both orders, and marks the message contradictory' {
        $pairs = 0
        foreach ($a in $script:Terminals.Keys) {
            foreach ($b in $script:Terminals.Keys) {
                if ($a -eq $b) { continue }
                $x = $script:Terminals[$a]; $y = $script:Terminals[$b]
                $j = New-Journey "<pair.$a.$b@x.example>" @(
                    @{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }
                    @{ t = 1; evt = $x.evt; source = $x.source; rcpt = 'bob@contoso.com'; status = $x.status }
                    @{ t = 2; evt = $y.evt; source = $y.source; rcpt = 'bob@contoso.com'; status = $y.status })
                $r = Invoke-Classify $j (New-SynthContext)
                $rc = @(Get-Recipients $r)
                $rc.Count | Should -Be 1 -Because "$a then $b"
                [string]$rc[0].Code | Should -BeExactly $y.code -Because "$a then $b"
                (([int]$r.Marks -band 8) -ne 0) | Should -BeTrue -Because "$a then $b is contradictory"
                $pairs++
            }
        }
        $pairs | Should -Be 56
    }
    It 'does not read a duplicate delivery of a delivered message as a contradiction, whatever the order' {
        foreach ($order in @(('DELIVER', 'DUPLICATEDELIVER'), ('DUPLICATEDELIVER', 'DELIVER'), ('DELIVER', 'DELIVER'))) {
            $j = New-Journey '<dup@x.example>' @(
                @{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }
                @{ t = 1; evt = $order[0]; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' }
                @{ t = 2; evt = $order[1]; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' })
            $r = Invoke-Classify $j (New-SynthContext)
            [string]$r.Family | Should -BeExactly 'Delivered'
            ([int]$r.Marks -band 8) | Should -Be 0 -Because ($order -join ' then ')
        }
    }
    It 'reads a duplicate delivery alone as DuplicateIgnored and keeps the delivery when both are there' {
        $j = New-Journey '<dup1@x.example>' @(@{ t = 0; evt = 'DUPLICATEDELIVER'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' })
        [string](Get-Recipients (Invoke-Classify $j (New-SynthContext)))[0].Code | Should -BeExactly 'DuplicateIgnored'
        $j = New-Journey '<dup2@x.example>' @(
            @{ t = 0; evt = 'DUPLICATEDELIVER'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' }
            @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' })
        [string](Get-Recipients (Invoke-Classify $j (New-SynthContext)))[0].Code | Should -BeExactly 'DeliveredToMailbox'
    }
    It 'reads the events in travel order, not in the order of the rows' {
        $rows = @(
            @{ t = 2; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' }
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }
            @{ t = 1; evt = 'DEFER'; rcpt = 'bob@contoso.com'; status = '451 4.4.0 retry' })
        $r = Invoke-Classify (New-Journey '<order@x.example>' $rows) (New-SynthContext)
        [string]$r.Code | Should -BeExactly 'DeliveredToMailbox'
    }
    It 'does not make a deferral that ended a result and keeps the delay in the sentence' {
        $j = New-Journey '<delay@x.example>' @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }
            @{ t = 300; evt = 'DEFER'; rcpt = 'bob@contoso.com'; status = '451 4.4.0 retry' }
            @{ t = 1200; evt = 'DEFER'; rcpt = 'bob@contoso.com'; status = '451 4.4.0 retry' }
            @{ t = 2100; evt = 'DEFER'; rcpt = 'bob@contoso.com'; status = '451 4.4.0 retry' }
            @{ t = 2400; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' })
        $r = Invoke-Classify $j (New-SynthContext)
        [string]$r.Family | Should -BeExactly 'Delivered'
        $r.Headline | Should -BeExactly 'Delivered after a delay of 40 min (3 retries).'
    }
    It 'follows a hand-off to a collected server: its own last event decides, with or without events there' {
        $send = @{ t = 1; evt = 'SEND'; rcpt = 'bob@contoso.com'; connector = 'Intra-Organization SMTP Send Connector'; host = 'exch02.contoso.com'; ip = '10.0.0.2'; status = '250 2.6.0 Queued' }
        $rcv = @{ t = 1; server = 'EXCH02'; evt = 'RECEIVE'; id = '2002'; rcpt = 'bob@contoso.com'; host = 'exch02.contoso.com' }
        $dlv = @{ t = 2; server = 'EXCH02'; evt = 'DELIVER'; id = '2002'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' }
        $first = @{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }
        $ctx = New-SynthContext @('EXCH01', 'EXCH02')
        [string](Invoke-Classify (New-Journey '<hop1@x.example>' @($first, $send, $rcv, $dlv)) $ctx).Code | Should -BeExactly 'DeliveredToMailbox'
        [string](Invoke-Classify (New-Journey '<hop2@x.example>' @($first, $send)) $ctx).Code | Should -BeExactly 'CollectedServerNoEvent'
        $failed = @{ t = 2; server = 'EXCH02'; evt = 'FAIL'; id = '2002'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '552 5.2.2 QuotaExceededException' }
        [string](Invoke-Classify (New-Journey '<hop3@x.example>' @($first, $send, $rcv, $failed)) $ctx).Code | Should -BeExactly 'MailboxFull'
    }
    It 'reads a pending message as no later event once it is older than the expiry time' {
        $lines = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }, @{ t = 600; evt = 'DEFER'; rcpt = 'bob@contoso.com'; status = '451 4.4.0 retry' })
        $young = New-SynthContext @('EXCH01') 3600
        [string](Invoke-Classify (New-Journey '<young@x.example>' $lines) $young).Code | Should -BeExactly 'DelayedInQueue'
        $old = New-SynthContext @('EXCH01') (3 * 86400)
        [string](Invoke-Classify (New-Journey '<old@x.example>' $lines) $old).Code | Should -BeExactly 'ReceivedNoLaterEvent'
        $none = New-SynthContext @('EXCH01') 3600; $none.ExpiryMs = 1800000
        [string](Invoke-Classify (New-Journey '<short@x.example>' $lines) $none).Code | Should -BeExactly 'ReceivedNoLaterEvent'
    }
    It 'shows an event it does not know, counts it, and keeps the result' {
        $j = New-Journey '<unknown@x.example>' @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'bob@contoso.com' }
            @{ t = 1; evt = 'FUTUREEVENT'; source = 'AGENT'; rcpt = 'bob@contoso.com' }
            @{ t = 1.5; evt = 'FUTUREEVENT'; source = 'AGENT'; rcpt = 'bob@contoso.com' }
            @{ t = 2; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'bob@contoso.com'; status = '250 2.0.0 Delivered' })
        $r = Invoke-Classify $j (New-SynthContext)
        [string]$r.Code | Should -BeExactly 'DeliveredToMailbox'
        $r.UnknownEvents['FUTUREEVENT'] | Should -Be 2
        $only = New-Journey '<unknown2@x.example>' @(@{ t = 0; evt = 'FUTUREEVENT'; source = 'AGENT'; rcpt = 'bob@contoso.com' })
        (Invoke-Classify $only (New-SynthContext)).UnknownEvents.Count | Should -Be 1
    }
}

Describe 'Message results: hand-offs and Discover' {
    It 'names the next hop in the detail line, and says it is outside the organization only with the proof' {
        $ctx = New-SynthContext
        $send = { param($evt, $reply, $rcpt) New-Journey "<hop.$evt.$($rcpt -replace '\W', '')@x.example>" @(
            @{ t = 0; evt = 'RECEIVE'; source = 'STOREDRIVER'; rcpt = $rcpt }
            @{ t = 1; evt = $evt; rcpt = $rcpt; connector = 'Outbound to Internet'; host = 'mx1.fabrikam.example'; ip = '198.51.100.10'; status = $reply }) }
        $proof = Invoke-Classify (& $send 'SENDEXTERNAL' '250 2.6.0 Queued' 'partner@fabrikam.example') $ctx
        [string]$proof.Code | Should -BeExactly 'NextHopOutside'
        (Get-Recipients $proof)[0].Detail | Should -Be 'Sent to mx1.fabrikam.example through the connector "Outbound to Internet", outside the organization. mx1.fabrikam.example accepted it. What happens next is not in your logs.'
        [string]$proof.Pill | Should -BeExactly 'Sent to next hop'
        $plain = Invoke-Classify (& $send 'SEND' '250 2.6.0 Queued' 'partner@fabrikam.example') $ctx
        [string]$plain.Code | Should -BeExactly 'NextHop'
        (Get-Recipients $plain)[0].Detail | Should -Be 'Sent to mx1.fabrikam.example through the connector "Outbound to Internet". Its logs are not collected: the end of the route is not visible. The domain of the recipient is not one of yours.'
        [string](Invoke-Classify (& $send 'SENDEXTERNAL' '421 4.4.1 not accepted' 'partner@fabrikam.example') $ctx).Code | Should -BeExactly 'NextHop'
        [string](Invoke-Classify (& $send 'SENDEXTERNAL' '250 2.6.0 Queued' 'bob@contoso.com') $ctx).Code | Should -BeExactly 'NextHop'
    }
    It 'reads Sent to Edge only for a host Discover knows as an Edge server, never from the name or the connector' {
        $j = { param($host_) New-Journey "<edge.$($host_ -replace '\W', '')@x.example>" @(
            @{ t = 0; evt = 'RECEIVE'; source = 'STOREDRIVER'; rcpt = 'partner@fabrikam.example' }
            @{ t = 1; evt = 'SEND'; rcpt = 'partner@fabrikam.example'; connector = 'EdgeSync - Default-First-Site-Name to Internet'; host = $host_; ip = '10.20.1.5'; status = '250 2.6.0 Queued' }) }
        $unknown = New-SynthContext
        [string](Invoke-Classify (& $j 'edge01.contoso.com') $unknown).Code | Should -BeExactly 'NextHop'
        $known = New-SynthContext
        $known.IsEdge = [Func[string, bool]]{ param($h) $h -eq 'edge01.contoso.com' }
        $r = Invoke-Classify (& $j 'edge01.contoso.com') $known
        [string]$r.Code | Should -BeExactly 'NextHopEdge'
        [string]$r.Pill | Should -BeExactly 'Sent to Edge'
        [string]$r.Family | Should -BeExactly 'SentToNextHop'
        (Get-Recipients $r)[0].Detail | Should -Be 'Sent to edge01.contoso.com, an Edge server of your organization. Its logs are not in this report.'
        [string](Invoke-Classify (& $j 'edge-relay.northwind.example') $known).Code | Should -BeExactly 'NextHop'
        $withReport = New-SynthContext
        $withReport.IsEdge = $known.IsEdge
        $withReport.EdgeReportExists = [Func[string, bool]]{ param($h) $true }
        (Get-Recipients (Invoke-Classify (& $j 'edge01.contoso.com') $withReport))[0].Detail | Should -Match 'The report made on the Edge shows what happened next\.$'
    }
    It 'keeps Sent to next hop for a host that was an Edge only in an older snapshot, and says so' {
        $ctx = New-SynthContext
        $ctx.EdgeAsOf = [Func[string, long]]{ param($h) if ($h -eq 'edge01.contoso.com') { [DateTimeOffset]::new(2026, 10, 1, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds() } else { 0 } }
        $j = New-Journey '<oldedge@x.example>' @(
            @{ t = 0; evt = 'RECEIVE'; source = 'STOREDRIVER'; rcpt = 'partner@fabrikam.example' }
            @{ t = 1; evt = 'SEND'; rcpt = 'partner@fabrikam.example'; connector = 'EdgeSync - Default-First-Site-Name to Internet'; host = 'edge01.contoso.com'; ip = '10.20.1.5'; status = '250 2.6.0 Queued' })
        $r = Invoke-Classify $j $ctx
        [string]$r.Code | Should -BeExactly 'NextHop'
        (Get-Recipients $r)[0].Detail | Should -Match 'Edge server as known on 2026-10-01: run Discover again\.$'
    }
    It 'lets a collected Edge continue the chronology: its own last event decides' {
        $ctx = New-SynthContext @('EXCH01', 'EDGE01')
        $ctx.IsEdge = [Func[string, bool]]{ param($h) $h -like 'edge01*' }
        $lines = @(
            @{ t = 0; evt = 'RECEIVE'; source = 'STOREDRIVER'; rcpt = 'partner@fabrikam.example' }
            @{ t = 1; evt = 'SEND'; rcpt = 'partner@fabrikam.example'; connector = 'EdgeSync - Default-First-Site-Name to Internet'; host = 'edge01.contoso.com'; ip = '10.20.1.5'; status = '250 2.6.0 Queued' }
            @{ t = 1; server = 'EDGE01'; evt = 'RECEIVE'; id = '5001'; rcpt = 'partner@fabrikam.example'; host = 'edge01.contoso.com' }
            @{ t = 2; server = 'EDGE01'; evt = 'SENDEXTERNAL'; id = '5001'; rcpt = 'partner@fabrikam.example'; connector = 'Outbound to Internet'; host = 'mx1.fabrikam.example'; ip = '198.51.100.10'; status = '250 2.6.0 Queued' })
        $r = Invoke-Classify (New-Journey '<edgecollected@x.example>' $lines) $ctx
        [string]$r.Code | Should -BeExactly 'NextHopOutside'
        (Get-Recipients $r)[0].Where | Should -Be 'mx1.fabrikam.example'
    }
    It 'reads the hybrid connector as Exchange Online, under the same pill' {
        $j = New-Journey '<hybrid@x.example>' @(
            @{ t = 0; evt = 'RECEIVE'; source = 'STOREDRIVER'; rcpt = 'carol@contoso.com' }
            @{ t = 1; evt = 'SEND'; rcpt = 'carol@contoso.com'; connector = 'Outbound to Office 365 - a2c0ea0d-0d6c'; host = 'contoso-com.mail.protection.outlook.com'; ip = '203.0.113.60'; status = '250 2.6.0 Queued' })
        $r = Invoke-Classify $j (New-SynthContext)
        [string]$r.Code | Should -BeExactly 'NextHopExchangeOnline'
        [string]$r.Pill | Should -BeExactly 'Sent to next hop'
        (Get-Recipients $r)[0].Detail | Should -Match '^Sent to Exchange Online through the connector'
    }
    It 'names a transport rule by its identifier, or by its name when Discover knows it, and quotes the text of the rule' {
        $lines = @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'alice@contoso.com' }
            @{ t = 0.1; evt = 'AGENTINFO'; source = 'AGENT'; rcpt = 'alice@contoso.com'; custom = 'ruleId=4faae377-6649-1c30-b880-ab56bcb15b2b;action=RejectMessage;mode=Enforce' }
            @{ t = 0.2; evt = 'FAIL'; source = 'AGENT'; rcpt = 'alice@contoso.com'; status = '550 5.7.1 TRANSPORT.RULES.RejectMessage; the message was rejected by organization policy' })
        $r = Invoke-Classify (New-Journey '<rule@x.example>' $lines) (New-SynthContext)
        [string]$r.Code | Should -BeExactly 'RejectedByTransportRule'
        (Get-Recipients $r)[0].Detail | Should -Be 'Rejected by a transport rule (identifier 4faae377-6649-1c30-b880-ab56bcb15b2b). Reason given by the rule: "the message was rejected by organization policy".'
        (Get-Recipients $r)[0].Reason | Should -Be 'the message was rejected by organization policy'
        # a rule in audit mode did not act: the identifier is not claimed
        $audit = $lines.Clone(); $audit[1] = @{ t = 0.1; evt = 'AGENTINFO'; source = 'AGENT'; rcpt = 'alice@contoso.com'; custom = 'ruleId=4faae377-6649-1c30-b880-ab56bcb15b2b;action=RejectMessage;mode=Audit' }
        (Get-Recipients (Invoke-Classify (New-Journey '<audit@x.example>' $audit) (New-SynthContext)))[0].Detail | Should -Be 'Rejected by a transport rule. Reason given by the rule: "the message was rejected by organization policy".'
    }
    It 'reads the rules of a stored custom_data, several separated by a bar, and names the one that rejected' {
        $parse = { param($text) @(Invoke-Model 'ParseRules' @($text, [long]0)) }
        $rules = & $parse 'ruleId=AAA11111-0000-0000-0000-000000000001;action=AppendDisclaimer;mode=Enforce|ruleId=bbb22222-0000-0000-0000-000000000002;action=RejectMessage;mode=Enforce'
        $rules.Count | Should -Be 2
        $rules[0].Id | Should -Be 'aaa11111-0000-0000-0000-000000000001'
        $rules[1].Action | Should -Be 'RejectMessage'
        @(& $parse 'ruleId=x;mode=Test').Count | Should -Be 1
        @(& $parse 'nonsense;;=|=').Count | Should -Be 0
        $lines = @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'alice@contoso.com' }
            @{ t = 0.1; evt = 'AGENTINFO'; source = 'AGENT'; rcpt = 'alice@contoso.com'; custom = 'ruleId=bbb22222-0000-0000-0000-000000000002;action=RejectMessage;mode=Enforce|ruleId=ccc33333-0000-0000-0000-000000000003;action=AppendDisclaimer;mode=Enforce' }
            @{ t = 0.2; evt = 'FAIL'; source = 'AGENT'; rcpt = 'alice@contoso.com'; status = '550 5.7.1 TRANSPORT.RULES.RejectMessage; no' })
        (Get-Recipients (Invoke-Classify (New-Journey '<rules@x.example>' $lines) (New-SynthContext)))[0].Detail | Should -Match 'identifier bbb22222-0000-0000-0000-000000000002'
    }
    It 'quotes the answer of the destination server and the host that gave it' {
        $j = New-Journey '<remote@x.example>' @(
            @{ t = 0; evt = 'RECEIVE'; source = 'STOREDRIVER'; rcpt = 'partner@fabrikam.example' }
            @{ t = 2; evt = 'FAIL'; rcpt = 'partner@fabrikam.example'; connector = 'Outbound to Internet'; host = 'mx1.fabrikam.example'; ip = '198.51.100.10'; status = '550 5.4.1 Recipient address rejected: Access denied' })
        $r = Invoke-Classify $j (New-SynthContext)
        [string]$r.Code | Should -BeExactly 'RejectedByDestination'
        (Get-Recipients $r)[0].Detail | Should -Be 'Rejected by the destination server mx1.fabrikam.example. Its answer: "Recipient address rejected: Access denied".'
    }
}

Describe 'Message results: the sentences' {
    BeforeAll {
        # Recipients with a given result, one RECEIVE for all and one event each.
        function New-Group([string]$Prefix, [int]$N, [hashtable]$Event) {
            1..$N | ForEach-Object { $a = "$Prefix$_@contoso.com"; @(@{ t = 0; evt = 'RECEIVE'; rcpt = $a }, ($Event + @{ rcpt = $a })) }
        }
        $script:Dlv = @{ t = 5; evt = 'DELIVER'; source = 'STOREDRIVER'; status = '250 2.0.0 Delivered' }
        $script:Full = @{ t = 5; evt = 'FAIL'; source = 'STOREDRIVER'; status = '552 5.2.2 QuotaExceededException; quota' }
        $script:Missing = @{ t = 5; evt = 'FAIL'; source = 'ROUTING'; status = '550 5.1.10 RESOLVER.ADR.RecipientNotFound; not found' }
        $script:Rule = @{ t = 5; evt = 'FAIL'; source = 'AGENT'; status = '550 5.7.1 TRANSPORT.RULES.RejectMessage; policy' }
        $script:Hand = @{ t = 5; evt = 'SEND'; connector = 'Outbound to Internet'; host = 'relay.northwind.example'; ip = '203.0.113.40'; status = '250 2.6.0 Queued' }
        function Get-Headline([hashtable[]]$Lines, $Context = (New-SynthContext)) { (Invoke-Classify (New-Journey '<h@x.example>' $Lines) $Context).Headline }
    }
    It 'says one result for all the recipients' {
        Get-Headline @(New-Group 'a' 3 $script:Dlv | ForEach-Object { $_ }) | Should -BeExactly 'Delivered to 3 mailboxes.'
        Get-Headline @(New-Group 'a' 1 $script:Dlv | ForEach-Object { $_ }) | Should -BeExactly 'Delivered to 1 mailbox.'
        Get-Headline @(New-Group 'a' 2 $script:Full | ForEach-Object { $_ }) | Should -BeExactly 'Not delivered to 2 recipients: mailboxes full.'
    }
    It 'says the worst part first, then the rest, for a mixed message' {
        $lines = @(@(New-Group 'd' 32 $script:Dlv | ForEach-Object { $_ }) + @(New-Group 'r' 1 $script:Rule | ForEach-Object { $_ }) + @(New-Group 'h' 1 $script:Hand | ForEach-Object { $_ }))
        Get-Headline $lines | Should -BeExactly 'Not delivered to 1 of 34: rejected by a transport rule. 32 delivered, 1 sent to next hop.'
        $lines = @(@(New-Group 'd' 31 $script:Dlv | ForEach-Object { $_ }) + @(New-Group 'f' 2 $script:Full | ForEach-Object { $_ }) + @(New-Group 'n' 1 $script:Missing | ForEach-Object { $_ }))
        Get-Headline $lines | Should -BeExactly 'Not delivered to 3 of 34: 2 mailboxes full, 1 recipient not found. 31 delivered.'
    }
    It 'says a pending message is pending at the end of the logs, with the server' {
        $lines = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'p@partner.example' }, @{ t = 300; server = 'EXCH02'; evt = 'DEFER'; rcpt = 'p@partner.example'; status = '451 4.4.0 retry' })
        Get-Headline $lines (New-SynthContext @('EXCH01', 'EXCH02') 3600) | Should -BeExactly 'Pending for 1 of 1: still in a queue on EXCH02 at the end of the logs.'
        $detail = (Get-Recipients (Invoke-Classify (New-Journey '<p@x.example>' $lines) (New-SynthContext @('EXCH01', 'EXCH02') 3600)))[0].Detail
        $detail | Should -Match '^Delayed: still in a queue on EXCH02 at the end of the logs \(2026-11-19 11:00\)\. Last try 2026-11-19 10:05\. Reason: retry\.$'
    }
    It 'draws a distribution list as one line with the roll-up of its members' {
        $expand = @{ t = 1; evt = 'EXPAND'; source = 'ROUTING'; rcpt = (1..31 | ForEach-Object { "m$_@contoso.com" }) -join ';'; related = 'all@contoso.com'; count = 31; status = '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' }
        $drop = @{ t = 1; evt = 'DROP'; source = 'ROUTING'; rcpt = 'all@contoso.com'; status = '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' }
        $allOk = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'all@contoso.com' }, $expand, $drop) + @(1..31 | ForEach-Object { @{ t = 5; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = "m$_@contoso.com"; status = '250 2.0.0 Delivered' } })
        $r = Invoke-Classify (New-Journey '<list@x.example>' $allOk) (New-SynthContext)
        $list = @(Get-Recipients $r | Where-Object { $_.Address -eq 'all@contoso.com' })[0]
        [string]$list.Code | Should -BeExactly 'ListExpanded'
        $list.Counted | Should -BeFalse
        $list.Detail | Should -BeExactly 'Delivered to its 31 members.'
        $r.Headline | Should -BeExactly 'Delivered to 31 mailboxes.'
        @(Get-Recipients $r | Where-Object { $_.MemberOf -eq 'all@contoso.com' }).Count | Should -Be 31
        $some = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'all@contoso.com' }, $expand, $drop) + @(1..29 | ForEach-Object { @{ t = 5; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = "m$_@contoso.com"; status = '250 2.0.0 Delivered' } }) +
            @(30..31 | ForEach-Object { @{ t = 5; evt = 'FAIL'; source = 'STOREDRIVER'; rcpt = "m$_@contoso.com"; status = '552 5.2.2 QuotaExceededException; quota' } })
        $r = Invoke-Classify (New-Journey '<list2@x.example>' $some) (New-SynthContext)
        @(Get-Recipients $r | Where-Object { $_.Address -eq 'all@contoso.com' })[0].Detail | Should -BeExactly 'Delivered to 29 of 31 members: 2 mailboxes full.'
        $r.Headline | Should -BeExactly 'Not delivered to 2 of 31: mailboxes full. 29 delivered.'
    }
    It 'adds the number of sendings to the sentence' {
        $lines = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com'; net = 'n1' }, @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = '250 2.0.0 Delivered'; net = 'n1' },
            @{ t = 100; evt = 'RECEIVE'; rcpt = 'a@contoso.com'; net = 'n2' }, @{ t = 101; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = '250 2.0.0 Delivered'; net = 'n2' })
        Get-Headline $lines | Should -BeExactly 'Delivered to 1 mailbox. Sent 2 times with this identifier: the latest sending is shown.'
    }
    It 'quotes the folder when a rule of the mailbox moved the item' {
        $moved = @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = 'DefaultFolderType:JunkEmail' }
        $r = Invoke-Classify (New-Journey '<folder@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, $moved)) (New-SynthContext)
        (Get-Recipients $r)[0].Detail | Should -BeExactly 'Delivered to the mailbox, in the folder "Junk Email".'
        $inbox = @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = '250 2.0.0 Delivered' }
        $r = Invoke-Classify (New-Journey '<folder2@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, $inbox)) (New-SynthContext)
        (Get-Recipients $r)[0].Detail | Should -BeExactly 'Delivered to the mailbox.'
    }
    It 'keeps hostile text as text and the sentences bounded' {
        $hostile = '550 5.7.1 TRANSPORT.RULES.RejectMessage; <script>alert(1)</script> ' + ('x' * 5000)
        $r = Invoke-Classify (New-Journey '<hostile@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, @{ t = 1; evt = 'FAIL'; source = 'AGENT'; rcpt = 'a@contoso.com'; status = $hostile })) (New-SynthContext)
        $detail = (Get-Recipients $r)[0].Detail
        $detail | Should -Match '<script>alert\(1\)</script>'
        $detail.Length | Should -BeLessThan 450
        $r.Headline.Length | Should -BeLessThan 450
    }
}

Describe 'Message results: sendings, marks and links' {
    It 'separates the sendings of one Message-ID by the network identifier and shows the latest one' {
        $lines = foreach ($i in 1..3) {
            $net = "net-$i"; $t = $i * 3600
            @{ t = $t; evt = 'RECEIVE'; rcpt = "u$i@contoso.com"; net = $net; id = "$i"; subject = "Subject $i" }
            @{ t = $t + 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = "u$i@contoso.com"; net = $net; id = "$i"; status = '250 2.0.0 Delivered'; subject = "Subject $i" }
        }
        $r = Invoke-Classify (New-Journey '<reuse@x.example>' @($lines)) (New-SynthContext)
        $r.Sendings | Should -Be 3
        $r.SendingList.Count | Should -Be 3
        @($r.SendingList | ForEach-Object { $_.Recipients[0].Address }) | Should -Be @('u1@contoso.com', 'u2@contoso.com', 'u3@contoso.com')
        (Get-Recipients $r)[0].Address | Should -Be 'u3@contoso.com'
        ([int]$r.Marks -band 3) | Should -Be 3
    }
    It 'does not mark different messages when the sendings only repeat one message' {
        $lines = foreach ($i in 1..2) { @{ t = $i * 3600; evt = 'RECEIVE'; rcpt = 'u@contoso.com'; net = "net-$i" }; @{ t = $i * 3600 + 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'u@contoso.com'; net = "net-$i"; status = '250 2.0.0 Delivered' } }
        $r = Invoke-Classify (New-Journey '<again@x.example>' @($lines)) (New-SynthContext)
        $r.Sendings | Should -Be 2
        ([int]$r.Marks -band 3) | Should -Be 1
        $other = foreach ($i in 1..2) { @{ t = $i * 3600; evt = 'RECEIVE'; rcpt = 'u@contoso.com'; net = "net-$i"; sender = "s$i@fabrikam.example" }; @{ t = $i * 3600 + 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'u@contoso.com'; net = "net-$i"; status = '250 2.0.0 Delivered'; sender = "s$i@fabrikam.example" } }
        ([int](Invoke-Classify (New-Journey '<senders@x.example>' @($other)) (New-SynthContext)).Marks -band 2) | Should -Be 2
        $sizes = foreach ($i in 1..2) { @{ t = $i * 3600; evt = 'RECEIVE'; rcpt = 'u@contoso.com'; net = "net-$i"; bytes = $(if ($i -eq 1) { 500 } else { 90000 }) } }
        ([int](Invoke-Classify (New-Journey '<sizes@x.example>' @($sizes)) (New-SynthContext)).Marks -band 2) | Should -Be 2
    }
    It 'keeps one sending for the copies Exchange makes, the hops, and a resubmission with the same network identifier' {
        $lines = @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com;b@contoso.com'; id = '11'; count = 2 }
            @{ t = 0; evt = 'TRANSFER'; source = 'ROUTING'; rcpt = 'a@contoso.com'; id = '12' }
            @{ t = 0; evt = 'TRANSFER'; source = 'ROUTING'; rcpt = 'b@contoso.com'; id = '13' }
            @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; id = '12'; status = '250 2.0.0 Delivered' }
            @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'b@contoso.com'; id = '13'; status = '250 2.0.0 Delivered' }
            @{ t = 1800; evt = 'RESUBMIT'; source = 'AGENT'; rcpt = 'a@contoso.com'; id = '17' }
            @{ t = 1801; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; id = '17'; status = '250 2.0.0 Delivered' })
        $r = Invoke-Classify (New-Journey '<copies@x.example>' $lines) (New-SynthContext)
        $r.Sendings | Should -Be 1
        [int]$r.Marks | Should -Be 0
    }
    It 'separates the sendings without network identifiers only when every recipient had its end, and doubts otherwise' {
        $a = @{ evt = 'RECEIVE'; rcpt = 'a@contoso.com'; net = ''; source = 'SMTP' }
        $d = @{ evt = 'DELIVER'; rcpt = 'a@contoso.com'; net = ''; source = 'STOREDRIVER'; status = '250 2.0.0 Delivered' }
        $closed = @(($a + @{ t = 0; id = '1' }), ($d + @{ t = 1; id = '1' }), ($a + @{ t = 600; id = '2' }), ($d + @{ t = 601; id = '2' }))
        $r = Invoke-Classify (New-Journey '<closed@x.example>' $closed) (New-SynthContext)
        $r.Sendings | Should -Be 2
        ([int]$r.Marks -band 4) | Should -Be 0
        $overlap = @(($a + @{ t = 0; id = '1' }), ($a + @{ t = 3; id = '2' }), ($d + @{ t = 4; id = '1' }), ($d + @{ t = 5; id = '2' }))
        $r = Invoke-Classify (New-Journey '<overlap@x.example>' $overlap) (New-SynthContext)
        $r.Sendings | Should -Be 1
        ([int]$r.Marks -band 4) | Should -Be 4
    }
    It 'does not read the hop of a collected server as a new entry' {
        $lines = @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com'; net = ''; id = '1' }
            @{ t = 1; evt = 'SEND'; rcpt = 'a@contoso.com'; net = ''; id = '1'; connector = 'Intra-Organization SMTP Send Connector'; host = 'exch02.contoso.com'; ip = '10.0.0.2'; status = '250 2.6.0 Queued' }
            @{ t = 1; server = 'EXCH02'; evt = 'RECEIVE'; rcpt = 'a@contoso.com'; net = ''; id = '2' }
            @{ t = 2; server = 'EXCH02'; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; net = ''; id = '2'; status = '250 2.0.0 Delivered' })
        $r = Invoke-Classify (New-Journey '<nohop@x.example>' $lines) (New-SynthContext @('EXCH01', 'EXCH02'))
        $r.Sendings | Should -Be 1
        [int]$r.Marks | Should -Be 0
    }
    It 'keeps only the latest sendings with their recipient results, and still counts them all' {
        $lines = foreach ($i in 1..30) { @{ t = $i * 600; evt = 'RECEIVE'; rcpt = 'u@contoso.com'; net = "net-$i" }; @{ t = $i * 600 + 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'u@contoso.com'; net = "net-$i"; status = '250 2.0.0 Delivered' } }
        $r = Invoke-Classify (New-Journey '<many@x.example>' @($lines)) (New-SynthContext @('EXCH01') 40000)
        $r.Sendings | Should -Be 30
        $r.SendingList.Count | Should -Be 20
        $r.SendingsNotListed | Should -Be 10
        $r.SendingList[0].Number | Should -Be 11
    }
    It 'marks the contradictory events and the stored text cut at its limit, and counts from the recipient count' {
        $members = (1..400 | ForEach-Object { 'member{0:0000}@contoso.com' -f $_ }) -join ';'; $members = $members.Substring(0, 8000) + '...'
        $lines = @(
            @{ t = 0; evt = 'RECEIVE'; rcpt = 'big@contoso.com' }
            @{ t = 1; evt = 'EXPAND'; source = 'ROUTING'; rcpt = $members; related = 'big@contoso.com'; count = 400; status = '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' }
            @{ t = 1; evt = 'DROP'; source = 'ROUTING'; rcpt = 'big@contoso.com'; status = '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' }
            @{ t = 2; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = $members; count = 400; status = '250 2.0.0 Delivered' })
        $r = Invoke-Classify (New-Journey '<cut@x.example>' $lines) (New-SynthContext)
        ([int]$r.Marks -band 16) | Should -Be 16
        $r.Headline | Should -BeExactly 'Delivered to 400 mailboxes.'
    }
    It 'types a non-delivery report, a delay report, a journal report and an approval request, and links reports to their originals' {
        $report = { param($id, $subject, $sender, $ref) New-Journey $id @(
            @{ t = 0; source = 'ROUTING'; evt = 'RECEIVE'; rcpt = 'alice@contoso.com'; sender = $sender; subject = $subject; ref = $ref; id = '9'; net = 'r1' }
            @{ t = 1; source = 'STOREDRIVER'; evt = 'DELIVER'; rcpt = 'alice@contoso.com'; sender = $sender; subject = $subject; id = '9'; net = 'r1'; status = '250 2.0.0 Delivered' }) }
        $ctx = New-SynthContext
        $ndr = Invoke-Classify (& $report '<ndr@exch01.contoso.com>' 'Undeliverable: Hello' 'postmaster@contoso.com' '<orig@x.example>') $ctx
        ([int]$ndr.Marks -band 256) | Should -Be 256
        $ndr.ReportOf | Should -BeExactly '<orig@x.example>'
        $delay = Invoke-Classify (& $report '<dly@exch01.contoso.com>' 'Delayed: Hello' 'postmaster@contoso.com' '<orig@x.example>') $ctx
        ([int]$delay.Marks -band 512) | Should -Be 512
        $ordinary = Invoke-Classify (& $report '<reply@x.example>' 'Re: Hello' 'alice@contoso.com' '<orig@x.example>') $ctx
        ([int]$ordinary.Marks -band (256 + 512)) | Should -Be 0
        $ordinary.ReportOf | Should -BeNullOrEmpty
        $journal = New-Journey '<j@exch01.contoso.com>' @(@{ t = 0; source = 'ROUTING'; evt = 'RECEIVE'; rcpt = 'archive@contoso.com'; ctx = 'Journaling Agent' }, @{ t = 1; source = 'STOREDRIVER'; evt = 'DELIVER'; rcpt = 'archive@contoso.com'; status = '250 2.0.0 Delivered' })
        ([int](Invoke-Classify $journal $ctx).Marks -band 1024) | Should -Be 1024
        $approval = New-Journey '<a@exch01.contoso.com>' @(@{ t = 0; source = 'AGENT'; evt = 'RECEIVE'; rcpt = 'moderator@contoso.com'; ctx = 'Approval Agent' }, @{ t = 1; source = 'STOREDRIVER'; evt = 'DELIVER'; rcpt = 'moderator@contoso.com'; status = '250 2.0.0 Delivered' })
        ([int](Invoke-Classify $approval $ctx).Marks -band 2048) | Should -Be 2048
        # a message the journaling agent only touched is not a journal report
        $touched = New-Journey '<t@x.example>' @(@{ t = 0; source = 'SMTP'; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, @{ t = 1; source = 'AGENT'; evt = 'AGENTINFO'; rcpt = 'a@contoso.com'; ctx = 'Journaling Agent' }, @{ t = 2; source = 'STOREDRIVER'; evt = 'DELIVER'; rcpt = 'a@contoso.com'; status = '250 2.0.0 Delivered' })
        ([int](Invoke-Classify $touched $ctx).Marks -band 1024) | Should -Be 0
        # the original: a report was sent to the sender
        $original = New-Journey '<orig@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'nobody@contoso.com' }, @{ t = 1; source = 'ROUTING'; evt = 'FAIL'; rcpt = 'nobody@contoso.com'; status = '550 5.1.10 RESOLVER.ADR.RecipientNotFound; x' }, @{ t = 1; source = 'DSN'; evt = 'DSN'; rcpt = 'alice@contoso.com'; status = '250 2.1.5 Delivery report generated' })
        $withLink = New-SynthContext; $withLink.ReportedBy = [Func[string, string]]{ param($id) '<ndr@exch01.contoso.com>' }
        $o = Invoke-Classify $original $withLink
        ([int]$o.Marks -band 4096) | Should -Be 4096
        $o.ReportedBy | Should -BeExactly '<ndr@exch01.contoso.com>'
        [string]$o.Code | Should -BeExactly 'RecipientNotFound'
        $alone = Invoke-Classify $original $ctx
        ([int]$alone.Marks -band 4096) | Should -Be 4096
        $alone.ReportedBy | Should -BeNullOrEmpty
        @(Get-Recipients $alone | ForEach-Object { $_.Address }) | Should -Be @('nobody@contoso.com')
    }
    It 'reads the events without a Message-ID that were attached to the journey by their internal number' {
        $j = New-Journey '<attached@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' })
        $extra = New-Journey '<ignored@x.example>' @(@{ t = 300; evt = 'DEFER'; rcpt = 'a@contoso.com'; status = '451 4.4.0 retry' })
        $j.Attached.Add($extra.Events[0])
        $r = Invoke-Classify $j (New-SynthContext @('EXCH01') 3600)
        [string]$r.Code | Should -BeExactly 'DelayedInQueue'
        [string](Invoke-Classify (New-Journey '<alone@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' })) (New-SynthContext @('EXCH01') 3600)).Code | Should -BeExactly 'ReceivedNoLaterEvent'
    }
    It 'gives the recipient results of the latest sending as JSON, keys left out when they have no value' {
        $lines = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'all@contoso.com;b@contoso.com' }, @{ t = 1; evt = 'FAIL'; source = 'STOREDRIVER'; rcpt = 'b@contoso.com'; status = '552 5.2.2 QuotaExceededException; quota' })
        $r = Invoke-Classify (New-Journey '<json@x.example>' $lines) (New-SynthContext)
        $json = Invoke-Model 'RecipientJson' @($r, [Func[long, object]]{ param($ms) [long]($ms / 1000) }) | ConvertFrom-Json
        @($json).Count | Should -Be 2
        $b = @($json | Where-Object { $_.address -eq 'b@contoso.com' })[0]
        $b.code | Should -Be 503
        $b.PSObject.Properties.Name | Should -Not -Contain 'pill'
        $b.PSObject.Properties.Name | Should -Not -Contain 'detail'
        $b.when | Should -Be (($script:Zero + 1000) / 1000)
        $b.PSObject.Properties.Name | Should -Not -Contain 'memberOf'
    }
    It 'reads Message-IDs as exact text: two identifiers that differ by case are two journeys' {
        $a = Invoke-Classify (New-Journey '<CaseTest.1@x.example>' @(@{ t = 0; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = '250 2.0.0 Delivered' })) (New-SynthContext)
        $b = Invoke-Classify (New-Journey '<casetest.1@x.example>' @(@{ t = 0; evt = 'FAIL'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = '552 5.2.2 QuotaExceededException' })) (New-SynthContext)
        [string]$a.Code | Should -BeExactly 'DeliveredToMailbox'
        [string]$b.Code | Should -BeExactly 'MailboxFull'
    }
}

Describe 'Message results: the vocabulary and the words' {
    It 'keeps the family table of the stored results: every status of the earlier rules has the family schema 14 stores' {
        $store = $script:Assembly.GetTypes() | Where-Object { $_.GetMethod('LegacyResultFamily', $script:Internal) } | Select-Object -First 1
        $legacy = $store.GetMethod('LegacyResultFamily', $script:Internal)
        $statuses = 'Delivered', 'Delivered and sent to external', 'Delivered and handed off', 'Sent to external', 'Handed off outside collection', 'Sent (SMTP)', 'In transit', 'Accepted (SMTP)',
            'Deferred', 'Failed', 'Partially failed', 'Poison', 'Dropped', 'Partially dropped', 'Suppressed (by design)', 'Deferred (SMTP)', 'Rejected (SMTP)', 'Not completed (SMTP)'
        foreach ($status in $statuses) {
            [int](Invoke-Model 'FamilyOfLegacyStatus' @($status)) | Should -Be ([int]$legacy.Invoke($null, @($status))) -Because $status
            [int](Invoke-Model 'FamilyOfLegacyStatus' @($status.ToUpperInvariant())) | Should -Be ([int]$legacy.Invoke($null, @($status))) -Because "$status in capitals"
        }
        [int](Invoke-Model 'FamilyOfLegacyStatus' @('Something else')) | Should -Be 0
        [int]$legacy.Invoke($null, @('Something else')) | Should -Be 0
    }
    It 'answers the call of the contract (journey, summary, rules, directory, end of the logs, expiry) like the call with a context' {
        $lines = @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, @{ t = 600; evt = 'DEFER'; rcpt = 'a@contoso.com'; status = '451 4.4.0 retry' })
        $j = New-Journey '<contract@x.example>' $lines
        $end = [long]($script:Zero + 3600000)
        $a = Invoke-Model 'Classify' @($j, $null, (New-Rules), $null, $end, [long]172800000)
        $b = Invoke-Classify $j (New-SynthContext @('EXCH01') 3600)
        [string]$a.Code | Should -BeExactly 'DelayedInQueue'
        [string]$a.Code | Should -BeExactly ([string]$b.Code)
        $a.Headline | Should -BeExactly $b.Headline
        $old = [long]($script:Zero + 4 * 86400000)
        [string](Invoke-Model 'Classify' @($j, $null, (New-Rules), $null, $old, [long]172800000)).Code | Should -BeExactly 'ReceivedNoLaterEvent'
    }
    It 'gives every code its pill, and a pill for no code that speaks of the outside' {
        $expected = @{ DeliveredToMailbox = 'Delivered'; DuplicateIgnored = 'Delivered'; NextHop = 'Sent to next hop'; NextHopOutside = 'Sent to next hop'; NextHopExchangeOnline = 'Sent to next hop'
            NextHopEdge = 'Sent to Edge'; CollectedServerNoEvent = 'No later event'; ReceivedNoLaterEvent = 'No later event'; DelayedInQueue = 'Pending'; AwaitingModeration = 'Pending'; InProgress = 'Pending'
            RejectedByTransportRule = 'Not delivered'; RejectedByDestination = 'Not delivered'; RecipientNotFound = 'Not delivered'; MailboxFull = 'Not delivered'; NotAllowed = 'Not delivered'
            Expired = 'Not delivered'; ModeratorRejected = 'Not delivered'; ModerationExpired = 'Not delivered'; DeletedByRuleOrAgent = 'Not delivered'; Poison = 'Not delivered'; CouldNotBeDelivered = 'Not delivered'
            SuppressedByDesign = 'Not sent, by design'; SmtpRejected = 'Refused (SMTP)'; SmtpRetryAsked = 'Refused (SMTP)'; SmtpNotCompleted = 'Refused (SMTP)'
            ListExpanded = ''; AddressResolved = ''; Redirected = ''; Unknown = 'Unknown' }
        foreach ($name in [Enum]::GetNames([ExchangeLogReport.ResultCode])) {
            (Invoke-Model 'Label' @([ExchangeLogReport.ResultCode]::$name)) | Should -BeExactly $expected[$name] -Because $name
        }
        $families = @{ Delivered = 'Delivered'; SentToNextHop = 'Sent to next hop'; EndNotVisible = 'No later event'; Pending = 'Pending'; NotDelivered = 'Not delivered'; NotSentByDesign = 'Not sent, by design'; RefusedAtTheDoor = 'Refused (SMTP)'; None = ''; NotARecipient = '' }
        foreach ($name in $families.Keys) { (Invoke-Model 'FamilyLabel' @([ExchangeLogReport.ResultFamily]::$name)) | Should -BeExactly $families[$name] -Because $name }
    }
    It 'has the same sentences in the engine and in Report.reasons.json, and no draft flag' {
        $json = Get-Content -LiteralPath (Join-Path $script:Root 'templates\Report.reasons.json') -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable -Depth 30
        $json.version | Should -Be 1
        $json.ContainsKey('draft') | Should -BeFalse
        foreach ($key in 'codes', 'results', 'events') { $json.ContainsKey($key) | Should -BeTrue -Because $key }
        $texts = Get-ModelField 'Texts'
        foreach ($kv in $texts.GetEnumerator()) { $json.results.details["$([int]$kv.Key)"] | Should -BeExactly $kv.Value -Because "code $([int]$kv.Key)" }
        $json.results.details.Count | Should -Be $texts.Count
        foreach ($code in [Enum]::GetValues([ExchangeLogReport.ResultCode])) { $json.results.pills["$([int]$code)"] | Should -BeExactly (Invoke-Model 'Label' @($code)) -Because "pill of $([int]$code)" }
        foreach ($kv in (Get-ModelField 'MarkTexts').GetEnumerator()) { $json.results.marks[[string]$kv.Key] | Should -BeExactly $kv.Value -Because $kv.Key }
        foreach ($kv in (Get-ModelField 'Reasons').GetEnumerator()) { @($json.results.reasons["$([int]$kv.Key)"]) | Should -Be @($kv.Value) -Because "reason $([int]$kv.Key)" }
        foreach ($f in [Enum]::GetValues([ExchangeLogReport.ResultFamily])) { $json.results.families["$([int]$f)"] | Should -BeExactly (Invoke-Model 'FamilyLabel' @($f)) }
        # the wording the owner approved, on the points that were decided
        $json.results.pills['200'] | Should -BeExactly 'Sent to next hop'
        $json.results.pills['210'] | Should -BeExactly 'Sent to Edge'
        $json.results.pills['300'] | Should -BeExactly 'No later event'
        $json.results.pills['700'] | Should -BeExactly 'Refused (SMTP)'
        $json.results.details['210'] | Should -Match 'Its logs are not in this report\.\[ \{edgeReport\}\]$'
        $json.results.additions.edgeReport | Should -Be 'The report made on the Edge shows what happened next.'
    }
    It 'holds no event name in the sentences of the chronology, but the unknown event' {
        $json = Get-Content -LiteralPath (Join-Path $script:Root 'templates\Report.reasons.json') -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable -Depth 30
        $names = 'RECEIVE', 'SUBMIT', 'DELIVER', 'EXPAND', 'DROP', 'FAIL', 'DEFER', 'SEND', 'RESOLVE', 'REDIRECT', 'TRANSFER', 'AGENTINFO', 'DSN', 'STOREDRIVER'
        foreach ($key in $json.events.Keys) {
            if ($key -eq 'UnknownEvent') { continue }
            foreach ($text in $json.events[$key]['text'], $json.events[$key]['sub']) { foreach ($n in $names) { [string]$text | Should -Not -CMatch "\b$n\b" -Because "$key holds $n" } }
        }
        $json.events.UnknownEvent.text | Should -Match '\{event\}'
    }
    It 'fills a template: values replaced, a bracket left out when a value inside it is empty' {
        $v = [Collections.Generic.Dictionary[string, string]]::new()
        $v['host'] = 'mx1'; $v['connector'] = ''
        (Invoke-Model 'Fill' @('Sent to {host}[ through "{connector}"].', $v)) | Should -BeExactly 'Sent to mx1.'
        $v['connector'] = 'Out'
        (Invoke-Model 'Fill' @('Sent to {host}[ through "{connector}"].', $v)) | Should -BeExactly 'Sent to mx1 through "Out".'
    }
    It 'reads the same under a culture with a dotted and a dotless I and with another decimal separator' {
        $thread = [Threading.Thread]::CurrentThread
        $saved = $thread.CurrentCulture
        $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
        try {
            $r = Invoke-Classify (New-Journey '<tr@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, @{ t = 1; evt = 'DELIVER'; source = 'STOREDRIVER'; rcpt = 'a@contoso.com'; status = '250 2.0.0 Delivered' })) (New-SynthContext)
            [string]$r.Code | Should -BeExactly 'DeliveredToMailbox'
            $r.Headline | Should -BeExactly 'Delivered to 1 mailbox.'
            [int](Invoke-Model 'FamilyOfLegacyStatus' @('In transit')) | Should -Be 3
        } finally { $thread.CurrentCulture = $saved }
        $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
        try {
            $r = Invoke-Classify (New-Journey '<fr@x.example>' @(@{ t = 0; evt = 'RECEIVE'; rcpt = 'a@contoso.com' }, @{ t = 90; evt = 'DEFER'; rcpt = 'a@contoso.com'; status = '451 4.4.0 retry' })) (New-SynthContext @('EXCH01') 3600)
            (Get-Recipients $r)[0].Detail | Should -Match '^Delayed: still in a queue on EXCH01 at the end of the logs \(2026-11-19 11:00\)\. Last try 2026-11-19 10:01\. Reason: retry\.$'
        } finally { $thread.CurrentCulture = $saved }
    }
}

Describe 'Message results: the report' {
    BeforeAll {
        # One lab per fixture: the logs of the fixture are collected as they are, then a Detailed report is built from the database.
        function New-ResultLab([string]$Id) {
            $expected = Read-Json (Join-Path $script:FixtureRoot "Results\$Id\expected.json")
            $dir = Join-Path $TestDrive "lab-$Id"
            $entries = foreach ($s in @($expected.context.collectedServers)) {
                $exchange = Join-Path $dir "logs-src\$s\Exchange"
                $logs = Join-Path $exchange 'TransportRoles\Logs'
                [void][IO.Directory]::CreateDirectory((Join-Path $logs 'MessageTracking'))
                $source = Join-Path $script:FixtureRoot "Results\$Id\$s"
                if (Test-Path -LiteralPath $source) {
                    foreach ($f in Get-ChildItem -LiteralPath $source -Filter 'MSGTRK*' -File) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $logs "MessageTracking\$($f.Name)") }
                    $smtp = Join-Path $source 'FrontEnd\ProtocolLog\SmtpReceive'
                    if (Test-Path -LiteralPath $smtp) {
                        $target = Join-Path $logs 'FrontEnd\ProtocolLog\SmtpReceive'
                        [void][IO.Directory]::CreateDirectory($target)
                        foreach ($f in Get-ChildItem -LiteralPath $smtp -File) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $target $f.Name) }
                    }
                }
                "@{ Name = '$s'; ExchangePath = '$exchange'; IisLogPath = '$dir\logs-src\$s\inetpub' }"
            }
            $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
            $block = "Servers = @(`r`n        " + ($entries -join "`r`n        ") + "`r`n    )"
            $text = [regex]::Replace($text, "(?ms)^    Servers = @\(.*?^    \)", $block.Replace('$', '$$'))
            $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'").Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0')
            $domains = (@($expected.context.internalDomains) | ForEach-Object { "'$_'" }) -join ', '
            $text = $text.Replace('InternalDomains        = @()', "InternalDomains        = @($domains)")
            [void][IO.Directory]::CreateDirectory($dir)
            $path = Join-Path $dir 'test.config.psd1'
            [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($true))
            $settings = Import-ExlConfiguration -Path $path -Root $script:Root
            $store = Open-ExlStore -Settings $settings
            try {
                $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
                $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r -Servers @($s.Servers) 6>$null } $settings $store $run
                $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
            } finally { $store.Dispose() }
            $period = [pscustomobject]@{ StartMs = (Get-Ms '2026-11-16T00:00:00Z'); EndMs = (Get-Ms '2026-11-20T00:00:00Z') }
            $store = Open-ExlStore -Settings $settings -ReadOnly
            try { $report = New-ExlReport -Store $store -Settings $settings -Period $period -ReportType Detailed } finally { $store.Dispose() }
            $rows = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
            foreach ($m in Import-Csv (Join-Path $report.Folder 'ExchangeLogs-Messages.csv') -Delimiter ';') { $rows[$m.'Message ID'] = $m }
            [pscustomobject]@{ Rows = $rows; Folder = $report.Folder; Expected = $expected; Settings = $settings; Report = $report }
        }
    }

    It 'keeps the columns of the earlier report in place and appends the result after them' {
        $lab = New-ResultLab 'r-delivered-mailbox'
        $first = (Get-Content -LiteralPath (Join-Path $lab.Folder 'ExchangeLogs-Messages.csv') -TotalCount 1).TrimStart([char]0xFEFF)
        $columns = $first.Split(';')
        $columns[0..14] | Should -Be @('First event', 'Last event', 'Duration', 'Status', 'Sender', 'Recipients', 'Recipient count', 'Delivered', 'Failed', 'Subject', 'Size (KB)', 'Direction', 'Servers', 'Events', 'SMTP sessions')
        $columns | Should -Contain 'Message ID'
        $columns | Should -Contain 'Route'
        @($columns | Select-Object -Last 9) | Should -Be @('Result', 'Family', 'Result code', 'Sendings', 'Marks', 'Status (3.1)', 'Report of', 'Reported by', 'Deferrals')
        $r = $lab.Rows['<r-delivered-mailbox.1@mail.fabrikam.example>']
        $r.Status | Should -Be 'Delivered'
        $r.Family | Should -Be 'Delivered'
        $r.'Result code' | Should -Be '100'
        $r.Result | Should -Be 'Delivered to 1 mailbox.'
        $r.Sendings | Should -Be '1'
        $r.'Status (3.1)' | Should -Be 'Delivered'
        $r.Recipients | Should -Be 'alice@contoso.com'
        $r.Deferrals | Should -Be '0'
    }
    It 'counts the deferrals of a message in the last column: its DEFER events, as the stored count does' -ForEach @(
        @{ Id = 'p-deferral-ended'; Count = 3 }, @{ Id = 'r-delayed-in-queue'; Count = 4 }, @{ Id = 'r-expired'; Count = 3 },
        @{ Id = 's-submit-delayed'; Count = 0 }, @{ Id = 'i-no-message-id'; Count = 0 }
    ) {
        $lab = New-ResultLab $Id
        $first = (Get-Content -LiteralPath (Join-Path $lab.Folder 'ExchangeLogs-Messages.csv') -TotalCount 1).TrimStart([char]0xFEFF)
        $first.Split(';')[-1] | Should -Be 'Deferrals'
        $r = $lab.Rows["<$Id.1@mail.fabrikam.example>"]
        $r.Deferrals | Should -Be ([string]$Count) -Because 'a submission that is delayed and a deferral that carries no Message-ID are not counted'
        $store = Open-ExlStore -Settings $lab.Settings -ReadOnly
        try { $store.Scalar("SELECT defers FROM message_rollup WHERE identity='<$Id.1@mail.fabrikam.example>'", $null) | Should -Be $Count } finally { $store.Dispose() }
    }
    It 'shows the final result as the status, the earlier status beside it, and the recipient with its pill' {
        $lab = New-ResultLab 'r-next-hop-outside'
        $outside = $lab.Rows['<r-next-hop-outside.1@mail.fabrikam.example>']
        $outside.Status | Should -Be 'Sent to next hop'
        $outside.'Result code' | Should -Be '201'
        $outside.'Status (3.1)' | Should -Be 'Sent to external'
        $outside.Recipients | Should -Be 'partner@fabrikam.example (Sent to next hop)'
        $outside.Result | Should -Be 'Sent to next hop for 1 recipient.'
        foreach ($n in 2, 3) {
            $r = $lab.Rows["<r-next-hop-outside.$n@mail.fabrikam.example>"]
            $r.Status | Should -Be 'Sent to next hop'
            $r.'Result code' | Should -Be '200'
            $r.'Status (3.1)' | Should -Be 'Handed off outside collection'
        }
    }
    It 'never reads Sent to Edge without a Discover snapshot' {
        $lab = New-ResultLab 'r-next-hop-edge'
        foreach ($n in 1, 2) { $lab.Rows["<r-next-hop-edge.$n@mail.fabrikam.example>"].'Result code' | Should -Be '200' }
    }
    It 'shows one row per Message-ID with its sendings and the marks of the doubt' {
        $lab = New-ResultLab 'i-reused-message-id'
        $lab.Rows.Count | Should -Be 1
        $r = $lab.Rows['<app-heartbeat@contoso.com>']
        $r.Sendings | Should -Be '3'
        $r.Marks | Should -Be 'SeveralSendings, DifferentMessages'
        $r.Result | Should -Be 'Delivered to 1 mailbox. Sent 3 times with this identifier: the latest sending is shown.'
        $r.Recipients | Should -Be 'carol@contoso.com'
    }
    It 'marks the contradictory events of a recipient' {
        $lab = New-ResultLab 't-precedence-pairs'
        $lab.Rows.Count | Should -Be 20
        foreach ($r in $lab.Rows.Values) { $r.Marks | Should -Be 'ContradictoryEvents' }
        $lab.Rows['<t-precedence-pairs.1@mail.fabrikam.example>'].Status | Should -Be 'Not delivered'
        $lab.Rows['<t-precedence-pairs.5@mail.fabrikam.example>'].Status | Should -Be 'Delivered'
    }
    It 'draws a list as an expanded address after the recipients, with the roll-up in the sentence' {
        $lab = New-ResultLab 'r-list-expanded'
        $r = $lab.Rows['<r-list-expanded.1@mail.fabrikam.example>']
        $r.Recipients | Should -Be 'alice@contoso.com; bob@contoso.com; carol@contoso.com; all-staff@contoso.com (Expanded)'
        $r.Result | Should -Be 'Delivered to 3 mailboxes.'
    }
    It 'links a report and its original both ways, whichever is read first' {
        $lab = New-ResultLab 'i-non-delivery-report'
        $original = $lab.Rows['<i-non-delivery-report.1@mail.fabrikam.example>']
        $report = $lab.Rows['<ndr.i-non-delivery-report.1@exch01.contoso.com>']
        $original.'Reported by' | Should -Be '<ndr.i-non-delivery-report.1@exch01.contoso.com>'
        $original.Marks | Should -Be 'HasReport'
        $original.Status | Should -Be 'Not delivered'
        $report.'Report of' | Should -Be '<i-non-delivery-report.1@mail.fabrikam.example>'
        $report.Marks | Should -Be 'NonDeliveryReport'
        # The chronology data of the original, written after its report was known, names the report it received; the data of the report names its original.
        $source = (Get-ChildItem -LiteralPath $lab.Folder -Recurse -File | Where-Object Extension -In '.html', '.js' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        $page = @(foreach ($chunk in [regex]::Matches($source, '__exl\.push\("[cd]","[^"]+",\d+,\d+,"([^"]+)"\);')) {
            $reader = [IO.StreamReader]::new([IO.Compression.GZipStream]::new([IO.MemoryStream]::new([Convert]::FromBase64String($chunk.Groups[1].Value)), [IO.Compression.CompressionMode]::Decompress))
            try { $reader.ReadToEnd() } finally { $reader.Dispose() }
        }) -join "`n"
        # The data of the chronology names the report (rb) or the original (ro) as an index into its table of strings; the page words the banners.
        $page | Should -Match '\Wrb\W{1,6}\d+'
        $page | Should -Match '\Wro\W{1,6}\d+'
        $lab = New-ResultLab 'i-delay-report'
        $original = $lab.Rows['<i-delay-report.1@mail.fabrikam.example>']
        $original.'Reported by' | Should -Be '<dly.i-delay-report.1@exch01.contoso.com>'
        $original.Status | Should -Be 'Pending'
        $lab.Rows['<dly.i-delay-report.1@exch01.contoso.com>'].Marks | Should -Be 'DelayReport'
    }
    It 'types the journal report and the approval request' {
        $lab = New-ResultLab 'i-journal-and-approval'
        $lab.Rows['<journal.i-journal-and-approval.1@exch01.contoso.com>'].Marks | Should -Be 'JournalReport'
        $lab.Rows['<approval.i-journal-and-approval.1@exch01.contoso.com>'].Marks | Should -Be 'ApprovalRequest'
    }
    It 'links an SMTP session by the exact text of the Message-ID first, and by letter case only when one message can own it' {
        $lab = New-ResultLab 'i-case-only-differs'
        $lab.Rows.Count | Should -Be 3
        $lab.Rows['<CaseTest.1@mail.fabrikam.example>'].'SMTP sessions' | Should -Be '1'
        $lab.Rows['<CaseTest.1@mail.fabrikam.example>'].Marks | Should -Be ''
        $lab.Rows['<casetest.1@mail.fabrikam.example>'].'SMTP sessions' | Should -Be '0'
        $lab.Rows['<Ownable.1@mail.fabrikam.example>'].'SMTP sessions' | Should -Be '1'
        $lab.Rows['<Ownable.1@mail.fabrikam.example>'].Marks | Should -Be 'SmtpLinkedIgnoringCase'
    }
    It 'gives the mail refused during the SMTP conversation a result of its own' {
        foreach ($case in @(@('r-smtp-rejected', '700', 'Rejected (SMTP)'), @('r-smtp-retry-asked', '701', 'Deferred (SMTP)'), @('r-smtp-not-completed', '702', 'Not completed (SMTP)'))) {
            $lab = New-ResultLab $case[0]
            $lab.Rows.Count | Should -BeGreaterThan 0
            $r = @($lab.Rows.Values)[0]
            $r.Status | Should -Be 'Refused (SMTP)'
            $r.Family | Should -Be 'Refused (SMTP)'
            $r.'Result code' | Should -Be $case[1]
            $r.'Status (3.1)' | Should -Be $case[2]
        }
    }
    It 'counts an event the model does not know in the notes of the report and keeps the result' {
        $lab = New-ResultLab 's-unknown-event'
        $lab.Rows['<s-unknown-event.1@mail.fabrikam.example>'].Status | Should -Be 'Delivered'
        (@($lab.Report.Notes) -join ' ') | Should -Match 'events this report does not know: FUTUREEVENT \(1\)'
        (@((New-ResultLab 'r-delivered-mailbox').Report.Notes) -join ' ') | Should -Not -Match 'does not know'
    }
    It 'tells a pending message against the last line read of its server' {
        $lab = New-ResultLab 'r-delayed-in-queue'
        $r = $lab.Rows['<r-delayed-in-queue.1@mail.fabrikam.example>']
        $r.Status | Should -Be 'Pending'
        $r.Result | Should -Be 'Pending for 1 of 1: still in a queue on EXCH01 at the end of the logs.'
        $lab = New-ResultLab 'r-in-progress'
        $lab.Rows['<r-in-progress.1@mail.fabrikam.example>'].'Result code' | Should -Be '402'
    }
}
