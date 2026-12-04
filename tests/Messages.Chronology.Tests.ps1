#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The chronology of a message: one block per server in travel order, one plain sentence per step, from the tracking fixtures of tests\fixtures\Results.
# The route builder is driven through reflection (the builder is internal): a journey is made from the rows of a fixture log exactly as the report reads
# them from the database, and the engine writes the compact data of the events. The page composes the sentences when a message is opened: the data is
# composed in the test browser (a hidden headless Edge, tests\support\Cdp.ps1) with the module of the package, and the composed chronology is read back.
# The cases that depend on the answers of the result model (sendings, marks, reports) pass a result made here. Tagged Browser: skipped where Edge is
# not installed.

BeforeDiscovery {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    $script:NoEdge = -not (Get-ExlEdgePath)
    $script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures\Results'
    $script:SetIds = @(Get-ChildItem -LiteralPath $script:FixtureRoot -Directory | Sort-Object Name | ForEach-Object { @{ Id = $_.Name } })
}

AfterAll {
    if ($script:Edge) { Stop-ExlEdge $script:Edge }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'support\Cdp.ps1')
    . (Join-Path $PSScriptRoot 'support\ChronologyBrowser.ps1')
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-chronology-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:Edge = $null
    if (Get-ExlEdgePath) {
        [void][IO.Directory]::CreateDirectory($script:Work)
        $script:Edge = Start-ExlEdge -WorkFolder $script:Work
        Start-ExlChronologyPage -Root $script:Root -Work $script:Work
        [IO.File]::WriteAllText((Join-Path $script:Work 'cases.js'), 'window.__cases = [];', [Text.UTF8Encoding]::new($false))
        Open-ExlPage -Session $script:Edge -Url ([Uri]::new((Join-Path $script:Work 'compose.html')).AbsoluteUri)
        [void](Wait-ExlJs -Session $script:Edge -Expression 'window.__composeWith && document.readyState === "complete"')
    }
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $script:FixtureRoot = Join-Path $PSScriptRoot 'fixtures\Results'
    $script:SetIds = @(Get-ChildItem -LiteralPath $script:FixtureRoot -Directory | Sort-Object Name | ForEach-Object { @{ Id = $_.Name } })
    $script:ReasonsPath = Join-Path $script:Root 'templates\Report.reasons.json'
    $nested = [Reflection.BindingFlags]'NonPublic,Public'
    $script:Types = [pscustomobject]@{
        Route     = [ExchangeLogReport.ReportBuilder].GetNestedType('RouteBuilder', $nested)
        Journey   = [ExchangeLogReport.ReportBuilder].GetNestedType('Journey', $nested)
        Settings  = [ExchangeLogReport.ReportBuilder].GetNestedType('ChronologySettings', $nested)
        Result   = $script:Assembly.GetType('ExchangeLogReport.MessageResult', $true)
        Sending   = $script:Assembly.GetType('ExchangeLogReport.Sending', $true)
        Recipient = $script:Assembly.GetType('ExchangeLogReport.RecipientResult', $true)
    }
    $script:Fields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data,transport-traffic-type,log-id,schema-version'.Split(',')
    # Shadow-redundancy events are removed at collection and never reach the report.
    $script:Removed = 'HARECEIVE', 'HADISCARD', 'HAREDIRECT', 'HAREDIRECTFAIL'

    function Get-Text { param($Value) if ([string]::IsNullOrEmpty($Value)) { $null } else { [string]$Value } }

    # The custom data of an agent event as the collector stores it: ruleId=<id>;action=<a>;mode=<m>, the rules separated by '|' (null: no rule).
    function Get-RuleData { param($Value) [ExchangeLogReport.Collector].GetMethod('RuleDataOf', [Reflection.BindingFlags]'NonPublic,Static').Invoke($null, @([string]$Value)) }

    # One tracking event as the report reads it: the 23 columns of the message_event query (network_id at 21, custom_data at 22).
    function New-EventRow {
        param([string]$MessageId = '<m@x.example>', [datetime]$Time = [datetime]'2026-11-19T10:00:00Z', [string]$Server = 'EXCH01', [string]$Event = 'RECEIVE', [string]$Source = 'SMTP',
            [string]$InternalId = '1001', [string]$Sender = 'partner@fabrikam.example', [string]$Recipients = 'bob@contoso.com', [string]$Status = $null, [long]$Count = 1,
            [string]$Subject = 'Fixture message', [string]$ClientHost = $null, [string]$ServerHost = 'exch01.contoso.com', [string]$Connector = $null,
            [string]$Context = $null, [string]$Related = $null, [string]$CustomData = $null, [string]$ServerIp = $null)
        $row = [object[]]::new(23)
        $row[0] = $MessageId; $row[1] = [DateTimeOffset]::new($Time.ToUniversalTime()).ToUnixTimeMilliseconds(); $row[2] = $Server; $row[3] = $Event; $row[4] = $Source
        $row[5] = Get-Text $InternalId; $row[6] = Get-Text $Sender; $row[7] = Get-Text $Recipients; $row[8] = Get-Text $Status; $row[9] = [long]$Count; $row[10] = [long]4096
        $row[11] = Get-Text $Subject; $row[12] = $null; $row[13] = Get-Text $ClientHost; $row[14] = Get-Text $ServerHost; $row[15] = Get-Text $Connector; $row[16] = Get-Text $Context
        $row[17] = 'Incoming'; $row[18] = Get-Text $Related; $row[19] = $null; $row[20] = Get-Text $ServerIp; $row[22] = Get-RuleData $CustomData
        , $row
    }

    function Read-SetEvents {
        param([string]$Folder, [switch]$IncludeWithoutId)
        $all = [Collections.Generic.List[object]]::new()
        foreach ($server in Get-ChildItem -LiteralPath $Folder -Directory) {
            foreach ($f in Get-ChildItem -LiteralPath $server.FullName -Filter 'MSGTRK*.LOG' -File) {
                $lines = [IO.File]::ReadAllLines($f.FullName) | Where-Object { $_ -and -not $_.StartsWith('#') }
                $n = 0
                foreach ($r in @($lines | ConvertFrom-Csv -Header $script:Fields)) {
                    $n++
                    if ($r.'event-id' -in $script:Removed) { continue }
                    $ms = [DateTimeOffset]::Parse($r.'date-time', $script:Inv, [Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeMilliseconds()
                    $row = [object[]]::new(23)
                    $row[0] = Get-Text $r.'message-id'; $row[1] = [long]$ms; $row[2] = $server.Name; $row[3] = Get-Text $r.'event-id'; $row[4] = Get-Text $r.source
                    $row[5] = Get-Text $r.'internal-message-id'; $row[6] = Get-Text $r.'sender-address'; $row[7] = Get-Text $r.'recipient-address'; $row[8] = Get-Text $r.'recipient-status'
                    $row[9] = [long]($r.'recipient-count' -as [long]); $row[10] = [long]($r.'total-bytes' -as [long]); $row[11] = Get-Text $r.'message-subject'
                    $row[12] = Get-Text $r.'client-ip'; $row[13] = Get-Text $r.'client-hostname'; $row[14] = Get-Text $r.'server-hostname'; $row[15] = Get-Text $r.'connector-id'
                    $row[16] = Get-Text $r.'source-context'; $row[17] = Get-Text $r.directionality; $row[18] = Get-Text $r.'related-recipient-address'; $row[19] = Get-Text $r.reference
                    $row[20] = Get-Text $r.'server-ip'; $row[22] = Get-RuleData $r.'custom-data'
                    $all.Add([pscustomobject]@{ Row = $row; Key = "$($server.Name)|$($f.Name)|$('{0:D6}' -f $n)" })
                }
            }
        }
        $all
    }

    function New-Journey {
        param([object[]]$Events)
        $j = [Activator]::CreateInstance($script:Types.Journey)
        $ordered = @($Events | Sort-Object { $_.Row[1] }, { $_.Key })
        $j.MessageId = $ordered[0].Row[0]; $j.First = $ordered[0].Row[1]; $j.Last = $ordered[-1].Row[1]
        foreach ($e in $ordered) {
            if (-not $j.Sender) { $j.Sender = $e.Row[6] }
            if (-not $j.Subject) { $j.Subject = $e.Row[11] }
            if (-not $j.Direction) { $j.Direction = $e.Row[17] }
            $j.Size = [Math]::Max($j.Size, [long]$e.Row[10]); $j.MaxCount = [Math]::Max($j.MaxCount, [long]$e.Row[9])
            $j.Events.Add([object[]]$e.Row)
        }
        $j
    }

    function New-JourneyOf { param([object[]]$Rows) New-Journey @($Rows | ForEach-Object -Begin { $k = 0 } -Process { $k++; [pscustomobject]@{ Row = $_; Key = '{0:D6}' -f $k } }) }

    # The SMTP conversation that carried a message: the row of the smtp_transaction query (25 values).
    function New-SessionRow {
        param([string]$SessionId, [string]$MessageId, $FirstReceive, [string]$Server)
        $row = [object[]]::new(25)
        $row[0] = $MessageId; $row[1] = [long]($FirstReceive[1] - 100); $row[2] = [long]($FirstReceive[1] + 300); $row[3] = $Server; $row[4] = 'Receive'; $row[5] = 'FrontEnd'
        $row[6] = "$Server\Default $Server"; $row[7] = '198.51.100.10:50000'; $row[8] = '10.20.0.11:25'; $row[9] = 'mx1.fabrikam.example'; $row[10] = 'TLS 1.2'
        $row[12] = 'partner@fabrikam.example'; $row[13] = [long]1; $row[14] = 'Accepted'
        $row[15] = "250 2.6.0 $MessageId [InternalId=$($FirstReceive[5]), Hostname=exch01.contoso.com] Queued mail for delivery"
        $row[17] = $SessionId; $row[23] = $FirstReceive[5]; $row[24] = $FirstReceive[7]
        , $row
    }

    function New-Settings {
        param([string[]]$InternalDomains = @('contoso.com'), [string[]]$Servers = @('EXCH01'), [string[]]$Edge = @(), [switch]$NoRules, [string]$ReasonsJson = $null, [string]$Rule = $null)
        $s = [Activator]::CreateInstance($script:Types.Settings)
        # The sentences are the page's: the reasons the chronology is composed with travel with the settings of the test.
        Add-Member -InputObject $s -NotePropertyName ReasonsJson -NotePropertyValue $ReasonsJson
        if (-not $NoRules) { $s.Rules = ([ExchangeLogReport.MailFlowRules]::new()).WithConfiguration([string[]]$InternalDomains, [string[]]@(), [string[]]$Servers) }
        if ($Edge.Count) { $edgeList = [string[]]$Edge; $s.IsEdge = [Func[string, bool]]({ param($h) $edgeList -contains $h }.GetNewClosure()) }
        if ($Rule) { $ruleName = $Rule; $s.RuleName = [Func[string, string]]({ param($g) $ruleName }.GetNewClosure()) }
        $s
    }

    # Builds the route and the chronology of one journey. The local clock gives UTC seconds, the wall clock hh:mm:ss.
    function Invoke-Build {
        param($Journey, [string[]]$Collected = @('EXCH01'), $Settings, $Result = $null, $Sessions = @(), [switch]$OldOverload)
        $set = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($c in $Collected) { [void]$set.Add($c) }
        $list = [Collections.Generic.List[object[]]]::new()
        foreach ($s in @($Sessions)) { if ($s) { $list.Add([object[]]$s) } }
        $localFn = [Func[long, object]]({ param($ms) [long][Math]::Floor($ms / 1000) })
        $clockFn = [Func[long, string]]({ param($ms) [TimeSpan]::FromSeconds(([long][Math]::Floor($ms / 1000)) % 86400).ToString('hh\:mm\:ss') })
        $all = $script:Types.Route.GetMethods($script:Flags) | Where-Object { $_.Name -eq 'Build' }
        if ($OldOverload) {
            $method = $all | Where-Object { $_.GetParameters().Count -eq 5 }
            try { $route = $method.Invoke($null, [object[]]@($Journey, $list, $set, $localFn, $clockFn)) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
            return [pscustomobject]@{ Route = $route; Json = $null; Chronology = $null }
        }
        $method = $all | Where-Object { $_.GetParameters().Count -eq 8 }
        $arguments = [object[]]@($Journey, $list, $set, $localFn, $clockFn, $Settings, $Result, $null)
        try { $route = $method.Invoke($null, $arguments) } catch [Reflection.TargetInvocationException] { throw $_.Exception.InnerException }
        $data = $arguments[7]
        $composed = $null
        if ($data) {
            $reasons = if ($Settings -and $Settings.PSObject.Properties['ReasonsJson'] -and $Settings.ReasonsJson) { $Settings.ReasonsJson } else { $null }
            $composed = Invoke-ExlCompose -Session $script:Edge -Data $data -Collected $Collected -Reasons $reasons
        }
        [pscustomobject]@{ Route = $route; Json = $data; Composed = $composed; Chronology = $(if ($composed) { $composed | ConvertFrom-Json -Depth 40 } else { $null }) }
    }

    function New-Result {
        param([string]$Family = 'None', [string]$Code = 'Unknown', [string[]]$Marks = @(), [int]$Sendings = 1, [string]$ReportOf = $null, [string]$ReportedBy = $null, [object[]]$Starts = @())
        $r = [Activator]::CreateInstance($script:Types.Result)
        $r.Family = [ExchangeLogReport.ResultFamily]$Family; $r.Code = [ExchangeLogReport.ResultCode]$Code
        $r.Marks = if ($Marks.Count) { [ExchangeLogReport.MessageMarks]($Marks -join ',') } else { [ExchangeLogReport.MessageMarks]::None }
        $r.Sendings = $Sendings; $r.ReportOf = $ReportOf; $r.ReportedBy = $ReportedBy
        $n = 0
        foreach ($start in $Starts) { $n++; $s = [Activator]::CreateInstance($script:Types.Sending); $s.Number = $n; $s.StartMs = [long]$start; $r.SendingList.Add($s) }
        $r
    }

    function Get-Flat {
        # SERVER:Id of the steps of the server blocks of one sending; a folded session shows as SmtpSessionLinked after the step that carries it.
        param($Sending)
        foreach ($b in @($Sending.blocks | Where-Object kind -eq 'server')) {
            foreach ($s in @($b.steps)) {
                "$($b.server):$($s.id)"
                if ($s.id -ne 'SmtpSessionLinked' -and (@($s.tech | Where-Object { $_.event -like 'SMTP *' }).Count)) { "$($b.server):SmtpSessionLinked" }
            }
        }
    }
    function Get-Steps { param($Chronology) @($Chronology.sendings | ForEach-Object { $_.blocks } | ForEach-Object { $_.steps }) }
    # The page writes fold on a folded step only.
    function Test-Folded { param($Step) $null -ne $Step.PSObject.Properties['fold'] -and $Step.fold -eq $true }
    function Get-VisibleSteps { param($Chronology) @(Get-Steps $Chronology | Where-Object { -not (Test-Folded $_) }) }

    function Read-Set {
        param([string]$Id)
        $folder = Join-Path $script:FixtureRoot $Id
        [pscustomobject]@{ Folder = $folder; Expected = (Get-Content -LiteralPath (Join-Path $folder 'expected.json') -Raw | ConvertFrom-Json -Depth 30); Events = @(Read-SetEvents $folder) }
    }
}

Describe 'Message chronology: the fixtures' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'gives the message of <Id> the steps its expected.json lists, in the order of travel' -ForEach $script:SetIds {
        $set = Read-Set $Id
        $context = $set.Expected.context
        $settings = New-Settings -InternalDomains $context.internalDomains -Servers $context.collectedServers -Edge @($context.edgeServers)
        foreach ($m in $set.Expected.messages) {
            $events = @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId })
            # Events that carry no Message-ID join the message through the server's own number: that is done where the journey is read, not here.
            if ($Id -eq 'i-no-message-id') { $internal = @($events | ForEach-Object { $_.Row[5] }); $events = @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId -or ($null -eq $_.Row[0] -and $_.Row[5] -in $internal) }) }
            $events.Count | Should -BeGreaterThan 0 -Because $m.messageId
            $journey = New-Journey $events
            $sessions = @()
            foreach ($s in @($set.Expected.smtpSessions)) {
                if (($s.linkedBy -eq 'exact' -and $s.linkedMessageId -ceq $m.messageId) -or ($s.linkedBy -eq 'ignoringCase' -and $s.linkedMessageId -ieq $m.messageId)) {
                    $first = $journey.Events | Where-Object { $_[3] -eq 'RECEIVE' } | Select-Object -First 1
                    $sessions += , (New-SessionRow $s.sessionId $m.messageId $first 'EXCH01')
                }
            }
            # The sendings of the result model: the fixture says how many there are, and the model gives each its start.
            $starts = @()
            if ($m.sendings -gt 0) {
                $entries = @($journey.Events | Where-Object { ($_[3] -eq 'SUBMIT') -or ($_[3] -eq 'RECEIVE' -and $_[4] -eq 'SMTP' -and $_[13]) } | Sort-Object { $_[1] })
                if ($m.sendings -eq 1) { $starts = @($journey.First) } elseif ($entries.Count -ge $m.sendings) { $starts = @($entries | Select-Object -Last $m.sendings | ForEach-Object { $_[1] }) }
            }
            $marks = @($m.marks | Where-Object { $_ -in 'SeveralSendings', 'DifferentMessages', 'NotSure', 'ContradictoryEvents', 'CutInStorage', 'SmtpLinkedIgnoringCase' })
            $result = New-Result -Family $m.family -Code $m.code -Marks $marks -Sendings $m.sendings -Starts $starts
            $built = Invoke-Build -Journey $journey -Collected @($context.collectedServers) -Settings $settings -Result $result -Sessions $sessions
            $built.Chronology | Should -Not -BeNullOrEmpty -Because $m.messageId
            @($built.Chronology.sendings).Count | Should -Be $m.sendings -Because $m.messageId
            $last = @($built.Chronology.sendings)[-1]
            $flat = @(Get-Flat $last)
            # Two entries that the tool cannot tell apart are read as one sending: both are shown, the fixture lists each kind of step once.
            if ($marks -contains 'NotSure') { @($flat | Select-Object -Unique) -join ' ; ' | Should -Be (@($m.chronology) -join ' ; ') -Because $m.messageId }
            else { $flat -join ' ; ' | Should -Be (@($m.chronology) -join ' ; ') -Because $m.messageId }
        }
    }
}

