#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The model of the setup console, without a window: the state of the candidate configuration (settings, servers, sources, tasks, mail), the rules of each screen and the
    plain words of the module's problems, the check of a candidate with a real time limit, the checks of the Check screen and of -Check (elevation, folder writers, file
    validity, what a 3.2 package would refuse, tasks, sources against functions), the diff of the Review screen through the writer, the paths that are never opened, the
    one function that starts a command and the closed list it starts from, and the static rules of the sources.
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Package = Join-Path $script:RepoRoot 'package'
    Import-Module (Join-Path $script:Package 'ExchangeLogReport.psd1') -Force 3>$null
    . (Join-Path $script:Package 'src\Setup.Config.ps1')
    . (Join-Path $script:Package 'src\Setup.Model.ps1')
    . (Join-Path $PSScriptRoot 'support\SetupFixtures.ps1')
    # The check of the folders is the one of this computer: a test that saves stands in for it (allowed), and a test of the refusal gives it the answer it wants.
    Mock Test-SetupSaveAllowed { [pscustomobject]@{ Allowed = $true; Reasons = @(); Findings = @() } }
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Base = Join-Path $TestDrive 'folders'
    [void][IO.Directory]::CreateDirectory($script:Base)
    $script:Four = (Get-SetupDemoConfigText)
    # The checking runspace is made once for the whole file: starting it imports the module, which takes seconds.
    $script:Seed = New-SetupModel -Root $script:Package -Facts (Get-SetupDemoFacts -Root $script:Package)
    $script:Worker = Get-SetupWorker -Model $script:Seed

    function New-TestFacts {
        param([bool]$Elevated = $true, [object[]]$Findings = @(), [string]$Installation = 'Server', [bool]$Remote = $false)
        $facts = Get-SetupDemoFacts -Root $script:Package -Elevated $Elevated -InstallationType $Installation -Remote $Remote
        $facts.Findings = $Findings
        $facts
    }
    # A model on a configuration written in a folder of its own (or the delivered one), with facts that do not depend on this computer.
    function New-TestModel {
        param([string]$Text, $Facts, [switch]$Delivered)
        $folder = if ($PSBoundParameters.ContainsKey('Text')) { New-SetupFolder -Base $script:Base -Package $script:Package -Text $Text } else { New-SetupFolder -Base $script:Base -Package $script:Package }
        if (-not $Facts) { $Facts = New-TestFacts }
        $model = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts $Facts
        $model.Worker = $script:Worker
        [pscustomobject]@{ Model = $model; Folder = $folder }
    }
    function Get-Code([scriptblock]$Script) { Get-SetupErrorCode $Script }
}

AfterAll {
    $previous = Get-Variable -Name Previous -Scope Script -ValueOnly -ErrorAction Ignore
    if ($previous) { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    $seed = Get-Variable -Name Seed -Scope Script -ValueOnly -ErrorAction Ignore
    if ($seed) { Close-SetupModel -Model $seed }
}

Describe 'The state of the candidate' {
    It 'starts from the file as it is: its values, the defaults that the module gives for the others, nothing changed' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        $m.LoadError | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 0
        Get-SetupSetting $m 'Storage.RetentionDays' | Should -Be 90
        Get-SetupSetting $m 'Storage.QueueRetentionDays' | Should -Be 400
        Get-SetupSetting $m 'Sources.PerformanceCounters' | Should -BeTrue
        Get-SetupSetting $m 'Sources.PopImap' | Should -BeFalse
        Get-SetupSetting $m 'Mail.Enabled' | Should -BeFalse
        Get-SetupSetting $m 'Report.TimeZone' | Should -Be 'GMT Standard Time'
    }

    It 'is read-only with a reason, not an exception, when the file cannot be read or is not data' -ForEach @(
        @{ Case = 'missing'; Text = $null; Code = 'NotFound' }
        @{ Case = 'syntax'; Text = '@{ Servers = @('; Code = 'SyntaxError' }
        @{ Case = 'command'; Text = "@{ Servers = @(@{ Name = (Get-Date) }); Sources = @{}; Noise = @{}; Collection = @{}; Storage = @{}; Report = @{}; Logging = @{} }"; Code = 'NotData' }
    ) {
        $folder = New-SetupFolder -Base $script:Base -Package $script:Package -Text $(if ($null -ne $Text) { $Text } else { 'x' })
        if ($null -eq $Text) { Remove-Item -LiteralPath $folder.Path }
        $m = New-SetupModel -Root $folder.Root -ConfigPath $folder.Path -Facts (New-TestFacts)
        $m.LoadError.Code | Should -Be $Code
        $m.Snapshot | Should -BeNullOrEmpty
        (Get-SetupSavePolicy $m).CanSave | Should -BeFalse
        (Get-SetupSavePolicy $m).Reasons | Should -Contain 'NotRead'
        @(Get-SetupProblem $m | Where-Object Level -eq 'Error').Count | Should -BeGreaterThan 0
        Get-Code { Save-SetupModel -Model $m } | Should -Be 'SaveNotAllowed'
    }

    It 'keeps a change only when it differs from the file or from the default, and removes it when it is put back' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        Set-SetupSetting $m 'Storage.RetentionDays' 90 | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 0
        Set-SetupSetting $m 'Storage.RetentionDays' 120 | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 1
        Get-SetupSetting $m 'Storage.RetentionDays' | Should -Be 120
        Set-SetupSetting $m 'Storage.RetentionDays' 90 | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 0
        Set-SetupSetting $m 'Storage.QueueRetentionDays' 400 | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 0
        Set-SetupSetting $m 'storage.queueretentiondays' 200 | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 1
    }

    It 'refuses a value that cannot be written and a setting that is not in the closed list, and says so in words' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupSetting $m 'Report.OutputPath' "C:\reports`r`nx" | Should -Match 'control character|line break'
        Set-SetupSetting $m 'Storage.RetentionDays' 'many' | Should -Match 'whole number'
        Set-SetupSetting $m 'Security.RequireProtectedFolder' $false | Should -Match 'does not write'
        Set-SetupSetting $m 'Sources.PerformanceLog' $true | Should -Match 'does not write'
        Get-SetupChangeCount $m | Should -Be 0
    }

    It 'reads a number typed in a box with the invariant culture, keeps a text that is not one as a draft that stops the screen, and clears it when it is a number' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupNumber $m 'Storage.RetentionDays' '1 200' | Should -Be 'Enter a whole number.'
        Set-SetupNumber $m 'Storage.RetentionDays' '12,5' | Should -Be 'Enter a whole number.'
        (Get-SetupScreenInfo $m 'Storage').CanContinue | Should -BeFalse
        @(Get-SetupProblem $m -Screen Storage).Plain | Should -Contain 'Days of usage kept: Enter a whole number.'
        Set-SetupNumber $m 'Storage.RetentionDays' ' 120 ' | Should -BeNullOrEmpty
        $m.Drafts.Count | Should -Be 0
        Get-SetupSetting $m 'Storage.RetentionDays' | Should -Be 120
        (Get-SetupScreenInfo $m 'Storage').CanContinue | Should -BeTrue
    }

    It 'sets the history from a preset and names the preset from the days' {
        $m = (New-TestModel $script:Four).Model
        Get-SetupHistoryPreset $m | Should -Be 'Custom'
        Set-SetupHistoryPreset $m 'standard' | Should -BeNullOrEmpty
        Get-SetupHistoryPreset $m | Should -Be 'Standard'
        Get-SetupSetting $m 'Storage.RetentionDays' | Should -Be 60
        Set-SetupHistoryPreset $m 'LONG' | Should -BeNullOrEmpty
        Get-SetupSetting $m 'Storage.RetentionDays' | Should -Be 180
        Set-SetupHistoryPreset $m 'Short' | Should -BeNullOrEmpty
        Get-SetupSetting $m 'Storage.DetailRetentionDays' | Should -Be 7
    }
}

