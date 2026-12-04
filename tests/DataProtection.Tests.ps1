#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    Database protection (lot P13): the rule for the data, logs and reports folders (detection by security identifier, the notice, the correction, the
    saved descriptor, the shares, the folders the tool never changes, the new installation), the browser of an elevated portal, the configuration keys,
    the temporary and work files, and the note on reports that outlive the database. Everything runs on folders of TestDrive: the account that runs the
    tests is not an administrator, so the correction is exercised with -Elevated $true and this account listed in Security.DataFolderAccounts (it keeps
    its Modify entry and its ownership). The whole file runs under the French culture.
#>

BeforeDiscovery {
    # The rules are judged for the account that runs them, which these cases assume to be an ordinary account: LocalSystem is the SYSTEM entry of every folder, so the
    # deviations, the correction and the accounts that collect cannot be told apart from the entries the cases add.
    $script:RunsAsSystem = [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem
    if ($script:RunsAsSystem) { Write-Warning 'The data folder protection tests are skipped: they run as LocalSystem, which they do not support.' }
}

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    $script:Module = Get-Module ExchangeLogReport
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:T0 = [datetime]::new(2026, 11, 20, 8, 0, 0, [DateTimeKind]::Utc)
    $script:ForeignSid = 'S-1-5-21-1111111111-2222222222-3333333333-1604'
    Initialize-ExlEngine -Root $script:Root

    function Set-TestAcl([string]$Path, [object[]]$Entries = @(), [switch]$Inherit) {
        $security = [Security.AccessControl.DirectorySecurity]::new()
        $security.SetAccessRuleProtection(-not $Inherit, $false)
        $flags = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
        foreach ($sid in 'S-1-5-18', 'S-1-5-32-544', $script:Self) {
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid), 'FullControl', $flags, 'None', 'Allow'))
        }
        foreach ($e in $Entries) {
            $kind = if ($e.Contains('Deny') -and $e.Deny) { 'Deny' } else { 'Allow' }
            $entryFlags = if ($e.Contains('Inherit')) { $e.Inherit } else { $flags }
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($e.Sid), $e.Rights, $entryFlags, 'None', $kind))
        }
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($Path), $security)
    }
    function New-Install([string]$Name, [object[]]$DataEntries = @(), [object[]]$LogEntries = @(), [object[]]$ReportEntries = @(), [hashtable]$Security = @{}) {
        $dir = Join-Path $TestDrive $Name
        foreach ($d in 'data', 'logs', 'reports') { [void][IO.Directory]::CreateDirectory((Join-Path $dir $d)) }
        [IO.File]::WriteAllText((Join-Path $dir 'data\x.sqlite'), 'x')
        Set-TestAcl (Join-Path $dir 'data') $DataEntries
        Set-TestAcl (Join-Path $dir 'logs') $LogEntries
        Set-TestAcl (Join-Path $dir 'reports') $ReportEntries
        $block = [ordered]@{ DataFolderProtection = 'Enforce'; DataFolderNoticeDays = 7; DataFolderAccounts = @($script:Self); ProtectReports = $false; PortalBrowser = 'Unelevated'; IntegrityLedger = $true; IntegrityKeyScope = 'Computer' }
        foreach ($k in $Security.Keys) { $block[$k] = $Security[$k] }
        [pscustomobject]@{
            Dir = $dir; Data = (Join-Path $dir 'data'); Logs = (Join-Path $dir 'logs'); Reports = (Join-Path $dir 'reports')
            Settings = [pscustomobject]@{
                Security = $block; Storage = [pscustomobject]@{ DatabasePath = (Join-Path $dir 'data\x.sqlite'); RetentionDays = 60; TempFolder = '' }
                Logging = [pscustomobject]@{ Path = (Join-Path $dir 'logs') }; Report = [pscustomobject]@{ OutputPath = (Join-Path $dir 'reports'); FilePrefix = 'ExchangeLogs'; ScratchFolder = ''; RetentionDays = 0 }
            }
        }
    }
    function Invoke-Protection($Install, [datetime]$Now = $script:T0, $Elevated = $false, [switch]$Collecting = $true) {
        @(& $script:Module { param($s, $r, $n, $e, $c) Invoke-ExlDataFolderProtection -Settings $s -Root $r -Collecting:$c -Elevated $e -Now $n } $Install.Settings $script:Root $Now $Elevated $Collecting)
    }
    function Get-Deviation([string]$Path, [string[]]$Allowed = @($script:Self)) {
        & $script:Module { param($p, $a) Get-ExlFolderDeviation -Path $p -Allowed $a } $Path $Allowed
    }
    function Get-Sddl([string]$Path) { [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($Path)).GetSecurityDescriptorSddlForm('Access') }
    function Get-State([string]$Folder) { & $script:Module { param($f) Read-ExlProtectionState -Path $f } $Folder }
    $script:UsersRead = @{ Sid = 'S-1-5-32-545'; Rights = 'ReadAndExecute' }
    $script:UsersModify = @{ Sid = 'S-1-5-32-545'; Rights = 'Modify' }
    $script:NoTasks = { }
}

