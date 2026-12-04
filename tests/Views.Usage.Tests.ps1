#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The Usage view of the engine: the rule that sorts an authentication value into modern or legacy, the figures of the tiles and of Modern against legacy
# authentication (ext.views.usage of the report description and GET /api/views/usage of the portal, which must agree for every selection), a bounded
# memory for any number of client rows, and the Authentication CSV and API answer, which the view does not change.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    $script:Static = [Reflection.BindingFlags]'NonPublic,Public,Static'
    $script:Assembly = [ExchangeLogReport.ReportBuilder].Assembly
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-usage-view-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Hosts = [Collections.Generic.List[object]]::new()
    $script:Epoch = 1792000000000L
    $script:Day = '2026-10-14'
    $script:From = '2026-10-13T00:00:00Z'; $script:To = '2026-10-15T00:00:00Z'

    # Users of the fixture (day 2026-10-14, UTC) and what each one did:
    #   u1 Mapi Negotiate and Ews OAuth (two types: counted under each)      u5 RpcHttp ntlm and NTLM (one type, two spellings of the token)
    #   u2 Eas Basic                                                          u6 Imap4 with no type recorded (and IMAP4 on the other server)
    #   u3 Mapi Kerberos, on EX2                                              u7 Eas Bearer (OAuth) and eas basic (the protocol in two spellings)
    #   u4 Owa FBA (Forms: neither group)                                     u8 Mapi, no client row at all
    function Add-Rows($Store) {
        $usage = @(
            @('EX1', 'u1', 'Mapi'), @('EX1', 'u1', 'Ews'), @('EX1', 'u2', 'Eas'), @('EX2', 'u3', 'Mapi'), @('EX1', 'u4', 'Owa'), @('EX1', 'u5', 'RpcHttp'),
            @('EX1', 'u6', 'Imap4'), @('EX2', 'u6', 'IMAP4'), @('EX1', 'u7', 'Eas'), @('EX1', 'u8', 'Mapi')) |
            ForEach-Object { "('$script:Day','$($_[0])','$($_[1])','$($_[2])',NULL,1,1,0,0,0,0,10,10,$script:Epoch,$script:Epoch,$script:Epoch,0,'10.0.0.1','agent')" }
        $store.Exec("INSERT INTO access_usage(day,server,user,protocol,mailbox,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms,client_ip,user_agent) VALUES $($usage -join ',');")
        $clients = @(
            @('u1', 'Mapi', 'Negotiate', 'EX1'), @('u1', 'Ews', 'OAuth', 'EX1'), @('u2', 'Eas', 'Basic', 'EX1'), @('u3', 'Mapi', 'Kerberos', 'EX2'), @('u4', 'Owa', 'FBA', 'EX1'),
            @('u5', 'RpcHttp', 'ntlm', 'EX1'), @('u5', 'RpcHttp', 'NTLM', 'EX1'), @('u6', 'Imap4', '', 'EX1,EX2'), @('u7', 'Eas', 'Bearer', 'EX1'), @('u7', 'eas', 'basic', 'EX1')) |
            ForEach-Object { "('$script:Day','$($_[0])','$($_[1])','10.0.0.1','agent','',NULL,NULL,1,0,$script:Epoch,$script:Epoch,'$($_[3])','$($_[2])')" }
        $store.Exec("INSERT INTO access_client(day,user,protocol,client_ip,user_agent,device_id,device_type,software,requests,failures,first_ms,last_ms,servers,auth_type) VALUES $($clients -join ',');")
    }
    function New-Report($Store, [string]$Name, [string[]]$Servers = @(), [string[]]$Users = @(), [bool]$Anonymise = $false) {
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = 1791849600000L; $q.EndMs = 1792108800000L; $q.Detailed = $false; $q.WriteHtml = $false; $q.WriteCsv = $true
        $q.ConfiguredServers = [string[]]@('EX1', 'EX2'); $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.Servers = $Servers; $q.Users = $Users; $q.Anonymise = $Anonymise
        $q.OutputFolder = Join-Path $script:Work $Name
        [ExchangeLogReport.ReportBuilder]::Build($Store, $q)
    }
    function Start-Portal([string]$Path) {
        $o = [ExchangeLogReport.ServeOptions]::new()
        $o.DatabasePath = $Path; $o.WebRoot = Join-Path $script:Root 'templates'; $o.Port = 0; $o.NoBrowser = $true
        $o.ReadyFile = Join-Path $script:Work ([guid]::NewGuid().ToString('N').Substring(0, 8) + '.json'); $o.ReadyFileWithToken = $true
        $o.RequestTimeoutSeconds = 20; $o.AggregateTimeoutSeconds = 30; $o.Zone = [TimeZoneInfo]::Utc
        $task = [ExchangeLogReport.ServeHost]::RunAsync($o, [Threading.CancellationToken]::None)
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $o.ReadyFile)) {
            if ($task.IsCompleted) { $task.GetAwaiter().GetResult(); throw 'Serve stopped before it was ready.' }
            if ($wait.Elapsed.TotalSeconds -gt 30) { throw 'Serve was not ready within 30 s.' }
            Start-Sleep -Milliseconds 20
        }
        $ready = Get-Content -LiteralPath $o.ReadyFile -Raw | ConvertFrom-Json
        $info = [pscustomobject]@{ Task = $task; Url = $ready.url.TrimEnd('/'); Token = $ready.token }
        $script:Hosts.Add($info)
        $info
    }
    function Get-Answer([string]$Path) { Invoke-WebRequest -Uri ($script:Portal.Url + $Path) -Headers @{ 'X-Portal-Token' = $script:Portal.Token } -SkipHttpErrorCheck -TimeoutSec 30 }
    function Get-Usage([string]$Query = '') {
        $r = Get-Answer "/api/views/usage?from=$($script:From.Replace(':', '%3A'))&to=$($script:To.Replace(':', '%3A'))$Query"
        $r.StatusCode | Should -Be 200 -Because $r.Content
        $answer = $r.Content | ConvertFrom-Json -AsHashtable -Depth 20
        # The answer of the portal carries the mark of its response cache, which the description of a report has not.
        $answer.Remove('cached')
        $answer
    }
    # The ext.views.usage of a report as a hashtable of the same shape as the answer of the portal (numbers and booleans only).
    function Get-Ext($Result) {
        $views = $Result.Ext['views']
        # An anonymised export rewrites the description as JSON nodes.
        $text = if ($views -is [Text.Json.Nodes.JsonNode]) { $views['usage'].ToJsonString() } else { $views['usage'] | ConvertTo-Json -Depth 20 -Compress }
        $text | ConvertFrom-Json -AsHashtable -Depth 20
    }
    function Format-Json($Value) { $Value | ConvertTo-Json -Depth 20 -Compress }

    $script:Store = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'usage.sqlite'), $false, 'synthetic')
    Add-Rows $script:Store
    $script:Report = New-Report $script:Store 'report'
    $script:Portal = Start-Portal $script:Store.FilePath
}

