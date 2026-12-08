#Requires -Version 7.4
<#
.SYNOPSIS
    Exchange Log Report - setup console, the window.

.DESCRIPTION
    Dot-sourced by the entry script of the setup console, after the module, Setup.Config.ps1 and Setup.Model.ps1. The only file of the console that loads WPF. It shows
    what the model returns and calls the model for everything else: it has no rule of its own.

    The frame of the window and its styles are templates\Setup.Gui.xaml, read once from the bytes that the signed manifest lists (Read-SetupVerifiedFile) and loaded from
    that buffer, never from a path. The pages are built here, control by control, and every string the window shows is in one table (SetupGuiText). A value that comes from
    data is only ever assigned to a text property, after ConvertTo-SetupShown: no inline, no link, no binding path and no converter is made from it.

    Look: the house look of the other consoles (Mailbox Message Report): the Fluent theme of WPF (light or dark as Windows, or as chosen), cards of radius 8, Segoe UI
    Variable Text 14, the accent #B11F4B (#FD8EA1 in the dark theme), Segoe Fluent Icons for the glyphs, the dialogs and messages in the window itself. In Windows high
    contrast the classic WPF theme and the colours of the system are used instead.

    Functions
      Initialize-SetupGuiTheme, Set-SetupGuiTheme   WPF, the theme, the brushes
      New-SetupWindow                               the window for a model, not shown
      Show-SetupWindow                              shows it and returns when it is closed
      Show-SetupScreen                              one screen
      Find-SetupControl                             a control of the page by its automation id (the tests, the accessibility tools)

.NOTES
    Author  : Nicolas Fabert
    Version : 3.3.1
#>

$script:SetupGui = $null
$script:SetupGuiAssemblies = 'WindowsBase', 'PresentationCore', 'PresentationFramework', 'System.Xaml'
$script:SetupGuiXaml = 'templates\Setup.Gui.xaml'
$script:SetupGuiGuide = 'docs\ExchangeLogReport-UserGuide.html'
$script:SetupGuiWide = 980

# Every string that the window shows. A key is used with Get-SetupText; {0} and {1} are filled by the caller. Words are plain: no key name in the main text.
$script:SetupGuiText = @{
    'title' = 'Exchange Log Report setup'
    'eyebrow' = 'EXCHANGE SERVER SE LOG REPORT'
    'header' = 'Setup'
    'subtitle' = 'Set up the collection once, or change the configuration. The console tells you what happens next. It never makes reports.'
    'demo.banner' = 'DEMONSTRATION. Every name and number on this screen is made up. Nothing is read from this computer, nothing is written and no command is started.'
    'theme.label' = 'Theme'
    'theme.system' = 'System'
    'theme.light' = 'Light'
    'theme.dark' = 'Dark'
    'theme.contrast' = 'High contrast'
    'version' = 'v{0}'
    'button.back' = '_Back'
    'button.continue' = '_Continue'
    'button.start' = '_Start'
    'button.skip' = '_Skip'
    'button.save' = '_Save the configuration'
    'button.close' = '_Close'
    'button.copy' = 'Copy'
    'button.cancel' = 'Cancel'
    'button.ok' = 'OK'
    'button.add' = 'Add'
    'button.remove' = 'Remove'
    'button.change' = 'Change'
    'button.restart' = 'Restart as administrator'
    'button.check.access' = 'Check access to the folders'
    'button.discover' = 'Find the servers with Discover...'
    'button.discover.run' = 'Run Discover'
    'button.add.found' = 'Add the missing servers'
    'button.reread' = 'Read the file again'
    'button.keep.mine' = 'Keep mine'
    'button.keep.theirs' = 'Keep the file'
    'button.choose' = 'Use these choices'
    'step.context.first' = 'First setup, step {0} of {1}'
    'step.context.edit' = 'Editing the configuration'
    'step.context.saved' = 'Saved'
    'step.context.start' = 'Start'
    'screen.Check' = 'Check'
    'screen.Servers' = 'Servers'
    'screen.Roles' = 'What they do'
    'screen.Collection' = 'Collection'
    'screen.Storage' = 'Storage'
    'screen.Schedule' = 'Schedule'
    'screen.Mail' = 'E-mail'
    'screen.Review' = 'Review'
    'footer.choose' = 'Choose what you want to do.'
    'footer.saved' = 'The configuration is saved.'
    'footer.nothing' = 'Nothing is written until the Review screen.'
    'footer.changes' = '{0} to change. Nothing is written until the Review screen.'
    'footer.readonly' = 'Read-only: restart as administrator to save.'

    'home.card' = 'What do you want to do?'
    'home.lead' = 'This console is for setting up and for editing the configuration. It does not make reports and does not browse the data.'
    'home.first.title' = 'Set up for the first time'
    'home.first.text' = 'A guided path of eight short screens, from the unpacked folder to a collection that runs every hour. Nothing is written to the configuration before the last screen.'
    'home.edit.title' = 'Change the configuration'
    'home.edit.text' = 'Reads the configuration file as it is today. Change only what you need: the comments of the file and the settings this console does not edit stay as they are.'
    'home.boundary' = 'The console writes the configuration file and nothing else. Every next step is an existing command, shown in full, that the window starts for you or that you can run yourself.'
    'home.later' = 'To read a report, use Run-Collector.cmd. To browse the data in your browser, use Start-Portal.cmd. Both keep working while this window is closed.'
    'home.guide' = 'The user guide is the file {0} in the package folder (chapter 3 is about this console).'
    'home.busy' = 'Another setup console is open on this package folder. This one is read-only: you can look and check, nothing can be saved or started. Close the other one to work here.'
    'review.busy' = 'Another setup console is open on this package folder: this one is read-only.'
    'footer.busy' = 'Read-only: another setup console is open on this folder.'
    'home.readonly' = 'Read-only start. Restart as administrator to save, find servers or create tasks.'
    'home.unreadable' = 'The configuration file cannot be read, so nothing can be changed. {0}'

    'check.first.title' = 'Is this computer ready?'
    'check.first.lead' = 'Quick checks. They only read; nothing is changed.'
    'check.edit.title' = 'The setup today'
    'check.edit.lead' = 'What the console found. The areas below open the screens of the guided path.'
    'check.area.title' = 'Your configuration'
    'check.area.servers' = 'Servers'
    'check.area.collection' = 'Collection'
    'check.area.storage' = 'Storage'
    'check.area.schedule' = 'Schedule'
    'check.area.mail' = 'E-mail'
    'check.area.servers.text' = '{0}: {1} with mail flow and client access, {2} mail flow only, {3} client access only'
    'check.area.collection.text' = '{0} of {1} sources on'
    'check.area.storage.text' = '{0} days of usage, {1} days of detail, time zone {2}'
    'check.area.schedule.text' = 'Collection every hour{0}'
    'check.area.mail.on' = 'On, through {0}'
    'check.area.mail.off' = 'Off'
    'check.kept' = 'Also in the file and not edited here: {0}. They are kept exactly as they are.'
    'check.unknown' = 'Not known to this console, kept as they are: {0}.'

    'servers.card' = 'Your Exchange servers'
    'servers.lead' = 'The servers whose logs are read. One database and one report hold them all.'
    'servers.none' = 'No server yet. The two example servers of the delivered file are replaced by what you add here.'
    'servers.col.server' = 'Server'
    'servers.col.kind' = 'Kind'
    'servers.col.access' = 'Access'
    'servers.placeholder' = 'Server name, for example EX-MBX-05'
    'servers.hint' = 'Write host names, one per server. The logs are read through \\<name>\C$, so your account must administer each one.'
    'servers.access.hint' = 'Reads folder names only, one server at a time.'
    'servers.access.unchecked' = 'Not checked'
    'servers.access.ok' = 'Log folders readable'
    'servers.access.problem' = 'Not readable'
    'servers.access.running' = 'Checking...'
    'servers.found' = 'Discover found {0} mailbox servers and located their log folders.'
    'servers.discover.card' = 'Not sure of the list?'
    'servers.discover.hint' = 'Asks Exchange for every mailbox server and for the real log folders (moved logs, other drives). It changes nothing on Exchange.'
    'servers.discover.off' = 'Turned off: not running as administrator.'
    'servers.locked' = 'The servers of the file cannot be changed here. {0}'

    'roles.info' = 'Exchange Server SE has no separate client access role: every Mailbox server can do both. This choice says what you use each server for, for example a server that is not behind your load balancer, or that no longer handles mail. If you are not sure, keep both: nothing is lost.'
    'roles.both' = 'Mail flow and client access'
    'roles.both.text' = 'The default'
    'roles.transport' = 'Mail flow only'
    'roles.transport.text' = 'SMTP, tracking, queues'
    'roles.client' = 'Client access only'
    'roles.client.text' = 'Outlook, ActiveSync, web'
    'roles.reads.both' = 'Reads everything that is switched on. This is what the tool did before.'
    'roles.reads.transport' = 'Reads: SMTP logs, message tracking, queues, mail.que size, counters. Not read: HttpProxy, IIS, MAPI, ActiveSync, EWS. In the reports: appears in Mail flow and Health; Client access and Usage say "not collected on this server".'
    'roles.reads.client' = 'Reads: HttpProxy, IIS, MAPI, ActiveSync, EWS, counters. Not read: SMTP logs, message tracking, queues, mail.que. In the reports: appears in Client access, Usage and Health; Mail flow does not list it.'
    'roles.reads.decommission' = 'Both client access and SMTP are read for this server, because "ready to remove" needs proof about both.'
    'roles.decommission' = 'This server will be removed or migrated'
    'roles.decommission.text' = 'Adds the Servers to decommission view to the reports.'
    'roles.tag.decommission' = 'to decommission'
    'roles.edge' = 'An Edge Transport server does mail flow only; it cannot be changed here.'
    'roles.edge.note' = 'An Edge Transport server is detected by Discover and shown as Edge: mail flow only, not changeable here.'

    'collection.info' = 'Everything useful is on. Switch off what you do not need: each switch says what the reports lose. A source that does not apply to a server (see the previous screen) is skipped on it without any warning.'
    'collection.group.mail' = 'Mail flow'
    'collection.group.client' = 'Client access'
    'collection.group.health' = 'Health and capacity'
    'collection.new' = 'new in 3.3'
    'collection.off' = 'If off: {0}'
    'collection.needs' = 'Needs the {0} as well: it is off.'
    'collection.everywhere' = 'Read on every server.'
    'collection.some' = 'Read on {0} of {1}: {2}.'
    'collection.none' = 'Read on none of the servers.'
    'collection.detail' = 'Detail kept'
    'collection.views' = 'Your reports will show'
    'collection.views.lead' = 'Updated as you switch things on and off.'
    'collection.state.ok' = 'Complete'
    'collection.state.warn' = 'Partly'
    'collection.state.crit' = 'Empty'
    'collection.state.idle' = 'Not shown'
    'collection.override' = 'Different for one server...'
    'collection.override.server' = 'Server'
    'collection.override.hint' = 'A choice here wins over the general one, for this server only.'
    'collection.override.default' = 'As for all servers'
    'collection.override.on' = 'On'
    'collection.override.off' = 'Off'

    'storage.history' = 'How long is the history kept?'
    'storage.history.lead' = 'A longer history needs more disk space. The size is not guessed here: after a few days the Status command shows what the database really weighs.'
    'storage.preset.short' = 'Short'
    'storage.preset.short.text' = '30 days of usage, 7 days of detail'
    'storage.preset.standard' = 'Standard'
    'storage.preset.standard.text' = '60 days of usage, 14 days of detail'
    'storage.preset.long' = 'Long'
    'storage.preset.long.text' = '180 days of usage, 14 days of detail'
    'storage.preset.custom' = 'Custom'
    'storage.preset.custom.text' = 'Choose each number'
    'storage.ret' = 'Days of usage'
    'storage.ret.hint' = 'Daily usage, SMTP and tracking. 1 to 3650.'
    'storage.det' = 'Days of detail'
    'storage.det.hint' = 'Failed requests, sessions, transcripts. Not more than usage.'
    'storage.qdet' = 'Fine queue figures'
    'storage.qdet.hint' = '5-minute figures. Not more than hourly.'
    'storage.q' = 'Hourly queue figures'
    'storage.q.hint' = 'Hourly figures. 1 to 3650.'
    'storage.where' = 'Where the data goes'
    'storage.db' = 'Database'
    'storage.db.hint' = 'Relative paths start in the tool folder. Choose a volume with room that Exchange and the system do not use. {0}'
    'storage.out' = 'Reports folder'
    'storage.out.hint' = 'One sub-folder per report.'
    'storage.low' = 'When the volume of the database is low'
    'storage.action.warn' = 'Warn and go on'
    'storage.action.stop' = 'Stop the run'
    'storage.action.off' = 'Do not check'
    'storage.minfree' = 'Minimum free space (MB)'
    'storage.minfree.hint' = '0 to 104857600. Below it a run warns, stops or does not check, as chosen above.'
    'storage.zone' = 'Time zone'
    'storage.zone.hint' = 'The days and hours of every report follow this zone. This computer uses {0}.'
    'storage.reports' = 'Reports'
    'storage.type' = 'Report made by default'
    'storage.type.usage' = 'Usage'
    'storage.type.usage.text' = 'Which servers are really used, by whom.'
    'storage.type.detailed' = 'Detailed'
    'storage.type.detailed.text' = 'Adds sessions, failures, messages and SMTP transcripts.'
    'storage.files' = 'Files'

    'schedule.card' = 'When does it run?'
    'schedule.lead' = 'There is no other task. The performance counters of Health use a Windows collector set, not a task of this tool.'
    'schedule.collect' = 'Collection, every hour'
    'schedule.collect.text' = 'Reads the new log lines. The only task that is required: without it there is no data.'
    'schedule.daily' = 'Daily report, every day at 07:00'
    'schedule.daily.text' = 'The last 24 hours, Detailed report, written to the reports folder.'
    'schedule.monthly' = 'Monthly report, the 1st at 07:00'
    'schedule.monthly.text' = 'The previous month, Usage report.'
    'schedule.state.created' = 'Created'
    'schedule.state.created.rhythm' = 'Created, {0}'
    'schedule.state.notcreated' = 'Not created yet'
    'schedule.state.unknown' = 'Not read'
    'schedule.state.unreadable' = 'Cannot be read'
    'schedule.hint' = 'The tasks run as SYSTEM through Run-Collector.cmd. They are created on the last screen by the existing command, in a window run as administrator: this console never creates a task itself. A task that already exists is never changed.'
    'schedule.rhythm' = 'Every hour is the recommended rhythm. For another one (every 2 hours, once a day), use the command line:'
    'schedule.notadmin' = 'Not running as administrator: you can choose here, but the tasks can only be created from an administrator window.'
    'schedule.first' = 'The first collection'
    'schedule.days' = 'Days of logs read the first time'
    'schedule.days.hint' = 'Exchange itself keeps only about the last days of its logs. The first collection is the only long one: a few minutes for a few servers, a lot of memory for many. The hourly ones take seconds.'

    'mail.card' = 'Send the reports by e-mail?'
    'mail.on' = 'Send every report by e-mail'
    'mail.on.text' = 'Optional. Off in the delivered file.'
    'mail.off.hint' = 'Off: the reports are only written to the reports folder. You can turn it on later.'
    'mail.server' = 'SMTP server'
    'mail.server.hint' = 'A name, not an address.'
    'mail.port' = 'Port'
    'mail.encryption' = 'Encryption'
    'mail.enc.none' = 'None'
    'mail.enc.starttls' = 'STARTTLS'
    'mail.enc.tls' = 'TLS'
    'mail.auth' = 'Sign-in to the SMTP server'
    'mail.auth.anonymous' = 'None'
    'mail.auth.basic' = 'Account and password'
    'mail.auth.kerberos' = 'Kerberos'
    'mail.account' = 'Account'
    'mail.password' = 'Password'
    'mail.password.hint' = 'The password is stored encrypted for this computer, in its own file, by the same code as -Mode MailCheck -Credential. It does not appear in the Review screen, in the file or in the logs. It is kept in this box only until you save.'
    'mail.from' = 'From'
    'mail.to' = 'To (one address per line)'
    'mail.attach' = 'What is attached'
    'mail.attach.html' = 'The HTML report'
    'mail.attach.zip' = 'Every file, zipped'
    'mail.attach.none' = 'Nothing'
    'mail.hint' = 'The certificate of the server is checked. Other mail settings (pinned certificate, minimum TLS, allowed recipient domains, subject) are not edited here: they stay in the file as they are.'
    'mail.test' = 'The test message is sent from the last screen, after the configuration is saved: the test reads the saved file.'

    'review.short' = 'In short'
    'review.short.lead' = 'The whole setup in plain words.'
    'review.before' = 'Before anything is written'
    'review.before.lead' = 'This is everything that will change in the file. Nothing has been written yet.'
    'review.none' = 'Nothing changes: the file already holds these settings.'
    'review.col.setting' = 'Setting'
    'review.col.now' = 'Now in the file'
    'review.col.will' = 'Will be'
    'review.notwritten' = 'Not written because it only repeats the default: {0}.'
    'review.ack' = 'I have read what will be written.'
    'review.ack.text' = '{0}. The Save button stays grey until this box is ticked.'
    'review.module' = 'What the module says'
    'review.module.ok' = 'Accepted. The module read these settings: {0}, {1}.'
    'review.module.back' = 'The configuration is checked by the same code that checks it at every run. Go back to the screen named above.'
    'review.where' = 'Where it is written'
    'review.where.text' = 'First a copy of the current file is kept in config\backup\ (the last ten are kept). The new file is written next to it and put in place in one step. The file is read again and checked before the window says it is saved.'
    'review.kept' = 'Kept as they are: every comment, Noise, Security, Logging, {0}and every key not listed on the left.'
    'review.kept.unknown' = 'the keys this console does not know ({0}), '
    'review.comments' = 'Comments written inside the list of servers or of recipients are lost when that list is written again.'
    'review.nothing.else' = 'Nothing else is written: no database, no task, no credential except the e-mail account if you gave one.'
    'review.readonly' = 'Not running as administrator: the file cannot be written.'
    'review.writable' = 'An account that is not an administrator can change the package folder: saving is turned off until only administrators and SYSTEM can.'
    'review.demo' = 'This is a demonstration: Save only shows the next steps.'
    'review.rollback' = 'A 3.2 package would refuse this file: {0}'

    'start.saved' = 'The configuration file is saved, and that is all this console wrote. Every step below is an existing command, shown in full: the window starts it for you, or you copy it and run it yourself in an administrator window, in the tool folder. The collection does not run until these steps are done.'
    'start.saved.backup' = 'A copy of the previous file is in {0}.'
    'start.card' = 'Next steps'
    'start.lead' = 'In this order. You can close this window at any point.'
    'start.later' = 'Later: Run-Collector.cmd makes reports, Start-Portal.cmd browses the data, and this console changes the configuration again.'
    'start.running' = 'Running...'
    'start.window' = 'A window opened. Come back here when it has finished, then run the check below to see the result.'
    'start.started' = 'Started'
    'dialog.save.refused' = 'The configuration was not saved'
    'start.exit' = 'Finished, exit code {0}.'
    'start.failed' = 'Not started: {0}'
    'start.credential.ok' = 'The e-mail account is saved for this computer.'
    'start.credential.failed' = 'The configuration is saved, but the e-mail password was not: {0}'
    'start.off' = 'Turned off: not running as administrator.'
    'start.done' = 'Done'

    'dialog.uac.title' = 'Restart as administrator'
    'dialog.uac.text' = 'Windows will ask you to confirm (User Account Control). The console starts again with the same launcher; nothing you typed is kept, nothing has been written.'
    'dialog.discover.title' = 'Find the servers with Discover'
    'dialog.discover.text' = 'It runs in its own window, with your own administrator account (not SYSTEM). It reads Exchange settings and changes nothing. Your account needs the Exchange role View-Only Organization Management.'
    'dialog.discover.server' = 'Connect to one Exchange server (optional)'
    'dialog.discover.server.hint' = 'Needed when this computer is not an Exchange server. The name is checked as a host name.'
    'dialog.discover.command' = 'The command it starts, for you or to run yourself:'
    'dialog.discover.after' = 'A window opened for Discover. Come back here when it has finished, then add the servers it found with the button on the Servers screen. Discover cannot tell what each server is used for: you say it on the next screen.'
    'dialog.changed.title' = 'The file changed while this window was open'
    'dialog.changed.text' = '{0} was modified by another program. Nothing has been written.'
    'dialog.changed.info' = 'Your choices are kept in this window. The console reads the file again and shows what is different before you decide.'
    'dialog.changed.collision' = '{0}: the file now says {1}, you chose {2}.'
    'dialog.changed.disk' = 'Also changed in the file: {0}.'
    'dialog.changed.merged' = 'The file was read again. Your choices are kept.'
    'dialog.error.title' = 'The configuration was not saved'
    'toast.copied' = 'Command copied.'
    'toast.copy.failed' = 'Select the command and copy it (Ctrl+C).'
    'assembly.problem' = 'The window system was not loaded from the PowerShell of the package ({0}): the console does not open a window.'
}

function Get-SetupText {
    <# A string of the table, with {0}, {1} filled. A key that is not in the table is a mistake of the window, never shown to an operator as an empty text. #>
    param([Parameter(Mandatory)][string]$Key, [object[]]$Value = @())
    if (-not $script:SetupGuiText.ContainsKey($Key)) { throw (New-SetupError 'TextMissing' "No such text: $Key") }
    $text = [string]$script:SetupGuiText[$Key]
    if ($Value.Count) { return [string]::Format([Globalization.CultureInfo]::InvariantCulture, $text, [object[]]$Value) }
    return $text
}

# ---- WPF and the theme --------------------------------------------------------------------------------------------------------------------------------------

