#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The order in which a run loads the engine. A process holds one compiled engine, and a check made before the mode starts (the protection of the
    data, logs and reports folders reads the accounts of the last runs from the database) may load it before the mode asks for the one it needs.
    A collection asks for a smaller engine than the report or the portal, so none of the modes may depend on which of them loaded first.

    The installations here are what the previous release leaves: a database of schema 13, its folders created by the operator and inheriting their permissions, the
    default configuration. Every run is a fresh process, as the scheduled task and the operator make it.
#>

BeforeAll {
    Set-StrictMode -Version Latest
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    Initialize-ExlEngine -Root $script:Root
    $script:Module = Get-Module ExchangeLogReport
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Entry = Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'
    if (-not ('ServeFixtures' -as [type])) {
        Add-Type -LiteralPath (Join-Path $PSScriptRoot 'ServeFixtures.cs') -IgnoreWarnings -WarningAction SilentlyContinue -ReferencedAssemblies @(
            (Join-Path $script:Root 'lib\sqlite\Microsoft.Data.Sqlite.dll'),
            'System.Runtime', 'System.Data.Common', 'System.Reflection', 'System.Net.Sockets', 'System.Net.Primitives',
            'System.Text.Encoding.Extensions', 'System.IO', 'System.Collections', 'System.Linq.Expressions', 'System.ComponentModel.Primitives', 'netstandard')
    }
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-engine-order-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:UsersSid = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')

    # The database of a 3.1.0 installation: schema 13, one completed collection recorded by the collecting account, closed.
    function New-ReleasedDatabase([string]$Name) {
        $source = [ExchangeLogReport.Store]::new((Join-Path $script:Work ($Name + '-source.sqlite')), $false, 'synthetic')
        $path = Join-Path $script:Work ($Name + '.sqlite')
        try {
            $source.Exec(@"
INSERT INTO message_event(time_ms,server,event_id,message_id,log_id,sender,recipients,recipient_count,total_bytes,subject) VALUES
(1792000000000,'EDGE01','RECEIVE','<a@contoso.example>','a','alpha@contoso.example','one@fabrikam.example',1,8192,'subject'),
(1792000000100,'EDGE01','DELIVER','<a@contoso.example>','b','alpha@contoso.example','one@fabrikam.example',1,8192,NULL),
(1792000000200,'EDGE01','RECEIVE','<b@contoso.example>','c','beta@contoso.example','two@fabrikam.example',1,4096,'second'),
(1792000000300,'EDGE01','FAIL','<b@contoso.example>','d','beta@contoso.example','two@fabrikam.example',1,4096,NULL);
"@)
            $tx = $source.Begin()
            try { $source.ReconcileMessageRollups($tx); $tx.Commit() } finally { $tx.Dispose() }
            $id = $source.StartRun('Collect', 'EDGE01', $script:Self, '3.1.0')
            $source.EndRun($id, 'Completed', 1, 1, 1, 1, 0, $null)
            $db = [ServeFixtures]::Schema13Copy($source, $path)
            try { $c = $db.CreateCommand(); $c.CommandText = 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;'; [void]$c.ExecuteNonQuery() } finally { $db.Dispose() }
        }
        finally { $source.Dispose() }
        return $path
    }
    function Read-One([string]$Path, [string]$Sql) {
        $db = [Microsoft.Data.Sqlite.SqliteConnection]::new("Data Source=$Path;Mode=ReadWrite;Pooling=False")
        try {
            $db.Open()
            $c = $db.CreateCommand(); $c.CommandText = $Sql
            $value = $c.ExecuteScalar()
            if ($value -is [DBNull]) { return $null }
            return $value
        }
        finally { $db.Dispose() }
    }
    # A folder as the previous release left it: created by the operator, so it inherits the permissions of its parent, and it is readable by every user.
    function Set-Deviation([string]$Path) {
        $acl = [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new($Path))
        $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($script:UsersSid, 'ReadAndExecute', $inherit, [Security.AccessControl.PropagationFlags]::None, 'Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($Path), $acl)
    }
    # An Edge Transport server whose folders exist and are empty (a clean collection ends with exit code 0); the configuration is the default one but for the paths.
    function New-Installation {
        param([string]$Name, [string]$Database = $script:Released, [switch]$ProtectedData)
        $dir = Join-Path $TestDrive $Name
        $edge = Join-Path $dir 'logs\EDGE01\Exchange'
        [void][IO.Directory]::CreateDirectory((Join-Path $edge 'TransportRoles\Logs\MessageTracking'))
        $data = Join-Path $dir 'data'
        $reports = Join-Path $dir 'reports'
        [void][IO.Directory]::CreateDirectory($reports)
        Set-Deviation $reports
        if ($ProtectedData) {
            # The data folder and the logs folder follow the rule (the tool creates them protected); only the reports folder differs.
            [void](& $script:Module { param($p) New-ExlProtectedFolder -Path $p -Kind data } $data)
            [void](& $script:Module { param($p) New-ExlProtectedFolder -Path $p -Kind logs } (Join-Path $dir 'toollogs'))
        }
        else {
            foreach ($folder in $data, (Join-Path $dir 'toollogs')) { [void][IO.Directory]::CreateDirectory($folder); Set-Deviation $folder }
        }
        Copy-Item -LiteralPath $Database -Destination (Join-Path $data 'test.sqlite')
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $servers = "Servers = @(`r`n        @{ Name = 'EDGE01'; Role = 'Edge'; ExchangePath = '$edge' }`r`n    )"
        $text = [regex]::Replace($text, "(?ms)^    Servers = @\(.*?^    \)", $servers.Replace('$', '$$'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'").Replace('StaleSourceHours       = 24', 'StaleSourceHours       = 0')
        $config = Join-Path $dir 'test.config.psd1'
        [IO.File]::WriteAllText($config, $text, [Text.UTF8Encoding]::new($true))
        [pscustomobject]@{ Dir = $dir; Config = $config; Database = (Join-Path $data 'test.sqlite') }
    }
    # -Task: what the scheduled task starts (the arguments of the task, no console to answer a prompt, the system folder as the current folder).
    function Invoke-Entry {
        param([string[]]$Arguments, [string]$Config, [switch]$Task)
        $parameters = @('-NoLogo', '-NoProfile') + $(if ($Task) { @('-NonInteractive') } else { @() }) + @('-File', $script:Entry, '-DevelopmentMode') + $Arguments + @('-ConfigPath', $Config)
        if ($Task) { Push-Location -LiteralPath ([Environment]::SystemDirectory) }
        try { $output = & $script:Pwsh @parameters 2>&1 | Out-String; $exit = $LASTEXITCODE }
        finally { if ($Task) { Pop-Location } }
        [pscustomobject]@{ Exit = $exit; Output = $output }
    }
    function Invoke-Engine([string]$Name, [string]$Body, [string]$Package) {
        $script = Join-Path $script:Work ($Name + '.ps1')
        [IO.File]::WriteAllText($script, "param([string]`$ModulePath, [string]`$Package)`r`nImport-Module `$ModulePath -Force 3>`$null`r`n" + $Body)
        $lines = @(& $script:Pwsh -NoLogo -NoProfile -File $script -ModulePath (Join-Path $script:Root 'ExchangeLogReport.psd1') -Package $Package 2>&1 | Where-Object { $_ -is [string] -and $_ -like '{*' })
        $lines[-1] | ConvertFrom-Json
    }

    $script:Released = New-ReleasedDatabase 'released'
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'A collection on a 3.1.0 installation whose folders differ from the rule' {
    BeforeAll {
        $script:Fresh = New-Installation 'collect'
        $script:SchemaBefore = Read-One $script:Fresh.Database "SELECT value FROM metadata WHERE key='schema_version'"
        $script:First = Invoke-Entry @('-Mode', 'Collect') $script:Fresh.Config
    }

    It 'starts from a database of the previous schema, with folders that inherit' {
        [string]$script:SchemaBefore | Should -Be '13'
        [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]::new((Split-Path $script:Fresh.Database -Parent))).AreAccessRulesProtected | Should -BeFalse
    }

    It 'collects with the default configuration: exit code 0, and no engine conflict' {
        $script:First.Exit | Should -Be 0 -Because $script:First.Output
        $script:First.Output | Should -Match 'Collection complete'
        $script:First.Output | Should -Not -Match 'engine from disk or different source'
        $script:First.Output | Should -Not -Match 'ERROR'
    }

    It 'still announces what differs from the rule, and changes nothing on the first day' {
        $script:First.Output | Should -Match 'Data folder: .* (inherits the permissions of its parent folder|can be read by)'
        $script:First.Output | Should -Match 'Nothing was changed today'
    }

    It 'upgrades the database and records the collection' {
        [string](Read-One $script:Fresh.Database "SELECT value FROM metadata WHERE key='schema_version'") | Should -Be '14'
        [long](Read-One $script:Fresh.Database "SELECT count(*) FROM run WHERE status IN ('Completed', 'Incomplete')") | Should -BeGreaterThan 1
    }

    It 'collects again the way the next scheduled run does' {
        $again = Invoke-Entry @('-Mode', 'Collect') $script:Fresh.Config
        $again.Exit | Should -Be 0 -Because $again.Output
        $again.Output | Should -Match 'Collection complete'
        $again.Output | Should -Not -Match 'engine from disk or different source'
    }
}

Describe 'The hourly scheduled collection on a 3.1.0 installation' {
    BeforeAll {
        $script:Hourly = New-Installation 'hourly'
        $script:Task = Invoke-Entry @('-Mode', 'Collect') $script:Hourly.Config -Task
    }

    It 'runs without a console, from the system folder, and ends like a normal collection' {
        $script:Task.Exit | Should -Be 0 -Because $script:Task.Output
        $script:Task.Output | Should -Match 'Collection complete'
        $script:Task.Output | Should -Not -Match 'engine from disk or different source'
    }

    It 'keeps running every hour while the folders still differ' {
        foreach ($n in 1..2) {
            $next = Invoke-Entry @('-Mode', 'Collect') $script:Hourly.Config -Task
            $next.Exit | Should -Be 0 -Because $next.Output
            $next.Output | Should -Match 'Collection complete'
        }
        [string](Read-One $script:Hourly.Database "SELECT value FROM metadata WHERE key='schema_version'") | Should -Be '14'
    }
}

Describe 'A collection when only the reports folder differs from the rule' {
    BeforeAll {
        $script:Reports = New-Installation 'reports-only' -Database $script:Released -ProtectedData
        $script:Run = Invoke-Entry @('-Mode', 'Collect') $script:Reports.Config
    }

    It 'collects: the check of the reports folder does not load another engine than the collection compiles' {
        $script:Run.Exit | Should -Be 0 -Because $script:Run.Output
        $script:Run.Output | Should -Match 'Report folder: '
        $script:Run.Output | Should -Match 'Collection complete'
        $script:Run.Output | Should -Not -Match 'engine from disk or different source'
    }
}

Describe 'The other modes on a 3.1.0 installation whose folders differ from the rule' {
    BeforeAll {
        $script:Other = New-Installation 'other-modes' -Database $script:Released
        $script:Upgraded = Invoke-Entry @('-Mode', 'Collect') $script:Other.Config
    }

    It 'has the collection done first, so that the report has data' {
        $script:Upgraded.Exit | Should -Be 0 -Because $script:Upgraded.Output
    }

    It 'shows the status' {
        $r = Invoke-Entry @('-Mode', 'Status') $script:Other.Config
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Not -Match 'engine from disk or different source'
    }

    It 'builds a report without collecting' {
        $r = Invoke-Entry @('-Range', 'Last24Hours', '-NoCollect') $script:Other.Config
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Report ready'
        $r.Output | Should -Not -Match 'engine from disk or different source'
    }

    It 'builds a report that collects first' {
        $r = Invoke-Entry @('-Range', 'Last24Hours', '-Collect') $script:Other.Config
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Report ready'
        $r.Output | Should -Not -Match 'engine from disk or different source'
    }

    It 'starts the portal' {
        $r = Invoke-Entry @('-Mode', 'Portal', '-NoBrowser', '-Port', '0', '-IdleMinutes', '0.05') $script:Other.Config
        $r.Exit | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'Portal \S+ read-only, this computer only'
        $r.Output | Should -Match 'Portal running'
        $r.Output | Should -Not -Match 'engine from disk or different source'
    }

    It 'checks the mail settings and stops on the incomplete section, not on the engine' {
        $r = Invoke-Entry @('-Mode', 'MailCheck') $script:Other.Config
        $r.Exit | Should -Be 1
        $r.Output | Should -Match 'The Mail section of the configuration is not complete'
        $r.Output | Should -Not -Match 'engine from disk or different source'
    }
}

Describe 'The engine already compiled in the process' {
    BeforeAll {
        $script:Package = Join-Path $script:Work 'package'
        $src = Join-Path $script:Package 'src'
        [void][IO.Directory]::CreateDirectory($src)
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter 'Engine.*.cs' -File) { Copy-Item -LiteralPath $f.FullName -Destination $src }
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib') -Destination $script:Package -Recurse
        $script:Header = @'
$module = Get-Module ExchangeLogReport
function Try-Engine([string]$Mode) {
    try { & $module { param($p, $m) if ($m -eq 'Collection') { Initialize-ExlEngine -Root $p -Collection } else { Initialize-ExlEngine -Root $p } } $Package $Mode; 'loaded' }
    catch { $_.Exception.Message }
}
'@
    }

    It 'serves a collection when the whole engine was compiled first, whichever check compiled it' {
        $r = Invoke-Engine 'whole-first' ($script:Header + @'
$first = Try-Engine 'Whole'
$second = Try-Engine 'Collection'
$third = Try-Engine 'Whole'
$type = 'ExchangeLogReport.Store' -as [type]
[pscustomobject]@{ First = $first; Second = $second; Third = $third; InMemory = [bool]$type -and -not $type.Assembly.Location } | ConvertTo-Json -Compress
'@) $script:Package
        $r.First | Should -Be 'loaded'
        $r.Second | Should -Be 'loaded'
        $r.Third | Should -Be 'loaded'
        $r.InMemory | Should -BeTrue
    }

    It 'serves the collection that was compiled first again, but not the report, which needs sources it does not have' {
        $r = Invoke-Engine 'collection-first' ($script:Header + @'
$first = Try-Engine 'Collection'
$second = Try-Engine 'Collection'
$third = Try-Engine 'Whole'
[pscustomobject]@{ First = $first; Second = $second; Third = $third } | ConvertTo-Json -Compress
'@) $script:Package
        $r.First | Should -Be 'loaded'
        $r.Second | Should -Be 'loaded'
        $r.Third | Should -Match 'different source is already loaded'
    }

    It 'refuses a source that is not the one compiled, from any of the requests' {
        $store = Join-Path $script:Package 'src\Engine.Store.cs'
        $report = Join-Path $script:Package 'src\Engine.Report.cs'
        $r = Invoke-Engine 'tampered' ($script:Header + @"
`$store = '$($store.Replace("'", "''"))'
`$report = '$($report.Replace("'", "''"))'
`$first = Try-Engine 'Whole'
`$original = [IO.File]::ReadAllBytes(`$report)
[IO.File]::AppendAllText(`$report, ' ')
`$collectionAfterReportChange = Try-Engine 'Collection'
[IO.File]::WriteAllBytes(`$report, `$original)
`$storeBytes = [IO.File]::ReadAllBytes(`$store)
[IO.File]::AppendAllText(`$store, ' ')
`$collectionAfterStoreChange = Try-Engine 'Collection'
`$wholeAfterStoreChange = Try-Engine 'Whole'
[IO.File]::WriteAllBytes(`$store, `$storeBytes)
[pscustomobject]@{ First = `$first; Report = `$collectionAfterReportChange; Collection = `$collectionAfterStoreChange; Whole = `$wholeAfterStoreChange } | ConvertTo-Json -Compress
"@) $script:Package
        $r.First | Should -Be 'loaded'
        $r.Report | Should -Be 'loaded' -Because 'the collection does not ask for the report source'
        $r.Collection | Should -Match 'different source is already loaded'
        $r.Whole | Should -Match 'different source is already loaded'
    }

    It 'is asked for by the entry script as the collection engine only in -Mode Collect' {
        $text = [IO.File]::ReadAllText($script:Entry)
        $text | Should -Match "Invoke-ExlDataFolderProtection .*-CollectionEngine:\(\`$Mode -eq 'Collect'\)"
        ([regex]::Matches($text, 'Invoke-ExlDataFolderProtection ')).Count | Should -Be 2
        ([regex]::Matches($text, '-CollectionEngine')).Count | Should -Be 1
    }
}