AfterAll {
    foreach ($h in $script:Hosts) {
        if (-not $h.Task.IsCompleted) {
            try { Invoke-WebRequest -Uri "$($h.Url)/api/shutdown" -Method Post -Headers @{ 'X-Portal-Token' = $h.Token } -SkipHttpErrorCheck | Out-Null } catch { }
            [void]$h.Task.Wait(15000)
        }
    }
    if ($script:Store) { $script:Store.Dispose() }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Usage view wiring' {
    It 'compiles its source in the report and the portal and not in a collection, with its page module listed' {
        $flavours = Get-EngineSourceFlavours 'Engine.ViewUsage.cs'
        $flavours.Collection | Should -BeFalse
        $flavours.Report | Should -BeTrue
        $flavours.Portal | Should -BeTrue
        Assert-ModuleListed 'usage' $script:Root
    }
    It 'takes the parameters of a selection and is admitted and timed as an aggregate, as it reads every client row of its period' {
        $serve = $script:Assembly.GetType('ExchangeLogReport.ServeRead', $true)
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
        $serve.GetField('ViewUsageParameters', $flags).GetValue($null) | Should -Be @('from', 'to', 'server', 'user')
        $aggregate = $serve.GetField('ViewUsageAggregate', $flags)
        $aggregate.IsLiteral | Should -BeTrue
        $aggregate.GetRawConstantValue() | Should -BeTrue
    }
    It 'gives the trends their own route: the parameters of a selection, admitted and timed as an aggregate as it reads the daily tables of the whole retention' {
        $serve = $script:Assembly.GetType('ExchangeLogReport.ServeRead', $true)
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
        $serve.GetField('UsageTrendsParameters', $flags).GetValue($null) | Should -Be @('from', 'to', 'server', 'user')
        $aggregate = $serve.GetField('UsageTrendsAggregate', $flags)
        $aggregate.IsLiteral | Should -BeTrue
        $aggregate.GetRawConstantValue() | Should -BeTrue
        $serve.GetMethod('UsageTrends', $flags).ReturnType | Should -Be ([object])
    }
}

Describe 'The rule that classes an authentication value' {
    BeforeAll {
        $script:Group = $script:Assembly.GetType('ExchangeLogReport.AuthenticationGroups', $true).GetMethod('Group', $script:Static)
    }
    It 'classes OAuth as modern and Kerberos, NTLM, Negotiate and Basic as legacy, whatever the letter case or the spelling of the token' {
        foreach ($value in 'OAuth', 'oauth', 'OAUTH', 'Bearer', 'bearer', 'OAuth2', ' OAuth ') { $script:Group.Invoke($null, @($value)) | Should -BeExactly 'Modern' -Because "'$value'" }
        foreach ($value in 'Kerberos', 'KERBEROS', 'NTLM', 'ntlm', 'Negotiate', 'negotiate', 'NEGOTIATE', 'Basic', 'basic', 'BASIC', 'LiveIdBasic') {
            $script:Group.Invoke($null, @($value)) | Should -BeExactly 'Legacy' -Because "'$value'"
        }
    }
    It 'leaves a value with no type, Unknown, Forms, Certificate, ADFS, Anonymous and any type it does not name in neither group' {
        foreach ($value in $null, '', '   ', 'Unknown', 'unknown', 'Forms', 'FBA', 'Certificate', 'ADFS', 'Anonymous', 'Digest', 'NegotiateEx', 'OAuthish') {
            $script:Group.Invoke($null, @($value)) | Should -BeExactly 'Not classified' -Because "'$value'"
        }
    }
}

