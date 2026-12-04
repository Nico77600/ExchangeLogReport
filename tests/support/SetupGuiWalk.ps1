#Requires -Version 7.4
<#
    Walks the setup console window in a single-threaded apartment, off screen, and prints what it found as one JSON line (RESULT=...). Run by Setup.Gui.Tests.ps1 in a
    child process: WPF needs an STA thread and the tests do not. Nothing here shows a window on the desktop of the person who runs it except one that is placed far off
    screen and closed again.
#>
param([Parameter(Mandatory)][string]$Package, [Parameter(Mandatory)][string]$Work)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
trap { [Console]::Error.WriteLine($_.ScriptStackTrace); break }
Import-Module (Join-Path $Package 'ExchangeLogReport.psd1') -Force 3>$null
. (Join-Path $Package 'src\Setup.Config.ps1')
. (Join-Path $Package 'src\Setup.Model.ps1')
. (Join-Path $Package 'src\Setup.Gui.ps1')
. (Join-Path $PSScriptRoot 'SetupFixtures.ps1')
# The check of the folders of this computer is stood in for: allowed, unless a scenario says it is not.
$script:Refuse = $false
function Test-SetupSaveAllowed {
    param([string]$Root, [Nullable[bool]]$Elevated)
    if ($script:Refuse) { [pscustomobject]@{ Allowed = $false; Reasons = @('WritableFolder'); Findings = @([pscustomobject]@{ Sid = 'S-1-5-11'; Path = 'C:\Tool\config'; Rights = 'Modify' }) } }
    else { [pscustomobject]@{ Allowed = $true; Reasons = @(); Findings = @() } }
}
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')

$script:Four = Get-SetupDemoConfigText
$screens = 'Home', 'Check', 'Servers', 'Roles', 'Collection', 'Storage', 'Schedule', 'Mail', 'Review', 'Start'
$result = [ordered]@{}

function Get-Node {
    param($Root)
    $stack = [Collections.Generic.Stack[object]]::new()
    $stack.Push($Root)
    while ($stack.Count) {
        $item = $stack.Pop()
        if ($item -isnot [System.Windows.DependencyObject]) { continue }
        $item
        foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($item)) { $stack.Push($child) }
    }
}

function Get-PageText {
    $out = [Collections.Generic.List[string]]::new()
    foreach ($node in Get-Node $script:SetupGui.Controls.PageScroll.Content) {
        if ($node -is [System.Windows.Controls.TextBlock]) { $out.Add($node.Text) }
        elseif ($node -is [System.Windows.Controls.TextBox]) { $out.Add($node.Text) }
    }
    ,$out.ToArray()
}

function Get-PageId {
    @(Get-Node $script:SetupGui.Controls.PageScroll.Content | ForEach-Object { [System.Windows.Automation.AutomationProperties]::GetAutomationId($_) } | Where-Object { $_ })
}

function Get-Label($Button) {
    $content = $Button.Content
    if ($content -is [System.Windows.Controls.AccessText]) { return $content.Text.Replace('_', '') }
    if ($content -is [string]) { return $content.Replace('_', '') }
    return ''
}

function Get-Frame {
    $c = $script:SetupGui.Controls
    $steps = [ordered]@{}
    foreach ($node in Get-Node $c.StepsPanel) { if ($node -is [System.Windows.Controls.Button]) { $steps[[System.Windows.Automation.AutomationProperties]::GetAutomationId($node)] = $node.IsEnabled } }
    [ordered]@{
        Primary = (Get-Label $c.PrimaryButton); PrimaryEnabled = $c.PrimaryButton.IsEnabled; BackVisible = ($c.BackButton.Visibility -eq 'Visible'); Footer = $c.FooterText.Text
        Steps = $steps; Stepper = ([string]$c.StepperCard.Visibility); Context = $c.StepContext.Text; Banner = ([string]$c.DemoBanner.Visibility)
    }
}

function Open-Window {
    param($Model)
    $Model.Worker = $script:Worker
    New-SetupWindow -Model $Model -AssemblyFolder $PSHOME -PackageRoot $Package -AllowUnverified
}

