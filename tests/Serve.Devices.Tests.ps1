#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The devices in the portal: the cards in the detail of an account (/api/users/{id}), the timeline (/api/users/{id}/timeline) and the summary in
# the description, over the synthetic store of tests\fixtures\P04. The same identities and letters as the report's files, the same counts.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'fixtures\P04\New-DeviceStore.ps1')
    $script:Work = Join-Path $script:Root ('bin\t\s' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Store = New-DeviceStore -Path (Join-Path $script:Work 'devices.sqlite') -BulkSessions 50000
    [void](Invoke-DeviceReport -Store $script:Store -Folder (Join-Path $script:Work 'report'))
    $script:Clients = Import-Csv -LiteralPath (Join-Path $script:Work 'report\ExchangeLogs-Clients.csv') -Delimiter ';'
    $script:Sessions = Import-Csv -LiteralPath (Join-Path $script:Work 'report\ExchangeLogs-ClientSessions.csv') -Delimiter ';'
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $o = [ExchangeLogReport.ServeOptions]::new()
    $o.DatabasePath = $script:Store.FilePath; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
    $o.ReadyFile = Join-Path $script:Work 'ready.json'; $o.ReadyFileWithToken = $true; $o.RequestTimeoutSeconds = 30; $o.AggregateTimeoutSeconds = 60; $o.MaxConcurrency = 4
    $o.Zone = [TimeZoneInfo]::Utc
    $script:Task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
        if ($script:Task.IsCompleted) { $script:Task.GetAwaiter().GetResult(); throw 'Host stopped before ready.' }
        if ($wait.Elapsed.TotalSeconds -gt 20) { throw 'Ready timeout.' }
        Start-Sleep -Milliseconds 20
    }
    $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
    $script:Http = [pscustomobject]@{ Url = $ready.url.TrimEnd('/'); Token = $ready.token }
    $script:Period = 'from=2026-10-14T00%3A00%3A00Z&to=2026-10-15T00%3A00%3A00Z'
    function Request([string]$Path, [bool]$Token = $true) {
        $headers = @{}
        if ($Token) { $headers['X-Portal-Token'] = $script:Http.Token }
        Invoke-WebRequest -Uri ($script:Http.Url + $Path) -Headers $headers -SkipHttpErrorCheck -TimeoutSec 60
    }
    function Get-Json([string]$Path) { $r = Request $Path; $r.StatusCode | Should -Be 200 -Because $Path; $r.Content | ConvertFrom-Json -AsHashtable -Depth 30 }
    function Get-UserKey([string]$User) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($User)).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
}