function Initialize-SetupGuiTheme {
    <#
        Loads WPF from the folder of the PowerShell that runs (Folder; the package's powershell folder in a release), makes the application once, and applies the theme:
        Fluent light or dark as Windows (System) or as asked; the classic theme with the colours of the system in Windows high contrast. Returns Fluent, Dark and HighContrast.
    #>
    param([ValidateSet('System', 'Light', 'Dark')][string]$Theme = 'System', [string]$Folder = $PSHOME)
    foreach ($name in $script:SetupGuiAssemblies) {
        $path = Join-Path $Folder "$name.dll"
        if (-not [AppDomain]::CurrentDomain.GetAssemblies().Where({ $_.GetName().Name -eq $name }).Count) { [void][Reflection.Assembly]::LoadFrom($path) }
    }
    $problem = @(Get-SetupAssemblyProblem -Folder $Folder)
    if ($problem.Count) { throw (New-SetupError 'AssemblyLocation' (Get-SetupText 'assembly.problem' @($problem[0].Name))) }
    $app = [System.Windows.Application]::Current
    if (-not $app) {
        $app = [System.Windows.Application]::new()
        $app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
    }
    $contrast = [System.Windows.SystemParameters]::HighContrast
    $dark = $Theme -eq 'Dark'
    if ($Theme -eq 'System') {
        $personalize = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
        $dark = $null -ne $personalize -and $null -ne $personalize.PSObject.Properties['AppsUseLightTheme'] -and [string]$personalize.AppsUseLightTheme -eq '0'
    }
    $fluent = $null -ne [System.Windows.Application].GetProperty('ThemeMode')
    if ($fluent) {
        if ($contrast) { $app.ThemeMode = [System.Windows.ThemeMode]::None }
        else { $app.ThemeMode = [System.Windows.ThemeMode]::new($(if ($dark) { 'Dark' } else { 'Light' })) }
    }
    [pscustomobject]@{ Fluent = ($fluent -and -not $contrast); Dark = ($dark -and -not $contrast); HighContrast = $contrast; Application = $app }
}

function New-SetupGuiBrush {
    param([Parameter(Mandatory)][string]$Color)
    $brush = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($Color))
    $brush.Freeze()
    return $brush
}

function Set-SetupGuiTheme {
    <# The colours of the window: the accent of the house on the Fluent accent resources, the status colours, and (classic theme, high contrast) the Fluent resources that the window uses, from the palette or from the colours of the system. #>
    param([Parameter(Mandatory)][System.Windows.Window]$Window, [Parameter(Mandatory)]$Look)
    $r = $Window.Resources
    $dark = $Look.Dark
    $set = { param([string[]]$Keys, [string]$LightColor, [string]$DarkColor) $b = New-SetupGuiBrush $(if ($dark) { $DarkColor } else { $LightColor }); foreach ($k in $Keys) { $r[$k] = $b } }
    if ($Look.HighContrast) {
        $system = [System.Windows.SystemColors]
        $map = @{
            ApplicationBackgroundBrush = $system::WindowBrush; CardBackgroundFillColorDefaultBrush = $system::WindowBrush; CardStrokeColorDefaultBrush = $system::WindowTextBrush
            ControlStrokeColorDefaultBrush = $system::WindowTextBrush; ControlFillColorDefaultBrush = $system::ControlBrush; ControlFillColorSecondaryBrush = $system::ControlLightBrush
            DividerStrokeColorDefaultBrush = $system::WindowTextBrush; LayerFillColorDefaultBrush = $system::WindowBrush; TextFillColorPrimaryBrush = $system::WindowTextBrush
            TextFillColorSecondaryBrush = $system::WindowTextBrush; TextFillColorTertiaryBrush = $system::GrayTextBrush; AccentFillColorDefaultBrush = $system::HighlightBrush
            AccentTextFillColorPrimaryBrush = $system::HotTrackBrush; SetBrand = $system::HighlightBrush; SetBrandText = $system::HotTrackBrush; SetAccentSoft = $system::ControlLightBrush
            SetSuccess = $system::WindowTextBrush; SetCaution = $system::WindowTextBrush; SetCritical = $system::WindowTextBrush; SetInfoBackground = $system::WindowBrush
            SetCautionBackground = $system::WindowBrush; SetCriticalBackground = $system::WindowBrush; SetSuccessBackground = $system::WindowBrush; SetScrim = $system::ControlBrush
            SetTerminalBackground = $system::WindowBrush; SetTerminalText = $system::WindowTextBrush; SetDialogBackground = $system::WindowBrush
        }
        foreach ($key in $map.Keys) { $r[$key] = $map[$key] }
        $Window.Foreground = $system::WindowTextBrush
        return
    }
    if (-not $Look.Fluent) {
        & $set 'ApplicationBackgroundBrush' '#F7F4EF' '#202020'
        & $set 'CardBackgroundFillColorDefaultBrush' '#FFFFFF' '#2B2B2B'
        & $set 'CardStrokeColorDefaultBrush', 'ControlStrokeColorDefaultBrush' '#DEDEDE' '#3D3D3D'
        & $set 'ControlFillColorDefaultBrush' '#FFFFFF' '#2D2D2D'
        & $set 'ControlFillColorSecondaryBrush' '#F5F5F5' '#323232'
        & $set 'DividerStrokeColorDefaultBrush' '#DEDEDE' '#3D3D3D'
        & $set 'LayerFillColorDefaultBrush' '#FCFBF8' '#262626'
        & $set 'TextFillColorPrimaryBrush' '#242424' '#FFFFFF'
        & $set 'TextFillColorSecondaryBrush' '#5C5C5C' '#C5C5C5'
        & $set 'TextFillColorTertiaryBrush' '#8A8A8A' '#9A9A9A'
    }
    & $set 'AccentFillColorDefaultBrush', 'AccentButtonBackground', 'AccentButtonBorderBrush' '#B11F4B' '#FD8EA1'
    & $set 'AccentFillColorSecondaryBrush', 'AccentButtonBackgroundPointerOver' '#E6B11F4B' '#E6FD8EA1'
    & $set 'AccentFillColorTertiaryBrush', 'AccentButtonBackgroundPressed' '#CCB11F4B' '#CCFD8EA1'
    & $set 'AccentTextFillColorPrimaryBrush' '#9A1A41' '#FD8EA1'
    & $set 'AccentButtonForeground', 'AccentButtonForegroundPointerOver', 'AccentButtonForegroundPressed' '#FFFFFF' '#1A1A1A'
    & $set 'CheckBoxCheckBackgroundFillChecked', 'CheckBoxCheckBackgroundStrokeChecked', 'RadioButtonOuterEllipseCheckedFill', 'RadioButtonOuterEllipseCheckedStroke' '#B11F4B' '#FD8EA1'
    & $set 'CheckBoxCheckBackgroundFillCheckedPointerOver', 'CheckBoxCheckBackgroundStrokeCheckedPointerOver', 'RadioButtonOuterEllipseCheckedStrokePointerOver' '#E6B11F4B' '#E6FD8EA1'
    & $set 'CheckBoxCheckBackgroundFillCheckedPressed', 'CheckBoxCheckBackgroundStrokeCheckedPressed' '#CCB11F4B' '#CCFD8EA1'
    & $set 'SetBrand' '#B11F4B' '#B11F4B'
    & $set 'SetBrandText' '#B11F4B' '#FD8EA1'
    & $set 'SetAccentSoft' '#14B11F4B' '#33FD8EA1'
    & $set 'SetSuccess' '#16A34A' '#4ADE80'
    & $set 'SetCaution' '#D97706' '#FBBF24'
    & $set 'SetCritical' '#DC2626' '#F87171'
    & $set 'SetInfoBackground' '#F3F3F3' '#2E2E2E'
    & $set 'SetCautionBackground' '#FFF7E8' '#33FBBF24'
    & $set 'SetCriticalBackground' '#FDECEC' '#33F87171'
    & $set 'SetSuccessBackground' '#EAF7EE' '#334ADE80'
    & $set 'SetScrim' '#66000000' '#A3000000'
    & $set 'SetDialogBackground' '#FFFFFF' '#2B2B2B'
    & $set 'SetTerminalBackground' '#0C0C0C' '#0C0C0C'
    & $set 'SetTerminalText' '#CCCCCC' '#CCCCCC'
}

# ---- builders of controls --------------------------------------------------------------------------------------------------------------------------------------

function ConvertTo-SetupThickness {
    <# "left,top,right,bottom" (or one number) as a thickness, read with the invariant culture whatever the list separator of Windows is. #>
    param([Parameter(Mandatory)][string]$Text)
    $parts = @($Text.Split(',') | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) })
    if ($parts.Count -eq 1) { return [System.Windows.Thickness]::new($parts[0]) }
    return [System.Windows.Thickness]::new($parts[0], $parts[1], $parts[2], $parts[3])
}

function New-SetupColumn {
    <# A column of a grid: Auto, a number of stars, or a number of pixels. #>
    param([Parameter(Mandatory)]$Grid, [double]$Star = 0, [double]$Pixels = 0)
    $column = [System.Windows.Controls.ColumnDefinition]::new()
    $column.Width = if ($Pixels) { [System.Windows.GridLength]::new($Pixels) } elseif ($Star) { [System.Windows.GridLength]::new($Star, [System.Windows.GridUnitType]::Star) } else { [System.Windows.GridLength]::Auto }
    [void]$Grid.ColumnDefinitions.Add($column)
}

function Set-SetupResource {
    <# A property of an element that follows a resource of the window (so that it follows the theme). #>
    param([Parameter(Mandatory)]$Element, [Parameter(Mandatory)][string]$Property, [Parameter(Mandatory)][string]$Key)
    $dependency = $Element.GetType().GetField($Property + 'Property', [Reflection.BindingFlags]'Public,Static,FlattenHierarchy').GetValue($null)
    $Element.SetResourceReference($dependency, $Key)
}

function Set-SetupName {
    <# The automation id (and the accessible name) of a control: what the tests and the screen readers find it by. Never a value from data. #>
    param([Parameter(Mandatory)]$Element, [Parameter(Mandatory)][string]$Id, [string]$Name)
    [System.Windows.Automation.AutomationProperties]::SetAutomationId($Element, $Id)
    if ($Name) { [System.Windows.Automation.AutomationProperties]::SetName($Element, $Name) }
}

function New-SetupText {
    param([AllowNull()][AllowEmptyString()][string]$Text, [string]$Style = '', [string]$Margin = '', [string]$Foreground = '', [switch]$Bold, [double]$Size = 0)
    $block = [System.Windows.Controls.TextBlock]::new()
    $block.Text = $Text
    $block.TextWrapping = [System.Windows.TextWrapping]::Wrap
    if ($Style) { $block.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, $Style) }
    if ($Margin) { $block.Margin = ConvertTo-SetupThickness $Margin }
    if ($Foreground) { Set-SetupResource $block 'Foreground' $Foreground }
    if ($Bold) { $block.FontWeight = [System.Windows.FontWeights]::SemiBold }
    if ($Size) { $block.FontSize = $Size }
    return $block
}

function New-SetupGlyph {
    param([Parameter(Mandatory)][string]$Code, [string]$Foreground = 'TextFillColorSecondaryBrush', [double]$Size = 16)
    $block = [System.Windows.Controls.TextBlock]::new()
    $block.Text = [string][char][Convert]::ToInt32($Code, 16)
    $block.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'SetIcon')
    $block.FontSize = $Size
    $block.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
    Set-SetupResource $block 'Foreground' $Foreground
    return $block
}

function New-SetupStack {
    param([string]$Orientation = 'Vertical')
    $panel = [System.Windows.Controls.StackPanel]::new()
    $panel.Orientation = [System.Windows.Controls.Orientation]$Orientation
    return $panel
}

function New-SetupCard {
    <# A card: a title, one line in plain words, and the controls that follow. The content stack is returned in Body. #>
    param([string]$Title, [string]$Lead)
    $border = [System.Windows.Controls.Border]::new()
    $border.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'SetCard')
    $body = New-SetupStack
    $border.Child = $body
    if ($Title) { [void]$body.Children.Add((New-SetupText $Title 'SetCardTitle')) }
    if ($Lead) { [void]$body.Children.Add((New-SetupText $Lead 'SetLead')) }
    [pscustomobject]@{ Card = $border; Body = $body }
}

function New-SetupMessage {
    <# A message in the page: ok, warn, crit or info, with the module's own text in small type under the plain words. #>
    param([Parameter(Mandatory)][ValidateSet('ok', 'warn', 'crit', 'info')][string]$Kind, [Parameter(Mandatory)][string]$Text, [string]$Tech, [string]$Id)
    $border = [System.Windows.Controls.Border]::new()
    $border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $border.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
    $border.Margin = [System.Windows.Thickness]::new(0, 8, 0, 8)
    $background = @{ ok = 'SetSuccessBackground'; warn = 'SetCautionBackground'; crit = 'SetCriticalBackground'; info = 'SetInfoBackground' }[$Kind]
    Set-SetupResource $border 'Background' $background
    $grid = [System.Windows.Controls.Grid]::new()
    New-SetupColumn $grid
    New-SetupColumn $grid -Star 1
    $code = @{ ok = 'E73E'; warn = 'E7BA'; crit = 'E711'; info = 'E946' }[$Kind]
    $brush = @{ ok = 'SetSuccess'; warn = 'SetCaution'; crit = 'SetCritical'; info = 'SetBrandText' }[$Kind]
    $glyph = New-SetupGlyph -Code $code -Foreground $brush
    $glyph.Margin = [System.Windows.Thickness]::new(0, 2, 10, 0)
    [void]$grid.Children.Add($glyph)
    $stack = New-SetupStack
    [System.Windows.Controls.Grid]::SetColumn($stack, 1)
    [void]$stack.Children.Add((New-SetupText $Text '' '' 'TextFillColorPrimaryBrush' -Size 13))
    if ($Tech) { [void]$stack.Children.Add((New-SetupText $Tech 'SetMono' '0,4,0,0' 'TextFillColorSecondaryBrush')) }
    [void]$grid.Children.Add($stack)
    $border.Child = $grid
    if ($Id) { Set-SetupName $border $Id }
    return $border
}

function New-SetupPill {
    param([Parameter(Mandatory)][string]$Text, [ValidateSet('plain', 'ok', 'warn', 'crit', 'new')][string]$Kind = 'plain')
    $border = [System.Windows.Controls.Border]::new()
    $border.CornerRadius = [System.Windows.CornerRadius]::new(10)
    $border.Padding = [System.Windows.Thickness]::new(10, 1, 10, 1)
    $border.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $border.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
    $border.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $background = @{ plain = 'SetInfoBackground'; ok = 'SetSuccessBackground'; warn = 'SetCautionBackground'; crit = 'SetCriticalBackground'; new = 'SetAccentSoft' }[$Kind]
    $ink = @{ plain = 'TextFillColorSecondaryBrush'; ok = 'SetSuccess'; warn = 'TextFillColorPrimaryBrush'; crit = 'TextFillColorPrimaryBrush'; new = 'SetBrandText' }[$Kind]
    Set-SetupResource $border 'Background' $background
    $block = New-SetupText $Text '' '' $ink -Bold -Size 12
    $block.TextWrapping = [System.Windows.TextWrapping]::NoWrap
    $border.Child = $block
    return $border
}

function New-SetupButton {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [string]$Id, [switch]$Small, [switch]$Accent, [switch]$Link)
    $button = [System.Windows.Controls.Button]::new()
    $button.Content = $Text
    if ($Link) { $button.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'SetLink') }
    elseif ($Accent) { $button.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'AccentButtonStyle') }
    if ($Small) { $button.Padding = [System.Windows.Thickness]::new(10, 2, 10, 2); $button.MinHeight = 26; $button.FontSize = 12 }
    if ($Id) { Set-SetupName $button $Id }
    return $button
}

function New-SetupCheckBox {
    param([Parameter(Mandatory)][string]$Title, [string]$Text, [bool]$Checked, [bool]$Enabled = $true, [string]$Id)
    $box = [System.Windows.Controls.CheckBox]::new()
    $stack = New-SetupStack
    [void]$stack.Children.Add((New-SetupText $Title '' '' 'TextFillColorPrimaryBrush' -Bold))
    if ($Text) { [void]$stack.Children.Add((New-SetupText $Text 'SetHint' '0,0,0,0')) }
    $box.Content = $stack
    $box.IsChecked = $Checked
    $box.IsEnabled = $Enabled
    $box.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
    if ($Id) { Set-SetupName $box $Id $Title }
    return $box
}

function New-SetupRadio {
    <# A round button with its words, in a group; Choice makes it a card (the choice cards of the mockup). #>
    param([Parameter(Mandatory)][string]$Group, [Parameter(Mandatory)][string]$Title, [string]$Text, [bool]$Checked, [string]$Id, [switch]$Choice, [bool]$Enabled = $true)
    $radio = [System.Windows.Controls.RadioButton]::new()
    $radio.GroupName = $Group
    $radio.IsChecked = $Checked
    $radio.IsEnabled = $Enabled
    $stack = New-SetupStack
    [void]$stack.Children.Add((New-SetupText $Title '' '' 'TextFillColorPrimaryBrush' -Bold))
    if ($Text) { [void]$stack.Children.Add((New-SetupText $Text 'SetHint' '0,2,0,0')) }
    $radio.Content = $stack
    if ($Choice) { $radio.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'SetChoice') }
    else { $radio.Margin = [System.Windows.Thickness]::new(0, 2, 16, 2) }
    if ($Id) { Set-SetupName $radio $Id $Title }
    return $radio
}

function New-SetupTextBox {
    param([AllowNull()][string]$Text, [string]$Id, [string]$Name, [double]$Width = 0, [switch]$Multiline)
    $box = [System.Windows.Controls.TextBox]::new()
    $box.Text = $Text
    if ($Width) { $box.Width = $Width; $box.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left }
    if ($Multiline) { $box.AcceptsReturn = $true; $box.MinHeight = 64; $box.TextWrapping = [System.Windows.TextWrapping]::NoWrap; $box.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto }
    if ($Id) { Set-SetupName $box $Id $Name }
    return $box
}

function New-SetupLabeled {
    <# A label over a control, the label named as the control's accessible name. #>
    param([Parameter(Mandatory)][string]$Label, [Parameter(Mandatory)]$Control, [string]$Hint)
    $stack = New-SetupStack
    [void]$stack.Children.Add((New-SetupText $Label 'SetLabel'))
    [void]$stack.Children.Add($Control)
    if ($Hint) { [void]$stack.Children.Add((New-SetupText $Hint 'SetHint')) }
    if (-not [System.Windows.Automation.AutomationProperties]::GetName($Control)) { [System.Windows.Automation.AutomationProperties]::SetName($Control, $Label) }
    return $stack
}

function New-SetupCommandBox {
    <# A command in full, selectable, with its Copy button: what the window starts is what is shown. #>
    param([Parameter(Mandatory)][string]$Command, [string]$Id)
    $border = [System.Windows.Controls.Border]::new()
    $border.CornerRadius = [System.Windows.CornerRadius]::new(4)
    $border.BorderThickness = [System.Windows.Thickness]::new(1)
    $border.Padding = [System.Windows.Thickness]::new(10, 5, 6, 5)
    $border.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
    Set-SetupResource $border 'Background' 'ControlFillColorSecondaryBrush'
    Set-SetupResource $border 'BorderBrush' 'CardStrokeColorDefaultBrush'
    $grid = [System.Windows.Controls.Grid]::new()
    New-SetupColumn $grid -Star 1
    New-SetupColumn $grid
    $box = [System.Windows.Controls.TextBox]::new()
    $box.Text = $Command
    $box.IsReadOnly = $true
    $box.BorderThickness = [System.Windows.Thickness]::new(0)
    $box.Background = [System.Windows.Media.Brushes]::Transparent
    $box.FontFamily = [System.Windows.Media.FontFamily]::new('Consolas, Cascadia Mono')
    $box.FontSize = 12
    $box.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $box.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    Set-SetupName $box $(if ($Id) { "$Id.Command" } else { 'Command' }) 'Command'
    [void]$grid.Children.Add($box)
    $copy = New-SetupButton (Get-SetupText 'button.copy') $(if ($Id) { "$Id.Copy" } else { 'Copy' }) -Small
    [System.Windows.Automation.AutomationProperties]::SetName($copy, (Get-SetupText 'button.copy') + ' ' + $Command)
    [System.Windows.Controls.Grid]::SetColumn($copy, 1)
    $copy.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0)
    $text = $Command
    $copy.Add_Click({ Copy-SetupCommandText -Text $text }.GetNewClosure())
    [void]$grid.Children.Add($copy)
    $border.Child = $grid
    return $border
}

function New-SetupOutputBox {
    <# The lines that a command printed, in a dark box as in a console. #>
    param([Parameter(Mandatory)][string[]]$Lines, [string]$Id)
    $border = [System.Windows.Controls.Border]::new()
    $border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $border.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
    $border.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
    Set-SetupResource $border 'Background' 'SetTerminalBackground'
    $box = [System.Windows.Controls.TextBox]::new()
    $box.Text = ($Lines -join [Environment]::NewLine)
    $box.IsReadOnly = $true
    $box.BorderThickness = [System.Windows.Thickness]::new(0)
    $box.Background = [System.Windows.Media.Brushes]::Transparent
    $box.FontFamily = [System.Windows.Media.FontFamily]::new('Consolas, Cascadia Mono')
    $box.FontSize = 12.5
    $box.MaxHeight = 240
    $box.TextWrapping = [System.Windows.TextWrapping]::NoWrap
    $box.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto
    $box.HorizontalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto
    Set-SetupResource $box 'Foreground' 'SetTerminalText'
    if ($Id) { Set-SetupName $box $Id 'Output' }
    $border.Child = $box
    return $border
}