Describe 'Message chronology: the sentences' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        # The chronology of one message of a fixture set (the first by default).
        function Get-Chronology {
            param([string]$Id, [int]$Index = 0, $Settings = $null, $Result = $null, [string[]]$Collected = $null)
            $set = Read-Set $Id
            $context = $set.Expected.context
            if (-not $Settings) { $Settings = New-Settings -InternalDomains $context.internalDomains -Servers $context.collectedServers -Edge @($context.edgeServers) }
            if (-not $Collected) { $Collected = @($context.collectedServers) }
            $m = $set.Expected.messages[$Index]
            $events = @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId })
            (Invoke-Build -Journey (New-Journey $events) -Collected $Collected -Settings $Settings -Result $Result).Chronology
        }
        $script:Dash = [string][char]0x2014
        $script:Arrow = [string][char]0x2192
    }

    It 'says in plain words what a transport rule did and why the message was rejected' {
        $c = Get-Chronology 'r-rejected-by-transport-rule'
        $c.sendings[0].blocks[0].header | Should -Be "EXCH01 received the message $script:Dash 10:00:00, from mx1.fabrikam.example"
        $steps = Get-Steps $c
        $steps[0].text | Should -Be 'EXCH01 received the message from mx1.fabrikam.example, outside your organization.'
        $steps[1].text | Should -BeLike 'The transport rule * was applied: RejectMessage.'
        $steps[2].text | Should -Be 'Rejected by a transport rule for alice@contoso.com.'
        $steps[2].sub | Should -Be 'Reason given by the server: "the message was rejected by organization policy".'
        $steps[2].mark | Should -Be 'problem'
        $steps[2].tech[0].event | Should -Be 'FAIL'
    }

    It 'names a transport rule that Discover knows, and shows the identifier when it does not' {
        (Get-Steps (Get-Chronology 'r-rejected-by-transport-rule' -Settings (New-Settings -Rule 'Salary data stays internal')))[1].text | Should -Be 'The transport rule Salary data stays internal was applied: RejectMessage.'
        (Get-Steps (Get-Chronology 'r-rejected-by-transport-rule'))[1].text | Should -Match '^The transport rule [0-9a-f]{8}-[0-9a-f-]{27} was applied'
    }

    It 'folds the rule agent when it changed nothing, and says a rule in test mode changed nothing' {
        $steps = Get-Steps (Get-Chronology 's-rule-applied' 1)
        @($steps | Where-Object { $_.id -eq 'RuleApplied' }).Count | Should -Be 0
        @($steps | Where-Object { Test-Folded $_ }).Count | Should -Be 1
        $rows = @(
            (New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Time ([datetime]'2026-11-19T10:00:00Z')),
            (New-EventRow -Event AGENTINFO -Source AGENT -Time ([datetime]'2026-11-19T10:00:01Z') -Context 'Transport Rule Agent' -CustomData 'S:TRA=ETR|ruleId=8acdd950-e02b-747b-17a0-1d46d3c6ad2a|st=2026-11-19T09:00:00.000Z|action=AppendDisclaimer|sev=0|mode=Audit'),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Time ([datetime]'2026-11-19T10:00:02Z') -Status '250 2.0.0 Delivered'))
        $built = Invoke-Build -Journey (New-JourneyOf $rows) -Settings (New-Settings)
        $rule = (Get-Steps $built.Chronology | Where-Object { $_.id -eq 'RuleApplied' })
        $rule.text | Should -Be 'The transport rule 8acdd950-e02b-747b-17a0-1d46d3c6ad2a was applied: AppendDisclaimer.'
        $rule.sub | Should -Be 'The rule is in test mode: it changed nothing.'
    }

    It 'groups the steps by server in the order the message travelled, with the receiving server as the header of its block' {
        $c = Get-Chronology 's-submitted-passed-received'
        $blocks = @($c.sendings[0].blocks)
        $blocks.Count | Should -Be 2
        $blocks[0].header | Should -BeLike "EXCH01 received the message $script:Dash 10:00:00, from the mailbox of *"
        $blocks[1].header | Should -Be "EXCH02 received it from EXCH01 $script:Dash 10:00:01"
        $blocks[0].steps[1].text | Should -Be 'Passed to EXCH02 for 1 recipient.'
        Test-Folded $blocks[1].steps[0] | Should -BeTrue
        $blocks[1].steps[1].text | Should -Be 'Delivered to 1 mailbox on this server.'
    }

    It 'sends to a server whose logs are not collected with a dashed block, and says outside only with the proof' {
        $c = Get-Chronology 'r-next-hop-outside' 0
        (Get-Steps $c)[1].text | Should -Match '^Sent outside the organization for partner@fabrikam\.example: mx1\.fabrikam\.example accepted it\.$'
        (Get-Steps $c)[1].sub | Should -Be 'What happens next is not in your logs.'
        $dashed = $c.sendings[0].blocks[-1]
        $dashed.kind | Should -Be 'outside'
        $dashed.header | Should -Be "mx1.fabrikam.example $script:Dash outside your organization, no logs"
        $dashed.steps[0].text | Should -Be 'The end of the route for partner@fabrikam.example is on that server.'
        $dashed.steps[0].mark | Should -Be 'unknown'
        # Without the rules that prove it, the same events never read as outside.
        $none = Get-Chronology 'r-next-hop-outside' 0 -Settings (New-Settings -NoRules)
        (Get-Steps $none)[1].id | Should -Be 'HandedToUncollectedServer'
        (Get-Steps $none)[1].text | Should -Be 'Sent to mx1.fabrikam.example through the connector "Outbound to Internet". Its logs are not collected.'
        $none.sendings[0].blocks[-1].kind | Should -Be 'notCollected'
        $none.sendings[0].blocks[-1].header | Should -Be "mx1.fabrikam.example $script:Dash not collected"
        # A refusal is not a proof either (message 3 has no reply).
        (Get-Steps (Get-Chronology 'r-next-hop-outside' 2))[1].id | Should -Be 'HandedToUncollectedServer'
    }

    It 'says Edge only when Discover recorded the next hop as an Edge server of the organization' {
        $with = Get-Steps (Get-Chronology 'r-next-hop-edge' 0)
        $with[1].text | Should -Be 'Sent to edge01.contoso.com, an Edge server of your organization.'
        $with[1].sub | Should -Be 'Its logs are not in this report.'
        $without = Get-Steps (Get-Chronology 'r-next-hop-edge' 0 -Settings (New-Settings -Edge @()))
        $without[1].text | Should -BeLike 'Sent to edge01.contoso.com through the connector "EdgeSync*'
    }

    It 'names the connector of Exchange Online and does not claim more' {
        $step = (Get-Steps (Get-Chronology 'r-next-hop-exchange-online'))[1]
        $step.text | Should -BeLike 'Sent to Exchange Online through the connector "Outbound to Office 365*". What happens there is not in your logs.'
    }

    It 'cuts a long host name in a sentence and gives the full value to the hover text, and nothing else' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $long = 'relay-' + ('a' * 70) + '.example.net'
        $rows = @(
            (New-EventRow -Event SUBMIT -Source STOREDRIVER -Recipients 'bob@fabrikam.example' -Time $when),
            (New-EventRow -Event SEND -Source SMTP -Recipients 'bob@fabrikam.example' -ServerHost $long -Connector 'Outbound to Internet' -Status '250 2.6.0 Queued' -Time $when.AddSeconds(1)),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Recipients 'x@contoso.com' -Status '250 2.0.0 Delivered' -Time $when.AddSeconds(2)))
        $c = (Invoke-Build -Journey (New-JourneyOf $rows) -Settings (New-Settings -NoRules)).Chronology
        $sent = Get-Steps $c | Where-Object { $_.id -eq 'HandedToUncollectedServer' }
        $sent.text | Should -Be ('Sent to ' + $long.Substring(0, 47) + [string][char]0x2026 + ' through the connector "Outbound to Internet". Its logs are not collected.')
        $sent.hover | Should -Be ('Sent to ' + $long + ' through the connector "Outbound to Internet". Its logs are not collected.' + "`n" + 'The end of the route is not visible.')
        $c.sendings[0].blocks[-1].header | Should -Be ($long.Substring(0, 47) + [string][char]0x2026 + " $script:Dash not collected")
        $c.sendings[0].blocks[-1].hover | Should -Be "$long $script:Dash not collected"
        (Get-Steps $c | Where-Object { $_.id -eq 'Delivered' }).PSObject.Properties.Name | Should -Not -Contain 'hover'
    }

    It 'says how many mailboxes a distribution list reached and where, and lists its members' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $members = 'a1@contoso.com;a2@contoso.com;a3@contoso.com;b1@contoso.com'
        $rows = @(
            (New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Recipients 'all-staff@contoso.com' -Time $when),
            (New-EventRow -Event EXPAND -Source ROUTING -Recipients $members -Related 'all-staff@contoso.com' -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' -Time $when.AddSeconds(1) -Count 4),
            (New-EventRow -Event DROP -Source ROUTING -Recipients 'all-staff@contoso.com' -Status '250 2.1.5 RESOLVER.GRP.Expanded; list expanded' -Time $when.AddSeconds(1.01)),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Recipients 'a1@contoso.com;a2@contoso.com;a3@contoso.com' -Status '250 2.0.0 Delivered' -Time $when.AddSeconds(2) -Count 3),
            (New-EventRow -Event SEND -Source SMTP -Recipients 'b1@contoso.com' -Status '250 2.6.0 Queued' -ServerHost 'exch02.contoso.com' -Connector 'Intra-Organization SMTP Send Connector' -Time $when.AddSeconds(2)),
            (New-EventRow -Event RECEIVE -Source SMTP -Server EXCH02 -ClientHost 'exch01.contoso.com' -Recipients 'b1@contoso.com' -ServerHost 'exch02.contoso.com' -InternalId 2002 -Time $when.AddSeconds(3)),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Server EXCH02 -Recipients 'b1@contoso.com' -Status '250 2.0.0 Delivered' -ServerHost 'exch02.contoso.com' -InternalId 2002 -Time $when.AddSeconds(4)))
        $c = (Invoke-Build -Journey (New-JourneyOf $rows) -Collected @('EXCH01', 'EXCH02') -Settings (New-Settings -Servers @('EXCH01', 'EXCH02'))).Chronology
        $list = Get-Steps $c | Where-Object { $_.id -eq 'ListExpanded' }
        $list.text | Should -Be 'The distribution list all-staff@contoso.com was replaced by its 4 members.'
        $list.sub | Should -Be "all-staff@contoso.com $script:Arrow 4 mailboxes: 3 on EXCH01, 1 on EXCH02. The list itself receives nothing: this is normal."
        $list.members.total | Should -Be 4
        @($list.members.list) | Should -Be @('a1@contoso.com', 'a2@contoso.com', 'a3@contoso.com', 'b1@contoso.com')
        # The drop that only says the list was expanded is not a step of its own.
        @(Get-Steps $c | Where-Object { $_.id -in 'DeletedByRuleOrAgent', 'NotSentByDesign' }).Count | Should -Be 0
    }

    It 'draws a list of 5,000 members with a bounded list and a short document' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $members = @(1..5000 | ForEach-Object { "member$_@contoso.com" })
        $rows = @(
            (New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Recipients 'big@contoso.com' -Time $when),
            (New-EventRow -Event EXPAND -Source ROUTING -Recipients ($members -join ';') -Related 'big@contoso.com' -Status '250 2.1.5 RESOLVER.GRP.Expanded' -Time $when.AddSeconds(1) -Count 5000),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Recipients ($members -join ';') -Status '250 2.0.0 Delivered' -Time $when.AddSeconds(2) -Count 5000))
        $built = Invoke-Build -Journey (New-JourneyOf $rows) -Settings (New-Settings)
        $list = Get-Steps $built.Chronology | Where-Object { $_.id -eq 'ListExpanded' }
        $list.members.total | Should -Be 5000
        @($list.members.list).Count | Should -Be 500
        $list.text | Should -Be 'The distribution list big@contoso.com was replaced by its 5000 members.'
        (Get-Steps $built.Chronology | Where-Object { $_.id -eq 'Delivered' }).text | Should -Be 'Delivered to 5000 mailboxes on this server.'
        $built.Composed.Length | Should -BeLessThan 150000
        $built.Json.Length | Should -BeLessThan 250000 -Because 'the data holds each address once, the events name them by their place'
    }

    It 'tells a delay as a story: how many tries over how long, the reason in words, and what ended it' {
        $step = (Get-Steps (Get-Chronology 'p-deferral-ended'))[1]
        $step.id | Should -Be 'Deferred'
        $step.text | Should -Be 'Could not reach the next server: delayed. Tried 3 times over 30 min 00 s.'
        $step.sub | Should -Be 'Reason: the other server did not answer, or closed the connection. Then delivered at 10:40:00.'
        $step.mark | Should -Be 'waiting'
        @($step.tech).Count | Should -Be 3
        # Still waiting at the end of the logs.
        (Get-Steps (Get-Chronology 'r-delayed-in-queue'))[1].sub | Should -BeLike '*Still waiting at the end of the logs.'
        # Given up.
        $expired = Get-Steps (Get-Chronology 'r-expired')
        $expired[1].sub | Should -BeLike '*Then given up at *'
        $expired[1].mark | Should -Be 'problem'
        $expired[2].text | Should -BeLike 'Expired for partner@fabrikam.example: the server tried for *, then gave up.'
    }

    It 'says a single deferral without a count, and a code it does not know as logged' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $rows = @(
            (New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Time $when),
            (New-EventRow -Event DEFER -Source SMTP -Status '451 4.9.9 Something nobody documented' -Time $when.AddSeconds(5) -ServerHost 'mx.partner.example'))
        $step = (Get-Steps (Invoke-Build -Journey (New-JourneyOf $rows) -Settings (New-Settings)).Chronology)[1]
        $step.text | Should -Be 'Could not reach mx.partner.example: delayed.'
        $step.sub | Should -Be 'Reason: 451 4.9.9 Something nobody documented. Still waiting at the end of the logs.'
    }

    It 'names the folder a rule of the mailbox moved the mail to, and not a default folder' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $moved = @((New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Recipients 'a@contoso.com;b@contoso.com;c@contoso.com' -Time $when),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Recipients 'a@contoso.com;b@contoso.com;c@contoso.com' -Status ';;Copies to me' -Time $when.AddSeconds(1)))
        $deliver = Get-Steps (Invoke-Build -Journey (New-JourneyOf $moved) -Settings (New-Settings)).Chronology | Where-Object { $_.id -eq 'Delivered' }
        $deliver.text | Should -Be 'Delivered to 3 mailboxes on this server.'
        $deliver.sub | Should -Be '1 moved to "Copies to me" by a rule of the mailbox.'
        $junk = @((New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Time $when), (New-EventRow -Event DELIVER -Source STOREDRIVER -Status 'DefaultFolderType:JunkEmail' -Time $when.AddSeconds(1)))
        (Get-Steps (Invoke-Build -Journey (New-JourneyOf $junk) -Settings (New-Settings)).Chronology | Where-Object { $_.id -eq 'Delivered' }).sub | Should -Be ''
    }

    It 'says each end of a failure in its own words, with the answer of the server quoted' -ForEach @(
        @{ Id = 'r-recipient-not-found'; Text = 'Recipient not found for * this address does not exist in your organization.'; Sub = '' }
        @{ Id = 'r-mailbox-full'; Text = 'Mailbox full for *.'; Sub = '' }
        @{ Id = 'r-rejected-by-destination'; Text = 'Rejected by the destination server * for *.'; Sub = 'Reason given by the server: "*".' }
        @{ Id = 'r-could-not-be-delivered'; Text = 'Could not be delivered to *.'; Sub = 'Reason given by the server: "*".' }
        @{ Id = 'r-not-allowed'; Text = 'Not allowed for *.'; Sub = 'Reason given by the server: "*".' }) {
        $fail = (Get-Steps (Get-Chronology $Id) | Where-Object { $_.id -eq 'Failed' })[0]
        $fail.text | Should -BeLike $Text
        $fail.sub | Should -BeLike $Sub
        $fail.mark | Should -Be 'problem'
    }

    It 'says a deletion, a suppression by design, a moderation and a poison message' {
        (Get-Steps (Get-Chronology 'r-deleted-by-rule-or-agent') | Where-Object { $_.id -eq 'DeletedByRuleOrAgent' }).text | Should -Be 'A transport rule or a transport agent deleted the message for alice@contoso.com.'
        (Get-Steps (Get-Chronology 'r-deleted-by-rule-or-agent') | Where-Object { $_.id -eq 'DeletedByRuleOrAgent' }).sub | Should -Be 'No report was sent to the sender.'
        (Get-Steps (Get-Chronology 'r-suppressed-by-design' 0) | Where-Object { $_.id -eq 'NotSentByDesign' }).text | Should -Be 'Not sent, by design: automatic reply not sent outside the organization.'
        (Get-Steps (Get-Chronology 'r-suppressed-by-design' 1) | Where-Object { $_.id -eq 'NotSentByDesign' }).text | Should -Be 'Not sent, by design: automatic forward not sent outside the organization.'
        (Get-Steps (Get-Chronology 's-list-empty') | Where-Object { $_.id -eq 'ListEmpty' }).text | Should -Be 'The distribution list empty-list@contoso.com has no member: nobody receives the message.'
        (Get-Steps (Get-Chronology 'r-awaiting-moderation') | Where-Object { $_.id -eq 'AwaitingModerator' }).text | Should -Be 'The message waits for a moderator: an approval request was sent.'
        (Get-Steps (Get-Chronology 'r-moderator-rejected') | Where-Object { $_.id -eq 'ModeratorRejected' }).mark | Should -Be 'problem'
        (Get-Steps (Get-Chronology 'r-moderation-expired') | Where-Object { $_.id -eq 'ModerationExpired' }).text | Should -Be 'No moderator answered in time.'
        (Get-Steps (Get-Chronology 's-moderator-approved') | Where-Object { $_.id -eq 'ModeratorApproved' }).text | Should -Be 'A moderator approved the message.'
        (Get-Steps (Get-Chronology 'r-poison') | Where-Object { $_.id -eq 'PoisonSetAside' }).text | Should -Be 'The server set the message aside after several crashes (poison message).'
        (Get-Steps (Get-Chronology 'r-could-not-be-delivered' 1) | Where-Object { $_.id -eq 'BadMail' }).text | Should -Be 'The server could neither deliver this message nor return it to its sender.'
    }

    It 'says the mailbox side, the copies, the addresses and the report' {
        (Get-Steps (Get-Chronology 's-submit-delayed') | Where-Object { $_.id -eq 'MailboxSubmitDelayed' }).text | Should -Be 'The mailbox server could not pass the message on yet: delayed.'
        (Get-Steps (Get-Chronology 's-submit-failed') | Where-Object { $_.id -eq 'MailboxSubmitFailed' }).text | Should -Be 'The mailbox server could not pass the message on: failed.'
        (Get-Steps (Get-Chronology 's-throttle') | Where-Object { $_.id -eq 'Throttled' }).text | Should -Be 'The server slowed this sender down.'
        $copy = Get-Steps (Get-Chronology 's-new-copy') | Where-Object { $_.id -eq 'NewCopyCreated' }
        $copy.text | Should -Be 'The server created a new copy of the message.'
        $copy.sub | Should -Be 'Reason: Transport Rule Agent.'
        (Get-Steps (Get-Chronology 's-transfer') | Where-Object { $_.id -eq 'SplitIntoCopies' }).sub | Should -Be 'Reason: recipient limits.'
        (Get-Steps (Get-Chronology 'r-address-resolved') | Where-Object { $_.id -eq 'AddressResolved' }).text | Should -Be 'The address a.smith@contoso.com was replaced by alice@contoso.com (same recipient).'
        (Get-Steps (Get-Chronology 'r-redirected') | Where-Object { $_.id -eq 'Redirected' }).text | Should -Be 'The message for alice@contoso.com was redirected to carol@contoso.com.'
        (Get-Steps (Get-Chronology 'r-duplicate-ignored') | Where-Object { $_.id -eq 'DuplicateIgnored' }).text | Should -BeLike 'Already delivered to *: the duplicate was ignored.'
        (Get-Steps (Get-Chronology 'i-non-delivery-report') | Where-Object { $_.id -eq 'ReportSent' }).text | Should -Be 'A non-delivery report was sent to alice@contoso.com.'
        (Get-Steps (Get-Chronology 'i-delay-report') | Where-Object { $_.id -eq 'ReportSent' }).text | Should -Be 'A delay report was sent to alice@contoso.com.'
    }

    It 'shows an event it does not know under its own name, counts it, and keeps everything else' {
        $c = Get-Chronology 's-unknown-event'
        $step = Get-Steps $c | Where-Object { $_.id -eq 'UnknownEvent' }
        $step.text | Should -Be 'The server logged an event this report does not know: FUTUREEVENT. It does not change the result.'
        $step.mark | Should -Be 'unknown'
        @($c.unknownEvents) | Should -Be @('FUTUREEVENT')
        @(Get-Steps $c | Where-Object { $_.id -eq 'Delivered' }).Count | Should -Be 1
    }

    It 'folds the events that only describe the machinery and keeps them in the technical details' {
        $steps = @(Get-Steps (Get-Chronology 's-folded-technical'))
        @($steps | Where-Object { $_.id -eq 'FoldedTechnical' }).Count | Should -Be 1
        $folded = $steps | Where-Object { $_.id -eq 'FoldedTechnical' }
        Test-Folded $folded | Should -BeTrue
        $folded.text | Should -Be ''
        @($folded.tech.event) | Should -Be @('PROCESS', 'PROCESSMEETINGMESSAGE', 'LOAD', 'SUPPRESSED')
        # The event after the last step is carried by the last step.
        @(($steps | Where-Object { $_.id -eq 'Delivered' }).tech.event) | Should -Be @('DELIVER', 'NOTIFYMAPI')
    }

    It 'folds an SMTP conversation into the step it carried and keeps it in the technical details' {
        $set = Read-Set 's-smtp-session-linked'
        $m = $set.Expected.messages[0]
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId })
        $first = $journey.Events | Where-Object { $_[3] -eq 'RECEIVE' } | Select-Object -First 1
        $session = New-SessionRow $set.Expected.smtpSessions[0].sessionId $m.messageId $first 'EXCH01'
        $c = (Invoke-Build -Journey $journey -Settings (New-Settings) -Sessions @(, $session)).Chronology
        $received = (Get-Steps $c)[0]
        $received.id | Should -Be 'ReceivedFromOutside'
        @($received.tech | Where-Object { $_.event -eq 'SMTP Receive' }).Count | Should -Be 1
        ($received.tech | Where-Object { $_.event -eq 'SMTP Receive' }).id | Should -Be '08DE000000000B01'
        @(Get-Steps $c | Where-Object { $_.id -eq 'SmtpSessionLinked' }).Count | Should -Be 0
    }

    It 'adds the time of the report line above the steps when the result model gives a result' {
        $result = New-Result -Family Delivered -Code DeliveredToMailbox
        $c = Get-Chronology 'r-delivered-mailbox' -Result $result
        $c.above | Should -Match '^Received \d\d:\d\d:\d\d, delivered \d\d:\d\d:\d\d \(.+\)\.$'
        (Get-Chronology 'r-delivered-mailbox').PSObject.Properties.Name | Should -Not -Contain 'above'
    }
}

