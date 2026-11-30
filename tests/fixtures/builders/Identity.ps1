# Accounts that only use OAuth tokens: the lines the logs write for them. The front end is EXCH01
# (HttpProxy), the back end is EXCH02 (IIS log of the ActiveSync back end, Logging\Ews). One security identifier per scenario.
# Dot-sourced by New-FixtureFiles.ps1.

$proxyFields = 'DateTime,RequestId,MajorVersion,MinorVersion,BuildVersion,RevisionVersion,ClientRequestId,Protocol,UrlHost,UrlStem,ProtocolAction,AuthenticationType,IsAuthenticated,AuthenticatedUser,Organization,AnchorMailbox,UserAgent,ClientIpAddress,ServerHostName,HttpStatus,BackEndStatus,ErrorCode,Method,ProxyAction,TargetServer,TargetServerVersion,RoutingType,RoutingHint,BackEndCookie,ServerLocatorHost,ServerLocatorLatency,RequestBytes,ResponseBytes,TargetOutstandingRequests,AuthModulePerfContext,HttpPipelineLatency,CalculateTargetBackEndLatency,GlsLatencyBreakup,TotalGlsLatency,AccountForestLatencyBreakup,TotalAccountForestLatency,ResourceForestLatencyBreakup,TotalResourceForestLatency,ADLatency,SharedCacheLatencyBreakup,TotalSharedCacheLatency,ActivityContextLifeTime,ModuleToHandlerSwitchingLatency,ClientReqStreamLatency,BackendReqInitLatency,BackendReqStreamLatency,BackendProcessingLatency,BackendRespInitLatency,BackendRespStreamLatency,ClientRespStreamLatency,KerberosAuthHeaderLatency,HandlerCompletionLatency,RequestHandlerLatency,HandlerToModuleSwitchingLatency,ProxyTime,CoreLatency,RoutingLatency,HttpProxyOverhead,TotalRequestTime,RouteRefresherLatency,UrlQuery,BackEndGenericInfo,GenericInfo,GenericErrors,EdgeTraceId,DatabaseGuid,UserADObjectGuid,PartitionEndpointLookupLatency,RoutingStatus'
$proxyNames = $proxyFields.Split(',')
$iisFields = 'date time s-ip cs-method cs-uri-stem cs-uri-query s-port cs-username c-ip cs(User-Agent) cs(Referer) sc-status sc-substatus sc-win32-status sc-bytes cs-bytes time-taken'
$ewsFields = 'DateTime,RequestId,MajorVersion,MinorVersion,BuildVersion,RevisionVersion,ClientRequestId,AuthenticationType,IsAuthenticated,AuthenticatedUser,Organization,UserAgent,VersionInfo,ClientIpAddress,ServerHostName,FrontEndServer,SoapAction,HttpStatus,RequestSize,ResponseSize,ErrorCode,ImpersonatedUser'
$sidBase = 'S-1-5-21-1004336348-1177238915-682003330-'
$tokenAgent = 'ExampleMail/0.1.0 (Android 15; Example-Phone)'

function New-ProxyRow {
    param([hashtable]$Values)
    $cells = New-Object string[] $proxyNames.Count
    $defaults = @{ MajorVersion = '15'; MinorVersion = '2'; BuildVersion = '1544'; RevisionVersion = '4'; UrlHost = 'mail.contoso.com'; ServerHostName = 'EXCH01'; HttpStatus = '200'; BackEndStatus = '200'; Method = 'POST'; ProxyAction = 'Proxy'; TargetServer = 'exch02.contoso.com'; IsAuthenticated = 'True' }
    foreach ($k in $defaults.Keys) { $cells[[Array]::IndexOf($proxyNames, $k)] = $defaults[$k] }
    foreach ($k in $Values.Keys) {
        $i = [Array]::IndexOf($proxyNames, $k)
        if ($i -lt 0) { throw "Unknown HttpProxy column $k" }
        $cells[$i] = [string]$Values[$k]
    }
    ConvertTo-CsvLine $cells
}