function Copy-SetupCommandText {
    <# The command on the clipboard: only the text shown, nothing else. A clipboard that is busy is not an error: the text can be selected and copied by hand. #>
    param([Parameter(Mandatory)][string]$Text)
    try { [System.Windows.Clipboard]::SetText($Text); Show-SetupToast (Get-SetupText 'toast.copied') }
    catch { Show-SetupToast (Get-SetupText 'toast.copy.failed') }
}

# ---- the pages ---------------------------------------------------------------------------------------------------------------------------------------------

function New-SetupPage {
    <# The root of a page: a column that does not grow wider than a comfortable line. #>
    param([double]$Max = 1600)
    $stack = New-SetupStack
    $stack.MaxWidth = $Max
    $stack.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Stretch
    $stack.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
    return $stack
}

function New-SetupTwoColumn {
    <# A main column and a side column of 380; the side one goes under the main one when the window is narrow (Update-SetupLayout). #>
    param([Parameter(Mandatory)]$Main, [Parameter(Mandatory)]$Side)
    $grid = [System.Windows.Controls.Grid]::new()
    $first = [System.Windows.Controls.ColumnDefinition]::new(); $first.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $second = [System.Windows.Controls.ColumnDefinition]::new(); $second.Width = [System.Windows.GridLength]::new(380)
    [void]$grid.ColumnDefinitions.Add($first); [void]$grid.ColumnDefinitions.Add($second)
    [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
    [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
    $Main.Margin = [System.Windows.Thickness]::new(0, 0, 16, 0)
    [System.Windows.Controls.Grid]::SetColumn($Side, 1)
    [void]$grid.Children.Add($Main); [void]$grid.Children.Add($Side)
    $script:SetupGui.State.TwoColumn.Add([pscustomobject]@{ Grid = $grid; Main = $Main; Side = $Side })
    return $grid
}

function Get-SetupGlyphOf {
    param([string]$State)
    switch ($State) {
        'ok' { return @{ Code = 'E73E'; Brush = 'SetSuccess' } }
        'warn' { return @{ Code = 'E7BA'; Brush = 'SetCaution' } }
        'crit' { return @{ Code = 'E711'; Brush = 'SetCritical' } }
        'idle' { return @{ Code = 'E916'; Brush = 'TextFillColorTertiaryBrush' } }
        default { return @{ Code = 'E946'; Brush = 'SetBrandText' } }
    }
}

function New-SetupListRow {
    <# A row of a list: a glyph, a bold title, its words, and what follows (a button, a command, an output). #>
    param([string]$State = 'info', [Parameter(Mandatory)][string]$Title, [string]$Text, [string]$Id)
    $grid = [System.Windows.Controls.Grid]::new()
    $grid.Margin = [System.Windows.Thickness]::new(0, 0, 0, 0)
    $c1 = [System.Windows.Controls.ColumnDefinition]::new(); $c1.Width = [System.Windows.GridLength]::Auto
    $c2 = [System.Windows.Controls.ColumnDefinition]::new(); $c2.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c3 = [System.Windows.Controls.ColumnDefinition]::new(); $c3.Width = [System.Windows.GridLength]::Auto
    [void]$grid.ColumnDefinitions.Add($c1); [void]$grid.ColumnDefinitions.Add($c2); [void]$grid.ColumnDefinitions.Add($c3)
    [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new()); [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
    $look = Get-SetupGlyphOf $State
    $glyph = New-SetupGlyph -Code $look.Code -Foreground $look.Brush
    $glyph.Margin = [System.Windows.Thickness]::new(0, 2, 12, 0)
    [void]$grid.Children.Add($glyph)
    $stack = New-SetupStack
    $stack.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
    [System.Windows.Controls.Grid]::SetColumn($stack, 1)
    [void]$stack.Children.Add((New-SetupText $Title '' '' 'TextFillColorPrimaryBrush' -Bold))
    if ($Text) { [void]$stack.Children.Add((New-SetupText $Text '' '' 'TextFillColorSecondaryBrush' -Size 13)) }
    [void]$grid.Children.Add($stack)
    # What follows the words (a command, its output) goes under the title and the button, over the width of the text and the button, so that every box ends where the row ends.
    $below = New-SetupStack
    [System.Windows.Controls.Grid]::SetRow($below, 1); [System.Windows.Controls.Grid]::SetColumn($below, 1); [System.Windows.Controls.Grid]::SetColumnSpan($below, 2)
    [void]$grid.Children.Add($below)
    $border = [System.Windows.Controls.Border]::new()
    $border.BorderThickness = [System.Windows.Thickness]::new(0, 0, 0, 1)
    $border.Padding = [System.Windows.Thickness]::new(2, 9, 2, 9)
    Set-SetupResource $border 'BorderBrush' 'DividerStrokeColorDefaultBrush'
    $border.Child = $grid
    if ($Id) { Set-SetupName $border $Id $Title }
    [pscustomobject]@{ Row = $border; Grid = $grid; Stack = $stack; Below = $below }
}

function Add-SetupRowButton {
    param([Parameter(Mandatory)]$Row, [Parameter(Mandatory)]$Button)
    [System.Windows.Controls.Grid]::SetColumn($Button, 2)
    $Button.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
    [void]$Row.Grid.Children.Add($Button)
}

function Update-SetupProblemHost {
    <# Fills a host with the problems of a screen: errors and warnings in words, with the module's text in small type. #>
    param([Parameter(Mandatory)]$HostPanel, [Parameter(Mandatory)][string]$Screen, [switch]$ErrorsOnly)
    $HostPanel.Children.Clear()
    foreach ($problem in @(Get-SetupProblem -Model $script:SetupGui.Model -Screen $Screen)) {
        if ($ErrorsOnly -and $problem.Level -ne 'Error') { continue }
        [void]$HostPanel.Children.Add((New-SetupMessage $(if ($problem.Level -eq 'Error') { 'crit' } else { 'warn' }) $problem.Plain $(if ($problem.Tech -and $problem.Tech -cne $problem.Plain) { $problem.Tech } else { '' })))
    }
}

# Home: what to do

function New-SetupPageHome {
    $gui = $script:SetupGui; $model = $gui.Model
    $page = New-SetupPage
    if ($null -ne $model.LoadError) { [void]$page.Children.Add((New-SetupMessage 'crit' (Get-SetupText 'home.unreadable' @($model.LoadError.Message)) '' 'Home.Unreadable')) }
    elseif ($model.Busy) { [void]$page.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'home.busy') '' 'Home.Busy')) }
    elseif (-not $model.Facts.Elevated) { [void]$page.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'home.readonly') '' 'Home.ReadOnly')) }
    $card = New-SetupCard (Get-SetupText 'home.card') (Get-SetupText 'home.lead')
    $wrap = [System.Windows.Controls.WrapPanel]::new()
    $first = New-SetupRadio 'Mode' (Get-SetupText 'home.first.title') (Get-SetupText 'home.first.text') ($model.Mode -eq 'First') 'Mode.First' -Choice
    $edit = New-SetupRadio 'Mode' (Get-SetupText 'home.edit.title') (Get-SetupText 'home.edit.text') ($model.Mode -eq 'Edit') 'Mode.Edit' -Choice
    foreach ($radio in $first, $edit) { $radio.Width = 440; [void]$wrap.Children.Add($radio) }
    $first.Add_Checked({ Invoke-SetupAction 'Mode' 'First' })
    $edit.Add_Checked({ Invoke-SetupAction 'Mode' 'Edit' })
    [void]$card.Body.Children.Add($wrap)
    [void]$page.Children.Add($card.Card)
    [void]$page.Children.Add((New-SetupMessage 'info' (Get-SetupText 'home.boundary')))
    $later = New-SetupCard
    [void]$later.Body.Children.Add((New-SetupText (Get-SetupText 'home.later') 'SetHint' '0,0,0,0'))
    [void]$later.Body.Children.Add((New-SetupText (Get-SetupText 'home.guide' @($script:SetupGuiGuide)) 'SetHint'))
    [void]$later.Body.Children.Add((New-SetupCommandBox $script:SetupGuiGuide 'Guide'))
    [void]$page.Children.Add($later.Card)
    return $page
}

# Check

function New-SetupPageCheck {
    $gui = $script:SetupGui; $model = $gui.Model
    $edit = $model.Mode -eq 'Edit'
    $page = New-SetupPage
    $card = New-SetupCard (Get-SetupText $(if ($edit) { 'check.edit.title' } else { 'check.first.title' })) (Get-SetupText $(if ($edit) { 'check.edit.lead' } else { 'check.first.lead' }))
    $list = New-SetupStack
    $list.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
    $policy = Get-SetupSavePolicy -Model $model
    foreach ($check in @(Get-SetupCheck -Model $model -Edit:$edit)) {
        $row = New-SetupListRow $check.State $check.Title $check.Text "Check.$($check.Id)"
        if ($check.Action -eq 'Restart') {
            $button = New-SetupButton (Get-SetupText 'button.restart') 'Check.Restart' -Link
            $button.IsEnabled = $policy.CanRestart
            $button.Add_Click({ Invoke-SetupAction 'Restart' })
            [void]$row.Stack.Children.Add($button)
        }
        elseif ($check.Action -in 'Servers') {
            $button = New-SetupButton (Get-SetupText 'screen.Servers') "Check.Go.$($check.Id)" -Link
            $target = $check.Action
            $button.Add_Click({ Invoke-SetupAction 'Go' $target }.GetNewClosure())
            [void]$row.Stack.Children.Add($button)
        }
        [void]$list.Children.Add($row.Row)
    }
    [void]$card.Body.Children.Add($list)
    [void]$page.Children.Add($card.Card)
    if ($edit -and $null -ne $model.Snapshot) {
        $area = New-SetupCard (Get-SetupText 'check.area.title')
        $servers = @(Get-SetupServer -Model $model)
        $count = { param([string]$use) @($servers | Where-Object Use -eq $use).Count }
        $rows = @(Get-SetupSourceRow -Model $model)
        $mail = Get-SetupMail -Model $model
        $tasks = @(Get-SetupTaskChoice -Model $model | Where-Object Included)
        $lines = @(
            ,@('Servers', (Get-SetupText 'check.area.servers.text' @($servers.Count, (& $count 'Both'), (& $count 'Transport'), (& $count 'ClientAccess'))))
            ,@('Collection', (Get-SetupText 'check.area.collection.text' @(@($rows | Where-Object On).Count, $rows.Count)))
            ,@('Storage', (Get-SetupText 'check.area.storage.text' @((Get-SetupSetting $model 'Storage.RetentionDays'), (Get-SetupSetting $model 'Storage.DetailRetentionDays'), (ConvertTo-SetupShown ([string](Get-SetupSetting $model 'Report.TimeZone')) 60))))
            ,@('Schedule', (Get-SetupText 'check.area.schedule.text' @($(if ($tasks.Count -gt 1) { ', ' + (@($tasks | Where-Object Class -ne 'Collect' | ForEach-Object { $_.Class.ToLowerInvariant() + ' report' }) -join ', ') } else { '' }))))
            ,@('Mail', $(if ($mail.Enabled) { Get-SetupText 'check.area.mail.on' @((ConvertTo-SetupShown $mail.Server 80)) } else { Get-SetupText 'check.area.mail.off' }))
        )
        $table = [System.Windows.Controls.Grid]::new()
        foreach ($width in 'Auto', '*', 'Auto') {
            $column = [System.Windows.Controls.ColumnDefinition]::new()
            $column.Width = if ($width -eq 'Auto') { [System.Windows.GridLength]::Auto } else { [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star) }
            [void]$table.ColumnDefinitions.Add($column)
        }
        $index = 0
        foreach ($line in $lines) {
            [void]$table.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
            $name = New-SetupText (Get-SetupText ('check.area.' + $line[0].ToLowerInvariant())) '' '0,6,16,6' 'TextFillColorPrimaryBrush' -Bold
            $text = New-SetupText $line[1] '' '0,6,12,6' 'TextFillColorSecondaryBrush' -Size 13
            $button = New-SetupButton (Get-SetupText 'button.change') "Check.Change.$($line[0])" -Small
            $button.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
            $target = $(if ($line[0] -eq 'Mail') { 'Mail' } else { $line[0] })
            $button.Add_Click({ Invoke-SetupAction 'Go' $target }.GetNewClosure())
            [System.Windows.Automation.AutomationProperties]::SetName($button, (Get-SetupText 'button.change') + ' ' + (Get-SetupText ('check.area.' + $line[0].ToLowerInvariant())))
            [System.Windows.Controls.Grid]::SetRow($name, $index); [System.Windows.Controls.Grid]::SetRow($text, $index); [System.Windows.Controls.Grid]::SetRow($button, $index)
            [System.Windows.Controls.Grid]::SetColumn($text, 1); [System.Windows.Controls.Grid]::SetColumn($button, 2)
            [void]$table.Children.Add($name); [void]$table.Children.Add($text); [void]$table.Children.Add($button)
            $index++
        }
        [void]$area.Body.Children.Add($table)
        $kept = @(Get-SetupKeptArea -Model $model)
        if ($kept.Count) { [void]$area.Body.Children.Add((New-SetupText (Get-SetupText 'check.kept' @(ConvertTo-SetupShown ($kept -join ', ') 400)) 'SetHint')) }
        $unknown = @(Get-SetupUnknownKey -Model $model)
        if ($unknown.Count) { [void]$area.Body.Children.Add((New-SetupText (Get-SetupText 'check.unknown' @(ConvertTo-SetupShown ($unknown -join ', ') 400)) 'SetHint')) }
        [void]$page.Children.Add($area.Card)
    }
    return $page
}

# Servers

function New-SetupAccessCell {
    param([Parameter(Mandatory)][string]$Name)
    $result = $script:SetupGui.State.Access[$Name.ToUpperInvariant()]
    $stack = New-SetupStack
    if ($null -eq $result) { [void]$stack.Children.Add((New-SetupText (Get-SetupText 'servers.access.unchecked') '' '' 'TextFillColorTertiaryBrush' -Size 13)) }
    elseif ($result -eq 'Running') { [void]$stack.Children.Add((New-SetupText (Get-SetupText 'servers.access.running') '' '' 'TextFillColorSecondaryBrush' -Size 13)) }
    elseif (-not @($result.Problems).Count) { [void]$stack.Children.Add((New-SetupPill (Get-SetupText 'servers.access.ok') 'ok')) }
    else {
        [void]$stack.Children.Add((New-SetupPill (Get-SetupText 'servers.access.problem') 'warn'))
        foreach ($problem in @($result.Problems | Select-Object -First 4)) { [void]$stack.Children.Add((New-SetupText $problem 'SetHint' '0,2,0,0')) }
    }
    return $stack
}

function New-SetupPageServers {
    $gui = $script:SetupGui; $model = $gui.Model
    $page = New-SetupPage
    $card = New-SetupCard (Get-SetupText 'servers.card') (Get-SetupText 'servers.lead')
    if ($model.ServersLockedReason) { [void]$card.Body.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'servers.locked' @($model.ServersLockedReason)))) }
    $servers = @(Get-SetupServer -Model $model)
    if (-not $servers.Count) { [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'servers.none') 'SetHint')) }
    else {
        $table = [System.Windows.Controls.Grid]::new()
        foreach ($width in '*', 'Auto', '*', 'Auto') {
            $column = [System.Windows.Controls.ColumnDefinition]::new()
            $column.Width = if ($width -eq 'Auto') { [System.Windows.GridLength]::Auto } else { [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star) }
            [void]$table.ColumnDefinitions.Add($column)
        }
        $table.ColumnDefinitions[1].MinWidth = 90
        [void]$table.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
        $col = 0
        foreach ($key in 'servers.col.server', 'servers.col.kind', 'servers.col.access') {
            $head = New-SetupText (Get-SetupText $key) 'SetLabel' '0,0,12,4'
            [System.Windows.Controls.Grid]::SetColumn($head, $col++)
            [void]$table.Children.Add($head)
        }
        $row = 1
        foreach ($server in $servers) {
            [void]$table.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
            $name = New-SetupStack
            [void]$name.Children.Add((New-SetupText (ConvertTo-SetupShown $server.Name 100) '' '' 'TextFillColorPrimaryBrush' -Bold))
            if ($server.Problem) { [void]$name.Children.Add((New-SetupText $server.Problem 'SetHint' '0,2,0,0')) }
            $name.Margin = [System.Windows.Thickness]::new(0, 6, 12, 6)
            $kind = New-SetupText $server.Kind '' '0,6,12,6' 'TextFillColorSecondaryBrush' -Size 13
            $access = New-SetupAccessCell $server.Name
            $access.Margin = [System.Windows.Thickness]::new(0, 6, 12, 6)
            $remove = New-SetupButton '' "Servers.Remove.$row" -Small
            $remove.Content = New-SetupGlyph -Code 'E74D' -Foreground 'TextFillColorPrimaryBrush' -Size 14
            [System.Windows.Automation.AutomationProperties]::SetName($remove, (Get-SetupText 'button.remove') + ' ' + (ConvertTo-SetupShown $server.Name 100))
            $remove.IsEnabled = -not $model.ServersLockedReason
            $target = $server.Name
            $remove.Add_Click({ Invoke-SetupAction 'RemoveServer' $target }.GetNewClosure())
            foreach ($pair in @(@($name, 0), @($kind, 1), @($access, 2), @($remove, 3))) {
                [System.Windows.Controls.Grid]::SetRow($pair[0], $row); [System.Windows.Controls.Grid]::SetColumn($pair[0], $pair[1])
                [void]$table.Children.Add($pair[0])
            }
            $row++
        }
        [void]$card.Body.Children.Add($table)
    }
    $entry = [System.Windows.Controls.Grid]::new()
    $entry.Margin = [System.Windows.Thickness]::new(0, 12, 0, 0)
    $e1 = [System.Windows.Controls.ColumnDefinition]::new(); $e1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $e2 = [System.Windows.Controls.ColumnDefinition]::new(); $e2.Width = [System.Windows.GridLength]::Auto
    [void]$entry.ColumnDefinitions.Add($e1); [void]$entry.ColumnDefinitions.Add($e2)
    $field = New-SetupTextBox $gui.State.NewServer 'Servers.NewName' (Get-SetupText 'servers.placeholder')
    $field.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $field.IsEnabled = -not $model.ServersLockedReason -and $null -ne $model.Snapshot
    $field.Add_TextChanged({ param($s, $e) $script:SetupGui.State.NewServer = $s.Text })
    $field.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Return) { $e.Handled = $true; Invoke-SetupAction 'AddServer' } })
    $add = New-SetupButton (Get-SetupText 'button.add') 'Servers.Add'
    $add.IsEnabled = $field.IsEnabled
    $add.Add_Click({ Invoke-SetupAction 'AddServer' })
    [System.Windows.Controls.Grid]::SetColumn($add, 1)
    [void]$entry.Children.Add($field); [void]$entry.Children.Add($add)
    [void]$card.Body.Children.Add($entry)
    $gui.State.ServerMessage = New-SetupStack
    [void]$card.Body.Children.Add($gui.State.ServerMessage)
    $gui.State.ProblemHost = New-SetupStack
    [void]$card.Body.Children.Add($gui.State.ProblemHost)
    Update-SetupProblemHost $gui.State.ProblemHost 'Servers'
    [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'servers.hint') 'SetHint'))
    $row2 = New-SetupStack 'Horizontal'
    $row2.Margin = [System.Windows.Thickness]::new(0, 10, 0, 0)
    $check = New-SetupButton (Get-SetupText 'button.check.access') 'Servers.CheckAccess'
    $check.IsEnabled = $servers.Count -gt 0
    $check.Add_Click({ Invoke-SetupAction 'CheckAccess' })
    [void]$row2.Children.Add($check)
    $note = New-SetupText (Get-SetupText 'servers.access.hint') 'SetHint' '12,8,0,0'
    [void]$row2.Children.Add($note)
    [void]$card.Body.Children.Add($row2)
    [void]$page.Children.Add($card.Card)

    $policy = Get-SetupSavePolicy -Model $model
    $discover = New-SetupCard (Get-SetupText 'servers.discover.card')
    $line = New-SetupStack 'Horizontal'
    $button = New-SetupButton (Get-SetupText 'button.discover') 'Servers.Discover'
    $button.IsEnabled = $model.Facts.Elevated -and -not @($model.Facts.Findings).Count -and -not $model.Busy
    $button.Add_Click({ Invoke-SetupAction 'Discover' })
    [void]$line.Children.Add($button)
    [void]$discover.Body.Children.Add($line)
    [void]$discover.Body.Children.Add((New-SetupText (Get-SetupText 'servers.discover.hint') 'SetHint'))
    if (-not $button.IsEnabled) { [void]$discover.Body.Children.Add((New-SetupText (Get-SetupText 'servers.discover.off') 'SetHint')) }
    $found = Get-SetupDiscovered -Model $model -Ran:$gui.State.DiscoverRan
    if ($found.Found) {
        [void]$discover.Body.Children.Add((New-SetupMessage 'ok' (Get-SetupText 'servers.found' @($found.Names.Count))))
        if ($found.Missing.Count) {
            $fill = New-SetupButton (Get-SetupText 'button.add.found') 'Servers.AddFound' -Small
            $fill.Add_Click({ Invoke-SetupAction 'AddFound' })
            [void]$discover.Body.Children.Add($fill)
        }
    }
    [void]$page.Children.Add($discover.Card)
    return $page
}

# What they do