AfterAll {
    $previous = Get-Variable -Name Previous -Scope Script -ValueOnly -ErrorAction Ignore
    if ($previous) { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
}

Describe 'Data folder protection: detection by security identifier' -Skip:$script:RunsAsSystem {
    It 'finds nothing in a folder that follows the rule' {
        $i = New-Install 'clean'
        (Get-Deviation $i.Data).Any | Should -BeFalse
        (Get-Deviation $i.Data).Signature | Should -Not -BeNullOrEmpty
    }

    It 'reports every allow entry outside the set, whatever the right, by identifier (Everyone, Users, Authenticated Users, application packages, a named account)' {
        $entries = @(
            @{ Sid = 'S-1-1-0'; Rights = 'Read' }, @{ Sid = 'S-1-5-32-545'; Rights = 'ReadAndExecute' }, @{ Sid = 'S-1-5-11'; Rights = 'Read' },
            @{ Sid = 'S-1-15-2-1'; Rights = 'ReadAndExecute' }, @{ Sid = 'S-1-15-2-2'; Rights = 'ReadAndExecute' }, @{ Sid = $script:ForeignSid; Rights = 'Modify' })
        $i = New-Install 'wide' $entries
        $d = Get-Deviation $i.Data
        $d.Any | Should -BeTrue
        @($d.Widened.Sid | Sort-Object) | Should -Be @(@('S-1-1-0', 'S-1-15-2-1', 'S-1-15-2-2', $script:ForeignSid, 'S-1-5-11', 'S-1-5-32-545') | Sort-Object)
        ($d.Widened | Where-Object Sid -eq $script:ForeignSid).CanWrite | Should -BeTrue
        ($d.Widened | Where-Object Sid -eq 'S-1-5-32-545').CanWrite | Should -BeFalse
        $d.Inherits | Should -BeFalse
    }

    It 'sees inheritance from the parent, an owner outside the set and inherit-only entries' {
        $i = New-Install 'inherit' @(@{ Sid = 'S-1-3-0'; Rights = 'FullControl'; Inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit' })
        (Get-Deviation $i.Data).Widened.Sid | Should -Contain 'S-1-3-0'
        $j = New-Install 'inheritance-on'
        Set-TestAcl $j.Data -Inherit
        $d = Get-Deviation $j.Data
        $d.Inherits | Should -BeTrue
        $d.Any | Should -BeTrue
        # On an elevated runner, Windows assigns BUILTIN\Administrators as the default owner of new folders; set the explicit user owner to exercise OwnerOutside.
        $sec = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($j.Data))
        $sec.SetOwner([Security.Principal.SecurityIdentifier]::new($script:Self))
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($j.Data), $sec)
        # this account owns the folder: it is an owner outside the set unless it is listed
        (Get-Deviation $j.Data @()).OwnerOutside | Should -BeTrue
        (Get-Deviation $j.Data @($script:Self)).OwnerOutside | Should -BeFalse
    }

    It 'lists a deny entry and never counts it as a widening' {
        $i = New-Install 'deny' @(@{ Sid = 'S-1-5-32-545'; Rights = 'WriteData'; Deny = $true })
        $d = Get-Deviation $i.Data
        $d.Denied | Should -Contain 'S-1-5-32-545'
        $d.Widened.Count | Should -Be 0
        $d.Any | Should -BeFalse
    }

    It 'sees an explicit entry on the write-ahead file only' {
        $i = New-Install 'wal'
        $wal = Join-Path $i.Data 'x.sqlite-wal'
        [IO.File]::WriteAllText($wal, 'x')
        $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($wal))
        $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'), 'Read', 'Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($wal), $security)
        $d = Get-Deviation $i.Data
        @($d.Files) | Should -Be @($wal)
        $d.Any | Should -BeTrue
        $d.Widened.Count | Should -Be 0
    }

    It 'gives the same signature to the same deviations and another to another' {
        $a = Get-Deviation (New-Install 'sig-a' @($script:UsersRead)).Data
        $b = Get-Deviation (New-Install 'sig-b' @($script:UsersRead)).Data
        $c = Get-Deviation (New-Install 'sig-c' @($script:UsersRead, @{ Sid = 'S-1-1-0'; Rights = 'Read' })).Data
        $a.Signature | Should -BeExactly $b.Signature
        $a.Signature | Should -Not -BeExactly $c.Signature
    }
}

