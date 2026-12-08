#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The write path of the setup console: the backup first, the work file read back, the file compared again just before File.Replace, the module's own read of the
    result with the previous file put back when it refuses it, one event and one line of the log, ten backups, one console at a time, the leftovers swept, and
    the package that the verifier accepts after a save and after a save that was stopped at each step.
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Package = Join-Path $script:RepoRoot 'package'
    Import-Module (Join-Path $script:Package 'ExchangeLogReport.psd1') -Force 3>$null
    . (Join-Path $script:Package 'src\Setup.Config.ps1')
    . (Join-Path $PSScriptRoot 'support\SetupFixtures.ps1')
    . (Join-Path $PSScriptRoot 'support\PackageFixture.ps1')
    # The check of the folders is the one of this computer: a test that saves stands in for it (allowed), and a test of the check gives it the answer it wants.
    $global:ExlSaveVerdict = $null
    Mock Test-SetupSaveAllowed { if ($global:ExlSaveVerdict) { & $global:ExlSaveVerdict } else { [pscustomobject]@{ Allowed = $true; Reasons = @(); Findings = @() } } }
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Base = Join-Path $TestDrive 'folders'
    [void][IO.Directory]::CreateDirectory($script:Base)
    $script:Small = (@'
# A configuration with its own look.
@{
    Servers = @(
        @{ Name = 'EXCH01' }
    )

    Sources = @{
        HttpProxy = $true    # main source
        PopImap   = $false   # optional
    }
    Noise = @{}
    Collection = @{ BackfillDays = 14 }
    Storage = @{
        RetentionDays       = 60   # days
        DetailRetentionDays = 14
    }
    Report = @{}
    Logging = @{}
}
'@) -replace "`r?`n", "`r`n"
    function New-Folder([string]$Text) {
        if ($PSBoundParameters.ContainsKey('Text')) { New-SetupFolder -Base $script:Base -Package $script:Package -Text $Text } else { New-SetupFolder -Base $script:Base -Package $script:Package }
    }
    function Get-Names([string]$Folder, [string]$Filter = '*') { @(Get-ChildItem -LiteralPath $Folder -Force -File -Filter $Filter -ErrorAction SilentlyContinue | ForEach-Object Name | Sort-Object) }
    function Get-BackupName([string]$Config) { @(Get-Names (Join-Path $Config 'backup')) }
    function Get-WorkName([string]$Config) { @(Get-Names $Config '.ExchangeLogReport.config.psd1.*.tmp' | Where-Object { $_ -cmatch '^\.ExchangeLogReport\.config\.psd1\.[0-9a-f]{32}\.tmp$' }) }
    function Get-Sha([string]$Path) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))) }
    function Get-Rules([string]$Path) {
        $security = Get-Acl -LiteralPath $Path
        @($security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { '{0}|{1}|{2}' -f $_.IdentityReference.Value, [int]$_.FileSystemRights, $_.AccessControlType } | Sort-Object -Unique)
    }
    # What each account can do with a file in the end: the allowed rights of every rule that reaches it, per security identifier, generic rights spelled as the
    # specific ones that the system gives a file (a folder keeps them as they were granted, inherit-only), deny rules kept apart. -Inheritable: for a folder, the
    # rules that its files inherit.
    function Get-Effective([string]$Path, [switch]$Inheritable) {
        $generic = @{ 0x10000000 = 0x1F01FF; 0x40000000 = 0x120116; 0x80000000 = 0x120089; 0x20000000 = 0x1200A0 }
        $masks = @{}
        foreach ($rule in (Get-Acl -LiteralPath $Path).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($Inheritable -and -not ($rule.InheritanceFlags -band [Security.AccessControl.InheritanceFlags]::ObjectInherit)) { continue }
            if ($Inheritable -and $rule.IdentityReference.Value -eq 'S-1-3-0') { continue }
            $bits = [long][BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$rule.FileSystemRights), 0)
            $mask = $bits -band 0x1FFFFF
            foreach ($key in $generic.Keys) { if ($bits -band $key) { $mask = $mask -bor $generic[$key] } }
            $name = '{0}|{1}' -f $rule.IdentityReference.Value, $rule.AccessControlType
            $masks[$name] = [long]$masks[$name] -bor $mask
        }
        @($masks.Keys | Sort-Object | ForEach-Object { '{0}|{1}' -f $_, $masks[$_] })
    }
    function Start-EventCapture {
        $global:ExlTestEvents = [Collections.Generic.List[object]]::new()
        Set-ExlEventLog -Enabled $true
    }
    function Stop-EventCapture { Set-ExlEventLog -Enabled $false; Remove-Variable ExlTestEvents -Scope Global -ErrorAction SilentlyContinue }

    # A package of a signed release as the start of a tool checks it (the signature check is stood in for): the one that the verifier looks at after a save.
    $script:Stub = Join-Path $TestDrive 'stub'
    [void](New-StubbedPackage -RepoRoot $script:RepoRoot -Destination $script:Stub)
    $script:StubConfig = Join-Path $script:Stub 'config\ExchangeLogReport.config.psd1'
    $script:StubOriginal = [IO.File]::ReadAllBytes($script:StubConfig)
    function Reset-Stub {
        $config = Join-Path $script:Stub 'config'
        Remove-Item -LiteralPath (Join-Path $config 'backup') -Recurse -Force -ErrorAction SilentlyContinue
        Get-ChildItem -LiteralPath $config -Force -File -Filter '.ExchangeLogReport.config.psd1.*.tmp' | Remove-Item -Force
        [IO.File]::WriteAllBytes($script:StubConfig, $script:StubOriginal)
    }
    function Get-StubStatus { (& (Join-Path $script:Stub 'src\Test-PackageIntegrity.ps1') -Root $script:Stub 3> $null).Status }
}