Describe 'The figures of the tiles and of Modern against legacy authentication' {
    It 'counts each user under every type it used, leaves the others in neither group and counts the old protocols without regard to case' {
        $usage = Get-Ext $script:Report
        $usage.available | Should -BeTrue
        $usage.users | Should -Be 8
        $usage.authentication.recorded | Should -Be 6
        $usage.authentication.modern | Should -Be 2
        $usage.authentication.legacy | Should -Be 5
        $usage.authentication.kerberos | Should -Be 1
        $usage.authentication.ntlm | Should -Be 2
        $usage.authentication.basic | Should -Be 2
        $usage.authentication.other | Should -Be 1
        $usage.old.users | Should -Be 2
        @($usage.old.protocols.Keys | Sort-Object) | Should -Be @('IMAP4', 'RpcHttp')
        $usage.old.protocols['IMAP4'] | Should -Be 1
    }
    It 'agrees with the Authentication cell of the Users CSV, which counts a user of two types under each' {
        $usage = Get-Ext $script:Report
        $users = @(Import-Csv -LiteralPath (@($script:Report.Files | Where-Object Dataset -EQ 'users')[0].Path) -Delimiter ';')
        $modes = @($users | ForEach-Object { , @(([string]$_.Authentication -split ', ') | Where-Object { $_ }) })
        @($modes | Where-Object { $_ | Where-Object { $_ -ne 'Unknown' } }).Count | Should -Be $usage.authentication.recorded
        @($modes | Where-Object { $_ -contains 'OAuth' }).Count | Should -Be $usage.authentication.modern
        @($modes | Where-Object { $_ -contains 'Basic' }).Count | Should -Be $usage.authentication.basic
        @($modes | Where-Object { $_ -contains 'Kerberos' }).Count | Should -Be $usage.authentication.kerberos
        @($modes | Where-Object { $_ -contains 'NTLM' -or $_ -contains 'Negotiate' }).Count | Should -Be $usage.authentication.ntlm
        @($modes | Where-Object { $_ -contains 'Basic' -or $_ -contains 'Kerberos' -or $_ -contains 'NTLM' -or $_ -contains 'Negotiate' }).Count | Should -Be $usage.authentication.legacy
        $users.Count | Should -Be $usage.users
    }
    It 'counts the users of each protocol, the two spellings of a protocol as one, in the order of their users' {
        $usage = Get-Ext $script:Report
        @($usage.protocols.Keys) | Should -Be @('Eas', 'Mapi', 'Ews', 'Imap4', 'Owa', 'RpcHttp')
        $eas = $usage.protocols['Eas']
        ($eas.users, $eas.modern, $eas.legacy, $eas.kerberos, $eas.ntlm, $eas.basic) -join ',' | Should -Be '2,1,2,0,0,2'
        $mapi = $usage.protocols['Mapi']
        ($mapi.users, $mapi.modern, $mapi.legacy, $mapi.kerberos, $mapi.ntlm, $mapi.basic) -join ',' | Should -Be '2,0,2,1,1,0'
        $usage.protocols['Ews'].modern | Should -Be 1
        $usage.protocols['Owa'].users | Should -Be 1
        $usage.protocols['Owa'].legacy | Should -Be 0
        $usage.protocols['RpcHttp'].ntlm | Should -Be 1
        $usage.protocols['Imap4'].users | Should -Be 1
        $usage.protocols['Mapi'].oauthPossible | Should -BeTrue
        $usage.protocols['RpcHttp'].oauthPossible | Should -BeFalse
    }
    It 'gives the same answer in the portal as in the report description, for the whole selection and for a server and a user' {
        Format-Json (Get-Usage) | Should -BeExactly (Format-Json (Get-Ext $script:Report))
        foreach ($case in @(@{ Server = 'EX2'; Query = '&server=EX2' }, @{ Server = 'ex2'; Query = '&server=ex2' })) {
            $expected = Get-Ext (New-Report $script:Store "ex2-$($case.Server)" -Servers @($case.Server))
            Format-Json (Get-Usage $case.Query) | Should -BeExactly (Format-Json $expected) -Because $case.Query
        }
        $ex2 = Get-Usage '&server=EX2'
        $ex2.users | Should -Be 2
        $ex2.authentication.kerberos | Should -Be 1
        $user = Get-Ext (New-Report $script:Store 'user-u1' -Users @('U1'))
        Format-Json (Get-Usage '&user=U1') | Should -BeExactly (Format-Json $user)
        $user.users | Should -Be 1
        $user.authentication.modern | Should -Be 1
        $user.authentication.legacy | Should -Be 1
    }
    It 'answers a period with no usage with zeros, and an Edge Transport report with no view at all' {
        $r = Get-Answer '/api/views/usage?from=2026-01-01T00%3A00%3A00Z&to=2026-01-02T00%3A00%3A00Z'
        $r.StatusCode | Should -Be 200
        $empty = $r.Content | ConvertFrom-Json -AsHashtable
        $empty.available | Should -BeTrue
        $empty.users | Should -Be 0
        $empty.authentication.recorded | Should -Be 0
        $empty.protocols.Count | Should -Be 0
        $q = [ExchangeLogReport.ReportRequest]::new()
        $q.StartMs = 1791849600000L; $q.EndMs = 1792108800000L; $q.Edge = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
        $q.OutputFolder = Join-Path $script:Work 'edge'
        $edge = [ExchangeLogReport.ReportBuilder]::Build($script:Store, $q)
        @(@(if ($edge.Ext.ContainsKey('views')) { $edge.Ext['views'].Keys }) | Where-Object { $_ -notin 'queueDatabase', 'mail', 'health', 'healthHours', 'healthCounters' }) | Should -BeNullOrEmpty
    }
    It 'is written to an anonymised export as it is: counts and protocol names only, no text that the export has to class' {
        $clear = Get-Ext $script:Report
        $anonymised = New-Report $script:Store 'anonymised' -Anonymise $true
        Format-Json (Get-Ext $anonymised) | Should -BeExactly (Format-Json $clear)
    }
    It 'degrades the trends alone to not available with one warning of their own' {
        $builder = $script:Assembly.GetType('ExchangeLogReport.ReportBuilder')
        $context = [Activator]::CreateInstance($builder.GetNestedType('ReportContext', [Reflection.BindingFlags]'NonPublic'))
        $result = [ExchangeLogReport.ReportResult]::new()
        $context.Result = $result; $context.Ext = $result.Ext; $context.Request = [ExchangeLogReport.ReportRequest]::new(); $context.Day0 = $script:Day; $context.Day1 = $script:Day
        [void]$builder.GetMethod('ContributeViewUsage', [Reflection.BindingFlags]'NonPublic,Static').Invoke($null, @($context))
        $result.Ext['views']['trends']['available'] | Should -BeFalse
        $result.Ext['views']['trends']['reason'] | Should -Not -BeNullOrEmpty
        @($result.Warnings | Where-Object { $_ -match 'usage trends' }).Count | Should -Be 1
    }
    It 'degrades to not available with one warning when the view cannot be built, and the report is still complete' {
        $builder = $script:Assembly.GetType('ExchangeLogReport.ReportBuilder')
        $context = [Activator]::CreateInstance($builder.GetNestedType('ReportContext', [Reflection.BindingFlags]'NonPublic'))
        $result = [ExchangeLogReport.ReportResult]::new()
        $context.Result = $result; $context.Ext = $result.Ext; $context.Request = [ExchangeLogReport.ReportRequest]::new(); $context.Day0 = $script:Day; $context.Day1 = $script:Day
        { [void]$builder.GetMethod('ContributeViewUsage', [Reflection.BindingFlags]'NonPublic,Static').Invoke($null, @($context)) } | Should -Not -Throw
        $result.Ext['views']['usage']['available'] | Should -BeFalse
        $result.Ext['views']['usage']['reason'] | Should -Not -BeNullOrEmpty
        @($result.Warnings | Where-Object { $_ -match 'usage view' }).Count | Should -Be 1
    }
}

