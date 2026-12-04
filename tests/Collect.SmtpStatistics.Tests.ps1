#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
# Collection of the SMTP connections per hour (smtp_connection_hour) and of the TLS cipher (smtp_transaction.tls_detail): the counters against the
# reference of the mail fixture, a session counted once however it is read, the same figures with any number of parse threads and any file order,
# the three configuration keys, and the hostile text a TLS line can carry.

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root 3>$null
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    $script:Mail = Join-Path $PSScriptRoot 'fixtures\Mail'
    $script:Collector = [ExchangeLogReport.Collector]
    $script:Static = [Reflection.BindingFlags]'NonPublic,Static'
    $script:Header = @('#Software: Microsoft Exchange Server', '#Version: 15.0.0.0', '#Log-type: SMTP Receive Protocol Log', '#Date: 2026-11-19T08:00:00.000Z',
        '#Fields: date-time,connector-id,session-id,sequence-number,local-endpoint,remote-endpoint,event,data,context')

    # A configuration that reads the SMTP and tracking folders given, and nothing else. $Collection: key -> value text of the Collection section.
    function New-Setup {
        param([string]$Name, [string]$Receive, [string]$Send, [string]$Tracking, [hashtable]$Collection = @{}, [int]$Parallelism = 0, [int]$RetentionDays = 3650, [string]$Imap)
        $dir = Join-Path $TestDrive $Name
        [void][IO.Directory]::CreateDirectory($dir)
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $paths = @("Name = 'EXCH01'")
        if ($Receive) { $paths += "FrontEndReceivePath = '$Receive'" }
        if ($Send) { $paths += "FrontEndSendPath = '$Send'" }
        if ($Tracking) { $paths += "MessageTrackingPath = '$Tracking'" }
        if ($Imap) { $paths += "ImapLogPath = '$Imap'" }
        $servers = "Servers = @(`r`n        @{ $($paths -join '; ') }`r`n    )"
        $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', $servers.Replace('$', '$$'))
        foreach ($k in 'HttpProxy', 'IisFrontEnd', 'MapiBackEnd', 'EasBackEnd', 'QueueLog', 'ConnectivityLog') { $text = [regex]::Replace($text, "(?m)^(\s+$k\s+= )\`$true", '${1}$false') }
        if (-not $Receive) { $text = [regex]::Replace($text, '(?m)^(\s+SmtpReceive\s+= )\$true', '${1}$false') }
        if (-not $Send) { $text = [regex]::Replace($text, '(?m)^(\s+SmtpSend\s+= )\$true', '${1}$false') }
        if (-not $Tracking) { $text = [regex]::Replace($text, '(?m)^(\s+MessageTracking\s+= )\$true', '${1}$false') }
        if ($Imap) { $text = [regex]::Replace($text, '(?m)^(\s+PopImap\s+= )\$false', '${1}$true') }
        $text = $text.Replace("TransportRoles  = @('FrontEnd', 'Hub', 'Mailbox')", "TransportRoles  = @('FrontEnd')")
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'")
        $text = $text.Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0').Replace('BackfillDays           = 14', 'BackfillDays           = 365').Replace('RetentionDays       = 60', "RetentionDays       = $RetentionDays")
        $text = $text.Replace('Parallelism            = 0', "Parallelism            = $Parallelism")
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
    function Format-Rows($Rows) { foreach ($row in $Rows) { $row -join '|' } }

    # The connection counters as text lines, in key order.
    function Get-Connections($Settings) {
        @((Read-Rows $Settings 'SELECT hour_ms,server,direction,role,connector,tls,outcome,n FROM smtp_connection_hour ORDER BY hour_ms,server,direction,role,connector,tls,outcome') | ForEach-Object { $_ -join '|' })
    }

    # A copy of the mail fixture whose files are closed (last written long ago), in the folders the configuration reads.
    function Copy-MailFixture([string]$Name) {
        $to = Join-Path $TestDrive "$Name-logs"
        Copy-Item (Join-Path $script:Mail 'EXCH01') $to -Recurse
        $old = [datetime]::new(2026, 11, 19, 12, 0, 0, [DateTimeKind]::Utc)
        Get-ChildItem $to -Recurse -File | ForEach-Object { $_.LastWriteTimeUtc = $old }
        return [pscustomobject]@{ Receive = "$to\FrontEnd\ProtocolLog\SmtpReceive"; Send = "$to\FrontEnd\ProtocolLog\SmtpSend"; Tracking = "$to\MessageTracking" }
    }

    function Get-IsoTime([datetime]$Time) { $Time.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $script:Inv) }

    # The lines of one SMTP session. -Mail: transactions accepted; -Refuse: one transaction refused at RCPT; -Open: no end line; -NoPlus: no connect line.
    function New-SessionLines {
        param([string]$Id, [datetime]$Start, [string]$Connector = 'EXCH01\Default EXCH01', [string]$Tls = '', [int]$Mail = 0, [switch]$Refuse, [switch]$Open, [switch]$NoPlus, [string]$Remote = '198.51.100.10:50001', [string]$TlsText = '')
        $lines = [Collections.Generic.List[string]]::new()
        $state = @{ At = $Start; Seq = 0 }
        $add = {
            param([string]$Event, [string]$Data, [string]$Context = '')
            if ($Data -match '[,"]') { $Data = '"' + $Data.Replace('"', '""') + '"' }
            if ($Context -match '[,"]') { $Context = '"' + $Context.Replace('"', '""') + '"' }
            $lines.Add(('{0},{1},{2},{3},10.20.0.11:25,{4},{5},{6},{7}' -f (Get-IsoTime $state.At), $Connector, $Id, $state.Seq, $Remote, $Event, $Data, $Context))
            $state.Seq++
            $state.At = $state.At.AddMilliseconds(30)
        }
        if (-not $NoPlus) { & $add '+' '' }
        & $add '>' '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready'
        & $add '<' 'EHLO mx1.fabrikam.example'
        if ($Tls) {
            & $add '<' 'STARTTLS'
            & $add '>' '220 2.0.0 SMTP server ready'
            if ($TlsText) { & $add '*' '' $TlsText }
            elseif ($Tls -ne 'STARTTLS') {
                $version = $Tls.Replace('TLS ', '').Replace('.', '_')
                & $add '*' '' "TLS protocol SP_PROT_TLS$($version)_SERVER negotiation succeeded using bulk encryption algorithm CALG_AES_256 with strength 256 bits, MAC hash algorithm CALG_SHA_384 with strength 384 bits and key exchange algorithm CALG_ECDH_EPHEM with strength 384 bits"
            }
        }
        for ($i = 1; $i -le $Mail; $i++) {
            & $add '<' 'MAIL FROM:<bob@fabrikam.example> SIZE=1024'
            & $add '>' '250 2.1.0 Sender OK'
            & $add '<' 'RCPT TO:<alice@contoso.com>'
            & $add '>' '250 2.1.5 Recipient OK'
            & $add '<' 'BDAT 1024 LAST'
            & $add '>' "250 2.6.0 <$Id.$i@fabrikam.example> [InternalId=$($i)00, Hostname=exch01.contoso.com] 1024 bytes in 0.100, 10.000 KB/sec Queued mail for delivery"
        }
        if ($Refuse) {
            & $add '<' 'MAIL FROM:<spam@fabrikam.example> SIZE=1024'
            & $add '>' '250 2.1.0 Sender OK'
            & $add '<' 'RCPT TO:<someone@northwind.example>'
            & $add '>' '550 5.7.1 Unable to relay'
        }
        if (-not $Open) {
            & $add '<' 'QUIT'
            & $add '>' '221 2.0.0 Service closing transmission channel'
            & $add '-' '' 'Local'
        }
        return $lines.ToArray()
    }

    function Write-SmtpLog([string]$Folder, [string]$Name, [string[]]$Lines, [switch]$Closed) {
        [void][IO.Directory]::CreateDirectory($Folder)
        $path = Join-Path $Folder $Name
        [IO.File]::WriteAllText($path, (($script:Header + $Lines) -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        if ($Closed) { (Get-Item $path).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(-2) }
        return $path
    }

    function Add-SmtpLines([string]$Path, [string[]]$Lines) { [IO.File]::AppendAllText($Path, ($Lines -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false)) }

    # Test sessions need the transaction rows too: this is the whole reference of a set of sessions: outcome by session id.
    function Get-Outcomes($Settings) {
        $table = @{}
        $rows = Read-Rows $Settings 'SELECT outcome,SUM(n) FROM smtp_connection_hour GROUP BY outcome'
        foreach ($row in $rows) { $table[[int]$row[0]] = [long]$row[1] }
        return $table
    }

    # The counters the mail fixture must give, from its reference file: a session that carried mail counts 1, a session that carried none counts 2,
    # and a STARTTLS without negotiation line has the version "STARTTLS".
    function Get-ExpectedConnections {
        $expected = Get-Content (Join-Path $script:Mail 'expected.json') -Raw | ConvertFrom-Json -Depth 40
        $table = @{}
        foreach ($s in $expected.sessions) {
            $outcome = [int]$s.outcome
            $version = [string]$s.tlsVersion
            $start = [datetime]::Parse([string]$s.startUtc, $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal)
            $hour = [DateTimeOffset]::new($start.Date.AddHours($start.Hour), [TimeSpan]::Zero).ToUnixTimeMilliseconds()
            $direction = if ($s.log -eq 'SmtpReceive') { 'Receive' } else { 'Send' }
            $key = "$hour|EXCH01|$direction|FrontEnd|$($s.connector)|$version|$outcome"
            $table[$key] = 1 + [long]$(if ($table.ContainsKey($key)) { $table[$key] } else { 0 })
        }
        return $table
    }
}

Describe 'SMTP connections per hour' {
    BeforeAll {
        $script:Fixture = Copy-MailFixture 'mail'
        $script:Settings = New-Setup -Name 'mail' -Receive $script:Fixture.Receive -Send $script:Fixture.Send -Tracking $script:Fixture.Tracking
        $script:First = Invoke-Collect $script:Settings
    }

    It 'counts every session of the mail fixture by hour, direction, connector, TLS version and outcome' {
        $expected = Get-ExpectedConnections
        $actual = @{}
        $rows = Read-Rows $script:Settings 'SELECT hour_ms,server,direction,role,connector,tls,outcome,n FROM smtp_connection_hour'
        foreach ($row in $rows) { $actual[($row[0..6] -join '|')] = [long]$row[7] }
        ($actual.Keys | Sort-Object) | Should -Be ($expected.Keys | Sort-Object)
        foreach ($k in $expected.Keys) { $actual[$k] | Should -Be $expected[$k] -Because $k }
    }

    It 'counts the sessions that carried no mail as well as those that did' {
        $outcomes = Get-Outcomes $script:Settings
        $outcomes[1] | Should -Be 14
        $outcomes[2] | Should -Be 9
        $outcomes[3] | Should -BeNullOrEmpty
        $outcomes[4] | Should -BeNullOrEmpty
        (Read-Value $script:Settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 23
    }

    It 'still reports the connections without a message as noise, with the same counts' {
        $script:First.NoiseReasons['Connection without message (198.51.100.34)'] | Should -BeGreaterThan 0
        $script:First.NoiseReasons['Connection without message (198.51.100.35)'] | Should -BeGreaterThan 0
        $script:First.NoiseReasons['Connection without message (198.51.100.30)'] | Should -BeNullOrEmpty
        $script:First.NoiseReasons['Connection without message (198.51.100.36)'] | Should -BeNullOrEmpty
    }

    It 'counts a session once however often the file is read again' {
        $before = Get-Connections $script:Settings
        $again = Invoke-Collect $script:Settings
        $again.Lines | Should -Be 0
        (Get-Connections $script:Settings) | Should -Be $before
    }

    It 'adds the counters to those of an earlier collection' {
        $path = Write-SmtpLog -Folder $script:Fixture.Receive -Name 'RECV2026111912-1.LOG' -Lines (New-SessionLines -Id '08DE0000000009A1' -Start ([datetime]::new(2026, 11, 19, 8, 5, 0, [DateTimeKind]::Utc)) -Tls 'TLS 1.2' -Mail 1) -Closed
        (Get-Item $path).LastWriteTimeUtc = [datetime]::new(2026, 11, 19, 12, 30, 0, [DateTimeKind]::Utc)
        $before = (Read-Value $script:Settings 'SELECT SUM(n) FROM smtp_connection_hour')
        [void](Invoke-Collect $script:Settings)
        (Read-Value $script:Settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be ($before + 1)
        (Read-Value $script:Settings "SELECT n FROM smtp_connection_hour WHERE hour_ms=$([DateTimeOffset]::new(2026, 11, 19, 8, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()) AND direction='Receive' AND tls='TLS 1.2' AND outcome=1 AND connector='EXCH01\Default EXCH01'") | Should -Be 2
    }
}

Describe 'A session is counted once' {
    It 'counts the sessions that ended after a session that is still open only when the position moves beyond them' {
        $folder = Join-Path $TestDrive 'active-logs'
        $now = [datetime]::UtcNow.AddMinutes(-30)
        $x = New-SessionLines -Id 'AAAA000000000001' -Start $now -Mail 1 -Open
        $y = New-SessionLines -Id 'AAAA000000000002' -Start $now.AddMinutes(1) -Mail 1
        $z = New-SessionLines -Id 'AAAA000000000003' -Start $now.AddMinutes(2) -Tls 'TLS 1.3' -Mail 2
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines ($x + $y + $z)
        $settings = New-Setup -Name 'active' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_connection_hour') | Should -Be 0
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_transaction') | Should -Be 3
        # The first session ends: the next read starts at its first line and counts all three.
        Add-SmtpLines $path @(
            ('{0},EXCH01\Default EXCH01,AAAA000000000001,90,10.20.0.11:25,198.51.100.10:50001,<,QUIT,' -f (Get-IsoTime $now.AddMinutes(3))),
            ('{0},EXCH01\Default EXCH01,AAAA000000000001,91,10.20.0.11:25,198.51.100.10:50001,-,,Local' -f (Get-IsoTime $now.AddMinutes(3).AddMilliseconds(30))))
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_transaction') | Should -Be 4
    }

    It 'counts the sessions before an open session at once and the open session at the read that sees its end' {
        $folder = Join-Path $TestDrive 'active2-logs'
        $now = [datetime]::UtcNow.AddMinutes(-30)
        $a = New-SessionLines -Id 'BBBB000000000001' -Start $now -Mail 1
        $b = New-SessionLines -Id 'BBBB000000000002' -Start $now.AddMinutes(1)
        $c = New-SessionLines -Id 'BBBB000000000003' -Start $now.AddMinutes(2) -Mail 1 -Open
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines ($a + $b + $c)
        $settings = New-Setup -Name 'active2' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 2
        Add-SmtpLines $path @(('{0},EXCH01\Default EXCH01,BBBB000000000003,90,10.20.0.11:25,198.51.100.10:50001,-,,Local' -f (Get-IsoTime $now.AddMinutes(3))))
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
    }

    It 'counts the lines, the kept lines and the noise of the sessions that start after an open session once however often the file is read' {
        $folder = Join-Path $TestDrive 'lines-logs'
        $now = [datetime]::UtcNow.AddMinutes(-30)
        $a = New-SessionLines -Id 'GGGG000000000001' -Start $now -Mail 1 -Open
        $b = New-SessionLines -Id 'GGGG000000000002' -Start $now.AddMinutes(1) -Mail 1
        $c = New-SessionLines -Id 'GGGG000000000003' -Start $now.AddMinutes(2)
        $d = New-SessionLines -Id 'GGGG000000000004' -Start $now.AddMinutes(3) -Mail 1
        $end = { param($Id, $Minutes) ('{0},EXCH01\Default EXCH01,{1},90,10.20.0.11:25,198.51.100.10:50001,-,,Local' -f (Get-IsoTime $now.AddMinutes($Minutes)), $Id) }
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines ($a + $b + $c + $d)
        $settings = New-Setup -Name 'lines' -Receive $folder
        $reads = @(Invoke-Collect $settings)
        $reads += Invoke-Collect $settings
        Add-SmtpLines $path @(& $end 'GGGG000000000001' 4)
        $reads += Invoke-Collect $settings
        $reads += Invoke-Collect $settings
        # The same final file read once, from nothing.
        $control = New-Setup -Name 'lines-control' -Receive (Join-Path $TestDrive 'lines-control-logs')
        [void](Write-SmtpLog -Folder (Join-Path $TestDrive 'lines-control-logs') -Name 'RECV2026112001-1.LOG' -Lines ($a + $b + $c + $d + @(& $end 'GGGG000000000001' 4)) -Closed)
        $once = Invoke-Collect $control
        $counters = 'SELECT kind,lines,kept,noise FROM source_file ORDER BY kind'
        $noise = 'SELECT reason,SUM(lines) FROM noise GROUP BY reason ORDER BY reason'
        (Format-Rows (Read-Rows $settings $counters)) | Should -Be (Format-Rows (Read-Rows $control $counters))
        (Format-Rows (Read-Rows $settings $noise)) | Should -Be (Format-Rows (Read-Rows $control $noise))
        ($reads | Measure-Object Lines -Sum).Sum | Should -Be $once.Lines
        ($reads | Measure-Object Kept -Sum).Sum | Should -Be $once.Kept
        ($reads | Measure-Object Noise -Sum).Sum | Should -Be $once.Noise
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_transaction') | Should -Be (Read-Value $control 'SELECT COUNT(*) FROM smtp_transaction')
    }

    It 'counts the last lines of a session that ends after a session that started later is open once, however often the file is read' {
        $folder = Join-Path $TestDrive 'straddle-logs'
        $now = [datetime]::UtcNow.AddMinutes(-30)
        # The first session ends after the second one started; the second is still open at the end of the file. The last three lines of the first (QUIT, the answer, the end of the
        # session) are in the part of the file that the next read starts at, with the lines of the second.
        $a = New-SessionLines -Id 'HHHH000000000001' -Start $now -Mail 1
        $b = New-SessionLines -Id 'HHHH000000000002' -Start $now.AddMilliseconds(255) -Mail 1 -Open
        $merged = @(($a + $b) | Sort-Object { $_.Substring(0, 24) })
        $end = ('{0},EXCH01\Default EXCH01,HHHH000000000002,90,10.20.0.11:25,198.51.100.10:50001,-,,Local' -f (Get-IsoTime $now.AddMinutes(3)))
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines $merged
        $settings = New-Setup -Name 'straddle' -Receive $folder
        $reads = @(Invoke-Collect $settings)
        $kept = "SELECT value FROM metadata WHERE key LIKE 'smtp_straddle:%'"
        (Read-Value $settings $kept) | Should -Be 'HHHH000000000001'
        $reads += Invoke-Collect $settings
        (Read-Value $settings $kept) | Should -Be 'HHHH000000000001'
        Add-SmtpLines $path @($end)
        $reads += Invoke-Collect $settings
        $reads += Invoke-Collect $settings
        (Read-Value $settings "SELECT COUNT(*) FROM metadata WHERE key LIKE 'smtp_straddle:%'") | Should -Be 0
        # The same final file read once, from nothing.
        $control = New-Setup -Name 'straddle-control' -Receive (Join-Path $TestDrive 'straddle-control-logs')
        [void](Write-SmtpLog -Folder (Join-Path $TestDrive 'straddle-control-logs') -Name 'RECV2026112001-1.LOG' -Lines ($merged + @($end)) -Closed)
        $once = Invoke-Collect $control
        $counters = 'SELECT kind,lines,kept,noise FROM source_file ORDER BY kind'
        $noise = 'SELECT reason,SUM(lines) FROM noise GROUP BY reason ORDER BY reason'
        (Format-Rows (Read-Rows $settings $counters)) | Should -Be (Format-Rows (Read-Rows $control $counters))
        (Format-Rows (Read-Rows $settings $noise)) | Should -Be (Format-Rows (Read-Rows $control $noise))
        ($reads | Measure-Object Lines -Sum).Sum | Should -Be $once.Lines
        ($reads | Measure-Object Kept -Sum).Sum | Should -Be $once.Kept
        ($reads | Measure-Object Noise -Sum).Sum | Should -Be $once.Noise
    }

    It 'remembers at most the sessions that the limit allows, counts the others as before and says so once' {
        $folder = Join-Path $TestDrive 'straddle-cap-logs'
        $now = [datetime]::UtcNow.AddMinutes(-30)
        $count = 1030
        $line = { param([int]$Index, [string]$Id, [string]$Event, [string]$Data, [string]$Context = '') ('{0},EXCH01\Default EXCH01,{1},{2},10.20.0.11:25,198.51.100.10:50001,{3},{4},{5}' -f (Get-IsoTime $now.AddMilliseconds($Index)), $Id, $Index, $Event, $Data, $Context) }
        $lines = [Collections.Generic.List[string]]::new()
        $index = 0
        foreach ($i in 1..$count) { $id = 'JJJJ{0:D12}' -f $i; $lines.Add((& $line ($index++) $id '+' '')); $lines.Add((& $line ($index++) $id '>' '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready')); $lines.Add((& $line ($index++) $id '<' 'EHLO mx1.fabrikam.example')) }
        $lines.Add((& $line ($index++) 'JJJJ000000000000' '+' ''))
        $lines.Add((& $line ($index++) 'JJJJ000000000000' '>' '220 exch01.contoso.com Microsoft ESMTP MAIL Service ready'))
        foreach ($i in 1..$count) { $id = 'JJJJ{0:D12}' -f $i; $lines.Add((& $line ($index++) $id '<' 'QUIT')); $lines.Add((& $line ($index++) $id '>' '221 2.0.0 Service closing transmission channel')); $lines.Add((& $line ($index++) $id '-' '' 'Local')) }
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines $lines.ToArray()
        $settings = New-Setup -Name 'straddle-cap' -Receive $folder
        $toolLog = Join-Path $TestDrive 'straddle-cap-tool'
        [void](& (Get-Module ExchangeLogReport) { param($d) Start-ExlLog -Directory $d } $toolLog)
        try {
            $first = Invoke-Collect $settings
            $stored = Read-Value $settings "SELECT value FROM metadata WHERE key LIKE 'smtp_straddle:%'"
            $second = Invoke-Collect $settings
            # The session that was open ends: the next read counts what it left, and the sessions that were not remembered are counted again.
            Add-SmtpLines $path @(& $line ($index++) 'JJJJ000000000000' '-' '' 'Local')
            $third = Invoke-Collect $settings
        }
        finally { & (Get-Module ExchangeLogReport) { Stop-ExlLog } }
        $text = [IO.File]::ReadAllText((Get-ChildItem -LiteralPath $toolLog -Filter '*.log')[0].FullName)
        ([regex]::Matches($text, 'were not remembered')).Count | Should -Be 1
        $text | Should -Match '6 session\(s\) that end after a session that is still open were not remembered \(the limit is 1024\)'
        ($stored -split "`n").Count | Should -Be 1024
        $lines.Add((& $line ($index - 1) 'JJJJ000000000000' '-' '' 'Local'))
        $control = New-Setup -Name 'straddle-cap-control' -Receive (Join-Path $TestDrive 'straddle-cap-control-logs')
        [void](Write-SmtpLog -Folder (Join-Path $TestDrive 'straddle-cap-control-logs') -Name 'RECV2026112001-1.LOG' -Lines $lines.ToArray() -Closed)
        $once = Invoke-Collect $control
        # Six sessions were not remembered: their three last lines are counted again, as a session of their own; the 1024 others are not.
        ($first.Noise + $second.Noise + $third.Noise) | Should -Be ($once.Noise + 6 * 3)
    }

    It 'counts a session that continues in the next file once' {
        $folder = Join-Path $TestDrive 'twofiles-logs'
        $now = [datetime]::UtcNow.AddMinutes(-90)
        $whole = New-SessionLines -Id 'CCCC000000000001' -Start $now -Mail 1
        $cut = $whole.Count - 3
        [void](Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines $whole[0..($cut - 1)] -Closed)
        [void](Write-SmtpLog -Folder $folder -Name 'RECV2026112002-1.LOG' -Lines $whole[$cut..($whole.Count - 1)] -Closed)
        $settings = New-Setup -Name 'twofiles' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 1
    }

    It 'counts a session that was never closed once, when its file is closed' {
        $folder = Join-Path $TestDrive 'never-logs'
        $now = [datetime]::UtcNow.AddMinutes(-90)
        [void](Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines (New-SessionLines -Id 'DDDD000000000001' -Start $now -Open) -Closed)
        $settings = New-Setup -Name 'never' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 1
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 1
    }

    It 'does not count again the sessions of a file that was replaced by a shorter one and is read from its start' {
        $folder = Join-Path $TestDrive 'shrunk-logs'
        $now = [datetime]::UtcNow.AddHours(-3)
        $a = New-SessionLines -Id 'FFFF000000000001' -Start $now -Mail 1
        $b = New-SessionLines -Id 'FFFF000000000002' -Start $now.AddMinutes(1) -Mail 1
        $c = New-SessionLines -Id 'FFFF000000000003' -Start $now.AddMinutes(2)
        $name = 'RECV2026112001-1.LOG'
        $path = Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b + $c) -Closed
        $settings = New-Setup -Name 'shrunk' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        # The file is written again with its first two sessions only: it is shorter than its read position, so it is read from its start.
        [void](Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b) -Closed)
        $again = Invoke-Collect $settings
        $again.Bytes | Should -BeGreaterThan 0
        $again.Lines | Should -Be 0
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        # A session written after that is a new one.
        Add-SmtpLines $path (New-SessionLines -Id 'FFFF000000000004' -Start $now.AddMinutes(5) -Mail 1)
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 4
    }

    It 'does not count the sessions twice when a shortened file grows back with the same sessions' {
        $folder = Join-Path $TestDrive 'regrown-logs'
        $now = [datetime]::UtcNow.AddHours(-3)
        $a = New-SessionLines -Id 'DDDD000000000001' -Start $now -Mail 1
        $b = New-SessionLines -Id 'DDDD000000000002' -Start $now.AddMinutes(1) -Mail 1
        $c = New-SessionLines -Id 'DDDD000000000003' -Start $now.AddMinutes(2) -Mail 1
        $name = 'RECV2026112001-1.LOG'
        [void](Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b + $c) -Closed)
        $settings = New-Setup -Name 'regrown' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        [void](Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b) -Closed)
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        [void](Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b + $c) -Closed)
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        $path = Join-Path $folder $name
        Add-SmtpLines $path (New-SessionLines -Id 'DDDD000000000004' -Start $now.AddMinutes(5) -Mail 1)
        (Get-Item $path).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(-2)
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 4
    }

    It 'does not count the sessions twice when a file is replaced by a new one of the same name that is already longer' {
        $folder = Join-Path $TestDrive 'replaced-logs'
        $now = [datetime]::UtcNow.AddHours(-3)
        $a = New-SessionLines -Id 'CCCC000000000001' -Start $now -Mail 1
        $b = New-SessionLines -Id 'CCCC000000000002' -Start $now.AddMinutes(1) -Mail 1
        $c = New-SessionLines -Id 'CCCC000000000003' -Start $now.AddMinutes(2) -Mail 1
        $d = New-SessionLines -Id 'CCCC000000000004' -Start $now.AddMinutes(3) -Mail 2
        $name = 'RECV2026112001-1.LOG'
        $path = Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b + $c) -Closed
        $settings = New-Setup -Name 'replaced' -Receive $folder
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 3
        Remove-Item -LiteralPath $path
        $path = Write-SmtpLog -Folder $folder -Name $name -Lines ($a + $b + $c + $d) -Closed
        (Get-Item $path).CreationTimeUtc = [datetime]::UtcNow
        (Get-Item $path).Length | Should -BeGreaterThan 0
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 4
        # The lines of the sessions the file had are not counted again, those of the new session are.
        $control = New-Setup -Name 'replaced-control' -Receive (Join-Path $TestDrive 'replaced-control-logs')
        [void](Write-SmtpLog -Folder (Join-Path $TestDrive 'replaced-control-logs') -Name $name -Lines ($a + $b + $c + $d) -Closed)
        [void](Invoke-Collect $control)
        (Format-Rows (Read-Rows $settings 'SELECT kind,lines,kept,noise FROM source_file')) | Should -Be (Format-Rows (Read-Rows $control 'SELECT kind,lines,kept,noise FROM source_file'))
    }

    It 'stores no row twice and counts nothing twice when a copied log whose creation time is later than its last write is read again from its start' {
        $folder = Join-Path $TestDrive 'copied-logs'
        $now = [datetime]::UtcNow.AddHours(-3)
        $lines = (New-SessionLines -Id 'BBBB000000000001' -Start $now -Mail 2 -Tls 'TLS 1.2') + (New-SessionLines -Id 'BBBB000000000002' -Start $now.AddMinutes(1) -Mail 1) + (New-SessionLines -Id 'BBBB000000000003' -Start $now.AddMinutes(2) -Refuse)
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines $lines -Closed
        $settings = New-Setup -Name 'copied' -Receive $folder
        $firstRead = Invoke-Collect $settings
        $snapshot = {
            param($Settings)
            @('SELECT COUNT(*) FROM smtp_transaction', 'SELECT COUNT(*) FROM smtp_auth_fragment', 'SELECT SUM(n) FROM smtp_connection_hour', 'SELECT COUNT(*) FROM smtp_tls_hour',
              'SELECT SUM(n) FROM smtp_tls_hour', 'SELECT SUM(n) FROM smtp_client_hour', 'SELECT COUNT(*) FROM message_rollup', 'SELECT SUM(smtp_in + smtp_out + smtp_rejected) FROM mail_flow_hour') |
                ForEach-Object { $v = $null; try { $v = Read-Value $Settings $_ } catch { $v = 'n/a' }; "$_ = $v" }
        }
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_transaction') | Should -BeGreaterThan 0
        # The file grows, and now looks copied: created after the last write the database knows. It is read again from its start.
        $extra = New-SessionLines -Id 'BBBB000000000004' -Start $now.AddMinutes(5) -Mail 1
        Add-SmtpLines $path $extra
        (Get-Item $path).CreationTimeUtc = [datetime]::UtcNow.AddMinutes(-90)
        (Get-Item $path).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(-1)
        $again = Invoke-Collect $settings
        $again.Bytes | Should -Be (Get-Item $path).Length
        # The same log read once, from nothing, gives the same figures: nothing was stored or counted twice.
        $control = New-Setup -Name "copied-control" -Receive (Join-Path $TestDrive "copied-control-logs")
        [void](Write-SmtpLog -Folder (Join-Path $TestDrive 'copied-control-logs') -Name 'RECV2026112001-1.LOG' -Lines ($lines + $extra) -Closed)
        $once = Invoke-Collect $control
        (@(& $snapshot $settings) + @(Get-Connections $settings)) | Should -Be (@(& $snapshot $control) + @(Get-Connections $control))
        # The lines, the kept lines and the noise of the sessions the file had are not counted again.
        ($firstRead.Lines + $again.Lines) | Should -Be $once.Lines
        $counters = 'SELECT kind,lines,kept,noise FROM source_file ORDER BY kind'
        (Format-Rows (Read-Rows $settings $counters)) | Should -Be (Format-Rows (Read-Rows $control $counters))
        $noise = 'SELECT reason,SUM(lines) FROM noise GROUP BY reason ORDER BY reason'
        (Format-Rows (Read-Rows $settings $noise)) | Should -Be (Format-Rows (Read-Rows $control $noise))
    }

    It 'does not count a session older than the retention' {
        $folder = Join-Path $TestDrive 'old-logs'
        $old = [datetime]::UtcNow.AddDays(-100)
        [void](Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines ((New-SessionLines -Id 'EEEE000000000001' -Start $old -Mail 1) + (New-SessionLines -Id 'EEEE000000000002' -Start ([datetime]::UtcNow.AddHours(-3)) -Mail 1)) -Closed)
        $settings = New-Setup -Name 'old' -Receive $folder -RetentionDays 60
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 1
    }
}