function New-SetupPageRoles {
    $gui = $script:SetupGui; $model = $gui.Model
    $page = New-SetupPage
    [void]$page.Children.Add((New-SetupMessage 'info' (Get-SetupText 'roles.info')))
    $servers = @(Get-SetupServer -Model $model)
    $index = 0
    foreach ($server in $servers) {
        $index++
        $card = New-SetupCard
        $header = New-SetupStack 'Horizontal'
        [void]$header.Children.Add((New-SetupText (ConvertTo-SetupShown $server.Name 100) '' '0,0,10,0' 'TextFillColorPrimaryBrush' -Bold -Size 15))
        [void]$header.Children.Add((New-SetupPill $server.Kind 'plain'))
        if ($server.Decommission) { [void]$header.Children.Add((New-SetupPill (Get-SetupText 'roles.tag.decommission') 'warn')) }
        [void]$card.Body.Children.Add($header)
        $wrap = [System.Windows.Controls.WrapPanel]::new()
        $wrap.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
        foreach ($use in 'Both', 'Transport', 'ClientAccess') {
            $key = @{ Both = 'roles.both'; Transport = 'roles.transport'; ClientAccess = 'roles.client' }[$use]
            $radio = New-SetupRadio "Use$index" (Get-SetupText $key) (Get-SetupText "$key.text") ($server.Use -eq $use) "Roles.$index.$use" -Choice -Enabled (-not $server.Locked -and -not $model.ServersLockedReason)
            $radio.Width = 250
            $name = $server.Name; $choice = $use
            $radio.Add_Checked({ Invoke-SetupAction 'SetUse' @($name, $choice) }.GetNewClosure())
            [void]$wrap.Children.Add($radio)
        }
        [void]$card.Body.Children.Add($wrap)
        $reads = if ($server.Decommission) { 'roles.reads.decommission' } elseif ($server.Use -eq 'Transport') { 'roles.reads.transport' } elseif ($server.Use -eq 'ClientAccess') { 'roles.reads.client' } else { 'roles.reads.both' }
        [void]$card.Body.Children.Add((New-SetupText (Get-SetupText $reads) 'SetHint'))
        if ($server.Locked) { [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'roles.edge') 'SetHint')) }
        $box = New-SetupCheckBox (Get-SetupText 'roles.decommission') (Get-SetupText 'roles.decommission.text') $server.Decommission (-not $model.ServersLockedReason) "Roles.$index.Decommission"
        $name = $server.Name
        $box.Add_Click({ param($s, $e) Invoke-SetupAction 'SetDecommission' @($name, [bool]$s.IsChecked) }.GetNewClosure())
        [void]$card.Body.Children.Add($box)
        [void]$page.Children.Add($card.Card)
    }
    [void]$page.Children.Add((New-SetupText (Get-SetupText 'roles.edge.note') 'SetHint'))
    return $page
}

# Collection

function New-SetupSourceBlock {
    param([Parameter(Mandatory)]$Row)
    $gui = $script:SetupGui; $model = $gui.Model
    $stack = New-SetupStack
    $stack.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $title = $Row.Title
    $box = New-SetupCheckBox $title $Row.Gives $Row.On ($null -ne $model.Snapshot) "Collection.$($Row.Key)"
    if ($Row.Note) { $box.Content.Children.Add((New-SetupText $Row.Note 'SetHint' '0,2,0,0' 'TextFillColorTertiaryBrush')) | Out-Null }
    $key = $Row.Key
    $box.Add_Click({ param($s, $e) Invoke-SetupAction 'SetSource' @($key, [bool]$s.IsChecked) }.GetNewClosure())
    [void]$stack.Children.Add($box)
    if ($Row.IsNew) {
        $badge = New-SetupPill (Get-SetupText 'collection.new') 'new'
        $badge.Margin = [System.Windows.Thickness]::new(30, 0, 0, 2)
        [void]$stack.Children.Add($badge)
    }
    if ($Row.On) {
        $users = Get-SetupSourceUser -Model $model -Key $Row.Key
        if ($null -ne $users) {
            $text = if ($users.Users.Count -eq $users.Total) { Get-SetupText 'collection.everywhere' } elseif ($users.Users.Count) { Get-SetupText 'collection.some' @($users.Users.Count, $users.Total, ($users.Users -join ', ')) } else { Get-SetupText 'collection.none' }
            [void]$stack.Children.Add((New-SetupText $text 'SetHint' '30,0,0,0' 'TextFillColorTertiaryBrush'))
        }
        if ($Row.Needs) {
            $needed = @(Get-SetupSourceRow -Model $model | Where-Object Key -eq $Row.Needs) | Select-Object -First 1
            if ($needed -and -not $needed.On) { [void]$stack.Children.Add((New-SetupText (Get-SetupText 'collection.needs' @($needed.Title.ToLowerInvariant())) 'SetHint' '30,2,0,0' 'SetCaution')) }
        }
    }
    elseif ($Row.Off) { [void]$stack.Children.Add((New-SetupText (Get-SetupText 'collection.off' @($Row.Off)) 'SetHint' '30,2,0,0' 'SetCaution')) }
    return $stack
}

function New-SetupViewCard {
    $gui = $script:SetupGui; $model = $gui.Model
    $card = New-SetupCard (Get-SetupText 'collection.views') (Get-SetupText 'collection.views.lead')
    foreach ($view in @(Get-SetupView -Model $model)) {
        $row = [System.Windows.Controls.Grid]::new()
        $row.Margin = [System.Windows.Thickness]::new(0, 6, 0, 6)
        $c1 = [System.Windows.Controls.ColumnDefinition]::new(); $c1.Width = [System.Windows.GridLength]::new(122)
        $c2 = [System.Windows.Controls.ColumnDefinition]::new(); $c2.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        [void]$row.ColumnDefinitions.Add($c1); [void]$row.ColumnDefinitions.Add($c2)
        [void]$row.Children.Add((New-SetupText $view.Name '' '' 'TextFillColorPrimaryBrush' -Bold))
        $right = New-SetupStack
        [System.Windows.Controls.Grid]::SetColumn($right, 1)
        $kind = @{ ok = 'ok'; warn = 'warn'; crit = 'crit'; idle = 'plain' }[$view.State]
        [void]$right.Children.Add((New-SetupPill (Get-SetupText ('collection.state.' + $view.State)) $kind))
        [void]$right.Children.Add((New-SetupText $view.Text 'SetHint' '0,2,0,0'))
        [void]$row.Children.Add($right)
        [void]$card.Body.Children.Add($row)
    }
    return $card.Card
}

function New-SetupPageCollection {
    $gui = $script:SetupGui; $model = $gui.Model
    $main = New-SetupStack
    [void]$main.Children.Add((New-SetupMessage 'info' (Get-SetupText 'collection.info')))
    $rows = @(Get-SetupSourceRow -Model $model)
    foreach ($group in 'mail', 'client', 'health') {
        $groupRows = @($rows | Where-Object Group -eq $group)
        if (-not $groupRows.Count) { continue }
        $card = New-SetupCard (Get-SetupText "collection.group.$group")
        foreach ($row in $groupRows) { [void]$card.Body.Children.Add((New-SetupSourceBlock $row)) }
        [void]$main.Children.Add($card.Card)
    }
    $detail = New-SetupCard (Get-SetupText 'collection.detail')
    foreach ($item in @(Get-SetupDetailRow -Model $model)) {
        $box = New-SetupCheckBox $item.Title $item.Gives $item.On ($null -ne $model.Snapshot) "Collection.Detail.$($item.Path)"
        $path = $item.Path
        $box.Add_Click({ param($s, $e) Invoke-SetupAction 'SetDetail' @($path, [bool]$s.IsChecked) }.GetNewClosure())
        [void]$detail.Body.Children.Add($box)
    }
    [void]$main.Children.Add($detail.Card)
    $servers = @(Get-SetupServer -Model $model)
    if ($servers.Count -and -not $model.ServersLockedReason) {
        $expander = [System.Windows.Controls.Expander]::new()
        $expander.Header = Get-SetupText 'collection.override'
        $expander.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
        Set-SetupName $expander 'Collection.Override'
        $selected = @($servers | Where-Object { $_.Name -ieq $gui.State.OverrideServer }) | Select-Object -First 1
        if ($null -eq $selected) { $selected = $servers[0]; $gui.State.OverrideServer = $selected.Name }
        $expander.IsExpanded = [bool]$selected.Overrides.Count -or $gui.State.OverrideOpen
        $inner = New-SetupCard
        $pick = [System.Windows.Controls.ComboBox]::new()
        foreach ($server in $servers) { [void]$pick.Items.Add((ConvertTo-SetupShown $server.Name 100)) }
        $pick.SelectedItem = ConvertTo-SetupShown $selected.Name 100
        Set-SetupName $pick 'Collection.Override.Server' (Get-SetupText 'collection.override.server')
        $pick.Add_SelectionChanged({ param($s, $e) if ($null -ne $s.SelectedItem) { Invoke-SetupAction 'OverrideServer' ([string]$s.SelectedItem) } })
        [void]$inner.Body.Children.Add((New-SetupLabeled (Get-SetupText 'collection.override.server') $pick (Get-SetupText 'collection.override.hint')))
        $applicable = @($rows | Where-Object { $selected.Decommission -or $_.Function -eq 'Both' -or ($_.Function -eq 'Transport' -and $selected.Use -ne 'ClientAccess') -or ($_.Function -eq 'ClientAccess' -and $selected.Use -ne 'Transport') })
        foreach ($row in $applicable) {
            $line = [System.Windows.Controls.Grid]::new()
            $line.Margin = [System.Windows.Thickness]::new(0, 4, 0, 4)
            $l1 = [System.Windows.Controls.ColumnDefinition]::new(); $l1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $l2 = [System.Windows.Controls.ColumnDefinition]::new(); $l2.Width = [System.Windows.GridLength]::new(230)
            [void]$line.ColumnDefinitions.Add($l1); [void]$line.ColumnDefinitions.Add($l2)
            [void]$line.Children.Add((New-SetupText $row.Title '' '0,4,8,0' 'TextFillColorPrimaryBrush' -Size 13))
            $combo = [System.Windows.Controls.ComboBox]::new()
            [void]$combo.Items.Add((Get-SetupText 'collection.override.default')); [void]$combo.Items.Add((Get-SetupText 'collection.override.on')); [void]$combo.Items.Add((Get-SetupText 'collection.override.off'))
            $state = Get-SetupServerSourceState -Model $model -Name $selected.Name -Key $row.Key
            $combo.SelectedIndex = @{ Default = 0; On = 1; Off = 2 }[$state]
            [System.Windows.Controls.Grid]::SetColumn($combo, 1)
            Set-SetupName $combo "Collection.Override.$($row.Key)" ($row.Title + ' / ' + (ConvertTo-SetupShown $selected.Name 100))
            $name = $selected.Name; $key = $row.Key
            $combo.Add_SelectionChanged({ param($s, $e) Invoke-SetupAction 'SetServerSource' @($name, $key, @('Default', 'On', 'Off')[$s.SelectedIndex]) }.GetNewClosure())
            [void]$line.Children.Add($combo)
            [void]$inner.Body.Children.Add($line)
        }
        $expander.Content = $inner.Card
        [void]$main.Children.Add($expander)
    }
    $gui.State.ProblemHost = New-SetupStack
    [void]$main.Children.Add($gui.State.ProblemHost)
    Update-SetupProblemHost $gui.State.ProblemHost 'Collection' -ErrorsOnly
    $side = New-SetupStack
    [void]$side.Children.Add((New-SetupViewCard))
    return New-SetupTwoColumn $main $side
}

# Storage

function New-SetupNumberField {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$LabelKey, [Parameter(Mandatory)][string]$HintKey)
    $model = $script:SetupGui.Model
    $draft = if ($model.Drafts.Contains($Path)) { $model.Drafts[$Path].Text } else { [string](Get-SetupSetting $model $Path) }
    $box = New-SetupTextBox $draft "Storage.$($Path.Split('.')[-1])" (Get-SetupText $LabelKey) 110
    $path = $Path
    $box.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeNumber' @($path, $s.Text) }.GetNewClosure())
    return New-SetupLabeled (Get-SetupText $LabelKey) $box (Get-SetupText $HintKey)
}

function New-SetupPageStorage {
    $gui = $script:SetupGui; $model = $gui.Model
    $main = New-SetupStack
    $card = New-SetupCard (Get-SetupText 'storage.history') (Get-SetupText 'storage.history.lead')
    $preset = Get-SetupHistoryPreset -Model $model
    $wrap = [System.Windows.Controls.WrapPanel]::new()
    foreach ($name in 'Short', 'Standard', 'Long', 'Custom') {
        $radio = New-SetupRadio 'Preset' (Get-SetupText ('storage.preset.' + $name.ToLowerInvariant())) (Get-SetupText ('storage.preset.' + $name.ToLowerInvariant() + '.text')) ($preset -eq $name) "Storage.Preset.$name" -Choice -Enabled ($null -ne $model.Snapshot)
        $radio.Width = 190
        $choice = $name
        $radio.Add_Checked({ Invoke-SetupAction 'Preset' $choice }.GetNewClosure())
        [void]$wrap.Children.Add($radio)
    }
    [void]$card.Body.Children.Add($wrap)
    if ($preset -eq 'Custom' -or $gui.State.CustomHistory) {
        $row = [System.Windows.Controls.WrapPanel]::new()
        foreach ($item in @(@('Storage.RetentionDays', 'storage.ret', 'storage.ret.hint'), @('Storage.DetailRetentionDays', 'storage.det', 'storage.det.hint'), @('Storage.QueueDetailRetentionDays', 'storage.qdet', 'storage.qdet.hint'), @('Storage.QueueRetentionDays', 'storage.q', 'storage.q.hint'))) {
            $field = New-SetupNumberField $item[0] $item[1] $item[2]
            $field.Width = 200; $field.Margin = [System.Windows.Thickness]::new(0, 0, 16, 0)
            [void]$row.Children.Add($field)
        }
        [void]$card.Body.Children.Add($row)
    }
    $gui.State.ProblemHost = New-SetupStack
    [void]$card.Body.Children.Add($gui.State.ProblemHost)
    Update-SetupProblemHost $gui.State.ProblemHost 'Storage' -ErrorsOnly
    [void]$main.Children.Add($card.Card)

    $where = New-SetupCard (Get-SetupText 'storage.where')
    $space = $model.Facts.FreeSpace
    $freeText = if ($null -ne $space -and $space.Known) { ('{0} GB free on {1}.' -f ([double]$space.FreeBytes / 1GB).ToString('N0', [Globalization.CultureInfo]::InvariantCulture), (ConvertTo-SetupShown $space.Volume 20)) } else { '' }
    $db = New-SetupTextBox ([string](Get-SetupSetting $model 'Storage.DatabasePath')) 'Storage.DatabasePath' (Get-SetupText 'storage.db')
    $db.IsEnabled = $null -ne $model.Snapshot
    $db.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeText' @('Storage.DatabasePath', $s.Text) })
    [void]$where.Body.Children.Add((New-SetupLabeled (Get-SetupText 'storage.db') $db (Get-SetupText 'storage.db.hint' @($freeText))))
    $out = New-SetupTextBox ([string](Get-SetupSetting $model 'Report.OutputPath')) 'Report.OutputPath' (Get-SetupText 'storage.out')
    $out.IsEnabled = $null -ne $model.Snapshot
    $out.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeText' @('Report.OutputPath', $s.Text) })
    [void]$where.Body.Children.Add((New-SetupLabeled (Get-SetupText 'storage.out') $out (Get-SetupText 'storage.out.hint')))
    [void]$where.Body.Children.Add((New-SetupText (Get-SetupText 'storage.low') 'SetLabel'))
    $low = New-SetupStack 'Horizontal'
    $current = [string](Get-SetupSetting $model 'Storage.FreeSpaceAction')
    foreach ($name in 'Warn', 'Stop', 'Off') {
        $key = @{ Warn = 'storage.action.warn'; Stop = 'storage.action.stop'; Off = 'storage.action.off' }[$name]
        $radio = New-SetupRadio 'FreeSpaceAction' (Get-SetupText $key) '' ($current -ieq $name) "Storage.Action.$name" -Enabled ($null -ne $model.Snapshot)
        $choice = $name
        $radio.Add_Checked({ Invoke-SetupAction 'SetText' @('Storage.FreeSpaceAction', $choice) }.GetNewClosure())
        [void]$low.Children.Add($radio)
    }
    [void]$where.Body.Children.Add($low)
    [void]$where.Body.Children.Add((New-SetupNumberField 'Storage.MinFreeSpaceMB' 'storage.minfree' 'storage.minfree.hint'))
    foreach ($finding in @(Get-SetupPathFinding -Model $model)) { [void]$where.Body.Children.Add((New-SetupMessage 'warn' "$($finding.Key): $($finding.Words).")) }
    [void]$main.Children.Add($where.Card)

    $side = New-SetupStack
    $zone = New-SetupCard (Get-SetupText 'storage.zone')
    $zones = Get-SetupTimeZoneList -Model $model
    $combo = [System.Windows.Controls.ComboBox]::new()
    foreach ($item in $zones.Zones) { [void]$combo.Items.Add($item.Id) }
    $combo.SelectedItem = $zones.Current
    $combo.IsEnabled = $null -ne $model.Snapshot
    Set-SetupName $combo 'Report.TimeZone' (Get-SetupText 'storage.zone')
    $combo.Add_SelectionChanged({ param($s, $e) if ($null -ne $s.SelectedItem) { Invoke-SetupAction 'SetText' @('Report.TimeZone', [string]$s.SelectedItem) } })
    [void]$zone.Body.Children.Add($combo)
    [void]$zone.Body.Children.Add((New-SetupText (Get-SetupText 'storage.zone.hint' @((ConvertTo-SetupShown $zones.Computer 60))) 'SetHint'))
    [void]$side.Children.Add($zone.Card)
    $reports = New-SetupCard (Get-SetupText 'storage.reports')
    [void]$reports.Body.Children.Add((New-SetupText (Get-SetupText 'storage.type') 'SetLabel'))
    $type = [string](Get-SetupSetting $model 'Report.DefaultType')
    foreach ($name in 'Usage', 'Detailed') {
        $radio = New-SetupRadio 'ReportType' (Get-SetupText ('storage.type.' + $name.ToLowerInvariant())) (Get-SetupText ('storage.type.' + $name.ToLowerInvariant() + '.text')) ($type -ieq $name) "Report.Type.$name" -Enabled ($null -ne $model.Snapshot)
        $choice = $name
        $radio.Add_Checked({ Invoke-SetupAction 'SetText' @('Report.DefaultType', $choice) }.GetNewClosure())
        [void]$reports.Body.Children.Add($radio)
    }
    [void]$reports.Body.Children.Add((New-SetupText (Get-SetupText 'storage.files') 'SetLabel'))
    $formats = @(Get-SetupFormat -Model $model)
    foreach ($name in 'Csv', 'Html') {
        $box = New-SetupCheckBox $name.ToUpperInvariant() '' ($name -in $formats) ($null -ne $model.Snapshot) "Report.Format.$name"
        $choice = $name
        $box.Add_Click({ param($s, $e) Invoke-SetupAction 'SetFormat' @($choice, [bool]$s.IsChecked) }.GetNewClosure())
        [void]$reports.Body.Children.Add($box)
    }
    [void]$side.Children.Add($reports.Card)
    return New-SetupTwoColumn $main $side
}

# Schedule

function New-SetupPageSchedule {
    $gui = $script:SetupGui; $model = $gui.Model
    $page = New-SetupPage
    $card = New-SetupCard (Get-SetupText 'schedule.card') (Get-SetupText 'schedule.lead')
    foreach ($task in @(Get-SetupTaskChoice -Model $model)) {
        $class = $task.Class.ToLowerInvariant()
        $line = [System.Windows.Controls.Grid]::new()
        $a = [System.Windows.Controls.ColumnDefinition]::new(); $a.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $b = [System.Windows.Controls.ColumnDefinition]::new(); $b.Width = [System.Windows.GridLength]::Auto
        [void]$line.ColumnDefinitions.Add($a); [void]$line.ColumnDefinitions.Add($b)
        $box = New-SetupCheckBox (Get-SetupText "schedule.$class") (Get-SetupText "schedule.$class.text") ($task.Included -or $task.Required) (-not $task.Required -and $null -ne $model.Snapshot) "Schedule.$($task.Class)"
        $name = $task.Class
        $box.Add_Click({ param($s, $e) Invoke-SetupAction 'SetTask' @($name, [bool]$s.IsChecked) }.GetNewClosure())
        [void]$line.Children.Add($box)
        $state = switch ($task.State) {
            'Created' {
                $rhythm = if ($task.Task -and $task.Task.IntervalSeconds) { & (Get-SetupModule) { param($s) Get-ExlIntervalText -Seconds ([long]$s) } $task.Task.IntervalSeconds } else { '' }
                if ($rhythm) { Get-SetupText 'schedule.state.created.rhythm' @($rhythm) } else { Get-SetupText 'schedule.state.created' }
            }
            'NotCreated' { Get-SetupText 'schedule.state.notcreated' }
            'Unreadable' { Get-SetupText 'schedule.state.unreadable' }
            default { Get-SetupText 'schedule.state.unknown' }
        }
        $pill = New-SetupPill $state $(if ($task.State -eq 'Created') { 'ok' } else { 'plain' })
        $pill.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
        $pill.Margin = [System.Windows.Thickness]::new(12, 8, 0, 0)
        [System.Windows.Controls.Grid]::SetColumn($pill, 1)
        [void]$line.Children.Add($pill)
        $wrapper = [System.Windows.Controls.Border]::new()
        $wrapper.BorderThickness = [System.Windows.Thickness]::new(0, 0, 0, 1)
        $wrapper.Padding = [System.Windows.Thickness]::new(0, 4, 0, 4)
        Set-SetupResource $wrapper 'BorderBrush' 'DividerStrokeColorDefaultBrush'
        $wrapper.Child = $line
        [void]$card.Body.Children.Add($wrapper)
    }
    [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'schedule.hint') 'SetHint'))
    [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'schedule.rhythm') 'SetHint'))
    [void]$card.Body.Children.Add((New-SetupCommandBox (Get-SetupCommandLine -Root $model.Root -Name 'CreateTasksEvery2Hours').Display 'Schedule.Rhythm'))
    if (-not $model.Facts.Elevated) { [void]$card.Body.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'schedule.notadmin'))) }
    [void]$page.Children.Add($card.Card)
    $first = New-SetupCard (Get-SetupText 'schedule.first')
    $current = [int](Get-SetupSetting $model 'Collection.BackfillDays')
    $days = [System.Windows.Controls.ComboBox]::new()
    foreach ($d in @(@($script:SetupBackfillChoices) + @($current) | Sort-Object -Unique)) { [void]$days.Items.Add($d.ToString([Globalization.CultureInfo]::InvariantCulture)) }
    $days.SelectedItem = $current.ToString([Globalization.CultureInfo]::InvariantCulture)
    $days.IsEnabled = $null -ne $model.Snapshot
    $days.Width = 120; $days.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
    Set-SetupName $days 'Collection.BackfillDays' (Get-SetupText 'schedule.days')
    $days.Add_SelectionChanged({ param($s, $e) if ($null -ne $s.SelectedItem) { Invoke-SetupAction 'TypeNumber' @('Collection.BackfillDays', [string]$s.SelectedItem) } })
    [void]$first.Body.Children.Add((New-SetupLabeled (Get-SetupText 'schedule.days') $days (Get-SetupText 'schedule.days.hint')))
    $gui.State.ProblemHost = New-SetupStack
    [void]$first.Body.Children.Add($gui.State.ProblemHost)
    Update-SetupProblemHost $gui.State.ProblemHost 'Schedule' -ErrorsOnly
    [void]$page.Children.Add($first.Card)
    return $page
}