Describe 'Memory of the view' {
    BeforeAll {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;

public static class UsageRowSource
{
    // The reader of the view over `users` users: the client rows come in the order the view reads them (user, protocol, type); the retained memory is
    // sampled each `every` rows.
    public static Func<string, IEnumerable<object[]>> Reader(int users, int every, List<long> samples)
    {
        return sql => sql.StartsWith("SELECT user, protocol, auth_type", StringComparison.Ordinal) ? Clients(users, every, samples) :
            sql == "SELECT COUNT(DISTINCT user) FROM access_usage WHERE 1;" ? new[] { new object[] { (long)users } } : new object[0][];
    }

    static IEnumerable<object[]> Clients(int users, int every, List<long> samples)
    {
        long n = 0;
        for (int i = 0; i < users; i++)
        {
            string user = "user" + i.ToString("D8");
            foreach (var row in new[] { new object[] { user, "Eas", "Basic" }, new object[] { user, "Mapi", "Negotiate" }, new object[] { user, "Mapi", "OAuth" } })
            {
                if (++n % every == 0) samples.Add(GC.GetTotalMemory(true));
                yield return row;
            }
        }
    }
}
'@
        $script:Build = $script:Assembly.GetType('ExchangeLogReport.UsageAdoption', $true).GetMethod('Build', $script:Static)
    }
    It 'holds one user at a time: the memory kept does not grow with the number of client rows and users' {
        $samples = [Collections.Generic.List[long]]::new()
        $users = 150000
        $answer = $script:Build.Invoke($null, @([UsageRowSource]::Reader($users, 30000, $samples), ' FROM access_usage WHERE 1', ' FROM access_client WHERE 1'))
        $answer['authentication']['recorded'] | Should -Be $users
        $answer['authentication']['modern'] | Should -Be $users
        $answer['authentication']['legacy'] | Should -Be $users
        $answer['authentication']['basic'] | Should -Be $users
        $answer['protocols']['Mapi']['users'] | Should -Be $users
        $answer['protocols']['Mapi']['modern'] | Should -Be $users
        $samples.Count | Should -BeGreaterOrEqual 10
        ($samples[-1] - $samples[0]) | Should -BeLessThan (4MB) -Because "samples: $($samples -join ', ')"
    }
}

Describe 'The Authentication CSV and answer of the portal' {
    It 'keep the columns of the table and its bytes: the column Modern or legacy is drawn by the page only' {
        $file = @($script:Report.Files | Where-Object Dataset -EQ 'authentication')[0].Path
        $lines = [IO.File]::ReadAllLines($file)
        $lines[0].TrimStart([char]0xFEFF) | Should -BeExactly ([string]::Join(';', @('Protocol', 'Authentication', 'OAuth possible', 'Users', 'Clients', 'Devices', 'Requests', 'Failed requests', 'Active days', 'First seen', 'Last seen', 'Servers')))
        ($lines -join "`n") | Should -Not -Match 'Modern|Legacy|Not classified'
        # The bytes of the CSV file and of the answer on this fixture, as the build before the Usage view wrote and answered them.
        (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash | Should -BeExactly 'A42621F1D10DEF1CDD0F87B15CD85E70FE76FFDD19BE50BFE911E43BF1F19DA7'
        $r = Get-Answer "/api/authentication?from=$($script:From.Replace(':', '%3A'))&to=$($script:To.Replace(':', '%3A'))"
        $r.StatusCode | Should -Be 200
        $answer = $r.Content | ConvertFrom-Json
        @($answer.columns.name) -join ';' | Should -BeExactly $lines[0].TrimStart([char]0xFEFF)
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($r.Content -replace '"generated":"[^"]*"', '')))) | Should -BeExactly 'F6C480F33272C67648F885D75D0D13729D7EF1DFDC710CD1DA3478A635A27AEC'
    }
}