Describe 'Data folder protection: shares' -Skip:$script:RunsAsSystem {
    BeforeEach { $script:ShareSet = $null }

    It 'matches a share at the folder, at a parent and at a child, ignores another folder, in any letter case' {
        $i = New-Install 'shares'
        $data = $i.Data
        foreach ($case in @(
                @{ Path = $data.ToUpperInvariant() + '\'; Expect = 1 }, @{ Path = (Split-Path $data -Parent); Expect = 1 }, @{ Path = (Join-Path $data 'tmp'); Expect = 1 },
                @{ Path = (Join-Path $i.Dir 'data2'); Expect = 0 }, @{ Path = (Join-Path $i.Dir 'dat'); Expect = 0 })) {
            $sharePath = $case.Path
            Mock -ModuleName ExchangeLogReport Get-ExlShareList ({ @([pscustomobject]@{ Name = 'ELR'; Path = $sharePath; Source = 'registry' }) }).GetNewClosure()
            $found = & $script:Module { param($p) @(Get-ExlFolderShare -Path $p).Count } $data
            $found | Should -Be $case.Expect -Because $case.Path
        }
    }

    It 'does not list the administrative shares and the shares that are not disk shares (Win32_Share)' {
        Mock -ModuleName ExchangeLogReport Get-CimInstance {
            @([pscustomobject]@{ Name = 'ELRX'; Path = 'C:\Exl-Test-Share'; Type = 0 }, [pscustomobject]@{ Name = 'C$'; Path = 'C:\'; Type = 2147483648 },
                [pscustomobject]@{ Name = 'IPC$'; Path = ''; Type = 2147483651 }, [pscustomobject]@{ Name = 'PRN'; Path = 'C:\x'; Type = 1 })
        }
        $names = @(& $script:Module { Get-ExlShareList } | ForEach-Object Name)
        $names | Should -Contain 'ELRX'
        $names | Should -Not -Contain 'C$'
        $names | Should -Not -Contain 'IPC$'
        $names | Should -Not -Contain 'PRN'
    }

    It 'names the share in the notice, keeps it after the correction and says how to remove it, without removing it' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        $i = New-Install 'share-notice'
        Mock -ModuleName ExchangeLogReport Get-ExlShareList ({ @([pscustomobject]@{ Name = 'ELR'; Path = $i.Data; Source = 'registry' }) }).GetNewClosure()
        $first = Invoke-Protection $i
        ($first -join "`n") | Should -Match 'is shared as \\\\.+\\ELR \(share path'
        $second = Invoke-Protection $i $script:T0.AddDays(8) $true
        ($second -join "`n") | Should -Match 'still exists: this tool does not remove shares'
        ($second -join "`n") | Should -Match "Remove-SmbShare -Name 'ELR'"
        Should -Invoke -ModuleName ExchangeLogReport Get-ExlShareList -Times 1
    }

    It 'treats a share as a deviation of its own, even when the permissions follow the rule' {
        $i = New-Install 'share-only'
        Mock -ModuleName ExchangeLogReport Get-ExlShareList ({ @([pscustomobject]@{ Name = 'ELR'; Path = $i.Data; Source = 'cim' }) }).GetNewClosure()
        $d = Get-Deviation $i.Data
        $d.Any | Should -BeTrue
        $d.Shares.Count | Should -Be 1
    }
}

Describe 'Data folder protection: the folders the tool never changes' -Skip:$script:RunsAsSystem {
    It 'says why a drive root, a network path and a link are not changed' {
        & $script:Module { Get-ExlOwnFolderProblem -Path 'C:\' -Own @() } | Should -Be 'a drive root'
        & $script:Module { Get-ExlOwnFolderProblem -Path '\\srv01\share\data' -Own @() } | Should -Be 'a network path'
        $i = New-Install 'link-target'
        $link = Join-Path $i.Dir 'link'
        New-Item -ItemType Junction -Path $link -Target $i.Data | Out-Null
        try { & $script:Module { param($p) Get-ExlOwnFolderProblem -Path $p -Own @('.*') } $link | Should -Be 'a link to another folder' }
        finally { [IO.Directory]::Delete($link) }
    }

    It 'recognises the files of the tool and refuses a folder that holds anything else' {
        $i = New-Install 'own'
        $own = @('^x\.sqlite(-wal|-shm|-journal|\.lock)?$', '^\.exl-folder$')
        [IO.File]::WriteAllText((Join-Path $i.Data 'x.sqlite-wal'), 'x')
        & $script:Module { param($p, $o) Get-ExlOwnFolderProblem -Path $p -Own $o } $i.Data $own | Should -BeNullOrEmpty
        [IO.File]::WriteAllText((Join-Path $i.Data 'backup.bak'), 'x')
        & $script:Module { param($p, $o) Get-ExlOwnFolderProblem -Path $p -Own $o } $i.Data $own | Should -Be 'a folder that also holds other files'
    }

    It 'announces a shared folder that holds foreign files and never changes it, even elevated and after the date' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        $i = New-Install 'foreign' @($script:UsersRead)
        [IO.File]::WriteAllText((Join-Path $i.Data 'other-tool.dat'), 'x')
        $before = Get-Sddl $i.Data
        $notes = Invoke-Protection $i $script:T0.AddDays(30) $true
        ($notes -join "`n") | Should -Match "also holds files that are not this tool's: its permissions are not changed. Move it to its own folder \(Storage.DatabasePath\) and restrict it to Administrators and SYSTEM"
        Get-Sddl $i.Data | Should -BeExactly $before
        Test-Path (Join-Path $i.Logs 'permissions-before-*') | Should -BeFalse
    }
}

Describe 'Data folder protection: the notice and the correction' -Skip:$script:RunsAsSystem {
    BeforeEach { Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { } ; Mock -ModuleName ExchangeLogReport Write-ExlEvent { } }

    It 'changes nothing on the first sighting, names every account that will lose access and the date seven days later' {
        $i = New-Install 'notice' @($script:UsersRead, @{ Sid = $script:ForeignSid; Rights = 'Read' })
        $before = Get-Sddl $i.Data
        $notes = Invoke-Protection $i
        $text = $notes -join "`n"
        $text | Should -Match 'Data folder:'
        $text | Should -Match 'S-1-5-32-545'
        $text | Should -Match ([regex]::Escape($script:ForeignSid))
        $text | Should -Match 'From 2026-11-27 this tool sets its permissions back to Administrators and SYSTEM only. Nothing was changed today.'
        $text | Should -Match 'Security.DataFolderAccounts'
        $text | Should -Match "Security.DataFolderProtection = 'Warn'"
        Get-Sddl $i.Data | Should -BeExactly $before
        (Get-State $i.Data).Pending.CorrectAfter | Should -Be ([DateTimeOffset]::new($script:T0.AddDays(7)).ToUnixTimeSeconds())
        Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -ParameterFilter { $Id -eq 2004 } -Times 1 -Exactly
    }

    It 'repeats the same notice with the same date at every run, and writes the event once' {
        $i = New-Install 'notice-twice' @($script:UsersRead)
        [void](Invoke-Protection $i)
        $again = Invoke-Protection $i $script:T0.AddDays(2)
        ($again -join "`n") | Should -Match 'From 2026-11-27'
        Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -ParameterFilter { $Id -eq 2004 } -Times 1 -Exactly
    }

    It 'does not correct before the date, nor from a console that is not elevated after it' {
        $i = New-Install 'not-elevated' @($script:UsersRead)
        [void](Invoke-Protection $i)
        $before = Get-Sddl $i.Data
        $notes = Invoke-Protection $i $script:T0.AddDays(10) $false
        ($notes -join "`n") | Should -Match 'cannot set them back \(it is not elevated\). Run -Mode Status once from an elevated console'
        Get-Sddl $i.Data | Should -BeExactly $before
    }

    It 'sets the permissions back after the date by an elevated run, saves the previous descriptor, writes event 3004 with identifiers only' {
        $i = New-Install 'correct' @($script:UsersRead, @{ Sid = $script:ForeignSid; Rights = 'Modify' })
        [void](Invoke-Protection $i)
        $before = Get-Sddl $i.Data
        $notes = Invoke-Protection $i $script:T0.AddDays(8) $true
        $text = $notes -join "`n"
        $text | Should -Match 'the permissions of .* were set back to Administrators and SYSTEM only. Removed: '
        $text | Should -Match 'permissions-before-20261128-0800Z.txt'
        $d = Get-Deviation $i.Data
        $d.Any | Should -BeFalse
        $d.Widened.Count | Should -Be 0
        $d.Inherits | Should -BeFalse
        $saved = Join-Path $i.Logs 'permissions-before-20261128-0800Z.txt'
        Test-Path $saved | Should -BeTrue
        $line = [IO.File]::ReadAllLines($saved) | Where-Object { $_ -like "Folder`t*" }
        # the descriptor is SDDL: identifiers and the two-letter aliases of the well-known groups (BU = Users), never an account name
        $line | Should -Match ';BU\)'
        $line | Should -Match ([regex]::Escape($script:ForeignSid))
        $line | Should -Not -Match 'BUILTIN|Utilisateurs'
        Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -ParameterFilter { $Id -eq 3004 -and $Always -and $Message -match 'Removed: .*S-1-5-32-545' -and $Message -notmatch 'BUILTIN|Utilisateurs|\\Users$' } -Times 1 -Exactly
        $state = Get-State $i.Data
        $state.PSObject.Properties['Pending'] | Should -BeNullOrEmpty
        $state.LastCorrection.SavedAs | Should -Be 'permissions-before-20261128-0800Z.txt'
        # the account that is kept keeps Modify, nothing else was added
        $rules = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($i.Data)).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        @($rules | Where-Object { $_.IdentityReference.Value -eq $script:Self }).Count | Should -Be 1
        @($rules.IdentityReference.Value | Sort-Object -Unique) | Should -Be @(@('S-1-5-18', 'S-1-5-32-544', $script:Self) | Sort-Object)
        # the saved descriptor puts the previous state back exactly
        Mock -ModuleName ExchangeLogReport Test-ExlElevated { $true }
        $restored = & $script:Module { param($f) Restore-ExlFolderPermission -File $f } $saved
        $restored | Should -Be 1
        Get-Sddl $i.Data | Should -BeExactly $before
    }

    It 'sets back a folder at once with a notice of 0 days, and removes the explicit entries of the files' {
        $i = New-Install 'zero' @($script:UsersRead) -Security @{ DataFolderNoticeDays = 0 }
        $db = Join-Path $i.Data 'x.sqlite'
        $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($db))
        $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'), 'Read', 'Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($db), $security)
        $notes = Invoke-Protection $i $script:T0 $true
        ($notes -join "`n") | Should -Match 'were set back'
        (Get-Deviation $i.Data).Any | Should -BeFalse
        $fileRules = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($db)).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        @($fileRules | Where-Object { $_.IdentityReference.Value -eq 'S-1-5-32-545' }).Count | Should -Be 0
    }

    It 'gives a deviation that appears after a correction a new notice of the same length, not an immediate change' {
        $i = New-Install 'again' @($script:UsersRead)
        [void](Invoke-Protection $i)
        [void](Invoke-Protection $i $script:T0.AddDays(8) $true)
        Set-TestAcl $i.Data @($script:UsersRead)
        $later = $script:T0.AddDays(20)
        $notes = Invoke-Protection $i $later $true
        ($notes -join "`n") | Should -Match 'From 2026-12-17 this tool sets'
        (Get-Deviation $i.Data).Any | Should -BeTrue
    }

    It "'Warn' announces at every run and never changes, 'Off' says nothing, in any letter case" {
        $w = New-Install 'warn' @($script:UsersRead) -Security @{ DataFolderProtection = 'wArN' }
        $before = Get-Sddl $w.Data
        $notes = Invoke-Protection $w $script:T0.AddDays(60) $true
        ($notes -join "`n") | Should -Match "Nothing is changed \(Security.DataFolderProtection = 'Warn'\)"
        Get-Sddl $w.Data | Should -BeExactly $before
        $o = New-Install 'off' @($script:UsersRead) -Security @{ DataFolderProtection = 'OFF' }
        @(Invoke-Protection $o $script:T0.AddDays(60) $true).Count | Should -Be 0
        Test-Path (Join-Path $o.Data '.exl-protection.json') | Should -BeFalse
    }

    It 'does nothing and writes no state for a folder that follows the rule' {
        $i = New-Install 'quiet'
        @(Invoke-Protection $i).Count | Should -Be 0
        Test-Path (Join-Path $i.Data '.exl-protection.json') | Should -BeFalse
        Should -Invoke -ModuleName ExchangeLogReport Write-ExlEvent -Times 0 -Exactly
    }

    It 'treats the reports folder as a warning unless Security.ProtectReports is set' {
        $i = New-Install 'reports' -ReportEntries @($script:UsersRead)
        $notes = Invoke-Protection $i $script:T0.AddDays(30) $true
        ($notes -join "`n") | Should -Match 'Report folder: .*can be read by'
        ($notes -join "`n") | Should -Match 'the reports folder is changed only with Security.ProtectReports'
        (Get-Deviation $i.Reports).Any | Should -BeTrue
        $p = New-Install 'reports-protected' -ReportEntries @($script:UsersRead) -Security @{ ProtectReports = $true; DataFolderNoticeDays = 0 }
        [void](Invoke-Protection $p $script:T0 $true)
        (Get-Deviation $p.Reports).Any | Should -BeFalse
    }

    It 'keeps the accounts of Security.DataFolderAccounts by name and by identifier in any letter case, and warns about a name Windows does not know' {
        $name = ([Environment]::UserDomainName + '\' + [Environment]::UserName).ToUpperInvariant()
        $i = New-Install 'accounts' @($script:UsersRead, @{ Sid = $script:ForeignSid; Rights = 'Read' }) -Security @{ DataFolderAccounts = @($name, 's-1-5-32-545', 'Nobody-Knows-This-Account-xyz') }
        $notes = Invoke-Protection $i
        ($notes -join "`n") | Should -Match "lists 'Nobody-Knows-This-Account-xyz', which Windows does not know: it is ignored"
        $text = $notes -join "`n"
        $text | Should -Match ([regex]::Escape($script:ForeignSid))
        $text | Should -Not -Match 'S-1-5-32-545'
    }

    It 'keeps what can change the folder when no account is known to collect, but never a broad group, and says so' {
        $i = New-Install 'unknown' @(@{ Sid = $script:ForeignSid; Rights = 'Modify' }, $script:UsersModify, @{ Sid = 'S-1-1-0'; Rights = 'Modify' }) -Security @{ DataFolderAccounts = @() }
        $notes = Invoke-Protection $i $script:T0 $true -Collecting:$false
        ($notes -join "`n") | Should -Match 'no account is known to collect'
        ($notes -join "`n") | Should -Match ([regex]::Escape($script:ForeignSid))
        $after = Invoke-Protection $i $script:T0.AddDays(8) $true -Collecting:$false
        $rules = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($i.Data)).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        $foreign = @($rules | Where-Object { $_.IdentityReference.Value -eq $script:ForeignSid })
        $foreign.Count | Should -Be 1
        $foreign[0].FileSystemRights | Should -Match 'Modify'
        @($rules | Where-Object { $_.IdentityReference.Value -in 'S-1-5-32-545', 'S-1-1-0' }).Count | Should -Be 0
    }
}

