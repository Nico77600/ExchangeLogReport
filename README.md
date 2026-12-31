<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/readme-banner-dark.svg">
    <img alt="Exchange Log Report: reads the IIS, HTTP Proxy, MAPI, ActiveSync, POP/IMAP, SMTP and tracking logs of every Exchange Server SE on-premises server, removes the noise before storage and answers: is this server really used, what happened to this user or this message; Usage and Detailed reports, and a local read-only portal" src="package/docs/images/readme-banner-light.svg">
  </picture>
</p>

<p align="center">
  <a href="https://nico77600.github.io/ExchangeLogReport/"><b>Website and tutorials</b></a> &nbsp;&middot;&nbsp;
  <a href="#get-started"><b>Get started</b></a> &nbsp;&middot;&nbsp;
  <a href="#how-it-works"><b>How it works</b></a> &nbsp;&middot;&nbsp;
  <a href="#noise-removed-before-storage"><b>Noise removed</b></a> &nbsp;&middot;&nbsp;
  <a href="#sessions-and-messages"><b>Sessions and messages</b></a> &nbsp;&middot;&nbsp;
  <a href="#reports"><b>Reports</b></a> &nbsp;&middot;&nbsp;
  <a href="package/docs/ExchangeLogReport-UserGuide.md"><b>User guide</b></a> &nbsp;&middot;&nbsp;
  <a href="package/docs/ExchangeLogReport-Guide.md"><b>Developer guide</b></a>
</p>

<p align="center">
  <a href="https://github.com/Nico77600/ExchangeLogReport/releases/latest"><img alt="Download the latest release" src="https://img.shields.io/github/v/release/Nico77600/ExchangeLogReport?label=Download%20the%20latest%20release&amp;style=for-the-badge"></a>
</p>

**Author:** Nicolas Fabert  
**Version:** 3.3.2