# E-mail

function New-SetupPageMail {
    $gui = $script:SetupGui; $model = $gui.Model
    $page = New-SetupPage
    $card = New-SetupCard (Get-SetupText 'mail.card')
    $mail = Get-SetupMail -Model $model
    $on = New-SetupCheckBox (Get-SetupText 'mail.on') (Get-SetupText 'mail.on.text') $mail.Enabled ($null -ne $model.Snapshot) 'Mail.Enabled'
    $on.Add_Click({ param($s, $e) Invoke-SetupAction 'SetMailOn' ([bool]$s.IsChecked) })
    [void]$card.Body.Children.Add($on)
    if ($mail.Enabled) {
        $row = [System.Windows.Controls.Grid]::new()
        $a = [System.Windows.Controls.ColumnDefinition]::new(); $a.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $b = [System.Windows.Controls.ColumnDefinition]::new(); $b.Width = [System.Windows.GridLength]::new(130)
        [void]$row.ColumnDefinitions.Add($a); [void]$row.ColumnDefinitions.Add($b)
        $server = New-SetupTextBox $mail.Server 'Mail.SmtpServer' (Get-SetupText 'mail.server')
        $server.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeText' @('Mail.SmtpServer', $s.Text) })
        $left = New-SetupLabeled (Get-SetupText 'mail.server') $server (Get-SetupText 'mail.server.hint')
        $left.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
        $port = New-SetupTextBox $mail.Port 'Mail.Port' (Get-SetupText 'mail.port')
        $port.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeNumber' @('Mail.Port', $s.Text) })
        $right = New-SetupLabeled (Get-SetupText 'mail.port') $port
        [System.Windows.Controls.Grid]::SetColumn($right, 1)
        [void]$row.Children.Add($left); [void]$row.Children.Add($right)
        [void]$card.Body.Children.Add($row)
        [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'mail.encryption') 'SetLabel'))
        $enc = New-SetupStack 'Horizontal'
        foreach ($name in 'None', 'StartTls', 'Tls') {
            $radio = New-SetupRadio 'Encryption' (Get-SetupText ('mail.enc.' + $name.ToLowerInvariant())) '' ($mail.Encryption -ieq $name) "Mail.Encryption.$name"
            $choice = $name
            $radio.Add_Checked({ Invoke-SetupAction 'SetEncryption' $choice }.GetNewClosure())
            [void]$enc.Children.Add($radio)
        }
        [void]$card.Body.Children.Add($enc)
        [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'mail.auth') 'SetLabel'))
        $auth = New-SetupStack 'Horizontal'
        foreach ($name in 'Anonymous', 'Basic', 'Kerberos') {
            $radio = New-SetupRadio 'Authentication' (Get-SetupText ('mail.auth.' + $name.ToLowerInvariant())) '' ($mail.Authentication -ieq $name) "Mail.Authentication.$name"
            $choice = $name
            $radio.Add_Checked({ Invoke-SetupAction 'SetText' @('Mail.Authentication', $choice) }.GetNewClosure())
            [void]$auth.Children.Add($radio)
        }
        [void]$card.Body.Children.Add($auth)
        if ($mail.Authentication -ieq 'Basic') {
            $row2 = [System.Windows.Controls.Grid]::new()
            $r1 = [System.Windows.Controls.ColumnDefinition]::new(); $r1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            $r2 = [System.Windows.Controls.ColumnDefinition]::new(); $r2.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
            [void]$row2.ColumnDefinitions.Add($r1); [void]$row2.ColumnDefinitions.Add($r2)
            $account = New-SetupTextBox $model.MailAccount 'Mail.Account' (Get-SetupText 'mail.account')
            $account.Add_TextChanged({ param($s, $e) $script:SetupGui.Model.MailAccount = $s.Text })
            $acc = New-SetupLabeled (Get-SetupText 'mail.account') $account
            $acc.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
            $password = $gui.State.PasswordBox
            [System.Windows.Automation.AutomationProperties]::SetAutomationId($password, 'Mail.Password')
            [System.Windows.Automation.AutomationProperties]::SetName($password, (Get-SetupText 'mail.password'))
            if ($null -ne $password.Parent) { $password.Parent.Children.Remove($password) }
            $pwd = New-SetupLabeled (Get-SetupText 'mail.password') $password
            [System.Windows.Controls.Grid]::SetColumn($pwd, 1)
            [void]$row2.Children.Add($acc); [void]$row2.Children.Add($pwd)
            [void]$card.Body.Children.Add($row2)
            [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'mail.password.hint') 'SetHint'))
        }
        $from = New-SetupTextBox $mail.From 'Mail.From' (Get-SetupText 'mail.from')
        $from.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeText' @('Mail.From', $s.Text) })
        [void]$card.Body.Children.Add((New-SetupLabeled (Get-SetupText 'mail.from') $from))
        $to = New-SetupTextBox $mail.To 'Mail.To' (Get-SetupText 'mail.to') -Multiline
        $to.Add_TextChanged({ param($s, $e) Invoke-SetupAction 'TypeAddress' $s.Text })
        [void]$card.Body.Children.Add((New-SetupLabeled (Get-SetupText 'mail.to') $to))
        [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'mail.attach') 'SetLabel'))
        $attach = New-SetupStack 'Horizontal'
        foreach ($name in 'Html', 'Zip', 'None') {
            $radio = New-SetupRadio 'Attach' (Get-SetupText ('mail.attach.' + $name.ToLowerInvariant())) '' ($mail.Attach -ieq $name) "Mail.Attach.$name"
            $choice = $name
            $radio.Add_Checked({ Invoke-SetupAction 'SetText' @('Mail.Attach', $choice) }.GetNewClosure())
            [void]$attach.Children.Add($radio)
        }
        [void]$card.Body.Children.Add($attach)
        $gui.State.ProblemHost = New-SetupStack
        [void]$card.Body.Children.Add($gui.State.ProblemHost)
        Update-SetupProblemHost $gui.State.ProblemHost 'Mail' -ErrorsOnly
        [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'mail.hint') 'SetHint'))
        [void]$card.Body.Children.Add((New-SetupMessage 'info' (Get-SetupText 'mail.test')))
    }
    else { [void]$card.Body.Children.Add((New-SetupText (Get-SetupText 'mail.off.hint') 'SetHint')) }
    [void]$page.Children.Add($card.Card)
    return $page
}

# Review

function New-SetupDiffTable {
    param([Parameter(Mandatory)]$Diff)
    $grid = [System.Windows.Controls.Grid]::new()
    foreach ($width in @(@(0.9, 1.0, 1.1))) {
        foreach ($w in $width) { $column = [System.Windows.Controls.ColumnDefinition]::new(); $column.Width = [System.Windows.GridLength]::new($w, [System.Windows.GridUnitType]::Star); [void]$grid.ColumnDefinitions.Add($column) }
    }
    $row = 0
    [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
    foreach ($pair in @(@('review.col.setting', 0), @('review.col.now', 1), @('review.col.will', 2))) {
        $head = New-SetupText (Get-SetupText $pair[0]) 'SetLabel' '0,0,10,4'
        [System.Windows.Controls.Grid]::SetColumn($head, $pair[1])
        [void]$grid.Children.Add($head)
    }
    $row = 1
    foreach ($section in @($Diff.Rows | ForEach-Object Section | Select-Object -Unique)) {
        [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
        $title = New-SetupText $section '' '0,6,0,2' 'TextFillColorSecondaryBrush' -Bold -Size 12
        [System.Windows.Controls.Grid]::SetRow($title, $row); [System.Windows.Controls.Grid]::SetColumnSpan($title, 3)
        [void]$grid.Children.Add($title)
        $row++
        foreach ($item in @($Diff.Rows | Where-Object Section -eq $section)) {
            [void]$grid.RowDefinitions.Add([System.Windows.Controls.RowDefinition]::new())
            $key = New-SetupStack
            $key.Margin = [System.Windows.Thickness]::new(0, 4, 10, 6)
            [void]$key.Children.Add((New-SetupText $item.Key 'SetMono'))
            [void]$key.Children.Add((New-SetupText $item.Why 'SetHint' '0,0,0,0'))
            $was = New-SetupText $item.Was 'SetMono' '0,4,10,6'
            $now = New-SetupText $item.Now 'SetMono' '0,4,0,6' -Bold
            foreach ($pair in @(@($key, 0), @($was, 1), @($now, 2))) {
                [System.Windows.Controls.Grid]::SetRow($pair[0], $row); [System.Windows.Controls.Grid]::SetColumn($pair[0], $pair[1])
                [void]$grid.Children.Add($pair[0])
            }
            $row++
        }
    }
    return $grid
}

function New-SetupPageReview {
    $gui = $script:SetupGui; $model = $gui.Model
    $main = New-SetupStack
    $policy = Get-SetupSavePolicy -Model $model
    if ($policy.Reasons -contains 'ConsoleBusy') { [void]$main.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'review.busy') '' 'Review.Busy')) }
    elseif ($policy.Reasons -contains 'NotElevated') { [void]$main.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'review.readonly') '' 'Review.ReadOnly')) }
    elseif ($policy.Reasons -contains 'WritableFolder') { [void]$main.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'review.writable') '' 'Review.WritableFolder')) }
    elseif ($model.Demo) { [void]$main.Children.Add((New-SetupMessage 'info' (Get-SetupText 'review.demo'))) }
    $short = New-SetupCard (Get-SetupText 'review.short') (Get-SetupText 'review.short.lead')
    foreach ($line in @(Get-SetupSummary -Model $model)) {
        $grid = [System.Windows.Controls.Grid]::new()
        $a = [System.Windows.Controls.ColumnDefinition]::new(); $a.Width = [System.Windows.GridLength]::new(110)
        $b = [System.Windows.Controls.ColumnDefinition]::new(); $b.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        [void]$grid.ColumnDefinitions.Add($a); [void]$grid.ColumnDefinitions.Add($b)
        $grid.Margin = [System.Windows.Thickness]::new(0, 3, 0, 3)
        [void]$grid.Children.Add((New-SetupText $line.Name '' '' 'TextFillColorPrimaryBrush' -Bold))
        $text = New-SetupText $line.Text '' '' 'TextFillColorSecondaryBrush' -Size 13
        [System.Windows.Controls.Grid]::SetColumn($text, 1)
        [void]$grid.Children.Add($text)
        [void]$short.Body.Children.Add($grid)
    }
    [void]$main.Children.Add($short.Card)
    $diff = Get-SetupDiff -Model $model
    $before = New-SetupCard (Get-SetupText 'review.before') (Get-SetupText 'review.before.lead')
    if ($diff.Rows.Count) { [void]$before.Body.Children.Add((New-SetupDiffTable $diff)) }
    elseif ($diff.Valid) { [void]$before.Body.Children.Add((New-SetupText (Get-SetupText 'review.none') 'SetHint')) }
    if (@($diff.NotWritten).Count) { [void]$before.Body.Children.Add((New-SetupText (Get-SetupText 'review.notwritten' @(ConvertTo-SetupShown (@($diff.NotWritten) -join ', ') 300)) 'SetHint')) }
    [void]$main.Children.Add($before.Card)
    $count = Get-SetupChangeCount -Model $model
    $ack = New-SetupCheckBox (Get-SetupText 'review.ack') (Get-SetupText 'review.ack.text' @($(if ($count -eq 1) { '1 setting changes' } else { "$count settings change" }))) $gui.State.Ack ($true) 'Review.Ack'
    $ack.Add_Click({ param($s, $e) Invoke-SetupAction 'Ack' ([bool]$s.IsChecked) })
    $ackCard = New-SetupCard
    [void]$ackCard.Body.Children.Add($ack)
    [void]$main.Children.Add($ackCard.Card)

    $side = New-SetupStack
    $verdictCard = New-SetupCard (Get-SetupText 'review.module')
    $problems = @(Get-SetupProblem -Model $model)
    $errors = @($problems | Where-Object Level -eq 'Error'); $warnings = @($problems | Where-Object Level -eq 'Warning')
    if ($errors.Count) {
        foreach ($problem in $errors) { [void]$verdictCard.Body.Children.Add((New-SetupMessage 'crit' ("$(Get-SetupText ('screen.' + $problem.Screen)): " + $problem.Plain) $(if ($problem.Tech -cne $problem.Plain) { $problem.Tech } else { '' }))) }
        [void]$verdictCard.Body.Children.Add((New-SetupText (Get-SetupText 'review.module.back') 'SetHint'))
    }
    else {
        [void]$verdictCard.Body.Children.Add((New-SetupMessage 'ok' (Get-SetupText 'review.module.ok' @((ConvertTo-SetupCount 0 'error' 'errors'), (ConvertTo-SetupCount $warnings.Count 'warning' 'warnings'))) '' 'Review.Accepted'))
        foreach ($problem in $warnings) { [void]$verdictCard.Body.Children.Add((New-SetupMessage 'warn' $problem.Plain $(if ($problem.Tech -cne $problem.Plain) { $problem.Tech } else { '' }))) }
    }
    foreach ($finding in @(Get-SetupRollbackFinding -Model $model | Select-Object -First 1)) { [void]$verdictCard.Body.Children.Add((New-SetupMessage 'info' (Get-SetupText 'review.rollback' @("$($finding.Server) sets $($finding.Key)")))) }
    [void]$side.Children.Add($verdictCard.Card)
    $where = New-SetupCard (Get-SetupText 'review.where')
    [void]$where.Body.Children.Add((New-SetupText (ConvertTo-SetupShown $model.ConfigPath 260) 'SetMono'))
    [void]$where.Body.Children.Add((New-SetupText (Get-SetupText 'review.where.text') 'SetHint'))
    $unknown = @(Get-SetupUnknownKey -Model $model)
    [void]$where.Body.Children.Add((New-SetupText (Get-SetupText 'review.kept' @($(if ($unknown.Count) { Get-SetupText 'review.kept.unknown' @((ConvertTo-SetupShown ($unknown -join ', ') 200)) } else { '' }))) 'SetHint'))
    [void]$where.Body.Children.Add((New-SetupText (Get-SetupText 'review.comments') 'SetHint'))
    if ($model.Mode -eq 'First') { [void]$where.Body.Children.Add((New-SetupText (Get-SetupText 'review.nothing.else') 'SetHint')) }
    [void]$side.Children.Add($where.Card)
    return New-SetupTwoColumn $main $side
}

# The next steps

function New-SetupPageStart {
    $gui = $script:SetupGui; $model = $gui.Model
    $page = New-SetupPage
    $notice = Get-SetupText 'start.saved'
    [void]$page.Children.Add((New-SetupMessage 'ok' $notice $(if ($model.SaveResult -and $model.SaveResult.BackupPath) { Get-SetupText 'start.saved.backup' @((ConvertTo-SetupShown $model.SaveResult.BackupPath 260)) } else { '' }) 'Start.Saved'))
    if ($model.SaveResult -and $model.SaveResult.CredentialSaved) { [void]$page.Children.Add((New-SetupMessage 'ok' (Get-SetupText 'start.credential.ok'))) }
    if ($model.SaveResult -and $model.SaveResult.CredentialError) { [void]$page.Children.Add((New-SetupMessage 'warn' (Get-SetupText 'start.credential.failed' @($model.SaveResult.CredentialError)))) }
    $card = New-SetupCard (Get-SetupText 'start.card') (Get-SetupText 'start.lead')
    $list = New-SetupStack
    $policy = Get-SetupSavePolicy -Model $model
    $enabled = $model.Facts.Elevated -and -not @($model.Facts.Findings).Count -and -not $model.Busy
    $firstOpen = $true
    foreach ($step in @(Get-SetupCommandRows -Model $model)) {
        $result = $gui.State.Runs[$step.Name]
        $has = $null -ne $result
        $answered = $has -and $result -ne 'Running' -and -not $result.PSObject.Properties['Error']
        $started = $answered -and $result.Style -eq 'Window'
        $done = $answered -and $result.Done -and -not $started
        $row = New-SetupListRow $(if ($done) { 'ok' } elseif ($started) { 'info' } else { 'idle' }) $step.Title $step.Description "Start.$($step.Name)"
        $label = if ($done) { Get-SetupText 'start.done' } elseif ($started) { Get-SetupText 'start.started' } else { $step.Button }
        $button = New-SetupButton $label "Start.$($step.Name).Run" -Small -Accent:($firstOpen -and -not $has)
        $button.IsEnabled = $enabled -and -not $done -and -not $started -and $result -ne 'Running'
        if (-not $has -and $firstOpen) { $firstOpen = $false }
        $name = $step.Name
        $button.Add_Click({ Invoke-SetupAction 'RunStep' $name }.GetNewClosure())
        Add-SetupRowButton $row $button
        [void]$row.Below.Children.Add((New-SetupCommandBox $step.Command "Start.$($step.Name)"))
        if ($result -eq 'Running') { [void]$row.Below.Children.Add((New-SetupText (Get-SetupText 'start.running') 'SetHint')) }
        elseif ($null -ne $result -and $result.PSObject.Properties['Error']) { [void]$row.Below.Children.Add((New-SetupMessage 'crit' (Get-SetupText 'start.failed' @($result.Error)))) }
        elseif ($null -ne $result) {
            if ($result.Style -eq 'Window') { [void]$row.Below.Children.Add((New-SetupText (Get-SetupText 'start.window') 'SetHint')) }
            elseif (@($result.Lines).Count) { [void]$row.Below.Children.Add((New-SetupOutputBox @($result.Lines) "Start.$($step.Name).Output")) }
            if ($result.Done -and $null -ne $result.ExitCode -and $result.Style -eq 'Capture') { [void]$row.Below.Children.Add((New-SetupText (Get-SetupText 'start.exit' @($result.ExitCode)) 'SetHint')) }
        }
        [void]$list.Children.Add($row.Row)
    }
    if (-not $enabled) { [void]$list.Children.Add((New-SetupText (Get-SetupText 'start.off') 'SetHint')) }
    [void]$card.Body.Children.Add($list)
    [void]$page.Children.Add($card.Card)
    $later = New-SetupCard
    [void]$later.Body.Children.Add((New-SetupText (Get-SetupText 'start.later') 'SetHint' '0,0,0,0'))
    [void]$page.Children.Add($later.Card)
    return $page
}

# ---- the frame: stepper, footer, buttons, layout -------------------------------------------------------------------------------------------------------------

function Show-SetupToast {
    <# A short line in the corner (a command was copied). It goes by itself. #>
    param([Parameter(Mandatory)][string]$Text)
    $gui = $script:SetupGui
    if ($null -eq $gui) { return }
    $gui.Controls.ToastText.Text = $Text
    $gui.Controls.ToastBorder.Visibility = [System.Windows.Visibility]::Visible
    if ($null -eq $gui.State.ToastTimer) {
        $timer = [System.Windows.Threading.DispatcherTimer]::new()
        $timer.Interval = [TimeSpan]::FromMilliseconds(2600)
        $border = $gui.Controls.ToastBorder
        $timer.Add_Tick({ param($sender, $e) $sender.Stop(); $border.Visibility = [System.Windows.Visibility]::Collapsed }.GetNewClosure())
        $gui.State.ToastTimer = $timer
    }
    $gui.State.ToastTimer.Stop(); $gui.State.ToastTimer.Start()
}

function Update-SetupLayout {
    <# The side column goes under the main column when the window is narrow. #>
    $gui = $script:SetupGui
    if ($null -eq $gui) { return }
    $narrow = $gui.Window.ActualWidth -gt 0 -and $gui.Window.ActualWidth -lt $script:SetupGuiWide
    foreach ($item in $gui.State.TwoColumn) {
        $grid = $item.Grid
        if ($narrow) {
            $grid.ColumnDefinitions[1].Width = [System.Windows.GridLength]::new(0)
            [System.Windows.Controls.Grid]::SetColumn($item.Side, 0); [System.Windows.Controls.Grid]::SetRow($item.Side, 1)
            $item.Main.Margin = [System.Windows.Thickness]::new(0)
        }
        else {
            $grid.ColumnDefinitions[1].Width = [System.Windows.GridLength]::new(380)
            [System.Windows.Controls.Grid]::SetColumn($item.Side, 1); [System.Windows.Controls.Grid]::SetRow($item.Side, 0)
            $item.Main.Margin = [System.Windows.Thickness]::new(0, 0, 16, 0)
        }
    }
}

function Get-SetupFlow {
    <# The screens of the guided path, in order. #>
    return @($script:SetupScreens.Keys)
}

