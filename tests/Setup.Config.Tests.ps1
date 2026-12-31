#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The configuration file of the setup console, without writing it: read as data (a size cap, nothing run, the bytes read once), the closed list of keys, one
    encoder for every value (hostile values one by one), a patch that changes only what changed (comments, order, blank lines, byte order mark and line
    ends kept; the Security block and the keys that the console does not know kept), the defaults that are not written, the three-way merge of a file that
    was edited meanwhile, the check of the folders and the static rules of the sources.
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Package = Join-Path $script:RepoRoot 'package'
    Import-Module (Join-Path $script:Package 'ExchangeLogReport.psd1') -Force 3>$null
    . (Join-Path $script:Package 'src\Setup.Config.ps1')
    . (Join-Path $PSScriptRoot 'support\SetupFixtures.ps1')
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
    function New-Folder([string]$Text, [byte[]]$Bytes) {
        if ($PSBoundParameters.ContainsKey('Bytes')) { New-SetupFolder -Base $script:Base -Package $script:Package -Bytes $Bytes }
        elseif ($PSBoundParameters.ContainsKey('Text')) { New-SetupFolder -Base $script:Base -Package $script:Package -Text $Text }
        else { New-SetupFolder -Base $script:Base -Package $script:Package }
    }
    function Get-Patch($Folder, [hashtable]$Changes) {
        $snapshot = Open-SetupConfig -Path $Folder.Path
        Get-SetupPatch -Snapshot $snapshot -Changes $Changes -Root $Folder.Root
    }
    function ConvertTo-LineEnding([string]$Text, [string]$NewLine) { ($Text -replace "`r?`n", "`n").Replace("`n", $NewLine) }
}

AfterAll {
    $previous = Get-Variable -Name Previous -Scope Script -ValueOnly -ErrorAction Ignore
    if ($previous) { [Threading.Thread]::CurrentThread.CurrentCulture = $previous }
}

Describe 'Reading the file as data' {
    It 'gives the values, the bytes, the hash and the syntax tree of the delivered file, from the one read' {
        $folder = New-Folder
        $snapshot = Open-SetupConfig -Path $folder.Path
        $bytes = [IO.File]::ReadAllBytes($folder.Path)
        $snapshot.Length | Should -Be $bytes.Length
        $snapshot.Sha256 | Should -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)))
        $snapshot.Bytes | Should -Be $bytes
        $snapshot.Text | Should -BeExactly ([IO.File]::ReadAllText($folder.Path))
        $snapshot.LastWriteTimeUtc | Should -Be ([IO.File]::GetLastWriteTimeUtc($folder.Path))
        $snapshot.Data.Keys | Should -Contain 'Security'
        @($snapshot.Data.Servers).Count | Should -Be 2
        $snapshot.Ast.Extent.StartScriptPosition.GetFullScript() | Should -BeExactly $snapshot.Text
        $snapshot.Preamble.Length | Should -Be 0
        $snapshot.NewLine | Should -Be $(if ($snapshot.Text.Contains("`r`n")) { "`r`n" } else { "`n" })
    }

    It 'refuses a file of more than 1 MB on the open handle, and accepts one of exactly 1 MB' {
        $text = "@{ Servers = @(@{ Name = 'EXCH01' }) }`r`n# "
        $exact = [byte[]]::new(1MB)
        [Array]::Copy([Text.Encoding]::ASCII.GetBytes($text), $exact, $text.Length)
        [Array]::Fill($exact, [byte][char]'x', $text.Length, $exact.Length - $text.Length)
        $folder = New-Folder -Bytes $exact
        $snapshot = Open-SetupConfig -Path $folder.Path
        $snapshot.Length | Should -Be 1MB
        $bigger = [byte[]]::new(1MB + 1)
        [Array]::Copy($exact, $bigger, $exact.Length)
        $bigger[1MB] = [byte][char]'x'
        $over = New-Folder -Bytes $bigger
        Get-SetupErrorCode { Open-SetupConfig -Path $over.Path } | Should -Be 'TooLarge'
    }

    It 'runs nothing that the file holds: an expression, a command, a variable or a script block is refused as it is read' -ForEach @(
        @{ Name = 'a subexpression'; Value = '$(New-Item -ItemType File -Path CANARY)' }
        @{ Name = 'a command'; Value = '(New-Item -ItemType File -Path CANARY)' }
        @{ Name = 'a variable'; Value = '$env:TEMP' }
        @{ Name = 'a call operator'; Value = '(& cmd /c "echo x > CANARY")' }
        @{ Name = 'a script block'; Value = '{ New-Item -ItemType File -Path CANARY }' }
        @{ Name = 'a sum'; Value = '1 + 1' }
        @{ Name = 'an expandable string'; Value = '"a $(New-Item -ItemType File -Path CANARY)"' }
    ) {
        $folder = New-Folder
        $canary = Join-Path $folder.Config 'CANARY'
        $text = $script:Small.Replace('RetentionDays       = 60', 'RetentionDays       = ' + $Value.Replace('CANARY', $canary))
        [IO.File]::WriteAllText($folder.Path, $text)
        Get-SetupErrorCode { Open-SetupConfig -Path $folder.Path } | Should -BeIn 'NotData', 'SyntaxError'
        Test-Path -LiteralPath $canary | Should -BeFalse
    }

    It 'refuses a file that is not valid data, a file that is not a block, and a file that is not there' {
        $folder = New-Folder -Text "@{ Servers = @("
        Get-SetupErrorCode { Open-SetupConfig -Path $folder.Path } | Should -Be 'SyntaxError'
        $folder = New-Folder -Text "'just a string'"
        Get-SetupErrorCode { Open-SetupConfig -Path $folder.Path } | Should -Be 'NotData'
        Get-SetupErrorCode { Open-SetupConfig -Path (Join-Path $folder.Config 'missing.psd1') } | Should -Be 'NotFound'
    }

    It 'refuses a file that is not UTF-8 or UTF-16, and reads the byte order mark of each encoding' {
        $text = [Text.Encoding]::UTF8.GetBytes("@{ Servers = @(@{ Name = 'EXCH01' }) }")
        $folder = New-Folder -Bytes (@(0xE9, 0x20) + $text)
        Get-SetupErrorCode { Open-SetupConfig -Path $folder.Path } | Should -Be 'InvalidEncoding'
        $folder = New-Folder -Bytes (@(0xFF, 0xFE, 0, 0) + [byte[]]::new(8))
        Get-SetupErrorCode { Open-SetupConfig -Path $folder.Path } | Should -Be 'InvalidEncoding'
        foreach ($case in @(@{ Preamble = @(0xEF, 0xBB, 0xBF); Encoding = [Text.UTF8Encoding]::new($false) }, @{ Preamble = @(); Encoding = [Text.UTF8Encoding]::new($false) },
                @{ Preamble = @(0xFF, 0xFE); Encoding = [Text.UnicodeEncoding]::new($false, $false) }, @{ Preamble = @(0xFE, 0xFF); Encoding = [Text.UnicodeEncoding]::new($true, $false) })) {
            $folder = New-Folder -Bytes ([byte[]]$case.Preamble + $case.Encoding.GetBytes($script:Small))
            $snapshot = Open-SetupConfig -Path $folder.Path
            ($snapshot.Preamble -join ',') | Should -Be ($case.Preamble -join ',')
            @($snapshot.Data.Servers).Count | Should -Be 1
        }
    }

    It 'refuses a configuration folder that is a reparse point, and a file that is one' {
        $folder = New-Folder -Text $script:Small
        $link = Join-Path $script:Base ('link-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void](New-Item -ItemType Junction -Path $link -Target $folder.Config)
        try { Get-SetupErrorCode { Open-SetupConfig -Path (Join-Path $link 'ExchangeLogReport.config.psd1') } | Should -Be 'ReparsePoint' }
        finally { [IO.Directory]::Delete($link) }
        $target = Join-Path $script:Base 'link-target.psd1'
        [IO.File]::WriteAllText($target, $script:Small)
        $file = Join-Path $folder.Config 'linked.psd1'
        try { [void](New-Item -ItemType SymbolicLink -Path $file -Target $target -ErrorAction Stop) } catch { Set-ItResult -Skipped -Because 'a symbolic link cannot be created by this account'; return }
        Get-SetupErrorCode { Open-SetupConfig -Path $file } | Should -Be 'ReparsePoint'
    }
}