AfterAll {
    $previous = Get-Variable -Name Previous -Scope Script -ValueOnly -ErrorAction Ignore
    if ($previous) { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    $script:SetupStepHook = $null
}

Describe 'Saving the configuration' {
    BeforeEach { $script:SetupStepHook = $null }
    AfterEach { $script:SetupStepHook = $null; Stop-EventCapture }

    It 'writes the new file after a backup of the old one, and leaves nothing else in the folder' {
        $folder = New-Folder -Text $script:Small
        $original = [IO.File]::ReadAllBytes($folder.Path)
        $snapshot = Open-SetupConfig -Path $folder.Path
        $result = Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90; 'Sources.PopImap' = $true; 'Mail.FromName' = 'Reports' } -Root $folder.Root
        $result.Saved | Should -BeTrue
        $result.Applied.Count | Should -Be 3
        $expected = $script:Small.Replace('RetentionDays       = 60', 'RetentionDays       = 90').Replace('PopImap   = $false', 'PopImap   = $true')
        $expected = $expected.Substring(0, $expected.LastIndexOf('}')) + "    Mail = @{`r`n        FromName = 'Reports'`r`n    }`r`n}"
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $expected
        $result.BackupPath | Should -Match '\\config\\backup\\ExchangeLogReport\.config\.\d{8}T\d{6}Z\.psd1$'
        [IO.File]::ReadAllBytes($result.BackupPath) | Should -Be $original
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        @(Get-Names $folder.Config) | Should -Be @('ExchangeLogReport.config.psd1')
        $result.Snapshot.Sha256 | Should -BeExactly (Get-Sha $folder.Path)
        (Import-ExlConfiguration -Path $folder.Path -Root $folder.Root).Storage.RetentionDays | Should -Be 90
        # What was opened is not touched: a second save from the new snapshot works.
        (Save-SetupConfig -Snapshot $result.Snapshot -Changes @{ 'Storage.RetentionDays' = 91 } -Root $folder.Root).Saved | Should -BeTrue
    }

    It 'writes nothing, not even a backup, when nothing changes or when what changes is only a default' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $result = Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 60; 'Storage.QueueRetentionDays' = 400 } -Root $folder.Root
        $result.Saved | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $folder.Config 'backup') | Should -BeFalse
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $script:Small
        (Save-SetupConfig -Snapshot $snapshot -Changes @{} -Root $folder.Root).Saved | Should -BeFalse
    }

    It 'writes nothing when the module refuses the settings or a value is refused' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 5; 'Storage.DetailRetentionDays' = 30 } -Root $folder.Root } | Should -Be 'CandidateInvalid'
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Mail.FromName' = "a`nb" } -Root $folder.Root } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Security.IntegrityLedger' = $false } -Root $folder.Root } | Should -Be 'KeyNotAllowed'
        Test-Path -LiteralPath (Join-Path $folder.Config 'backup') | Should -BeFalse
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $script:Small
    }

    It 'writes one event and one line of the execution log, with the account, the number of settings and the backup, and no value' {
        Mock -ModuleName ExchangeLogReport Write-ExlEventEntry { $global:ExlTestEvents.Add([pscustomobject]@{ Id = $Id; Level = $Level; Message = $Message }) }
        $global:ExlTestEvents = [Collections.Generic.List[object]]::new()
        $log = Start-ExlLog -Directory (Join-Path $TestDrive ('log-' + [guid]::NewGuid().ToString('N').Substring(0, 6))) -EventLog
        try {
            $folder = New-Folder -Text $script:Small
            $snapshot = Open-SetupConfig -Path $folder.Path
            $result = Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Mail.FromName' = 'MARKERVALUE-7731'; 'Storage.RetentionDays' = 91; Servers = @(@{ Name = 'MARKERHOST-4412' }) } -Root $folder.Root
        }
        finally { Stop-ExlLog }
        $events = @($global:ExlTestEvents)
        $events.Count | Should -Be 1
        $events[0].Id | Should -Be 3005
        $events[0].Level | Should -Be 'Information'
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $events[0].Message | Should -BeLike "*by ${sid}: 3 setting(s) changed. Backup: $($result.BackupPath)"
        $events[0].Message | Should -Not -Match 'MARKER'
        $lines = @(Get-Content -LiteralPath $log | Where-Object { $_ -match 'Configuration saved from the setup console' })
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '\[INFO \] Configuration saved from the setup console by S-1-'
        $lines[0] | Should -Not -Match 'MARKER'
        # The event is the one that the configuration asks for: nothing is written while Logging.EventLog is off.
        $global:ExlTestEvents = [Collections.Generic.List[object]]::new()
        $log = Start-ExlLog -Directory (Join-Path $TestDrive ('log-' + [guid]::NewGuid().ToString('N').Substring(0, 6)))
        try { [void](Save-SetupConfig -Snapshot $result.Snapshot -Changes @{ 'Storage.RetentionDays' = 92 } -Root $folder.Root) }
        finally { Stop-ExlLog }
        @($global:ExlTestEvents).Count | Should -Be 0
    }

    It 'keeps the ten newest backups, and gives a name to a backup made in the same second as another' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        foreach ($days in 61..73) {
            $result = Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = $days } -Root $folder.Root
            $snapshot = $result.Snapshot
        }
        $names = @(Get-BackupName $folder.Config)
        $names.Count | Should -Be 10
        foreach ($name in $names) { $name | Should -Match '^ExchangeLogReport\.config\.\d{8}T\d{6}Z(-\d{2})?\.psd1$' }
        # The backups are the files before each of the last ten saves: 63 to 72 days.
        $kept = @($names | ForEach-Object { (Open-SetupConfig -Path (Join-Path $folder.Config "backup\$_")).Data.Storage.RetentionDays } | Sort-Object)
        $kept | Should -Be @(63..72)
    }

    It 'keeps the newest backup when thirteen backups are made in the same second' {
        $directory = Join-Path $TestDrive ('same-second-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($directory)
        $now = [DateTime]::UtcNow
        if ($now.Millisecond -gt 300) { Start-Sleep -Milliseconds (1020 - $now.Millisecond) }
        $stamps = [Collections.Generic.HashSet[string]]::new()
        $last = $null
        foreach ($number in 1..13) {
            $last = New-SetupBackup -Directory $directory -Bytes ([byte[]]@($number))
            [void]$stamps.Add(([regex]::Match([IO.Path]::GetFileName($last), '\.(\d{8}T\d{6}Z)').Groups[1].Value))
            [void](Remove-SetupOldBackup -Directory $directory)
        }
        if ($stamps.Count -ne 1) { Set-ItResult -Skipped -Because 'this computer was too slow to make thirteen backups within one second'; return }
        [IO.File]::Exists($last) | Should -BeTrue
        $names = @(Get-BackupName $directory)
        $names.Count | Should -Be 10
        $kept = @($names | ForEach-Object { [IO.File]::ReadAllBytes((Join-Path $directory "backup\$_"))[0] } | Sort-Object)
        $kept | Should -Be @(4..13)
        [IO.File]::ReadAllBytes($last)[0] | Should -Be 13
    }

    It 'refuses a file that was edited since it was opened, and writes nothing' -ForEach @(
        @{ Name = 'a comment added'; Edit = { param($Path) [IO.File]::AppendAllText($Path, "`r`n# edited by hand") } }
        @{ Name = 'a value changed with the length and the time kept'; Edit = {
                param($Path)
                $time = [IO.File]::GetLastWriteTimeUtc($Path)
                [IO.File]::WriteAllText($Path, [IO.File]::ReadAllText($Path).Replace('RetentionDays       = 60', 'RetentionDays       = 61'))
                [IO.File]::SetLastWriteTimeUtc($Path, $time)
            } }
        @{ Name = 'only the last write time'; Edit = { param($Path) [IO.File]::SetLastWriteTimeUtc($Path, [IO.File]::GetLastWriteTimeUtc($Path).AddSeconds(7)) } }
    ) {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        & $Edit $folder.Path
        $edited = [IO.File]::ReadAllBytes($folder.Path)
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } | Should -Be 'FileChanged'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $edited
        Test-Path -LiteralPath (Join-Path $folder.Config 'backup') | Should -BeFalse
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
    }

    It 'refuses a file that is edited after the backup or after the work file was written, and takes back what it made' -ForEach @(
        @{ Step = 'BackupWritten' }, @{ Step = 'WorkFileWritten' }, @{ Step = 'WorkFileChecked' }
    ) {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $path = $folder.Path; $step = $Step
        $script:SetupStepHook = { param($Name) if ($Name -eq $step) { [IO.File]::AppendAllText($path, "`r`n# edited at $step") } }.GetNewClosure()
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } | Should -Be 'FileChanged'
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly ($script:Small + "`r`n# edited at $Step")
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        Get-BackupName $folder.Config | Should -BeNullOrEmpty
    }

    It 'refuses a work file that is not what was meant, changes nothing and takes the work file back' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $config = $folder.Config
        $script:SetupStepHook = { param($Name) if ($Name -eq 'WorkFileWritten') { foreach ($file in Get-ChildItem -LiteralPath $config -Force -File -Filter '.ExchangeLogReport.config.psd1.*.tmp') { [IO.File]::AppendAllText($file.FullName, "`r`n# something else") } } }.GetNewClosure()
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } | Should -Be 'ReadBackMismatch'
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $script:Small
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        Get-BackupName $folder.Config | Should -BeNullOrEmpty
    }

    It 'puts the previous file back when the module refuses the file that was written' {
        Mock Import-ExlConfiguration { throw 'The module refuses this file.' }
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $failure = $null
        try { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } catch { $failure = $_.Exception }
        $failure.Data['Code'] | Should -Be 'PostCheckFailed'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $snapshot.Bytes
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        Should -Invoke Import-ExlConfiguration -Times 1 -Exactly
    }

    It 'refuses a backup folder that is a reparse point or a file, and writes nothing' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $target = Join-Path $script:Base ('backup-target-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($target)
        [void](New-Item -ItemType Junction -Path (Join-Path $folder.Config 'backup') -Target $target)
        try {
            Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } | Should -Be 'ReparsePoint'
            @(Get-ChildItem -LiteralPath $target -Force).Count | Should -Be 0
        }
        finally { [IO.Directory]::Delete((Join-Path $folder.Config 'backup')) }
        [IO.File]::WriteAllText((Join-Path $folder.Config 'backup'), 'not a folder')
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } | Should -Be 'BackupFailed'
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $script:Small
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
    }

    It 'refuses a work file that is turned into a reparse point before it is read back' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $config = $folder.Config
        $other = Join-Path $script:Base 'work-target.psd1'
        [IO.File]::WriteAllText($other, '@{ Servers = @(@{ Name = ''EXCH99'' }) }')
        $script:SetupStepHook = {
            param($Name)
            if ($Name -eq 'WorkFileWritten') {
                foreach ($file in Get-ChildItem -LiteralPath $config -Force -File -Filter '.ExchangeLogReport.config.psd1.*.tmp') {
                    [IO.File]::Delete($file.FullName)
                    [void](New-Item -ItemType SymbolicLink -Path $file.FullName -Target $other -ErrorAction Stop)
                }
            }
        }.GetNewClosure()
        try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $config 'probe.lnk') -Target $other -ErrorAction Stop); Remove-Item -LiteralPath (Join-Path $config 'probe.lnk') } catch { Set-ItResult -Skipped -Because 'a symbolic link cannot be created by this account'; return }
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root } | Should -Be 'ReparsePoint'
        [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $script:Small
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        [IO.File]::Exists($other) | Should -BeTrue
    }

    It 'refuses a new file of more than 1 MB' {
        $text = $script:Small + "# " + ('x' * (1MB - $script:Small.Length - 4 - 10))
        $folder = New-Folder -Text $text
        $snapshot = Open-SetupConfig -Path $folder.Path
        $snapshot.Length | Should -BeLessThan 1MB
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Health.Tasks.Names' = @(1..60 | ForEach-Object { 'task{0:D2}' -f $_ + ('x' * 100) }) } -Root $folder.Root } | Should -Be 'TooLarge'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $snapshot.Bytes
        Test-Path -LiteralPath (Join-Path $folder.Config 'backup') | Should -BeFalse
    }

    It 'gives the backup folder, the backups and the new file the permissions of config' {
        $folder = New-Folder -Text $script:Small
        $info = [IO.DirectoryInfo]::new($folder.Config)
        $security = [IO.FileSystemAclExtensions]::GetAccessControl($info)
        $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'), 'ReadAndExecute', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl($info, $security)
        $before = Get-Rules $folder.Path
        $grant = 'S-1-5-32-545|{0}|Allow' -f [int][Security.AccessControl.FileSystemRights]'ReadAndExecute, Synchronize'
        $before | Should -Contain $grant
        $snapshot = Open-SetupConfig -Path $folder.Path
        $result = Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root
        (Get-Rules (Join-Path $folder.Config 'backup')) | Should -Contain $grant
        (Get-Rules $result.BackupPath) | Should -Contain $grant
        (Get-Effective $result.BackupPath) | Should -Be (Get-Effective (Join-Path $folder.Config 'backup') -Inheritable)
        (Get-Effective $result.BackupPath) | Should -Be (Get-Effective $folder.Config -Inheritable)
        (Get-Rules $folder.Path) | Should -Be $before
        (Get-Effective $folder.Path) | Should -Be (Get-Effective $folder.Config -Inheritable)
        (Get-Acl -LiteralPath $result.BackupPath).AreAccessRulesProtected | Should -BeFalse
        (Get-Acl -LiteralPath (Join-Path $folder.Config 'backup')).AreAccessRulesProtected | Should -BeFalse
    }

    It 'gives a backup and the new file no more than config grants, under a parent that carries inherit-only entries of generic rights' {
        $parent = Join-Path $script:Base ('generic-parent-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($parent)
        $info = [IO.DirectoryInfo]::new($parent)
        $security = [IO.FileSystemAclExtensions]::GetAccessControl($info)
        # Authenticated Users, generic rights (modify) for what the folder holds, as the root of a volume often grants them; the account of the test keeps full control.
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $security.SetSecurityDescriptorSddlForm("D:(A;OICIIO;0xE0010000;;;AU)(A;OICI;FA;;;$user)(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)", [Security.AccessControl.AccessControlSections]::Access)
        [IO.FileSystemAclExtensions]::SetAccessControl($info, $security)
        $folder = New-SetupFolder -Base $parent -Package $script:Package -Text $script:Small
        (Get-Rules $folder.Config) | Should -Contain 'S-1-5-11|-536805376|Allow'
        (Get-Rules $folder.Path) | Should -Not -Contain 'S-1-5-11|-536805376|Allow'
        $result = Save-SetupConfig -Snapshot (Open-SetupConfig -Path $folder.Path) -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root
        $backup = Join-Path $folder.Config 'backup'
        (Get-Rules $backup) | Should -Contain 'S-1-5-11|-536805376|Allow'
        (Get-Rules $result.BackupPath) | Should -Not -Contain 'S-1-5-11|-536805376|Allow'
        # What an account can do with a file is what config hands down to files, in the end, rule by rule and no more.
        $granted = Get-Effective $folder.Config -Inheritable
        $granted | Where-Object { $_ -like 'S-1-5-11|Allow|*' } | Should -Not -BeNullOrEmpty
        (Get-Effective $result.BackupPath) | Should -Be $granted
        (Get-Effective (Join-Path $folder.Config 'backup') -Inheritable) | Should -Be $granted
        (Get-Effective $folder.Path) | Should -Be $granted
    }

    It 'keeps the access that was given to the configuration file itself' {
        $folder = New-Folder -Text $script:Small
        $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($folder.Path))
        $security.SetAccessRuleProtection($true, $false)
        foreach ($rule in @($security.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]))) { [void]$security.RemoveAccessRuleSpecific($rule) }
        foreach ($sid in [Security.Principal.WindowsIdentity]::GetCurrent().User.Value, 'S-1-5-32-544', 'S-1-5-18') {
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid), 'FullControl', 'None', 'None', 'Allow'))
        }
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($folder.Path), $security)
        $before = Get-Rules $folder.Path
        $before.Count | Should -Be 3
        $result = Save-SetupConfig -Snapshot (Open-SetupConfig -Path $folder.Path) -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root
        (Get-Rules $folder.Path) | Should -Be $before
        (Get-Acl -LiteralPath $folder.Path).AreAccessRulesProtected | Should -BeTrue
    }

    It 'sweeps the work files of a stopped save and the backups beyond ten, and only those' {
        $folder = New-Folder -Text $script:Small
        $backup = Join-Path $folder.Config 'backup'
        [void][IO.Directory]::CreateDirectory($backup)
        foreach ($day in 1..12) { [IO.File]::WriteAllText((Join-Path $backup ('ExchangeLogReport.config.202612{0:D2}T101500Z.psd1' -f $day)), '@{}') }
        [IO.File]::WriteAllText((Join-Path $backup 'ExchangeLogReport.config.20261201T101500Z-01.psd1'), '@{}')
        [IO.File]::WriteAllText((Join-Path $backup 'notes.txt'), 'mine')
        $work = foreach ($number in 1..3) { Join-Path $folder.Config ('.ExchangeLogReport.config.psd1.{0}.tmp' -f $number.ToString('x32')) }
        foreach ($file in $work) { [IO.File]::WriteAllText($file, 'x') }
        $keep = @('ExchangeLogReport.config.psd1.bak', '.ExchangeLogReport.config.psd1.XYZ.tmp', '.ExchangeLogReport.mail.credential.0123456789abcdef0123456789abcdef.tmp', 'other.tmp')
        foreach ($name in $keep) { [IO.File]::WriteAllText((Join-Path $folder.Config $name), 'mine') }
        (Clear-SetupLeftover -Directory $folder.Config) | Should -Be 6
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        $names = @(Get-BackupName $folder.Config)
        $names.Count | Should -Be 11
        $names | Should -Contain 'notes.txt'
        @($names | Where-Object { $_ -ne 'notes.txt' }).Count | Should -Be 10
        $names | Should -Not -Contain 'ExchangeLogReport.config.20261201T101500Z.psd1'
        $names | Should -Not -Contain 'ExchangeLogReport.config.20261201T101500Z-01.psd1'
        foreach ($name in $keep) { Test-Path -LiteralPath (Join-Path $folder.Config $name) | Should -BeTrue }
    }

    It 'waits for a reader that holds the file for a moment, and stops cleanly with the previous file in place when it holds it longer' {
        $hold = {
            param([string]$Path, [int]$Milliseconds, $Ready)
            $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try { $Ready.Set(); Start-Sleep -Milliseconds $Milliseconds } finally { $stream.Dispose() }
        }
        foreach ($case in @{ Milliseconds = 300; Saved = $true }, @{ Milliseconds = 3500; Saved = $false }) {
            $folder = New-Folder -Text $script:Small
            $original = [IO.File]::ReadAllBytes($folder.Path)
            $snapshot = Open-SetupConfig -Path $folder.Path
            $ready = [Threading.ManualResetEventSlim]::new($false)
            $reader = [powershell]::Create()
            [void]$reader.AddScript($hold.ToString()).AddArgument($folder.Path).AddArgument([int]$case.Milliseconds).AddArgument($ready)
            $pending = $reader.BeginInvoke()
            try {
                $ready.Wait(10000) | Should -BeTrue
                $clock = [Diagnostics.Stopwatch]::StartNew()
                if ($case.Saved) {
                    $result = Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root
                    $result.Saved | Should -BeTrue
                    $clock.Elapsed.TotalMilliseconds | Should -BeGreaterOrEqual 250
                    (Import-ExlConfiguration -Path $folder.Path -Root $folder.Root).Storage.RetentionDays | Should -Be 90
                    @(Get-BackupName $folder.Config).Count | Should -Be 1
                }
                else {
                    $failure = $null
                    try { [void](Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root) } catch { $failure = $_.Exception }
                    $failure.Data['Code'] | Should -Be 'WriteFailed'
                    $failure.Message | Should -Match 'Windows error 32'
                    $clock.Elapsed.TotalMilliseconds | Should -BeGreaterOrEqual 1400
                    $clock.Elapsed.TotalMilliseconds | Should -BeLessThan 3400
                    @(Get-BackupName $folder.Config).Count | Should -Be 0
                }
            }
            finally { [void]$reader.EndInvoke($pending); $reader.Dispose(); $ready.Dispose() }
            if (-not $case.Saved) { [IO.File]::ReadAllBytes($folder.Path) | Should -Be $original }
            Get-WorkName $folder.Config | Should -BeNullOrEmpty
            @(Get-Names $folder.Config) | Should -Be @('ExchangeLogReport.config.psd1')
        }
    }
}