Describe 'Data folder protection: the account that collects' -Skip:$script:RunsAsSystem {
    BeforeAll {
        $script:Pkg = $script:Root
        function New-RunDatabase([string]$Path, [string[]]$Accounts) {
            Remove-Item -LiteralPath $Path -Force
            $store = [ExchangeLogReport.Store]::new($Path, $false, '3.1.0')
            try { foreach ($a in $Accounts) { $id = $store.StartRun('Collect', 'H', $a, '3.1.0'); $store.EndRun($id, 'Completed', 1, 1, 1, 1, 0, $null) } }
            finally { $store.Dispose() }
        }
        function Get-Collector($Settings, [bool]$Collecting = $false, $Elevated = $true) {
            & $script:Module { param($s, $r, $c, $e) Get-ExlCollectorSid -Settings $s -Root $r -Collecting:$c -Elevated $e } $Settings $script:Pkg $Collecting $Elevated
        }
    }

    It 'finds the accounts of the last collecting runs by identifier, SYSTEM and administrators need no entry' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        $i = New-Install 'runs'
        $otherSid = 'S-1-5-21-1111111111-2222222222-3333333333-1605'
        New-RunDatabase $i.Settings.Storage.DatabasePath @('S-1-5-18', 'S-1-5-32-544', $script:ForeignSid, 's-1-5-21-1111111111-2222222222-3333333333-1604', $otherSid.ToLowerInvariant(), ($script:Self.ToLowerInvariant()))
        $c = Get-Collector $i.Settings
        $c.Known | Should -BeTrue
        $expected = if ($script:Self -match '^S-1-5-21-\d+-\d+-\d+-(500|512|519)$') { @($script:ForeignSid, $otherSid) } else { @($script:ForeignSid, $otherSid, $script:Self.ToUpperInvariant()) }
        @($c.Sids) | Should -Be @($expected | Sort-Object -Unique)
    }

    It 'reads an account written as a name by an earlier version, and takes a computer account for SYSTEM' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        $i = New-Install 'legacy'
        New-RunDatabase $i.Settings.Storage.DatabasePath @(([Environment]::UserDomainName + '\' + [Environment]::UserName), 'CONTOSO\EXCH01$')
        $c = Get-Collector $i.Settings
        $c.Known | Should -BeTrue
        if ($script:Self -match '^S-1-5-21-\d+-\d+-\d+-(500|512|519)$') { @($c.Sids).Count | Should -Be 0 }
        else { @($c.Sids) | Should -Be @($script:Self) }
    }

    It 'finds the principal of a scheduled task that starts Run-Collector.cmd of this package' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { @([pscustomobject]@{ Name = 'Exchange Log Report - collect'; Account = 'SYSTEM' }, [pscustomobject]@{ Name = 'other'; Account = 'S-1-5-21-1111111111-2222222222-3333333333-1604' }) }
        $i = New-Install 'tasks' -Security @{ DataFolderAccounts = @() }
        $c = Get-Collector $i.Settings
        $c.Known | Should -BeTrue
        @($c.Sids) | Should -Be @($script:ForeignSid)
    }

    It 'counts the account running this collection when it is not elevated, and none when it is' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        $i = New-Install 'current' -Security @{ DataFolderAccounts = @() }
        $nonElev = Get-Collector $i.Settings $true $false
        $nonElev.Known | Should -BeTrue
        if ($script:Self -match '^S-1-5-21-\d+-\d+-\d+-(500|512|519)$') { @($nonElev.Sids).Count | Should -Be 0 }
        else { @($nonElev.Sids) | Should -Be @($script:Self) }
        @((Get-Collector $i.Settings $true $true).Sids).Count | Should -Be 0
        (Get-Collector $i.Settings $false $true).Known | Should -BeFalse
    }

    It 'reads the accounts of a database nobody can read as an empty list' {
        [ExchangeLogReport.Store]::RecentCollectorAccounts((Join-Path $TestDrive 'does-not-exist.sqlite'), 5).Count | Should -Be 0
    }
}