AfterAll {
    if ($script:Http) {
        try { Invoke-WebRequest -Uri "$($script:Http.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $script:Http.Token } -SkipHttpErrorCheck | Out-Null } catch { }
        if ($script:Task) { [void]$script:Task.Wait(15000) }
    }
    if ($script:Store) { $script:Store.Dispose() }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Portal: the devices of an account' {
    It 'answers the cards of the detail of an account with the identities and letters of the report' {
        $answer = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')?$script:Period"
        $devices = @($answer.devices)
        $devices.Count | Should -Be 5
        ($devices | ForEach-Object { $_.letter }) | Should -Be @('A', 'B', 'C', 'D', 'E')
        $report = $script:Clients | Where-Object User -EQ 'contoso\alice' | Group-Object 'Device identifier'
        foreach ($d in $devices) {
            $match = $report | Where-Object Name -EQ $d.id
            $match | Should -Not -BeNullOrEmpty -Because "device $($d.id) of the portal is in the clients file"
            $match.Group[0].Device | Should -BeExactly ("$($d.letter) - $($d.label)")
            $match.Group[0].'Identified by' | Should -BeExactly $d.identifiedBy
        }
    }

    It 'counts the sessions and the failed sessions of each card as the report does' {
        $answer = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')?$script:Period"
        foreach ($d in @($answer.devices)) {
            $rows = @($script:Sessions | Where-Object { $_.User -eq 'contoso\alice' -and $_.'Device identifier' -eq $d.id })
            $d.sessions | Should -Be $rows.Count -Because $d.label
            $d.failures | Should -Be @($rows | Where-Object { $_.Outcome -notin 'OK', 'OK (slow)' }).Count -Because $d.label
            $d.requests | Should -BeGreaterThan 0
        }
        (@($answer.devices) | Measure-Object -Property sessions -Sum).Sum | Should -Be 35
    }

    It 'carries the protocols, the servers, the addresses, the sign-in types and the dates of a card' {
        $answer = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')?$script:Period"
        $pc = @($answer.devices)[0]
        $pc.kind | Should -BeExactly 'Outlook'
        $pc.protocols.Keys | Should -Contain 'Mapi'
        $pc.protocols.Keys | Should -Contain 'Autodiscover'
        $pc.servers | Should -Contain 'EX1'
        $pc.addresses | Should -Be @('10.0.0.1')
        $pc.basic | Should -BeFalse
        ([DateTimeOffset]$pc.first).UtcDateTime.ToString('yyyy-MM-dd') | Should -BeExactly '2026-10-14'
        $phone = @($answer.devices | Where-Object { $_.kind -eq 'ActiveSync' })[0]
        $phone.basic | Should -BeTrue
        $phone.authentication | Should -Match 'Basic'
    }

    It 'adds the devices column to the detail and to the description of the users' {
        $answer = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')?$script:Period"
        $names = @($answer.columns | ForEach-Object { $_.name })
        $at = $names.IndexOf('Devices')
        $at | Should -BeGreaterThan 16
        $answer.columns[$at].kind | Should -BeExactly 'steps'
        @($answer.cells[$at]).Count | Should -Be 5
        $meta = Get-Json "/api/report-meta?$script:Period"
        @($meta.datasets.users.columns | ForEach-Object { $_.name }) | Should -Contain 'Devices'
        $meta.datasets.users.detailColumns | Should -Contain $at
    }

    It 'never merges two accounts behind one address' {
        $bob = Get-Json "/api/users/$(Get-UserKey 'contoso\bob')?$script:Period"
        @($bob.devices).Count | Should -Be 1
        $alice = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')?$script:Period"
        @($alice.devices | ForEach-Object { $_.id }) | Should -Not -Contain @($bob.devices)[0].id
        @($bob.devices)[0].sessions | Should -Be 4
    }
}

Describe 'Portal: the timeline of an account' {
    It 'answers one span per session and per device, with the sessions of the report' {
        $t = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period"
        $t.mode | Should -BeExactly 'spans'
        $t.capped | Should -BeFalse
        @($t.devices).Count | Should -Be 5
        $total = 0
        $reportIds = @($script:Sessions | Where-Object User -EQ 'contoso\alice' | ForEach-Object { [long]$_.'Session ID' })
        foreach ($d in $t.devices) {
            foreach ($span in $d.spans) {
                @($span).Count | Should -Be 4
                $span[1] | Should -BeGreaterOrEqual $span[0]
                $reportIds | Should -Contain $span[3]
                $total++
            }
        }
        $total | Should -Be 35
        $failed = @($t.devices | ForEach-Object { $_.spans } | Where-Object { $_[2] -gt 0 }).Count
        $failed | Should -Be 4
        $t.from | Should -Be ([DateTimeOffset]::new(2026, 10, 14, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeSeconds())
        $t.zone | Should -Not -BeNullOrEmpty
    }

    It 'agrees with the cards on the devices and the number of sessions of each' {
        $t = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period"
        $cards = (Get-Json "/api/users/$(Get-UserKey 'contoso\alice')?$script:Period").devices
        foreach ($card in $cards) {
            $line = @($t.devices | Where-Object id -EQ $card.id)
            $line.Count | Should -Be 1 -Because $card.label
            @($line[0].spans).Count | Should -Be $card.sessions
        }
    }

    It 'answers one cell per device and hour above 2,000 sessions, for 50,000 sessions of one account, within a time limit' {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $t = Get-Json "/api/users/$(Get-UserKey 'contoso\service')/timeline?$script:Period"
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 20
        $t.mode | Should -BeExactly 'buckets'
        $t.capped | Should -BeFalse
        @($t.devices).Count | Should -Be 2
        $sessions = 0; $failed = 0
        foreach ($d in $t.devices) { foreach ($b in $d.buckets) { @($b).Count | Should -Be 3; $sessions += $b[1]; $failed += $b[2] } }
        $sessions | Should -Be 50000
        $failed | Should -Be ([Math]::Floor(50000 / 9))
        (($t | ConvertTo-Json -Depth 8 -Compress).Length) | Should -BeLessThan 20000
    }

    It 'answers no device for an account without session and for a server that is not in the selection' {
        $none = Get-Json "/api/users/$(Get-UserKey 'contoso\nobody')/timeline?$script:Period"
        @($none.devices).Count | Should -Be 0
        $other = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period&server=OTHER"
        @($other.devices).Count | Should -Be 0
        $one = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period&server=ex1"
        @($one.devices).Count | Should -Be 5 -Because 'a server is not compared with case'
    }

    It 'narrows to the order window of the request' {
        $t = Get-Json "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period&orderFrom=2026-10-14T12%3A00%3A00Z&orderTo=2026-10-15T00%3A00%3A00Z"
        $spans = @($t.devices | ForEach-Object { $_.spans } | Where-Object { $_ })
        $noon = [DateTimeOffset]::new(2026, 10, 14, 12, 0, 0, [TimeSpan]::Zero).ToUnixTimeSeconds()
        $spans.Count | Should -BeGreaterThan 0
        $spans.Count | Should -BeLessThan 35
        foreach ($s in $spans) { $s[0] | Should -BeGreaterOrEqual $noon }
    }

    It 'refuses an unknown id, a period of more than 31 days and a request without the token' {
        (Request "/api/users/A/timeline?$script:Period").StatusCode | Should -Be 404
        (Request "/api/users/$(Get-UserKey 'contoso\alice')/timeline?from=2026-08-01T00%3A00%3A00Z&to=2026-10-15T00%3A00%3A00Z").StatusCode | Should -Be 422
        (Request "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period" -Token $false).StatusCode | Should -BeIn 401, 403
        (Request "/api/users/$(Get-UserKey 'contoso\alice')/timeline?$script:Period&sql=1").StatusCode | Should -Be 400
    }

    It 'gives the summary the description carries' {
        $meta = Get-Json "/api/report-meta?$script:Period"
        $meta.ext.devices.available | Should -BeTrue
        $meta.ext.devices.spansPerAccount | Should -Be 2000
        $meta.ext.devices.maxDays | Should -Be 31
    }
}