function New-Facts {
    param([bool]$Elevated = $true, [object[]]$Findings = @())
    $facts = Get-SetupDemoFacts -Root $Package -Elevated $Elevated
    $facts.Findings = $Findings
    $facts
}

function New-RealModel {
    param([string]$Text, $Facts)
    $folder = New-SetupFolder -Base $Work -Package $Package -Text $Text
    $model = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts $Facts
    [pscustomobject]@{ Model = $model; Folder = $folder }
}

# ---- the screens, as an administrator on a configuration that is already set up ----
[Console]::Error.WriteLine('STEP the screens, as an administrator on a configuration that is already set up')
$demo = New-SetupModel -Root $Package -Demo
$demo.Mode = 'Edit'
$script:Worker = Get-SetupWorker -Model $demo
$gui = Open-Window $demo
$walk = [ordered]@{}
foreach ($screen in $screens) {
    if ($screen -eq 'Start') { $demo.Saved = $true; $demo.SaveResult = [pscustomobject]@{ Saved = $true; Applied = @(); BackupPath = 'x'; CredentialSaved = $false; CredentialError = '' } }
    Show-SetupScreen $screen -NoFocus
    $text = Get-PageText
    $walk[$screen] = [ordered]@{ Ids = (Get-PageId); Failed = [bool]@($text | Where-Object { $_ -like '*could not be built*' }).Count; Text = ($text -join "`n"); Frame = (Get-Frame) }
}
$result['Walk'] = $walk
$result['Assemblies'] = @(Get-SetupAssemblyProblem -Folder $PSHOME).Count
$result['Theme'] = [string]$gui.Look.Fluent

# ---- a demonstration shows nothing of this computer ----
[Console]::Error.WriteLine('STEP demo leak')
$leak = [ordered]@{}
foreach ($kind in 'edit', 'first') {
    $dm = if ($kind -eq 'first') { New-SetupModel -Root $Package -Demo -DemoText (Get-SetupDemoConfigText -First) } else { New-SetupModel -Root $Package -Demo }
    $dm.Mode = if ($kind -eq 'first') { 'First' } else { 'Edit' }
    $g = Open-Window $dm
    $parts = [Collections.Generic.List[string]]::new()
    foreach ($screen in $screens) {
        if ($screen -eq 'Review') { [void](Set-SetupSetting $dm 'Storage.RetentionDays' 120); [void](Add-SetupServer $dm 'EX-MBX-05') }
        if ($screen -eq 'Start') { Invoke-SetupAction 'Ack' $true; Invoke-SetupAction 'Next' }
        else { Show-SetupScreen $screen -NoFocus }
        $parts.Add((Get-PageText) -join "`n")
        $f = Get-Frame; $parts.Add($f.Footer); $parts.Add($f.Context)
        foreach ($node in Get-Node $g.Controls.StepsPanel) { if ($node -is [System.Windows.Controls.TextBlock]) { $parts.Add($node.Text) } }
        if ($screen -eq 'Start') { foreach ($step in @(Get-SetupCommandRows -Model $dm)) { Invoke-SetupAction 'RunStep' $step.Name }; $parts.Add((Get-PageText) -join "`n") }
        if ($screen -eq 'Servers') {
            Show-SetupDiscoverDialog; $parts.Add((@(Get-Node $g.Controls.DialogBody | Where-Object { $_ -is [System.Windows.Controls.TextBlock] -or $_ -is [System.Windows.Controls.TextBox] } | ForEach-Object Text)) -join "`n"); Hide-SetupDialog
            Show-SetupRestartDialog; $parts.Add((@(Get-Node $g.Controls.DialogBody | Where-Object { $_ -is [System.Windows.Controls.TextBlock] } | ForEach-Object Text)) -join "`n"); Hide-SetupDialog
        }
    }
    $parts.Add($g.Controls.HeaderSub.Text); $parts.Add($g.Controls.VersionText.Text); $parts.Add($g.Controls.DemoText.Text)
    $leak[$kind] = $parts -join "`n"
}
$result['Leak'] = $leak
$result['Machine'] = [ordered]@{ User = $env:USERNAME; Computer = [Environment]::MachineName; Temp = $env:TEMP; Home = $HOME; Profile = $env:USERPROFILE; Package = $Package }