function New-IisRow {
    param([string]$Time, [string]$Stem, [string]$Query, [string]$User, [string]$ClientIp, [string]$Agent, [int]$Status = 200)
    $t = [datetime]::Parse((Get-IsoTime $Time), $script:Inv, [Globalization.DateTimeStyles]::AdjustToUniversal)
    (@($t.ToString('yyyy-MM-dd HH:mm:ss', $script:Inv), '10.20.0.12', 'POST', $Stem, $(if ($Query) { $Query.Replace(' ', '+') } else { '-' }), '444', $User, $ClientIp, $Agent.Replace(' ', '+'), '-', [string]$Status, '0', '0', '1500', '700', '25')) -join ' '
}

function New-EwsRow {
    param([string]$Time, [string]$RequestId, [string]$Authentication, [string]$User, [string]$Agent, [string]$ClientIp, [string]$Soap, [string]$Impersonated)
    ConvertTo-CsvLine @((Get-IsoTime $Time), $RequestId, '15', '2', '1544', '4', (Get-FixtureGuid "client$RequestId"), $Authentication, 'true', $User, 'contoso.com', $Agent, 'Exchange2016', "$ClientIp 10.20.0.11", 'EXCH02', 'EXCH01.CONTOSO.COM', $Soap, '200', '900', '12000', 'NoError', $Impersonated)
}

$proxyEas = [Collections.Generic.List[string]]::new(); $proxyEws = [Collections.Generic.List[string]]::new(); $proxyOwa = [Collections.Generic.List[string]]::new()
$iisEas = [Collections.Generic.List[string]]::new(); $ewsBack = [Collections.Generic.List[string]]::new()
$scenarios = [Collections.Generic.List[object]]::new()
$minute = 0

function Get-Next { $script:minute++; '10:{0:D2}:00.000' -f $script:minute }

# EAS from a token: the proxy writes the SID (and an OAuthActAsUser anchor), the back end the SID and the address Exchange resolved.
function Add-EasToken {
    param([string]$Sid, [string]$ProxySid = $Sid, [string]$BackSid = $Sid, [string[]]$SmtpAdrs, [string]$UrlUser = '', [string]$Device = '5AEBFAC0F20461F4', [int]$Pairs = 2)
    for ($i = 0; $i -lt $Pairs; $i++) {
        $t = Get-Next
        $rid = Get-FixtureGuid "eas$Sid$i$t"
        $proxyEas.Add((New-ProxyRow @{ DateTime = (Get-IsoTime $t); RequestId = $rid; Protocol = 'Eas'; UrlStem = '/Microsoft-Server-ActiveSync/default.eas'; AuthenticationType = 'Bearer'; AuthenticatedUser = $ProxySid
            AnchorMailbox = "OAuthActAsUser~actas1(sid:$ProxySid)"; UserAgent = $tokenAgent; ClientIpAddress = '203.0.113.88'; UrlQuery = "?Cmd=Ping&User=$([uri]::EscapeDataString($UrlUser))&DeviceId=$Device&DeviceType=ExampleMail" }))
        $adr = $SmtpAdrs[$i % $SmtpAdrs.Count]
        $log = "Log=Ver1:161_HH:mail.contoso.com_SmtpAdrs:$([uri]::EscapeDataString($adr))_Fet:38_Mbx:exch02.contoso.com_Cafe:EXCH01.CONTOSO.COM_Dc:DC1.contoso.com_Budget:(A)Owner%3aSid%7e$BackSid%7eEas%7efalse"
        $iisEas.Add((New-IisRow -Time $t -Stem '/Microsoft-Server-ActiveSync/Proxy/default.eas' -Query "Cmd=Ping&User=$([uri]::EscapeDataString($UrlUser))&DeviceId=$Device&DeviceType=ExampleMail&$log" -User $BackSid -ClientIp '10.20.0.11' -Agent $tokenAgent))
    }
}

# 1. The simplest case: one SID, one address.
Add-EasToken -Sid "${sidBase}9001" -SmtpAdrs @('ghost@contoso.com') -UrlUser 'ghost@contoso.com'
$scenarios.Add([ordered]@{ sid = "${sidBase}9001"; case = 1; description = 'ActiveSync back-end lines: the SID in cs-username and SmtpAdrs of the Log= field name one address.'; expectedKind = 'eas-mailbox'; expectedAddress = 'ghost@contoso.com'; resolved = $true })

