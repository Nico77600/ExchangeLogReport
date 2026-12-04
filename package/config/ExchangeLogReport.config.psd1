#
#  Exchange Log Report - configuration file
#  --------------------------------------------------------------------------
#  Author  : Nicolas Fabert
#  Version : 3.3.0
#
#  This file is read by Invoke-ExchangeLogReport.ps1. It is a PowerShell data
#  file: text between quotes, $true / $false, numbers, and @( ) for lists.
#  Lines starting with # are comments. Relative paths are relative to the tool folder.
#
@{
    # ---------------------------------------------------------------------
    # Exchange servers. One block per server; their data is consolidated in
    # one database and one report. Usually only Name is needed:
    #   1. run -Mode Discover once on the collector: it reads the real log folders of
    #      every server (moved logs, Exchange on another drive...) and writes them to
    #      ExchangeLogReport.paths.psd1 next to this file;
    #   2. without that file, the default installation folders on C: are used
    #      (\\<Name>\c$\Program Files\Microsoft\Exchange Server\V15, \\<Name>\c$\inetpub\logs\LogFiles).
    # A folder can also be forced here; it wins over Discover:
    #   HttpProxyPath, MapiHttpPath, ImapLogPath, PopLogPath, IisFrontEndPath, IisBackEndPath (W3SVCn folder),
    #   FrontEndReceivePath, FrontEndSendPath, HubReceivePath, HubSendPath, MailboxReceivePath,
    #   MailboxSendPath, EdgeReceivePath, EdgeSendPath, MessageTrackingPath, QueueLogPath, ConnectivityLogPath,
    #   EwsLogPath, PerformanceLogPath; or a root: ExchangePath,
    #   IisLogPath, LoggingPath, TransportLogPath.
    # HttpProxy and MAPI HTTP log folders customized in application web.config are detected at Discover
    # and checked at every collection. Forced HttpProxyPath / MapiHttpPath / LoggingPath still win;
    # ExchangePath locates the installation and does not override an application's logging setting.
    # Edge Transport servers are detected (registry on the server itself, Edge folders through C$, or
    # -Mode Discover run on the Edge): only their SMTP protocol logs and message tracking are read, no
    # IIS, HttpProxy, MAPI, ActiveSync, POP3 or IMAP4. Role = 'Edge' (or 'Mailbox') forces the role.
    # Account: SYSTEM on an Exchange server, or a domain account that is local administrator of
    # every Exchange server, plus View-Only Organization Management for -Mode Discover (user guide, chapter 2).
    # Replace the two example lines by your servers, one line each; delete the lines of servers you do not have.
    # Write host names. An IP address, a UNC name, a path or a name that the last -Mode Discover did not find gives a
    # warning at every start (nothing is refused): the logs are read from \\<Name>\c$ and the tool connects to that name.
    #
    # What a server is read for (optional, most servers need nothing). Every mailbox server is read for both of its jobs: client access
    # (the web logs of Outlook, phones, browsers) and transport (mail flow: SMTP, message tracking, queues). If one of your servers does only
    # one of them, say so with Functions: the tool then reads only the logs of that job and stops warning about the folders of the other.
    #   @{ Name = 'EXCH03'; Functions = @('Transport') }      mail flow only; its web logs are not read
    #   @{ Name = 'EXCH04'; Functions = @('ClientAccess') }   client access only; its mail logs are not read
    # Leave Functions out for a server that does both. An Edge Transport server does transport only. What you write wins over what the logs
    # show: if EXCH03 above shows web logs written today, -Mode Status says so once a day and nothing else changes (no exit code). A server
    # listed in Report.DecommissionServers is always read for both jobs, whatever you write here.
    # A server can also have its own Sources block, with the names and values of the Sources section below, for that server only:
    #   @{ Name = 'EXCH02'; Sources = @{ PopImap = $true } }  # read the IMAP and POP logs of this server only
    # Write these two keys only when you need them: a 3.2 package refuses them, so a configuration that has them cannot go back to 3.2.
    # ---------------------------------------------------------------------
    Servers = @(
        @{ Name = 'EXCH01' }
        @{ Name = 'EXCH02' }
    )

    # ---------------------------------------------------------------------
    # Logs to read on each server. A switch here applies to every server that does the job of the log (client access or transport, see
    # Servers above); a server can override any key for itself with a Sources block of its own in its Servers line.
    # ---------------------------------------------------------------------
    Sources = @{
        HttpProxy       = $true    # Logging\HttpProxy\<protocol>: main source of client access (one line per request)
        IisFrontEnd     = $true    # inetpub\logs\LogFiles\<IisSite>: IIS sub-status/Win32 status of failures, requests rejected before the proxy
        IisSite         = 'W3SVC1' # Default Web Site (front end) when -Mode Discover has not been run. W3SVC2 (Exchange Back End) is server-to-server traffic
        SmtpReceive     = $true    # TransportRoles\Logs\<role>\ProtocolLog\SmtpReceive (protocol logging must be enabled on the connectors)
        SmtpSend        = $true    # TransportRoles\Logs\<role>\ProtocolLog\SmtpSend
        MessageTracking = $true    # TransportRoles\Logs\MessageTracking\MSGTRK*.log
        TransportRoles  = @('FrontEnd', 'Hub', 'Mailbox') # mailbox servers; an Edge Transport server is read from its Edge folder
        MapiBackEnd     = $true    # Logging\MapiHttp\Mailbox or web.config override: Outlook version/mode and MAPI status behind HTTP 200
        EasBackEnd      = $true    # inetpub\logs\LogFiles\<IisBackEndSite>: ActiveSync results hidden behind HTTP 200 (only ActiveSync lines are kept)
        IisBackEndSite  = 'W3SVC2' # Exchange Back End web site when -Mode Discover has not been run
        PopImap         = $false   # Logging\Imap4 and Logging\Pop3 (optional). Needs Set-ImapSettings / Set-PopSettings -ProtocolLogEnabled $true
        # Transport history. A folder that does not exist is a warning in the log file, never a failure.
        QueueLog        = $true    # TransportRoles\Logs\Hub\QueueViewer\TRANSPORTQUEUE*.LOG (queue length over time)
        ConnectivityLog = $true    # TransportRoles\Logs\Hub\Connectivity (Edge: ...\Edge\Connectivity), CONNECTLOG*.LOG
        PerformanceLog  = $false   # Opt-in, off by default: Logging\Diagnostics\DailyPerformanceLogs\*.blg, converted by a relog.exe child process, sixteen fixed counters (measured queue lengths and back pressure); read guide 9.8 first
        EwsBackEnd      = 'Auto'   # Auto | Never. Auto reads Logging\Ews only while an account that EWS requests name by security identifier cannot be resolved, within Collection.EwsEvidenceMBPerRun
        # Sizes. Read once for each server and collection through its administrative share (C$, D$...): the size of a file is the one of its directory entry, the file is never opened.
        QueueDatabaseSize = $true  # the size of mail.que and the free space of its volume at each collection (Queues over time). Its folder is the one -Mode Discover records from EdgeTransport.exe.config; run -Mode Discover again after changing it
        DatabaseSize    = $true    # the size of each mailbox database file, once a day, with the free space of its volume and of the volume of its logs (Health, Databases). The databases are the ones -Mode Discover records; run it again after adding a database
        # Server health. Opt-in: the counter files that a collector set writes on each Exchange server are read as text through the administrative share (ADMIN$), after the logs; nothing is started on the server.
        PerformanceCounters         = $false  # Opt-in, off by default: ADMIN$\Logs\ExchangeLogReport\<run>\counters.csv of each server. Nothing is listed or read while it is off. Create the collector set on each server first: .\Run-Collector.cmd -Mode Status -CounterSetCommands prints the blocks to paste there
        PerformanceCounterDatabases = $true   # With PerformanceCounters on: the counters of each mailbox database (a summary per hour, and the databases over a threshold or among the worst). $false leaves them out
    }

    # ---------------------------------------------------------------------
    # Noise: lines removed BEFORE anything is written to the database. Each removed
    # line is counted by reason (see -Mode Status). Patterns are regular expressions,
    # case-insensitive, tested on the account name with and without domain. A pattern is matched with a limit of
    # 250 ms: a match that exceeds it counts as no match and the collection ends with a warning (exit code 2).
    # Defaults below were checked against the logs of an Exchange SE lab.
    # ---------------------------------------------------------------------
    Noise = @{
        # Accounts that are not people: health mailboxes, system/arbitration mailboxes, computer accounts.
        SystemUserPatterns = @(
            '^HealthMailbox', '^SystemMailbox\{', '^SM_[0-9a-f]{10,}', '^FederatedEmail\.', '^Migration\.', '^DiscoverySearchMailbox',
            '^extest_', '^MSExchApproval', '^Exchange Online-ApplicationAccount', '\$$', '^nt authority\\', '^system$', '^S-1-5-18$'
        )
        # Managed Availability probes and Exchange internal clients.
        ProbeUserAgentPatterns = @(
            'AMProbe', 'ActiveMonitoring', 'MSExchangeHM', 'HealthManager', 'MapiHttpClient', 'ExchangeInternalEwsClient', 'ExchangeWebServicesProxy',
            'RpcClientAccess\.Monitoring'
        )
        # Load balancer health checks.
        ProbeUrlPatterns = @('healthcheck\.htm', '/owa/auth/x\.gif$')
        # Probe and system messages (message tracking, SMTP).
        ProbeSenderPatterns = @('^HealthMailbox', '^MicrosoftExchange329e71ec88ae4615bbc36ab6ce41109e@', '^inboundproxy@', '^SystemMailbox\{')
        # Client addresses to ignore entirely (prefix match), e.g. a monitoring server. Never put the
        # load balancer here if it hides the client addresses (SNAT): all traffic would be removed.
        ExcludedClientIps = @()
        # Shadow redundancy events (copies kept by another server until delivery): internal, not a route step.
        IgnoredTrackingEvents = @('HARECEIVE', 'HADISCARD', 'HAREDIRECT', 'HAREDIRECTFAIL')
    }

    # ---------------------------------------------------------------------
    # Collection (scheduled task, -Mode Collect). Only the new part of each file is read.
    # ---------------------------------------------------------------------
    Collection = @{
        BackfillDays           = 14     # first collection: files modified in the last N days
        RecoveryWindowMinutes  = 30     # a failure followed by a success (same user, same protocol) within N minutes is "Recovered"
        SmtpSessionIdleMinutes = 10     # an SMTP session open at the end of the current file is read again next time, unless idle this long
        FullDetailUsers        = @()    # users (domain\sam, UPN or SMTP address) whose successful requests are also kept, e.g. during an incident
        StoreAllRequests       = $false # $true keeps every real-user request (large databases: test environments only)
        # Client sessions (Detailed report): what one client did for one user on one day, until idle this long.
        SessionIdleMinutes     = 30
        SessionDetailRequests  = 40     # the first N requests of a session are always kept one by one in its timeline
        MaxSessionSteps        = 80     # timeline steps written per session and log file; the other successes are folded into batches
        # Successful requests slower than this (ms) are kept as "Slow" (0 = never). Long-polling requests are excluded:
        # pattern tested on "Protocol|Action|Url" (Outlook NotificationWait, ActiveSync Ping, RPC/HTTP channels...).
        SlowRequestMs          = 5000
        LongRunningPatterns    = @('^Mapi\|NotificationWait\|', '^Eas\|Ping\|', '^RpcHttp\|', '^Owa\|.*(notificationchannel|/ev\.owa)', '^PowerShell\|', '^Imap4\|IDLE\|')
        # HttpProxy and the IIS front and back end are written all the time by Exchange (health probes): a newest
        # file older than N hours means that logging stopped or that the logs were moved (0 = no check).
        # SMTP, message tracking, MAPI and POP/IMAP are not checked: a server without mail flow writes nothing there.
        StaleSourceHours       = 24
        # Log files read at the same time, every server and source together (one thread each); one more thread writes
        # the database. 0 = one per processor (2 to 16). They run at below-normal priority: on an Exchange server,
        # Exchange keeps the processors it needs.
        Parallelism            = 0
        # Files of one server read at the same time (0 = no limit): the threads spread over the servers, and no
        # server - nor the local disk when the tool runs on an Exchange server - serves all of them.
        MaxFilesPerServer      = 4
        # Message rollups (the portal message list) of a collection. Never = reconciled with every batch (default: the work runs
        # while the next files are read). Auto = the same, except for an initial import of more than 5 GB into an empty database,
        # which reconciles them once at the end. Always = once at the end. Deferred rollups of a stopped import leave the portal
        # answering 503 until the next collection drains them (with Never or Auto, before its first batch).
        DeferRollups           = 'Never'
        # Exchange logs token (OAuth) requests under the security identifier (SID) of the account. $true: the SID is paired with the account
        # from the logs themselves (the account's own ActiveSync, OWA and Outlook lines) and its rows are merged with the account's; no directory is queried.
        ResolveSids            = $true
        # Optional data file naming the SIDs the logs cannot name, e.g. '.\config\ExchangeLogReport.identities.psd1' holding
        # @{ 'S-1-5-21-...-1105' = 'CONTOSO\erin' }. Used only for SIDs without evidence in the logs ('' = none).
        IdentityMapFile        = ''
        # SIDs stored as logged while no evidence was gathered (ResolveSids $false, or a database collected before): the ActiveSync, OWA and ECP
        # HttpProxy lines already collected are read again for their evidence, at most this many MB per collection, until done.
        EvidenceRescanMBPerRun = 2048
        # A message that a Send connector handed to a mail server outside your organization (internet, partner) shows 'Sent to external' when
        # the logs prove it: the recipient's domain is not one of yours (learnt from the mail your servers deliver and send) and that server
        # accepted it. Domains that are yours although the logs may not show them yet (a domain and its sub-domains), e.g. @('contoso.com').
        InternalDomains        = @()
        # Send connectors that hand mail to a system inside your company (journaling, archiving, an internal relay): regular expressions on
        # the connector name, e.g. @('^Journal'). Exchange's own internal connectors are always included (also Outbound to Office 365, hybrid).
        InternalConnectors     = @()
        # What a collection counts and keeps besides the transactions themselves. Each one only adds counters or a nullable value.
        SmtpConnectionCounts   = $true  # SMTP connections per hour, by direction, connector, TLS and outcome
        TlsDetail              = $true  # cipher and key exchange of each SMTP session
        TrackingCustomData     = $true  # rule identifier, action and mode kept from the custom-data field of agent events
        EwsEvidenceMBPerRun    = 512    # Sources.EwsBackEnd = 'Auto': most MB of Logging\Ews read per collection (1 to 1048576)
        MessageExpiryHours     = 48     # a message still queued after N hours is shown as expired (1 to 8760)
        DiscoverMaxAgeDays     = 30     # -Mode Discover older than N days: a warning (1 to 3650)
    }

    # ---------------------------------------------------------------------
    # Local database (SQLite). Raw log lines are never stored.
    #   RetentionDays       : daily usage, operations, clients, SMTP transactions and message tracking
    #   DetailRetentionDays : request-level failures, client sessions and SMTP session transcripts
    # ---------------------------------------------------------------------
    Storage = @{
        DatabasePath        = '.\data\ExchangeLogReport.sqlite'
        RetentionDays       = 60
        DetailRetentionDays = 14
        QueueDetailRetentionDays = 35   # 5-minute queue figures (1 to 3650, not more than QueueRetentionDays)
        QueueRetentionDays  = 400       # hourly queue figures, episodes and next-hop figures (1 to 3650)
        # The volume of the database: below MinFreeSpaceMB (0 to 104857600) a run warns (Warn), stops before it starts (Stop) or does not check (Off).
        MinFreeSpaceMB      = 1024
        FreeSpaceAction     = 'Warn'    # Warn | Stop | Off
        # The temporary files SQLite writes when a large query does not fit in memory hold rows of the database: they go to this folder.
        # Empty: a tmp folder next to the database (inside its protected folder). Give it a folder on a volume with room for the largest report.
        TempFolder          = ''
    }

    # ---------------------------------------------------------------------
    # Report files (CSV and HTML), written to local disk. Mail can also send them.
    # ---------------------------------------------------------------------
    Report = @{
        DefaultRange          = 'Last7Days'      # Last24Hours | Last7Days | Last30Days | PreviousMonth
        DefaultType           = 'Usage'          # Usage (who uses which server) | Detailed (+ failures, messages, SMTP sessions)
        TimeZone              = 'Romance Standard Time'
        OutputPath            = '.\reports'      # one sub-folder per execution
        FilePrefix            = 'ExchangeLogs'
        Formats               = @('Csv', 'Html')
        IncludeRoutingDetails = $true            # message route and SMTP transcripts in the CSV files (always behind a click in HTML)
        IncludeSessionDetails = $true            # timeline of each client session in the CSV files (always behind a click in HTML)
        CsvDelimiter          = ';'              # ';' opens directly in Excel with French regional settings
        HtmlLayout            = 'Auto'           # Auto: one HTML file up to SingleFileMaxMB of data, else a small page + a <FilePrefix>_data folder
                                                 # (keep the page and the folder together) | SingleFile: always one file | Folder: always page + folder
        SingleFileMaxMB       = 200              # Auto: size of the data above which the report becomes page + folder (1 to 4096)
        MaxHtmlRows           = 0                # 0 = every row of every table in the HTML report; 1000 to 2000000 caps each table (the CSV files are always complete)
        ScratchFolder         = ''               # report work file (a few GB for a very large report); empty = the report folder. Choose a local folder with enough free space; paths longer than 260 characters are supported
        MemoryBudgetMB        = 512              # SQLite caches + estimated row/worker buffers; not a process RAM ceiling
        Parallelism           = 0                # report CPU workers: 0 = up to 4, leaving one processor; 1 = sequential
        # A report reads the database. It reads the new log lines first only when the last collection is older
        # than this and the period ends after it (-Collect / -NoCollect decide for one run). With a scheduled
        # collection that runs more often than this, a report never waits for a collection: with a collection
        # every N hours, set it to N x 60 + 30. 0 = never on its own.
        MaxDataAgeMinutes     = 90
        RetentionDays         = 0                # 0 = reports are never deleted; N: a report run removes the report folders this tool created more than N days ago (folders without its mark file are never removed)
        Title                 = 'Exchange Server usage and troubleshooting'
        Devices               = $true            # one row per device (computer, phone, browser) in the client sessions, with its cards
        Queues                = $true            # queue and connectivity history views
        Summary               = $true            # the summary of the period at the top of the HTML report (collapsible)
        HowToRead             = 'FirstVisit'     # FirstVisit: "How to read this report" open on the first visit | Closed | Off
        DatabaseLowFreeSpacePercent = 15         # Health, Databases: a database is marked "Low free space" when the volume of its file has less free space than this share of the volume (1 to 90)
        DecommissionServers   = @()              # servers you plan to remove or migrate, named as in Servers, e.g. @('EXCH03', 'EXCH04'): the Servers to decommission view then says who and what still uses each of them. Empty: nothing about decommission anywhere
        MailStatistics = @{
            Enabled           = $true            # the mail statistics tab and its three CSV files
            TopDomains        = 20               # domains listed in the top tables (1 to 1000)
            MinDomainMessages = 5                # a domain with fewer messages is grouped as "other" (1 to 1000000)
            MaxDomains        = 50000            # domains kept per report (100 to 1000000)
            TopAddresses      = $false           # $true adds the top sender and recipient addresses
        }
        # Anonymised export (-Anonymised): not available in this version. The keys are accepted and not used.
        Anonymise = @{
            KeyFile           = '.\config\ExchangeLogReport.anonymise.key'
            ExternalDomains   = 'Group'          # Group | Pseudonym | Keep
            KeyMode           = 'PerExport'      # PerExport: a key for each export, kept nowhere | File: the key file must exist | CreateFile: made when missing
            Ipv4Bits          = 24               # bits of a client IPv4 address kept (8 to 32)
            Ipv6Bits          = 48               # bits of a client IPv6 address kept (16 to 128)
        }
    }

    # ---------------------------------------------------------------------
    # Execution log files (one per day).
    # ---------------------------------------------------------------------
    Logging = @{
        Path          = '.\logs'
        RetentionDays = 14
        EventLog      = $false           # $true: security-relevant events (start and end of a run, package refused, warnings, e-mail sent, portal) in the Windows Application log, source ExchangeLogReport; the permissions set back (3004) and the integrity ledger (5000, 5001) are written whatever this says
    }

    # ---------------------------------------------------------------------
    # Security. Optional section.
    #   RequireProtectedFolder  $false: when the tool runs elevated and an account that is not an administrator can change the package
    #                           folder, its code folders or a parent folder, a warning says which account and where (the run goes on).
    #                           $true: the run is refused instead.
    #   DataFolderProtection    The data and logs folders are for the administrators and SYSTEM (and the account that collects, when it is
    #                           neither). The tool looks at their permissions and at the SMB shares that reach them at every start.
    #                           Enforce: it says what it found, names every account that would lose access, and after DataFolderNoticeDays it
    #                           sets the permissions back (the previous ones are saved in logs\permissions-before-<time>Z.txt; a share is
    #                           never removed; a folder that also holds other files is never changed).
    #                           Warn: it says what it found at every run and never changes anything.   Off: no check.
    #   DataFolderNoticeDays    Days between the first notice and the correction (0 to 90). 0: no notice period.
    #   DataFolderAccounts      Accounts or security identifiers that keep their access (a backup or monitoring account).
    #   ProtectReports          $true: the reports folder follows the same rule. By default it is only checked and warned about.
    #   PortalBrowser           Unelevated: the portal (started elevated) has the desktop shell open the browser without administrator
    #                           rights.   AsIs: the browser is started by the portal, with its rights.
    #   IntegrityLedger         $true: every run that wrote adds one signed seal with the digest of the mail-flow rows it added; notes only,
    #                           nothing is ever blocked. -Mode Status -VerifyIntegrity reads everything again.
    #   IntegrityKeyScope       Computer: any account of this computer can sign (the scheduled task and the administrators).
    #                           User: only the account that created the signing key.
    # ---------------------------------------------------------------------
    Security = @{
        RequireProtectedFolder = $false
        DataFolderProtection   = 'Enforce'
        DataFolderNoticeDays   = 7
        DataFolderAccounts     = @()
        ProtectReports         = $false
        PortalBrowser          = 'Unelevated'
        IntegrityLedger        = $true
        IntegrityKeyScope      = 'Computer'
    }

    # ---------------------------------------------------------------------
    # Health of the scheduled tasks. Optional section. Adds lines to -Mode Status, to the collection log and to the
    # report header; it never changes an exit code.
    # ---------------------------------------------------------------------
    Health = @{
        Tasks = @{
            Check          = $true
            Names          = @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report')
            MissedRunHours = 3               # a task not run for N hours after its planned time is reported as missed (1 to 720)
        }
    }

    # ---------------------------------------------------------------------
    # Sending the report by e-mail (SMTP). Every -Mode Report sends it when Enabled
    # is $true; -SendMail / -SendMail:$false decide for one execution.
    # Check the settings first: .\Invoke-ExchangeLogReport.ps1 -Mode MailCheck
    #   Encryption      None      plain SMTP (trusted network only)
    #                   StartTls  STARTTLS required: never sent in clear (ports 25, 587)
    #                   Tls       TLS from the first byte (SMTPS, port 465)
    #   Authentication  Anonymous no account (receive connector open to the collector)
    #                   Basic     AUTH LOGIN / PLAIN with the account of CredentialFile,
    #                             over TLS only. Write the file once, with the account
    #                             that runs the tool: -Mode MailCheck -Credential (Get-Credential)
    #                   Kerberos  AUTH GSSAPI, Kerberos only: the account that runs the tool
    #                             (the computer account for SYSTEM), or the account of
    #                             CredentialFile when it exists. SmtpServer must be a name
    #                             (SPN SMTPSVC/<SmtpServer>, or TargetName behind a load balancer).
    # The certificate of the server is checked (trusted chain, name = SmtpServer), unless
    # its thumbprint is set in CertificateThumbprint (self-signed Exchange certificate): the
    # thumbprint then replaces the chain and name validation. Its revocation is not checked
    # unless CheckRevocation is $true. Kerberos with Encryption None authenticates the account
    # but does not encrypt the message. Every send writes its To, Cc and Bcc in the log file.
    # ---------------------------------------------------------------------
    Mail = @{
        Enabled               = $false
        SmtpServer            = ''                 # e.g. 'smtp.contoso.com' (a name, not an address, for TLS and Kerberos)
        Port                  = 0                  # 0: 25, or 465 with Encryption 'Tls'
        Encryption            = 'StartTls'         # None | StartTls | Tls
        Authentication        = 'Anonymous'        # Anonymous | Basic | Kerberos
        CredentialFile        = '.\config\ExchangeLogReport.mail.credential'
        CredentialScope       = 'User'             # User: readable by the account that wrote it only | Computer: by any account of this computer
        TargetName            = ''                 # Kerberos SPN when it is not SMTPSVC/<SmtpServer> (load balancer)
        CertificateThumbprint = ''                 # pin the certificate of the server instead of checking its chain
        MinimumTls            = 'None'             # None | Tls12 | Tls13: a session that negotiates an older TLS version is refused before anything is sent (None: it is sent, with a warning below TLS 1.2)
        CheckRevocation       = $false             # $true: also check that the certificate of the server is not revoked (needs access to its revocation lists: the send fails when the status cannot be read). Not used with CertificateThumbprint
        AllowedRecipientDomains = @()              # e.g. @('contoso.com'): every address of To, Cc and Bcc must be in one of these domains (exact domain, any case), else the configuration is refused (empty: no restriction)
        HeloName              = ''                 # EHLO name; empty: the computer name
        From                  = ''                 # e.g. 'exchange-log-report@contoso.com'
        FromName              = 'Exchange Log Report'
        To                    = @()                # e.g. @('messaging-team@contoso.com')
        Cc                    = @()
        Bcc                   = @()                # hidden from the other recipients; still named in the log file
        Subject               = '{Title} - {Type} report - {Period}'   # also {Range}, {Servers}, {Computer}
        Attach                = 'Html'             # Html (zipped when too large) | Zip (every file) | None
        MaxAttachmentMB       = 7                  # larger: not attached, the body gives the folder of the report
        TimeoutSeconds        = 60
    }
}