# ---- first setup: the later screens wait until they are visited ----
[Console]::Error.WriteLine('STEP first setup: the later screens wait until they are visited')
$first = New-SetupModel -Root $Package -Demo -DemoText (Get-SetupDemoConfigText -First)
$first.Mode = 'First'
$gui = Open-Window $first
$flow = [ordered]@{}
$gui.State.Screen = 'Home'
Show-SetupScreen 'Check' -NoFocus; $flow['Check'] = Get-Frame
Invoke-SetupAction 'Next'; $flow['Servers'] = Get-Frame
Invoke-SetupAction 'Next'; $flow['Roles'] = Get-Frame
Invoke-SetupAction 'Back'; Invoke-SetupAction 'Back'; $flow['BackToCheck'] = Get-Frame
$flow['CheckText'] = (Get-PageText) -join "`n"
$result['First'] = $flow

# ---- the Continue rules ----
[Console]::Error.WriteLine('STEP the Continue rules')
$rules = New-RealModel $script:Four (New-Facts)
$rulesModel = $rules.Model
$gui = Open-Window $rulesModel
$r = [ordered]@{}
$rulesModel.Mode = $null
Show-SetupScreen 'Home' -NoFocus; $r['HomeNoMode'] = Get-Frame
Invoke-SetupAction 'Mode' 'First'; $r['HomeMode'] = Get-Frame
foreach ($name in 'EX-MBX-01', 'EX-MBX-02', 'EX-MBX-03', 'EX-MBX-04') { [void](Remove-SetupServer $rulesModel $name) }
Show-SetupScreen 'Servers' -NoFocus; $r['NoServer'] = Get-Frame
Invoke-SetupAction 'AddServer'
$gui.State.NewServer = 'EX-MBX-09'; Invoke-SetupAction 'AddServer'; $r['OneServer'] = Get-Frame
$r['ServerRows'] = @(Get-PageId | Where-Object { $_ -like 'Servers.Remove.*' }).Count
$gui.State.NewServer = 'ex-mbx-09'; Invoke-SetupAction 'AddServer'; $r['Duplicate'] = (Get-PageText) -join "`n"
$gui.State.NewServer = "bad`nname"; Invoke-SetupAction 'AddServer'; $r['Bad'] = (Get-PageText) -join "`n"
Show-SetupScreen 'Storage' -NoFocus
[void](Set-SetupSetting $rulesModel 'Storage.RetentionDays' 5); [void](Set-SetupSetting $rulesModel 'Storage.DetailRetentionDays' 14)
Show-SetupScreen 'Storage' -NoFocus; $r['StorageBad'] = Get-Frame; $r['StorageText'] = (Get-PageText) -join "`n"
[void](Set-SetupSetting $rulesModel 'Storage.RetentionDays' 90); Show-SetupScreen 'Storage' -NoFocus; $r['StorageGood'] = Get-Frame
Show-SetupScreen 'Mail' -NoFocus; $r['MailOff'] = Get-Frame
Invoke-SetupAction 'SetMailOn' $true; $r['MailOn'] = Get-Frame
$r['MailIds'] = @(Get-PageId) -join ','
Show-SetupScreen 'Review' -NoFocus; $r['ReviewNoAck'] = Get-Frame
Invoke-SetupAction 'Ack' $true; $r['ReviewAck'] = Get-Frame
$result['Rules'] = $r