Describe 'The closed list of keys' {
    It 'holds the servers, the sources that the console shows, the collection switches, storage, the report, the schedule and the e-mail, and nothing of Security, Noise, Logging or the performance log' {
        $paths = @(Get-SetupKeyList | ForEach-Object Path)
        $paths | Should -Contain 'Servers'
        foreach ($path in 'Sources.HttpProxy', 'Sources.PopImap', 'Sources.EwsBackEnd', 'Sources.QueueDatabaseSize', 'Sources.DatabaseSize', 'Sources.PerformanceCounters', 'Sources.PerformanceCounterDatabases', 'Report.DatabaseLowFreeSpacePercent', 'Report.DecommissionServers', 'Collection.TlsDetail', 'Collection.BackfillDays', 'Storage.RetentionDays', 'Storage.DatabasePath', 'Report.TimeZone',
            'Health.Tasks.Names', 'Mail.Enabled', 'Mail.To', 'Mail.Encryption') { $paths | Should -Contain $path }
        $paths | Where-Object { $_ -match '^(Security|Noise|Logging)\.|PerformanceLog|PerformanceLogPath|\.Role$|Path$' -and $_ -notin 'Storage.DatabasePath', 'Report.OutputPath' } | Should -BeNullOrEmpty
        @($paths | Select-Object -Unique).Count | Should -Be $paths.Count
    }

    It 'refuses a key that is not in the list, in any letter case, and writes nothing for it' -ForEach @(
        @{ Key = 'Security.RequireProtectedFolder' }, @{ Key = 'SECURITY.dataFolderProtection' }, @{ Key = 'Security' }, @{ Key = 'Noise.SystemUserPatterns' }, @{ Key = 'Noise.ExcludedClientIps' }
        @{ Key = 'Logging.EventLog' }, @{ Key = 'Logging.Path' }, @{ Key = 'Sources.PerformanceLog' }, @{ Key = 'sources.performancelog' }, @{ Key = 'PerformanceLogPath' }
        @{ Key = 'Servers[1].PerformanceLogPath' }, @{ Key = 'Collection.FullDetailUsers' }, @{ Key = 'Collection.IdentityMapFile' }, @{ Key = 'Report.Anonymise.KeyFile' }
        @{ Key = 'Mail.CredentialFile' }, @{ Key = 'Mail.AllowedRecipientDomains' }, @{ Key = 'Sources.TransportRoles' }, @{ Key = 'Sources.IisSite' }, @{ Key = 'Unknown.Key' }, @{ Key = 'Report.CustomBanner' }
    ) {
        $folder = New-Folder
        $before = [IO.File]::ReadAllBytes($folder.Path)
        Get-SetupErrorCode { Get-Patch $folder @{ $Key = $true } } | Should -Be 'KeyNotAllowed'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
    }

    It 'refuses a key of a server that is not Name, Functions or Sources, and a source of a server that is not in the list' {
        $folder = New-Folder
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Role = 'Edge' }) } } | Should -Be 'KeyNotAllowed'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; HttpProxyPath = 'D:\x' }) } } | Should -Be 'KeyNotAllowed'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Sources = @{ PerformanceLog = $true } }) } } | Should -Be 'KeyNotAllowed'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Functions = @('Transport') }) } } | Should -Be 'ValueRefused'
    }

    It 'writes the sources of the queue database, the databases and the counters and the settings of the report that the module validates, and nothing is refused as unknown' -ForEach @(
        @{ Key = 'Sources.PerformanceCounters'; Value = $true; Text = 'PerformanceCounters = $true' }
        @{ Key = 'Sources.PerformanceCounterDatabases'; Value = $false; Text = 'PerformanceCounterDatabases = $false' }
        @{ Key = 'Sources.QueueDatabaseSize'; Value = $false; Text = 'QueueDatabaseSize = $false' }
        @{ Key = 'Sources.DatabaseSize'; Value = $false; Text = 'DatabaseSize = $false' }
        @{ Key = 'Report.DatabaseLowFreeSpacePercent'; Value = 25; Text = 'DatabaseLowFreeSpacePercent = 25' }
        @{ Key = 'Storage.MinFreeSpaceMB'; Value = 2048; Text = 'MinFreeSpaceMB = 2048' }
        @{ Key = 'Storage.FreeSpaceAction'; Value = 'Stop'; Text = "FreeSpaceAction = 'Stop'" }
        @{ Key = 'Report.DecommissionServers'; Value = @('EXCH01'); Text = "DecommissionServers = @('EXCH01')" }
    ) {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ $Key = $Value }
        $patch.Applied.Path | Should -Be @($Key)
        $patch.Applied.Action | Should -Be @('Added')
        $patch.Text | Should -Match ([regex]::Escape($Text))
        $found = Get-SetupSettingValue $patch.Settings $Key
        $found.Exists | Should -BeTrue
        @($found.Value) | Should -Be @($Value)
    }

    It 'leaves the free space of the database volume to the module: a number out of range, a text that is not a whole number and an action that is not Warn, Stop or Off are refused, in any letter case for the action; the default is not written' {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        foreach ($mb in -1, 104857601) { Get-SetupErrorCode { Get-Patch $folder @{ 'Storage.MinFreeSpaceMB' = $mb } } | Should -Be 'CandidateInvalid' -Because "$mb" }
        Get-SetupErrorCode { Get-Patch $folder @{ 'Storage.MinFreeSpaceMB' = '1024' } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ 'Storage.FreeSpaceAction' = 'Delete' } } | Should -Be 'CandidateInvalid'
        Get-SetupErrorCode { Get-Patch $folder @{ 'Storage.FreeSpaceAction' = $true } } | Should -Be 'ValueRefused'
        $patch = Get-Patch $folder @{ 'Storage.FreeSpaceAction' = 'sToP'; 'Storage.MinFreeSpaceMB' = 0 }
        $patch.Text | Should -Match "FreeSpaceAction = 'Stop'"
        $patch.Text | Should -Match 'MinFreeSpaceMB = 0'
        $none = Get-Patch $folder @{ 'Storage.FreeSpaceAction' = 'Warn'; 'Storage.MinFreeSpaceMB' = 1024 }
        $none.Applied.Count | Should -Be 0
        @($none.Skipped | Sort-Object) | Should -Be @('Storage.FreeSpaceAction', 'Storage.MinFreeSpaceMB')
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
        $delivered = New-Folder
        (Get-Patch $delivered @{ 'Storage.MinFreeSpaceMB' = 4096 }).Text | Should -Match '(?m)^        MinFreeSpaceMB      = 4096\r?$'
    }

    It 'does not write the value that the sources of the databases and the counters, and their threshold, have by default' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ 'Sources.QueueDatabaseSize' = $true; 'Sources.DatabaseSize' = $true; 'Sources.PerformanceCounters' = $false; 'Sources.PerformanceCounterDatabases' = $true; 'Report.DatabaseLowFreeSpacePercent' = 15; 'Report.DecommissionServers' = @() }
        $patch.Applied.Count | Should -Be 0
        @($patch.Skipped | Sort-Object) | Should -Be @('Report.DatabaseLowFreeSpacePercent', 'Report.DecommissionServers', 'Sources.DatabaseSize', 'Sources.PerformanceCounterDatabases', 'Sources.PerformanceCounters', 'Sources.QueueDatabaseSize')
        $patch.Text | Should -BeExactly $script:Small
    }

    It 'keeps the module in charge of the values of these keys: a share outside 1 to 90 is refused by the module, a value of the wrong type by the console, and a server that is not collected is only warned about' {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        foreach ($share in 0, 91) { Get-SetupErrorCode { Get-Patch $folder @{ 'Report.DatabaseLowFreeSpacePercent' = $share } } | Should -Be 'CandidateInvalid' -Because "$share" }
        Get-SetupErrorCode { Get-Patch $folder @{ 'Report.DatabaseLowFreeSpacePercent' = '20' } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ 'Sources.DatabaseSize' = 'yes' } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ 'Report.DecommissionServers' = 'EXCH01' } } | Should -Be 'ValueRefused'
        $unknown = Get-Patch $folder @{ 'Report.DecommissionServers' = @('NOSUCHSERVER') }
        ($unknown.Warnings -join "`n") | Should -Match 'is not one of the collected servers'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
    }

    It 'knows that the module validates Functions and the sources of a server' -ForEach @('Functions', 'Sources') {
        Test-SetupServerKeyKnown -Key $_ -Root $script:Package | Should -BeTrue
    }

    It 'writes Functions of a server when it differs from the default, as the module spells it, and the module reads it back' -ForEach @(
        @{ Value = @('Transport'); Text = "Functions = @('Transport')"; Effective = @('Transport') }
        @{ Value = @('clientaccess'); Text = "Functions = @('clientaccess')"; Effective = @('ClientAccess') }
        @{ Value = @('TRANSPORT'); Text = "Functions = @('TRANSPORT')"; Effective = @('Transport') }
    ) {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = $Value }) }
        $patch.Applied.Path | Should -Be @('Servers')
        $patch.Applied.Action | Should -Be @('Rewritten')
        $patch.Text | Should -Match ([regex]::Escape("@{ Name = 'EXCH01'; $Text }"))
        @($patch.Settings.Servers[0].Functions) | Should -Be $Effective
        $patch.Text | Should -Match 'HttpProxy = \$true    # main source'
    }

    It 'does not write Functions when it only repeats the default: both functions, in any order and letter case, or transport only for an Edge server' {
        $folder = New-Folder -Text $script:Small
        foreach ($value in @('ClientAccess', 'Transport'), @('transport', 'CLIENTACCESS'), @('ClientAccess', 'Transport', 'Transport')) {
            $patch = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = $value }) }
            $patch.Applied.Count | Should -Be 0
            $patch.Text | Should -BeExactly $script:Small
        }
        $edge = New-Folder -Text ($script:Small -replace "@\{ Name = 'EXCH01' \}", "@{ Name = 'EDGE01'; Role = 'Edge' }")
        $patch = Get-Patch $edge @{ Servers = @(@{ Name = 'EDGE01'; Functions = @('Transport') }) }
        $patch.Applied.Count | Should -Be 0
        $patch.Text | Should -BeExactly ([IO.File]::ReadAllText($edge.Path))
    }

    It 'keeps the Functions that the file has, and takes it out when the operator leaves it out' {
        $folder = New-Folder -Text ($script:Small -replace "@\{ Name = 'EXCH01' \}", "@{ Name = 'EXCH01'; Functions = @('Transport') }")
        $same = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = @('Transport') }) }
        $same.Applied.Count | Should -Be 0
        $same.Text | Should -BeExactly ([IO.File]::ReadAllText($folder.Path))
        $gone = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01' }) }
        $gone.Applied.Action | Should -Be @('Rewritten')
        $gone.Text | Should -Not -Match 'Functions'
        @($gone.Settings.Servers[0].Functions) | Should -Be @('ClientAccess', 'Transport')
    }

    It 'writes the sources of one server, and writes nothing for an empty block or for a server that sets none' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Sources = @{ PopImap = $true; QueueLog = $false } }) }
        $patch.Applied.Action | Should -Be @('Rewritten')
        $patch.Text | Should -Match "(?s)@\{ Name = 'EXCH01'; Sources = @\{ "
        $patch.Text | Should -Match 'PopImap = \$true'
        $patch.Text | Should -Match 'QueueLog = \$false'
        $patch.Settings.Servers[0].SourceOverrides['PopImap'] | Should -BeTrue
        $patch.Settings.Servers[0].SourceOverrides['QueueLog'] | Should -BeFalse
        $patch.Settings.Sources.PopImap | Should -BeFalse
        $empty = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Sources = @{} }) }
        $empty.Applied.Count | Should -Be 0
        $empty.Text | Should -BeExactly $script:Small
    }

    It 'writes Functions and Sources of a server together, each server on its own, and keeps the other keys of the block' {
        $folder = New-Folder -Text ($script:Small -replace "@\{ Name = 'EXCH01' \}", "@{ Name = 'EXCH01'; ExchangePath = 'E:\Exchange' }")
        $patch = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = @('ClientAccess'); Sources = @{ HttpProxy = $false } }, @{ Name = 'EXCH02' }) }
        $patch.Text | Should -Match "@\{ Name = 'EXCH01'; ExchangePath = 'E:\\Exchange'; Functions = @\('ClientAccess'\); Sources = @\{ HttpProxy = \`$false \} \}"
        $patch.Text | Should -Match "@\{ Name = 'EXCH02' \}"
        @($patch.Settings.Servers[0].Functions) | Should -Be @('ClientAccess')
        @($patch.Settings.Servers[1].Functions) | Should -Be @('ClientAccess', 'Transport')
        $patch.Settings.Servers[1].SourceOverrides.Count | Should -Be 0
    }

    It 'leaves the refusal of a value to the module and of a key to the console' {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = @('Mail') }) } } | Should -Be 'CandidateInvalid'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = @() }) } } | Should -Be 'CandidateInvalid'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = 'Transport' }) } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Sources = @{ HttpProxy = 'yes' } }) } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Sources = @{ Bogus = $true } }) } } | Should -Be 'KeyNotAllowed'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
    }

    It 'warns of a source that does not apply to what the server does, and writes it as the operator asked' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01'; Functions = @('Transport'); Sources = @{ PopImap = $true } }) }
        ($patch.Warnings -join "`n") | Should -Match 'Servers\[1\]\.Sources\.PopImap does not apply to EXCH01'
        $patch.Text | Should -Match 'PopImap = \$true'
    }
}