Describe 'The servers' {
    It 'shows what each server does from its Functions (absent: both) and who is to be removed' {
        $m = (New-TestModel $script:Four).Model
        $servers = @(Get-SetupServer $m)
        $servers.Name | Should -Be @('EX-MBX-01', 'EX-MBX-02', 'EX-MBX-03', 'EX-MBX-04')
        $servers.Use | Should -Be @('Both', 'Both', 'Transport', 'ClientAccess')
        @($servers | Where-Object Decommission).Count | Should -Be 0
        (Get-SetupSummary $m)[0].Text | Should -Be '4 servers: 2 with mail flow and client access, 1 mail flow only, 1 client access only.'
    }

    It 'adds a server in any letter case once, refuses an empty name, a duplicate and a text that cannot be written, warns for a name that is not a host name' {
        $m = (New-TestModel $script:Four).Model
        Add-SetupServer $m '  EX-MBX-05 ' | Should -BeNullOrEmpty
        Add-SetupServer $m 'ex-mbx-05' | Should -Match 'already in the list'
        Add-SetupServer $m '   ' | Should -Match 'Write the name'
        Add-SetupServer $m "bad`nname" | Should -Match 'line break|control'
        Add-SetupServer $m '10.1.2.3' | Should -BeNullOrEmpty
        @(Get-SetupServer $m).Count | Should -Be 6
        (Get-SetupServer $m | Where-Object Name -eq '10.1.2.3').Problem | Should -Match 'is an IP address'
        @(Get-SetupProblem $m -Screen Servers | Where-Object Level -eq 'Warning').Plain | Should -Match 'is an IP address'
        $m.Pending.Contains('Servers') | Should -BeTrue
        Remove-SetupServer $m 'EX-MBX-05' | Should -BeNullOrEmpty
        Remove-SetupServer $m '10.1.2.3' | Should -BeNullOrEmpty
        Remove-SetupServer $m 'EX-MBX-05' | Should -Match 'not in the list'
        $m.Pending.Contains('Servers') | Should -BeFalse
    }

    It 'writes Functions only for a server that does not do both, and nothing for a server put back to both' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupServerUse $m 'ex-mbx-01' 'transport' | Should -BeNullOrEmpty
        $entry = @($m.Pending['Servers'] | Where-Object { $_['Name'] -eq 'EX-MBX-01' })[0]
        @($entry['Functions']) | Should -Be @('Transport')
        @($m.Pending['Servers'] | Where-Object { $_['Name'] -eq 'EX-MBX-02' })[0].ContainsKey('Functions') | Should -BeFalse
        Set-SetupServerUse $m 'EX-MBX-01' 'Both' | Should -BeNullOrEmpty
        $m.Pending.Contains('Servers') | Should -BeFalse
        Set-SetupServerUse $m 'EX-MBX-03' 'both' | Should -BeNullOrEmpty
        @($m.Pending['Servers'] | Where-Object { $_['Name'] -eq 'EX-MBX-03' })[0].ContainsKey('Functions') | Should -BeFalse
        Set-SetupServerUse $m 'EX-MBX-03' 'nothing' | Should -Match 'Choose'
    }

    It 'keeps the list of servers to remove in step with the servers, and always reads both for them' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupServerDecommission $m 'EX-MBX-03' $true | Should -BeNullOrEmpty
        @($m.Pending['Report.DecommissionServers']) | Should -Be @('EX-MBX-03')
        Remove-SetupServer $m 'EX-MBX-03' | Should -BeNullOrEmpty
        $m.Pending.Contains('Report.DecommissionServers') | Should -BeFalse
        Set-SetupServerDecommission $m 'EX-MBX-04' $true | Should -BeNullOrEmpty
        $view = Get-SetupView $m
        ($view | Where-Object Name -eq 'To decommission').Text | Should -Match 'EX-MBX-04.*Both client access and SMTP are read'
    }

    It 'sets a source for one server only, as the module reads it, and puts it back to the general one' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupServerSource $m 'EX-MBX-01' 'PopImap' 'On' | Should -BeNullOrEmpty
        Get-SetupServerSourceState $m 'EX-MBX-01' 'PopImap' | Should -Be 'On'
        Set-SetupServerSource $m 'EX-MBX-01' 'EwsBackEnd' 'Off' | Should -BeNullOrEmpty
        $entry = @($m.Pending['Servers'] | Where-Object { $_['Name'] -eq 'EX-MBX-01' })[0]
        $entry['Sources']['PopImap'] | Should -BeTrue
        $entry['Sources']['EwsBackEnd'] | Should -Be 'Never'
        (Get-SetupVerdict $m).Valid | Should -BeTrue
        Set-SetupServerSource $m 'EX-MBX-01' 'PopImap' 'Default' | Should -BeNullOrEmpty
        Set-SetupServerSource $m 'EX-MBX-01' 'EwsBackEnd' 'Default' | Should -BeNullOrEmpty
        $m.Pending.Contains('Servers') | Should -BeFalse
        Set-SetupServerSource $m 'EX-MBX-01' 'PerformanceLog' 'On' | Should -Match 'not one that the console edits'
    }

    It 'locks the list, with the reason, when a server block holds a setting that the console cannot write back' {
        $text = $script:Four -replace "@\{ Name = 'EX-MBX-02' \}", "@{ Name = 'EX-MBX-02'; Sources = @{ PerformanceLog = `$true } }"
        $text = $text.Replace("@{ Name = 'EX-MBX-01' }", "@{ Name = 'EX-MBX-01'; Sources = @{ PerformanceLog = `$true } }")
        $m = (New-TestModel $text).Model
        $m.ServersLockedReason | Should -Match 'edit the servers by hand'
        Add-SetupServer $m 'EX-MBX-09' | Should -Match 'by hand'
        Set-SetupServerUse $m 'EX-MBX-01' 'Transport' | Should -Match 'by hand'
        Get-SetupChangeCount $m | Should -Be 0
    }

    It 'does not let an Edge Transport server do client access' {
        $text = $script:Four.Replace("@{ Name = 'EX-MBX-02' }", "@{ Name = 'EX-EDGE-01'; Role = 'Edge' }")
        $m = (New-TestModel $text).Model
        $edge = Get-SetupServer $m | Where-Object Name -eq 'EX-EDGE-01'
        $edge.Kind | Should -Be 'Edge'
        $edge.Use | Should -Be 'Transport'
        $edge.Locked | Should -BeTrue
        Set-SetupServerUse $m 'EX-EDGE-01' 'ClientAccess' | Should -Match 'Edge Transport'
    }
}

Describe 'The sources, the details, the tasks and the mail' {
    It 'lists the sources that the module and the writer both know, in the order of the screen, by group, with the words of the operator' {
        $m = (New-TestModel $script:Four).Model
        $rows = @(Get-SetupSourceRow $m)
        $rows.Key | Should -Not -Contain 'PerformanceLog'
        $rows.Key | Should -Not -Contain 'TransportRoles'
        $rows.Key | Should -Not -Contain 'PerformanceCounterDatabases'
        ($rows | Where-Object Group -eq 'mail').Key | Should -Be @('SmtpReceive', 'SmtpSend', 'MessageTracking', 'QueueLog', 'ConnectivityLog', 'QueueDatabaseSize')
        ($rows | Where-Object Group -eq 'client').Key | Should -Be @('HttpProxy', 'IisFrontEnd', 'MapiBackEnd', 'EasBackEnd', 'EwsBackEnd', 'PopImap')
        ($rows | Where-Object Group -eq 'health').Key | Should -Be @('PerformanceCounters', 'DatabaseSize')
        ($rows | Where-Object Key -eq 'QueueLog').Needs | Should -Be 'ConnectivityLog'
        ($rows | Where-Object Key -eq 'PerformanceCounters').On | Should -BeTrue
        ($rows | Where-Object Key -eq 'HttpProxy').Off | Should -Match 'Client access and Usage have nothing to show'
        @($rows | Where-Object { -not $_.Title -or -not $_.Gives }).Count | Should -Be 0
    }

    It 'switches a source and the EWS choice, and writes a switch only when it differs from the file' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupSource $m 'PopImap' $true | Should -BeNullOrEmpty
        (Get-SetupSourceRow $m | Where-Object Key -eq 'PopImap').On | Should -BeTrue
        Set-SetupSource $m 'ewsbackend' $false | Should -BeNullOrEmpty
        Get-SetupSetting $m 'Sources.EwsBackEnd' | Should -Be 'Never'
        (Get-SetupSourceRow $m | Where-Object Key -eq 'EwsBackEnd').On | Should -BeFalse
        Set-SetupSource $m 'PopImap' $false | Should -BeNullOrEmpty
        Set-SetupSource $m 'EwsBackEnd' $true | Should -BeNullOrEmpty
        Get-SetupChangeCount $m | Should -Be 0
        Set-SetupSource $m 'PerformanceLog' $true | Should -Match 'not one that the console edits'
    }

    It 'tells what the reports will show from the sources and the servers' {
        $m = (New-TestModel $script:Four).Model
        $view = { param($name) (Get-SetupView $m | Where-Object Name -eq $name) }
        (& $view 'Mail flow').State | Should -Be 'ok'
        (& $view 'Mail flow').Text | Should -Match '^Complete\. Servers: EX-MBX-01, EX-MBX-02, EX-MBX-03\.$'
        (& $view 'Client access').Text | Should -Match 'Servers: EX-MBX-01, EX-MBX-02, EX-MBX-04\.$'
        (& $view 'Health').State | Should -Be 'ok'
        Set-SetupSource $m 'HttpProxy' $false | Should -BeNullOrEmpty
        (& $view 'Client access').State | Should -Be 'crit'
        (& $view 'Usage').State | Should -Be 'warn'
        Set-SetupSource $m 'QueueLog' $false | Should -BeNullOrEmpty
        (& $view 'Mail flow').State | Should -Be 'warn'
        (& $view 'Mail flow').Text | Should -Match 'Partly: without queue log'
        Set-SetupSource $m 'MessageTracking' $false | Should -BeNullOrEmpty
        Set-SetupSource $m 'SmtpReceive' $false | Should -BeNullOrEmpty
        Set-SetupSource $m 'SmtpSend' $false | Should -BeNullOrEmpty
        (& $view 'Mail flow').State | Should -Be 'crit'
        Set-SetupSource $m 'PerformanceCounters' $false | Should -BeNullOrEmpty
        (& $view 'Health').Text | Should -Be 'Database sizes only: no latency or counter curves.'
        Set-SetupSource $m 'DatabaseSize' $false | Should -BeNullOrEmpty
        (& $view 'Health').State | Should -Be 'idle'
    }

    It 'says which servers read a source, a source of a function that a server does not do being skipped there and not off' {
        $m = (New-TestModel $script:Four).Model
        (Get-SetupSourceUser $m 'HttpProxy').Users | Should -Be @('EX-MBX-01', 'EX-MBX-02', 'EX-MBX-04')
        (Get-SetupSourceUser $m 'SmtpReceive').Users | Should -Be @('EX-MBX-01', 'EX-MBX-02', 'EX-MBX-03')
        (Get-SetupSourceUser $m 'DatabaseSize').Users.Count | Should -Be 4
        (Get-SetupSourceUser $m 'DatabaseSize').Total | Should -Be 4
    }

    It 'includes the daily and the monthly report in the tasks that the health check expects, keeps a task name of its own, and never removes the collection' {
        $m = (New-TestModel $script:Four).Model
        $tasks = @(Get-SetupTaskChoice $m)
        $tasks.Class | Should -Be @('Collect', 'Daily', 'Monthly')
        $tasks.Included | Should -Be @($true, $true, $false)
        $tasks[0].Required | Should -BeTrue
        Set-SetupTask $m 'Monthly' $true | Should -BeNullOrEmpty
        @(Get-SetupSetting $m 'Health.Tasks.Names') | Should -Be @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report')
        Set-SetupTask $m 'Daily' $false | Should -BeNullOrEmpty
        @(Get-SetupSetting $m 'Health.Tasks.Names') | Should -Be @('Exchange Log Report - collect', 'Exchange Log Report - monthly report')
        Set-SetupTask $m 'Monthly' $false | Should -BeNullOrEmpty
        @(Get-SetupSetting $m 'Health.Tasks.Names') | Should -Be @('Exchange Log Report - collect')
        $own = (New-TestModel ($script:Four.Replace("'Exchange Log Report - collect'", "'My collection', 'Other'"))).Model
        Set-SetupTask $own 'Daily' $false | Should -BeNullOrEmpty
        @(Get-SetupSetting $own 'Health.Tasks.Names') | Should -Be @('My collection', 'Other')
    }

    It 'reads the mail settings as the screen shows them, splits the recipients, and moves the port with the encryption' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupSetting $m 'Mail.Enabled' $true | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.SmtpServer' 'smtp.contoso.com' | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.From' 'report@contoso.com' | Should -BeNullOrEmpty
        Set-SetupMailAddress $m "a@contoso.com`r`nb@contoso.com; c@contoso.com" | Should -BeNullOrEmpty
        @(Get-SetupSetting $m 'Mail.To') | Should -Be @('a@contoso.com', 'b@contoso.com', 'c@contoso.com')
        Set-SetupMailEncryption $m 'Tls' | Should -BeNullOrEmpty
        (Get-SetupMail $m).Port | Should -Be '465'
        Set-SetupMailEncryption $m 'StartTls' | Should -BeNullOrEmpty
        (Get-SetupMail $m).Port | Should -Be '25'
        (Get-SetupMail $m).To | Should -Be ("a@contoso.com$([Environment]::NewLine)b@contoso.com$([Environment]::NewLine)c@contoso.com")
        (Get-SetupVerdict $m).Valid | Should -BeTrue
        (Get-SetupSummary $m)[4].Text | Should -Be 'Reports sent through smtp.contoso.com.'
    }
}