Describe 'The trends of the Usage view' {
    BeforeAll {
        $script:TrendFrom = '2026-09-22T00:00:00Z'; $script:TrendTo = '2026-09-24T00:00:00Z'
        $script:TrendStart = [DateTimeOffset]::new(2026, 9, 22, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        $script:TrendEnd = [DateTimeOffset]::new(2026, 9, 24, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
        function Add-TrendUsage($Store, $Rows) {
            $values = $Rows | ForEach-Object { "('$($_[0])','$($_[1])','$($_[2])','$($_[3])',NULL,$($_[4]),$($_[4]),0,0,0,0,10,10,$script:Epoch,$script:Epoch,$script:Epoch,0,'10.0.0.1','agent')" }
            $Store.Exec("INSERT INTO access_usage(day,server,user,protocol,mailbox,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms,client_ip,user_agent) VALUES $($values -join ',');")
        }
        function Add-TrendClients($Store, $Rows) {
            $values = $Rows | ForEach-Object { "('$($_[0])','$($_[1])','$($_[2])','10.0.0.1','agent','',NULL,NULL,1,0,$script:Epoch,$script:Epoch,'$($_[4])','$($_[3])')" }
            $Store.Exec("INSERT INTO access_client(day,user,protocol,client_ip,user_agent,device_id,device_type,software,requests,failures,first_ms,last_ms,servers,auth_type) VALUES $($values -join ',');")
        }
        function Add-TrendMail($Store, $Rows) {
            $values = $Rows | ForEach-Object { "($([DateTimeOffset]::Parse($_[0], [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeMilliseconds()),'$($_[1])',1,1,0,0,$($_[2]),0,0)" }
            $Store.Exec("INSERT INTO mail_stat_hour(hour_ms,server,direction,status,duration_class,size_class,n,bytes,duration_ms) VALUES $($values -join ',');")
        }
        function New-TrendReport($Store, [string]$Name, [string[]]$Servers = @(), [string[]]$Users = @(), [bool]$Anonymise = $false) {
            $q = [ExchangeLogReport.ReportRequest]::new()
            $q.StartMs = $script:TrendStart; $q.EndMs = $script:TrendEnd; $q.Detailed = $false; $q.WriteHtml = $false; $q.WriteCsv = $false
            $q.ConfiguredServers = [string[]]@('EX1', 'EX2'); $q.MemoryBudgetMB = 64; $q.Parallelism = 1
            $q.Servers = $Servers; $q.Users = $Users; $q.Anonymise = $Anonymise
            $q.OutputFolder = Join-Path $script:Work $Name
            [ExchangeLogReport.ReportBuilder]::Build($Store, $q)
        }
        function Get-TrendAnswer([string]$Query = '', $Portal = $script:TrendPortal, [string]$From = $script:TrendFrom, [string]$To = $script:TrendTo) {
            $r = Invoke-WebRequest -Uri ($Portal.Url + "/api/usage/trends?from=$($From.Replace(':', '%3A'))&to=$($To.Replace(':', '%3A'))$Query") -Headers @{ 'X-Portal-Token' = $Portal.Token } -SkipHttpErrorCheck -TimeoutSec 60
            $r.StatusCode | Should -Be 200 -Because $r.Content
            $body = $r.Content | ConvertFrom-Json -AsHashtable -Depth 20
            $body.Remove('cached')
            $body
        }
        function Get-ReportTrends($Result) {
            $views = $Result.Ext['views']
            $text = if ($views -is [Text.Json.Nodes.JsonNode]) { $views['trends'].ToJsonString() } else { $views['trends'] | ConvertTo-Json -Depth 20 -Compress }
            $text | ConvertFrom-Json -AsHashtable -Depth 20
        }
        function Get-Series($Answer, [string]$Name) { , @($Answer.weeks | ForEach-Object { $_[$Name] }) }

        # Three weeks (Monday to Sunday), the first one stored from its Wednesday, the period of the report in the last one, and rows after the period:
        #   week 2026-09-07: u1 on EX1 and EX2, u2 on EX1          week 2026-09-14: u1 and u3 on EX1, u3 on EX2         week 2026-09-21: u1 on EX1
        #   2026-09-25 (after the period): u9, which no figure counts
        $script:TrendStore = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'trends.sqlite'), $false, 'synthetic')
        Add-TrendUsage $script:TrendStore @(
            @('2026-09-09', 'EX1', 'u1', 'Mapi', 10), @('2026-09-09', 'EX1', 'u2', 'Eas', 5), @('2026-09-13', 'EX2', 'u1', 'Mapi', 7),
            @('2026-09-14', 'EX1', 'u1', 'Mapi', 3), @('2026-09-14', 'EX1', 'u3', 'Mapi', 4), @('2026-09-20', 'EX2', 'u3', 'Mapi', 6),
            @('2026-09-22', 'EX1', 'u1', 'Mapi', 8), @('2026-09-25', 'EX1', 'u9', 'Mapi', 100))
        Add-TrendClients $script:TrendStore @(
            @('2026-09-09', 'u1', 'Mapi', 'Negotiate', 'EX1'), @('2026-09-09', 'u2', 'Eas', 'Basic', 'EX1'), @('2026-09-10', 'u4', 'Owa', 'FBA', 'EX1'), @('2026-09-10', 'u5', 'Imap4', '', 'EX1'),
            @('2026-09-14', 'u1', 'Mapi', 'OAuth', 'EX1'), @('2026-09-15', 'u1', 'Mapi', 'Negotiate', 'EX1'), @('2026-09-20', 'u3', 'Mapi', 'OAuth', 'EX2'),
            @('2026-09-22', 'u1', 'Mapi', 'OAuth', 'EX1'), @('2026-09-25', 'u9', 'Mapi', 'Basic', 'EX1'))
        Add-TrendMail $script:TrendStore @(
            @('2026-09-09T10:00:00Z', 'EX1', 5), @('2026-09-13T23:00:00Z', 'EX1', 2), @('2026-09-14T00:00:00Z', 'EX1', 3), @('2026-09-14T06:00:00Z', 'EX2', 6),
            @('2026-09-22T12:00:00Z', 'EX1', 4), @('2026-09-25T12:00:00Z', 'EX1', 100))
        $script:TrendPortal = Start-Portal $script:TrendStore.FilePath
        $script:TrendReport = New-TrendReport $script:TrendStore 'trend-report'
    }

    It 'counts the weeks from Monday to Sunday over every stored day up to the end of the period, not only over the period, and flags the partial weeks' {
        $t = Get-TrendAnswer
        $t.available | Should -BeTrue
        $t.truncated | Should -BeFalse
        $t.from | Should -BeExactly '2026-09-09'
        $t.to | Should -BeExactly '2026-09-23'
        @($t.weeks).Count | Should -Be 3
        (Get-Series $t 'start') | Should -Be @('2026-09-07', '2026-09-14', '2026-09-21')
        (Get-Series $t 'end') | Should -Be @('2026-09-13', '2026-09-20', '2026-09-27')
        (Get-Series $t 'iso') | Should -Be @('2026-W37', '2026-W38', '2026-W39')
        (Get-Series $t 'partial') | Should -Be @($true, $false, $true)
        (Get-Series $t 'days') | Should -Be @(2, 2, 1)
        $t.coverage.usage.from | Should -BeExactly '2026-09-09'
        $t.coverage.usage.to | Should -BeExactly '2026-09-23'
        $t.coverage.mailReason | Should -BeNullOrEmpty
    }
    It 'counts a user once a week whatever its days and servers, and once in each week it is seen, in total and per server' {
        $t = Get-TrendAnswer
        (Get-Series $t 'users') | Should -Be @(2, 2, 1)
        (Get-Series $t 'requests') | Should -Be @(22, 13, 8)
        @($t.servers | ForEach-Object { $_.name }) | Should -Be @('EX1', 'EX2')
        ($t.servers[0].users -join ',') | Should -Be '2,2,1'
        ($t.servers[1].users -join ',') | Should -Be '1,1,0'
    }
    It 'counts the messages of the hourly statistics in the week of their hour, with the days of the report time zone' {
        $t = Get-TrendAnswer
        (Get-Series $t 'messages') | Should -Be @(7, 9, 4)
    }
    It 'counts the users on modern and on legacy authentication in each week with the rule of the Usage view, a user of two types under each' {
        $t = Get-TrendAnswer
        (Get-Series $t 'modern') | Should -Be @(0, 2, 1)
        (Get-Series $t 'legacy') | Should -Be @(2, 1, 0)
        (Get-Series $t 'basic') | Should -Be @(1, 0, 0)
        (Get-Series $t 'ntlm') | Should -Be @(1, 1, 0)
        (Get-Series $t 'kerberos') | Should -Be @(0, 0, 0)
    }
    It 'gives the same answer in the report description as in the portal, for the whole selection, a server in any letter case and a user' {
        Format-Json (Get-TrendAnswer) | Should -BeExactly (Format-Json (Get-ReportTrends $script:TrendReport))
        foreach ($server in 'EX2', 'ex2') {
            $expected = Get-ReportTrends (New-TrendReport $script:TrendStore "trend-$server" -Servers @($server))
            Format-Json (Get-TrendAnswer "&server=$server") | Should -BeExactly (Format-Json $expected) -Because $server
        }
        $ex2 = Get-TrendAnswer '&server=EX2'
        @($ex2.servers).Count | Should -Be 1
        (Get-Series $ex2 'users') | Should -Be @(1, 1, 0)
        (Get-Series $ex2 'requests') | Should -Be @(7, 6, 0)
        (Get-Series $ex2 'messages') | Should -Be @(0, 6, 0)
        (Get-Series $ex2 'modern') | Should -Be @(0, 1, 0)
        $user = Get-ReportTrends (New-TrendReport $script:TrendStore 'trend-user' -Users @('U1'))
        Format-Json (Get-TrendAnswer '&user=U1') | Should -BeExactly (Format-Json $user)
        (Get-Series $user 'users') | Should -Be @(1, 1, 1)
        (Get-Series $user 'requests') | Should -Be @(17, 3, 8)
        (Get-Series $user 'messages') | Should -Be @($null, $null, $null)
        $user.coverage.mailReason | Should -Not -BeNullOrEmpty
        $user.coverage.mail | Should -BeNullOrEmpty
    }
    It 'leaves out the weeks after the end of the selection and answers not available when nothing is stored up to it' {
        $early = Get-TrendAnswer '' $script:TrendPortal '2026-09-10T00:00:00Z' '2026-09-11T00:00:00Z'
        @($early.weeks).Count | Should -Be 1
        $early.to | Should -BeExactly '2026-09-10'
        (Get-Series $early 'partial') | Should -Be @($true)
        $before = Get-TrendAnswer '' $script:TrendPortal '2026-01-01T00:00:00Z' '2026-01-02T00:00:00Z'
        @($before.Keys) | Should -Be @('available')
        $before.available | Should -BeFalse
    }
    It 'says why the messages are missing when the hourly statistics are being computed, and still gives the other series' {
        $store = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'trend-dirty.sqlite'), $false, 'synthetic')
        try {
            Add-TrendUsage $store @(, @('2026-09-09', 'EX1', 'u1', 'Mapi', 10))
            Add-TrendMail $store @(, @('2026-09-09T10:00:00Z', 'EX1', 5))
            $store.Exec('INSERT INTO mail_stat_dirty(rollup_id) VALUES (1);')
            $portal = Start-Portal $store.FilePath
            $t = Get-TrendAnswer '' $portal '2026-09-09T00:00:00Z' '2026-09-10T00:00:00Z'
            (Get-Series $t 'users') | Should -Be @(1)
            (Get-Series $t 'messages') | Should -Be @($null)
            $t.coverage.mailReason | Should -Match 'being computed'
        } finally { $store.Dispose() }
    }
    It 'is written to an anonymised export with its figures untouched' {
        $clear = Get-ReportTrends $script:TrendReport
        $anonymised = Get-ReportTrends (New-TrendReport $script:TrendStore 'trend-anonymised' -Anonymise $true)
        Format-Json $anonymised.weeks | Should -BeExactly (Format-Json $clear.weeks)
        @($anonymised.servers).Count | Should -Be 2
        for ($i = 0; $i -lt 2; $i++) { ($anonymised.servers[$i].users -join ',') | Should -Be ($clear.servers[$i].users -join ',') }
    }
    It 'keeps its answer in the response cache, as the other views do: a repeat of the same selection is not read again, another selection is' {
        $get = { param([string]$From, [string]$To) Invoke-WebRequest -Uri ($script:TrendPortal.Url + "/api/usage/trends?to=$($To.Replace(':', '%3A'))&from=$($From.Replace(':', '%3A'))") -Headers @{ 'X-Portal-Token' = $script:TrendPortal.Token } -SkipHttpErrorCheck -TimeoutSec 60 }
        $from = '2026-09-12T00:00:00Z'; $to = '2026-09-20T00:00:00Z'
        $first = & $get $from $to
        $first.StatusCode | Should -Be 200
        ($first.Content | ConvertFrom-Json).cached | Should -BeFalse
        $second = & $get $from $to
        ($second.Content | ConvertFrom-Json).cached | Should -BeTrue
        $second.Content.Replace('{"cached":true,', '{"cached":false,') | Should -BeExactly $first.Content
        $other = & $get $from '2026-09-19T00:00:00Z'
        ($other.Content | ConvertFrom-Json).cached | Should -BeFalse
    }
}