# ---- elevated or not, a folder that others can write, a file that changed ----
[Console]::Error.WriteLine('STEP elevated or not, a folder that others can write, a file that changed')
$states = [ordered]@{}
$writer = [pscustomobject]@{ Sid = 'S-1-5-21-1-2-3-1001'; Path = 'C:\x'; Rights = 'Write' }
foreach ($case in @(@('admin', (New-Facts)), @('user', (New-Facts -Elevated $false)), @('writable', (New-Facts -Findings @($writer))), @('busy', (New-Facts)))) {
    $one = New-RealModel $script:Four $case[1]
    $model = $one.Model
    if ($case[0] -eq 'busy') { $model.Busy = $true }
    $gui = Open-Window $model
    [void](Set-SetupSetting $model 'Storage.RetentionDays' 100)
    $row = [ordered]@{}
    $model.Mode = 'Edit'
    Show-SetupScreen 'Home' -NoFocus; $row['HomeIds'] = (Get-PageId) -join ','
    Show-SetupScreen 'Check' -NoFocus
    $restart = Find-SetupControl 'Check.Restart'
    $row['RestartExists'] = $null -ne $restart; $row['RestartEnabled'] = $(if ($restart) { $restart.IsEnabled } else { $false })
    Show-SetupScreen 'Servers' -NoFocus; $row['DiscoverEnabled'] = (Find-SetupControl 'Servers.Discover').IsEnabled
    Show-SetupScreen 'Schedule' -NoFocus; $row['ScheduleText'] = (Get-PageText) -join "`n"
    Show-SetupScreen 'Review' -NoFocus; Invoke-SetupAction 'Ack' $true
    $row['ReviewIds'] = (Get-PageId) -join ','; $row['Review'] = Get-Frame
    Show-SetupScreen 'Start' -NoFocus
    $row['StartButtons'] = @(Get-PageId | Where-Object { $_ -like 'Start.*.Run' } | ForEach-Object { (Find-SetupControl $_).IsEnabled })
    $row['FileUntouched'] = [IO.File]::ReadAllText($one.Folder.Path) -ceq $script:Four
    $states[$case[0]] = $row
        }
$result['States'] = $states

$changed = New-RealModel $script:Four (New-Facts)
$model = $changed.Model
$gui = Open-Window $model
$model.Mode = 'Edit'
[void](Set-SetupSetting $model 'Storage.RetentionDays' 100)
[void](Set-SetupSetting $model 'Collection.BackfillDays' 7)
Show-SetupScreen 'Review' -NoFocus; Invoke-SetupAction 'Ack' $true
$edited = [IO.File]::ReadAllText($changed.Folder.Path).Replace('RetentionDays = 90', 'RetentionDays = 120')
[IO.File]::WriteAllText($changed.Folder.Path, $edited, [Text.UTF8Encoding]::new($false))
$editedHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($changed.Folder.Path)))
Invoke-SetupAction 'Next'
$c = [ordered]@{}
$c['DialogOpen'] = [bool]$gui.State.Dialog
$c['Title'] = $gui.Controls.DialogTitle.Text
$c['Overlay'] = [string]$gui.Controls.Overlay.Visibility
$c['PageEnabled'] = $gui.Controls.PageScroll.IsEnabled
$c['Written'] = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($changed.Folder.Path))) -ceq $editedHash
$c['Backup'] = Test-Path -LiteralPath (Join-Path $changed.Folder.Config 'backup')
$c['MineExists'] = $null -ne (Find-SetupControl 'Dialog.Keep.Mine.Storage.RetentionDays')
$c['RereadEnabledBefore'] = $gui.State.DialogButtons['Dialog.Reread'].IsEnabled
(Find-SetupControl 'Dialog.Keep.Theirs.Storage.RetentionDays').IsChecked = $true
$c['RereadEnabledAfter'] = $gui.State.DialogButtons['Dialog.Reread'].IsEnabled
$gui.State.DialogButtons['Dialog.Reread'].RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
$c['DialogAfter'] = [bool]$gui.State.Dialog
$c['Retention'] = Get-SetupSetting $model 'Storage.RetentionDays'
$c['Backfill'] = Get-SetupSetting $model 'Collection.BackfillDays'
$c['Pending'] = Get-SetupChangeCount $model
$c['AckReset'] = $gui.State.Ack
$result['Changed'] = $c