function Update-SetupStepper {
    $gui = $script:SetupGui; $model = $gui.Model; $state = $gui.State
    $panel = $gui.Controls.StepsPanel
    $panel.Children.Clear()
    $card = $gui.Controls.StepperCard
    if ($state.Screen -eq 'Home') { $card.Visibility = [System.Windows.Visibility]::Collapsed; return }
    $card.Visibility = [System.Windows.Visibility]::Visible
    $flow = Get-SetupFlow
    $current = [array]::IndexOf($flow, $state.Screen)
    $first = $model.Mode -eq 'First'
    $saved = $state.Screen -eq 'Start'
    for ($i = 0; $i -lt $flow.Count; $i++) {
        $name = $flow[$i]
        $isCurrent = $name -eq $state.Screen
        $done = $saved -or ($state.Visited.ContainsKey($name) -and -not $isCurrent)
        $button = [System.Windows.Controls.Button]::new()
        $button.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'SetStepButton')
        $row = New-SetupStack 'Horizontal'
        $circle = [System.Windows.Controls.Border]::new()
        $circle.Width = 22; $circle.Height = 22; $circle.CornerRadius = [System.Windows.CornerRadius]::new(11); $circle.BorderThickness = [System.Windows.Thickness]::new(1)
        $circle.Margin = [System.Windows.Thickness]::new(0, 0, 7, 0)
        if ($isCurrent) { Set-SetupResource $circle 'Background' 'SetBrand'; Set-SetupResource $circle 'BorderBrush' 'SetBrand'; $inner = New-SetupText ([string]($i + 1)) '' '' '' -Bold -Size 11; $inner.Foreground = [System.Windows.Media.Brushes]::White }
        elseif ($done) { Set-SetupResource $circle 'Background' 'SetSuccessBackground'; Set-SetupResource $circle 'BorderBrush' 'SetSuccess'; $inner = New-SetupGlyph -Code 'E73E' -Foreground 'SetSuccess' -Size 11 }
        else { Set-SetupResource $circle 'Background' 'ControlFillColorDefaultBrush'; Set-SetupResource $circle 'BorderBrush' 'CardStrokeColorDefaultBrush'; $inner = New-SetupText ([string]($i + 1)) '' '' 'TextFillColorSecondaryBrush' -Size 11 }
        $inner.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center; $inner.VerticalAlignment = [System.Windows.VerticalAlignment]::Center; $inner.Margin = [System.Windows.Thickness]::new(0)
        $circle.Child = $inner
        [void]$row.Children.Add($circle)
        $label = New-SetupText (Get-SetupText ('screen.' + $name)) '' '' '' -Size 12
        $label.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        if ($isCurrent) { $label.FontWeight = [System.Windows.FontWeights]::SemiBold; Set-SetupResource $label 'Foreground' 'SetBrandText' } else { Set-SetupResource $label 'Foreground' 'TextFillColorSecondaryBrush' }
        [void]$row.Children.Add($label)
        $button.Content = $row
        if ($isCurrent) { Set-SetupResource $button 'Background' 'SetAccentSoft' }
        $button.IsEnabled = -not $saved -and ((-not $first) -or $i -le $current -or $state.Visited.ContainsKey($name))
        Set-SetupName $button "Step.$name" (Get-SetupText ('screen.' + $name))
        if ($isCurrent) { [System.Windows.Automation.AutomationProperties]::SetHelpText($button, 'current') }
        $target = $name
        $button.Add_Click({ Invoke-SetupAction 'Go' $target }.GetNewClosure())
        [void]$panel.Children.Add($button)
    }
    $gui.Controls.StepContext.Text = if ($saved) { Get-SetupText 'step.context.saved' } elseif ($first) { Get-SetupText 'step.context.first' @(($current + 1), $flow.Count) } else { Get-SetupText 'step.context.edit' }
}

function New-SetupAccessText {
    <# A button label with its access key (the letter after the underscore): the keyboard reaches the button with Alt and that letter. #>
    param([Parameter(Mandatory)][string]$Text)
    $label = [System.Windows.Controls.AccessText]::new()
    $label.Text = $Text
    return $label
}

function Update-SetupChrome {
    <# The footer and the buttons: what is true now, and what Continue does. Called after every change, without rebuilding the page. #>
    $gui = $script:SetupGui; $model = $gui.Model; $state = $gui.State; $c = $gui.Controls
    $screen = $state.Screen
    $primary = $c.PrimaryButton
    $label = 'button.continue'; $enabled = $true; $footer = ''
    switch ($screen) {
        'Home' { $label = 'button.start'; $enabled = $null -ne $model.Mode; $footer = $(if ($enabled) { '' } else { Get-SetupText 'footer.choose' }) }
        'Start' { $label = 'button.close'; $footer = Get-SetupText 'footer.saved' }
        default {
            $info = Get-SetupScreenInfo -Model $model -Screen $screen -Acknowledged $state.Ack
            $enabled = $info.CanContinue; $footer = $info.Footer
            if ($model.Demo -and $screen -eq 'Review') {
                $allowed = $model.Facts.Elevated -and -not @($model.Facts.Findings).Count -and -not $model.Busy
                $enabled = $allowed -and $state.Ack -and @($info.Problems | Where-Object Level -eq 'Error').Count -eq 0
                $footer = $(if ($enabled) { Get-SetupText 'review.demo' } else { $info.Footer })
            }
            if ($screen -eq 'Review') { $label = 'button.save' }
            elseif ($screen -eq 'Mail' -and -not (Get-SetupMail -Model $model).Enabled) { $label = 'button.skip' }
            if ($model.Busy -and $screen -ne 'Review' -and (-not $footer -or $footer -like 'Nothing is written*' -or $footer -like '*to change. Nothing*')) { $footer = Get-SetupText 'footer.busy' }
            elseif (-not $model.Facts.Elevated -and $screen -ne 'Review' -and $null -eq $model.LoadError -and -not $model.Demo) { if (-not $footer -or $footer -like 'Nothing is written*' -or $footer -like '*to change. Nothing*') { $footer = Get-SetupText 'footer.readonly' } }
        }
    }
    $primary.Content = New-SetupAccessText (Get-SetupText $label)
    $primary.IsEnabled = $enabled
    $c.FooterText.Text = $footer
    $c.BackButton.Content = New-SetupAccessText (Get-SetupText 'button.back')
    $c.BackButton.Visibility = if ($screen -in 'Home', 'Start') { [System.Windows.Visibility]::Hidden } else { [System.Windows.Visibility]::Visible }
    Set-SetupName $primary 'Primary' (Get-SetupText $label).Replace('_', '')
    Set-SetupName $c.BackButton 'Back' 'Back'
}

function Set-SetupFocus {
    <# Puts the focus on the first control of the page that can take it (the keyboard starts there, after the stepper). #>
    param($Page)
    if ($null -eq $Page) { return }
    $null = $Page.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action]{
            $gui = $script:SetupGui
            if ($null -eq $gui -or $gui.State.Dialog) { return }
            $content = $gui.Controls.PageScroll.Content
            if ($null -ne $content) { [void]$content.MoveFocus([System.Windows.Input.TraversalRequest]::new([System.Windows.Input.FocusNavigationDirection]::First)) }
        })
}

function Show-SetupScreen {
    <# Builds one screen and shows it. Home, then the eight screens, then Start (the next steps). #>
    param([Parameter(Mandatory)][string]$Screen, [switch]$KeepScroll, [switch]$NoFocus)
    $gui = $script:SetupGui; $state = $gui.State
    $scroll = if ($KeepScroll) { $gui.Controls.PageScroll.VerticalOffset } else { 0 }
    $focused = if ($KeepScroll) { [System.Windows.Input.Keyboard]::FocusedElement } else { $null }
    $focusId = if ($focused -is [System.Windows.DependencyObject]) { [System.Windows.Automation.AutomationProperties]::GetAutomationId($focused) } else { '' }
    $state.Screen = $Screen
    $state.TwoColumn.Clear()
    $state.ProblemHost = $null
    $builder = @{ Home = 'New-SetupPageHome'; Check = 'New-SetupPageCheck'; Servers = 'New-SetupPageServers'; Roles = 'New-SetupPageRoles'; Collection = 'New-SetupPageCollection'
        Storage = 'New-SetupPageStorage'; Schedule = 'New-SetupPageSchedule'; Mail = 'New-SetupPageMail'; Review = 'New-SetupPageReview'; Start = 'New-SetupPageStart' }[$Screen]
    try { $page = & $builder }
    catch {
        $page = New-SetupPage
        [void]$page.Children.Add((New-SetupMessage 'crit' (ConvertTo-SetupShown ("The page could not be built: " + $_.Exception.Message) 400) $Screen))
    }
    $gui.Controls.PageScroll.Content = $page
    if ($Screen -ne 'Home' -and $Screen -ne 'Start' -and $state.Screen -eq $Screen) { $state.Visited[$Screen] = $true }
    Update-SetupStepper
    Update-SetupChrome
    Update-SetupLayout
    $gui.Controls.PageScroll.ScrollToVerticalOffset($scroll)
    if ($focusId) {
        $target = Find-SetupControl -Id $focusId
        if ($null -ne $target) { [void]$target.Focus() }
    }
    elseif (-not $NoFocus) { Set-SetupFocus $page }
}

function Find-SetupControl {
    <# The control of the page with an automation id (or $null). Walks what the page holds, not the templates of the controls. #>
    param([Parameter(Mandatory)][string]$Id, $Root)
    if ($null -eq $Root) { $Root = $script:SetupGui.Window }
    $stack = [Collections.Generic.Stack[object]]::new()
    $stack.Push($Root)
    while ($stack.Count) {
        $item = $stack.Pop()
        if ($item -isnot [System.Windows.DependencyObject]) { continue }
        if ([System.Windows.Automation.AutomationProperties]::GetAutomationId($item) -ceq $Id) { return $item }
        foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($item)) { $stack.Push($child) }
    }
    return $null
}

# ---- dialogs ----------------------------------------------------------------------------------------------------------------------------------------------------

function Show-SetupDialog {
    <# A dialog in the window itself: the page and the frame are turned off behind it, the focus stays inside, Escape is Cancel. Buttons: Text, Id, Accent, Action (a script block), Keep (do not close). #>
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][object[]]$Body, [Parameter(Mandatory)][object[]]$Buttons)
    $gui = $script:SetupGui; $c = $gui.Controls
    $c.DialogTitle.Text = $Title
    $c.DialogBody.Children.Clear(); $c.DialogButtons.Children.Clear()
    foreach ($item in $Body) { [void]$c.DialogBody.Children.Add($item) }
    $gui.State.DialogButtons = @{}
    foreach ($spec in $Buttons) {
        $has = { param([string]$Key) $spec.ContainsKey($Key) -and $null -ne $spec[$Key] }
        $button = New-SetupButton $spec['Text'] $spec['Id'] -Accent:([bool](& $has 'Accent'))
        $button.MinWidth = 90
        $button.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0)
        $button.IsEnabled = if (& $has 'Enabled') { [bool]$spec['Enabled'] } else { $true }
        $action = if (& $has 'Action') { $spec['Action'] } else { $null }; $keep = [bool](& $has 'Keep')
        $button.Add_Click({ if (-not $keep) { Hide-SetupDialog }; if ($null -ne $action) { & $action } }.GetNewClosure())
        if (& $has 'Cancel') { $button.IsCancel = $true }
        $gui.State.DialogButtons[$spec['Id']] = $button
        [void]$c.DialogButtons.Children.Add($button)
    }
    $gui.State.Dialog = $true
    foreach ($name in 'Header', 'StepperCard', 'PageScroll', 'Actions') { $c[$name].IsEnabled = $false }
    [System.Windows.Input.KeyboardNavigation]::SetTabNavigation($c.DialogCard, [System.Windows.Input.KeyboardNavigationMode]::Cycle)
    $c.Overlay.Visibility = [System.Windows.Visibility]::Visible
    $first = @($c.DialogButtons.Children | Where-Object IsEnabled | Select-Object -Last 1)
    $null = $c.Overlay.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action]{ [void]$script:SetupGui.Controls.DialogCard.MoveFocus([System.Windows.Input.TraversalRequest]::new([System.Windows.Input.FocusNavigationDirection]::First)) })
}

function Hide-SetupDialog {
    $gui = $script:SetupGui; $c = $gui.Controls
    $c.Overlay.Visibility = [System.Windows.Visibility]::Collapsed
    $gui.State.Dialog = $false
    foreach ($name in 'Header', 'StepperCard', 'PageScroll', 'Actions') { $c[$name].IsEnabled = $true }
    $c.DialogBody.Children.Clear(); $c.DialogButtons.Children.Clear()
}

function Show-SetupErrorDialog {
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][string]$Text, [string[]]$Detail = @())
    $body = @((New-SetupText $Text '' '0,0,0,8' 'TextFillColorPrimaryBrush'))
    foreach ($line in $Detail | Select-Object -First 8) { $body += (New-SetupMessage 'crit' (ConvertTo-SetupShown ([string]$line) 400)) }
    Show-SetupDialog $Title $body @(@{ Text = (Get-SetupText 'button.ok'); Id = 'Dialog.Ok'; Accent = $true; Cancel = $true })
}

function Show-SetupChangedDialog {
    <# The file was edited while the window was open: what differs, with a choice where the same setting changed in both places. #>
    $gui = $script:SetupGui; $model = $gui.Model
    $merge = Update-SetupFromDisk -Model $model
    $body = @(
        (New-SetupText (Get-SetupText 'dialog.changed.text' @((ConvertTo-SetupShown $model.ConfigPath 200))) '' '0,0,0,4' 'TextFillColorPrimaryBrush')
        (New-SetupMessage 'info' (Get-SetupText 'dialog.changed.info'))
    )
    $choices = @{}
    $fmt = { param($v) if ($null -eq $v) { '(none)' } else { ConvertTo-SetupShown (ConvertTo-SetupLiteral $(if ($v -is [Collections.IDictionary] -or $v -is [string] -or $v -is [bool] -or $v -is [ValueType]) { $v } else { @($v) })) 120 } }
    foreach ($collision in @($merge.Collisions)) {
        $path = [string]$collision.Path
        $body += (New-SetupText (Get-SetupText 'dialog.changed.collision' @((ConvertTo-SetupShown $path 80), (& $fmt $collision.Theirs), (& $fmt $collision.Ours))) '' '0,6,0,2' 'TextFillColorPrimaryBrush')
        $line = New-SetupStack 'Horizontal'
        $mine = New-SetupRadio "Collision.$path" (Get-SetupText 'button.keep.mine') '' $false "Dialog.Keep.Mine.$path"
        $theirs = New-SetupRadio "Collision.$path" (Get-SetupText 'button.keep.theirs') '' $false "Dialog.Keep.Theirs.$path"
        $mine.Add_Checked({ $choices[$path] = 'Ours'; Update-SetupChangedButton }.GetNewClosure())
        $theirs.Add_Checked({ $choices[$path] = 'Theirs'; Update-SetupChangedButton }.GetNewClosure())
        [void]$line.Children.Add($mine); [void]$line.Children.Add($theirs)
        $body += $line
    }
    $others = @($merge.DiskChanges | Where-Object { $p = $_; -not @($merge.Collisions | Where-Object { $_.Path -eq $p -or $p -like "$($_.Path)*" }).Count })
    if ($others.Count) { $body += (New-SetupText (Get-SetupText 'dialog.changed.disk' @((ConvertTo-SetupShown ($others -join ', ') 300))) 'SetHint') }
    $gui.State.Choices = $choices
    $gui.State.Collisions = @($merge.Collisions).Count
    $apply = {
        $resolution = @{}
        foreach ($key in $script:SetupGui.State.Choices.Keys) { $resolution[$key] = $script:SetupGui.State.Choices[$key] }
        try { [void](Update-SetupFromDisk -Model $script:SetupGui.Model -Resolution $resolution -Apply) }
        catch { Show-SetupErrorDialog (Get-SetupText 'dialog.error.title') (ConvertTo-SetupShown $_.Exception.Message 300); return }
        $script:SetupGui.State.Ack = $false
        Show-SetupScreen $script:SetupGui.State.Screen -KeepScroll
        Show-SetupToast (Get-SetupText 'dialog.changed.merged')
    }
    Show-SetupDialog (Get-SetupText 'dialog.changed.title') $body @(
        @{ Text = (Get-SetupText 'button.cancel'); Id = 'Dialog.Cancel'; Cancel = $true }
        @{ Text = $(if (@($merge.Collisions).Count) { Get-SetupText 'button.choose' } else { Get-SetupText 'button.reread' }); Id = 'Dialog.Reread'; Accent = $true; Action = $apply; Enabled = (@($merge.Collisions).Count -eq 0) }
    )
}

function Update-SetupChangedButton {
    $state = $script:SetupGui.State
    if ($state.DialogButtons.ContainsKey('Dialog.Reread')) { $state.DialogButtons['Dialog.Reread'].IsEnabled = $state.Choices.Count -ge $state.Collisions }
}

function Show-SetupDiscoverDialog {
    $gui = $script:SetupGui; $model = $gui.Model
    $hostBox = New-SetupTextBox '' 'Dialog.Discover.Server' (Get-SetupText 'dialog.discover.server')
    $commandHost = New-SetupStack
    $problem = New-SetupText '' 'SetHint'
    $refresh = {
        $commandHost.Children.Clear()
        $name = $hostBox.Text.Trim()
        $why = if ($name) { Test-SetupHostName $name } else { $null }
        $problem.Text = if ($why) { $why } else { '' }
        $command = Get-SetupCommandLine -Root $model.Root -Name 'Discover' -Server $(if (-not $why) { $name } else { '' })
        [void]$commandHost.Children.Add((New-SetupCommandBox $command.Display 'Dialog.Discover'))
        if ($gui.State.DialogButtons.ContainsKey('Dialog.Discover.Run')) { $gui.State.DialogButtons['Dialog.Discover.Run'].IsEnabled = -not $why }
    }.GetNewClosure()
    $hostBox.Add_TextChanged({ & $refresh }.GetNewClosure())
    $body = @(
        (New-SetupText (Get-SetupText 'dialog.discover.text') '' '0,0,0,4' 'TextFillColorSecondaryBrush')
        (New-SetupLabeled (Get-SetupText 'dialog.discover.server') $hostBox (Get-SetupText 'dialog.discover.server.hint'))
        $problem
        (New-SetupText (Get-SetupText 'dialog.discover.command') 'SetHint')
        $commandHost
    )
    $run = {
        $name = $hostBox.Text.Trim()
        try {
            $handle = Start-SetupCommand -Model $model -Name 'Discover' -Server $name
            $gui.State.DiscoverRan = $true
            $lines = if ($handle.Fake) { @($handle.Result.Lines) } else { @() }
            $after = @((New-SetupText (Get-SetupText 'dialog.discover.after') '' '0,0,0,4' 'TextFillColorPrimaryBrush'))
            if ($lines.Count) { $after += (New-SetupOutputBox $lines 'Dialog.Discover.Output') }
            Show-SetupDialog (Get-SetupText 'dialog.discover.title') $after @(@{ Text = (Get-SetupText 'button.ok'); Id = 'Dialog.Discover.Done'; Accent = $true; Cancel = $true; Action = { Show-SetupScreen 'Servers' -KeepScroll } })
        }
        catch { Show-SetupErrorDialog (Get-SetupText 'dialog.discover.title') (ConvertTo-SetupShown $_.Exception.Message 300) }
    }.GetNewClosure()
    Show-SetupDialog (Get-SetupText 'dialog.discover.title') $body @(
        @{ Text = (Get-SetupText 'button.cancel'); Id = 'Dialog.Cancel'; Cancel = $true }
        @{ Text = (Get-SetupText 'button.discover.run'); Id = 'Dialog.Discover.Run'; Accent = $true; Action = $run; Keep = $true }
    )
    & $refresh
}

function Show-SetupRestartDialog {
    $body = @((New-SetupText (Get-SetupText 'dialog.uac.text') '' '' 'TextFillColorPrimaryBrush'))
    $go = {
        $gui = $script:SetupGui
        try {
            [void](Start-SetupCommand -Model $gui.Model -Name 'RestartElevated')
            if (-not $gui.Model.Demo) { $gui.Window.Close() }
        }
        catch { Show-SetupErrorDialog (Get-SetupText 'dialog.uac.title') (ConvertTo-SetupShown $_.Exception.Message 300) }
    }
    Show-SetupDialog (Get-SetupText 'dialog.uac.title') $body @(
        @{ Text = (Get-SetupText 'button.cancel'); Id = 'Dialog.Cancel'; Cancel = $true }
        @{ Text = (Get-SetupText 'button.continue').Replace('_', ''); Id = 'Dialog.Restart'; Accent = $true; Action = $go }
    )
}

# ---- the actions -------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupNextScreen {
    param([string]$Screen, [int]$Step)
    $flow = Get-SetupFlow
    $index = [array]::IndexOf($flow, $Screen) + $Step
    if ($index -lt 0) { return 'Home' }
    if ($index -ge $flow.Count) { return 'Review' }
    return $flow[$index]
}