Describe 'One console at a time' {
    It 'refuses a second console on the same package folder, and takes the lock again in the console that holds it' {
        $folder = New-Folder -Text $script:Small
        $lock = Enter-SetupLock -Root $folder.Root
        try {
            $run = Invoke-SetupSave -Package $script:Package -Root $folder.Root -Path $folder.Path -ChangesCode "@{ 'Storage.RetentionDays' = 90 }"
            $run.Text | Should -Match 'ERROR=ConsoleBusy'
            [IO.File]::ReadAllText($folder.Path) | Should -BeExactly $script:Small
            (Save-SetupConfig -Snapshot (Open-SetupConfig -Path $folder.Path) -Changes @{ 'Storage.RetentionDays' = 91 } -Root $folder.Root).Saved | Should -BeTrue
        }
        finally { Exit-SetupLock $lock }
        $other = New-Folder -Text $script:Small
        $held = Enter-SetupLock -Root $other.Root
        try { (Invoke-SetupSave -Package $script:Package -Root $folder.Root -Path $folder.Path -ChangesCode "@{ 'Storage.RetentionDays' = 92 }").Text | Should -Match 'SAVED=True' }
        finally { Exit-SetupLock $held }
        (Invoke-SetupSave -Package $script:Package -Root $folder.Root -Path $folder.Path -ChangesCode "@{ 'Storage.RetentionDays' = 93 }").Text | Should -Match 'SAVED=True'
    }
}

