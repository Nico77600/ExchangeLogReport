# A store of the current schema with the client access of four accounts, written straight into the tables the device views read: contoso\alice
# uses two PCs of one Outlook build, two phones of one model (one of them logged with another case) and a browser; contoso\bob uses a PC of the
# same build behind the same address as one of Alice's; contoso\eve has an application whose user agent is HTML. contoso\service (with
# -BulkSessions) has that many sessions on two applications.
# Synthetic names only. Dot-source it, then call New-DeviceStore and Invoke-DeviceReport.

$script:DeviceDay = '2026-10-14'
$script:DeviceDay0 = [DateTimeOffset]::new(2026, 10, 14, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
$script:OutlookAgent = 'Microsoft Office/16.0 (Windows NT 10.0; Microsoft Outlook 16.0.17928; Pro)'
$script:EdgeAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/129.0.0.0 Safari/537.36 Edg/129.0.0.0'
$script:PhoneAgent = 'Apple-iPhone15C2/2107.102'

function New-DeviceStore {
    param([Parameter(Mandatory)][string]$Path, [int]$BulkSessions = 0)
    $store = [ExchangeLogReport.Store]::new($Path, $false, 'synthetic')
    $quote = { param([string]$v) "'" + $v.Replace("'", "''") + "'" }
    $sql = [Text.StringBuilder]::new()
    $id = 0
    # One client: user, protocol, address, agent, device id, device type, sessions, failed sessions (the first ones), hour of the first session.
    $clients = @(
        @('contoso\alice', 'Mapi', '10.0.0.1', $script:OutlookAgent, '', '', 8, 2, 8),
        @('contoso\alice', 'Ews', '10.0.0.1', $script:OutlookAgent, '', '', 4, 0, 8),
        @('contoso\alice', 'Autodiscover', '10.0.0.1', $script:OutlookAgent, '', '', 2, 0, 9),
        @('contoso\alice', 'Mapi', '10.0.0.2', $script:OutlookAgent, '', '', 5, 1, 9),
        @('contoso\alice', 'Ews', '10.0.0.2', $script:OutlookAgent, '', '', 2, 0, 10),
        @('contoso\alice', 'Eas', '198.51.100.5', $script:PhoneAgent, 'AAAA1111BBBB2222', 'iPhone', 6, 0, 7),
        @('contoso\alice', 'Eas', '198.51.100.6', $script:PhoneAgent.ToUpperInvariant(), 'aaaa1111bbbb2222', 'iPhone', 3, 1, 12),
        @('contoso\alice', 'Eas', '198.51.100.7', $script:PhoneAgent, 'CCCC3333DDDD4444', 'iPhone', 3, 0, 13),
        @('contoso\alice', 'Owa', '10.0.0.9', $script:EdgeAgent, '', '', 2, 0, 14),
        @('contoso\bob', 'Mapi', '10.0.0.1', $script:OutlookAgent, '', '', 3, 0, 9),
        @('contoso\bob', 'Ews', '10.0.0.1', $script:OutlookAgent, '', '', 1, 0, 10),
        @('contoso\eve', 'Ews', '10.0.0.66', '<img src=x onerror=window.__pwned=1>/1.0', '', '', 2, 0, 15)
    )
    $seen = @{}
    foreach ($c in $clients) {
        $user, $protocol, $ip, $agent, $device, $type, $count, $failed, $hour = $c
        $first = $script:DeviceDay0 + $hour * 3600000L
        $last = $first
        for ($i = 0; $i -lt $count; $i++) {
            $id++
            $start = $first + $i * 20 * 60000L; $end = $start + 5 * 60000L; $last = $end
            $bad = $i -lt $failed
            $failures = if ($bad) { 1 } else { 0 }
            $successes = if ($bad) { 1 } else { 2 }
            $failedAt = if ($bad) { $start } else { 0 }
            [void]$sql.Append("INSERT INTO client_session(id,skey,day,start_ms,end_ms,user,protocol,mailbox,client_ip,user_agent,device_id,device_type,software,client_mode,front_ends,back_ends,requests,successes,failures,slow,first_success_ms,last_success_ms,first_failure_ms,last_failure_ms,total_ms,max_ms,bytes_in,bytes_out,actions,auth_modes) VALUES($id,'k$id','$script:DeviceDay',$start,$end,$(& $quote $user),$(& $quote $protocol),NULL,$(& $quote $ip),$(& $quote $agent),$(& $quote $device),$(& $quote $type),NULL,'','EX1','EX1',2,$successes,$failures,0,$start,$end,$failedAt,$failedAt,100,60,0,0,'Execute=2','Negotiate=2');")
        }
        $requests = $count * 2
        $auth = if ($device) { 'Basic' } else { 'Negotiate' }
        [void]$sql.Append("INSERT INTO access_client(day,user,protocol,client_ip,user_agent,device_id,device_type,software,requests,failures,first_ms,last_ms,servers,auth_type) VALUES('$script:DeviceDay',$(& $quote $user),$(& $quote $protocol),$(& $quote $ip),$(& $quote $agent),$(& $quote $device),$(& $quote $type),NULL,$requests,$failed,$first,$last,'EX1','$auth');")
        $key = "$user|$protocol"
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $mailbox = $user.Split('\')[1] + '@contoso.example'
            [void]$sql.Append("INSERT INTO access_usage(day,server,user,protocol,mailbox,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms,client_ip,user_agent) VALUES('$script:DeviceDay','EX1',$(& $quote $user),$(& $quote $protocol),$(& $quote $mailbox),$requests,$requests,0,0,0,0,100,60,$first,$last,$last,0,$(& $quote $ip),$(& $quote $agent));")
        }
    }
    $store.Exec($sql.ToString())
    if ($BulkSessions -gt 0) {
        $start0 = $script:DeviceDay0 + 3600000L
        # Two applications of one service account, a session each second, every ninth one failing.
        $bulk = @"
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<$BulkSessions)
INSERT INTO client_session(id,skey,day,start_ms,end_ms,user,protocol,mailbox,client_ip,user_agent,device_id,device_type,software,client_mode,front_ends,back_ends,requests,successes,failures,slow,first_success_ms,last_success_ms,first_failure_ms,last_failure_ms,total_ms,max_ms,bytes_in,bytes_out,actions,auth_modes)
SELECT 100000+i,'b'||i,'$script:DeviceDay',$start0+i*1000,$start0+i*1000+500,'contoso\service','Ews',NULL,'10.1.1.'||(i%2+1),'ERP-Connector/'||(i%2+1)||'.0','','',NULL,'','EX1','EX1',2,
 CASE WHEN i%9=0 THEN 1 ELSE 2 END,CASE WHEN i%9=0 THEN 1 ELSE 0 END,0,$start0,$start0,0,0,100,60,0,0,'GetItem=2','Negotiate=2' FROM n;
INSERT INTO access_client(day,user,protocol,client_ip,user_agent,device_id,device_type,software,requests,failures,first_ms,last_ms,servers,auth_type)
VALUES('$script:DeviceDay','contoso\service','Ews','10.1.1.1','ERP-Connector/1.0','',NULL,NULL,$BulkSessions,0,$start0,$start0,'EX1','Negotiate'),
      ('$script:DeviceDay','contoso\service','Ews','10.1.1.2','ERP-Connector/2.0','',NULL,NULL,$BulkSessions,0,$start0,$start0,'EX1','Negotiate');
INSERT INTO access_usage(day,server,user,protocol,mailbox,requests,successes,client_errors,server_errors,bytes_in,bytes_out,total_ms,max_ms,first_ms,last_ms,last_success_ms,last_failure_ms,client_ip,user_agent)
VALUES('$script:DeviceDay','EX1','contoso\service','Ews','service@contoso.example',$($BulkSessions * 2),$($BulkSessions * 2),0,0,0,0,100,60,$start0,$start0,$start0,0,'10.1.1.1','ERP-Connector/1.0');
"@
        $store.Exec($bulk)
    }
    $store
}

# A report of the whole day of the fixture (CSV files, and the page when -Html with a template); returns the result.
function Invoke-DeviceReport {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Folder, [bool]$Detailed = $true, [bool]$Devices = $true, [bool]$Html = $false, [string]$Template, [string[]]$Users = @())
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.StartMs = $script:DeviceDay0; $q.EndMs = $script:DeviceDay0 + 86400000L
    $q.OutputFolder = $Folder; $q.Detailed = $Detailed; $q.WriteHtml = $Html; $q.WriteCsv = $true; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
    $q.Devices = $Devices; $q.Users = $Users
    if ($Template) { $q.TemplatePath = $Template }
    [ExchangeLogReport.ReportBuilder]::Build($Store, $q)
}