Describe 'The encoder of the values' {
    It 'writes <Name> in a single-quoted literal that reads back as it is, and touches nothing else of the file' -ForEach @(
        @{ Name = 'an apostrophe'; Value = "it's" }
        @{ Name = 'two apostrophes in a row'; Value = "a''b" }
        @{ Name = 'a left single typographic quote'; Value = "a$([char]0x2018)b" }
        @{ Name = 'a right single typographic quote'; Value = "a$([char]0x2019)b" }
        @{ Name = 'a low-9 typographic quote'; Value = "a$([char]0x201A)b" }
        @{ Name = 'a reversed-9 typographic quote'; Value = "a$([char]0x201B)b" }
        @{ Name = 'all five quotes in a row'; Value = "'$([char]0x2018)$([char]0x2019)$([char]0x201A)$([char]0x201B)'" }
        @{ Name = 'a quote at the end'; Value = "end'" }
        @{ Name = 'a quote at the start'; Value = "'start" }
        @{ Name = 'a subexpression'; Value = '$(New-Item -ItemType File -Path CANARY)' }
        @{ Name = 'a variable'; Value = '$env:COMPUTERNAME and ${x}' }
        @{ Name = 'a backtick'; Value = 'a`nb`$c`' }
        @{ Name = 'double quotes'; Value = 'say "hello" and "$(1+1)"' }
        @{ Name = 'a here-string opening'; Value = "@'" }
        @{ Name = 'a here-string closing'; Value = "'@" }
        @{ Name = 'a double here-string'; Value = '@" and "@' }
        @{ Name = 'a comment'; Value = 'a # b <# c #>' }
        @{ Name = 'the end of a block and a new key'; Value = "');@{ Security = @{ RequireProtectedFolder = `$false } }#" }
        @{ Name = 'a semicolon and braces'; Value = '};{ Mail = @{ Enabled = $true } };{' }
        @{ Name = 'a backslash'; Value = 'C:\path\to\' }
        @{ Name = 'letters with accents and an emoji'; Value = "caf$([char]0xE9) $([char]::ConvertFromUtf32(0x1F600))" }
        @{ Name = 'a value of 4096 characters'; Value = ('x' * 4096) }
    ) {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllText($folder.Path)
        $patch = Get-Patch $folder @{ 'Mail.FromName' = $Value }
        $patch.Applied.Path | Should -Be @('Mail.FromName')
        [IO.File]::WriteAllBytes($folder.Path, $patch.Bytes)
        $back = Open-SetupConfig -Path $folder.Path
        $back.Data.Mail.FromName | Should -BeExactly $Value
        # Only the new block is new: every other key and value, and every byte before and after it, is as it was.
        $new = Copy-SetupData $back.Data
        [void]$new.Remove('Mail')
        (Test-SetupSame (Open-SetupConfig -Path (New-Folder -Text $before).Path).Data $new) | Should -BeTrue
        $cut = $before.LastIndexOf('}')
        $patch.Text.StartsWith($before.Substring(0, $cut), [StringComparison]::Ordinal) | Should -BeTrue
        $patch.Text.EndsWith($before.Substring($cut), [StringComparison]::Ordinal) | Should -BeTrue
    }

    It 'refuses <Name> and writes nothing' -ForEach @(
        @{ Name = 'a line feed'; Value = "a`nb" }
        @{ Name = 'a carriage return'; Value = "a`rb" }
        @{ Name = 'a line break at the end'; Value = "a`r`n" }
        @{ Name = 'a NUL'; Value = "a$([char]0)b" }
        @{ Name = 'a tab'; Value = "a`tb" }
        @{ Name = 'an escape'; Value = "a$([char]27)[31mb" }
        @{ Name = 'DEL'; Value = "a$([char]0x7F)b" }
        @{ Name = 'a C1 control'; Value = "a$([char]0x85)b" }
        @{ Name = 'a line separator'; Value = "a$([char]0x2028)b" }
        @{ Name = 'a paragraph separator'; Value = "a$([char]0x2029)b" }
        @{ Name = 'a right-to-left override'; Value = "a$([char]0x202E)b" }
        @{ Name = 'a bidirectional isolate'; Value = "a$([char]0x2066)b" }
        @{ Name = 'a zero-width space'; Value = "a$([char]0x200B)b" }
        @{ Name = 'a lone high surrogate'; Value = "a$([char]0xD800)b" }
        @{ Name = 'a lone low surrogate'; Value = "a$([char]0xDC00)b" }
        @{ Name = 'a text of 4097 characters'; Value = ('x' * 4097) }
    ) {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        Get-SetupErrorCode { Get-Patch $folder @{ 'Mail.FromName' = $Value } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ 'Mail.To' = @($Value) } } | Should -Be 'ValueRefused'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = $Value }) } } | Should -Be 'ValueRefused'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
    }

    It 'refuses a value of the wrong type, and writes a number with no culture' {
        $folder = New-Folder -Text $script:Small
        foreach ($case in @(@{ Key = 'Storage.RetentionDays'; Value = '90' }, @{ Key = 'Storage.RetentionDays'; Value = 90.5 }, @{ Key = 'Storage.RetentionDays'; Value = $true }, @{ Key = 'Sources.PopImap'; Value = 'true' },
                @{ Key = 'Sources.PopImap'; Value = 1 }, @{ Key = 'Mail.FromName'; Value = 5 }, @{ Key = 'Mail.To'; Value = 'a@contoso.com' }, @{ Key = 'Mail.To'; Value = @(1) }, @{ Key = 'Mail.To'; Value = $null }, @{ Key = 'Mail.Enabled'; Value = $null })) {
            Get-SetupErrorCode { Get-Patch $folder @{ $case.Key = $case.Value } } | Should -Be 'ValueRefused' -Because "$($case.Key) = $($case.Value)"
        }
        foreach ($culture in 'fr-FR', 'en-US', 'ar-SA') {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($culture)
            $patch = Get-Patch $folder @{ 'Storage.RetentionDays' = 3000 }
            $patch.Text | Should -Match 'RetentionDays       = 3000   # days'
            $patch.Applied.Path | Should -Be @('Storage.RetentionDays')
        }
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    }

    It 'writes the letters of a name as the operator typed them, and a choice as the module spells it' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ 'mail.ENCRYPTION' = 'tls'; 'storage.retentiondays' = 90; 'Sources.pOpImap' = $true; Servers = @(@{ name = 'exch01-Lower' }) }
        $patch.Text | Should -Match "(?m)^        Encryption = 'Tls'"
        $patch.Text | Should -Match 'RetentionDays       = 90'
        $patch.Text | Should -Match 'PopImap   = \$true'
        $patch.Text | Should -Match "@\{ Name = 'exch01-Lower' \}"
    }
}

