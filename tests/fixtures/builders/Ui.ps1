# One description fragment per page module, so that page code can
# be drawn before the engine produces the data. Texts whose wording is not fixed yet are placeholders that start with "DRAFT:".
# Dot-sourced by New-FixtureFiles.ps1.

function Get-Epoch { param([string]$Utc) [DateTimeOffset]::Parse($Utc, $script:Inv, [Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeSeconds() }
$d0 = Get-Epoch "$($script:Day)T08:00:00Z"
$hour = 3600

function Get-DeviceId { param([string]$Key) $hash = [Security.Cryptography.SHA256]::HashData($script:Utf8.GetBytes($Key)); (($hash[0..5] | ForEach-Object { $_.ToString('x2') }) -join '') }

# ---- devices: the account of the demonstration data (five devices) and the other cast ------------------------------------------------
$user = 'contoso\user00141'
$devices = @(
    [ordered]@{ key = "outlook|$user|10.2.86.239|outlook|16"; letter = 'A'; kind = 'Outlook'; label = 'Windows PC - Outlook 16.0 - 10.2.86.239'; identifiedBy = 'address + Outlook build'; version = '16.0.17928'; protocols = [ordered]@{ Mapi = 72; Ews = 24; Autodiscover = 24; Oab = 24 }; sessions = 61; failures = 0; basic = $false; servers = @('DEMO01'); addresses = @('10.2.86.239') },
    [ordered]@{ key = "eas|$user|f00dbabe12345678"; letter = 'B'; kind = 'ActiveSync'; label = 'iPhone - iPhone15C2 ...5678'; identifiedBy = 'ActiveSync device ID'; version = '2107.102'; protocols = [ordered]@{ Eas = 72 }; sessions = 44; failures = 0; basic = $true; servers = @('DEMO01'); addresses = @('198.51.100.23') },
    [ordered]@{ key = "eas|$user|a1b2c3d4e5f60718"; letter = 'C'; kind = 'ActiveSync'; label = 'Android - SM-A515F ...0718'; identifiedBy = 'ActiveSync device ID'; version = '101.10'; protocols = [ordered]@{ Eas = 72 }; sessions = 39; failures = 0; basic = $true; servers = @('DEMO01'); addresses = @('203.0.113.52', '198.51.100.77') },
    [ordered]@{ key = "outlook|$user|10.3.220.61|outlook|16"; letter = 'D'; kind = 'Outlook'; label = 'Windows PC - Outlook 16.0 - 10.3.220.61'; identifiedBy = 'address + Outlook build'; version = '16.0.17928'; protocols = [ordered]@{ Mapi = 36; Ews = 18; Autodiscover = 18 }; sessions = 27; failures = 7; basic = $false; servers = @('DEMO01'); addresses = @('10.3.220.61') },
    [ordered]@{ key = "browser|$user|10.8.121.179|edge"; letter = 'E'; kind = 'Browser'; label = 'Browser - Edge - 10.8.121.179'; identifiedBy = 'address + user agent'; version = '129'; protocols = [ordered]@{ Owa = 18 }; sessions = 6; failures = 0; basic = $false; servers = @('DEMO01'); addresses = @('10.8.121.179') }
)
$cards = @()
foreach ($dev in $devices) {
    $card = [ordered]@{ id = (Get-DeviceId $dev.key) }
    foreach ($k in $dev.Keys) { if ($k -ne 'key') { $card[$k] = $dev[$k] } }
    $card.first = $d0; $card.last = $d0 + 40 * $hour
    $cards += $card
}
$cardIds = @($cards | ForEach-Object { $_.id })
$spans = @()
$span = 0
foreach ($card in $cards) {
    $list = @()
    for ($k = 0; $k -lt 6; $k++) { $span++; $start = $d0 + ($k * 6 + [Array]::IndexOf($cardIds, $card.id)) * $hour; $list += , @($start, $start + 1800, $(if ($card.failures -gt 0 -and $k -eq 2) { 2 } else { 0 }), (88000 + $span)) }
    $spans += [ordered]@{ id = $card.id; spans = $list }
}
$user2 = 'contoso\user00142'; $user3 = 'contoso\user00143'; $user4 = 'contoso\user00144'; $user5 = 'contoso\user00145'
function New-Card { param([string]$Key, [string]$Letter, [string]$Kind, [string]$Label, [string]$By, [string[]]$Addresses, [int]$Sessions)
    [ordered]@{ id = (Get-DeviceId $Key); letter = $Letter; kind = $Kind; label = $Label; identifiedBy = $By; sessions = $Sessions; failures = 0; addresses = @($Addresses) } }
Write-FixtureJson 'Ui/devices.json' ([ordered]@{
    schema = 1; module = 'devices'; source = 'documented'
    note = 'Device identifiers are the first 12 hexadecimal characters of SHA-256 of the device key (lower case). Letters follow decreasing activity inside one account. The counts are those of a two-day demonstration, not exact figures.'
    columns = [ordered]@{
        clients = @([ordered]@{ name = 'Device'; kind = 'text'; grid = $true; class = 'device' }, [ordered]@{ name = 'Device id'; kind = 'text'; grid = $false; class = 'device' }, [ordered]@{ name = 'Identified by'; kind = 'text'; grid = $false; class = 'none' })
        sessions = @([ordered]@{ name = 'Device'; kind = 'text'; grid = $true; class = 'device' }, [ordered]@{ name = 'Device id'; kind = 'text'; grid = $false; class = 'device' })
    }
    fragment = [ordered]@{
        accounts = @(
            [ordered]@{ user = $user; case = 'five devices: two PCs of one Outlook build, an iPhone, an Android phone, a browser'; devices = @($cards)
                timeline = [ordered]@{ from = $d0; to = $d0 + 48 * $hour; mode = 'spans'; capped = $false; devices = @($spans) } },
            [ordered]@{ user = $user2; case = 'two phones of the same model and a PC'; devices = @(
                (New-Card "outlook|$user2|10.5.14.8|outlook|16" 'A' 'Outlook' 'Windows PC - Outlook 16.0 - 10.5.14.8' 'address + Outlook build' @('10.5.14.8') 40),
                (New-Card "eas|$user2|0a1b2c3d4e5f6a7b" 'B' 'ActiveSync' 'iPhone - iPhone15C2 ...6A7B' 'ActiveSync device ID' @('198.51.100.41') 44),
                (New-Card "eas|$user2|9f8e7d6c5b4a3f2e" 'C' 'ActiveSync' 'iPhone - iPhone15C2 ...3F2E' 'ActiveSync device ID' @('198.51.100.42') 38)) },
            [ordered]@{ user = $user3; case = 'a laptop that changes address: told apart by address, so two devices'; note = 'Computers are told apart by their address'; devices = @(
                (New-Card "outlook|$user3|10.4.5.20|outlook|16" 'A' 'Outlook' 'Windows PC - Outlook 16.0 - 10.4.5.20' 'address + Outlook build' @('10.4.5.20') 20),
                (New-Card "outlook|$user3|10.99.8.31|outlook|16" 'B' 'Outlook' 'Windows PC - Outlook 16.0 - 10.99.8.31' 'address + Outlook build' @('10.99.8.31') 20)) },
            [ordered]@{ user = $user4; case = 'two accounts behind one address: never merged'; devices = @((New-Card "outlook|$user4|10.50.0.1|outlook|16" 'A' 'Outlook' 'Windows PC - Outlook 16.0 - 10.50.0.1' 'address + Outlook build' @('10.50.0.1') 30)) },
            [ordered]@{ user = $user5; case = 'two accounts behind one address: never merged'; devices = @((New-Card "outlook|$user5|10.50.0.1|outlook|16" 'A' 'Outlook' 'Windows PC - Outlook 16.0 - 10.50.0.1' 'address + Outlook build' @('10.50.0.1') 30)) }
        )
        bucketed = [ordered]@{ from = $d0; to = $d0 + 31 * 24 * $hour; mode = 'buckets'; capped = $true; devices = @([ordered]@{ id = (Get-DeviceId "outlook|contoso\svc-sync|10.1.1.1|outlook|16"); buckets = @(@($d0, 120, 3), @(($d0 + $hour), 118, 0), @(($d0 + 2 * $hour), 125, 1)) }) }
    }
})

# ---- mailstats: the figures of the mail fixture ---------------------------------------------------------------------------------------
$deliveryBounds = @(1000, 5000, 30000, 60000, 300000, 900000, 3600000)
$sizeBoundsKb = @(10, 100, 1024, 5120, 10240, 25600)
$deliveryCounts = New-Object 'int[]' ($deliveryBounds.Count + 1)
foreach ($m in $allMessages) { $i = 0; while ($i -lt $deliveryBounds.Count -and $m.durationMs -gt $deliveryBounds[$i]) { $i++ }; $deliveryCounts[$i]++ }
$sizeCounts = New-Object 'int[]' ($sizeBoundsKb.Count + 1)
foreach ($m in $allMessages) { $i = 0; while ($i -lt $sizeBoundsKb.Count -and ($m.sizeBytes / 1024.0) -gt $sizeBoundsKb[$i]) { $i++ }; $sizeCounts[$i]++ }
$hourly = @()
foreach ($h in 0..3) {
    $inbound = @($allMessages | Where-Object { $_.direction -eq 'Inbound' -and [int]$_.startUtc.Substring(11, 2) -eq (8 + $h) }).Count
    $outbound = @($allMessages | Where-Object { $_.direction -eq 'Outbound' -and [int]$_.endUtc.Substring(11, 2) -eq (8 + $h) }).Count
    $hourly += , @(($d0 + $h * $hour), ($inbound + $outbound), $inbound, $outbound, 1, 0, $(if ($h -ge 2) { $null } else { 9 }))
}
Write-FixtureJson 'Ui/mailstats.json' ([ordered]@{
    schema = 1; module = 'mailstats'; source = 'documented'
    note = 'Counts come from the mail fixture (Mail/expected.json); a value on a class bound is counted in the lower class here, which is provisional: the statistics code fixes the rule.'
    fragment = [ordered]@{
        available = $true
        since = [ordered]@{ connections = ($d0 + 2 * $hour); tlsDetail = ($d0 + 2 * $hour) }
        tiles = [ordered]@{ messages = $allMessages.Count; perDay = $allMessages.Count; peakHour = ($d0 + $hour); medianMs = (Get-Percentile $durations 0.5); averageMs = [int](($durations | Measure-Object -Average).Average); p95Ms = (Get-Percentile $durations 0.95)
            slowest1PercentMs = $durations[-1]; refusedOrDeferred = @($mailSessions | Where-Object { $_.refusal }).Count; tlsShare = [Math]::Round((@($mailSessions | Where-Object { $_.tls }).Count / $mailSessions.Count), 3); signedInShare = 0.05 }
        hourly = [ordered]@{ unit = 'hour'; zone = 'report'; rows = @($hourly) }
        delivery = [ordered]@{ bounds = @($deliveryBounds); counts = @($deliveryCounts); medianMs = (Get-Percentile $durations 0.5); p95Ms = (Get-Percentile $durations 0.95); maxMs = $durations[-1]; exact = $true
            byDirection = [ordered]@{ Inbound = @($allMessages | Where-Object { $_.direction -eq 'Inbound' }).Count; Outbound = @($allMessages | Where-Object { $_.direction -eq 'Outbound' }).Count; Internal = 0 } }
        size = [ordered]@{ bounds = @($sizeBoundsKb); counts = @($sizeCounts); medianKb = [Math]::Round((Get-Percentile $sizes 0.5) / 1024, 1); averageKb = [Math]::Round((($sizes | Measure-Object -Average).Average) / 1024, 1); p95Kb = [Math]::Round((Get-Percentile $sizes 0.95) / 1024, 1)
            largestKb = [Math]::Round($sizes[-1] / 1024, 1); totalBytes = $totalBytes; recipientsPerMessage = 1.1 }
        connectors = @(
            [ordered]@{ server = 'EXCH01'; connector = 'EXCH01\Default EXCH01'; direction = 'Inbound'; transactions = 11; sessionsWithMail = 8; connections = 14; refused = 3; deferred = 1; tlsShare = 0.86; signedInShare = 0.0 },
            [ordered]@{ server = 'EXCH01'; connector = 'Outbound to Internet'; direction = 'Outbound'; transactions = 5; sessionsWithMail = 5; connections = 7; refused = 1; deferred = 1; tlsShare = 0.8; signedInShare = 0.0 }
        )
        tls = @(
            [ordered]@{ direction = 'Inbound'; version = 'TLS 1.2'; cipher = 'CALG_AES_256'; n = 5; old = $false },
            [ordered]@{ direction = 'Inbound'; version = 'TLS 1.0'; cipher = 'CALG_AES_128'; n = 1; old = $true },
            [ordered]@{ direction = 'Outbound'; version = 'TLS 1.2'; cipher = 'CALG_AES_256'; n = 4; old = $false }
        )
        domains = [ordered]@{
            sender = @([ordered]@{ domain = 'fabrikam.example'; own = $false; messages = 3; share = 0.3; bytes = 6300000; refused = 2 }, [ordered]@{ domain = 'contoso.com'; own = $true; messages = 2; share = 0.2; bytes = 22528; refused = 0 })
            recipient = @([ordered]@{ domain = 'fabrikam.example'; own = $false; messages = 2; share = 0.4; bytes = 23480; refused = 1 })
            other = [ordered]@{ domains = 0; messages = 0 }; capped = $false
        }
        relays = @([ordered]@{ host = 'scan-legacy01.contoso.com'; helo = 'scan-legacy01.contoso.com'; connector = 'EXCH01\Default EXCH01'; messages = 1; outsideShare = 0.0; tls = ''; signedIn = $false })
        refusals = @(
            [ordered]@{ code = '550'; enhanced = '5.7.1'; meaning = 'DRAFT: relay denied'; n = 2; kind = 'refused' },
            [ordered]@{ code = '451'; enhanced = '4.7.0'; meaning = 'DRAFT: try again later'; n = 1; kind = 'deferred' }
        )
        notes = @('DRAFT: Delivery time on the collected servers.')
    }
})

# ---- queues -------------------------------------------------------------------------------------------------------------------------------
Write-FixtureJson 'Ui/queues.json' ([ordered]@{
    schema = 1; module = 'queues'; source = 'documented'
    note = 'Shape of ext.queues (and of /api/queues). Hourly rows: hour, average, maximum, p95. Indicators: hour, server, deferrals, p95 time in server (ms), back-pressure rejections. EDGE01 has no queue measurement: the page must say so and why.'
    fragment = [ordered]@{
        available = $true
        servers = @(
            [ordered]@{ server = 'EXCH01'; measured = $true; source = 1; reason = $null
                hourly = @(@($d0, 0.4, 2, 1), @(($d0 + $hour), 18.2, 80, 60), @(($d0 + 2 * $hour), 3.1, 12, 8))
                episodes = @([ordered]@{ kind = 'BackPressure'; start = ($d0 + $hour); end = ($d0 + $hour + 1800); source = 4 })
                peaks = @([ordered]@{ hour = ($d0 + $hour); max = 80; minutesAbove = 12; messages = 5200 }) },
            [ordered]@{ server = 'EDGE01'; measured = $false; source = $null; reason = 'No queue log is written by this server'; hourly = @(); episodes = @(); peaks = @() }
        )
        indicators = @(@($d0, 'EXCH01', 4, 900, 0), @(($d0 + $hour), 'EXCH01', 61, 41000, 3), @(($d0 + $hour), 'EDGE01', 0, 120, 0))
        nextHops = @([ordered]@{ server = 'EXCH01'; nextHop = 'fabrikam.example'; sessions = 120; failed = 14; queueMax = 160 }, [ordered]@{ server = 'EXCH01'; nextHop = 'relay.contoso.com'; sessions = 40; failed = 0; queueMax = 3 })
    }
})

# ---- onboarding -----------------------------------------------------------------------------------------------------------------------------
Write-FixtureJson 'Ui/onboarding.json' ([ordered]@{
    schema = 1; module = 'onboarding'; source = 'documented'
    note = 'help, ext.onboarding and ext.health. Every text is a draft.'
    fragment = [ordered]@{
        help = [ordered]@{
            version = 1; draft = $true
            terms = @([ordered]@{ id = 'relay'; term = 'Relay'; aliases = @('relays'); definition = 'DRAFT: a machine that submits mail through a Receive connector.'; more = 'DRAFT: more' }, [ordered]@{ id = 'session'; term = 'Session'; aliases = @(); definition = 'DRAFT: one client connection period.'; more = '' })
            howToRead = @([ordered]@{ step = 1; title = 'Servers'; text = 'DRAFT: start with the servers.'; tab = 'overview' })
            captions = [ordered]@{ sessions = [ordered]@{ short = 'DRAFT: one row is one session.'; more = 'DRAFT: more' } }
            emptyStates = [ordered]@{ filters = 'DRAFT: no row matches the filters.'; notCollected = 'DRAFT: this source is not collected.'; noRealUsage = 'DRAFT: only probes were seen.' }
        }
        ext = [ordered]@{
            onboarding = [ordered]@{
                available = $true; periodDays = 7; daysWithoutData = 5
                summary = @([ordered]@{ id = 'read'; text = 'DRAFT: 2 of 3 servers are used by real clients.'; links = @([ordered]@{ text = '2 of 3 servers'; tab = 'overview'; filter = '' }) })
                caution = 'DRAFT: only two days of data.'
                coverage = @(
                    [ordered]@{ server = 'DEMO01'; family = 'ClientAccess'; first = $d0; last = ($d0 + 47 * $hour); days = @(0, 0, 0, 0, 0, 1, 1); lines = 4461; kept = 1133; noise = 3328 },
                    [ordered]@{ server = 'DEMO03'; family = 'ClientAccess'; first = $d0; last = ($d0 + 47 * $hour); days = @(0, 0, 0, 0, 0, 1, 1); lines = 2948; kept = 0; noise = 2948 }
                )
            }
            health = [ordered]@{
                checkedUtc = "$($script:Day)T12:00:00Z"; checkedOn = 'COLLECTOR01'
                tasks = @(
                    [ordered]@{ name = 'Exchange Log Report - collect'; exists = $true; enabled = $true; lastRunUtc = "$($script:Day)T11:00:00Z"; nextRunUtc = "$($script:Day)T12:00:00Z"; lastResult = 0; lastResultHex = '0x0'; missedRuns = 0; state = 'Ok'; advice = $null },
                    [ordered]@{ name = 'Exchange Log Report - daily report'; exists = $true; enabled = $true; lastRunUtc = "$($script:Day)T01:00:00Z"; nextRunUtc = "$($script:Day)T01:00:00Z"; lastResult = 2147942402; lastResultHex = '0x80070002'; missedRuns = 1; state = 'Fail'; advice = 'DRAFT: a path of the task is missing.' }
                )
                discover = [ordered]@{ lastUtc = '2026-10-08T09:00:00Z'; ageDays = 42; stale = $true; unknown = @('Outbound to Internet', (Get-FixtureGuid 'rule-unknown')) }
            }
        }
    }
})

# ---- messages -----------------------------------------------------------------------------------------------------------------------------
Write-FixtureJson 'Ui/messages.json' ([ordered]@{
    schema = 1; module = 'messages'; source = 'documented'
    note = 'The chronology of the messages detail for two sets of Results/: a rejection by a transport rule and a mailbox that submits for a recipient on another server. Sentences are placeholders; mark is done, problem, waiting or unknown; kind is server, notCollected or outside.'
    fragment = [ordered]@{
        messages = @(
            [ordered]@{
                set = 'r-rejected-by-transport-rule'; messageId = (Mid 'r-rejected-by-transport-rule'); family = 'NotDelivered'; code = 'RejectedByTransportRule'
                chronology = [ordered]@{
                    sendings = @([ordered]@{ n = 1; start = ($d0 + 2 * $hour); blocks = @([ordered]@{ kind = 'server'; server = 'EXCH01'; header = 'DRAFT: EXCH01 received the message from outside'
                        steps = @(
                            [ordered]@{ mark = 'done'; time = ($d0 + 2 * $hour); text = 'DRAFT: received'; sub = ''; tech = @([ordered]@{ event = 'RECEIVE'; source = 'SMTP'; id = '1' }) },
                            [ordered]@{ mark = 'done'; time = ($d0 + 2 * $hour); text = 'DRAFT: a transport rule applied'; sub = 'DRAFT: action RejectMessage'; tech = @([ordered]@{ event = 'AGENTINFO'; source = 'AGENT'; id = '2' }) },
                            [ordered]@{ mark = 'problem'; time = ($d0 + 2 * $hour); text = 'DRAFT: not delivered'; sub = 'Reason given by the server: "the message was rejected by organization policy"'; tech = @([ordered]@{ event = 'FAIL'; source = 'AGENT'; id = '3' }) }) }) })
                    marks = @(); reports = @()
                }
            },
            [ordered]@{
                set = 's-submitted-passed-received'; messageId = (Mid 's-submitted-passed-received'); family = 'Delivered'; code = 'DeliveredToMailbox'
                chronology = [ordered]@{
                    sendings = @([ordered]@{ n = 1; start = ($d0 + 2 * $hour); blocks = @(
                        [ordered]@{ kind = 'server'; server = 'EXCH01'; header = 'DRAFT: EXCH01 received the message from a mailbox'; steps = @([ordered]@{ mark = 'done'; time = ($d0 + 2 * $hour); text = 'DRAFT: submitted'; sub = ''; tech = @() }, [ordered]@{ mark = 'done'; time = ($d0 + 2 * $hour); text = 'DRAFT: passed to EXCH02'; sub = ''; tech = @() }) },
                        [ordered]@{ kind = 'server'; server = 'EXCH02'; header = 'DRAFT: EXCH02 received it from EXCH01'; steps = @([ordered]@{ mark = 'done'; time = ($d0 + 2 * $hour); text = 'DRAFT: delivered'; sub = ''; tech = @() }) },
                        [ordered]@{ kind = 'notCollected'; server = 'relay.northwind.example'; header = 'DRAFT: not collected'; steps = @() }) })
                    marks = @([ordered]@{ id = 'SeveralSendings'; text = 'DRAFT: sent several times' }); reports = @([ordered]@{ kind = 'NonDeliveryReport'; identity = (Mid 'i-non-delivery-report' 1); direction = 'received' })
                }
            }
        )
    }
})