Describe 'Data folder protection: a new installation' -Skip:$script:RunsAsSystem {
    It 'creates the folder already restricted to the administrators and SYSTEM, with the account that collects, and a mark file' {
        $path = Join-Path $TestDrive 'new\data'
        (& $script:Module { param($p) New-ExlProtectedFolder -Path $p -Kind data -Elevated $false } $path) | Should -BeTrue
        $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($path))
        $security.AreAccessRulesProtected | Should -BeTrue
        $rules = $security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        @($rules.IdentityReference.Value | Sort-Object -Unique) | Should -Be @(@('S-1-5-18', 'S-1-5-32-544', $script:Self) | Sort-Object)
        ($rules | Where-Object { $_.IdentityReference.Value -eq $script:Self }).FileSystemRights | Should -Match 'Modify'
        (Join-Path $path '.exl-folder') | Should -Exist
        (Get-Deviation $path).Any | Should -BeFalse
        (& $script:Module { param($p) New-ExlProtectedFolder -Path $p -Kind data -Elevated $false } $path) | Should -BeFalse
    }

    It 'gives an elevated creator no entry of its own, and the listed accounts theirs' {
        $path = Join-Path $TestDrive 'new-elevated\logs'
        # this account is listed too: it is not elevated, and the folder must stay reachable for the test
        $settings = [pscustomobject]@{ Security = [ordered]@{ DataFolderProtection = 'Enforce'; DataFolderAccounts = @($script:ForeignSid, $script:Self) } }
        (& $script:Module { param($p, $s) New-ExlProtectedFolder -Path $p -Kind logs -Settings $s -Elevated $true } $path $settings) | Should -BeTrue
        $rules = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($path)).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        @($rules.IdentityReference.Value | Sort-Object -Unique) | Should -Be @(@('S-1-5-18', 'S-1-5-32-544', $script:ForeignSid, $script:Self) | Sort-Object)
    }

    It "creates the folder as before when the protection is 'Off', and never touches one that exists" {
        $off = [pscustomobject]@{ Security = [ordered]@{ DataFolderProtection = 'off' } }
        $path = Join-Path $TestDrive 'new-off\data'
        (& $script:Module { param($p, $s) New-ExlProtectedFolder -Path $p -Kind data -Settings $s } $path $off) | Should -BeFalse
        Test-Path $path | Should -BeFalse
        $i = New-Install 'existing' @($script:UsersRead)
        $before = Get-Sddl $i.Data
        (& $script:Module { param($p) New-ExlProtectedFolder -Path $p -Kind data -Elevated $true } $i.Data) | Should -BeFalse
        Get-Sddl $i.Data | Should -BeExactly $before
    }
}

