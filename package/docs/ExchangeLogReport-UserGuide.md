---
title: Exchange Log Report
subtitle: User guide
version: 3.3.2
author: Nicolas Fabert
updated: 2026-12-31
---

# Exchange Log Report — User guide

> Follow the path, one step after the other. Each step says **what to do**, gives the command to copy, says **what you should see**, and **what to do if not**. The line under each step says where it runs, with which account, and how long it takes. How the tool works, every setting and the internals are in the [developer guide](ExchangeLogReport-Guide.md).

**Words used in this guide**

| Word | What it means |
|---|---|
| Collection | Reading the new lines of the Exchange logs, the sizes of `mail.que` and of the databases, and the counters if you use them, and saving what matters in the database. A scheduled task does it, every hour unless you chose another rhythm (step 3). |
| Database | One file, `data\ExchangeLogReport.sqlite`, next to the tool. It keeps 60 days of usage and 14 days of detail. The reports and the portal read it. |
| Usage report | An HTML page: which servers are really used, by whom, with which clients and devices. |
| Detailed report | An HTML page for troubleshooting: every client session, failed request and message of a period. |
| Portal (`-Mode Portal`) | The Detailed report page in your browser, on this computer only, for the days you choose, without building a report first. |
| View | One of the five parts of a report and of the Portal: **Mail flow**, **Client access**, **Usage**, **Health**, and **Servers to decommission** (only when you list servers to remove). A view has sub-views, shown as tabs: a list, or a panel of charts. |
| Door | A tile in the header, one for each view. Click it to open the view; the open view is the filled tile. |
| Scope bar | The bar under the header: the period, the server and the user. It applies to every view. In the Portal, the period is chosen with the day bar. |
| Day bar | In the Portal, the row of buttons of the scope bar that chooses the days: **1 day**, **3 days**, **7 days**, **Previous day**, **Next day**, **Jump to day**. |
| Chip | A small label with a cross that shows a filter set by a link (a server, a user, a result). Click the cross to remove it. |
| Loaded / Remote | The pill next to a tab of the portal. **Loaded**: every row is in the page. **Remote**: more than 50,000 rows, read from the server as you scroll; filters and search still cover the whole period. |
| Scheduled task | A Windows task that starts the tool by itself: every hour for the collection (or the rhythm you chose), every day or month for the reports. |
| SYSTEM | The built-in Windows account the scheduled tasks run as. On an Exchange server, it can already read the logs of every Exchange server. |
| Collector | The computer where the tool runs and reads the logs of every server (EXCH01 in the example). |
| Source | One kind of log of one server: HttpProxy, IIS, MAPI, ActiveSync, SMTP receive or send, message tracking. |
| Front end / back end | The server that receives the request of the client, and the server that holds the mailbox. A request goes through both. |
| Authentication type | How a client proved who it is: a password with every request (Basic), Windows authentication (Negotiate), or a token (OAuth, the modern way). |
| SID | A security identifier such as `S-1-5-21-...`: how Exchange names an account on its OAuth requests. The tool pairs it with the account from the logs. |
| Setup console | `Start-Setup.cmd`: a window to get started and to change the configuration file. It does nothing else (chapter 3). |
| Performance counters | Numbers that Windows and Exchange keep about themselves (processor, disks, latency of the databases). Optional: they feed the Health view (chapter 13). |
| Collector set | The part of Windows (Performance Monitor) that writes the counters to a file. You create it once on each server by pasting a text that the tool prints (chapter 13). |
| Launcher (`.cmd`) | `Run-Collector.cmd`, `Start-Portal.cmd`, `Start-Setup.cmd` and `Database-Storage.cmd`: the files you run. Each one checks the package, then starts the tool. |

