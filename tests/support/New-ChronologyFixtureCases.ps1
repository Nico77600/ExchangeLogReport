#Requires -Version 7.4
# Writes the chronology cases of the message fixtures of tests\fixtures\Results: one case (one JSON line, the format of ChronologyHarness) per message of
# each set, from its log files, its expected result and the context the set names. The engine of the package folder is used only to read the custom
# data of the agent events as the collector stores it.
param([Parameter(Mandatory)][string]$PackageRoot, [Parameter(Mandatory)][string]$OutFile)
$ErrorActionPreference = 'Stop'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
Import-Module (Join-Path $PackageRoot 'ExchangeLogReport.psd1') -Force 3>$null
Initialize-ExlEngine -Root $PackageRoot
$inv = [Globalization.CultureInfo]::InvariantCulture
$fixtureRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'fixtures\Results'
$fields = 'date-time,client-ip,client-hostname,server-ip,server-hostname,source-context,connector-id,source,event-id,internal-message-id,message-id,network-message-id,recipient-address,recipient-status,total-bytes,recipient-count,related-recipient-address,reference,message-subject,sender-address,return-path,message-info,directionality,tenant-id,original-client-ip,original-server-ip,custom-data'.Split(',')
$removed = 'HARECEIVE', 'HADISCARD', 'HAREDIRECT', 'HAREDIRECTFAIL'
$ruleData = [ExchangeLogReport.Collector].GetMethod('RuleDataOf', [Reflection.BindingFlags]'NonPublic,Static')
function Get-Text { param($Value) if ([string]::IsNullOrEmpty($Value)) { $null } else { [string]$Value } }