# ---- the writer refuses a save that the window allowed ----
[Console]::Error.WriteLine('STEP the writer refuses')
$refused = New-RealModel $script:Four (New-Facts)
$model = $refused.Model
$gui = Open-Window $model
$model.Mode = 'Edit'
[void](Set-SetupSetting $model 'Storage.RetentionDays' 100)
Show-SetupScreen 'Review' -NoFocus; Invoke-SetupAction 'Ack' $true
$script:Refuse = $true
Invoke-SetupAction 'Next'
$q = [ordered]@{}
$q['Dialog'] = [bool]$gui.State.Dialog; $q['Title'] = $gui.Controls.DialogTitle.Text
$q['Text'] = (@(Get-Node $gui.Controls.DialogBody | Where-Object { $_ -is [System.Windows.Controls.TextBlock] } | ForEach-Object Text)) -join "`n"
$q['Screen'] = $gui.State.Screen; $q['Findings'] = @($model.Facts.Findings).Count
$q['Untouched'] = [IO.File]::ReadAllText($refused.Folder.Path) -ceq $script:Four
$q['Backup'] = Test-Path -LiteralPath (Join-Path $refused.Folder.Config 'backup')
Hide-SetupDialog
Show-SetupScreen 'Review' -NoFocus; Invoke-SetupAction 'Ack' $true
$q['PrimaryAfter'] = (Get-Frame).PrimaryEnabled
$script:Refuse = $false
$result['Refused'] = $q

# ---- the password ----
[Console]::Error.WriteLine('STEP the password')
$secret = New-RealModel $script:Four (New-Facts)
$model = $secret.Model
$gui = Open-Window $model
$model.Mode = 'Edit'
[void](Set-SetupSetting $model 'Mail.Enabled' $true); [void](Set-SetupSetting $model 'Mail.SmtpServer' 'smtp.contoso.com'); [void](Set-SetupSetting $model 'Mail.From' 'report@contoso.com')
[void](Set-SetupMailAddress $model 'a@contoso.com'); [void](Set-SetupSetting $model 'Mail.Authentication' 'Basic')
Show-SetupScreen 'Mail' -NoFocus
$box = Find-SetupControl 'Mail.Password'
$account = Find-SetupControl 'Mail.Account'
$account.Text = 'svc-report'
$box.Password = 'Pa55-Secret-Word'
$s = [ordered]@{}
$s['LengthBefore'] = $box.SecurePassword.Length
Show-SetupScreen 'Review' -NoFocus; Invoke-SetupAction 'Ack' $true
$s['StillThere'] = $gui.State.PasswordBox.SecurePassword.Length
Invoke-SetupAction 'Next'
$s['LengthAfter'] = $gui.State.PasswordBox.SecurePassword.Length
$s['Screen'] = $gui.State.Screen
$s['CredentialFile'] = Test-Path -LiteralPath (Join-Path $secret.Folder.Config 'ExchangeLogReport.mail.credential')
$s['CredentialSaved'] = $model.SaveResult.CredentialSaved
$s['Config'] = [IO.File]::ReadAllText($secret.Folder.Path)
$page = (Get-PageText) -join "`n"
$s['PageHasSecret'] = $page -match 'Pa55-Secret-Word'
$s['ModelHasSecret'] = (($model | ConvertTo-Json -Depth 6 -WarningAction SilentlyContinue) + ($gui.State.Runs | ConvertTo-Json -Depth 4)) -match 'Pa55-Secret-Word'
$s['CredentialText'] = [IO.File]::ReadAllText((Join-Path $secret.Folder.Config 'ExchangeLogReport.mail.credential'))
$result['Secret'] = $s

# ---- a demonstration writes nothing and starts nothing ----
[Console]::Error.WriteLine('STEP a demonstration writes nothing and starts nothing')
$calls = [Collections.Generic.List[string]]::new()
$script:SetupRunner = { param($command) $calls.Add($command.Name) }
$configPath = Join-Path $Package 'config\ExchangeLogReport.config.psd1'
$before = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($configPath)))
$demo = New-SetupModel -Root $Package -Demo
$demo.Mode = 'Edit'
$gui = Open-Window $demo
[void](Set-SetupSetting $demo 'Storage.RetentionDays' 100)
Show-SetupScreen 'Review' -NoFocus; Invoke-SetupAction 'Ack' $true
Invoke-SetupAction 'Next'
$d = [ordered]@{ Screen = $gui.State.Screen; Banner = [string]$gui.Controls.DemoBanner.Visibility; BannerText = $gui.Controls.DemoText.Text }
foreach ($step in @(Get-SetupCommandRows -Model $demo)) { Invoke-SetupAction 'RunStep' $step.Name }
$d['Runs'] = @($gui.State.Runs.Keys).Count
$d['Calls'] = $calls.Count
$d['Process'] = @($gui.State.Handles.Keys).Count
$d['ConfigUnchanged'] = ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($configPath)))) -ceq $before
$d['Backup'] = Test-Path -LiteralPath (Join-Path $Package 'config\backup')
$result['Demo'] = $d
$script:SetupRunner = $null