Describe 'The package after a save' {
    BeforeEach { Reset-Stub }
    AfterAll { Reset-Stub }

    It 'is accepted by the verifier after a save, and after the backup folder holds twenty files' {
        Get-StubStatus | Should -Be 'Valid (files only)'
        $run = Invoke-SetupSave -Package $script:Stub -Root $script:Stub -Path $script:StubConfig -ChangesCode "@{ 'Storage.RetentionDays' = 90; 'Mail.FromName' = 'Reports' }"
        $run.Text | Should -Match 'SAVED=True'
        (Import-ExlConfiguration -Path $script:StubConfig -Root $script:Stub).Storage.RetentionDays | Should -Be 90
        @(Get-BackupName (Join-Path $script:Stub 'config')).Count | Should -Be 1
        Get-StubStatus | Should -Be 'Valid (files only)'
    }

    It 'is accepted by the verifier after a save that was stopped at <Step>, the configuration is the old file or the new one and valid, and the next save sweeps what was left' -ForEach @(
        @{ Step = 'BackupWritten'; New = $false; Backup = 1; Work = 0 }
        @{ Step = 'WorkFileWritten'; New = $false; Backup = 1; Work = 1 }
        @{ Step = 'WorkFileChecked'; New = $false; Backup = 1; Work = 1 }
        @{ Step = 'BeforeReplace'; New = $false; Backup = 1; Work = 1 }
        @{ Step = 'Replaced'; New = $true; Backup = 1; Work = 0 }
        @{ Step = 'PostChecked'; New = $true; Backup = 1; Work = 0 }
    ) {
        $run = Invoke-SetupSave -Package $script:Stub -Root $script:Stub -Path $script:StubConfig -ChangesCode "@{ 'Storage.RetentionDays' = 91 }" -KillAt $Step
        $run.Text | Should -Not -Match 'SAVED=|ERROR='
        $config = Join-Path $script:Stub 'config'
        @(Get-BackupName $config).Count | Should -Be $Backup
        @(Get-WorkName $config).Count | Should -Be $Work
        $settings = Import-ExlConfiguration -Path $script:StubConfig -Root $script:Stub
        $settings.Storage.RetentionDays | Should -Be $(if ($New) { 91 } else { 60 })
        if (-not $New) { [IO.File]::ReadAllBytes($script:StubConfig) | Should -Be $script:StubOriginal }
        Get-StubStatus | Should -Be 'Valid (files only)'
        # The next start sweeps the work file; the next save works and keeps the backups.
        [void](Clear-SetupLeftover -Directory $config)
        @(Get-WorkName $config).Count | Should -Be 0
        $again = Invoke-SetupSave -Package $script:Stub -Root $script:Stub -Path $script:StubConfig -ChangesCode "@{ 'Storage.RetentionDays' = 92 }"
        $again.Text | Should -Match 'SAVED=True'
        Get-StubStatus | Should -Be 'Valid (files only)'
    }
}