> [!TIP]
> **Download the latest release.** Open the [latest release](https://github.com/Nico77600/ExchangeLogReport/releases/latest) and download **`ExchangeLogReport-3.3.2-win-x64.zip`** under *Assets* (its SHA-256 is in the release notes). That ZIP is the whole signed tool: its own PowerShell, the portal, SQLite and the guides. Nothing else is installed. Do not use the **Source code** archives or the green **Code** button: they hold the scripts only, without the PowerShell runtime or the SQLite tools. Check the download before you extract it: the publisher thumbprint (`0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6`), `gh attestation verify <zip> --repo Nico77600/ExchangeLogReport` and the SBOM (`ExchangeLogReport-<version>-win-x64.zip.spdx.json`, next to the ZIP) are described in the [developer guide, 5.3](package/docs/ExchangeLogReport-Guide.md#53-verify-the-download). To hear about new releases and security advisories, watch the repository on GitHub (Watch, then Custom, then Releases and Security alerts); see [SECURITY](SECURITY.md).

> [!IMPORTANT]
> Windows marks files downloaded from the Internet. After you extract the ZIP, check the publisher first (right-click a `.ps1`, for example `Invoke-ExchangeLogReport.ps1`, Properties, Digital Signatures: `Nicolas Fabert`), then unblock the extracted folder once:
>
> ```powershell
> Get-ChildItem "C:\Program Files\ExchangeLogReport" -Recurse -File -Force | Unblock-File
> ```
>
> Replace the example path with the folder where you extracted the ZIP.

## Why

Exchange writes gigabytes of logs per day and per server, and almost none of it is user activity: Managed Availability probes, health mailboxes, load balancer checks, anonymous authentication challenges, SMTP connections without any message. Yet two questions come back all the time, and they used to need Log Parser queries on raw files, server by server. This tool answers both, for several servers at once.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/readme-why-dark.png">
  <img alt="Usage: is this server really used, by whom, with which protocols, clients and devices, can it be decommissioned. Troubleshooting: what happened to this user, this client or this message, which requests failed, did the client recover, which servers did the message go through" src="package/docs/images/readme-why-light.png">
</picture>

## Get started

- Is this server still used, and by whom? → **Usage report** (A)
- Something failed for a user, a message or a server → **Detailed report** (B)
- Browse the collected history in your browser → **the portal** (C)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/readme-path-dark.png">
  <img alt="The guided path. Set up once with the setup console: 1 list the servers, 2 find the log folders with Discover, 3 choose what is collected, save, then run the first collection (it reads 14 days) and create the hourly task, 4 check with -Mode Status. Then branch A, recurring reporting: 5 schedule the reports, 6 open the HTML report, 7 option: receive them by e-mail. Branch B, troubleshooting on demand: 5 run a Detailed report on the user and the period, 6 open the client session, 7 follow the timeline to the raw log lines. Branch C, investigate in the browser: 5 start the portal with Start-Portal.cmd, 6 read one day, the newest first, then move with Previous day, Next day, 1, 3 or 7 days or Jump to day, 7 open a session, a message or an SMTP client" src="package/docs/images/readme-path-light.png">
</picture>

One path for everyone. Set the tool up once (**1 to 4**), then take one branch, or several:

- **A · Recurring reporting**: the **Usage report** made for you every month. For the messaging manager, the architects and operations: which servers can go, which old clients and applications remain, what keeps failing, without anyone running a command. The reports are HTML files, and can be sent by e-mail too.
- **B · Troubleshooting**: a **Detailed report** on a user, a message or an incident, answered in minutes. For the Exchange administrators and support.
- **C · Investigate in the browser**: the same history in **the portal** (`-Mode Portal`), read on demand without building a report first.

The commands use one example — servers `EXCH01` to `EXCH04`, the package extracted in `C:\Program Files\ExchangeLogReport` on EXCH01 and run as SYSTEM, `contoso.com`, `alice`. Copy them as they are and only change these names to yours; the [user guide](package/docs/ExchangeLogReport-UserGuide.md) explains each step, what you should see and what to do if not.

| You want to | Run, from the package folder | You get |
|---|---|---|
| Set up once | `Start-Setup.cmd` (the setup console), then its last page, Next steps: the scheduled tasks, the first collection (it reads 14 days), then `Run-Collector.cmd -Mode Status` | the configuration file written for you, the first 14 days of history, a status line per server |
| **A · Usage report** (which servers are really used) | `Run-Collector.cmd -Range Last30Days` (a report is the default mode, Usage the default type) | `reports\ExchangeLogs_Usage_<period>_<time>\ExchangeLogs.html` + CSV files |
| **B · Detailed report** (a user, a message, an incident) | `Run-Collector.cmd -ReportType Detailed -User alice@contoso.com -Start "2026-10-07 08:00" -End "2026-10-07 12:00"` | `ExchangeLogs.html`; above 200 MB of data, a small page **and** an `ExchangeLogs_data` folder next to it (keep them together, zip both to send them) |
| **C · The portal** (investigate in the browser) | `Start-Portal.cmd` | the portal opens in your browser on `http://127.0.0.1:<port>`, on the newest collected day; stop it with **Stop portal** or Ctrl+C |
| Measure or compact the database (rare) | `Database-Storage.cmd` (prints the three commands) | a JSON audit, or a **new** compacted or migrated copy; the original is never changed |

### Set up once · 1 to 4

```powershell
# On EXCH01, in Windows PowerShell (the blue icon) opened as administrator, in the folder
# of the package; the .cmd files start the PowerShell inside the package
cd "C:\Program Files\ExchangeLogReport"

# 1 to 3 · The setup console: your servers and what each one does, Discover to find their
# log folders, what is collected, how long, the schedule; then Save. Its last page, Next
# steps, has one button for each command (the tasks, the first collection) and shows it in full
.\Start-Setup.cmd

# 4 · Check, right after the first collection: every server and every source has data
.\Run-Collector.cmd -Mode Status
# After the next full hour, Task Scheduler (taskschd.msc): the task "Exchange Log Report - collect"
# shows Last run result 0x0
```

The console writes the configuration file, after keeping a copy of the previous one, and nothing else: every next step is an existing command, shown in full, that the window starts for you or that you can run yourself. Without a desktop (Windows Server Core, a remote session) it prints a text instead, and `Start-Setup.cmd -Check` reads the configuration as text. [User guide, chapter 3](package/docs/ExchangeLogReport-UserGuide.md#3-set-up-once).

<details>
<summary><b>Without the console</b> · the same four steps, by hand</summary>

```powershell
# 1 · List the servers: one @{ Name = 'EXCH01' } line per server, in Servers
notepad .\config\ExchangeLogReport.config.psd1

# 2 · Find the log folders, with your administrator account (not as SYSTEM)
.\Run-Collector.cmd -Mode Discover

# 3 · First collection, by hand in the same window: it reads the last 14 days of logs and
# shows its progress; wait for "Collection complete"
.\Run-Collector.cmd -Mode Collect

# 3 · Then every hour, as SYSTEM
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" `
    /SC HOURLY /TR "\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\" -Mode Collect"

# 4 · Check, right after the first collection
.\Run-Collector.cmd -Mode Status
```
</details>

Always start the tool through `Run-Collector.cmd`, by hand and in the scheduled tasks: it checks the package, then starts the PowerShell inside it with the right settings. Typed without argument, it shows the status.

### A · Recurring reporting · 5 to 7

**Usage report** — which servers are really used, by whom, with which clients.

```powershell
# 5 · Schedule the reports: every day at 07:00 the last 24 hours (Detailed),
#     the 1st of every month the last month (Usage); then a Usage report on the
#     last 30 days, now, so that you do not wait for the 1st
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - daily report" `
    /SC DAILY /ST 07:00 /TR "\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\" -Range Last24Hours -ReportType Detailed"
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - monthly report" `
    /SC MONTHLY /D 1 /ST 07:00 /TR "\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\" -Range PreviousMonth"
.\Run-Collector.cmd -Range Last30Days

# 6 · Open the newest report: an HTML file, it works offline and can be sent as is
Get-ChildItem .\reports -Recurse -Filter ExchangeLogs.html |
    Sort-Object LastWriteTime | Select-Object -Last 1 | Invoke-Item

# 7 · Option: by e-mail too. In the Mail section: SmtpServer = 'mail.contoso.com',
#     Port = 25, Encryption = 'StartTls', Authentication = 'Anonymous',
#     To = @('messaging-team@contoso.com'). Send a test message, then create
#     the two tasks of step 5 again with -SendMail at the end of /TR
notepad .\config\ExchangeLogReport.config.psd1
.\Run-Collector.cmd -Mode MailCheck
```

<details>
<summary><b>What you get every month</b> · the usage of every server: EXCH04 used by nobody, EXCH03 by 7 users and a scanner only — the people to contact before it goes</summary>
<br>
<a href="package/docs/images/readme-report-overview.png?raw=true"><img alt="Usage view of a report: the five doors, 3 of 4 servers really used, the tile Users on legacy authentication, EXCH03 used by 7 users only and EXCH04 without real usage, both marked to decommission (generated demonstration logs)" src="package/docs/images/readme-report-overview.png"></a>
</details>

<details>
<summary><b>With the e-mail option, every morning</b> · the main problems of the last 24 hours in the body, the report attached</summary>
<br>
<a href="package/docs/images/readme-mail-daily.png?raw=true"><img alt="E-mail of the daily Detailed report: figures with the Authentication line, one line per server, then the users with unresolved failures, the client sessions that failed, the users on Basic authentication and the SMTP clients with refused mail (generated demonstration logs)" src="package/docs/images/readme-mail-daily.png" width="720"></a>
</details>

### B · Troubleshooting · 5 to 7

**Detailed report** — a user, a message or an incident, with every client session, message and SMTP conversation of the period.

```powershell
# 5 · Alice says that Outlook and her phone kept failing this morning:
#     a Detailed report on her, on that period
.\Run-Collector.cmd -ReportType Detailed -User alice@contoso.com `
    -Start "2026-10-07 08:00" -End "2026-10-07 12:00"

# 6 · Open the HTML file shown at the end (reports\ExchangeLogs_Detailed_...\ExchangeLogs.html),
#     tab Client sessions, and click the session that failed
# 7 · Follow the timeline: each step shows what failed, front end and back end,
#     and the command that finds its raw log lines
```

<details>
<summary><b>What you see</b> · the timeline of the session, front end and back end; a step shows its fields and where its raw lines are</summary>
<br>
<a href="package/docs/images/readme-report-session.png?raw=true"><img alt="Client session of a blocked ActiveSync device: each FolderSync answered HTTP 200 but UserDisabledForSync in the back end, with the request fields and the commands that find the raw lines on the front-end and back-end servers" src="package/docs/images/readme-report-session.png"></a>
</details>

A message that did not arrive (`-User bob@contoso.com`, tab **Messages**) or an incident on some servers (`-Server EXCH01,EXCH02`, tab **Failed and slow requests**) follow the same three steps: [user guide, chapter 5](package/docs/ExchangeLogReport-UserGuide.md#5-b--troubleshooting). The report is one `ExchangeLogs.html`; above 200 MB of data it is a small page plus an `ExchangeLogs_data` folder next to it — keep the two together, and zip both to send them.

### C · Investigate in the browser · 5 to 7

**The portal** — the **Detailed report page**, opened in your browser on the collected history, for the days you choose, without building a report first.

- It runs on this computer only (`127.0.0.1`), with a private link for each start.
- It never collects, never sends mail and never changes the database.
- **6** · Pick the days in the **day bar** under the header: **1 day**, **3 days**, **7 days**, **Previous day**, **Next day**, **Jump to day** (or **From** / **To**, then **Apply**). Then a view, with the doors of the header (**Mail flow**, **Client access**, **Usage**, **Health**), and one of its tabs: **Client sessions**, **Messages**, **SMTP clients**, **Authentication**, **Mail statistics**... A pill tells where the rows are: **Loaded** (in the page) or **Remote** (more than 50,000 rows, read on the server). Filters and search cover the whole period either way.
- **7** · Click a row: its timeline, its route or its transcript. **Export view to CSV** writes the filtered list.

```powershell
# 5 · Start the portal on the collected history; it opens in your browser, on the newest day
.\Start-Portal.cmd

# Stop it with Stop portal, top right (or Ctrl+C in its window)
```

**What you see** · the page of the Detailed report on 7 days: the five doors in the header, the day bar with the rows of each day, the summary in words (folded), and the overview of the open view with its tabs and their **Loaded** / **Remote** pills

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/portal-overview-dark.png">
  <img alt="The portal on 7 days: the five doors in the header (Mail flow, Client access, Usage, Health, Servers to decommission), the day bar with one button per day, the summary folded, and the overview of Mail flow (generated demonstration logs)" src="package/docs/images/portal-overview.png">
</picture>

<details>
<summary><b>A week of client sessions</b> · 250,633 rows, <b>Remote</b>: read on the server as you scroll; filters, search and export cover the whole week</summary>
<br>
<a href="package/docs/images/portal-sessions-remote.png?raw=true"><img alt="The Client sessions tab on 7 days: 250,633 rows, the pill Remote, and the caption Browsing the 250,633 rows of the selection on the server - sorted by Start, newest first (generated demonstration logs)" src="package/docs/images/portal-sessions-remote.png"></a>
</details>

<details>
<summary><b>A message, opened on demand</b> · its route: received, expanded to the members of a distribution list, delivered</summary>
<br>
<a href="package/docs/images/portal-message-route.png?raw=true"><img alt="One message opened in the portal: its recipients and its route, RECEIVE, EXPAND of a distribution list and DELIVER, with the agent step folded; Close, circled, returns to the list (generated demonstration logs)" src="package/docs/images/portal-message-route.png"></a>
</details>

**If it does not start or shows an error:**

- *The package could not be verified*: a file of the package was changed, blocked or replaced. Extract the release ZIP again, unblock it and start the launcher again.
- A database written by an older version is refused, never upgraded by the portal: run one collection with this version first ([upgrade from 2.1.1](CHANGELOG.md#upgrade-from-211-step-by-step)).
- Every other message, and what to do: [user guide, chapter 6](package/docs/ExchangeLogReport-UserGuide.md#6-c--investigate-in-the-browser).

**Use case · Check OAuth adoption (ActiveSync, EWS...)**

Which phones and applications still send a password (Basic) or use Windows authentication instead of OAuth? Three clicks, in the Usage report or in the portal:

1. Read the tile **Users on legacy authentication** of the **Usage** view: how many of the real users still use Kerberos, NTLM or Negotiate, or Basic, with the three counts in its note.
2. Click it: **Modern against legacy authentication** shows the users on each, the legacy users cut into three, and one bar for each protocol (**Basic** in orange).
3. Click the line **Basic**, then a row of the list **Authentication**, for example **Eas** / **Basic**: the users and the devices behind it, with their last activity — the people to contact.

<details>
<summary><b>What you see</b> · the Authentication list, then the row Eas / Basic opened</summary>
<br>
<a href="package/docs/images/portal-authentication.png?raw=true"><img alt="The Authentication list: one row per protocol and authentication type with its users, clients, devices, requests and the column Modern or legacy; OAuth possible Yes, No or empty (generated demonstration logs)" src="package/docs/images/portal-authentication.png"></a>
<br><br>
<a href="package/docs/images/portal-authentication-row.png?raw=true"><img alt="The row Eas - Basic opened: 176 users and their iPhones that still send a password, with device ID, servers, requests and last activity; Close, circled, returns to the list (generated demonstration logs)" src="package/docs/images/portal-authentication-row.png"></a>
</details>

More, including the *Unknown* rows and Outlook Anywhere: [user guide, chapter 4, step 6](package/docs/ExchangeLogReport-UserGuide.md#6--open-the-report).

Reports read the database: they take seconds to minutes, never wait for the collection, and read the new log lines first only when the last collection is older than 90 minutes. The database keeps 60 days of usage and 14 days of detail (client sessions, failed and slow requests, SMTP transcripts).

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/readme-how-dark.png">
  <img alt="The Exchange servers' logs are read as new lines by the collector, which removes the noise and correlates sessions and messages, then stores the real activity only in SQLite (60 days of usage, 14 days of detail); the reports are CSV and HTML files. Two reports: Usage and Detailed, for all users or for one or more users" src="package/docs/images/readme-how-light.png">
</picture>

- **Nothing to install on Exchange.** One collector — an Exchange server running the tool as SYSTEM, or an administration server — reads the log folders of every server over the administrative shares, every hour, and only the **new lines** of each file.
- **Fast, even on months of logs.** Every server and every source is read at the same time, and a single thread writes the database in large transactions. On the same lab collector and the same 14 days of logs of two servers (14.6 GB), 2.0.0 collects in **6 minutes** where 1.6 took **4 h 56 min**, and a 30-day usage report takes 2 min 30 s instead of 15 minutes. The hourly collection reads one hour of logs: a few seconds per server.
- **The real log folders, checked at every run.** `-Mode Discover` asks Exchange where each server really writes its logs — Exchange on another drive, SMTP logs moved per role, message tracking, POP/IMAP — and reads the IIS sites from `applicationHost.config`, including a second OWA/ECP site. It also reads the MAPI HTTP (`emsmdb` / `nspi`) and HttpProxy log folders moved in the applications' `web.config`; forced log paths still win. Every collection then follows a moved IIS log folder and warns when an expected folder is missing or a source has stopped writing.
- **One entry point, one configuration file.** `Invoke-ExchangeLogReport.ps1` (started by `Run-Collector.cmd`) finds the log folders (`-Mode Discover`), collects (`-Mode Collect`), builds a report from the database (`-Range`, `-Date`, `-Month`, `-Start` / `-End`, `-ReportType`, `-User`, `-Server`), sends it by e-mail (`-SendMail`, `-Mode MailCheck`), shows what the database holds (`-Mode Status`) or serves it in the browser (`-Mode Portal`, started by `Start-Portal.cmd`). No parameter is ignored silently: a period that contradicts another is an error, and a parameter that the mode does not use is shown with the reason.
- **A local portal beside the reports.** The portal reads the same database, read-only, on `127.0.0.1` only, with a private link for each start. It loads only the page or the detail you ask for — client sessions, message routes, SMTP client groups and conversations — so a long period opens at once. Message hashes only accelerate lookups: the exact Message-ID text is always compared.
- **The portal reads only the days you choose.** It opens on the newest day; a list of more than 50,000 rows stays on the server and is read as you scroll, so a large database answers in seconds.
- **Edge Transport servers too.** Run on the Edge itself, the tool reads its transport logs, queue database size and optional performance counters, and builds an **Edge Transport report** with two perimeter views (**Mail flow** with perimeter statistics, messages, SMTP clients and SMTP destinations; **Health** with transport and machine counters), plus **Servers to decommission** when listed.
- **Mail and queues over time.** Besides the client access, the tool keeps the mail statistics (volumes, delays, TLS, domains) and the history of the transport queues, read from the queue and connectivity logs, so that a backlog of last month is still visible. The performance logs of Exchange are an opt-in source, off by default.
- **Five views, one page.** The report and the portal open on one of five views: **Mail flow**, **Client access**, **Usage**, **Health** and, when you list servers to remove, **Servers to decommission**. A tile of the header opens each of them; a click on a tile or a link opens a list with its filter shown, and Back returns. A summary in words says what needs attention, and the end of each dialog (**Around this...**) links to the other views for the same session, user, message or SMTP client.
- **Capacity and health.** The tool reads the size of `mail.que` and of each mailbox database and the free space of their volumes (the file is never opened), and shows the growth and an estimate of the time left before a volume is full. Optionally, the performance counters of each server give the **Health** view hour by hour and the back pressure that the server measured: a Windows data collector set that an administrator pastes once on each server, from a text that the tool prints ([user guide, chapter 13](package/docs/ExchangeLogReport-UserGuide.md#13-server-health-performance-counters-optional)).
- **A setup console.** `Start-Setup.cmd` is a window that writes the configuration file for you (the servers, what each one does, what is collected, how long, the schedule, the e-mail) and then lists the commands that make the collection run. It does nothing else.
- **A signed engine library.** The engine ships as one assembly signed by the author, built the same way anywhere and checked before it is loaded: nothing is compiled when the tool starts, and a changed or quarantined file stops the tool with a clear message.
- **Read-only** for Exchange: the tool only reads log files and settings (`Get-*` cmdlets, IIS configuration) and never changes a setting. The reports stay on the local disk, unless the `Mail` section sends them by e-mail: anonymous, Basic or Kerberos (GSSAPI) authentication, STARTTLS or TLS.

## Noise removed before storage

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/readme-noise-dark.png">
  <img alt="Removed before storage and counted by reason: system mailboxes, monitoring probes, load balancer checks, authentication challenges. Measured on a lab of 4 servers over 60 days: 5.5 million lines read, 4,891 kept, 99.9 % noise removed, 18 MB database" src="package/docs/images/readme-noise-light.png">
</picture>

> [!TIP]
> **A first failure is not a problem.** The anonymous `401` of the first Autodiscover or Outlook request is a normal authentication step, never counted as a failure. A real failure followed by a success of the same user is **Recovered**; only what stayed broken is **Unresolved**.

The 1–3 GB of logs per day and server of a production environment never reach the database as such: it grows with the number of real users and messages, not with the log volume.

## Sessions and messages

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="package/docs/images/readme-sessions-dark.png">
  <img alt="Client session: front-end requests (HttpProxy, IIS, POP/IMAP proxy) joined with the back-end logs (MAPI, ActiveSync, POP/IMAP) into one timeline, each step with its fields and its raw log location. Message: the SMTP conversation and the tracking events of every server joined on the Message-ID into one row per message" src="package/docs/images/readme-sessions-light.png">
</picture>

- **One row per client session** — Outlook (MAPI), ActiveSync device, OWA, EWS, IMAP/POP client — with the result hidden behind HTTP 200 in the back end (MAPI status, `DeviceNotProvisioned`, `UserDisabledForSync`), the wrong passwords seen by IIS, slow requests, latencies, user agents and devices. Each step of the timeline shows the log files and a ready-to-copy command that finds the raw lines.
- **One row per message**, received or sent, with its final result and one plain sentence, and its full route behind a click, plus the mail refused during the SMTP conversation. The result says only what the logs prove: *Delivered*, *Sent to next hop* (with "outside the organization" when it is proved), *Not delivered* and why, *Pending*. The message opens as one block per server, one sentence per step, and the route as logged stays one click away. Each account shows its **devices**, so that a phone, a laptop and a browser are read apart. **SMTP clients** lists the applications, devices and servers that still send mail through the servers, with their authenticated user when Exchange logged one. The user comes only from a successful login that the server logged, at the time the message was accepted: a later login cannot replace an earlier transaction's user, and contradictory log lines withdraw it. Otherwise it shows *Not available*.

## Reports

Five views — **Mail flow**, **Client access**, **Usage**, **Health** and **Servers to decommission** (only when you list servers to remove) — each with its tabs: **Client sessions**, **Failed and slow requests**, **Users and devices**, **Operations**, **Authentication**, **Mail statistics**, **Messages**, **SMTP clients**, **Queues over time**, **Trends**, **Hour by hour**, **Databases**... with search, filters, sortable columns and export, up to every row of every table. A **scope bar** (the period, the server, the user) applies to every view. **Mail statistics**, **Queues over time** and the panels of Usage and Health show the volumes, delays, TLS and domains of the mail, the queues of each server over days and months, the trends week by week, and the size and growth of the databases. On an Edge Transport server, the report has two views, **Mail flow** and **Health**, built for the perimeter. Every report also writes complete CSV files. The page explains itself to a reader who does not know Exchange: a summary of what it says, in words, a four-step reading order, a glossary and the days the data covers. Click a screenshot to open it at full size.

**Overview** · which servers are really used, by whom, with which protocols

<a href="package/docs/images/readme-report-overview.png?raw=true"><img alt="Overview of the Usage view of the HTML report: the five doors, the servers really used, the users on legacy authentication, and one card per server with its verdict and protocols" src="package/docs/images/readme-report-overview.png"></a>

**Client session** · the timeline across the front-end and back-end logs; a step shows the fields kept and where its raw lines are

<a href="package/docs/images/readme-report-session.png?raw=true"><img alt="Client session of a blocked ActiveSync device: each FolderSync answered HTTP 200 but UserDisabledForSync in the back end, with the request fields and the commands that find the raw lines on the front-end and back-end servers" src="package/docs/images/readme-report-session.png"></a>

**Authentication** · which protocols and users are on modern authentication (OAuth), and who still uses legacy authentication (Kerberos, NTLM or Negotiate, Basic): one row per protocol and authentication type, its users and devices one click away, and the tile **Users on legacy authentication** on the Usage overview

<details>
<summary><b>Message</b> · recipients, route across the servers and SMTP transcripts</summary>
<br>
<a href="package/docs/images/readme-report-message.png?raw=true"><img alt="One message: status, servers, events, recipients and the route, every tracking event and SMTP session in order" src="package/docs/images/readme-report-message.png"></a>
</details>

<details>
<summary><b>SMTP client</b> · the applications and devices that send mail, each transaction with its SMTP transcript</summary>
<br>
<a href="package/docs/images/readme-report-smtp-client.png?raw=true"><img alt="One SMTP client: volume, refusals, TLS, authentication, last error and its transactions with the server response" src="package/docs/images/readme-report-smtp-client.png"></a>
</details>

<details>
<summary><b>Console</b> · title card, numbered steps, summary card with the report folder</summary>
<br>
<a href="package/docs/images/readme-console-report.png?raw=true"><img alt="Console of a detailed report" src="package/docs/images/readme-console-report.png"></a>
</details>

**The portal** is the same page as the Detailed report, on the days you choose in its day bar: the same five views, a row opens its timeline, its route or its transcript, and **Export view to CSV** writes the filtered list. A tab of more than 50,000 rows is **Remote**: read on the server as you scroll, with filters and search over the whole period.

<a href="package/docs/images/portal-server-selection.png?raw=true"><img alt="The Client sessions tab of the portal filtered on the Basic authentication type over 7 days: the chip Server selection: Authentication in Basic, the pill Loaded and 4,633 of 4,633 rows (generated demonstration logs)" src="package/docs/images/portal-server-selection.png"></a>

**Message result** (Messages tab, Messages CSV, portal filter), per recipient and for the message (the worst recipient decides):

| Result | Meaning |
|---|---|
| Delivered | The recipient received the message in a collected mailbox server. |
| Sent to next hop | The last thing the logs show is that the message was handed to a server whose logs are not collected (another Exchange server, an Edge, Exchange Online, a relay, the internet). The sentence names the host and the connector, and says "outside the organization" when the logs prove that the message left it. What happens next is not in your logs. This is not a failure. |
| Sent to Edge | The next server is an Edge Transport server of your organization (recorded by `-Mode Discover`). Its logs are not in this report: the report made on the Edge shows what happened next. |
| No later event | Passed to a collected server with no event there, or received with nothing after it. |
| Pending | Still in a queue, waiting for a moderator, or just received, at the end of the logs. |
| Not delivered | Failed: the sentence says why (rejected by a transport rule, by the destination server or a moderator, recipient not found, mailbox full, not allowed, expired, deleted by a rule or agent, poison message) and quotes the text of the rule or the server. |
| Not sent, by design | Exchange chose not to deliver it: out-of-office replies and automatic forwards that must not leave the organization, suppressed recipients, a distribution list with no member. |
| Refused (SMTP) | The server refused the mail, asked the sender to try again later, or the sender left before the data. |

A distribution list replaced by its members is shown as *(Expanded)* and not counted. The Messages CSV keeps the word of the earlier versions in a column *Status (3.1)* for one more version; what 3.1 called *Sent to external* is now the sentence "outside the organization" of *Sent to next hop*.

## Requirements

| Item | Requirement |
|---|---|
| Exchange | Exchange Server SE, on-premises |
| Portable package | Windows x64, nothing to install: PowerShell 7, the portal, SQLite and the storage tool are inside the ZIP. The collector scripts alone (the `package` folder of the repository) run on any PowerShell 7.4 or later, without the portal and the storage tool |
| `-Mode Discover` | Runs the Exchange cmdlets in Windows PowerShell 5.1 (built into Windows Server), since they are not supported in PowerShell 7 |
| Account | Local administrator of every Exchange server, to read the log folders over the administrative shares. On an Exchange server: SYSTEM (member of *Exchange Trusted Subsystem*), nothing to configure. On an administration server: a domain account, with *Log on as a batch job* on that server ([developer guide, 4.1](package/docs/ExchangeLogReport-Guide.md#41-where-to-run-it-and-with-which-account)) |
| Exchange role | *View-Only Organization Management*, for `-Mode Discover` only — the collection reads files and needs no Exchange role |
| Network | SMB (445) from the collector to every server, with SMB signing required; from an administration server, also HTTP (80) to one Exchange server for `-Mode Discover` (remote PowerShell over HTTP with Kerberos, which encrypts its content; [developer guide, 4.3](package/docs/ExchangeLogReport-Guide.md#43-network-protection)) |
| Logging | SMTP protocol logging `Verbose` on the connectors to analyse; POP/IMAP protocol logs optional. HTTP Proxy, IIS, MAPI and message tracking logs are on by default |
| Browser | A current desktop Edge, Chrome or Firefox, for the HTML reports (they carry a Content-Security-Policy) and the portal |
| Installation folder | Under `%ProgramFiles%` (for example `C:\Program Files\ExchangeLogReport`), writable by the administrators and SYSTEM only; `data`, `reports` and `logs` writable by the collector account only ([developer guide, 5.2](package/docs/ExchangeLogReport-Guide.md#52-lock-down-the-installation-folder)) |
| Edge Transport | Its own copy of the tool on the Edge itself, as SYSTEM or a local administrator |
| E-mail (optional) | SMTP (25, 587 or 465) from the collector to a receive connector that accepts it: anonymous, Basic or Kerberos |
| SQLite | Bundled in `lib\sqlite` — nothing to install |

## Quick start

1. Download `ExchangeLogReport-3.3.2-win-x64.zip` from the [latest release](https://github.com/Nico77600/ExchangeLogReport/releases/latest), check it ([developer guide, 5.3](package/docs/ExchangeLogReport-Guide.md#53-verify-the-download)) and extract it to a local folder that only the administrators can change, preferably under `%ProgramFiles%` (`C:\Program Files\ExchangeLogReport`, the folder of every example of the guides), check the publisher and unblock the folder (see *Important* above), then lock the folder down ([developer guide, 5.2](package/docs/ExchangeLogReport-Guide.md#52-lock-down-the-installation-folder)).
2. Open Windows PowerShell as administrator in that folder and follow *Set up once · 1 to 4* in [Get started](#get-started): start the setup console (`Start-Setup.cmd`), list the servers and what they do, save, then use its Next steps page to create the tasks and run the first collection, and check with `-Mode Status`.
3. Take branch A, B or C of [Get started](#get-started).

## Package layout

The ZIP has one top folder, `ExchangeLogReport-3.3.2-win-x64`:

```text
Run-Collector.cmd  Start-Portal.cmd  Start-Setup.cmd  Database-Storage.cmd   launchers: verify the package, then start the bundled PowerShell
Invoke-ExchangeLogReport.ps1  Database-Storage.ps1  Start-Setup.ps1  ExchangeLogReport.psm1  ExchangeLogReport.psd1   signed scripts (ten in all, with those of src\)
engine\ExchangeLogReport.Engine.dll        the engine, built from the C# sources, signed by the author
PackageIntegrity.psd1                      owner-signed list of every protected file and its SHA-256
config\ExchangeLogReport.config.psd1       the only file you edit (plus the generated paths and mail credential)
src\   lib\sqlite\   templates\   docs\    C# sources of the engine, SQLite, report template, HTML guides
powershell\   sqlite-tools\                PowerShell 7 runtime, SQLite command-line tool
data\  reports\  logs\                     created at run time
```

To move from an earlier version, see the [upgrade steps](CHANGELOG.md#upgrade-from-211-step-by-step).

## Documentation

The `package` folder of this repository holds the scripts and sources of the tool, with both guides; the ZIP of each [release](https://github.com/Nico77600/ExchangeLogReport/releases) is the complete package, with the HTML guides, the portal and the PowerShell runtime. `tools\Build-Standalone.ps1` builds that ZIP from the repository.

| Document | Content |
|---|---|
| **[User guide](package/docs/ExchangeLogReport-UserGuide.md)** | **The guided path**, step by step: set up once with the setup console (**1 to 4**), then **A · Recurring reporting** (scheduled HTML reports, e-mail as an option), **B · Troubleshooting** (a user, a message, an incident) or **C · Investigate in the browser** (the portal). Each step gives the command to copy, what you should see and what to do if not; then the five views of the report and the Portal, the optional performance counters, how to keep it running, how to change the examples and the rare database maintenance. |
| **[Developer guide](package/docs/ExchangeLogReport-Guide.md)** | Everything else: the principles, where to run the tool and with which account, installation, configuration (servers and log folders found by `-Mode Discover`, sources, noise rules, slow-request threshold, retention), the scheduled collection and reports, the e-mail settings, how to read each view of the report, the setup console, the correlation rules, the data model, the portal, volumes and performance, troubleshooting, how to modify and validate the tool. |
| [CHANGELOG](CHANGELOG.md) | What changed, the upgrade steps from 2.1.1 and the validation of each version. |
| [SECURITY](SECURITY.md) · [PROVENANCE](PROVENANCE.md) | How to report a vulnerability · how the revision was reviewed and how the package is signed and attested. |

Both guides also exist as a single HTML file with a light and a dark theme (`package/docs/ExchangeLogReport-UserGuide.html`, `package/docs/ExchangeLogReport-Guide.html`): download them and open them locally, or use the copies in the release ZIP.

## Tests

```powershell
Invoke-Pester -Path .\tests\ExchangeLogReport.Tests.ps1   # Pester 6.1.0, logs generated in the exact Exchange formats, no Exchange server needed
```

The suites in `tests\` (collector, Serve, storage maintenance, package integrity, workflows) run one at a time; `.github\scripts\Invoke-CITests.ps1` runs them all under the freshly built package's own PowerShell, as the CI does. `tests\support\New-ExlSyntheticLogs.ps1` writes logs with the volumes of a production server (or a decommissioning case), and `tools\Measure-ExlCollection.ps1` measures a collection on them: the performance figures above come from these tools, on a PC and on the lab ([developer guide, chapter 12](package/docs/ExchangeLogReport-Guide.md#12-volumes-and-performance)).

The tool was also validated on a lab of four Exchange Server SE servers (two sites, one DAG) and an Edge Transport server with generated traffic: Outlook, iPhone and Android ActiveSync, OWA, EWS, Outlook for Mac, IMAP, POP, SMTP submission and relay, wrong passwords, blocked devices, internet mail through the Edge; and with a collector on an administration server, log folders moved to another drive and a second OWA/ECP web site (developer guide, chapter 14).

## Data handling

**The package is checked before it runs.** Every launcher checks the files of the package against a list signed by the author, and the engine library against its own signature; a changed, missing or unknown file stops the tool before anything runs, and the tool compiles nothing in its place. The engine library is rebuilt from the tagged sources when a release is published, and the build is checked against the signed list. Your configuration is not checked: it is yours to edit. How the check works: [developer guide, 5.1](package/docs/ExchangeLogReport-Guide.md#51-package-integrity).

**The tool only reads Exchange.** It writes its database, reports and logs on the local disk of the collector. The one thing you can create on a server, the optional performance collector set, is created by you from a text that the tool prints; the tool never creates it. The portal runs on this computer only (`127.0.0.1`, port 8765 by default): anyone who has its private link reads everything the portal shows, and the link is on the command line of the browser at launch, so never share it and start the portal in your own session ([developer guide, 15.7](package/docs/ExchangeLogReport-Guide.md#157-who-can-read-the-portal)). The portal is started from an elevated console, and the browser it opens is not elevated.

**The database is for administrators.** The `data` and `logs` folders belong to the administrators and SYSTEM (and the collector account when it is neither): the tool announces any other access, then sets the permissions back after a notice of seven days. Each run that writes adds one signed seal to the database, so that an older file put back or a changed row is noticed; this is detection, not prevention. What it protects and what no tool can promise: [developer guide, 5.2 and 5.6](package/docs/ExchangeLogReport-Guide.md#56-protecting-the-database).

**The package folder is checked for who can change it.** When the tool runs elevated and an account that is not an administrator can write the package folder, a code folder or a parent folder, it warns and names the account and the folder; `Security.RequireProtectedFolder = $true` refuses to run instead. On a server that does not trust the publisher root certificate, the package is still accepted on the pinned publisher certificate and the signed file hashes, with one warning; a modified, unsigned or differently signed file is never accepted.

Report e-mail is disabled in the delivered configuration. `-SendMail` or `Mail.Enabled` enables it; `-SendMail:$false` suppresses it for one report. `-Mode MailCheck` sends a test message independently of `Mail.Enabled`.

**What the reports contain.** Noise removal is not anonymisation. The database and reports can contain account names, e-mail and IP addresses, device identifiers, message subjects and SMTP transcripts.

**Who protects them.** You do: restrict access to the database and report folders, and review the recipients before enabling e-mail. The database and the logs delete old data by themselves, but a report is deleted only when you set `Report.RetentionDays` (default `0`: never), and an export in the download folder of the browser, a copy made by `Database-Storage.cmd` or an e-mail: protect and delete those yourself ([developer guide, 10.1](package/docs/ExchangeLogReport-Guide.md#101-personal-data-and-its-removal), with a command that prunes the reports by age).

**What the e-mail protects.** `StartTls` and `Tls` encrypt the message, and `Mail.MinimumTls` sets the lowest TLS version accepted (a session below TLS 1.2 gives a warning). Kerberos with `Encryption = 'None'` proves the account but does not encrypt; the revocation of the server certificate is not checked unless `Mail.CheckRevocation` is `$true`; a pinned thumbprint replaces the chain and name validation. `Mail.AllowedRecipientDomains` limits the recipients to the domains you list, and every send logs its To, Cc and Bcc ([developer guide, 8.1](package/docs/ExchangeLogReport-Guide.md#81-sending-the-report-by-e-mail)).

**For the operator.** The organisation that runs the tool is the controller of the data it stores: the database is a processing with its own purpose and retention (60 and 14 days by default), and a report about one named person is a use to agree with your data protection officer, and with staff representatives where the law requires it, before you produce it. This is information, not legal advice ([developer guide, 10.1](package/docs/ExchangeLogReport-Guide.md#101-personal-data-and-its-removal)). Removing the tool and its data: [developer guide, 5.5](package/docs/ExchangeLogReport-Guide.md#55-remove-the-tool).

**Deployment checklist.** The security requirements of a deployment, gathered on one page (accounts, folder permissions, SMB signing, e-mail, clocks, volume encryption, retention, and the outbound connections of the platform; the tool itself needs no Internet access): [Annex D of the developer guide](package/docs/ExchangeLogReport-Guide.md#annex-d--deployment-security-checklist).

**A verdict is not a decommissioning decision.** *No real usage*, *Ready* and the absence of warnings do not by themselves authorise the decommissioning of a server: SMTP, message tracking, MAPI and POP/IMAP sources have no stale check ([developer guide, chapter 9](package/docs/ExchangeLogReport-Guide.md#9-reading-the-report)).

Passwords and other sign-in data of SMTP conversations are removed before the database stores them. Transcripts stored by an earlier version are masked in reports and CSV exports; the existing database content is not rewritten.

## License

[MIT](LICENSE). The bundled SQLite components keep their own licenses: see [THIRD-PARTY-NOTICES.md](package/THIRD-PARTY-NOTICES.md).

## Disclaimer

This Script is a Personal project.
It's provided "AS-IS". It's not an official Microsoft product so no support can be expected from Microsoft.

As any scripts you must read carefully the documentation and test it first in a Test environment before any run in Production.