$lines = [Collections.Generic.List[string]]::new()
foreach ($set in Get-ChildItem -LiteralPath $fixtureRoot -Directory | Sort-Object Name) {
    $expected = Get-Content -LiteralPath (Join-Path $set.FullName 'expected.json') -Raw | ConvertFrom-Json -Depth 30
    $context = $expected.context
    $events = [Collections.Generic.List[object]]::new()
    foreach ($server in Get-ChildItem -LiteralPath $set.FullName -Directory) {
        foreach ($f in Get-ChildItem -LiteralPath $server.FullName -Filter 'MSGTRK*.LOG' -File) {
            $n = 0
            foreach ($r in @([IO.File]::ReadAllLines($f.FullName) | Where-Object { $_ -and -not $_.StartsWith('#') } | ConvertFrom-Csv -Header $fields)) {
                $n++
                if ($r.'event-id' -in $removed) { continue }
                $ms = [DateTimeOffset]::Parse($r.'date-time', $inv, [Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeMilliseconds()
                $row = [object[]]::new(23)
                $row[0] = Get-Text $r.'message-id'; $row[1] = [long]$ms; $row[2] = $server.Name; $row[3] = Get-Text $r.'event-id'; $row[4] = Get-Text $r.source
                $row[5] = Get-Text $r.'internal-message-id'; $row[6] = Get-Text $r.'sender-address'; $row[7] = Get-Text $r.'recipient-address'; $row[8] = Get-Text $r.'recipient-status'
                $row[9] = [long]($r.'recipient-count' -as [long]); $row[10] = [long]($r.'total-bytes' -as [long]); $row[11] = Get-Text $r.'message-subject'
                $row[12] = Get-Text $r.'client-ip'; $row[13] = Get-Text $r.'client-hostname'; $row[14] = Get-Text $r.'server-hostname'; $row[15] = Get-Text $r.'connector-id'
                $row[16] = Get-Text $r.'source-context'; $row[17] = Get-Text $r.directionality; $row[18] = Get-Text $r.'related-recipient-address'; $row[19] = Get-Text $r.reference
                $row[20] = Get-Text $r.'server-ip'; $row[22] = $ruleData.Invoke($null, @([string]$r.'custom-data'))
                $events.Add([pscustomobject]@{ Row = $row; Key = "$($server.Name)|$($f.Name)|$('{0:D6}' -f $n)" })
            }
        }
    }
    foreach ($m in $expected.messages) {
        $mine = @($events | Where-Object { $_.Row[0] -ceq $m.messageId })
        if ($set.Name -eq 'i-no-message-id') { $internal = @($mine | ForEach-Object { $_.Row[5] }); $mine = @($events | Where-Object { $_.Row[0] -ceq $m.messageId -or ($null -eq $_.Row[0] -and $_.Row[5] -in $internal) }) }
        if ($mine.Count -eq 0) { continue }
        $ordered = @($mine | Sort-Object { $_.Row[1] }, { $_.Key })
        $rows = @($ordered | ForEach-Object { , $_.Row })
        $first = @($rows | Where-Object { $_[3] -eq 'RECEIVE' } | Select-Object -First 1)[0]
        $sessions = @()
        foreach ($s in @($expected.smtpSessions)) {
            if (-not $s -or -not $first) { continue }
            if (($s.linkedBy -eq 'exact' -and $s.linkedMessageId -ceq $m.messageId) -or ($s.linkedBy -eq 'ignoringCase' -and $s.linkedMessageId -ieq $m.messageId)) {
                $row = [object[]]::new(25)
                $row[0] = $m.messageId; $row[1] = [long]($first[1] - 100); $row[2] = [long]($first[1] + 300); $row[3] = 'EXCH01'; $row[4] = 'Receive'; $row[5] = 'FrontEnd'
                $row[6] = 'EXCH01\Default EXCH01'; $row[7] = '198.51.100.10:50000'; $row[8] = '10.20.0.11:25'; $row[9] = 'mx1.fabrikam.example'; $row[10] = 'TLS 1.2'
                $row[12] = 'partner@fabrikam.example'; $row[13] = [long]1; $row[14] = 'Accepted'
                $row[15] = "250 2.6.0 $($m.messageId) [InternalId=$($first[5]), Hostname=exch01.contoso.com] Queued mail for delivery"
                $row[17] = $s.sessionId; $row[23] = $first[5]; $row[24] = $first[7]
                $sessions += , $row
            }
        }
        $starts = @()
        if ($m.sendings -gt 0) {
            $entries = @($rows | Where-Object { ($_[3] -eq 'SUBMIT') -or ($_[3] -eq 'RECEIVE' -and $_[4] -eq 'SMTP' -and $_[13]) } | Sort-Object { $_[1] })
            if ($m.sendings -eq 1) { $starts = @($rows[0][1]) } elseif ($entries.Count -ge $m.sendings) { $starts = @($entries | Select-Object -Last $m.sendings | ForEach-Object { $_[1] }) }
        }
        $marks = 0
        $bits = @{ SeveralSendings = 1; DifferentMessages = 2; NotSure = 4; ContradictoryEvents = 8; CutInStorage = 16; SmtpLinkedIgnoringCase = 32 }
        foreach ($name in @($m.marks)) { if ($bits.ContainsKey([string]$name)) { $marks += $bits[[string]$name] } }
        $number = 0
        $sendingList = @(foreach ($start in $starts) {
            $number++
            [ordered]@{ number = $number; start = [long]$start; recipients = @(if ($number -eq @($starts).Count) { foreach ($rc in @($m.recipients)) { , @([string]$rc.address, [string]$rc.code) } }) }
        })
        $case = [ordered]@{
            id = "$($set.Name)#$($m.messageId)"
            events = @($rows | ForEach-Object { , $_ })
            sessions = @($sessions | ForEach-Object { , $_ })
            collected = @($context.collectedServers | ForEach-Object { [string]$_ })
            noRules = $false
            domains = @($context.internalDomains | ForEach-Object { [string]$_ })
            servers = @($context.collectedServers | ForEach-Object { [string]$_ })
            edge = @($context.edgeServers | ForEach-Object { [string]$_ })
            ruleName = $null
            result = [ordered]@{ code = [string]$m.code; family = [string]$m.family; marks = $marks; sendings = [int]$m.sendings; reportOf = $null; reportedBy = $null; sendingList = $sendingList }
        }
        $lines.Add(($case | ConvertTo-Json -Depth 12 -Compress))
    }
}
[IO.File]::WriteAllLines($OutFile, $lines, [Text.UTF8Encoding]::new($false))
"$($lines.Count) cases"
