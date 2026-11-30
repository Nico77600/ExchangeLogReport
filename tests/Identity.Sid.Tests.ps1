#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
<#
    Exchange Log Report - unresolved security identifiers of token requests, evidence of the ActiveSync and EWS back ends (Pester 5 or later).
    Author  : Nicolas Fabert
    Version : 3.1.0

    Run:  Invoke-Pester -Path .\tests\Identity.Sid.Tests.ps1 -Output Detailed

    Exchange logs the user of a token (OAuth) request as the SID of the account. The ActiveSync back end logs the same SID as the user of the
    line and, in the "Log=" parameter, the address of the mailbox it opened (SmtpAdrs). The EWS back end (Logging\Ews) logs the same request as the front end,
    with the same RequestId, and the user as an address; it is read in the collection that reads the front-end request, for that join only. Every case runs from log files written here: no directory
    is queried. The accounts are Contoso accounts; the files are generated.
#>

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    # Every fixture falls in one local day, in the past: Base is three hours before now, or three hours before the start of the local day in
    # its first hours.
    function Get-TestBase([DateTimeOffset]$Now, [TimeZoneInfo]$Zone = [TimeZoneInfo]::Local) {
        $start = [DateTime]::SpecifyKind([TimeZoneInfo]::ConvertTime($Now, $Zone).Date, [DateTimeKind]::Unspecified)
        while ($Zone.IsInvalidTime($start)) { $start = $start.AddMinutes(15) }
        $dayStart = [DateTimeOffset]::new([TimeZoneInfo]::ConvertTimeToUtc($start, $Zone), [TimeSpan]::Zero)
        if ($Now - $dayStart -ge [TimeSpan]::FromHours(4.5)) { return $Now.AddHours(-3) }
        return $dayStart.AddHours(-3).AddMinutes(-5)
    }
    $script:Base = Get-TestBase ([DateTimeOffset]::UtcNow)
    function T([double]$Minutes, [switch]$W3C) {
        $t = $script:Base.AddMinutes($Minutes).UtcDateTime
        if ($W3C) { return $t.ToString('yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) }
        return $t.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", [Globalization.CultureInfo]::InvariantCulture)
    }

    $script:ProxyFields = 'DateTime,RequestId,MajorVersion,MinorVersion,BuildVersion,RevisionVersion,ClientRequestId,Protocol,UrlHost,UrlStem,ProtocolAction,AuthenticationType,IsAuthenticated,AuthenticatedUser,Organization,AnchorMailbox,UserAgent,ClientIpAddress,ServerHostName,HttpStatus,BackEndStatus,ErrorCode,Method,ProxyAction,TargetServer,TargetServerVersion,RoutingType,RoutingHint,BackEndCookie,ServerLocatorHost,ServerLocatorLatency,RequestBytes,ResponseBytes,TargetOutstandingRequests,AuthModulePerfContext,HttpPipelineLatency,CalculateTargetBackEndLatency,GlsLatencyBreakup,TotalGlsLatency,AccountForestLatencyBreakup,TotalAccountForestLatency,ResourceForestLatencyBreakup,TotalResourceForestLatency,ADLatency,SharedCacheLatencyBreakup,TotalSharedCacheLatency,ActivityContextLifeTime,ModuleToHandlerSwitchingLatency,ClientReqStreamLatency,BackendReqInitLatency,BackendReqStreamLatency,BackendProcessingLatency,BackendRespInitLatency,BackendRespStreamLatency,ClientRespStreamLatency,KerberosAuthHeaderLatency,HandlerCompletionLatency,RequestHandlerLatency,HandlerToModuleSwitchingLatency,ProxyTime,CoreLatency,RoutingLatency,HttpProxyOverhead,TotalRequestTime,RouteRefresherLatency,UrlQuery,BackEndGenericInfo,GenericInfo,GenericErrors,EdgeTraceId,DatabaseGuid,UserADObjectGuid,PartitionEndpointLookupLatency,RoutingStatus'
    $script:ProxyNames = $script:ProxyFields.Split(',')
    function ProxyLine([hashtable]$v) {
        $cells = foreach ($n in $script:ProxyNames) { $x = [string]$v[$n]; if ($x -match '[,"]') { '"' + $x.Replace('"', '""') + '"' } else { $x } }
        return $cells -join ','
    }
    function Write-Log([string]$Path, [string[]]$Lines) {
        [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
        [IO.File]::WriteAllText($Path, (($Lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($true))
    }

    # An HttpProxy line of the front end.
    function SidLine([double]$Min, [string]$Proto, [string]$User, [string]$Auth, [string]$Anchor, [string]$Stem, [string]$Query = '',
        [string]$Agent = 'Android-SAMSUNG-SM-S911B/101.10000', [string]$Ip = '10.1.2.10', [string]$RequestId = '') {
        ProxyLine @{ DateTime = (T $Min); RequestId = $(if ($RequestId) { $RequestId } else { [guid]::NewGuid().ToString() }); MajorVersion = 15; MinorVersion = 2; Protocol = $Proto; UrlHost = 'mail.contoso.test'; UrlStem = $Stem
            AuthenticationType = $Auth; IsAuthenticated = $true; AuthenticatedUser = $User; AnchorMailbox = $Anchor; UserAgent = $Agent; ClientIpAddress = $Ip
            ServerHostName = 'EXCH01'; HttpStatus = 200; BackEndStatus = 200; Method = 'POST'; TargetServer = 'exch01.contoso.test'; RoutingType = 'IntraForest'
            RequestBytes = 300; ResponseBytes = 900; TotalRequestTime = 30; UrlQuery = $Query }
    }
    $script:EasStem = '/Microsoft-Server-ActiveSync/default.eas'
    $script:EasAgent = 'Apple-iPhone16C1/2201.1'
    # Token requests of one SID on ActiveSync, at the given minutes.
    function Write-TokenLines([string]$Lab, [string]$File, [string]$Sid, [double[]]$Minutes, [string]$Query = '?Cmd=Sync&DeviceId=DEV1&DeviceType=iPhone') {
        $lines = foreach ($m in $Minutes) { SidLine $m 'Eas' $Sid 'Bearer' "OAuthActAsUser:$Sid" $script:EasStem $Query -Agent $script:EasAgent -Ip '10.1.2.20' }
        Write-Log (Join-Path $Lab "logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\$File") (@("#Fields: $script:ProxyFields") + $lines)
    }
    # Back-end (IIS W3SVC2) lines: the SID as the user, the Log= parameter as given.
    $script:BeFields = '#Fields: date time s-ip cs-method cs-uri-stem cs-uri-query s-port cs-username c-ip cs(User-Agent) cs(Referer) sc-status sc-substatus sc-win32-status sc-bytes cs-bytes time-taken'
    function BeLine([double]$Min, [string]$User, [string]$Log, [string]$Query = 'Cmd=Sync&DeviceId=DEV1&DeviceType=iPhone') {
        $q = if ($Log) { "$Query&Log=$Log" } else { $Query }
        "$(T $Min -W3C) 10.0.0.1 POST /Microsoft-Server-ActiveSync/Proxy/default.eas $q 444 $User 10.0.0.1 $script:EasAgent - 200 0 0 300 400 60"
    }
    function Write-BackEnd([string]$Lab, [string]$File, [string[]]$Lines, [int]$Age = 1) {
        $path = Join-Path $Lab "logs-src\EXCH01\inetpub\W3SVC2\$File"
        Write-Log $path (@('#Software: Microsoft Internet Information Services 10.0', '#Version: 1.0', "#Date: $(T 0 -W3C)", $script:BeFields) + $Lines)
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddMinutes(-10 * $Age))
    }

    # EWS back end (Logging\Ews): a line per request, joined to the front-end line by RequestId. The user is an address.
    $script:EwsFields = 'DateTime,RequestId,MajorVersion,MinorVersion,BuildVersion,RevisionVersion,ClientRequestId,AuthenticationType,IsAuthenticated,AuthenticatedUser,Organization,UserAgent,VersionInfo,ClientIpAddress,ServerHostName,FrontEndServer,SoapAction,HttpStatus,RequestSize,ResponseSize,ErrorCode,ImpersonatedUser'
    function EwsLine([double]$Min, [string]$RequestId, [string]$User, [string]$Auth = 'Bearer', [string]$Impersonated = '') {
        $cells = @((T $Min), $RequestId, '15', '2', '1544', '4', [guid]::NewGuid().ToString(), $Auth, 'true', $User, 'contoso.test', 'ExampleMail/0.1.0 (Android 15; Example-Phone)', 'Exchange2016',
            '203.0.113.88 10.1.2.1', 'EXCH01', 'EXCH01.CONTOSO.TEST', 'GetItem', '200', '900', '12000', 'NoError', $Impersonated)
        return ($cells | ForEach-Object { if ($_ -match '[,"]') { '"' + $_.Replace('"', '""') + '"' } else { $_ } }) -join ','
    }
    function Write-EwsBackEnd([string]$Lab, [string]$File, [string[]]$Lines, [int]$Age = 1) {
        $path = Join-Path $Lab "logs-src\EXCH01\Exchange\Logging\Ews\$File"
        Write-Log $path (@('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Ews Logs', "#Date: $(T 0)", "#Fields: $script:EwsFields", $script:EwsFields) + $Lines)
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddMinutes(-10 * $Age))
    }
    # Token requests of one SID on EWS at the given minutes, one request id each (returned); the Smtp~ anchor is the mailbox the request targets.
    function Write-EwsRequests([string]$Lab, [string]$File, [string]$Sid, [double[]]$Minutes, [string]$Auth = 'Bearer') {
        $ids = foreach ($m in $Minutes) { [guid]::NewGuid().ToString() }
        $lines = for ($i = 0; $i -lt $Minutes.Count; $i++) { SidLine $Minutes[$i] 'Ews' $Sid $Auth 'Smtp~shared@contoso.test' '/EWS/Exchange.asmx' -Agent 'ExampleMail/0.1.0 (Android 15; Example-Phone)' -Ip '203.0.113.88' -RequestId $ids[$i] }
        Write-Log (Join-Path $Lab "logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\$File") (@("#Fields: $script:ProxyFields") + $lines)
        return $ids
    }
    # One collection of the first server through Invoke-ExlCollection, which plans the conditional EWS source while ResolveSids is on.
    function Invoke-EwsCollection($Settings) {
        $log = [IO.StringWriter]::new()
        $module = Get-Module ExchangeLogReport
        $saved = & $module { $s = $script:LogWriter; $script:LogWriter = $args[0]; $s } $log
        try {
            $store = Open-ExlStore -Settings $Settings
            try {
                $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
                $result = & $module {
                    param($s, $st, $r)
                    Invoke-ExlCollection -Store $st -Settings $s -RunId $r -Servers @($s.Servers[0]) 6>$null
                } $Settings $store $run
                $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
            } finally { $store.Dispose() }
        } finally { & $module { $script:LogWriter = $args[0] } $saved }
        return $log.ToString()
    }

    function New-SidLab([string]$Name, [hashtable]$Replace = @{}) {
        $dir = Join-Path $TestDrive "lab-$Name"
        $exchange = Join-Path $dir 'logs-src\EXCH01\Exchange'; $iis = Join-Path $dir 'logs-src\EXCH01\inetpub'
        foreach ($d in (Join-Path $exchange 'Logging\HttpProxy\Eas'), (Join-Path $iis 'W3SVC2')) { [void][IO.Directory]::CreateDirectory($d) }
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $servers = "Servers = @(`r`n        @{ Name = 'EXCH01'; ExchangePath = '$exchange'; IisLogPath = '$iis' }`r`n    )"
        $text = [regex]::Replace($text, "(?ms)^    Servers = @\(.*?^    \)", $servers.Replace('$', '$$'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'").Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0')
        foreach ($k in $Replace.Keys) { $text = $text.Replace($k, $Replace[$k]) }
        $path = Join-Path $dir 'test.config.psd1'
        [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($true))
        return $dir
    }
    function Get-SidSettings([string]$Dir) { Import-ExlConfiguration -Path (Join-Path $Dir 'test.config.psd1') -Root $script:Root }

    function Invoke-TestCollection($Settings) {
        $store = Open-ExlStore -Settings $Settings
        try {
            $run = $store.StartRun('Collect', 'test', 'test', '1.0.0')
            $result = & (Get-Module ExchangeLogReport) { param($s, $st, $r) Invoke-ExlCollection -Store $st -Settings $s -RunId $r -Servers @($s.Servers[0]) 6>$null } $Settings $store $run
            $store.EndRun($run, 'Completed', $result.Files, $result.Bytes, $result.Lines, $result.Kept, $result.Noise, $null)
            return $result
        } finally { $store.Dispose() }
    }
    # The collection log of the module (Write-ExlLog) into a string, for one collection.
    function Invoke-SidCollection($Settings) {
        $log = [IO.StringWriter]::new()
        $saved = & (Get-Module ExchangeLogReport) { $s = $script:LogWriter; $script:LogWriter = $args[0]; $s } $log
        try { [void](Invoke-TestCollection $Settings) } finally { & (Get-Module ExchangeLogReport) { $script:LogWriter = $args[0] } $saved }
        return $log.ToString()
    }
    function Get-SidStatus($Settings) {
        & (Get-Module ExchangeLogReport) { param($se) $store = Open-ExlStore -Settings $se -ReadOnly; try { Show-ExlStatus -Store $store -Settings $se } finally { $store.Dispose() } } $Settings 6>&1 | Out-String
    }
    function Query($Settings, [string]$Sql) {
        $store = Open-ExlStore -Settings $Settings -ReadOnly
        try { return , $store.Query($Sql, $null).Rows } finally { $store.Dispose() }
    }
    function Exec($Settings, [string]$Sql) {
        $store = Open-ExlStore -Settings $Settings
        try { $store.Exec($Sql) } finally { $store.Dispose() }
    }
    function SidRows($Settings, [string]$Sql) { foreach ($r in (Query $Settings $Sql)) { , $r } }
    function Id($Settings, [string]$Sid) { SidRows $Settings "SELECT sid, user, status, names, hints, lines, applied_ms FROM identity_map WHERE sid='$($Sid.ToLowerInvariant())'" }
    function Count1($Settings, [string]$Sql) { [long](Query $Settings $Sql)[0][0] }
    function Meta($Settings, [string]$Key) { (Query $Settings "SELECT COUNT(*) FROM metadata WHERE key='$Key'")[0][0] }
    function MetaValue($Settings, [string]$Key) { $r = @(Query $Settings "SELECT value FROM metadata WHERE key='$Key'")[0]; if ($r.Count) { [string]$r[0][0] } else { $null } }
    # No row of a SID is left in any table the pass renames.
    function Assert-NoRowsUnder($Settings, [string]$User) {
        foreach ($table in 'access_usage', 'access_client', 'client_session', 'access_event') { Count1 $Settings "SELECT COUNT(*) FROM $table WHERE user='$User'" | Should -Be 0 -Because "$table under $User" }
    }
    function Invoke-InCulture([string]$Name, [scriptblock]$Block) {
        $saved = @([Globalization.CultureInfo]::CurrentCulture, [Globalization.CultureInfo]::DefaultThreadCurrentCulture, [Globalization.CultureInfo]::DefaultThreadCurrentUICulture)
        try {
            $c = [Globalization.CultureInfo]::GetCultureInfo($Name)
            [Globalization.CultureInfo]::CurrentCulture = $c; [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $c; [Globalization.CultureInfo]::DefaultThreadCurrentUICulture = $c
            & $Block
        } finally {
            [Globalization.CultureInfo]::CurrentCulture = $saved[0]; [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $saved[1]; [Globalization.CultureInfo]::DefaultThreadCurrentUICulture = $saved[2]
        }
    }

    $script:Ghost = 'S-1-5-21-1-2-3-9999'; $script:Hank = 'S-1-5-21-1-2-3-1110'
}

Describe 'Address of the ActiveSync back end' {
    BeforeAll {
        # EasMailboxOf(query, from, ref lastRaw, ref lastAddress): the address of the SmtpAdrs token of the Log= parameter, else null.
        $script:Method = [ExchangeLogReport.Collector].GetMethod('EasMailboxOf', [Reflection.BindingFlags]'Static,NonPublic')
        function Read-Address([string]$Log) {
            $query = "Cmd=Sync&Log=$Log"
            $args2 = [object[]]@($query, ($query.IndexOf('Log=') + 4), $null, $null)
            return $script:Method.Invoke($null, $args2)
        }
    }

    It 'reads the value up to the next key, whatever it holds' -ForEach @(
        @{ Log = 'Ver1:161_HH:mail.contoso.test_SmtpAdrs:ghost%40contoso.test_Fet:38_Mbx:EXCH01'; Want = 'ghost@contoso.test' }
        @{ Log = 'SmtpAdrs:first_last%40contoso.test_Fet:38'; Want = 'first_last@contoso.test' }
        @{ Log = 'SmtpAdrs:first_last_x%40contoso.test'; Want = 'first_last_x@contoso.test' }
        @{ Log = 'Ver1:1_SmtpAdrs:First.Last%40Contoso.TEST_Cafe:EXCH02.CONTOSO.TEST'; Want = 'first.last@contoso.test' }
        @{ Log = 'smtpadrs:a%2Bb%40contoso.test'; Want = 'a+b@contoso.test' }
        @{ Log = 'SmtpAdrs:o%27brien%40contoso.test_Fet:1'; Want = "o'brien@contoso.test" }
        @{ Log = 'SmtpAdrs:ghost@contoso.test_Fet:38'; Want = 'ghost@contoso.test' }
    ) {
        Read-Address $Log | Should -BeExactly $Want
    }

    It 'accepts only a token that starts a key' {
        Read-Address 'XSmtpAdrs:ghost%40contoso.test' | Should -BeNullOrEmpty
        Read-Address 'Ver1:1_NotSmtpAdrs:ghost%40contoso.test' | Should -BeNullOrEmpty
        Read-Address 'Ver1:1_Fet:38' | Should -BeNullOrEmpty
        Read-Address 'SmtpAdrs:' | Should -BeNullOrEmpty
        Read-Address 'SmtpAdrs:_Fet:38' | Should -BeNullOrEmpty
    }

    It 'stops at the next parameter of the query' {
        $query = 'Cmd=Sync&Log=Ver1:1_SmtpAdrs:ghost%40contoso.test&User=jane%40contoso.test'
        $args2 = [object[]]@($query, ($query.IndexOf('Log=') + 4), $null, $null)
        $script:Method.Invoke($null, $args2) | Should -BeExactly 'ghost@contoso.test'
        $query = 'Cmd=Sync&Log=Ver1:1&User=SmtpAdrs:jane%40contoso.test'
        $args2 = [object[]]@($query, ($query.IndexOf('Log=') + 4), $null, $null)
        $script:Method.Invoke($null, $args2) | Should -BeNullOrEmpty
    }

    It 'rejects what is not a well-formed address, without throwing' -ForEach @(
        @{ Log = 'SmtpAdrs:x%40contoso.test%3Banchor%3Acontoso%5Cvictim%3D9' }
        @{ Log = 'SmtpAdrs:%3Cscript%3Ealert(1)%3C%2Fscript%3E%40contoso.test' }
        @{ Log = 'SmtpAdrs:a%00b%40contoso.test' }
        @{ Log = 'SmtpAdrs:a%0D%0Ab%40contoso.test' }
        @{ Log = 'SmtpAdrs:a%20b%40contoso.test' }
        @{ Log = 'SmtpAdrs:%40contoso.test' }
        @{ Log = 'SmtpAdrs:ghost%40' }
        @{ Log = 'SmtpAdrs:ghost%40contoso' }
        @{ Log = 'SmtpAdrs:ghost%40contoso.' }
        @{ Log = 'SmtpAdrs:ghost%40.contoso.test' }
        @{ Log = 'SmtpAdrs:ghost%40-contoso.test' }
        @{ Log = 'SmtpAdrs:ghost%40contoso..test' }
        @{ Log = 'SmtpAdrs:ghost%40contoso.123' }
        @{ Log = 'SmtpAdrs:ghost%40a%40contoso.test' }
        @{ Log = 'SmtpAdrs:.ghost%40contoso.test' }
        @{ Log = 'SmtpAdrs:gh..ost%40contoso.test' }
        @{ Log = 'SmtpAdrs:%C3%A9ric%40contoso.test' }
        @{ Log = 'SmtpAdrs:ghost%40contoso.t%C3%A9st' }
        @{ Log = 'SmtpAdrs:%22ghost%22%40contoso.test' }
        @{ Log = 'SmtpAdrs:ghost%4' }
        @{ Log = 'SmtpAdrs:ghost%' }
        @{ Log = 'SmtpAdrs:%FF%FE%40contoso.test' }
        @{ Log = 'SmtpAdrs:ghos%E2%84%AA%40contoso.test' }
        @{ Log = 'SmtpAdrs:ghost%40contoso.test%20' }
    ) {
        Read-Address $Log | Should -BeNullOrEmpty
    }

    It 'rejects a value of a megabyte, and a local part over 64 characters' {
        Read-Address ('SmtpAdrs:' + ('a' * 1000000) + '%40contoso.test') | Should -BeNullOrEmpty
        Read-Address ('SmtpAdrs:' + ('a' * 65) + '%40contoso.test') | Should -BeNullOrEmpty
        Read-Address ('SmtpAdrs:' + ('a' * 64) + '%40contoso.test') | Should -BeExactly (('a' * 64) + '@contoso.test')
        Read-Address ('SmtpAdrs:ghost%40' + ('a' * 250) + '.test') | Should -BeNullOrEmpty
    }

    It 'reuses the last value for the same text, and reads the next one' {
        $query = 'Cmd=Sync&Log=SmtpAdrs:ghost%40contoso.test_Fet:1'
        $args2 = [object[]]@($query, ($query.IndexOf('Log=') + 4), $null, $null)
        $script:Method.Invoke($null, $args2) | Should -BeExactly 'ghost@contoso.test'
        $args2[2] | Should -BeExactly 'ghost%40contoso.test'
        $query = 'Cmd=Sync&Log=SmtpAdrs:jane%40contoso.test_Fet:1'
        $args2[0] = $query
        $script:Method.Invoke($null, $args2) | Should -BeExactly 'jane@contoso.test'
        $args2[2] | Should -BeExactly 'jane%40contoso.test'
    }
}

Describe 'Security identifiers named by the ActiveSync back end' {
    # ghost (9999) and the other SIDs only ever use a token; the ActiveSync back end names the mailbox each one opened. hank (1110) also has
    # lines of his own account (the anchor of his Basic requests), and the back end names h.ank@ for his SID: another local part than his account.
    BeforeAll {
        $script:Lab = New-SidLab 'main'
        $S = @{ Ghost = $script:Ghost; First = 'S-1-5-21-1-2-3-9998'; Plus = 'S-1-5-21-1-2-3-9997'; Dora = 'S-1-5-21-1-2-3-9996'; Two = 'S-1-5-21-1-2-3-9995'; Bare = 'S-1-5-21-1-2-3-9994' }
        $script:Sids = $S
        $proxy = 'HttpProxy_2026100109'
        Write-TokenLines $script:Lab "$proxy-1.LOG" $S.Ghost @(40, 41) '?Cmd=Sync&User=ghost@contoso.test&DeviceId=GHOST1&DeviceType=iPhone'
        Write-TokenLines $script:Lab "$proxy-2.LOG" $S.First @(40, 41, 42)
        Write-TokenLines $script:Lab "$proxy-3.LOG" $S.Plus @(40, 41)
        Write-TokenLines $script:Lab "$proxy-4.LOG" $S.Dora @(40, 41) '?Cmd=Sync&User=jane@contoso.test&DeviceId=DORA1&DeviceType=iPhone'
        Write-TokenLines $script:Lab "$proxy-5.LOG" $S.Two @(40, 41)
        Write-TokenLines $script:Lab "$proxy-6.LOG" $S.Bare @(40, 41)
        Write-TokenLines $script:Lab "$proxy-7.LOG" $script:Hank @(50, 51) '?Cmd=Sync&User=hank@contoso.test&DeviceId=HANK1&DeviceType=iPhone'
        # Rows stored under the address: ghost's own Negotiate request on EWS, in the form the UPN gives.
        Write-Log (Join-Path $script:Lab 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'ghost@contoso.test' 'Negotiate' 'SMTP:ghost@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12')
            (SidLine 37 'Ews' 'ghost@contoso.test' 'Negotiate' 'SMTP:ghost@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        # hank's own Basic requests: the anchor names his SID.
        Write-Log (Join-Path $script:Lab 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-8.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 30 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&User=hank@contoso.test&DeviceId=HANK1&DeviceType=iPhone')
            (SidLine 30.5 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&User=hank@contoso.test&DeviceId=HANK1&DeviceType=iPhone')
            (SidLine 31 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&User=hank@contoso.test&DeviceId=HANK1&DeviceType=iPhone'))
        Write-BackEnd $script:Lab 'u_ex261002.log' @(
            (BeLine 40 $S.Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38_Mbx:EXCH01')
            (BeLine 41 $S.Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38_Mbx:EXCH01')
            # An underscore, mixed case, and the SID in upper case on one line and lower case on the other.
            (BeLine 40 $S.First 'Ver1:161_SmtpAdrs:First_Last%40Contoso.TEST_Fet:38')
            (BeLine 41 $S.First.ToLowerInvariant() 'Ver1:161_SmtpAdrs:first_last%40contoso.test_Fet:38')
            (BeLine 42 $S.First 'Ver1:161_SmtpAdrs:FIRST_LAST%40CONTOSO.TEST_Fet:38')
            (BeLine 40 $S.Plus 'Ver1:161_SmtpAdrs:a%2Bb%40contoso.test_Fet:38')
            (BeLine 41 $S.Plus 'Ver1:161_SmtpAdrs:a%2Bb%40contoso.test_Fet:38')
            # The device reports another account in the URL: only a hint.
            (BeLine 40 $S.Dora 'Ver1:161_SmtpAdrs:dora%40contoso.test_Fet:38' 'Cmd=Sync&User=jane%40contoso.test&DeviceId=DORA1&DeviceType=iPhone')
            (BeLine 41 $S.Dora 'Ver1:161_SmtpAdrs:dora%40contoso.test_Fet:38' 'Cmd=Sync&User=jane%40contoso.test&DeviceId=DORA1&DeviceType=iPhone')
            # Two addresses for one SID.
            (BeLine 40 $S.Two 'Ver1:161_SmtpAdrs:two1%40contoso.test_Fet:38')
            (BeLine 41 $S.Two 'Ver1:161_SmtpAdrs:two2%40contoso.test_Fet:38')
            # A SID whose lines carry no address.
            (BeLine 40 $S.Bare 'Ver1:161_Fet:38')
            (BeLine 41 $S.Bare '')
            (BeLine 50 $script:Hank 'Ver1:161_SmtpAdrs:h.ank%40contoso.test_Fet:38' 'Cmd=Sync&User=hank%40contoso.test&DeviceId=HANK1&DeviceType=iPhone')
            (BeLine 51 $script:Hank 'Ver1:161_SmtpAdrs:h.ank%40contoso.test_Fet:38' 'Cmd=Sync&User=hank%40contoso.test&DeviceId=HANK1&DeviceType=iPhone'))
        $script:Settings = Get-SidSettings $script:Lab
        $script:Log = Invoke-SidCollection $script:Settings
    }

    It 'resolves a SID the back end names with one address, merges its rows with the rows of exactly that address, and leaves none under the SID' {
        $sid = $script:Ghost.ToLowerInvariant()
        Assert-NoRowsUnder $script:Settings $sid
        $row = Id $script:Settings $sid
        $row[1] | Should -Be 'ghost@contoso.test'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'eas-mailbox:ghost@contoso.test=2'
        $row[4] | Should -Be 'ghost@contoso.test=2'
        $row[5] | Should -Be 2
        $row[6] | Should -Not -BeNullOrEmpty
        # 2 token requests of the SID and the 2 EWS requests logged under the address.
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test' AND protocol='Eas'" | Should -Be 2
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 4
        Count1 $script:Settings "SELECT COUNT(*) FROM client_session WHERE user='ghost@contoso.test' AND protocol='Eas'" | Should -Be 1
        $script:Log | Should -Match ([regex]::Escape("$sid -> ghost@contoso.test, eas-mailbox"))
        Count1 $script:Settings "SELECT COUNT(*) FROM session_step WHERE session_id NOT IN (SELECT id FROM client_session)" | Should -Be 0
    }

    It 'reads an address with an underscore and mixed case, and a SID in upper or lower case' {
        $sid = $script:Sids.First.ToLowerInvariant()
        Assert-NoRowsUnder $script:Settings $sid
        $row = Id $script:Settings $sid
        $row[1] | Should -Be 'first_last@contoso.test'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'eas-mailbox:first_last@contoso.test=3'
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='first_last@contoso.test'" | Should -Be 3
        $plus = Id $script:Settings $script:Sids.Plus
        $plus[1] | Should -Be 'a+b@contoso.test'
        $plus[3] | Should -Be 'eas-mailbox:a+b@contoso.test=2'
    }

    It 'keeps the account the device reports in the URL as a hint, and the resolution unchanged' {
        $row = Id $script:Settings $script:Sids.Dora
        $row[1] | Should -Be 'dora@contoso.test'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'eas-mailbox:dora@contoso.test=2'
        $row[4] | Should -Be 'jane@contoso.test=2'
        Count1 $script:Settings "SELECT COUNT(*) FROM access_usage WHERE user='jane@contoso.test'" | Should -Be 0
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='dora@contoso.test'" | Should -Be 2
    }

    It 'does not resolve a SID the back end names with two addresses, and leaves its rows under the SID' {
        $sid = $script:Sids.Two.ToLowerInvariant()
        $row = Id $script:Settings $sid
        $row[2] | Should -Be 'unresolved'
        [string]$row[1] | Should -BeNullOrEmpty
        $row[3] | Should -Be 'eas-mailbox:two1@contoso.test=1;eas-mailbox:two2@contoso.test=1'
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='$sid'" | Should -Be 2
        Count1 $script:Settings "SELECT COUNT(*) FROM access_usage WHERE user LIKE 'two%@contoso.test'" | Should -Be 0
    }

    It 'leaves a SID the back end gives no address for as it is' {
        $sid = $script:Sids.Bare.ToLowerInvariant()
        $row = Id $script:Settings $sid
        $row[2] | Should -Be 'unresolved'
        [string]$row[3] | Should -BeNullOrEmpty
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='$sid'" | Should -Be 2
    }

    It 'resolves to the account of the anchor, not ambiguous, when the address has another local part than the account' {
        $sid = $script:Hank.ToLowerInvariant()
        $row = Id $script:Settings $sid
        $row[1] | Should -Be 'contoso\hank'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'anchor:contoso\hank=3;eas-mailbox:h.ank@contoso.test=2'
        Assert-NoRowsUnder $script:Settings $sid
        Assert-NoRowsUnder $script:Settings 'h.ank@contoso.test'
        Count1 $script:Settings "SELECT SUM(requests) FROM access_usage WHERE user='contoso\hank'" | Should -Be 5
        $script:Log | Should -Match ([regex]::Escape("$sid -> contoso\hank, anchor"))
    }

    It 'marks the scan of the back-end files done in a database that had no file to read, and says nothing' {
        MetaValue $script:Settings 'identity_evidence_scan_eas' | Should -Be '1'
        Meta $script:Settings 'identity_evidence_scan_eas_cursor' | Should -Be 0
        $script:Log | Should -Not -Match 'back-end file\(s\) already collected'
    }

    It 'shows the evidence in the Identifiers of the report and in the status' {
        $stored = @(SidRows $script:Settings "SELECT sid,user,status,names,hints,lines,first_ms,last_ms FROM identity_map WHERE sid='$($script:Ghost.ToLowerInvariant())'")[0]
        $identifiers = [Collections.Generic.Dictionary[string, Collections.Generic.List[object[]]]]::new()
        [ExchangeLogReport.ReportBuilder].GetMethod('AddIdentity', [Reflection.BindingFlags]'Static,NonPublic').Invoke($null, @($identifiers, [object[]]$stored, [Func[long, object]] { param($x) $x }))
        $identifiers['ghost@contoso.test'][0][1] | Should -Be 'resolved'
        $identifiers['ghost@contoso.test'][0][2] | Should -Be 'eas-mailbox:ghost@contoso.test=2'
        { Get-SidStatus $script:Settings } | Should -Not -Throw
        Get-SidStatus $script:Settings | Should -Match 'Security identifiers'
    }

    It 'stores only well-formed evidence texts' {
        foreach ($row in (SidRows $script:Settings 'SELECT names FROM identity_map WHERE names IS NOT NULL')) {
            foreach ($part in ([string]$row[0]).Split(';')) { $part | Should -Match "^(anchor|mapi-backend|eas-mailbox|file|days):[a-z0-9@._+'\\-]+=[0-9-]+$" }
        }
    }

    It 'reads the shape of the lines of a server: a token account is named by the address the server wrote, whatever the URL says' {
        $dir = New-SidLab 'fixture'
        $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures\P03\eas-backend-token.txt'))
        $text = [regex]::Replace($text, '@@T(\d+)@@', { param($m) T ([double]$m.Groups[1].Value) -W3C })
        $path = Join-Path $dir 'logs-src\EXCH01\inetpub\W3SVC2\u_ex261002.log'
        Write-Log $path ($text -split "`r?`n")
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddMinutes(-10))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        $expected = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures\P03\expected.json') -Raw | ConvertFrom-Json
        foreach ($sid in $expected.sids.PSObject.Properties) {
            $row = Id $s $sid.Name
            $row[2] | Should -Be 'resolved' -Because $sid.Name
            $row[1] | Should -Be $sid.Value.resolvesTo -Because $sid.Name
            $row[3] | Should -Be $sid.Value.evidence -Because $sid.Name
            $row[5] | Should -Be 0
        }
        Count1 $s "SELECT COUNT(*) FROM identity_map WHERE sid NOT LIKE 's-1-%'" | Should -Be 0
    }
}

Describe 'Ranking of the back-end address' {
    It 'resolves to the file entry, without reporting it, when the back end names another address' {
        $dir = New-SidLab 'file-wins' @{ "IdentityMapFile        = ''" = "IdentityMapFile        = '$TestDrive\lab-file-wins\identities.psd1'" }
        Set-Content -LiteralPath (Join-Path $dir 'identities.psd1') -Value "@{ '$($script:Ghost)' = 'CONTOSO\ghostfile' }"
        Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 40 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'), (BeLine 41 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        $log = Invoke-SidCollection $s
        $row = Id $s $script:Ghost
        $row[1] | Should -Be 'contoso\ghostfile'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'eas-mailbox:ghost@contoso.test=2;file:contoso\ghostfile=1'
        Assert-NoRowsUnder $s $script:Ghost.ToLowerInvariant()
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\ghostfile'" | Should -Be 2
        Count1 $s "SELECT COUNT(*) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 0
        $log | Should -Not -Match 'ignored'
        Get-SidStatus $s | Should -Not -Match 'ignored'
    }

    It 'never makes a SID ambiguous against the anchor or the MAPI back end, and keeps the other account''s rows' {
        $dir = New-SidLab 'stronger'
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 30 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&DeviceId=HANK1&DeviceType=iPhone')
            (SidLine 50 'Eas' $script:Hank 'Bearer' "OAuthActAsUser:$($script:Hank)" $script:EasStem '?Cmd=Sync&DeviceId=HANK1&DeviceType=iPhone' -Agent $script:EasAgent -Ip '10.1.2.20'))
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'jane@contoso.test' 'Negotiate' 'SMTP:jane@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        # The back end names jane's address for hank's SID, a different account altogether.
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 50 $script:Hank 'Ver1:161_SmtpAdrs:jane%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        $row = Id $s $script:Hank
        $row[1] | Should -Be 'contoso\hank'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'anchor:contoso\hank=1;eas-mailbox:jane@contoso.test=1'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='jane@contoso.test'" | Should -Be 1
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\hank'" | Should -Be 2
    }

    It 'uses the address only when no other log evidence names the SID: one day of the MAPI back end is not overridden' {
        $dir = New-SidLab 'mapi-one-day'
        $mapiFields = 'DateTime,RequestId,RequestType,HttpStatusCode,ResponseCode,StatusCode,ReturnCode,TotalRequestLatency,AuthenticatedUserEmail,UPN,MailboxId,ClientIP,SourceCafeServer,MapiClientInfo,ClientSoftware,ClientSoftwareVersion,ClientMode,AuthenticatedUser'
        $mbx = '7a2b3c4d-1111-4222-8333-944455566688'; $ci = '{B1B2C3D4-0000-4000-8000-0000000000BB}'
        $outlook = 'Microsoft Office/16.0 (Windows NT 10.0; Microsoft Outlook 16.0.17928; Pro)'
        $req = "R:{9F00AA11-2222-4333-8444-555566667788}:11;RT:Execute;CI:$($ci):1;CID:<null>"
        # The Outlook instance is in the ClientRequestId of the front-end lines.
        $tokenLine = ProxyLine @{ DateTime = (T 45); RequestId = [guid]::NewGuid().ToString(); MajorVersion = 15; MinorVersion = 2; Protocol = 'Mapi'; UrlHost = 'mail.contoso.test'; UrlStem = '/mapi/emsmdb/'
            AuthenticationType = 'Bearer'; IsAuthenticated = $true; AuthenticatedUser = 'S-1-5-21-1-2-3-1140'; AnchorMailbox = "MailboxGuid~$mbx"; UserAgent = $outlook; ClientIpAddress = '10.1.2.40'
            ServerHostName = 'EXCH01'; HttpStatus = 200; BackEndStatus = 200; Method = 'POST'; TargetServer = 'exch01.contoso.test'; RoutingType = 'IntraForest'; UrlQuery = "?MailboxId=$mbx@contoso.test"; ClientRequestId = $req }
        $negotiate = ProxyLine @{ DateTime = (T 44); RequestId = [guid]::NewGuid().ToString(); MajorVersion = 15; MinorVersion = 2; Protocol = 'Mapi'; UrlHost = 'mail.contoso.test'; UrlStem = '/mapi/emsmdb/'
            AuthenticationType = 'Negotiate'; IsAuthenticated = $true; AuthenticatedUser = 'CONTOSO\ivan'; AnchorMailbox = "MailboxGuid~$mbx"; UserAgent = $outlook; ClientIpAddress = '10.1.2.40'
            ServerHostName = 'EXCH01'; HttpStatus = 200; BackEndStatus = 200; Method = 'POST'; TargetServer = 'exch01.contoso.test'; RoutingType = 'IntraForest'; UrlQuery = "?MailboxId=$mbx@contoso.test"; ClientRequestId = $req }
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Mapi\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields", $negotiate, $tokenLine)
        $cells = @{ DateTime = (T 45); RequestId = [guid]::NewGuid().ToString(); RequestType = 'Execute'; HttpStatusCode = 200; ResponseCode = 0; StatusCode = 0; ReturnCode = 0; TotalRequestLatency = 20
            AuthenticatedUserEmail = 'ivan@contoso.test'; UPN = 'ivan@contoso.test'; MailboxId = "$mbx@contoso.test"; ClientIP = '10.1.2.40'; SourceCafeServer = 'EXCH01.CONTOSO.TEST'
            MapiClientInfo = "$($ci):1"; ClientSoftware = 'OUTLOOK.EXE'; ClientSoftwareVersion = '16.0.17928.20114'; ClientMode = 'Cached'; AuthenticatedUser = 'Anonymous' }
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\MapiHttp\Mailbox\MapiHttp_2026100109-1.LOG') @("#Fields: $mapiFields", (($mapiFields.Split(',') | ForEach-Object { [string]$cells[$_] }) -join ','))
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 45 'S-1-5-21-1-2-3-1140' 'Ver1:161_SmtpAdrs:ivan%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        $row = Id $s 'S-1-5-21-1-2-3-1140'
        $row[3] | Should -Match '^mapi-backend:ivan@contoso\.test=1;eas-mailbox:ivan@contoso\.test=1;days:mapi-backend='
        $row[2] | Should -Be 'unresolved'
        [string]$row[1] | Should -BeNullOrEmpty
    }
}

Describe 'Rows of a SID resolved by its back-end address' {
    It 'moves the rows merged with the address to the account when stronger evidence names it, also when the local part differs' {
        $dir = New-SidLab 'takeover'
        Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Hank @(50, 51)
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'h.ank@contoso.test' 'Negotiate' 'SMTP:h.ank@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 50 $script:Hank 'Ver1:161_SmtpAdrs:h.ank%40contoso.test_Fet:38'), (BeLine 51 $script:Hank 'Ver1:161_SmtpAdrs:h.ank%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        $sid = $script:Hank.ToLowerInvariant()
        (Id $s $sid)[1] | Should -Be 'h.ank@contoso.test'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='h.ank@contoso.test'" | Should -Be 3
        # The account's own lines arrive later.
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-2.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 30 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&DeviceId=HANK1&DeviceType=iPhone'))
        $log = Invoke-SidCollection $s
        $row = Id $s $sid
        $row[1] | Should -Be 'contoso\hank'
        $row[2] | Should -Be 'resolved'
        foreach ($user in $sid, 'h.ank@contoso.test') { Assert-NoRowsUnder $s $user }
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\hank'" | Should -Be 4
        $log | Should -Match ([regex]::Escape("$sid -> contoso\hank, anchor"))
    }

    It 'keeps an address as logged when another account has the same name' {
        $dir = New-SidLab 'literal'
        Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        # An account contoso\ghost exists in the database (its Negotiate requests on EWS): the address of the SID is not turned into it.
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'CONTOSO\ghost' 'Negotiate' 'SMTP:ghost@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 40 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'), (BeLine 41 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        $row = Id $s $script:Ghost
        $row[1] | Should -Be 'ghost@contoso.test'
        $row[2] | Should -Be 'resolved'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 2
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\ghost'" | Should -Be 1
        Assert-NoRowsUnder $s $script:Ghost.ToLowerInvariant()
        # The next collection writes the SID's new requests under the address as well.
        Write-TokenLines $dir 'HttpProxy_2026100109-2.LOG' $script:Ghost @(45, 46, 47)
        [void](Invoke-SidCollection $s)
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 5
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\ghost'" | Should -Be 1
        Assert-NoRowsUnder $s $script:Ghost.ToLowerInvariant()
    }

    It 'leaves the rows merged and says so when a second address makes the SID unresolved later' {
        $dir = New-SidLab 'second-address'
        Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 40 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'), (BeLine 41 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        (Id $s $script:Ghost)[1] | Should -Be 'ghost@contoso.test'
        Write-BackEnd $dir 'u_ex261003.log' @((BeLine 55 $script:Ghost 'Ver1:161_SmtpAdrs:renamed%40contoso.test_Fet:38')) 0
        $log = Invoke-SidCollection $s
        $row = Id $s $script:Ghost
        $row[2] | Should -Be 'unresolved'
        $row[1] | Should -Be 'ghost@contoso.test'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 2
        $log | Should -Match ([regex]::Escape("is unresolved; its rows of earlier collections stay merged with ghost@contoso.test"))
    }
}

Describe 'Order and threads' {
    It 'gives the same result whatever the order of the files and the number of threads' {
        $dumps = foreach ($order in 'forward', 'reverse') {
            foreach ($threads in '1', '0') {
                $dir = New-SidLab "order-$order-$threads" @{ 'Parallelism            = 0' = "Parallelism            = $threads" }
                $ages = if ($order -eq 'forward') { @(3, 2, 1) } else { @(1, 2, 3) }
                Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
                Write-TokenLines $dir 'HttpProxy_2026100109-2.LOG' 'S-1-5-21-1-2-3-9995' @(40, 41)
                Write-TokenLines $dir 'HttpProxy_2026100109-3.LOG' 'S-1-5-21-1-2-3-9994' @(40, 41)
                # 9999: the same address in every file (resolved). 9995: two addresses across files. 9994: an address in the last file only.
                Write-BackEnd $dir 'u_ex261001.log' @((BeLine 40 $script:Ghost 'SmtpAdrs:ghost%40contoso.test_Fet:1'), (BeLine 40 'S-1-5-21-1-2-3-9995' 'SmtpAdrs:two1%40contoso.test_Fet:1')) $ages[0]
                Write-BackEnd $dir 'u_ex261002.log' @((BeLine 41 $script:Ghost 'SmtpAdrs:ghost%40contoso.test_Fet:1'), (BeLine 41 'S-1-5-21-1-2-3-9995' 'SmtpAdrs:two2%40contoso.test_Fet:1')) $ages[1]
                Write-BackEnd $dir 'u_ex261003.log' @((BeLine 42 'S-1-5-21-1-2-3-9994' 'SmtpAdrs:last%40contoso.test_Fet:1')) $ages[2]
                $s = Get-SidSettings $dir
                [void](Invoke-SidCollection $s)
                $ghost = Id $s $script:Ghost
                $ghost[2] | Should -Be 'resolved' -Because "$order $threads"
                (Id $s 'S-1-5-21-1-2-3-9995')[2] | Should -Be 'unresolved' -Because "$order $threads"
                (Id $s 'S-1-5-21-1-2-3-9994')[1] | Should -Be 'last@contoso.test' -Because "$order $threads"
                (@(SidRows $s "SELECT user||'|'||protocol||'|'||SUM(requests) FROM access_usage GROUP BY user, protocol ORDER BY 1" | ForEach-Object { $_[0] }) -join "`n") + "`n" +
                    (@(SidRows $s "SELECT sid||'|'||COALESCE(user,'')||'|'||status||'|'||COALESCE(names,'') FROM identity_map ORDER BY sid" | ForEach-Object { $_[0] }) -join "`n")
            }
        }
        foreach ($i in 1..3) { $dumps[$i] | Should -BeExactly $dumps[0] }
    }
}

Describe 'Database collected before the address was read' {
    # The back-end files are already read (offset stored), the SIDs are stored as logged, and the evidence scan of the HttpProxy files is done:
    # the state a 3.1.0 database is in. The second, versioned scan reads the back-end files again for the address only.
    BeforeAll {
        # One thread: the files are stored, and so scanned, in the order of the plan.
        $script:Lab8 = New-SidLab 'upgrade' @{ 'ResolveSids            = $true' = 'ResolveSids            = $false'; 'Parallelism            = 0' = 'Parallelism            = 1' }
        Write-TokenLines $script:Lab8 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        Write-TokenLines $script:Lab8 'HttpProxy_2026100109-2.LOG' 'S-1-5-21-1-2-3-9995' @(40, 41)
        $nina = 'Cmd=Sync&User=nina&DeviceId=NINA1&DeviceType=iPhone'
        # The address is in the middle file: whichever order the files are read in, the SID resolves with the second collection of the scan.
        Write-BackEnd $script:Lab8 'u_ex261001.log' @((BeLine 42 'CONTOSO\nina' 'Ver1:161_Fet:1' $nina)) 3
        Write-BackEnd $script:Lab8 'u_ex261002.log' @((BeLine 40 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:1'), (BeLine 41 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:1')) 2
        Write-BackEnd $script:Lab8 'u_ex261003.log' @((BeLine 43 'CONTOSO\nina' 'Ver1:161_Fet:1' $nina)) 1
        $script:Off = Get-SidSettings $script:Lab8
        [void](Invoke-SidCollection $script:Off)
        Count1 $script:Off "SELECT SUM(requests) FROM access_usage WHERE user='$($script:Ghost.ToLowerInvariant())'" | Should -Be 2
        Exec $script:Off "INSERT INTO metadata(key,value) VALUES('identity_evidence_scan','1') ON CONFLICT(key) DO UPDATE SET value=excluded.value;"
        $script:On = Get-SidSettings $script:Lab8
        $script:On.Collection.ResolveSids = $true
        $script:On.Collection.EvidenceRescanMBPerRun = 0
    }

    It 'resolves the SID within the budget, over several collections, and reads every file once' {
        $sid = $script:Ghost.ToLowerInvariant()
        $log = Invoke-SidCollection $script:On
        $log | Should -Match 'Identities: evidence read again from 1 ActiveSync back-end file\(s\) already collected .*; [1-9]\d* file\(s\) left for the next collections'
        MetaValue $script:On 'identity_evidence_scan_eas' | Should -BeNullOrEmpty
        Meta $script:On 'identity_evidence_scan_eas_cursor' | Should -Be 1
        (Id $script:On $sid)[2] | Should -Be 'unresolved'
        $log = Invoke-SidCollection $script:On
        $log | Should -Match 'Identities: evidence read again from 1 ActiveSync back-end file\(s\) already collected .*; [1-9]\d* file\(s\) left for the next collections'
        (Id $script:On $sid)[2] | Should -Be 'resolved'
        Meta $script:On 'identity_evidence_scan_eas' | Should -Be 0
        $runs = 2
        while ((Meta $script:On 'identity_evidence_scan_eas') -eq 0 -and $runs -lt 10) { $log = Invoke-SidCollection $script:On; $runs++ }
        $runs | Should -Be 3
        MetaValue $script:On 'identity_evidence_scan_eas' | Should -Be '1'
        Meta $script:On 'identity_evidence_scan_eas_cursor' | Should -Be 0
        $log | Should -Match 'the evidence scan is complete'
        $row = Id $script:On $sid
        $row[1] | Should -Be 'ghost@contoso.test'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'eas-mailbox:ghost@contoso.test=2'
        Assert-NoRowsUnder $script:On $sid
        Count1 $script:On "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 2
        (Id $script:On 'S-1-5-21-1-2-3-9995')[2] | Should -Be 'unresolved'
        $log = Invoke-SidCollection $script:On
        $log | Should -Not -Match 'back-end file\(s\) already collected'
        (Id $script:On $sid)[3] | Should -Be 'eas-mailbox:ghost@contoso.test=2'
    }
}

Describe 'Switches and hostile lines' {
    It 'leaves everything as logged when ResolveSids is $false, and reads no address' {
        $dir = New-SidLab 'off' @{ 'ResolveSids            = $true' = 'ResolveSids            = $false' }
        Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        Write-BackEnd $dir 'u_ex261002.log' @((BeLine 40 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'))
        $s = Get-SidSettings $dir
        [void](Invoke-SidCollection $s)
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='$($script:Ghost.ToLowerInvariant())'" | Should -Be 2
        Count1 $s 'SELECT COUNT(*) FROM identity_map' | Should -Be 0
        Meta $s 'identity_evidence_scan_eas' | Should -Be 0
    }

    It 'takes nothing from hostile Log= values, a header that changes, truncated lines and invalid UTF-8' {
        $dir = New-SidLab 'hostile'
        Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41, 42)
        $bad = @(
            'Ver1:161_SmtpAdrs:x%40contoso.test%3Banchor%3Acontoso%5Cvictim%3D9_Fet:1'
            'Ver1:161_SmtpAdrs:%3Cscript%3Ealert(1)%3C%2Fscript%3E%40contoso.test_Fet:1'
            'Ver1:161_SmtpAdrs:a%00b%40contoso.test_Fet:1'
            'Ver1:161_SmtpAdrs:%C3%A9ric%40contoso.test_Fet:1'
            'Ver1:161_SmtpAdrs:a%40b_Fet:1'
            ('Ver1:161_SmtpAdrs:' + ('a' * 1000000) + '%40contoso.test_Fet:1')
            'Ver1:161_SmtpAdrs:ghost%4')
        $lines = @(for ($i = 0; $i -lt $bad.Count; $i++) { BeLine (40 + $i * 0.1) $script:Ghost $bad[$i] })
        # A second header with one column less (s-ip), then a good line written for it.
        $header2 = $script:BeFields.Replace(' s-ip', '')
        $good = (BeLine 42 $script:Ghost 'Ver1:161_SmtpAdrs:Good%40Contoso.Test_Fet:1').Replace(' 10.0.0.1 POST', ' POST')
        $path = Join-Path $dir 'logs-src\EXCH01\inetpub\W3SVC2\u_ex261002.log'
        # A line with invalid UTF-8 in its user agent comes before the header that changes; the file ends with a truncated line.
        $enc = [Text.UTF8Encoding]::new($false)
        $stream = [IO.MemoryStream]::new()
        $write = { param([byte[]]$b) $stream.Write($b, 0, $b.Length) }
        & $write $enc.GetBytes(((@('#Software: Microsoft Internet Information Services 10.0', '#Version: 1.0', "#Date: $(T 0 -W3C)", $script:BeFields) + $lines) -join "`r`n") + "`r`n")
        & $write $enc.GetBytes("$(T 41.5 -W3C) 10.0.0.1 POST /Microsoft-Server-ActiveSync/Proxy/default.eas Cmd=Sync&Log=Ver1:161_Fet:1 444 $($script:Ghost) 10.0.0.1 UA")
        & $write ([byte[]](0xC3, 0x28, 0xFF, 0xFE))
        & $write $enc.GetBytes(" - 200 0 0 300 400 60`r`n")
        & $write $enc.GetBytes((@($header2, $good) -join "`r`n") + "`r`n")
        & $write $enc.GetBytes("$(T 43 -W3C) POST /Microsoft-Server-ActiveSync/Proxy/default.eas Cmd=Sync&Log=Ver1:161_SmtpAdrs:ghost%40contoso")
        [IO.File]::WriteAllBytes($path, $stream.ToArray())
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddMinutes(-10))
        $s = Get-SidSettings $dir
        { [void](Invoke-SidCollection $s) } | Should -Not -Throw
        $row = Id $s $script:Ghost
        $row[3] | Should -Be 'eas-mailbox:good@contoso.test=1'
        $row[1] | Should -Be 'good@contoso.test'
        foreach ($name in 'victim', 'script', 'ghost@contoso', 'eric') { [string]$row[3] | Should -Not -Match $name }
    }

    It 'gives the same result under the French culture' {
        Invoke-InCulture 'fr-FR' {
            $dir = New-SidLab 'french'
            Write-TokenLines $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
            Write-BackEnd $dir 'u_ex261002.log' @((BeLine 40 $script:Ghost 'Ver1:161_SmtpAdrs:GHOST%40Contoso.test_Fet:38'), (BeLine 41 $script:Ghost 'Ver1:161_SmtpAdrs:ghost%40contoso.test_Fet:38'))
            $s = Get-SidSettings $dir
            $log = Invoke-SidCollection $s
            $row = Id $s $script:Ghost
            $row[1] | Should -Be 'ghost@contoso.test'
            $row[3] | Should -Be 'eas-mailbox:ghost@contoso.test=2'
            Assert-NoRowsUnder $s $script:Ghost.ToLowerInvariant()
            $log | Should -Match 'Identities: 1 SID\(s\) resolved'
        }
    }
}

Describe 'Security identifiers named by the EWS back end' {
    # The SIDs only use a token on EWS. The front end logs each request under the SID; the EWS back end (Logging\Ews) logs the same request, with
    # the same RequestId, under the address of the user. The log is read for that join only.
    BeforeAll {
        $script:EwsLab = New-SidLab 'ews'
        $lab = $script:EwsLab
        $E = [ordered]@{ User = 'S-1-5-21-1-2-3-9101'; Unjoined = 'S-1-5-21-1-2-3-9102'; App = 'S-1-5-21-1-2-3-9103'; Impersonated = 'S-1-5-21-1-2-3-9104'; Two = 'S-1-5-21-1-2-3-9105'
            Both = 'S-1-5-21-1-2-3-9106'; Disagree = 'S-1-5-21-1-2-3-9107'; Plain = 'S-1-5-21-1-2-3-9108'; Odd = 'S-1-5-21-1-2-3-9109' }
        $script:EwsSids = $E
        $ids = @{}
        $ids.User = Write-EwsRequests $lab 'HttpProxy_2026100109-1.LOG' $E.User @(40, 41, 42)
        $ids.Unjoined = Write-EwsRequests $lab 'HttpProxy_2026100109-2.LOG' $E.Unjoined @(40, 41)
        $ids.App = Write-EwsRequests $lab 'HttpProxy_2026100109-3.LOG' $E.App @(40, 41)
        $ids.Impersonated = Write-EwsRequests $lab 'HttpProxy_2026100109-4.LOG' $E.Impersonated @(40, 41)
        $ids.Two = Write-EwsRequests $lab 'HttpProxy_2026100109-5.LOG' $E.Two @(40, 41)
        $ids.Both = Write-EwsRequests $lab 'HttpProxy_2026100109-6.LOG' $E.Both @(40, 41)
        $ids.Disagree = Write-EwsRequests $lab 'HttpProxy_2026100109-7.LOG' $E.Disagree @(40, 41)
        $ids.Odd = Write-EwsRequests $lab 'HttpProxy_2026100109-9.LOG' $E.Odd @(40, 41, 42, 43, 44)
        $script:EwsIds = $ids
        # The same SIDs on ActiveSync, for the two kinds together; a front-end line of another protocol with a request id the back end also logs.
        Write-TokenLines $lab 'HttpProxy_2026100109-8.LOG' $E.Both @(40, 41)
        Write-TokenLines $lab 'HttpProxy_2026100109-10.LOG' $E.Disagree @(40, 41)
        $easId = [guid]::NewGuid().ToString()
        Write-Log (Join-Path $lab 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-11.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 40 'Eas' $E.Plain 'Bearer' "OAuthActAsUser:$($E.Plain)" $script:EasStem '?Cmd=Sync&DeviceId=PLAIN1&DeviceType=iPhone' -Agent $script:EasAgent -Ip '10.1.2.21' -RequestId $easId))
        # Rows stored under the address (the Negotiate requests of the same person on EWS).
        Write-Log (Join-Path $lab 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-12.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'ews.user@contoso.test' 'Negotiate' 'SMTP:ews.user@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12')
            (SidLine 37 'Ews' 'ews.user@contoso.test' 'Negotiate' 'SMTP:ews.user@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        Write-BackEnd $lab 'u_ex261002.log' @(
            (BeLine 40 $E.Both 'Ver1:161_SmtpAdrs:both%40contoso.test_Fet:38'), (BeLine 41 $E.Both 'Ver1:161_SmtpAdrs:both%40contoso.test_Fet:38')
            (BeLine 40 $E.Disagree 'Ver1:161_SmtpAdrs:disagree%40contoso.test_Fet:38'), (BeLine 41 $E.Disagree 'Ver1:161_SmtpAdrs:disagree%40contoso.test_Fet:38'))
        $lines = @(
            # 9101: the user in mixed case, as the back end writes it; a filler line that no SID owns.
            (EwsLine 40 $ids.User[0] 'Ews.User@Contoso.Test'), (EwsLine 41 $ids.User[1] 'ews.user@contoso.test'), (EwsLine 42 $ids.User[2] 'EWS.USER@CONTOSO.TEST'), (EwsLine 43 ([guid]::NewGuid().ToString()) 'other@contoso.test')
            # 9102: the back end logs other request ids at the same times, and the request id of an ActiveSync front-end line.
            (EwsLine 40 ([guid]::NewGuid().ToString()) 'unjoined@contoso.test'), (EwsLine 41 ([guid]::NewGuid().ToString()) 'unjoined@contoso.test'), (EwsLine 40 $easId 'plain@contoso.test')
            # 9103: an application token names nobody. 9104: a request made for another mailbox names a caller that is not the mailbox.
            (EwsLine 40 $ids.App[0] ''), (EwsLine 41 $ids.App[1] '')
            (EwsLine 40 $ids.Impersonated[0] 'app.service@contoso.test' 'Bearer' 'mailbox@contoso.test'), (EwsLine 41 $ids.Impersonated[1] 'app.service@contoso.test' 'Bearer' 'mailbox@contoso.test')
            # 9105: two addresses. 9106 and 9107: the address of the ActiveSync back end too, the same and another.
            (EwsLine 40 $ids.Two[0] 'two1@contoso.test'), (EwsLine 41 $ids.Two[1] 'two2@contoso.test')
            (EwsLine 40 $ids.Both[0] 'both@contoso.test'), (EwsLine 41 $ids.Both[1] 'BOTH@contoso.test')
            (EwsLine 40 $ids.Disagree[0] 'elsewhere@contoso.test'), (EwsLine 41 $ids.Disagree[1] 'elsewhere@contoso.test')
            # 9109: an unusual user, a value with a separator, a request id that is not one, a line with a quote.
            (EwsLine 40 $ids.Odd[0] 'x@contoso.test;anchor:contoso\victim=9'), (EwsLine 41 $ids.Odd[1] '<script>alert(1)</script>@contoso.test'), (EwsLine 42 $ids.Odd[2] 'S-1-5-21-1-2-3-1')
            (EwsLine 43 $ids.Odd[3] ("a$([char]0xE9)ric@contoso.test")), (EwsLine 44 'not-a-guid' 'late@contoso.test'))
        Write-EwsBackEnd $lab 'Ews_2026100109-1.LOG' $lines
        $script:EwsSettings = Get-SidSettings $lab
        $script:EwsLog = Invoke-EwsCollection $script:EwsSettings
    }

    It 'resolves a SID the back end names for the same request, merges its rows with the rows of exactly that address, and leaves none under the SID' {
        $sid = $script:EwsSids.User.ToLowerInvariant()
        Assert-NoRowsUnder $script:EwsSettings $sid
        $row = Id $script:EwsSettings $sid
        $row[1] | Should -Be 'ews.user@contoso.test'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'ews-backend:ews.user@contoso.test=3'
        $row[6] | Should -Not -BeNullOrEmpty
        # 3 token requests of the SID and the 2 requests logged under the address.
        Count1 $script:EwsSettings "SELECT SUM(requests) FROM access_usage WHERE user='ews.user@contoso.test'" | Should -Be 5
        $script:EwsLog | Should -Match ([regex]::Escape("$sid -> ews.user@contoso.test, ews-backend"))
    }

    It 'joins on the request id only, and only the EWS requests of the front end' {
        foreach ($name in 'Unjoined', 'Plain') {
            $row = Id $script:EwsSettings $script:EwsSids[$name]
            $row[2] | Should -Be 'unresolved' -Because $name
            [string]$row[1] | Should -BeNullOrEmpty
            [string]$row[3] | Should -Not -Match 'ews-backend' -Because $name
        }
        Count1 $script:EwsSettings "SELECT COUNT(*) FROM access_usage WHERE user LIKE 'unjoined%' OR user LIKE 'plain%'" | Should -Be 0
    }

    It 'ignores an application token without a user and a request made for another mailbox' {
        foreach ($name in 'App', 'Impersonated') {
            $row = Id $script:EwsSettings $script:EwsSids[$name]
            $row[2] | Should -Be 'unresolved' -Because $name
            [string]$row[3] | Should -BeNullOrEmpty -Because $name
        }
        Count1 $script:EwsSettings "SELECT COUNT(*) FROM access_usage WHERE user LIKE 'app.service%' OR user LIKE 'mailbox@%'" | Should -Be 0
    }

    It 'does not resolve a SID the back end names with two addresses' {
        $row = Id $script:EwsSettings $script:EwsSids.Two
        $row[2] | Should -Be 'unresolved'
        [string]$row[1] | Should -BeNullOrEmpty
        $row[3] | Should -Be 'ews-backend:two1@contoso.test=1;ews-backend:two2@contoso.test=1'
        Count1 $script:EwsSettings "SELECT SUM(requests) FROM access_usage WHERE user='$($script:EwsSids.Two.ToLowerInvariant())'" | Should -Be 2
    }

    It 'resolves with both back ends when they name the same address, and not when they name two' {
        $both = Id $script:EwsSettings $script:EwsSids.Both
        $both[1] | Should -Be 'both@contoso.test'
        $both[2] | Should -Be 'resolved'
        $both[3] | Should -Be 'eas-mailbox:both@contoso.test=2;ews-backend:both@contoso.test=2'
        $disagree = Id $script:EwsSettings $script:EwsSids.Disagree
        $disagree[2] | Should -Be 'unresolved'
        [string]$disagree[1] | Should -BeNullOrEmpty
        $disagree[3] | Should -Be 'eas-mailbox:disagree@contoso.test=2;ews-backend:elsewhere@contoso.test=2'
    }

    It 'takes nothing from hostile users, a request id that is not one, and keeps only well-formed evidence' {
        $row = Id $script:EwsSettings $script:EwsSids.Odd
        $row[2] | Should -Be 'unresolved'
        [string]$row[3] | Should -BeNullOrEmpty
        foreach ($r in (SidRows $script:EwsSettings 'SELECT names FROM identity_map WHERE names IS NOT NULL')) {
            foreach ($part in ([string]$r[0]).Split(';')) { $part | Should -Match "^(anchor|mapi-backend|eas-mailbox|ews-backend|file|days):[a-z0-9@._+'\\-]+=[0-9-]+$" }
        }
        foreach ($name in 'victim', 'script', 'eric', 'late') { (SidRows $script:EwsSettings 'SELECT COALESCE(user,'''') || COALESCE(names,'''') FROM identity_map' | ForEach-Object { $_[0] }) -join ';' | Should -Not -Match $name }
    }

    It 'reads the file for evidence only: nothing else of it is stored, and its read position is the end of the file' {
        Count1 $script:EwsSettings "SELECT COUNT(*) FROM source_file WHERE kind='EwsBackEnd' AND offset = size AND offset > 0" | Should -Be 1
        Count1 $script:EwsSettings "SELECT COUNT(*) FROM access_event WHERE source='EwsBackEnd'" | Should -Be 0
        Count1 $script:EwsSettings "SELECT COUNT(*) FROM access_usage WHERE user LIKE '%@%' AND user NOT IN ('ews.user@contoso.test', 'both@contoso.test')" | Should -Be 0
    }

    It 'shows the evidence in the Identifiers of the report and in the status' {
        $stored = @(SidRows $script:EwsSettings "SELECT sid,user,status,names,hints,lines,first_ms,last_ms FROM identity_map WHERE sid='$($script:EwsSids.User.ToLowerInvariant())'")[0]
        $identifiers = [Collections.Generic.Dictionary[string, Collections.Generic.List[object[]]]]::new()
        [ExchangeLogReport.ReportBuilder].GetMethod('AddIdentity', [Reflection.BindingFlags]'Static,NonPublic').Invoke($null, @($identifiers, [object[]]$stored, [Func[long, object]] { param($x) $x }))
        $identifiers['ews.user@contoso.test'][0][2] | Should -Be 'ews-backend:ews.user@contoso.test=3'
        { Get-SidStatus $script:EwsSettings } | Should -Not -Throw
        Get-SidStatus $script:EwsSettings | Should -Match 'Security identifiers'
    }
}

Describe 'Ranking of the EWS back-end address' {
    It 'resolves to the file entry, without reporting it, when the EWS back end names another address' {
        $dir = New-SidLab 'ews-file-wins' @{ "IdentityMapFile        = ''" = "IdentityMapFile        = '$TestDrive\lab-ews-file-wins\identities.psd1'" }
        Set-Content -LiteralPath (Join-Path $dir 'identities.psd1') -Value "@{ '$($script:Ghost)' = 'CONTOSO\ghostfile' }"
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 40 $ids[0] 'ghost@contoso.test'), (EwsLine 41 $ids[1] 'ghost@contoso.test'))
        $s = Get-SidSettings $dir
        $log = Invoke-EwsCollection $s
        $row = Id $s $script:Ghost
        $row[1] | Should -Be 'contoso\ghostfile'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'file:contoso\ghostfile=1'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\ghostfile'" | Should -Be 2
        $log | Should -Not -Match 'ignored'
    }

    It 'never makes a SID ambiguous against the anchor, and keeps the other account''s rows' {
        # One thread: the files are applied in the order of the plan.
        $dir = New-SidLab 'ews-stronger' @{ 'Parallelism            = 0' = 'Parallelism            = 1' }
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-1.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 30 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&DeviceId=HANK1&DeviceType=iPhone'))
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-2.LOG' $script:Hank @(50, 51)
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-3.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'jane@contoso.test' 'Negotiate' 'SMTP:jane@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        # The requests of the SID come first: it still needs evidence when they are indexed, and the anchor comes after. The EWS back end names
        # jane's address for hank's SID, another account altogether.
        [IO.File]::SetLastWriteTimeUtc((Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-2.LOG'), [DateTime]::UtcNow.AddMinutes(-30))
        [IO.File]::SetLastWriteTimeUtc((Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-1.LOG'), [DateTime]::UtcNow.AddMinutes(-5))
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 50 $ids[0] 'jane@contoso.test'), (EwsLine 51 $ids[1] 'jane@contoso.test'))
        $s = Get-SidSettings $dir
        [void](Invoke-EwsCollection $s)
        $row = Id $s $script:Hank
        $row[1] | Should -Be 'contoso\hank'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'anchor:contoso\hank=1;ews-backend:jane@contoso.test=2'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='jane@contoso.test'" | Should -Be 1
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\hank'" | Should -Be 3
    }

    It 'moves the rows merged with the address to the account when the anchor names it later, also when the local part differs' {
        $dir = New-SidLab 'ews-takeover'
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Hank @(50, 51)
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-2.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 36 'Ews' 'h.ank@contoso.test' 'Negotiate' 'SMTP:h.ank@contoso.test' '/EWS/Exchange.asmx' -Agent 'MacOutlook/16.89' -Ip '10.1.2.12'))
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 50 $ids[0] 'h.ank@contoso.test'), (EwsLine 51 $ids[1] 'h.ank@contoso.test'))
        $s = Get-SidSettings $dir
        [void](Invoke-EwsCollection $s)
        $sid = $script:Hank.ToLowerInvariant()
        (Id $s $sid)[1] | Should -Be 'h.ank@contoso.test'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='h.ank@contoso.test'" | Should -Be 3
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Eas\HttpProxy_2026100109-3.LOG') @("#Fields: $script:ProxyFields"
            (SidLine 30 'Eas' 'CONTOSO\hank' 'Basic' "Sid~$($script:Hank)" $script:EasStem '?Cmd=Sync&DeviceId=HANK1&DeviceType=iPhone'))
        $log = Invoke-EwsCollection $s
        $row = Id $s $sid
        $row[1] | Should -Be 'contoso\hank'
        $row[2] | Should -Be 'resolved'
        foreach ($user in $sid, 'h.ank@contoso.test') { Assert-NoRowsUnder $s $user }
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='contoso\hank'" | Should -Be 4
        $log | Should -Match ([regex]::Escape("$sid -> contoso\hank, anchor"))
    }
}

Describe 'Reading the EWS back-end log' {
    It 'passes over a file when no SID needs evidence, keeps its header, and reads the lines written later' {
        $dir = New-SidLab 'ews-skip'
        # Nothing to join: a SID that is resolved by the mapping file, and a request of a user.
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 40 ([guid]::NewGuid().ToString()) 'a@contoso.test'), (EwsLine 41 ([guid]::NewGuid().ToString()) 'b@contoso.test'))
        $s = Get-SidSettings $dir
        [void](Invoke-EwsCollection $s)
        Count1 $s "SELECT COUNT(*) FROM source_file WHERE kind='EwsBackEnd' AND offset = size AND offset > 0 AND fields_id IS NOT NULL" | Should -Be 1
        Count1 $s 'SELECT COUNT(*) FROM identity_map' | Should -Be 0
        # A token request arrives, and the back-end lines of the same request.
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(50, 51)
        $path = Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\Ews\Ews_2026100109-1.LOG'
        [IO.File]::AppendAllText($path, ((@((EwsLine 50 $ids[0] 'ghost@contoso.test'), (EwsLine 51 $ids[1] 'ghost@contoso.test')) -join "`r`n") + "`r`n"))
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddMinutes(-10))
        [void](Invoke-EwsCollection $s)
        $row = Id $s $script:Ghost
        $row[1] | Should -Be 'ghost@contoso.test'
        $row[3] | Should -Be 'ews-backend:ghost@contoso.test=2'
        Assert-NoRowsUnder $s $script:Ghost.ToLowerInvariant()
    }

    It 'reads at most the budget of the collection and passes over the rest, with a warning' {
        $dir = New-SidLab 'ews-budget'
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        $late = Write-EwsRequests $dir 'HttpProxy_2026100109-2.LOG' 'S-1-5-21-1-2-3-9998' @(40, 41)
        # About 1.4 MB: the lines of the first SID come first, the lines of the second one come after the budget of 1 MB.
        $filler = 1..6000 | ForEach-Object { EwsLine 39 ([guid]::NewGuid().ToString()) "filler$_@contoso.test" }
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' (@((EwsLine 40 $ids[0] 'ghost@contoso.test'), (EwsLine 41 $ids[1] 'ghost@contoso.test')) + $filler + @((EwsLine 40 $late[0] 'late@contoso.test'), (EwsLine 41 $late[1] 'late@contoso.test')))
        $size = (Get-Item (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\Ews\Ews_2026100109-1.LOG')).Length
        $size | Should -BeGreaterThan 1MB
        $s = Get-SidSettings $dir
        $s.Collection.EwsEvidenceMBPerRun = 1
        $log = Invoke-EwsCollection $s
        (Id $s $script:Ghost)[1] | Should -Be 'ghost@contoso.test'
        (Id $s 'S-1-5-21-1-2-3-9998')[2] | Should -Be 'unresolved'
        $log | Should -Match 'Identities: the EWS back-end log was read up to Collection.EwsEvidenceMBPerRun \(1 MB\)'
        Count1 $s "SELECT COUNT(*) FROM source_file WHERE kind='EwsBackEnd' AND offset = size" | Should -Be 1
        # The next collection does not read the file again.
        $log = Invoke-EwsCollection $s
        (Id $s 'S-1-5-21-1-2-3-9998')[2] | Should -Be 'unresolved'
        $log | Should -Not -Match 'EwsEvidenceMBPerRun'
    }

    It 'passes over the log when the budget is nothing' {
        $dir = New-SidLab 'ews-nobudget'
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 40 $ids[0] 'ghost@contoso.test'), (EwsLine 41 $ids[1] 'ghost@contoso.test'))
        $s = Get-SidSettings $dir
        $s.Collection.EwsEvidenceMBPerRun = 0
        $log = Invoke-EwsCollection $s
        (Id $s $script:Ghost)[2] | Should -Be 'unresolved'
        Count1 $s "SELECT COUNT(*) FROM source_file WHERE kind='EwsBackEnd' AND offset = size AND offset > 0" | Should -Be 1
        $log | Should -Not -Match 'EwsEvidenceMBPerRun'
    }

    It 'indexes a bounded number of requests per SID' {
        $dir = New-SidLab 'ews-cap'
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost (1..150 | ForEach-Object { 20 + $_ / 10 })
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @(for ($i = 0; $i -lt 150; $i++) { EwsLine (20 + ($i + 1) / 10) $ids[$i] 'ghost@contoso.test' })
        $s = Get-SidSettings $dir
        [void](Invoke-EwsCollection $s)
        $row = Id $s $script:Ghost
        $row[3] | Should -Be 'ews-backend:ghost@contoso.test=100'
        $row[1] | Should -Be 'ghost@contoso.test'
        Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 150
    }

    It 'does not plan the log with Sources.EwsBackEnd = Never or ResolveSids = $false, and says nothing about it' {
        foreach ($case in @{ Name = 'never'; From = "EwsBackEnd      = 'Auto'"; To = "EwsBackEnd      = 'Never'" }, @{ Name = 'resolve-off'; From = 'ResolveSids            = $true'; To = 'ResolveSids            = $false' }) {
            $dir = New-SidLab "ews-$($case.Name)" @{ $case.From = $case.To }
            $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
            Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 40 $ids[0] 'ghost@contoso.test'), (EwsLine 41 $ids[1] 'ghost@contoso.test'))
            $s = Get-SidSettings $dir
            $log = Invoke-EwsCollection $s
            Count1 $s "SELECT COUNT(*) FROM source_file WHERE kind='EwsBackEnd'" | Should -Be 0 -Because $case.Name
            Count1 $s "SELECT COUNT(*) FROM identity_map WHERE status = 'resolved'" | Should -Be 0 -Because $case.Name
            Count1 $s "SELECT SUM(requests) FROM access_usage WHERE user='$($script:Ghost.ToLowerInvariant())'" | Should -Be 2 -Because $case.Name
        }
    }

    It 'gives the same result whatever the number of threads' {
        $dumps = foreach ($threads in '1', '0') {
            $dir = New-SidLab "ews-threads-$threads" @{ 'Parallelism            = 0' = "Parallelism            = $threads" }
            $one = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
            $two = Write-EwsRequests $dir 'HttpProxy_2026100109-2.LOG' 'S-1-5-21-1-2-3-9995' @(40, 41)
            Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 40 $one[0] 'ghost@contoso.test'), (EwsLine 40 $two[0] 'two1@contoso.test')) 3
            Write-EwsBackEnd $dir 'Ews_2026100109-2.LOG' @((EwsLine 41 $one[1] 'GHOST@contoso.test'), (EwsLine 41 $two[1] 'two2@contoso.test')) 2
            $s = Get-SidSettings $dir
            [void](Invoke-EwsCollection $s)
            $ghost = Id $s $script:Ghost
            $ghost[2] | Should -Be 'resolved' -Because "threads $threads"
            (Id $s 'S-1-5-21-1-2-3-9995')[2] | Should -Be 'unresolved' -Because "threads $threads"
            (@(SidRows $s "SELECT user||'|'||protocol||'|'||SUM(requests) FROM access_usage GROUP BY user, protocol ORDER BY 1" | ForEach-Object { $_[0] }) -join "`n") + "`n" +
                (@(SidRows $s "SELECT sid||'|'||COALESCE(user,'')||'|'||status||'|'||COALESCE(names,'') FROM identity_map ORDER BY sid" | ForEach-Object { $_[0] }) -join "`n")
        }
        $dumps[1] | Should -BeExactly $dumps[0]
    }

    It 'resolves a SID stored by an earlier version when new requests name it, and merges its stored rows' {
        # The database state of 3.1.0: the SID stored as logged, the scans of the HttpProxy and ActiveSync back-end files done.
        $dir = New-SidLab 'ews-upgrade' @{ 'ResolveSids            = $true' = 'ResolveSids            = $false' }
        [void](Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41))
        $off = Get-SidSettings $dir
        [void](Invoke-SidCollection $off)
        Count1 $off "SELECT SUM(requests) FROM access_usage WHERE user='$($script:Ghost.ToLowerInvariant())'" | Should -Be 2
        Exec $off "INSERT INTO metadata(key,value) VALUES('identity_evidence_scan','1') ON CONFLICT(key) DO UPDATE SET value=excluded.value;"
        Exec $off "INSERT INTO metadata(key,value) VALUES('identity_evidence_scan_eas','1') ON CONFLICT(key) DO UPDATE SET value=excluded.value;"
        $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-2.LOG' $script:Ghost @(60, 61, 62)
        Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @(for ($i = 0; $i -lt 3; $i++) { EwsLine (60 + $i) $ids[$i] 'ghost@contoso.test' })
        $on = Get-SidSettings $dir
        $on.Collection.ResolveSids = $true
        $log = Invoke-EwsCollection $on
        $row = Id $on $script:Ghost
        $row[1] | Should -Be 'ghost@contoso.test'
        $row[2] | Should -Be 'resolved'
        $row[3] | Should -Be 'ews-backend:ghost@contoso.test=3'
        Assert-NoRowsUnder $on $script:Ghost.ToLowerInvariant()
        Count1 $on "SELECT SUM(requests) FROM access_usage WHERE user='ghost@contoso.test'" | Should -Be 5
    }

    It 'gives the same result under the French culture' {
        Invoke-InCulture 'fr-FR' {
            $dir = New-SidLab 'ews-french'
            $ids = Write-EwsRequests $dir 'HttpProxy_2026100109-1.LOG' $script:Ghost @(40, 41)
            Write-EwsBackEnd $dir 'Ews_2026100109-1.LOG' @((EwsLine 40 $ids[0] 'GHOST@Contoso.test'), (EwsLine 41 $ids[1] 'ghost@contoso.test'))
            $s = Get-SidSettings $dir
            $log = Invoke-EwsCollection $s
            $row = Id $s $script:Ghost
            $row[1] | Should -Be 'ghost@contoso.test'
            $row[3] | Should -Be 'ews-backend:ghost@contoso.test=2'
            Assert-NoRowsUnder $s $script:Ghost.ToLowerInvariant()
            $log | Should -Match 'Identities: 1 SID\(s\) resolved'
        }
    }

    It 'reads the shape of the lines of a server: a token account is named by the address the EWS back end wrote' {
        $dir = New-SidLab 'ews-fixture'
        $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures\P03\ews-backend-token.txt'))
        $expected = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures\P03\expected.json') -Raw | ConvertFrom-Json
        $text = [regex]::Replace($text, '@@T(\d+)@@', { param($m) T ([double]$m.Groups[1].Value) })
        # The front end: one bearer request per request id of the fixture, under the SID that owns it.
        $proxy = foreach ($sid in $expected.ews.PSObject.Properties) { foreach ($rid in $sid.Value.requestIds) { SidLine 40 'Ews' $sid.Name.ToUpperInvariant() 'Bearer' 'Smtp~shared@contoso.test' '/EWS/Exchange.asmx' -Agent 'ExampleMail/0.1.0 (Android 15; Example-Phone)' -Ip '203.0.113.88' -RequestId $rid } }
        Write-Log (Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\HttpProxy\Ews\HttpProxy_2026100109-1.LOG') (@("#Fields: $script:ProxyFields") + $proxy)
        $path = Join-Path $dir 'logs-src\EXCH01\Exchange\Logging\Ews\Ews_2026100109-1.LOG'
        Write-Log $path ($text -split "`r?`n")
        [IO.File]::SetLastWriteTimeUtc($path, [DateTime]::UtcNow.AddMinutes(-10))
        $s = Get-SidSettings $dir
        [void](Invoke-EwsCollection $s)
        foreach ($sid in $expected.ews.PSObject.Properties) {
            $row = Id $s $sid.Name
            $row[2] | Should -Be $sid.Value.status -Because $sid.Name
            $resolvesTo = $sid.Value.PSObject.Properties['resolvesTo']
            if ($resolvesTo -and $resolvesTo.Value) { $row[1] | Should -Be $resolvesTo.Value -Because $sid.Name; $row[3] | Should -Be $sid.Value.evidence -Because $sid.Name }
            else { [string]$row[3] | Should -BeNullOrEmpty -Because $sid.Name }
            $row[5] | Should -Be $sid.Value.requestIds.Count
        }
    }
}