Describe 'The write path refuses by itself what the check of the folders refuses' {
    BeforeEach { $script:SetupStepHook = $null; $global:ExlSaveVerdict = $null; $global:ExlSaveChecks = 0 }
    AfterEach { $script:SetupStepHook = $null; $global:ExlSaveVerdict = $null }
    AfterAll { Remove-Variable ExlSaveVerdict, ExlSaveChecks -Scope Global -ErrorAction SilentlyContinue }

    It 'refuses first of all, with no backup, no work file and no change, and says why: <Case>' -ForEach @(
        @{ Case = 'not an administrator window'; Reasons = @('NotElevated'); Findings = @(); Message = '*this window is not run as administrator*'; Detail = @('NotElevated') }
        @{ Case = 'an account that is not an administrator can write'; Reasons = @('WritableFolder'); Findings = @([pscustomobject]@{ Sid = 'S-1-5-32-545'; Path = 'C:\Tool\config'; Rights = 'Modify' }); Message = '*an account that is not an administrator can change the package folder, config or config\backup*'; Detail = @('WritableFolder', 'S-1-5-32-545 C:\Tool\config') }
        @{ Case = 'both'; Reasons = @('NotElevated', 'WritableFolder'); Findings = @([pscustomobject]@{ Sid = 'S-1-1-0'; Path = 'C:\Tool'; Rights = 'Write' }); Message = '*not run as administrator, and an account that is not an administrator can change*'; Detail = @('NotElevated', 'WritableFolder', 'S-1-1-0 C:\Tool') }
    ) {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        $snapshot = Open-SetupConfig -Path $folder.Path
        $global:ExlSaveVerdict = { [pscustomobject]@{ Allowed = $false; Reasons = $Reasons; Findings = $Findings } }.GetNewClosure()
        $failure = $null
        try { [void](Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root) } catch { $failure = $_.Exception }
        $failure | Should -Not -BeNullOrEmpty
        $failure.Data['Code'] | Should -Be 'SaveNotAllowed'
        $failure.Message | Should -BeLike $Message
        @($failure.Data['Detail']) | Should -Be $Detail
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
        Test-Path -LiteralPath (Join-Path $folder.Config 'backup') | Should -BeFalse
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        Should -Invoke Test-SetupSaveAllowed -Times 1 -Exactly -Scope It
        { $lock = Enter-SetupLock -Root $folder.Root; Exit-SetupLock $lock } | Should -Not -Throw -Because 'the lock of the package folder is given back'
    }

    It 'refuses a save that changes nothing too: the answer does not depend on what is saved' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $global:ExlSaveVerdict = { [pscustomobject]@{ Allowed = $false; Reasons = @('NotElevated'); Findings = @() } }
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{} -Root $folder.Root } | Should -Be 'SaveNotAllowed'
        Get-SetupErrorCode { Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 60 } -Root $folder.Root } | Should -Be 'SaveNotAllowed'
    }

    It 'asks again just before the replace, and puts nothing in place when a folder became writable meanwhile' {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        $snapshot = Open-SetupConfig -Path $folder.Path
        $global:ExlSaveChecks = 0
        $global:ExlSaveVerdict = {
            $global:ExlSaveChecks++
            if ($global:ExlSaveChecks -lt 2) { [pscustomobject]@{ Allowed = $true; Reasons = @(); Findings = @() } }
            else { [pscustomobject]@{ Allowed = $false; Reasons = @('WritableFolder'); Findings = @([pscustomobject]@{ Sid = 'S-1-5-11'; Path = 'config'; Rights = 'Modify' }) } }
        }
        $seen = [Collections.Generic.List[string]]::new()
        $script:SetupStepHook = { param($Name) $seen.Add("$Name|$global:ExlSaveChecks") }.GetNewClosure()
        $failure = $null
        try { [void](Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root) } catch { $failure = $_.Exception }
        $failure.Data['Code'] | Should -Be 'SaveNotAllowed'
        @($failure.Data['Detail']) | Should -Be @('WritableFolder', 'S-1-5-11 config')
        $global:ExlSaveChecks | Should -Be 2
        $seen | Should -Contain 'BeforeReplace|1' -Because 'the second check comes after the last step before the replace, and the first before everything'
        $seen | Should -Not -Contain 'Replaced|2'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
        Get-WorkName $folder.Config | Should -BeNullOrEmpty
        Get-BackupName $folder.Config | Should -BeNullOrEmpty -Because 'the backup of a save that did not happen is removed'
    }

    It 'sees a change that the step before the replace makes to the answer, and asks twice for a save that succeeds, once for one that changes nothing' {
        $folder = New-Folder -Text $script:Small
        $snapshot = Open-SetupConfig -Path $folder.Path
        $global:ExlSaveChecks = 0
        $global:ExlSaveVerdict = { $global:ExlSaveChecks++; [pscustomobject]@{ Allowed = $true; Reasons = @(); Findings = @() } }
        (Save-SetupConfig -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90 } -Root $folder.Root).Saved | Should -BeTrue
        $global:ExlSaveChecks | Should -Be 2
        $global:ExlSaveChecks = 0
        (Save-SetupConfig -Snapshot (Open-SetupConfig -Path $folder.Path) -Changes @{} -Root $folder.Root).Saved | Should -BeFalse
        $global:ExlSaveChecks | Should -Be 1
    }
}