Describe 'The weeks of the trends' {
    BeforeAll {
        $script:Weeks = $script:Assembly.GetType('ExchangeLogReport.UsageWeeks', $true)
        $script:ISOWeek = [Globalization.ISOWeek]
    }
    It 'starts every week on a Monday and names it as ISO 8601 does, from 2000 to 2040' {
        $number = $script:Weeks.GetMethod('DayNumber', $script:Static); $week = $script:Weeks.GetMethod('WeekNumber', $script:Static)
        $iso = $script:Weeks.GetMethod('IsoWeek', $script:Static); $text = $script:Weeks.GetMethod('DayText', $script:Static)
        $day = [DateTime]::new(2000, 1, 3)
        $checked = 0
        while ($day.Year -lt 2041) {
            $n = $number.Invoke($null, @($day.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)))
            $w = $week.Invoke($null, @($n))
            ($w * 7) | Should -Be ($n - ([int]$day.DayOfWeek + 6) % 7) -Because $day.ToString('yyyy-MM-dd')
            $text.Invoke($null, @([int]($w * 7))) | Should -BeExactly $day.AddDays(-(([int]$day.DayOfWeek + 6) % 7)).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
            $iso.Invoke($null, @([int]$w)) | Should -BeExactly ('{0:D4}-W{1:D2}' -f $script:ISOWeek::GetYear($day), $script:ISOWeek::GetWeekOfYear($day)) -Because $day.ToString('yyyy-MM-dd')
            $checked++
            $day = $day.AddDays(7 * 13)
        }
        $checked | Should -BeGreaterThan 100
        foreach ($bad in $null, '', '2026-9-1', '2026-13-01', '2026-02-30', 'abcd-ef-gh', '2026/09/01', '2026-09-011') { $number.Invoke($null, @($bad)) | Should -Be -1 -Because "'$bad'" }
    }
    It 'names the weeks across a year end, shows an empty week as zero and keeps the label of the week of the Monday' {
        $store = [ExchangeLogReport.Store]::new((Join-Path $script:Work 'trend-year.sqlite'), $false, 'synthetic')
        try {
            $rows = @(@('2026-12-07', 'EX1', 'z', 'Mapi', 1), @('2026-12-27', 'EX1', 'a', 'Mapi', 1), @('2026-12-28', 'EX1', 'b', 'Mapi', 2), @('2027-01-03', 'EX1', 'c', 'Mapi', 4), @('2027-01-04', 'EX1', 'd', 'Mapi', 8))
            $values = $rows | ForEach-Object { "('$($_[0])','$($_[1])','$($_[2])','$($_[3])',NULL,$($_[4]),$($_[4]),0,0,0,0,10,10,$script:Epoch,$script:Epoch,$script:Epoch,0,'10.0.0.1','agent')" }
            $store.Exec("INSERT INTO access_usage(day,server,user,protocol,mailbox,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms,client_ip,user_agent) VALUES $($values -join ',');")
            $portal = Start-Portal $store.FilePath
            $r = Invoke-WebRequest -Uri ($portal.Url + '/api/usage/trends?from=2027-01-05T00%3A00%3A00Z&to=2027-01-06T00%3A00%3A00Z') -Headers @{ 'X-Portal-Token' = $portal.Token } -SkipHttpErrorCheck
            $t = $r.Content | ConvertFrom-Json -AsHashtable
            @($t.weeks | ForEach-Object { $_.iso }) | Should -Be @('2026-W50', '2026-W51', '2026-W52', '2026-W53', '2027-W01')
            @($t.weeks | ForEach-Object { $_.start }) | Should -Be @('2026-12-07', '2026-12-14', '2026-12-21', '2026-12-28', '2027-01-04')
            @($t.weeks | ForEach-Object { $_.users }) | Should -Be @(1, 0, 1, 2, 1)
            @($t.weeks | ForEach-Object { $_.requests }) | Should -Be @(1, 0, 1, 6, 8)
            @($t.weeks | ForEach-Object { $_.days }) | Should -Be @(1, 0, 1, 2, 1)
            @($t.weeks | ForEach-Object { $_.partial }) | Should -Be @($false, $false, $false, $false, $true)
            @($t.weeks | ForEach-Object { $_.messages }) | Should -Be @($null, $null, $null, $null, $null)
            @($t.weeks | ForEach-Object { $_.modern }) | Should -Be @($null, $null, $null, $null, $null)
            $t.coverage.mailReason | Should -Not -BeNullOrEmpty
        } finally { $store.Dispose() }
    }
}