function Invoke-SetupGuiSave {
    $gui = $script:SetupGui; $model = $gui.Model; $state = $gui.State
    if ($model.Demo) {
        $model.Saved = $true
        $model.SaveResult = [pscustomobject]@{ Saved = $true; Applied = @(); BackupPath = $script:SetupDemoBackup; CredentialSaved = $false; CredentialError = '' }
        Show-SetupScreen 'Start'
        return
    }
    if (Test-SetupFileChanged -Model $model) { Show-SetupChangedDialog; return }
    $credential = $null
    $password = $state.PasswordBox
    try {
        $mail = Get-SetupMail -Model $model
        if ($mail.Enabled -and $mail.Authentication -ieq 'Basic' -and $password.SecurePassword.Length -gt 0 -and $model.MailAccount.Trim()) {
            $credential = [pscredential]::new($model.MailAccount.Trim(), $password.SecurePassword)
        }
        [void](Save-SetupModel -Model $model -MailCredential $credential)
        $state.Ack = $false
        Show-SetupScreen 'Start'
    }
    catch {
        $code = if ($_.Exception.Data.Contains('Code')) { [string]$_.Exception.Data['Code'] } else { '' }
        if ($code -eq 'FileChanged') { Show-SetupChangedDialog }
        elseif ($code -eq 'SaveNotAllowed') {
            $detail = if ($_.Exception.Data.Contains('Detail')) { @($_.Exception.Data['Detail'] | ForEach-Object { [string]$_ }) } else { @() }
            Update-SetupFromRefusal -Model $model -Detail $detail
            $accounts = @($detail | Where-Object { $_ -notin 'NotElevated', 'WritableFolder' })
            Show-SetupErrorDialog (Get-SetupText 'dialog.save.refused') (ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '') 400) $accounts
            Show-SetupScreen 'Review' -KeepScroll -NoFocus
        }
        else {
            $detail = if ($_.Exception.Data.Contains('Detail')) { @($_.Exception.Data['Detail']) } else { @() }
            Show-SetupErrorDialog (Get-SetupText 'dialog.error.title') (ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '') 300) $detail
        }
    }
    finally { $password.Clear(); $credential = $null }
}

function Start-SetupPoll {
    <# Reads the commands that run without a window, every 300 ms, until each has ended: the lines it printed go to the page. #>
    $gui = $script:SetupGui
    if ($null -ne $gui.State.Poll) { if (-not $gui.State.Poll.IsEnabled) { $gui.State.Poll.Start() }; return }
    $timer = [System.Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(300)
    $timer.Add_Tick({
            param($sender, $e)
            $gui = $script:SetupGui
            $changed = $false
            foreach ($name in @($gui.State.Handles.Keys)) {
                $result = Receive-SetupCommand -Handle $gui.State.Handles[$name]
                if ($result.Done) { $gui.State.Runs[$name] = $result; [void]$gui.State.Handles.Remove($name); $changed = $true }
            }
            if (-not $gui.State.Handles.Count) { $gui.State.Poll.Stop() }
            if ($changed -and $gui.State.Screen -eq 'Start') { Show-SetupScreen 'Start' -KeepScroll }
        })
    $gui.State.Poll = $timer
    $timer.Start()
}

function Invoke-SetupAccessQueue {
    <# The access tests, one server at a time, the next one only when the window has painted the answer of the one before. #>
    $gui = $script:SetupGui; $state = $gui.State
    if (-not $state.AccessQueue.Count) { return }
    $name = $state.AccessQueue.Dequeue()
    $state.Access[$name.ToUpperInvariant()] = 'Running'
    Show-SetupScreen 'Servers' -KeepScroll -NoFocus
    $null = $gui.Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{
            $gui = $script:SetupGui
            $name = $gui.State.AccessCurrent
            $gui.State.Access[$name.ToUpperInvariant()] = Test-SetupServerAccess -Model $gui.Model -Name $name
            if ($gui.State.Screen -eq 'Servers') { Show-SetupScreen 'Servers' -KeepScroll -NoFocus }
            if ($gui.State.AccessQueue.Count) { $gui.State.AccessCurrent = $gui.State.AccessQueue.Peek(); Invoke-SetupAccessQueue }
        })
    $state.AccessCurrent = $name
}

function Invoke-SetupAction {
    <# Every click, key and choice of the window comes here: it calls the model, then shows what changed. An error is shown in a dialog, never left to the dispatcher. #>
    param([Parameter(Mandatory)][string]$Name, $Value)
    $gui = $script:SetupGui
    if ($null -eq $gui) { return }
    $model = $gui.Model; $state = $gui.State
    try {
        switch ($Name) {
            'Mode' { $model.Mode = [string]$Value; Update-SetupChrome }
            'Next' {
                if ($state.Screen -eq 'Home') { Show-SetupScreen 'Check' }
                elseif ($state.Screen -eq 'Review') { Invoke-SetupGuiSave }
                elseif ($state.Screen -eq 'Start') { $gui.Window.Close() }
                else { Show-SetupScreen (Get-SetupNextScreen $state.Screen 1) }
            }
            'Back' { if ($state.Screen -notin 'Home', 'Start') { Show-SetupScreen (Get-SetupNextScreen $state.Screen -1) } }
            'Go' { if ($state.Screen -ne 'Start') { Show-SetupScreen ([string]$Value) } }
            'Restart' { Show-SetupRestartDialog }
            'AddServer' {
                $problem = Add-SetupServer -Model $model -Name $state.NewServer
                if ($problem) { $state.ServerMessage.Children.Clear(); [void]$state.ServerMessage.Children.Add((New-SetupMessage 'warn' $problem)); return }
                $state.NewServer = ''
                $state.Ack = $false
                Show-SetupScreen 'Servers' -KeepScroll -NoFocus
                $box = Find-SetupControl -Id 'Servers.NewName'
                if ($null -ne $box) { [void]$box.Focus() }
            }
            'RemoveServer' { $problem = Remove-SetupServer -Model $model -Name ([string]$Value); $state.Access.Remove(([string]$Value).ToUpperInvariant()); $state.Ack = $false; Show-SetupScreen 'Servers' -KeepScroll }
            'CheckAccess' {
                $state.AccessQueue.Clear()
                foreach ($server in @(Get-SetupServer -Model $model)) { $state.AccessQueue.Enqueue($server.Name) }
                if ($state.AccessQueue.Count) { $state.AccessCurrent = $state.AccessQueue.Peek(); Invoke-SetupAccessQueue }
            }
            'Discover' { Show-SetupDiscoverDialog }
            'AddFound' {
                foreach ($found in @((Get-SetupDiscovered -Model $model -Ran:$state.DiscoverRan).Missing)) { [void](Add-SetupServer -Model $model -Name $found) }
                $state.Ack = $false
                Show-SetupScreen 'Servers' -KeepScroll
            }
            'SetUse' { [void](Set-SetupServerUse -Model $model -Name $Value[0] -Use $Value[1]); $state.Ack = $false; Show-SetupScreen 'Roles' -KeepScroll -NoFocus; Update-SetupChrome }
            'SetDecommission' { [void](Set-SetupServerDecommission -Model $model -Name $Value[0] -Value $Value[1]); $state.Ack = $false; Show-SetupScreen 'Roles' -KeepScroll -NoFocus }
            'SetSource' { [void](Set-SetupSource -Model $model -Key $Value[0] -On $Value[1]); $state.Ack = $false; Show-SetupScreen 'Collection' -KeepScroll -NoFocus }
            'SetDetail' { [void](Set-SetupDetail -Model $model -Path $Value[0] -On $Value[1]); $state.Ack = $false; Show-SetupScreen 'Collection' -KeepScroll -NoFocus }
            'OverrideServer' { $state.OverrideServer = [string]$Value; $state.OverrideOpen = $true; Show-SetupScreen 'Collection' -KeepScroll -NoFocus }
            'SetServerSource' { [void](Set-SetupServerSource -Model $model -Name $Value[0] -Key $Value[1] -State $Value[2]); $state.Ack = $false; $state.OverrideOpen = $true; Show-SetupScreen 'Collection' -KeepScroll -NoFocus }
            'Preset' {
                if ($Value -eq 'Custom') { $state.CustomHistory = $true } else { $state.CustomHistory = $false; [void](Set-SetupHistoryPreset -Model $model -Preset ([string]$Value)) }
                $state.Ack = $false
                Show-SetupScreen 'Storage' -KeepScroll -NoFocus
            }
            'TypeNumber' { [void](Set-SetupNumber -Model $model -Path $Value[0] -Text $Value[1]); $state.Ack = $false; Update-SetupLive }
            'TypeText' { [void](Set-SetupSetting -Model $model -Path $Value[0] -Value ([string]$Value[1])); $state.Ack = $false; Update-SetupLive }
            'SetText' { [void](Set-SetupSetting -Model $model -Path $Value[0] -Value ([string]$Value[1])); $state.Ack = $false; Update-SetupLive }
            'TypeAddress' { [void](Set-SetupMailAddress -Model $model -Text ([string]$Value)); $state.Ack = $false; Update-SetupLive }
            'SetFormat' { [void](Set-SetupFormat -Model $model -Format $Value[0] -On $Value[1]); $state.Ack = $false; Update-SetupLive }
            'SetTask' { [void](Set-SetupTask -Model $model -Class $Value[0] -Included $Value[1]); $state.Ack = $false; Update-SetupChrome }
            'SetMailOn' { [void](Set-SetupSetting -Model $model -Path 'Mail.Enabled' -Value $Value); $state.Ack = $false; Show-SetupScreen 'Mail' -KeepScroll -NoFocus }
            'SetEncryption' { [void](Set-SetupMailEncryption -Model $model -Value ([string]$Value)); $state.Ack = $false; Show-SetupScreen 'Mail' -KeepScroll -NoFocus }
            'Ack' { $state.Ack = [bool]$Value; Update-SetupChrome }
            'RunStep' {
                $step = [string]$Value
                try {
                    $handle = Start-SetupCommand -Model $model -Name $step
                    if ($handle.Style -eq 'Capture' -and -not $handle.Fake) { $state.Runs[$step] = 'Running'; $state.Handles[$step] = $handle; Start-SetupPoll }
                    elseif ($handle.Fake) { $state.Runs[$step] = $handle.Result }
                    else { $state.Runs[$step] = [pscustomobject]@{ Done = $true; ExitCode = $null; Lines = @(); Style = $handle.Style } }
                }
                catch { $state.Runs[$step] = [pscustomobject]@{ Error = (ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '') 300) } }
                Show-SetupScreen 'Start' -KeepScroll -NoFocus
            }
            'Theme' { Set-SetupTheme -Theme ([string]$Value) }
        }
    }
    catch {
        Show-SetupErrorDialog (Get-SetupText 'dialog.error.title') (ConvertTo-SetupShown ($_.Exception.Message -replace '^\[[A-Za-z]+\]\s*', '') 300)
    }
}

function Update-SetupLive {
    <# A box was typed in: the messages of the page, the footer and the buttons follow, the page is not rebuilt (the caret stays where it is). #>
    $gui = $script:SetupGui; $state = $gui.State
    if ($null -ne $state.ProblemHost -and $state.Screen -in 'Servers', 'Collection', 'Storage', 'Schedule', 'Mail') { Update-SetupProblemHost $state.ProblemHost $state.Screen -ErrorsOnly:($state.Screen -ne 'Servers') }
    Update-SetupChrome
}

function Set-SetupTheme {
    param([Parameter(Mandatory)][string]$Theme)
    $gui = $script:SetupGui
    $choice = @('System', 'Light', 'Dark') | Where-Object { $_ -ieq $Theme } | Select-Object -First 1
    if (-not $choice) { return }
    $gui.State.Theme = $choice
    $gui.Look = Initialize-SetupGuiTheme -Theme $choice -Folder $gui.AssemblyFolder
    Set-SetupGuiTheme -Window $gui.Window -Look $gui.Look
    $gui.Controls.PrimaryButton.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'AccentButtonStyle')
    Show-SetupScreen $gui.State.Screen -KeepScroll -NoFocus
}

# ---- the window ---------------------------------------------------------------------------------------------------------------------------------------------

function New-SetupWindow {
    <#
        The window of a model, built and not shown. The XAML is the file of the package that the signed manifest lists, read once through a handle that denies writing
        and loaded from that buffer. AssemblyFolder is the folder that the window system must have been loaded from (the package's powershell folder); AllowUnverified
        is for a development tree that has no manifest. PackageRoot is where the definition is read from (the package folder; the folder of the model when it is the same).
    #>
    param([Parameter(Mandatory)]$Model, [ValidateSet('System', 'Light', 'Dark')][string]$Theme = 'System', [string]$AssemblyFolder = $PSHOME, [string]$PackageRoot, [switch]$AllowUnverified)
    if (-not $PackageRoot) { $PackageRoot = $Model.Root }
    $look = Initialize-SetupGuiTheme -Theme $Theme -Folder $AssemblyFolder
    $read = Read-SetupVerifiedFile -Root $PackageRoot -Relative $script:SetupGuiXaml -AllowUnverified:$AllowUnverified
    $stream = [IO.MemoryStream]::new($read.Bytes)
    try { $window = [System.Windows.Markup.XamlReader]::Load($stream) } finally { $stream.Dispose() }
    $window.Title = Get-SetupText 'title'
    Set-SetupGuiTheme -Window $window -Look $look
    $controls = @{}
    foreach ($name in 'Root', 'DemoBanner', 'DemoText', 'Header', 'BrandGlyph', 'HeaderEyebrow', 'HeaderTitle', 'HeaderSub', 'ThemeBox', 'VersionText', 'StepperCard', 'StepsPanel', 'StepContext',
        'PageScroll', 'Actions', 'BackButton', 'FooterText', 'PrimaryButton', 'Overlay', 'DialogCard', 'DialogTitle', 'DialogBody', 'DialogButtons', 'ToastBorder', 'ToastText') {
        $controls[$name] = $window.FindName($name)
        if ($null -eq $controls[$name]) { throw (New-SetupError 'XamlControlMissing' "The window definition has no control named $name.") }
    }
    $password = [System.Windows.Controls.PasswordBox]::new()
    $password.MaxLength = 256
    $state = @{
        Screen = 'Home'; Visited = @{}; Ack = $false; Dialog = $false; Access = @{}; AccessQueue = [Collections.Generic.Queue[string]]::new(); AccessCurrent = ''; Runs = @{}; Handles = @{}
        Poll = $null; ToastTimer = $null; DiscoverRan = $false; NewServer = ''; OverrideServer = ''; OverrideOpen = $false; CustomHistory = $false; TwoColumn = [Collections.Generic.List[object]]::new()
        ProblemHost = $null; ServerMessage = $null; PasswordBox = $password; DialogButtons = @{}; Choices = @{}; Collisions = 0; Theme = $Theme
    }
    $script:SetupGui = @{ Window = $window; Controls = $controls; Model = $Model; Look = $look; State = $state; AssemblyFolder = $AssemblyFolder }
    $controls.BrandGlyph.Text = [string][char]0xE713
    $controls.HeaderEyebrow.Text = Get-SetupText 'eyebrow'
    $controls.HeaderTitle.Text = Get-SetupText 'header'
    $controls.HeaderSub.Text = Get-SetupText 'subtitle'
    $controls.VersionText.Text = (Get-SetupText 'version' @('3.3')) + '  ' + [char]0x00B7 + '  Nicolas Fabert'
    if ($Model.Demo) { $controls.DemoText.Text = Get-SetupText 'demo.banner'; $controls.DemoBanner.Visibility = [System.Windows.Visibility]::Visible }
    foreach ($choice in 'System', 'Light', 'Dark') { [void]$controls.ThemeBox.Items.Add((Get-SetupText ('theme.' + $choice.ToLowerInvariant()))) }
    $controls.ThemeBox.SelectedIndex = @{ System = 0; Light = 1; Dark = 2 }[$Theme]
    Set-SetupName $controls.ThemeBox 'Theme' (Get-SetupText 'theme.label')
    $controls.ThemeBox.Add_SelectionChanged({ param($s, $e) if ($s.IsDropDownOpen -or $s.IsKeyboardFocusWithin) { Invoke-SetupAction 'Theme' @('System', 'Light', 'Dark')[$s.SelectedIndex] } })
    $controls.PrimaryButton.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'AccentButtonStyle')
    $controls.PrimaryButton.IsDefault = $false
    $controls.PrimaryButton.Add_Click({ Invoke-SetupAction 'Next' })
    $controls.BackButton.Add_Click({ Invoke-SetupAction 'Back' })
    $window.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq [System.Windows.Input.Key]::Escape -and $script:SetupGui.State.Dialog) {
                $cancel = @($script:SetupGui.Controls.DialogButtons.Children | Where-Object { $_.IsCancel }) | Select-Object -First 1
                if ($null -ne $cancel) { $e.Handled = $true; $cancel.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
                else { $e.Handled = $true; Hide-SetupDialog }
            }
        })
    $window.Add_SizeChanged({ Update-SetupLayout })
    $window.Add_Closed({
            $gui = $script:SetupGui
            if ($null -ne $gui) {
                $gui.State.PasswordBox.Clear()
                foreach ($timer in $gui.State.Poll, $gui.State.ToastTimer) { if ($null -ne $timer) { $timer.Stop() } }
                Close-SetupModel -Model $gui.Model
            }
        })
    if ($Model.Mode) { $state.Screen = 'Home' }
    Show-SetupScreen 'Home' -NoFocus
    return $script:SetupGui
}

function Show-SetupWindow {
    <# Shows the window of a model and returns when it is closed. #>
    param([Parameter(Mandatory)]$Model, [ValidateSet('System', 'Light', 'Dark')][string]$Theme = 'System', [string]$AssemblyFolder = $PSHOME, [string]$PackageRoot, [switch]$AllowUnverified)
    Enter-SetupModelLock -Model $Model
    try { $gui = New-SetupWindow -Model $Model -Theme $Theme -AssemblyFolder $AssemblyFolder -PackageRoot $PackageRoot -AllowUnverified:$AllowUnverified }
    catch { Close-SetupModel -Model $Model; throw }
    try { [void]$gui.Window.ShowDialog() }
    finally { $gui.State.PasswordBox.Clear(); Close-SetupModel -Model $Model }
}