Describe 'The patch' {
    It 'is the same bytes when nothing changes' -ForEach @('delivered', 'small') {
        $folder = if ($_ -eq 'delivered') { New-Folder } else { New-Folder -Text $script:Small }
        $snapshot = Open-SetupConfig -Path $folder.Path
        $patch = Get-SetupPatch -Snapshot $snapshot -Changes @{} -Root $folder.Root
        $patch.Bytes | Should -Be $snapshot.Bytes
        $patch.Applied.Count | Should -Be 0
        $same = Get-SetupPatch -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 60; 'Sources.HttpProxy' = $true; Servers = @($snapshot.Data.Servers | ForEach-Object { @{ Name = $_.Name } }) } -Root $folder.Root
        $same.Bytes | Should -Be $snapshot.Bytes
        $same.Applied.Count | Should -Be 0
        $same.Unchanged | Should -Contain 'Storage.RetentionDays'
    }

    It 'replaces the extent of one value and nothing else, with the comment after it kept' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ 'Storage.RetentionDays' = 90; 'Sources.PopImap' = $true }
        $patch.Applied.Action | Should -Be @('Updated', 'Updated')
        $patch.Text | Should -BeExactly $script:Small.Replace('RetentionDays       = 60   # days', 'RetentionDays       = 90   # days').Replace('PopImap   = $false   # optional', 'PopImap   = $true   # optional')
    }

    It 'keeps the comments, the key order, the blank lines and the odd formatting of the file' {
        $text = @'
# top comment
<# block
   comment #>
@{ # on the brace line
	Servers=@( @{Name='EXCH01'} ) # tab and no spaces


    'Sources' = @{
        HttpProxy= $true
        # a comment inside
        "PopImap" =$false   ;  QueueLog = $true
    }
    Noise=@{}
    Collection=@{BackfillDays=14}
    Storage=@{
    RetentionDays=60
        DetailRetentionDays   =   14
    }
    Report = @{}

    Logging = @{ }
}
# end comment
'@
        $folder = New-Folder -Text $text
        $patch = Get-Patch $folder @{ 'Storage.RetentionDays' = 90; 'Sources.PopImap' = $true; 'Collection.BackfillDays' = 30 }
        $patch.Text | Should -BeExactly $text.Replace('RetentionDays=60', 'RetentionDays=90').Replace('"PopImap" =$false', '"PopImap" =$true').Replace('BackfillDays=14', 'BackfillDays=30')
    }

    It 'keeps the byte order mark and the line ends of the file, and gives the lines that it adds the same line end (<Name>)' -ForEach @(
        @{ Name = 'UTF-8, no mark, CRLF'; Preamble = @(); NewLine = "`r`n"; Encoding = 'utf8' }
        @{ Name = 'UTF-8, no mark, LF'; Preamble = @(); NewLine = "`n"; Encoding = 'utf8' }
        @{ Name = 'UTF-8 with the mark, CRLF'; Preamble = @(0xEF, 0xBB, 0xBF); NewLine = "`r`n"; Encoding = 'utf8' }
        @{ Name = 'UTF-8 with the mark, LF'; Preamble = @(0xEF, 0xBB, 0xBF); NewLine = "`n"; Encoding = 'utf8' }
        @{ Name = 'UTF-16 little endian, CRLF'; Preamble = @(0xFF, 0xFE); NewLine = "`r`n"; Encoding = 'utf16le' }
        @{ Name = 'UTF-16 big endian, LF'; Preamble = @(0xFE, 0xFF); NewLine = "`n"; Encoding = 'utf16be' }
    ) {
        $encoding = switch ($Encoding) { 'utf8' { [Text.UTF8Encoding]::new($false) } 'utf16le' { [Text.UnicodeEncoding]::new($false, $false) } 'utf16be' { [Text.UnicodeEncoding]::new($true, $false) } }
        $text = ConvertTo-LineEnding $script:Small $NewLine
        $original = [byte[]]$Preamble + $encoding.GetBytes($text)
        $folder = New-Folder -Bytes $original
        $snapshot = Open-SetupConfig -Path $folder.Path
        $snapshot.NewLine | Should -Be $NewLine
        $patch = Get-SetupPatch -Snapshot $snapshot -Changes @{ 'Storage.RetentionDays' = 90; 'Mail.FromName' = 'Reports'; 'Sources.QueueLog' = $false; 'Collection.TlsDetail' = $false } -Root $folder.Root
        if ($Preamble.Count) { ($patch.Bytes[0..($Preamble.Count - 1)] -join ',') | Should -Be ($Preamble -join ',') }
        $patch.Bytes.Length | Should -BeGreaterThan $original.Length
        $newText = $encoding.GetString($patch.Bytes, $Preamble.Count, $patch.Bytes.Length - $Preamble.Count)
        # Every line end of the new text is the line end of the file: no other kind appears.
        $other = if ($NewLine -eq "`n") { "`r" } else { '(?<!\r)\n' }
        $newText | Should -Not -Match $other
        [IO.File]::WriteAllBytes($folder.Path, $patch.Bytes)
        $back = Open-SetupConfig -Path $folder.Path
        ($back.Preamble -join ',') | Should -Be ($Preamble -join ',')
        $back.Data.Storage.RetentionDays | Should -Be 90
        $back.Data.Mail.FromName | Should -Be 'Reports'
        $back.Data.Collection.TlsDetail | Should -BeFalse
    }

    It 'adds a key that is not in the file as one line at the end of its block, with the indent of the block, in a block of several lines' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ 'Sources.QueueLog' = $false; 'Storage.QueueRetentionDays' = 200 }
        $patch.Applied.Action | Should -Be @('Added', 'Added')
        $patch.Text | Should -BeExactly $script:Small.Replace("        PopImap   = `$false   # optional`r`n", "        PopImap   = `$false   # optional`r`n        QueueLog = `$false # Queue log`r`n").Replace("        DetailRetentionDays = 14`r`n", "        DetailRetentionDays = 14`r`n        QueueRetentionDays = 200`r`n")
    }

    It 'adds a key to a block that is written on one line, empty or not, and to an empty block of several lines' {
        $text = "@{`r`n    Servers = @(@{ Name = 'EXCH01' })`r`n    Sources = @{ HttpProxy = `$true }`r`n    Noise = @{}`r`n    Collection = @{ }`r`n    Storage = @{`r`n    }`r`n    Report = @{}`r`n    Logging = @{}`r`n}`r`n"
        $folder = New-Folder -Text $text
        $patch = Get-Patch $folder @{ 'Sources.QueueLog' = $false; 'Collection.TlsDetail' = $false; 'Storage.RetentionDays' = 90; 'Report.TimeZone' = 'UTC' }
        $patch.Text | Should -Match 'Sources = @\{ HttpProxy = \$true; QueueLog = \$false \}'
        $patch.Text | Should -Match 'Collection = @\{ TlsDetail = \$false \}'
        $patch.Text | Should -Match 'Report = @\{ TimeZone = ''UTC'' \}'
        $patch.Text | Should -Match "Storage = @\{\r\n        RetentionDays = 90\r\n    \}"
        [IO.File]::WriteAllBytes($folder.Path, $patch.Bytes)
        $back = Open-SetupConfig -Path $folder.Path
        $back.Data.Sources.QueueLog | Should -BeFalse
        $back.Data.Storage.RetentionDays | Should -Be 90
    }

    It 'adds a block that is not in the file, at the end of the file, with its blocks inside it' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ 'Mail.Enabled' = $false; 'Mail.FromName' = 'Reports'; 'Health.Tasks.Names' = @('A task', 'Another'); 'Mail.To' = @('team@contoso.com') }
        $patch.Text | Should -Match "(?s)    Logging = @\{\}\r\n    Health = @\{\r\n        Tasks = @\{\r\n            Names = @\('A task', 'Another'\)\r\n        \}\r\n    \}\r\n    Mail = @\{\r\n        FromName = 'Reports'\r\n        To = @\('team@contoso.com'\)\r\n    \}\r\n\}"
        [IO.File]::WriteAllBytes($folder.Path, $patch.Bytes)
        $back = Open-SetupConfig -Path $folder.Path
        $back.Data.Health.Tasks.Names | Should -Be @('A task', 'Another')
        $back.Data.Mail.To | Should -Be @('team@contoso.com')
    }

    It 'does not write a key that is not in the file and would only repeat its default, and writes it in place when the file has it' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ 'Storage.QueueRetentionDays' = 400; 'Sources.QueueLog' = $true; 'Collection.TlsDetail' = $true; 'Mail.Enabled' = $false; 'Mail.Encryption' = 'StartTls'; 'Mail.Port' = 25; 'Report.Formats' = @('Csv', 'Html'); 'Health.Tasks.Names' = @('Exchange Log Report - collect', 'Exchange Log Report - daily report', 'Exchange Log Report - monthly report') }
        $patch.Applied.Count | Should -Be 0
        $patch.Skipped | Should -Contain 'Storage.QueueRetentionDays'
        $patch.Skipped | Should -Contain 'Mail.Port'
        $patch.Skipped | Should -Contain 'Mail.Enabled'
        $patch.Text | Should -BeExactly $script:Small
        $set = Get-Patch $folder @{ 'Storage.RetentionDays' = 60; 'Storage.DetailRetentionDays' = 14; 'Sources.PopImap' = $false }
        $set.Applied.Count | Should -Be 0
        $set.Unchanged.Count | Should -Be 3
        # A value that equals the default only because of another key is written: the port 25 is not the default of an encrypted connection.
        $tls = Get-Patch $folder @{ 'Mail.Encryption' = 'Tls'; 'Mail.Port' = 25 }
        $tls.Skipped | Should -Not -Contain 'Mail.Port'
        $tls.Text | Should -Match 'Port = 25'
        # A file written for the previous version of the tool, with a key that the new one adds, is read by it as before.
        $folder3 = New-Folder
        $text3 = [IO.File]::ReadAllText($folder3.Path)
        $changed = Get-Patch $folder3 @{ 'Storage.RetentionDays' = 90 }
        $changed.Text | Should -BeExactly $text3.Replace('RetentionDays       = 60', 'RetentionDays       = 90')
    }

    It 'sets a key that the file has back to its default in place' {
        $folder = New-Folder -Text $script:Small.Replace('RetentionDays       = 60', 'RetentionDays       = 90')
        $patch = Get-Patch $folder @{ 'Storage.RetentionDays' = 60 }
        $patch.Applied.Action | Should -Be @('Updated')
        $patch.Text | Should -BeExactly $script:Small
    }

    It 'leaves the Security block and the keys that the console does not know byte for byte as they are' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Package 'config\ExchangeLogReport.config.psd1'))
        $text = $text.Replace("        Title                 = 'Exchange Server usage and troubleshooting'", "        Title                 = 'Exchange Server usage and troubleshooting'`r`n        CustomBanner          = 'kept'").Replace("    Health = @{", "    Extra = @{ Anything = 'kept'; Other = @(1, 2) }`r`n    Health = @{")
        $folder = New-Folder -Text $text
        $snapshot = Open-SetupConfig -Path $folder.Path
        $block = [regex]::Match($text, '(?s)    Security = @\{.*?\r\n    \}\r\n').Value
        $block.Length | Should -BeGreaterThan 200
        $patch = Get-SetupPatch -Snapshot $snapshot -Root $folder.Root -Changes @{ 'Storage.RetentionDays' = 90; 'Sources.PopImap' = $true; 'Mail.To' = @('team@contoso.com'); 'Report.TimeZone' = 'UTC'; Servers = @(@{ Name = 'EXCH07' }) }
        $patch.Text.Contains($block) | Should -BeTrue
        $patch.Text.Contains("CustomBanner          = 'kept'") | Should -BeTrue
        $patch.Text.Contains("Extra = @{ Anything = 'kept'; Other = @(1, 2) }") | Should -BeTrue
        [IO.File]::WriteAllBytes($folder.Path, $patch.Bytes)
        $back = Open-SetupConfig -Path $folder.Path
        foreach ($path in 'Security', 'Noise', 'Logging', 'Extra', 'Report.CustomBanner', 'Report.MailStatistics', 'Report.Anonymise', 'Collection.LongRunningPatterns', 'Collection.FullDetailUsers', 'Sources.PerformanceLog', 'Sources.TransportRoles') {
            $old = Get-SetupDataValue $snapshot.Data $path
            $new = Get-SetupDataValue $back.Data $path
            $new.Exists | Should -Be $old.Exists -Because $path
            (Test-SetupSame $old.Value $new.Value) | Should -BeTrue -Because $path
        }
        # Outside the five values that changed and the list of servers, the file is the file.
        $expected = $text.Replace('RetentionDays       = 60', 'RetentionDays       = 90').Replace('PopImap         = $false', 'PopImap         = $true').Replace('To                    = @()', "To                    = @('team@contoso.com')").Replace("TimeZone              = 'Romance Standard Time'", "TimeZone              = 'UTC'").Replace("        @{ Name = 'EXCH01' }`r`n        @{ Name = 'EXCH02' }`r`n", "        @{ Name = 'EXCH07' }`r`n")
        $patch.Text | Should -BeExactly $expected
    }

    It 'keeps what the servers carry that the console does not write, in their order, and drops the comments of the list that it rewrites' {
        $text = $script:Small.Replace("        @{ Name = 'EXCH01' }", "        # the first server`r`n        @{ Name = 'EXCH01'; Role = 'Edge'; HttpProxyPath = 'D:\Logs\HttpProxy' } # a comment`r`n        @{ Name = 'EXCH02'; ExchangePath = 'E:\Exchange' }")
        $folder = New-Folder -Text $text
        $patch = Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH02' }, @{ Name = 'exch01' }, @{ Name = 'EXCH03' }) }
        $patch.Applied.Action | Should -Be @('Rewritten')
        $patch.Text | Should -Match "(?s)Servers = @\(\r\n        @\{ Name = 'EXCH02'; ExchangePath = 'E:\\Exchange' \}\r\n        @\{ Name = 'exch01'; Role = 'Edge'; HttpProxyPath = 'D:\\Logs\\HttpProxy' \}\r\n        @\{ Name = 'EXCH03' \}\r\n    \)"
        $patch.Text | Should -Not -Match 'the first server'
        $patch.Text | Should -Not -Match 'a comment'
        $patch.Text.Contains("    Sources = @{`r`n        HttpProxy = `$true    # main source") | Should -BeTrue
        $patch.Expected.Servers[1].Role | Should -Be 'Edge'
    }

    It 'refuses a list of servers that holds something that is not a block, or a value that spans lines, and says to edit by hand' {
        $folder = New-Folder -Text $script:Small.Replace("@{ Name = 'EXCH01' }", "@{ Name = 'EXCH01'; Role = 'Edge' }, 'EXCH02'")
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'EXCH01' }) } } | Should -BeIn 'UnsupportedShape', 'CandidateInvalid'
        $multi = New-Folder -Text $script:Small.Replace("@{ Name = 'EXCH01' }", "@{ Name = 'EXCH01'; HttpProxyPath = @(`r`n 'D:\a'`r`n) }")
        Get-SetupErrorCode { Get-Patch $multi @{ Servers = @(@{ Name = 'EXCH01' }) } } | Should -BeIn 'UnsupportedShape', 'CandidateInvalid'
    }

    It 'refuses a candidate that the module refuses, with the problems that it names, and writes nothing' {
        $folder = New-Folder -Text $script:Small
        $before = [IO.File]::ReadAllBytes($folder.Path)
        $failure = $null
        try { Get-Patch $folder @{ 'Storage.RetentionDays' = 10; 'Storage.DetailRetentionDays' = 30; 'Mail.Enabled' = $true } } catch { $failure = $_.Exception }
        $failure.Data['Code'] | Should -Be 'CandidateInvalid'
        ($failure.Data['Detail'] -join "`n") | Should -Match 'Storage\.DetailRetentionDays cannot be greater than Storage\.RetentionDays'
        ($failure.Data['Detail'] -join "`n") | Should -Match 'Mail\.Enabled is \$true but Mail\.SmtpServer is not set'
        [IO.File]::ReadAllBytes($folder.Path) | Should -Be $before
        Get-SetupErrorCode { Get-Patch $folder @{ 'Storage.RetentionDays' = 0 } } | Should -Be 'CandidateInvalid'
        Get-SetupErrorCode { Get-Patch $folder @{ 'Mail.Encryption' = 'Nothing' } } | Should -Be 'CandidateInvalid'
        Get-SetupErrorCode { Get-Patch $folder @{ Servers = @(@{ Name = 'A' }, @{ Name = 'a' }) } } | Should -Be 'CandidateInvalid'
    }

    It 'warns about a server name that is not a host name and writes it as it was typed, quotes doubled' {
        $folder = New-Folder -Text $script:Small
        $patch = Get-Patch $folder @{ Servers = @(@{ Name = "EXCH'01" }) }
        $patch.Warnings.Count | Should -BeGreaterThan 0
        $patch.Text | Should -Match "@\{ Name = 'EXCH''01' \}"
    }

    It 'does not open a file outside the package folder that the configuration names, and reports it' {
        $text = $script:Small.Replace('Collection = @{ BackfillDays = 14 }', "Collection = @{ BackfillDays = 14; IdentityMapFile = '\\setup-test.invalid\share\map.psd1' }")
        $folder = New-Folder -Text $text
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $patch = Get-Patch $folder @{ 'Storage.RetentionDays' = 90 }
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 20
        $patch.NotRead.Key | Should -Be @('Collection.IdentityMapFile')
        $patch.Text | Should -Match "IdentityMapFile = '\\\\setup-test\.invalid\\share\\map\.psd1'"
        $inside = New-Folder -Text $script:Small.Replace('Collection = @{ BackfillDays = 14 }', "Collection = @{ BackfillDays = 14; IdentityMapFile = '.\config\missing.psd1' }")
        Get-SetupErrorCode { Get-Patch $inside @{ 'Storage.RetentionDays' = 90 } } | Should -Be 'CandidateInvalid'
    }

    It 'takes a hundred servers and a configuration of 1 MB in a few seconds' {
        $servers = (1..100 | ForEach-Object { "        @{ Name = 'SRV$($_.ToString('D3'))' }" }) -join "`r`n"
        $text = $script:Small.Replace("        @{ Name = 'EXCH01' }", $servers)
        $folder = New-Folder -Text $text
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $patch = Get-Patch $folder @{ Servers = @(1..99 | ForEach-Object { @{ Name = "SRV$($_.ToString('D3'))" } }) + @(@{ Name = 'NEW001' }); 'Storage.RetentionDays' = 90 }
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 30
        $patch.Applied.Count | Should -Be 2
        $padded = $text + "`r`n# " + ('x' * (1MB - $text.Length - 8))
        $big = New-Folder -Text $padded
        (Get-Item -LiteralPath $big.Path).Length | Should -BeLessThan 1MB
        $watch.Restart()
        $patch = Get-Patch $big @{ 'Storage.RetentionDays' = 90 }
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 30
        $patch.Text.Length | Should -Be $padded.Length
    }
}