Describe 'The trends over rows that a database does not have to hold' {
    BeforeAll {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;

// The rows of the trends as the statements of the engine ask for them, in the order the engine reads them: the usage and the client rows by user and
// day, the requests by day, the messages by hour. Nothing is held: each row is made when it is read.
public sealed class TrendRows
{
    public string First, Last;
    public bool MailReady = true;
    public long[] Hours = new long[0], Counts = new long[0];
    public int Users;
    public string[] Days = new string[0], Servers = new[] { "EX1" };
    public int Every = 200000;
    public List<long> Samples;
    public List<string> Statements = new List<string>();
    public long Read;

    static readonly string[] Kinds = { "OAuth", "Negotiate", "Basic", "Kerberos" };

    public Func<string, string, string, IEnumerable<object[]>> Reader { get { return Run; } }

    void Tick() { if (Samples != null && ++Read % Every == 0) Samples.Add(GC.GetTotalMemory(true)); }

    IEnumerable<object[]> Run(string sql, string d0, string d1)
    {
        Statements.Add(sql);
        if (sql.StartsWith("SELECT MIN(day), MAX(day) FROM", StringComparison.Ordinal)) return First == null ? new object[0][] : new[] { new object[] { First, Last } };
        if (sql.StartsWith("SELECT COUNT(*) FROM sqlite_master", StringComparison.Ordinal)) return new[] { new object[] { MailReady ? 2L : 0L } };
        if (sql.StartsWith("SELECT EXISTS(SELECT 1 FROM mail_stat_dirty)", StringComparison.Ordinal)) return new[] { new object[] { 0L } };
        if (sql.StartsWith("SELECT MIN(hour_ms), MAX(hour_ms)", StringComparison.Ordinal)) return Hours.Length == 0 ? new object[0][] : new[] { new object[] { Hours[0], Hours[Hours.Length - 1] } };
        if (sql.StartsWith("SELECT hour_ms, SUM(n)", StringComparison.Ordinal)) return Mail();
        if (sql.StartsWith("SELECT day, SUM(requests)", StringComparison.Ordinal)) return PerDay();
        if (sql.StartsWith("SELECT user, day, server", StringComparison.Ordinal)) return PerUser(false);
        if (sql.StartsWith("SELECT user, day, auth_type", StringComparison.Ordinal)) return PerUser(true);
        throw new InvalidOperationException("Unexpected statement: " + sql);
    }

    IEnumerable<object[]> Mail() { for (int i = 0; i < Hours.Length; i++) yield return new object[] { Hours[i], Counts[i] }; }
    IEnumerable<object[]> PerDay() { foreach (var day in Days) yield return new object[] { day, 1000L }; }
    IEnumerable<object[]> PerUser(bool auth)
    {
        for (int u = 0; u < Users; u++)
        {
            string user = "user" + u.ToString("D8");
            for (int d = 0; d < Days.Length; d++)
            {
                Tick();
                yield return new object[] { user, Days[d], auth ? Kinds[(u + d) % Kinds.Length] : Servers[(u + d) % Servers.Length] };
            }
        }
    }
}
'@
        $script:Build = $script:Weeks.GetMethod('Build', $script:Static)
        function Invoke-Weeks($Source, [string]$Last, [TimeZoneInfo]$Zone = [TimeZoneInfo]::Utc, [string]$MailFilter = '', [string]$UsageWhere = ' FROM access_usage WHERE 1', [string]$ClientsWhere = ' FROM access_client WHERE 1') {
            $script:Build.Invoke($null, @($Source.Reader, $UsageWhere, $ClientsWhere, $MailFilter, $Last, $Zone))
        }
    }
    It 'holds the weeks and one user at a time: the memory kept does not grow with the number of rows or of users, and the figures are exact' {
        $days = @(); foreach ($start in 0..9) { $monday = [DateTime]::new(2026, 6, 1).AddDays(7 * $start); $days += $monday.ToString('yyyy-MM-dd'); $days += $monday.AddDays(3).ToString('yyyy-MM-dd') }
        $users = 60000
        $source = [TrendRows]::new()
        $source.First = $days[0]; $source.Last = $days[-1]; $source.Users = $users; $source.Days = [string[]]$days; $source.Servers = [string[]]@('EX1', 'EX2', 'EX3', 'EX4', 'EX5')
        $source.Hours = [long[]]@([DateTimeOffset]::Parse("$($days[0])T10:00:00Z").ToUnixTimeMilliseconds(), [DateTimeOffset]::Parse("$($days[-1])T10:00:00Z").ToUnixTimeMilliseconds()); $source.Counts = [long[]]@(3, 4)
        $samples = [Collections.Generic.List[long]]::new(); $source.Samples = $samples
        $answer = Invoke-Weeks $source $days[-1]
        $source.Read | Should -Be ($users * $days.Count * 2)
        $answer['weeks'].Count | Should -Be 10
        foreach ($week in $answer['weeks']) {
            $week['users'] | Should -Be $users
            $week['requests'] | Should -Be 2000
            $week['days'] | Should -Be 2
            $week['modern'] + $week['legacy'] | Should -BeGreaterOrEqual $users
            $week['modern'] | Should -BeGreaterThan 0
        }
        $answer['weeks'][0]['messages'] | Should -Be 3
        $answer['weeks'][9]['messages'] | Should -Be 4
        $answer['servers'].Count | Should -Be 5
        foreach ($server in $answer['servers']) { $server['users'][0] | Should -BeGreaterThan 0 }
        $samples.Count | Should -BeGreaterOrEqual 10
        ($samples[-1] - $samples[0]) | Should -BeLessThan (4MB) -Because "samples: $($samples -join ', ')"
    }
    It 'draws at most the last MaxWeeks weeks and says it left the older ones out' {
        $source = [TrendRows]::new()
        $source.First = '2019-01-07'; $source.Last = '2026-12-31'
        $answer = Invoke-Weeks $source '2026-12-31'
        $answer['truncated'] | Should -BeTrue
        $answer['weeks'].Count | Should -Be $script:Weeks.GetField('MaxWeeks', [Reflection.BindingFlags]'NonPublic,Static').GetRawConstantValue()
        $answer['weeks'][-1]['start'] | Should -BeExactly '2026-12-28'
        $answer['weeks'][0]['start'] | Should -BeExactly '2024-01-08'
        $answer['from'] | Should -BeExactly '2024-01-08'
        foreach ($week in $answer['weeks']) { $week['partial'] | Should -Be ($week['start'] -eq '2026-12-28') }
    }
    It 'puts an hour of the hourly statistics in the day of the zone of the report' {
        $hour = [DateTimeOffset]::Parse('2026-10-11T20:00:00Z').ToUnixTimeMilliseconds()
        $source = [TrendRows]::new()
        $source.First = '2026-10-05'; $source.Last = '2026-10-18'; $source.Hours = [long[]]@($hour); $source.Counts = [long[]]@(9)
        $utc = Invoke-Weeks $source '2026-10-18'
        @($utc['weeks'] | ForEach-Object { $_['messages'] }) | Should -Be @(9, $null)
        $east = Invoke-Weeks $source '2026-10-18' ([TimeZoneInfo]::CreateCustomTimeZone('east', [TimeSpan]::FromHours(11), 'east', 'east'))
        @($east['weeks'] | ForEach-Object { $_['messages'] }) | Should -Be @($null, 9)
        $west = Invoke-Weeks $source '2026-10-18' ([TimeZoneInfo]::CreateCustomTimeZone('west', [TimeSpan]::FromHours(-3), 'west', 'west'))
        @($west['weeks'] | ForEach-Object { $_['messages'] }) | Should -Be @(9, $null)
    }
    It 'does not depend on the regional settings of the machine: the same answer with a Buddhist, a Hijri and a French calendar' {
        $source = [TrendRows]::new()
        $source.First = '2026-12-21'; $source.Last = '2027-01-10'; $source.Users = 3; $source.Days = [string[]]@('2026-12-27', '2026-12-28', '2027-01-04')
        $source.Hours = [long[]]@([DateTimeOffset]::Parse('2026-12-28T10:00:00Z').ToUnixTimeMilliseconds()); $source.Counts = [long[]]@(5)
        $reference = Format-Json (Invoke-Weeks $source '2027-01-10')
        $thread = [Threading.Thread]::CurrentThread; $culture = $thread.CurrentCulture
        try {
            foreach ($name in 'th-TH', 'ar-SA', 'fr-FR', 'fa-IR') {
                $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($name)
                (Format-Json (Invoke-Weeks $source '2027-01-10')) | Should -BeExactly $reference -Because $name
            }
        } finally { $thread.CurrentCulture = $culture }
        $reference | Should -Match '2027-W01'
    }
    It 'reads the usage and the client rows in the order of their indexes, the requests by day and the hours in the order of their key, so that no list is built' {
        $source = [TrendRows]::new()
        $source.First = '2026-09-07'; $source.Last = '2026-09-20'; $source.Hours = [long[]]@([DateTimeOffset]::Parse('2026-09-08T10:00:00Z').ToUnixTimeMilliseconds()); $source.Counts = [long[]]@(1)
        [void](Invoke-Weeks $source '2026-09-20' ([TimeZoneInfo]::Utc) ' AND server=@s COLLATE NOCASE' ' FROM access_usage WHERE day >= @d0 AND day <= @d1 AND server=@s COLLATE NOCASE' ' FROM access_client WHERE day >= @d0 AND day <= @d1')
        $statements = @($source.Statements)
        $statements | Should -Contain 'SELECT user, day, server FROM access_usage INDEXED BY ix_usage_user WHERE day >= @d0 AND day <= @d1 AND server=@s COLLATE NOCASE ORDER BY user, day;'
        $statements | Should -Contain "SELECT user, day, auth_type FROM access_client INDEXED BY ix_client_user WHERE day >= @d0 AND day <= @d1 AND auth_type <> '' ORDER BY user, day;"
        $statements | Should -Contain 'SELECT day, SUM(requests) FROM access_usage WHERE day >= @d0 AND day <= @d1 AND server=@s COLLATE NOCASE GROUP BY day ORDER BY day;'
        @($statements | Where-Object { $_ -like 'SELECT hour_ms, SUM(n) FROM mail_stat_hour WHERE hour_ms >= * AND server=@s COLLATE NOCASE GROUP BY hour_ms ORDER BY hour_ms;' }).Count | Should -Be 1
    }
    It 'refuses a selection that is not in the shape it indexes' {
        $source = [TrendRows]::new()
        $source.First = '2026-09-07'; $source.Last = '2026-09-20'
        { Invoke-Weeks $source '2026-09-20' ([TimeZoneInfo]::Utc) '' ' FROM access_client WHERE 1' } | Should -Throw
    }
}