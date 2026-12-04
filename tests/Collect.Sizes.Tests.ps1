#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The size of the transport queue database (mail.que) and the free space of its volume: the check of a path, the build of the share path from the name of the
# server, the read of the size from the directory entry (the file is never opened), the folders that are reparse points, the time limit, the switch, what is
# stored, what -Mode Discover reads from EdgeTransport.exe.config, and the Status line. The administrative share of a server is a folder of the test drive
# (SizeProbe.ShareTemplate): no server is queried.

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Module = Get-Module ExchangeLogReport
    $flags = [Reflection.BindingFlags]'NonPublic,Static'
    $script:Probe = [ExchangeLogReport.SizeProbe]
    $script:ShareField = $script:Probe.GetField('ShareTemplate', $flags)
    $script:LimitField = $script:Probe.GetField('ServerTimeLimitMs', $flags)
    $script:GateField = [ExchangeLogReport.SizeCollector].GetField('Gate', $flags)
    $script:AskedField = [ExchangeLogReport.SizeCollector].GetField('Asked', $flags)
    $script:Now = [DateTimeOffset]::new(2026, 12, 2, 10, 20, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()

    # A file of a given length on the stand-in of the share of a drive of a server; its folder is made. Returns the path.
    function New-ShareFile {
        param([string]$Server = 'EXCH01', [string]$Drive = 'D', [string]$Folder = 'Exchange\Queue', [string]$Name = 'mail.que', [long]$Length = 1000)
        $directory = Join-Path $script:Share "$Server\$Drive\$Folder"
        [void][IO.Directory]::CreateDirectory($directory)
        $path = Join-Path $directory $Name
        $stream = [IO.File]::Create($path)
        try { $stream.SetLength($Length) } finally { $stream.Dispose() }
        return $path
    }
    function New-SizeStore { [ExchangeLogReport.Store]::new((Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.sqlite')), $false, 'synthetic') }
    function Invoke-Sizes {
        param($Store, [object[]]$Requests, [long]$At = $script:Now)
        $list = foreach ($r in $Requests) { $q = [ExchangeLogReport.SizeRequest]::new(); $q.Server = $r[0]; $q.QueueDatabasePath = $r[1]; $q }
        [ExchangeLogReport.SizeCollector]::Collect($Store, [ExchangeLogReport.SizeRequest[]]@($list), $At)
    }
    function Get-SizeRow($Store) {
        $rows = [Collections.Generic.List[object]]::new()
        foreach ($row in $Store.Query('SELECT hour_ms, server, kind, name, bytes, volume_free, volume_total FROM size_hour ORDER BY hour_ms, server', $null).Rows) { $rows.Add($row) }
        return , $rows.ToArray()
    }
    function Get-ShareRoot { [IO.Path]::GetPathRoot($script:Share) }
    $script:Database = {
        param([string]$Name, [string]$Edb, [string]$Logs = '')
        $d = [ExchangeLogReport.SizeDatabase]::new(); $d.Name = $Name; $d.Edb = $Edb; $d.Logs = $Logs; $d
    }
    $script:DatabaseRequest = {
        param([string]$Server, [object[]]$Databases, [bool]$Queue = $false, [string]$QueuePath = '')
        $q = [ExchangeLogReport.SizeRequest]::new(); $q.Server = $Server; $q.QueueDatabasePath = $QueuePath; $q.Queue = $Queue; $q.DatabaseSizes = $true
        $q.Databases = [ExchangeLogReport.SizeDatabase[]]@($Databases)
        $q
    }
    function Invoke-Databases($Store, $Requests, [long]$At = $script:Now) { [ExchangeLogReport.SizeCollector]::Collect($Store, [ExchangeLogReport.SizeRequest[]]@($Requests), $At) }
    function Get-DatabaseRow($Store) {
        $rows = [Collections.Generic.List[object]]::new()
        foreach ($row in $Store.Query('SELECT day_ms, server, database, bytes, volume_free, volume_total, log_volume_free, log_volume_total FROM database_size_day ORDER BY day_ms, server, database', $null).Rows) { $rows.Add($row) }
        return , $rows.ToArray()
    }
    $script:Day = 86400000L

    # Every test has a share of its own: no server of an earlier test is left in it.
    function Reset-Share {
        $script:Share = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:ShareField.SetValue($null, (Join-Path $script:Share '{server}\{drive}'))
    }
}

AfterAll {
    $script:ShareField.SetValue($null, $null)
    $script:LimitField.SetValue($null, 30000)
    $script:GateField.SetValue($null, $null)
}

Describe 'The check of a path' {
    It 'accepts a local absolute path and gives it with the drive in capitals (<Value>)' -ForEach @(
        @{ Value = 'D:\Exchange\Queue'; Expected = 'D:\Exchange\Queue' }
        @{ Value = 'd:\exchange\queue\'; Expected = 'D:\exchange\queue' }
        @{ Value = 'D:\'; Expected = 'D:\' }
        @{ Value = '  D:\Queue  '; Expected = 'D:\Queue' }
        @{ Value = 'C:\Program Files\Microsoft\Exchange Server\V15\TransportRoles\data\Queue'; Expected = 'C:\Program Files\Microsoft\Exchange Server\V15\TransportRoles\data\Queue' }
        @{ Value = "E:\Messagerie\File d'attente $([char]0xE9)t$([char]0xE9)"; Expected = "E:\Messagerie\File d'attente $([char]0xE9)t$([char]0xE9)" }
        @{ Value = 'D:\Mounts\DB01.edb'; Expected = 'D:\Mounts\DB01.edb' }
    ) {
        $problem = $null
        [ExchangeLogReport.SizeProbe]::CheckPath($Value, [ref]$problem) | Should -BeExactly $Expected
        $problem | Should -BeNullOrEmpty
    }

    It 'refuses <Value> as <Problem>' -ForEach @(
        @{ Value = '\\EXCH01\D$\Queue'; Problem = 'Unc' }
        @{ Value = '\\localhost\C$\x'; Problem = 'Unc' }
        @{ Value = '\\?\D:\Queue'; Problem = 'DevicePrefix' }
        @{ Value = '\\?\UNC\EXCH01\D$\Queue'; Problem = 'DevicePrefix' }
        @{ Value = '\\.\D:\Queue'; Problem = 'DevicePrefix' }
        @{ Value = '\\.\PhysicalDrive0'; Problem = 'DevicePrefix' }
        @{ Value = 'D:/Exchange/Queue'; Problem = 'ForwardSlash' }
        @{ Value = 'D:\Exchange/Queue'; Problem = 'ForwardSlash' }
        @{ Value = 'D:\Exchange\..\Windows'; Problem = 'Parent' }
        @{ Value = 'D:\..\Windows'; Problem = 'Parent' }
        @{ Value = 'D:\Exchange..Queue'; Problem = 'Parent' }
        @{ Value = 'D:\Exchange\*'; Problem = 'Wildcard' }
        @{ Value = 'D:\Exch?nge'; Problem = 'Wildcard' }
        @{ Value = 'D:\Exchange\mail.q*'; Problem = 'Wildcard' }
        @{ Value = 'D:\Exchange:stream'; Problem = 'Colon' }
        @{ Value = 'D:\Exchange\mail.que:$DATA'; Problem = 'Colon' }
        @{ Value = 'D::\Exchange'; Problem = 'NotLocalAbsolute' }
        @{ Value = 'D:Exchange'; Problem = 'NotLocalAbsolute' }
        @{ Value = 'D:'; Problem = 'NotLocalAbsolute' }
        @{ Value = 'Exchange\Queue'; Problem = 'NotLocalAbsolute' }
        @{ Value = '\Exchange\Queue'; Problem = 'NotLocalAbsolute' }
        @{ Value = '.\Queue'; Problem = 'NotLocalAbsolute' }
        @{ Value = '1:\Queue'; Problem = 'NotLocalAbsolute' }
        @{ Value = 'ftp://server/queue'; Problem = 'ForwardSlash' }
        @{ Value = ''; Problem = 'Empty' }
        @{ Value = '   '; Problem = 'Empty' }
        @{ Value = $null; Problem = 'Empty' }
        @{ Value = "D:\Exch`tange"; Problem = 'ControlCharacter' }
        @{ Value = "D:\Exch`nange"; Problem = 'ControlCharacter' }
        @{ Value = "D:\Exch$([char]0)ange"; Problem = 'ControlCharacter' }
        @{ Value = "D:\Exch$([char]0x1B)[31mange"; Problem = 'ControlCharacter' }
        @{ Value = "D:\Exch$([char]0x85)ange"; Problem = 'ControlCharacter' }
        @{ Value = "D:\Exch$([char]0x2028)ange"; Problem = 'ControlCharacter' }
        @{ Value = ('D:\' + ('a' * 238)); Problem = 'TooLong' }
        @{ Value = 'D:\Exchange\\Queue'; Problem = 'EmptyComponent' }
        @{ Value = 'D:\Exchange\.\Queue'; Problem = 'Component' }
        @{ Value = 'D:\Exchange\Queue.'; Problem = 'Component' }
        @{ Value = 'D:\Exchange \Queue '; Problem = 'Component' }
        @{ Value = 'D:\CON'; Problem = 'Component' }
        @{ Value = 'D:\Exchange\nul.txt'; Problem = 'Component' }
        @{ Value = 'D:\Exchange\Com1'; Problem = 'Component' }
        @{ Value = 'D:\Exchange<Queue'; Problem = 'InvalidCharacter' }
        @{ Value = 'D:\Exchange|Queue'; Problem = 'InvalidCharacter' }
        @{ Value = 'D:\Exchange"Queue'; Problem = 'InvalidCharacter' }
    ) {
        $problem = $null
        [ExchangeLogReport.SizeProbe]::CheckPath($Value, [ref]$problem) | Should -BeNullOrEmpty
        $problem | Should -BeExactly $Problem
    }

    It 'accepts the longest value and refuses one character more' {
        $problem = $null
        $longest = 'D:\' + ('a' * ([ExchangeLogReport.SizeProbe]::MaxPathLength - 3))
        [ExchangeLogReport.SizeProbe]::CheckPath($longest, [ref]$problem) | Should -Be $longest
        [ExchangeLogReport.SizeProbe]::CheckPath($longest + 'a', [ref]$problem) | Should -BeNullOrEmpty
        $problem | Should -Be 'TooLong'
    }

    It 'takes a server name made of letters, digits, dot, dash and underscore only (<Name>)' -ForEach @(
        @{ Name = 'EXCH01'; Valid = $true }
        @{ Name = 'exch01.contoso.example'; Valid = $true }
        @{ Name = 'EX_MBX-02'; Valid = $true }
        @{ Name = ''; Valid = $false }
        @{ Name = 'EXCH 01'; Valid = $false }
        @{ Name = 'EXCH01\C$'; Valid = $false }
        @{ Name = '..\EXCH01'; Valid = $false }
        @{ Name = 'EXCH01/x'; Valid = $false }
        @{ Name = '-EXCH01'; Valid = $false }
        @{ Name = 'a:b'; Valid = $false }
        @{ Name = ('a' * 256); Valid = $false }
    ) {
        [ExchangeLogReport.SizeProbe]::CheckServerName($Name) | Should -Be $Valid
    }
}

Describe 'The queue database size of a server' {
    BeforeEach { Reset-Share; $script:Store = New-SizeStore }
    AfterEach { $script:Store.Dispose() }

    It 'reads the size from the directory entry and the space from the volume of the folder, for a folder, a file, any letter case' -ForEach @(
        @{ Value = 'D:\Exchange\Queue' }
        @{ Value = 'D:\Exchange\Queue\' }
        @{ Value = 'D:\Exchange\Queue\mail.que' }
        @{ Value = 'd:\EXCHANGE\queue\MAIL.QUE' }
        @{ Value = 'D:\Exchange\Queue\Mail.Que\' }
    ) {
        [void](New-ShareFile -Length 123456)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', $Value))
        @($run.Messages).Count | Should -Be 0
        $run.QueueServers | Should -Be 1
        $rows = Get-SizeRow $script:Store
        $rows.Count | Should -Be 1
        $rows[0][0] | Should -Be ([long][Math]::Floor($script:Now / 3600000) * 3600000)
        $rows[0][1] | Should -BeExactly 'EXCH01'
        $rows[0][2] | Should -BeExactly 'QueueDatabase'
        $rows[0][3] | Should -BeExactly 'mail.que'
        $rows[0][4] | Should -Be 123456
        $drive = [IO.DriveInfo]::new((Get-ShareRoot))
        $rows[0][6] | Should -Be $drive.TotalSize
        [Math]::Abs([long]$rows[0][5] - $drive.TotalFreeSpace) | Should -BeLessThan 1GB
    }

    It 'stores numbers, the configured server name and the name of the file, and no path' {
        [void](New-ShareFile -Length 4000)
        [void](Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue')))
        $columns = @($script:Store.Query('SELECT * FROM size_hour', $null).Columns)
        $columns | Should -Be @('hour_ms', 'server', 'kind', 'name', 'bytes', 'volume_free', 'volume_total', 'volume_key')
        foreach ($row in @($script:Store.Query('SELECT * FROM size_hour', $null).Rows)) {
            foreach ($value in $row) { [string]$value | Should -Not -Match '[\\/:]' -Because 'a path is never stored' }
        }
        [long]$script:Store.Scalar("SELECT COUNT(*) FROM database_size_day", $null) | Should -Be 0
    }

    It 'replaces the reading of the same hour and keeps one row for each hour and server' {
        $path = New-ShareFile -Length 1000
        [void](Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue')) $script:Now)
        $stream = [IO.File]::Open($path, 'Open', 'Write', 'ReadWrite'); try { $stream.SetLength(2500) } finally { $stream.Dispose() }
        [void](Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue')) ($script:Now + 600000))
        [void](Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue')) ($script:Now + 3600000))
        $rows = Get-SizeRow $script:Store
        $rows.Count | Should -Be 2
        $rows[0][4] | Should -Be 2500
        $rows[1][4] | Should -Be 2500
        ($rows[1][0] - $rows[0][0]) | Should -Be 3600000
    }

    It 'reads each server once, on its own drive, and keeps the servers apart' {
        [void](New-ShareFile -Server 'EXCH01' -Drive 'D' -Length 111)
        [void](New-ShareFile -Server 'EXCH02' -Drive 'E' -Folder 'Queue' -Length 222)
        $run = Invoke-Sizes $script:Store @(@('EXCH01', 'D:\Exchange\Queue'), @('EXCH02', 'E:\Queue'))
        $run.QueueServers | Should -Be 2
        $run.Asked | Should -Be 2
        $rows = Get-SizeRow $script:Store
        ($rows | ForEach-Object { '{0}={1}' -f $_[1], $_[4] }) | Should -Be @('EXCH01=111', 'EXCH02=222')
    }

    It 'says that the folder is not known when Discover has not recorded it, and reads nothing' {
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', ''))
        (@($run.Messages) -join "`n") | Should -BeExactly 'INFO|EXCH01: the folder of the transport queue database is not known, so its size is not read. Run -Mode Discover.'
        (Get-SizeRow $script:Store).Count | Should -Be 0
    }

    It 'refuses a value that is not a local path with one warning that names the server, and reads nothing (<Value>)' -ForEach @(
        @{ Value = '\\EXCH01\D$\Exchange\Queue'; Problem = 'Unc' }
        @{ Value = '\\?\D:\Exchange\Queue'; Problem = 'DevicePrefix' }
        @{ Value = 'D:/Exchange/Queue'; Problem = 'ForwardSlash' }
        @{ Value = 'D:\Exchange\..\Exchange\Queue'; Problem = 'Parent' }
        @{ Value = 'D:\Exchange\Qu*'; Problem = 'Wildcard' }
        @{ Value = 'D:\Exchange\Queue:stream'; Problem = 'Colon' }
        @{ Value = "D:\Exchange`r`nINFO|EXCH01: forged"; Problem = 'ControlCharacter' }
    ) {
        [void](New-ShareFile -Length 5000)
        $before = $script:AskedField.GetValue($null)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', $Value))
        $run.Messages.Count | Should -Be 1
        $run.Messages[0] | Should -BeLike "WARN|EXCH01: the path of the transport queue database was refused ($Problem)*"
        $run.Messages[0] | Should -Not -Match '[\x00-\x1F]'
        $run.QueueServers | Should -Be 0
        (Get-SizeRow $script:Store).Count | Should -Be 0
        $script:AskedField.GetValue($null) | Should -Be ($before + 1)
    }

    It 'never takes a host name from the value: a value that names another server is refused, and the share is the one of the configured server' {
        [void](New-ShareFile -Server 'EXCH01' -Length 1)
        [void](New-ShareFile -Server 'OTHER' -Length 9999)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', '\\OTHER\D$\Exchange\Queue'))
        $run.QueueServers | Should -Be 0
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue'))
        (Get-SizeRow $script:Store)[0][4] | Should -Be 1
    }

    It 'refuses a configured server name that is not a name, with no read (<Name>)' -ForEach @(
        @{ Name = '..\EXCH01' }
        @{ Name = 'EXCH01\C$' }
        @{ Name = 'EXCH 01' }
        @{ Name = 'a/b' }
    ) {
        [void](New-ShareFile -Length 77)
        $run = Invoke-Sizes $script:Store @(, @($Name, 'D:\Exchange\Queue'))
        $run.QueueServers | Should -Be 0
        $run.Messages.Count | Should -Be 1
        $run.Messages[0] | Should -Match '^WARN\|.*mail\.que was not read \(BadServerName\)'
        (Get-SizeRow $script:Store).Count | Should -Be 0
    }

    It 'says why mail.que was not read, with a code and never a Windows message' {
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Nowhere\Queue'))
        (@($run.Messages) -join "`n") | Should -BeExactly 'WARN|EXCH01: the size of mail.que was not read (NotFound).'
        [void](New-ShareFile -Folder 'Empty\Queue' -Name 'other.dat' -Length 5)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Empty\Queue'))
        (@($run.Messages) -join "`n") | Should -BeExactly 'WARN|EXCH01: the size of mail.que was not read (NotFound).'
        $directory = Join-Path $script:Share 'EXCH01\D\Folder\Queue\mail.que'
        [void][IO.Directory]::CreateDirectory($directory)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Folder\Queue'))
        (@($run.Messages) -join "`n") | Should -BeExactly 'WARN|EXCH01: the size of mail.que was not read (NotAFile).'
        (Get-SizeRow $script:Store).Count | Should -Be 0
    }

    It 'reads no other file name: a value that names another file gives a folder, and only mail.que in it is read' {
        [void](New-ShareFile -Name 'other.que' -Length 4242)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue\other.que'))
        $run.QueueServers | Should -Be 0
        (@($run.Messages) -join "`n") | Should -BeExactly 'WARN|EXCH01: the size of mail.que was not read (NotAFolder).'
    }

    It 'follows a mount point or a junction, which the server resolves itself, and takes the space of the folder it is asked for' {
        $target = Join-Path $TestDrive 'mounted'
        [void][IO.Directory]::CreateDirectory($target)
        $stream = [IO.File]::Create((Join-Path $target 'mail.que')); try { $stream.SetLength(3333) } finally { $stream.Dispose() }
        $parent = Join-Path $script:Share 'EXCH01\D\Mounts'
        [void][IO.Directory]::CreateDirectory($parent)
        [void](New-Item -ItemType Junction -Path (Join-Path $parent 'Queue') -Target $target)
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Mounts\Queue'))
        @($run.Messages).Count | Should -Be 0
        $row = (Get-SizeRow $script:Store)[0]
        $row[4] | Should -Be 3333
        $row[6] | Should -Be ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($target))).TotalSize
    }

    It 'refuses a symbolic link on the path of the folder and on the file, which may lead to another server' {
        $target = Join-Path $TestDrive 'elsewhere'
        [void][IO.Directory]::CreateDirectory($target)
        $stream = [IO.File]::Create((Join-Path $target 'mail.que')); try { $stream.SetLength(8888) } finally { $stream.Dispose() }
        $parent = Join-Path $script:Share 'EXCH01\D\Links'
        [void][IO.Directory]::CreateDirectory($parent)
        try {
            [void](New-Item -ItemType SymbolicLink -Path (Join-Path $parent 'Queue') -Target $target -ErrorAction Stop)
            [void](New-Item -ItemType Directory -Path (Join-Path $parent 'Real') -Force)
            [void](New-Item -ItemType SymbolicLink -Path (Join-Path $parent 'Real\mail.que') -Target (Join-Path $target 'mail.que') -ErrorAction Stop)
        }
        catch { Set-ItResult -Skipped -Because 'this account may not create symbolic links'; return }
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Links\Queue'))
        (@($run.Messages) -join "`n") | Should -BeExactly 'WARN|EXCH01: the size of mail.que was not read (ReparsePoint).'
        $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Links\Real'))
        (@($run.Messages) -join "`n") | Should -BeExactly 'WARN|EXCH01: the size of mail.que was not read (ReparsePoint).'
        (Get-SizeRow $script:Store).Count | Should -Be 0
    }

    It 'judges the directory entry of a folder and of the file by what it is: only a mount point or a junction is followed, and only in a folder' {
        $type = [ExchangeLogReport.SizeProbe].Assembly.GetType('ExchangeLogReport.SizeEntry', $true)
        $folder = [ExchangeLogReport.SizeProbe].GetMethod('FolderState', [Reflection.BindingFlags]'NonPublic,Static')
        $file = [ExchangeLogReport.SizeProbe].GetMethod('FileState', [Reflection.BindingFlags]'NonPublic,Static')
        $entry = {
            param([uint32]$Attributes, [uint32]$Tag = 0, [string]$Name = 'mail.que', [int]$Error = 0, [bool]$Found = $true)
            $e = [Activator]::CreateInstance($type)
            foreach ($pair in @(@('Found', $Found), @('Error', $Error), @('Attributes', $Attributes), @('Tag', $Tag), @('Name', $Name))) { $type.GetField($pair[0]).SetValue($e, $pair[1]) }
            $e
        }
        $directory = 0x10u; $plain = 0x20u; $reparse = 0x400u
        # A folder: plain, mount point and junction (the same tag) are followed; a symbolic link, a cloud placeholder, a deduplicated or compacted entry and any other tag are not.
        $folder.Invoke($null, @((& $entry $directory))) | Should -Be 0
        $folder.Invoke($null, @((& $entry ($directory -bor $reparse) 0xA0000003u))) | Should -Be 0
        foreach ($tag in 0xA000000Cu, 0x9000001Au, 0x80000013u, 0x80000017u, 0x80000023u, 0xC0000014u, 0x20000000u, 0xA0000001u) {
            $folder.Invoke($null, @((& $entry ($directory -bor $reparse) $tag))) | Should -Be -1 -Because ('0x{0:X8}' -f $tag)
        }
        $folder.Invoke($null, @((& $entry $plain))) | Should -Be -2
        $folder.Invoke($null, @((& $entry 0 0 '' 3 $false))) | Should -Be 3
        $folder.Invoke($null, @((& $entry 0 0 '' 0 $false))) | Should -Be 3
        # The file: a plain file under its own name, in any letter case; a reparse point of any tag, a folder and another name (a short name) are not.
        $file.Invoke($null, @((& $entry $plain), 'mail.que')) | Should -Be 0
        $file.Invoke($null, @((& $entry $plain 0 'MAIL.QUE'), 'mail.que')) | Should -Be 0
        foreach ($tag in 0xA0000003u, 0xA000000Cu, 0x80000013u, 0x9000001Au) {
            $file.Invoke($null, @((& $entry ($plain -bor $reparse) $tag), 'mail.que')) | Should -Be -1 -Because ('0x{0:X8}' -f $tag)
        }
        $file.Invoke($null, @((& $entry $directory), 'mail.que')) | Should -Be -3
        $file.Invoke($null, @((& $entry $plain 0 'MAIL~1.QUE'), 'mail.que')) | Should -Be -4
        $file.Invoke($null, @((& $entry 0 0 '' 2 $false), 'mail.que')) | Should -Be 2
    }

    It 'reads the size of a file that another process holds open with no sharing allowed, and leaves no handle on it' {
        $path = New-ShareFile -Length 6000
        $holder = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            { [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite).Dispose() } | Should -Throw
            $run = Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue'))
            @($run.Messages).Count | Should -Be 0
            (Get-SizeRow $script:Store)[0][4] | Should -Be 6000
        }
        finally { $holder.Dispose() }
        # A handle left open without delete sharing would keep the file from being deleted.
        { [IO.File]::Delete($path) } | Should -Not -Throw
        Test-Path -LiteralPath $path | Should -BeFalse
    }

    It 'has no way to open a file in the code that measures: no file API and only the calls of the directory entry and of the volume' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'src\Engine.CollectSizes.cs'))
        $start = $text.IndexOf('public static class SizeProbe', [StringComparison]::Ordinal)
        $end = $text.IndexOf('public static class SizeCollector', [StringComparison]::Ordinal)
        $start | Should -BeGreaterThan 0
        $end | Should -BeGreaterThan $start
        $code = $text.Substring($start, $end - $start)
        $text.Substring($end) | Should -Not -MatchExactly '\b(FileStream|StreamReader|MemoryMappedFile|SafeFileHandle|CreateFile\w*|OpenRead|OpenWrite|OpenHandle|ReadAll\w+|File\.|FileInfo|Directory\.Enumerate\w*|DirectoryInfo)\b'
        $code | Should -Not -MatchExactly '\b(FileStream|StreamReader|MemoryMappedFile|SafeFileHandle|CreateFile\w*|OpenRead|OpenWrite|OpenHandle|ReadAll\w+|File\.|FileInfo|Directory\.Enumerate\w*|DirectoryInfo|Process\.Start)\b'
        $imports = @([regex]::Matches($text, 'DllImport\("[^"]+"[^\]]*\)\]\s*(?:static\s+extern\s+\w+\s+(\w+))') | ForEach-Object { $_.Groups[1].Value })
        $imports | Should -Be @('FindFirstFileW', 'FindClose', 'GetDiskFreeSpaceExW', 'GetVolumeInformationW')
    }

    It 'gives a server that does not answer the time limit, warns once, stores nothing for it and does not wait for it' {
        [void](New-ShareFile -Length 10)
        $gate = [Threading.ManualResetEventSlim]::new($false)
        $script:GateField.SetValue($null, $gate)
        $script:LimitField.SetValue($null, 150)
        try {
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $run = Invoke-Sizes $script:Store @(@('EXCH01', 'D:\Exchange\Queue'), @('EXCH02', 'D:\Exchange\Queue'))
            $clock.Elapsed.TotalSeconds | Should -BeLessThan 10
            $run.Messages.Count | Should -Be 2
            $run.Messages | ForEach-Object { $_ | Should -Match '^WARN\|EXCH0[12]: the sizes were not read within 0\.2 s\.$' }
            $run.Failed | Should -Be 2
            (Get-SizeRow $script:Store).Count | Should -Be 0
        }
        finally {
            $script:GateField.SetValue($null, $null)
            $script:LimitField.SetValue($null, 30000)
            $gate.Set()
        }
    }

    It 'counts a failure of a server and goes on with the others' {
        [void](New-ShareFile -Server 'EXCH02' -Length 321)
        $run = Invoke-Sizes $script:Store @(@('EXCH01', 'D:\Exchange\Queue'), @('EXCH02', 'D:\Exchange\Queue'))
        $run.QueueServers | Should -Be 1
        $run.Failed | Should -Be 1
        $run.Messages.Count | Should -Be 1
        (Get-SizeRow $script:Store)[0][1] | Should -BeExactly 'EXCH02'
    }
}

Describe 'The collection of the size of mail.que by the host' {
    BeforeAll {
        $script:NewSettings = {
            param([hashtable]$Sources = @{})
            $data = @{ Servers = @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH02' }); Sources = $Sources; Noise = @{}; Collection = @{}; Storage = @{}; Report = @{}; Logging = @{} }
            ConvertTo-ExlSettings -Data $data -Root $script:Root
        }
    }
    BeforeEach { Reset-Share; $script:Store = New-SizeStore }
    AfterEach { $script:Store.Dispose() }

    It 'is on by default, in the catalogue of the sources as a transport source with no log kind, and read in any letter case' {
        $settings = & $script:NewSettings
        $settings.Sources.QueueDatabaseSize | Should -BeTrue
        $row = Get-ExlSourceCatalogue | Where-Object Key -eq 'QueueDatabaseSize'
        $row.Entry | Should -Be 'Source'
        $row.Function | Should -Be 'Transport'
        $row.Default | Should -BeTrue
        @($row.Kinds).Count | Should -Be 0
        (& $script:NewSettings @{ QUEUEDATABASESIZE = $false }).Sources.QueueDatabaseSize | Should -BeFalse
        (& $script:NewSettings @{ queuedatabasesize = $true }).Sources.QueueDatabaseSize | Should -BeTrue
        @(Get-ExlSources $settings.Servers[0] $settings | Where-Object { $_.Kind -like '*Queue*' }).Kind | Should -Be @('QueueLog')
    }

    It 'queries nothing when the switches are off' {
        [void](New-ShareFile -Length 10)
        $settings = & $script:NewSettings @{ QueueDatabaseSize = $false; DatabaseSize = $false }
        $settings.Servers[0].QueueDatabasePath = 'D:\Exchange\Queue'
        $before = $script:AskedField.GetValue($null)
        $result = Invoke-ExlSizeCollection -Store $script:Store -Settings $settings 6>$null
        $result.Queue | Should -Be 0
        $result.Warnings | Should -Be 0
        $script:AskedField.GetValue($null) | Should -Be $before
        (Get-SizeRow $script:Store).Count | Should -Be 0
    }

    It 'reads each server once, writes one line, and counts a failure as a warning of its own, never as a failed run' {
        [void](New-ShareFile -Server 'EXCH01' -Length 2048)
        $settings = & $script:NewSettings
        $settings.Servers[0].QueueDatabasePath = 'D:\Exchange\Queue'
        $settings.Servers[1].QueueDatabasePath = 'D:\Exchange\Queue'
        $before = $script:AskedField.GetValue($null)
        $text = & { $script:Result = Invoke-ExlSizeCollection -Store $script:Store -Settings $settings -NowMs $script:Now } 6>&1 | Out-String
        $script:AskedField.GetValue($null) | Should -Be ($before + 2)
        $script:Result.Queue | Should -Be 1
        $script:Result.Warnings | Should -Be 1
        $text | Should -Match 'EXCH02: the size of mail\.que was not read \(NotFound\)'
        $text | Should -Match 'Size of mail\.que read on 1 server of 2 servers'
        (Get-SizeRow $script:Store).Count | Should -Be 1
    }

    It 'takes the folder of a server from what -Mode Discover recorded and has none before' {
        $none = & $script:Module { Resolve-ExlServerPaths -Name 'EXCH01' -Sources @{ IisSite = 'W3SVC1'; IisBackEndSite = 'W3SVC2' } }
        $none.QueueDatabasePath | Should -BeExactly ''
        $known = & $script:Module { Resolve-ExlServerPaths -Name 'EXCH01' -Discovered @{ QueueDatabasePath = ' D:\Exchange\Queue ' } -Sources @{ IisSite = 'W3SVC1'; IisBackEndSite = 'W3SVC2' } }
        $known.QueueDatabasePath | Should -BeExactly 'D:\Exchange\Queue'
    }

    It 'shows one Status line: the last reading of each server, or that none was read, or that the source is off' {
        $settings = & $script:NewSettings
        $none = & { & $script:Module { param($s, $c) Show-ExlSizeStatus -Store $s -Settings $c } $script:Store $settings } 6>&1 | Out-String
        $none | Should -Match 'Queue database size: nothing read yet'
        [void](New-ShareFile -Server 'EXCH01' -Length (3 * 1MB))
        [void](Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue')))
        $text = & { & $script:Module { param($s, $c) Show-ExlSizeStatus -Store $s -Settings $c } $script:Store $settings } 6>&1 | Out-String
        $text | Should -Match 'Queue database size \(mail\.que\): EXCH01 3\.0 MB, [0-9.]+ [KMGT]?B free, 2026-12-02 '
        $off = & $script:NewSettings @{ QueueDatabaseSize = $false }
        $line = & { & $script:Module { param($s, $c) Show-ExlSizeStatus -Store $s -Settings $c } $script:Store $off } 6>&1 | Out-String
        $line | Should -Match 'Queue database size: not collected \(Sources\.QueueDatabaseSize is off\)'
    }
}

Describe 'The folder of the queue database that -Mode Discover records' {
    BeforeEach { Reset-Share }
    BeforeAll {
        $script:Install = 'C:\Program Files\Microsoft\Exchange Server\V15'
        function Set-ExchangeConfig([string]$Text, [string]$Server = 'EXCH01') {
            $folder = Join-Path $script:Share "$Server\C\Program Files\Microsoft\Exchange Server\V15\Bin"
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllText((Join-Path $folder 'EdgeTransport.exe.config'), $Text, [Text.UTF8Encoding]::new($false))
        }
        function Get-QueuePath([string]$Server = 'EXCH01') { & $script:Module { param($n, $i) Get-ExlQueueDatabasePath -Server $n -InstallFolder $i } $Server $script:Install }
        $script:Header = '<?xml version="1.0" encoding="utf-8"?>'
    }

    It 'reads the key QueueDatabasePath, in any letter case of its name, as a folder or as the file (<Value>)' -ForEach @(
        @{ Value = 'D:\ExchangeQueue'; Expected = 'D:\ExchangeQueue' }
        @{ Value = 'd:\ExchangeQueue\'; Expected = 'D:\ExchangeQueue' }
        @{ Value = 'E:\Queue\mail.que'; Expected = 'E:\Queue\mail.que' }
    ) {
        Set-ExchangeConfig "$script:Header<configuration><appSettings><add key=`"Other`" value=`"1`" /><add key=`"queuedatabasepath`" value=`"$Value`" /></appSettings></configuration>"
        $r = Get-QueuePath
        $r.Problem | Should -BeNullOrEmpty
        $r.Origin | Should -Be 'Configuration'
        $r.Path | Should -BeExactly $Expected
    }

    It 'gives the documented default folder when the key is absent or empty, and reads no other key' {
        foreach ($body in '<appSettings><add key="Other" value="D:\Elsewhere" /></appSettings>', '<appSettings><add key="QueueDatabasePath" value="  " /></appSettings>', '<appSettings />', '<other><add key="QueueDatabasePath" value="D:\NotAppSettings" /></other>') {
            Set-ExchangeConfig "$script:Header<configuration>$body</configuration>"
            $r = Get-QueuePath
            $r.Origin | Should -Be 'Default'
            $r.Path | Should -BeExactly 'C:\Program Files\Microsoft\Exchange Server\V15\TransportRoles\data\Queue'
        }
    }

    It 'gives no folder and a code, never a guess, when the file cannot be read or says something that is refused' {
        Set-ExchangeConfig 'not xml at all'
        $r = Get-QueuePath
        $r.Path | Should -BeNullOrEmpty
        $r.Problem | Should -Be 'Unreadable XmlException'
        Remove-Item -LiteralPath (Join-Path $script:Share 'EXCH01\C\Program Files\Microsoft\Exchange Server\V15\Bin\EdgeTransport.exe.config')
        $r = Get-QueuePath
        $r.Path | Should -BeNullOrEmpty
        $r.Problem | Should -Be 'NotFound'
        $r = Get-QueuePath 'EXCH09'
        $r.Path | Should -BeNullOrEmpty
        $r.Problem | Should -Be 'NotFound'
        foreach ($case in @(@('\\EXCH02\D$\Queue', 'Refused Unc'), @('D:/Queue', 'Refused ForwardSlash'), @('D:\a\..\b', 'Refused Parent'), @('D:\Queue*', 'Refused Wildcard'))) {
            Set-ExchangeConfig "$script:Header<configuration><appSettings><add key=`"QueueDatabasePath`" value=`"$($case[0])`" /></appSettings></configuration>"
            $r = Get-QueuePath
            $r.Path | Should -BeNullOrEmpty
            $r.Problem | Should -Be $case[1]
        }
    }

    It 'reads the file as data: a DTD or an external entity is refused, a larger file is not read, a reference to another file is not followed' {
        $secret = Join-Path $TestDrive 'secret.txt'
        [IO.File]::WriteAllText($secret, 'D:\FromAnEntity')
        $entity = "<!DOCTYPE configuration [<!ENTITY e SYSTEM `"file:///$($secret.Replace('\', '/'))`">]>"
        Set-ExchangeConfig "$script:Header$entity<configuration><appSettings><add key=`"QueueDatabasePath`" value=`"&e;`" /></appSettings></configuration>"
        $r = Get-QueuePath
        $r.Path | Should -BeNullOrEmpty
        $r.Problem | Should -Be 'Unreadable XmlException'
        Set-ExchangeConfig "$script:Header<!DOCTYPE configuration [<!ENTITY a `"x`">]><configuration><appSettings><add key=`"QueueDatabasePath`" value=`"D:\Q`" /></appSettings></configuration>"
        (Get-QueuePath).Problem | Should -Be 'Unreadable XmlException'
        $filler = '<!-- ' + ('x' * (1MB + 10)) + ' -->'
        Set-ExchangeConfig "$script:Header<configuration>$filler<appSettings><add key=`"QueueDatabasePath`" value=`"D:\Big`" /></appSettings></configuration>"
        $r = Get-QueuePath
        $r.Path | Should -BeNullOrEmpty
        $r.Problem | Should -Be 'TooLarge'
        Set-ExchangeConfig "$script:Header<configuration><appSettings file=`"$($secret.Replace('\', '/'))`" configSource=`"x.config`"><add key=`"Other`" value=`"1`" /></appSettings></configuration>"
        (Get-QueuePath).Origin | Should -Be 'Default'
    }

    It 'checks the Bin folder like any folder of a share: a symbolic link there is not followed' {
        $outside = Join-Path $TestDrive 'outside-bin'
        [void][IO.Directory]::CreateDirectory($outside)
        [IO.File]::WriteAllText((Join-Path $outside 'EdgeTransport.exe.config'), "$script:Header<configuration><appSettings><add key=`"QueueDatabasePath`" value=`"D:\Outside`" /></appSettings></configuration>")
        $install = Join-Path $script:Share 'EXCH07\C\Program Files\Microsoft\Exchange Server\V15'
        [void][IO.Directory]::CreateDirectory($install)
        try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $install 'Bin') -Target $outside -ErrorAction Stop) }
        catch { Set-ItResult -Skipped -Because 'this account may not create symbolic links'; return }
        $r = Get-QueuePath 'EXCH07'
        $r.Path | Should -BeNullOrEmpty
        $r.Problem | Should -Be 'ReparsePoint'
    }
}

Describe 'The size of the mailbox databases of a server' {
    BeforeEach { Reset-Share; $script:Store = New-SizeStore }
    AfterEach { $script:Store.Dispose() }

    It 'reads the size of each .edb file from its directory entry, the space of the volume of the file and of the volume of the logs, and stores the day, the server and the name' {
        [void](New-ShareFile -Drive 'D' -Folder 'Databases\DB01' -Name 'DB01.edb' -Length 5000)
        [void](New-ShareFile -Drive 'D' -Folder 'Databases\DB02' -Name 'DB02.EDB' -Length 7000)
        $null = [IO.Directory]::CreateDirectory((Join-Path $script:Share 'EXCH01\E\Logs\DB01'))
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @(
                (& $script:Database 'DB01' 'D:\Databases\DB01\DB01.edb' 'E:\Logs\DB01'),
                (& $script:Database 'DB02' 'd:\databases\db02\db02.edb' 'D:\Databases\DB02')))
        @($run.Messages).Count | Should -Be 0
        $run.Databases | Should -Be 2
        $run.DatabaseServers | Should -Be 1
        $rows = Get-DatabaseRow $script:Store
        $rows.Count | Should -Be 2
        $rows[0][0] | Should -Be ([long][Math]::Floor($script:Now / $script:Day) * $script:Day)
        ($rows | ForEach-Object { '{0}|{1}|{2}' -f $_[1], $_[2], $_[3] }) | Should -Be @('EXCH01|DB01|5000', 'EXCH01|DB02|7000')
        $drive = [IO.DriveInfo]::new((Get-ShareRoot))
        $rows[0][5] | Should -Be $drive.TotalSize
        $rows[0][7] | Should -Be $drive.TotalSize
        [Math]::Abs([long]$rows[0][4] - $drive.TotalFreeSpace) | Should -BeLessThan 1GB
        [Math]::Abs([long]$rows[0][6] - $drive.TotalFreeSpace) | Should -BeLessThan 1GB
        @($script:Store.Query('SELECT * FROM database_size_day', $null).Columns) | Should -Be @('day_ms', 'server', 'database', 'bytes', 'volume_free', 'volume_total', 'log_volume_free', 'log_volume_total', 'volume_key')
        foreach ($row in $rows) { foreach ($value in @($row[1], $row[2])) { [string]$value | Should -Not -Match '[\\/:]' -Because 'a path is never stored' } }
    }

    It 'reads a database once a day: a second collection of the day reads nothing, the next day reads it again, and a database that is added is read at once' {
        $path = New-ShareFile -Drive 'D' -Folder 'DB\DB01' -Name 'DB01.edb' -Length 1000
        $first = & $script:DatabaseRequest 'EXCH01' @(, (& $script:Database 'DB01' 'D:\DB\DB01\DB01.edb'))
        [void](Invoke-Databases $script:Store @($first) $script:Now)
        $stream = [IO.File]::Open($path, 'Open', 'Write', 'ReadWrite'); try { $stream.SetLength(2000) } finally { $stream.Dispose() }
        $run = Invoke-Databases $script:Store @($first) ($script:Now + 3600000)
        $run.Databases | Should -Be 0
        (Get-DatabaseRow $script:Store)[0][3] | Should -Be 1000
        [void](New-ShareFile -Drive 'D' -Folder 'DB\DB02' -Name 'DB02.edb' -Length 300)
        $both = & $script:DatabaseRequest 'EXCH01' @((& $script:Database 'DB01' 'D:\DB\DB01\DB01.edb'), (& $script:Database 'DB02' 'D:\DB\DB02\DB02.edb'))
        $run = Invoke-Databases $script:Store @($both) ($script:Now + 7200000)
        $run.Databases | Should -Be 1
        $run = Invoke-Databases $script:Store @($both) ($script:Now + $script:Day)
        $run.Databases | Should -Be 2
        $rows = Get-DatabaseRow $script:Store
        $rows.Count | Should -Be 4
        ($rows | Where-Object { $_[0] -gt ($script:Now + 3600000 * 12) } | ForEach-Object { '{0}={1}' -f $_[2], $_[3] }) | Should -Be @('DB01=2000', 'DB02=300')
    }

    It 'keeps the copies of a database on two servers apart' {
        [void](New-ShareFile -Server 'EXCH01' -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 111)
        [void](New-ShareFile -Server 'EXCH02' -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 222)
        $run = Invoke-Databases $script:Store @((& $script:DatabaseRequest 'EXCH01' @(, (& $script:Database 'DB01' 'D:\DB\DB01.edb'))), (& $script:DatabaseRequest 'EXCH02' @(, (& $script:Database 'DB01' 'D:\DB\DB01.edb'))))
        $run.Databases | Should -Be 2
        $run.DatabaseServers | Should -Be 2
        ((Get-DatabaseRow $script:Store) | ForEach-Object { '{0}={1}' -f $_[1], $_[3] }) | Should -Be @('EXCH01=111', 'EXCH02=222')
    }

    It 'reads the file the path names and no other: only a file whose name ends in .edb, in any letter case (<Value>)' -ForEach @(
        @{ Value = 'D:\DB\DB01.dat'; Problem = 'NotDatabaseFile' }
        @{ Value = 'D:\DB\DB01'; Problem = 'NotDatabaseFile' }
        @{ Value = 'D:\DB\.edb'; Problem = 'NotDatabaseFile' }
        @{ Value = 'D:\'; Problem = 'NotDatabaseFile' }
        @{ Value = 'D:\DB\DB01.edb.bak'; Problem = 'NotDatabaseFile' }
        @{ Value = '\\EXCH01\D$\DB\DB01.edb'; Problem = 'Unc' }
        @{ Value = 'D:\DB\..\DB\DB01.edb'; Problem = 'Parent' }
        @{ Value = 'D:/DB/DB01.edb'; Problem = 'ForwardSlash' }
        @{ Value = 'D:\DB\DB*.edb'; Problem = 'Wildcard' }
        @{ Value = 'D:\DB\DB01.edb:stream'; Problem = 'Colon' }
        @{ Value = "D:\DB\DB01`t.edb"; Problem = 'ControlCharacter' }
        @{ Value = ''; Problem = 'Empty' }
    ) {
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 500)
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB01.dat' -Length 400)
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @(, (& $script:Database 'DB01' $Value)))
        $run.Databases | Should -Be 0
        $run.Messages.Count | Should -Be 1
        $run.Messages[0] | Should -BeLike "WARN|EXCH01: 1 database(s) were not measured: DB01 ($Problem)*"
        (Get-DatabaseRow $script:Store).Count | Should -Be 0
    }

    It 'checks the file of a database with the function of the queue database: <Value> gives <Expected>' -ForEach @(
        @{ Value = 'D:\DB\DB01.edb'; Expected = 'D:\DB\DB01.edb' }
        @{ Value = 'e:\Mailbox DBs\Sales.EDB'; Expected = 'E:\Mailbox DBs\Sales.EDB' }
        @{ Value = 'D:\DB\x.edb'; Expected = 'D:\DB\x.edb' }
        @{ Value = 'D:\DB\DB01.dat'; Expected = $null }
        @{ Value = '\\EXCH01\D$\DB\DB01.edb'; Expected = $null }
    ) {
        $problem = $null
        [ExchangeLogReport.SizeProbe]::CheckDatabaseFile($Value, [ref]$problem) | Should -BeExactly $Expected
    }

    It 'reads a database with no log folder, or a log folder that cannot be read, and leaves the space of the logs empty' {
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 900)
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB02.edb' -Length 800)
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB03.edb' -Length 700)
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @(
                (& $script:Database 'DB01' 'D:\DB\DB01.edb' ''), (& $script:Database 'DB02' 'D:\DB\DB02.edb' 'D:\NoSuchLogs'), (& $script:Database 'DB03' 'D:\DB\DB03.edb' '\\EXCH01\D$\Logs')))
        $run.Databases | Should -Be 3
        $rows = Get-DatabaseRow $script:Store
        foreach ($row in $rows) { $row[4] | Should -Not -BeNullOrEmpty; $row[6] | Should -BeNullOrEmpty; $row[7] | Should -BeNullOrEmpty }
    }

    It 'says in one warning for the server which databases were not measured and why, and keeps the others' {
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 10)
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @(
                (& $script:Database 'DB01' 'D:\DB\DB01.edb'), (& $script:Database 'DB02' 'D:\DB\DB02.edb'), (& $script:Database 'DB03' 'D:\Nowhere\DB03.edb'),
                (& $script:Database 'DB04' 'D:\DB\DB04.edb'), (& $script:Database 'DB05' 'D:\DB\DB05.edb')))
        $run.Databases | Should -Be 1
        $run.Messages.Count | Should -Be 1
        $run.Messages[0] | Should -BeExactly 'WARN|EXCH01: 4 database(s) were not measured: DB02 (NotFound), DB03 (NotFound), DB04 (NotFound), ....'
    }

    It 'refuses a name that is not a name of a database, and keeps no path in the table' {
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 10)
        $long = 'N' * 65
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @((& $script:Database $long 'D:\DB\DB01.edb'), (& $script:Database "DB`r`n02" 'D:\DB\DB01.edb'), (& $script:Database '  ' 'D:\DB\DB01.edb')))
        $run.Databases | Should -Be 0
        (Get-DatabaseRow $script:Store).Count | Should -Be 0
    }

    It 'measures at most 100 databases of a server, the first by name, and says how many were left out' {
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'x.edb' -Length 1)
        $many = foreach ($i in 1..105) { & $script:Database ('DB{0:000}' -f $i) 'D:\DB\x.edb' }
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @($many))
        $run.Databases | Should -Be 100
        $run.Messages.Count | Should -Be 1
        $run.Messages[0] | Should -BeExactly 'WARN|EXCH01: 5 database(s) beyond the first 100 are not measured.'
        $names = @((Get-DatabaseRow $script:Store) | ForEach-Object { $_[2] })
        $names[0] | Should -BeExactly 'DB001'
        $names[99] | Should -BeExactly 'DB100'
        $names | Should -Not -Contain 'DB101'
    }

    It 'reads the databases and the queue database of a server together, each under its own switch' {
        [void](New-ShareFile -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 600)
        [void](New-ShareFile -Length 1200)
        $request = & $script:DatabaseRequest 'EXCH01' @(, (& $script:Database 'DB01' 'D:\DB\DB01.edb')) $true 'D:\Exchange\Queue'
        $run = Invoke-Databases $script:Store @($request)
        $run.QueueServers | Should -Be 1
        $run.Databases | Should -Be 1
        $run.Rows | Should -Be 2
        $request.Queue = $false
        $run = Invoke-Databases $script:Store @($request) ($script:Now + $script:Day)
        $run.QueueServers | Should -Be 0
        $run.Databases | Should -Be 1
        $request.DatabaseSizes = $false
        $before = $script:AskedField.GetValue($null)
        $run = Invoke-Databases $script:Store @($request) ($script:Now + 2 * $script:Day)
        $script:AskedField.GetValue($null) | Should -Be $before
        $run.Rows | Should -Be 0
    }

    It 'reads the volume once for the databases that are on it and stores the same figures and the same key for each' {
        foreach ($name in 'DB01', 'DB02') {
            $directory = Join-Path $script:Share "EXCH01\D\Databases\$name"
            [void][IO.Directory]::CreateDirectory($directory)
            $stream = [IO.File]::Create((Join-Path $directory "$name.edb")); try { $stream.SetLength(1000) } finally { $stream.Dispose() }
        }
        $request = & $script:DatabaseRequest 'EXCH01' @((& $script:Database 'DB01' 'D:\Databases\DB01\DB01.edb' 'D:\Databases\DB01'), (& $script:Database 'DB02' 'D:\Databases\DB02\DB02.edb' 'D:\Databases\DB02'))
        $run = Invoke-Databases $script:Store @($request)
        $run.Databases | Should -Be 2
        $rows = @($script:Store.Query('SELECT database, volume_free, volume_total, volume_key FROM database_size_day ORDER BY database', $null).Rows | ForEach-Object { , @($_) })
        $rows[0][3] | Should -Not -BeNullOrEmpty
        $rows[0][3] | Should -Be $rows[1][3]
        $rows[0][1] | Should -Be $rows[1][1]
        $rows[0][2] | Should -Be $rows[1][2]
    }

    It 'stores the key of the volume of the queue database with its free space' {
        [void](New-ShareFile -Length 500)
        [void](Invoke-Sizes $script:Store @(, @('EXCH01', 'D:\Exchange\Queue\mail.que')))
        $row = @($script:Store.Query('SELECT volume_free, volume_total, volume_key FROM size_hour', $null).Rows | ForEach-Object { , @($_) })[0]
        $row[2] | Should -Not -BeNullOrEmpty
        $row[1] | Should -BeGreaterThan 0
    }

    It 'follows a mount point or a junction for the folder of a database' {
        $target = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($target)
        $stream = [IO.File]::Create((Join-Path $target 'DB01.edb')); try { $stream.SetLength(4321) } finally { $stream.Dispose() }
        $parent = Join-Path $script:Share 'EXCH01\D\Volumes'
        [void][IO.Directory]::CreateDirectory($parent)
        [void](New-Item -ItemType Junction -Path (Join-Path $parent 'DB01') -Target $target)
        $run = Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @(, (& $script:Database 'DB01' 'D:\Volumes\DB01\DB01.edb' 'D:\Volumes\DB01')))
        $run.Databases | Should -Be 1
        $row = (Get-DatabaseRow $script:Store)[0]
        $row[3] | Should -Be 4321
        $row[5] | Should -Be ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($target))).TotalSize
    }
}