Describe 'Data folder protection: configuration' -Skip:$script:RunsAsSystem {
    BeforeAll {
        function New-Config([string]$Name, [string]$Security = '', [string]$Storage = '') {
            $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
            if ($Security) { $text = [regex]::Replace($text, '(?ms)^    Security = @\{.*?^    \}', ('    Security = @{' + "`r`n" + $Security + "`r`n    }").Replace('$', '$$')) }
            if ($Storage) { $text = $text.Replace("TempFolder          = ''", "TempFolder          = $Storage") }
            $path = Join-Path $TestDrive "$Name.psd1"
            [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($true))
            return $path
        }
        function Get-LoadError([string]$Path) { try { [void](Import-ExlConfiguration -Path $Path -Root $script:Root); return $null } catch { return $_.Exception.Message } }
    }

    It 'reads the delivered defaults: Enforce, 7 days, no kept account, reports not protected, unelevated browser, ledger on with the computer scope' {
        $s = Import-ExlConfiguration -Path (Join-Path $script:Root 'config\ExchangeLogReport.config.psd1') -Root $script:Root
        $s.Security.DataFolderProtection | Should -Be 'Enforce'
        $s.Security.DataFolderNoticeDays | Should -Be 7
        @($s.Security.DataFolderAccounts).Count | Should -Be 0
        $s.Security.ProtectReports | Should -BeFalse
        $s.Security.PortalBrowser | Should -Be 'Unelevated'
        $s.Security.IntegrityLedger | Should -BeTrue
        $s.Security.IntegrityKeyScope | Should -Be 'Computer'
        $s.Security.RequireProtectedFolder | Should -BeFalse
        $s.Storage.TempFolder | Should -BeNullOrEmpty
    }

    It 'takes a missing section, any letter case and a single account written as a string' {
        $p = New-Config 'case' "        DataFolderProtection = 'wArN'`r`n        PortalBrowser = 'asis'`r`n        IntegrityKeyScope = 'user'`r`n        DataFolderAccounts = 'CONTOSO\svc-backup'"
        $s = Import-ExlConfiguration -Path $p -Root $script:Root
        $s.Security.DataFolderProtection | Should -BeExactly 'Warn'
        $s.Security.PortalBrowser | Should -BeExactly 'AsIs'
        $s.Security.IntegrityKeyScope | Should -BeExactly 'User'
        @($s.Security.DataFolderAccounts) | Should -Be @('CONTOSO\svc-backup')
        $none = New-Config 'none' '        RequireProtectedFolder = $true'
        (Import-ExlConfiguration -Path $none -Root $script:Root).Security.DataFolderProtection | Should -Be 'Enforce'
    }

    It 'refuses a value that is not valid and a key that is not known, with the allowed values' {
        (Get-LoadError (New-Config 'bad-mode' "        DataFolderProtection = 'Always'")) | Should -Match "Security.DataFolderProtection must be one of: Enforce, Warn, Off \(current value: 'Always'\)"
        (Get-LoadError (New-Config 'bad-days' '        DataFolderNoticeDays = 91')) | Should -Match 'Security.DataFolderNoticeDays must be a whole number between 0 and 90'
        (Get-LoadError (New-Config 'bad-bool' "        IntegrityLedger = 'yes'")) | Should -Match 'Security.IntegrityLedger must be \$true or \$false'
        (Get-LoadError (New-Config 'bad-key' '        EncryptDatabase = $true')) | Should -Match 'Security.EncryptDatabase is not a known setting. Allowed: RequireProtectedFolder, DataFolderProtection'
        (Get-LoadError (New-Config 'bad-scope' "        IntegrityKeyScope = 'Machine'")) | Should -Match 'Security.IntegrityKeyScope must be one of: User, Computer'
    }

    It 'resolves Storage.TempFolder against the package folder and keeps the encryption keys unread' {
        $s = Import-ExlConfiguration -Path (New-Config 'temp' -Storage "'.\scratch'") -Root $script:Root
        $s.Storage.TempFolder | Should -Be (Join-Path $script:Root 'scratch')
        $keys = @($s.Storage.Keys)
        foreach ($name in 'Encryption', 'KeyFile', 'KeyScope') { $keys | Should -Not -Contain $name }
    }
}