# ---- the commands, the rows and the copy ----
[Console]::Error.WriteLine('STEP the commands, the rows and the copy')
$calls.Clear()
$script:SetupRunner = { param($command) $calls.Add(($command.FileName + '|' + ($command.ArgumentList -join ' '))); [pscustomobject]@{ Name = $command.Name; Display = $command.Display; Style = $command.Style; Process = $null; Out = $null; Err = $null; Fake = $true; Result = [pscustomobject]@{ Done = $true; ExitCode = 0; Lines = @('line one', 'line two'); Style = $command.Style } } }
$run = New-RealModel $script:Four (New-Facts)
$model = $run.Model
[void](Set-SetupSetting $model 'Mail.Enabled' $true)
$gui = Open-Window $model
$model.Mode = 'Edit'; $model.Saved = $true; $model.SaveResult = [pscustomobject]@{ Saved = $true; Applied = @(); BackupPath = 'x'; CredentialSaved = $false; CredentialError = '' }
Show-SetupScreen 'Start' -NoFocus
$k = [ordered]@{}
$k['Ids'] = (Get-PageId) -join ','
$k['Commands'] = @(Get-PageId | Where-Object { $_ -like '*.Command' } | ForEach-Object { (Find-SetupControl $_).Text })
Invoke-SetupAction 'RunStep' 'CounterSetBlocks'
Invoke-SetupAction 'RunStep' 'Status'
$k['Calls'] = @($calls)
$k['Output'] = (Get-PageText) -join "`n"
$k['Done'] = @($gui.State.Runs.Keys | Sort-Object)
$k['StatusDisabled'] = -not (Find-SetupControl 'Start.Status.Run').IsEnabled
Invoke-SetupAction 'RunStep' 'Collect'
$k['CollectText'] = (Get-PageText) -join "`n"
$k['CollectButton'] = (Find-SetupControl 'Start.Collect.Run').Content
$k['CollectEnabled'] = (Find-SetupControl 'Start.Collect.Run').IsEnabled
$result['Run'] = $k
$script:SetupRunner = $null

# ---- dialogs, theme, layout ----
[Console]::Error.WriteLine('STEP dialogs, theme, layout')
$dm = New-SetupModel -Root $Package -Demo
$dm.Mode = 'Edit'
$gui = Open-Window $dm
Show-SetupScreen 'Servers' -NoFocus
Show-SetupRestartDialog
$g = [ordered]@{}
$g['Overlay'] = [string]$gui.Controls.Overlay.Visibility
$g['PageEnabled'] = $gui.Controls.PageScroll.IsEnabled; $g['ActionsEnabled'] = $gui.Controls.Actions.IsEnabled; $g['StepperEnabled'] = $gui.Controls.StepperCard.IsEnabled
$cancel = Find-SetupControl 'Dialog.Cancel'
$g['CancelIsCancel'] = $cancel.IsCancel
$g['Cycle'] = [string][System.Windows.Input.KeyboardNavigation]::GetTabNavigation($gui.Controls.DialogCard)
$cancel.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))
$g['OverlayAfter'] = [string]$gui.Controls.Overlay.Visibility; $g['PageEnabledAfter'] = $gui.Controls.PageScroll.IsEnabled
Show-SetupDiscoverDialog
$g['DiscoverRunEnabled'] = $gui.State.DialogButtons['Dialog.Discover.Run'].IsEnabled
$hostBox = Find-SetupControl 'Dialog.Discover.Server'
$hostBox.Text = '10.1.1.1'
$g['DiscoverIpEnabled'] = $gui.State.DialogButtons['Dialog.Discover.Run'].IsEnabled
$g['DiscoverIpCommand'] = (Find-SetupControl 'Dialog.Discover.Command').Text
$hostBox.Text = 'EX-MBX-01'
$g['DiscoverNameEnabled'] = $gui.State.DialogButtons['Dialog.Discover.Run'].IsEnabled
$g['DiscoverNameCommand'] = (Find-SetupControl 'Dialog.Discover.Command').Text
Hide-SetupDialog
$g['PrimaryAccess'] = $gui.Controls.PrimaryButton.Content -is [System.Windows.Controls.AccessText]
$g['BackAccess'] = $gui.Controls.BackButton.Content -is [System.Windows.Controls.AccessText]
$result['Dialogs'] = $g