# 2. SmtpAdrs with an underscore and capital letters; the SID in upper case in the proxy log and in lower case in the back end.
Add-EasToken -Sid "${sidBase}9002" -ProxySid ("${sidBase}9002").ToUpperInvariant() -BackSid ("${sidBase}9002").ToLowerInvariant() -SmtpAdrs @('First_Last@Contoso.com') -UrlUser 'first_last@contoso.com'
$scenarios.Add([ordered]@{ sid = "${sidBase}9002"; case = 2; description = 'The value stops at the next _<Key>: token, not at the first underscore; the case of the address and of the SID does not matter.'; expectedKind = 'eas-mailbox'; expectedAddress = 'first_last@contoso.com'; resolved = $true })

# 3. The URL names another account on some lines: a hint only.
Add-EasToken -Sid "${sidBase}9003" -SmtpAdrs @('owner@contoso.com') -UrlUser 'other.person@contoso.com' -Pairs 3
$scenarios.Add([ordered]@{ sid = "${sidBase}9003"; case = 3; description = 'User= of the URL is written by the client and can be wrong: the hint is recorded, the resolution does not change.'; expectedKind = 'eas-mailbox'; expectedAddress = 'owner@contoso.com'; resolved = $true; hint = 'other.person@contoso.com' })

# 4. Two different addresses for one SID: not resolved by this kind.
Add-EasToken -Sid "${sidBase}9004" -SmtpAdrs @('one@contoso.com', 'two@contoso.com') -UrlUser 'one@contoso.com' -Pairs 4
$scenarios.Add([ordered]@{ sid = "${sidBase}9004"; case = 4; description = 'Two different SmtpAdrs for one SID.'; expectedKind = $null; expectedAddress = $null; resolved = $false })