Describe 'The lines of an IMAP log are counted once' {
    It 'counts the lines, the kept lines and the noise of a log read again while a connection is open once however often it is read' {
        $folder = Join-Path $TestDrive 'imap-logs'
        $now = [datetime]::UtcNow.AddMinutes(-30)
        $at = { param($Seconds) Get-IsoTime $now.AddSeconds($Seconds) }
        $ok = '"R=OK;Msg=""Proxy:EXCH01.contoso.test:1993:SSL;ProxySuccess"""'
        $fields = '#Fields: dateTime,sessionId,seqNumber,sIp,cIp,user,duration,rqsize,rpsize,command,parameters,context,puid'
        $head = @('#Software: Microsoft Exchange Server', '#Log-type: IMAP4 Protocol Log', $fields)
        $open = @(
            "$(& $at 0),00000000000000A1,0,10.0.0.1:993,10.1.1.90:51001,,1,0,53,OpenSession,,,"
            "$(& $at 1),00000000000000A1,1,10.0.0.1:993,10.1.1.90:51001,gina,20,40,24,login,gina@contoso.test *****,$ok,"
            'not a log line'
            "$(& $at 2),00000000000000A2,0,10.0.0.1:993,10.1.1.91:51002,,1,0,53,OpenSession,,,"
            "$(& $at 3),00000000000000A2,1,10.0.0.1:993,10.1.1.91:51002,hank,20,40,24,login,hank@contoso.test *****,$ok,"
            "$(& $at 4),00000000000000A2,2,10.0.0.1:993,10.1.1.91:51002,hank,0,61,458,CloseSession,,,"
            "$(& $at 5),00000000000000A3,0,10.0.0.1:993,10.1.1.92:51003,,1,0,53,OpenSession,,,"
            "$(& $at 6),00000000000000A3,1,10.0.0.1:993,10.1.1.92:51003,,0,0,0,CloseSession,,,")
        $close = "$(& $at 7),00000000000000A1,2,10.0.0.1:993,10.1.1.90:51001,gina,0,61,458,CloseSession,,,"
        $name = 'IMAP42026100108-1.LOG'
        $path = Write-SmtpLog -Folder $folder -Name $name -Lines $open
        [IO.File]::WriteAllText($path, (($head + $open) -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        $settings = New-Setup -Name 'imap' -Imap $folder
        $reads = @(Invoke-Collect $settings)
        $reads += Invoke-Collect $settings
        Add-SmtpLines $path @($close)
        $reads += Invoke-Collect $settings
        $reads += Invoke-Collect $settings
        $controlFolder = Join-Path $TestDrive 'imap-control-logs'
        $controlPath = Write-SmtpLog -Folder $controlFolder -Name $name -Lines @() -Closed
        [IO.File]::WriteAllText($controlPath, (($head + $open + $close) -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($false))
        (Get-Item $controlPath).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(-2)
        $control = New-Setup -Name 'imap-control' -Imap $controlFolder
        $once = Invoke-Collect $control
        $counters = 'SELECT kind,lines,kept,noise FROM source_file ORDER BY kind'
        $noise = 'SELECT reason,SUM(lines) FROM noise GROUP BY reason ORDER BY reason'
        (Format-Rows (Read-Rows $settings $counters)) | Should -Be (Format-Rows (Read-Rows $control $counters))
        (Format-Rows (Read-Rows $settings $noise)) | Should -Be (Format-Rows (Read-Rows $control $noise))
        ($reads | Measure-Object Lines -Sum).Sum | Should -Be $once.Lines
        ($reads | Measure-Object Kept -Sum).Sum | Should -Be $once.Kept
        ($reads | Measure-Object Noise -Sum).Sum | Should -Be $once.Noise
        $once.Kept | Should -BeGreaterThan 0
        $once.Noise | Should -BeGreaterThan 5
    }
}

Describe 'The same figures whatever the threads and the file order' {
    BeforeAll {
        # Twelve files, the sessions spread over them; the second tree names the same files in the opposite order.
        $script:Base = [datetime]::UtcNow.Date.AddDays(-2)
        function New-Tree([string]$Name, [bool]$Reverse) {
            $folder = Join-Path $TestDrive "$Name-logs"
            for ($i = 0; $i -lt 12; $i++) {
                $lines = @()
                for ($j = 0; $j -lt 6; $j++) {
                    $at = $script:Base.AddHours($i).AddMinutes($j * 7)
                    $kind = ($i + $j) % 4
                    $tls = @('', 'TLS 1.2', 'TLS 1.3', 'STARTTLS')[$kind]
                    $lines += New-SessionLines -Id ('F{0:D3}{1:D3}000000000' -f $i, $j) -Start $at -Tls $tls -Mail $(if ($j % 3 -eq 0) { 0 } else { 1 }) -Refuse:($j % 5 -eq 0) -Connector $(if ($j % 2) { 'EXCH01\Default EXCH01' } else { 'EXCH01\Client Frontend EXCH01' })
                }
                $index = if ($Reverse) { 11 - $i } else { $i }
                [void](Write-SmtpLog -Folder $folder -Name ('RECV202611{0:D2}{1:D2}-1.LOG' -f 10, $index) -Lines $lines -Closed)
            }
            return $folder
        }
        $script:TreeA = New-Tree 'a' $false
        $script:TreeB = New-Tree 'b' $true
    }

    It 'gives the same counters with one parse thread and with eight' {
        $one = New-Setup -Name 'threads1' -Receive $script:TreeA -Parallelism 2
        $eight = New-Setup -Name 'threads8' -Receive $script:TreeA -Parallelism 8
        [void](Invoke-Collect $one); [void](Invoke-Collect $eight)
        $a = Get-Connections $one
        $a.Count | Should -BeGreaterThan 10
        (Get-Connections $eight) | Should -Be $a
        (Read-Value $one 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 72
    }

    It 'gives the same counters when the files come in another order' {
        $a = New-Setup -Name 'orderA' -Receive $script:TreeA -Parallelism 4
        $b = New-Setup -Name 'orderB' -Receive $script:TreeB -Parallelism 4
        [void](Invoke-Collect $a); [void](Invoke-Collect $b)
        (Get-Connections $b) | Should -Be (Get-Connections $a)
    }

    It 'gives the same counters under the French culture' {
        $previous = [Threading.Thread]::CurrentThread.CurrentCulture
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
        try {
            $fr = New-Setup -Name 'french' -Receive $script:TreeA -Parallelism 3
            [void](Invoke-Collect $fr)
            $reference = New-Setup -Name 'threads2' -Receive $script:TreeA -Parallelism 2
            [void](Invoke-Collect $reference)
            (Get-Connections $fr) | Should -Be (Get-Connections $reference)
            (Read-Rows $fr 'SELECT DISTINCT tls_detail FROM smtp_transaction WHERE tls_detail IS NOT NULL')[0][0] | Should -Be 'cipher=CALG_AES_256;bits=256;kex=CALG_ECDH_EPHEM;hash=CALG_SHA_384'
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    }
}

Describe 'TLS detail of a session' {
    BeforeAll {
        $script:Fixture = Copy-MailFixture 'tls'
        $script:Settings = New-Setup -Name 'tls' -Receive $script:Fixture.Receive -Send $script:Fixture.Send -Tracking $script:Fixture.Tracking
        [void](Invoke-Collect $script:Settings)
        $script:Expected = Get-Content (Join-Path $script:Mail 'expected.json') -Raw | ConvertFrom-Json -Depth 40
    }

    It 'keeps the cipher, the key exchange and the hash of each session on each of its transactions' {
        foreach ($s in $script:Expected.sessions) {
            $rows = Read-Rows $script:Settings "SELECT tls, tls_detail FROM smtp_transaction WHERE session_id='$($s.id)'"
            if ($s.messages.Count -gt 0) { $rows.Count | Should -Be $s.messages.Count -Because $s.id }
            foreach ($row in $rows) {
                if ($s.tls) { $row[1] | Should -Be $s.tls.tlsDetail -Because $s.id; $row[0] | Should -Be $s.tls.version }
                else { $row[1] | Should -BeNullOrEmpty -Because $s.id }
            }
        }
    }

    It 'counts the hours and servers of the transactions written with a detail in the hourly TLS table and leaves nothing queued' {
        $counted = Read-Rows $script:Settings 'SELECT DISTINCT hour_ms, server FROM smtp_tls_hour ORDER BY 1, 2'
        $expected = Read-Rows $script:Settings 'SELECT DISTINCT time_ms - ((time_ms % 3600000 + 3600000) % 3600000), server FROM smtp_transaction WHERE tls_detail IS NOT NULL ORDER BY 1, 2'
        $expected.Count | Should -BeGreaterThan 3
        @($counted | ForEach-Object { $_ -join '|' }) | Should -Be @($expected | ForEach-Object { $_ -join '|' })
        (Read-Value $script:Settings 'SELECT SUM(n) FROM smtp_tls_hour') | Should -Be (Read-Value $script:Settings 'SELECT COUNT(*) FROM smtp_transaction WHERE tls_detail IS NOT NULL')
        (Read-Value $script:Settings 'SELECT COUNT(*) FROM smtp_tls_dirty') | Should -Be 0
    }

    It 'counts and queues nothing when the detail is off' {
        $fixture = Copy-MailFixture 'tls-off'
        $settings = New-Setup -Name 'tls-off' -Receive $fixture.Receive -Send $fixture.Send -Tracking $fixture.Tracking -Collection @{ TlsDetail = '$false' }
        [void](Invoke-Collect $settings)
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_tls_dirty') | Should -Be 0
        (Read-Value $settings 'SELECT COUNT(*) FROM smtp_tls_hour') | Should -Be 0
    }

    It 'reads TLS 1.0, 1.2 and 1.3 lines' {
        (Read-Rows $script:Settings "SELECT DISTINCT tls FROM smtp_transaction WHERE tls_detail IS NOT NULL ORDER BY tls") | ForEach-Object { $_[0] } | Should -Be @('TLS 1.0', 'TLS 1.2', 'TLS 1.3')
        (Read-Value $script:Settings "SELECT tls_detail FROM smtp_transaction WHERE tls='TLS 1.0'") | Should -Be 'cipher=CALG_AES_128;bits=128;kex=CALG_ECDH_EPHEM;hash=CALG_SHA1'
    }

    It 'leaves the detail empty for a session without TLS and for a STARTTLS without negotiation line' {
        (Read-Value $script:Settings "SELECT COUNT(*) FROM smtp_transaction WHERE tls IS NULL AND tls_detail IS NOT NULL") | Should -Be 0
        $folder = Join-Path $TestDrive 'starttls-logs'
        [void](Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines (New-SessionLines -Id 'AB00000000000001' -Start ([datetime]::UtcNow.AddHours(-3)) -Tls 'STARTTLS' -Mail 1) -Closed)
        $settings = New-Setup -Name 'starttls' -Receive $folder
        [void](Invoke-Collect $settings)
        $row = (Read-Rows $settings 'SELECT tls, tls_detail FROM smtp_transaction')[0]
        $row[0] | Should -Be 'STARTTLS'
        $row[1] | Should -BeNullOrEmpty
        (Read-Rows $settings 'SELECT tls FROM smtp_connection_hour')[0][0] | Should -Be 'STARTTLS'
    }

    It 'keeps the detail of the latest negotiation, and the version alone when the line names no cipher' {
        $folder = Join-Path $TestDrive 'plain-logs'
        $odd = 'TLS protocol SP_PROT_TLS1_2_SERVER negotiation succeeded'
        [void](Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines (New-SessionLines -Id 'AC00000000000001' -Start ([datetime]::UtcNow.AddHours(-3)) -Tls 'TLS 1.2' -TlsText $odd -Mail 1) -Closed)
        $settings = New-Setup -Name 'plain' -Receive $folder
        [void](Invoke-Collect $settings)
        $row = (Read-Rows $settings 'SELECT tls, tls_detail FROM smtp_transaction')[0]
        $row[0] | Should -Be 'TLS 1.2'
        $row[1] | Should -BeNullOrEmpty
    }

    It 'never keeps a certificate, nor more than 120 characters, nor a character other than a name' {
        $read = { param($text) $script:Collector.GetMethod('TlsDetailFromLine', $script:Static).Invoke($null, @($text)) }
        (& $read 'TLS protocol SP_PROT_TLS1_2_SERVER negotiation succeeded using bulk encryption algorithm CALG_AES_256 with strength 256 bits, MAC hash algorithm CALG_SHA_384 with strength 384 bits and key exchange algorithm CALG_ECDH_EPHEM with strength 384 bits; CN=mail.contoso.com') |
            Should -Be 'cipher=CALG_AES_256;bits=256;kex=CALG_ECDH_EPHEM;hash=CALG_SHA_384'
        (& $read 'bulk encryption algorithm CALG_AES_256;bits=1 with strength 256 bits') | Should -Be 'cipher=CALG_AES_256'
        (& $read 'bulk encryption algorithm <b>x</b> with strength 5 bits') | Should -BeNullOrEmpty
        (& $read ('bulk encryption algorithm ' + ('A' * 200) + ' with strength 1 bits')) | Should -BeNullOrEmpty
        (& $read ('x' * 1MB + ' bulk encryption algorithm CALG_AES_256')) | Should -BeNullOrEmpty
        (& $read "bulk encryption algorithm CALG_AES_256`u{0}`r`n with strength 256 bits") | Should -Be 'cipher=CALG_AES_256'
        (& $read 'Certificate subject CN=mail.contoso.com') | Should -BeNullOrEmpty
        (& $read $null) | Should -BeNullOrEmpty
        $long = & $read ('bulk encryption algorithm ' + ('B' * 40) + ' with strength 99999 bits, MAC hash algorithm ' + ('C' * 40) + ' and key exchange algorithm ' + ('D' * 40))
        $long.Length | Should -BeLessOrEqual 120
    }

    It 'reads names in any letter case and keeps them as logged' {
        $read = { param($text) $script:Collector.GetMethod('TlsDetailFromLine', $script:Static).Invoke($null, @($text)) }
        (& $read 'negotiation succeeded using bulk encryption algorithm calg_aes_256 with strength 256 bits, MAC hash algorithm Calg_Sha_384 and key exchange algorithm CALG_ecdh_EPHEM') | Should -Be 'cipher=calg_aes_256;bits=256;kex=CALG_ecdh_EPHEM;hash=Calg_Sha_384'
    }
}

Describe 'The three keys of the collection' {
    BeforeAll {
        $script:On = (Copy-MailFixture 'keys-on')
        $script:Off = (Copy-MailFixture 'keys-off')
        $script:SettingsOn = New-Setup -Name 'keys-on' -Receive $script:On.Receive -Send $script:On.Send -Tracking $script:On.Tracking
        $script:SettingsOff = New-Setup -Name 'keys-off' -Receive $script:Off.Receive -Send $script:Off.Send -Tracking $script:Off.Tracking -Collection @{ SmtpConnectionCounts = '$false'; TlsDetail = '$false'; TrackingCustomData = '$false' }
        $script:ResultOn = Invoke-Collect $script:SettingsOn
        $script:ResultOff = Invoke-Collect $script:SettingsOff
        # Everything the collection stores that does not depend on the run, as text.
        function Get-Dump($Settings) {
            $queries = @(
                'SELECT time_ms,end_ms,server,direction,role,connector,session_id,local_ep,remote_ep,helo,tls,auth,mail_from,rcpt_count,rcpts,message_id,internal_id,status,response,hex(transcript),auth_user,auth_mechanism,auth_result FROM smtp_transaction ORDER BY time_ms,session_id,id',
                'SELECT time_ms,server,event_id,source,message_id,internal_id,network_id,sender,recipients,recipient_status,recipient_count,total_bytes,subject,client_ip,client_host,server_ip,server_host,connector,source_context,related_recipient,reference,directionality,message_info,return_path,log_id FROM message_event ORDER BY time_ms,log_id',
                'SELECT hour_ms,SUM(n),SUM(rcpts),MIN(min_ms),MAX(max_ms) FROM smtp_client_hour GROUP BY 1 ORDER BY 1',
                'SELECT * FROM mail_flow_hour ORDER BY 1,2',
                'SELECT server,kind,reason,lines FROM noise ORDER BY 1,2,3',
                'SELECT server,kind,offset,size,lines,kept,noise FROM source_file ORDER BY 1,2,3')
            foreach ($q in $queries) { $q; $rows = Read-Rows $Settings $q; foreach ($r in $rows) { $r -join '|' } }
        }
    }

    It 'writes the same rows without the three values when they are off' {
        $off = @(Get-Dump $script:SettingsOff)
        $off.Count | Should -BeGreaterThan 50
        (Read-Value $script:SettingsOff 'SELECT COUNT(*) FROM smtp_connection_hour') | Should -Be 0
        (Read-Value $script:SettingsOff 'SELECT COUNT(*) FROM smtp_transaction WHERE tls_detail IS NOT NULL') | Should -Be 0
        (Read-Value $script:SettingsOff 'SELECT COUNT(*) FROM message_event WHERE custom_data IS NOT NULL') | Should -Be 0
        @(Compare-Object @(Get-Dump $script:SettingsOn) $off | ForEach-Object { $_.SideIndicator + ' ' + $_.InputObject }) | Should -BeNullOrEmpty
    }

    It 'reports the same noise, lines and kept lines when they are off' {
        $script:ResultOff.Lines | Should -Be $script:ResultOn.Lines
        $script:ResultOff.Kept | Should -Be $script:ResultOn.Kept
        $script:ResultOff.Noise | Should -Be $script:ResultOn.Noise
        ($script:ResultOff.NoiseReasons.Keys | Sort-Object) | Should -Be ($script:ResultOn.NoiseReasons.Keys | Sort-Object)
    }

    It 'turns each value off on its own' {
        $only = Copy-MailFixture 'keys-counts'
        $counts = New-Setup -Name 'keys-counts' -Receive $only.Receive -Send $only.Send -Tracking $only.Tracking -Collection @{ SmtpConnectionCounts = '$false' }
        [void](Invoke-Collect $counts)
        (Read-Value $counts 'SELECT COUNT(*) FROM smtp_connection_hour') | Should -Be 0
        (Read-Value $counts 'SELECT COUNT(*) FROM smtp_transaction WHERE tls_detail IS NOT NULL') | Should -BeGreaterThan 0
        $detail = Copy-MailFixture 'keys-detail'
        $noDetail = New-Setup -Name 'keys-detail' -Receive $detail.Receive -Send $detail.Send -Tracking $detail.Tracking -Collection @{ TlsDetail = '$false' }
        [void](Invoke-Collect $noDetail)
        (Read-Value $noDetail 'SELECT COUNT(*) FROM smtp_transaction WHERE tls_detail IS NOT NULL') | Should -Be 0
        (Read-Value $noDetail 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 23
    }

    It 'accepts the keys in any letter case' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $text | Should -Match 'SmtpConnectionCounts\s+= \$true'
        $settings = New-Setup -Name 'keys-case' -Collection @{ SmtpConnectionCounts = '$False'; TlsDetail = '$FALSE'; TrackingCustomData = '$True' }
        $settings.Collection.SmtpConnectionCounts | Should -BeFalse
        $settings.Collection.TlsDetail | Should -BeFalse
        $settings.Collection.TrackingCustomData | Should -BeTrue
    }
}

Describe 'Hostile SMTP logs' {
    It 'counts the sessions of a log with truncated lines, huge fields and a header that changes' {
        $folder = Join-Path $TestDrive 'hostile-logs'
        $start = [datetime]::UtcNow.AddHours(-3)
        $good = New-SessionLines -Id 'HH00000000000001' -Start $start -Tls 'TLS 1.2' -Mail 1
        $huge = '{0},EXCH01\Default EXCH01,HH00000000000002,0,10.20.0.11:25,198.51.100.10:50001,+,,' -f (Get-IsoTime $start.AddMinutes(1))
        $bomb = '{0},EXCH01\Default EXCH01,HH00000000000002,1,10.20.0.11:25,198.51.100.10:50001,*,,"TLS protocol SP_PROT_TLS1_2_SERVER negotiation succeeded using bulk encryption algorithm {1}"' -f (Get-IsoTime $start.AddMinutes(1).AddMilliseconds(30)), ('A' * 1MB)
        $control = '{0},EXCH01\Default EXCH01,HH00000000000002,2,10.20.0.11:25,198.51.100.10:50001,*,,"TLS protocol SP_PROT_TLS1_3_SERVER negotiation succeeded using bulk encryption algorithm CALG_AES_128{1}<script>alert(1)</script> with strength 128 bits"' -f (Get-IsoTime $start.AddMinutes(1).AddMilliseconds(60)), [char]7
        $end = '{0},EXCH01\Default EXCH01,HH00000000000002,3,10.20.0.11:25,198.51.100.10:50001,-,,Local' -f (Get-IsoTime $start.AddMinutes(1).AddMilliseconds(90))
        $truncated = (Get-IsoTime $start.AddMinutes(2)) + ',EXCH01\Default EXCH01,HH00000000000003,0,10.20.'
        $fields = '#Fields: date-time,session-id,event,data'
        $short = '{0},HH00000000000004,+,' -f (Get-IsoTime $start.AddMinutes(3))
        $shortEnd = '{0},HH00000000000004,-,' -f (Get-IsoTime $start.AddMinutes(3).AddMilliseconds(30))
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines ($good + $huge + $bomb + $control + $end + $truncated + $fields + $short + $shortEnd) -Closed
        $settings = New-Setup -Name 'hostile' -Receive $folder
        $result = Invoke-Collect $settings
        $result.Errors | Should -Be 0
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -BeGreaterOrEqual 3
        (Read-Rows $settings 'SELECT tls_detail FROM smtp_transaction WHERE tls_detail IS NOT NULL') | ForEach-Object { $_[0].Length | Should -BeLessOrEqual 120 }
    }

    It 'survives invalid UTF-8 and control characters in a TLS line' {
        $folder = Join-Path $TestDrive 'bytes-logs'
        $start = [datetime]::UtcNow.AddHours(-3)
        $lines = New-SessionLines -Id 'II00000000000001' -Start $start -Tls 'TLS 1.2' -Mail 1
        $path = Write-SmtpLog -Folder $folder -Name 'RECV2026112001-1.LOG' -Lines $lines -Closed
        $bytes = [Collections.Generic.List[byte]]::new()
        $bytes.AddRange([Text.Encoding]::UTF8.GetBytes(('{0},EXCH01\Default EXCH01,II00000000000002,0,10.20.0.11:25,198.51.100.10:50001,+,,' -f (Get-IsoTime $start.AddMinutes(1))) + "`r`n"))
        $bytes.AddRange([Text.Encoding]::UTF8.GetBytes(('{0},EXCH01\Default EXCH01,II00000000000002,1,10.20.0.11:25,198.51.100.10:50001,*,,"TLS protocol SP_PROT_TLS1_2_SERVER negotiation succeeded using bulk encryption algorithm CALG_' -f (Get-IsoTime $start.AddMinutes(1).AddMilliseconds(30)))))
        $bytes.AddRange([byte[]](0xFF, 0xFE, 0xC0, 0x80, 0x01, 0x1B))
        $bytes.AddRange([Text.Encoding]::UTF8.GetBytes(" with strength 256 bits`"`r`n"))
        $bytes.AddRange([Text.Encoding]::UTF8.GetBytes(('{0},EXCH01\Default EXCH01,II00000000000002,2,10.20.0.11:25,198.51.100.10:50001,-,,Local' -f (Get-IsoTime $start.AddMinutes(1).AddMilliseconds(60))) + "`r`n"))
        $stream = [IO.File]::Open($path, 'Append'); try { $stream.Write($bytes.ToArray(), 0, $bytes.Count) } finally { $stream.Dispose() }
        (Get-Item $path).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(-2)
        $settings = New-Setup -Name 'bytes' -Receive $folder
        $result = Invoke-Collect $settings
        $result.Errors | Should -Be 0
        (Read-Value $settings 'SELECT SUM(n) FROM smtp_connection_hour') | Should -Be 2
    }
}