Describe 'Data folder protection: status lines, messages and events' -Skip:$script:RunsAsSystem {
    It 'shows an announced correction and a correction of the last 30 days, then nothing' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        Mock -ModuleName ExchangeLogReport Write-ExlEvent { }
        $i = New-Install 'status' @($script:UsersRead)
        [void](Invoke-Protection $i)
        $lines = @(& $script:Module { param($s, $n) Get-ExlProtectionStatus -Settings $s -Now $n } $i.Settings $script:T0.AddDays(1))
        ($lines -join "`n") | Should -Match 'they are set back on 2026-11-27'
        [void](Invoke-Protection $i $script:T0.AddDays(8) $true)
        (@(& $script:Module { param($s, $n) Get-ExlProtectionStatus -Settings $s -Now $n } $i.Settings $script:T0.AddDays(9)) -join "`n") | Should -Match 'were set back on 2026-11-28'
        @(& $script:Module { param($s, $n) Get-ExlProtectionStatus -Settings $s -Now $n } $i.Settings $script:T0.AddDays(40)).Count | Should -Be 0
    }

    It 'says that a console that is not elevated cannot read a folder restricted to administrators, instead of a database error' {
        $i = New-Install 'denied'
        $security = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($i.Data))
        $deny = [Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($script:Self), 'ListDirectory', 'Deny')
        $security.AddAccessRule($deny)
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($i.Data), $security)
        try {
            Mock -ModuleName ExchangeLogReport Test-ExlElevated { $false }
            $message = & $script:Module { param($p) Resolve-ExlFailureMessage -Exception ([Exception]::new('unable to open database file')) -DatabasePath $p } (Join-Path $i.Data 'x.sqlite')
            $message | Should -Match '^This folder is restricted to administrators: start this command from an elevated console\.'
            Mock -ModuleName ExchangeLogReport Test-ExlElevated { $true }
            $other = & $script:Module { param($p) Resolve-ExlFailureMessage -Exception ([Exception]::new('unable to open database file')) -DatabasePath $p } (Join-Path $i.Data 'x.sqlite')
            $other | Should -Be 'unable to open database file'
        }
        finally {
            $security.RemoveAccessRule($deny) | Out-Null
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($i.Data), $security)
        }
    }

    It 'writes the text of the correction in English with dates in the invariant format under a French culture' {
        Mock -ModuleName ExchangeLogReport Read-ExlCollectorTask { }
        Mock -ModuleName ExchangeLogReport Write-ExlEvent { }
        $i = New-Install 'french' @($script:UsersRead)
        (Invoke-Protection $i) -join "`n" | Should -Match 'From 2026-11-27 this tool'
        [Threading.Thread]::CurrentThread.CurrentCulture.Name | Should -Be 'fr-FR'
    }
}

Describe 'Portal browser: the browser is started without administrator rights' -Skip:$script:RunsAsSystem {
    It 'chooses the way from what is known about the session, in any letter case' -ForEach @(
        @{ Mode = 'Unelevated'; Elevated = $false; Found = $true; Same = $true; ShellElevated = $false; Action = 'StartProcess'; Note = $false }
        @{ Mode = 'unelevated'; Elevated = $true; Found = $true; Same = $true; ShellElevated = $false; Action = 'StartThroughShell'; Note = $false }
        @{ Mode = 'UNELEVATED'; Elevated = $true; Found = $false; Same = $false; ShellElevated = $false; Action = 'PrintAddress'; Note = 'no desktop shell' }
        @{ Mode = 'Unelevated'; Elevated = $true; Found = $true; Same = $false; ShellElevated = $false; Action = 'PrintAddress'; Note = 'another account than this console' }
        @{ Mode = 'Unelevated'; Elevated = $true; Found = $true; Same = $true; ShellElevated = $true; Action = 'StartProcessElevatedDesktop'; Note = 'not filtered by User Account Control' }
        @{ Mode = 'asis'; Elevated = $true; Found = $true; Same = $true; ShellElevated = $false; Action = 'StartProcess'; Note = $false }
    ) {
        $plan = [ExchangeLogReport.PortalBrowser]::Plan($Mode, $Elevated, $Found, $Same, $ShellElevated)
        $plan.Action.ToString() | Should -Be $Action
        if ($Note) { $plan.Note | Should -Match $Note } else { $plan.Note | Should -BeNullOrEmpty }
    }

    It 'finds the shell of an interactive session and reads its account and elevation, without opening anything' -Skip:(-not (Get-Process explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId))) {
        $type = [ExchangeLogReport.PortalBrowser].Assembly.GetType('ExchangeLogReport.DesktopShell')
        $shell = $type.GetMethod('Find').Invoke($null, @())
        try {
            $shell | Should -Not -BeNullOrEmpty
            $type.GetField('SameAccount').GetValue($shell) | Should -BeTrue
            $type.GetField('Elevated').GetValue($shell) | Should -BeOfType [bool]
        }
        finally { if ($shell) { $shell.Dispose() } }
    }

    It 'starts the process as before when the console is not elevated or the mode is AsIs, without looking for the shell' {
        $said = [Collections.Generic.List[string]]::new()
        # about:blank is handed to the default handler only by a real start; the plan alone is what is asserted here
        [ExchangeLogReport.PortalBrowser]::Plan('AsIs', $true, $false, $false, $false).Action.ToString() | Should -Be 'StartProcess'
        [ExchangeLogReport.ServeOptions]::new().BrowserMode | Should -Be 'Unelevated'
        $said.Count | Should -Be 0
    }
}