Describe 'The words of the module' {
    It 'turns the module''s lines into plain words for the screen that owns them, and keeps the module''s text next to it' -ForEach @(
        @{ Name = 'retention'; Path = 'Storage.RetentionDays'; Value = 10; Other = @{ 'Storage.DetailRetentionDays' = 14 }; Screen = 'Storage'; Plain = 'Detail cannot be kept longer than usage: 14 days of detail is more than 10 days of usage. Lower the detail or raise the usage.'; Tech = 'Storage.DetailRetentionDays cannot be greater than Storage.RetentionDays.' }
        @{ Name = 'range'; Path = 'Storage.RetentionDays'; Value = 99999; Other = @{ 'Storage.DetailRetentionDays' = 14 }; Screen = 'Storage'; Plain = 'Days of usage kept: enter a whole number from 1 to 3,650.'; Tech = 'Storage.RetentionDays must be a whole number between 1 and 3650' }
        @{ Name = 'formats'; Path = 'Report.Formats'; Value = [object[]]@(); Other = @{}; Screen = 'Storage'; Plain = 'Tick CSV, HTML or both.'; Tech = 'Report.Formats must contain' }
        @{ Name = 'server'; Path = 'Mail.Enabled'; Value = $true; Other = @{}; Screen = 'Mail'; Plain = 'Write the name of the SMTP server.'; Tech = 'Mail.Enabled is $true but Mail.SmtpServer is not set.' }
        @{ Name = 'basic'; Path = 'Mail.Authentication'; Value = 'Basic'; Other = @{ 'Mail.Encryption' = 'None' }; Screen = 'Mail'; Plain = 'A password cannot be sent without encryption. Choose STARTTLS or TLS, or another sign-in.'; Tech = 'sends a password' }
    ) {
        $m = (New-TestModel $script:Four).Model
        foreach ($key in $Other.Keys) { Set-SetupSetting $m $key $Other[$key] | Should -BeNullOrEmpty }
        Set-SetupSetting $m $Path $Value | Should -BeNullOrEmpty
        $problem = @(Get-SetupProblem $m -Screen $Screen | Where-Object { $_.Level -eq 'Error' -and $_.Plain -ceq $Plain })
        $problem.Count | Should -Be 1
        $problem[0].Tech | Should -Match ([regex]::Escape($Tech))
        (Get-SetupScreenInfo $m $Screen).CanContinue | Should -BeFalse
        (Get-SetupScreenInfo $m $Screen).Footer | Should -Be 'Fix the red message to continue.'
    }

    It 'says that a configuration without servers needs one, and that an address is not an e-mail address' {
        $m = (New-TestModel $script:Four).Model
        foreach ($name in 'EX-MBX-01', 'EX-MBX-02', 'EX-MBX-03', 'EX-MBX-04') { Remove-SetupServer $m $name | Should -BeNullOrEmpty }
        @(Get-SetupProblem $m -Screen Servers).Plain | Should -Contain 'Add at least one Exchange server.'
        (Get-SetupScreenInfo $m 'Servers').CanContinue | Should -BeFalse
        (Get-SetupScreenInfo $m 'Servers').Footer | Should -Be 'Add at least one server to continue.'
        $mail = (New-TestModel $script:Four).Model
        Set-SetupSetting $mail 'Mail.From' 'not an address' | Should -BeNullOrEmpty
        @(Get-SetupProblem $mail -Screen Mail).Plain | Should -Contain '''not an address'' is not an e-mail address. Write the address only.'
    }

    It 'never lets a text of the file or of the module out as anything but safe text' {
        ConvertTo-SetupShown "a`r`nb`tc`u{202E}d`u{0007}e" | Should -Be 'a??b c?d?e'
        (ConvertTo-SetupShown ('x' * 500)).Length | Should -Be 201
        ConvertTo-SetupShown ('x' * 500) | Should -Match ([string][char]0x2026 + '$')
        ConvertTo-SetupShown ("a" + [char]0xD800 + "b") | Should -Be 'a?b'
        ConvertTo-SetupShown $null | Should -Be ''
    }
}

Describe 'The check of a candidate has a real time limit' {
    It 'stops a command that runs too long, closes its runspace in the background and works again with a new one' {
        $m = (New-TestModel $script:Four).Model
        $m.Worker = $null
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $call = Invoke-SetupLimited -Model $m -Command 'Start-Sleep' -Parameters @{ Seconds = 60 } -Seconds 1
        $clock.Stop()
        $call.TimedOut | Should -BeTrue
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 8
        $m.Worker | Should -BeNullOrEmpty
        $again = Invoke-SetupLimited -Model $m -Command 'Get-Date' -Seconds 60
        $again.TimedOut | Should -BeFalse
        $again.Output.Count | Should -Be 1
        Close-SetupModel $m
    }

    It 'gives the module''s answer on a candidate within the limit, and a refusal that says it was stopped when the limit is passed' {
        $m = (New-TestModel $script:Four).Model
        (Get-SetupVerdict $m).Valid | Should -BeTrue
        $slow = New-TestModel $script:Four
        $slow.Model.Worker = $null
        # The check itself is made slow: a quick one can end before the wait begins, and its answer is then given, whatever the limit.
        $setup = [powershell]::Create((Get-SetupWorker -Model $slow.Model).Runspace)
        try { [void]$setup.AddScript('function global:Invoke-SetupValidation { param($Data, $Root, $Path, $PathsFile) Start-Sleep -Seconds 60 }').Invoke(); $setup.HadErrors | Should -BeFalse }
        finally { $setup.Dispose() }
        $previous = $script:SetupValidationSeconds
        try {
            $script:SetupValidationSeconds = 0.001
            $verdict = Get-SetupVerdict $slow.Model -Refresh
            $verdict.TimedOut | Should -BeTrue -Because "the verdict was Valid=$($verdict.Valid), Errors=$(@($verdict.Errors) -join ' | ')"
            $verdict.Valid | Should -BeFalse
            $verdict.Errors[0] | Should -Match 'took more than 0.001 seconds and was stopped'
        }
        finally { $script:SetupValidationSeconds = $previous; Close-SetupModel $slow.Model }
    }

    It 'checks in a runspace of the package: the module and Setup.Config.ps1, compared first, and no assembly that draws' {
        $code = (Get-Command Get-SetupWorker).ScriptBlock.ToString()
        $code | Should -Match 'Assert-ExlVerifiedPowerShellFiles'
        $code | Should -Match 'Setup\.Config\.ps1'
        $code | Should -Not -Match '(?i)Presentation|Add-Type|XamlReader|Invoke-Expression|ScriptBlock\]::Create'
    }
}

Describe 'The review and the save' {
    It 'shows each change as the literal that will be written, the value now in the file, and the settings that are only the default' {
        $m = (New-TestModel $script:Four).Model
        Set-SetupSetting $m 'Storage.RetentionDays' 120 | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Storage.DatabasePath' "D:\data\it's.sqlite" | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Sources.PopImap' $true | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Sources.QueueLog' $true | Should -BeNullOrEmpty
        $m.Pending.Contains('Sources.QueueLog') | Should -BeFalse
        Add-SetupServer $m 'EX-MBX-05' | Should -BeNullOrEmpty
        $diff = Get-SetupDiff $m
        $diff.Valid | Should -BeTrue
        $row = { param($key) @($diff.Rows | Where-Object Key -eq $key)[0] }
        (& $row 'Storage.RetentionDays').Was | Should -Be '90'
        (& $row 'Storage.RetentionDays').Now | Should -Be '120'
        (& $row 'Storage.DatabasePath').Now | Should -Be "'D:\data\it''s.sqlite'"
        (& $row 'Storage.DatabasePath').Was | Should -Be '(not in the file)'
        (& $row 'Sources.PopImap').Now | Should -Be '$true'
        (& $row 'Servers').Now | Should -Match '(?m)^@\{ Name = ''EX-MBX-05'' \}$'
        (& $row 'Servers').Was | Should -Match "Name = 'EX-MBX-03'; Functions = @\('Transport'\)"
        $diff.Rows.Key | Should -Not -Contain 'Sources.QueueLog'
        @($diff.Rows | Where-Object { -not $_.Why }).Count | Should -Be 0
    }

    It 'shows nothing to write for a candidate that changes nothing, and the module''s refusal for one that cannot be written' {
        $m = (New-TestModel $script:Four).Model
        $none = Get-SetupDiff $m
        $none.Valid | Should -BeTrue
        $none.Rows.Count | Should -Be 0
        Set-SetupSetting $m 'Storage.RetentionDays' 5 | Should -BeNullOrEmpty
        $refused = Get-SetupDiff $m
        $refused.Valid | Should -BeFalse
        $refused.Errors[0] | Should -Match 'DetailRetentionDays cannot be greater'
    }

    It 'lists what the file holds that the console does not know or does not edit, and keeps them' {
        $text = $script:Four.Replace("Report = @{", "Report = @{`r`n        CustomBanner = 'x'")
        $text = $text.Replace('Noise = @{}', "Noise = @{ A = @('a'); B = @('b') }")
        $m = (New-TestModel $text).Model
        @(Get-SetupUnknownKey $m) | Should -Be @('Report.CustomBanner')
        (Get-SetupKeptArea $m) -join ';' | Should -Match 'Noise \(2 lists\)'
        Set-SetupSetting $m 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
        (Get-SetupDiff $m).Unknown | Should -Be @('Report.CustomBanner')
        (Get-SetupDiff $m).Valid | Should -BeTrue
    }

    It 'saves through the writer, takes the new file as its base, and leaves nothing pending' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        Set-SetupSetting $m 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
        Add-SetupServer $m 'EX-MBX-05' | Should -BeNullOrEmpty
        (Get-SetupSavePolicy $m).CanSave | Should -BeTrue
        $result = Save-SetupModel -Model $m
        $result.Saved | Should -BeTrue
        $result.Applied.Path | Should -Contain 'Storage.RetentionDays'
        Test-Path -LiteralPath $result.BackupPath | Should -BeTrue
        $m.Pending.Count | Should -Be 0
        $m.Saved | Should -BeTrue
        $disk = Import-PowerShellDataFile -LiteralPath $t.Folder.Path
        $disk.Storage.RetentionDays | Should -Be 100
        @($disk.Servers).Count | Should -Be 5
        @(Get-SetupServer $m).Name | Should -Contain 'EX-MBX-05'
        Get-SetupChangeCount $m | Should -Be 0
    }

    It 'passes on the refusal of the writer (SaveNotAllowed) with its reasons, writes nothing, and turns the facts of the window to what the writer found' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        Set-SetupSetting $m 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
        Mock Test-SetupSaveAllowed { [pscustomobject]@{ Allowed = $false; Reasons = @('NotElevated', 'WritableFolder'); Findings = @([pscustomobject]@{ Sid = 'S-1-5-11'; Path = 'C:\Tool\config'; Rights = 'Modify' }) } }
        $failure = $null
        try { [void](Save-SetupModel -Model $m) } catch { $failure = $_.Exception }
        $failure.Data['Code'] | Should -Be 'SaveNotAllowed'
        @($failure.Data['Detail']) | Should -Be @('NotElevated', 'WritableFolder', 'S-1-5-11 C:\Tool\config')
        (Import-PowerShellDataFile -LiteralPath $t.Folder.Path).Storage.RetentionDays | Should -Be 90
        Test-Path -LiteralPath (Join-Path $t.Folder.Config 'backup') | Should -BeFalse
        Update-SetupFromRefusal -Model $m -Detail @($failure.Data['Detail'])
        $m.Facts.Elevated | Should -BeFalse
        @($m.Facts.Findings).Sid | Should -Be @('S-1-5-11')
        (Get-SetupSavePolicy $m).CanSave | Should -BeFalse
    }

    It 'shows, in a demonstration, only constants: the folder, the paths and the dates are those of a made-up installation' {
        $demo = New-SetupModel -Root $script:Package -Demo
        $demo.Root | Should -Be 'C:\Program Files\ExchangeLogReport'
        $demo.ConfigPath | Should -Be 'C:\Program Files\ExchangeLogReport\config\ExchangeLogReport.config.psd1'
        (Get-SetupSetting $demo 'Storage.DatabasePath') | Should -Be 'C:\Program Files\ExchangeLogReport\data\ExchangeLogReport.sqlite'
        (Get-SetupSetting $demo 'Report.TimeZone') | Should -Be (Get-SetupTimeZoneList $demo).Computer
        $first = New-SetupModel -Root $script:Package -Demo -DemoText (Get-SetupDemoConfigText -First)
        (Get-SetupSetting $first 'Report.TimeZone') | Should -Be (Get-SetupTimeZoneList $first).Computer
        Test-SetupDelivered $first | Should -BeTrue
        Close-SetupModel $first
        (Get-SetupTimeZoneList $demo).Computer | Should -Be 'GMT Standard Time'
        $demo.Facts.Discover.lastUtc | Should -Be '2025-12-05T09:30:00Z'
        $demo.Facts.Account | Should -Be 'contoso\exchange-admin'
        Close-SetupModel $demo
    }

    It 'refuses to save when the console is not elevated, when someone else can change the folder, and in a demonstration' {
        $writer = [pscustomobject]@{ Sid = 'S-1-5-21-1-2-3-1001'; Path = 'C:\x'; Rights = 'Write' }
        foreach ($case in @(@{ Facts = (New-TestFacts -Elevated $false); Reason = 'NotElevated' }, @{ Facts = (New-TestFacts -Findings @($writer)); Reason = 'WritableFolder' })) {
            $t = New-TestModel $script:Four -Facts $case.Facts
            Set-SetupSetting $t.Model 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
            $policy = Get-SetupSavePolicy $t.Model
            $policy.CanSave | Should -BeFalse
            $policy.Reasons | Should -Contain $case.Reason
            Get-Code { Save-SetupModel -Model $t.Model } | Should -Be 'SaveNotAllowed'
            (Import-PowerShellDataFile -LiteralPath $t.Folder.Path).Storage.RetentionDays | Should -Be 90
            (Get-SetupScreenInfo $t.Model 'Review' -Acknowledged $true).CanContinue | Should -BeFalse
        }
        $demo = New-SetupModel -Root $script:Package -Demo
        (Get-SetupSavePolicy $demo).Reasons | Should -Contain 'Demonstration'
        Get-Code { Save-SetupModel -Model $demo } | Should -Be 'SaveNotAllowed'
        Close-SetupModel $demo
    }

    It 'turns Restart as administrator off when the folder has another writer, and on only when not elevated' {
        $writer = [pscustomobject]@{ Sid = 'S-1-5-21-1-2-3-1001'; Path = 'C:\x'; Rights = 'Write' }
        (Get-SetupSavePolicy (New-TestModel $script:Four -Facts (New-TestFacts -Elevated $false)).Model).CanRestart | Should -BeTrue
        (Get-SetupSavePolicy (New-TestModel $script:Four -Facts (New-TestFacts -Elevated $false -Findings @($writer))).Model).CanRestart | Should -BeFalse
        (Get-SetupSavePolicy (New-TestModel $script:Four -Facts (New-TestFacts -Elevated $true)).Model).CanRestart | Should -BeFalse
    }

    It 'detects a file edited meanwhile, and merges: the new values kept, a value changed in both places offered with its three values' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        Set-SetupSetting $m 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Collection.BackfillDays' 7 | Should -BeNullOrEmpty
        Test-SetupFileChanged $m | Should -BeFalse
        $edited = [IO.File]::ReadAllText($t.Folder.Path).Replace('RetentionDays = 90', 'RetentionDays = 120').Replace('BackfillDays = 14', 'BackfillDays = 14; StaleSourceHours = 12')
        [IO.File]::WriteAllText($t.Folder.Path, $edited, [Text.UTF8Encoding]::new($false))
        Test-SetupFileChanged $m | Should -BeTrue
        Get-Code { Save-SetupModel -Model $m } | Should -Be 'FileChanged'
        $merge = Update-SetupFromDisk -Model $m
        $merge.Collisions.Path | Should -Be @('Storage.RetentionDays')
        $merge.Collisions[0].Theirs | Should -Be 120
        $merge.Collisions[0].Ours | Should -Be 100
        $merge.Collisions[0].Base | Should -Be 90
        @($merge.Unresolved) | Should -Be @('Storage.RetentionDays')
        $merge.Changes.Keys | Should -Contain 'Collection.BackfillDays'
        Update-SetupFromDisk -Model $m -Resolution @{ 'Storage.RetentionDays' = 'Theirs' } -Apply | Out-Null
        Test-SetupFileChanged $m | Should -BeFalse
        Get-SetupSetting $m 'Storage.RetentionDays' | Should -Be 120
        Get-SetupSetting $m 'Collection.BackfillDays' | Should -Be 7
        Get-SetupChangeCount $m | Should -Be 1
        (Save-SetupModel -Model $m).Saved | Should -BeTrue
        $disk = Import-PowerShellDataFile -LiteralPath $t.Folder.Path
        $disk.Storage.RetentionDays | Should -Be 120
        $disk.Collection.BackfillDays | Should -Be 7
        $disk.Collection.StaleSourceHours | Should -Be 12
    }

    It 'hands the e-mail password to the module once and never keeps it in the model, the result or the file' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        Set-SetupSetting $m 'Mail.Enabled' $true | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.SmtpServer' 'smtp.contoso.com' | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.From' 'report@contoso.com' | Should -BeNullOrEmpty
        Set-SetupMailAddress $m 'a@contoso.com' | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.Authentication' 'Basic' | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.CredentialFile' (Join-Path $t.Folder.Config 'mail.credential') 2>$null | Out-Null
        $secret = [Security.SecureString]::new()
        foreach ($char in 'Pa55-Secret-Word'.ToCharArray()) { $secret.AppendChar($char) }
        $credential = [pscredential]::new('svc-report', $secret)
        $result = Save-SetupModel -Model $m -MailCredential $credential
        $result.Saved | Should -BeTrue
        $result.CredentialSaved | Should -BeTrue
        $result.CredentialError | Should -Be ''
        $seen = ($m | ConvertTo-Json -Depth 6 -WarningAction SilentlyContinue) + ($result | ConvertTo-Json -Depth 4) + [IO.File]::ReadAllText($t.Folder.Path)
        $seen | Should -Not -Match 'Pa55-Secret-Word'
        $seen | Should -Not -Match 'svc-report'
    }
}

Describe 'The checks' {
    It 'tells each fact in words: administrator, the folder, the file, the package, PowerShell, the desktop' {
        $t = New-TestModel $script:Four
        $checks = @(Get-SetupCheck $t.Model -Edit)
        $by = { param($id) @($checks | Where-Object Id -eq $id)[0] }
        (& $by 'Package').State | Should -Be 'ok'
        (& $by 'PowerShell').Title | Should -Be 'PowerShell 7.6.10 from the package'
        (& $by 'Desktop').State | Should -Be 'ok'
        (& $by 'Administrator').State | Should -Be 'ok'
        (& $by 'Folder').State | Should -Be 'ok'
        (& $by 'File').State | Should -Be 'ok'
        (& $by 'File').Text | Should -Be 'The module accepts it: 4 servers, 0 errors, 0 warnings.'
        (& $by 'Space').State | Should -Be 'ok'
        (& $by 'Access').State | Should -Be 'info'
        (& $by 'Rollback').State | Should -Be 'info'
    }

    It 'warns, with the action to take, when not an administrator, when the folder has another writer, and when the file is the delivered one' {
        $writer = [pscustomobject]@{ Sid = 'S-1-5-21-1-2-3-1001'; Path = 'C:\x'; Rights = 'Write' }
        $user = @(Get-SetupCheck (New-TestModel $script:Four -Facts (New-TestFacts -Elevated $false)).Model -Edit)
        ($user | Where-Object Id -eq 'Administrator').State | Should -Be 'warn'
        ($user | Where-Object Id -eq 'Administrator').Action | Should -Be 'Restart'
        $open = @(Get-SetupCheck (New-TestModel $script:Four -Facts (New-TestFacts -Findings @($writer))).Model -Edit)
        ($open | Where-Object Id -eq 'Folder').State | Should -Be 'warn'
        ($open | Where-Object Id -eq 'Folder').Text | Should -Match 'S-1-5-21-1-2-3-1001'
        $first = @(Get-SetupCheck (New-TestModel -Facts (New-TestFacts)).Model)
        ($first | Where-Object Id -eq 'File').State | Should -Be 'warn'
        ($first | Where-Object Id -eq 'File').Title | Should -Match 'delivered'
        $first.Id | Should -Not -Contain 'Tasks'
    }

    It 'tells what a 3.2 package would refuse: a server that sets Functions or Sources, and not a new key of the sources' {
        $m = (New-TestModel $script:Four).Model
        $finding = @(Get-SetupRollbackFinding $m)
        $finding.Count | Should -Be 2
        $finding.Server | Should -Be @('EX-MBX-03', 'EX-MBX-04')
        (@(Get-SetupCheck $m -Edit) | Where-Object Id -eq 'Rollback').State | Should -Be 'info'
        $plain = (New-TestModel ($script:Four -replace "; Functions = @\('[A-Za-z]+'\)", '')).Model
        @(Get-SetupRollbackFinding $plain).Count | Should -Be 0
        Set-SetupSource $plain 'PopImap' $true | Should -BeNullOrEmpty
        @(Get-SetupRollbackFinding $plain).Count | Should -Be 0
        Set-SetupServerUse $plain 'EX-MBX-01' 'Transport' | Should -BeNullOrEmpty
        @(Get-SetupRollbackFinding $plain).Server | Should -Be @('EX-MBX-01')
    }

    It 'reads the tasks through the module''s records: present, absent, unreadable, and the rhythm' {
        $m = (New-TestModel $script:Four).Model
        $tasks = @(Get-SetupTaskChoice $m)
        $tasks.State | Should -Be @('Created', 'Created', 'NotCreated')
        $check = @(Get-SetupCheck $m -Edit) | Where-Object Id -eq 'Tasks'
        $check.State | Should -Be 'ok'
        $check.Text | Should -Match 'The collection task exists \(every hour\)\. The daily report exists \(every day\)\.'
        $m.Facts.Tasks = @($m.Facts.Tasks | Where-Object { $_.Name -notmatch 'collect' })
        (@(Get-SetupCheck $m -Edit) | Where-Object Id -eq 'Tasks').State | Should -Be 'warn'
        $m.Facts.Tasks = @($m.Facts.Tasks | ForEach-Object { $_.Readable = $false; $_ })
        (@(Get-SetupCheck $m -Edit) | Where-Object Id -eq 'Tasks').State | Should -Be 'info'
        $m.Facts.Tasks[0].Readable = $true
        $m.Facts.TasksRead = $false
        (@(Get-SetupCheck $m -Edit) | Where-Object Id -eq 'Tasks').Text | Should -Match 'could not be read'
    }

    It 'warns that Discover is old, and says when the collection runs less often than the reports expect' {
        $m = (New-TestModel $script:Four).Model
        $checks = @(Get-SetupCheck $m -Edit)
        ($checks | Where-Object Id -eq 'Discover').State | Should -Be 'warn'
        ($checks | Where-Object Id -eq 'Discover').Text | Should -Match 'discovered 41 days ago \(limit 30\)'
        ($checks | Where-Object Id -eq 'Rhythm') | Should -BeNullOrEmpty
        $collect = $m.Facts.Tasks | Where-Object Name -match 'collect'
        $collect.IntervalSeconds = 86400
        (@(Get-SetupCheck $m -Edit) | Where-Object Id -eq 'Rhythm').State | Should -Be 'info'
    }

    It 'chooses the window only where one can open: Server Core, a remote session, no desktop and a restricted language mode give the text' -ForEach @(
        @{ Name = 'desktop'; Installation = 'Server'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = ''; Expect = 'Window'; Id = 'Desktop' }
        @{ Name = 'client'; Installation = 'Client'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = ''; Expect = 'Window'; Id = 'Desktop' }
        @{ Name = 'core'; Installation = 'Server Core'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = ''; Expect = 'Text'; Id = 'ServerCore' }
        @{ Name = 'nano'; Installation = 'Nano Server'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = ''; Expect = 'Text'; Id = 'ServerCore' }
        @{ Name = 'remote'; Installation = 'Server'; Remote = $true; Interactive = $true; Mode = 'FullLanguage'; Load = ''; Expect = 'Text'; Id = 'Remote' }
        @{ Name = 'service'; Installation = 'Server'; Remote = $false; Interactive = $false; Mode = 'FullLanguage'; Load = ''; Expect = 'Text'; Id = 'NotInteractive' }
        @{ Name = 'constrained'; Installation = 'Server'; Remote = $false; Interactive = $true; Mode = 'ConstrainedLanguage'; Load = ''; Expect = 'Text'; Id = 'LanguageMode' }
        @{ Name = 'wpf'; Installation = 'Server'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = 'FileNotFound'; Expect = 'Text'; Id = 'WpfUnavailable' }
    ) {
        $facts = New-TestFacts -Installation $Installation -Remote $Remote
        $facts.Interactive = $Interactive
        $facts.LanguageMode = $Mode
        $decision = Get-SetupLaunchDecision -Facts $facts -LoadError $Load
        $decision.Mode | Should -Be $Expect
        $decision.Id | Should -Be $Id
        if ($Expect -eq 'Text') { $decision.Reason | Should -Not -BeNullOrEmpty }
    }

    It 'decides in a fixed order, the first fact that applies: the apartment, then Server Core, a remote session, no desktop, the language mode, the window system; whatever the session the tests run in' -ForEach @(
        @{ Apartment = 'MTA'; Installation = 'Server Core'; Remote = $true; Interactive = $false; Mode = 'ConstrainedLanguage'; Load = 'x'; Id = 'NotSingleThreaded' }
        @{ Apartment = 'STA'; Installation = 'Server Core'; Remote = $true; Interactive = $false; Mode = 'ConstrainedLanguage'; Load = 'x'; Id = 'ServerCore' }
        @{ Apartment = 'STA'; Installation = 'Server'; Remote = $true; Interactive = $false; Mode = 'ConstrainedLanguage'; Load = 'x'; Id = 'Remote' }
        @{ Apartment = 'STA'; Installation = 'Server'; Remote = $false; Interactive = $false; Mode = 'ConstrainedLanguage'; Load = 'x'; Id = 'NotInteractive' }
        @{ Apartment = 'STA'; Installation = 'Server'; Remote = $false; Interactive = $true; Mode = 'ConstrainedLanguage'; Load = 'x'; Id = 'LanguageMode' }
        @{ Apartment = 'STA'; Installation = 'Client'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = 'x'; Id = 'WpfUnavailable' }
        @{ Apartment = 'STA'; Installation = 'Client'; Remote = $false; Interactive = $true; Mode = 'FullLanguage'; Load = ''; Id = 'Desktop' }
    ) {
        $facts = New-TestFacts -Installation $Installation -Remote $Remote
        $facts.Apartment = $Apartment; $facts.Interactive = $Interactive; $facts.LanguageMode = $Mode
        $decision = Get-SetupLaunchDecision -Facts $facts -LoadError $Load
        $decision.Id | Should -Be $Id
        if ($Id -eq 'NotSingleThreaded') { $decision.Reason | Should -Match 'single-threaded apartment' }
    }

    It 'reads the facts of the session that runs, so that the entry decides from the same function that the tests give made-up facts' {
        $fact = Get-SetupSessionFact
        $fact.Apartment | Should -Be ([string][Threading.Thread]::CurrentThread.GetApartmentState())
        $fact.Interactive | Should -Be ([Environment]::UserInteractive)
        (Get-SetupLaunchDecision -Facts $fact).Id | Should -BeIn 'NotSingleThreaded', 'ServerCore', 'Remote', 'NotInteractive', 'LanguageMode', 'Desktop'
    }

    It 'says genuine only for a package that this process verified: a tree without a manifest is not verified, and only a demonstration is made up' {
        $real = New-SetupFolder -Base $script:Base -Package $script:Package
        $facts = Get-SetupFacts -Root $real.Root
        $facts.PackageVerified | Should -BeFalse
        $model = New-SetupModel -Root $real.Root -ConfigPath $real.Path -Facts $facts
        $row = @(Get-SetupCheck $model) | Where-Object Id -eq 'Package'
        $row.State | Should -Be 'warn'
        $row.Title | Should -Not -Match 'genuine'
        $row.Text | Should -Not -Match '214|Signed by its owner'
        $demo = New-SetupModel -Root $script:Package -Demo
        (@(Get-SetupCheck $demo) | Where-Object Id -eq 'Package').Title | Should -Be 'The package is genuine'
        $text = (@(Invoke-SetupCheckText -Model $demo 6>&1 | ForEach-Object { [string]$_ }) -join "`n") -replace '\x1B\[[0-9;]*m', ''
        $text | Should -Match 'DEMONSTRATION, made-up data'
        Close-SetupModel $demo
    }

    It 'names the counters set in words, as the Windows data collector set: no file of the console names the Windows tool that creates it' {
        foreach ($file in 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1', 'src\Setup.Config.ps1', 'Start-Setup.ps1') { [IO.File]::ReadAllText((Join-Path $script:Package $file)) | Should -Not -Match '(?i)\blogman\b' -Because $file }
    }

    It 'gives the exit codes of -Check: 0 valid, 2 with warnings, 1 refused or unreadable' {
        $good = New-TestModel $script:Four
        $good.Model.Facts.Tasks = @($good.Model.Facts.Tasks | Where-Object { $_.Name -notmatch 'monthly' })
        $good.Model.Facts.Discover = $null
        $good.Model.Facts.Findings = @()
        $checks = @(Get-SetupCheck $good.Model -Edit)
        Get-SetupCheckExitCode $good.Model $checks | Should -Be 0
        (New-TestModel $script:Four -Facts (New-TestFacts -Elevated $false)).Model | ForEach-Object { Get-SetupCheckExitCode $_ } | Should -Be 2
        $bad = (New-TestModel ($script:Four -replace 'RetentionDays = 90', 'RetentionDays = 5')).Model
        Get-SetupCheckExitCode $bad | Should -Be 1
        $missing = New-SetupModel -Root (Join-Path $script:Base 'nowhere') -Facts (New-TestFacts)
        Get-SetupCheckExitCode $missing | Should -Be 1
    }

    It 'prints -Check in the house format, reads and writes nothing, and ends with the next steps and the exit code' {
        $t = New-TestModel $script:Four
        $before = [IO.File]::ReadAllBytes($t.Folder.Path)
        $output = @(Invoke-SetupCheckText -Model $t.Model 6>&1 | ForEach-Object { [string]$_ })
        $code = $output[-1]
        $text = ($output | Select-Object -SkipLast 1) -join "`n"
        $text = [regex]::Replace($text, '\x1B\[[0-9;]*m', '')
        $text | Should -Match 'Exchange Log Report setup'
        $text | Should -Match '1/2'
        $text | Should -Match '2/2'
        $text | Should -Match 'Accepted by the module: 4 server\(s\), 0 errors'
        $text | Should -Match 'Next steps'
        $text | Should -Match 'Exit code'
        [IO.File]::ReadAllBytes($t.Folder.Path) | Should -Be $before
        Test-Path -LiteralPath (Join-Path $t.Folder.Config 'backup') | Should -BeFalse
        $text | Should -Not -Match 'Presentation'
    }

    It 'prints the error block and exit code 1 for a file that the module refuses' {
        $t = New-TestModel ($script:Four -replace 'RetentionDays = 90', 'RetentionDays = 5')
        $output = @(& { $c = Invoke-SetupCheckText -Model $t.Model; "CODE=$c" } 6>&1 | ForEach-Object { [string]$_ })
        $text = [regex]::Replace(($output -join "`n"), '\x1B\[[0-9;]*m', '')
        $text | Should -Match 'CODE=1'
        $text | Should -Match 'DetailRetentionDays cannot be greater than Storage.RetentionDays'
        $text | Should -Match 'The configuration is refused'
    }
}

Describe 'Nothing outside the package folder is opened, no server is contacted' {
    It 'shows a database, a report folder or an identity map on a share as findings, reads no free space for it, and does not wait for it' {
        $share = '\\setup-model-test.invalid\share'
        $text = $script:Four.Replace("RetentionDays = 90", "RetentionDays = 90`r`n        DatabasePath = '$share\db\x.sqlite'").Replace("TimeZone = 'GMT Standard Time'", "TimeZone = 'GMT Standard Time'`r`n        OutputPath = '$share\reports'").Replace('Collection = @{ BackfillDays = 14 }', "Collection = @{ BackfillDays = 14; IdentityMapFile = '$share\map.psd1' }")
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $t = New-TestModel $text
        $m = $t.Model
        $verdict = Get-SetupVerdict $m
        $findings = @(Get-SetupPathFinding $m)
        $clock.Stop()
        $verdict.Valid | Should -BeTrue
        $findings.Key | Should -Contain 'Storage.DatabasePath'
        $findings.Key | Should -Contain 'Report.OutputPath'
        $findings.Key | Should -Contain 'Collection.IdentityMapFile'
        @($findings | Where-Object Key -eq 'Collection.IdentityMapFile').Kind | Should -Be 'Outside'
        $verdict.NotRead.Key | Should -Contain 'Collection.IdentityMapFile'
        (Get-SetupFreeSpace -Settings $verdict.Settings).Known | Should -BeFalse
        (Get-SetupFreeSpace -Settings $verdict.Settings).Note | Should -Match 'network share'
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 30
        (@(Get-SetupCheck $m) | Where-Object Id -eq 'Path').Count | Should -BeGreaterThan 1
        Get-SetupDiff $m | ForEach-Object { $_.Valid } | Should -BeTrue
    }

    It 'tests the access of a server only for a host name, only on its own call' {
        $m = (New-TestModel $script:Four).Model
        (Test-SetupServerAccess $m '10.0.0.1').Checked | Should -BeFalse
        (Test-SetupServerAccess $m '10.0.0.1').Problems[0] | Should -Match 'IP address'
        (Test-SetupServerAccess $m '\\evil\share').Checked | Should -BeFalse
        (Test-SetupServerAccess $m '-Mode').Checked | Should -BeFalse
        (Test-SetupServerAccess $m 'EX-NOT-LISTED').Problems[0] | Should -Match 'not in the list'
        $text = (Get-Command Get-SetupVerdict).ScriptBlock.ToString() + (Get-Command Get-SetupCheck).ScriptBlock.ToString() + (Get-Command New-SetupModel).ScriptBlock.ToString() + (Get-Command Get-SetupView).ScriptBlock.ToString()
        $text | Should -Not -Match 'Test-ExlServerAccess'
    }
}

Describe 'The commands' {
    BeforeAll {
        $script:Calls = [Collections.Generic.List[object]]::new()
        $script:SetupRunner = { param($command) $script:Calls.Add($command); [pscustomobject]@{ Name = $command.Name; Display = $command.Display; Style = $command.Style; Process = $null; Out = $null; Err = $null; Fake = $true; Result = [pscustomobject]@{ Done = $true; ExitCode = 0; Lines = @('ok'); Style = $command.Style } } }
    }
    AfterAll { $script:SetupRunner = $null }

    It 'has a closed list of names, each with its launcher from the package root and its fixed words, and shows the same line that it starts' {
        $expected = [ordered]@{
            CreateTasks = '.\Run-Collector.cmd -Mode Status -CreateTasks'
            CreateTasksEvery2Hours = '.\Run-Collector.cmd -Mode Status -CreateTasks -CollectionIntervalHours 2'
            CounterSetBlocks = '.\Run-Collector.cmd -Mode Status -CounterSetCommands'
            Collect = '.\Run-Collector.cmd -Mode Collect'
            Status = '.\Run-Collector.cmd -Mode Status'
            MailCheck = '.\Run-Collector.cmd -Mode MailCheck'
            Discover = '.\Run-Collector.cmd -Mode Discover'
            RestartElevated = '.\Start-Setup.cmd'
        }
        $script:SetupCommands.Keys | Should -Be @($expected.Keys)
        foreach ($name in $expected.Keys) {
            $command = Get-SetupCommandLine -Root 'C:\Program Files\ExchangeLogReport\' -Name $name
            $command.Display | Should -BeExactly $expected[$name]
            $command.FileName | Should -BeExactly ('C:\Program Files\ExchangeLogReport\' + $(if ($name -eq 'RestartElevated') { 'Start-Setup.cmd' } else { 'Run-Collector.cmd' }))
            $command.WorkingDirectory | Should -BeExactly 'C:\Program Files\ExchangeLogReport'
            $command.ArgumentList | Should -Not -Match '[\\"]'
        }
        foreach ($bad in 'collect', 'Collect ', 'Run-Collector.cmd', 'cmd', '..\x') { Get-Code { Get-SetupCommandLine -Root 'C:\p' -Name $bad } | Should -Be 'CommandNotAllowed' }
    }

    It 'takes one value besides its fixed words, a host name, re-checked there, as an argument of its own' {
        $command = Get-SetupCommandLine -Root 'C:\p' -Name 'Discover' -Server ' EX-MBX-01.contoso.com '
        $command.ArgumentList | Should -Be @('-Mode', 'Discover', '-ConnectTo', 'EX-MBX-01.contoso.com')
        $command.Display | Should -BeExactly '.\Run-Collector.cmd -Mode Discover -ConnectTo EX-MBX-01.contoso.com'
        foreach ($bad in '10.0.0.1', '::1', '-Mode', '-ConnectTo x', 'a b', 'a;b', 'a&b', 'a|b', '"a"', 'a`b', 'a$b', '$(x)', '..\x', '\\srv\share', 'srv:80', 'a/b', "a`nb", 'é', ('a' * 300)) {
            Get-Code { Get-SetupCommandLine -Root 'C:\p' -Name 'Discover' -Server $bad } | Should -Be 'ServerNameRefused'
        }
        Get-Code { Get-SetupCommandLine -Root 'C:\p' -Name 'Collect' -Server 'EX-MBX-01' } | Should -Be 'CommandNotAllowed'
    }

    It 'starts through the one function, only when elevated and the folder is safe, and never starts the command that is only shown' {
        $script:Calls.Clear()
        $t = New-TestModel $script:Four
        $result = Start-SetupCommand -Model $t.Model -Name 'CreateTasks'
        $script:Calls.Count | Should -Be 1
        $script:Calls[0].Name | Should -Be 'CreateTasks'
        $script:Calls[0].ArgumentList | Should -Be @('-Mode', 'Status', '-CreateTasks')
        $script:Calls[0].WorkingDirectory | Should -Be $t.Model.Root
        (Receive-SetupCommand $result).Done | Should -BeTrue
        Get-Code { Start-SetupCommand -Model $t.Model -Name 'CreateTasksEvery2Hours' } | Should -Be 'CommandNotAllowed'
        Get-Code { Start-SetupCommand -Model $t.Model -Name 'Discover' -Server '10.1.1.1' } | Should -Be 'ServerNameRefused'
        $script:Calls.Count | Should -Be 1
        $user = (New-TestModel $script:Four -Facts (New-TestFacts -Elevated $false)).Model
        foreach ($name in 'CreateTasks', 'CounterSetBlocks', 'Collect', 'Status', 'MailCheck', 'Discover') { Get-Code { Start-SetupCommand -Model $user -Name $name } | Should -Be 'NotAllowed' }
        $writer = [pscustomobject]@{ Sid = 'S-1-5-21-1-2-3-1001'; Path = 'C:\x'; Rights = 'Write' }
        $open = (New-TestModel $script:Four -Facts (New-TestFacts -Findings @($writer))).Model
        Get-Code { Start-SetupCommand -Model $open -Name 'Status' } | Should -Be 'NotAllowed'
        Get-Code { Start-SetupCommand -Model $open -Name 'RestartElevated' } | Should -Be 'NotAllowed'
        $script:Calls.Count | Should -Be 1
        Start-SetupCommand -Model $user -Name 'RestartElevated' | Out-Null
        $script:Calls[-1].Name | Should -Be 'RestartElevated'
        $script:Calls[-1].ArgumentList.Count | Should -Be 0
        Get-Code { Start-SetupCommand -Model $t.Model -Name 'RestartElevated' } | Should -Be 'NotAllowed'
    }

    It 'lists the steps of the last page from the model, each with the command it shows' {
        $m = (New-TestModel $script:Four).Model
        $rows = @(Get-SetupCommandRows $m)
        $rows.Name | Should -Be @('CreateTasks', 'CounterSetBlocks', 'Collect', 'Status')
        $rows.Command | Should -Be @('.\Run-Collector.cmd -Mode Status -CreateTasks', '.\Run-Collector.cmd -Mode Status -CounterSetCommands', '.\Run-Collector.cmd -Mode Collect', '.\Run-Collector.cmd -Mode Status')
        $rows[2].Description | Should -Match 'last 14 days of logs of 4 servers'
        Set-SetupSetting $m 'Sources.PerformanceCounters' $false | Should -BeNullOrEmpty
        Set-SetupSetting $m 'Mail.Enabled' $true | Should -BeNullOrEmpty
        (Get-SetupCommandRows $m).Name | Should -Be @('CreateTasks', 'Collect', 'Status', 'MailCheck')
    }

    It 'is the only function that creates a process, in every script of the console' {
        $names = foreach ($file in 'src\Setup.Config.ps1', 'src\Setup.Model.ps1') {
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package $file), [ref]$null, [ref]$null)
            $hits = $ast.FindAll({
                    param($node)
                    ($node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in 'Start-Process', 'Invoke-Item', 'Invoke-WmiMethod', 'Invoke-CimMethod', 'Start-Job', 'Start-ThreadJob') -or
                    ($node -is [Management.Automation.Language.TypeExpressionAst] -and $node.TypeName.Name -match '(^|\.)ProcessStartInfo$|(^|\.)Process$') -or
                    ($node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Member.Value -eq 'Start' -and $node.Expression.Extent.Text -match 'Process')
                }, $true)
            foreach ($hit in $hits) {
                $parent = $hit.Parent
                while ($null -ne $parent -and $parent -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $parent = $parent.Parent }
                if ($null -eq $parent) { 'TOP' } else { $parent.Name }
            }
        }
        @($names | Select-Object -Unique) | Should -Be @('Start-SetupCommand')
    }

    It 'makes a demonstration answer without a process, and records what it would have started' {
        $script:SetupRunner = $null
        $demo = New-SetupModel -Root $script:Package -Demo
        $demo.Worker = $script:Worker
        try {
            $handle = Start-SetupCommand -Model $demo -Name 'CreateTasks'
            $handle.Fake | Should -BeTrue
            $handle.Process | Should -BeNullOrEmpty
            (Receive-SetupCommand $handle).Lines.Count | Should -BeGreaterThan 0
            (Receive-SetupCommand (Start-SetupCommand -Model $demo -Name 'CounterSetBlocks')).Lines.Count | Should -Be 4
        }
        finally { $demo.Worker = $null }
    }
}

Describe 'The window definition is read from verified bytes' {
    BeforeAll {
        function New-Listed {
            param([byte[]]$Bytes, [switch]$Unlisted)
            $root = Join-Path $script:Base ('v-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            [void][IO.Directory]::CreateDirectory((Join-Path $root 'templates'))
            [IO.File]::WriteAllBytes((Join-Path $root 'templates\Setup.Gui.xaml'), $Bytes)
            $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
            $files = @([pscustomobject]@{ Path = 'Start-Setup.cmd'; Sha256 = ('A' * 64) })
            if (-not $Unlisted) { $files += [pscustomobject]@{ Path = 'templates\Setup.Gui.xaml'; Sha256 = $hash } }
            & (Get-Module ExchangeLogReport) {
                param($r, $f) [void](Register-ExlVerification -Verified ([pscustomobject]@{ Root = $r; Files = $f; ManifestSha256 = ('B' * 64); Distribution = $true; Hashed = @() }))
            } ([IO.Path]::TrimEndingDirectorySeparator($root)) $files
            $root
        }
    }

    It 'returns the bytes that were hashed when the hash is the one the verifier returned to this process' {
        $bytes = [Text.Encoding]::UTF8.GetBytes('<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"/>')
        $root = New-Listed -Bytes $bytes
        $read = Read-SetupVerifiedFile -Root $root -Relative 'templates\Setup.Gui.xaml'
        $read.Bytes | Should -Be $bytes
        $read.Verified | Should -BeTrue
        $read.Sha256 | Should -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)))
    }

    It 'refuses a file that changed by one byte, a file the manifest does not list, a path outside the package folder, and a package this process holds no verification of' {
        $bytes = [Text.Encoding]::UTF8.GetBytes('<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"/>')
        $root = New-Listed -Bytes $bytes
        $changed = $bytes.Clone(); $changed[10] = $changed[10] -bxor 1
        [IO.File]::WriteAllBytes((Join-Path $root 'templates\Setup.Gui.xaml'), $changed)
        Get-Code { Read-SetupVerifiedFile -Root $root -Relative 'templates\Setup.Gui.xaml' } | Should -Be 'NotVerified'
        $unlisted = New-Listed -Bytes $bytes -Unlisted
        Get-Code { Read-SetupVerifiedFile -Root $unlisted -Relative 'templates\Setup.Gui.xaml' } | Should -Be 'NotVerified'
        Get-Code { Read-SetupVerifiedFile -Root $root -Relative '..\x.xaml' } | Should -Be 'FileOutsidePackage'
        $bare = Join-Path $script:Base 'bare'
        [void][IO.Directory]::CreateDirectory((Join-Path $bare 'templates'))
        [IO.File]::WriteAllBytes((Join-Path $bare 'templates\Setup.Gui.xaml'), $bytes)
        Get-Code { Read-SetupVerifiedFile -Root $bare -Relative 'templates\Setup.Gui.xaml' } | Should -Be 'NotVerified'
        (Read-SetupVerifiedFile -Root $bare -Relative 'templates\Setup.Gui.xaml' -AllowUnverified).Verified | Should -BeFalse
    }

    It 'opens the file with a handle that denies writing and reads it once' {
        $text = (Get-Command Read-SetupVerifiedFile).ScriptBlock.ToString()
        $text | Should -Match '\[IO\.FileShare\]::Read,'
        $text | Should -Match '\[IO\.FileAccess\]::Read'
        ([regex]::Matches($text, 'FileStream\]::new')).Count | Should -Be 1
        $text | Should -Not -Match 'ReadAllText|ReadAllBytes|Get-Content'
    }

    It 'finds the assemblies of the window system that were not loaded from the folder of the package PowerShell' {
        Get-SetupAssemblyProblem -Folder $PSHOME | Should -BeNullOrEmpty
        $code = "Add-Type -AssemblyName PresentationFramework; . '$((Join-Path $script:Package 'src\Setup.Config.ps1'))'; . '$((Join-Path $script:Package 'src\Setup.Model.ps1'))'; " +
            "'IN=' + @(Get-SetupAssemblyProblem -Folder `$PSHOME).Count; 'OUT=' + @(Get-SetupAssemblyProblem -Folder (Join-Path `$env:TEMP 'not-the-folder')).Count"
        $answer = @(& (Join-Path $PSHOME 'pwsh.exe') -NoProfile -NonInteractive -Command $code 2>&1 | ForEach-Object { [string]$_ })
        $answer | Should -Contain 'IN=0'
        $answer | Where-Object { $_ -like 'OUT=*' } | ForEach-Object { [int]$_.Substring(4) } | Should -BeGreaterThan 0
    }
}

Describe 'The check of the Review and of Save has a real limit, and one console holds the folder' {
    It 'stops the patch of the writer in the checking runspace at the limit: the Review says it was stopped, nothing is written' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        $m.Worker = $null
        Set-SetupSetting $m 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
        (Get-SetupVerdict $m).Valid | Should -BeTrue
        $previous = $script:SetupValidationSeconds
        try {
            $script:SetupValidationSeconds = 0.001
            Get-Code { Get-SetupBoundedPatch -Model $m -Changes @{ 'Storage.RetentionDays' = 100 } } | Should -Be 'ValidationTimeout'
            $m.Worker | Should -BeNullOrEmpty
            $diff = Get-SetupDiff $m
            $diff.Valid | Should -BeFalse
            $diff.Errors[0] | Should -Match 'took more than 0.001 seconds and was stopped'
        }
        finally { $script:SetupValidationSeconds = $previous; Close-SetupModel $m }
        (Import-PowerShellDataFile -LiteralPath $t.Folder.Path).Storage.RetentionDays | Should -Be 90
        $again = Get-SetupBoundedPatch -Model $m -Changes @{ 'Storage.RetentionDays' = 100 }
        $again.Applied.Path | Should -Contain 'Storage.RetentionDays'
        Close-SetupModel $m
    }

    It 'gives the code and the problems of the writer back from the checking runspace' {
        $m = (New-TestModel $script:Four).Model
        $code = Get-Code { Get-SetupBoundedPatch -Model $m -Changes @{ 'Storage.RetentionDays' = 5 } }
        $code | Should -Be 'CandidateInvalid'
        try { Get-SetupBoundedPatch -Model $m -Changes @{ 'Storage.RetentionDays' = 5 } } catch { $_.Exception.Data['Detail'] -join ' ' | Should -Match 'DetailRetentionDays cannot be greater' }
        Get-Code { Get-SetupBoundedPatch -Model $m -Changes @{ 'Security.RequireProtectedFolder' = $false } } | Should -Be 'KeyNotAllowed'
    }

    It 'holds the lock of the package folder for the life of the console: a second console is read-only, says why, and can neither save nor start a command' {
        $t = New-TestModel $script:Four
        $m = $t.Model
        $info = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
        foreach ($argument in '-NoProfile', '-NonInteractive', '-Command', ". '$(Join-Path $script:Package 'src\Setup.Config.ps1')'; `$lock = Enter-SetupLock -Root '$($m.Root)'; 'LOCKED'; [void][Console]::In.ReadLine(); Exit-SetupLock `$lock") { $info.ArgumentList.Add($argument) }
        $info.UseShellExecute = $false; $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true
        $other = [Diagnostics.Process]::Start($info)
        try {
            $other.StandardOutput.ReadLine() | Should -Be 'LOCKED'
            Enter-SetupModelLock $m
            $m.Busy | Should -BeTrue
            $m.Lock | Should -BeNullOrEmpty
            $policy = Get-SetupSavePolicy $m
            $policy.CanSave | Should -BeFalse
            $policy.Reasons | Should -Contain 'ConsoleBusy'
            Get-SetupSaveReason $policy | Should -Be 'Another setup console is open on this package folder: this one is read-only.'
            Set-SetupSetting $m 'Storage.RetentionDays' 100 | Should -BeNullOrEmpty
            Get-Code { Save-SetupModel -Model $m } | Should -Be 'SaveNotAllowed'
            Get-Code { Start-SetupCommand -Model $m -Name 'Status' } | Should -Be 'NotAllowed'
            (Get-SetupScreenInfo $m 'Review' -Acknowledged $true).CanContinue | Should -BeFalse
            (Import-PowerShellDataFile -LiteralPath $t.Folder.Path).Storage.RetentionDays | Should -Be 90
        }
        finally {
            $other.StandardInput.WriteLine('go')
            [void]$other.WaitForExit(30000)
            if (-not $other.HasExited) { $other.Kill() }
            $other.Dispose()
        }
        $m.Busy = $false
        Enter-SetupModelLock $m
        $m.Busy | Should -BeFalse
        $m.Lock | Should -Not -BeNullOrEmpty
        (Save-SetupModel -Model $m).Saved | Should -BeTrue
        Close-SetupModel $m
        $m.Lock | Should -BeNullOrEmpty
    }

    It 'does not take the lock in a demonstration, and gives it back at close' {
        $demo = New-SetupModel -Root $script:Package -Demo
        Enter-SetupModelLock $demo
        $demo.Lock | Should -BeNullOrEmpty
        $demo.Busy | Should -BeFalse
        $t = New-TestModel $script:Four
        Enter-SetupModelLock $t.Model
        $t.Model.Lock | Should -Not -BeNullOrEmpty
        Close-SetupModel $t.Model
        $t.Model.Lock | Should -BeNullOrEmpty
        Close-SetupModel $demo
    }
}

Describe 'Static rules of the sources' {
    It 'interprets nothing that comes from data and loads nothing that draws, in the model and the writer' -ForEach @(
        @{ File = 'src\Setup.Model.ps1' }, @{ File = 'src\Setup.Config.ps1' }
    ) {
        $path = Join-Path $script:Package $File
        $text = [IO.File]::ReadAllText($path)
        $text | Should -Not -Match '(?i)Invoke-Expression|\biex\b|\[scriptblock\]::Create|ScriptBlock\]::Create|ExecutionContext\.InvokeCommand|Add-Type|PresentationFramework|PresentationCore|System\.Windows|\[Windows\.|XamlReader|ObjectDataProvider|Invoke-WebRequest|Invoke-RestMethod|System\.Net\.Sockets|System\.Net\.Http|Resolve-DnsName|New-PSSession|Enter-PSSession|Invoke-Command|WebClient|TcpClient|Start-BitsTransfer|Import-Clixml|ConvertFrom-Json|Update-TypeData'
        $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
        $dot = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.InvocationOperator -eq 'Dot' }, $true))
        $dot.Count | Should -Be 0
    }

    It 'has no comment that tells a fix, a version or a lab finding, and no non-ASCII character or tab' -ForEach @(
        @{ File = 'src\Setup.Model.ps1' }
    ) {
        $text = [IO.File]::ReadAllText((Join-Path $script:Package $File))
        [regex]::Matches($text, '[^\x00-\x7F]').Count | Should -Be 0
        $text | Should -Not -Match "`t"
        $text | Should -Not -Match '(?im)^\s*#.*\b(fixes|fixed (in|by)|bugfix|bug|workaround|regression|found in the lab|lab finding|since 3\.|in 3\.[0-9]|version 3\.)\b'
    }

    It 'keeps the dot-sourced files line-ended and encoded as the signature needs: CRLF, no byte order mark' {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $script:Package 'src\Setup.Model.ps1'))
        $bytes[0] | Should -Not -Be 0xEF
        [Text.Encoding]::ASCII.GetString($bytes) | Should -Not -Match '(?<!\r)\n'
    }
}