Describe 'Message chronology: sendings, marks and reports of the result model' -Tag 'Browser' -Skip:$script:NoEdge {
    BeforeAll {
        function Get-Built {
            param([string]$Id, [int]$Index = 0, $Result = $null)
            $set = Read-Set $Id
            $context = $set.Expected.context
            $m = $set.Expected.messages[$Index]
            Invoke-Build -Journey (New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId })) -Collected @($context.collectedServers) -Settings (New-Settings) -Result $Result
        }
    }

    It 'draws one frame per sending, each with its own blocks, when a message was sent several times' {
        $built = Get-Built 'i-reused-message-id'
        @($built.Chronology.sendings).Count | Should -Be 3
        @($built.Chronology.sendings | ForEach-Object { @($_.blocks).Count }) | Should -Be @(1, 1, 1)
        @($built.Chronology.sendings.n) | Should -Be @(1, 2, 3)
    }

    It 'follows the sendings of the result model when it gives them' {
        $set = Read-Set 'i-reused-message-id'
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $set.Expected.messages[0].messageId })
        $result = New-Result -Starts @($journey.First, $journey.Last) -Sendings 2
        $built = Invoke-Build -Journey $journey -Settings (New-Settings) -Result $result
        @($built.Chronology.sendings).Count | Should -Be 2
        @($built.Chronology.sendings.n) | Should -Be @(1, 2)
    }

    It 'gives the banner of each mark, in the approved words' {
        $result = New-Result -Marks SeveralSendings, DifferentMessages, NotSure, CutInStorage -Sendings 3
        $marks = (Get-Built 'i-reused-message-id' -Result $result).Chronology.marks
        @($marks.id) | Should -Be @('SeveralSendings', 'DifferentMessages', 'NotSure', 'CutInStorage')
        $marks[0].text | Should -Be 'This Message-ID was used for 3 sendings. They are shown separately.'
        $marks[1].text | Should -Be 'This Message-ID was used for different messages. The application that sends them uses the same identifier each time. Results are given per sending, never added together.'
        $marks[2].text | Should -Be 'The tool could not tell whether these steps belong to one sending or two. Read them as one, with care.'
        $marks[3].text | Should -Be 'The list of recipients is longer than what is stored. The counts come from the recipient count of the server.'
    }

    It 'names the recipient that has two different ends' {
        $result = New-Result -Marks ContradictoryEvents
        $c = (Get-Built 't-precedence-pairs' 0 -Result $result).Chronology
        $c.marks[0].id | Should -Be 'ContradictoryEvents'
        $c.marks[0].text | Should -Match '^The logs hold two different ends for \S+@contoso\.com\. The last one is shown\.$'
    }

    It 'links a report to its original, and the original to its report, without merging them' {
        $original = (Get-Built 'i-non-delivery-report' 0 -Result (New-Result -Marks HasReport -ReportedBy '<ndr.i-non-delivery-report.1@exch01.contoso.com>')).Chronology
        $original.reports[0].kind | Should -Be 'NonDeliveryReport'
        $original.reports[0].direction | Should -Be 'received'
        $original.reports[0].identity | Should -Be '<ndr.i-non-delivery-report.1@exch01.contoso.com>'
        $report = (Get-Built 'i-non-delivery-report' 1 -Result (New-Result -Marks NonDeliveryReport -ReportOf '<i-non-delivery-report.1@mail.fabrikam.example>')).Chronology
        $report.reports[0].direction | Should -Be 'of'
        $report.reports[0].kind | Should -Be 'NonDeliveryReport'
        (Get-Built 'i-delay-report' 0 -Result (New-Result -Marks HasReport -ReportedBy '<dly.x@y.example>')).Chronology.reports[0].kind | Should -Be 'DelayReport'
        @((Get-Built 'r-delivered-mailbox').Chronology.reports).Count | Should -Be 0
    }

    It 'marks an SMTP conversation linked without regard to letter case in its technical details' {
        $set = Read-Set 'i-case-only-differs'
        $m = $set.Expected.messages[2]
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId })
        $first = $journey.Events | Where-Object { $_[3] -eq 'RECEIVE' } | Select-Object -First 1
        $session = New-SessionRow '08DE000000000C03' $m.messageId $first 'EXCH01'
        $result = New-Result -Marks SmtpLinkedIgnoringCase
        $c = (Invoke-Build -Journey $journey -Settings (New-Settings) -Result $result -Sessions @(, $session)).Chronology
        (Get-Steps $c)[0].tech.detail -join "`n" | Should -Match 'linked to this message ignoring letter case'
        (Invoke-Build -Journey $journey -Settings (New-Settings) -Sessions @(, $session)).Chronology | ForEach-Object { (Get-Steps $_)[0].tech.detail -join "`n" } | Should -Not -Match 'ignoring letter case'
    }

    It 'uses the recipient result of the model to tell a failure and a hand-off, not the text of the log' {
        $set = Read-Set 'r-could-not-be-delivered'
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $set.Expected.messages[0].messageId })
        $result = New-Result -Family NotDelivered -Code MailboxFull
        $sending = [Activator]::CreateInstance($script:Types.Sending); $sending.Number = 1; $sending.StartMs = $journey.First
        $recipient = [Activator]::CreateInstance($script:Types.Recipient)
        $recipient.Address = ($journey.Events[0][7]); $recipient.Code = [ExchangeLogReport.ResultCode]::MailboxFull
        $sending.Recipients.Add($recipient); $result.SendingList.Add($sending)
        $built = Invoke-Build -Journey $journey -Settings (New-Settings) -Result $result
        (Get-Steps $built.Chronology | Where-Object { $_.id -eq 'Failed' })[0].text | Should -BeLike 'Mailbox full for *'
    }
}