# SIG # Begin signature block
# MIImKgYJKoZIhvcNAQcCoIImGzCCJhcCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCB8SQSy2cVzRgyj
# vRlsrJF/qhTONzfHflYHNAPZnxTxp6CCDW8wggZyMIIEWqADAgECAghkM1HTxzif
# CDANBgkqhkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMx
# EDAOBgNVBAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8G
# A1UEAwwoU1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAe
# Fw0xNjA2MjQyMDQ0MzBaFw0zMTA2MjQyMDQ0MzBaMHgxCzAJBgNVBAYTAlVTMQ4w
# DAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENv
# cnAxNDAyBgNVBAMMK1NTTC5jb20gQ29kZSBTaWduaW5nIEludGVybWVkaWF0ZSBD
# QSBSU0EgUjEwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCfgxNzqrDG
# bSHL24t6h3TQcdyOl3Ka5LuINLTdgAPGL0WkdJq/Hg9Q6p5tePOf+lEmqT2d0bKU
# Vz77OYkbkStW72fL5gvjDjmMxjX0jD3dJekBrBdCfVgWQNz51ShEHZVkMGE6ZPKX
# 13NMfXsjAm3zdetVPW+qLcSvvnSsXf5qtvzqXHnpD0OctVIFD+8+sbGP0EmtpuNC
# GVQ/8y8Ooct8/hP5IznaJRy4PgBKOm8yMDdkHseudQfYVdIYyQ6KvKNc8HwKp4WB
# wg6vj5lc02AlvINaaRwlE81y9eucgJvcLGfE3ckJmNVz68Qho+Uyjj4vUpjGYDdk
# jLJvSlRyGMwnh/rNdaJjIUy1PWT9K6abVa8mTGC0uVz+q0O9rdATZlAfC9KJpv/X
# gAbxwxECMzNhF/dWH44vO2jnFfF3VkopngPawismYTJboFblSSmNNqf1x1KiVgMg
# Lzh4gL32Bq5BNMuURb2bx4kYHwu6/6muakCZE93vUN8BuvIE1tAx3zQ4XldbyDge
# VtSsSKbt//m4wTvtwiS+RGCnd83VPZhZtEPqqmB9zcLlL/Hr9dQg1Zc0bl0EawUR
# 0tOSjAknRO1PNTFGfnQZBWLsiePqI3CY5NEv1IoTGEaTZeVYc9NMPSd6Ij/D+KNV
# t/nmh4LsRR7Fbjp8sU65q2j3m2PVkUG8qQIDAQABo4H7MIH4MA8GA1UdEwEB/wQF
# MAMBAf8wHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKSle44gCUNplkwMAYIKwYBBQUH
# AQEEJDAiMCAGCCsGAQUFBzABhhRodHRwOi8vb2NzcHMuc3NsLmNvbTARBgNVHSAE
# CjAIMAYGBFUdIAAwEwYDVR0lBAwwCgYIKwYBBQUHAwMwOwYDVR0fBDQwMjAwoC6g
# LIYqaHR0cDovL2NybHMuc3NsLmNvbS9zc2wuY29tLXJzYS1Sb290Q0EuY3JsMB0G
# A1UdDgQWBBRUwv4QlQCTzWr158DX2bJLuI8M4zAOBgNVHQ8BAf8EBAMCAYYwDQYJ
# KoZIhvcNAQELBQADggIBAPUPJodwr5miyvXWyfCNZj05gtOII9iCv49UhCe204MH
# 154niU2EjlTRIO5gQ9tXQjzHsJX2vszqoz2OTwbGK1mGf+tzG8rlQCbgPW/M9r1x
# xs19DiBAOdYF0q+UCL9/wlG3K7V7gyHwY9rlnOFpLnUdTsthHvWlM98CnRXZ7WmT
# V7pGRS6AvGW+5xI+3kf/kJwQrfZWsqTU+tb8LryXIbN2g9KR+gZQ0bGAKID+260P
# Z+34fdzZcFt6umi1s0pmF4/n8OdX3Wn+vF7h1YyfE7uVmhX7eSuF1W0+Z0duGwdc
# +1RFDxYRLhHDsLy1bhwzV5Qe/kI0Ro4xUE7bM1eV+jjk5hLbq1guRbfZIsr0WkdJ
# LCjoT4xCPGRo6eZDrBmRqccTgl/8cQo3t51Qezxd96JSgjXktefTCm9r/o35pNfV
# HUvnfWII+NnXrJlJ27WEQRQu9i5gl1NLmv7xiHp0up516eDap8nMLDt7TAp4z5T3
# NmC2gzyKVMtODWgqlBF1JhTqIDfM63kXdlV4cW3iSTgzN9vkbFnHI2LmvM4uVEv9
# XgMqyN0eS3FE0HU+MWJliymm7STheh2ENH+kF3y0rH0/NVjLw78a3Z9UVm1F5VPz
# iIorMaPKPlDRADTsJwjDZ8Zc6Gi/zy4WZbg8Zv87spWrmo2dzJTw7XhQf+xkR6Od
# MIIG9TCCBN2gAwIBAgIQBof4ljXihJpmCqqt2mhAWzANBgkqhkiG9w0BAQsFADB4
# MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24x
# ETAPBgNVBAoMCFNTTCBDb3JwMTQwMgYDVQQDDCtTU0wuY29tIENvZGUgU2lnbmlu
# ZyBJbnRlcm1lZGlhdGUgQ0EgUlNBIFIxMB4XDTI2MTAxMzAyNDgwMloXDTI3MTAx
# MzAyNDgwMlowXDELMAkGA1UEBhMCRlIxGzAZBgNVBAcMEkNoYW50ZWxvdXAtRW4t
# QnJpZTEXMBUGA1UECgwOTmljb2xhcyBGYWJlcnQxFzAVBgNVBAMMDk5pY29sYXMg
# RmFiZXJ0MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAsg6CT0mFQ4jB
# V2plIS4uWFSoVqRHd82Y7XYZ4CUTe/7nPBRUlXXdKTZMMHzGgiG8dEXNE8K1Xe90
# Dgl/FnorzAFlrNWSwf6t27UAUw9xkqtRDVVpVgpixpWkAwjcQeLG+YMqBkGbFi35
# TGvS23lPFWvLp4DxARrv15MtZ/NjNTCAAGUlMP2hFVBknEmrnYjEGyeJ93sl20RS
# WXQQLNqlenBdkGCrQW4XjHtRjJAEqAC68hN6nWevopSQ8CLUV7A1RFfHFarDrzrL
# zr0/NjIdSyIfM9hShln31NDrktB6Ups2XIyrtPDNB7fjkW4jpLlOqQGfYKsU9ErE
# 4SnFsh0yOOjitegyh1RvZ9wH++3DF4CmJfTli5l/gEIm8xCCryxI+K5EogW3wu1y
# u8NT2hcvHjdh7OpRyPyFAuLZ8MfX7kPAJpnuCeOuktzY/20eVD8bDglj+4zgqzsn
# cR/t6T/7w1/HxpRyrVoKvEyRx+mphYh5jMdEa0BjxOL0vAJpdGZSfXGmPm/yPqRn
# 5STTkMtzkVQXPbcvgKM0luzFcQKPHk3qdHLEXa8gf93ktYDbLE5Wd2UHrXz3SZxN
# URHPdIXCr1qgrqQve7041kMpzrkDI5DnG2lvRG4108gp02bHG0muKyZlDdCOra7h
# Zonu2nO79sFallruzzNi0o994PoWksUCAwEAAaOCAZUwggGRMAwGA1UdEwEB/wQC
# MAAwHwYDVR0jBBgwFoAUVML+EJUAk81q9efA19myS7iPDOMwegYIKwYBBQUHAQEE
# bjBsMEgGCCsGAQUFBzAChjxodHRwOi8vY2VydC5zc2wuY29tL1NTTGNvbS1TdWJD
# QS1Db2RlU2lnbmluZy1SU0EtNDA5Ni1SMS5jZXIwIAYIKwYBBQUHMAGGFGh0dHA6
# Ly9vY3Nwcy5zc2wuY29tMFEGA1UdIARKMEgwCAYGZ4EMAQQBMDwGDCsGAQQBgqkw
# AQMDATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3JlcG9zaXRv
# cnkwEwYDVR0lBAwwCgYIKwYBBQUHAwMwTQYDVR0fBEYwRDBCoECgPoY8aHR0cDov
# L2NybHMuc3NsLmNvbS9TU0xjb20tU3ViQ0EtQ29kZVNpZ25pbmctUlNBLTQwOTYt
# UjEuY3JsMB0GA1UdDgQWBBRoUx3630l9wA1fUpkKkw2GUIxl/jAOBgNVHQ8BAf8E
# BAMCB4AwDQYJKoZIhvcNAQELBQADggIBAE3oj6cNuwlDToi1BwjgsA5djfRN4DIi
# BYDFZIRYaIRe/rEdnItz3aqQQdFuwXnJA/MQEmi2WAGek8GeZF+R41s8FbcDxBUE
# BoSt98TuBE+0xgxQWDiPhhXaX1Aw9V0GF4ZnlfCSw1eu2KiASaKn7Bo0PLbEAXff
# vftRXof/kyqtw8iID6I4Rhrf5DI3WVZQodakUUmWnbnziWvEZOWbNOfzwP+7BwEt
# 7jQANfbmEfb4p75rfy5dQVwniTDSvdo6xkrbe1Cr93GS7cJta18IG5CoIVUmdK+s
# W38B1sLuy8Mi0MstMXV3004yaRuzLdNaAM0f9WAFerxemiQC0kdmA44/lWV3lVkM
# WJSwkHBkkSg8Eh0hxcGzTH2xmtDhLJHNNLRwkI9u2Ur+HbLCt50oBgSV8BcCs/1i
# qi884iC/yuX+HIv9YgTUNZ8c4lLaq4VuliJpXLu2buHIsTkO0v0+5oCM91zjTVZm
# ULeH38N0Vr83psiJVuBSxQyt5nRVrpYz7FACq5gtXELkyViq/rGOlJKaRrgQ6WWq
# eoIXqKhVFAdP/jAEm2M8ezoVYsUgPyKY2OcuecV9coulAcxUIUydx6qYiOfsGj5u
# Dy7l4aYjvB771wkUMzUQwxzcDYXJtMMTaWRe6n9EemR67jc73u5CJyFg3PfA5WR1
# wZislcdCZuS6MYIYETCCGA0CAQEwgYwweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgM
# BVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIG
# A1UEAwwrU1NMLmNvbSBDb2RlIFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBS
# MQIQBof4ljXihJpmCqqt2mhAWzANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3
# AgEMMQowCKACgAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCBwZScvnRka
# HV86vu4y/1LDRmkWBJER8JPeB7zNdVB8vTANBgkqhkiG9w0BAQEFAASCAgCm6OAC
# onSXwe0E7B2C70gYhS2IKjqmim4AmgUNp5l6PN/Y7bw8D1z8UmHuEfcmG5aJsL18
# cM32Nv/NpSB/YSlYOyEToLwdi7TTbbgLcPkn2aO2FFO6k3fDyj5Umekito7Yfe23
# 94f/GDyJwQQbXqM6Om5W1EXo38XZC+yabcP3WxQMSbbalooUhyCh30Iaq5TZOqkX
# T7b9WrE6rzElBP7rrXupdq+4bq5TupWzN5GzQs+aP62FK9QB4UDsEDaxVFMk0Sq1
# iVgBJ+N+txFsGYsm8K03dPWHsjDibanCJR8QmBheCispkbnefYwpw+E+JpCQkv8j
# Ms00EKrHojZ8a0EH2tPxiuavQuBuQ/bA+VTC9VY/IopCiLJizgqGQ22bXYXMjMwd
# 5wF9KBI4743+9NEza+I/UDEmYdtvPOT6ZJv0pkiX9S8arBS+s4FFZ38RbyiND7Cm
# pkiUEpdFA4OaY4USfVBpg8XOB/3aSSmjtvM/lJieneCE527/JU29vwxf0XKYYwpY
# YSrgEYOA3kDqQTOIOsEoLuezwXaE4/B8a4LhAhjFoGzN/o9yBe8fUrOOK/qCTMHJ
# vyPY4/bmbeMwiz0xSxs3lbju+iOC/pGpHWIG9SCm3r2WtRyNY9pRXa1ldEYaWZWK
# DbvhE+pNQKr+RjhB42MVCMOrfnr3dwqrZFkr7aGCFM4wghTKBgorBgEEAYI3AwMB
# MYIUujCCFLYGCSqGSIb3DQEHAqCCFKcwghSjAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEIJa+4XPe0PltizbVXY7gMlSA6UknjvdjF6+bnEDJAKTZAghuupTBswit
# ZBgPMjAyNjEyMDgxMjIxMzVaMAMCAQECEH92pdFRKcKf+Kkc8qd3ctKgghGnMIIE
# 8zCCAtugAwIBAgIQVEP4N71a7hgBhHK4XNqO4zANBgkqhkiG9w0BAQsFADByMQsw
# CQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24xETAP
# BgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFtcGluZyBJ
# c3N1aW5nIFJTQSBDQSAyMB4XDTI2MDYxMjE3MjI0NloXDTM2MDYwOTE3MjI0NVow
# bjELMAkGA1UEBhMCVVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9u
# MREwDwYDVQQKDAhTU0wgQ29ycDEqMCgGA1UEAwwhU1NMLmNvbSBUaW1lc3RhbXBp
# bmcgVW5pdCAyMDI2IEUxMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE6CWLuGYT
# LkiSOPMLNskOBthXsIhRSA46feOQwvSLcDaNh6vxUzBKEx1KdFBRFs7OHrnH/K0V
# A6MbDQIFpUg0PaOCAVIwggFOMB8GA1UdIwQYMBaAFHCaZcFDgKP86bFkiW7xMJwJ
# Icl8ME0GCCsGAQUFBwEBBEEwPzA9BggrBgEFBQcwAoYxaHR0cDovL2NlcnQuc3Ns
# LmNvbS9TU0wuY29tLXRpbWVTdGFtcGluZy1JLVIyLmNlcjBRBgNVHSAESjBIMDwG
# DCsGAQQBgqkwAQMGATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29t
# L3JlcG9zaXRvcnkwCAYGZ4EMAQQCMBYGA1UdJQEB/wQMMAoGCCsGAQUFBwMIMEIG
# A1UdHwQ7MDkwN6A1oDOGMWh0dHA6Ly9jcmxzLnNzbC5jb20vU1NMLmNvbS10aW1l
# U3RhbXBpbmctSS1SMi5jcmwwHQYDVR0OBBYEFCesA1a6KGq6FzuDPUB/eagk7MM8
# MA4GA1UdDwEB/wQEAwIHgDANBgkqhkiG9w0BAQsFAAOCAgEAT3ZuzvwDnsIZTXBn
# +hjmuBXgzB12fbYxT9uYe6ZvhvpbZWKcyDQgacETkPw8k6yeqnYCYyFZ063lMPEq
# AhAD2nMG614Zh7PtHW9DWqfsgivxbPYBeN+t7UxgkYT3expbWMdPEqBtWVyHOvLc
# KvMxgJWfJjANwVkwVDfky/j7cf28+iimN8PKc7S/u8/LenRRnV2W2YfncRnkz9Cf
# s5nRDzaZguiHrrp2GxwgnNQSH4GBjHOl3PzLsnVbGoZKi4ZEjgXups4mGGOK7+GB
# 2HAlQn+OS944cHqlkH0gElt2WezoCNRpELph9qaxuBnjSEqXWWfgE6yGBwO0uxKN
# qpWVTHmAwr6SvBPofxubXIuEn9ivR4CLOuAxUSrJ41ZBg/qqG0oJjF6GkRKbxq7c
# yWSkEZYJhmKCg2Hg5fXHagOxiwbmn5JPZ1vhWCrbk3v/dTx2gvTK5+erC5H9/rTc
# ljUI776yd2rfhjfkpvyAsbtXs4D7nrnw8i9wor5+fdtRSJBVxqzLmykFftoL0Up2
# Q++tyKCUdribdcnrB4HKS3s+t3AjdcbA06DCL8GifQi9fL0yRBRNlA4o6BP+Sr75
# 5MaCNjURYZDvDyxJHBBT7cqjZIwsiR8s+6860noFbBBtdge2Iw7CPC/1Q31I27hV
# olS7B0yao3v8X2MtWy3msZlXTcEwggXdMIIDxaADAgECAgh7LJvTFoAymTANBgkq
# hkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNV
# BAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8GA1UEAwwo
# U1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAeFw0xNjAy
# MTIxNzM5MzlaFw00MTAyMTIxNzM5MzlaMHwxCzAJBgNVBAYTAlVTMQ4wDAYDVQQI
# DAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjEYMBYGA1UECgwPU1NMIENvcnBvcmF0
# aW9uMTEwLwYDVQQDDChTU0wuY29tIFJvb3QgQ2VydGlmaWNhdGlvbiBBdXRob3Jp
# dHkgUlNBMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA+Q/doyt9y9Aq
# /uxnhabnLhu6d+Hj9a+k7PpKXZHEV0drGHdrdvL9k+Q9D8IWngtmw1aUnheDhc5W
# 7/IW/QBi9SIJVOhlF05BueBPRpeqG8i4bmJeabFf2yoCfvxsyvNB2O3Q6Pw/YUjt
# sAMUHRAOSxngu07shmX/NvNeZwILnYZVYf16OO3+4hkAt2+hUGJ1dDyg+sglkrRu
# eiLH+B6h47LdkTGrKx0E/6VKBDfphaQzK/3i1lU0fBmkSmjHsqjTt8qhk4jrwZe8
# jPkd2SKEJHTHBD1qqSmTzOu4W+H+XyWqNFjIwSNUnRuYEcM4nH49hmylD0CGfAL0
# XAJPKMuucZ8POsgz/hElNer8usVgPdl8GNWyqdN1eANyIso6wx/vLOUuqfqeLLZR
# Rv2vA9bqYGjqhRY2a4XpHsCz3cQk3IAqgUFtlD7I4MmBQQCeXr9/xQiYohgsQkCz
# +W84J0tOgPQ9gUfgiHzqHM61dVxRLhwrfxpyKOcAtdF0xtfkn60Hk7ZTNTX8N+TD
# 9l0WviFz3pIK+KBjaryWkmo++LxlVZve9Q2JJgT8JRqmJWnLwm3KfOJZX5es6+8u
# yLzXG1k8K8zyGciTaydjGc/86Sb4ynGbf5P+NGeETpnr/LN4CTNwumamdu0bc+sa
# pQ3EIhMglFYKTixsTrH9z5wJuqIz7YcCAwEAAaNjMGEwHQYDVR0OBBYEFN0ECQei
# 9Xp9UlMSkpXuOIAlDaZZMA8GA1UdEwEB/wQFMAMBAf8wHwYDVR0jBBgwFoAU3QQJ
# B6L1en1SUxKSle44gCUNplkwDgYDVR0PAQH/BAQDAgGGMA0GCSqGSIb3DQEBCwUA
# A4ICAQAgGBGUKfsmnRweHnBh8ZVyk3EkrWiTWI4yrxuzcAP8JSt0hZA9eGr0uYul
# lzu1GJG7Hqf5QFuR+VWZrx4R0Fwdp2bjsZQHDDI5puobsHnYHZxwROOK3cT5lR+K
# OEM/AYWlR6c9RrK85SJo93uc2Cw+CiHILTOsv8WBmTF0wXVxxb6x8CNF9J1r/Blj
# naO8BMYYCyW7U4kPs4BQ3kXuRH+rlHhkmNP2KN2H2HBldPsOuRPrpw9hqTKWzN67
# 7WNMGLupQPegVG4giHF1GOp6tDRy4CMnd1y2kOqGJUCr7zMPy5+CvqIg+/a1LRrm
# woWxdA/7yGUCpFIBR91JIsG/2OtrrH7e7GMzFbcjCI/GD41BWt2OxbmP5UU/eNu6
# 0htAsf5xTT/ggaK6XrTsFeCT3QgffuFVmQsh3pOeCvvmo0m9NjD+53eyoHWXtS2B
# iBdlIPfakACfyVLMMso1fPU9D9gr1/UmbMkGNJYW6nBZGjJ5eQu2iH8PUkg9v2zY
# okQu0U63cljTiROV/kSr+NeLG26cvCygW9VqAK9fN+HV+hALmJyG5yaPzvDsbopX
# C4DjTrLAoGNhkLpVaDd0araS25+hhiK2ZScO7LafQmDkZ8K12kELxNOLYRu8+h+R
# K9dEB166KazZxenvU0ha64DxKFghzbAGVfsnP1OQcKkEHlcnuTCCBsswggSzoAMC
# AQICEFKdu8K4iYf1g4DgsOuiBjYwDQYJKoZIhvcNAQELBQAwfDELMAkGA1UEBhMC
# VVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMRgwFgYDVQQKDA9T
# U0wgQ29ycG9yYXRpb24xMTAvBgNVBAMMKFNTTC5jb20gUm9vdCBDZXJ0aWZpY2F0
# aW9uIEF1dGhvcml0eSBSU0EwHhcNMjYwNjEyMTY0MjE1WhcNNDEwMjEyMTczOTM5
# WjByMQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0
# b24xETAPBgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFt
# cGluZyBJc3N1aW5nIFJTQSBDQSAyMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIIC
# CgKCAgEAny+r5nNNkLwxRps2B3laUGNU9y7vWiJ5013yf0iXz65bQdwa9bjj8l/S
# keXqHGqfSh2Foae+80E8mDEf93oIwjsy2CX2cXmKxqtF8HJGYB4f6yRhKED50wkb
# OysL02IXf+/EZna44jffhhVz4OU/k52xQ/PnIg/uFhc2Wk+Sc/CHqAr+lYVkPz7L
# y5RqB9f1RKGr9JC37W1LgVdHC50dNIdsa3QXPhltYZubR3npE4Bbfi0joUW5n5O0
# ayweN45R/YVLxA0YGlp1OHVfVnsqXq8bhnw1Lc4kjJ6XOgXlOlw/a8ze57TvbduZ
# l3ehewTmvO0Aky/nqOWDS9IPPxdxdG6vprBbSuHlxNANBAbHTiFgkfZmf0dZYlT/
# AnZIoFxAq0HILPolf4OgWgET76SiWSlm2XYRIXwVjpeqG0plvXwRIQBzSiEJj7Qe
# QFnCvHx4gQMINvN3+yG/1rxhEbajGve0tTP3lX4PPOHVAE0QJp4ZzPI1YYJkhVRr
# iVVxVRU4Fsg4BPwP6I+YLmHb1tZ4RLwOFNLh/gJYDgPlChCoxOogFxXgwPZZrDyE
# RYB0aeOexW0OKacN4RRu9cqF2KKu/Ab5AL7eYDLVGUPrEEyYbIMApVKqpebc0/jD
# QniC+3rkauRAjgVc8m1ip/CQgG1Dw4Z9ulVRAY9VR6Za26LsTbUCAwEAAaOCAVEw
# ggFNMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKS
# le44gCUNplkwTQYIKwYBBQUHAQEEQTA/MD0GCCsGAQUFBzAChjFodHRwOi8vY2Vy
# dC5zc2wuY29tL1NTTGNvbS1Sb290Q0EtUlNBLTQwOTYtUjEuY2VyMD8GA1UdIAQ4
# MDYwNAYEVR0gADAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3Jl
# cG9zaXRvcnkwEwYDVR0lBAwwCgYIKwYBBQUHAwgwQgYDVR0fBDswOTA3oDWgM4Yx
# aHR0cDovL2NybHMuc3NsLmNvbS9TU0xjb20tUm9vdENBLVJTQS00MDk2LVIxLmNy
# bDAdBgNVHQ4EFgQUcJplwUOAo/zpsWSJbvEwnAkhyXwwDgYDVR0PAQH/BAQDAgGG
# MA0GCSqGSIb3DQEBCwUAA4ICAQBlFFvNMemA6iBiBYo56IKQjWhWuQaYKuo4qpf0
# KJNERAt1gz+HsA2SL3xA/V+EA8SRPNP9SvX0is+5mDsppYvpKyYGqYP36YFW0mbF
# 1F0ZtXxumCUUO/ZV5mBNKDf5Q4PY7Qb0eWAepUc0rNJr/Mvn5ZiXfJPxDb2xmcg8
# aRD652/nr+Ork2UBP0E43iJdI4LF7Vs29R3SGRLYZOxM15DI4QebsKRl0KDlf4Om
# YGCKc7umTxibkZtN1C1KWgnf9jadU/JwnySaYEBgx6/v+FVC6SGONziY7TcvI9MV
# +qYxHUPlOm6AaQP2dS4bjWXnm86ldCbUkxtOACumSfT97077JNiVa7PZ1IBkd/2P
# E1AC8gs7U+/Yk1BN9XRPIi15k/uA1xF9oeee5KGjyiGKkqIT7W8QkgUT5zeCinFK
# kcKafZMcROSVYpXtmtQqGGR2g4uPYqJ0K1hms6gJXrHt/34p8M9PrV8oNWe0Zl1E
# rDMtXndUg3qhJL4pA3ZUlo7w5lM5ml+A7ijr/3Gk2v4QRoDeE2ShmTXdHgtqo8L/
# fT119mYcETycE2NYGRXsBl3N0rzDsHRr8P3TrprqhRrX04iS0P7eQ+lDxgS3yhGn
# 3OzWGhDt9Gf2x1qe0/qdhFAVOkXxzMZz4Uat6xsAfzX0+/m8GEKW5Ojw/HY+kLvV
# wzSPOzGCAlYwggJSAgEBMIGGMHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhh
# czEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMM
# JVNTTC5jb20gVGltZXN0YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4Y
# AYRyuFzajuMwCwYJYIZIAWUDBAIBoIIBYDAaBgkqhkiG9w0BCQMxDQYLKoZIhvcN
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIwODEyMjEzNVowKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEIFA7
# 30lvCNKIhl0PlB4EfRDrTrg3cFeU8IQ2c7HWafP/MIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIERzBFAiEA7Yvbb4Jezr3LbPg6MB6JtBVQQjnkgFxT4z0pXktmAJICIAW3
# JFnOjdZb6MwOu3OuxVXVF2GZ8PODMQfaIcqCeu9i
# SIG # End signature block