> [!IMPORTANT]
> Windows marks files downloaded from the Internet. After you extract the ZIP (chapter 2), check the publisher first (right-click a `.ps1`, for example `Invoke-ExchangeLogReport.ps1`, Properties, Digital Signatures: `Nicolas Fabert`), then unblock the extracted folder once:
>
> ```powershell
> Get-ChildItem "C:\Program Files\ExchangeLogReport" -Recurse -File -Force | Unblock-File
> ```
>
> Replace the example path with the folder where you extracted the ZIP of the [latest release](https://github.com/Nico77600/ExchangeLogReport/releases/latest).

> [!WARNING]
> Noise removal is not anonymisation. Reports can contain account names, e-mail and IP addresses, device identifiers, message subjects and SMTP transcripts. Restrict access to the database and report folders. Database retention does not delete exported reports or copies sent by e-mail: protect and delete those separately ([developer guide, 10.1](ExchangeLogReport-Guide.md#101-personal-data-and-its-removal)).

> [!NOTE]
> Nothing is sent by e-mail unless you do step 7.

<!-- icon: flow -->
## 1. Start here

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
C | 6 | Read one day | the newest day first; **Previous day** / **Next day**, 1, 3 or 7 days, **Jump to day**; the five views
C | 7 | Open a session, a message or an SMTP client | its timeline, its route or its transcript, and the links to the other views
```

1. Do steps **1 to 4** once, with the setup console (or with the commands at the end of chapter 3). After that, the tool collects the logs by itself, every hour.
2. Then choose:
   - **A · Recurring reporting** — reports made for you every day and every month: which servers are really used, by whom, and what keeps failing. For the messaging manager, the architects and operations. You can also receive them by e-mail.
   - **B · Troubleshooting** — something went wrong for a user, a message or a server: you run one report and follow what happened. For the Exchange administrators and support.
   - **C · Investigate in the browser** — the same history, read on demand in the portal, without building a report first. For the Exchange administrators and support.
   - **Server health (optional)** — the Health view, hour by hour, from the performance counters of your servers: [chapter 13](#13-server-health-performance-counters-optional).
   - Or several of them.

**The commands use one example.** Copy them as they are, and only change the names in this table to yours:

| What | In the example | Change to |
|---|---|---|
| The Exchange servers | `EXCH01`, `EXCH02`, `EXCH03`, `EXCH04` | your servers |
| The server where the tool runs | `EXCH01` | one of your Exchange servers (or an administration server: chapter 2) |
| The folder of the tool | `C:\Program Files\ExchangeLogReport` | where you extracted the ZIP |
| The domain, the users | `contoso.com`, `alice@contoso.com`, `bob@contoso.com` | your domain, your users |
| The day of a problem | `2026-10-07` | the day of your problem |

<!-- icon: checklist -->
## 2. Before you start

```steps
Download the package | Download `ExchangeLogReport-<version>-win-x64.zip` from the [latest release](https://github.com/Nico77600/ExchangeLogReport/releases/latest) (not the *Source code* archive). It carries its own PowerShell 7: nothing to install.
Check it | Before you extract the ZIP, check the publisher, the attestation and the SBOM of the release ([developer guide, 5.3](ExchangeLogReport-Guide.md#53-verify-the-download)).
Extract it | Extract the ZIP into `C:\Program Files\ExchangeLogReport` on EXCH01 (a folder under `%ProgramFiles%` is the one to prefer; another folder works the same, once protected), then unblock that folder with the command of the box above. The folder holds `Start-Setup.cmd`, `Run-Collector.cmd`, `Start-Portal.cmd` and `Database-Storage.cmd`.
Protect the folder | Only the administrators and SYSTEM may change the files of the tool; the account that collects writes `data`, `reports` and `logs` only, with an `icacls` example in the [developer guide, 5.2](ExchangeLogReport-Guide.md#52-lock-down-the-installation-folder). An elevated start warns when another account can change the package.
Check your account | You can sign in to EXCH01 as an administrator, and your account is in the Exchange role group *View-Only Organization Management* (for step 2 only; ask the Exchange administrator, or run `Get-RoleGroupMember 'View-Only Organization Management'` in the Exchange Management Shell).
```

That is all for a tool that runs on an Exchange server: there, it runs as **SYSTEM**, which can already read the logs of every Exchange server.

### The details

| Item | Requirement |
|---|---|
| Exchange | Exchange Server SE, on-premises. Mailbox servers and Edge Transport servers. |
| PowerShell | **PowerShell 7 is inside the package** (`powershell\`). **Windows PowerShell 5.1** (built into Windows Server) for step 2 only. |
| Account | **Local administrator of every Exchange server** (the logs are read through `\\<server>\C$`). On an Exchange server: **SYSTEM**, nothing to configure. On an administration server: a **domain account** (not a local account), with *Log on as a batch job* on that server. |
| Exchange role | *View-Only Organization Management*, for step 2 only. The collection and the reports need no Exchange role. |
| Network | SMB (445) from the collector to every Exchange server, with SMB signing required. From an administration server, also HTTP (80) to one Exchange server for step 2 (remote PowerShell with Kerberos). What protects each link: [developer guide, 4.3](ExchangeLogReport-Guide.md#43-network-protection). |
| Logging | SMTP: `ProtocolLoggingLevel Verbose` on the connectors to analyse (also what shows the authenticated user of SMTP clients). POP/IMAP: protocol log on (optional). HttpProxy, IIS, MAPI and message tracking are on by default. |
| Setup console | A Windows with a desktop, started from a window run as administrator. Without a desktop (Windows Server Core, a remote session) it prints a text instead, and you edit the configuration file by hand (chapter 3). |
| Edge Transport | Its own copy of the tool **on the Edge itself** (chapter 8). |
| E-mail (option of step 7) | SMTP (25, 587 or 465) from the collector to a receive connector that accepts it. |

> [!WARNING]
> The account that collects is local administrator of the Exchange servers: treat it like an Exchange administrator account. The tool itself only reads: it never changes a setting, and sends nothing unless you turn on the e-mail of step 7.

On an administration server instead of an Exchange server: the commands to create the account, its group and its scheduled task are in the [developer guide, 4.1](ExchangeLogReport-Guide.md#41-where-to-run-it-and-with-which-account) and [chapter 7](ExchangeLogReport-Guide.md#7-scheduled-collection).

<!-- icon: settings -->
## 3. Set up once

The **setup console** is the way to get started. It is a window that asks a few questions, writes the configuration file for you, and then lists the commands that make the collection run by itself. It is for getting started and for the configuration file, and for nothing else: it makes no report and does not browse the data (`Run-Collector.cmd` and `Start-Portal.cmd` do that).

> [!NOTE]
> **What the console writes, and what it does not.** It writes the configuration file, after keeping a copy of the previous one, and nothing else. Every next step is an existing command, shown in full on the last screen: the window starts it when you click, or you copy it and run it yourself. You can close the window at any point. If you prefer the command line, or the computer has no desktop, the same four steps are written with their commands at the end of this chapter ([Without the console](#without-the-console-the-command-line-path)).

### Open the console

*On EXCH01 · your administrator account · 1 minute*

**Do:** open **Windows PowerShell** as administrator (the blue icon in the Start menu; right-click, *Run as administrator*), go to the folder of the tool and start the console. Keep this window open for all the steps.

```powershell
cd "C:\Program Files\ExchangeLogReport"
.\Start-Setup.cmd
```

**You should see:** a window, headed **Setup**, with the first question, **What do you want to do?** Choose **Set up for the first time**: a guided path of eight short screens. **Change the configuration** is for later: it reads the file as it is today, and you change only what you need (the comments of the file and the settings this console does not edit stay as they are).

**If not:**

- *The package could not be verified. Read the message above.*: a file of the package was changed, blocked or replaced. Extract the release ZIP again and unblock it (box at the top of this guide).
- **The window opens but its footer says it is read-only.** The console was not started as administrator. You can look, check and fill in the screens, but nothing can be saved or started. Close it and start it again from a window run as administrator, or use the **Restart as administrator** button.
- **No window opens, and a text says why.** The computer has no desktop (Windows Server Core), or you are in a remote session. Run `.\Start-Setup.cmd -Check` to read the configuration as text (a verdict, then the next steps; exit code `0` valid, `2` valid with warnings, `1` not valid or not readable), edit the file by hand ([Without the console](#without-the-console-the-command-line-path)), or use the console on a computer with a desktop and copy the file back.
- *Another setup console is open on this package folder*: the window opens read-only. Close the other one.

The screens come in this order. Continue goes forward, Back always goes back, and a screen you have not visited yet waits. **Nothing is written to the configuration before the last screen**, and the footer always says what is true now.

| Screen | What you decide |
|---|---|
| **Check** | Nothing. *Is this computer ready?* Quick checks that only read: the package, the bundled PowerShell, administrator rights, who can change the package folder, the configuration file, the room for the database, the scheduled tasks, the age of Discover. |
| **Servers** | Which Exchange servers (step 1), and Discover to find their log folders (step 2). |
| **What they do** | For each server: *Mail flow and client access* (the default), *Mail flow only* or *Client access only*, and whether it is to be removed. |
| **Collection** | Which logs and counters are read. Each switch says what the reports lose without it. |
| **Storage** | How long the history is kept, where the database and the reports go, what to do when the disk is low, the time zone. |
| **Schedule** | Which scheduled tasks exist, and how many days of logs the first collection reads. |
| **E-mail** | Whether the reports are sent by e-mail (optional: you can skip it). |
| **Review** | Save. It lists every change, and the module checks it the way it checks the file at every run. |
| **Next steps** | After Save: the commands that make the collection run, one button each. |

### 1 · List the servers

*On EXCH01 · your administrator account · 2 minutes*

**Do:** on **Check**, read the checks and click Continue. On **Servers**, write the name of each Exchange server (the host name, not the address) and click **Add**. The two example servers of the delivered file are replaced by what you add. The button **Check access to the folders** shows in the column **Access** whether the log folders of each server are readable (it reads folder names only, one server at a time).

Then, on **What they do**, look at each server. Leave **Mail flow and client access** for a server that does both, which is the usual case. Change it only for a server that does one job:

- **Mail flow only**: a server that only relays or delivers mail. Its web logs are not read.
- **Client access only**: a server that only serves Outlook, phones and browsers. Its mail logs are not read.
- **This server will be removed or migrated**: adds the *Servers to decommission* view to the reports ([chapter 12](#12-read-a-report-in-five-minutes)). A server marked this way is always read for both jobs, whatever you chose, because *ready to remove* is a statement about both.

If you are not sure, keep both: nothing is lost. The screen says in words what is read and what is not, and what each report then shows. The tool never reads a server for a job you did not give it. If the logs of the job you left out show activity, `-Mode Status` tells you once a day and changes nothing else. A 3.2 package does not know this choice: a configuration saved with it cannot go back to 3.2 (the console writes it only for a server that differs from the default).

**You should see:** your servers in a list, each with what it does.

![The Servers screen of the setup console: the list of servers with their kind and the result of the access check, the field to add a server, and the Discover button (demonstration mode: every name is made up)](images/setup-servers.png)

![The What they do screen: for each server, Mail flow and client access (the default), Mail flow only or Client access only, and the choice that the server will be removed or migrated](images/setup-what-they-do.png)

### 2 · Find the log folders

*On EXCH01 · your own administrator account, not SYSTEM · a few minutes*

**Do:** on **Servers**, in the card *Not sure of the list?*, click **Find the servers with Discover...**. It opens a window of its own and runs `-Mode Discover` with your own administrator account (the one with the Exchange role *View-Only Organization Management*; SYSTEM has none). On a computer that is not an Exchange server, the dialog also asks for one Exchange server to connect to. Discover reads Exchange settings and changes nothing on Exchange.

**You should see:** in that window one line per server, then a green **Log paths discovered**. Come back to the console and use the button of the Servers screen to add the servers Discover found. Discover cannot tell what each server is used for: you say it on the next screen.

**If not:** read the yellow lines of that window.

- *Exchange remote PowerShell could not be opened*: run it on an Exchange server, or give one server to connect to.
- *Folder not readable*: your account is not administrator of that server.

### 3 · Choose what is collected, save, and start the collection

*On EXCH01 · your administrator account · 5 minutes, then about 6 minutes for the first collection of two servers*

**Do:** go through the next screens. The defaults are right for most installations; read the words on the screen before you change one.

- **Collection.** Everything useful is on. Switch off only what you do not need: *If off* says what the reports lose. A source that does not apply to a server is skipped on it without a warning. The card *Your reports will show* says for each view whether it will be *Complete*, *Partly* or *Empty*. The group *Health and capacity* holds *Performance counters (collector set)*, off until you create the collector set ([chapter 13](#13-server-health-performance-counters-optional)), and *Database size and free space*. **Different for one server** sets a choice for one server only.

![The Collection screen: the logs and sources in three groups, what the reports lose when one is off, and on the right the card Your reports will show](images/setup-collection.png)
- **Storage.** Choose *Short*, *Standard* or *Long* (how many days of usage and detail are kept), or *Custom*. The size of the database is not guessed here: after a few days `-Mode Status` shows what it really weighs. Choose a volume with room that Exchange and the system do not use.
- **Schedule.** Three tasks do the work by themselves: the collection **every hour** (the only one that is required: without it there is no data), the daily report at 07:00 and the monthly report on the 1st at 07:00. Every hour is the recommended rhythm; the console shows the rhythm of an existing task but does not change it ([Another rhythm](#another-rhythm), below). This screen also says how many days of logs the first collection reads (14 by default).
- **E-mail.** Optional. Turn it on only if the reports must be sent; the password is kept encrypted for this computer and never appears in the configuration. You can skip the screen and turn the e-mail on later ([chapter 4, step 7](#4-a--recurring-reporting)).
- **Review.** Read the table of changes. The module has checked it: it says *Accepted*, or names the screen to go back to. Tick **I have read what will be written**, then Save. A copy of the previous file is kept in `config\backup` (the last ten are kept), the new file is put in place in one step, and it is read again and checked before the window says it is saved. If someone else changed the file while the window was open, nothing is written: the window shows what differs and keeps your choices.

![The Review screen: the setup in plain words, the table of what changes in the file, the verdict of the module and where the file is written](images/setup-review.png)

**You should see:** the page **Next steps**, with the commands in the order to run them, the next one highlighted. Each has a button that starts it and the exact command line under it, which you can copy.

| Next step | Command | What it does |
|---|---|---|
| Create the scheduled tasks | `.\Run-Collector.cmd -Mode Status -CreateTasks` | Creates the tasks that do not exist yet, as SYSTEM. A task that exists is left as it is. |
| Print the commands of the performance collector set | `.\Run-Collector.cmd -Mode Status -CounterSetCommands` | Only when you switched the counters on: prints what to paste on each server ([chapter 13](#13-server-health-performance-counters-optional)). |
| Run the first collection | `.\Run-Collector.cmd -Mode Collect` | Reads the last 14 days of logs, with your own account, in a window of its own. It is the only long run: do not close that window. |
| Check | `.\Run-Collector.cmd -Mode Status` | Shows what the database holds, per server and source (step 4). |
| Send a test message | `.\Run-Collector.cmd -Mode MailCheck` | Only when the e-mail is on. |

![The Next steps page after Save: the commands in order, each with its button and its exact command line](images/setup-next-steps.png)

**If not:** a step says *Turned off: not running as administrator*: restart the console as administrator. A button that cannot start a command shows why; copy the command and run it yourself in your administrator window, in the folder of the tool.

#### Another rhythm

Every hour is the recommended rhythm. If you prefer a collection every 2, 3, 4, 6, 8 or 12 hours, or once a day (at 06:00), do not use the button *Create the tasks*: in the same administrator window, let the tool create the task with the rhythm you want. It creates the tasks of the list *Health.Tasks.Names* that do not exist yet (the collection, the daily report, the monthly report), each as SYSTEM:

```powershell
.\Run-Collector.cmd -Mode Status -CreateTasks -CollectionIntervalHours 2
```

It is still one collection task: only its repetition changes. The task starts at the same hours every day. What changes for you:

- The reports and the Portal show data up to that many hours old, and a failure in the last hours is seen at the next run.
- Each run reads that many times more lines: it lasts longer, and may use more memory. The total work is the same.
- A report made between two collections reads the new lines itself first when the data is older than `Report.MaxDataAgeMinutes` (90 minutes by default). It is slower but complete. To avoid it, set that value to the interval in minutes plus 30 (150 for 2 hours).
- A collection that stops is reported as missed 3 hours after its planned time (`Health.Tasks.MissedRunHours`): with one run a day, a stop is noticed the next day.
- To change the rhythm of a task that exists, delete it (`schtasks /Delete /F /TN "Exchange Log Report - collect"`) and run the command again. The tool never changes an existing task: it shows both commands.

### 4 · Check

*On EXCH01 · your administrator account · 1 minute right after step 3, then one look after the next full hour*

**Do:** right after the first collection, click **Check** on the Next steps page, or run:

```powershell
.\Run-Collector.cmd -Mode Status
```

**You should see:** one line per server and per kind of log, with its dates of data and the noise removed, in two groups: *Mail flow* (SMTP, message tracking, queues, the size of `mail.que`) and *Client access* (the web and mailbox logs). Below them, a line *Outside the organization: the tool can tell* with the e-mail domains the tool learnt as yours (*not yet* until your servers have delivered some mail, *not shown* when the list of your domains is full).

**If not:**

- *No database yet* / *Ready for the first collection*, or *No collection in the database yet*: the first collection did not run, or was stopped before its end. Run `.\Run-Collector.cmd -Mode Collect` again: it resumes where it stopped.
- A server without data: its logs are not readable (chapter 10).

**Do:** after the next full hour (or at its next run, if you chose another rhythm), open Task Scheduler (`taskschd.msc`), task *Exchange Log Report - collect*, and read its *Last run result*.

**You should see:** `0x0`: the collection task ran as SYSTEM and succeeded. Another value: chapter 8.

**Done.** The tool is ready. Go to **A** (chapter 4), **B** (chapter 5), **C** (chapter 6), or several.

### Without the console (the command line path)

The console writes nothing that you cannot write yourself. This is the same set-up by hand, on EXCH01, in the same administrator window. Always use the launchers (`.\Run-Collector.cmd`, `.\Start-Portal.cmd`, `.\Database-Storage.cmd`), never the `.ps1` files directly. If a message names `Invoke-ExchangeLogReport.ps1`, type `.\Run-Collector.cmd` with the same parameters.

**1 · List the servers.** Open the configuration, search `Servers = @(`, replace the example lines by your servers, one `@{ Name = '…' }` line each (delete `EXCH02` if you do not have it), save and close Notepad:

```powershell
notepad .\config\ExchangeLogReport.config.psd1
```

```powershell
Servers = @(
    @{ Name = 'EXCH01' }
    @{ Name = 'EXCH02' }
    @{ Name = 'EXCH03' }
    @{ Name = 'EXCH04' }
)
```

A server that does only one job gets one more word, and the tool then reads only what that server does. Leave it out for a server that does both:

```powershell
@{ Name = 'EXCH03'; Functions = @('Transport') }       # mail flow only
@{ Name = 'EXCH04'; Functions = @('ClientAccess') }    # clients only
```

**2 · Find the log folders**, with your own administrator account:

```powershell
.\Run-Collector.cmd -Mode Discover
```

**3 · First collection, then every hour.** The first collection reads the last 14 days of logs. It is the only long run (about 6 minutes for two servers on the lab, more with many servers; a large one needs several GB of memory), and its window shows the progress: do not close it.

```powershell
.\Run-Collector.cmd -Mode Collect
```

Then create the hourly task (the folder must be unblocked first, as in the box at the top: a task cannot answer the question of Windows about a downloaded file). Copy the whole block. *Access is denied* means this window is not run as administrator.

```powershell
$run = '\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\"'

# Every hour: read the new log lines
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - collect" `
    /SC HOURLY /TR "$run -Mode Collect"
```

You should see `SUCCESS` once (in the language of Windows). Each hourly run reads only the new lines: a few seconds. The task runs as SYSTEM (the computer account), while the first collection used your own account: this is why step 4 also checks the task. For another rhythm, see [Another rhythm](#another-rhythm) above.

**4 · Check:** `.\Run-Collector.cmd -Mode Status`, as above.

<!-- icon: chart -->
## 4. A · Recurring reporting

Two reports are made for you, in the folder `reports`:

- **every morning**, what happened in the last 24 hours;
- **the 1st of every month**, who used which server during the last month.

If you want, they can also arrive by e-mail (step 7).

### 5 · Schedule the reports

*On EXCH01 · your administrator account; the reports run as SYSTEM · 2 minutes*

**Do:** copy the whole block. It creates two scheduled tasks, then makes the daily report now, so that you do not wait until tomorrow:

```powershell
$run = '\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\"'

# Every day at 07:00: what happened in the last 24 hours (Detailed report)
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - daily report" `
    /SC DAILY /ST 07:00 /TR "$run -Range Last24Hours -ReportType Detailed"

# The 1st of every month at 07:00: who used which server last month (Usage report)
schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - monthly report" `
    /SC MONTHLY /D 1 /ST 07:00 /TR "$run -Range PreviousMonth"

# The daily report, now
schtasks /Run /TN "Exchange Log Report - daily report"
```

**You should see:** `SUCCESS` three times (in the language of Windows).

**If not:** *Access is denied*: this PowerShell window is not run as administrator. Open PowerShell as administrator, go to the folder of the tool (chapter 3) and copy the block again.

### 6 · Open the report

*On EXCH01 · your administrator account · a few minutes*

**Do — 1. See the Usage report now**, without waiting for the 1st of the month: the last 30 days (the first time, as many days as the database holds).

```powershell
.\Run-Collector.cmd -Range Last30Days
```

**You should see:** a green **Report ready**, and the line **Open** with the path of the HTML file.

**Do — 2. Open it:** open the folder `reports`, then the newest folder (`ExchangeLogs_Usage_…`), and double-click `ExchangeLogs.html`. Or, in PowerShell:

```powershell
Get-ChildItem .\reports -Recurse -Filter ExchangeLogs.html |
    Sort-Object LastWriteTime | Select-Object -Last 1 | Invoke-Item
```

**You should see:** the report in your browser. It works offline, and you can send the file to anyone.

**If not:**

- *No collection in the database yet*: the first collection has not been done (chapter 3, step 3).
- No new folder under `reports` for the daily report of step 5: the task did not run yet, or it failed.

1. Check its last result (`Get-ScheduledTaskInfo`, chapter 8: `0` is a success).
2. Read the red line in the log file of the day in `logs\`.

Each report is a new folder in `C:\Program Files\ExchangeLogReport\reports`:

- the HTML file, and the same data in CSV files for Excel;
- for a very large report, also an `ExchangeLogs_data` folder next to the HTML file. Keep the two together, and extract a zipped report completely before opening it.

The tool deletes a report folder only when you set `Report.RetentionDays` (default `0`: never), and only folders it created itself; reports of earlier versions, exports and the rest are yours to delete (a command that prunes by age is in the [developer guide, 10.1](ExchangeLogReport-Guide.md#101-personal-data-and-its-removal)). Very large reports: memory, workers and temporary space are in the [developer guide, 6.4](ExchangeLogReport-Guide.md#64-collection-storage-report-logging).

**The Usage report** (the one you just made, and the monthly one) opens on the **Usage** view: *is this server really used?*, with one card per server. **The daily report** opens on **Mail flow** and holds the same five views for the last 24 hours, with the client sessions, the failed requests and the messages of the day: [chapter 12](#12-read-a-report-in-five-minutes) explains how to read them. The header holds one tile for each view; click it to open the view.

In **Mail flow**, two sub-views read the mail rather than the clients. **Mail statistics** gives the volumes of the period, the delivery times and the sizes, the connectors, the TLS versions, the domains and the relays; it shows no mailbox address unless you ask for it (`Report.MailStatistics.TopAddresses`). **Queues over time** shows how full the queues of each server were, from the queue log and the connectivity log of Exchange (sources `QueueLog` and `ConnectivityLog`, on by default), with the size of the queue database `mail.que`; a server that has no queue log says so instead of drawing an empty chart. **Health** shows the size and the free space of the mailbox databases and, when you create the collector set of [chapter 13](#13-server-health-performance-counters-optional), how the servers held up hour by hour. Their figures are explained in the [developer guide, 9.7 to 9.11](ExchangeLogReport-Guide.md#97-mail-statistics), and the page explains its words itself (chapter 12).

![The server cards of the Usage view over a long period: EXCH04 has no real usage; EXCH03 is used by 7 users only; both servers carry the mark to decommission (generated demonstration logs)](images/usage-decommission.png)

In this example:

- **EXCH04** says *No real usage*: in a whole month, only monitoring probes and load balancer checks reached it.
- **EXCH03** says *In use*, but by 7 users only:
  - In **Client access**, click the **Users and devices** tab and choose EXCH03 in *Server*: these 7 users, and their old clients — Outlook 2013, RPC over HTTP, an old Android, an EWS application, Internet Explorer.
  - In **Mail flow**, click the **SMTP clients** tab and choose EXCH03: the machines that still send mail through it, and whether they use TLS.
  - The **Authenticated user** column shows the account that Exchange logged for a successful SMTP login. It is never guessed from the sender address: when no account is proven, it shows *Not available*.

These are the people to contact before EXCH03 goes.

> [!WARNING]
> *No real usage* is evidence, not an authorisation. Warnings, or their absence, do not decide a decommissioning either. The tool checks that HttpProxy and IIS keep writing; **SMTP, message tracking, MAPI and POP/IMAP are not checked**, so a server whose mail logging stopped looks like a server without mail. Check `-Mode Status` (the dates of the data of every source), the protocol logging of the connectors and a period long enough for a quarterly job, before you act ([developer guide, chapter 9](ExchangeLogReport-Guide.md#9-reading-the-report)).

To look at that server only, for the last 30 days:

```powershell
.\Run-Collector.cmd -Range Last30Days -Server EXCH03
```

> [!TIP]
> **Who still uses a password or Windows authentication? (OAuth adoption)** Open the Usage report of step 6, then do the three clicks below. **Modern** (OAuth) in green is the goal; *legacy* means Kerberos, NTLM or Negotiate, and Basic.

| Do | You should see |
|---|---|
| 1. Read the tile **Users on legacy authentication** (Usage overview) | How many of the real users still use legacy authentication, with the three counts in its note (for example *Basic 6 · NTLM or Negotiate 10 · Kerberos 5*). |
| 2. Click the tile: **Modern against legacy authentication** | The users on modern and on legacy authentication, the legacy users cut into three, and one bar for each protocol. **Basic** keeps the orange: a password travels with every request. |
| 3. Click the line **Basic**, then the row **Eas** / **Basic** (ActiveSync with a password) of the **Authentication** list (Client access) | The users and the devices behind that row, with their last activity: the phones and applications that still send a password with every request. These are the people to contact. |

**If not:**

- *Unknown* rows: no type in the log line. IMAP and POP have none; a logon that IIS refused (wrong password) has none either, so a row whose requests all failed is that case; and rows collected before version 3.0 have none (they stay until the retention removes them).
- *OAuth possible: No* on `RpcHttp`: Outlook Anywhere cannot use OAuth. Move those clients to MAPI over HTTP.
- A user shown as `s-1-5-21-...` with an orange **unresolved SID** pill: an account seen only with OAuth, that no password or OWA logon paired with its name yet, and that no ActiveSync or EWS back-end line names (an account that uses ActiveSync or EWS with a token shows as its address, for example `erin@contoso.com`, instead). Click it: the **Identifiers** table shows its **Hints**, such as the account its device reported. If its status says *ambiguous*, two accounts claim it: check which one before naming it. Otherwise, put that pair in `config\ExchangeLogReport.identities.psd1` (`@{ 'S-1-5-21-...' = 'CONTOSO\erin' }`) and set `Collection.IdentityMapFile = '.\config\ExchangeLogReport.identities.psd1'`; the next collection merges it with the account.
- In the Portal, the same answer is in the same places: the Usage view, then Client access, **Authentication**, and the **Authentication** list of **Client sessions**.

![The Authentication tab (here in the portal, on 7 days), click 2: one row per protocol and authentication type with its users, clients and requests; OAuth in green, Basic in orange, OAuth possible Yes, No or empty for a protocol Microsoft's table does not name; the row Eas - Basic of click 3 circled (generated demonstration logs)](images/portal-authentication.png)

![Click 3, the row Eas - Basic opened: 176 users and 176 iPhones that still send a password, with their device ID, servers, requests and last activity; Close, circled, returns to the list (generated demonstration logs)](images/portal-authentication-row.png)

### 7 · Option: receive the reports by e-mail

*On EXCH01 · your administrator account · 10 minutes*

> [!NOTE]
> Report e-mail is disabled in the delivered configuration. `-SendMail` or `Mail.Enabled` enables it; `-SendMail:$false` suppresses it for one report. `-Mode MailCheck` sends a test message independently of `Mail.Enabled`. Review the recipients before using either feature.

**Do — 1. Say where to send them.** Open the configuration again:

```powershell
notepad .\config\ExchangeLogReport.config.psd1
```

Find the `Mail` section. Change these lines to your values, then save and close Notepad:

```powershell
Mail = @{
    Enabled        = $false                                 # keep $false: the tasks below say when to send
    SmtpServer     = 'mail.contoso.com'                     # your SMTP name, the one of its certificate
    Port           = 25
    Encryption     = 'StartTls'
    Authentication = 'Anonymous'
    From           = 'exchange-log-report@contoso.com'
    To             = @('messaging-team@contoso.com')
}
```

**Do — 2. Send a test message.**

```powershell
.\Run-Collector.cmd -Mode MailCheck
```

**You should see:** a green **Test message sent**, and the message in the mailbox of messaging-team@contoso.com.

> `-Mode MailCheck` and `-Mode Portal` were called `-Mode MailTest` and `-Mode Serve` in earlier versions. A task or script that still uses an old name keeps working and prints a warning; the old names will be removed in 4.0 at the earliest.

**If not:** the conversation with the SMTP server is shown, and the red line says why: name or certificate, port, account. See [Other e-mail settings](#other-e-mail-settings) below.

**Do — 3. Add the e-mail to the two reports.** The same commands as step 5, with `-SendMail` at the end (`/F` replaces the tasks):

```powershell
$run = '\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\"'

schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - daily report" `
    /SC DAILY /ST 07:00 /TR "$run -Range Last24Hours -ReportType Detailed -SendMail"

schtasks /Create /F /RU SYSTEM /RL HIGHEST /TN "Exchange Log Report - monthly report" `
    /SC MONTHLY /D 1 /ST 07:00 /TR "$run -Range PreviousMonth -SendMail"
```

**You should see:** `SUCCESS` twice (in the language of Windows). The reports are still written in the `reports` folder; they are also sent.

The daily e-mail gives the figures (with an **Authentication** line: the users on legacy authentication, out of the real users) and lists the **main problems** in its body, so that it can be read without opening the report:

- users with unresolved failures;
- client sessions that failed;
- users on Basic authentication (one row per protocol): the devices and applications to move to OAuth;
- SMTP clients with refused mail.

![Daily e-mail: figures with the Authentication line, servers, then the main problems (generated demonstration logs)](images/mail-daily-problems.png)

### Other e-mail settings

| Authentication | When | In the `Mail` section |
|---|---|---|
| `Anonymous` | A receive connector that accepts the collector by its address (the example above, or a relay connector). | Nothing else. |
| `Basic` | An account and its password, sent only over TLS. | `Port = 587` and `CredentialScope = 'Computer'`, then save the account once from your window: `.\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential 'CONTOSO\svc-elr-mail')`. With `'User'`, the file must be written by the account of the tasks, SYSTEM ([developer guide, 8.1](ExchangeLogReport-Guide.md#81-sending-the-report-by-e-mail)). |
| `Kerberos` | No password sent. On Exchange: port 587 (*Client Frontend*), with an account **that has a mailbox**: SYSTEM is refused (*Unable to proxy authenticated session*). | `Port = 587`, and save the account as for Basic. |

The saved account is protected by Windows: only this computer (with `CredentialScope = 'Computer'`), or only the account that saved it, can read it. A self-signed certificate: set `CertificateThumbprint`. Every value: [developer guide, 8.1](ExchangeLogReport-Guide.md#81-sending-the-report-by-e-mail).

Three more settings, all optional:

- `AllowedRecipientDomains = @('contoso.com')` refuses to send when an address of `To`, `Cc` or `Bcc` is outside these domains (exact domains, any case).
- `CheckRevocation = $true` also checks that the certificate of the server is not revoked; it is not checked otherwise.
- `Bcc = @()` hides recipients from the others; the log file of the day still names every recipient of every send.

What the e-mail protects and what it does not: `StartTls` and `Tls` encrypt the message; `Encryption = 'None'` does not, **even with Kerberos**, which proves the account and encrypts nothing; a pinned `CertificateThumbprint` replaces the check of the certificate chain and name ([developer guide, 8.1](ExchangeLogReport-Guide.md#81-sending-the-report-by-e-mail)).

<!-- icon: search -->
## 5. B · Troubleshooting

*Alice says: "This morning, Outlook and my phone kept failing."* Three steps, a few minutes.

### 5 · Run a Detailed report on the user and the hours

*On EXCH01 · your administrator account · a few seconds to a few minutes*

**Do:** copy the command. Change only the day, the hours and the user:

```powershell
.\Run-Collector.cmd -Start '2026-10-07 08:00' -End '2026-10-07 12:00' `
    -ReportType Detailed -User alice@contoso.com
```

**You should see:** at the end, a green **Report ready**, and the line **Open** with the path of the HTML file.

**If not:** *No collection in the database yet*: do steps 1 to 4 first.

### 6 · Open the client session

*In your browser · your account · 1 minute*

**Do:** select the path on the line **Open**, copy it (Enter), and paste it in the address bar of your browser. Or open the folder `reports`, the newest folder `ExchangeLogs_Detailed_…`, and double-click `ExchangeLogs.html`. Open **Client access**, click the **Client sessions** tab, then the row of Alice whose **Outcome** column says *Failed*.

**You should see:** one row per Outlook, phone, OWA, EWS, IMAP or POP session of Alice, with its outcome: *OK*, *Recovered* (it failed, then worked again), *Intermittent errors*, *Failed*.

![The Client sessions tab of a Detailed report: one row per session with its Outcome column; here the sessions that were not OK, found with -outcome:OK in Search all fields (generated demonstration logs)](images/report-client-sessions.png)

To see everything one account did, click the **Users and devices** tab of **Client access** and the row of Alice. The dialog opens with one **card per device**: A, B, C... from the most to the least active, each with what it did, its sessions and failures, its servers and the line **Identified by**. Under the cards, a **timeline** draws one line per device: a block is a session, a red diamond a session with failures. Click a card to keep only that device in the list and the timeline, then read **What happened, in order** below. A phone is one device whatever its address (it gives its own identifier); a computer is told apart by its address and its Outlook version, so a laptop that changes address appears as two devices.

At the end of the dialog of a session, a user, a message or an SMTP client, the block **Around this...** lists links to the other views for the same thing: the messages of this user, the queues of a server at the hour of a message, the health of a server at the minute of a session ([chapter 12](#12-read-a-report-in-five-minutes)). Each link opens a list with its filter shown as a chip, and **Back** returns to the dialog.

The report is in the folder `reports\ExchangeLogs_Detailed_<period>_<time>`, next to its CSV files.

Above 200 MB of data (`Report.SingleFileMaxMB`), the folder also holds `ExchangeLogs_data`. The page reads it: keep the two together, and zip the page and the folder to send them. A tab that is too big for the computer that opens it says so and offers **Load anyway**.

**If not:**

- *ExchangeLogs_data was not found next to this page*: copy the folder back next to the page and click **Try again**.
- *The report folder is too long* or *has less than 256 MB free*: fill in `Report.ScratchFolder` in the configuration with a local folder that has free space, and run the report again (`-HtmlLayout SingleFile` forces one file; it opens more slowly).

### 7 · Follow the timeline

*In your browser, then PowerShell on EXCH01 · your account · a few minutes*

**You should see:** the timeline of the session — every request, in order, from the front-end server (the one that receives the request) to the back-end server (the one that holds the mailbox):

![Client session timeline: each request, front end and back end](images/report-session-timeline.png)

The picture shows another case, Bob's iPhone, read the same way: some requests failed (red dots), and the outcome is *Recovered* because the last ones worked.

To open the session of a failure you saw on the timeline of the devices, click its block: the dialog of the session opens. In the list below the cards, the column **Device** says which device each session belongs to; **Failures only** keeps the sessions that had failures.

A red dot is a failure. Read its line: the HTTP status, and the real result hidden behind an HTTP 200 in the back end (MAPI status, `DeviceNotProvisioned`, `UserDisabledForSync`).

**Do:** click it. It shows everything kept for that request, and the command that finds its **raw lines** in the Exchange logs — click **Copy**, paste it in PowerShell:

![Step detail: the fields kept and the raw log lines on the front-end and back-end servers](images/report-session-step.png)

### Other cases

Same three steps. Only the command of step 5 and the tab of step 6 change.

**Bob did not receive a message**

```powershell
.\Run-Collector.cmd -Range Last24Hours -ReportType Detailed -User bob@contoso.com
```

Open **Mail flow**, then the **Messages** tab: one row per message (Message-ID), with its final result: a coloured pill and a sentence ("Delivered to 3 mailboxes.", "Not delivered to 1 of 34: rejected by a transport rule. 33 delivered."). Click it: the result of each recipient, its route through every server, and the SMTP conversations. Mail refused during the SMTP conversation (relay denied, unknown recipient) says *Refused (SMTP)*.

| Result (pill) | Meaning |
|---|---|
| Delivered | The recipient received the message in a collected mailbox server. |
| Sent to next hop | The last thing the logs show is that the message was handed to a server whose logs are not collected (another Exchange server, an Edge, Exchange Online, a relay, the internet). The sentence names the host and the connector, and says "outside the organization" when the logs prove that the message left it. What happens next is not in your logs. This is not a failure. 3.1 called that proof *Sent to external*. |
| Sent to Edge | The next server is an Edge Transport server of your organization (recorded by `-Mode Discover`). Its logs are not in this report: the report made on the Edge shows what happened next. |
| No later event | Passed to a collected server with no event there, or received with nothing after it. |
| Pending | Still in a queue, waiting for a moderator, or just received, at the end of the logs (the sentence gives its time). After two days (`Collection.MessageExpiryHours`) the result becomes *No later event*. |
| Not delivered | Failed: the sentence says why (rejected by a transport rule, by the destination server or a moderator, recipient not found, mailbox full, not allowed, expired, deleted by a rule or agent, poison message) and quotes the text of the rule or the server. |
| Not sent, by design | Exchange chose not to deliver it: out-of-office replies and automatic forwards that must not leave the organization, suppressed recipients, a distribution list with no member. |
| Refused (SMTP) | The server refused the mail, asked the sender to try again later, or the sender left before the data. |

The last column, **Deferrals**, says how many times the message was delayed: a message that was delayed and then delivered is still *Delivered*. To list them, sort **Messages** by **Deferrals**; the tile **Deferred** of the Mail flow overview opens the queues, where the deferrals of each hour are. A message that was sent several times with the same identifier shows its latest sending, says "Sent 3 times with this identifier", and shows each sending separately. A banner warns when the tool is not sure: an identifier used for different messages, steps it could not separate, two different ends for one recipient, a recipient list longer than what is stored. A non-delivery report and its original are two rows, linked both ways. The column *Status (3.1)* of the CSV keeps the word of the earlier version for one more version.

After a recipient: its pill, except *Delivered*; *(Expanded)* follows a distribution list replaced by its members, not counted.

The tool learns your own domains from the logs (the mail your servers deliver and send), with their sub-domains: `.\Run-Collector.cmd -Mode Status` lists them. A domain of yours that the logs have not shown yet, or a Send connector to a system inside your company (journaling, archiving, an internal relay), goes in `Collection.InternalDomains` or `Collection.InternalConnectors` of the configuration ([developer guide, 6.4](ExchangeLogReport-Guide.md#64-collection-storage-report-logging)); the next collection applies it. Mail to your own mailboxes in Exchange Online (hybrid) reads *Sent to next hop*, with "Exchange Online" in its sentence.

**Many users failed on EXCH01 and EXCH02 yesterday afternoon**

```powershell
.\Run-Collector.cmd -Start '2026-10-06 14:00' -End '2026-10-06 15:30' `
    -ReportType Detailed -Server EXCH01,EXCH02
```

In **Client access**, tab **Failed and slow requests**: all the users of one server failing at the same time is a server incident. If the server's counters are collected ([chapter 13](#13-server-health-performance-counters-optional)), the link *Health of EXCH01 at 08:14* (the server and the time of the session) in the dialog of a session shows how the server held up. *Recovered*: the same user worked again afterwards. *Unresolved*: the problem stayed.

**Alice and Bob, the whole day**

```powershell
.\Run-Collector.cmd -Date 2026-10-07 -ReportType Detailed -User alice,bob
```

In **Client access**, tab **Client sessions**, then, in **Mail flow**, tab **Messages**.

The details stay **14 days** in the database (client sessions, failed requests, SMTP conversations), the usage **60 days**: a Detailed report on an older day has less detail.

<!-- icon: terminal -->
## 6. C · Investigate in the browser

*You want to look at an incident without building a report first.* The portal is the **Detailed report page**, opened in your browser on the history already collected in the database, on this computer only. You choose the days; it reads them for you.

The Usage and Detailed reports stay available, separately: the portal is one more way to read the same history. It never collects, never sends mail and never changes the database.

| Stage | Who does it | Result |
|---|---|---|
| Discover, when needed | `Run-Collector.cmd -Mode Discover` with your Exchange rights | the configured log folders; the browser never discovers anything |
| Collect on the schedule of step 3 | `Run-Collector.cmd -Mode Collect` | the new log lines are saved in the database |
| Consult or export | the Usage and Detailed reports **or** the portal | files **or** the days you choose, and the details you open |

The portal in seven moves:

```steps
Open | `.\Start-Portal.cmd`: the page opens in your browser, on the newest day.
Pick the days | The **day bar** in the scope bar under the header: **1 day**, **3 days**, **7 days**, **Previous day**, **Next day**, **Jump to day**.
Read the views | The five views of [chapter 12](#12-read-a-report-in-five-minutes), opened by the doors in the header. Their tabs are the tabs of the Detailed report. A pill says where the rows are: **Loaded** or **Remote**.
Filter and search | Type in a box under a column, or pick a value: the whole period is searched.
Open a row | A session, a message or an SMTP client: its timeline, its route or its transcript.
Export the view | **Export view to CSV**: every row of the list, with your filters.
Stop | **Stop portal**, or Ctrl+C in its window.
```

### 5 · Start the portal

*On EXCH01 · your administrator account · a few seconds; the window stays open while you use the portal*

**Do:** from the folder of the tool, run:

```powershell
.\Start-Portal.cmd
```

**You should see:** a console window that stays open, with a line *Data* that says when the data was last collected, and the portal in your browser on `127.0.0.1`. It opens on the **newest day** of the collected data.

The launcher checks the files of the package before it starts. It does not collect logs, build a report or change the database.

The address in the browser holds a private access code, new at each start: never share or paste that address. **Anyone who has the code reads everything the portal shows** (accounts, addresses, subjects, transcripts of every day in the database), and the code is on the command line of the browser at launch: start the portal in your own session, not on a shared terminal server ([developer guide, 15.7](ExchangeLogReport-Guide.md#157-who-can-read-the-portal)). The portal listens on port 8765 by default. `.\Start-Portal.cmd -IdleMinutes 30` stops it after 30 minutes without a request.

**If not:**

- *The package could not be verified. Read the message above.* (the window waits for a key): a file of the package was changed, blocked or replaced. Extract the release ZIP again, unblock it (box at the top) and start the launcher again.
- *This folder is restricted to administrators: start this command from an elevated console*: the permissions of `data` are set back to the administrators and SYSTEM ([developer guide, 5.2](ExchangeLogReport-Guide.md#52-lock-down-the-installation-folder)). Start the console as administrator. The portal asks Windows to open the browser without administrator rights; where it cannot, it opens none and says why ([developer guide, 5.6](ExchangeLogReport-Guide.md#56-protecting-the-database)).
- No history yet: do steps 1 to 4 first.
- A database written by an older version is refused: run one collection with this version, or prepare a **new** copy in the format of this version ([chapter 11](#11-database-maintenance-rare)). The portal never upgrades a database.

**To look at a copy of a database:** `.\Start-Portal.cmd -DatabasePath "D:\Review\ExchangeLogReport.sqlite"`. Make the copy while the collection is not running, or with `Database-Storage.cmd` (chapter 11): a `.sqlite` file copied while it is being written can be incomplete. `-DatabasePath` changes the portal only, not the scheduled collection.

### 6 · Pick the days, then read the tabs

*In the browser on EXCH01 · your account · a few seconds per day*

**Do — 1. Pick the days** in the **day bar**, in the scope bar just under the header:

| Click | What you get |
|---|---|
| **1 day**, **3 days**, **7 days** | That many days, ending with the day shown. |
| **Previous day**, **Next day** | The same number of days, one day earlier or later. |
| **Jump to day** | Pick a day in the calendar; the number of days stays the same. |
| **From**, **To**, then **Apply** | Any other period, up to 31 days. The start is included; the end is not. |
| **Server**, **User**, then **Apply** | Only one server, or only the users whose name contains your text. |
| A day button (`2026-10-30  46,599`) | The number is the rows of that day in the tab you are reading. On a **Loaded** tab the click reads that day alone; on a **Remote** tab the list scrolls to the first row of that day and the days stay. |

The line under the buttons repeats your choice: the days, the time zone (`Romance Standard Time` in the delivered configuration), the newest collected data, and the database (*read-only*).

**You should see:** the page below, for the days you chose. From top to bottom:

| Part | What it is |
|---|---|
| Header | The doors: **Mail flow**, **Client access**, **Usage**, **Health** and, when you listed servers to remove, **Servers to decommission**. At the top right, **Dark theme** and **Stop portal**. |
| Scope bar | The day bar (one button for each day with its rows) with **From**, **To**, **Server**, **User** and **Apply**, and the line that repeats your choice. |
| What this selection says | The summary in words, folded: click it to open it. |
| The open view | Its overview (tiles and blocks), and under it the tabs of its sub-views, each with its number of rows and its pill **Loaded** or **Remote**. |

The tiles and cards are the ones of the Detailed report: real activity only, without probes and health mailboxes. The fifth door, **Servers to decommission**, exists only when you listed servers in `Report.DecommissionServers`; the Portal reads that list when it starts, so stop it and start it again after you change the list.

![The portal after a click on 7 days: the five doors in the header, the day bar with one button for each day, the summary folded, and the overview of Mail flow (generated demonstration logs)](images/portal-overview.png)

**Do — 2. Open a view, then click a tab.** Click a door, then a tab: in **Mail flow**, **Mail statistics**, **Messages**, **SMTP clients** or **Queues over time**; in **Client access**, **Client sessions**, **Failed and slow requests**, **Users and devices**, **Operations** or **Authentication**; in **Usage**, **Trends**; in **Health**, **Hour by hour**, **Counters** or **Databases**. They are the tabs of the Detailed report (chapter 5), with the same columns; **Mail statistics**, **Queues over time** and the panels of Usage and Health are charts, not lists. A dialog ends with the block **Around this...**: its links open the other views, with their filter shown as a chip. Next to the number of rows of a tab, a pill says where the rows are:

| Pill | Where the rows are | What works on the whole period |
|---|---|---|
| **Loaded** | In the page: every row of your days. | Everything: sort by any column, filters answer at once. |
| **Remote** | On the server, read as you scroll (more than 50,000 rows); every row can be reached. | Filters, value lists, the search and **Export view to CSV**. The list is sorted by its time only (click the head of that column for oldest first). |
| `12,000+` | The days are still being counted. | Wait a few seconds: the exact number follows. |

![The Client sessions tab on 7 days: 250,633 rows, the pill Remote, and the caption "Browsing the 250,633 rows of the selection on the server - sorted by Start, newest first" (generated demonstration logs)](images/portal-sessions-remote.png)

**Do — 3. Filter and search.** Type in the box under a column (`contains`), pick a value in a list (`All`), or type words in **Search all fields**. On a **Remote** tab, the server searches every day of your period:

- *Counting...*, then the result line: `107,188 of 250,633 rows - Protocol in Mapi`. The caption above the list then names both counts: `Browsing 107,188 of the 250,633 rows of the selection on the server`.
- A search that reads every row shows how far it is: `1,234 matches so far - searched 3 of 7 days (newest first)...`, with a **Stop** button. **Stop** keeps what was found (`Stopped: 1,234 matches so far - ...`).
- When your filter leaves 50,000 rows or fewer, they are loaded in the page: a chip **Server selection: ...** appears, and the pill says **Loaded** again. Click **×** on the chip to see every row again.

![The same tab filtered on the Basic authentication type: the chip "Server selection: Authentication in Basic", the pill Loaded and "4,633 of 4,633 rows (narrowed on the server: Authentication in Basic)" (generated demonstration logs)](images/portal-server-selection.png)

**Clear filters** removes the filters of the tab; the days stay.

**If not:** a message instead of the rows: find it in the table at the end of this chapter.

### 7 · Open a session, a message or an SMTP client

*In the browser on EXCH01 · your account · a few seconds per detail*

**Do — 1. A session.** In **Client sessions**, click a row. Read the **Timeline**, from the front end to the back end; click a step (a red dot is a failure) to see what was kept for that request and where its raw lines are. Click **Copy** and paste the command in PowerShell to find them. **Close** returns to the list.

![A client session opened in the portal: the timeline, and the failed step Execute 500 open with the fields kept for that request and the command that finds its raw log line on EXCH01 (generated demonstration logs)](images/portal-session-timeline.png)

**Do — 2. A message.** In **Messages**, click a row. The top says what happened to the message and to each recipient. Under it, **What happened, step by step** lists the servers in the order the message travelled, with one sentence per step: read them from the first, not only the last. Click **Show technical details** to see the log events behind each sentence; the choice is remembered. A dashed block is a server whose logs are not collected, or a server outside your organization: the end of the route is there, and the report says no more. A yellow banner says when the tool is not sure whether the steps belong to one sending or two. To list the mail that was sent to a server you do not collect, pick *Sent to next hop* in the list of values of the **Result** column.

**You should see:** a short pill for the result (green for *Delivered* and *Sent to next hop*, red for *Not delivered*), and under **What happened, step by step** one block for each server the message went through.

![One message opened in the portal: 23 recipients and the route, RECEIVE, EXPAND of a distribution list and DELIVER, with the agent step folded; Close, circled, returns to the list (generated demonstration logs)](images/portal-message-route.png)

**Do — 3. An SMTP client.** In **SMTP clients**, click a row: its transactions; click one to read its SMTP transcript. The user shown comes from the accepted transaction: a later login on a long connection does not relabel an earlier one.

**Authentication:** the **Authentication** tab and the **Authentication** column of **Client sessions** (with its list of values: pick *Basic* or *OAuth*) show how each client signed in: see *Who still uses a password or Windows authentication?* in chapter 4, step 6. A user in an orange **unresolved SID** pill is an account Exchange logged by its SID that no log line names yet: the same box says what to do.

Details removed after the retention period, or from a source that is not collected, cannot be shown. An Edge Transport server has SMTP and tracking logs, without client sessions.

### Export the view and stop the portal

**Export view to CSV** writes the rows of the tab with your filters, not only the rows on the screen. On a **Remote** tab the server writes the file day by day; the download list of the browser shows its progress.

![Export view to CSV on a Remote tab of 107,188 client sessions (filter Protocol in Mapi). Below, a summary of the file it gives in the Downloads folder of the browser, not a screen of the portal: sessions-2026-10-25-2026-10-31.csv, 29.5 MB, every row of the selection, 26 columns, separator ; (generated demonstration logs)](images/portal-export.png)

The lower panel of the picture is a summary drawn from the downloaded file: the portal does not show it. Open the file from the download list of the browser.

A file whose download stopped is not a complete export. CSV files, subjects, accounts and transcripts need their own access control and retention.

The portal does **not refresh itself**. After the next collection, press **F5** (or click **Apply**) to read the same days again, or **Next day** once a new day has data.

**Stop portal** (top right, or Ctrl+C in the console) ends the portal and its private address; the page then says *Portal stopped*. The scheduled collection is not affected. Closing the browser tab alone leaves the portal running.

### If you see a message

| If you see | What it means, and what to do |
|---|---|
| *No rows match the current filters.* | Nothing in these days with these filters. Check the days, the **Server** and **User** of the day bar, and the filters (**Clear filters**). The database keeps 14 days of detail (`Run-Collector.cmd -Mode Status`). |
| *Waiting for the server: other requests are in progress...* | The portal is busy with the other tabs. Wait: it goes on by itself. |
| *The request exceeded its deadline of 15 s. The pages it read are now cached: retry once, then narrow the period or the server.* (504) | The question was too big for the time allowed (15 s for a list or a detail, 60 s for the tiles and the users). The portal already tried once more. Click again: it is faster the second time. Still there: choose fewer days, one server or one user. |
| *The server is busy with other requests: try again in a moment.* (429) | The portal stayed busy too long. Wait a few seconds, then do the same click again. |
| *The export could not start: ...* | The reason follows, for example *16 exports are waiting to be downloaded: export the view again in a minute.* Wait, then click **Export view to CSV** again. |
| *More than 10,000 rows of this list share one second: narrow the selection with a filter to browse them.* | Too many rows at the same second. Add a filter (a user, a protocol). |
| *The rows of this part of the list could not be found again: reload the page.* | A collection changed the rows while you were reading. Press **F5**. |
| *... finish collection reconciliation first.* (503) | A collection is updating the database, or one was interrupted. Wait a few minutes (the scheduled collection finishes the work), then press **F5**. It is not an empty result. |

#### At start

| If you see | What it means, and what to do |
|---|---|
| *Access refused. Open the private launch address of the portal in this browser tab (Start-Portal opens it); never put its token in a ticket.* | Use the address that `Start-Portal.cmd` opened, in the same browser. If the portal was stopped, start it again. |
| *This database has schema ...; the portal reads schema 15 and never migrates a database.* | Run one collection with this version (it upgrades the database once), or prepare a new copy: `Database-Storage.cmd --storage-copy --migrate` ([chapter 11](#11-database-maintenance-rare)). |
| *Package integrity: ...* and *The package could not be verified* at start | A file of the package was changed, blocked or replaced. Extract the release ZIP again (do not edit files under the package except `config\`), unblock it (box at the top), and start the launcher again. |
| *HttpListener could not bind http://127.0.0.1:8765* at start | Another program uses that port on this computer. Start again on another port: `.\Start-Portal.cmd -Port 8766`. The launcher changes nothing in Windows (no firewall rule, no reservation). |

The console prints one line for each request stopped by its time limit, for example `Portal: 504 /api/overview/servers after 60,012 ms (deadline 60 s)`.

How the portal works inside: [developer guide, chapter 15](ExchangeLogReport-Guide.md#15-the-portal).

<!-- icon: lifebuoy -->
## 7. Common problems

The five messages seen most often, whatever you were doing:

| You see | Do this | Read more |
|---|---|---|
| *The package could not be verified. Read the message above.* | A file of the package was changed, blocked or replaced. Extract the release ZIP again, unblock it (box at the top), and start the launcher again. If the message starts with an identifier in brackets, for example `[EngineLibraryMissing]`, the file `engine\ExchangeLogReport.Engine.dll` is missing or changed: an antivirus may have quarantined it. Restore it, or extract the release again, and exclude the folder of the tool from that product. | [Chapter 6, step 5](#6-c--investigate-in-the-browser) |
| *No collection in the database yet* | The first collection has not run yet. Do step 3 (it can take several minutes), then run `.\Run-Collector.cmd -Mode Status` (step 4). | [Chapter 3](#3-set-up-once) |
| *Access is denied* after `schtasks` | This PowerShell window is not run as administrator. Open PowerShell as administrator, go to the folder of the tool, and copy the block again. | [Chapter 3, step 3](#3-set-up-once) |
| *folder not found or not readable* | The account is not local administrator of that server, or the logs were moved. Run `.\Run-Collector.cmd -Mode Discover` again. | [Chapter 10](#10-results) |
| *The request exceeded its deadline of 15 s* (504, in the portal) | The question was too big for the time allowed; the portal already tried once more. Click again (it is faster the second time), or choose fewer days, one server or one user. | [Chapter 6](#6-c--investigate-in-the-browser) |

<!-- icon: refresh -->
## 8. Keep it running

### Is the collection working?

```powershell
# What the database contains, per server and source: dates of the data, last read, noise removed
.\Run-Collector.cmd -Mode Status

# Last result of the scheduled tasks: 0 = success, 2 = finished with warnings (or e-mail not sent), 1 = failure
Get-ScheduledTask -TaskName 'Exchange Log Report*' | Get-ScheduledTaskInfo | Select-Object TaskName, LastRunTime, LastTaskResult
```

`0xC000015B` (`3221225819`): the account of the task lacks *Log on as a batch job*. A source whose newest data is old has stopped writing, or its logs were moved: run step 2 again.

A server that you gave `Functions` (step 1) has its own line, for example *EXCH03: read for Transport only (Servers[].Functions): its client access sources are not collected*; its sources of the other job are shown as *not applicable*, never as stale. A line in yellow says that the logs of the job you left out were written lately (*EXCH03 is set to Transport only but its HttpProxy log was written on …*): if clients do use that server, change `Functions`. It is a note: the exit code does not change.

The sizes have lines of their own: the size of `mail.que` is read at every collection and the size of each database once a day, and a server whose counters are collected shows the age of its newest sample (chapter 13).

You do not have to look at Task Scheduler yourself: `-Mode Status` ends with one line per task (*Exchange Log Report - collect*, *- daily report*, *- monthly report*) and one line for the free space of the disk that holds the database. Keep the data folder on a volume that Exchange (its queue database, its logs) and the system do not use. A collection prints the same lines only when something is wrong, and every report carries them in its header. They never change the result of a run.

| What the line says | What to do |
|---|---|
| `Task "…": last run …, success.` | Nothing. |
| `Task "…" does not exist on this computer. Nothing collects the logs by itself.` | Create it: [chapter 3, step 3](#3-set-up-once). On a computer that is not the collector, `No task "…" on this computer` is normal. |
| `Task "…" is disabled` / `has not run for N hours` | Enable it in Task Scheduler, or open Task Scheduler and read its history. |
| `could not start: the file it runs was not found` (`0x80070002`) | The folder of the tool was moved or renamed: create the task again from the current folder. |
| `could not start: its account … is not allowed to run scheduled tasks` (`0x80070569`, `0xC000015B`) | Give the account the right *Log on as a batch job*, or ask who manages the policies of the server. A task that runs as SYSTEM does not need it. |
| `could not start: the user name or the password saved in the task is wrong` (`0x8007052E`) | Open the task in Task Scheduler and enter the password again. |
| `the last run failed` / `finished with warnings` | Read the red or yellow lines in the log file of that day in `logs\`. |
| `The volume of the database … has … free, below Storage.MinFreeSpaceMB` | Free some space on that disk. A full disk stops the collection. |
| `The last Discover is N days old` / `Discover has not recorded the connectors…` | Run `.\Run-Collector.cmd -Mode Discover` again. |

### The Data line of every report

A report reads the database. The **Data** line under its banner says how fresh the data is, and whether the report reads the new log lines first:

| Data line | What happens |
|---|---|
| `collected until 16:45 (20 min ago)` | The scheduled collection runs normally: the report reads the database. |
| `… the period is complete` | The period ends before the last collection (`PreviousMonth`, a past incident): the report reads the database, whatever the age of the data. |
| `… more than 90 min …: the new log lines are read first` | The last collection is older than 90 minutes (`Report.MaxDataAgeMinutes`): the report first reads the lines written since. **Check the task of step 3.** With a collection every few hours, this is expected: see *Another rhythm* in step 3. |
| `… a collection is running …` | The report does not wait: it uses the data already collected. |
| `No collection in the database yet` (error) | Step 3 has not run yet. A report never starts the first collection on its own. |

Add `-Collect` to read the new lines first whatever the age of the data, `-NoCollect` to never read them. `-NoCollect` means *read no log*, not *change nothing*: after you update the tool, the first report changes the database once (next section).

### After you update the tool

*On the server where the tool runs · your administrator account · a few minutes*

**Do:** stop the Portal and wait for any running collection to finish before replacing the package folder: while a process runs, the verified scripts and manifest are held open for reading and Windows will refuse to overwrite or rename them. After you replace the files of the tool with a new version, run:

```powershell
.\Run-Collector.cmd -Mode Status
```

**You should see:** the usual table. The first command after an update (this one, a report, even with `-NoCollect`, or the hourly collection) brings the database to the format of the new version, once. On a very large database this can take several minutes: try it first on a copy ([chapter 11, step 3](#11-database-maintenance-rare)). The tool says what it is going to change, the size of the database and how long it expects the recomputation to take, then continues without asking anything; if it is stopped, the next command finishes the work.

**If not:** *The database must be upgraded once for this version before it can be read, and a collection is running*: the hourly collection is working. The command waited 2 minutes for it. Run the command again when the collection has finished (a few minutes later).

**From 3.3.0 or 3.3.1 to 3.3.2.** Replace the files of the tool and keep your `config` and `data` folders. The next collection reads what `-Mode Discover` recorded: the names of the transport rules and connectors, and *Sent to Edge*, then appear in the reports and the portal. If you have not run `-Mode Discover` since version 3.2, run it once.

**From 3.2 to 3.3.** Replace the files of the tool, keep your `config` and `data` folders, then run the command above once, from a console run as administrator.

- **The database is upgraded once, by itself.** The first part adds the tables of the new figures (the sizes, the counters, the client requests per hour, what each server is read for) and takes seconds. The second part counts the deferrals of the messages that are already stored and puts in order the events that happened at the same instant. Its time follows the amount of mail stored, not the size of the logs: seconds for a small database, longer for a large one. The hourly task can do it too: it prints the same announcement, and the portal says that the data is pending until it has finished. If the upgrade is stopped, the next command finishes it. The change cannot be undone: version 3.2 refuses the upgraded database (*This database uses a newer schema; no changes were made*), so keep a copy of `data\ExchangeLogReport.sqlite` (the file and its `-wal` file, or a copy made with the storage tool) if you may go back.
- **What you will see differently** in what was already stored, once the upgrade is done:
  - the steps of a message that happened at the same instant are always shown in the same order, whatever the order in which the logs were read;
  - the detail of a client session no longer depends on the order in which the log files were read, and the last error shown for a client session now comes from the request whose time is shown with it (before, the two could belong to different requests);
  - SMTP sessions straddling an open session are counted once;
  - the counters of lines read no longer drift from one collection to the next;
  - a message that was waiting shows its right result sooner;
  - the column **Deferrals** of Messages is complete for the messages that were stored before the update.
- **Your configuration file loads unchanged.** The new settings are optional and their defaults are listed in the [developer guide, 6.2 and 6.4](ExchangeLogReport-Guide.md#64-collection-storage-report-logging): the sizes of `mail.que` and of the databases are read, the performance counters are not, there are no servers to decommission, and every server is read for both jobs. A configuration that uses the new `Functions` or the `Sources` of one server cannot go back to 3.2.
- **Run `-Mode Discover` once** after the update, with your own administrator account: it records the place of `mail.que` and the mailbox databases, which the sizes need. The reports work without it, and say so.
- **The engine is a signed library.** The package carries the engine as `engine\ExchangeLogReport.Engine.dll`, signed by the owner, and nothing is compiled when the tool starts. A signed release has twelve signatures. On a server with an application control policy, allow it as described in the [developer guide, 5.4](ExchangeLogReport-Guide.md#54-the-execution-policy-and-hardened-servers). An antivirus that quarantines or locks that file stops the tool with a message that starts with an identifier in brackets (for example `[EngineLibraryMissing]`) and the event 2000: restore the file, or extract the release again, and exclude the folder of the tool from that product. Startup hooks are off in the bundled PowerShell: a performance monitoring agent that a customer injects into every .NET process does not instrument this tool.
- **New components.** PowerShell 7.7 (.NET 11) and SQLite 3.54.1, with the current libraries, are inside the package: nothing to install.
- **A new way to start.** `Start-Setup.cmd` is the setup console (chapter 3). Nothing else in your tasks and scripts changes: the modes, the parameters and the exit codes are the same.

**From 3.1 to 3.2** (if you come from 3.1, you pass through this one too). Replace the files of the tool, keep your `config` and `data` folders, then run the command above once.

- **The database is upgraded once, by itself.** The time follows the number of messages stored: seconds for a small database, several minutes for a large one (in the tests of this version, five to ten minutes for a database of about 5 GB and one and a half million messages). The hourly task can do it too: it prints the same announcement, and the portal says that the data is pending until it has finished. The change cannot be undone: version 3.1 refuses the upgraded database (*This database uses a newer schema; no changes were made*), so keep a copy of `data\ExchangeLogReport.sqlite` (the file and its `-wal` file, or a copy made with the storage tool) if you may go back. The counters that did not exist before (SMTP connections without mail, the TLS cipher) start at the update; the reports say from which date.
- **Two mode names changed.** `-Mode Serve` is `-Mode Portal` and `-Mode MailTest` is `-Mode MailCheck` (the former names). A task or a script with a former name keeps working and prints a warning; change it before version 4.0. The event 1000 of the Windows Application log now reads *Run started: mode Portal* (or *mode MailCheck*): change an alert that looks for the old text.
- **The words of a message changed.** The final result of a message is now one of *Delivered*, *Sent to next hop*, *Sent to Edge*, *No later event*, *Pending*, *Not delivered*, *Not sent, by design* or *Refused (SMTP)*. What 3.1 called *Sent to external* is the sentence "outside the organization" of *Sent to next hop*. The Messages CSV keeps the old word in a column *Status (3.1)* for one more version: update a saved filter that uses an old word.
- **The folders `data` and `logs` are locked down after a notice.** The tool names every account that would lose access and, seven days later, sets the permissions back to the administrators and SYSTEM (and the collector account). From then on `-Mode Report`, `-Mode Status`, `Database-Storage.cmd` and the portal need a console run as administrator. During the notice, list a backup or monitoring account that must keep its access in `Security.DataFolderAccounts`, or set `Security.DataFolderProtection` to `'Warn'` ([developer guide, 5.2](ExchangeLogReport-Guide.md#52-lock-down-the-installation-folder)).
- **The saved mail password.** A credential file written by 3.1 is read, with a warning: write it again once with `.\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential)`. Version 3.1 cannot read the new file.
- **New settings.** A configuration file of 3.1 loads unchanged. The new settings are optional and their defaults are listed in [developer guide, 6.4](ExchangeLogReport-Guide.md#64-collection-storage-report-logging): the queue and connectivity logs are read, the performance log is not, the new counters and the new report panels are on, a message still queued after 48 hours is shown as expired, Discover older than 30 days is a warning, the volume of the database is checked (1 GB, a warning), and the integrity ledger is on. The exit codes do not change.
- **Run `-Mode Discover` once** after the update: it records the names of your transport rules, Send connectors and Edge servers that the reports use. The reports work without it, and say so.

### Time zone error

The configuration file sets `Report.TimeZone = 'Romance Standard Time'` (Paris, with summer time). Another zone: a Windows name such as `'W. Europe Standard Time'` (`Get-TimeZone -ListAvailable` lists them). If a command stops with **Unknown time zone**, correct that line and run the command again.

### After an Exchange update (CU), a new server or a moved log folder

Add a new server to the `Servers` block (step 1), then run step 2 again with your administrator account and read its warnings:

```powershell
.\Run-Collector.cmd -Mode Discover
```

**If the protocol logs were moved in `web.config`:** the tool detects customized MAPI HTTP and HttpProxy folders too, including separate MAPI mailbox and address-book folders. It checks them again at every collection. A warning says which setting could not be read; a path you forced in the tool configuration remains the priority. A report with `-NoCollect` never reads these files.

**Connector and transport rule names.** Discover also records the names of your transport rules and Send connectors, and your Edge Transport servers, so that a report can name the rule that rejected a message and say when a message was sent to an Edge. The next collection reads what Discover recorded. Names change over the months: when you rename a rule or add a connector, run Discover again. `-Mode Status` and the report tell you when the last Discover is older than 30 days (`Collection.DiscoverMaxAgeDays`), when the logs name a connector or a rule that the last Discover does not know, and when Discover could not read one of them (your account may not run that command: the reports work without it).

**Run Discover every week (optional).** Discover needs the rights of the Exchange Management Shell: SYSTEM has none on a mailbox server, so no task does it unless you create one with an account that is a member of *View-Only Organization Management* (and has the *Log on as a batch job* right). The command asks for the password of the account once:

```powershell
$run = '\"C:\Program Files\ExchangeLogReport\Run-Collector.cmd\"'
schtasks /Create /F /RU "CONTOSO\svc-elr" /RP * /RL LIMITED /TN "Exchange Log Report - discover" `
    /SC WEEKLY /D SUN /ST 03:00 /TR "$run -Mode Discover"
```

On an Edge Transport server, the task can run as SYSTEM (`/RU SYSTEM`, without `/RP`). `-Mode Status` does not watch this task.

### Edge Transport server

On the Edge itself, its own copy of the tool and the same steps 1 to 4, run as a local administrator or SYSTEM (on an Edge, step 2 accepts both). The report is an **Edge Transport report** ([chapter 12](#the-edge-transport-report)): two views built for the perimeter — **Mail flow** (with **SMTP clients**, **SMTP destinations**, perimeter statistics, messages and queues) and **Health** (the transport and machine counters, without mailbox databases), plus **Servers to decommission** when you list the server.

```powershell
.\Run-Collector.cmd -Range Last7Days -ReportType Detailed
```

<!-- icon: calendar -->
## 9. Change the examples

The commands above fix one example. Everything in them can be changed:

| To change | Write | Example |
|---|---|---|
| The period | `-Range Last24Hours`, `Last7Days`, `Last30Days`, `PreviousMonth` | `-Range Last30Days` |
| | `-Date` one day | `-Date 2026-10-04` |
| | `-Month` one month | `-Month 2026-09` |
| | `-Start` / `-End`: start included, end excluded; an end later than now is replaced by now | `-Start '2026-10-05 08:00' -End '2026-10-05 12:00'` |
| The type | `-ReportType Usage` (who uses which server) or `Detailed` (+ client sessions, failed and slow requests, messages) | `-ReportType Detailed` |
| The users | `-User`: any part of the account (`domain\sam`), sign-in name (`user@domain`) or e-mail address; several separated by commas, no space after the comma | `-User alice,bob@contoso.com` |
| The servers | `-Server`: one or more servers of the configuration | `-Server EXCH01,EXCH02` |
| The freshness | `-Collect` (read the new log lines first) or `-NoCollect` (never; after an update, the database is still upgraded once, chapter 8) | `-Collect` |
| The folder of the report | `-OutputPath` | `-OutputPath D:\Reports` |
| The e-mail | `-SendMail` (send this report), `-SendMail:$false` (do not) | `-SendMail` |

> [!NOTE]
> **No parameter is ignored silently.**
> - `-Date`, `-Month` and `-Start` / `-End` select their period on their own: `-Range` is not needed.
> - `-Start` needs `-End`, and `-Date`, `-Month` and `-Start` / `-End` cannot be combined.
> - A period that contradicts `-Range` (`-Range Last7Days -Start …`) is an error: nothing runs.
> - A parameter that the mode does not use (a period with `-Mode Collect` or `-Mode Status`, for example) is shown in yellow under the banner, with the reason, and the command runs anyway.

<!-- icon: file -->
## 10. Results

Each report is written to a new folder under `reports\`, one per run, named after the report type, the period and the time (`ExchangeLogs_Detailed_…`). The console shows it at the end:

- **`<prefix>.html`** — the report: self-contained, it can be sent by mail or opened without internet access. Search, filters, sortable columns, *Export view to CSV*; click a row for its details.
- **`<prefix>-<view>.csv`** — the same data (Servers, Users, Messages...), always complete: separator `;`. A double-click opens it in Excel on a Windows whose list separator is `;` (French settings); otherwise use *Data*, *From Text/CSV*. **`<prefix>-Authentication.csv`** lists each protocol and authentication type with its users and devices.

| Exit code | Meaning |
|---|---|
| `0` | Success. |
| `2` | Finished with warnings: a server, a folder or a file could not be read, a source is stale, the IIS or application log folders changed since `-Mode Discover`, a log line over 8 MB was skipped, a configured regular expression exceeded its time limit, or the report could not be sent by e-mail (or a recipient was refused). The run went to the end: a report run still writes its report. The warnings at the start (package folder, server names, package check) do not change the exit code. |
| `1` | Failure: read the error in red, and the log file of the day in `logs\`. |

| Warning | What to do |
|---|---|
| *folder not found or not readable* | The account is not local administrator of that server, or the logs were moved: run `-Mode Discover`. |
| *Application logs of '…' moved to …* | The collection already follows the new protocol log folder. Run `-Mode Discover` to record it. |
| *log settings could not be read* | Check the `web.config` or external XML file named in the warning and its permissions. The paths already known are kept; the data of that server can be incomplete until the file is readable. |
| *SMTP protocol logging is off on …* (`-Mode Discover`) | That SMTP traffic is not in the reports: set `ProtocolLoggingLevel Verbose` on the connector if it matters. |
| *No log line newer than 24 h for …* / *Logging stopped, or the logs were moved* | The collection or the logging stopped, or the old folder is read: check the scheduled task, then run `-Mode Discover`. |
| *The paths file was written on …* | The tool folder was copied from another computer: run `-Mode Discover` on this one. |
| *No collection in the database yet* | Run `-Mode Collect` once (it reads the last 14 days), then schedule it every hour (step 3). |
| *… more than 90 min (Report.MaxDataAgeMinutes) …* at every report | The scheduled collection is not running: check the scheduled task (chapter 8). With a collection every few hours, see *Another rhythm* in step 3. |
| *The report was not sent by e-mail* | The reason follows (server not reachable, certificate not trusted, account refused, STARTTLS not offered). Run `-Mode MailCheck` with the account of the task: it shows the SMTP conversation. |
| *Package folder: … can change …* | The tool runs elevated and an account that is not an administrator can change its folder. Remove that write access ([developer guide, 5.2](ExchangeLogReport-Guide.md#52-lock-down-the-installation-folder)). The run goes on, unless `Security.RequireProtectedFolder` is `$true`. |
| *Package integrity: The publisher root certificate is not trusted on this server …* | The server lacks the root certificate of the publisher. The package was accepted on the owner certificate and the signed file hashes. Install the root certificate, or accept the warning ([developer guide, 5.1](ExchangeLogReport-Guide.md#51-package-integrity)). |
| *Report.DecommissionServers: "…" is not one of the collected servers (Servers). It is ignored.* | A name of the list of servers to remove is not one of your servers: check its spelling. The view *Servers to decommission* shows the others. |
| *… is set to Transport only but its HttpProxy log was written on …* | The server is declared for one job and the logs of the other job show activity. A note, no exit code: change `Functions` if clients use that server (chapter 3, step 1). |
| *Servers[n].Name '…' is an IP address* / *was not found by the last -Mode Discover* | Write the name of the server, not an address, a UNC name or a path, and check its spelling (step 1). |
| *The execution policy of this computer would not let the discovery helper run …* | `-Mode Discover` went on, after checking the owner signature. Avoid the warning: unblock the ZIP before you extract it, or make the owner certificate a trusted publisher ([developer guide, 5.4](ExchangeLogReport-Guide.md#54-the-execution-policy-and-hardened-servers)). |
| *Mail credential file: … inherits the permissions of its folder* | The saved account can be read by other accounts. Save it again: `.\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential 'CONTOSO\svc-elr-mail')`. |
| *… line(s) longer than 8 MB skipped* / *… match(es) of the regular expressions … exceeded the time limit twice …* | Exit code 2. A huge line was not read, or a pattern of the noise rules needed more than 2 seconds for a line, twice (after 10 such timeouts the pattern is dropped for the rest of the collection): [developer guide, 6.3](ExchangeLogReport-Guide.md#63-noise) and Annex A. |

Anything else: [developer guide, Annex A — Troubleshooting](ExchangeLogReport-Guide.md#annex-a--troubleshooting).

<!-- icon: wrench -->
## 11. Database maintenance (rare)

You need this chapter in three cases only: you want a **copy** of an older database in the format of this version without upgrading the original (one collection with this version upgrades the original itself), you want to know what takes space in the database before deciding anything (a read-only audit), or you want to verify its integrity (step 4). Daily use never needs it.

`Database-Storage.cmd` runs the storage commands in the PowerShell of the package. It starts in a few seconds, then works on files that you name. **The original database is never changed or replaced**: every copy is a new file, and every command refuses a destination or an output file that already exists. Without argument it prints the three usual commands.

Before you start:

- Run it between two collections: disable the task *Exchange Log Report - collect* (Task Scheduler, right-click, *Disable*), and enable it again at the end.
- Work on a local disk (`D:\Review` in the examples), never on a network folder or a shortcut, with a short folder path.
- A database that is being written has a second file next to it (`…sqlite-wal`): copy it with `--storage-copy` below, not with a plain file copy, which can miss the last writes.
- Free space: keep three times the size of the database free on that disk. Files named `etilqs_*` left there after a crash are temporary files: delete them.
- Nothing here changes the original database: every command writes a new file and refuses to overwrite one.

### 1 · Measure first (read-only)

```powershell
.\Database-Storage.cmd --storage-audit --database "D:\Review\Source.sqlite"
```

**You should see:** a text report (`.json`) on the screen, with the size of every table, the space really used and the space wasted, and a list of recommendations. With `--output "D:\Review\Source.audit.json"` it is also saved in a file that you keep. Nothing is written to the database.

### 2 · Compact a new copy

```powershell
.\Database-Storage.cmd --storage-copy --database "D:\Review\Source.sqlite" --destination "D:\Review\Compacted.sqlite" --output "D:\Review\Compacted.audit.json" --confirm-copy --vacuum
```

This compacts the copy and keeps its format. No saving is promised. A database that a collection is writing is refused.

**You should see:** a text report (`.json`) that starts with `"success": true` and `"sourceUnchanged": true`; the new file `Compacted.sqlite` and its audit `Compacted.audit.json` are next to the source. If a check fails, the report says `"success": false` with the reason, and nothing is left at the destination.

### 3 · Prepare a copy for this version

```powershell
.\Database-Storage.cmd --storage-copy --database "D:\Review\Source.sqlite" --destination "D:\Review\Optimized.sqlite" --output "D:\Review\Optimized.audit.json" --confirm-copy --migrate --repack --vacuum
```

`--migrate` brings the copy to the format of this version (it accepts a database of any earlier format back to the first one of 2.0), and `--repack` compresses the long texts. The command checks the contents of the copy before it saves the destination, and writes the before and after audits in the `--output` file. On a large database it takes the time of the first collection after an update, plus the recomputation of the result of every stored message; the audit gives the time of each phase. Keep the source and the audits. **The copy cannot be opened by version 3.1 or older**, and neither can a database that a collection of this version has upgraded: that is why the copy is the safe way to try, while the original stays usable by the old version.

**You should see:** the same kind of report as step 2, with `"success": true`; the new file `Optimized.sqlite` and its audit `Optimized.audit.json` are next to the source.

**If a command refuses:** the message names the rule:

- a destination or an output file that already exists;
- a folder that is not a normal local folder;
- a database that a collection is writing;
- a database too old or too new for this version;
- a check of the copy that did not match (nothing is left at the destination).

### 4 · Verify the integrity of a database (optional)

```powershell
.\Database-Storage.cmd --verify-integrity --database "D:\Review\Optimized.sqlite"
```

**You should see:** exit code 0 when every seal of the ledger and every sealed row verifies. Exit code 2 and one sentence per finding otherwise. The command reads the whole database, read-only, at a lower priority: allow minutes on a large one. What the ledger proves and what it does not: [developer guide, 5.6](ExchangeLogReport-Guide.md#56-protecting-the-database).

<!-- icon: book -->
## 12. Read a report in five minutes

You do not need to know Exchange to read the report. The report (and the Portal) has **five views**. Each answers one question, and the page helps you in four ways.

### The five views

The header holds one tile for each view: the **doors**. Click a door to open its view; the open view is the filled tile. Under the header, a row of tabs shows the sub-views of the open view.

| View | The question it answers | What is in it |
|---|---|---|
| **Mail flow** | *Is the mail moving?* | The overview says what was late, refused, deferred, under back pressure, and the highest queue. Then **Mail statistics** (volumes, delays, connectors, TLS, domains), **Messages** (one message and its route), **SMTP clients** (who sends mail) and **Queues over time**. |
| **Client access** | *Can the users work?* | The overview says which sessions failed or were slow. Then **Protocol statistics**, **Client sessions**, **Failed and slow requests**, **Users and devices**, **Operations** and **Authentication**. |
| **Usage** | *Which servers are really used, and who still signs in the old way?* | The server cards, **Trends** week by week, and **Modern against legacy authentication**. |
| **Health** | *How did the servers hold up, and how full are the databases?* | **Hour by hour** and **Counters** (from the performance counters, [chapter 13](#13-server-health-performance-counters-optional)), **Databases** (size, growth, free space) and **What the data covers**. |
| **Servers to decommission** | *Can this server be removed?* | One block for each server that you listed in `Report.DecommissionServers`. This view does not exist when the list is empty. |

![The Mail flow overview of a Detailed report: the five doors in the header, the scope bar with the period, the server and the user, the summary in words, then the tiles that say where they lead and one line for each server (generated demonstration logs)](images/views-mail-flow.png)

A Usage report holds the overviews, the statistics and the servers; a Detailed report and the Portal add the lists with one row for each session, request or message. A tile that leads to a list that a Usage report does not hold opens the aggregate of the same question instead. The report of an Edge Transport server has its own two views: [The Edge Transport report](#the-edge-transport-report), below.

### Four ways the page helps you

```steps
Read the summary | The panel **What this report says** has one sentence for each view, in words: what needs attention, with no figure (the figures are on the doors and the tiles). Each fact is a link: click it. In the Portal the panel is folded and is called **What this selection says**.
Follow the reading order | The panel **How to read this report** has four steps (below). It is open the first time you open a report in a browser and closed afterwards. The **Help** button in the header opens it again.
Check what the data covers | **Health**, **What the data covers** has one line for each server and kind of log, over the period you asked for. A gap is a time without any log line. Read it before you read an absence as *not used*.
Look up a word | A word with a dotted line has an explanation: point at it, or press Tab to reach it. The **Glossary** button lists every word; the chapter *Words of the report*, below, is the same list.
```

**The four reading steps** are the ones of the panel *How to read this report*:

1. **Start with the servers.** Usage: one card for each server, with a verdict: *In use*, *Client access only*, *No real usage*. Probes are already removed.
2. **Then the accounts.** Client access, Users and devices: one row for each account. Click an account: its devices, then what each device did, in order.
3. **Then the mail.** Mail flow: the overview says what was late, refused or deferred. Mail statistics gives volumes and delays, SMTP clients the machines that send mail, Messages one message and its route.
4. **Follow one problem.** A red pill is a failure. Click the row, read its timeline from the oldest step, and click a red step to find its raw log lines.

> [!NOTE]
> The first and last line of the data are not the period you asked for. The report says both: the period at the top of the page, and under *What the data covers* the days that have data. If a part of the period has no data, the sentence *What was read* says how many days.

### The scope bar, chips and Back

The **scope bar** under the header holds the period, the server and the user, and applies to every view. In the Portal the period is the day bar (chapter 6).

A click on a tile, a link in the summary or a link in a dialog opens a list **already filtered**. The filter is never hidden: it is a **chip** with a cross, and the line above the list names it (for example *Deferrals > 0*). Click the cross to remove it. After any jump, the button **Back to** (with the name of the place) returns you to where you were, with your search and your filters.

Some blocks are **folded** so that the first screen stays short: a line with a title and a short summary. Click it to open it. A link that points to a folded block opens it.

![A list opened from a tile: the chip with its cross, the line that names the filter, and the first rows (generated demonstration logs)](images/scope-chip.png)

### Around this session, user, message or SMTP client

The dialog of a row ends with a block **Around this...**: links to the other views for the same thing. For a message: the health of the server at the minute of the message (when its counters are collected), the queues of the server at that hour, the other messages on the server that hour, and the messages of the same sender. For a user: the sessions of this user, the messages that this address sent, and the comparison of modern and legacy authentication. For a server: one button for each view. Each link opens a list with its filter as a chip, and Back returns to the dialog's place.

![The end of a message dialog, the block Around this message: links to the queues of the server at that hour, to its health and to the other views of the same message (generated demonstration logs)](images/dialog-around-message.png)

### Mail flow

The overview has five tiles, and each says where it leads: messages **slower than 5 minutes** (the tile says its limit), messages **refused, not delivered or pending**, messages **deferred** (opens **Messages** filtered on `Deferrals > 0`, most deferred first, in Detailed reports and the Portal; in a Usage report it opens **Queues over time › Pressure indicators**), servers under **back pressure**, and the **highest queue**. *Deferred* means the server could not deliver the message yet and will try again; the column **Deferrals** of Messages says how many times, and a message that was delayed and then delivered stays *Delivered*. *Back pressure* is the state in which a server slows down or refuses mail because it is short of memory, disk or queue room.

In **Queues over time**, each server has a card, and the card of the server in focus is open first. A folded block, **Queue database (mail.que)**, shows the size of the transport queue database and the free space of its volume at each collection. The pill of the card says whether its queue figures are *Measured* or an *Estimate*. When performance counters are collected, back pressure is measured by Exchange itself (*Backpressure: Current Sustained Time*, which reports pressure lasting more than about 5 minutes): an hour is shown as *Measured* when that counter exceeded 0, and *Estimated* from `452 4.3.1` answers when the counter stayed 0 — never both in the same hour.

![Queues over time: a server card with the size of mail.que and the free space of its volume, the pill and the back pressure (generated demonstration logs)](images/queues-mail-que.png)

![Messages sorted by the column Deferrals, most first, with the column visible at the right of the list (generated demonstration logs)](images/messages-deferrals.png)

### Client access

![The Client access overview: the tiles that say where they lead, the client requests for each hour and the protocols in use (generated demonstration logs)](images/views-client-access.png)

The overview has tiles for the **sessions with failures**, the **slow sessions**, the **unresolved failures** (a failure that no later success of the same user followed), the **failed requests** and the **slow requests**; each opens the list behind it. **Protocol statistics** has one card for each protocol, with the latency that the clients see (what the logs record, not the server alone). **Client sessions** and **Users and devices** are the lists of chapter 5.

### Usage

![The Usage overview: three tiles, then one card for each server (generated demonstration logs)](images/views-usage.png)

The three tiles are **Real users**, **Users on legacy authentication** and **Users on old protocols**. *Legacy authentication* means Kerberos, NTLM or Negotiate (Windows authentication) and Basic (a password with every request). *Modern* means OAuth, a token. **Trends** shows, week by week, the real users of each server, the requests and the messages from the usage already kept: a week that the data covers in part is marked partial. **Modern against legacy authentication** shows who still signs in the old way, with Basic in orange, and the trend over the weeks (chapter 4, step 6).

![Trends: the real users of each server, week by week (generated demonstration logs)](images/usage-trends.png)

![Modern against legacy authentication: the users on each, the legacy users cut into Kerberos, NTLM or Negotiate and Basic, and one bar for each protocol (generated demonstration logs)](images/usage-modern-legacy.png)

### Health

![The Health overview: the servers within their thresholds, the counters over a threshold, and the hours over a threshold for each server and day (generated demonstration logs)](images/views-health.png)

**Hour by hour** shows one line for each server and one square for each hour: the worst state of its counters in that hour. Click a square to read that server at that hour, minute by minute, with the limit that Microsoft publishes for each counter, and what happened on it in that hour (sessions, requests, messages, queues). A server that collects no counter says so: *No performance counter is collected on this server*; the other parts of the view still work ([chapter 13](#13-server-health-performance-counters-optional)).

![Hour by hour: a line for each server and a square for each hour, and the server at its worst hour, minute by minute (generated demonstration logs)](images/health-hour-by-hour.png)

**Databases** needs no counter. For each database it shows the size of its file, its growth for a week, the free space of its volume and of the volume of its logs, and an estimate of the **time left before the volume is full**. The state **Low free space** marks a database whose volume has little room left (the limit is a setting: [developer guide, 6.4](ExchangeLogReport-Guide.md#64-collection-storage-report-logging)).

> [!NOTE]
> **The time left is an estimate.** It needs several days of readings, and it counts only the databases on the volume: other files on that disk, such as logs or backups, fill it too. It says *more than a year* when the volume is far from full, and it says nothing when the volume does not grow or has not been read lately. Use it to decide when to look, not when to act. The exact rules are in the [developer guide, 6.2](ExchangeLogReport-Guide.md#62-sources).

![Databases: the size, the growth, the free space and the time left of each database, with the curve of one of them (generated demonstration logs)](images/health-databases.png)

### Servers to decommission

![Servers to decommission: for each listed server, the state Ready, Not ready or Not proven, and the three lines Client access, SMTP and Logs (generated demonstration logs)](images/views-decommission.png)

For each server that you listed, the view asks two questions and answers each one on its own: *is client access still used?* and *is SMTP still used?* A third line says whether the logs cover the whole period. The state is **Ready** only when both are clear and the logs cover the period; **Not ready** when one is still used (the line says which); **Not proven** when both are clear but the evidence has a gap. Under each server, a folded list names **who and what still uses it**. **Ready is evidence, not an authorisation:** read the warning of chapter 4, step 6, before you act.

When a list is empty, the page says why: the filters that are on, the days the details are kept, or that nothing was collected for the server (check with `-Mode Status`).

### The Edge Transport report

An Edge Transport server has no client access and no mailbox databases. When every server of a report is an Edge Transport server, the report has **two views** built for the perimeter (plus **Servers to decommission** when you list an Edge server in `Report.DecommissionServers`):

- **Mail flow**:
  - Six tiles: **Received from the Internet**, **Sent to the Internet**, **Refused during SMTP** (shown in a neutral tone: refusing unwanted mail is normal on a perimeter server), **Deferred** (opens **Messages** filtered on `Deferrals > 0`, most deferred first, in Detailed reports and the Portal; in a Usage report it opens **SMTP destinations**, most deferred first), **Slower than 5 min** (from arrival on the Edge to hand-over) and **Back pressure**.
  - **By server** (received, refused, sent, message failures, active days and last activity) and **Activity by day** (received from the Internet against sent to the Internet).
  - **Mail statistics** puts the perimeter blocks first (**At the perimeter**: *Why mail was refused or deferred* with a **Refused by** column naming the filter or connector when the SMTP answer says so, *TLS*, *Top sending hosts*, *Top destinations*, *By server and connector*), followed by **The messages** (*Top domains*, *Delivery time*, *Message size*).
  - **Messages** (in Detailed reports and the Portal), **SMTP clients** and **SMTP destinations** (both with a **Side** column in the grid telling *Internet* from *Your organization*), and **Queues over time**. When performance counters are collected on the Edge, they feed the measured queue history (with the precedence: queue log, then performance counters, then the daily performance log — never mixed in one hour).
- **Health**:
  - **Overview** with six Edge tiles (*Servers within thresholds*, *Counters over a threshold*, *Processor*, *Memory in use*, *Slowest disk writes*, and *Least free space, queue database volume*, which opens that server's queue database in Mail flow), **Hour by hour**, **Counters** (the transport and machine counters of the Edge role, with 16 published Microsoft thresholds) and **What the data covers**. There is no **Databases** tab.

![Edge Transport report — Mail flow overview: six perimeter tiles, By server and Activity by day (generated demonstration logs)](images/edge-mail-flow.png)

![Edge Transport report — Health overview: six Edge tiles including the queue database volume free space, and hours over a threshold per day (generated demonstration logs)](images/edge-health.png)

- **Servers to decommission.** When an Edge Transport server is listed in `Report.DecommissionServers`, its block asks two perimeter questions instead of client access: **Mail from the Internet** and **Mail from your organization**, plus **Logs**.
- **Mixed organisation (Mailbox and Edge servers together).** The report stays in the Mailbox layout: Edge servers appear in **Mail flow** and **Health**, are omitted from **Client access** and **Usage**, and get **SMTP destinations**.
- **The Portal** adopts the Edge structure automatically when the database holds only Edge Transport servers; the User filter is omitted from the scope bar.

<!-- icon: gear -->
## 13. Server health: performance counters (optional)

**You can skip this chapter.** The tool works without it. Do it when you want the **Health** view to show your servers hour by hour: the processor, the disks, the latency of the mailbox databases, the time to sign in.

### What it adds

- **Health, hour by hour.** One line per server and one square per hour; click a square to see that server at that hour, minute by minute, with its counters and the limit that Microsoft publishes for them where there is one.
- **Measured back pressure.** Back pressure is the state in which Exchange slows down or refuses mail because a server is short of memory, disk or queue room. Without counters, the report *estimates* it from `452 4.3.1` answers in the logs and says so. With counters, Exchange reports sustained back pressure lasting more than about 5 minutes (*Backpressure: Current Sustained Time*): an hour is shown as *Measured* when that counter exceeded 0, and *Estimated* from `452 4.3.1` answers when the counter stayed 0. An hour never shows both.
- **Measured queues on Edge Transport.** On an Edge Transport server (which writes no queue log), the performance counters also feed the measured queue history in **Queues over time**.

Without counters, everything else works: the Health view still shows the size and the free space of the databases ([chapter 12](#12-read-a-report-in-five-minutes)), and says on each server that no counter is collected there.

### What it is, in plain words

The counters are the numbers that Windows and Exchange keep about themselves. Windows can write them to a file at regular intervals with a **data collector set**, the engine of Performance Monitor (`perfmon`). Nothing is installed: that part of Windows is already on every server.

- **The tool creates nothing on a server, and does not call the server.** It prints a text, you paste it once on each Exchange server, with your own administrator account. That is the only change made on the server, and you make it.
- **The tool only reads the files** that the set writes, through the administrative share of the server, the way it reads the logs. Nothing of this tool runs on the server, no program is added, no port is opened, no account or password is stored.
- **The set runs as the local system account of the server**, takes one sample a minute and writes CSV files in `%SystemRoot%\Logs\ExchangeLogReport`.
- **It limits itself.** Windows keeps three days of files and a small fixed amount of space, whatever the tool does (the figures are in the [developer guide, 6.2](ExchangeLogReport-Guide.md#62-sources)). The files are text: you can open one.

### 1 · Print the blocks

*On EXCH01 · your administrator account · 1 minute*

**Do:** print the text to paste.

```powershell
.\Run-Collector.cmd -Mode Status -CounterSetCommands
```

**You should see:** the servers of your configuration with their role (a server whose role is not set is taken as a Mailbox server; an Edge Transport server is told apart by the `Role = 'Edge'` of its `Servers` line or by `-Mode Discover`), then the blocks, then three next steps. The command contacts no server, opens no database and changes nothing.

### 2 · Paste them on each server

*On each Exchange server itself · your administrator account · 5 minutes per server*

**Do:** open **Windows PowerShell as administrator on the Exchange server itself** (not through a remote session) and paste one block at a time, in this order. Read what each one prints.

| Block | What it does |
|---|---|
| **Create** | Creates the set `ExchangeLogReport-Counters` and prints `Created`. If a set of that name exists, it prints `Exists, left unchanged`: it never changes a set that exists. It does not start the set: the first run begins at the next full hour of the server. |
| **Check** | Says whether the set exists, the state of its task and what the folder of the runs holds. It changes nothing. |
| **Remove, step 1** | Stops and deletes the set. The files already written stay. |
| **Remove, step 2** | Deletes the folder of the runs. It runs only when the set is gone, and does nothing if the folder holds anything but run folders. A second step on purpose: the files are your history. |

**You should see:** `Created` and a line `Registered:` that says the set is the one that was written. Then paste **Check**.

**If not:** an `Error 0x…` with a code, or a refusal that names its reason (a link where the folder should be, a folder that another account could change). Nothing was created. A server where an application-control policy only lets approved programs run must allow `logman.exe` for the one time you paste Create ([developer guide, 6.2](ExchangeLogReport-Guide.md#62-sources)).

### 3 · Switch the counters on

*On EXCH01 · your administrator account · 1 minute*

**Do:** on the **Collection** screen of the setup console, in the group *Health and capacity*, switch on the counters of the server. Or, in the configuration file, set `Sources.PerformanceCounters = $true`. A second switch, `Sources.PerformanceCounterDatabases` (on by default, used only when the first is on), keeps or leaves out the counters of each mailbox database.

**You should see:** after the next full hour of the servers and the next collection, `-Mode Status` shows for each server the age of its newest sample. In the first hour after Create, the collection says that there is no counter folder yet: that is expected, because Windows creates the folder at the first run.

### What Windows creates, where, and how to see it

| What | Where |
|---|---|
| The data collector set | `ExchangeLogReport-Counters`, in Performance Monitor (`perfmon`), under *Data Collector Sets*, *User Defined*. |
| Its scheduled task | Windows keeps a set as a hidden task, `\Microsoft\Windows\PLA\ExchangeLogReport-Counters`, **owned by Windows**. The tool never edits it. The only task the tool itself creates is its collection task, on the collecting machine. |
| The files | `%SystemRoot%\Logs\ExchangeLogReport\<SERVER>_<date>-<number>\counters.csv`, one folder per run. |
| Entries in the event log | The runs write a few entries every hour in the log of the collector sets, `Microsoft-Windows-Diagnosis-PLA/Operational`. A counter that a server does not have adds an entry at each start and never makes the creation fail. |

> [!WARNING]
> **Never put anything else in `%SystemRoot%\Logs\ExchangeLogReport`.** Windows deletes any folder of it, the oldest first, and it follows a link out of the folder to delete what is behind it. The blocks protect you: Create and Remove step 2 refuse to go on when the folder is a link or holds something that is not a run folder, and Check says so.

**For your security team.** The set runs under the local system account of the server. The Create block writes its definition in a new folder of `%SystemRoot%\Logs` that only SYSTEM, the administrators and TrustedInstaller can write, checks the permissions of that folder, hands the definition to `logman.exe` of the Windows folder, compares what Windows registered with what it wrote, and removes the folder. It uses only programs of Windows (`logman.exe`, and `cmd.exe` for Remove step 2), which are not signed by the owner of this tool and are not in its signed manifest. The new scheduled task is a hidden system task: tell the people who watch the servers before you create it, because a security product can raise an alert for it. The tool reads the files through `ADMIN$` with the same account and the same SMB signing as for the logs ([developer guide, 4.3](ExchangeLogReport-Guide.md#43-network-protection)).

**Servers in another language.** The definition is the same everywhere and uses the English names of the counters, which Windows accepts on a server in any language. The header of the files is written in the language of the server, and the tool reads it by itself. The messages of the blocks are in English. On a server that was installed in English and switched to another language, two `ASP.NET` counters do not exist: they give no column, and everything else is collected.

**How much room the counters take** in the database, and how the collection reads the files late or after a restart: [developer guide, 6.2](ExchangeLogReport-Guide.md#62-sources).

**Remove it.** Paste *Remove, step 1*, then *Remove, step 2* on each server, and set `Sources.PerformanceCounters` back to `$false`. What the database already holds stays until its retention removes it.

<!-- words-of-the-report -->