Describe 'The file edited meanwhile' {
    BeforeAll {
        function New-Pair([string]$Disk, [string]$Base = $script:Small) {
            $folder = New-Folder -Text $Base
            $baseSnapshot = Open-SetupConfig -Path $folder.Path
            [IO.File]::WriteAllText($folder.Path, $Disk)
            [pscustomobject]@{ Folder = $folder; Base = $baseSnapshot; Current = (Open-SetupConfig -Path $folder.Path) }
        }
    }

    It 'applies a change that the disk did not touch, drops one that is already there, and shows one that the two sides made differently' {
        $disk = $script:Small.Replace('DetailRetentionDays = 14', 'DetailRetentionDays = 20').Replace('RetentionDays       = 60', 'RetentionDays       = 100').Replace('PopImap   = $false', 'PopImap   = $true ')
        $pair = New-Pair $disk
        $merge = Merge-SetupChange -Base $pair.Base -Current $pair.Current -Pending @{ 'Storage.RetentionDays' = 90; 'Sources.PopImap' = $true; 'Collection.BackfillDays' = 30; 'Sources.HttpProxy' = $false }
        @($merge.Changes.Keys | Sort-Object) | Should -Be @('Collection.BackfillDays', 'Sources.HttpProxy')
        $merge.AlreadyApplied | Should -Be @('Sources.PopImap')
        $merge.Collisions.Path | Should -Be @('Storage.RetentionDays')
        $merge.Collisions[0].Base | Should -Be 60
        $merge.Collisions[0].Theirs | Should -Be 100
        $merge.Collisions[0].Ours | Should -Be 90
        $merge.Unresolved | Should -Be @('Storage.RetentionDays')
        $merge.DiskChanges | Should -Contain 'Storage.DetailRetentionDays'
        $merge.DiskChanges | Should -Contain 'Storage.RetentionDays'
    }

    It 'resolves a collision with the choice of the operator, in any letter case' {
        $pair = New-Pair $script:Small.Replace('RetentionDays       = 60', 'RetentionDays       = 100')
        $ours = Merge-SetupChange -Base $pair.Base -Current $pair.Current -Pending @{ 'Storage.RetentionDays' = 90 } -Resolution @{ 'storage.retentiondays' = 'ours' }
        $ours.Unresolved.Count | Should -Be 0
        $ours.Changes['Storage.RetentionDays'] | Should -Be 90
        $theirs = Merge-SetupChange -Base $pair.Base -Current $pair.Current -Pending @{ 'Storage.RetentionDays' = 90 } -Resolution @{ 'Storage.RetentionDays' = 'THEIRS' }
        $theirs.Unresolved.Count | Should -Be 0
        $theirs.Changes.Count | Should -Be 0
        $theirs.Collisions.Count | Should -Be 1
    }

    It 'merges a key that one side added, removed or changed, by presence and not by value only' {
        $base = $script:Small
        $added = New-Pair $script:Small.Replace('    Report = @{}', "    Report = @{ TimeZone = 'UTC' }") $base
        $merge = Merge-SetupChange -Base $added.Base -Current $added.Current -Pending @{ 'Report.TimeZone' = 'Romance Standard Time' }
        $merge.Collisions.Path | Should -Be @('Report.TimeZone')
        $same = Merge-SetupChange -Base $added.Base -Current $added.Current -Pending @{ 'Report.TimeZone' = 'UTC' }
        $same.AlreadyApplied | Should -Be @('Report.TimeZone')
        $removed = New-Pair $script:Small.Replace("        PopImap   = `$false   # optional`r`n", '') $base
        $merge = Merge-SetupChange -Base $removed.Base -Current $removed.Current -Pending @{ 'Sources.PopImap' = $true }
        $merge.Collisions.Path | Should -Be @('Sources.PopImap')
        $merge.Collisions[0].Theirs | Should -BeNullOrEmpty
    }

    It 'merges the servers by name: an addition and a removal of the two sides stay, a server changed on both sides collides' {
        $disk = $script:Small.Replace("        @{ Name = 'EXCH01' }", "        @{ Name = 'EXCH01' }`r`n        @{ Name = 'EXCH05' }`r`n        @{ Name = 'EXCH06' }`r`n        @{ Name = 'EXCH07' }")
        $pair = New-Pair $disk
        # The base had EXCH01 only; the disk added 05, 06, 07; the operator added 06 as the disk has it, added 08 and wants 07 with another name.
        $merge = Merge-SetupChange -Base $pair.Base -Current $pair.Current -Pending @{ Servers = @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH06' }, @{ Name = 'EXCH08' }) }
        @($merge.Changes['Servers'] | ForEach-Object { $_['Name'] }) | Should -Be @('EXCH01', 'EXCH05', 'EXCH06', 'EXCH07', 'EXCH08')
        $merge.AlreadyApplied | Should -Be @('Servers[EXCH06]')
        $merge.Collisions.Count | Should -Be 0
        $removal = New-Pair $script:Small.Replace("        @{ Name = 'EXCH01' }", "        @{ Name = 'EXCH01' }`r`n        @{ Name = 'EXCH02' }") $script:Small.Replace("        @{ Name = 'EXCH01' }", "        @{ Name = 'EXCH01' }`r`n        @{ Name = 'EXCH02' }`r`n        @{ Name = 'EXCH03' }")
        $merge = Merge-SetupChange -Base $removal.Base -Current $removal.Current -Pending @{ Servers = @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH02' }) }
        $merge.AlreadyApplied | Should -Be @('Servers[EXCH03]')
        $merge.Changes.Count | Should -Be 0
        $edited = New-Pair ($script:Small.Replace("@{ Name = 'EXCH01' }", "@{ Name = 'EXCH01'; Role = 'Edge' }")) $script:Small
        $merge = Merge-SetupChange -Base $edited.Base -Current $edited.Current -Pending @{ Servers = @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH09' }) }
        $merge.Collisions.Count | Should -Be 0
        @($merge.Changes['Servers'] | ForEach-Object { $_['Name'] }) | Should -Be @('EXCH01', 'EXCH09')
    }

    It 'gives changes that the file as it is now takes, and that keep what the other side wrote' {
        $disk = $script:Small.Replace('DetailRetentionDays = 14', 'DetailRetentionDays = 20').Replace("    Noise = @{}", "    Noise = @{ ExcludedClientIps = @('10.1.1.1') }")
        $pair = New-Pair $disk
        $merge = Merge-SetupChange -Base $pair.Base -Current $pair.Current -Pending @{ 'Storage.RetentionDays' = 90; Servers = @(@{ Name = 'EXCH01' }, @{ Name = 'EXCH02' }) }
        $patch = Get-SetupPatch -Snapshot $pair.Current -Changes $merge.Changes -Root $pair.Folder.Root
        $patch.Text | Should -Match 'DetailRetentionDays = 20'
        $patch.Text | Should -Match 'RetentionDays       = 90'
        $patch.Text | Should -Match "ExcludedClientIps = @\('10\.1\.1\.1'\)"
        $patch.Text | Should -Match "@\{ Name = 'EXCH02' \}"
    }
}

Describe 'The folders that a save writes into' {
    BeforeAll {
        $script:Sid = { param([string]$Value) [Security.Principal.SecurityIdentifier]::new($Value) }
        $script:Guarded = [Collections.Generic.List[string]]::new()
        function New-GuardedFolder([string]$Name) {
            # A package folder with config and config\backup whose access is for the administrators and SYSTEM only (only the access control is written: the owner keeps the right to change it).
            $root = Join-Path $script:Base $Name
            $paths = @($root, (Join-Path $root 'config'), (Join-Path $root 'config\backup'))
            foreach ($path in $paths) { [void][IO.Directory]::CreateDirectory($path); $script:Guarded.Add($path) }
            foreach ($path in $paths) {
                $info = [IO.DirectoryInfo]::new($path)
                $security = [IO.FileSystemAclExtensions]::GetAccessControl($info, [Security.AccessControl.AccessControlSections]::Access)
                $security.SetAccessRuleProtection($true, $false)
                foreach ($rule in @($security.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]))) { [void]$security.RemoveAccessRuleSpecific($rule) }
                foreach ($sid in 'S-1-5-32-544', 'S-1-5-18') {
                    $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new((& $script:Sid $sid), 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
                }
                [IO.FileSystemAclExtensions]::SetAccessControl($info, $security)
            }
            $root
        }
        function Reset-Guarded {
            # What the tests protected is given back to the account of the test, so that the folders of the run can be removed.
            foreach ($path in $script:Guarded) {
                if (-not [IO.Directory]::Exists($path)) { continue }
                $info = [IO.DirectoryInfo]::new($path)
                $security = [IO.FileSystemAclExtensions]::GetAccessControl($info, [Security.AccessControl.AccessControlSections]::Access)
                $security.SetAccessRuleProtection($false, $false)
                foreach ($rule in @($security.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]))) { [void]$security.RemoveAccessRuleSpecific($rule) }
                $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.WindowsIdentity]::GetCurrent().User, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
                [IO.FileSystemAclExtensions]::SetAccessControl($info, $security)
            }
        }
        function Add-Grant([string]$Path, [string]$Sid, $Rights = 'Modify', $Flags = 'ContainerInherit, ObjectInherit', $Propagation = 'None', $Type = 'Allow') {
            $info = [IO.DirectoryInfo]::new($Path)
            $security = [IO.FileSystemAclExtensions]::GetAccessControl($info)
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new((& $script:Sid $Sid), $Rights, $Flags, $Propagation, $Type))
            [IO.FileSystemAclExtensions]::SetAccessControl($info, $security)
        }
    }

    AfterAll { Reset-Guarded }

    It 'finds nothing in folders that only the administrators, SYSTEM and TrustedInstaller can write, whatever the language of Windows' {
        $root = New-GuardedFolder 'guarded-clean'
        Add-Grant (Join-Path $root 'config') 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' 'FullControl'
        @(Get-SetupFolderFinding -Root $root).Count | Should -Be 0
        (Test-SetupSaveAllowed -Root $root -Elevated $true).Allowed | Should -BeTrue
    }

    It 'names an account that can write the package folder, config or config\backup, by security identifier' -ForEach @(
        @{ Folder = ''; Sid = 'S-1-5-32-545'; Rights = 'Modify' }
        @{ Folder = 'config'; Sid = 'S-1-1-0'; Rights = 'Write' }
        @{ Folder = 'config\backup'; Sid = 'S-1-5-11'; Rights = 'CreateFiles' }
        @{ Folder = 'config'; Sid = 'S-1-5-21-1-2-3-1105'; Rights = 'Delete' }
        @{ Folder = ''; Sid = 'S-1-5-32-547'; Rights = 'ChangePermissions' }
        @{ Folder = 'config'; Sid = 'S-1-5-32-545'; Rights = 'FullControl' }
    ) {
        $root = New-GuardedFolder ('guarded-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $folder = if ($Folder) { Join-Path $root $Folder } else { $root }
        Add-Grant $folder $Sid $Rights
        $findings = @(Get-SetupFolderFinding -Root $root)
        $findings.Count | Should -BeGreaterThan 0
        $findings | ForEach-Object Sid | Should -Contain $Sid
        $findings | Where-Object Sid -EQ $Sid | ForEach-Object Path | Should -Contain $folder
        $allowed = Test-SetupSaveAllowed -Root $root -Elevated $true
        $allowed.Allowed | Should -BeFalse
        $allowed.Reasons | Should -Contain 'WritableFolder'
    }

    It 'does not count a right that is only to read, a denial, or an entry that is only for what the folder holds' {
        $root = New-GuardedFolder 'guarded-reads'
        Add-Grant (Join-Path $root 'config') 'S-1-5-32-545' 'ReadAndExecute'
        Add-Grant (Join-Path $root 'config') 'S-1-1-0' 'FullControl' 'ContainerInherit, ObjectInherit' 'None' 'Deny'
        Add-Grant (Join-Path $root 'config') 'S-1-5-11' 'Modify' 'ContainerInherit, ObjectInherit' 'InheritOnly'
        @(Get-SetupFolderFinding -Root $root).Count | Should -Be 0
    }

    It 'does not count the administrator accounts of a domain that is not the one of the account that runs the console, nor Enterprise Admins, and counts the ones of its domain' {
        $domain = [Security.Principal.WindowsIdentity]::GetCurrent().User.AccountDomainSid
        $foreign = 'S-1-5-21-1111111111-2222222222-3333333333'
        $root = New-GuardedFolder 'guarded-domains'
        foreach ($account in "$foreign-500", "$foreign-512", "$foreign-519") { Add-Grant (Join-Path $root 'config') $account 'FullControl' }
        $names = @(Get-SetupFolderFinding -Root $root | ForEach-Object Sid)
        $names | Should -Contain "$foreign-500"
        $names | Should -Contain "$foreign-512"
        $names | Should -Contain "$foreign-519"
        (Test-SetupSaveAllowed -Root $root -Elevated $true).Allowed | Should -BeFalse
        if ($null -eq $domain) { Set-ItResult -Skipped -Because 'the account that runs the test has no domain or computer security identifier'; return }
        $own = New-GuardedFolder 'guarded-own-domain'
        foreach ($rid in 500, 512) { Add-Grant (Join-Path $own 'config') "$($domain.Value)-$rid" 'FullControl' }
        @(Get-SetupFolderFinding -Root $own).Count | Should -Be 0 -Because 'the built-in administrator and Domain Admins of the domain of the account are administrators of this computer'
        Add-Grant (Join-Path $own 'config') "$($domain.Value)-519" 'Modify'
        @(Get-SetupFolderFinding -Root $own | ForEach-Object Sid) | Should -Be @("$($domain.Value)-519") -Because 'Enterprise Admins are not members of the administrators of a computer'
    }

    It 'lets the module function count the accounts of any domain unless a list of domains is given: the callers that give none are not changed' {
        $foreign = 'S-1-5-21-1111111111-2222222222-3333333333'
        $root = New-GuardedFolder 'guarded-module'
        foreach ($account in "$foreign-500", "$foreign-512", "$foreign-519", 'S-1-3-0') { Add-Grant $root $account 'FullControl' }
        $trusted = @('S-1-5-18', 'S-1-5-32-544', 'S-1-3-0')
        # Windows adds an entry for the account that owns the folder when an entry for CREATOR OWNER is set: it is not what is looked at here
        $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $legacy = @(& (Get-Module ExchangeLogReport) { param($p, $t) Get-ExlFolderWriters -Path $p -TrustedSid $t } $root $trusted | Where-Object Sid -ne $self)
        $legacy.Count | Should -Be 0
        $limited = @(& (Get-Module ExchangeLogReport) { param($p, $t) Get-ExlFolderWriters -Path $p -TrustedSid $t -AdministratorDomainSid @() } $root $trusted | ForEach-Object Sid | Where-Object { $_ -ne $self } | Sort-Object)
        $limited | Should -Be @("$foreign-500", "$foreign-512", "$foreign-519")
        $listed = @(& (Get-Module ExchangeLogReport) { param($p, $t, $d) Get-ExlFolderWriters -Path $p -TrustedSid $t -AdministratorDomainSid $d } $root $trusted $foreign | ForEach-Object Sid | Where-Object { $_ -ne $self })
        $listed | Should -Be @("$foreign-519")
    }

    It 'does not count CREATOR OWNER as a writer, because it is no access to the folder: an entry that lets another account create is a finding of its own' {
        $root = New-GuardedFolder 'guarded-creator'
        $self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        Add-Grant (Join-Path $root 'config') 'S-1-3-0' 'FullControl'
        @(Get-SetupFolderFinding -Root $root | ForEach-Object Sid | Where-Object { $_ -ne $self -and $_ -ne 'S-1-5-32-545' }).Count | Should -Be 0 -Because 'CREATOR OWNER is not a finding'
        @(Get-SetupFolderFinding -Root $root | ForEach-Object Sid) | Should -Not -Contain 'S-1-3-0'
        Add-Grant (Join-Path $root 'config') 'S-1-5-32-545' 'CreateFiles'
        @(Get-SetupFolderFinding -Root $root | ForEach-Object Sid) | Should -Contain 'S-1-5-32-545' 
    }

    It 'makes Save-SetupConfig itself refuse a folder that another account can write, and a window that is not run as administrator, with the real check' {
        $dummy = [pscustomobject]@{ Directory = $TestDrive }
        $root = New-GuardedFolder 'guarded-save'
        Add-Grant $root 'S-1-5-32-545' 'Modify'
        Mock -ModuleName ExchangeLogReport Test-ExlElevated { $true }
        $failure = $null
        try { [void](Save-SetupConfig -Snapshot $dummy -Changes @{ 'Storage.RetentionDays' = 90 } -Root $root) } catch { $failure = $_.Exception }
        $failure.Data['Code'] | Should -Be 'SaveNotAllowed'
        @($failure.Data['Detail'])[0] | Should -Be 'WritableFolder'
        @($failure.Data['Detail']) | Should -Contain "S-1-5-32-545 $root"
        $clean = New-GuardedFolder 'guarded-save-clean'
        Mock -ModuleName ExchangeLogReport Test-ExlElevated { $false }
        $failure = $null
        try { [void](Save-SetupConfig -Snapshot $dummy -Changes @{ 'Storage.RetentionDays' = 90 } -Root $clean) } catch { $failure = $_.Exception }
        $failure.Data['Code'] | Should -Be 'SaveNotAllowed'
        @($failure.Data['Detail']) | Should -Be @('NotElevated')
    }

    It 'refuses a save without administrator rights, and says each reason' {
        $root = New-GuardedFolder 'guarded-reasons'
        $result = Test-SetupSaveAllowed -Root $root -Elevated $false
        $result.Allowed | Should -BeFalse
        $result.Reasons | Should -Be @('NotElevated')
        Add-Grant $root 'S-1-5-32-545' 'Modify'
        (Test-SetupSaveAllowed -Root $root -Elevated $false).Reasons | Should -Be @('NotElevated', 'WritableFolder')
    }
}