Describe 'Message chronology: what it never does' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'never puts the name of an event in a sentence (the unknown event excepted) and always has a mark and a time or a reason for the lack of one' {
        $names = '\b(RECEIVE|SUBMIT|SEND|SENDEXTERNAL|DELIVER|EXPAND|DROP|FAIL|DEFER|AGENTINFO|RESOLVE|REDIRECT|TRANSFER|DSN|BADMAIL|POISONMESSAGE|RESUBMIT|DUPLICATEDELIVER|STOREDRIVER|SUBMITDEFER|INITMESSAGECREATED)\b'
        $checked = 0
        foreach ($case in $script:SetIds) {
            $set = Read-Set $case.Id
            $context = $set.Expected.context
            $settings = New-Settings -InternalDomains $context.internalDomains -Servers $context.collectedServers -Edge @($context.edgeServers)
            foreach ($m in $set.Expected.messages) {
                $events = @($set.Events | Where-Object { $_.Row[0] -ceq $m.messageId })
                if (-not $events.Count) { continue }
                $c = (Invoke-Build -Journey (New-Journey $events) -Collected @($context.collectedServers) -Settings $settings).Chronology
                foreach ($block in @($c.sendings | ForEach-Object { $_.blocks })) {
                    $block.header | Should -Not -MatchExactly $names -Because "$($case.Id) header"
                    foreach ($step in @($block.steps)) {
                        $checked++
                        $step.mark | Should -BeIn 'done', 'problem', 'waiting', 'unknown'
                        $step.text | Should -Not -MatchExactly $names -Because "$($case.Id) $($step.id)"
                        $step.sub | Should -Not -MatchExactly $names -Because "$($case.Id) $($step.id)"
                        if (-not (Test-Folded $step)) { $step.text | Should -Not -BeNullOrEmpty -Because "$($case.Id) $($step.id) has no sentence" }
                    }
                }
            }
        }
        $checked | Should -BeGreaterThan 100
    }

    It 'says "outside your organization" only for a sender host that the logs prove to be outside' -ForEach @(
        @{ Name = 'a foreign sender from a host that is not ours'; Sender = 'partner@fabrikam.example'; ClientHost = 'mail.fabrikam.example'; Settings = @{}; Outside = $true }
        @{ Name = 'a sender of our domain relayed by an application server'; Sender = 'app@contoso.com'; ClientHost = 'relay.contoso.com'; Settings = @{}; Outside = $false }
        @{ Name = 'a foreign sender from an Edge server that is not collected'; Sender = 'partner@fabrikam.example'; ClientHost = 'edge01.contoso.com'; Settings = @{ Edge = @('edge01.contoso.com') }; Outside = $false }
        @{ Name = 'a foreign sender when the proof rules are not available'; Sender = 'partner@fabrikam.example'; ClientHost = 'mail.fabrikam.example'; Settings = @{ NoRules = $true }; Outside = $false }
        @{ Name = 'a foreign sender from a host with no name or address'; Sender = 'partner@fabrikam.example'; ClientHost = $null; Settings = @{}; Outside = $false }
    ) {
        $row = New-EventRow -Event RECEIVE -Source SMTP -Sender $Sender -ClientHost $ClientHost -Recipients 'bob@contoso.com'
        $built = Invoke-Build -Journey (New-JourneyOf @(, $row)) -Settings (New-Settings @Settings)
        $received = @(Get-Steps $built.Chronology)[0]
        $received.id | Should -Be 'ReceivedFromOutside'
        if ($Outside) { $received.text | Should -Be "EXCH01 received the message from ${ClientHost}, outside your organization." }
        else {
            $received.text | Should -Not -Match 'outside'
            if ($ClientHost) { $received.text | Should -Be "EXCH01 received the message from ${ClientHost}." }
        }
    }

    It 'keeps text from the logs as text: markup, control characters and very long values' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $html = "550 5.7.1 TRANSPORT.RULES.RejectMessage; <img src=x onerror=alert(1)> & <b>bold</b>`u{0007}`u{0000}`u{200B}"
        $huge = 'x' * 1000000
        $rows = @(
            (New-EventRow -Event RECEIVE -Source SMTP -ClientHost "<script>alert(1)</script>.example" -Subject '<b>subject</b>' -Recipients 'a@contoso.com' -Time $when),
            (New-EventRow -Event FAIL -Source AGENT -Recipients 'a@contoso.com' -Status $html -Time $when.AddSeconds(1)),
            (New-EventRow -Event FAIL -Source AGENT -Recipients 'b@contoso.com' -Status "550 5.7.1 TRANSPORT.RULES.RejectMessage; $huge" -Time $when.AddSeconds(2)),
            (New-EventRow -Event "FUTURE`u{0001}EVENT" -Source AGENT -Time $when.AddSeconds(3)))
        $built = Invoke-Build -Journey (New-JourneyOf $rows) -Settings (New-Settings)
        $built.Json | Should -Not -Match '[<>]' -Because 'the document carries no markup of its own'
        $built.Json | Should -Not -Match '[\u0000-\u001f]'
        $steps = Get-Steps $built.Chronology
        ($steps | Where-Object { $_.id -eq 'ReceivedFromOutside' }).text | Should -BeLike '*<script>alert(1)</script>.example*'
        $fails = @($steps | Where-Object { $_.id -eq 'Failed' })
        $fails.Count | Should -Be 2
        $fails[0].sub | Should -BeLike '*<img src=x onerror=alert(1)> & <b>bold</b>*'
        $fails[0].sub | Should -Not -Match '[\u0000-\u001f]'
        foreach ($f in $fails) { $f.sub.Length | Should -BeLessThan 400 }
        $built.Composed.Length | Should -BeLessThan 20000 -Because 'the page cuts every value it tells'
    }

    It 'survives rows with missing fields and truncated values without a chronology of lower quality than the route' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $kinds = 'RECEIVE', 'SUBMIT', 'SEND', 'SENDEXTERNAL', 'DELIVER', 'DEFER', 'FAIL', 'DROP', 'EXPAND', 'RESOLVE', 'REDIRECT', 'TRANSFER', 'AGENTINFO', 'DSN', 'POISONMESSAGE', 'BADMAIL', 'SUBMITDEFER', 'INITMESSAGECREATED', 'DUPLICATEDELIVER'
        $failures = [ExchangeLogReport.ReportBuilder].GetNestedType('RouteBuilder', 'NonPublic').GetField('ChronologyFailures', $script:Flags)
        $before = $failures.GetValue($null)
        $rows = foreach ($k in $kinds) {
            , (New-EventRow -Event $k -Source $null -InternalId $null -Sender $null -Recipients $null -Status $null -Subject $null -ServerHost $null -Time $when)
            , (New-EventRow -Event $k -Source 'SMTP' -InternalId $null -Sender $null -Recipients ';;;' -Status ';' -Subject $null -ServerHost 'x' -Related 'l@contoso.com' -CustomData 'S:TRA=ETR|' -Time $when.AddSeconds(1))
        }
        $built = Invoke-Build -Journey (New-JourneyOf @($rows)) -Settings (New-Settings)
        $failures.GetValue($null) | Should -Be $before
        $built.Route | Should -Not -BeNullOrEmpty
    }

    It 'gives nothing without sentences, and leaves the route exactly as it was with or without the chronology' {
        $set = Read-Set 'r-list-expanded'
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $set.Expected.messages[0].messageId })
        $plain = Invoke-Build -Journey $journey -OldOverload
        (Invoke-Build -Journey $journey -Settings $null).Chronology | Should -BeNullOrEmpty
        (Invoke-Build -Journey $journey -Settings (New-Settings -ReasonsJson '{"version":1,"events":{}}')).Chronology | Should -BeNullOrEmpty
        (Invoke-Build -Journey $journey -Settings (New-Settings -ReasonsJson 'not json')).Chronology | Should -BeNullOrEmpty
        $with = Invoke-Build -Journey $journey -Settings (New-Settings)
        ($with.Route | ConvertTo-Json -Depth 5 -Compress) | Should -Be ($plain.Route | ConvertTo-Json -Depth 5 -Compress)
    }

    It 'goes on with a sentence missing from the file, leaving it empty' {
        $json = [IO.File]::ReadAllText($script:ReasonsPath) | ConvertFrom-Json -Depth 20
        $json.events.PSObject.Properties.Remove('Delivered')
        $set = Read-Set 'r-delivered-mailbox'
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $set.Expected.messages[0].messageId })
        $c = (Invoke-Build -Journey $journey -Settings (New-Settings -ReasonsJson ($json | ConvertTo-Json -Depth 20))).Chronology
        (Get-Steps $c | Where-Object { $_.id -eq 'Delivered' }).text | Should -Be ''
    }

    It 'is not sensitive to the letter case of server and host names' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $rows = @(
            (New-EventRow -Event SUBMIT -Source STOREDRIVER -Recipients 'bob@contoso.com' -Time $when),
            (New-EventRow -Event SEND -Source SMTP -Recipients 'bob@contoso.com' -ServerHost 'EXCH02.Contoso.COM' -Connector 'Intra-Organization SMTP Send Connector' -Status '250 2.6.0 Queued' -Time $when.AddSeconds(1)),
            (New-EventRow -Event RECEIVE -Source SMTP -Server 'exch02' -ClientHost 'Exch01.CONTOSO.com' -Recipients 'bob@contoso.com' -ServerHost 'exch02.contoso.com' -InternalId 2002 -Time $when.AddSeconds(2)),
            (New-EventRow -Event DELIVER -Source STOREDRIVER -Server 'exch02' -Recipients 'bob@contoso.com' -Status '250 2.0.0 Delivered' -InternalId 2002 -Time $when.AddSeconds(3)))
        $c = (Invoke-Build -Journey (New-JourneyOf $rows) -Collected @('exch01', 'EXCH02') -Settings (New-Settings -Servers @('exch01', 'exch02'))).Chronology
        @($c.sendings[0].blocks).Count | Should -Be 2
        (Get-Steps $c | Where-Object { $_.id -eq 'PassedToServer' }).text | Should -Be 'Passed to exch02 for 1 recipient.'
        $c.sendings[0].blocks[1].header | Should -BeLike 'exch02 received it from EXCH01 *' -Because 'a server is named as its own log names it'
        $c.sendings[0].blocks[1].kind | Should -Be 'server'
    }

    It 'gives the same chronology under the French culture' {
        $set = Read-Set 'p-deferral-ended'
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $set.Expected.messages[0].messageId })
        $invariant = (Invoke-Build -Journey $journey -Settings (New-Settings)).Json
        $previous = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            [Threading.Thread]::CurrentThread.CurrentUICulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
            (Invoke-Build -Journey $journey -Settings (New-Settings)).Json | Should -Be $invariant
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous; [Threading.Thread]::CurrentThread.CurrentUICulture = $previous }
    }
}