# 5. An anchor names the account; the address has another local part: resolved to the account, not ambiguous.
$t = Get-Next
$proxyOwa.Add((New-ProxyRow @{ DateTime = (Get-IsoTime $t); RequestId = (Get-FixtureGuid 'owa9005'); Protocol = 'Owa'; UrlStem = '/owa/auth.owa'; AuthenticationType = 'FBA'; AuthenticatedUser = 'CONTOSO\hank'
    AnchorMailbox = "Sid~${sidBase}9005"; UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Edg/129.0.0.0'; ClientIpAddress = '10.8.121.179'; HttpStatus = '302'; BackEndStatus = '302'; Method = 'POST' }))
Add-EasToken -Sid "${sidBase}9005" -SmtpAdrs @('h.ank@contoso.com') -UrlUser 'h.ank@contoso.com'
$scenarios.Add([ordered]@{ sid = "${sidBase}9005"; case = 5; description = 'Anchor evidence contoso\hank and SmtpAdrs h.ank@contoso.com for the same SID: resolved to the account, not ambiguous.'; expectedKind = 'anchor'; expectedAddress = $null; expectedAccount = 'contoso\hank'; resolved = $true })

# 6. A mapping entry and a different SmtpAdrs: the entry wins, with no warning that it is ignored.
Add-EasToken -Sid "${sidBase}9006" -SmtpAdrs @('mapped.other@contoso.com') -UrlUser 'mapped.other@contoso.com'
$scenarios.Add([ordered]@{ sid = "${sidBase}9006"; case = 6; description = 'A Collection.IdentityMap entry names the account; the SmtpAdrs says another address.'; expectedKind = 'mapping'; expectedAddress = $null; expectedAccount = 'contoso\mapped'; resolved = $true
    identityMap = [ordered]@{ "${sidBase}9006" = 'contoso\mapped' } })

# 9. The EWS back end: joined to the proxy line by RequestId.
function Add-EwsRequest {
    param([string]$Sid, [string]$ProxyRequest, [string]$BackRequest, [string]$Upn, [string]$Anchor = 'Smtp~shared01@contoso.com', [string]$Authentication = 'Bearer')
    $t = Get-Next
    $proxyEws.Add((New-ProxyRow @{ DateTime = (Get-IsoTime $t); RequestId = $ProxyRequest; Protocol = 'Ews'; UrlStem = '/EWS/Exchange.asmx'; AuthenticationType = 'Bearer'; AuthenticatedUser = $Sid; AnchorMailbox = $Anchor
        UserAgent = $tokenAgent; ClientIpAddress = '203.0.113.88'; ProtocolAction = 'GetItem' }))
    $ewsBack.Add((New-EwsRow -Time $t -RequestId $BackRequest -Authentication $Authentication -User $Upn -Agent $tokenAgent -ClientIp '203.0.113.88' -Soap 'GetItem' -Impersonated $Upn))
}
$r1 = Get-FixtureGuid 'ews-r1'; $r2 = Get-FixtureGuid 'ews-r2'; $r2b = Get-FixtureGuid 'ews-r2-other'; $r3 = Get-FixtureGuid 'ews-r3'
Add-EwsRequest -Sid "${sidBase}9009" -ProxyRequest $r1 -BackRequest $r1 -Upn 'ews.user@contoso.com'
$scenarios.Add([ordered]@{ sid = "${sidBase}9009"; case = 9; description = 'EWS: the back-end line has the same RequestId and names a UPN; the Smtp~ anchor is the target mailbox, not the caller.'; expectedKind = 'ews-backend'; expectedAddress = 'ews.user@contoso.com'; resolved = $true; requestId = $r1 })
Add-EwsRequest -Sid "${sidBase}9010" -ProxyRequest $r2 -BackRequest $r2b -Upn 'unjoined.user@contoso.com'
$scenarios.Add([ordered]@{ sid = "${sidBase}9010"; case = 9; description = 'EWS: no back-end line carries the RequestId of the proxy line, so nothing is joined.'; expectedKind = $null; expectedAddress = $null; resolved = $false; requestId = $r2 })
Add-EwsRequest -Sid "${sidBase}9011" -ProxyRequest $r3 -BackRequest $r3 -Upn '' -Authentication 'Bearer'
$scenarios.Add([ordered]@{ sid = "${sidBase}9011"; case = 9; description = 'EWS: an application token without a user: the back-end line names nobody and is ignored.'; expectedKind = $null; expectedAddress = $null; resolved = $false; requestId = $r3 })

$proxyHeader = @('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: HttpProxy Logs', "#Date: $($script:Day)T10:00:00.000Z", "#Fields: $proxyFields", $proxyFields)
Write-FixtureText 'Identity/EXCH01/Exchange/Logging/HttpProxy/Eas/HttpProxy_2026111910-1.LOG' ($proxyHeader + $proxyEas)
Write-FixtureText 'Identity/EXCH01/Exchange/Logging/HttpProxy/Ews/HttpProxy_2026111910-1.LOG' ($proxyHeader + $proxyEws)
Write-FixtureText 'Identity/EXCH01/Exchange/Logging/HttpProxy/Owa/HttpProxy_2026111910-1.LOG' ($proxyHeader + $proxyOwa)
Write-FixtureText 'Identity/EXCH02/inetpub/logs/LogFiles/W3SVC2/u_ex261119.log' (@('#Software: Microsoft Internet Information Services 10.0', '#Version: 1.0', "#Date: $($script:Day) 10:00:00", "#Fields: $iisFields") + $iisEas)
Write-FixtureText 'Identity/EXCH02/Exchange/Logging/Ews/Ews_2026111910-1.LOG' (@('#Software: Microsoft Exchange Server', '#Version: 15.02.1544.004', '#Log-type: Ews Logs', "#Date: $($script:Day)T10:00:00.000Z", "#Fields: $ewsFields", $ewsFields) + $ewsBack)

Write-FixtureJson 'Identity/expected.json' ([ordered]@{
    schema = 1
    source = 'documented'
    description = 'One security identifier per scenario. Evidence from a back-end log ranks after the anchor and the MAPI back end and never makes a SID ambiguous against them. Whether such a SID resolves to the address as logged or to the canonical account is left open: scenarios name the address.'
    frontEnd = 'EXCH01'; backEnd = 'EXCH02'
    files = @(
        'EXCH01/Exchange/Logging/HttpProxy/Eas/HttpProxy_2026111910-1.LOG', 'EXCH01/Exchange/Logging/HttpProxy/Ews/HttpProxy_2026111910-1.LOG', 'EXCH01/Exchange/Logging/HttpProxy/Owa/HttpProxy_2026111910-1.LOG',
        'EXCH02/inetpub/logs/LogFiles/W3SVC2/u_ex261119.log', 'EXCH02/Exchange/Logging/Ews/Ews_2026111910-1.LOG'
    )
    scenarios = @($scenarios)
})