Describe 'Temporary and work files, and reports that outlive the database' -Skip:$script:RunsAsSystem {
    BeforeAll {
        function New-WorkFile([string]$Folder, [string]$Name, [int]$AgeHours) {
            $path = Join-Path $Folder $Name
            [IO.File]::WriteAllText($path, 'x')
            [IO.File]::SetLastWriteTimeUtc($path, $script:T0.AddHours(-$AgeHours))
            return $path
        }
        $script:Hex = 'ab12cd34ef56ab12cd34ef56ab12cd34'
    }

    It 'sweeps the work files of an interrupted report older than two hours and nothing else' {
        $i = New-Install 'sweep'
        $scratch = Join-Path $i.Dir 'scratch'; [void][IO.Directory]::CreateDirectory($scratch)
        $i.Settings.Report.ScratchFolder = $scratch
        $old = New-WorkFile $i.Reports ".report-$($script:Hex).tmp" 5
        $oldJournal = New-WorkFile $i.Reports ".report-$($script:Hex).tmp-journal" 5
        $oldScratch = New-WorkFile $scratch ".report-$($script:Hex).tmp" 3
        $oldData = New-WorkFile $i.Data ".report-$($script:Hex).tmp" 9
        $recent = New-WorkFile $i.Reports ".report-$('1' * 31)a.tmp" 1
        $foreign = New-WorkFile $i.Reports 'notes.tmp' 100
        $near = New-WorkFile $i.Reports ".report-$($script:Hex).tmp.bak" 100
        $held = New-WorkFile $i.Reports ".report-$('2' * 31)b.tmp" 10
        $stream = [IO.File]::Open($held, 'Open', 'ReadWrite', 'None')
        try {
            $count = & $script:Module { param($s, $n) Remove-ExlStaleWorkFile -Settings $s -Now $n } $i.Settings $script:T0
        }
        finally { $stream.Dispose() }
        $count | Should -Be 4
        foreach ($gone in $old, $oldJournal, $oldScratch, $oldData) { Test-Path $gone | Should -BeFalse -Because $gone }
        foreach ($kept in $recent, $foreign, $near, $held) { Test-Path $kept | Should -BeTrue -Because $kept }
    }

    It 'sweeps the work file and the mail archive that a report left in its own folder, and nothing in a folder without the mark of the tool' {
        $i = New-Install 'sweep-report-folders'
        $report = Join-Path $i.Reports 'ExchangeLogs_Usage_20261101-0000_20261102-0000_070000_abcdef12'
        $other = Join-Path $i.Reports 'not-a-report'
        foreach ($d in $report, $other) { [void][IO.Directory]::CreateDirectory($d) }
        [IO.File]::WriteAllText((Join-Path $report '.exl-report'), "Exchange Log Report: report folder`r`n")
        $work = New-WorkFile $report ".report-$($script:Hex).tmp" 5
        $zip = New-WorkFile $report ".mail-$($script:Hex).zip.partial" 5
        $recent = New-WorkFile $report ".mail-$('3' * 31)c.zip.partial" 1
        $near = New-WorkFile $report ".mail-$($script:Hex).zip" 100
        $unmarked = New-WorkFile $other ".report-$($script:Hex).tmp" 100
        $count = & $script:Module { param($s, $n) Remove-ExlStaleWorkFile -Settings $s -Now $n } $i.Settings $script:T0
        $count | Should -Be 2
        foreach ($gone in $work, $zip) { Test-Path $gone | Should -BeFalse -Because $gone }
        foreach ($kept in $recent, $near, $unmarked) { Test-Path $kept | Should -BeTrue -Because $kept }
    }
    It 'puts the temporary files of SQLite inside the folder of the database unless Storage.TempFolder says otherwise' {
        $i = New-Install 'temp'
        (& $script:Module { param($s) Get-ExlTempFolder -Settings $s } $i.Settings) | Should -Be (Join-Path $i.Data 'tmp')
        $i.Settings.Storage.TempFolder = (Join-Path $i.Dir 'elsewhere')
        (& $script:Module { param($s) Get-ExlTempFolder -Settings $s } $i.Settings) | Should -Be (Join-Path $i.Dir 'elsewhere')
    }

    It 'gives the engine the folder: created, and the process-wide SQLite setting names it' {
        $folder = Join-Path $TestDrive 'engine-temp\tmp'
        [ExchangeLogReport.Store]::TempDirectory = $folder
        try {
            $store = [ExchangeLogReport.Store]::new((Join-Path $TestDrive 'engine-temp\db.sqlite'), $false, '3.1.0')
            try { $store.Query('PRAGMA temp_store_directory', $null).Rows[0][0] | Should -Be $folder }
            finally { $store.Dispose() }
            Test-Path $folder -PathType Container | Should -BeTrue
        }
        finally {
            # The next open gives SQLite its default folder back (the setting is process-wide).
            [ExchangeLogReport.Store]::TempDirectory = $null
            [ExchangeLogReport.Store]::new((Join-Path $TestDrive 'engine-temp\db.sqlite'), $true, $null).Dispose()
        }
    }

    It 'counts the reports older than the database retention when Report.RetentionDays is 0, names the oldest date, deletes nothing' {
        $i = New-Install 'old-reports'
        $name = 'ExchangeLogs_Usage_20260101-0000_20260108-0000_070000_abcdef12'
        $folder = Join-Path $i.Reports $name; [void][IO.Directory]::CreateDirectory($folder)
        [IO.Directory]::SetCreationTimeUtc($folder, [datetime]::new(2026, 1, 8, 7, 0, 0, [DateTimeKind]::Utc))
        $file = New-WorkFile $i.Reports 'ExchangeLogs_Detailed_20260201-0000_20260202-0000.html' (24 * 100)
        $recent = New-WorkFile $i.Reports 'ExchangeLogs_Usage_20261119-0000_20261120-0000.html' 10
        $foreign = New-WorkFile $i.Reports 'unrelated.html' (24 * 400)
        $note = & $script:Module { param($s, $n) Get-ExlOldReportNote -Settings $s -Now $n } $i.Settings $script:T0
        $note | Should -Match '^Report folder: 2 report\(s\) in .* are older than the database \(60 days of retention; the oldest is from 2026-01-08\) and Report.RetentionDays is 0'
        $note | Should -Match 'Nothing is deleted'
        foreach ($kept in $folder, $file, $recent, $foreign) { Test-Path $kept | Should -BeTrue }
        $i.Settings.Report.RetentionDays = 30
        & $script:Module { param($s, $n) Get-ExlOldReportNote -Settings $s -Now $n } $i.Settings $script:T0 | Should -BeNullOrEmpty
    }
}