Describe 'Message chronology: the document and its sentences' -Tag 'Browser' -Skip:$script:NoEdge {
    It 'has the shape the page reads: sendings, blocks, steps, marks, reports' {
        $set = Read-Set 's-submitted-passed-received'
        $journey = New-Journey @($set.Events | Where-Object { $_.Row[0] -ceq $set.Expected.messages[0].messageId })
        $built = Invoke-Build -Journey $journey -Collected @('EXCH01', 'EXCH02') -Settings (New-Settings -Servers @('EXCH01', 'EXCH02'))
        $c = $built.Chronology
        @($c.PSObject.Properties.Name) | Should -Contain 'sendings'
        @($c.PSObject.Properties.Name) | Should -Contain 'marks'
        @($c.PSObject.Properties.Name) | Should -Contain 'reports'
        $sending = $c.sendings[0]
        $sending.n | Should -Be 1
        $sending.start | Should -BeOfType [long]
        foreach ($block in $sending.blocks) {
            $block.kind | Should -BeIn 'server', 'notCollected', 'outside'
            $block.server | Should -Not -BeNullOrEmpty
            $block.header | Should -Not -BeNullOrEmpty
            foreach ($step in $block.steps) {
                foreach ($key in 'id', 'mark', 'text', 'sub', 'tech') { @($step.PSObject.Properties.Name) | Should -Contain $key }
                foreach ($t in @($step.tech)) { @($t.PSObject.Properties.Name) | Should -Contain 'event'; @($t.PSObject.Properties.Name) | Should -Contain 'source'; @($t.PSObject.Properties.Name) | Should -Contain 'id' }
            }
        }
        # The time is what the caller's local clock says (here seconds), with the milliseconds apart.
        $first = Get-Steps $c | Select-Object -First 1
        $first.time | Should -Be ([long]($journey.First / 1000))
        $first.ms | Should -Be ($journey.First % 1000)
    }

    It 'holds every sentence the engine asks for, and no sentence the engine does not ask for' {
        $source = [IO.File]::ReadAllText((Join-Path $script:Root 'templates\Report.module.chronology.js'))
        $asked = [Collections.Generic.HashSet[string]]::new()
        foreach ($m in [regex]::Matches($source, '\b(?:X|XSub)\("(?<key>\w+)"')) { [void]$asked.Add($m.Groups['key'].Value) }
        $marks = [Collections.Generic.HashSet[string]]::new()
        foreach ($m in [regex]::Matches($source, 'bookMark\(this\.book, "(?<key>\w+)"')) { [void]$marks.Add($m.Groups['key'].Value) }
        $file = [IO.File]::ReadAllText($script:ReasonsPath) | ConvertFrom-Json -Depth 20
        $have = @($file.events.PSObject.Properties.Name)
        foreach ($key in $asked) { $have | Should -Contain $key -Because "the engine asks for the sentence $key" }
        foreach ($key in $have) { $source.Contains("""$key""") | Should -BeTrue -Because "the sentence $key is not used" }
        foreach ($key in $marks) { @($file.results.marks.PSObject.Properties.Name) | Should -Contain $key }
    }

    It 'reads every enhanced code of the approved list in words, and shows an unknown one as logged' {
        $file = [IO.File]::ReadAllText($script:ReasonsPath)
        $expect = [ordered]@{
            '451 4.3.1 Insufficient system resources' = 'the server was short of disk or memory (back pressure)'
            '451 4.4.0 Primary target IP address responded with: "421 4.4.2 Connection dropped"' = 'the other server did not answer, or closed the connection'
            '550 4.4.7 QUEUE.Expired' = 'the message waited too long and expired'
            '450 4.7.0 TLS handshake failed' = 'the two servers could not agree on encryption (TLS)'
            '550 5.1.10 RESOLVER.ADR.RecipientNotFound; not found' = 'this address does not exist'
            '552 5.2.2 Mailbox full' = 'the mailbox is full'
            '552 5.3.4 Message too big' = 'the message is too large'
            '554 5.4.14 Hop count exceeded' = 'the message went round in a loop'
            '550 5.7.1 Unable to relay' = 'the sender is not allowed to send to this recipient'
            '550 5.7.54 Cannot relay' = 'the server does not relay mail to this domain for this client'
            '530 5.7.57 Client was not authenticated' = 'the client must sign in before sending'
            '550 5.7.133 Group restricted' = 'this group accepts only signed-in senders'
        }
        foreach ($status in $expect.Keys) { Get-ExlWords -Session $script:Edge -Reasons $file -Status $status | Should -Be $expect[$status] -Because $status }
        Get-ExlWords -Session $script:Edge -Reasons $file -Status '451 4.9.9 Odd' | Should -BeNullOrEmpty
    }

    It 'keeps both kinds of entry of the list of codes: the words of a regular expression, and the words of enhanced codes' {
        $json = '{"version":1,"codes":[{"match":"RESOLVER\\.GRP\\.Expanded","words":"distribution list expanded"},{"codes":["5.2.2"],"words":"the mailbox is full"},{"ignoreCase":true,"match":"x","words":"y"},{"pattern":"\\b4\\.7\\.\\d+\\b[^;]*TLS","codes":["4.7.x"],"words":"no agreement on encryption"}],"events":{"Delivered":{"text":"Delivered to {n}."}}}'
        Get-ExlWords -Session $script:Edge -Reasons $json -Status '552 5.2.2 Mailbox full' | Should -Be 'the mailbox is full'
        Get-ExlWords -Session $script:Edge -Reasons $json -Status '450 4.7.0 TLS handshake failed' | Should -Be 'no agreement on encryption'
        Get-ExlWords -Session $script:Edge -Reasons $json -Status 'RESOLVER.GRP.Expanded' | Should -BeNullOrEmpty
        Get-ExlWords -Session $script:Edge -Reasons ([IO.File]::ReadAllText($script:ReasonsPath)) -Status '552 5.2.2 Mailbox full' | Should -Be 'the mailbox is full'
    }

    It 'reads every rule of the stored custom data of an agent event, one sentence for each' {
        $when = [datetime]'2026-11-19T10:00:00Z'
        $agent = New-EventRow -Event AGENTINFO -Source AGENT -Time $when.AddSeconds(1) -Context 'Transport Rule Agent'
        $agent[22] = 'ruleId=8acdd950-e02b-747b-17a0-1d46d3c6ad2a;action=AppendDisclaimer;mode=Enforce|ruleId=4f4f4f4f-1111-4222-8333-444455556666;action=RejectMessage;mode=Audit|ruleId=;action=Skipped'
        $rows = @((New-EventRow -Event RECEIVE -Source SMTP -ClientHost mx1.fabrikam.example -Time $when), $agent, (New-EventRow -Event DELIVER -Source STOREDRIVER -Time $when.AddSeconds(2) -Status '250 2.0.0 Delivered'))
        $built = Invoke-Build -Journey (New-JourneyOf $rows) -Settings (New-Settings -Rule 'Footer for all external mail')
        $rules = @(Get-Steps $built.Chronology | Where-Object { $_.id -eq 'RuleApplied' })
        $rules.Count | Should -Be 2
        $rules[0].text | Should -Be 'The transport rule Footer for all external mail was applied: AppendDisclaimer.'
        $rules[0].sub | Should -BeNullOrEmpty
        $rules[1].text | Should -Be 'The transport rule Footer for all external mail was applied: RejectMessage.'
        $rules[1].sub | Should -Be 'The rule is in test mode: it changed nothing.'
    }}