Describe 'The collection of the size of the databases by the host' {
    BeforeAll {
        $script:NewSettings = {
            param([hashtable]$Sources = @{})
            $data = @{ Servers = @(@{ Name = 'EXCH01' }, @{ Name = 'EDGE01'; Role = 'Edge' }); Sources = $Sources; Noise = @{}; Collection = @{}; Storage = @{}; Report = @{}; Logging = @{} }
            ConvertTo-ExlSettings -Data $data -Root $script:Root
        }
    }
    BeforeEach { Reset-Share; $script:Store = New-SizeStore }
    AfterEach { $script:Store.Dispose() }

    It 'is on by default, a source of any server function, and read in any letter case' {
        $settings = & $script:NewSettings
        $settings.Sources.DatabaseSize | Should -BeTrue
        $row = Get-ExlSourceCatalogue | Where-Object Key -eq 'DatabaseSize'
        $row.Entry | Should -Be 'Source'
        $row.Function | Should -Be 'Both'
        $row.Default | Should -BeTrue
        @($row.Kinds).Count | Should -Be 0
        (& $script:NewSettings @{ DATABASESIZE = $false }).Sources.DatabaseSize | Should -BeFalse
        (& $script:NewSettings @{ databasesize = $true }).Sources.DatabaseSize | Should -BeTrue
    }

    It 'reads the databases of a Mailbox server, not an Edge Transport server, and nothing when both switches are off' {
        [void](New-ShareFile -Server 'EXCH01' -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 4096)
        [void](New-ShareFile -Server 'EDGE01' -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 4096)
        $settings = & $script:NewSettings @{ QueueDatabaseSize = $false }
        foreach ($server in $settings.Servers) { $server.Databases = @([pscustomobject]@{ Name = 'DB01'; Edb = 'D:\DB\DB01.edb'; Logs = '' }) }
        $result = Invoke-ExlSizeCollection -Store $script:Store -Settings $settings -NowMs $script:Now 6>$null
        $result.Databases | Should -Be 1
        $result.Queue | Should -Be 0
        @((Get-DatabaseRow $script:Store) | ForEach-Object { $_[1] }) | Should -Be @('EXCH01')
        $off = & $script:NewSettings @{ QueueDatabaseSize = $false; DatabaseSize = $false }
        foreach ($server in $off.Servers) { $server.Databases = @([pscustomobject]@{ Name = 'DB02'; Edb = 'D:\DB\DB01.edb'; Logs = '' }) }
        $before = $script:AskedField.GetValue($null)
        $result = Invoke-ExlSizeCollection -Store $script:Store -Settings $off -NowMs ($script:Now + 86400000) 6>$null
        $result.Databases | Should -Be 0
        $script:AskedField.GetValue($null) | Should -Be $before
    }

    It 'takes the databases of a server from what -Mode Discover recorded and has none before' {
        $none = & $script:Module { Resolve-ExlServerPaths -Name 'EXCH01' -Sources @{ IisSite = 'W3SVC1'; IisBackEndSite = 'W3SVC2' } }
        @($none.Databases).Count | Should -Be 0
        $discovered = @{ Databases = @(@{ Name = 'DB01'; Edb = 'D:\DB\DB01.edb'; Logs = 'D:\DB' }, @{ Name = 'DB02'; Edb = 'D:\DB\DB02.edb' }, 'not a database', @{ Name = 'NoFile' }) }
        $known = & $script:Module { param($d) Resolve-ExlServerPaths -Name 'EXCH01' -Discovered $d -Sources @{ IisSite = 'W3SVC1'; IisBackEndSite = 'W3SVC2' } } $discovered
        @($known.Databases).Count | Should -Be 2
        $known.Databases[0].Name | Should -BeExactly 'DB01'
        $known.Databases[0].Logs | Should -BeExactly 'D:\DB'
        $known.Databases[1].Logs | Should -BeExactly ''
    }

    It 'shows one Status line for the databases: how many, on how many servers, the day and the least free space, or that none was read, or that the source is off' {
        $settings = & $script:NewSettings
        $none = & { & $script:Module { param($s, $c) Show-ExlDatabaseStatus -Store $s -Settings $c } $script:Store $settings } 6>&1 | Out-String
        $none | Should -Match 'Database size: nothing read yet'
        [void](New-ShareFile -Server 'EXCH01' -Drive 'D' -Folder 'DB' -Name 'DB01.edb' -Length 100)
        [void](New-ShareFile -Server 'EXCH01' -Drive 'D' -Folder 'DB' -Name 'DB02.edb' -Length 100)
        [void](Invoke-Databases $script:Store @(& $script:DatabaseRequest 'EXCH01' @((& $script:Database 'DB01' 'D:\DB\DB01.edb'), (& $script:Database 'DB02' 'D:\DB\DB02.edb'))))
        $text = & { & $script:Module { param($s, $c) Show-ExlDatabaseStatus -Store $s -Settings $c } $script:Store $settings } 6>&1 | Out-String
        $text | Should -Match 'Database size: 2 databases on 1 server, last reading 2026-12-02, least free space [0-9.]+ %'
        $off = & $script:NewSettings @{ DatabaseSize = $false }
        $line = & { & $script:Module { param($s, $c) Show-ExlDatabaseStatus -Store $s -Settings $c } $script:Store $off } 6>&1 | Out-String
        $line | Should -Match 'Database size: not collected \(Sources\.DatabaseSize is off\)'
    }

    It 'has the threshold of the low free space in the configuration, 15 by default, from 1 to 90, in any letter case' {
        $settings = & $script:NewSettings
        $settings.Report.DatabaseLowFreeSpacePercent | Should -Be 15
        $custom = { param([string]$Report) ConvertTo-ExlSettings -Data @{ Servers = @(@{ Name = 'EXCH01' }); Sources = @{}; Noise = @{}; Collection = @{}; Storage = @{}; Report = (Invoke-Expression "@{ $Report }"); Logging = @{} } -Root $script:Root }
        (& $custom 'DatabaseLowFreeSpacePercent = 1').Report.DatabaseLowFreeSpacePercent | Should -Be 1
        (& $custom 'databaselowfreespacepercent = 90').Report.DatabaseLowFreeSpacePercent | Should -Be 90
        (& $custom 'DATABASELOWFREESPACEPERCENT = 25').Report.DatabaseLowFreeSpacePercent | Should -Be 25
        foreach ($bad in '0', '91', "'fifteen'", '$true', '-5', '15.5') {
            { & $custom "DatabaseLowFreeSpacePercent = $bad" } | Should -Throw '*Report.DatabaseLowFreeSpacePercent must be a whole number between 1 and 90*'
        }
        $report = & $script:Module { param($s) Get-ExlReportOption -Settings $s } (& $custom 'DatabaseLowFreeSpacePercent = 30')
        $report['DatabaseLowFreeSpacePercent'] | Should -Be 30
    }
}
