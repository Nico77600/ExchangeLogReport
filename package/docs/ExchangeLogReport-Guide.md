---
title: Exchange Log Report
subtitle: Developer guide
version: 3.3.2
author: Nicolas Fabert
updated: 2026-12-31
---

# Exchange Log Report — Developer guide

> A modern Log Parser for **Exchange Server SE on-premises**: it reads the IIS / HTTP Proxy, MAPI, ActiveSync, POP/IMAP, SMTP and message tracking logs of several servers, removes the noise **before** storage, and answers two questions — **is this server really used?** and **what happened to this user, this client or this message?**

> [!IMPORTANT]
> Windows marks files downloaded from the Internet. Check the publisher first (right-click a `.ps1`, Properties, Digital Signatures: `Nicolas Fabert`), then unblock the extracted folder once:
>
> ```powershell
> Get-ChildItem "C:\Program Files\ExchangeLogReport" -Recurse -File -Force | Unblock-File
> ```
>
> Replace the example path with the folder where you extracted the ZIP of the [latest release](https://github.com/Nico77600/ExchangeLogReport/releases/latest).

> [!NOTE]
> This is the **developer guide**: how the tool works, the configuration in detail, every tab of the report, the correlation rules, the data model and how to modify the tool. For the prerequisites and the everyday commands only, read the [user guide](ExchangeLogReport-UserGuide.md).

```cards
target | What it answers | Which servers are really used, by whom, with which clients; why a user, a device or a message had a problem.
download | Where the data comes from | The Exchange log files of every server, read **incrementally** (only the new lines).
database | What it keeps | A local **SQLite** history of real activity only: 60 days of usage, 14 days of detail.
file | What it produces | **CSV + HTML** files in a local folder: a usage report or a detailed troubleshooting report.
```

## Quick start

```path
Set up once | settings | Set up once: the setup console writes the configuration, then the collection runs by itself
Set up once | 1 | List the servers | `Start-Setup.cmd`, screens Check, Servers and What they do
Set up once | 2 | Find the log folders | Discover, from the Servers screen (`-Mode Discover`)
Set up once | 3 | Choose, save, first collection | the other screens, Save, then the Next steps page: tasks, first collection (14 days of logs)
Set up once | 4 | Check | `-Mode Status`: every server has data
A | chart | Recurring reporting
A | 5 | Schedule the reports | every morning the last 24 hours, every month the last month
A | 6 | Open the report | the HTML file in the reports folder
A | 7 | Option: by e-mail | the same reports, sent to your team
B | search | Troubleshooting on demand
B | 5 | Run a Detailed report | on the user and the hours of the problem
B | 6 | Open the client session | HTML report, **Client sessions** tab
B | 7 | Follow the timeline | each step: what failed, and where its raw log lines are
C | terminal | Investigate in the browser
C | 5 | Start the portal | `Start-Portal.cmd` opens it in your browser
C | 6 | Read one day | the newest day first; **Previous day** / **Next day**, 1, 3 or 7 days, **Jump to day**; five views
C | 7 | Open a session, a message or an SMTP client | its timeline, its route or its transcript, and the links to the other views
```

Every step with its exact command, on one example (EXCH01 to EXCH04, contoso.com, alice): [user guide, chapters 3 to 6](ExchangeLogReport-UserGuide.md#1-start-here). The account and the prerequisites: chapter 4; the setup console: 6.6; the scheduled tasks: chapter 7; the e-mail: 8.1.

> [!IMPORTANT]
> The tool is **read-only** for Exchange: it reads log files and, with `-Mode Discover`, settings (`Get-*` cmdlets and IIS `applicationHost.config`). It never changes a setting. The one thing you can create on a server is the optional performance collector set, and you create it yourself, from a text the tool prints (6.2). Reports stay on the local disk, unless the `Mail` section sends them by e-mail (chapter 8.1).

> [!WARNING]
> Noise removal is not anonymisation. The database and reports can contain account names, e-mail and IP addresses, device identifiers, message subjects and SMTP transcripts. Restrict access to the output folders and review the recipients before enabling e-mail. Database retention does not delete exported HTML/CSV reports or e-mail copies; the operator must protect and delete them separately (where the personal data goes and how to remove it: 10.1).

> [!NOTE]
> Report e-mail is disabled in the delivered configuration. `-SendMail` or `Mail.Enabled` enables it, while `-SendMail:$false` suppresses it for one report. `-Mode MailCheck` sends a test message independently of `Mail.Enabled`.

# Part I · Understand

<!-- icon: target -->
## 1. Purpose

Exchange writes several gigabytes of logs per day and per server, and most of it is not user activity: Managed Availability probes, health mailboxes, load balancer checks, anonymous authentication challenges. Log Parser queries were used to answer two recurring questions:

```cards
chart | Usage | Is this server really used? By whom, with which protocols, clients and devices, and how much mail does it handle? Can it be decommissioned?
search | Troubleshooting | What happened to this user, this client or this message: which requests failed, did the client recover, how long did it take, which servers did the connection or the message go through, why was it not delivered?
```

Exchange Log Report answers both from one tool, for several servers at once:

- it reads **only the new part** of the log files, on a schedule;
- it removes the noise **before** anything is stored and counts it by reason;
- it keeps normalised data in a **local SQLite database** (60 days by default);
- it produces **CSV and HTML reports**, either a usage summary or a detailed troubleshooting report, for all users or for one or more users.

<!-- icon: flow -->
## 2. How it works

```flow
server | Exchange servers | IIS / HTTP Proxy, MAPI, ActiveSync, POP/IMAP, SMTP, tracking logs
arrow | new lines | per file, from the last position
filter | Collector | noise removed and counted, data normalised, sessions and messages correlated
arrow | SQL | real activity only
database | SQLite | 60 days of usage, 14 days of detail
arrow | report | on demand
chart | CSV + HTML | usage or detailed troubleshooting report
```

| Source | What the tool takes from it |
|---|---|
| **HttpProxy** (`Logging\HttpProxy\<protocol>`) | Main source of client access: one line per request, with the authenticated user, anchor mailbox, protocol, client, status, back-end status, target server and duration. |
| **IIS front end** (`W3SVC1`) | Sub-status and Win32 status of failed proxied requests (joined on `cafeReqId` = HttpProxy `RequestId`), requests rejected by IIS before reaching the proxy, and the **account of a rejected Basic logon** (`401.1`, Win32 `1326` wrong password, `1909` locked...): HttpProxy logs it as anonymous. |
| **MAPI back end** (`Logging\MapiHttp\Mailbox`) | Outlook version and mode, MAPI status of each request (an HTTP 200 can carry a MAPI failure), Connect / Disconnect / address book Bind. Same `RequestId` as HttpProxy: the back-end detail is attached to the front-end request. |
| **ActiveSync back end** (`W3SVC2`, Exchange Back End) | Only the ActiveSync lines: the ActiveSync result hidden behind HTTP 200 (`DeviceNotProvisioned`, `UserDisabledForSync`...), device access state, protocol version. |
| **POP3 / IMAP4** (`Logging\Pop3`, `Logging\Imap4`, optional) | Front end: client address, logon, back-end server. Back end: every command with its result (`NO`, `BAD`, `-ERR`) and duration. |
| **SMTP protocol logs** (`<role>\ProtocolLog\SmtpReceive|SmtpSend`) | One row per mail transaction (`MAIL FROM` … end of data): remote host, HELO, TLS, authentication (mechanism, result and the authenticated user, see 9.3), recipients, final response, Message-ID, session transcript. |
| **Message tracking** (`MSGTRK*.log`) | Every event of every real message on every server; consolidated into **one row per Message-ID** with its route. |
| **Sizes** (`Sources.QueueDatabaseSize`, `Sources.DatabaseSize`) | The size of `mail.que` and of each mailbox database file, and the free space of their volumes, from the directory entry of the file (the file is never opened), through the administrative share (6.2). |
| **Performance counters** (`Sources.PerformanceCounters`, off by default) | The CSV files that a Windows data collector set writes on each server: the Health view and the measured back pressure (6.2). |

Performance-critical work (reading, parsing, SQLite, report files, e-mail) is done by a C# engine. A release ships it as one assembly, `engine\ExchangeLogReport.Engine.dll`, built from `src\Engine.*.cs` and `src\Storage.*.cs` by the compiler of the bundled PowerShell, signed by the owner and loaded from the bytes that the signed manifest lists (5.1): nothing is compiled when the tool starts. The sources stay in the package as the text that the assembly is built from; a development tree, which has no assembly, compiles them in memory.

A collection reads **every server and every source at the same time** (2.0.0):

```flow
folder | List | every log folder of every server, in parallel
arrow | new files | read position in the database
terminal | Parse threads | one file each (Collection.Parallelism): noise removed, records and aggregates of the file
arrow | records | in memory
database | Write thread | sessions, recoveries, rows; one transaction per batch of files, with their read positions
arrow | rows | as soon as a source is done
chart | Console | one row per server and source, progress bar for the whole collection
```

The parse threads share nothing but the noise rules: everything that depends on the other files (the `domain\sam` form of an account, the client sessions, the recoveries) is done by the write thread, the only one that uses the database. HttpProxy files are read first (they teach the `domain\sam` accounts), SMTP and message tracking fill the threads meanwhile, and the back-end logs (IIS, MAPI, ActiveSync, POP/IMAP) start once HttpProxy is written. A file is either written whole with its new read position, or not at all: an interrupted collection (Ctrl+C, reboot, error) resumes where it stopped, without duplicates.

<!-- icon: lightbulb -->
## 3. Things to know

What is removed before storage, counted by reason and never stored:

```cards
user | System mailboxes | Health mailboxes, system and arbitration mailboxes, discovery and migration mailboxes, computer accounts.
search | Monitoring probes | Managed Availability (`AMProbe`, `ActiveMonitoring`) and the MAPI, RPC and EWS test clients of Exchange.
server | Load balancer checks | `healthcheck.htm`, TCP checks on POP/IMAP, SMTP connections without any message (`EHLO` then `QUIT`).
key | Authentication challenges | The anonymous `401` that precedes every NTLM / Kerberos logon: the normal first step, not a failure.
```

> [!NOTE]
> **Noise is removed before storage.** Health mailboxes, Managed Availability probes, load balancer checks, SMTP connections without any message and Exchange internal clients never reach the database: they are only counted by reason (`-Mode Status`). On the lab, 99.9 % of the lines were noise.

> [!TIP]
> **A first failure is not a problem.** An anonymous `401` is the normal first step of NTLM/Kerberos authentication — the "first Autodiscover request fails, then the client connects" case — and is never counted as a failure. A real failure followed by a success of the same user is shown as **Recovered**.

> [!IMPORTANT]
> **Raw log lines are never stored.** The report shows the normalised fields and, for every step of a client session, the log files and a ready-to-copy command that finds the raw lines in the Exchange logs, as long as Exchange keeps them.

> [!WARNING]
> **Detail is kept 14 days, usage 60 days.** Client sessions, failed and slow requests and SMTP transcripts follow `DetailRetentionDays`; daily usage, operations, clients, SMTP transactions and message tracking follow `RetentionDays`. A report on an older period shows the aggregates only. The authenticated user of an SMTP transaction is kept with the transaction after its transcript expires.

# Part II · Set up

<!-- icon: checklist -->
## 4. Prerequisites

| Item | Requirement |
|---|---|
| PowerShell | **7.4 or later** (`pwsh`) for the tool. The release package carries PowerShell 7 (`powershell\`) and the launchers start it: no installation on the Exchange servers. **Windows PowerShell 5.1** (`powershell.exe`, part of Windows Server) for `-Mode Discover` only: the Exchange cmdlets are not supported in PowerShell 7, so the tool runs them in a Windows PowerShell 5.1 process. |
| Account | SYSTEM on an Exchange server, or a domain account that is local administrator of every Exchange server (4.1). Edge Transport server: on the Edge itself, SYSTEM or a local administrator (4.2). |
| Network | SMB (445) from the collector to every Exchange server, with SMB signing required. On a collector that is not an Exchange server, also HTTP (80) to one Exchange server for `-Mode Discover` (remote PowerShell `http://<server>/PowerShell/`, Kerberos). What protects each link: 4.3. |
| Protocol logging | SMTP: `ProtocolLoggingLevel Verbose` on the receive and send connectors whose traffic must be analysed (`Get-ReceiveConnector | ft Name,ProtocolLoggingLevel`). Verbose is also what the authenticated user of SMTP clients is read from. POP/IMAP (optional): `Set-PopSettings` / `Set-ImapSettings -ProtocolLogEnabled $true`, then restart the POP3/IMAP4 services. HttpProxy, IIS (front and back end), MAPI over HTTP and message tracking are on by default. `-Mode Discover` lists the connectors and services whose logging is off. |
| Disk | The database is small (see chapter 12). Plan 1 GB per server and per month in large environments. |

### 4.1 Where to run it, and with which account

The log folders of Exchange (`Logging`, `TransportRoles\Logs`) can be read only by **Administrators**, SYSTEM and NETWORK SERVICE, and they are not shared: the tool reads them through the administrative shares (`\\<server>\C$`, `D$`...), and the IIS settings through `\\<server>\ADMIN$`. Hence one rule: **the account that collects is local administrator of every Exchange server**. Two ways to get there:

| | **A. On an Exchange server** (simplest) | **B. On an administration server** |
|---|---|---|
| Collection (scheduled task) | **SYSTEM**: the computer account is a member of *Exchange Trusted Subsystem*, which is local administrator of every Exchange server. Nothing to configure. | **Domain account** (for example `svc-elr`), member of the local **Administrators** group of every Exchange server, and of the **Log on as a batch job** right on the administration server. |
| `-Mode Discover` (once, then after a CU or a change of the log paths) | Run it **interactively with your administrator account** (member of *View-Only Organization Management* or above): Exchange Management Shell of the server. SYSTEM has no Exchange role. | The same domain account, member of **View-Only Organization Management**: Exchange remote PowerShell on the first Exchange server that answers. |
| Network | SMB to the other Exchange servers. | SMB to every Exchange server, HTTP to one of them. |

Set-up of option B, with a group so that the rights follow the account:

```powershell
# Active Directory: universal security group of the collector accounts
New-ADGroup -Name 'ELR-Collectors' -GroupScope Universal -GroupCategory Security
Add-ADGroupMember -Identity 'ELR-Collectors' -Members 'svc-elr'

# Every Exchange server (or a Group Policy: Restricted Groups / local users and groups)
Add-LocalGroupMember -Group 'Administrators' -Member 'CONTOSO\ELR-Collectors'

# Exchange Management Shell, once: the read-only Exchange role used by -Mode Discover
Add-RoleGroupMember 'View-Only Organization Management' -Member 'ELR-Collectors'
```

On the administration server, give `ELR-Collectors` the **Log on as a batch job** right (`secpol.msc` › Local Policies › User Rights Assignment, or a Group Policy) and the access to the tool folder that 5.2 describes: read and run the package, Modify on `data`, `reports` and `logs`.

> [!NOTE]
> **The collector account and the data folders.** The folders `data` and `logs` belong to the local administrators and SYSTEM. In option A the collector is SYSTEM and needs no entry. In option B the collector is neither: it keeps one more entry, Modify, on these two folders. The tool finds that account by itself, before it removes anything: from the account that runs the current collection, the accounts of the last runs recorded in the database (as security identifiers), the principal of every scheduled task that starts this package's `Run-Collector.cmd`, and `Security.DataFolderAccounts` (5.2). It never removes the entry of an account it found.

> [!IMPORTANT]
> **A domain account, not a local account.** A local account of the administration server, even with the same name and password on every server, is filtered by UAC over the network: it gets no access to the administrative shares.

> [!WARNING]
> **Local administrator of an Exchange server is a privileged account.** The tool only reads, but treat this account like an Exchange administrator account: password in a vault, no interactive logon (deny *Log on locally* and *Log on through Remote Desktop Services*), administration server hardened like a tier 0/1 server.

> [!NOTE]
> **Why View-Only Organization Management is enough.** `-Mode Discover` only runs `Get-ExchangeServer`, `Get-TransportService`, `Get-FrontEndTransportService`, `Get-MailboxTransportService`, `Get-ImapSettings`, `Get-PopSettings`, `Get-ReceiveConnector` and `Get-SendConnector` (checked in the lab: all are in the roles of this group), and, to name rules, Edge servers and databases, `Get-TransportRule`, `Get-EdgeSubscription` and `Get-MailboxDatabase`. An account that may not run one of these three gets a warning that names it, and the reports work without what it would have recorded. The collection uses no Exchange role at all: it reads files.

### 4.2 Edge Transport servers

An Edge Transport server has no client access: no IIS, HttpProxy, MAPI, ActiveSync, POP3 or IMAP4. The tool reads **only its transport sources**: SMTP protocol logs (`TransportRoles\Logs\Edge\ProtocolLog\SmtpReceive|SmtpSend`), message tracking, connectivity log (`TransportRoles\Logs\Edge\Connectivity`), the size of its queue database (`mail.que`), its performance counters when you turn on `Sources.PerformanceCounters` (6.2), and its daily performance logs when you turn on `Sources.PerformanceLog` (9.8). It checks nothing else on it.

```cards
search | Detected | On the Edge itself: registry key `HKLM:\SOFTWARE\Microsoft\ExchangeServer\v15\EdgeTransportRole`. On another server: the AD LDS folder of the Edge role (`TransportRoles\data\Adam`) without the client access folder (`FrontEnd\HttpProxy`). `Role = 'Edge'` in the `Servers` block forces it.
server | Where to run it | On the Edge itself, as **SYSTEM** (scheduled task, chapter 7) or a local administrator: an Edge is usually outside the domain, in the perimeter network, and not reachable through the administrative shares.
settings | -Mode Discover | Runs the local Exchange Management Shell of the Edge (no remote PowerShell and no RBAC on an Edge: SYSTEM is accepted) and reads its SMTP log folders, message tracking and connectors whose logging is off.
file | Report | An **Edge Transport report** (9.6): two views built for the perimeter — **Mail flow** (perimeter statistics, messages, SMTP clients, **SMTP destinations**, queues) and **Health** (transport and machine counters, without mailbox databases), plus **Servers to decommission** when listed.
```

The Edge gets its own tool folder and database. Seen from a mailbox server, a subscribed Edge listed in the configuration is recorded by `-Mode Discover` with its role only: its log settings are in its own AD LDS instance, not in Active Directory.

### 4.3 Network protection

| Link | What carries it | What protects it, and what you must do |
|---|---|---|
| The collector reads the log files and the IIS settings of every Exchange server | SMB (445), through the administrative shares (`C$`, `D$`, `ADMIN$`) | Kerberos authenticates the account. The tool neither requires nor checks the signing or the encryption of SMB: **require SMB signing** on the collector and on the Exchange servers (Group Policy: *Microsoft network client* and *Microsoft network server: Digitally sign communications (always)*), and SMB encryption where your policy asks for it. Without signing, a device on the network path could change the log lines the tool reads. |
| `-Mode Discover` from an administration server | Remote PowerShell over **HTTP (80)**, `http://<server>/PowerShell/`, with Kerberos | The content is encrypted by Kerberos message encryption of the remoting session: there is no HTTPS on this link, and none is needed. Use the **name** of the server, never its address: with an address, Kerberos is not used and the connection fails. |
| The report by e-mail | SMTP (25, 587 or 465) | What is protected and what is not: 8.1. |
| The portal | HTTP on `127.0.0.1` only | The traffic never leaves the computer; every request needs the access token (15.7). |

<!-- icon: download -->
## 5. Installation

```steps
Check the download | Before you extract the ZIP, check the publisher, the attestation and the SBOM of the release (5.3).
Extract the package | Extract `ExchangeLogReport-<version>-win-x64.zip` to a folder that only the administrators can change, preferably under `%ProgramFiles%`: `C:\Program Files\ExchangeLogReport`, the folder used by every example of this guide (a folder elsewhere works the same, with its permissions set as in 5.2). No installer, no module to register; PowerShell 7 is inside the package. The scripts alone, from the `package` folder of the repository, run on an installed PowerShell 7.4 or later.
Lock the folder down | Give write access on the package folder to the administrators and SYSTEM only (5.2).
List the servers | Run the setup console, `.\Start-Setup.cmd` (6.6), or edit `config\ExchangeLogReport.config.psd1` by hand: the server names are enough (chapter 6).
Check the configuration and the engine | `.\Run-Collector.cmd -Mode Status` — a new installation answers **Ready for the first collection**.
Find the log folders | `.\Run-Collector.cmd -Mode Discover` with an account of *View-Only Organization Management* (6.1). Check the warnings: folder not readable, logging off.
Run the first collection | `.\Run-Collector.cmd -Mode Collect` (with the account of the scheduled task) reads `Collection.BackfillDays` days of logs.
Schedule it | Hourly scheduled task (chapter 7), then build the first report (chapter 8).
```

### 5.1 Package integrity

Every release is protected end to end. The owner signs (Authenticode with a timestamp) twelve files: the ten PowerShell files of the package (`Invoke-ExchangeLogReport.ps1`, `Database-Storage.ps1`, `ExchangeLogReport.psm1`, `ExchangeLogReport.psd1`, `src\Test-PackageIntegrity.ps1`, `src\Get-ExlExchangeSettings.ps1`, `Start-Setup.ps1`, `src\Setup.Config.ps1`, `src\Setup.Model.ps1`, `src\Setup.Gui.ps1`), the engine library `engine\ExchangeLogReport.Engine.dll` and a manifest, `PackageIntegrity.psd1`, which stays at the package root. The manifest has two lists. `Files` holds the raw SHA256 of the protected files that exist in the repository and in the package: the engine library and its build record (`engine\ExchangeLogReport.Engine.dll` and `engine\ExchangeLogReport.Engine.json`, in a release package), the C# sources that it is built from (`src\Engine.*.cs` and `src\Storage.*.cs`), all six SQLite DLLs (`lib\sqlite`, including both native architectures), `templates\Report.template.html` and its script `templates\Report.template.js`, both HTML guides, the three launchers (`.cmd` files cannot be signed, so they are hashed), `README.md`, `THIRD-PARTY-NOTICES.md` and, in a distribution, `CHANGELOG.md`, `LICENSE`, `SECURITY.md`, `product.json` and the notices of the bundled components. `DistributionFiles` holds the SHA256 of every file of the built folders `powershell\` (PowerShell 7) and `sqlite-tools\`; they exist in the package only. Before anything runs, the launchers, `Invoke-ExchangeLogReport.ps1`, `Database-Storage.ps1` and the package builder call `src\Test-PackageIntegrity.ps1`; a process runs the verifier once, and the entry script hands the accepted result (the manifest hash and the hash of every file) to the module it imports, which takes it once. A module imported without that result runs the verifier itself. After that check, whoever uses a file compares the bytes it uses with the SHA256 of the signed manifest: the module with its own PowerShell files and the manifest, the engine with the library it reads once and loads from those bytes (or, in a tree that is not a distribution, with the sources it hashes and compiles), the loader with the SQLite libraries it hashes and holds open, and the report and the portal with the files of `templates\` that they read, by the bytes read. A separate process verifies for itself. The verifier authenticates the whole parent package, not only `src`. It requires a valid, timestamped signature of the owner on itself, on the manifest and on every PowerShell file, then checks every file of the manifest. The C# sources, the SQLite libraries and the bundled runtime are protected by their hashes in the separately owner-signed manifest, not individually Authenticode-signed; the engine library is both signed and hashed. A missing, changed, duplicate or unknown file in the package, or a link (reparse point) in the package tree, stops the tool before the module, the SQLite libraries or the engine are loaded. The launchers and the entry scripts use `-Distribution`, which hashes `DistributionFiles` too and checks that `powershell\pwsh.exe` carries a Microsoft signature and that `sqlite-tools\sqlite3.exe` is the pinned SQLite tool. The module itself verifies `Files` only. `-DevelopmentMode` (unsigned continuous-integration builds) still enforces `Files` and the signatures, and reports that the binaries were not verified; it cannot be combined with `-Distribution`. A tree without `PackageIntegrity.psd1` is an unverified source checkout: the entry scripts accept it only with `-DevelopmentMode`. The launchers start a signed release only; an unsigned build (CI artifact, `Build-Standalone.ps1 -Unsigned`, a source checkout) is started with `powershell\pwsh.exe -NoLogo -NoProfile -File Invoke-ExchangeLogReport.ps1 -Mode Portal -DevelopmentMode` (or another `-Mode`; `Database-Storage.ps1 -DevelopmentMode <arguments>` for the storage tool). A launcher that refuses the package prints the reason, what to do and *The package could not be verified. Read the message above.*; `Start-Portal.cmd`, and `Run-Collector.cmd` started without arguments, then wait for a key so that the message can be read (a scheduled task, which passes arguments, does not wait). Generate the final manifest hashes only after the ten script signatures, the signature of the engine library and their real timestamps have been finalized; sign and timestamp the manifest separately last.
- **Not protected, on purpose:** `config\ExchangeLogReport.config.psd1`, `config\ExchangeLogReport.paths.psd1` and `config\ExchangeLogReport.mail.credential` (you edit or generate them: they are data, never executed), and the folders `bin\`, `data\`, `logs\` and `reports\` at the package root. Any other file in `config\` is refused. Repository-only files (the Markdown guides and `docs\images\`) are allowed by exact name and are not part of a distribution. The integrity check does not claim that every byte of the folder is immutable.
- **The engine library.** A release carries the engine as one assembly, `engine\ExchangeLogReport.Engine.dll`, and its build record, `engine\ExchangeLogReport.Engine.json`. The assembly is built from the C# sources of the package by the compiler of the bundled PowerShell, with fixed options and with no date, path or machine name in it, so that the same sources give the same bytes anywhere; the record names the sources, the compiler and the reference assemblies with their SHA256. The owner signs the assembly, and the signed manifest lists it with its record. At the start the module reads the library once, compares the SHA256 of those bytes with the signed manifest, checks the library against its record and loads exactly those bytes; it never loads a file by its path and, in a release package, it never compiles the engine instead. The release is checked twice before and after it is published: continuous integration builds the library twice from two folders and requires the record that the signed manifest lists, and the attestation workflow rebuilds the library from the tag with the pinned PowerShell and requires the bytes of the release (5.3). A library that is missing, changed, unsigned, locked by another process, behind a link or not the one its record describes stops the start with an identifier in brackets (for example `[EngineLibraryMissing]`, `[EngineLibraryHash]`, `[EngineLibraryUnsigned]`, `[EngineLibraryImage]` or `[EngineLibraryStale]`) and the event 2000 (6.5); nothing is compiled in its place. An antivirus that quarantines the file stops the tool in the same way: restore the file, or extract the release again, and exclude the folder if your product keeps removing it. One exception, with a warning and the event 2007: a PowerShell on another .NET major than the library was built for (an installed PowerShell that is started on the scripts directly) compiles the verified sources instead. A tree that is not a distribution (a source checkout, an unsigned continuous-integration build) has no library to verify and compiles the verified sources in memory, as it always did; a library that sits in such a tree is not opened. A folder `bin\` is never loaded and can be deleted.
- **One edited file of the PowerShell runtime.** The bundled PowerShell is the archive of Microsoft, except for `powershell\pwsh.runtimeconfig.json`, where the package builder inserts three runtime properties declared in `product.json`: profile-guided optimization off and a generation 0 budget of 32 MB for the garbage collector (both measured to lower the CPU time of the reports and the memory of the portal, whichever way the tool is started), and startup hooks off (5.4). The signed manifest lists the edited file, `pwsh.exe` keeps its Microsoft signature, and the release comparison requires that the file is the archive's with exactly this insertion. An installed PowerShell that is started on the scripts has none of these settings.
- **A server that does not trust the publisher root.** A server whose public root certificates were removed cannot build the certificate chain of the owner signature, and Windows then reports the signature with the status *UnknownError*. The tool accepts the package anyway, with **one warning** per run (*The publisher root certificate is not trusted on this server; the package was accepted on the pinned publisher certificate and the file hashes of the signed manifest*), when every condition holds: the signer is the pinned owner certificate (thumbprint in 5.3), the signature carries a timestamp and still verifies, the only chain problems are a missing root or intermediate certificate or a revocation list that cannot be read, and every file hash equals the signed manifest. It **never** accepts a modified file, an unsigned file, a file signed by another certificate, a revoked certificate or a certificate that an administrator has explicitly distrusted (status *NotTrusted*). The bundled `powershell\pwsh.exe` is still checked against its Microsoft certificate chain: a server without the Microsoft roots cannot start the package.
- **Residual limits.** The check protects the files, not the account: an attacker who can change the package files can also replace the verifier. The files are verified, then read; an administrator who can write to the package folder during that interval is outside this protection. The template files are compared with the manifest by the bytes the report builder and the portal read; the page of the portal is read once, when it starts. The signature check needs the owner certificate, compared by its thumbprint, and a timestamp. It also accepts a server that does not trust the publisher root (previous point).
- **Run the package from a local folder.** It also runs from a network share (a UNC path or a mapped drive), but the integrity check reads every file of the package over SMB at each start: about a minute for the 700 files of the package, against a few seconds on a local disk. A UNC path with a host name or an address is also the *Internet* zone for Windows PowerShell (5.4).
- **Links and reparse points.** The check decides on the type (the tag) of a reparse point, not on the attribute alone. A symbolic link, a junction or mount point, any other type that redirects to another path, and any unknown type are refused, for a file of the package and for each folder that holds it. Three Microsoft types that do not redirect are accepted: OneDrive cloud files (placeholders), data deduplication and WOF (CompactOS). The SHA256 of every file is still compared with the signed manifest, so a change made by a synchronisation is still refused. A OneDrive file that is not downloaded is downloaded when it is read; on a computer without a connection the check stops and asks you to reconnect, or to install the tool outside OneDrive.
- **Upgrading the package.** Stop the Portal and wait for any running collection to finish before replacing the package folder: while a process runs, the verified scripts and manifest are held open for reading and Windows will refuse to overwrite or rename them.
- Developers: after any change of a protected file, rebuild the guides (`tools\Build-Documentation.ps1`), sign the ten scripts, then build in four steps: `tools\Build-Standalone.ps1` (builds the folder, builds the engine library with the PowerShell of the pinned archive, and refuses unsigned scripts), `tools\Build-Standalone.ps1 -SignEngine <folder> ...` (signs the engine library), `tools\Build-Standalone.ps1 -Manifest <folder>` (writes the unsigned manifest; sign it, then copy it to `package\PackageIntegrity.psd1`) and `tools\Build-Standalone.ps1 -Seal <folder>` (verifies the signed package and the repository, then writes the ZIP). The builder never regenerates a protected file and never reads key material.

### 5.2 Lock down the installation folder

The collector runs with high rights: SYSTEM, or an account that is local administrator of every Exchange server. Whoever can change the files of the tool can run code with these rights. The package check (5.1) detects a changed file, but it cannot stop an account that can replace the files **and** the check. So the files must be writable by the administrators only.

- **Where.** A folder under `%ProgramFiles%`, for example `C:\Program Files\ExchangeLogReport`: its default permissions already keep the write access to administrators and SYSTEM. On another drive, or under the root of `C:`, a new folder usually lets every authenticated user create files in it, and a folder that was copied or moved keeps the entries it had: set the permissions yourself, as below, on the package folder **and on every folder you created above it**, because the check (below) looks at the parents too.
- **The package.** Write access on the package folder, and on every folder in it except `data`, `reports` and `logs`, for **Administrators** and **SYSTEM** only. An account that only runs the tool needs read and run access.
- **Data and logs.** `data` (the database) and `logs` belong to the **Administrators and SYSTEM only**, plus the collector account when it is neither (option B of 4.1). Nobody else can read them: the database holds accounts, addresses, subjects and SMTP transcripts. The tool checks this itself and sets it back after a notice (below).
- **Reports.** `reports` is written by the collector and read by whoever opens the reports. The tool checks it and warns; it changes it only with `Security.ProtectReports = $true` (5.6 says why).
- **The account that runs the tool must not be able to replace its own code.** A collector that is a domain account without administrator rights on the administration server gets read and run access on the package and Modify on the three data folders, never Modify on the package folder.
- **Every copy.** Apply the same permissions to every copy of the tool, the Edge Transport copies included (4.2).

```powershell
$tool = 'C:\Program Files\ExchangeLogReport'

# The package: Administrators (*S-1-5-32-544) and SYSTEM (*S-1-5-18) change it, the collector account reads and runs it.
# The well-known SIDs work on any language of Windows. A collector that runs as SYSTEM needs no third entry.
icacls $tool /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' 'CONTOSO\ELR-Collectors:(OI)(CI)RX'

# /inheritance:r drops the inherited entries only. A folder created outside %ProgramFiles%, or copied or moved with its permissions,
# often holds Authenticated Users (*S-1-5-11) and Users (*S-1-5-32-545) itself: remove them.
icacls $tool /remove:g '*S-1-5-11' '*S-1-5-32-545' /T

# Data and logs: Administrators and SYSTEM, and the collector account when it is neither. The tool creates and checks these two folders
# the same way by itself (below): this is the manual equivalent, for a folder you prepare in advance.
foreach ($folder in 'data', 'logs') {
    New-Item -ItemType Directory -Force -Path (Join-Path $tool $folder) | Out-Null
    icacls (Join-Path $tool $folder) /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' 'CONTOSO\ELR-Collectors:(OI)(CI)M'
}

# Reports: the collector account writes them.
New-Item -ItemType Directory -Force -Path (Join-Path $tool 'reports') | Out-Null
icacls (Join-Path $tool 'reports') /grant 'CONTOSO\ELR-Collectors:(OI)(CI)M'
```

When the package is in a folder that you created, for example `C:\Tools\ExchangeLogReport`, protect that folder the same way, without the collector entry, and every other folder you created above the package:

```powershell
$parent = 'C:\Tools'
icacls $parent /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F'
icacls $parent /remove:g '*S-1-5-11' '*S-1-5-32-545'
```

Check the result with `.\Run-Collector.cmd -Mode Status` from an elevated prompt: no *Package folder* warning must remain.

> [!NOTE]
> The tool writes two files in `config`: the paths file of `-Mode Discover` and the mail credential file (8.1). A collector that is not an administrator needs Modify on `config` while it writes them; remove it afterwards.

**What the tool checks.** At the start of every mode except the portal, when it runs elevated (as an administrator or SYSTEM), the tool lists the accounts that are not administrators and can change the package folder, one of its folders other than `data`, `reports`, `logs` and `bin`, or can delete or replace a parent folder (which would let them replace the whole package). It prints one **warning** per account and kind of access, with the account and the first folder, and the run goes on; the start summary says how many warnings were raised, and the log file keeps them. With `Security.RequireProtectedFolder = $true` the run is **refused** instead. A run that is not elevated is not checked. Accounts are compared by security identifier: SYSTEM, the administrators, TrustedInstaller, the creator-owner entry and the account that runs the tool are never reported.

**The data and logs folders: what the tool checks, announces and sets back.** The rule is one sentence: *`data` and `logs` are for the local Administrators (`S-1-5-32-544`) and SYSTEM (`S-1-5-18`), plus the collector account when it is neither*. It is the same on every server and in every language of Windows, because everything is compared by security identifier. At the start of every mode (the portal included), elevated or not, the tool reads the permissions and the SMB shares of these two folders and compares them with the rule:

- **What counts as a difference.** An *allow* entry for any security identifier outside the rule, whatever the right (read is enough); the inheritance from the parent folder still switched on; an owner outside the rule; a file of the tool (the database, its `-wal` and `-shm` files, the lock) with an entry of its own for another account; and an **SMB share** whose path is the folder, a parent of it or a folder inside it (read from the registry key of the server service and cross-checked with `Win32_Share`; the administrative shares `C$` and `ADMIN$` are left out, since only administrators use them; shares of a failover cluster role and DFS links to another server are not seen). A *deny* entry is listed, never removed.
- **The notice.** When the folder is new to the tool, **nothing is changed**. Every run prints a notice that names every account that would lose access (name and security identifier), the share if there is one, and the date of the correction: the first sighting plus `Security.DataFolderNoticeDays` (7 by default, 0 to 90). The first notice also writes event 2004 (6.5) and a small state file `.exl-protection.json` in the folder. During the notice you can do nothing (the correction happens), list an account that really must keep its access in `Security.DataFolderAccounts` (a backup or monitoring account: names or security identifiers, any letter case), or set `Security.DataFolderProtection` to `'Warn'` (the notice is repeated at every run and nothing is ever changed) or `'Off'`.
- **The correction.** After the date, at the next **elevated** run (the scheduled SYSTEM collection task counts; a console that is not elevated says so and waits), the tool saves the previous security descriptors in `logs\permissions-before-<UTC time>Z.txt` (security identifiers only), sets the access control of the folder to the rule (no inheritance, Full control for the administrators and SYSTEM, Modify for the accounts that collect or that you listed, all inherited by what the folder holds), removes the explicit entries of the files that had one, and makes the administrators the owner when it was another account. It writes event 3004 (even when `Logging.EventLog` is off), prints one message with what was removed, and keeps a line in `-Mode Status` for 30 days. A **wrong correction** is undone with `.\Run-Collector.cmd -Mode Status -RestorePermissions "<the saved file>"` from an elevated console, and `'Warn'` stops further corrections.
- **A difference that appears again.** If someone widens the permissions or shares the folder after a correction, the tool gives it a new notice of the same length: it is not changed at once. With `Security.DataFolderNoticeDays = 0` it is.
- **Never changed.** A share (it may serve other content and belongs to you: once the permissions are back, an account that is not an administrator is refused through it, and the message gives the command to remove it, `Remove-SmbShare -Name '<name>'`); a deny entry; the package folder (the check above keeps warning about it); a folder that is a drive root, a link, a network path, or that **also holds files that are not the tool's** (the notice then says *Move the database to its own folder (`Storage.DatabasePath`) and restrict it to Administrators and SYSTEM*); and, unless `Security.ProtectReports` is `$true`, the `reports` folder.
- **A new installation** creates `data` and `logs` already restricted this way, with a mark file `.exl-folder`: there is nothing to announce.
- **Everything interactive runs elevated.** With the data restricted, `-Mode Report`, `-Mode Status`, `Database-Storage.cmd` and the portal need a console run as administrator. A console that is not elevated gets *This folder is restricted to administrators: start this command from an elevated console* instead of a database error.
- **Who the correction can surprise.** A backup agent that runs as SYSTEM or with the backup privilege is not affected by permissions. An agent under its own account, a monitoring or log-shipping account that reads `logs` or the size of the database, Windows Server Backup with a service account, are: the notice names them, which is how you recognise them. List them in `Security.DataFolderAccounts`.

**Auditing (optional, documentation only).** The tool itself writes nothing to the Security log. If your servers forward the Security log to a SIEM, two quiet audit entries on the `data` folder cost nothing in normal use: one for **changes of permissions and ownership** (Everyone, `S-1-1-0`: *Change permissions*, *Take ownership*) and one for **access over the network** (NETWORK, `S-1-5-2`: *Read data*, *Write data*, *Delete*). Neither fires during a collection or a report, since the tool opens its database locally. They show who widened the permissions (the tool's own check only sees *that* it happened) and any read or copy from another computer, `C$` included. They do **not** show an administrator who copies the file at an elevated console, nor anything offline, and an administrator can remove the entry or clear the log. The audit category *File System* must be switched on by your audit policy, which the tool never touches.

```powershell
# As administrator, once. The category is given by its GUID so that it works on a server in any language.
auditpol /set /subcategory:"{0CCE921D-69AE-11D9-BED3-505054503030}" /success:enable /failure:enable

$data = 'C:\Program Files\ExchangeLogReport\data'
$security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]$data)
$inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
# Permission and owner changes, by anyone
$security.AddAuditRule([Security.AccessControl.FileSystemAuditRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-1-0'), 'ChangePermissions,TakeOwnership', $inherit, 'None', 'Success,Failure'))
# Reads, writes and deletes through the network
$security.AddAuditRule([Security.AccessControl.FileSystemAuditRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-2'), 'ReadData,WriteData,Delete', $inherit, 'None', 'Success,Failure'))
[IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]$data, $security)
```

Alert on event **4670** (permissions changed) and **4663** (an object was accessed) for this path. A full read audit of the folder is possible but not recommended: it logs the tool itself at every collection, every report and every portal connection, and it cannot tell a copy from a report.

### 5.3 Verify the download

Check a release before you extract it. Windows marks the file you downloaded; the signature and the attestation below tell who published it.

```steps
Publisher | The ten PowerShell files of the release and its engine library (`engine\ExchangeLogReport.Engine.dll`) are signed by Nicolas Fabert. The thumbprint of the publisher certificate is `0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6`.
Attestation | The release ZIP has a GitHub attestation: `gh attestation verify <zip> --repo Nico77600/ExchangeLogReport`.
Hash | The SHA-256 of the ZIP is in the release notes: `Get-FileHash <zip> -Algorithm SHA256`.
SBOM | Next to the ZIP, `ExchangeLogReport-<version>-win-x64.zip.spdx.json` lists what the ZIP contains, each component with its SHA-256 (SPDX 2.3).
```

```powershell
# After the extraction: the status and the thumbprint of the signature of a script
Get-AuthenticodeSignature .\Invoke-ExchangeLogReport.ps1, .\engine\ExchangeLogReport.Engine.dll | Format-List Path, Status, @{ n = 'Thumbprint'; e = { $_.SignerCertificate.Thumbprint } }

# The attestation of the ZIP (GitHub CLI)
gh attestation verify .\ExchangeLogReport-<version>-win-x64.zip --repo Nico77600/ExchangeLogReport
```

The thumbprint must be the one above. The status is *Valid* on a server that trusts the publisher root; on a server that does not, it is *UnknownError* with the right thumbprint, and the package check accepts it with a warning (5.1). The status *NotTrusted*, which Windows gives to a certificate that an administrator has explicitly distrusted, is refused. An attestation ties these exact bytes to the project's repository and release workflow. Before it is made, the workflow has compared the ZIP with the tagged source and the pinned binaries, and has rebuilt the engine library from the tagged sources with the pinned PowerShell and required the same bytes; it does not prove how the rest of the ZIP was built, and it is not a review of the content. The SBOM is an inventory for your vulnerability scanner and your own records: it does not sign anything.

### 5.4 The execution policy and hardened servers

**The discovery helper.** The launchers start the bundled PowerShell on the signed scripts and change no execution policy. Only `-Mode Discover` starts something else: a helper in Windows PowerShell 5.1 (`src\Get-ExlExchangeSettings.ps1`) for the Exchange cmdlets. The helper starts under the execution policy of the computer. When that policy would stop it (*AllSigned* or *RemoteSigned* with a ZIP that was downloaded and not unblocked, or an owner certificate that is not in the Trusted Publishers store), the tool still starts it with the *Bypass* policy, **only** after it has checked that the helper is the file that the signed manifest lists and that its signature is the owner's, and with a warning (*The execution policy of this computer would not let the discovery helper run...*). A modified helper, an unsigned one or one signed by another certificate is never started. The tool decides from the zone of the helper, which is the larger of two values: the *Zone.Identifier* mark that a download left on the file, and the zone that the Windows URL zone manager gives to the place of the file. A package that runs from a network share is therefore classified by its place, with or without a mark: a UNC path with a host name or an IP address is the *Internet* zone, a share with a short name is *Intranet*, and a mapped drive is read as its UNC path. When the zone cannot be determined, the tool does not guess: it takes the policy as unknown and applies the same checks before it uses *Bypass*. If the policy still refuses the helper (Windows reports *UnauthorizedAccess* or *PSSecurityException*), the helper is started once more with *Bypass* under the same checks and the same warning. A second failure is reported as it is. To avoid the fallback, run `Unblock-File` on the ZIP before you extract it (or on the extracted files, as in the box at the top of this guide), or add the owner certificate to the Trusted Publishers store of the computer.

**A policy set by Group Policy.** When the execution policy of Windows PowerShell comes from Group Policy (the *MachinePolicy* or *UserPolicy* scope of `Get-ExecutionPolicy -List`), the *Bypass* policy of a started process cannot override it. The tool then does not use Bypass, says nothing about it and writes no event 2003: it warns (*The execution policy of this computer is set by Group Policy …*) and starts the helper under that policy. If the policy refuses the helper, `-Mode Discover` ends with exit code 1 and a message that gives the three ways out: run `-Mode Discover` on a computer whose policy accepts the package files (with *RemoteSigned*, `Unblock-File` on the files is enough), ask for the policy to be changed, or write the log folders in the `Servers` block of the configuration instead (6.1).

**AllSigned.** `-Mode Discover` is not supported where the execution policy is *AllSigned*, even with the owner certificate in the Trusted Publishers store and the files unblocked: the Exchange Management Shell itself loads scripts and format files that the policy then refuses, so the discovery ends with exit code 1. When the error comes from the Exchange Management Shell, the message says so and does not blame the package; it names *RemoteSigned*, the Windows Server default, as a policy under which the Exchange Management Shell runs. The collection, the report and the portal do not start Windows PowerShell (only `-Mode Discover` does): they run in the bundled PowerShell on the signed scripts of the package.

**A task on files that were not unblocked.** A scheduled task has no console to answer the question of Windows PowerShell about a publisher that is not trusted, and Windows may stop a launcher that carries a download mark before it prints anything. Run `Unblock-File` on the extracted folder (box at the top of this guide) **before** you create the task. A launcher that is started with arguments passes `-NonInteractive` to the integrity check, so that a prompt fails with an exit code instead of waiting; when it finds the download mark on the entry script, it prints the `Unblock-File` command with the folder.

**What the tool needs on a hardened server** (Constrained Language Mode, App Control for Business, AppLocker), on the collector and on every Edge copy. These are the items the tool needs, taken from how it works: it has not been tested under an App Control or AppLocker policy, so test such a policy before production. The policy must allow the publisher certificate, and the root certificate of the signature must be trusted on the server, or the scripts may be refused or run in Constrained Language mode. Microsoft documents that application control rules apply whatever the execution policy: the *Bypass* start of `-Mode Discover` described above is not expected to help there.


| Item | Why |
|---|---|
| The bundled `powershell\pwsh.exe` and its runtime, signed by Microsoft | Every launcher starts it. |
| The owner certificate (thumbprint in 5.3): the ten signed scripts of the package and the signed engine library `engine\ExchangeLogReport.Engine.dll` | They are the code that runs. Allow the publisher, or the folder, in the policy. The engine library is read by the module and loaded from memory, from the bytes that the signed manifest lists (5.1), not from its path: a policy that judges the files that Windows loads from disk is expected not to see it, as it did not see the engine that was compiled in memory before. This has not been tested under such a policy. |
| `lib\sqlite\runtimes\win-x64\e_sqlite3.dll` (`win-arm64` on ARM) and the SQLite assemblies `SQLitePCLRaw.core.dll`, `SQLitePCLRaw.provider.e_sqlite3.dll` and `SQLitePCLRaw.batteries_v2.dll` | The SQLite libraries that the engine uses, loaded from disk by their path. They carry no Authenticode signature (only `Microsoft.Data.Sqlite.dll` carries Microsoft's), so a policy that requires signed libraries must allow them by their SHA256 (the signed manifest lists them) or by the folder. |
| Startup hooks | The bundled PowerShell does not run .NET startup hooks: `powershell\pwsh.runtimeconfig.json` turns the feature off (`System.StartupHookProvider.IsSupported`), so `DOTNET_STARTUP_HOOKS` is ignored by the tool's own processes. **Side effect:** a monitoring or application performance agent that a customer injects into every .NET process through `DOTNET_STARTUP_HOOKS` does not instrument this tool; an agent that attaches by another route is not affected. |
| `sqlite-tools\sqlite3.exe` | The read-only measure of `Database-Storage.cmd`. |
| PowerShell in Full Language mode | The module calls .NET methods and loads the engine library from memory (5.1); a source tree compiles the engine in memory. A policy that forces the Constrained Language mode on these scripts, or a signer root that is not trusted, may stop it. |
| Windows PowerShell 5.1 (`powershell.exe`) | `-Mode Discover` only. |
| `relog.exe` of the Windows system folder | Only with `Sources.PerformanceLog` (9.8), which is off by default. A component of Windows, not owner-signed and not in the manifest: allow it as a Windows binary. When a policy blocks it, the tool gives one warning and the other sources go on. |

### 5.5 Remove the tool

The tool installs no service and changes no firewall rule or URL reservation, so removing it is a matter of deleting what you created. Read the paths in the configuration file **before** you delete the package folder: the data may have been moved.

```steps
Tasks | Delete the scheduled tasks by name and stop the portal if it runs: `Get-ScheduledTask -TaskName 'Exchange Log Report*' | Unregister-ScheduledTask -Confirm:$false`.
Package folder | Delete the package folder, `C:\Program Files\ExchangeLogReport` in this guide, and every other copy of the tool (an Edge Transport server has its own).
Data, reports and logs | Delete the folders that hold them where you put them: `Storage.DatabasePath` (the database and its `-wal` and `-shm` files), `Report.OutputPath`, `Logging.Path` and `Report.ScratchFolder` when it is set. By default they are `data`, `reports` and `logs` in the package folder.
Credential and paths files | Delete the mail credential file (`Mail.CredentialFile`) and the paths file of `-Mode Discover` (`config\ExchangeLogReport.paths.psd1`), and the identity file (`Collection.IdentityMapFile`) if you wrote one. They hold a protected password and the log folders of your servers.
Integrity key | Delete the signing key of the integrity ledger and its public key, `config\ExchangeLogReport.seal.key` and `config\ExchangeLogReport.seal.pub` (5.6). The key file is protected by DPAPI and useless without the computer, but it is a key: do not leave it in a backup that outlives the database. The saved permissions (`logs\permissions-before-*.txt`), the marks `.exl-folder` and `.exl-protection.json` and the `tmp` folder go with the folders that hold them.
Owner certificate | If you added the owner certificate to the Trusted Publishers store (5.4), remove it, unless other software of the same publisher needs it: `Remove-Item Cert:\LocalMachine\TrustedPublisher\0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6`.
Event log source | If `Logging.EventLog` was on, remove the source `ExchangeLogReport` (Windows PowerShell 5.1, as administrator): `Remove-EventLog -Source ExchangeLogReport`, or `[Diagnostics.EventLog]::DeleteEventSource('ExchangeLogReport')`. The entries already written stay in the Application log until it is cleared.
Accounts | Remove the collector group and what it was given (4.1): its membership of the local Administrators group of every Exchange server, the *View-Only Organization Management* role group, the *Log on as a batch job* right, and the service account itself when only this tool used it.
```

What stays outside the reach of the tool, and is yours to find and delete (10.1): the CSV exports in the download folder of the browser, the copies of the database made with `Database-Storage.cmd`, the e-mails that carried a report, and the backups of all of these.

**Deleted does not mean wiped.** Deleting a file removes its name from the disk; the content can be recovered until the space is reused. For a database or reports that held personal data, use the secure erase of your organisation, or keep these folders on an encrypted volume and destroy its key (Annex D).

### 5.6 Protecting the database

The database holds accounts, addresses, subjects and SMTP transcripts. This section says who can copy it, who can change it, what the tool does about it, and what no layer can promise.

| Who | Copy the database | Change the database |
|---|---|---|
| A local user who is not an administrator, or any account over a share | **Prevented**: the permissions of `data` and `logs` are set back by the tool (5.2). | **Prevented**. |
| The collector account when it is not an administrator (option B of 4.1) | Not prevented: it must read and write. | Not prevented, but **detected in part**: the signed ledger (below). |
| A backup operator, a file-level backup, a stolen data volume, a copy that left the site | Not prevented by the tool: the backup privilege ignores permissions. Encrypt the volume and the backups (BitLocker, below). | Putting back an older file is **detected** (the ledger, and event 5000 when the Application log is forwarded). |
| A local administrator, SYSTEM, whoever holds a full-image backup | **Not prevented, and no design can prevent it**: they can take ownership, read the key, run the tool or patch the file. Traces exist only if the Windows logs are forwarded off the server. | **Not prevented.** Same limit. |

**What the tool does by default**, in its own words:

- **Permissions.** `data` and `logs` belong to the administrators and SYSTEM (and the collector when it is neither); a difference is announced, then set back after a notice (5.2). `reports` is checked and warned about only, because a report is made to be opened: with administrators-only `reports`, a browser that is not elevated could not open it, and the answer is a report viewer through the portal (planned), after which `reports` can follow the same rule. Until then write an interactive report with `-OutputPath` to a folder of your own profile; the scheduled reports stay in `reports`. `Security.ProtectReports = $true` applies the rule to `reports` now.
- **The portal browser.** The portal is started from an elevated console, because it must read `data`. The browser is **not**: an elevated portal asks the desktop shell of the session to open the address (`Security.PortalBrowser = 'Unelevated'`), so that the browser runs at medium integrity as the logged-on user, with the token of the portal only on the loopback port. Four sessions: an administrator with UAC whose desktop is the same account (the normal case: the shell opens the browser); a console elevated with *another* account than the desktop (no browser is opened, the portal says why: the token would go to the other account's browser); no shell (Server Core, a scheduled task, a remote PowerShell session: no browser, as `-NoBrowser`); a desktop that is itself elevated (the built-in Administrator, or UAC administrator approval disabled, common on servers): the browser is elevated whatever this tool does, with a note. Use a named administrator account with UAC for the portal. `'AsIs'` keeps the behaviour of 3.1.
- **Temporary files.** The temporary files SQLite writes when a large query spills to disk hold rows: they go to a `tmp` folder inside `data` (`Storage.TempFolder` chooses another), not to the temporary folder of the account. The work file of a report that a killed process left (`.report-<32 hexadecimal digits>.tmp`, in the report folder, `Report.ScratchFolder`, `data` or its `tmp`) is removed at the next collection or report when it is more than two hours old and nothing holds it open; no other file is ever removed.
- **Reports that outlive the database.** With `Report.RetentionDays = 0` the reports are kept for ever, while the database keeps `Storage.RetentionDays`. When reports older than the database remain, the start prints one note with their number and the oldest date. Nothing is deleted. The reports hold the same personal data in clear.

**The integrity ledger** (`Security.IntegrityLedger`, on by default, notes only: it never blocks a run or changes an exit code). Every run that wrote (a collection, or a report that collected) ends with **one signed seal** in the database. A seal holds the facts of the run, the cheap invariants of the tables, the hash of the previous seal and the hash of the set of ranges, and a **digest of the mail-flow rows the run added**: for `message_event` and `smtp_transaction`, a SHA-256 over their source columns in blocks of at most 25,000 rows (the columns the tool rewrites afterwards, authentication, client and transcript, are left out). Only the rows a run adds are read, at the end of that run: nothing old is read again, and a report pays a few milliseconds. The signature is ECDSA P-384 with the in-box .NET; there is no shared secret, so whoever reads can verify and whoever writes can sign.

- **The key.** `config\ExchangeLogReport.seal.key` holds the private key protected by DPAPI (`Security.IntegrityKeyScope`: `Computer` by default, so that the scheduled task and an administrator's report both sign; `User` for one account only). It is created with its final permissions in one step (SYSTEM, the administrators, the account that creates it), and `config\ExchangeLogReport.seal.pub` holds the public key and is the copy a verification compares with; the fingerprint is printed at creation and written to event 5001. A key file that this account cannot read (written by another account in scope `User`, or on another computer) is one warning and an unsealed run, never an overwrite. A key file that is **missing** is created again, and the next seal says that the chain restarted (*the signing key changed*): the seals before it still verify, since the public keys stay in the database.
- **The anchor.** Event 5000 at each seal (its number and the first 16 digits of its hash, no personal data) is the one thing an administrator of the server cannot rewrite once the Application log is forwarded: without it, the ledger still catches everyone who does not hold the signing key. It is written whatever `Logging.EventLog` says, like event 3004; the other events follow the setting.
- **What it says.** `-Mode Status` prints *Integrity: sealed through run N, chain valid*, or one of: *no seal yet* (the first collection of this version starts the chain: the rows the database already held are **adopted, not vouched for**); *the database changed outside the tool since run N* (the last seal, the set of ranges, the schema, the highest ids or the last sealed row no longer match); *the last seal written by this tool (event 5000: seal N) is newer than the database (seal M): an older file was restored*; *this run could not be sealed* (the next run seals again and says that one run was missed); *the chain restarted at run N (the key changed)*. A report prints it only when something is wrong. A run that did not finish is not compared (the note says so).
- **The full verification** reads every seal and every sealed row again, read-only, at a lower priority, and stops at Ctrl+C: `.\Run-Collector.cmd -Mode Status -VerifyIntegrity`, or `Database-Storage.cmd --verify-integrity --database "<file>"` for a copy (the public key of the configuration is passed automatically, or with `--public-key`). Exit code 0 when everything verifies, 2 otherwise, with one sentence per finding (*rows of message_event sealed by seal N were changed or removed (ids a to b)*). It takes minutes on a large database: about 40,000 rows per second in the measurement of this version (a laptop that was also running other work), so the 16.3 million rows of the reference volume of 12.1 take about 7 minutes and a 60-day mail-heavy database about 30: a task for a quiet hour, not for a collection. Sealing a run costs the same per row: 16,000 new rows took 0.6 s of processor time, an hourly run of 48,500 new rows takes about 2 s, and a run that added nothing 60 ms.
- **What it detects:** an older file put back, a swapped database, a truncated table, a changed schema, an edited seal or range, a replaced public key, and, with the full verification, any change or removal of a sealed mail-flow row made without the signing key. **What it does not:** a change made by someone who holds the signing key and signs again (their security identifier is in the seal, and the anchor breaks if they rewind); a change of the client-access aggregates that leaves their invariants intact (these tables are rewritten by the tool all the time and carry counters, not digests); the rows present when the ledger started; rows inserted and removed inside one run. The ledger is **detection, not prevention**.
- **Copies.** `Database-Storage.cmd --storage-copy` (with `--migrate`, `--repack` and `--vacuum`) carries the ledger as content: the row numbers and the digests do not change when the file is compacted, repacked or migrated, so the copy verifies like the source. A copy of a database that had no ledger starts it at its first collection.
- **After an update.** The two tables of the ledger are part of schema 14: a database written by this version cannot be opened by 3.1 or older, as for every schema change.

**Encryption at rest is not part of the tool.** A cipher library inside the tool would be a new native component and a new format, with a key to lose. The database is derived data and can be rebuilt from the logs that are still on the Exchange servers (`Collection.BackfillDays`), but a lost key still loses history. What protects the media, the backups and a copy that leaves the site is **BitLocker** on the volume of `data` (and on the volume of the backups) — it also covers what a database cipher would not: the temporary files, the reports, the logs and the page file. EFS on `data` is not recommended: the SYSTEM task and the administrator's report are two identities, SQLite recreates its `-wal` and `-shm` files under whichever runs, and a copy made by an authorised account to another volume is decrypted on the way.

**What this leaves open.** The reports (HTML, CSV, `_data`) hold the same personal data in clear and are made to be opened and sent: `Report.RetentionDays`, `Mail.AllowedRecipientDomains`, `Mail.MinimumTls` and `Attach = 'None'` are the levers; read a report before it leaves your organisation. The CSV exports of the portal land in the download folder of the browser, and the copies made by `Database-Storage.cmd` wherever you write them (10.1).

| Setting | Default | Meaning |
|---|---|---|
| `Security.DataFolderProtection` | `'Enforce'` | `'Enforce'`: announce, then set back after the notice; `'Warn'`: announce at every run, never change; `'Off'`. |
| `Security.DataFolderNoticeDays` | `7` | Days between the first notice and the correction, 0 to 90. |
| `Security.DataFolderAccounts` | `@()` | Accounts or security identifiers that keep their access, any letter case. A name Windows does not know is a warning. |
| `Security.ProtectReports` | `$false` | `$true`: `reports` follows the rule of `data`. |
| `Security.PortalBrowser` | `'Unelevated'` | `'Unelevated'` or `'AsIs'` (the browser gets the rights of the portal, as in 3.1). |
| `Security.IntegrityLedger` | `$true` | One signed seal per run that wrote; notes only. |
| `Security.IntegrityKeyScope` | `'Computer'` | DPAPI scope of the signing key: `'Computer'` or `'User'`. |
| `Storage.TempFolder` | `''` | Folder of the SQLite temporary files; empty: `tmp` inside the folder of the database. |

<!-- icon: settings -->
## 6. Configuration

The configuration file is checked at every start; all invalid values are listed at once.

### 6.1 Servers and log folders

```powershell
Servers = @(
    @{ Name = 'EXCH01' }
    @{ Name = 'EXCH02' }
    @{ Name = 'EXCH03' }
)
```

Each name is checked at every start. An IP address, a UNC name (`\\EXCH01`), a name with a path or a port, or a name that is not a host name gets a **warning** that names the entry, and so does a name that the last `-Mode Discover` did not find (compared by its first label, in any case: `exch01.contoso.com` matches `EXCH01`). Nothing is refused: the logs are read from `\\<name>\C$` and the tool connects to that name, so check a name that is flagged.

The names are enough: where each server really writes its logs is found by **`-Mode Discover`**. Exchange can be installed on another drive, and every log folder can be moved (`Set-TransportService -MessageTrackingLogPath`, `Set-FrontEndTransportService -ReceiveProtocolLogPath`, IIS log folder of a site...): the default folders are then wrong, and the old folder still exists with old files, so nothing looks broken.

```powershell
.\Invoke-ExchangeLogReport.ps1 -Mode Discover                     # Exchange Management Shell of this server, or remote PowerShell
.\Invoke-ExchangeLogReport.ps1 -Mode Discover -ConnectTo EXCH01   # remote PowerShell on this server
```

| What | Read from |
|---|---|
| HttpProxy, MAPI HTTP back end | Physical application paths from IIS, then each application's `web.config`; the installation folder (`Get-ExchangeServer` › `DataPath`) supplies the defaults |
| SMTP protocol logs, per role and direction | `*ProtocolLogPath` of `Get-FrontEndTransportService`, `Get-TransportService`, `Get-MailboxTransportService` |
| Message tracking | `Get-TransportService` › `MessageTrackingLogPath`, `MessageTrackingLogEnabled` |
| POP3, IMAP4 | `Get-PopSettings` / `Get-ImapSettings` › `LogFileLocation`, `ProtocolLogEnabled` |
| IIS | `applicationHost.config` of each server (`\\<server>\ADMIN$`): log folder, format and target of *Default Web Site*, *Exchange Back End* and **every other site hosting Exchange virtual directories** (a second OWA/ECP site, for example) |
| Edge Transport server (run on the Edge) | `Get-TransportService` of the Edge › `ReceiveProtocolLogPath`, `SendProtocolLogPath`, `MessageTrackingLogPath`; no IIS (4.2) |
| Logging off | Receive and send connectors with `ProtocolLoggingLevel None`, intra-organization, delivery and submission connectors |
| Transport rules | `Get-TransportRule` › `Guid`, `Name`, `State`, `Mode`, `Priority` (a rule's identifier is what the tracking log holds, never its name) |
| Send connectors | `Get-SendConnector` › `Guid`, `Name`, `Enabled`, `DNSRoutingEnabled`, `SmartHosts`, `AddressSpaces`, `SourceTransportServers` |
| Edge Transport servers of the organization | `Get-ExchangeServer` (`IsEdgeServer`) and `Get-EdgeSubscription`: name, FQDN, addresses, site |

The Exchange cmdlets run in **Windows PowerShell 5.1**: the tool starts `powershell.exe` for them (Exchange Management Shell on an Exchange server, Exchange remote PowerShell with Kerberos elsewhere), and does the rest in PowerShell 7. Every folder found is then checked from the collector with the account running the mode; a folder on another drive is read through the administrative share of that drive (`D:\Logs` › `\\EXCH01\D$\Logs`), and a folder of the collector itself with its local path. The result goes to `config\ExchangeLogReport.paths.psd1` (do not edit it). Run the mode again **after a CU, a new server or a change of the log folders**.

**Directory snapshots.** Besides the paths file, a run of `-Mode Discover` writes the transport rules, Send connectors and Edge Transport servers it read as a dated file, `config\discovery\ExchangeLogReport.directory.<yyyyMMddTHHmmssZ>.json` (the 12 newest are kept). Discover never opens the database: the **next collection** imports the files newer than the last one imported (`DiscoverDirectory.Import`, idempotent; a file that is not valid JSON, not of format 1, larger than 16 MB or dated in the future is left alone with a warning and never stops the collection). Each snapshot is one row of `discover_snapshot`; each object is one row of `discover_object` keyed by its kind and its GUID (an Edge Transport server has no identifier: its upper-case name is the key). The rules of the history:

- A **renamed** object keeps its row and its previous names, so a rule or a connector is found under any name it had.
- An object that a later snapshot does not list keeps its row and its **last known name, with the date of the last snapshot that listed it** (shown as "as of *date*"). It is not *current*.
- A kind that is **absent** from a snapshot could not be read (the account may not run that cmdlet: a warning by error identifier at Discover): the objects of the earlier snapshots are kept as they were. A kind that is an empty list was read and is empty.
- `DirectoryLookup` answers the engine: a rule by identifier, a Send connector by name or GUID, an Edge Transport server by name, FQDN or address. "Sent to Edge" and a hand-off proved to leave the organization are never decided from an object that is not current without the detail line saying so. A database without a snapshot behaves as in 3.1: nothing is named.

`-Mode Status` and the report header warn when the last Discover is older than `Collection.DiscoverMaxAgeDays`, when the logs of the last seven days name Send connectors or rule identifiers that no snapshot knows (the Send connectors of Exchange itself are left out), when a kind could not be read, and when no snapshot exists yet. Each warning says to run `-Mode Discover` again. None of them changes an exit code.

A custom IIS site is recognised from its virtual directories alone (an application that points to the Exchange front end `FrontEnd\HttpProxy` or back end `ClientAccess`): Exchange is not queried for it. Its logs are read with the IIS front end (OWA, ECP...) or, for a back-end site with ActiveSync, with the ActiveSync back end.

**Application logs are separate from IIS W3C logs.** A protocol logger can be moved in `web.config` without changing the IIS log folder. The tool reads these settings at discovery and every collection:

| Source | Application and setting |
|---|---|
| MAPI HTTP back end | `/mapi/emsmdb` and `/mapi/nspi`, normally `ClientAccess\mapi\emsmdb\web.config` and `ClientAccess\mapi\nspi\web.config`: `RequestDetailsLogger.MapiHttpMailboxLogFolder` |
| HttpProxy | Front-end applications, normally under `FrontEnd\HttpProxy`: `RequestDetailsLogger.HttpProxyProtocolLogFolder` |

The files are located from `applicationHost.config`, not from a hard-coded installation on `C:`. Inherited application settings, scoped locations, `clear` / `remove`, `configSource` and external `file` settings are read as XML, without loading the Exchange applications. `%ExchangeInstallPath%`, `%SystemDrive%`, `%SystemRoot%` and `%windir%` are resolved for the server; an unknown variable or a relative log folder is reported rather than guessed.

Different application folders are recorded as `ApplicationLogSources` in the paths file. MAPI mailbox and address-book HTTP logs can use separate folders; shared folders and overlapping HttpProxy folders are read once. A changed or removed override is followed at the next collection and reported until `-Mode Discover` records it. An unreadable, invalid or encrypted setting produces a warning and retains a previously known path, not a success with silently empty data.

Forced `MapiHttpPath`, `HttpProxyPath` or `LoggingPath` take precedence over these application settings. `ExchangePath` specifies the installation location; it does not prevent a customized protocol log folder from being detected. This lookup runs only for enabled sources, during discovery or collection: a report with `-NoCollect` does not open any Exchange configuration file.

**Other log formats are not substituted.** MAPI `LogPath` / `LogFilePath`, `SyncLogDirectory` and `RequestDetailsLogger.EWSProtocolLogFolder` refer to other application logs; these files are not input to the MAPI HTTP or HttpProxy parsers. In particular, native EWS back-end logging is not collected by this tool. The [Microsoft EWS logging procedure](https://learn.microsoft.com/en-us/archive/blogs/karywa/exchange-server-20132016-ews-logging-configuration) explains the customization mechanism, but its EWS key is not the MAPI key.

What every collection checks, without Exchange cmdlets:

```cards
server | IIS sites | `applicationHost.config` of each mailbox server is read again: a moved IIS log folder, a new or removed custom Exchange site are **followed at once** and reported until `-Mode Discover` records them. Not on an Edge Transport server (no IIS).
file | Application log folders | The enabled HttpProxy and MAPI HTTP applications' `web.config` settings are checked too. Customized folders are followed; unreadable settings retain known paths with a warning.
folder | Missing folder | HttpProxy, IIS and message tracking folders must exist (row *not found*). SMTP, MAPI, POP/IMAP and custom sites may have no folder until their logging is on and used (row *no folder*).
clock | Stale source | HttpProxy and the IIS front and back end are written all the time (health probes). Newest file older than `StaleSourceHours`: logging stopped, or the logs were moved and the old folder is read.
```

A path set in the `Servers` block wins over the paths file (the setting is kept and the difference is reported). Keys: `HttpProxyPath`, `MapiHttpPath`, `ImapLogPath`, `PopLogPath`, `IisFrontEndPath`, `IisBackEndPath` (the `W3SVCn` folder), `FrontEndReceivePath`, `FrontEndSendPath`, `HubReceivePath`, `HubSendPath`, `MailboxReceivePath`, `MailboxSendPath`, `EdgeReceivePath`, `EdgeSendPath`, `MessageTrackingPath`, or a root: `ExchangePath`, `IisLogPath`, `LoggingPath`, `TransportLogPath`. Without paths file, the default installation folders on `C:` are used and the console says so. `Role = 'Edge'` (or `'Mailbox'`) forces the role of a server instead of detecting it (4.2):

```powershell
Servers = @(
    @{ Name = 'EDGE01'; Role = 'Edge' }   # SMTP protocol logs and message tracking (and the performance log when it is on)
)
```

> [!TIP]
> The paths file records the collector that wrote it. Copied to another collector, the tool asks to run `-Mode Discover` there: the administrative shares and local paths differ.

#### What a server is read for: `Functions`

A mailbox server does two jobs that the tool reads separately. **Client access** is what users and devices do: the web logs (`HttpProxy`, the IIS logs, the MAPI and ActiveSync back ends, IMAP and POP). **Transport** is mail flow: SMTP receive and send, message tracking, the queue log and the connectivity log. By default the tool reads both on every mailbox server. Some servers do only one of the two (a server that only relays mail, a server that only serves clients): tell the tool, and it reads only the logs of that job. It then stops warning every hour about the folders of the other job (a missing folder of client access is a warning in every collection, and a stale warning, exit code 2, after `Collection.StaleSourceHours`).

```powershell
Servers = @(
    @{ Name = 'EXCH01' }                                    # both jobs: write nothing
    @{ Name = 'EXCH03'; Functions = @('Transport') }        # mail flow only
    @{ Name = 'EXCH04'; Functions = @('ClientAccess') }     # client access only
)
```

| Declared | Read | Not read, and never a warning |
|---|---|---|
| nothing, or `@('ClientAccess', 'Transport')` | everything that is switched on in `Sources` | nothing |
| `@('Transport')` | `SmtpReceive`, `SmtpSend` (and `TransportRoles`), `MessageTracking`, `QueueLog`, `ConnectivityLog`, the size of `mail.que` | `HttpProxy`, `IisFrontEnd`, `MapiBackEnd`, `EasBackEnd`, `EwsBackEnd`, `PopImap` |
| `@('ClientAccess')` | `HttpProxy`, `IisFrontEnd`, `MapiBackEnd`, `EasBackEnd`, `EwsBackEnd`, `PopImap` | the transport sources above |

The sources of both jobs (`DatabaseSize`, `PerformanceCounters`, `PerformanceLog`) are read on every server, whatever it does. The letter case of the words does not matter, and an Edge Transport server (`Role = 'Edge'`, found by `-Mode Discover` or detected) does transport only: `Functions` cannot widen it, and `ClientAccess` on a server that the configuration says is an Edge is refused.

- **What you write wins.** The tool never reads a server for a job you did not give it, whatever its logs show. When a server is declared for one job and the logs of the other were written in the last 24 hours, `-Mode Status` says so once a day, for example `EXCH03 is set to Transport only but its HttpProxy log was written on 2026-12-03 09:14: its client access is not read. Change Functions if clients use it.` It is a note: it never changes the exit code. The collection looks at the directory entries of the folders it did not read (names and dates, nothing is opened), at most once a day for each server.
- **A server to decommission is read for both jobs.** A server listed in `Report.DecommissionServers` is always read for client access and for transport, whatever `Functions` says, because "ready to remove" is a statement about both. The tool says so at the start.
- **What the reports show.** The tool records in the database what each server is read for, one row each time it changes (`server_profile`). The reports and the portal read it there, never in the configuration. A server that is not read for a job shows *not collected on this server (declared transport only)* where it would otherwise show an empty result, so an absent result is never taken for a quiet server.
- **Declared both, folders missing or stale.** Nothing changes (warning, exit code 2). The collection adds one line: if the server does not serve clients, declare `@('Transport')`.
- **Rollback.** A 3.2 package refuses `Functions` and the `Sources` of a server (`is not a known setting`). Write them only for a server that needs them; the setup console writes them only when they differ from the default.

#### Sources for one server

A `Servers` block can have its own `Sources` block, with the names and the values of the `Sources` section (6.2), for that server only. A key that is not there takes the global value:

```powershell
Servers = @(
    @{ Name = 'EXCH01' }
    @{ Name = 'EXCH02'; Sources = @{ PopImap = $true } }       # the IMAP and POP logs of this server only
    @{ Name = 'EXCH03'; Functions = @('Transport'); Sources = @{ QueueLog = $false } }
)
```

What is read on a server is decided in this order: the switch of `Sources`; then the job of the server (a source of a job the server is not read for is never read there); then the `Sources` of the server. A key that does not apply to what the server does (`PopImap` for a transport-only server) is a warning, `is ignored`. A key that is not a source is an error, as in the global block. `-Mode Status` lists the sources a server sets for itself and shows a source that the job leaves out as *not applicable (Transport only)* and one that the server switches off as *off for this server*: neither is ever stale.

### 6.2 Sources

A switch of this section applies to every server that does the job of the log (client access or transport, see `Functions` in 6.1); a server can set its own value in a `Sources` block of its `Servers` line.

| Key | Default | Meaning |
|---|---|---|
| `HttpProxy` | `$true` | Client access (all protocols). |
| `IisFrontEnd`, `IisSite` | `$true`, `W3SVC1` | Default Web Site, and the custom sites hosting front-end Exchange virtual directories (OWA, ECP...). `IisSite` is used only until `-Mode Discover` has run. |
| `SmtpReceive`, `SmtpSend` | `$true` | SMTP protocol logs of the `TransportRoles` listed (`FrontEnd`, `Hub`, `Mailbox`); on an Edge Transport server, its `Edge` folder whatever this list. A missing folder is not an error (protocol logging not enabled for that role). |
| `MessageTracking` | `$true` | All `MSGTRK*.log` files (hub, delivery, submission, moderation). |
| `MapiBackEnd` | `$true` | `Logging\MapiHttp\Mailbox`, or folders customized in the MAPI applications' `web.config`: Outlook version and mode, MAPI status codes. |
| `EasBackEnd`, `IisBackEndSite` | `$true`, `W3SVC2` | ActiveSync lines of the Exchange Back End site (the other lines are counted as noise without being parsed). `IisBackEndSite` is used only until `-Mode Discover` has run. |
| `PopImap` | `$false` | POP3 and IMAP4 protocol logs (front end and back end). Often unused: enable it together with the protocol logging. |
| `QueueLog` | `$true` | The queue log, `TransportRoles\Logs\Hub\QueueViewer\TRANSPORTQUEUE*.LOG`: the queue length over time. Optional: a missing folder is a warning in the log file, never a failure. |
| `ConnectivityLog` | `$true` | The connectivity log, `TransportRoles\Logs\Hub\Connectivity\CONNECTLOG*.LOG` (on an Edge Transport server, `TransportRoles\Logs\Edge\Connectivity`). Optional, like the queue log. |
| `PerformanceLog` | `$false` | The daily performance logs of Exchange, `Logging\Diagnostics\DailyPerformanceLogs\*.blg`: measured queue lengths and back-pressure time (on an Edge Transport server, performance counters also feed measured queue history and take precedence over `.blg`). **Off by default and costly: read 9.8 ("Performance logs") before you turn it on.** |
| `EwsBackEnd` | `Auto` | `Auto` or `Never`. `Auto` reads `Logging\Ews` only while an account that EWS requests name by security identifier cannot be resolved, within `Collection.EwsEvidenceMBPerRun`. `Never` does not read it. Optional folder. |
| `QueueDatabaseSize` | `$true` | The size of the transport queue database, `mail.que`, and the free space of its volume, at each collection (one row for each server and hour). Read for a server that does transport. Shown in the card of each server of Queues over time. Its folder is the one that `-Mode Discover` records from `EdgeTransport.exe.config`: run Discover again after you move it. See *Sizes* below. |
| `DatabaseSize` | `$true` | The size of each mailbox database file, once a day, with the free space of its volume and of the volume of its logs. Read on every server, whatever it does. Shown in Health, Databases. The databases are the ones that `-Mode Discover` records (`Get-MailboxDatabase`): run Discover again after you add one. See *Sizes* below. |
| `PerformanceCounters` | `$false` | Server health by the hour. The counter files that a collector set writes on each Exchange server (`ADMIN$\Logs\ExchangeLogReport\<run>\counters.csv`) are read as text through the administrative share, after the logs: nothing is started on the server and no remote call is made. A missing folder is one warning, never a failure. With the source off no folder is listed and no file is read. Create the collector set on each server first: `-Mode Status -CounterSetCommands` prints what to paste there (see below). **What it adds to the database (an estimate):** with the source on, a Mailbox server with four databases adds about 3 to 6 KB an hour, about 0.1 MB a day: about 46 hourly rows (one for each counter: the instances of a protocol, a process, a disk, a channel or a domain controller are folded into the row of the server), 16 rows of database detail (each database adds four rows an hour, for the latency of the store, of the database reads and of the log writes, and for the copy queue) and a few series of minutes (an Edge Transport server adds far fewer), written in whole pages of the database. The hourly rows are kept for `Storage.RetentionDays` and then become one row a day, so a server settles at about 7 MB with the defaults. Switch the source off to stop the growth; what is stored stays until its retention removes it. |
| `PerformanceCounterDatabases` | `$true` | With `PerformanceCounters` on: the counters of each mailbox database (store, database and copy counters), kept as one summary of the databases for every hour and, for each hour, the databases that are over a threshold or among the worst. `$false` does not read them. |

The folders of the four new sources are found like the others: a key of the `Servers` block wins (`QueueLogPath`, `ConnectivityLogPath`, `EwsLogPath`, `PerformanceLogPath`), then the file written by `-Mode Discover` (same four keys), then the folder derived from `TransportLogPath` (queue and connectivity logs) or `LoggingPath` (EWS and performance logs), then the default installation folder. A source whose folder does not exist is listed in the log file as a warning on each collection and does not change the exit code.

#### Sizes: `mail.que` and the mailbox databases

Two readings need no counter and no collector set: they work on any server whose administrative share the collector can read, and they are on by default (`Sources.QueueDatabaseSize`, `Sources.DatabaseSize`; a server can set them for itself, 6.1).

- **What is read.** For each server, once per collection: the size of `mail.que` and the free space of its volume; and, at most once a day, the size of each mailbox database file (`.edb`) with the free space of the volume of that file and of the volume of its logs (the log folder itself is not listed, only the volume). The size is the one of the **directory entry** of the file: the file is never opened. The free space is that of the volume of the folder; behind a mount point it is the volume mounted there. A mount point or a junction is resolved by the server itself; any other link is refused.
- **Where.** Through the administrative share of the drive (`C$`, `D$`...), built from the configured name of the server and the drive letter of a local absolute path; a host name is never taken from a value read. The paths come from `-Mode Discover`.
- **What is stored.** Numbers, the configured server name and the name of the file or of the database: one row for each server and hour for `mail.que`, one row for each server, database and day for a database. No path is stored. Each volume is given the short key that the server gives it (its serial number), so that the databases that share a volume are known as such; the key means nothing on another server. The hourly rows of `mail.que` and the daily rows of the databases are kept for `Storage.QueueRetentionDays` (400 days).
- **A server that gives nothing** (share not reachable, a path that Discover did not record) is one message of the collection log and never stops the collection.

**What Health, Databases says, and its limits.** For each database: the size of its file at the last reading, its growth for a week, the free space of its volume and of the volume of its logs, an estimate of the time left before its volume is full, and a state **Low free space** when the free space of the volume is under `Report.DatabaseLowFreeSpacePercent` of the volume (6.4).

- **Growth** is the slope of the least-squares line through the daily sizes of the last 28 days that end at the last reading. It needs at least 7 daily readings; with fewer, no growth is given.
- **The time left** is the free space of the volume divided by the growth of the volume for a day. The growth of the volume is the sum of the growths of the databases of the same server that were read on the same volume (the same volume key). The other files of the volume, and the databases that have too few readings, are not counted: **it is an estimate, and the page says so**. Above 365 days it reads *more than a year*.
- **It is not given** when the last reading is more than 3 days before the end of the period, when the volume does not grow, or when the free space of the volume was not read. A volume that holds other data than the databases fills sooner than the estimate says.
- **Without counters,** a server still has its size, growth and free space; only its latency columns are empty.

#### Performance counters: the collector set on each server

The performance counters are the numbers that Windows and Exchange keep about themselves: the length of the queues, the processor, the disks, the latency of the databases. Windows can write them to a file at regular intervals with a **data collector set**, the engine of Performance Monitor (`perfmon`). Nothing is installed for that: the part of Windows that does it is already on every server. The tool does not collect the counters itself and does not call the server: it reads the files that the collector set writes, through the administrative share, as it reads the logs.

**The tool creates nothing on a server.** It prints the text that you paste once on each Exchange server; that is the only change made there, and you make it, with an account of your own that is an administrator of that server.

```powershell
.\Run-Collector.cmd -Mode Status -CounterSetCommands
```

The command reads the configuration and prints the servers with their role (`Mailbox`, or `Edge` when the `Servers` block or `-Mode Discover` says so; a server with no role is a Mailbox server), then the blocks, then the next steps. It contacts no server, opens no database and changes nothing. Open **Windows PowerShell as administrator on the Exchange server itself** (not through a remote session) and paste one block at a time.

| Block | What it does |
|---|---|
| **Create** (one per role) | Makes a new folder under `%SystemRoot%\Logs`, where only SYSTEM, the administrators and TrustedInstaller can write (your temporary folder is not used: a program that runs as you, without elevation, can write there), checks the permissions of the folder it made, writes the definition in it (a file that did not exist), hands it to `logman.exe` of the Windows folder, then asks Windows for the set it registered and compares it with what was written (the name, the folder of the runs, the number of counters, no task and no program), and removes the folder. It prints `Created`, `Exists, left unchanged` or `Error 0x…` with the code, then one `Registered:` line that says whether the set is the one that was written. It refuses, and imports nothing, when `%SystemRoot%\Logs` or the folder it made is a link, or when the folder it made could be changed by another account. A set of that name that exists is **never changed**: delete it first (Remove) if you want another definition. The block does not start the set: the first run begins at the next full hour of the server. |
| **Check** | Says whether the set exists, the state of its task (last result, next start), and what the folder of the runs holds: how many run folders, how many megabytes, the newest run and the permissions of the folder. It changes nothing. |
| **Remove, step 1** | Stops and deletes the set. The files already written stay where they are. |
| **Remove, step 2** | Deletes the folder of the runs. It runs only when the set is gone, and it does nothing if the folder holds anything but run folders or is a link. A second step on purpose: the files are your history. |

**What is created.** One set per server, named `ExchangeLogReport-Counters`, that runs as the local system account of the server (no account or password is stored anywhere). Windows keeps a set as a hidden scheduled task, `\Microsoft\Windows\PLA\ExchangeLogReport-Counters`, **owned by Windows**: the tool still registers only its one collection task, on the collecting machine, and never edits a task of Windows. The set has 24 schedules, one for each full hour. Each starts a **run** of 59 minutes that takes one sample a minute (about 210 columns on a Mailbox server, 24 on an Edge Transport server) and writes it in CSV in a folder of its own, `%SystemRoot%\Logs\ExchangeLogReport\<SERVER>_<date>-<number>\counters.csv`. The minute left before the next hour is what keeps the next start from being ignored: that is also why the block does not start the set by hand (a start in the middle of an hour costs the next full hour). After a restart of the server nothing is collected until the next full hour, and that hour can hold fewer columns when Exchange was not ready yet.

**How big it can get.** The set bounds itself, whatever the tool does. A run stops at 4 MB. When a run stops, Windows keeps at most 72 run folders (three days) and 64 MB in all and deletes the oldest. A server with four database copies writes about a quarter of a megabyte an hour. The collecting machine reads what is new each time it collects: a collection at least every two days keeps every hour.

> [!WARNING]
> **Never put anything else in `%SystemRoot%\Logs\ExchangeLogReport`.** Windows deletes any folder of it, the oldest first, and it follows a junction or a link out of the folder to delete what is behind it. The blocks protect you: Create and Remove step 2 refuse to go on when the folder is a link or holds anything that is not a run folder of the set, and Check says so. They create the folder only through Windows, never themselves.

**Why `%SystemRoot%\Logs`.** The folder is created by Windows at the first run, readable by `SYSTEM` and the administrators (full control) and by Performance Log Users (read), and the collecting machine reaches it through `ADMIN$`, the administrative share of the Windows folder, whatever the letter of the system drive. The tool refuses a folder, or a path to it, that is a link.

**What it writes in the event log.** On a server where every counter path exists, about 100 entries a day (96) in the log of the collector sets (`Microsoft-Windows-Diagnosis-PLA/Operational`): four for each of the 24 runs. Each counter path that this server does not have adds one more entry at each start, 24 a day (for example the databases on a server that holds none; on a server that was installed in English and switched to another language the two `ASP.NET` paths make 144 a day). Where the log of the task scheduler (`Microsoft-Windows-TaskScheduler/Operational`) is on, about 120 more a day, five for each run. A path that a server does not have never makes the creation fail: Windows reports it and goes on.

**Servers in another language.** The definition is the same everywhere and uses the English names of the counters, which Windows accepts on a server in any language. The header of the file is written in the language of the server. On a server that was installed in English and switched to another language, the two `ASP.NET` counters do not exist and give no column (two more entries a run in the event log of the collector sets); everything else is collected. The messages of the blocks are in English whatever the language of the server. To read a header that is not in English the collection reads two name tables of the server, `perfc009.dat` and the one of its language, over `ADMIN$`; a table is used only when SYSTEM, the administrators or TrustedInstaller own it and no other account can write it. A table that is refused, a language that cannot be told from another (two tables that read the header differently), or tables that cannot be read in time leave the columns unmatched and give one warning; the run file is then read again at the next collection (at most 24 times, and never for a run folder older than the 72 that the set keeps) instead of being marked as read.

**Hardened servers.** The blocks use the Windows PowerShell commands that Constrained Language Mode allows, `logman.exe` of the Windows folder and, for the second step of the removal, `cmd.exe`. Those are programs of Windows: they are not signed by the owner of this tool and are not in its signed manifest. A server where an application-control policy only lets approved programs run needs `logman.exe` allowed for the one time you paste Create (and `cmd.exe` for Remove step 2). The new scheduled task is a hidden system task: tell the people who watch the servers before you create it, because a security product can raise an alert for it.

**Then.** Set `Sources.PerformanceCounters = $true` (6.2) and wait for the next full hour of the servers. Windows creates the folder of the runs only when the first run starts, so in the first hour after Create the collection warns that there is no counter folder and points to this command: that is expected. A folder that exists and holds no run yet is reported as information, not as a warning. `-Mode Status` then shows, for each server, the age of its newest sample and the newest hour stored, in the time zone of the report with its offset from UTC next to it (the run folders of the server are named in the time of the server, so the same hour can read differently). A server with no measurement points to this command. The collection log says once, and again when it changes, which name tables read the header of a server in another language, how many columns matched planned counters and that the permissions of the folders were accepted. Planned counters are told apart: the ones that have no column at all, and the ones whose object is in the file but whose names no table of the server translates (reported as not recognised in the language of the server); both are information, not faults.

### 6.3 Noise

| Key | Matches | Default (checked on a lab) |
|---|---|---|
| `SystemUserPatterns` | account name, with and without domain | HealthMailbox, SystemMailbox{…}, SM_…, FederatedEmail, Migration, DiscoverySearchMailbox, extest_, computer accounts (`…$`), NT AUTHORITY |
| `ProbeUserAgentPatterns` | user agent (and MAPI client software) | AMProbe, ActiveMonitoring, MSExchangeHM, MapiHttpClient, ExchangeInternalEwsClient, RpcClientAccess.Monitoring |
| `ProbeUrlPatterns` | URL | `healthcheck.htm` (load balancers) |
| `ProbeSenderPatterns` | message sender / SMTP `MAIL FROM` | HealthMailbox, MicrosoftExchange329e71ec…, inboundproxy@ |
| `ExcludedClientIps` | client address prefix | empty |
| `IgnoredTrackingEvents` | tracking event | HARECEIVE, HADISCARD, HAREDIRECT, HAREDIRECTFAIL (shadow redundancy) |

> [!CAUTION]
> Never put in `ExcludedClientIps` a load balancer that hides the client addresses (SNAT): every real request would be removed.

**The patterns have a time limit.** Every regular expression of this table and `Collection.LongRunningPatterns` is matched with a limit of 2 seconds per match, so that a badly written pattern cannot stall the collection. A match that exceeds it is tried once more; a second timeout counts as no match for that line, and the verdict is not remembered, so the same value is tried again when it comes back. A pattern that exceeds the limit 10 times in one collection is no longer tried for the rest of that collection. The collection then warns and ends with exit code 2. The warning counts the timeouts and names the setting, for example `Noise.SystemUserPatterns`: *<n> match(es) of the regular expressions of Noise.SystemUserPatterns exceeded the time limit twice: those lines were not tested by them (counted as no match, not remembered).* When a pattern was dropped, it adds: *The expression of Noise.SystemUserPatterns was dropped for the rest of this collection: simplify it.* Simplify the pattern (avoid nested repetitions such as `(a+)+`). The same limit of 2 seconds applies to `Collection.InternalConnectors` when a report is built: a connector name whose match times out twice is taken as internal.

Built-in rules that need no configuration:

- an **anonymous request** is not a user: a `401` without user is the normal first step of NTLM/Kerberos authentication (*Authentication challenge*), it is neither stored nor counted as a failure;
- an **SMTP session without any `MAIL FROM`** (connect, banner, EHLO, QUIT) is a probe or a scanner: it is counted as *Connection without message (address)*, never as a message;
- an **authenticated submission (port 587)** is handed over by the front end to a mailbox server right after `AUTH`: the front-end part is counted as *Client submission proxied to a mailbox server*, and the message is recorded on the mailbox server with the real client read from `XPROXY` (address, HELO);
- a **POP/IMAP connection without logon** (load balancer TCP check) is *connection without logon*; a failed logon whose account Exchange does not log is *logon failed (the account is not logged)*;
- **back-end lines older than the detail retention** are not parsed (they only enrich sessions);
- a **log line longer than 8 MB** is not read: its bytes are skipped up to the end of the line and counted as *Line too long (skipped)* among the noise reasons. The collection warns, names the server and the source, and ends with exit code 2.

### 6.4 Collection, storage, report, logging

| Key | Default | Meaning |
|---|---|---|
| `Collection.BackfillDays` | 14 | First collection: files modified in the last N days. |
| `Collection.RecoveryWindowMinutes` | 30 | A failure followed within N minutes by a success of the same user and protocol is **Recovered**. |
| `Collection.SmtpSessionIdleMinutes` | 10 | An SMTP, IMAP or POP session open at the end of the current file is read again at the next collection (complete), unless idle this long. |
| `Collection.FullDetailUsers` | `@()` | Users whose **successful** requests are kept too (incident on a VIP: add, collect, report, remove). |
| `Collection.StoreAllRequests` | `$false` | Keeps every request of every real user (test environments only). |
| `Collection.SessionIdleMinutes` | 30 | A client session ends after this inactivity (sessions are also cut at midnight). |
| `Collection.SessionDetailRequests` | 40 | The first N requests of a session are always kept one by one in its timeline. |
| `Collection.MaxSessionSteps` | 80 | Timeline steps written per session and log file; the other successes are folded into batches. |
| `Collection.SlowRequestMs` | 5000 | Successful requests slower than this are kept as **Slow** (0 = never). Applied at collection: changing it does not recompute the history. |
| `Collection.LongRunningPatterns` | NotificationWait, Ping, RPC/HTTP, OWA notifications, PowerShell, IMAP IDLE | Long-polling requests (regex on `Protocol|Action|Url`): never slow. |
| `Collection.StaleSourceHours` | 24 | HttpProxy, IIS front end or back end whose newest file is older than this is **stale** (warning, exit code 2). 0 = no check. SMTP, message tracking, the MAPI HTTP back end and POP/IMAP are not checked: a server without mail flow writes nothing there, so a stopped source looks the same as an unused server (chapter 9). |
| `Collection.Parallelism` | 0 | Log files read at the same time (one thread each, every server and source together); one more thread writes the database. 0 = one per processor, 2 to 16. The read threads run at below-normal priority (the write thread at normal priority): on an Exchange server, Exchange keeps the processors it needs. Lower it on a collector that does other work (chapter 12). |
| `Collection.MaxFilesPerServer` | 4 | Files of one server read at the same time (0 = no limit). Whatever the number of servers, at most `Parallelism` files are read at once; this spreads them over the servers, so that no server - nor the local disk when the tool runs on an Exchange server - serves all of them. |
| `Collection.ResolveSids` | `$true` | Exchange logs token (OAuth) requests under the security identifier (SID) of the account. `$true`: the collector pairs each SID with the account from the logs themselves and merges its rows with the account's (9.3). `$false`: the SIDs stay as logged, nothing is gathered or renamed. No directory is queried in either case. |
| `Collection.IdentityMapFile` | `''` | Optional PowerShell data file naming the SIDs the logs cannot name: `@{ 'S-1-5-21-...-1105' = 'CONTOSO\erin' }` (suggested name `config\ExchangeLogReport.identities.psd1`; a relative path is relative to the tool folder). Used only for a SID without evidence in the logs; an entry the logs contradict is ignored and named by the log and `-Mode Status`. A key that is not a SID, or a value that is not an account name, stops the configuration with the key named. |
| `Collection.InternalDomains` | `@()` | Domains that are yours although the logs may not show them yet, e.g. `@('contoso.com')`: a domain and its sub-domains. A recipient of one of these domains is never shown as outside the organization (code 201 of 9.5; 11.1). The collector also learns your domains from the logs on its own; `-Mode Status` lists them. |
| `Collection.InternalConnectors` | `@()` | Send connectors that hand mail to a system inside your company (journaling, archiving, an internal relay): regular expressions on the connector name, e.g. `@('^Journal')`. Added to Exchange's own internal connectors (`Intra-Organization SMTP Send Connector`, `EdgeSync - Inbound to …`, `Inbound Proxy …`, and `Outbound to Office 365 - …`, the connector of the Hybrid Configuration Wizard to your mailboxes in Exchange Online). Mail through them is never shown as outside the organization: it stays *Sent to next hop* without that proof. A change takes effect at the next collection, which reconciles the messages it changes. |
| `Collection.EvidenceRescanMBPerRun` | 2048 | When SIDs were stored as logged while no evidence was gathered (`ResolveSids = $false`, or a database collected by a build without it), the ActiveSync, OWA and ECP HttpProxy lines already collected are read again for their evidence: at most this many MB per collection (the file that crosses the limit is read whole), continued by the next collections until done (9.3). 1 to 1048576. |
| `Collection.SmtpConnectionCounts` | `$true` | Counts the SMTP connections per hour, by direction, connector, TLS and outcome. Adds counters only: the stored transactions do not change. |
| `Collection.TlsDetail` | `$true` | Keeps the cipher and the key exchange of each SMTP session (a nullable value of the transaction). |
| `Collection.TrackingCustomData` | `$true` | Keeps the rule identifier, the action and the mode from the `custom-data` field of agent events (a nullable value of the event). |
| `Collection.EwsEvidenceMBPerRun` | 512 | With `Sources.EwsBackEnd = 'Auto'`: the most MB of `Logging\Ews` read in one collection to pair a security identifier with its account. 1 to 1048576. |
| `Collection.MessageExpiryHours` | 48 | A message still queued after this many hours is shown as expired. Applies to the new message results only. 1 to 8760. |
| `Collection.DiscoverMaxAgeDays` | 30 | A `-Mode Discover` older than this many days is reported as a warning. It never changes an exit code. 1 to 3650. |
| `Storage.RetentionDays` | **60** | Daily usage, operations, clients and devices, SMTP transactions, message tracking. |
| `Storage.DetailRetentionDays` | **14** | Failed and slow requests, client sessions and their timeline, SMTP session transcripts. |
| `Storage.QueueDetailRetentionDays` | 35 | Five-minute queue figures. 1 to 3650, never more than `Storage.QueueRetentionDays`. New tables only: the other retentions do not change. |
| `Storage.QueueRetentionDays` | 400 | Hourly queue figures, queue episodes and next-hop figures. 1 to 3650. |
| `Storage.MinFreeSpaceMB` | 1024 | Free space wanted on the volume of the database, 0 to 104857600 MB. Below it, `Storage.FreeSpaceAction` applies. |
| `Storage.FreeSpaceAction` | `Warn` | `Warn`: the run warns and goes on (the default, as before). `Stop`: the run stops before it starts. `Off`: no check. A value in any letter case is accepted. |
| `Report.DefaultType` | `Usage` | `Usage` or `Detailed`. |
| `Report.MaxDataAgeMinutes` | 90 | A report reads the new log lines first only when the last collection is older than this **and** the period ends after it. 0 = never on its own (`-Collect` only). See chapter 8. |
| `Report.IncludeRoutingDetails` | `$true` | Message route and SMTP transcripts **in the CSV files** (always available behind a click in HTML). |
| `Report.IncludeSessionDetails` | `$true` | Timeline of each client session **in the CSV files** (always available behind a click in HTML). |
| `Report.MaxHtmlRows` | 0 | Rows per table in the HTML file. 0 = every row of every table; 1,000 to 2,000,000 caps each table (a warning names the capped tables). The CSV files are always complete. A configuration written by 2.x still says 200,000 until you change it. |
| `Report.HtmlLayout` | `Auto` | `Auto`, `SingleFile` or `Folder`. `Auto` writes one self-contained `ExchangeLogs.html` up to `Report.SingleFileMaxMB`, else a small page plus an `ExchangeLogs_data` folder next to it (keep the two together; zip both to send them). `-HtmlLayout` overrides it for one report. |
| `Report.SingleFileMaxMB` | 200 | Largest single-file HTML report for `Auto`, 1 to 4,096 MB. A single file opens more slowly than a page with its data folder. |
| `Report.ScratchFolder` | empty | Folder of the report work file (a few GB for a very large report); empty = the report folder, never the system temporary folder. Choose a local folder with enough free space; paths longer than 260 characters are supported (SQLite accepts 1,040 bytes for the full name). A folder that cannot be created, has less than 256 MB free or is too long stops the report with a message that names this setting. |
| `Collection.DeferRollups` | `Never` | When the message rollups (the portal message list) are reconciled: `Never` = with every batch, `Auto` = the same except for an initial import of more than 5 GB into an empty database, `Always` = once at the end. Rollups left deferred by a stopped import make the portal answer 503 until the next collection drains them. |
| `Report.MemoryBudgetMB` | 512 | Estimated report buffers and SQLite caches, 64 to 16,384 MB. Retained datasets spill to disk as the shared budget fills; this is not a hard process RAM limit. |
| `Report.TimeZone` | Romance Standard Time | Native Windows Paris zone, with winter/summer rules; also used when this setting is absent. Explicit IANA IDs remain supported. On Windows without ICU/IANA lookup, `Europe/Paris` falls back to `Romance Standard Time`. |
| `Report.Parallelism` | 0 | Independent report CPU workers, 0 to 16. 0 uses up to four workers, leaving one processor when possible; 1 is sequential. Does not change collection parallelism or multiply database connections. |
| `Report.RetentionDays` | 0 | `0`: the tool never deletes a report. 1 to 36,500: a report run removes the report folders of `Report.OutputPath` that this tool created more than N days ago (10.1). |
| `Report.DecommissionServers` | `@()` | The servers that you plan to remove or migrate, named as in `Servers` (any letter case). With at least one, the report and the Portal get a fifth view, **Servers to decommission** (9.12), and the server is always read for both jobs (6.1). A name that is not one of the collected servers is a warning at the start of the run and is ignored. Empty: no trace of the view anywhere. The Portal reads the key when it starts: restart it after you change it. |
| `Report.DatabaseLowFreeSpacePercent` | 15 | Health, Databases: a database is marked **Low free space** when the free space of the volume of its file is under this share of the volume. 1 to 90. |
| `Report.Devices` | `$true` | One row per device in the client sessions, with its cards. |
| `Report.Queues` | `$true` | The queue and connectivity history views. |
| `Report.Summary` | `$true` | The summary of the period at the top of the HTML report (collapsible). |
| `Report.HowToRead` | `FirstVisit` | `FirstVisit`: "How to read this report" is open on the first visit. `Closed`: available, closed. `Off`: not shown. |
| `Report.MailStatistics.Enabled` | `$true` | The mail statistics tab and its CSV files. |
| `Report.MailStatistics.TopDomains` | 20 | Domains listed in the top tables. 1 to 1000. |
| `Report.MailStatistics.MinDomainMessages` | 5 | A domain with fewer messages is grouped with the others. 1 to 1000000. |
| `Report.MailStatistics.MaxDomains` | 50000 | Domains kept in one report. 100 to 1000000. |
| `Report.MailStatistics.TopAddresses` | `$false` | `$true` adds the top sender and recipient addresses to the statistics. |
| `Logging.RetentionDays` | **14** | Daily execution log files. The tool deletes the older ones. |
| `Logging.EventLog` | `$false` | `$true`: the security-relevant events of a run go to the Windows Application log too (6.5). |
| `Security.RequireProtectedFolder` | `$false` | `$false`: an elevated start that finds an account that is not an administrator able to change the package folder warns and goes on. `$true`: it refuses to run (5.2). |
| `Health.Tasks.Check` | `$true` | Adds the state of the scheduled tasks to `-Mode Status`, to the collection log and to the report header. It never changes an exit code. |
| `Health.Tasks.Names` | the three tasks of chapter 7 | The names of the tasks to check (`Exchange Log Report - collect`, `- daily report`, `- monthly report`). A name can include a task folder, for example `\Contoso\Collect`. |
| `Health.Tasks.MissedRunHours` | 3 | A task that did not run this many hours after its planned time is reported as missed. 1 to 720. |

Every key is optional: a configuration file written for 3.1.0 or 3.2.0 loads unchanged and a missing key takes the default above. Names of keys, and the values that are words (`Auto`, `Warn`, `FirstVisit`...), are read in any letter case; a wrong value stops the start with the key named. The `Security` block accepts `RequireProtectedFolder` (5.2) and the keys of 5.6, and the `Storage` block ignores a key it does not know, as before (`Storage.TempFolder` is read, see 5.6).

**How a key reaches the engine.** The host copies a key into the field of the engine that has the same name, when this build of the engine has that field; a field the engine does not have is left alone. The names differ from the keys only for units and nested blocks:

| Key | Field | Object |
|---|---|---|
| `Collection.SmtpConnectionCounts`, `TlsDetail`, `TrackingCustomData` | same name | `CollectorOptions` |
| `Collection.EwsEvidenceMBPerRun` | `EwsEvidenceBytesPerRun` (bytes) | `CollectorOptions` |
| `Collection.MessageExpiryHours` | `MessageExpiryMs` (milliseconds) | `CollectorOptions`, `ReportRequest` |
| `Storage.QueueDetailRetentionDays`, `QueueRetentionDays` | `QueueDetailCutoffMs`, `QueueCutoffMs` (the instant before which rows are purged) | `CollectorOptions` |
| `Report.Devices`, `Queues`, `Summary`, `HowToRead` | same name | `ReportRequest` |
| `Report.MailStatistics.Enabled`, `TopDomains`, `MinDomainMessages`, `MaxDomains`, `TopAddresses` | `MailStatistics`, `MailStatisticsTopDomains`, `MailStatisticsMinDomainMessages`, `MailStatisticsMaxDomains`, `MailStatisticsTopAddresses` | `ReportRequest` |

**Very large reports.** Large Detailed reports keep rows in a shared memory allowance and temporarily spool them to disk when it fills. `Report.MemoryBudgetMB` defaults to 512 MB for report buffers and SQLite caches; it is not a hard limit on the PowerShell process. `Report.Parallelism` controls report CPU workers (0 = automatic, up to four; 1 = sequential). On an Exchange server, start with one or two workers and leave memory available for Exchange. These settings do not change collection.

Allow extra free space in the report folder (or on the drive of `Report.ScratchFolder` when it is set) for the temporary work file, and in the report folder for the report itself; slower disks may take longer when rows spill. HTML transcripts are loaded only for the rows shown, while the complete SMTP CSV is streamed separately. The temporary file is removed when the report finishes or reports an error. CSV files remain complete, even when the HTML row limit is reached. A `.partial` file indicates an interrupted export, not a ready report. `-NoCollect` skips collection, but still builds these details from one consistent database snapshot.

### 6.5 The Windows event log

With `Logging.EventLog = $true` the tool also writes its security-relevant events to the **Application** log of Windows, source `ExchangeLogReport`, so that your monitoring sees them without reading the files of `logs\`. It is off by default. The text is English whatever the language of Windows, and it holds no e-mail address and no account name: accounts appear as security identifiers, and everything else as counts. Three events are security events and are written **whatever `Logging.EventLog` says**: 3004 (permissions set back), 5000 and 5001 (integrity ledger); all others follow the setting.

| Id | Level | Event |
|---|---|---|
| 1000 | Information | A run started (mode, version, security identifier of the account). The mode is written under its current name (`Portal`, `MailCheck`), also when the former name was typed. |
| 1001 | Information | A run ended (mode, exit code, seconds). Warning when the exit code is 2, Error when it is 1. |
| 2000 | Error | The package was refused: by the verifier, or by the module for the engine library of the package (the text names the file and a cause in brackets, such as `[EngineLibraryHash]`). Written once per start. |
| 2001 | Warning | A non-administrator can change the package folder (security identifier, folder). |
| 2002 | Warning | The package was accepted without the publisher root certificate. |
| 2003 | Warning | The discovery helper was started with the Bypass policy. |
| 2004 | Warning | The `data`, `logs` or `reports` folder differs from the rule of 5.2 (security identifiers, shares, date of the correction). Written once per difference, not at every run. |
| 2006 | Warning | The integrity ledger could not seal a run (5.6). The run is not affected. |
| 2007 | Warning | The engine library of the package is not used because this PowerShell runs on another .NET major than the library is built for: the engine is compiled from the verified sources instead. Written once per start. Use the launchers or `powershell\pwsh.exe`. |
| 3000 | Information | The mail credential file was written. |
| 3001 | Information | An e-mail was sent (server, number of recipients, TLS). |
| 3002 | Information | A key file was written (kind, DPAPI scope, first 16 digits of the key id). |
| 3004 | Warning | The permissions of a folder were set back (folder, security identifiers removed, name of the saved file). Security event: written even when `Logging.EventLog` is off, if this account may register the source. |
| 3005 | Information | The configuration file was saved from the setup console (security identifier of the account, number of settings changed, backup file; never a value). |
| 4000 | Information | The portal started. |
| 4001 | Information | The portal stopped. |
| 5000 | Information | A seal of the integrity ledger was written (its number, the first 16 digits of its hash): the anchor outside the database (5.6). Security event: written even when `Logging.EventLog` is off, if this account may register the source. |
| 5001 | Information | The signing key of the ledger was created (its fingerprint). Security event: written even when `Logging.EventLog` is off. |

**The source.** The tool registers the source itself when its account may. An account that may not (a collector that is not an administrator) cannot create it: the tool then warns **once** (*Windows event log: the events are not written…*) and carries on, and the events are lost. Register the source once, in advance, as an administrator:

```powershell
# Windows PowerShell 5.1, as administrator, once
New-EventLog -LogName Application -Source ExchangeLogReport

# or, in PowerShell 7, the same call in .NET
[Diagnostics.EventLog]::CreateEventSource('ExchangeLogReport', 'Application')
```

**Forwarding.** The events are ordinary entries of the Application log: collect them with Windows Event Forwarding or your SIEM agent, filtering on the source `ExchangeLogReport` and, for an alert, on the ids 2000 to 2004, 2006, 2007 and 3004 and on the level Error. The ids 5000 and 5001 are the anchor of the integrity ledger (5.6): forward them too. The log file of the day stays the complete record.

### 6.6 The setup console

`Start-Setup.cmd` opens a window that sets up the tool and edits the configuration file. It is for getting started and for that file, and for nothing else: it makes no report and does not browse the data, and nothing of the collection, the report or the portal loads a window system (a separate entry script, `Start-Setup.ps1`, with the three scripts `src\Setup.Config.ps1`, `src\Setup.Model.ps1`, `src\Setup.Gui.ps1` and the window definition `templates\Setup.Gui.xaml`; the four are in the signed manifest, and each script is compared with it again just before it is read in). The guided path is in the [user guide, chapter 3](ExchangeLogReport-UserGuide.md#3-set-up-once).

| Point | What the console does |
|---|---|
| **Start** | `Start-Setup.cmd` takes no argument but `-Check`. Any other argument is refused (exit code 2): a task or a script cannot start the window. The launcher verifies the package, then starts the bundled PowerShell in a single-threaded apartment, with the modules of the package only. |
| **Window or text** | A window, except on Windows Server Core, in a remote session, with no desktop, in a restricted language mode, or when the window system cannot be loaded from the PowerShell of the package: it then prints the checks and the next steps as text, with the reason, and exits with 1. `-Check` is always text: the checks and the verdict of the module on the configuration file, in the house format; it reads, never writes, and loads no window system. Exit codes: 0 valid, 1 invalid or unreadable, 2 valid with warnings. There is no text wizard: on Server Core, edit the file by hand or use the console on a computer with a desktop and copy the file back. |
| **Administrator** | Started as administrator, it can save, run Discover and create the tasks. Otherwise it opens **read-only**: you can look, check and fill in the screens; saving and every command are off, with a button to restart as administrator. It also refuses to save when an account that is not an administrator can change the package folder (the file is read by a task that runs as SYSTEM). One console at a time on a package folder: a second one opens read-only. |
| **What it reads and validates** | The file is read as data, never executed: `Import-PowerShellDataFile` for the values and the syntax tree for the position of each value. It has no rule of its own: the defaults, the limits and the messages are those of the module, and the module checks the candidate before anything is written, with a time limit. |
| **What it writes** | It patches the text of the file: only the values it owns change; every comment, the `Noise`, `Security` and `Logging` blocks and every key it does not know stay as they are, with their line endings and byte order mark. A key that is not in the file yet (every 3.3 source on a 3.2 file) is added at the end of its block. **Lost:** the comments written inside the `Servers` list, and inside a list of values that it rewrites (`Mail.To`). `Servers[].Functions` and `Servers[].Sources` are written only for a server that differs from the default. It never edits the `Security` block, the paths file, the manifest, the database or the integrity key, nor `Sources.PerformanceLog` and its path. |
| **How it writes** | A copy of the current file in `config\backup\ExchangeLogReport.config.<UTC time>.psd1` (the last ten are kept, with the permissions of `config`), the new file next to it under a temporary name, read back and compared with what was meant, then one replacement; then the module reads the new file and, if it refuses it, the previous file is put back. If the file was changed by another program while the window was open (length, time and SHA-256 are compared just before the replacement), nothing is written, and the window shows what differs and keeps your choices. |
| **The e-mail password** | Typed in a password box, handed once to the function that `-Mode MailCheck -Credential` uses (DPAPI, its own file and permissions, event 3000), and cleared. It is never in the configuration, the Review table, the log or the event log. |
| **What it starts** | A closed list of commands, each with a fixed command line: `-Mode Status -CreateTasks`, `-Mode Status -CounterSetCommands`, `-Mode Collect`, `-Mode Status`, `-Mode MailCheck`, `-Mode Discover` (with one optional host name, checked as a host name and passed as an argument of its own), and the restart of the console as administrator. It starts nothing else, and shows each command line in full. |
| **Trace** | Event 3005 of the Application log (6.5: the account, the number of settings changed, the backup; never a value) and a line in the log file of the day. |
| **`-Demo`** | `Start-Setup.ps1 -Demo` (not the launcher) opens the window on made-up data, every screen marked as a demonstration: nothing is read from the computer, nothing is written, no command is started. The images of the user guide are made from it. |

What it does not edit, because it would be a second way to configure a protection or a setting that the file explains better: the `Noise` lists, `Security`, `Logging`, the panel switches of `Report`, `Collection.FullDetailUsers`, `StoreAllRequests`, `InternalDomains` and `InternalConnectors`, the parallelism and memory settings, and the mail settings other than the server, port, encryption, sign-in, addresses and attachment. The Review screen lists them and the unknown keys it kept.

<!-- icon: clock -->
## 7. Scheduled collection

Run the collection every hour (Exchange closes HttpProxy files every hour), with the account of chapter 4.1. The task starts `Run-Collector.cmd`: it verifies the package, then starts the PowerShell of the package with the server garbage collector (`DOTNET_gcServer=1`, `DOTNET_GCHeapCount=4`, `DOTNET_GCNoAffinitize=1`) that the collection was measured with. **A task must start the `.cmd` launcher, not `powershell\pwsh.exe -File ...`.** The launcher verifies the package and sets the environment the tool is meant to run in. A task that starts `pwsh.exe` directly still runs, but with the workstation garbage collector (a large collection is slower and uses less memory; a large first collection needs several GB) and without the launcher's environment settings: set the machine environment variables `POWERSHELL_TELEMETRY_OPTOUT=1` and `POWERSHELL_UPDATECHECK=Off` yourself, otherwise the bundled PowerShell can contact Microsoft from your Exchange server (outbound connections: Annex D). The tool registers no scheduled task itself: the tasks below are yours.

The program path has a space, so the examples below quote it for `schtasks` (`\"...\"`): type them in Windows PowerShell 5.1, as everywhere in this guide.

**A. On an Exchange server**, as SYSTEM:

```powershell
$action  = New-ScheduledTaskAction -Execute 'C:\Program Files\ExchangeLogReport\Run-Collector.cmd' `
           -Argument '-Mode Collect' -WorkingDirectory 'C:\Program Files\ExchangeLogReport'
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).Date.AddHours(1) -RepetitionInterval (New-TimeSpan -Hours 1)
Register-ScheduledTask -TaskName 'Exchange Log Report - collect' -Action $action -Trigger $trigger -User 'SYSTEM' -RunLevel Highest
```

**B. On an administration server**, with the domain account (same `$action` and `$trigger`; the password is kept by the Task Scheduler):

```powershell
$account = Get-Credential 'CONTOSO\svc-elr'
Register-ScheduledTask -TaskName 'Exchange Log Report - collect' -Action $action -Trigger $trigger `
    -User $account.UserName -Password $account.GetNetworkCredential().Password -RunLevel Limited
```

The account needs the **Log on as a batch job** right on the administration server: without it, the task does not start and its last result is `0xC000015B`.

**On an Edge Transport server**: option A on the Edge itself (SYSTEM), with its own tool folder and database (4.2).

**D. Another rhythm than every hour.** Every hour is the recommended rhythm. The collection can run every 2, 3, 4, 6, 8, 12 or 24 hours: these values divide a day, so the runs fall on the same hours every day. Below one hour a run would overlap the next one on a large server; above 24 hours Exchange may close and remove its own logs (by age or by folder size) before they are read. It stays **one** collection task: only its repetition changes. With the tool, in an elevated window:

```powershell
.\Run-Collector.cmd -Mode Status -CreateTasks -CollectionIntervalHours 2
```

The task starts at the next hour that is a multiple of the interval counted from midnight (every 2 hours: 00:00, 02:00, 04:00...). Every 24 hours it is a daily task at 06:00, an hour before the daily report. Without the tool, the same task by hand (option A with `-RepetitionInterval (New-TimeSpan -Hours 2)`, or `schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" /SC HOURLY /MO 2 /ST 00:00 /TR ...`; once a day: `/SC DAILY /ST 06:00`). A task that exists is never changed: with another rhythm than the one asked, the command shows the `schtasks /Delete` and the creation command; deleting the task first is the way to change the rhythm.

What a longer rhythm changes, and what it does not:

- **Nothing is lost.** The collection reads every file from the position it saved (chapter 12), and a new file whose last write is newer than `Collection.BackfillDays` days: a run after 24 hours reads the same lines as 24 hourly runs, through the same bounded queues. Keep `Collection.BackfillDays` at 2 or more with a daily rhythm: the command warns when it is not longer than the interval.
- **The data is older.** Reports, the Portal and *-Mode Status* show the data as of the last collection: up to the interval old. A failure in the last hours is seen at the next run.
- **Longer runs.** A run reads as many hours of logs as the interval, so it lasts longer and may use more memory than an hourly run. The total work is the same.
- **Reports between two collections.** A report whose period ends after the last collection reads the new lines itself when that collection is older than `Report.MaxDataAgeMinutes` (90): slower, still complete. With a collection every N hours, set it to N x 60 + 30 (the command prints the value when the current one is lower), so that reports read the database.
- **Late runs.** The health check follows the trigger of the task: the planned run is the last run plus its repetition, and the task is reported as missed `Health.Tasks.MissedRunHours` (3) after it, whatever the rhythm. With a daily collection, a stop is noticed the next day.
- **Curves.** The queue and size figures have one point per collection; the tables keep their grain and simply have fewer rows. The minute counters of the performance logs are not affected.

**C. Scheduled reports (recurring reporting)**, with the account of the collection:

```powershell
$run = '\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\"'

# Every day at 07:00: the last 24 hours (Detailed report)
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - daily report" `
    /SC DAILY /ST 07:00 /TR "$run -Range Last24Hours -ReportType Detailed"

# The 1st of every month at 07:00: the usage of the previous month
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - monthly report" `
    /SC MONTHLY /D 1 /ST 07:00 /TR "$run -Range PreviousMonth"
```

Each run writes a new report folder under `Report.OutputPath`. The reports read the database (chapter 8): with an hourly collection they never wait for it. **By e-mail too**: set and check the `Mail` section (8.1), then create the same tasks with `-SendMail` at the end of `/TR` (`/F` replaces them); the daily e-mail lists the main problems in its body. With a domain account: `/RU CONTOSO\svc-elr /RP *`, and the mail credential file written by that account.

```cards
check | Exit code 0 | Success.
wrench | Exit code 1 | Failure: see the error and the log file.
info | Exit code 2 | Finished with warnings: a server, a folder or a file could not be read, a source is stale, the IIS log folders changed since `-Mode Discover`, a log line over 8 MB was skipped, a configured regular expression exceeded its time limit (6.3), or the report could not be sent by e-mail (see the console and the log file). The warnings of the start (package folder, server names, package check) do not change the exit code.
shield | Lock | A lock file prevents two collections at the same time. A report never waits for it: while a collection runs, it uses the data already collected.
```

### 7.1 Health of the scheduled tasks

The tool registers no task, but it looks at the three tasks above (`Health.Tasks.Names`, any letter case; a task in a folder of the Task Scheduler is named with its path, `\Folder\Task`). The check reads the Task Scheduler objects, never text that Windows translates: whether the task exists, whether it is enabled, the time of its last run, its next run, and the **number** of its last result. It adds lines to three places and **never changes an exit code**:

- `-Mode Status`: one line per task, under *Scheduled tasks*, with what to do under every problem;
- every collection: the problems on the screen, every line in the log file of the day (a report writes them to the log file only);
- the header of every report (`ext.health` of the page data: `checkedUtc`, `checkedOn`, `tasks[]` with `name`, `exists`, `enabled`, `lastRunUtc`, `nextRunUtc`, `lastResult`, `lastResultHex`, `missedRuns`, `state`, `advice`, and `discover`; each entry also carries `case` and the `text` of its sentence).

The verdict of a task, first match wins:

| State of the task | Verdict (`state`) |
|---|---|
| Disabled | `Warn` |
| Last result `0x80070002` (the file it runs was not found: the folder was moved or renamed) | `Fail` |
| Last result `0x80070569` or `0xC000015B` (the account lacks the *Log on as a batch job* right, or a policy removed it) | `Fail` |
| Last result `0x8007052E` (the password saved in the task is wrong) | `Fail` |
| Last result `1` (the run failed) | `Fail` |
| Not run for more than `Health.Tasks.MissedRunHours` after its planned time (planned time = last run + the shortest interval of its triggers: a repetition, a daily, weekly or monthly schedule) | `Warn`, with `missedRuns` |
| Last result `2` (finished with warnings) | `Warn` |
| Any other number | `Warn`, the number is shown in hexadecimal |
| Never ran | `Unknown` |
| Running now, or last result `0` | `Ok` |
| Not found | `Warn` for the collection task (the name that contains *collect*, else the first name) on the **collector**; `Unknown` elsewhere; nothing for a task of the reports on the collector (they are optional) |

The **collector** is the computer that records a collection run in the database (`run.host`, any letter case): the check does not guess from the configuration. A task this account cannot read is `Unknown` and is said in the log file only (run the status as an administrator to read every task). The same check reports Discover: a directory older than `Collection.DiscoverMaxAgeDays`, or never recorded (the date is the newest of the paths file, the snapshot files of `config\discovery` and the snapshot the database imported), and the connectors and rule identifiers the logs name that the latest snapshot does not know. Run `-Mode Discover` again for each of them. Every collection first imports the snapshot files that `-Mode Discover` wrote since the last one (a warning of the import is a warning of the run, never an exit code), and the engine answers the Discover lines of the status and of the report header in one call per run.

**Creating the tasks (optional).** `-Mode Status -CreateTasks`, off unless you ask, creates the tasks of `Health.Tasks.Names` that do not exist, as SYSTEM with the highest run level, from this folder: the first name with *collect* (the only collection task: another name with *collect* is not created) every hour, or every `-CollectionIntervalHours` hours (1, 2, 3, 4, 6, 8, 12 or 24; chapter 7, option D) (`-Mode Collect`), *daily* every day at 07:00 (`-Range Last24Hours -ReportType Detailed`), *month* on the 1st at 07:00 (`-Range PreviousMonth`). It needs a PowerShell window run as administrator, never changes a task that exists (the `schtasks /Create` that it prints has no `/F` and fails on a task that exists; to change the rhythm of one, the command that deletes it comes first; the `/F` of the commands of this guide replaces a task), and knows no domain account (use B above). Where it cannot create a task, because the window is not elevated or because a policy of the computer refuses, it changes nothing and prints the `schtasks` command of the guide for an administrator to run. The status needs a database: the first collection comes first.

**Free space.** Before a collection (and for a report that collects first), the volume of the database is compared with `Storage.MinFreeSpaceMB`. `Warn` (the default) writes a warning and goes on; `Stop` ends the run before anything is read or written, with the message as the error of the run (exit code 1) and no data changed; `Off` does not look. A volume that cannot be measured (a network path) is not checked. `-Mode Status` shows the free space in every case. Keep the data folder on a volume that Exchange (its queue database, its logs) and the system do not use, and lower `Storage.RetentionDays` first when the database grows.

# Part III · Use

<!-- icon: terminal -->
## 8. Everyday use

The tool serves two purposes, for different reasons. Both read the database filled by the scheduled collection (every hour by default):

```cards
chart | Recurring reporting | Scheduled reports, in HTML and by e-mail as an option: every month the usage of every server, every morning the last 24 hours with their main problems. For the messaging manager, the architects and operations: decisions and follow-up over time, without anyone running a command.
search | Troubleshooting on demand | A user, a message, an incident: a Detailed report on the period and the people concerned, in seconds or minutes. For the Exchange administrators and support: client sessions with their timeline, failed requests, messages with their route.
```

| | Recurring reporting | Troubleshooting on demand |
|---|---|---|
| **For** | Messaging manager, architects, operations | Exchange administrators, support |
| **Why** | Decisions and follow-up over time — which servers can go, which old clients and applications remain, what keeps failing — without anyone running a command | Answer during an incident in minutes, instead of Log Parser queries on the raw files of every server |
| **How** | Scheduled tasks that write the HTML report (chapter 7, C): `-Range PreviousMonth` (usage), `-Range Last24Hours -ReportType Detailed` (the day). Add `-SendMail` to receive them by e-mail too (8.1): the daily e-mail lists the main problems in its body | A Detailed report on the period, the users or the servers concerned: `-Date`, `-Start` / `-End`, `-User`, `-Server` |
| **Reads** | Usage: servers, users, clients, operations, SMTP clients. Detailed: + failed sessions and requests, refused mail | Client sessions and their timeline, failed and slow requests, messages and their route, SMTP transcripts |

```powershell
# Which servers are really used (last 30 days)
.\Invoke-ExchangeLogReport.ps1 -Range Last30Days

# Everything about one user yesterday
.\Invoke-ExchangeLogReport.ps1 -Range Day -Date 2026-09-30 -ReportType Detailed -User alice@contoso.com

# What Outlook, the phone and the mail client of one user did this morning (sessions and timelines)
.\Invoke-ExchangeLogReport.ps1 -Start '2026-10-01 08:00' -End '2026-10-01 12:00' `
    -ReportType Detailed -User alice

# An incident window on two servers: a past period, read from the database
.\Invoke-ExchangeLogReport.ps1 -Start '2026-09-23 08:00' -End '2026-09-23 12:00' `
    -ReportType Detailed -Server EXCH01,EXCH02

# What the database contains, and the noise removed by the last collection; then the scheduled tasks, Discover and the free space of the database volume (7.1)
.\Invoke-ExchangeLogReport.ps1 -Mode Status

# After a CU, a new server or a change of the log folders
.\Invoke-ExchangeLogReport.ps1 -Mode Discover
```

The guided path — set up once with the setup console (6.6), then **A · Recurring reporting**, **B · Troubleshooting** or **C · Investigate in the browser**, one exact command per step: [user guide, chapter 1](ExchangeLogReport-UserGuide.md#1-start-here).

```cards
calendar | -Range | Last24Hours, Last7Days, Last30Days, PreviousMonth, Month (with -Month), Day (with -Date) or Custom (with -Start and -End). -Month, -Date and -Start / -End select their range on their own.
layers | -ReportType | Usage (who uses which server) or Detailed (+ sessions, failures, messages).
people | -User | Any part of the account (domain\sam), UPN or SMTP address; filters every view.
server | -Server | One or more servers of the configuration (report and collection).
```

**Collect, then report.** The scheduled collection (chapter 7, every hour by default) reads the logs; a report reads the database. Before the banner, the report decides whether it reads the new log lines first (`Resolve-ExlReportCollection`), from the end of the last successful collection recorded in the database (table `run`, any account):

| Case | The report |
|---|---|
| No collection in the database | Stops: *run -Mode Collect first* (exit code 1). The first collection (`BackfillDays` days) is never started by a report on its own. |
| `-NoCollect` | Reads the database, without reading any log. After an update of the tool, the first report (with or without `-NoCollect`) or `-Mode Status` upgrades an older database once, as the next collection would: it waits for a running collection (2 minutes at most), and stops with a message if the collection is still running. Measure that first upgrade on a copy of a large database (11.2). |
| The period ends before the last collection | Reads the database: the data of the period is complete, whatever its age (`-Month`, `PreviousMonth`, a past incident). |
| Last collection younger than `Report.MaxDataAgeMinutes` (90) | Reads the database: the scheduled collection keeps it fresh (with a collection every N hours, set the value to N x 60 + 30). |
| Older (the scheduled task is not running) | Reads the lines written since the last collection, then builds the report. When a collection is running (lock), it does not wait: it uses the data as it is. |
| `-Collect` | Reads the new log lines first, whatever the age (waits for a running collection, 30 s at most). |

The banner line **Data** gives the case and the time of the last collection. Before 2.0, every report without `-NoCollect` collected first: run without a scheduled collection, a 30-day report started a first collection of several hours.

`-User` filters client access, client sessions, messages (as sender or recipient) and SMTP clients. The *Operations* view is measured per server, not per user: it is not built when the report is filtered on users.

**No parameter is ignored silently.** The kinds of period are separate parameter sets (`Get-Help .\Invoke-ExchangeLogReport.ps1` shows them): `-Start` requires `-End`, and `-Month`, `-Date` and `-Start` / `-End` cannot be combined. A period that contradicts `-Range` (`-Range Last7Days -Start …`) is an error. A parameter that the mode does not use is run anyway and shown in yellow under the banner with the reason, for example `-Start, -End ignored with -Mode Collect: a collection reads every new log line, whatever its date; the period only selects what the report shows (-Mode Report).` The same applies to the report parameters with `-Mode Collect`, `Status` or `Discover`, to `-Server` with `-Mode Status` or `Discover`, and to `-ConnectTo` / `-Credential` outside `-Mode Discover`.

![Console of a detailed report](images/console-report.png)

### 8.1 Sending the report by e-mail

The `Mail` section sends the report after it is built. The body is the summary: period, real users, sessions, failures, messages and the verdict of every server. A **Detailed** report adds its **main problems**, 10 per kind: users with unresolved failures, client sessions that failed (*Failed*, *Failed at end*, *Intermittent errors*), SMTP clients with refused or deferred mail, and for an Edge report the SMTP destinations with failures. A kind without any problem is named on a *None in this period* line. The report is attached (`Attach = 'Html'`: the HTML file, zipped when it is larger than `MaxAttachmentMB`; `'Zip'`: every file; `'None'`). A report larger than the limit is not attached: the body gives its folder.

```powershell
Mail = @{
    Enabled        = $true                                  # every -Mode Report sends; -SendMail / -SendMail:$false decide for one run
    SmtpServer     = 'smtp.contoso.com'                     # a name, not an address (certificate, Kerberos)
    Port           = 587                                    # 0: 25, or 465 with Encryption 'Tls'
    Encryption     = 'StartTls'                             # None | StartTls | Tls
    Authentication = 'Kerberos'                             # Anonymous | Basic | Kerberos
    From           = 'exchange-log-report@contoso.com'
    To             = @('messaging-team@contoso.com')
}
```

| Setting | Values | Meaning |
|---|---|---|
| `Encryption` | `None` | Plain SMTP: on a trusted network only. |
| | `StartTls` (default) | `STARTTLS` **required**: when the server does not offer it, nothing is sent. Ports 25 and 587. |
| | `Tls` | TLS from the first byte (SMTPS, port 465). |
| `Authentication` | `Anonymous` (default) | No account: a receive connector that accepts the collector (anonymous or by address). |
| | `Basic` | `AUTH LOGIN` (or `PLAIN`) with the account of `CredentialFile`; refused without TLS. |
| | `Kerberos` | `AUTH GSSAPI` (RFC 4752), Kerberos only (no NTLM fallback): the account of `CredentialFile` when it exists, else the account that runs the tool. SPN `SMTPSVC/<SmtpServer>`, or `TargetName` behind a load balancer. |
| `CredentialFile`, `CredentialScope` | `.\config\ExchangeLogReport.mail.credential`, `User` | The account and its password, protected by **DPAPI**: `User` = readable only by the Windows account that wrote it, on this computer; `Computer` = by any account of this computer. The file is restricted to SYSTEM, the administrators and its writer: it is created with that access in one step, so it never exists with the permissions of its folder. A file that inherits the permissions of its folder, or that gives access to an account other than SYSTEM, the administrators, TrustedInstaller, its writer, its owner and the account that runs the tool, still works, with a warning that says to write it again. A file written again by the tool, whatever account wrote it, does not warn. A file written by 3.1 or an earlier version is protected with a fixed entropy: it is read, with the same warning, and a file written by this version carries its own random entropy (format 2). Reading never rewrites a file. A file of format 2 cannot be read by 3.1: after a return to 3.1, write it again there, with the former name `-Mode MailTest -Credential`. An interrupted write can leave a work file `.<name>.<32 hexadecimal digits>.tmp` in `config\`: the package check ignores it, and the next write deletes it once it is older than ten minutes. |
| `CertificateThumbprint` | 40 hexadecimal characters | Pins the certificate of the server (the self-signed certificate of an Exchange server) instead of checking its chain and name. |
| `MinimumTls` | `None` | `None` (default), `Tls12` or `Tls13`, in any case. A session that negotiates an older protocol is **refused after the handshake, before the authentication**: nothing is sent, not even a password. An error together with `Encryption = 'None'`. With `None`, a session below TLS 1.2 is still sent, with a warning (Annex A). |
| `CheckRevocation` | `$false` | `$true`: also checks, online, that the certificate of the server is not revoked. The send fails when the status cannot be read (no access to the revocation list). Not used with `CertificateThumbprint`. |
| `From`, `FromName`, `To`, `Cc`, `Bcc` | addresses | Addresses only (`'team@contoso.com'`), checked at start. A refused recipient is reported (exit code 2), the others receive the report. Every send writes one line in the log file with the server and the **To, Cc and Bcc** recipients. |
| `AllowedRecipientDomains` | `@()` | Optional allow-list, for example `@('contoso.com')`: every address of `To`, `Cc` and `Bcc` must belong to one of these domains (exact domain, any case; `contoso.com` does not allow `mail.contoso.com`), otherwise the configuration is refused and nothing is sent. Empty: no restriction. |
| `Subject` | `{Title} - {Type} report - {Period}` | Also `{Range}`, `{Servers}`, `{Computer}`. |
| `Attach`, `MaxAttachmentMB` | `Html`, 7 | See above. Exchange accepts 25 MB by default (`MaxSendSize`, 33 % more once encoded). |
| `HeloName`, `TimeoutSeconds` | the computer name, 60 | EHLO name; network timeout. |

**Check it first**, with the account of the scheduled task:

```powershell
# Basic, or Kerberos with another account: save the account once (DPAPI), then send a test message
.\Invoke-ExchangeLogReport.ps1 -Mode MailCheck -Credential (Get-Credential 'CONTOSO\svc-elr-mail')

# The SMTP conversation is shown (AUTH data masked): TLS, certificate, account, response of the server
.\Invoke-ExchangeLogReport.ps1 -Mode MailCheck
```

```powershell
# The two recurring reports, by e-mail too (scheduled tasks: chapter 7, C)
.\Invoke-ExchangeLogReport.ps1 -Range PreviousMonth -SendMail                          # monthly usage
.\Invoke-ExchangeLogReport.ps1 -Range Last24Hours -ReportType Detailed -SendMail       # the day, main problems in the body
```

![E-mail of the daily Detailed report: summary, servers and main problems](images/mail-daily-problems.png)

> [!IMPORTANT]
> **Write the credential file with the account that runs the scheduled task** (`CredentialScope = 'User'`): DPAPI ties the password to that Windows account and this computer. Written by another account, the tool says so and nothing is sent. For a task that runs as SYSTEM, write it as SYSTEM, or use `CredentialScope = 'Computer'`.

> [!NOTE]
> **Kerberos and Exchange.** On the client receive connector of a front end (*Client Frontend*, port 587), Exchange hands the authenticated session over to the mailbox server of the account: the account needs a **mailbox**. The computer account (SYSTEM) has none and is refused (`535 5.7.3 Unable to proxy authenticated session`): save a mailbox account with `-Mode MailCheck -Credential`. The default front-end connector (port 25) offers no Kerberos (`AUTH NTLM` only): use it anonymously, from an address that it accepts.

**What the e-mail protects, and what it does not.**

| | Protected | Not protected |
|---|---|---|
| The message on the network | `StartTls` (required: nothing is sent when the server does not offer it) and `Tls` encrypt it. `MinimumTls` sets the lowest protocol you accept. | `Encryption = 'None'`: the message, the report and the headers travel in clear. With `MinimumTls = 'None'` the version is the one Windows negotiates, which on Windows Server 2016 and 2019 can still be TLS 1.0 or 1.1: the tool warns, and sends. |
| The identity of the server | The certificate is checked: trusted chain, and name equal to `SmtpServer`. | Its **revocation is not checked** unless `CheckRevocation = $true`. A pinned `CertificateThumbprint` **replaces** the validation of the chain and of the name: the certificate with that thumbprint is accepted whatever its name, issuer or dates, and its revocation is not checked. |
| The account | `Kerberos` authenticates the account and the server to each other, with no NTLM fallback. `Basic` is refused without TLS. | `Kerberos` with `Encryption = 'None'` **authenticates but does not encrypt**: the account is proven, the message is still readable on the network. |
| The password | The credential file is protected by DPAPI and by its access control (restricted to SYSTEM, the administrators and its writer). | Anyone who runs as the account that wrote it (or, with `CredentialScope = 'Computer'`, as any account of this computer that can read the file) can use the password. |
| The recipients | `AllowedRecipientDomains` limits the domains; the log file names every recipient of every send. | An empty list allows any domain. The report, once delivered, is in the recipients' mailboxes and in the copies of your mail system: the tool does not control them (10.1). |

**Cryptography in the tool.** It implements none of its own; it uses what Windows and .NET provide. E-mail: TLS as negotiated by Windows, with the floor you set in `Mail.MinimumTls` (`Tls12` is the one to choose when your SMTP server allows it) and a warning below TLS 1.2. The saved e-mail password: **DPAPI**, tied to a Windows account or to the computer. Integrity of the package: **SHA-256** hashes in the signed manifest, in the pins of the bundled SQLite files and in the SBOM, and an Authenticode signature with a timestamp. The access token of the portal: 256 random bits from the system generator. Kerberos protects the SMB and remote PowerShell links (4.3).

<!-- icon: chart -->
## 9. Reading the report

![Overview](images/report-overview.png)

The report (Usage or Detailed) and the Portal are **one page with one structure**: five views, each opened by a door in the header. A Usage report holds the aggregates (the overviews, the statistics, the queues, the servers, the trends, the counters); a Detailed report and the Portal add the lists with one row per client session, request or message (marked *Detailed* below), and the Portal also has the direction switch of Mail statistics. A tile whose list is absent in a Usage report opens the aggregate of the same question.

- **Servers really used**: a server is *In use*, *Client access only*, *Mail flow only* or *No real usage* — the evidence for "can this server be decommissioned?", not the decision (next warning). A server that you declared for one job only (`Functions`, 6.1) is judged on that job: when it shows nothing it is *No mail flow* (declared for transport) or *No client access* (declared for client access), never *No real usage*, and its card says that the other job is not collected on it.

> [!WARNING]
> **A verdict is evidence, not an authorisation.** *No real usage*, *Ready*, and the absence of warnings, do not by themselves authorise the decommissioning of a server. The verdict covers the sources that were collected, over the period of the data: logging that was off or moved, a period shorter than a quarterly or yearly job, or an incomplete collection make it wrong. A source that stopped writing is reported as **stale** only for HttpProxy and the IIS front and back end. **SMTP protocol logs, message tracking, the MAPI HTTP back end and POP/IMAP have no stale check**: a server whose mail logging stopped looks like a server with no mail. Before a decommissioning, check in `-Mode Status` the dates of the data and the last read of every source of the server, that protocol logging is on for the connectors, that the period covers a full business cycle, and the other roles of the server (DAG member, send and receive connectors, hybrid, load balancer).

- **Server cards** (Usage overview): real users, requests, unresolved failures, SMTP in/out, messages, protocol bars and a daily trend. Click a card for details; its dialog has one button for each view.
- **Activity by day** (Usage overview): client requests and messages per day, as two charts, each with its own scale.

### 9.1 The five views

| View (its door) | Its figure | Sub-views, in the order of the tabs |
|---|---|---|
| **Mail flow** | messages | **Overview** (five tiles: slower than 5 minutes, refused, not delivered or pending, deferred, back pressure, highest queue; one line for each server); **Mail statistics** (9.7); **Messages** (*Detailed*, 9.4); **SMTP clients** (9.3); **Queues over time** (9.8, with the size of `mail.que`) |
| **Client access** | client requests | **Overview** (sessions with failures, slow sessions, unresolved failures, requests for each hour, the protocols in use); **Protocol statistics** (one card for each protocol); **Client sessions** (*Detailed*, 9.2); **Failed and slow requests** (*Detailed*); **Users and devices** (9.3); **Operations**; **Authentication** (9.3) |
| **Usage** | servers really used | **Overview** (three tiles, the server cards, Activity by day); **Trends** (9.10); **Modern against legacy authentication** (9.10) |
| **Health** | server hours over a threshold | **Overview**; **Hour by hour**, **Counters** and **Databases** (9.11); **What the data covers** (9.9) |
| **Servers to decommission** | servers ready to remove | One screen (9.12). Shown only when `Report.DecommissionServers` lists servers |

An **Edge Transport report** has two views, **Mail flow** and **Health**, built for the perimeter (9.6).

**What every view shares.**

- **Doors.** The header holds one tile for each view, with one figure and nothing else. A click opens the view, and the open view is the filled tile. A row of buttons above the sub-views repeats the doors. With an empty `Report.DecommissionServers` there are four views and no trace of the fifth.
- **Overview tiles.** Each overview has at most six clickable tiles and two blocks. A tile says where it leads and opens that sub-view with the filter already set: for example, in Detailed reports and the Portal, **Deferred** opens **Messages** filtered on `Deferrals > 0` and sorted by Deferrals descending (in a Usage report it opens **Queues over time › Pressure indicators**, or on Edge **SMTP destinations**, most deferred first).
- **The scope bar** under the header holds the period, the server and the user, and applies to every view. In the Portal the period is the day bar (15.4). The server cards say what a narrowing does not change, and a view that a choice cannot apply to says so (for example, the user does not apply to Servers to decommission).
- **Chips.** A link that sets a filter shows it as a chip with a cross, and names it in the result line of the list. The cross removes it. A link never sets a filter that the reader cannot see.
- **Back.** After any jump, the button **Back to** (with the name of the view and of the sub-view) returns to the place and to its filters, search and sort (the page keeps the last 40 places).
- **Folding.** Blocks that are rarely the first thing to read are folded: in Mail statistics every block except the head, the six tiles and Messages per hour; in Queues over time every server card except the one in focus (or the one with the highest queue), and, in an open card, every block except the chart. A link that targets a folded block opens it.
- **Around this...** The dialog of a session, a user, a message or an SMTP client ends with the block **Around this session** (**user**, **message**, **SMTP client**): links to the other views, each of which opens a list with its filter shown as a chip (the sessions of this user, the messages sent by this address, the queues of the server at the hour of the message, the health of the server at the minute of the session). A link to Health is drawn only for a server whose counters are collected.
- **The summary** (9.9), open at the top of a report; folded in the Portal, where it is called *What this selection says*.
- **The address.** The page keeps the view and the sub-view in its address (`view=` and `tab=`); an address of 3.2 with `tab=` alone opens the right view.
- **Tabs, lists, panels.** Every list keeps its behaviour of 3.2: filters under the columns, sort, value lists, *Search all fields*, *Clear filters*, *Export view to CSV*, the result line, and in the Portal the pills **Loaded** and **Remote**.

### 9.2 Client sessions and their timeline

![Client session timeline](images/report-session-timeline.png)

One line per session: user, protocol, client, address, front-end and back-end servers, requests, failures, slow requests, latency, operations, Outlook version and mode or mobile device. The dialog shows its **timeline**: every failure (red), slow request and milestone (Connect, Provision, logon...) with its front end > back end path and duration, the back-end detail attached to the front-end request (blue), and the other successes folded together (grey). Long healthy sessions stay short, problems keep their detail.

**Click a step** of the timeline to see what the report keeps for that request (every field for a failed or slow request, or a request of `FullDetailUsers`; time, servers, status and duration for the others) and **where its raw lines are**: the front-end and back-end log files (server, folder, hourly file) with a ready-to-copy `Select-String` command (RequestId for HttpProxy, IIS and MAPI; time and command for the ActiveSync back end; time and session for IMAP/POP).

![Step detail and raw log location](images/report-session-step.png)

> [!NOTE]
> The paths are those seen by the collector: run the command from the collector (or adapt the path). Exchange deletes its logs after its own retention: an old file may be gone.

**Known limit.** A client behind a network that gives it a new public address for each connection shows one EWS session per address (OWA and Autodiscover too), because those sessions are keyed by address and client; its ActiveSync and Outlook (MAPI) sessions stay one session.

#### Devices

The engine gives every connection of an account a **device** (`DeviceRules.Compute`, `Engine.Device.cs`), once, for the report, its CSV files and the portal. The identity never crosses accounts and nothing is compared with case:

| Client | Key | Label | Identified by |
|---|---|---|---|
| ActiveSync (a device ID is logged) | account + device ID; the address does not count | `iPhone - iPhone15C2 ...5678` | ActiveSync device ID |
| Outlook (Mapi, Ews, Autodiscover, Oab, RpcHttp, Rest of one computer) | account + address + Windows or Mac + major version | `Windows PC - Outlook 16.0 - 10.2.86.239` | address + Outlook build |
| Browser (Owa, Ecp) | account + address + browser family | `Browser - Edge - 10.8.121.179` | address + user agent |
| Anything else | account + address + product of the user agent (the protocol when there is none) | `ERP-Connector - 10.7.243.105` | address + user agent |

The key is lower case; the identifier of the device is the first 12 hexadecimal characters of its SHA-256 and is the same in the files and in the portal. A computer is told apart by its address: a laptop that changes address appears as two devices, and several computers behind one address as one. The report says so under the cards (*Computers are told apart by their address.*) and every card has its *Identified by* line.

Inside one account and one report the devices are lettered **A, B, C...** by decreasing requests in the period (the rows of `access_client`, so the same letters in the report and in the portal). `Report.Devices` (default `$true`) turns the columns, the cards and the timeline off: the report is then the one of 3.1.

Where the devices are shown:

- **Clients file** (`ExchangeLogs-Clients.csv`): three columns after `Authentication`: `Device` (letter and label), `Device identifier` and `Identified by`. A client is one row per address, except an ActiveSync device, which is one row whatever its addresses (the row is never more than one device).
- **Client sessions** (`ExchangeLogs-ClientSessions.csv` and tab): `Device` and `Device identifier` after the timeline; the grid places `Device` after `User` and draws it as a chip. `user:"=alice" device:"B - "` selects the sessions of device B in Search all fields; the value list of the column lists every device.
- **Detail of an account**: a card per device (what it did by protocol, sessions or requests, failures, sign-in types with Basic in orange, servers, first and last seen, how it was identified), the 3.1 table under *Show as table*, a **timeline** with one line per device (a block per session, a red diamond when a session had failures, zoom to the period, one day or six hours, a block opens its session), and the list of the sessions with a device chip, day separators, a device filter and *Failures only*. A click on a card or on a chip filters the list and the timeline together. A Usage report has no client session: it shows the cards without the timeline.
- **Portal**: the answer of `/api/users/{id}` carries `devices` (the cards as objects) and a `Devices` column; `/api/users/{id}/timeline` answers the spans of the account (`from`, `to`, `mode`, `capped`, `zone`, `devices[]` with `spans` of start, end, failures and session ID, in seconds since 1970). Above 2,000 spans of one account the answer is `"mode": "buckets"` and each device has `buckets` of hour, sessions and failed sessions. The call reads the sessions of the account through `ix_session_user`, at most 250,000, and refuses a selection of more than 31 days. The 200-session limit of the list no longer limits the picture.

In a static report the cards and the timeline of an account are two detail columns of the users dataset (`Devices` and `Device timeline`, neither in the CSV): the page decodes them when the account is opened. The timeline of an account holds at most 2,000 spans, and the whole report 500,000, then one cell per device and hour.

### 9.3 Users, operations and SMTP clients

The detail of a **user** lists its clients and devices (which Outlook builds and mobile devices are still used) and its client sessions. **Operations** shows which operation is slow or fails, with its share of the protocol. **SMTP clients** answers "which applications, devices and servers still send mail through these servers?" before a decommissioning: address, HELO name, connectors, volume, refusals, TLS and authentication; the detail lists the transactions with their SMTP transcript. Hops between the collected Exchange servers are not listed.

The **authenticated user** is the account that Exchange logged for a successful SMTP `AUTH` of the session. It is shown beside the authentication mechanism and result, and it is not the envelope sender (`MAIL FROM`, which a client can set freely). The HELO name, the client address and the AUTH payload are never used to find it. Technical and machine identities (internal or service accounts) are not presented as human users. When the account is missing, ambiguous or cannot be proven, the report shows *Not available*; for a front-end submission, the account is matched to its back-end session by SID (11.1).
![SMTP clients](images/report-smtp-clients.png)

**Authentication types.** The **Authentication** list (Client access) answers *are the ActiveSync, EWS and Outlook clients on OAuth, and who still uses Basic or Windows authentication?* The front end (HttpProxy) logs, for every request, the authentication module that accepted it (`AuthenticationType`), successful requests included; the collector keeps it as Exchange wrote it and the report maps it to a type when it is read. One row per protocol and type: users, clients (user × user agent × device), devices, requests, failures, active days, first and last seen, servers, and whether the protocol supports OAuth at all; click a row for its users and devices. The same type is in the **Authentication** column of the Users, Clients and Client sessions tables (a session that used two types shows both, most requests first; a user or a client shows its types in a fixed order: OAuth, Negotiate, Kerberos, NTLM, Basic, Forms, Certificate, ADFS, Anonymous, a token shown as logged, Unknown last), in the clients and devices of a user, and in the tile **Users on legacy authentication** of the Usage overview, which opens the comparison of modern and legacy authentication (9.10). The e-mail of a report has the same figures, and the Detailed report lists **Users on Basic authentication** among its main problems, one row per protocol.

Seen in production captures and public samples: `Negotiate`, `Basic`, `FBA`, `OAuth`. The other spellings of the table are accepted in case Exchange writes them; a token the table does not name is shown as logged and counted as not OAuth.

| Logged token | Type | Meaning |
|---|---|---|
| `OAuth`, `Bearer`, `OAuth2` | **OAuth** | A token: hybrid modern authentication, or on-premises modern authentication with AD FS. |
| `Negotiate` | **Negotiate** | Windows authentication, Kerberos or NTLM: the log does not say which. |
| `Kerberos` | **Kerberos** | Windows authentication, Kerberos named by Exchange. |
| `NTLM` | **NTLM** | Windows authentication, NTLM named by Exchange. |
| `Basic`, `LiveIdBasic` | **Basic** | User name and password with every request. |
| `FBA`, `Forms` | **Forms** | The OWA/ECP logon page (forms-based authentication). |
| `Certificate`, `CertificateAuth`, `ClientCertificate` | **Certificate** | Certificate-based authentication. |
| `Adfs` | **ADFS** | Claims-based authentication through AD FS (OWA, ECP). |
| `Anonymous` | **Anonymous** | No user authenticated. |
| *(empty)* | **Unknown** | No type recorded: rows aggregated before 3.0, IMAP4 and POP3 (no HTTP authentication), logons rejected by IIS, or a HttpProxy line whose column was empty. |
| any other | *as logged* | A token Exchange wrote that the table above does not name: shown as it is, counted as not OAuth. |

**Accounts logged as a SID.** When someone signs in with a token (OAuth), Exchange writes the account in its logs as a security identifier (SID, `S-1-5-21-...`) instead of a name. The same person signing in with a password, or to OWA, is written as `DOMAIN\sam`. Without help, one person would be two users: in the Users table, in the client sessions and in the figures of authentication. The collector puts the two together using the logs alone (no directory, LDAP or Exchange cmdlet is used). It looks for log lines that show which name goes with a SID; such a line is called *evidence*:

| Evidence | Where | What it shows | When it is enough |
|---|---|---|---|
| **anchor** | HttpProxy lines of ActiveSync, OWA and ECP | A signed-in name (`IsAuthenticated`) whose own mailbox is given as `Sid~<sid>`. On these protocols that mailbox is always the caller's own (OWA and ECP opening another mailbox, `/owa/<address>/`, are left out). | At once. |
| **mapi-backend** | MAPI back end (`Logging\MapiHttp\Mailbox`) | The `UPN` the back end logs for the same Outlook window (same day, address, mailbox and client instance) that the front end logged under the SID. | When it is seen on two different days, or when `Collection.IdentityMapFile` names the same account. Lines without a client instance or a mailbox are not used. |
| **eas-mailbox** | ActiveSync back end (`W3SVC2`) | On a token request the back end writes the SID as the user of the line and, in its `Log=` parameter, the address of the mailbox it opened (`SmtpAdrs`). ActiveSync only opens the caller's own mailbox, and the server writes both values on one line. The `User=` the client puts in the URL is not used: the client writes it and it can be wrong. | At once, but it ranks after **anchor** and **mapi-backend**: it is used only when neither names the SID, and only when every line gives the same address (one address, else the SID stays as it is). It never makes a SID ambiguous against them. |
| **ews-backend** | EWS back end (`Logging\Ews`, `Sources.EwsBackEnd`) | The EWS back end writes every request again, with the same `RequestId` as the front-end line, and the user as an address (`AuthenticatedUser`). A SID whose token request has the same `RequestId` as a back-end line that names a user is paired with that address. The `Smtp~` anchor of the front-end line is not used: it is the mailbox the request targets, not the caller. A line of an application token (no user) and a line of a request made for another mailbox (`ImpersonatedUser` differs from the user) name nobody and are not used. | The same as **eas-mailbox**, and the two together: after **anchor** and **mapi-backend**, only when every line of both gives the same address, never ambiguous against the stronger kinds. |
| **file** | `Collection.IdentityMapFile` | A name you write for a SID. | Only when no log line names the SID. |

Three rules keep this safe:

1. **Everything must agree.** All the evidence of a SID must name the same account (same name, and same domain when both have one). If two lines name two people, of the same kind or of two kinds, the SID is **ambiguous**: nothing is merged and its requests stay under the SID. The mapping file never overrides **anchor** and **mapi-backend**: an entry they contradict is ignored and reported. It does win over **eas-mailbox** and **ews-backend**, without a report.
2. **A collection decides at its end.** During a collection, only the SIDs that were already resolved when it started are written under their account. The evidence it reads takes effect when every file has been read: the requests it wrote under a SID are then renamed. So the result does not depend on the order in which the files are read or on the number of threads.
3. **A merge is final.** Merging adds the SID's rows to the account's, by the collector's own rules (daily figures added, client rows merged, client sessions that overlap joined into one), together with the `sam` and `sam@suffix` rows of that account. If a later collection makes the SID ambiguous, the rows already merged stay with the account; the new requests stay under the SID; the log and `-Mode Status` name the account so that you can check it. The one move after a merge is from an **eas-mailbox** or **ews-backend** address to the account that stronger evidence names for the same SID (below).

**What an eas-mailbox or ews-backend SID becomes.** An SMTP local part is often not the account name (`first.last@` against `flast`), so the address is not turned into an account. The SID becomes the address as logged, in lower case; its requests merge only with the rows already stored under exactly that address, never with a `DOMAIN\sam` account that happens to share the local part. When **anchor** or **mapi-backend** evidence later names the account, the rows merged with the address move to that account. An address is read only when it is well formed (ASCII letters, digits and `. _ + ' -`, a dotted domain); anything else gives no evidence. A SID that stays under a token only keeps the **unresolved SID** pill, and the way out is still `Collection.IdentityMapFile`.

A SID resolved to a system account (`Noise.SystemUserPatterns`) has its requests removed as noise. A SID named before any of its token requests is **paired in advance**: nothing needs renaming, its later requests are written under the account directly, and its row in the **Identifiers** table reads *resolved (paired in advance)*. ActiveSync gives two **hints**, shown in the **Identifiers** table of the user but never used to merge: the account the device reports (`User=`), and the account the ActiveSync back end (`W3SVC2`) logs for a device seen under the SID (`eas-backend:`; the back end logs a token request under the SID itself, so that name comes from password requests of the same device, which may be another person's).

When SIDs were stored before any evidence was gathered (`ResolveSids = $false`, or a database collected by a build without it), the collector reads the ActiveSync, OWA and ECP HttpProxy lines already collected once more, for their evidence only: at most `Collection.EvidenceRescanMBPerRun` per collection, continued by the next ones until every file is done or every stored SID is resolved. Only the files of configured servers are read, and the files of a server whose log folder the listing did not find wait for a collection that finds it. A database that never had a SID marks this as done at its first collection. A second, versioned scan does the same for the ActiveSync back-end files already collected, for the address only (metadata `identity_evidence_scan_eas`, the version of the scan completed), with what the first scan leaves of the same `Collection.EvidenceRescanMBPerRun`; a database collected before this scan existed runs it once.

**How the EWS back-end log is read.** The join needs the front-end request, so the log is read in the collection that reads the front-end line, for evidence only: nothing of it is stored but the address it names. While the HttpProxy files are applied, the collector keeps the `RequestId` of the EWS requests made under a bearer token by a SID that still needs evidence (at most 100 per SID and 200,000 in all, in memory); the files of `Logging\Ews` are parsed once every HttpProxy file is applied, against that list. A file is read only when the list has a request, and at most `Collection.EwsEvidenceMBPerRun` per collection (default 512); what the budget leaves is passed over, with a warning in the collection log, because the lines of a request can be joined in the collection that reads its front-end line only. A file that is not read is passed over as well (its read position moves to the end of its last complete line, its header is kept), so that the folder is not listed again and again and the lines written later are read when a request needs them. Nothing re-reads the EWS files already collected: a SID stored by an earlier version is resolved by the first new requests that name it. A request whose front-end line and back-end line fall in two collections is not joined; a SID with several requests is not affected. `Sources.EwsBackEnd = 'Never'` (or `Collection.ResolveSids = $false`) reads nothing. The `RequestId` is a GUID in both logs; a value that is not one is not used. Like the addresses of the ActiveSync back end, a user is read only when it is a well-formed address.

A SID that nothing names stays a SID, marked **unresolved SID** in the tables. The **Identifiers** table of the user shows its status, its evidence and its hints; one line of `Collection.IdentityMapFile` names it. In practice, an account that uses ActiveSync with a token (OAuth) resolves to the address the ActiveSync back end logs for it (**eas-mailbox**) as long as that back-end log is collected; it becomes its `DOMAIN\sam` account when it signs in once to OWA, ECP or ActiveSync with a password (that gives anchor evidence), or when Outlook on MAPI names it on two days. An account that uses EWS only, with a token (OAuth), resolves the same way to the address the EWS back end logs for its requests (**ews-backend**) while `Logging\Ews` is collected. An account that no log names this way (an application token without a user, requests made for another mailbox, no back-end log collected, no Outlook on MAPI and no password sign-in) may therefore stay a SID: `Collection.IdentityMapFile` (6.4) maps it to its account. `-Mode Status` counts the resolved SIDs, the SIDs paired in advance, and lists the unresolved and ambiguous ones with their hints, the back-end name that waits for a second day, and the account a SID no longer resolved was merged with.

**OAuth possible** follows Microsoft's table of the protocols that support (hybrid) modern authentication ([Configure Exchange Server to use Hybrid Modern Authentication](https://learn.microsoft.com/en-us/microsoft-365/enterprise/configure-exchange-server-for-hybrid-modern-authentication)): *Yes* for MAPI over HTTP (`Mapi`), EWS, ActiveSync (`Eas`), OWA, ECP and OAB (the table) and for Autodiscover (the same page configures OAuth on its virtual directory); *No* for Outlook Anywhere (`RpcHttp`: move those clients to MAPI over HTTP), IMAP4 and POP3; blank for the protocols the table does not name (REST, remote PowerShell). A user or a device that used two types in the period is counted once under each (the Users table shows both types on one row, so nobody is listed twice there). Rows aggregated before 3.0 have no type and stay *Unknown* until the retention removes them; nothing is back-filled.

### 9.4 Messages

![Message route](images/report-message-route.png)

The **Messages** tab keeps one line per message; the **Result** column gives its final result as a short pill (*Delivered*, *Sent to next hop*, *Sent to Edge*, *No later event*, *Pending*, *Not delivered*, *Not sent, by design*, *Refused (SMTP)*) followed by one sentence; a small mark in the row says when the tool is not sure (9.5; 11.1 explains what the logs must show). Mail refused during the SMTP conversation (relay denied, unknown recipient: no Message-ID) has its own line.

The last column, **Deferrals**, says how many times the message was delayed (a delay is a `DEFER` event: the server could not deliver it yet and will try again). The count is made at collection and stored with the message (`message_rollup.defers`); the upgrade to schema 15 counts the messages that were already stored (11.2). A message that was delayed and then delivered keeps its result, *Delivered*, and its count: a result is never replaced by *Deferred*. The tile **Deferred** of the Mail flow overview opens the Pressure indicators of Queues over time for the server with the most deferrals; sort Messages by **Deferrals** to list the messages themselves. The step of the route that shows the delay says *Tried n times over a duration*, with a link to **Deferrals per hour** of the queue (an estimate from the logs, 9.8).

The dialog of a message reads from top to bottom:

1. **The headline**, with the pill and the sentence of the message, and the time of the first event and of the end of the route.
2. **The final result for each recipient**: the pill and the detail line of each one, with the server that holds the proof. The members of a distribution list are not recipients: they are in the step that expanded it.
3. **What happened, step by step**: one block per server, in the order the message travelled, each headed by the sentence that says which server received the message and from where. Each step is one plain sentence with its time and a mark (done, problem, waiting, unknown); a second muted line gives the reason or the consequence. A series of deferrals is one step that tells how many tries over how long, the reason in words and what ended it (*Then delivered at ...*, *Still waiting at the end of the logs*). A distribution list is one step that says how many mailboxes it reached on which server; **show them** lists the members (500 at most, the total is shown). A dashed block stands for a server that is not collected or outside your organization: the end of the route is there, and the tool says no more. A message sent several times with one Message-ID has one frame per sending.
4. **Show technical details** reveals, under each sentence, the events, sources, status codes and identifiers it summarises, and the events folded because they only describe the machinery of Exchange (agents, notifications). The choice is remembered by the browser. An SMTP conversation that carried a step is in the technical details of that step.
5. **Is it one message?** The Message-ID, the number of sendings, the servers that saw it, and a banner for each doubt of the result model (several sendings, different messages, not sure, contradictory events, a recipient list cut in storage) and for the report of a message that was not delivered (*Open it* goes to that message).

Below come the standard facts of the row, the SMTP transcripts, and the **route as logged** (every tracking event and SMTP session, in order, on every server, each SMTP session with its authenticated user, distinct from its sender), folded. The CSV keeps the `Route` column as it was.

The sentences are not in the code of the page: they are in `Report.reasons.json` (`events`, `codes`, `results.marks`), so that the page, the CSV and this guide use one wording. A sentence never holds the name of an Exchange event; an event the tool does not know is shown under its own name, counted, and never changes a result; a status code that the file does not know is shown as logged. A rejection text written by Exchange or an administrator is quoted as such (*Reason given by the server*) and shown as text, never as markup. The report carries, for each message, only the compact data of its events (`Engine.Chronology.cs`, from the ordering of the route in `RouteBuilder`, `Engine.ReportRoute.cs`): codes, times, and servers, addresses and texts as indexes into one table per message, with the facts that only the engine can establish. It is in the detail blocks of the message, not in the list. The sentences are composed by the page (`Report.module.chronology.js`, the same function in a static report and in the portal) when the message is opened; if the data of a message cannot be written or read, that message keeps its route and the report goes on. The free-text search of the list does not read the sentences of the chronology: it reads the result, the status and the recipient results of the message. Long host names are cut in the sentences and the full value is in the technical details and in the hover text.

### 9.5 Statuses

| Client access | Meaning |
|---|---|
| `Success` / `ClientError` / `ServerError` | HTTP status 1xx–3xx / 4xx / 5xx of the request. |
| **Recovered** (`Recovered after`) | A success of the same user and protocol followed within the recovery window. |
| **Recovered later** | A success came later the same (or next) day. |
| **Unresolved** | No success afterwards: the user really had a problem. |
| **Slow** (`Slow success`) | Successful, but slower than `SlowRequestMs` (long-polling requests excluded). |

| Client session | Meaning |
|---|---|
| OK / OK (slow) | No failure (some slow requests). |
| Recovered | Failures (HTTP, MAPI or ActiveSync status), then the session ended with successes: e.g. 401.1 wrong password then the right one, `DeviceNotProvisioned` then provisioning. |
| Intermittent errors | At least 3 failures spread over more than the recovery window, after a first success. |
| Failed at end | The last request of the session failed. |
| Failed | No success at all. |

**Known limit.** HttpProxy does not log which EWS operation a request is, so the long waits of EWS streaming notifications cannot be told apart: they count as slow requests and can make a session *OK (slow)*.

**Message results.** A message row has one **final result**: a pill (the *Status* column, filtered by the *Family* column) and a sentence (the *Result* column). The pill is a function of the result code, the sentence adds the facts of the logs. The result follows the last known state of each recipient, read in travel order, inside the latest *sending* of the Message-ID; a delay that ended is not a result ("Delivered after a delay of 40 min (3 retries)").

| Pill (family) | Code | Meaning |
|---|---|---|
| Delivered | 100 | `DELIVER` on a collected server (the folder is named when a mailbox rule moved the item). |
| Delivered | 101 | `DUPLICATEDELIVER` alone: the recipient already had it. After a `DELIVER` the delivery stays. |
| Sent to next hop | 200 | The last event is a `SEND` or `SENDEXTERNAL` to a server whose logs are not collected, with no proof that it left the organization. The sentence names the host and the connector, and that its logs are not collected. |
| Sent to next hop | 201 | The same, proved to leave the organization: a `SENDEXTERNAL` through a connector that is not internal, accepted (`2xx`) by the remote server, for a recipient whose domain is not yours. The sentence says "outside the organization". This is what 3.1 called *Sent to external*. |
| Sent to next hop | 202 | The same through the hybrid connector (`Outbound to Office 365 - …`): Exchange Online. |
| Sent to Edge | 210 | The next hop is certainly an Edge Transport server: its name or address is an Edge server recorded by Discover. Never decided from a host name, a role or the `EdgeSync` connector alone; without a Discover snapshot the result is 200. When the Edge's logs are collected, the route goes on there and the Edge's own last event decides. |
| No later event | 300 | Handed to a collected server that has no event for the message. |
| No later event | 301 | Received, nothing after it, and the message is older than `Collection.MessageExpiryHours`, or the server's logs say nothing more. |
| Pending | 400 / 401 / 402 | Delayed in a queue (last `DEFER`), waiting for a moderator, or received less than five minutes before the end of the logs of its server. The sentence always carries "at the end of the logs" and its time (the last line read of that server's message tracking). Past the expiry time the result is 301. |
| Not delivered | 500 | `FAIL` with `TRANSPORT.RULES…`: rejected by a transport rule (the rule identifier when `custom-data` names it, its name when Discover knows it, the text of the rule quoted). |
| Not delivered | 501 | `FAIL` with a `5xx` answer of the next host (an outbound connector, a host that is not a server of the organization). |
| Not delivered | 502 / 503 / 504 | Recipient not found; mailbox full; not allowed (`RESOLVER.RST…`, `5.7.133`, size codes). |
| Not delivered | 505 | `FAIL` with `4.4.7` / `QUEUE.Expired`: expired after the retries. |
| Not delivered | 506 / 507 | `MODERATORREJECT`; `MODERATIONEXPIRE` and `MODERATORSALLNDR` (the approval expired). |
| Not delivered | 508 | `DROP` that is neither a list expansion nor a suppression: deleted by a transport rule or agent. |
| Not delivered | 509 / 599 | `POISONMESSAGE`; any other `FAIL`, `BADMAIL`, `SUBMITFAIL`, `RESUBMITFAIL`. |
| Not sent, by design | 600 | The suppression codes (`RESOLVER.OOF…`, `RESOLVER.MSGTYPE.AF/AR`, `RESOLVER.MER.Suppressed`), or a distribution list that expanded to nobody. |
| Refused (SMTP) | 700 / 701 / 702 | Mail refused (`5xx`), asked to try again (`4xx`), or left before the data, during the SMTP conversation: no Message-ID, no tracking event. |
| *(no pill)* | 800 / 801 / 802 | A distribution list replaced by its members, an address replaced by another, a redirection: shown, never counted as a recipient. |

The message's pill is the one of its worst recipient: Not delivered, then Pending, No later event, Sent to next hop (or Edge), Delivered, Not sent by design. The sentence says it with counts: "Not delivered to 1 of 34: rejected by a transport rule. 32 delivered, 1 sent to next hop." A list is one line with the roll-up of its members. An unknown event name is shown in the route, counted (`UnknownEvents`) and never changes a result.

**Precedence, per recipient, inside one sending.** (1) Events are read in travel order. (2) A terminal event closes the recipient: delivered, any Not delivered result, not sent by design. (3) Before a terminal event, the latest non-terminal state is kept: received, delayed, handed to a server, waiting for a moderator. (4) After a terminal event only another terminal event changes the result; the message is then marked *ContradictoryEvents* (a `DUPLICATEDELIVER` after a `DELIVER` is not a contradiction). (5) A hand-off is qualified last, when every server of the journey is known: a collected server continues the route, an Edge that is collected continues it too. **Honesty.** *Delivered* only with a delivery event on a collected server, never from the absence of a failure or of a non-delivery report. A `SEND` to a host that is not collected is never *outside* without the proof of 201. Text written by Exchange or by an administrator (a rule's rejection, a remote answer) is quoted as "Reason given by the rule / by the server". An object that Discover knew but the latest snapshot does not shows its last known name "as known on {date}".

**Sendings.** One Message-ID is one row; a *sending* is one entry into the organization and everything that follows from it. Sendings are separated by the network message identifier (`network_id`: Exchange keeps it across its own copies and renews it when a message enters again); without identifiers, a new entry (a mailbox submission, or an SMTP receipt that is not the hop of a collected server) starts a sending only when every recipient of the previous one had its end, and otherwise the events are read as one sending with the mark *NotSure*. Results, counts and times are per sending and never added; the row shows the latest sending and says "Sent 3 times with this identifier: the latest sending is shown". Only the 20 latest sendings keep their recipient lines (500 lines each, lists and failures first).

| Mark (column *Marks*) | Meaning |
|---|---|
| `SeveralSendings`, `DifferentMessages` | More than one sending; the sendings differ by sender, by subject, or their sizes differ by more than ten times (an application that reuses one Message-ID). |
| `NotSure` | The sendings could not be separated (no identifier, overlapping in time). |
| `ContradictoryEvents` | A recipient has two different ends in one sending. |
| `CutInStorage` | The recipient list (8,000 characters) or the status text (2,000) reached its stored limit: counts then come from the recipient count of the server. |
| `SmtpLinkedIgnoringCase` | An SMTP session was linked to the message although its Message-ID differs by letter case, because exactly one message of the period can own it. Sessions are linked by the exact text first. |
| `NonDeliveryReport`, `DelayReport`, `JournalReport`, `ApprovalRequest` | A message made by the system (a report that names its original in `reference`, sent by the postmaster; the journaling agent; the approval agent), so that statistics can leave it out. |
| `HasReport` | A report about this message exists (its `DSN` event); *Reported by* holds the report's Message-ID, and the report's *Report of* holds the original's: the two rows are linked, never merged. |

The Messages dataset keeps its 3.1 columns in place and appends **Result**, **Family**, **Result code**, **Sendings**, **Marks**, **Status (3.1)**, **Recipient results** (JSON, page only: one object per recipient of the latest sending with `address`, `code`, `detail` (left out when it is the standard sentence of the code), `when`, `where` and `memberOf`), **Report of** and **Reported by**. *Status* is the final result; *Status (3.1)* holds the word of the earlier rules for one more version (a saved CSV filter on *Handed off outside collection* or *Partially failed* must be updated). The words and sentences are in `Report.reasons.json` (the page) and in the engine (the CSV), which a test keeps equal.

**The stored result of a message.** `message_rollup` keeps the result of every tracked message in four columns, written by the reconciliation with the same model the report uses (`ResultModel.ClassifyJourney`): `family` (1 delivered, 2 sent to next hop, 3 no later event, 4 pending, 5 not delivered, 6 not sent by design, 7 refused (SMTP)), `result` (the code of the result), `sendings` (the number of sendings of the Message-ID) and `marks` (the doubt marks and the system-message types). `status` keeps the word of the earlier rules (*Status (3.1)* in the report). A message that has SMTP rows and no tracking event has the family of its status and the code of its SMTP outcome; mail refused before a Message-ID exists is family 7 with the code 700, 701 or 702. The portal list carries the columns *Family*, *Result code*, *Sendings* and *Marks* from the stored row, the page draws the pill from the result code, and a filter on *Family* accepts the family labels: no list, count or value list recomputes a result.

**What the result reads besides the events.** The stored result is computed from the events of the Message-ID, with the proof rules and the collected servers of the database (`mailflow_*` metadata), the latest Discover snapshot, the last line read of the tracking log of each server (the end of the logs) and the expiry time of a waiting message (`Collection.MessageExpiryHours`, 48 hours when the host never sets it). Each reconciliation compares that context with the one the stored rows were written with (metadata `result_context`) and queues the rows it can change: the waiting messages that the end of the logs has moved past their *in progress* minutes or their expiry time, the hand-offs when the set of collected servers or the Discover snapshot changed, and the waiting and unfinished messages when the expiry time changed. The same call drains the queue; the portal answers `RollupPending` until it is empty. Not stored, because only the report knows them: the link of a message to the report that names it as its original (*Reported by* from another message), the mark `SmtpLinkedIgnoringCase`, and the events without a Message-ID that the report attaches to a journey by server and internal number; the report can therefore differ from the portal for those messages.

**Verification.** `VerifyServeRollups` and the copy verification of `Database-Storage` recompute the four columns of every row from its events, with the context the database holds, and refuse a row that differs (`InvalidServeRollup`; for a copy, `InvalidMessageResults`). The upgrade to schema 14 computes every row in place (`metadata.schema14_recompute`, 11.2), and can be resumed.

**Status (3.1)**, the rules before 3.2:

| Message | Meaning |
|---|---|
| Delivered | Every recipient has a `DELIVER` event in a collected mailbox server. |
| Sent to external | Every recipient that was not suppressed was handed to a mail server outside your organization (internet, partner), which accepted it. |
| Delivered and sent to external | Some recipients have a `DELIVER` event; every other one was accepted by a mail server outside your organization. |
| Delivered and handed off | Some recipients have a `DELIVER` event; the others were handed over to a server the tool does not collect, or that the logs do not prove to be outside your organization. |
| Handed off outside collection | Every recipient was handed over to a server whose logs are not collected, or that the logs do not prove to be outside your organization. |
| Suppressed (by design) | Exchange chose not to deliver. |
| Failed / Partially failed | `FAIL` for all / some recipients. |
| Deferred | Last event `DEFER`: still in a queue. |
| Dropped | `DROP` (transport rule, malware…). |
| In transit | Received, nothing final yet (or the next server is not collected). |
| Rejected (SMTP) / Deferred (SMTP) / Not completed (SMTP) | Refused (`5xx` / `4xx`) during the SMTP conversation, or the client left before the data. |

After a recipient the page writes its pill in brackets, except for *Delivered*; *(Expanded)*, *(Resolved)* and *(Redirected)* follow a list or an address that was replaced. Versions before 3.0 wrote *Relayed*, *Delivered and relayed* and *(Sent)*. The route is in travel order, grouped by **submission** (a message entering the organization from a client, a rule, a forward or a list expansion starts one; the CSV shows `| submission n`), with milliseconds; agent steps are folded, a `SEND` then `DELIVER` of the same hop is one step, repeated `DEFER` events are one step `×n`. A stored SMTP transcript is the one transaction with the opening and closing of its session; earlier transactions of the session are a one-line marker.

| SMTP transaction | Meaning |
|---|---|
| Accepted / Sent | `2xx` after the data. |
| Rejected / Deferred | `5xx` / `4xx` (during `RCPT` or after the data). |
| Incomplete | The session ended before the data. |

| Identity evidence (SMTP) | Meaning |
|---|---|
| Direct server log | The authenticated user was read from the server's own log of the session. |
| Front end proxy | Read from the mailbox server's proxy line, matched to the front-end session by SID. |
| Not applicable | No `AUTH` in the session: the mechanism shows *None*. |
| Missing | No account proven for this session: shown as *Not available*. |
| Ambiguous | Conflicting or several candidate accounts: none shown. |
| Legacy | Stored before the authenticated user was collected: not back-filled, shown as *Not available*. |

### 9.6 Edge Transport report

When **every server of the report is an Edge Transport server** (an Edge's own tool folder, or `-Server EDGE01`), the report is an **Edge Transport report**: **two views** built for the perimeter, **Mail flow** and **Health**, with no Client access or Usage view (and **Servers to decommission** when listed). Its title is *Edge Transport mail flow* (unless `Report.Title` was changed) and its folder `<FilePrefix>_Edge<Type>_…`.

```cards
chart | Mail flow overview | Six tiles: **Received from the Internet**, **Sent to the Internet**, **Refused during SMTP** (neutral tone: refusing unwanted mail is normal at the perimeter), **Deferred** (opens Messages filtered on `Deferrals > 0`, sorted by Deferrals descending in Detailed reports and the Portal; SMTP destinations in Usage), **Slower than 5 min** (arrival on Edge to hand-over) and **Back pressure**. Followed by **By server** (received, refused, sent, message failures, active days, last activity) and **Activity by day** (received from the Internet vs sent to the Internet).
mail | Mail statistics, Messages & SMTP | **Mail statistics** puts the perimeter blocks first (**At the perimeter**: *Why mail was refused or deferred* with **Refused by**, *TLS*, *Top sending hosts*, *Top destinations*, *By server and connector*; then **The messages**: *Top domains*, *Delivery time*, *Message size*). **Messages** (Detailed and Portal) shows each message through the Edge (*Sent to next hop* counts as delivered for delivery time because an Edge never delivers to a mailbox). **SMTP clients** and **SMTP destinations** add a grid-only **Side** column (*Internet* or *Your organization*). **Queues over time** uses measured queue history from performance counters when collected (9.8).
activity | Health | **Overview** with six Edge tiles (*Servers within thresholds*, *Counters over a threshold*, *Processor*, *Memory in use*, *Slowest disk writes*, and *Least free space, queue database volume*, which opens that server's queue database card in Mail flow), **Hour by hour**, **Counters** (the transport and machine counters of the Edge role, 16 published thresholds) and **What the data covers**. No **Databases** tab.
server | Decommission, mixed org & Portal | Listed Edge servers in `Report.DecommissionServers` get **Servers to decommission** with two perimeter lines (**Mail from the Internet** and **Mail from your organization**) plus **Logs**. A **mixed organisation** (Mailbox + Edge servers) stays in the Mailbox layout: Edge servers appear in **Mail flow** and **Health**, are omitted from **Client access** and **Usage**, and get **SMTP destinations**. The **Portal** adopts the Edge structure when the database holds only Edge servers, with no User filter in the scope bar.
```

![Edge Transport report — Mail flow overview (generated demonstration logs)](images/edge-mail-flow.png)

![Edge Transport report — Health overview (generated demonstration logs)](images/edge-health.png)

### 9.7 Mail statistics

The **Mail statistics** tab (before *Messages*, in Usage, Detailed and Edge reports and in the portal) is a panel, not a table: six tiles, a chart of the messages per hour, the delivery time and the size of the messages, the connectors, the TLS versions, the domains, the relays and the reasons of refusals. It shows counts, shares, durations, sizes, connector names and domains, and no mailbox address (the option `Report.MailStatistics.TopAddresses` adds two lists of addresses; it is off by default). The same figures are in three CSV files (chapter 10). `Report.MailStatistics.Enabled` turns the tab and the files off; a report filtered on users does not build them.

**What is counted.**

| Figure | Definition |
|---|---|
| Messages | The tracked messages of the period (a message with at least one tracking event), in the hour of their last event, as the Messages list takes its period. A message is attributed to the server of its first event. |
| Delivery time | First to last event of a *Delivered* message on the collected servers; mail handed to a server outside the collection stops at the hand-off. Messages the system generated (reports, journal copies, approval requests) are left out of the delivery time and the size, not of the count. |
| Transactions | The `MAIL FROM` commands that reached a result, from the SMTP clients. It is the historical figure; it is never called a connection. |
| Connections | Every SMTP connection, with or without mail, counted since the database was upgraded to schema 14 (`smtp_connection_hour`); empty before. |
| Sessions with mail | The distinct SMTP sessions that carried a message. Not read when the period holds more than the transaction limit of the portal. |
| TLS | The share of transactions with a TLS protocol (or `STARTTLS` without its version); the cipher and key exchange are recorded from the upgrade on (`smtp_tls_hour`). TLS 1.0, 1.1 and SSL are marked. |
| Relays | The internal machines that send through a Receive connector: a private address, or your own domain in the HELO name. The column *To outside* is the share of their messages that left the organization. |
| Domains | One count per message and domain, in lower case and in the ASCII form of an international domain. A domain below `Report.MailStatistics.MinDomainMessages` is folded into the other domains; at most `Report.MailStatistics.MaxDomains` domains are counted (the counters are bounded by `Report.MemoryBudgetMB`) and the page says when they are full. |

**Distributions.** The delivery times and the sizes are counted in fixed classes (the bounds of `StatClasses`: 1, 2, 5, 10, 30 and 60 s, 5 and 15 min, 1 h; 10 KB, 100 KB, 1, 10 and 25 MB); a value on a bound is in the class that starts there. The median and the 95th percentile are exact (nearest rank of the sorted values) up to one million messages in a report and 100,000 in the portal, and interpolated inside their class above; the page says which.

**Hourly tables.** `mail_stat_hour` (messages per UTC hour, server, direction, result family, delivery class and size class) and `smtp_tls_hour` are derived tables with their queues (`mail_stat_dirty`, `smtp_tls_dirty`). A refresh counts again the hours of the queued rows from the rows, never adds and subtracts; many queued rows are rebuilt in one pass; the recomputation of an upgrade leaves its rows queued until its last chunk. Both tables equal their recomputation (`Database-Storage` verifies them on a copy). The portal answers 503 `MailStatPending` while a queue is not empty; a report reads the rows instead. `mail_domain_hour` holds the sender and recipient domains per hour of the last event; the collection fills it from the newest hour back, a little at each run (an upgrade fills all of it), and a report or the portal reads the whole hours from it and the rest of the period from the rows, with the same figures.

**Portal.** `GET /api/smtp/statistics` takes the parameters of every selection and `direction` (`Inbound`, `Outbound`, `Internal`; `Receive`, `Send` and the log spellings are accepted, in any case), refuses more than 31 days, and answers `available: false` for a user filter. Above 300,000 messages the domains are not listed and the page offers a report for the period. The description of the report carries the tiles only.

### 9.8 Queues over time

The tab **Queues over time** shows how full the queues of each server were over days, weeks and months. It is not a real-time view: it is built from what the servers wrote to their logs, aggregated at each collection into small tables (`queue_stat_5m`, `queue_stat_hour`, `queue_nexthop_hour`, `transport_episode`), so it keeps its history beyond the 7 days the servers keep their own logs. The tab is on when `Report.Queues` is `$true` and the sources `QueueLog` and `ConnectivityLog` are on (6.2).

**Where the figures come from**

| Figure | Source | What it is |
|---|---|---|
| Queue length per minute (total and poison messages) | Queue log, `SUMMARY` rows | Measured by the Transport service itself: exact, one value per minute. Stored per 5 minutes (35 days) and per hour (400 days) as a count, a sum, a minimum, a maximum and a histogram, never as samples. |
| Submission queue, largest delivery queue, largest deferred queue | Queue log, `QUEUE` rows | Measured when a queue holds messages. Only the maximum is meaningful: the log does not say how often these rows are written. |
| Service starts | Queue log (`START`) and connectivity log (`service started`) | Ticks on the chart. |
| Next hops: connections, failures, messages, bytes, longest queue when a connection started | Connectivity log | Measured, but only when a connection opens: no figure while nothing connects. Per server and hour, the 50 busiest next hops and one row for the others. |
| Deferrals, 95th percentile of the time in server, answers `452 4.3.1` (back pressure) | Message tracking and SMTP rows already stored | **Estimates**, drawn apart and labelled. Time in server (first `RECEIVE` or `SUBMIT` to the last `SEND`, `DELIVER`, `FAIL` or `DROP` of a message on that server) is read for the last 7 days of the period only. Answers less than 10 minutes apart form one back-pressure episode. They cover the detail retention of the stored events, not 400 days. |

The back pressure of a server whose performance counters are collected is **measured** for any hour where counter 13 exceeded 0, and estimated from `452 4.3.1` answers when the counter stayed 0 (9.11); the pill of the card says *Measured* or *Estimate* for its queue lengths, and the indicators, the bands and the tile say which source they use. On an Edge Transport server (which writes no queue log), performance counters (`Sources.PerformanceCounters`, source 5) feed the measured queue history with precedence **queue log > performance counters > daily performance log**, never mixed in one hour. A server without any of those measured queue sources shows *No queue measurement for this server* with the reason, and its estimates and next hops when it has some; it never shows an empty chart that would read as "zero messages".

**Views.** Queues over time (hourly average, maximum and 95th percentile, back-pressure episodes shaded, service starts as ticks, mail handled per hour behind; the 5-minute figures for a period of 3 days or less), Profiles (the typical week, hour of the day by day of the week; the days with the median of the last 7), Peaks (the hours with the highest queue, the minutes above the level the period exceeds 5 % of the time, from the hour's histogram, so about), Destinations, Pressure indicators, and, in the card of each server, the block **Queue database (`mail.que`)**: its size at each collection and the free space of its volume, from the sizes of 6.2, which need no counter. Each hour of Peaks also links to the messages of that hour. A period longer than about 4,000 hours is merged into steps of several hours. In a server card the chart is open first and the other blocks are folded; only one card is open at first.

**Description and portal.** The description of the report carries `ext.queues`; the portal answers `GET /api/queues` with the same object for the selected period (and server), built by the same code. Times are report-time-zone wall-clock seconds.

**Limits and safeguards.** The logs are read by column name; an event id or a column this version does not know is counted as noise and named once in the collection log. A file read again from its start adds nothing that was already added. Figures above 100 million, negative or missing counts are noise. Next-hop names are text taken from the logs: they are drawn as text, with control characters replaced and at most 200 characters.

**Performance logs (opt-in, `Sources.PerformanceLog`, off by default).** Exchange writes its performance counters to one binary file per day and per service start, `ExchangeDiagnosticsDailyPerformanceLog_<MMddHHmm>.blg`, in `Logging\Diagnostics\DailyPerformanceLogs` (kept 7 days or 5 GB). When the source is on, the collection reads those files for the sixteen counters below and stores them as source 2 of the queue tables (5-minute and hourly aggregates, never samples). On an Edge Transport server, performance counters (`Sources.PerformanceCounters`, source 5) also feed the measured queue history and take precedence over `.blg`; `PerformanceLog` remains available when counters are not collected and adds the internal, external, retry and unreachable queues and the back-pressure time.

| What is read | Counters (object `MSExchangeTransport Queues`, instance `_total` only; and `MSExchangeTransport ResourceThrottling`) |
|---|---|
| 12 queue lengths | Submission, poison, unreachable, internal and external aggregate delivery, internal and external largest delivery, retry mailbox delivery, internal and external retry remote delivery, retry non-SMTP delivery, messages queued for delivery |
| 4 back-pressure durations | `Backpressure: Current Sustained Time in seconds` for `edgetransport`, `msexchangefrontendtransport`, `msexchangedelivery`, `msexchangesubmission` |

The list is fixed: no key adds a counter, no wildcard is accepted, and nothing else of the file (processes, databases, connectors, users, processor, memory, disks) leaves the Exchange server. Poison and submission are stored under the same metrics as the queue log, told apart by the source column; the figures of the two sources are never added.

**How it is read.** The tool does not parse the binary format and does not load the performance counter library: it starts `relog.exe`, the tool of Windows, as a child process, on one segment at a time, and reads the CSV it writes.

- *Which segments.* Only closed segments whose name has the Exchange shape, oldest first, one at a time, after the text logs of the collection are committed. A segment is closed when a newer segment exists in the folder, or when it kept the same size and last-write time at an earlier collection and has not been written for 30 minutes. The segment being written is never read. A segment is read once (the same rule as the text logs: its read position is its size). A segment larger than 6 GB is skipped, and at most 24 segments per server and day are read. The history therefore lags by up to one day. If the collector stops for more than about two days on a busy server, the server may delete segments before they are read: the gap shows as no measurement, never as zero.
- *The program.* `relog.exe` of the system folder of Windows (`GetSystemDirectory`), never the `PATH`, the environment or a setting; no shell; the arguments are a list: one absolute input path, the counter list, `-f csv`, `-o <work file>`, `-y`. Its text output is never read (Windows localises it) nor written to the log; the exit code decides. It runs at below-normal priority, with its standard input closed. `relog.exe` is a component of Windows, not owner-signed and not in the integrity manifest (it is serviced by Windows Update): it is trusted through Windows, like the bundled `pwsh.exe`. It has the identity of the collection and is not a privilege boundary: a flaw in the Windows code that reads the file would run with the rights of the collection, which is one more reason to keep SMB signing on and to enable the source only where it is needed.
- *Limits.* 600 seconds per segment, 300 seconds per collection for all segments (a segment starts only while the allowance is not used up; the rest waits for the next collection). At the limit relog is stopped with its child processes. The work file is `perflog-<random>.csv` in the folder of the database (a work folder of the options when the host gives one), refused when that folder or any parent folder up to the root of its volume is a disallowed reparse point (same tag rule as 5.1), deleted in every case, and files of that shape left by a stopped collection are removed at the next one. The tool never copies the `.blg` file. The 64 MB work-file limit is checked every 200 ms and can be exceeded by what `relog.exe` writes in that interval; the 128 MB free-space guard on the work folder's volume (twice the limit, checked before every segment) is what bounds disk use.
- *Time.* The CSV carries the **local clock of the Exchange server that wrote the segment**, as relog finds it in the file (relog does not convert it), and, in its first line, the offset of the zone of the machine that runs relog, which is the collector. The two are unrelated (different zones, or a change to summer time between the write and the read), so that offset is **not used**. The tool places the first sample at the **creation time of the segment file** (UTC; on the servers checked, the first sample is the creation time of the file to the second, then one sample per minute) and each next sample after the previous one by the difference between their two times: the zone of the server, its daylight saving time and the zone of the collector do not matter. A segment whose creation time is after its last write or after its first sample (more than 12 hours ahead of the first sample's clock) is refused. A difference that is not between 1 millisecond and 15 minutes is tried once more with one hour added or removed (the clock of the server changed hour inside the segment). The segment is **refused**, with nothing kept, only when its series is not consistent from its start: the step between the first two samples is not between 1 millisecond and 15 minutes. The read **stops and the segment is marked partial** (what came before is kept, no retry, no error) at a sample more than 10 minutes after the last write of the file, at a later step that no one-hour change explains (longer than 15 minutes, as when the clock of the server was moved forward, or going back in time, as when it was moved back), at a line longer than 16 KB, or after 100,000 rows. A segment whose samples end well before its last write (a truncated log: relog answers success on one) is partial too. The machine name in the CSV is ignored: the rows belong to the server of the configuration. Figures outside 0 to 100 million are refused. A segment file copied or restored with another creation time is placed on that creation time.
- *Failures.* A non-zero exit code, the time limit, the size cap, an output the reader cannot use or a series of times that is not consistent: one warning with the code in hexadecimal, the collection goes on, the segment is tried once more at the next collection, then skipped and reported once. `relog.exe` absent or blocked by an application control policy: one warning for the collection, nothing recorded against the segments. Every segment leaves one line in the log file (server, file, size, duration, exit code, values and samples kept, counters present of 16, partial or not).
- *A segment with none of the counters.* When relog ends with `0x800007D5` (none of the sixteen counters is in the segment, as in a segment created while the transport was not running), the segment holds nothing to keep and nothing is wrong: one information line, no warning, no error and no change of the exit code; the segment is read once and never tried again.

**Cost.** One segment is read in full over the administrative share: about 1.5 GB per day on a nearly idle Mailbox server, about 0.3 GB on an Edge Transport server, more with more databases and connectors. `relog.exe` reads the file twice, so the traffic on the network is about twice the size of the segment (a 1.6 GB segment moved about 3.1 GB). That is disk and cache work on the Exchange server for the length of the read, on the volume that holds the logs and often the queue database, and it cannot be rate limited. Use the source for servers reachable at LAN speed; keep SMB signing on (the content is parsed by native code of Windows). The time budget of a collection (5 %) is measured with the source off; with it on, the source has its own limits above and the cost per server and day is yours to measure first.

**What the views draw.** For each server and hour, measured queue history follows the precedence **queue log (source 1) > performance counters (source 5) > daily performance log (source 2)**: the sources are never mixed in one hour and never added. On an Edge Transport server (which writes no queue log), performance counters feed the measured queue history when collected, and `.blg` performance logs remain available when counters are not collected. The other counters of `.blg` (internal, external, retry and unreachable queues, back-pressure time) are stored as source 2 and can be read from the database. A segment that was skipped or is partial is visible in the log file and in the state of its file in `source_file` (`perf1;created=<ms>;attempts=<n>;partial=1;skip=<reason>`); a server whose segments were all skipped in the period says so instead of showing an empty panel.

### 9.9 Help, glossary and summary

The page explains itself to a reader who does not know Exchange. Everything below is drawn by the page module `Report.module.onboarding.js` from two sources: `templates\Report.help.json` (the words) and `ext.onboarding` of the report description (the figures, written by `Engine.ReportOnboarding.cs`). With the summary and the how-to-read panel closed, the page is the page of 3.1 plus a **Help** button, a **Glossary** button and the coverage strip.

**The help file.** `Report.help.json` holds the glossary (`terms`: id, term, aliases, definition, more), the four reading steps (`howToRead`, `howToReadClosing`), the short captions (`captions`), the sentence templates (`summary`), the texts of the coverage strip (`coverage`), the empty states (`emptyStates`), the chronology markers (`chronology`) and the warnings of Discover and of the scheduled tasks (`health`). It is the only place of these words: the page reads it from the report description, and `tools\Build-Documentation.ps1` writes the glossary into the chapter *Words of the report* of the user guide (marker `<!-- words-of-the-report -->`). A term or alias that appears in a caption of a tab is underlined; hover or keyboard focus shows its definition, a click opens the Glossary at it. Column heads and filter labels that are a term carry the definition as a tooltip. A caption shows its first sentence and a *More* button for the rest, unless the help file gives a short caption for the tab.

**Summary: what this report says.** One sentence for each view, with fixed templates (`summary` of the help file): *What was read*, *Mail flow*, *Client access*, *Usage*, *Health*, and *Servers to decommission* when servers are listed. The engine fills them and never writes a judgement the data cannot support. A sentence names servers and says in words what needs attention, each fact being a link; it holds **no figure** (the figures are on the doors and on the overviews) and never names an account. The rules:

| Sentence | Rules |
|---|---|
| What was read | The servers of the report, the first and last log line of the sources that overlap the period (clamped to it), the days of the period with at least one log file of any server or family, and the days without data. More than six servers are listed as the first six and `+n`. In an Edge report it also states that the server has mail logs only. |
| Mail flow | *Nothing needs attention*, or the facts that do: some messages were late, refused, not delivered or still pending, or deferred (most of them on one server); a server was under back pressure; poison messages were set aside; some SMTP clients send mail without TLS. When no mail log overlaps the period, the sentence says that no mail log was read. A report filtered on a user does not build it. |
| Client access | *No failed or slow client request*, or: some sessions have failed requests, some requests failed, some failures were not followed by a success, some sessions or requests were slow. Omitted in an Edge report. |
| Usage | *Nothing needs attention*, or: a server has no real usage, some accounts still sign in with Basic or with legacy authentication, some accounts use old protocols. No account at all: the sentence says so. Omitted in an Edge report (and Edge servers in a mixed report are not judged for usage). |
| Health | No performance counter is collected on these servers (with a link to What the data covers), or the servers that went over a threshold, or *every server that has counters stayed within its thresholds*. |
| Servers to decommission | The servers that are ready to remove (*evidence, not an authorisation*), still used, or not proven. |

A fact that a sub-view proves is a link to it, only when the sub-view exists in the report (no link to *Failed and slow requests* in a Usage report). The number one agrees with its word (*1 server*), through the `singular` table of the help file. The caution (*Before you decide anything about ...*) names every server whose verdict is *No real usage*. `Report.Summary = $false` leaves the panel out; `Report.HowToRead` is `FirstVisit` (open the first time, closed afterwards), `Closed` or `Off` (no panel, no Help button). Both are read from the request fields of the same name when the engine has them, else the defaults apply. The panel is open in a report and folded in the Portal, where it is called *What this selection says*.

**How to read, and the first visit.** The panel is open the first time a page is shown in a browser and closed afterwards. The page remembers it in `localStorage` (key `exl-module:onboarding:howToRead.seen`) inside a try/catch: when the storage is blocked the page works and the panel is open every time. The state of the summary panel is remembered the same way.

**What the data covers** (the last sub-view of Health, linked from the summary and from Servers to decommission). One line per server and family of sources (client access: HttpProxy, IIS, MAPI, ActiveSync, IMAP and POP back ends and logs; mail: SMTP receive and send, message tracking), one cell per day of the requested period, filled where a log file of the family covers the day (the first and last line of each file, from the store, clamped to the period). The strip always spans the requested period, so the days without data show as gaps, and the lines under it say the requested period, the days with data, the first and last line and, when a counter starts at an upgrade, the date it starts. A line whose files hold only probes or only system messages says so. Gaps inside one file are not visible: the resolution is the day.

**Empty states.** A table with no row because of the filters names them and recalls the days the details are kept; a table without any row says that the report cannot tell *nothing happened* from *not collected* and points to `-Mode Status`; the detail of a server without real usage says how many lines were read and set aside as probes or system messages (only when none was kept). A part of the report that is not available says so with its reason, and the rest of the report is complete.

**Chronology markers.** The detail of a client session starts with *Started ... from ..., ended ..., n requests*; a timeline step whose protocol, action and URL match `Collection.LongRunningPatterns` carries the tag *long-running by design* (the patterns come from the report description, key `longRunningPatterns`, or from `ext.onboarding`; without them there is no tag). In the user detail, the table of client sessions gets a separator per day, and the first and last day say *first activity* and *last activity of this account in the report*.

**Portal.** The portal serves the help file with the description, so the Glossary, the tooltips, the captions, the how-to-read panel, the filter empty state and the session markers work there. It also serves the summary (`/api/summary`) and the coverage (`/api/coverage`) for the days of the day bar.

### 9.10 Usage: trends, and modern against legacy authentication

The **Usage overview** has three tiles, each of which says where it leads: **Real users** (opens Users and devices), **Users on legacy authentication** (the users that used Kerberos, NTLM or Negotiate, or Basic, out of the real users, with the three counts in its note; opens Modern against legacy authentication) and **Users on old protocols** (Outlook Anywhere, `RpcHttp`, and IMAP4; opens Users and devices on these protocols). Under the tiles come the server cards and Activity by day. The tile **Users on legacy authentication** replaces the **Users on OAuth** of 3.2. The e-mail of a report has the same figures (`Authentication: 19 / 44 users on legacy authentication (Basic 6, Negotiate or NTLM 10, Kerberos 5)`), and the daily Detailed report still lists **Users on Basic authentication** among its main problems.

**Modern against legacy authentication** answers *who still signs in with Windows authentication or a password?* The rule is one function of the engine (`AuthenticationGroups`), used by the page for its column, and it ignores the letter case of a value:

| Group | Authentication types | Colour |
|---|---|---|
| **Modern** | OAuth (a token) | green |
| **Legacy** | Kerberos; NTLM or Negotiate (Windows authentication, which the log does not tell apart); Basic (a password travels with every request) | neutral for Kerberos and for NTLM or Negotiate; Basic keeps the warning colour |
| Not classified | Forms, Certificate, ADFS, Anonymous, and a type that the table of 9.3 does not name | left out of both groups, and said |
| Not recorded | No type in the log line (*Unknown*) | left out of both groups, and said |

A user who used two types in the period is counted under each (as in 3.2), so the two groups can add up to more than the users. The sub-view draws the users as two bars, the legacy bar cut in three, whose three lines open their rows in Client access, Authentication; the trend (modern, legacy, of which Basic, week by week); and one bar for each protocol, which opens the protocol in Authentication. The list **Authentication** keeps one row for each protocol and authentication type, with one more column, **Modern or legacy**, after *Authentication* (its values are *Modern*, *Legacy* and *Not classified*; the CSV file is unchanged).

**Trends** show, week by week, the real users of each server, the client requests and the messages, from the daily usage that the database already holds: no new collection, and no more history than `Storage.RetentionDays`. A week runs from Monday to Sunday in the time zone of the report, and is computed over every stored day up to the end of the selection, not only over the selection. A week that the data covers in part (the first week of the retention, the week in progress, a week cut by the end of the selection) is marked as partial. At most 156 weeks are drawn, the most recent. A chart and a table of figures are given for each series. The Portal reads the weeks only when a sub-view that draws them opens (`GET /api/usage/trends`).

### 9.11 Health

The Health view shows how the servers held up, hour by hour. It reads the performance counters of 6.2 for the latency and the load, and the sizes of 6.2 for the capacity of the databases. **An Edge Transport report has its own Health view**, from the counters of the Edge role and without databases (9.6).

| Sub-view | What it shows |
|---|---|
| **Overview** | Which servers have counters; the tiles (*Servers within thresholds*, *Counters over a threshold*, *Client access latency (MAPI over HTTP)*, *Slowest database*, *Least free space of a database* with the time left, and *LDAP search time*); the hours over a threshold of each server and each day. The door of the header counts the *server hours over a threshold*. |
| **Hour by hour** | One line for each server and one square for each hour of the last 31 days of the period: the worst state of its counters in that hour. Click a square: the server at that hour, minute by minute, with its counters and their thresholds, and what happened on it in that hour (client sessions, failed requests, messages and queues, each with its count and a link). |
| **Counters** | One row for each server and counter: its threshold, its average over the period, its worst hour, the hours over the threshold and its state. Click a row: its curve with the threshold. |
| **Databases** | One row for each database: the latency of its store, of its reads and of its log writes when counters are collected, and the size, the growth for a week, the free space and the time left (the rules and the limits are in 6.2, *Sizes*). Click a row: the size of its file, the free space of the volumes of its file and of its logs, the time left, and one curve of the size with the line of the free space and its threshold, one point for each day. |
| **What the data covers** | 9.9. |

- **A threshold** is the limit that Microsoft publishes for a counter, where there is one; a counter without a limit has no state. The list of the counters, their instances, the ranges they may hold and their limits is one table in the engine (`Engine.CounterCatalogue.cs`), read by the collection, by the commands of the collector set and by this view.
- **A server and an hour without a sample have no state.** They are never counted as zero, and a server that collects no counter says *No performance counter is collected on this server* in Health and has no counter row. The links to Health are not offered from its sessions, messages and queues.
- **What is kept.** The hourly figures (number of samples, sum, minimum and maximum) are kept for `Storage.RetentionDays`, then one figure a day for each counter for `Storage.QueueRetentionDays`; the minutes of an hour are kept only for the hours near or over a threshold, and the detail of the databases only for those over a threshold or among the worst of their hour, for `Storage.QueueDetailRetentionDays` (11.2). A report carries one figure a day for each counter and the minutes of the hours over a threshold only.
- **Measured back pressure.** For a server (Mailbox or Edge) whose counters are collected, Exchange reports sustained back pressure through counter 13 (*Backpressure: Current Sustained Time*), which only reports pressure lasting more than about 5 minutes. An hour is shown as **measured** when the counter exceeded 0, and **estimated** from `452 4.3.1` answers in the SMTP logs when the counter stayed 0 — never both in one hour. The pill of the card, the bands of the chart, the tile of the Mail flow overview and the indicator say which source applies. The answers `452 4.3.1` stay countable in Mail statistics, *Why mail was refused or deferred*. Links go both ways: from a back pressure period of the queues to the health of the server at that hour and to the messages of that hour, and from an hour of Health or a Transport counter to the queues at that hour.

### 9.12 Servers to decommission

The view exists only when `Report.DecommissionServers` (6.4) lists servers. For each listed server, in the order of the list, it asks two questions and judges each on its own, from the stored data:

| Question | The server is **still used** when | The answer says |
|---|---|---|
| **Client access** | it is the front end of a request (every day of the retention), or the back end of a client session (kept for the detail retention only: the answer says since when) | *Still used*, or *No longer used since* the date of the last client request, with, in the period, the users, devices, protocols and the last client request |
| **SMTP** | a client that is not a collected Exchange server sent mail to it or received mail from it, mail was delivered to a mailbox on it, or submitted on it | *Still used*, or *No longer used since* the date of the last message, with, in the period, the SMTP clients, the messages received, sent and relayed, the connectors and the last message |

SMTP between the collected servers themselves is counted apart (*relayed*) and never makes a server used. A third line, **Logs**, says whether the client access, SMTP and message tracking logs cover the whole period, or where they have a gap. The state of the server follows from the three lines:

| State | When |
|---|---|
| **Ready** | Both questions are clear and the logs cover the whole period. The block says that it is **evidence, not an authorisation** (the warning of this chapter). |
| **Not ready** | One of the two is still used: the line says which. |
| **Not proven** | Both are clear, but the evidence does not cover the period (a gap in the logs, or detail that the retention has removed). |

Each block lists, folded, **who and what still uses it** (users, devices and SMTP clients, with what, the sign-in or the TLS, and when last seen); a row opens the user or the SMTP client. A discreet **to decommission** pill follows the name of a listed server wherever it appears (the server cards, Mail flow, the queue cards, What the data covers). The figures are those of the period of the report, and client access is read as whole days; the user chosen in the scope bar does not apply to this view. A server listed here is always read for both jobs (6.1), so that the two questions keep their meaning. The sets of names stop growing at a fixed size and the figure then says *at least*, and the lists keep the busiest rows. The Portal reads the answer when the page starts, in the background, so that the door says how many servers are ready (`GET /api/decommission`).

<!-- icon: layers -->
## 10. Output files

Each execution writes a new folder `<FilePrefix>_<Type>_<period>[_<users>]_<time>` under `Report.OutputPath`:

| File | Usage | Detailed | Content |
|---|---|---|---|
| `….html` | ✓ | ✓ | Self-contained dashboard (no internet access needed). |
| `…-Servers.csv` | ✓ | ✓ | One row per configured server: verdict, real users, requests, failures, protocols, SMTP, messages. |
| `…-Daily.csv` | ✓ | ✓ | Per day and server. |
| `…-Users.csv` | ✓ | ✓ | One row per real user: protocols, clients, servers, failures, last IP and client, authentication types (last column). |
| `…-Clients.csv` | ✓ | ✓ | One row per user × protocol × client (user agent or ActiveSync device): versions, devices, addresses, servers, authentication types (last column). |
| `…-Operations.csv` | ✓ | ✓ | One row per protocol × operation: volume, failure rate, slow requests, average and maximum latency. |
| `…-Authentication.csv` | ✓ | ✓ | One row per protocol × authentication type (9.3): users, clients, devices, requests, failures, active days, servers, OAuth possible. |
| `…-SmtpClients.csv` | ✓ | ✓ | One row per SMTP client (address + HELO): volume, refusals, TLS, authentication, authenticated users, senders. |
| `…-MailStatistics-Hourly.csv` | ✓ | ✓ | Mail statistics (9.7): per hour (per day above 14 days) of the report time zone: messages, SMTP received and sent, refused, deferred, connections (empty before they are counted). |
| `…-MailStatistics-Connectors.csv` | ✓ | ✓ | Mail statistics: per server, connector and direction: transactions, sessions with mail, connections, refused, deferred, TLS and signed-in shares. |
| `…-MailStatistics-Domains.csv` | ✓ | ✓ | Mail statistics: sender and recipient domains (never addresses) with their messages, share, volume and refusals. |
| `…-ClientAccess-Daily.csv` | ✓ | ✓ | Per day × server × user × protocol (the detail behind the usage views). |
| `…-ClientSessions.csv` |  | ✓ | **One row per client session** with its outcome and its authentication types (`Authentication`, before the `Timeline` column if `IncludeSessionDetails`). |
| `…-ClientAccess-Requests.csv` |  | ✓ | Every failed request with its **resolution**, every **slow** success, every request of `FullDetailUsers`. |
| `…-Messages.csv` |  | ✓ | **One row per message** with status and route (`Route` column if `IncludeRoutingDetails`), plus the mail refused during the SMTP conversation. |
| `…-SmtpSessions.csv` |  | ✓ | One row per SMTP transaction, every hop included, with its authentication mechanism, result, authenticated user and identity evidence (`Transcript` column if `IncludeRoutingDetails`). |

Edge report (9.6): `Servers` and `Daily` without the client access columns, `SmtpClients`, **`SmtpDestinations`** (one row per destination: remote address, remote host, send connector, sent, deferred, failed, TLS, last error) and, Detailed, `Messages` and `SmtpSessions`. No `Users`, `Clients`, `Operations`, `Authentication`, `ClientSessions` or `ClientAccess-*` file.

> [!TIP]
> The CSV files are always complete; the HTML file shows up to `MaxHtmlRows` rows per tab. `SmtpSessions.csv` has every SMTP hop: in the HTML report, these transactions are in the route of their message and in the detail of their SMTP client.

> [!NOTE]
> **Cells that a spreadsheet would run.** In the CSV files, in the *Export view to CSV* of a report and in the export of the portal, a cell that starts with `=`, `+`, `-` or `@` after any blanks, or with a tab or a line break, gets a leading apostrophe, so that Excel shows it as text instead of running it as a formula. The rule is the same everywhere.

> [!NOTE]
> **The console and the log file.** Text that comes from the logs, the command line or the network (user names, URLs, subjects, server names) is printed with every control character (line breaks and escape sequences included; a tab is kept) replaced by `?`: a hostile value cannot move the cursor, change the colours or forge a line of the log file.

> [!NOTE]
> **The static HTML report.** It carries a Content-Security-Policy: the page cannot load anything from outside the file, and it runs only its own scripts (each report has a new random nonce). It needs a current **Edge, Chrome or Firefox**; an older browser may show it empty. The portal sends its own policy as a header.

### 10.1 Personal data and its removal

> [!NOTE]
> **For the operator.** The organisation that runs the tool decides why and for how long the data is kept: it is the controller of what the tool stores. The database is a processing in its own right, with a purpose you define and a retention you can justify; it is not only the log of a server. The defaults are short (60 days of usage, 14 days of detail, 14 days of execution logs, and reports kept until you delete them, or until `Report.RetentionDays` does): lengthen them only for a reason, and set `Report.RetentionDays` so that the reports do not outlive it. A report about one named person (their sessions, messages and devices) is a use to agree with your data protection officer and, where the law requires it, with the staff representatives, before you produce it. The settings are in 6.4, the access restriction in 5.2 and the removal in this section and in 5.5. This is information, not legal advice.

Noise removal is not anonymisation. The tool keeps account names, e-mail and IP addresses, device identifiers, message subjects and SMTP transcripts, and it writes them in several places. It deletes some of them by itself, not all:

| Where | What it holds | Deleted by the tool |
|---|---|---|
| `data\ExchangeLogReport.sqlite` (`Storage.DatabasePath`) | The collected history. | Yes: after `Storage.RetentionDays` (60 days) for the usage, the messages and the SMTP transactions, after `Storage.DetailRetentionDays` (14 days) for the sessions, the failed and slow requests and the transcripts. |
| `logs\` | The execution log of each day: server and account names, warnings, and every recipient (To, Cc, Bcc) of every e-mail sent. | Yes: after `Logging.RetentionDays` (14 days). |
| `reports\` | The HTML and CSV files of every report (`Report.OutputPath`). | **Only if you ask.** `Report.RetentionDays` is `0` by default: the tool never deletes a report. With N days, a report run removes the report folders that it created more than N days ago: a folder counts only when its name is the one the tool gives (the case of the file prefix and of the report type does not matter) **and** it holds the `.exl-report` mark file that 3.1 writes when it creates it. The mark is not authenticated: anyone who can write in `reports\` can make a folder removable, so protect that folder (5.2). Reports of earlier versions have no mark and are never deleted; a folder that is or holds a junction or a link is skipped; every removal is logged. Delete the rest yourself. |
| The Windows event log | The security events of 6.5 (`Logging.EventLog`): no address, no account name. | No: the Application log follows its own size and retention settings. |
| The download folder of the browser | The CSV of *Export view to CSV*, from a report or from the portal. | **No.** The file is the browser's. |
| Copies made with `Database-Storage.cmd` | A complete copy of the database as it was when you made it, wherever you wrote it. | **No.** |
| E-mail | The body (summary and main problems: users, SMTP clients) and the attached report, then their copies in the mailboxes of the recipients and in your mail system. | **No.** |
| The portal | The access token on the command line of the browser at launch (15.7). | When the portal stops, the token is useless. |

Protect these folders (5.2) and remove what you no longer need. The reports are the usual leftover: set `Report.RetentionDays`, and prune the folders it does not cover (the reports of an earlier version, the other leftovers) on a schedule, for example the report folders older than 90 days:

```powershell
Get-ChildItem 'C:\Program Files\ExchangeLogReport\reports' -Directory -Filter 'ExchangeLogs_*' |
    Where-Object LastWriteTime -lt (Get-Date).AddDays(-90) |
    Remove-Item -Recurse -Force
```

Add `-WhatIf` to `Remove-Item` to list what would go. Do the same for the copies of the database, the exports in the download folders and the e-mail in your mail system.

# Part IV · Maintain

<!-- icon: gear -->
## 11. Inside the tool

### 11.1 Correlation rules

```cards
compare | IIS ↔ HttpProxy | The cafeReqId of the IIS query string is the RequestId of HttpProxy.
refresh | Failure ↔ recovery | Same user, same protocol, success within RecoveryWindowMinutes, on any server (a client retried on another server behind the load balancer is recovered too).
mail | SMTP ↔ tracking | The Message-ID returned in the SMTP 250 response (or logged as InternetMessageId) is the Message-ID of message tracking.
layers | One message, many servers | Tracking events of all servers are grouped by Message-ID (the exact text), then cut into sendings.
```

```flow
terminal | Front end | HttpProxy, IIS, POP/IMAP proxy
arrow | RequestId | user, client
server | Back end | MAPI, ActiveSync, POP/IMAP
arrow | merged | one timeline
people | Client session | one user, one client, until idle
arrow | each step | fields kept
search | Raw log location | log files, ready-to-copy command
```

```flow
mail | SMTP conversation | MAIL FROM … 250 <message-id>
arrow | Message-ID | 
layers | Message tracking | events of every server
arrow | grouped | in time order
file | One row per message | status, recipients, route, transcripts
```

- **Client session**: one user, one client, one day, until idle for `SessionIdleMinutes`. Key per protocol: MAPI = client address + mailbox GUID + client instance (`X-ClientInfo` of Outlook, logged in `ClientRequestId` as `CI:`); ActiveSync = user agent (devices change address); IMAP/POP = client address; others = client address + user agent. Requests of every front end are merged (no load balancer affinity needed); a request filling the gap between two sessions merges them.
- **MAPI front end ↔ back end**: same key computed from `Logging\MapiHttp\Mailbox` (user, `ClientIP`, `MailboxId`, `MapiClientInfo`); same `RequestId` for the detail of one request.
- **ActiveSync front end ↔ back end**: same user and user agent in `W3SVC2` (`Log=Error:…`, `As:`, `Ver1:`).
- **IMAP/POP front end ↔ back end**: the back end only knows the front-end server: its connections are attached, at the end of the collection, to the session of the same user and protocol whose proxy target is that back end, at the same time; otherwise they get their own session *via* the front end.
- **SMTP submission (587)**: the real client of a session proxied by a front end is read from `XPROXY` on the mailbox server. The authenticated user of such a session is matched between the front-end and the mailbox server by SID, and shown only when that match is unambiguous.
- **SMTP authenticated user**: the account that Exchange logged for a successful `AUTH` of the same session (`* data=<account> context=authenticated`). It is never decoded from the AUTH payload and never derived from `MAIL FROM`, HELO or the client address.
- **External delivery**: in the result of 3.2 this proof is the detail "outside the organization" of *Sent to next hop* (code 201, 9.5); the word *Sent to external* is the one of the earlier rules, kept in the column *Status (3.1)*. The rules below give both the proof of code 201 and the word of *Status (3.1)* (*Handed off* is the word of that column for a hand-off that is not proved). A recipient was *Sent to external* when one `SENDEXTERNAL` event (Exchange's own word for a hand-off by a Send connector outside its transport services) proves it on its own: its next host (`server-hostname`, else `server-ip`) is not a collected server (a configured server, a server of the same message, or an address the logs show for a collected server: the `server-ip` of an event whose `server-hostname` names one), its connector is not internal (`Intra-Organization SMTP Send Connector`, `EdgeSync - Inbound to …`, `Inbound Proxy …`, `Outbound to Office 365 - …` and `Collection.InternalConnectors`; an event without a connector counts as internal), the remote server accepted the recipient (its `recipient-status` is a `2xx` reply), and the recipient's domain is known and is neither one of yours nor a sub-domain of one. Your domains are learnt from the logs, the strongest sources first: the recipients of `DELIVER` events (a mailbox here received the mail) and of `Incoming` `RECEIVE` events (mail from outside addressed to you, the only source of an Edge) and the sender of `STOREDRIVER` `SUBMIT` and `RECEIVE` events (a mailbox here sent it), at most 4,096 domains; then the sender of any other `Originating` event (an application relay is *Originating* too), only while fewer than 1,024 are known; plus `Collection.InternalDomains`. When a domain of the first sources arrives and 4,096 are known, the list may miss one of yours: the status is turned off for the database (no recipient is *Sent to external*), the collection log warns and `-Mode Status` says so. Anything less, a `SEND`, a recipient without a usable domain, or a database where no domain is known yet, stays *Handed off*. A hybrid remote mailbox is resolved to its routing address in the tenant (`user@tenant.mail.onmicrosoft.com`) and handed to Exchange Online through the connector of the Hybrid Configuration Wizard: it stays *Handed off* because of that connector, not because of its domain (any company's tenant uses `onmicrosoft.com`). The rules a row was written with are stored with the data, and every reader (report, portal, verification) gives the same status. Other configured lists, the first known domain or a full list rewrite the rules with the next commit and reconcile again every message with a `SENDEXTERNAL` event. A domain or a server address learnt later can only turn *Sent to external* into *Handed off* for its own recipients: the collection keeps them in `metadata` (`mailflow_pending`) with each commit and applies them once, at its end, with one read of the `SENDEXTERNAL` events that reconciles only the messages with a recipient in those domains or their sub-domains, or sent to those addresses; an interrupted collection leaves them to the next one, and the stored rows always match the stored rules. The result does not depend on the order in which the logs are collected (below the bound of the `Originating` senders). A connector of your company that Exchange treats as external (journaling, archiving, a relay inside the network) shows *Sent to external* until you list it in `Collection.InternalConnectors`; the route names the connector.
- **Message identity** (3.2): the key of a row is the Message-ID **as written**, compared exactly: two identifiers that differ only by letter case are two rows, the one stated exception to "nothing is case sensitive". It is not sufficient alone, so a row also has *sendings* (9.5): the network message identifier (`network_id`) separates the entries of one Message-ID into the organization, and without it the entries are separated only when every recipient of the previous one had its end, otherwise the row says *NotSure*. The hops of one sending are joined by the server's own number (`server` + `internal_id`) and, across servers, by that identifier or by the SEND that names the next server. Events without a Message-ID are not in the Messages tab. An SMTP session is linked by the exact text of its Message-ID first; a session whose identifier differs by letter case is linked only when exactly one message of the period can own it (a check that reads the period once per such identifier, at most 20 times in a report), and the message is marked. A report (non-delivery, delay) is a message of its own whose `reference` names the original: both rows are kept and linked in both directions (*Report of*, *Reported by*); journal reports and approval requests are typed by the agent that made them. A message that left through a `SENDEXTERNAL` and came back with the same Message-ID is two sendings. The original's link to its report is found while the messages are read: the row of a message that has a report waits, up to 20,000 rows, until the others have been read.
- **Identities**: `sam` or `sam@upn-suffix` (IMAP, POP, back-end logs) becomes `domain\sam` when that account is already known (and not ambiguous between two domains). A SID (the account of a token request) becomes its account when the evidence of 9.3 agrees (`identity_map`). A collection writes under the account only the SIDs resolved when it started; the evidence it reads is applied at its end, so the result does not depend on the order of the files. The rows stored under a SID are then renamed and merged by the same rules as one collection: the daily upsert, the client merge (the SID's device type, else the account's; the account's software, else the SID's), the merge of sessions a request bridges; one transaction per SID, at the start and at the end of each collection, then the `sam` and `sam@...` rows of that account. A MAPI back-end address whose name differs from the account's `sam` still joins no front-end session. When a later collection makes a merged SID ambiguous, its new rows stay under the SID and the rows already merged stay with the account: a merge is never split again, and the log and `-Mode Status` name that account.

### 11.2 Data model

| Table | Content | Retention |
|---|---|---|
| `access_usage` | Day × server × user × protocol: requests, successes, errors, slow, bytes, durations, first/last time, last IP and client | `RetentionDays` |
| `access_event` | Failed and slow requests (and watched users): every field useful for troubleshooting, recovery time | `DetailRetentionDays` |
| `access_action` | Day × server × protocol × operation: requests, failures, slow, total and maximum duration | `RetentionDays` |
| `access_client` | Day × user × protocol × address × user agent × device × authentication type as logged (`auth_type`, `''` when none): requests, failures, servers | `RetentionDays` |
| `client_session` | One row per client session: counters, servers, client, errors, back-end information, the authentication types seen with their request counts (`auth_modes`, `Negotiate=57;OAuth=3`) | `DetailRetentionDays` |
| `session_step` | Timeline of a session: one JSON row per session and log file read (with the log file of each step) | `DetailRetentionDays` |
| `iis_status` | IIS sub-status / Win32 status of failed proxied requests | `DetailRetentionDays` |
| `smtp_transaction` | SMTP transactions with their authentication mechanism, result, authenticated user and identity evidence; `transcript` (compressed, 2.0.0) | `RetentionDays` (identity kept after the transcript expires); transcript `DetailRetentionDays` |
| `message_event` | Tracking events of real messages | `RetentionDays` |
| `smtp_auth_fragment` | Bounded, disk-backed evidence parts of long SMTP connections (never an AUTH payload, challenge or token) | `DetailRetentionDays` |
| `message_rollup`, `message_rollup_value`, `message_rollup_dirty` | One consolidated row per message identity (status, recipients, servers, events, route counters) for the portal lists, with its dictionary of exact texts and the queue of identities to reconcile (schemas 7 to 14; schema 12 reads the handed-off and suppressed recipient rules, schema 13 the external status; schema 14 adds the result of the message: `family`, `result`, `sendings`, `marks`, where the family is written from the status until the result model replaces it) | as the source rows |
| `smtp_client`, `smtp_client_value`, `smtp_client_hour`, `smtp_client_pending`, `smtp_client_dirty` | SMTP clients pre-aggregated per client and hour for the portal, their dictionary of exact texts and the two queues of transactions to reconcile (schema 11) | as the source rows |
| `mail_flow_hour`, `mail_flow_dirty` | Mail flow per UTC hour and server for the portal overview: tracking events, deliveries, failures, distinct messages of the hour, SMTP received, sent and rejected, first and last times (counters and server names only), and the queue of hours to recompute (schema 12) | as the source rows |
| `smtp_connection_hour` | SMTP sessions per UTC hour, server, direction, role, connector, TLS version and outcome (with mail, without mail, proxied to a mailbox server, probe or system only): additive counters written when a session ends, so connections without a message are counted too (schema 14; counted from the upgrade, `metadata.smtp_connections_since_ms`) | `RetentionDays` |
| `smtp_tls_hour`, `smtp_tls_dirty` | Hourly count of the TLS sessions per cipher and key exchange, derived from `smtp_transaction.tls_detail` (`cipher=<name>;bits=<n>;kex=<name>;hash=<name>`, NULL for the rows written before the upgrade, `metadata.tls_detail_since_ms`), and the queue of hours to count again (schema 14) | `RetentionDays` |
| `mail_stat_hour`, `mail_stat_dirty` | Mail statistics per UTC hour, server, direction, result family, delivery-time class and size class (messages, bytes, total delivery time), derived from `message_rollup`, and the queue of rollup rows to count again; the triggers `tr_message_rollup_stat_insert`, `_update` and `_delete` queue a row when a column the statistics read changes (schema 14) | `RetentionDays` |
| `mail_domain_hour` | Sender and recipient domains per UTC hour of the last event and direction (messages, bytes, refused), derived from `message_rollup`; filled from the newest hour back (metadata `mail_domain_from_ms`) | `RetentionDays` |
| `queue_metric`, `queue_stat_5m`, `queue_stat_hour`, `queue_nexthop_hour`, `transport_episode` | History of the transport queues and connections: the metric dictionary, aggregates per server and 5-minute bucket, per server and hour (with a histogram for percentiles), per next hop and hour, and the back-pressure and service episodes; the source of each aggregate is a code (1 queue log, 2 performance log, 3 connectivity log, 4 estimate from the stored events, 5 performance counters) (schema 14) | `Storage.QueueDetailRetentionDays` (35 days) for `queue_stat_5m`; `Storage.QueueRetentionDays` (400 days) for the others |
| `size_hour` | The size of a file of a server (the transport queue database, `mail.que`) and the free space of its volume, one row for each server and hour, with the short key of the volume; no path (schema 15) | `Storage.QueueRetentionDays` (400 days) |
| `database_size_day` | The size of each mailbox database and the free space of the volume of its file and of the volume of its logs, one row for each server, database and day (schema 15) | `Storage.QueueRetentionDays` |
| `perf_instance`, `perf_stat_hour`, `perf_stat_day`, `perf_detail_hour`, `perf_minute` | The performance counters: the dictionary of the instances (a database, a disk), then for each server, counter, instance and hour the number of samples, their sum, minimum and maximum; the same for each day, written when the hourly rows go; the same for each hour of the databases that were over a threshold or among the worst of their hour; and the 60 samples of an hour, in one value, for the hours near or over a threshold (schema 15) | hours: `Storage.RetentionDays`; days: `Storage.QueueRetentionDays`; the detail and the minutes: `Storage.QueueDetailRetentionDays` (35 days); the dictionary is not purged |
| `access_hour` | Client requests, failures and time for each server, protocol and hour: the Client access overview and the Health view read it (schema 15) | `Storage.RetentionDays` |
| `server_profile` | The role and the functions of each server (6.1), one row each time they change; the reports and the portal read it, never the configuration (schema 15) | not purged |
| `discover_snapshot`, `discover_object` | Dated snapshots of the transport rules, Send connectors and Edge servers found by `-Mode Discover`, each object keyed by its GUID: an object missing from the latest snapshot keeps its row and its last known name (schema 14) | the objects are never removed by age |
| `source_fields` | Dictionary of the `#Fields` header text of the log files (schema 10) | as long as the file exists |
| `source_file` | Read position of every log file, by file identity: its path on its own server, case ignored (`\\EXCH01\D$\Logs\x.log` and `D:\Logs\x.log` are the same file, read once) | as long as the file exists |
| `identity_map` | One row per security identifier logged as the user of token requests: status (`resolved`, `unresolved`, `ambiguous`), the account (when resolved, or the account its rows were merged with before it stopped being resolved), the evidence (`anchor:contoso\erin=312;mapi-backend:erin@contoso.com=40`, then the first and last day of the back-end evidence, `days:mapi-backend=20390-20391`), the hints (the account the device reported, `eas-backend:` the account the ActiveSync back end logged for its device), the requests seen, first and last seen (requests or evidence) (3.0.0, a source dictionary of the collector; a database of an earlier 3.0 build gets it at its next writable open) | `RetentionDays` after it was last seen |
| `metadata` | Schema version, hash algorithm, span bounds, and (schema 13) the rules of the external status: `mailflow_accepted_domains` (the domains learnt from the logs, `;` between them, sorted), `mailflow_rules` (JSON: rule version, Exchange's internal connectors, `Collection.InternalConnectors`, `Collection.InternalDomains`, the collected servers and their addresses, `saturated` when the list of learnt domains is full) and, while a collection runs or after an interrupted one, `mailflow_pending` (JSON: the domains and server addresses learnt and not applied yet); and (schema 14) `recipient_rules_version`, `schema14_recompute` (`pending` while the message results of the upgrade are being recomputed, then `done`) and the dates, in Unix milliseconds, from which the new counters exist (`smtp_connections_since_ms`, `tls_detail_since_ms`, `custom_data_since_ms`) | kept |
| `noise`, `run` | Removed lines per reason and execution | `RetentionDays` |

Raw log lines are **never** stored. A database of an older version is upgraded automatically (new tables and columns only). Version 3.0 upgrades a schema 6 database to 13 (the first collection or report with 3.0; about 3 to 5 minutes of exclusive write access for a 20 GB database; each schema step is one transaction, so an interrupted upgrade starts again from the last committed schema). The step from 12 to 13 watches three more columns in the rollup triggers, then reads every stored tracking event once (it learns your domains and the addresses of the collected servers, and lists the messages with a `SENDEXTERNAL` event) and reconciles again only those messages (ids kept), in the same transaction: its time is bounded by the size of `message_event` and by the number of messages with a `SENDEXTERNAL` event, and the WAL grows by about their rollup rows; on a large database, measure it on a copy first. The first report, `-Mode Status` or collection with 3.0 runs it; a report or `-Mode Status` takes the collector lock for it, waits up to 2 minutes for a running collection and otherwise stops with *run this command again when the collection has finished*. A 3.0 database cannot be opened by 2.x again; the portal never upgrades a database. Since 2.0.0, the SMTP transcripts and the session timelines are written compressed (Deflate, about 6 times smaller); those of an older version stay readable as they are. The schema 5 to 6 upgrade (SMTP authenticated user) only adds columns and indexes: no reset, no rebuild, and the log read positions are kept, so earlier SMTP rows stay *Not available* (*Legacy*) and are not back-filled. New AUTH payloads, challenges and tokens are redacted before storage. Transcripts stored by an earlier version may still hold AUTH data: reports and CSV exports redact them when written, but the existing database content is not rewritten.

**Schema 15.** One more step, from 14 to 15, adds the tables of the sizes, the performance counters, the client requests of each hour and the profile of each server (the rows above marked schema 15), and these columns: `message_rollup.defers` (the number of times a message was delayed, 0 until it is counted), `client_session.field_ms` (the time of the request each value of a session comes from: client, device, software, mode, addresses), and `access_usage.client_ms` and `mailbox_ms` (the same for the address and client, and the mailbox, of a day). From 3.3 on, the detail of a client session no longer depends on the order in which the log files were read, and SMTP sessions straddling an open session are counted once. The additive part is **one transaction** that reads no row of an existing table, so its cost does not depend on the number of messages. The count of the deferrals of the messages already stored follows, one window of time after the other, each window in a transaction of its own (`metadata.schema15_defers` holds the next window); the same pass queues the messages that have two events at the same millisecond stored in another order than the engine gives them, and computes their rollup rows again once the last window is read. The portal answers `RollupPending` until the count is complete. Killing the process at any point is safe: the next writable open finishes the work. The step is one-way: version 3.2 refuses a schema-15 database. `Database-Storage.cmd --storage-copy --migrate` accepts a source of schema 6 through 15 and verifies the new tables as it verifies the others.

**Schema 14.** One more step, from 13 to 14, brings every table of the version (the rows above marked schema 14) and the columns `smtp_transaction.tls_detail`, `message_event.custom_data` and `message_rollup.family`, `result`, `sendings`, `marks`. It has two parts. The additive part (tables, columns, triggers, metadata and the schema version) is **one transaction**: an interrupted upgrade leaves a schema-13 database, and the next writable open runs it again. The recomputation follows in transactions of their own: every message rollup row is queued in `message_rollup_dirty` and reconciled again by the mechanism of the collection (the same one as `Collection.DeferRollups`), 100,000 messages per transaction; `metadata.schema14_recompute` is `pending` until the queue is empty, the collection continues, and the portal answers `RollupPending` meanwhile. Killing the process at any point is safe: the next writable open finishes the queue. A report or `-Mode Status` runs the step for a database of an older schema, as for the earlier steps; the portal never upgrades. Before the first writable open of a database that needs it, the tool announces the changes, the size of the database and an estimate of the recomputation time (`Store.PendingUpgrade`), without any prompt. The time follows the number of messages stored, not the size of the logs: in the tests of this version a database of about 5 GB (about one and a half million messages) took between five and ten minutes, the additive part taking seconds of it, and a second open takes a fraction of a second. The database grows by about 2 %, and the pages freed by the rewrite of the message rows are reused. The counters of the new tables start at the upgrade (the page says "counted since *date*"); the earlier days are not rebuilt, except the hourly mail statistics, which come from the stored messages. **The step is one-way: version 3.1 refuses a schema-14 database** (*newer schema; no changes were made*). The copy-only path stays available and is the recommended one for a large database: `Database-Storage.cmd --storage-copy --migrate` accepts a source of schema 6 through 14, never changes it, and verifies the copy (the new tables empty, the added columns NULL, the derived objects exact, the recomputation finished) before it saves it.

<!-- icon: database -->
## 12. Volumes and performance

Measured on the lab on 2026-10-01 (4 servers, 60 days of logs):

| | 1.0.0 (front end, SMTP, tracking) | 1.1.0 and later (+ MAPI and ActiveSync back end, IMAP, POP) |
|---|---|---|
| Read | 1.00 GB, 8,365 files, 2,966,989 lines | 1.81 GB, 9,422 files, 5,525,182 lines |
| Kept | 2,327 lines — **99.9 % noise removed** | 4,891 lines — **99.9 % noise removed** |
| Database | 16.4 MB | 18.1 MB |
| Duration | 2 min 59 s (cold cache) | 50 s (warm cache; local files 10–40 MB/s, shares 9–35 MB/s) |
| Report (detailed) | 0.5 s (30 days) | 0.6 s (24 hours, 20 sessions, 14 messages) |

The back-end logs are large (`W3SVC2` ~120 MB and `MapiHttp\Mailbox` ~95 MB per server over the detail retention, almost only probes): only the ActiveSync lines of `W3SVC2` are split, the others are counted as noise by a simple text search, and back-end lines older than `DetailRetentionDays` are not parsed.

Main noise found: Managed Availability probes (1.5 million lines), back-end traffic other than ActiveSync (1.7 million), Azure load balancer SMTP probe `168.63.129.16` (584,000), back-end lines older than the detail retention (513,000), health mailboxes (200,000).

> [!NOTE]
> In production (1–3 GB of logs per day and server) the database grows with the number of **real users** and **messages**, not with the log volume: about one `access_usage` row per user, protocol, server and day, one `message_event` row per tracking event of a real message. For very large mail volumes, lower `RetentionDays` or run one database per site.
>
> The authentication type (3.0) adds about 0.6 % to `access_client` for its key column and 3 to 5 % with real types (a client that changes type during a day has one row per type), and 3.1 % (11 bytes a row) to `client_session` (measured on a synthetic store of 420,000 client rows and 200,000 sessions).

### 12.1 Collection performance (2.0.0)

With 1.6.1, the first collection in a production environment took hours. A production capture, per server and for 14 days of logs: HttpProxy 4 GB in 15 to 23 minutes, message tracking 1 GB in **45 minutes (409 KB/s)**. Reading was not the problem: the IIS front-end logs, 99 % noise, were read at 74 MB/s. The time was spent in SQLite for each **kept** line, on one thread: an index lookup and a write per row, one transaction per file, the client sessions read again and rewritten for each file, and a 2 MB page cache.

What 2.0.0 changes:

- **Every server and every source at the same time**: parse threads read one file each (`Collection.Parallelism`), and a single write thread uses the database (chapter 2).
- **One transaction per batch of files** (30 s or 500,000 rows), with their read positions. Prepared statements, a 256 MB page cache, and 16 KB pages for a new database.
- **Work moved to the parse threads**: lines are split as bytes, field values and noise decisions are cached per thread, and the daily aggregates of a file are computed there. The write thread only merges them.
- Client sessions stay in memory for the whole batch. Recoveries are resolved once, at the end of the collection.
- The WAL is copied into the database by a background thread. SMTP transcripts and session timelines are compressed, so there is less to write.

| Measure | 1.6.1 | 2.0.0 |
|---|---|---|
| Load test (12.2), 2 servers × 14 days: 14.8 GB, 9,596 files, 33.1 million lines, 7.0 million kept. PC with 8 logical processors and an SSD | **29 min 45 s**, database 2,562 MB | **3 min 51 s to 4 min 21 s** (7 to 8 times faster), database 2,116 MB, peak memory 2.3 GB |
| Lab, EXCH01 (4 vCPU, 16 GB, Standard HDD): the same logs of EXCH01 and EXCH02 through `\\<server>\E$`, 14.6 GB (14.4) | **4 h 55 min 49 s**, database 2,522 MB | **6 min 02 s** (49 times faster), database 2,212 MB |
| Lab, EXCH01 only (its logs, 7.4 GB) | HttpProxy **1 h 04 min to 1 h 11 min**, MAPI 14 to 15 min, message tracking **44 to 46 min (259 to 273 KB/s)**: the production capture, reproduced | read with EXCH02 in the line above |
| Lab, EXCH02 only, on EXCH02 (local disk, 7.2 GB) | — | **2 min 28 s** with 16 KB pages, 3 min 06 s with 4 KB pages (end-of-run WAL copy: 22 s instead of 58 s) |
| The volume of a second production capture: 4 servers × 14 days, 33.3 GB, 19,196 files, 76.2 million lines, 16.3 million kept (12.2, `-Scale 1.15`). PC with 8 logical processors and an SSD | the production collection took **6 h 36 min** on this volume (31.6 GB, 69.3 million lines, 4 servers) | **13 min 18 s**, database 4.6 GB, peak memory 2.9 GB |
| Next collection, nothing new (4,799 files) | — | **under 1 s** |

The hourly collection reads one hour of logs: a few seconds per server. A collection every N hours reads N hours of logs per run.

The three values added by schema 14 (`Collection.SmtpConnectionCounts`, `TlsDetail`, `TrackingCustomData`, Annex B) cost one counter update per SMTP session, one pattern match per TLS negotiation line and one field read per agent event. They add no pass over the files. 3.2 keeps collection and report time and memory close to 3.1; switches in the configuration turn off the new sources.

### 12.2 Load test

Two tools in `tools\` measure the collection without an Exchange server:

```powershell
# Logs with the volumes of the production capture (about 7 GB per server for 14 days); deterministic content
.\tests\support\New-ExlSyntheticLogs.ps1 -Path D:\ElrSim -Server SIM01,SIM02 -Days 14

# A month where EXCH03 is barely used and EXCH04 not at all (decommissioning review, screenshots of chapter 9)
.\tests\support\New-ExlSyntheticLogs.ps1 -Path D:\ElrDemo -Server EXCH01,EXCH02,EXCH03,EXCH04 -Days 30 -Scale 0.05 -Users 800 -Profile Decommission

# On every Exchange server of a lab, its own logs only (identical to a full run), then read through E$
.\tests\support\New-ExlSyntheticLogs.ps1 -Path E:\ElrSim -Server EXCH01,EXCH02 -Only EXCH01 -Days 14

# First collection (-Fresh), the same console table as -Mode Collect, then duration, rate, database size and statistics
.\tools\Measure-ExlCollection.ps1 -LogPath D:\ElrSim -WorkPath D:\ElrWork -Fresh -Set 'Collection.BackfillDays=15'
.\tools\Measure-ExlCollection.ps1 -LogPath '\\{0}\E$\ElrSim' -Server EXCH01,EXCH02 -WorkPath E:\ElrWork -Fresh `
    -Set 'Collection.BackfillDays=15','Collection.Parallelism=2'
```

`New-ExlSyntheticLogs.ps1` writes HttpProxy, IIS front end and back end, MAPI back end, SMTP front end and message tracking files, using the exact Exchange formats and the noise of a real server: probes, health mailboxes, server-to-server traffic. `Measure-ExlCollection.ps1` writes a configuration for these servers in `-WorkPath` (database, logs and reports go there too). It runs the collection and the retention as `-Mode Collect` does, and `-Report Usage|Detailed` also measures a report. Run it a second time without `-Fresh` to measure an incremental collection.

### 12.3 Reading the statistics, tuning

Each collection writes a statistics line to the execution log:

```text
Collection threads: 124.6 s, 4 parse thread(s) busy 71% (354.2 s), apply thread busy 41%: client access 8.5 s,
back end 2.3 s, rows 15.0 s, sessions 20.5 s, aggregates 3.2 s, commits 1.4 s (5 batches), waiting for files 64.7 s;
WAL copied into the database in the background 8 time(s), 44.5 s; GC 545 collections, pauses 10.5 s; WAL 1.54 GB
Retention: deletes 0.0 s, vacuum 0.0 s, statistics 0.2 s, WAL 1.56 GB written into the database in 22.4 s
```

| Statistic | Meaning |
|---|---|
| **Parse threads busy close to 100 %** | The processors are the limit: more processors help, or a higher `Parallelism` if the computer has idle processors. |
| **Apply thread busy close to 100 %** | The write thread is the limit (one thread by design). More parse threads do not help. |
| **Commits and WAL copies long** | The disk is the limit. Put `Storage.DatabasePath` on a faster disk (SSD). On the lab's Standard HDD the commit time varied from one run to the next, from 1 s to 75 s for the same logs. |
| **Waiting for files** | Time the write thread had nothing to do: the reading was slower than the writing. |

- **`Parallelism`.** The default is one thread per processor, from 2 to 16. On the lab's 4 vCPU servers, where the parse threads were the limit, 4 threads read one server in 123 s, 3 threads in 143 s and 2 threads in 142 s. The parse threads run at below-normal priority, and the write thread at normal priority: on an Exchange server, Exchange and the write thread get the processors first. Lower `Parallelism` on a collector that shares its processors with other work.
- **Many servers.** At most `Parallelism` files are read at once (default: one per processor, at most 16), whatever the number of servers. The folders are listed 2 × `Parallelism` at a time (at most 16). `MaxFilesPerServer` (default 4) spreads the reads over the servers. With 96 servers and 16 threads, each server serves at most a few files at a time, one after the other. The unit of work is the **file**: every folder of every server is read at the same time, and a file is read by one thread from start to end (its lines are in time order, and its read position is saved with its rows).
- **Antivirus.** An antivirus that scans every log file at its first opening adds a fixed time per file. On the load-test PC, Microsoft Defender added 74 ms per file: 40,847 small files (a month of four servers, 2.8 GB) took 13 minutes, against 0.7 ms per file once scanned. Microsoft recommends excluding the Exchange log folders from the antivirus of the Exchange servers. A collector on another server reads them over SMB: exclude the database folder of the tool, and check the scanning of network files.
- **Disk space during the first collection.** The WAL file (`…sqlite-wal`) grows to about the size of the database and is emptied at the end, so plan about twice the size of the database. A database created by 1.x keeps its 4 KB pages.
- **Memory.** A first collection uses the most memory: 2.3 GB at peak for the load test (two servers, 14 days), most of it for the client sessions of the batch being written and the 256 MB page cache. The next collections read only the new lines and need much less.
### 12.4 Report performance

A report only reads the database, so its time depends on the period, the number of servers and the report type. On the load-test database of 4 servers (4.6 GB), on the same PC:

| Report | Rows | 2.0.0 |
|---|---|---|
| Usage, 30 days (`-NoCollect`) | 805,154 `ClientAccess-Daily` rows, 148,061 SMTP clients | **1 min 15 s** (3 min 01 s before the changes below) |
| Detailed, 7 days (`-NoCollect`) | 1.57 million rows in the HTML file (101 MB) | **3 min 25 s** (5 min 41 s before) |

**Version 3.2.** 3.2 keeps collection and report time and memory close to 3.1; switches in the configuration turn off the new sources.

What 2.0.0 changes:

- **Page cache.** A report opens the database with the same 256 MB page cache as a collection. Large temporary sorts can spill to disk; the cache is not a total process memory limit. In 2.0.0, these sorts were forced into RAM.
- **Messages per server and per hour.** These are counted in a single pass over a covering index of the tracking events (`ix_msg_flow`), using a 64-bit hash of each message id. Before, two `COUNT(DISTINCT …)` queries sorted every message id of the period, which took 67 s of the 3 minutes above. The SMTP counts use a covering index too (`ix_smtp_flow`).
- **SMTP transcripts.** They are read only for the transactions that the report shows: none for a Usage report, at most 200 per SMTP client for a Detailed report. Before, every transcript of the period was read and decompressed.
- **Timing.** The execution log gives the 8 slowest steps of every report (`Report step: …`): query or file, time and rows.

The first opening of a 1.x database by 2.0.0 builds `ix_msg_flow` and `ix_smtp_flow`: about 10 s for 3.4 million tracking events on the load-test PC, a few minutes for a large database on a slow disk.

**Large Detailed reports.** `-NoCollect` skips log collection, not the reconstruction of report details. Session JSON and timelines are reconstructed in batches bounded by count (128) and estimated bytes; tracking and SMTP are correlated one message at a time. Datasets share a memory allowance: the largest retained dataset is spooled to `.report-<id>.tmp` in the new report folder when that allowance fills. HTML is written progressively in chunks of at most 5,000 rows, normally about 1 MB of estimated row memory (smaller with a low budget and many workers); a single larger row remains complete. CSV files are never truncated, and `MaxHtmlRows` still applies only to HTML.

`Report.MemoryBudgetMB` defaults to **512 MB**. One quarter is reserved for the source SQLite cache (at most 256 MB), 8 MB for the temporary SQLite cache, half less 8 MB for retained row estimates, and one quarter for ordered in-flight CPU work. This is a budget for these components, **not a ceiling for the PowerShell process**: runtime/GC overhead, identity aggregates, loader lookahead and an individually oversized row/session can require more memory. The caller's SQLite cache setting is restored after a report.

`Report.Parallelism` defaults to **0** (up to four CPU workers, leaving one processor when possible). It parallelizes session JSON parsing, timeline reconstruction and HTML compression, **not collection or database reads**. Pending work is limited by both worker count and estimated bytes; results are exported in their original order. `1` disables CPU parallelism. Increasing workers is useful only while CPU is the bottleneck; on a busy Exchange server or slow disk, start with one or two.

SMTP client and Edge destination samples use the existing rule (200 transactions, failures first), in memory or on disk according to the budget. Samples are independent arrays and their intermediate dataset and charged grouping structures are released after selection. Transcripts remain immutable IDs in HTML-only columns until an emitted row is resolved. The byte-bounded LRU uses at most one eighth of the working allowance (capped at 16 MB); chunk sizes are measured after resolution. No transcript is truncated. Edge banner discovery reads at most three candidate transcripts per destination with the same bounded cache, keeping only the host name.

Message correlation stages compact SMTP metadata in private scratch tables. A short-key scratch index preserves .NET Unicode `OrdinalIgnoreCase` semantics, while source reads use the existing binary message-ID indexes. No custom source collation or new persistent index is required. Transcripts outside the HTML row cap are not decoded for the message view or copied into scratch.

The complete `SmtpSessions.csv` is streamed directly from the source database, one transaction at a time: these CSV-only transcripts are not copied into the temporary database. An HTML-only report counts SMTP transactions but does not read their complete CSV transcripts. `Report stage: ...` lines are written at each major phase, before it completes; the final `Report step: ...` lines still give the slowest timings.

Spilled message rows are physically materialized into a different dataset table in UTC-millisecond order once, then exported sequentially. There is no self-insert, window function or whole-report group-index build. Message routes and samples also use UTC keys with stable ties; local display timestamps and native DST rules are unchanged.

**Full-volume lab run of the current candidate.** Seven-day Detailed reports on the same isolated database snapshot, with a **512 MiB** budget, produced **504,470 message-view rows**, **1,029,919 SMTP transactions** and **5.91 GiB of CSV/HTML files** per run. One worker completed in **7 min 56 s**, with **771 MiB** peak working set; two workers took **19 min 29 s**, with **570 MiB** peak. Complete CSV hashes and decoded HTML rows matched; the source and snapshot database hashes were unchanged. These were consecutive HDD runs with different cache/I/O conditions, not a controlled CPU speedup experiment: no parallel acceleration is demonstrated. Start with `Report.Parallelism = 1` on this kind of I/O-bound collector and measure before increasing it; the default is unchanged. The initial 20-minute watchdog interrupted a progressing, multi-GiB SMTP CSV export, not an out-of-memory failure.

All report queries, including deferred text and streamed SMTP rows, use one read snapshot. Concurrent WAL collections can continue, but their newer rows appear only in the next report; a long-lived report may delay WAL truncation until its snapshot closes. The existing old-schema upgrade procedure is unchanged. CSV/HTML files use `.partial` names while being written and are renamed only after closing successfully; execution folders have a unique suffix. Worker failures are drained without hiding the first error, cleanup errors are surfaced too, and malformed timeline JSON stops the report instead of silently dropping steps.

The e-mail's top-10 failure summaries are accumulated without retaining every failed session. Identity aggregates and the details of an individually oversized message/session still consume RAM; this is not a fixed process-wide memory ceiling.

Keep enough free disk space for both the final exports and the temporary datasets. Temporary rows contain the same sensitive details as the reports, inherit the report folder's access controls, and are removed on normal completion or a handled error. A killed process or power loss may leave the temporary file in its report folder; remove that interrupted report folder when no process is using it. Reports may take longer on slow storage. Collection cache, schema, retention and source data are unchanged.

SQLite connections normalize Windows drive and UNC paths to extended form internally, including the report-local scratch database and collector worker connections. Deeply nested database and report folders can exceed the legacy 260-character path boundary; configured locations, displayed paths and access controls are unchanged.

Initial comparison of the **disk-only** correction on an unchanged synthetic database (2 servers, 7 days, 1.8 GB of source logs, 118,275 sessions): peak working set **1,567 -> 619 MiB**, generation **28 -> 80 s**. The complete CSV contents and decoded HTML details were unchanged (messages with the same timestamp can have a different tie order). The actual `-Range Last7Days -ReportType Detailed -NoCollect` entry command then completed at **546 MiB** peak, without changing the database (a database already of the current version: on an older one, the first report upgrades it once, see 11.2). These are PC measurements of the previous disk-only candidate, not measurements of the configurable hybrid/parallel engine or a universal RAM/time guarantee.

<!-- icon: wrench -->
## 13. Modifying the tool

| Change | Where |
|---|---|
| A noise rule (account, client, URL, sender) | `config\…psd1`, section `Noise`. New lines are filtered at the next collection; what is already stored is not changed. |
| Texts, colours, tabs, columns shown | `templates\Report.template.html` (no rebuild). Columns are described in the report metadata. |
| Parsing, a new field, a new status | `src\Engine.Collector.cs` (collection), `src\Engine.Sessions.cs` (sessions, back-end logs, POP/IMAP), `src\Engine.Report.cs` and `src\Engine.ReportSessions.cs` (datasets), `src\Engine.ReportRows.cs` (hybrid report rows), `src\Engine.ReportExecution.cs` (ordered CPU workers), `src\Engine.ReportTranscripts.cs` (compact links/deferred text). A source tree compiles the engine in memory at every start, and a release ships the assembly built from the same sources; a changed source no longer passes the integrity check until the integrity manifest is regenerated and signed (below the table). Add a test. A `Parse…` method runs on a parse thread: it may only fill the records of its `ParseContext` (no database, no session, no shared dictionary); what depends on other files goes to the apply side (`HandleAccess`, `Apply…`, `EmitPopImap`). |
| Collection pipeline, threads, batches | `src\Engine.Pipeline.cs` (plan, parse threads, apply thread, prepared statements, background WAL copies). Check a change on a load test (chapter 12.2) and with `Parallelism = 1` against the default: the *Parallel collection* test compares both. |
| E-mail | `src\Engine.Mail.cs` (SMTP client, MIME, summary of the report), `ExchangeLogReport.psm1` region 10 (settings, DPAPI credential file). |
| Database schema | `src\Engine.Store.cs` (`Schema`, `Migrate`). New tables: `CREATE … IF NOT EXISTS`; a new column of an existing table: `ALTER TABLE` in `Migrate` (done at the next collection) and a new `schema_version`. |
| Console output | `ExchangeLogReport.psm1`, region 1 (same functions as Purview DLP Report). |
| Log folders (`-Mode Discover`) | `ExchangeLogReport.psm1`, region 9 (IIS sites, paths file) and `src\Get-ExlExchangeSettings.ps1`, the Exchange part, run in **Windows PowerShell 5.1**: keep its syntax 5.1 (no `??`, `?.`, ternary operator); the tests run its functions in `powershell.exe`. |
| This guide, the user guide | `package\docs\ExchangeLogReport-Guide.md` (developer guide) and `package\docs\ExchangeLogReport-UserGuide.md` (prerequisites and everyday commands only), then `.\tools\Build-Documentation.ps1`, which builds both (also run by the package tool). A link to the other guide (`ExchangeLogReport-Guide.md#4-prerequisites`, GitHub anchor) becomes a link to its HTML file. |
| README graphics (GitHub) | `.\tools\New-DocumentationImages.ps1` renders `package\docs\images\readme-*.png` (light and dark) from the cards and flow blocks of this guide, with its CSS and icons (Microsoft Edge, headless). Run it after `Build-Documentation.ps1` when chapters 1, 2, 3 or 11 change. |
| Version | `package\ExchangeLogReport.psd1` (`ModuleVersion`), `$script:ToolVersion` in the module, headers, front matter of both guides, `CHANGELOG.md`. |

```steps
Test | `Invoke-Pester -Path .\tests\ExchangeLogReport.Tests.ps1 -Output Detailed` — no Exchange needed: the logs are generated with the exact Exchange formats.
Build the guides | Before the integrity manifest is generated and signed: `.\tools\Build-Documentation.ps1` writes `package\docs\ExchangeLogReport-Guide.html` and `package\docs\ExchangeLogReport-UserGuide.html` (self-contained: images inline).
Build the package | `.\tools\Build-Standalone.ps1` — builds the folder from the signed sources (it does not rebuild the guides), then `-Manifest` and `-Seal` after the owner signs the manifest; no database, no reports, no logs.
```

<!-- icon: beaker -->
## 14. Validation in the lab

Four Exchange Server SE mailbox servers EXCH01 to EXCH04 (two Active Directory sites, one DAG), collector on EXCH01 as SYSTEM, PowerShell 7.6.6 portable, 60 days of logs:

- EXCH01: *Client access only* — one real user (the lab administrator, remote PowerShell and OWA);
- EXCH02, EXCH03, EXCH04: *No real usage* — everything was probes and health mailboxes;
- 197 unresolved `PowerShell Ping` requests in HTTP 500 on 2026-09-23 every 3 minutes: an EMS session left open whose back end no longer answered — found without any manual query;
- no message and no SMTP transaction: no mail flow in the lab in that period (last tracking log 2026-07-28); the 288,000 SMTP lines per server were load balancer and local probes.

### 14.1 Generated traffic

Six test mailboxes spread over the four databases and two sites, traffic sent from EXCH01 and EXCH03 to the four front ends directly (like a load balancer without affinity), for 15 minutes:

| Client | Scenario | What the report shows |
|---|---|---|
| Outlook (MAPI over HTTP, Autodiscover, EWS, OAB) | 4 Outlook starts (Connect, Execute, PING, address book Bind/Unbind, Disconnect) | 4 MAPI sessions (one per client instance), front end > back end path, back-end detail (`MAPI OK`, `OwnerLogoff`) on Connect/Disconnect; OAB download *Failed* (404) |
| iPhone (ActiveSync) | Provisioning then FolderSync / Sync / Ping, 3 times | *Recovered*: `FolderSync 200` with a **back-end error `DeviceNotProvisioned`** then `InvalidPolicyKey`, provisioning, then sync OK; Ping excluded from slow requests |
| Android (ActiveSync), user blocked | `ActiveSyncEnabled $false` | *Failed*: every `FolderSync 200` / `Provision 200` is **`UserDisabledForSync`** in the back end, each answered after **19 s** (Exchange delays blocked devices) |
| iPhone, wrong password | Basic authentication | *Failed*: `401.1`, Win32 `1326` attributed to the account from IIS (HttpProxy only logs an anonymous 401) |
| OWA (forms logon) | Logon on a front end of the other site | Logon redirected to the OWA URL of the mailbox site, first page *Slow* (6.2 s) |
| CRM application (EWS) | Malformed SOAP request then valid requests | *Recovered* (400 then 200) |
| Outlook for Mac | Autodiscover, EWS, a request to a missing page | *Failed at end* (404) |
| IMAP / POP / SMTP client | IMAP and POP over TLS, SMTP submission (587) | IMAP front-end connections and back-end commands in one session (LOGIN 9.5 s *Slow*, `FETCH` refused on an empty mailbox), POP without error; the 587 submissions in **SMTP clients** with the real client (`XPROXY`) |
| POP disabled | `PopEnabled $false` | *Failed*: `PASS -ERR` |
| Application relay (SMTP 25) | Messages to two recipients, unknown recipient, relay attempt outside, scanner | One row per message with its route (front end, hub, mailbox delivery); refused relay and invalid addresses as *Rejected (SMTP)* in **Messages**; the application and the scanner in **SMTP clients** |

Result: 20 client sessions (9 with failures), 29 failed or slow requests, 20 messages (6 refused during the SMTP conversation), 3 SMTP clients, every server *In use*. The step commands found the raw lines on the servers (HttpProxy `Execute` on EXCH02, `W3SVC2` `UserDisabledForSync` on EXCH01).

### 14.2 Log folders and accounts

Collector on an administration server (Windows Server 2025, not an Exchange server), domain account member of a universal group that is local administrator of EXCH01 to EXCH04 and member of *View-Only Organization Management*; on EXCH04, message tracking and the Hub SMTP receive logs moved to `E:`, the Default Web Site logs moved to `E:\IISLogs`, and a second web site *OWA External* with OWA and ECP virtual directories:

| Test | Result |
|---|---|
| `-Mode Discover` from the administration server | Exchange remote PowerShell (Kerberos) in Windows PowerShell 5.1 on EXCH01; 4 mailbox servers; on EXCH04 *not in the default folder: IIS front end, SMTP in (Hub), Message tracking*, and the custom site *OWA External* (`owa, ecp`, front end); every folder readable through `C$` and `E$`. |
| Collection with the paths found | The moved folders and the custom site are read (*IIS OWA External* row). |
| IIS log folder of the custom site moved after `-Mode Discover` | Next collection: *IIS logs of the custom IIS site 'OWA External' moved to \\EXCH04\E$\IISLogs\W3SVC3 (was …\C$\…)*, read from the new folder, exit code 2 until `-Mode Discover` runs again. |
| Scheduled task without *Log on as a batch job* | Task not started, last result `0xC000015B`. |
| `-Mode Discover` as SYSTEM on an Exchange server | Refused: SYSTEM has no Exchange role (Exchange Management Shell connection denied). The collection as SYSTEM works. |

### 14.3 Edge Transport server

Exchange Server SE Edge Transport server EDGE1 (workgroup, no IIS, subscribed to the organisation), tool run on the Edge itself as SYSTEM with PowerShell 7.6.6 portable, configuration `@{ Name = 'EDGE1' }` without `Role`:

| Test | Result |
|---|---|
| `-Mode Collect` before `-Mode Discover` | *EDGE1: Edge Transport server (detected): SMTP protocol logs and message tracking only.* No IIS, HttpProxy, MAPI, ActiveSync, POP or IMAP row, no warning, exit code 0; *SMTP out (Edge)* and *Tracking* read, *SMTP in (Edge)* *no file* (receive connector logging off). Before 1.5.0 the same run showed the IIS settings as not readable and the client access folders as *not found* (exit code 2), and read no Edge SMTP log. |
| `-Mode Discover` as SYSTEM | Local Exchange Management Shell of the Edge; *Edge Transport (SMTP and message tracking only) · default folders*; logging off reported on the receive connector and on the two EdgeSync send connectors; paths file with `Role = 'Edge'`. |
| Detailed report | EDGE1 *Mail flow only*; the outbound messages to Exchange Online with their SMTP sessions. |
| Edge report with generated traffic (1.6.0) | Verbose protocol logging on the receive connector of EDGE1 and on *EdgeSync - Inbound to Site1*; internet senders simulated from two addresses (partners with and without TLS, newsletter, unknown recipient, relay attempts), outbound messages from the Pickup folder of EXCH01. Report: 6 SMTP clients (3 partners, the open relay attempt with its 2 refusals, the 2 mailbox servers sending outbound mail), 3 SMTP destinations (the 2 mailbox servers through EdgeSync, Exchange Online with 2 failures `501 5.1.4 Recipient address reserved by RFC 2606`), 14 messages: inbound mail *Relayed* to the organization, relay attempts *Rejected (SMTP)*, the NDR to the newsletter (recipient validation off on the Edge: the unknown recipient was accepted, then bounced). It also showed a **routing loop**: messages to the tenant domain `<tenant>.onmicrosoft.com` (an *InternalRelay* accepted domain without send connector) went back and forth between the Edge and the mailbox servers (`RECEIVE > SENDEXTERNAL` repeated, then `DEFER`). |
| Upgrade 1.5.0 > 1.6.0 on EDGE1 | The files read through `\\EDGE1\C$` before `-Mode Discover` and through `C:\` after are recognised: no file read twice (1.5.1). |

### 14.4 Collection performance and e-mail (2.0.0)

The synthetic logs of the load test (12.2) were written on two mailbox servers of the lab, EXCH01 and EXCH02. Each server has 4 vCPU, 16 GB and a Standard HDD `E:`, and got 14 days of logs (`E:\ElrSim`, 7.2 to 7.4 GB). The collector was EXCH01, as SYSTEM, reading both servers through `\\<server>\E$`. Its database was on `E:`.

Both versions ran on the same collector, with the same logs (9,597 files, 14.6 GB, 33.1 million lines) and the same account. Before each "cold" measure, the Windows file cache of EXCH01 (and of EXCH02 for the collection) was emptied, as after a restart. "Warm" is the same report run again right away. Times are those of the whole command.

| Measure (EXCH01, 4 vCPU, Standard HDD) | 1.6.1 | 2.0.0 | Factor |
|---|---|---|---|
| First collection, 14 days of both servers | **4 h 55 min 49 s** | **6 min 02 s** | × 49 |
| Next collection, nothing new (hourly task) | 7 min 17 s | 2.6 s | × 168 |
| Usage report, 30 days, cold (`-NoCollect`) | **14 min 57 s** | **2 min 30 s** | × 6 |
| Usage report, 30 days, warm | 27 s | 18 s | × 1.5 |
| Detailed report, 7 days, cold (`-NoCollect`) | 15 min 36 s | 6 min 58 s | × 2.2 |
| Detailed report, 7 days, warm | 52 s | 45 s | × 1.2 |
| Database | 2,522 MB | 2,212 MB | − 12 % |

1.6.1 reproduced the production capture: on EXCH01, HttpProxy took 1 h 04 min (1.1 MB/s) and message tracking **43 min 58 s (273 KB/s)**, the 45 minutes of the capture. On EXCH02, they took 1 h 27 min and 54 min. In 2.0.0, every source of both servers is read at the same time. A report is mostly disk reads (cold) or processor (warm): on a hard disk, keep the database on the fastest disk of the collector.

Run on its own, EXCH02 collected its logs in 2 min 03 s to 2 min 23 s (4 or 3 parse threads), plus 23 s to copy the WAL at the end. With 4 KB pages, that copy took 58 s.

E-mail, from EXCH02 to the receive connectors of EXCH01 (Exchange Server SE, self-signed certificate):

| Test | Result |
|---|---|
| Anonymous, port 25, no encryption | Sent. |
| Anonymous, port 25, STARTTLS, `CertificateThumbprint` | Sent, TLS 1.2. |
| The same without `CertificateThumbprint` | Not sent: the self-signed certificate is not trusted, and the message says so. |
| Basic, port 587, STARTTLS, a mailbox account saved by `-Mode MailCheck -Credential` | Sent, `AUTH LOGIN`. A wrong password gives `535 5.7.3 Authentication unsuccessful`. |
| Kerberos, port 587, another mailbox account saved | Sent, `AUTH GSSAPI` with SPN `SMTPSVC/<server FQDN>`, including the RFC 4752 security layer. |
| Kerberos as SYSTEM, port 587 | Refused by Exchange: `535 5.7.3 Unable to proxy authenticated session`, because the computer account has no mailbox. The tool explains why (8.1). |
| Kerberos as SYSTEM, port 25 | Not offered: the default front-end connector announces `AUTH NTLM` only. |
| Usage report, 7 days, `-NoCollect -SendMail`, Basic | Sent in 6.9 s, `ExchangeLogs.html` (1.2 MB) attached. |
| Detailed report, 24 hours, `Mail.Enabled`, Kerberos | Sent in 14.3 s, HTML (3.3 MB) attached. |
| Detailed report, 7 days, `Attach = 'Zip'`, `MaxAttachmentMB = 1` | Sent in 34 s without attachment: the zip of the report (73.2 MB) is larger than the limit. The console and the message say so, and the message gives the folder of the report. |
# Part V · The portal

<!-- icon: layers -->
## 15. The portal

The portal (`Start-Portal.cmd`, `-Mode Portal`) is a local, on-demand consumer of the retained SQLite evidence. This chapter supplements the Usage and Detailed explanations: the collector still owns ingestion, reconciliation and retention. The illustrated operator procedure is [chapter 6 of the user guide](ExchangeLogReport-UserGuide.md#6-c--investigate-in-the-browser). `-Mode Serve` and `-Mode MailTest` are the former names of `-Mode Portal` and `-Mode MailCheck`: they are read case-insensitively, run the same mode, print one warning (*-Mode Serve is deprecated and will be removed in 4.0 at the earliest: use -Mode Portal.*) and will be removed in 4.0 at the earliest. Monitoring that looks for the event 1000 text *Run started: mode Serve* (or *mode MailTest*) must look for *mode Portal* (or *mode MailCheck*) from 3.2.

### 15.1 The lifecycle and the two consumers

| Operation | Reads | Writes / boundary |
|---|---|---|
| Explicit `Discover` | The designated Exchange configuration and log paths, under the existing permissions | Collector discovery state; never started by the portal |
| Scheduled or explicit `Collect` | The new log lines of the configured sources | SQLite source evidence, correlation and derived structures, collector state, through the one writer |
| `Report … -NoCollect` | The collected database | Static Usage or Detailed HTML and CSV files; mail only when configured or requested. An older database is upgraded once first, under the collector lock (11.2) |
| `Portal` | Retained SQLite evidence, through bounded read-only requests | HTTP responses and deliberate browser CSV downloads: no new source rows, no migration, no report snapshot |

In short: **Exchange logs → collector → SQLite commits → either static reports or the local API → the portal views.** No static report must exist before the first page. Noise removal is not anonymisation, and a different presentation does not restore evidence that retention removed.

### 15.2 Entry points and database identity

Use the whole package. `Run-Collector.cmd` verifies it and starts the PowerShell of the package with the collection garbage collector settings. `Start-Portal.cmd` verifies it and runs `Invoke-ExchangeLogReport.ps1 -Mode Portal`; `-DatabasePath <absolute path>` selects a compatible copy, `-Port` an exact local port (the portal shows the Detailed report's own page, built from `templates\`; the days of the portal are days of `Report.TimeZone` of the configuration), `-DevelopmentMode` allows an unverified source checkout. The launchers start a signed release only; an unsigned build (CI artifact, `Build-Standalone.ps1 -Unsigned`, a source checkout) is started with `powershell\pwsh.exe -NoLogo -NoProfile -File Invoke-ExchangeLogReport.ps1 -Mode Portal -DevelopmentMode` (chapter 5.1). `Database-Storage.cmd` is the storage tool, separate from the portal: it has no web endpoint.

The configuration is still `config\ExchangeLogReport.config.psd1`. A portal `-DatabasePath` selects the database of the portal only; it does not change `Storage.DatabasePath` of the scheduled collection, and a copy does not show the later writes to the original. A live database in WAL mode needs a consistent SQLite backup, not a copy of its main file alone.

The portal accepts the current schema (15) and never migrates a source. Schema 14 or older is refused until a writable collection or a verified copy migration (`Database-Storage.cmd --storage-copy --migrate`) has run. The migration to 11 rewrites the message rollups and the client of every SMTP transaction in one all-or-nothing transaction: plan on the order of 3 to 5 minutes of exclusive write access and about 6 GB of free disk space for a database of about 20 GB (5.5 million rollup rows, 1.9 million SMTP transactions; an estimate from prototypes, measure it on a copy first); schema 12 reconciles every message rollup again in one transaction, schema 13 only the messages with a `SENDEXTERNAL` event, and schema 14 every message rollup again in chunks of 100,000 messages, schema 15 counts the deferrals of the stored messages window by window (11.2). SMTP rows written, changed or deleted by a program that is not the collector, and the retention, wait in two queues until the collection, the retention or an explicit `RefreshServeRollups` reconciles them: until then the portal answers 503 `SmtpClientsPending` or `RollupPending` rather than an out-of-date list.

Schema 12 also has covering indexes for the period reads: `ix_rollup_last(member_last_ms,member_first_ms,status,events_count,kind,direction,servers)`, `ix_rollup_status_last(status,member_last_ms,member_first_ms,events_count,kind,direction,servers)` and `ix_session_time(start_ms,end_ms,requests)`, the indexes of the overview and of the unresolved failures (`ix_msg_noid_flow`, `ix_event_resolution`, `ix_usage_day_success`), and two upper bounds of the journey and session spans in `metadata` (`rollup_max_span_ms`, `session_max_span_ms`, raised by triggers on any write, never lowered). A list, a count or a detail of a period reads the index range `[from, to + span)` of the rollup and `[from - span, to)` of the sessions, whatever lies after the period; the result is exactly the same rows. A database that lacks one of these objects answers 422 `ShapeRequired` in the portal until its next writable open (one collection; a few minutes on a 20 GB file) or `--storage-copy --migrate` adds it.

The authentication types are two columns of the same schema: `access_client.auth_type`, the seventh key column of the table, and `client_session.auth_modes`. A database that lacks them is folded at its next writable open (`access_client` rebuilt with every row copied with `auth_type` `''`, the row counts compared before the old table is dropped; `client_session` gets a nullable column); a report, `-Mode Status` or any other read-only open folds it once first. The columns are checked on the table (`pragma_table_info`). Until then the portal refuses it (422 `MigrationRequired`: such a database is of schema 12), `VerifyServeRollups` fails, and `Database-Storage.cmd --storage-copy --migrate` folds a copy (its report names the rebuilt table among the exclusions; a copy without `--migrate` keeps the source shape).

The overview of the portal (`/api/overview/servers`) reads the mail flow of the whole hours of a period from `mail_flow_hour` (one row per UTC hour and server) and that of the partial hours at its two ends from the rows; the messages of each server come from the rollup index (a journey inside the period counts for each server of its route, a journey crossing a bound of the period for the servers of its events inside it, a tracking event without Message-ID by its internal id). The figures are those of the static report. The table is derived data: the collector maintains it in the batch transaction, triggers queue the hours of every other write (and the retention) in `mail_flow_dirty`, the next collection or `RefreshServeRollups` recomputes them, and until then the portal answers 503 `MailFlowPending`. It is built from the rows and proved by recomputation in the same transaction by the migration to schema 12 or by the next writable open of a schema-12 database written before it (two grouped scans of the tracking events and SMTP transactions; on a synthetic store of 7.35 million tracking events and 2.94 million SMTP transactions the whole upgrade, index rebuilds included, took about 90 s on a fast PC: measure it on a copy of a large database first), and verified by recomputation by `VerifyServeRollups` (`MailFlowVerified`, `MailFlowRows`) and by the storage copy (`mailFlow` in the report). A user filter selects mail by address text, which the table does not hold: the overview then reads the rows of the whole period. The portal keeps the complete answers of `/api/overview/servers`, `/api/users` and `/api/operations` in a result cache (64 MB, `"cached": true` in the answer) until another connection commits to the database (`PRAGMA data_version`), and admits at most `MaxConcurrency - 2` (at least one) of these aggregate requests and exports at once, of which one export (an export has no total deadline: with the default four workers, the overview keeps an admission while an export streams), and at most `MaxConcurrency - 1` of the requests of the list layer that may scan (the counts, the value lists and the filtered list pages), both classes together below `MaxConcurrency` (429 `Busy` otherwise; an answer of the result cache and `/api/report-meta`, which keeps the aggregate deadline, are not counted): with the default four workers, one always serves the unfiltered pages, the details and the report description. A count, value lists or a filtered page whose client has gone (the page cancels what a newer filter supersedes) ends at once instead of reading to its budget; a filtered page has a budget of 500 ms (the page continues it from `scannedTo`), the counts and the value lists that of `-ScanBudgetMs`. A server that appears only in the mail flow (no client access in the period) is named by the smallest (binary) spelling of its name in the period; the static report names it by the first spelling it reads, which differs only in the casing of a server written in two spellings.

`Store.VerifyServeRollups()` (and the storage copy, on the source and on the staged file) recomputes every message rollup by a merge scan: the tracking events and the SMTP transactions are each read once, sorted by their exact Message-ID, and compared with the rollup rows read in the same order, so the run is bound by the disk bandwidth, not by its random reads. The sort files (`etilqs_*`) are written next to the verified database (about 15 % of its size free there, checked before the run); SQLite deletes them when the run ends, and files left after a power cut or a crash can be deleted. The sort folder is a process-wide SQLite setting: the verification runs alone in its process (the portal never calls it). A default run has no row budget: it stops when it makes no progress for 600 s (no SQLite step and no verified message), and at 24 h; `VerifyServeRollupsWithDeadline` sets an explicit deadline. The receipt reports `Method`, `EstimatedSeconds` (3 × the file at 20 MB/s), `FileBytes`, `StallSeconds`, `CacheMissPages`, the sort folder and its free space (`TempDirectory`, `TempFreeBytes`), the largest total size of the sort files seen during the run (`SortPeakBytes`, sampled every 5 s), the longest time between two heartbeats (`MaxProgressGapMs`, the margin left to the 600 s) and the recomputation of the mail flow per hour (`MailFlowVerified`, `MailFlowRows`).

### 15.3 Components and the request boundary

| Surface | Responsibility |
|---|---|
| `src\Engine.Serve.cs` | The loopback `HttpListener`, the launch and readiness lifecycle and the authenticated API boundary |
| `src\Engine.ServeQuery.cs`, `src\Engine.ServeAggregates.cs` and the Serve rollup and verification files | Bounded queries, exact-evidence semantics and derived-state readiness; never browser-side SQL |
| `src\Engine.ServeUsage.cs` | The datasets of the Detailed report in the portal: `/api/report-meta`, `/api/overview/servers`, `/api/requests`, `/api/users`, `/api/operations` and `/api/authentication` (with `/api/authentication/{id}`), with the report's own columns and row builders |
| `src\Engine.ServeScan.cs`, `src\Engine.ServeFilterExpression.cs` | The list layer of the portal: keyset pages, exact counts with their histogram (`/count`) and value lists (`/facets`) of the client sessions, failed and slow requests and messages, with the filters of the report page (its expressions and search syntax, compiled on the server and tested on the cells of the list), read chunk by chunk under a time budget |
| `templates\Report.template.html`, `templates\Report.template.js` | The page of the portal: the Detailed report's own page in served mode (`{"served":true}`), built by the portal at start and served as `/` and `/report.js` only. Its requests carry the selected bounds and the per-start token; the fragment token is removed from the address bar and kept in the session storage of the tab. No build step, development server, Node.js or CDN |

The listener binds only to `127.0.0.1`. There is no remote endpoint, CORS, arbitrary SQL, process execution or web maintenance API. Windows HTTP.sys permissions or a port conflict can prevent the start: the error is reported and no URL reservation, firewall rule or service is changed; a required reservation is reviewed and granted by the administrator. Readiness files and launch tokens are private: never commit, package or paste them into a ticket.

### 15.4 Selection, concurrency and freshness

**The day bar.** The page of the portal is the Detailed report page, with the same five views; its scope bar is the day bar, and the period of the scope bar of a static report is not shown. The days are days of `Report.TimeZone` (the page reads its IANA name, `timeZoneIana` of `/api/meta`, and falls back to the zone of the browser): a day is `[D 00:00, D+1 00:00)` of that wall clock, 23 or 25 hours on a daylight-saving change. **1 day**, **3 days** and **7 days** keep the end day; **Previous day** and **Next day** shift both bounds by one day (a bound on a day boundary stays on one); **Jump to day** keeps the length; **From** and **To** (wall clock of the report zone; **From is inclusive, To is exclusive**) with **Apply** choose any period of at most 31 days; **Server** and **User** (a contains selection on the account or the mailbox, matched on the server) narrow every request of the page. The portal opens on the day of the newest collected data (`coveredTo` of `/api/meta`). The selection is kept in the address (`day=YYYY-MM-DD&days=n`, or `start` and `end`, then `server`, `user`, `tab`, `open=` and the filters of the open list), so an address can hold private account names and servers; a new selection reloads the page and cancels the requests of the view it replaces (the browser closes them and the server stops reading). The caption under the bar names the days, the zone, the newest collected data, and the size and schema of the database.

**Loading.** `/api/report-meta` describes the datasets of the selection: their columns, their list and detail routes, and one pack per day for the lists sliced by day. The page then loads in three lanes, with at most three background requests at once so that a worker stays free for what the reader opens: the overview (`/api/overview/servers`), the period tables (users, operations, authentication, SMTP clients) and the lists, the open tab first; the value lists take the slots the lanes leave. The lists of messages, client sessions and failed and slow requests pass a window on their sort key (`orderFrom`, `orderTo`: the last event of a message, the start of a session, the time of a request): day k is `[day start, day end)`, without the upper bound on the newest day and without the lower bound on the oldest one, so each row is in exactly one day and the days concatenated newest first are the whole-period list in the same order.

**Loaded or Remote.** For each list, the page reads the first page (500 rows) of the newest day at once, then the exact count of each day (`/count`, with its histogram). A list of at most `ClientRowsMax` rows (`-ClientRowsMax`, 10,000 to 1,000,000, default 50,000; fewer when the memory guard of the page leaves less room) is loaded whole, in keyset pages of 2,000 rows, two days at a time, and its tab works as in the static report: the pill of the tab says **Loaded**. A larger list is browsed on the server and says **Remote**: the scrollbar takes the exact total, and a scroll position becomes a rank, located from the day counts and histograms (refined to 1 s) and read in pages of 500 ranks (64 pages kept, the next one read ahead). A Remote list is sorted by its time key (**Start**, **Time**, **Last event**) in both directions; every filter, value list (`/facets`), the search and **Export view** run on the server over the whole selection. A filter that leaves at most `ClientRowsMax` rows loads them in the page under a **Server selection** chip; removing the chip browses every row again. The day buttons of the bar show the rows of each day of the open list and, on a Remote list, scroll to the first row of that day (their tooltip says *Scroll to* the day there, *Read* the day *alone* elsewhere). The caption of a Remote tab names the rows of the selection (*Browsing the 250,633 rows of the selection on the server*) and, once the filters are counted, the filtered count too (*Browsing 107,188 of the 250,633 rows of the selection*); while counting or after **Stop** it keeps the first wording.

**Filters on the server.** The filter language is the one of the report page (numbers, times in the wall clock of the report zone, text, value lists, `m.`, `x.`, the free search), compiled on the server (`Engine.ServeFilterExpression.cs`). A filter on the status, direction or servers codes, an exact Message-ID (`=<id>`) or `m.User` seeks an index; any other filter is a scan of the list, read in chunks bounded by the sort key under a time budget: 500 ms for a filtered page (the page continues it from `scannedTo`), `-ScanBudgetMs` (100 to 120,000, default 2,000, never more than the request deadline) for a count or value lists. While a scan counts, the result line of the page shows the matches so far and the days searched, with a **Stop** button.

**Admission classes.** The portal runs at most `MaxConcurrency` requests at once (four workers). Each request belongs to one class:

| Class | Requests | At once (four workers) | Deadline |
|---|---|---|---|
| Aggregate | `/api/overview`, `/api/overview/counts`, `/api/overview/servers`, `/api/users`, `/api/operations`, `/api/authentication`, `/api/authentication/{id}`, `/api/queues`, `/api/smtp/statistics`, and the views: `/api/views/mail`, `/api/views/client`, `/api/views/usage`, `/api/views/health`, `/api/usage/trends`, `/api/decommission`, `/api/summary`, `/api/coverage`, `/api/health/hours`, `/api/health/counters`, `/api/health/databases`, `/api/queues/database` | `MaxConcurrency - 2`, at least 1 (2) | `-AggregateTimeoutSeconds` (1 to 120, default 60 s) |
| Exports | the download of an export ticket and `/api/export.csv`, counted among the aggregates too | 1 | an export ticket: no total deadline (below); `/api/export.csv`: `-RequestTimeoutSeconds` |
| Lists | `/count` and `/facets` of `/api/sessions`, `/api/requests` and `/api/messages`, and their pages with a filter (`q`, `w`, `f.`, `m.`, `x.`) | `MaxConcurrency - 1` (3) | `-RequestTimeoutSeconds` (1 to 120, default 15 s) |
| Light | every other request: `/api/meta`, `/api/report-meta`, the unfiltered pages, the details, the SMTP clients and their transactions, the export ticket request, `/api/shutdown` | not counted | `-RequestTimeoutSeconds`; `/api/report-meta`: `-AggregateTimeoutSeconds` |

Aggregates and lists together stay below `MaxConcurrency` (three of four), so one worker always answers the unfiltered pages, the details and the report description; a request beyond its class answers 429 `Busy`, and an answer of the result cache is not counted. The page sends a request turned away as busy again up to three times (after 1 to 10 s); a loading request or the counts of a filter keep waiting, up to the aggregate deadline, while the page shows *Waiting for the server: other requests are in progress...*; a request still refused shows *The server is busy with other requests: try again in a moment.* A request stopped by its deadline answers 504 `Deadline` with `retryable: true` and `Retry-After: 2`: the pages it read are cached by then, so the page retries once before showing the message (*The request exceeded its deadline of 15 s. The pages it read are now cached: retry once, then narrow the period or the server.*), and the console prints one line per 504: `Portal: 504 /api/overview/servers after 60,012 ms (deadline 60 s)`. A 503 marked `retryable` (database busy, collection not reconciled yet) is sent again up to three times.

**The routes of the page.**

| Route | Answers |
|---|---|
| `GET /`, `GET /report.js` | The page and its script (no token; every other route needs `X-Portal-Token`) |
| `GET /api/meta` | The database: schema, size, newest collected data (`coveredTo`), servers, time zone |
| `GET /api/report-meta` | The description of the selection: datasets, columns, routes, day packs, `clientRowsMax`, `scanBudgetMs` |
| `GET /api/overview/servers` | The server cards and the activity by day of the selection |
| `GET /api/views/mail`, `/client`, `/usage`, `/health` | The overview of a view for the selection: its tiles and blocks, the same object as `ext.views` of a static report. The page draws them from the same code. |
| `GET /api/usage/trends` | The weeks of Usage, Trends and of the trend of Modern against legacy authentication, for the days of the day bar. The page reads them only when a sub-view that draws them opens. |
| `GET /api/decommission` | The Servers to decommission view. The page reads it when it starts, in the background, so that the door says how many servers are ready. |
| `GET /api/health/hours`, `/counters`, `/databases` | Health: Hour by hour, Counters and Databases. |
| `GET /api/summary`, `/api/coverage` | The summary in words (*What this selection says*) and What the data covers. |
| `GET /api/queues`, `/api/queues/database`, `/api/smtp/statistics` | Queues over time, the size of `mail.que`, and Mail statistics. |
| `GET /api/users`, `/api/users/{id}` | The users of the period; one user with its clients, devices and client sessions |
| `GET /api/operations` | The operations of the period |
| `GET /api/authentication`, `/api/authentication/{id}` | One row per protocol and authentication type; one row with its users and devices |
| `GET /api/sessions`, `/api/requests`, `/api/messages` | Keyset pages of a list (`cursor`, `dir`, `size` up to 2,000, the order window, the filters); `/count` and `/facets` under each |
| `GET /api/sessions/{id}`, `/api/messages/{id}`, `/api/requests/{id}` | A session with its timeline, a message with its route, the request and source evidence of a step |
| `GET /api/smtp/clients`, `/api/smtp/clients/{id}/transactions`, `/api/smtp/transactions/{id}` | The SMTP clients of the selection, the transactions of one client, one transaction with its transcript |
| `POST /api/export/ticket`, `GET /api/export/<ticket>.csv` | The Export view of a Remote list (below) |
| `POST /api/shutdown` | **Stop portal** |

`/api/overview`, `/api/overview/counts`, `/api/export.csv` and the offset lists (`page`) remain for automation and measurement; the page does not call them.

**Export view of a list browsed on the server (export ticket).** A list loaded in the page (**Loaded**) is exported by the page itself. For a list browsed on the server (**Remote**), the page asks the portal for an export ticket and the browser downloads the file from the address of the ticket, so that its download list shows the progress and can cancel it, whatever the size:

| Route | Request | Answers |
|---|---|---|
| `POST /api/export/ticket` | `X-Portal-Token`, `Content-Type: application/json`, no query string, a body of at most 16 KiB: `{"view": "<list>", "query": "<the query of the list>"}`, where the list is `sessions`, `issues` or `messages`. The query takes `from` and `to` (both required), `server`, `user`, `status`, `dir` (`asc`: oldest first), `q`, `w`, `anyCase` and the `f.`, `m.` and `x.` filters of the view, validated as the list validates them; no paging and no order window | 200 `{"ticket": "<64 hexadecimal characters>", "expiresInSeconds": 60, "url": "/api/export/<ticket>.csv"}`. 400 `InvalidTicketRequest`, `InvalidView`, `InvalidPeriod`, `InvalidFilter` or `InvalidParameter`; 401 without the token; 413 for a larger body; 415 for another content type; 429 `Busy` *16 exports are waiting to be downloaded: export the view again in a minute.* |
| `GET /api/export/<ticket>.csv` | No token, no parameter, no body: the ticket is the only credential, valid for one download within 60 s of its issue, from this computer, for the exact address of the portal and from its own pages | 200 `text/csv; charset=utf-8`, chunked, `Content-Disposition: attachment; filename="<view>-<first day>-<last day>.csv"`. 404 *This export ticket is unknown, used or expired: export the view again from the page.* 405 for another method (`HEAD` included), 400 for a parameter or a body, 403 for another address, authority or origin, 429 `Busy` *The export waited for the other requests of the portal: export the view again in a moment.*: none of these four spends the ticket |

The ticket is a 256-bit random name, never a token of the API, taken away by the first download that is answered (the same address answers 404 afterwards); at most 16 tickets wait at once. The file has the columns and the cells of the Export view of the page (a byte order mark, `;` between the cells, CRLF after each line, times in the wall clock of `Report.TimeZone`, numbers and the formula guard as the page writes them) and every row of the selection with the filters of the list, day by day (the newest day first, or the oldest first with `dir=asc`), in keyset pages of 2,000 rows read on one read-only connection per day. The lines are those of the export of the same rows by the page; their order is that of the list on the server (by instant, then by id). The page that holds the rows sorts them by the time it shows and keeps the order it loaded them in for equal times, so the same lines come in another order inside the repeated hour of a daylight-saving change and, in a sort oldest first, among rows of the same millisecond (the page keeps the newest id first, the server the oldest); elsewhere the two files are equal byte for byte. The portal admits one export at a time (the download of a ticket or the CSV export `/api/export.csv`), counted among the aggregate requests: the download of a ticket waits up to `-RequestTimeoutSeconds` for its admission and a worker before its 429 (`/api/export.csv` is answered 429 `Busy` at once), while a download refused for its address, its method, its parameters or its ticket is answered at once, without a worker. A client that stops reading or leaves ends the stream, as **Stop portal** does; the file is then incomplete and the download list of the browser shows it failed. The console never prints the name of a ticket (`/api/export/<ticket>.csv`).

Every API request uses its own short read-only SQLite connection and snapshot (`query_only`, bounded cache and memory map). The portal does not take the maintenance guard or the collector lock, so it coexists with a collection; CPU, disk and WAL checkpoint contention remain possible. There is no snapshot frozen across pages, details and exports, and no timer that advances a window. The page does not refresh itself: after a later collection, reload it (F5) or click **Apply** to read the same period again, or **Next day** once a new day has data. A rollup or SMTP client structure that is not ready, a timeout and an unsupported schema are explicit errors, never a successful empty list.

### 15.5 Read each view at its real scope

| View | Interpretation and drill-down |
|---|---|
| The overviews of the five views | The overview of each view for the selection (`/api/views/...`; the server cards and the activity by day of Usage come from `/api/overview/servers`), with the figures of the static report (15.2). Health reads the counters only for a server that has them; Servers to decommission reads the key `Report.DecommissionServers` when the portal starts. |
| Client sessions, Failed and slow requests | The rows of the selection, **Loaded** or **Remote** (15.4). Opening a session reads its cross-server timeline (`/api/sessions/{id}`); a step reads its retained request and source evidence (`/api/requests/{id}`). |
| Messages | Consolidated message identities, **Loaded** or **Remote**; the route and the SMTP and tracking evidence load on demand (`/api/messages/{id}`). Message hashes accelerate lookups: the exact Message-ID text governs identity. |
| Users, Operations | The daily tables of the period, loaded whole. A user opens its clients and devices, its **Identifiers** (the security identifiers of its token requests, with their evidence; a user still logged as a SID carries the **unresolved SID** pill) and its client sessions (`/api/users/{id}`: the first 200, newest first). |
| Authentication | One row per protocol and authentication type of the selection, from the daily client table; a row opens its users and devices. The user filter matches account names for this view (the client table has no mailbox column), and the Authentication column of the users is empty for a user matched by its mailbox name only. |
| CSV | **Export view to CSV** writes the whole filtered list, not the visible rows; none from the overview or from the transactions of one client. The page writes a **Loaded** list itself; the Export view of a **Remote** list is written by the portal through an export ticket (15.4). An interrupted download is not a complete export. |

Shadow-event exclusions configured in the collector are preserved: extra tracking events are not dropped silently. The collected range comes from source-file metadata; it does not prove that every detail in that range survived the retention. An Edge collection has SMTP and tracking evidence without the IIS and client evidence of the Mailbox servers.

### 15.6 Automation and diagnosis

For local automation only: `-NoBrowser -ReadyFile <unused private path> -ReadyFileWithToken`. The readiness file belongs to the current Windows identity; success has `status` `ready`, a bind failure has `status` `blocked` and a diagnostic code but no token, and an existing file is never replaced. The file is one JSON object with `status`, `url`, `port`, `mode`, `readOnly`, `processId` and, with `-ReadyFileWithToken`, `token`; a bind failure adds `code`, `nativeErrorCode` and `message`. The field `mode` keeps the value `Serve` until 4.0, the old name of the mode (the mode is now `Portal`): a script that reads it compares without regard to letter case and accepts both values. The token travels as the `X-Portal-Token` header. **Stop portal** or Ctrl+C stops the listener, not the scheduled collection; closing the browser tab alone leaves it running.

For a view that fails, check in this order: the console message, `-Mode Status`, the selected database and schema, the retained coverage, the filters and the end bound. An access error needs the private link of this instance. An unsupported schema needs the new-copy procedure (user guide, chapter 11). A timeout or a row bound needs a narrower selection, never a higher limit. Results measured on a small synthetic database do not prove the latency of a database of tens of GB or of an operating system cache that is cold: record the size, the row counts, the exact filters, the query plans and the timings of the real database.
### 15.7 Who can read the portal

- **It listens on this computer only.** `127.0.0.1`, on port **8765** by default (`-Port` chooses another; `-Port 0` takes a free one). Nothing is exposed on the network, and the launcher changes no firewall rule.
- **The token is the only key.** Every request needs a random access token (256 bits, new at each start). **Anyone who has the token reads everything the portal reads**: the accounts, addresses, subjects and SMTP transcripts of every day in the database. The portal is read-only: it never changes the database or Exchange.
- **The portal runs elevated, the browser does not.** The database is restricted to the administrators (5.2), so the portal must be started from a console run as administrator. It must not hand that token to the browser: the portal asks the Explorer shell of your session to open the address, and the browser then runs at medium integrity as the logged-on user (5.6 lists the four kinds of session). Where that is not possible it opens no browser and says why: another account on the desktop, a session without a shell (Server Core, a scheduled task, a remote PowerShell session), or a desktop that is itself elevated (the built-in Administrator, UAC off: the browser is then elevated, with a note). `Security.PortalBrowser = 'AsIs'` keeps the 3.1 behaviour.
- **The token is on the command line of the browser at launch.** `Start-Portal.cmd` opens the browser on `http://127.0.0.1:<port>/#token=<token>`: the address, with the token, is the command line of the browser process that receives it, which any administrator of the computer (and any account allowed to list the command lines of processes) can read. Start the portal in your own session, on a computer whose administrators you trust, and not on a shared terminal server. The token is never written to the log.
- **`-NoBrowser`** keeps the token off the command line, but then nothing opens the page: the mode is for local automation with `-ReadyFile <private path> -ReadyFileWithToken` (15.6), and the file then holds the token: keep it private.
- **Browser isolation and idle stop.** The portal sends `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Resource-Policy: same-origin`, so that another site cannot reach the page or embed its answers. `-IdleMinutes <n>` (default `0`, no limit; up to 10,080) stops the portal after n minutes without a request, so that a forgotten portal does not stay open with its token valid.
- **Never share the address** (the link of a ticket, a chat or a screenshot), and stop the portal when you are done (**Stop portal**, or Ctrl+C): the token dies with it.

# Annexes

<!-- icon: lifebuoy -->
## Annex A — Troubleshooting

| Symptom | Cause and action |
|---|---|
| `folder not found or not readable` | Wrong path or no access. Run `-Mode Discover` again (logs moved, Exchange on another drive), then test `Test-Path '<folder shown>'` as the account of the task. That account must be local administrator of the server (chapter 4.1); with SYSTEM on an Exchange server, check that the computer account is in *Exchange Trusted Subsystem*. |
| Scheduled task result `0xC000015B` or `0x80070569` | The account of the task lacks the **Log on as a batch job** right on the collector (`secpol.msc` › User Rights Assignment, or the Group Policy that sets it). A task that runs as SYSTEM does not need it. `-Mode Status` says so (7.1). |
| Scheduled task result `0x80070002` | The file the task runs was not found: the folder of the tool was moved or renamed. Create the task again from the current folder (chapter 7). |
| Scheduled task result `0x8007052E` | The user name or the password saved in the task is wrong (the password was probably changed): open the task in Task Scheduler and enter it again. |
| Scheduled task result `1` or `2` | The last run failed (`1`) or finished with warnings (`2`, exit code of the tool, chapter 7): read the red or yellow lines in the log file of that day in `logs\`. |
| `Task "…" has not run for N hours` / *is disabled* / *does not exist on this computer* | The task is not running: enable it, read its history in Task Scheduler, or create it (chapter 7). A task that does not exist is a warning on the collector and information on another computer. None of these lines changes an exit code. |
| `The volume of the database (…) has … free, below Storage.MinFreeSpaceMB` | Free some space, move the data folder to a larger volume that Exchange and the system do not use, or lower `Storage.RetentionDays`. With `Storage.FreeSpaceAction = 'Stop'` the collection did not start (exit code 1, nothing changed). |
| `-Mode Discover`: *Exchange remote PowerShell could not be opened* | HTTP (80) to the server, Kerberos (use the server name, not its address), membership of *View-Only Organization Management* (log off and on, or wait for the Kerberos ticket, after adding the account). Try another server with `-ConnectTo`. |
| `-Mode Discover`: *SYSTEM has no Exchange role* | Run the mode interactively with an administrator account; the scheduled collection stays as SYSTEM. On an Edge Transport server SYSTEM is accepted. |
| Edge Transport server: IIS or client access folders *not found* | The role was not detected (Exchange on another drive and no paths file, or Edge read from another server whose `C$` is not reachable): run `-Mode Discover` on the Edge, or set `Role = 'Edge'` in its `Servers` block (4.2). |
| Edge Transport server: *SMTP in (Edge)* always *no file* | Protocol logging is off on its receive connector: `Set-ReceiveConnector '<Edge>\Default internal receive connector <Edge>' -ProtocolLoggingLevel Verbose` on the Edge. EdgeSync send connectors are set from a mailbox server (`Set-SendConnector`). |
| `IIS settings not readable (\\<server>\ADMIN$…)` | The account is not local administrator of the server, or the `ADMIN$` share is disabled. The default IIS folders are used meanwhile. |
| `IIS logs of '…' moved to …` | The IIS log folder of a site changed: the collection already reads the new folder. Run `-Mode Discover` to record it (exit code 2 until then). |
| MAPI back end stays at zero after logs were moved | Check `RequestDetailsLogger.MapiHttpMailboxLogFolder` in the `emsmdb` / `nspi` applications' `web.config`, then run `-Mode Discover` and `-Mode Collect`. `LogPath` and `LogFilePath` designate other MAPI formats, not the MAPI HTTP logs. |
| `Application logs of '…' moved to …` | The protocol logger moved independently of IIS W3C logging. The collection follows the new folder; run `-Mode Discover` to record it. |
| `log settings could not be read` | Check the indicated XML or external settings file and its permissions as the task's account. Known paths are retained, but coverage is not guaranteed until the warning is resolved. Encrypted settings or unknown path variables require a supported readable setting or an explicit log path in the tool configuration. |
| A source is **stale** | No new HttpProxy or IIS file for `StaleSourceHours`: the server was stopped, logging was turned off, or the logs were moved and the old folder is read. Check the folder on the server, then run `-Mode Discover`. |
| `The paths file was written on …` | The paths file comes from another collector: run `-Mode Discover` on this one. |
| A server is *No real usage* but users say they use it | Check the load balancer (are requests reaching it?) and the noise counters in `-Mode Status`: a too broad `SystemUserPatterns` or `ExcludedClientIps` rule can remove real users. |
| A server is *No real usage*, and you want to decommission it | The verdict is evidence, not an authorisation: SMTP, message tracking, MAPI and POP/IMAP sources have no stale check. Read the warning of chapter 9 first. |
| Every user comes from the same IP | The load balancer uses SNAT. Usage is right; for client addresses enable `X-Forwarded-For` on the load balancer (HttpProxy logs it in `ClientIpAddress`). |
| No IMAP / POP session | `Sources.PopImap` is `$false`, or protocol logging is off (`Get-ImapSettings | fl ProtocolLogEnabled`): enable it and restart the IMAP4 / POP3 services (front end and back end). |
| A session ends *Failed* although the client works | Look at the timeline: an `OPTIONS` / `LOGOUT` success says nothing about the session; a back-end error behind HTTP 200 counts as a failure. A long-polling request not listed in `LongRunningPatterns` can also appear as *Slow*. |
| Same user split between `domain\sam` and `sam` | IMAP, POP and some back-end logs give the account without domain: it is merged with `domain\sam` once this account has been seen in a front-end log. |
| No SMTP transaction | Protocol logging is off on the connectors (`Set-ReceiveConnector -ProtocolLoggingLevel Verbose`), or all sessions were probes (see *Connection without message* in `-Mode Status`). |
| SMTP clients shows a front-end server as client | Submissions proxied by a front end are shown with their real client only when the mailbox server logs `XPROXY` (Exchange 2016 and later): check that protocol logging is on for the *Client Proxy* receive connector of the mailbox servers. |
| Authenticated user *Not available* | No account is proven for the session: the connectors do not log `Verbose`, the session did not authenticate successfully, the account is ambiguous, or a front-end submission cannot be matched by SID to its mailbox-server line. Never taken from the sender, HELO or IP. Transactions collected before this version are not back-filled (*Legacy*). |
| Health says *No performance counter is collected on this server* | The source is off (`Sources.PerformanceCounters`), the collector set was not created on that server, or Windows has not made its first run yet: it begins at the next full hour of the server. Paste the blocks of `-Mode Status -CounterSetCommands` (6.2). The queues keep their estimates for that server, and the links to Health are not offered from its sessions, messages and queues. |
| Health, Databases shows no *time left* for a database | At least 7 daily readings are needed, the last must be at most 3 days old, the volume must grow, and its free space must have been read. Run `-Mode Discover` after you add a database, so that it is read (6.2, *Sizes*). |
| The view *Servers to decommission* is not in the report | `Report.DecommissionServers` is empty, or none of its names is a collected server (a warning at the start says so). The Portal reads the key when it starts. |
| The first command after an update takes minutes | The database is upgraded once to the schema of the version (11.2). The portal says the data is pending until it has finished; the next command finishes an interrupted upgrade. |
| Messages *In transit* | The next server of the route is not in the configuration, or its tracking logs are not readable yet. |
| `Another execution is already collecting` | A collection is running (lock `…sqlite.lock`): `-Mode Collect` or `-Collect` waited 30 s. Wait for it to finish; a report without `-Collect` never waits (it uses the data already collected). |
| `No collection in the database yet` | A report never starts the first collection on its own: run `-Mode Collect` once, then schedule it (chapter 7). |
| Every report says *more than 90 min (Report.MaxDataAgeMinutes)* | The scheduled collection is not running (with a collection every few hours, set `Report.MaxDataAgeMinutes` to the interval in minutes plus 30): last result of the task (`Get-ScheduledTaskInfo`), *Log on as a batch job*, lock left by a stopped execution. |
| `Unable to load the engine` / compilation error after an edit | In a source tree, fix the C# error shown: the sources are compiled in memory at each start, and a compiled copy in `bin\` is never loaded (such a folder can be deleted). A release package compiles nothing, so it has no such error. |
| `Package integrity [EngineLibraryMissing]`, `[EngineLibraryHash]`, `[EngineLibraryUnsigned]`, `[EngineLibraryImage]`, `[EngineLibraryStale]`, `[EngineRecordHash]` or `[EngineFileLocked]` at the start, event 2000 | The engine library `engine\ExchangeLogReport.Engine.dll` or its record is missing, changed, not signed, not the assembly its record describes, or held by another process. The tool compiles nothing instead. Restore the two files from the release ZIP of the same version (or extract it again), and look for an antivirus or a backup tool that quarantined or locked them; allow the folder in that product. Identifier and cause are in the message and in event 2000 (6.5). |
| `Package integrity: …` | A protected file is missing, changed or unknown, or a signature is not valid: see "Package integrity" in chapter 5. Extract the release ZIP again and unblock it; do not edit protected files. An unsigned build (CI artifact, `-Unsigned`, a source checkout) is refused by the launchers by design: start it with `powershell\pwsh.exe -File Invoke-ExchangeLogReport.ps1 … -DevelopmentMode` (5.1). |
| The report is slow to open | More than ~200,000 rows: lower `MaxHtmlRows` and use the CSV, or narrow the period / users. |
| Collection slow | The statistics line of the execution log says what limits it (chapter 12.3): processors, write thread or disk. Administrative shares are slower than local disks: run one collector per site, and schedule hourly so that each run reads one hour only. |

### Warnings of the security checks

These are warnings: the run goes on, and the first four never change the exit code. The log file of the day keeps every one of them.

| Warning | Cause and action |
|---|---|
| `Package folder: <account> can change <folder> …` or `… can delete or replace <folder>, a parent of the package folder` | The run is elevated and an account that is not an administrator can change the package. Restrict the write access to the administrators and SYSTEM (5.2). `Security.RequireProtectedFolder = $true` turns the warning into a refusal. |
| `Package integrity: The publisher root certificate is not trusted on this server …` | The server lacks the root certificate of the publisher. The package was accepted on the pinned certificate and the signed hashes (5.1). Install the root, or accept the warning. |
| `Package integrity: reparse point that is not accepted (tag 0x…)` | A file of the package, or a folder that holds it, is a link: a symbolic link, a junction or another type that redirects, or a type the check does not know (the tag is shown). Install the package in a normal folder. OneDrive, data deduplication and CompactOS are accepted (5.1). |
| `Package integrity: this cloud file (OneDrive) is not downloaded …` | The package is in a OneDrive folder, a file was not downloaded and this computer cannot reach OneDrive now. Reconnect the computer so that the file can be downloaded, then start the tool again, or install the tool outside OneDrive. |
| `Servers[n].Name '…' is an IP address` (or `contains a slash…`, `is not a host name…`) | The name is not a plain host name: the logs are read from `\\<name>\C$` and the tool connects to that name. Use the name of the server (6.1). |
| `Servers[n].Name '…' was not found by the last -Mode Discover` | The name differs from the servers that discovery found: its log folders are the default ones. Check the spelling, or run `-Mode Discover` again. |
| `Mail credential file: <file>: it inherits the permissions of its folder; it grants access to <account> …` | One warning per run, naming the file and everything that is wrong: the file inherits the permissions of its folder, or other accounts can read or change it (those that are not SYSTEM, the administrators, its writer, its owner or the account that runs the tool). A file written by an earlier version under `Program Files` has these entries, and one written before format 2 says *its password is protected the way the previous file format did*. It still works. Write it again once, with the account that runs the tool: `.\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential)`. |
| `The e-mail session negotiated TLS 1.0, older than TLS 1.2 …` | The message was sent, over an obsolete protocol. Enable TLS 1.2 on the SMTP server (or on Windows), then set `Mail.MinimumTls = 'Tls12'` so that an older session is refused (8.1). |
| `The server negotiated TLS 1.0, below Mail.MinimumTls (Tls12): nothing was sent.` | The server does not offer the protocol you require. Nothing was sent, no password either. Enable the protocol on the server, or lower `MinimumTls` knowingly. |
| `Mail.MinimumTls = '…' needs Mail.Encryption = 'StartTls' or 'Tls'.` | `MinimumTls` has no meaning without TLS: configuration refused. |
| `Windows event log: the events are not written (…)` | `Logging.EventLog` is on, and this account cannot register the source or write to the log. Warned once; the run goes on. Register the source as an administrator (6.5), or set `Logging.EventLog` to `$false`. |
| `Report folder … could not be removed` / `… holds a reparse point: it is not removed` | `Report.RetentionDays` found an old folder it may not or will not delete (a file in use, a junction inside). Warning only: the other folders are handled. |
| `The password was not saved: the file … could not be created with its access restricted …` | The credential file could not be created with its protected access control (a folder that refuses it, no right to write). Nothing was written. |
| `Mail: '<address>' is not in a domain of Mail.AllowedRecipientDomains …` | A recipient is outside the allow-list: the configuration is refused (8.1). Correct the address or the list. |
| `the certificate of the server is not trusted (…: UntrustedRoot …)` | The message is not sent. The names after the colon are the reasons Windows gives for the chain. Use the name of the certificate in `Mail.SmtpServer`, or pin its thumbprint (8.1). |
| `The execution policy of this computer would not let the discovery helper run …` | `-Mode Discover` started its helper with the Bypass policy, after checking the manifest and the owner signature (5.4). Run `Unblock-File` on the ZIP before you extract it, or add the owner certificate to the Trusted Publishers store. |
| `The execution policy of this computer is set by Group Policy (…)` / `-Mode Discover cannot start its helper: the execution policy of this computer is set by Group Policy …` | No Bypass can override a Group Policy (5.4). Run `-Mode Discover` where the policy accepts the package files, ask for the policy to be changed, or write the log folders in the `Servers` block (6.1). Exit code 1 when the helper is refused. |
| `The Exchange Management Shell was refused by the execution policy of this computer …` / `The execution policy of this computer is AllSigned, which is not supported for -Mode Discover …` | The Exchange Management Shell does not run under *AllSigned*: the package files are not the cause. Use a policy such as *RemoteSigned* for `-Mode Discover` (5.4). Exit code 1. |
| `The discovery helper is not the file listed by the signed manifest` (or `The signature of the discovery helper does not match its content`, `… is signed by a certificate other than the owner certificate`) | The helper was modified: it is not started. Extract the release again. |
| `<n> line(s) longer than 8 MB skipped on <server> (<source>)` | Exit code 2. A log line over 8 MB was not read (6.3). Look at the file that holds it: it is not an Exchange log line. |
| `<n> match(es) of the regular expressions of <setting> exceeded the time limit twice …` | Exit code 2. A pattern of the noise rules or of `Collection.LongRunningPatterns` needed more than 2 seconds for a line, twice. Those lines were counted as no match. After 10 such timeouts the pattern is dropped for the rest of the collection, and the warning says so (*The expression of <setting> was dropped …*). Simplify it (6.3). |

<!-- icon: file -->
## Annex B — Exchange log fields used

| Source | Fields |
|---|---|
| HttpProxy | DateTime, RequestId, ClientRequestId (`RT:` MAPI request type, `CI:` Outlook client instance), Protocol, UrlStem, UrlQuery (`Cmd`, `DeviceId`, `DeviceType` of ActiveSync; `User`, the account the device reported, kept as a hint for a SID), ProtocolAction, AuthenticationType (the authentication type of every request), IsAuthenticated (read for the anchor evidence of a SID), AuthenticatedUser, AnchorMailbox (`Sid~` of the anchor evidence), UserAgent, ClientIpAddress, HttpStatus, BackEndStatus, ErrorCode, Method, TargetServer, RoutingType, RequestBytes, ResponseBytes, TotalRequestTime, GenericErrors |
| IIS (W3C) | date, time, cs-method, cs-uri-stem, cs-uri-query (`cafeReqId`), cs-username, c-ip, cs(User-Agent), sc-status, sc-substatus, sc-win32-status, sc-bytes, cs-bytes, time-taken |
| MapiHttp (back end) | DateTime, RequestId, RequestType, HttpStatusCode, ResponseCode, StatusCode, ReturnCode, TotalRequestLatency, AuthenticatedUserEmail, UPN (the evidence of a SID), MailboxId, ClientIP, SourceCafeServer, MapiClientInfo, ClientSoftware, ClientSoftwareVersion, ClientMode, OperationSpecific, GenericErrors |
| Queue log (`TRANSPORTQUEUE*.LOG`) | Timestamp, EventId (`SUMMARY`, `QUEUE`, `START`), QueueIdentity, NextHopDomain, MessageCount, DeferredMessageCount, Data (`TotalMessageCount`, `PoisonMessageCount` of a `SUMMARY` row) |
| Performance log (`ExchangeDiagnosticsDailyPerformanceLog_*.blg`, opt-in) | Binary, read by `relog.exe` into a CSV: only the sixteen counters of 9.8 (`MSExchangeTransport Queues(_total)` and the four `MSExchangeTransport ResourceThrottling` instances), the time of each sample and its value; the machine name of the CSV is ignored |
| Connectivity log (`CONNECTLOG*.LOG`) | date-time, session, source, Destination (the next hop), direction (`+` start with `QueueLength=TQ=`, `-` end with `Messages:` `Bytes:` and the reason in parentheses; `Transport` rows for the service start), description |
| IIS back end (`W3SVC2`) | ActiveSync lines only: cs-uri-query (`Cmd`, `DeviceId`, `Log=` tokens `Error`, `As`, `Ver1`), cs-username (for a device seen under a SID, kept as a hint), cs(User-Agent), sc-status, time-taken |
| POP3 / IMAP4 | dateTime, sessionId, cIp, user, duration, rqsize, rpsize, command, parameters, context (`R=` result, `Proxy:` back-end server) |
| SMTP protocol | date-time, connector-id, session-id, local-endpoint, remote-endpoint, event (`+ - > < *`; every `+` is one connection of the per-hour counters, with or without mail), data (`XPROXY` of proxied submissions; `* data=<account> context=authenticated` for the authenticated user, AUTH payloads never decoded), context (the line `TLS protocol SP_PROT_... negotiation succeeded using bulk encryption algorithm ... MAC hash algorithm ... key exchange algorithm ...` gives the protocol version, the cipher with its strength in bits, the key exchange and the hash; the certificate lines are never read) |
| Message tracking (`connector-id`, `server-hostname`, `server-ip` and `recipient-status` also decide the proof "outside the organization" of *Sent to next hop*; event-id, source, sender-address, recipient-address and directionality teach the accepted domains) | date-time, client-ip, client-hostname, server-ip, server-hostname, source-context, connector-id, source, event-id, internal-message-id, message-id, network-message-id, recipient-address, recipient-status, total-bytes, recipient-count, related-recipient-address, reference, message-subject, sender-address, return-path, message-info, directionality, custom-data (agent events only: the rule identifier, action and mode of the transport rule entries, nothing else of the field), log-id |

**What is kept of these three fields**

| Stored value | Written when | Form |
|---|---|---|
| `smtp_connection_hour` | A session of an SMTP protocol log ends (`Collection.SmtpConnectionCounts`). Counted once, at the hour of its first line, by server, direction, role, connector, TLS version and outcome. History starts at the upgrade to schema 14 | Counters: 1 the session carried mail (a message was accepted or sent), 2 no mail (no transaction, or only refused, deferred or unfinished ones), 3 handed over to a mailbox server, 4 probe or system only |
| `smtp_transaction.tls_detail` | The session negotiated TLS and logged the cipher (`Collection.TlsDetail`). On every transaction of the session; empty for a session without negotiation line | `cipher=<name>;bits=<n>;kex=<name>;hash=<name>`, at most 120 characters, names as logged; a part that the line does not give is left out. A certificate is never kept |
| `message_event.custom_data` | An agent event (`source` AGENT) whose `custom-data` holds transport rule entries (`Collection.TrackingCustomData`) | `ruleId=<id>;action=<action>;mode=<mode>`, one group per rule separated by `\|`, at most 400 characters; a value that is not made of letters, digits, `_`, `.` and `-` is left out. The rejection text of a rule stays in `recipient_status` |

A connection without a message is still counted as noise by reason, as before: the counters add to it and do not replace it. A session still open at the end of the active file is read again at the next collection and counted then, once. A session that continues in the next file is counted in the file where it was opened. With the three keys set to `$false` a collection writes the same rows as 3.1 and the three values stay empty.

The columns are found by name in the `#Fields:` header of each file: a different column order or an Exchange update adding columns does not break the parsing.

<!-- icon: tag -->
## Annex C — Versioning

MAJOR.MINOR.PATCH: MAJOR for a database or configuration change that needs action, MINOR for a new feature, PATCH for a fix. Every change is listed in `CHANGELOG.md`. Version 3.0.0 (database schema 13, the portal, the launchers, the storage tool in the bundled PowerShell) follows 2.1.1 directly: a MAJOR change because the database schema upgrades once, the status words changed and the package layout gained the launchers and the built folders. Version 3.0.1 changed the documentation only. Version 3.1.0 adds security checks that warn and a few optional settings (`Security`, `Mail.CheckRevocation`, `Mail.AllowedRecipientDomains`, `Mail.MinimumTls`, `Logging.EventLog`, `Report.RetentionDays`), with no migration. Version 3.2.0 adds optional settings (the sources `QueueLog`, `ConnectivityLog`, `PerformanceLog` and `EwsBackEnd`, the `Collection` keys of the SMTP statistics and the message results, the queue retentions and the free-space check of `Storage`, the `Report` panels, `Report.MailStatistics`, the `Security` keys of 5.6, the `Health` block; see 6.2, 6.4, 5.6 and 10.1): a configuration file of 3.1.0 stays valid, a missing key takes its default, and the defaults leave the exit codes as they were. It also upgrades the database to schema 14 once, by itself, and version 3.1 cannot open the upgraded database (11.2); it renames `-Mode Serve` and `-Mode MailTest` to `-Mode Portal` and `-Mode MailCheck`, the former names being warned aliases until 4.0 (15); it replaces the message statuses by the results of 9.5, keeping the old word in the column *Status (3.1)* for one more version; and it sets the permissions of `data` and `logs` back after a notice (5.2). The change of the database makes it a MINOR version by the rule above only because the upgrade asks nothing of you: keep a copy of the database before the first run if you may go back. Version 3.3.0 adds optional settings (`Sources.QueueDatabaseSize`, `DatabaseSize`, `PerformanceCounters` and `PerformanceCounterDatabases`, `Report.DecommissionServers` and `DatabaseLowFreeSpacePercent`, and `Functions` and `Sources` in a `Servers` line; see 6.1, 6.2 and 6.4): a configuration file of 3.2.0 stays valid, a missing key takes its default, and the exit codes are as they were. It upgrades the database to schema 15 once, by itself, and version 3.2 cannot open the upgraded database (11.2). It ships the engine as a signed library (5.1), brings the five views of the report and the portal (9), the setup console (6.6) and the collection at another rhythm than every hour (7), and updates the bundled components (PowerShell 7.7 on .NET 11, SQLite 3.54.1). Version 3.3.2 corrects the import of what `-Mode Discover` records, the exit code of a report on one server and the text of the protocol cards, and updates PowerShell (7.7.1) and SQLite (3.55.0); the configuration and the database are unchanged.

<!-- icon: checklist -->
## Annex D — Deployment security checklist

Everything a deployment needs for security, in one place, with where each point is explained. Tick it before the first scheduled collection and after every change of server or account.

| Area | Check | Where |
|---|---|---|
| Download | The publisher thumbprint, the attestation and the SBOM of the ZIP were checked. | 5.3 |
| Folder | The package is under `%ProgramFiles%` (or another folder with the same permissions); only Administrators and SYSTEM can write it; every copy, the Edge copies included. | 5.2 |
| Folder | `data` and `logs` are for the Administrators and SYSTEM, and the collector account when it is neither; `reports` is written by the collector account only. The start shows no notice about them. `Security.RequireProtectedFolder` can be `$true` once the start shows no warning. | 5.2 |
| Folder | The accounts that must keep access to `data` or `logs` (a backup or monitoring account) are in `Security.DataFolderAccounts` before the end of the notice. | 5.2 |
| Accounts | The collector is SYSTEM, or a domain account that is local administrator of the Exchange servers only through a group; password in a vault, no interactive logon. *View-Only Organization Management* is for `-Mode Discover` only. | 4.1 |
| Tasks | Every scheduled task starts the `.cmd` launcher, not `pwsh.exe -File`. | 7 |
| Network | SMB signing is required between the collector and the Exchange servers (and SMB encryption where your policy asks). `-Mode Discover` uses the server name, never its address. | 4.3 |
| E-mail | `Encryption` is `StartTls` or `Tls`; Kerberos is not taken for encryption; `CertificateThumbprint` is understood to replace the certificate validation; `AllowedRecipientDomains` is set; `CheckRevocation` is decided. | 8.1 |
| Portal | Started from an elevated console of a named administrator account, in your own session, not on a shared terminal server; the browser it opens is not elevated; its address is never shared. | 5.6, 15.7 |
| Hardened server | The publisher certificate is allowed by the App Control or AppLocker policy and its root is trusted, the unsigned SQLite libraries are allowed by hash, and startup hooks are known to be off for the tool; the policy is tested before production (not tested by the tool). | 5.4 |
| Clocks | The clocks of the collector and of **every** Exchange server are synchronised (domain time or the same NTP source): sessions and messages are correlated by time, and a skew splits or misplaces them. | 11.1 |
| Encryption at rest | The volume that holds `data` and `reports` is encrypted (for example BitLocker), and so are the backups of that volume. | 10.1 |
| Where data lives | When your policy keeps data off the system disk, leave the package under `%ProgramFiles%` and set `Storage.DatabasePath`, `Report.OutputPath`, `Logging.Path` and `Report.ScratchFolder` to a folder of a protected data volume, with the permissions of 5.2. | 6.4, 5.2 |
| Retention | The retention settings fit your purpose; `Report.RetentionDays` is set, and the exports and the older reports are pruned on a schedule. | 6.4, 10.1 |
| Monitoring | `Logging.EventLog` is on if you want the events in your SIEM, and the source is registered in advance. The events 3004, 5000 and 5001 are written whatever it says: forward them. | 6.5, 5.6 |
| TLS | `Mail.MinimumTls` is `Tls12` or `Tls13` once the SMTP server allows it. | 8.1 |
| Decisions | *No real usage* and *Ready* are not taken as the authorisation to decommission a server. | 9, 9.12 |
| Counters | The performance collector set, if you create it, was pasted by an administrator of the server, runs as the local system account, and the people who watch the servers were told about its hidden task. It is removed with the two steps of 6.2 when you stop using it. | 6.2 |
| Setup console | It is started from a window run as administrator, on the package folder that only administrators can change; the file it saved is the one you read on the Review screen. | 6.6 |
| End of life | You know how to remove the tool and its data. | 5.5 |

**Outbound connections.** The tool itself needs **no Internet access**: it reads files over SMB, uses remote PowerShell over HTTP to one Exchange server for `-Mode Discover`, sends SMTP to your server when you enable the e-mail, and the portal stays on `127.0.0.1`. These are the connections of the platform that it runs on, which you may meet in a firewall log:

| From | To | Why | If blocked |
|---|---|---|---|
| Windows, when it checks a signature or a certificate | The CRL distribution points, the OCSP responders and the issuer certificates (AIA) named in the certificates | Revocation and chain of the owner signature, and of the SMTP server certificate when `CheckRevocation` is `$true` | The package check accepts the signature with the warning of 5.1; with `CheckRevocation`, the e-mail is not sent when the status cannot be read. |
| Windows | The automatic root certificate update of Microsoft | A missing public root certificate is downloaded on demand | A server without the publisher root gets the warning of 5.1. |
| The bundled PowerShell | A Microsoft address, once a day (update check); Microsoft (telemetry) | Both are on by default in PowerShell | The launchers switch both off (`POWERSHELL_TELEMETRY_OPTOUT`, `POWERSHELL_UPDATECHECK`); a task that does not use a launcher must have them set for the machine (7). |