$look = [pscustomobject]@{ Fluent = $false; Dark = $false; HighContrast = $true }
Set-SetupGuiTheme -Window $gui.Window -Look $look
$t = [ordered]@{}
$t['HcCard'] = [object]::ReferenceEquals($gui.Window.Resources['CardBackgroundFillColorDefaultBrush'], [System.Windows.SystemColors]::WindowBrush)
$t['HcText'] = [object]::ReferenceEquals($gui.Window.Resources['TextFillColorPrimaryBrush'], [System.Windows.SystemColors]::WindowTextBrush)
Set-SetupGuiTheme -Window $gui.Window -Look ([pscustomobject]@{ Fluent = $true; Dark = $true; HighContrast = $false })
$t['DarkAccent'] = ([System.Windows.Media.SolidColorBrush]$gui.Window.Resources['AccentFillColorDefaultBrush']).Color.ToString()
$t['DarkAccentText'] = ([System.Windows.Media.SolidColorBrush]$gui.Window.Resources['AccentButtonForeground']).Color.ToString()
Set-SetupGuiTheme -Window $gui.Window -Look ([pscustomobject]@{ Fluent = $true; Dark = $false; HighContrast = $false })
$t['LightAccent'] = ([System.Windows.Media.SolidColorBrush]$gui.Window.Resources['AccentFillColorDefaultBrush']).Color.ToString()
$result['Themes'] = $t

$w = $gui.Window
$w.WindowStartupLocation = 'Manual'; $w.Left = -6000; $w.Top = 0; $w.ShowInTaskbar = $false
$w.Width = 1480; $w.Height = 900
$w.Show()
$flush = { [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::ApplicationIdle) }
$l = [ordered]@{}
Show-SetupScreen 'Collection' -NoFocus; & $flush; $w.UpdateLayout(); Update-SetupLayout
$two = $gui.State.TwoColumn[0]
$l['WideRow'] = [System.Windows.Controls.Grid]::GetRow($two.Side); $l['WideColumn'] = [System.Windows.Controls.Grid]::GetColumn($two.Side)
$w.Width = 800; & $flush; $w.UpdateLayout(); Update-SetupLayout
$l['NarrowRow'] = [System.Windows.Controls.Grid]::GetRow($two.Side); $l['NarrowColumn'] = [System.Windows.Controls.Grid]::GetColumn($two.Side)
$w.Width = 1480; & $flush; $w.UpdateLayout()
$root = $gui.Controls.Root
$bitmap = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]$root.ActualWidth, [int]$root.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
$bitmap.Render($root)
$pixels = [byte[]]::new($bitmap.PixelWidth * $bitmap.PixelHeight * 4)
$bitmap.CopyPixels($pixels, $bitmap.PixelWidth * 4, 0)
$colours = [Collections.Generic.HashSet[int]]::new()
for ($i = 0; $i -lt $pixels.Length; $i += 4 * 97) { [void]$colours.Add([BitConverter]::ToInt32($pixels, $i)) }
$l['Colours'] = $colours.Count
Show-SetupScreen 'Roles' -NoFocus; & $flush; $w.UpdateLayout(); Update-SetupLayout; & $flush; $w.UpdateLayout()
$l['RolesWidth'] = [int]$gui.Controls.PageScroll.Content.ActualWidth; $l['ViewportWidth'] = [int]$gui.Controls.PageScroll.ViewportWidth
$l['Width'] = $bitmap.PixelWidth
$result['Layout'] = $l
$w.Close()

'RESULT=' + ($result | ConvertTo-Json -Depth 12 -Compress)