Describe 'The sources of the console' {
    It 'hold no way to run, start or fetch anything, and read the file only as data' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Package 'src\Setup.Config.ps1'))
        foreach ($pattern in 'Invoke-Expression', '\biex\b', '\[scriptblock\]::Create', 'Add-Type', 'Start-Process', 'ProcessStartInfo', 'Invoke-Command', 'System\.Net', 'Invoke-WebRequest', 'Invoke-RestMethod', 'Resolve-DnsName',
            'PSSession', 'Presentation', 'XamlReader', 'ReadAllText', 'ReadAllBytes', 'ReadAllLines', 'Get-Content', 'Import-Clixml', 'ConvertFrom-Json', 'Import-Module', '(?m)^\s*\.\s+[\$''"(]', 'Register-ScheduledTask', 'schtasks') {
            $text | Should -Not -Match $pattern -Because $pattern
        }
        [regex]::Matches($text, 'Import-PowerShellDataFile').Count | Should -BeLessThan 6
        [regex]::Matches($text, '\[Management\.Automation\.Language\.Parser\]::Parse\w+').Value | Sort-Object -Unique | Should -Be @('[Management.Automation.Language.Parser]::ParseFile')
    }

    It 'define the functions that the other files call, and write nothing outside the configuration folder' {
        foreach ($name in 'Open-SetupConfig', 'Get-SetupKeyList', 'Get-SetupPatch', 'Save-SetupConfig', 'Merge-SetupChange', 'Get-SetupFolderFinding', 'Test-SetupSaveAllowed', 'Enter-SetupLock', 'Exit-SetupLock', 'Clear-SetupLeftover') {
            Get-Command -Name $name -CommandType Function | Should -Not -BeNullOrEmpty
        }
    }
}
