#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The collector set of the performance counters, as the tool prints it: the definition (XML) generated from the list of the counters, the blocks that an administrator pastes
    on an Exchange server (Create, Check, Remove in two steps), and the command that prints them. The tool creates nothing on a server.

    The blocks are judged three ways: as text (the PowerShell parser, a closed list of commands and variables, nothing from data), as Windows PowerShell 5.1 syntax, and by running them
    in Windows PowerShell 5.1, also in Constrained Language Mode, against a stand-in logman.exe that answers with the exit code a test chooses, in a fixture folder that plays
    the Windows folder. No collector set is ever created on this computer.
    The whole file runs under the French culture: no value is parsed or printed with the culture of the computer.
#>

BeforeDiscovery {
    $script:Roles = @('Mailbox', 'Edge')
    $script:Windows51 = [bool](Get-Command powershell.exe -ErrorAction Ignore)

    # The decision table of Check: the exit code of "logman query", what the task scheduler says, what the folder of the runs holds, and what is printed (patterns) and must not be.
    $script:CheckCases = @(
        @{ Case = 'set exists, task read, folder not created yet'; Query = 0; Task = 'ok'; Root = 'absent'; Expect = @('^Set: exists$', '^Task: state Ready, 24 triggers, last result 0x41303, next start 2026-12-04 00:00:00$', '^Folder: not created yet'); Not = @('^Folder: \d', '^Permissions') }
        @{ Case = 'set missing'; Query = -2144337918; Task = 'ok'; Root = 'absent'; Expect = @('^Set: missing$', '^Folder: not created yet'); Not = @('^Task:') }
        @{ Case = 'set query error'; Query = 5; Task = 'ok'; Root = 'absent'; Expect = @('^Set: error 0x00000005$'); Not = @('^Task:', '^Set: exists') }
        @{ Case = 'set exists, task not readable'; Query = 0; Task = 'missing'; Root = 'absent'; Expect = @('^Set: exists$', '^Task: not read$'); Not = @('^Task: state') }
        @{ Case = 'run folders and their files'; Query = 0; Task = 'ok'; Root = 'runs'; Expect = @('^Set: exists$', '^Folder: 2 run folders, 0\.0 MB$', '^Newest run: SRV_20261203-000002, 100 bytes, last written 20\d\d-\d\d-\d\d \d\d:\d\d:\d\d$', '^Permissions: O:'); Not = @('refused') }
        @{ Case = 'run folders that hold megabytes'; Query = 0; Task = 'ok'; Root = 'large'; Expect = @('^Set: exists$', '^Folder: 2 run folders, 2\.5 MB$', '^Newest run: SRV_20261203-000002, 100 bytes, last written 20\d\d-\d\d-\d\d \d\d:\d\d:\d\d$'); Not = @('refused') }
        @{ Case = 'empty folder of the runs'; Query = -2144337918; Task = 'ok'; Root = 'empty'; Expect = @('^Set: missing$', '^Folder: 0 run folders, 0\.0 MB$'); Not = @('^Newest run', 'refused') }
        @{ Case = 'a folder that is not a run folder'; Query = 0; Task = 'ok'; Root = 'foreign'; Expect = @('^Folder: refused, 1 entries are links or are not run folders of the set'); Not = @('run folders,', '^Newest run', '^Permissions') }
        @{ Case = 'a file in the folder of the runs'; Query = 0; Task = 'ok'; Root = 'foreignfile'; Expect = @('^Folder: refused, 1 entries'); Not = @('run folders,') }
        @{ Case = 'the folder of the runs is a link'; Query = 0; Task = 'ok'; Root = 'junction'; Expect = @('^Folder: refused, 1 entries'); Not = @('run folders,', '^Permissions') }
        @{ Case = 'a run folder that is a link'; Query = 0; Task = 'ok'; Root = 'runlink'; Expect = @('^Folder: refused, 1 entries'); Not = @('run folders,', '^Newest run') }
    )

    # What Create does, for each answer of "logman import".
    $script:CreateCases = @(
        @{ Case = 'the set is created'; Import = 0; Root = 'absent'; Expect = @('^Created\. Windows starts the first run at the next full hour of this server: nothing is collected before it\.$', '^Registered: the name, the folder of the runs and the 49 counters are the ones that were written; no task, no program\.$'); Calls = 2 }
        @{ Case = 'the set exists'; Import = -2144337737; Root = 'absent'; Expect = @('^Exists, left unchanged$', '^Registered: the name, the folder of the runs'); Calls = 2 }
        @{ Case = 'another error'; Import = -2144337918; Root = 'absent'; Expect = @('^Error 0x80300002$'); Calls = 1 }
        @{ Case = 'run folders of an earlier set are in the folder'; Import = 0; Root = 'runs'; Expect = @('^Created\.'); Calls = 2 }
        @{ Case = 'an empty folder'; Import = 0; Root = 'empty'; Expect = @('^Created\.'); Calls = 2 }
        @{ Case = 'a folder that is not a run folder'; Import = 0; Root = 'foreign'; Expect = @('^Refused: the folder of the runs is a link or holds something that is not a run folder of the set\. Nothing was changed\.'); Calls = 0 }
        @{ Case = 'a file in the folder'; Import = 0; Root = 'foreignfile'; Expect = @('^Refused:'); Calls = 0 }
        @{ Case = 'the folder is a link'; Import = 0; Root = 'junction'; Expect = @('^Refused:'); Calls = 0 }
        @{ Case = 'a run folder is a link'; Import = 0; Root = 'runlink'; Expect = @('^Refused:'); Calls = 0 }
    )

    # The permissions of the folder that Create made, when they are not the ones Windows gives: what is refused.
    $script:AclCases = @(
        @{ Case = 'the owner is a user'; Owner = 'S-1-5-21-1111111111-2222222222-3333333333-1001'; Extra = '' }
        @{ Case = 'Users may write'; Owner = 'BA'; Extra = '(A;ID;0x1200bf;;;BU)' }
        @{ Case = 'Users may create files'; Owner = 'BA'; Extra = '(A;OICIID;0x100026;;;BU)' }
        @{ Case = 'Everyone has full control'; Owner = 'BA'; Extra = '(A;ID;FA;;;WD)' }
        @{ Case = 'an account by identifier may modify'; Owner = 'BA'; Extra = '(A;ID;0x1301bf;;;S-1-5-21-1111111111-2222222222-3333333333-1001)' }
        @{ Case = 'Authenticated Users may append'; Owner = 'BA'; Extra = '(A;;0x4;;;AU)' }
        @{ Case = 'Users have generic write'; Owner = 'BA'; Extra = '(A;ID;GW;;;BU)' }
        @{ Case = 'Users may change the permissions'; Owner = 'BA'; Extra = '(A;ID;0x1200a9;;;BU)(A;ID;WD;;;BU)' }
        @{ Case = 'an object entry allows an account'; Owner = 'BA'; Extra = '(OA;ID;0x1301bf;;;BU)' }
    )

    # What "logman export" says about the set once registered, compared with what was written: the change made to the export, the words of the difference.
    $script:RegisteredCases = @(
        @{ Case = 'another name'; Change = 'name'; Differs = 'name' }
        @{ Case = 'another folder of the runs'; Change = 'root'; Differs = 'folder of the runs' }
        @{ Case = 'one counter fewer'; Change = 'counter'; Differs = 'number of counters' }
        @{ Case = 'a task to run'; Change = 'task'; Differs = 'task or program' }
        @{ Case = 'arguments for a task'; Change = 'arguments'; Differs = 'task or program' }
        @{ Case = 'an element that names a program'; Change = 'executable'; Differs = 'task or program' }
        @{ Case = 'an element that names a script'; Change = 'script'; Differs = 'task or program' }
        @{ Case = 'another set to start'; Change = 'trigger'; Differs = 'task or program' }
        @{ Case = 'an alert collector'; Change = 'alert'; Differs = 'kind of data collector' }
        @{ Case = 'a second counter collector'; Change = 'second'; Differs = 'kind of data collector' }
        @{ Case = 'a name and a folder'; Change = 'two'; Differs = 'name, folder of the runs' }
    )

    $script:RemoveSetCases = @(
        @{ Case = 'the set is removed'; Delete = 0; Expect = @('^Set: removed\. The folders of its runs are still there: the second step removes them\.$') }
        @{ Case = 'the set was not there'; Delete = -2144337918; Expect = @('^Set: was not there$') }
        @{ Case = 'another error'; Delete = 5; Expect = @('^Set: error 0x00000005$') }
    )
}

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    $script:Module = Get-Module ExchangeLogReport
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Entry = Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'
    $script:Fixtures = Join-Path $PSScriptRoot 'fixtures\CounterSet'
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-counterset-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Assembly = [ExchangeLogReport.CounterSetNames].Assembly
    $script:Catalogue = $script:Assembly.GetType('ExchangeLogReport.CounterCatalogue')
    $script:Windows51 = Get-Command powershell.exe -ErrorAction Ignore
    $script:Roles = @('Mailbox', 'Edge')
    $script:Counter = 0

    function Remove-Ansi([string]$Text) { [regex]::Replace($Text, '\x1b\[[0-9;]*m', '') }
    function Get-Normalised([string]$Text) { ($Text -replace "`r`n", "`n").TrimEnd("`n") }
    function Get-Blocks([string]$Role) { Get-ExlCounterSetBlock -Role $Role }

    # The counters of a role as the list says them: the object, the counter and the kind of instance.
    function Get-ListedCounters([string]$Role) {
        $method = $script:Catalogue.GetMethod('ForRole', [Reflection.BindingFlags]'NonPublic,Public,Static')
        foreach ($counter in $method.Invoke($null, @($Role))) {
            $type = $counter.GetType()
            [pscustomobject]@{ Object = [string]$type.GetField('Object').GetValue($counter); Name = [string]$type.GetField('Name').GetValue($counter); Kind = [string]$type.GetField('Kind').GetValue($counter) }
        }
    }
    function Get-XmlCounterPaths([string]$Xml) { @([regex]::Matches($Xml, '(?m)^\s*<Counter>(.*)</Counter>\r?$') | ForEach-Object { [Net.WebUtility]::HtmlDecode($_.Groups[1].Value) }) }
    function Split-CounterPath([string]$Path) {
        $m = [regex]::Match($Path, '^\\(?<o>[^\\(]+?)(?:\((?<i>[^)\\]*)\))?\\(?<n>.+)$')
        if (-not $m.Success) { throw "Not a counter path: $Path" }
        [pscustomobject]@{ Object = $m.Groups['o'].Value; Instance = $(if ($m.Groups['i'].Success) { $m.Groups['i'].Value } else { $null }); Name = $m.Groups['n'].Value }
    }

    function Get-Parsed([string]$Text) {
        $errors = $null; $tokens = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
        [pscustomobject]@{ Ast = $ast; Errors = @($errors) }
    }

    # ------------------------------------------------------------------ Windows PowerShell 5.1 against a stand-in logman.exe
    # Windows PowerShell must not inherit the module path of this PowerShell: it would load modules of this version.
    function Invoke-WindowsPowerShell([string[]]$Arguments) {
        $saved = $env:PSModulePath
        try { $env:PSModulePath = $null; & (Get-Command powershell.exe).Source @Arguments } finally { $env:PSModulePath = $saved }
    }

    function New-FakeLogman {
        $folder = Join-Path $script:Work 'fake'
        [void][IO.Directory]::CreateDirectory($folder)
        $source = @'
using System;
using System.IO;
public static class FakeLogman {
    public static int Main(string[] args) {
        string log = Environment.GetEnvironmentVariable("FAKE_LOGMAN_LOG");
        if (!string.IsNullOrEmpty(log)) File.AppendAllText(log, string.Join(" ", args) + Environment.NewLine);
        string copy = Environment.GetEnvironmentVariable("FAKE_LOGMAN_XMLCOPY");
        string source = Environment.GetEnvironmentVariable("FAKE_LOGMAN_EXPORTSOURCE");
        string verb = args.Length > 0 ? args[0].ToUpperInvariant() : "";
        for (int i = 0; i + 1 < args.Length; i++)
        {
            if (!string.Equals(args[i], "-xml", StringComparison.OrdinalIgnoreCase)) continue;
            if (verb == "IMPORT" && !string.IsNullOrEmpty(copy)) File.Copy(args[i + 1], copy, true);
            if (verb == "EXPORT" && !string.IsNullOrEmpty(source) && File.Exists(source)) File.Copy(source, args[i + 1], true);
        }
        string code = Environment.GetEnvironmentVariable("FAKE_LOGMAN_" + verb);
        int value;
        if (code != null && int.TryParse(code, out value)) return value;
        return 0;
    }
}
'@
        $sourceFile = Join-Path $folder 'FakeLogman.cs.txt'
        [IO.File]::WriteAllText($sourceFile, $source)
        $compile = Join-Path $folder 'compile.ps1'
        [IO.File]::WriteAllText($compile, "Add-Type -TypeDefinition ([IO.File]::ReadAllText('$sourceFile')) -OutputAssembly '$(Join-Path $folder 'logman.exe')' -OutputType ConsoleApplication")
        Invoke-WindowsPowerShell @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $compile) | Out-Null
        if (-not (Test-Path -LiteralPath (Join-Path $folder 'logman.exe'))) { throw 'The stand-in logman.exe was not compiled.' }
        return (Join-Path $folder 'logman.exe')
    }

    # A folder that plays the Windows folder: System32 holds the stand-in logman.exe and the real cmd.exe, Logs is where the folder of the runs is.
    function New-Fixture {
        $script:Counter++
        $dir = Join-Path $script:Work ('fx' + $script:Counter)
        $system = Join-Path $dir 'System32'
        [void][IO.Directory]::CreateDirectory($system)
        [void][IO.Directory]::CreateDirectory((Join-Path $dir 'Logs'))
        [void][IO.Directory]::CreateDirectory((Join-Path $dir 'tmp'))
        Copy-Item -LiteralPath $script:FakeLogman -Destination (Join-Path $system 'logman.exe')
        Copy-Item -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') -Destination (Join-Path $system 'cmd.exe')
        [pscustomobject]@{ Dir = $dir; Root = (Join-Path $dir 'Logs\ExchangeLogReport'); Tmp = (Join-Path $dir 'tmp'); Calls = (Join-Path $dir 'calls.txt'); Copy = (Join-Path $dir 'import.xml'); Outside = (Join-Path $dir 'outside') }
    }

    function Set-RootKind($Fixture, [string]$Kind) {
        $root = $Fixture.Root
        $run = { param($name, $bytes, $age)
            $folder = Join-Path $root $name
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllBytes((Join-Path $folder 'counters.csv'), [byte[]]::new($bytes))
            (Get-Item -LiteralPath $folder).CreationTime = [datetime]::Now.AddHours($age)
        }
        switch ($Kind) {
            'absent' { }
            'empty' { [void][IO.Directory]::CreateDirectory($root) }
            'runs' { [void][IO.Directory]::CreateDirectory($root); & $run 'SRV_20261203-000001' 100 -2; & $run 'SRV_20261203-000002' 100 -1 }
            'large' { [void][IO.Directory]::CreateDirectory($root); & $run 'SRV_20261203-000001' 2621440 -2; & $run 'SRV_20261203-000002' 100 -1 }
            'foreign' { [void][IO.Directory]::CreateDirectory($root); & $run 'SRV_20261203-000001' 100 -2; [void][IO.Directory]::CreateDirectory((Join-Path $root 'other')) }
            'foreignfile' { [void][IO.Directory]::CreateDirectory($root); [IO.File]::WriteAllText((Join-Path $root 'x.txt'), 'x') }
            'junction' {
                [void][IO.Directory]::CreateDirectory($Fixture.Outside); [IO.File]::WriteAllText((Join-Path $Fixture.Outside 'keep.txt'), 'keep')
                [void](New-Item -ItemType Junction -Path $root -Target $Fixture.Outside)
            }
            'runlink' {
                [void][IO.Directory]::CreateDirectory($Fixture.Outside); [IO.File]::WriteAllText((Join-Path $Fixture.Outside 'keep.txt'), 'keep')
                [void][IO.Directory]::CreateDirectory($root)
                [void](New-Item -ItemType Junction -Path (Join-Path $root 'SRV_20261203-000001') -Target $Fixture.Outside)
            }
        }
    }

    function Remove-Fixture($Fixture) {
        # A link is removed as a link, never through its target.
        foreach ($path in $Fixture.Root, (Join-Path $Fixture.Root 'SRV_20261203-000001')) {
            if (Test-Path -LiteralPath $path) {
                $item = Get-Item -LiteralPath $path -Force
                if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($path) }
            }
        }
        if (Test-Path -LiteralPath $Fixture.Dir) { Remove-Item -LiteralPath $Fixture.Dir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    # Runs a block in Windows PowerShell 5.1: the Windows folder is the fixture, the temporary folder is the fixture's, the two cmdlets of the task scheduler are stand-ins.
    function Invoke-Block {
        param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)]$Fixture, [hashtable]$Environment = @{}, [switch]$Constrained, [string]$Task = 'ok', [string]$Culture, [string]$Sddl, [string]$Registered, [string]$Random)
        $prelude = @(
            '$null = Get-Acl -LiteralPath $env:SystemRoot'
            "`$env:SystemRoot = '$($Fixture.Dir)'"
            "`$env:TEMP = '$($Fixture.Tmp)'"
            'function Get-ScheduledTask { if ($env:FAKE_TASK -eq ''missing'') { throw ''no task'' }; [pscustomobject]@{ State = ''Ready''; Triggers = 1..24 } }'
            'function Get-ScheduledTaskInfo { [pscustomobject]@{ LastTaskResult = 0x41303; NextRunTime = [datetime]''2026-12-04 00:00:00'' } }'
        )
        if ($Culture) { $prelude = @("[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('$Culture')") + $prelude }
        if ($Sddl) { $prelude += 'function Get-Acl { param($LiteralPath) [pscustomobject]@{ Sddl = $env:FAKE_SDDL } }' }
        if ($Random) { $prelude += "function Get-Random { $Random }" }
        if ($Constrained) { $prelude += '$ExecutionContext.SessionState.LanguageMode = ''ConstrainedLanguage''' }
        $file = Join-Path $Fixture.Dir 'run.ps1'
        [IO.File]::WriteAllText($file, (($prelude -join "`r`n") + "`r`n" + $Text), [Text.UTF8Encoding]::new($true))
        $info = [Diagnostics.ProcessStartInfo]::new((Get-Command powershell.exe).Source)
        foreach ($argument in '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $file) { $info.ArgumentList.Add($argument) }
        $info.UseShellExecute = $false; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true; $info.CreateNoWindow = $true
        [void]$info.Environment.Remove('PSModulePath')
        $info.Environment['FAKE_LOGMAN_LOG'] = $Fixture.Calls
        $info.Environment['FAKE_LOGMAN_XMLCOPY'] = $Fixture.Copy
        $info.Environment['FAKE_TASK'] = $Task
        if ($Sddl) { $info.Environment['FAKE_SDDL'] = $Sddl }
        if ($Registered) { $info.Environment['FAKE_LOGMAN_EXPORTSOURCE'] = $Registered }
        foreach ($key in $Environment.Keys) { $info.Environment[$key] = [string]$Environment[$key] }
        $process = [Diagnostics.Process]::Start($info)
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(120000)) { $process.Kill($true) }
        $calls = @(if (Test-Path -LiteralPath $Fixture.Calls) { [IO.File]::ReadAllLines($Fixture.Calls) })
        [pscustomobject]@{
            Lines = @(($stdout.Result -split "`r?`n") | Where-Object { $_ -ne '' }); Error = $stderr.Result; Calls = @($calls)
            Xml = $(if (Test-Path -LiteralPath $Fixture.Copy) { [IO.File]::ReadAllText($Fixture.Copy) } else { $null })
        }
    }

    # The permissions of a folder made under the Windows folder Logs by an elevated administrator, as Windows gives them: owner Administrators, full control for TrustedInstaller, SYSTEM and Administrators, read for Users and the application packages.
    $script:TrustedInstaller = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
    $script:AdminSddl = "O:BAG:SYD:PAI(A;ID;FA;;;$($script:TrustedInstaller))(A;CIIOID;GA;;;$($script:TrustedInstaller))(A;ID;FA;;;SY)(A;OICIIOID;GA;;;SY)(A;ID;FA;;;BA)(A;OICIIOID;GA;;;BA)(A;ID;0x1200a9;;;BU)(A;OICIIOID;GXGR;;;BU)(A;OICIIOID;GA;;;CO)(A;ID;0x1200a9;;;AC)(A;OICIIOID;GXGR;;;AC)(A;ID;0x1200a9;;;S-1-15-2-2)(A;OICIIOID;GXGR;;;S-1-15-2-2)"

    # What "logman export" gives for a set that holds the definition: the name of the set and the empty elements of the task, besides the definition. -Replace: text to find and its replacement; -Encoding: Unicode (a byte order mark), BigEndianUnicode, UTF8, or Raw16 (UTF-16 without a mark).
    function New-Registered($Fixture, [string]$Role = 'Mailbox', [System.Collections.IDictionary]$Replace = @{}, [string]$Encoding = 'Unicode', [string]$Add = '') {
        $xml = (Get-ExlCounterSetBlock -Role $Role).Xml
        $head = "<DataCollectorSet>`n  <Name>ExchangeLogReport-Counters</Name>`n  <Status>0</Status>`n  <Task></Task>`n  <TaskArguments></TaskArguments>`n  <TaskUserTextArguments></TaskUserTextArguments>`n"
        $text = $xml.Replace("<DataCollectorSet>`n", $head).Replace("</DataCollectorSet>`n", $Add + "</DataCollectorSet>`n")
        foreach ($key in $Replace.Keys) { $text = $text.Replace([string]$key, [string]$Replace[$key]) }
        $path = Join-Path $Fixture.Dir 'registered-source.xml'
        $bytes = switch ($Encoding) {
            'Raw16' { [Text.UnicodeEncoding]::new($false, $false).GetBytes($text) }
            'UTF8' { [Text.UTF8Encoding]::new($false).GetBytes($text) }
            default { [Text.Encoding]::Unicode.GetPreamble() + [Text.Encoding]::Unicode.GetBytes($text) }
        }
        [IO.File]::WriteAllBytes($path, $bytes)
        return $path
    }

    # Create, as an elevated administrator would run it: the folder under Logs has the permissions Windows gives, and the registered definition is the one that was written.
    function Invoke-Create($Fixture, [string]$Role = 'Mailbox', [hashtable]$Environment = @{}, [switch]$Constrained, [string]$Sddl = $script:AdminSddl, [string]$Registered, [string]$Random, [string]$Culture) {
        if (-not $Registered) { $Registered = New-Registered $Fixture $Role }
        $arguments = @{ Text = (Get-ExlCounterSetBlock -Role $Role).Create; Fixture = $Fixture; Environment = $Environment; Sddl = $Sddl; Registered = $Registered }
        if ($Random) { $arguments.Random = $Random }
        if ($Culture) { $arguments.Culture = $Culture }
        Invoke-Block @arguments -Constrained:$Constrained
    }

    function Test-Lines($Lines, [string[]]$Expect, [string[]]$Not = @()) {
        foreach ($pattern in $Expect) { @($Lines | Where-Object { $_ -match $pattern }).Count | Should -BeGreaterThan 0 -Because "a line matches $pattern in: $($Lines -join ' | ')" }
        foreach ($pattern in $Not) { @($Lines | Where-Object { $_ -match $pattern }).Count | Should -Be 0 -Because "no line matches $pattern in: $($Lines -join ' | ')" }
    }

    # ------------------------------------------------------------------ the command
    function New-Server([string]$Name, [string]$Role = 'Mailbox', [string]$Origin = 'Default') { [pscustomobject]@{ Name = $Name; Role = $Role; RoleOrigin = $Origin } }
    function Get-PrintedCommand($Servers) {
        $items = @(Invoke-ExlCounterSetCommand -Settings ([pscustomobject]@{ Servers = @($Servers) }) 6>&1)
        [pscustomobject]@{
            Result = @($items | Where-Object { $_ -isnot [Management.Automation.InformationRecord] })[0]
            Text = Remove-Ansi ((@($items | Where-Object { $_ -is [Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData }) -join "`n"))
        }
    }

    $script:FakeLogman = if ($script:Windows51) { New-FakeLogman } else { $null }
}

AfterAll {
    [Threading.Thread]::CurrentThread.CurrentCulture = $script:Previous
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) {
        foreach ($link in Get-ChildItem -LiteralPath $script:Work -Recurse -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) { [IO.Directory]::Delete($link.FullName) }
        Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'The constants of the collector set' {
    It 'compiles the definition and the blocks for the report, the status and the portal, and not for a collection, which never prints them' {
        $flavours = Get-EngineSourceFlavours 'Engine.CounterSet.cs'
        $flavours.Collection | Should -BeFalse
        $flavours.Report | Should -BeTrue
        $flavours.Portal | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Root 'src\Engine.CounterSet.cs') | Should -BeTrue
    }

    It 'keeps the folder of the runs under the Windows folder, reachable through the share of the Windows folder whatever the system drive' {
        [ExchangeLogReport.CounterSetNames]::RootRelative | Should -BeExactly 'Logs\ExchangeLogReport'
        [ExchangeLogReport.CounterSetNames]::ShareName | Should -BeExactly 'ADMIN$'
        [ExchangeLogReport.CounterSetNames]::SetName | Should -BeExactly 'ExchangeLogReport-Counters'
        [ExchangeLogReport.CounterSetDefinition]::RootPath | Should -BeExactly '%SystemRoot%\Logs\ExchangeLogReport'
        [ExchangeLogReport.CounterSetNames]::RootDefinition | Should -BeExactly ([ExchangeLogReport.CounterSetDefinition]::RootPath)
        [ExchangeLogReport.CounterSetNames]::ShareRoot('EXCH01') | Should -BeExactly '\\EXCH01\ADMIN$\Logs\ExchangeLogReport'
    }

    It 'holds the sizes and the rhythm of the definition: 59-minute runs, 24 schedules, 4 MB, 72 folders, 64 MB' {
        [ExchangeLogReport.CounterSetDefinition]::RunSeconds | Should -Be 3540
        [ExchangeLogReport.CounterSetDefinition]::SampleSeconds | Should -Be 60
        [ExchangeLogReport.CounterSetDefinition]::RunSizeLimitMB | Should -Be 4
        [ExchangeLogReport.CounterSetDefinition]::MaxFolders | Should -Be 72
        [ExchangeLogReport.CounterSetDefinition]::MaxSizeMB | Should -Be 64
        [ExchangeLogReport.CounterSetDefinition]::Schedules | Should -Be 24
        [ExchangeLogReport.CounterSetDefinition]::CounterFileBase + '.csv' | Should -BeExactly ([ExchangeLogReport.CounterSetNames]::FileName)
    }
}

Describe 'The definition of the set, generated from the list of the counters' {
    It 'is, for <_>, the definition that the golden file holds: the shape of a set that works, with the names of the product' -ForEach $script:Roles {
        $golden = Get-Normalised ([IO.File]::ReadAllText((Join-Path $script:Fixtures ($_ + '.xml'))))
        Get-Normalised ([ExchangeLogReport.CounterSetDefinition]::Xml($_)) | Should -BeExactly $golden
    }

    It 'is well-formed XML with the documented structure for <_>' -ForEach $script:Roles {
        $document = [xml][ExchangeLogReport.CounterSetDefinition]::Xml($_)
        $set = $document.DataCollectorSet
        $set.Duration | Should -Be '3540'
        $set.SchedulesEnabled | Should -Be '-1'
        $set.RootPath | Should -BeExactly '%SystemRoot%\Logs\ExchangeLogReport'
        $set.SegmentMaxSize | Should -Be '4'
        $set.SubdirectoryFormat | Should -Be '3'
        $set.SubdirectoryFormatPattern | Should -BeExactly 'yyyyMMdd\-NNNNNN'
        $set.UserAccount | Should -BeExactly 'SYSTEM'
        $set.StopOnCompletion | Should -Be '0'
        $set.Description | Should -BeExactly 'ExchangeLogReport performance counters. Remove: logman stop ExchangeLogReport-Counters, then logman delete ExchangeLogReport-Counters'
        $set.Description | Should -Not -Match '"'
        $collector = $set.PerformanceCounterDataCollector
        $collector.FileName | Should -BeExactly 'counters'
        $collector.SampleInterval | Should -Be '60'
        $collector.LogFileFormat | Should -Be '0'
        $collector.LogAppend | Should -Be '0'
        $collector.LogCircular | Should -Be '0'
        $collector.LogOverwrite | Should -Be '0'
        @($set.Schedule).Count | Should -Be 24
        for ($hour = 0; $hour -lt 24; $hour++) {
            @($set.Schedule)[$hour].StartTime | Should -BeExactly ('{0:00}:00:00' -f $hour)
            @($set.Schedule)[$hour].StartDate | Should -BeExactly '1/1/2026'
            @($set.Schedule)[$hour].Days | Should -Be '127'
        }
        $set.DataManager.Enabled | Should -Be '-1'
        $set.DataManager.MaxFolderCount | Should -Be '72'
        $set.DataManager.MaxSize | Should -Be '64'
        $set.DataManager.ResourcePolicy | Should -Be '1'
    }

    It 'has no start-up trigger, no task to run, no alert, no account, no password and no server name for <_>' -ForEach $script:Roles {
        $xml = [ExchangeLogReport.CounterSetDefinition]::Xml($_)
        foreach ($element in 'Task', 'TaskArguments', 'TaskUserTextArguments', 'Password', 'RunAs', 'Server', 'Security', 'Alert', 'TraceDataCollector', 'AlertDataCollector', 'Trigger') {
            $xml | Should -Not -Match ("<$element[ >]") -Because $element
        }
        foreach ($name in $env:COMPUTERNAME, $env:USERNAME, $env:USERDOMAIN) { if ($name -and $name.Length -gt 3) { $xml | Should -Not -Match ([regex]::Escape($name)) } }
        $xml | Should -Not -Match '\\\\[A-Za-z0-9]'
    }

    It 'is made of the elements of a closed list, and none of them names a program, a script or a task, for <_>' -ForEach $script:Roles {
        $definition = [ExchangeLogReport.CounterSetDefinition]
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Static'
        $allowed = @($definition.GetMethod('AllowedElementNames', $flags).Invoke($null, @()))
        $forbidden = @($definition.GetMethod('ForbiddenElementNames', $flags).Invoke($null, @()))
        $document = [xml]$definition::Xml($_)
        $names = @($document.SelectNodes('//*') | ForEach-Object { $_.LocalName } | Sort-Object -Unique)
        $names.Count | Should -BeGreaterThan 20
        foreach ($name in $names) {
            $name | Should -BeIn $allowed -Because "$name is an element the definition may have"
            $name | Should -Not -BeIn $forbidden -Because $name
            $name | Should -Not -Match '^(Task|TaskArguments|TaskUserTextArguments|TaskName|Executable|Command|CommandLine|Script|Program|Action|TriggerDataCollectorSet)$' -Because $name
            $name | Should -Not -Match 'Command|^Script|Program|Executable|Action|Alert|Trigger|Password|Credential' -Because $name
        }
        @($document.SelectNodes('//*') | Where-Object { $_.LocalName -like 'Task*' } | ForEach-Object { $_.LocalName + '=' + $_.InnerText }) | Should -Be @('TaskRunAsSelf=0') -Because 'the only element about a task is the flag that no task runs as the user'
        foreach ($name in $forbidden) { $names | Should -Not -Contain $name }
    }

    It 'refuses to generate a definition that has an element that names a program, a script or a task, or an element that is not in the list' {
        $assert = [ExchangeLogReport.CounterSetDefinition].GetMethod('AssertNoProgram', [Reflection.BindingFlags]'NonPublic,Public,Static')
        $good = [ExchangeLogReport.CounterSetDefinition]::Xml('Mailbox')
        { $assert.Invoke($null, @($good)) } | Should -Not -Throw
        foreach ($element in 'Task', 'TaskArguments', 'TaskUserTextArguments', 'Executable', 'Command', 'Script', 'Program', 'Action', 'TriggerDataCollectorSet', 'AlertDataCollector') {
            $bad = $good.Replace('</DataCollectorSet>', "  <$element>x</$element>`n</DataCollectorSet>")
            { $assert.Invoke($null, @($bad)) } | Should -Throw -ExpectedMessage '*names a program, a script or a task*' -Because $element
        }
        { $assert.Invoke($null, @($good.Replace('</DataCollectorSet>', "  <Extra>x</Extra>`n</DataCollectorSet>"))) } | Should -Throw -ExpectedMessage '*not in the list*'
    }

    It 'asks the block to look for the elements of a program in what Windows registered, and they are elements the generator never writes' {
        $programs = [ExchangeLogReport.CounterSetBlocks]::ProgramElements -split '\|'
        $programs.Count | Should -BeGreaterThan 5
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Static'
        $forbidden = @([ExchangeLogReport.CounterSetDefinition].GetMethod('ForbiddenElementNames', $flags).Invoke($null, @()))
        $allowed = @([ExchangeLogReport.CounterSetDefinition].GetMethod('AllowedElementNames', $flags).Invoke($null, @()))
        foreach ($name in $programs) { $name | Should -BeIn $forbidden; $name | Should -Not -BeIn $allowed }
        [ExchangeLogReport.CounterSetBlocks]::DefinitionParent | Should -BeExactly 'Logs'
    }

    It 'holds every counter of the list for <_>, once as a path and once as a display name, and nothing else' -ForEach $script:Roles {
        $role = $_
        $xml = [ExchangeLogReport.CounterSetDefinition]::Xml($role)
        $paths = @(Get-XmlCounterPaths $xml)
        $names = @([regex]::Matches($xml, '(?m)^\s*<CounterDisplayName>(.*)</CounterDisplayName>\r?$') | ForEach-Object { [Net.WebUtility]::HtmlDecode($_.Groups[1].Value) })
        $names | Should -Be $paths
        ($paths | Select-Object -Unique).Count | Should -Be $paths.Count
        $listed = @(Get-ListedCounters $role)
        $split = @($paths | ForEach-Object { Split-CounterPath $_ })
        foreach ($counter in $listed) {
            $mine = @($split | Where-Object { $_.Object -ceq $counter.Object -and $_.Name -ceq $counter.Name })
            $mine.Count | Should -BeGreaterThan 0 -Because "$($counter.Object) $($counter.Name)"
            if ($counter.Kind -eq 'None') { @($mine | Where-Object { $null -ne $_.Instance }).Count | Should -Be 0 -Because "$($counter.Name) has no instance" }
            else { @($mine | Where-Object { $null -eq $_.Instance }).Count | Should -Be 0 -Because "$($counter.Name) has an instance" }
        }
        foreach ($path in $split) {
            @($listed | Where-Object { $_.Object -ceq $path.Object -and $_.Name -ceq $path.Name }).Count | Should -Be 1 -Because "$($path.Object) $($path.Name) is in the list of $role"
        }
        $paths.Count | Should -Be $(if ($role -eq 'Mailbox') { 49 } else { 24 })
        if ($role -eq 'Edge') { @($split | Where-Object { $_.Object -match 'MSExchange (MapiHttp|RpcClientAccess|HttpProxy|ActiveSync|OWA|Replication|Database|ADAccess)|MSExchangeIS|MSExchangeWS|ASP\.NET|Netlogon' }).Count | Should -Be 0 }
    }

    It 'writes the instance of every path in a form the rule of its counter accepts, and the processes of the back pressure one path each' {
        $names = [ExchangeLogReport.CounterSetDefinition].GetMethod('ThrottlingProcessNames', [Reflection.BindingFlags]'NonPublic,Public,Static').Invoke($null, @())
        $names.Count | Should -Be 4
        $tryColumn = $script:Catalogue.GetMethod('TryColumn', [Reflection.BindingFlags]'NonPublic,Public,Static')
        foreach ($name in $names) {
            $arguments = [object[]]@("\\SRV\MSExchangeTransport ResourceThrottling($name)\Backpressure: Current Sustained Time in seconds", $null, $null)
            $tryColumn.Invoke($null, $arguments) | Should -BeTrue -Because $name
        }
        $paths = [ExchangeLogReport.CounterSetDefinition]::Paths('Mailbox')
        @($paths | Where-Object { $_ -like '*ResourceThrottling(*' }).Count | Should -Be 4
        foreach ($path in $paths | Where-Object { $_ -match '\((_total|_Total)\)' }) {
            $arguments = [object[]]@(('\\SRV' + $path), $null, $null)
            $tryColumn.Invoke($null, $arguments) | Should -BeTrue -Because $path
        }
    }

    It 'takes the role in any letter case and refuses another role' {
        [ExchangeLogReport.CounterSetDefinition]::Xml('mailbox') | Should -BeExactly ([ExchangeLogReport.CounterSetDefinition]::Xml('MAILBOX'))
        [ExchangeLogReport.CounterSetDefinition]::NormalRole('eDGE') | Should -BeExactly 'Edge'
        { [ExchangeLogReport.CounterSetDefinition]::Xml('Hub') } | Should -Throw
        { [ExchangeLogReport.CounterSetBlocks]::Build($null) } | Should -Throw
    }

    It 'is the same text every time' {
        [ExchangeLogReport.CounterSetDefinition]::Xml('Mailbox') | Should -BeExactly ([ExchangeLogReport.CounterSetDefinition]::Xml('Mailbox'))
    }
}

Describe 'The text of the blocks' {
    BeforeAll {
        $script:Allowed = 'Join-Path', 'Remove-Item', 'Test-Path', 'Get-Item', 'Get-ChildItem', 'Get-ScheduledTask', 'Get-ScheduledTaskInfo', 'Get-Acl', 'Sort-Object', 'Out-Null', 'New-Item', 'Out-File', 'Get-Content', 'Get-Random'
        $script:Variables = 'name', 'root', 'logman', 'xml', 'file', 'code', 'other', 'item', 'entry', 'task', 'info', 'folders', 'bytes', 'tenths', 'folder', 'csv', 'env:SystemRoot', 'LASTEXITCODE', 'written', 'problem', 'made', 'parent', 'copy', 'sddl', 'rest', 'read', 'registered', 'given', 'differences', 'Matches'
        $script:Kinds = 'Create', 'Check', 'RemoveSet', 'RemoveFolders'
    }

    It 'is produced by the one function, and is the same for the same role every time' {
        foreach ($role in 'Mailbox', 'Edge') {
            $a = Get-ExlCounterSetBlock -Role $role
            $b = Get-ExlCounterSetBlock -Role $role.ToLowerInvariant()
            foreach ($kind in $script:Kinds) { $a.$kind | Should -BeExactly $b.$kind -Because "$role $kind" }
            $a.Role | Should -BeExactly $role
            $a.Xml | Should -BeExactly ([ExchangeLogReport.CounterSetDefinition]::Xml($role))
        }
        { Get-ExlCounterSetBlock -Role 'Hub' } | Should -Throw
        (Get-Command Get-ExlCounterSetBlock).Parameters.Keys | Where-Object { $_ -in 'Server', 'ServerName', 'Path', 'Root', 'Name', 'ComputerName', 'Credential' } | Should -BeNullOrEmpty
    }

    It 'differs between the roles by the XML only' {
        $mailbox = Get-ExlCounterSetBlock -Role Mailbox
        $edge = Get-ExlCounterSetBlock -Role Edge
        $mailbox.Check | Should -BeExactly $edge.Check
        $mailbox.RemoveSet | Should -BeExactly $edge.RemoveSet
        $mailbox.RemoveFolders | Should -BeExactly $edge.RemoveFolders
        $mailbox.Create.Replace($mailbox.Xml, '') | Should -BeExactly $edge.Create.Replace($edge.Xml, '')
        $mailbox.Create | Should -Match '(?m)^\$xml = @''$'
        $mailbox.Create.Contains($mailbox.Xml + '''@') | Should -BeTrue
    }

    It 'holds nothing of this computer, of the user or of the configuration' {
        foreach ($role in $script:Roles) {
            $blocks = Get-ExlCounterSetBlock -Role $role
            foreach ($kind in $script:Kinds) {
                foreach ($name in $env:COMPUTERNAME, $env:USERNAME, $env:USERDOMAIN, $env:USERPROFILE, $env:TEMP, $env:SystemRoot) {
                    if ($name -and $name.Length -gt 3) { $blocks.$kind | Should -Not -Match ([regex]::Escape($name)) -Because "$role $kind holds '$name'" }
                }
            }
        }
    }

    It 'parses, as Windows PowerShell 5.1 syntax and as PowerShell 7 syntax: <_>' -ForEach $script:Roles {
        $blocks = Get-ExlCounterSetBlock -Role $_
        $files = foreach ($kind in $script:Kinds) { $path = Join-Path $script:Work ("$_-$kind.ps1"); [IO.File]::WriteAllText($path, $blocks.$kind, [Text.UTF8Encoding]::new($true)); $path }
        foreach ($kind in $script:Kinds) { (Get-Parsed $blocks.$kind).Errors.Count | Should -Be 0 -Because "$kind with the PowerShell 7 parser" }
        if (-not $script:Windows51) { Set-ItResult -Skipped -Because 'Windows PowerShell 5.1 is not on this computer'; return }
        $checker = Join-Path $script:Work 'parse51.ps1'
        [IO.File]::WriteAllText($checker, 'foreach ($f in $args) { $e = $null; $t = $null; [void][Management.Automation.Language.Parser]::ParseFile($f, [ref]$t, [ref]$e); "$([IO.Path]::GetFileName($f))|$($e.Count)|$($PSVersionTable.PSVersion.Major)" }')
        $answers = @(Invoke-WindowsPowerShell (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $checker) + $files))
        $answers.Count | Should -Be 4
        foreach ($answer in $answers) { $answer | Should -Match '\|0\|5$' -Because $answer }
    }

    It 'uses only the allowed commands, the allowed variables, no method call and no string that expands, in <_>' -ForEach $script:Roles {
        $blocks = Get-ExlCounterSetBlock -Role $_
        foreach ($kind in $script:Kinds) {
            $ast = (Get-Parsed $blocks.$kind).Ast
            foreach ($command in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                $name = $command.GetCommandName()
                if ($name) { $name | Should -BeIn $script:Allowed -Because "$kind calls $name" }
                else {
                    $command.InvocationOperator | Should -Be 'Ampersand'
                    $text = $command.Extent.Text
                    $text | Should -Match '^& (\$logman (import -n \$name -xml \$file|export -n \$name -xml \$copy|query \$name|stop \$name|delete \$name)|\(Join-Path \$env:SystemRoot ''System32\\cmd\.exe''\) /c rd /s /q \$root)$' -Because "${kind}: $text"
                }
            }
            foreach ($variable in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) {
                $variable.VariablePath.UserPath | Should -BeIn $script:Variables -Because "$kind uses `$$($variable.VariablePath.UserPath)"
            }
            $ast.FindAll({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true).Count | Should -Be 0 -Because "$kind calls no method"
            $ast.FindAll({ param($n) $n -is [Management.Automation.Language.ExpandableStringExpressionAst] }, $true).Count | Should -Be 0 -Because "$kind has no string that expands"
            $ast.FindAll({ param($n) $n -is [Management.Automation.Language.UsingExpressionAst] -or $n -is [Management.Automation.Language.ScriptBlockExpressionAst] }, $true).Count | Should -Be 0 -Because "$kind has no script block to run"
            foreach ($type in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.TypeConstraintAst] -or $n -is [Management.Automation.Language.TypeExpressionAst] }, $true)) { $type.TypeName.Name | Should -BeExactly 'string' }
        }
    }

    It 'keeps else, elseif, catch and finally on the line of the brace that closes the branch before them, so that a console that takes a pasted block line by line accepts it' {
        foreach ($role in $script:Roles) {
            $blocks = Get-ExlCounterSetBlock -Role $role
            foreach ($kind in $script:Kinds) {
                $lines = $blocks.$kind -split "`n"
                @($lines | Where-Object { $_ -match '^\s*(else|elseif|catch|finally)\b' }).Count | Should -Be 0 -Because "$role $kind"
                @($lines | Where-Object { $_ -match "`t|\s+$" }).Count | Should -Be 0 -Because "$role $kind has no tab and no trailing space"
            }
        }
    }

    It 'calls logman.exe by its path in the Windows folder, and no other program than cmd.exe there' {
        foreach ($role in $script:Roles) {
            $blocks = Get-ExlCounterSetBlock -Role $role
            foreach ($kind in $script:Kinds) {
                $text = $blocks.$kind
                $text | Should -Match '(?m)^\$logman = Join-Path \$env:SystemRoot ''System32\\logman\.exe''$'
                @([regex]::Matches($text, '(?<![$\\])\blogman\b') | Where-Object { $_.Value -ceq 'logman' }).Count | Should -Be $(if ($kind -eq 'Create') { 2 } else { 0 }) -Because "$role ${kind}: the word logman is the program name only through `$logman (Create has the description of the set in its XML)"
                ([regex]::Matches($text, '(?i)\b[A-Za-z0-9_-]+\.(exe|com|bat|cmd)\b') | ForEach-Object { $_.Value.ToLowerInvariant() } | Sort-Object -Unique) | Where-Object { $_ -notin 'logman.exe', 'cmd.exe', 'counters.csv' } | Should -BeNullOrEmpty
            }
        }
    }

    It 'has no credential prompt, no password, no group change, no download, no remote call and no expression to run' {
        $forbidden = 'Invoke-Expression', '\biex\b', 'Invoke-Command', 'Invoke-WebRequest', 'Invoke-RestMethod', 'Start-BitsTransfer', 'DownloadString', 'DownloadFile', 'WebClient', 'Get-Credential', 'Read-Host', 'Get-Secret', 'SecureString',
            'ConvertTo-SecureString', 'Add-LocalGroupMember', 'net(\.exe)? +localgroup', 'Add-ADGroupMember', 'New-PSSession', 'Enter-PSSession', '-ComputerName', '-Credential', '-Password', 'psexec', 'Start-Process', 'Register-ScheduledTask',
            'New-ScheduledTask', 'schtasks', 'Set-ScheduledTask', 'Disable-ScheduledTask', 'Unregister-ScheduledTask', 'New-Object', '-ComObject', 'Add-Type', 'Set-ExecutionPolicy', '\[Reflection', 'FromBase64String', 'http:', 'https:', '\\\\\\\\',
            'logman +(start|update|create|-s )', 'logman +\S+ .*-s ', ' -s \$'
        foreach ($role in $script:Roles) {
            $blocks = Get-ExlCounterSetBlock -Role $role
            foreach ($kind in $script:Kinds) {
                foreach ($pattern in $forbidden) { $blocks.$kind | Should -Not -Match $pattern -Because "$role ${kind}: $pattern" }
            }
        }
    }

    It 'never starts the set and never edits a task of Windows' {
        foreach ($role in $script:Roles) {
            $blocks = Get-ExlCounterSetBlock -Role $role
            $verbs = foreach ($kind in $script:Kinds) { [regex]::Matches($blocks.$kind, '(?m)^\s*&\s+\$logman\s+(\S+)') | ForEach-Object { $_.Groups[1].Value } }
            @($verbs | Sort-Object -Unique) | Should -Be @('delete', 'export', 'import', 'query', 'stop')
            ($blocks.Create + $blocks.Check + $blocks.RemoveSet + $blocks.RemoveFolders) | Should -Not -Match 'logman \S*start'
        }
        $check = (Get-ExlCounterSetBlock -Role Mailbox).Check
        $check | Should -Match 'Get-ScheduledTask -TaskPath ''\\Microsoft\\Windows\\PLA\\'''
    }

    It 'writes the definition nowhere that a program of the user can write: no variable that names a folder of the user, a new folder under the Windows folder, a file that is never overwritten' {
        foreach ($role in $script:Roles) {
            foreach ($kind in $script:Kinds) {
                (Get-ExlCounterSetBlock -Role $role).$kind | Should -Not -Match '(?i)\$env:(TEMP|TMP|USERPROFILE|APPDATA|LOCALAPPDATA|PUBLIC|ProgramData|HOMEPATH)' -Because "$role $kind"
            }
        }
        $create = (Get-ExlCounterSetBlock -Role Mailbox).Create
        $create | Should -Match '(?m)^\$parent = Join-Path \$env:SystemRoot ''Logs''$'
        $create | Should -Match 'New-Item -ItemType Directory -Path \$folder -ErrorAction Stop'
        $create | Should -Match 'Out-File -LiteralPath \$file -Encoding Unicode -NoClobber -ErrorAction Stop'
        $create | Should -Not -Match 'Set-Content'
        $create | Should -Not -Match 'Remove-Item[^\r\n]*-Recurse'
    }

    It 'says in Create that the first run starts at the next full hour' {
        (Get-ExlCounterSetBlock -Role Mailbox).Create | Should -Match 'starts the first run at the next full hour'
    }

    It 'has a pattern for the run folders that accepts what the engine accepts and refuses what it refuses' {
        $pattern = [ExchangeLogReport.CounterSetBlocks]::RunFolderPattern
        foreach ($name in 'EXCH01_20261202-000001', 'A_20261202-000099', 'srv-1.x_20261231-123456') {
            [ExchangeLogReport.CounterSetNames]::IsRunFolderName($name) | Should -BeTrue
            $name | Should -Match $pattern
        }
        foreach ($name in 'EXCH01', '_20261202-000001', 'EXCH01_20261202_000001', 'EXCH01_2026120-000001', 'EXCH01_20261202-00000a', 'EX CH_20261202-000001', '..', 'EXCH01_20261202-0000011', 'other') {
            $name | Should -Not -Match $pattern -Because $name
        }
    }
}

Describe 'The blocks, run in Windows PowerShell 5.1 against a stand-in logman.exe' -Skip:(-not $script:Windows51) {
    It 'Create: <Case>' -ForEach $script:CreateCases {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture $Root
            $blocks = Get-ExlCounterSetBlock -Role Mailbox
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = $Import }
            Test-Lines $run.Lines $Expect
            $run.Calls.Count | Should -Be $Calls
            if ($Calls) {
                $run.Calls[0] | Should -Match '^import -n ExchangeLogReport-Counters -xml .*[\\/]Logs[\\/]ExchangeLogReport-Counters-\d+[\\/]definition\.xml$'
                Get-Normalised $run.Xml | Should -BeExactly (Get-Normalised $blocks.Xml)
                @(Get-ChildItem -LiteralPath $fixture.Tmp).Count | Should -Be 0 -Because 'the temporary folder of the user is not used'
                @(Get-ChildItem -LiteralPath (Join-Path $fixture.Dir 'Logs') -Force | Where-Object Name -ne 'ExchangeLogReport').Count | Should -Be 0 -Because 'the folder of the definition and its files are removed'
            }
            $run.Calls | Where-Object { $_ -match '^(start|stop|delete|update|create)' } | Should -BeNullOrEmpty
            if ($Root -in 'junction', 'runlink') { Get-Content -LiteralPath (Join-Path $fixture.Outside 'keep.txt') | Should -Be 'keep' }
            if ($Root -eq 'foreign') { Test-Path -LiteralPath (Join-Path $fixture.Root 'other') | Should -BeTrue }
        } finally { Remove-Fixture $fixture }
    }

    It 'Create writes the Edge definition for an Edge server' {
        $fixture = New-Fixture
        try {
            $blocks = Get-ExlCounterSetBlock -Role Edge
            $run = Invoke-Create $fixture -Role Edge -Environment @{ FAKE_LOGMAN_IMPORT = 0 }
            Test-Lines $run.Lines @('^Created\.', '^Registered: the name, the folder of the runs and the 24 counters are the ones that were written')
            Get-Normalised $run.Xml | Should -BeExactly (Get-Normalised $blocks.Xml)
            Get-Normalised $run.Xml | Should -BeExactly (Get-Normalised ([IO.File]::ReadAllText((Join-Path $script:Fixtures 'Edge.xml'))))
        } finally { Remove-Fixture $fixture }
    }

    It 'Create does the same in Constrained Language Mode' {
        $fixture = New-Fixture
        try {
            $blocks = Get-ExlCounterSetBlock -Role Mailbox
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Constrained
            Test-Lines $run.Lines @('^Created\.', '^Registered: the name, the folder of the runs and the 49 counters')
            $run.Error | Should -BeNullOrEmpty
            Get-Normalised $run.Xml | Should -BeExactly (Get-Normalised $blocks.Xml)
        } finally { Remove-Fixture $fixture }
    }

    It 'Create makes its folder under the Windows folder Logs, writes the definition in it with the name of the product, and removes the folder after the import, without the temporary folder of the user' {
        $fixture = New-Fixture
        try {
            Remove-Item -LiteralPath $fixture.Tmp -Recurse -Force
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 }
            $run.Error | Should -BeNullOrEmpty
            Test-Lines $run.Lines @('^Created\.')
            $run.Calls.Count | Should -Be 2
            $folder = [regex]::Match($run.Calls[0], '-xml (.*)[\\/]definition\.xml$').Groups[1].Value
            [IO.Path]::GetDirectoryName($folder) | Should -BeExactly (Join-Path $fixture.Dir 'Logs')
            [IO.Path]::GetFileName($folder) | Should -Match '^ExchangeLogReport-Counters-\d+$'
            $run.Calls[1] | Should -BeExactly ("export -n ExchangeLogReport-Counters -xml $folder\registered.xml")
            Test-Path -LiteralPath $folder | Should -BeFalse
            Test-Path -LiteralPath $fixture.Tmp | Should -BeFalse -Because 'nothing was made in the folder the user variable points to'
        } finally { Remove-Fixture $fixture }
    }

    It 'Create refuses a folder of the definition that an account other than the administrators could change, and imports nothing: <Case>' -ForEach $script:AclCases {
        $fixture = New-Fixture
        try {
            $sddl = "O:${Owner}G:SYD:PAI" + $Extra + $script:AdminSddl.Substring($script:AdminSddl.IndexOf('(A;'))
            foreach ($limited in $false, $true) {
                $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Sddl $sddl -Constrained:$limited
                $run.Error | Should -BeNullOrEmpty
                $run.Lines | Should -Be @('Refused: the folder for the definition could be changed by an account that is not an administrator. Nothing was changed.') -Because "constrained: $limited"
                $run.Calls.Count | Should -Be 0
                $run.Xml | Should -BeNullOrEmpty
                @(Get-ChildItem -LiteralPath (Join-Path $fixture.Dir 'Logs') -Force).Count | Should -Be 0 -Because 'the folder that was made is removed'
            }
        } finally { Remove-Fixture $fixture }
    }

    It 'Create refuses a folder of the definition with no list of permissions, and one without full control for SYSTEM' -ForEach @(@{ Sddl = 'O:BAG:SYD:NO_ACCESS_CONTROL' }, @{ Sddl = 'O:BAG:SY' }, @{ Sddl = 'O:BAG:SYD:PAI(A;ID;FA;;;BA)' }, @{ Sddl = '' }) {
        $fixture = New-Fixture
        try {
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Sddl $(if ($Sddl) { $Sddl } else { 'x' })
            $run.Lines | Should -Be @('Refused: the folder for the definition could be changed by an account that is not an administrator. Nothing was changed.')
            $run.Calls.Count | Should -Be 0
        } finally { Remove-Fixture $fixture }
    }

    It 'Create judges the real permissions of this computer: the Windows folder Logs is for the administrators, the Temp folder of Windows and the temporary folder of the user are not' {
        $root = [Environment]::GetEnvironmentVariable('SystemRoot')
        $expected = [ordered]@{}
        if ($env:GITHUB_ACTIONS -ne 'true') { $expected[(Join-Path $root 'Logs')] = $true }
        $expected[(Join-Path $root 'Temp')] = $false
        $expected[([IO.Path]::GetTempPath().TrimEnd('\'))] = $false
        foreach ($place in $expected.Keys) {
            if (-not (Test-Path -LiteralPath $place)) { continue }
            $sddl = (Get-Acl -LiteralPath $place).Sddl
            $fixture = New-Fixture
            try {
                $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Sddl $sddl
                if ($expected[$place]) {
                    Test-Lines $run.Lines @('^Created\.')
                } else {
                    Test-Lines $run.Lines @('^Refused: the folder for the definition could be changed by an account that is not an administrator')
                }
            } finally { Remove-Fixture $fixture }
        }
    }

    It 'Create judges the default permissions of the Windows folder Logs as Windows 11 and Windows Server give them, on any computer: <Case>' -ForEach @(
        @{
            Case     = 'the folder is left to the administrators'
            Accepted = $true
            Sddl     = 'O:SYG:SYD:AI(A;ID;FA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(A;CIIOID;GA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(A;ID;FA;;;SY)(A;OICIIOID;GA;;;SY)(A;ID;FA;;;BA)(A;OICIIOID;GA;;;BA)(A;ID;0x1200a9;;;BU)(A;OICIIOID;GXGR;;;BU)(A;OICIIOID;GA;;;CO)(A;ID;0x1200a9;;;AC)(A;OICIIOID;GXGR;;;AC)(A;ID;0x1200a9;;;S-1-15-2-2)(A;OICIIOID;GXGR;;;S-1-15-2-2)'
        }
        @{
            Case     = 'the users are given the right to write'
            Accepted = $false
            Sddl     = 'O:SYG:SYD:AI(A;ID;FA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(A;CIIOID;GA;;;S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464)(A;ID;FA;;;SY)(A;OICIIOID;GA;;;SY)(A;ID;FA;;;BA)(A;OICIIOID;GA;;;BA)(A;ID;0x1200a9;;;BU)(A;OICI;0x1301bf;;;BU)(A;OICIIOID;GA;;;CO)(A;ID;0x1200a9;;;AC)(A;OICIIOID;GXGR;;;AC)(A;ID;0x1200a9;;;S-1-15-2-2)(A;OICIIOID;GXGR;;;S-1-15-2-2)'
        }
    ) {
        $fixture = New-Fixture
        try {
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Sddl $Sddl
            if ($Accepted) {
                Test-Lines $run.Lines @('^Created\.')
            } else {
                $run.Lines | Should -Be @('Refused: the folder for the definition could be changed by an account that is not an administrator. Nothing was changed.')
                $run.Calls.Count | Should -Be 0
            }
        } finally { Remove-Fixture $fixture }
    }

    It 'Create refuses when the Windows folder Logs is a link, and writes nothing where the link goes' {
        $fixture = New-Fixture
        $link = Join-Path $fixture.Dir 'Logs'
        try {
            [void][IO.Directory]::CreateDirectory($fixture.Outside)
            Remove-Item -LiteralPath $link -Recurse -Force
            [void](New-Item -ItemType Junction -Path $link -Target $fixture.Outside)
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 }
            $run.Lines | Should -Be @('Refused: the Windows folder Logs is missing or is a link. Nothing was changed.')
            $run.Calls.Count | Should -Be 0
            @(Get-ChildItem -LiteralPath $fixture.Outside -Force).Count | Should -Be 0
        } finally {
            if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) }
            Remove-Fixture $fixture
        }
    }

    It 'Create refuses when the Windows folder Logs does not exist' {
        $fixture = New-Fixture
        try {
            Remove-Item -LiteralPath (Join-Path $fixture.Dir 'Logs') -Recurse -Force
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 }
            $run.Lines | Should -Be @('Refused: the Windows folder Logs is missing or is a link. Nothing was changed.')
            $run.Calls.Count | Should -Be 0
        } finally { Remove-Fixture $fixture }
    }

    It 'Create does not use a folder that exists already: it is neither written in nor removed' {
        $fixture = New-Fixture
        try {
            $taken = Join-Path $fixture.Dir 'Logs\ExchangeLogReport-Counters-42'
            [void][IO.Directory]::CreateDirectory($taken)
            [IO.File]::WriteAllText((Join-Path $taken 'definition.xml'), 'sentinel')
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Random '42'
            $run.Lines | Should -Be @('Refused: the folder for the definition cannot be created. Nothing was changed.')
            $run.Calls.Count | Should -Be 0
            [IO.File]::ReadAllText((Join-Path $taken 'definition.xml')) | Should -BeExactly 'sentinel'
            @(Get-ChildItem -LiteralPath $taken -Force).Count | Should -Be 1
        } finally { Remove-Fixture $fixture }
    }

    It 'Create compares what Windows registered with what it wrote: <Case>' -ForEach $script:RegisteredCases {
        $fixture = New-Fixture
        try {
            $xml = (Get-ExlCounterSetBlock -Role Mailbox).Xml
            $first = [regex]::Match($xml, '(?m)^\s*<Counter>.*</Counter>\r?\n').Value
            $replace = switch ($Change) {
                'name' { @{ '<Name>ExchangeLogReport-Counters</Name>' = '<Name>Other</Name>' } }
                'root' { @{ '<RootPath>%SystemRoot%\Logs\ExchangeLogReport</RootPath>' = '<RootPath>C:\Other</RootPath>' } }
                'counter' { @{ $first = '' } }
                'task' { @{ '<Task></Task>' = '<Task>cleanup.cmd</Task>' } }
                'arguments' { @{ '<TaskArguments></TaskArguments>' = '<TaskArguments>/c del x</TaskArguments>' } }
                'two' { @{ '<Name>ExchangeLogReport-Counters</Name>' = '<Name>Other</Name>'; '<RootPath>%SystemRoot%\Logs\ExchangeLogReport</RootPath>' = '<RootPath>C:\Other</RootPath>' } }
                default { @{} }
            }
            $add = switch ($Change) {
                'executable' { "  <Executable>x.exe</Executable>`n" }
                'script' { "  <Script>x.ps1</Script>`n" }
                'trigger' { "  <TriggerDataCollectorSet>Other</TriggerDataCollectorSet>`n" }
                'alert' { "  <AlertDataCollector>`n    <Name>a</Name>`n  </AlertDataCollector>`n" }
                'second' { "  <PerformanceCounterDataCollector>`n    <Name>b</Name>`n  </PerformanceCounterDataCollector>`n" }
                default { '' }
            }
            $source = New-Registered $fixture -Replace $replace -Add $add
            foreach ($limited in $false, $true) {
                foreach ($import in 0, -2144337737) {
                    if (Test-Path -LiteralPath $fixture.Calls) { Remove-Item -LiteralPath $fixture.Calls }
                    $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = $import } -Registered $source -Constrained:$limited
                    $run.Error | Should -BeNullOrEmpty
                    Test-Lines $run.Lines @($(if ($import -eq 0) { '^Created\.' } else { '^Exists, left unchanged$' }), ('^Registered: differs from what was written: ' + [regex]::Escape($Differs) + '\. Do not start it: remove it with Remove, step 1\.$')) @('^Registered: the name')
                    $run.Calls.Count | Should -Be 2
                    @(Get-ChildItem -LiteralPath (Join-Path $fixture.Dir 'Logs') -Force | Where-Object Name -ne 'ExchangeLogReport').Count | Should -Be 0
                }
            }
        } finally { Remove-Fixture $fixture }
    }

    It 'Create reads the registered definition in any encoding Windows may write, and takes the folder of the runs as the set stores it or expanded: <Encoding>' -ForEach @(@{ Encoding = 'Unicode' }, @{ Encoding = 'Raw16' }, @{ Encoding = 'UTF8' }) {
        $fixture = New-Fixture
        try {
            $source = New-Registered $fixture -Encoding $Encoding
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Registered $source
            Test-Lines $run.Lines @('^Registered: the name, the folder of the runs and the 49 counters are the ones that were written; no task, no program\.$')
            $expanded = New-Registered $fixture -Replace @{ '<RootPath>%SystemRoot%\Logs\ExchangeLogReport</RootPath>' = "<RootPath>$($fixture.Dir.ToUpperInvariant())\Logs\ExchangeLogReport</RootPath>" }
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Registered $expanded
            Test-Lines $run.Lines @('^Registered: the name, the folder of the runs and the 49 counters are the ones') @('differs')
        } finally { Remove-Fixture $fixture }
    }

    It 'Create says so, and does not judge, when the registered definition cannot be read back' -ForEach @(@{ Case = 'the export fails'; Code = 5; Source = $true }, @{ Case = 'the export writes nothing'; Code = 0; Source = $false }) {
        $fixture = New-Fixture
        try {
            $environment = @{ FAKE_LOGMAN_IMPORT = 0; FAKE_LOGMAN_EXPORT = $Code }
            $run = if ($Source) { Invoke-Create $fixture -Environment $environment } else { Invoke-Create $fixture -Environment $environment -Registered (Join-Path $fixture.Dir 'no-such.xml') }
            Test-Lines $run.Lines @('^Created\.', '^Registered: could not be read back\.$') @('^Registered: the name', 'differs')
            $run.Calls.Count | Should -Be 2
        } finally { Remove-Fixture $fixture }
    }

    It 'Create does not export and does not compare when the import fails' {
        $fixture = New-Fixture
        try {
            $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 5 }
            $run.Lines | Should -Be @('Error 0x00000005')
            $run.Calls.Count | Should -Be 1
            @(Get-ChildItem -LiteralPath (Join-Path $fixture.Dir 'Logs') -Force).Count | Should -Be 0
        } finally { Remove-Fixture $fixture }
    }

    It 'Create prints the same under every culture, in Full and in Constrained Language Mode: <Culture>' -ForEach @(@{ Culture = 'fr-FR' }, @{ Culture = 'ar-SA' }) {
        $fixture = New-Fixture
        try {
            $reference = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Culture 'en-US'
            foreach ($limited in $false, $true) {
                $run = Invoke-Create $fixture -Environment @{ FAKE_LOGMAN_IMPORT = 0 } -Culture $Culture -Constrained:$limited
                $run.Error | Should -BeNullOrEmpty
                $run.Lines | Should -Be $reference.Lines
            }
        } finally { Remove-Fixture $fixture }
    }

    It 'Check, <Case>' -ForEach $script:CheckCases {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture $Root
            $run = Invoke-Block -Text (Get-ExlCounterSetBlock -Role Mailbox).Check -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = $Query } -Task $Task
            $run.Error | Should -BeNullOrEmpty
            Test-Lines $run.Lines $Expect $Not
            $run.Calls | Should -Be @('query ExchangeLogReport-Counters')
            if ($Root -eq 'foreign') { Test-Path -LiteralPath (Join-Path $fixture.Root 'other') | Should -BeTrue }
        } finally { Remove-Fixture $fixture }
    }

    It 'Check gives the same answer in Constrained Language Mode, whatever the folder holds' -ForEach @(@{ Root = 'runs' }, @{ Root = 'foreign' }, @{ Root = 'junction' }) {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture $Root
            $check = (Get-ExlCounterSetBlock -Role Mailbox).Check
            $full = Invoke-Block -Text $check -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = 0 }
            $limited = Invoke-Block -Text $check -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = 0 } -Constrained
            $limited.Error | Should -BeNullOrEmpty
            $limited.Lines | Should -Be $full.Lines
        } finally { Remove-Fixture $fixture }
    }

    It 'Check prints every number and date the same way under every culture, in Full and in Constrained Language Mode: <Culture>' -ForEach @(@{ Culture = 'fr-FR' }, @{ Culture = 'de-DE' }, @{ Culture = 'th-TH' }, @{ Culture = 'ar-SA' }) {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture 'large'
            $check = (Get-ExlCounterSetBlock -Role Mailbox).Check
            $reference = Invoke-Block -Text $check -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = 0 } -Culture 'en-US'
            Test-Lines $reference.Lines @('^Folder: 2 run folders, 2\.5 MB$', '^Task: state Ready, 24 triggers, last result 0x41303, next start 2026-12-04 00:00:00$', '^Newest run: SRV_20261203-000002, 100 bytes, last written 20\d\d-\d\d-\d\d \d\d:\d\d:\d\d$')
            foreach ($limited in $false, $true) {
                $run = Invoke-Block -Text $check -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = 0 } -Culture $Culture -Constrained:$limited
                $run.Error | Should -BeNullOrEmpty -Because "$Culture, constrained $limited"
                $run.Lines | Should -Be $reference.Lines -Because "$Culture, constrained $limited"
            }
        } finally { Remove-Fixture $fixture }
    }

    It 'Remove, step 1: <Case>' -ForEach $script:RemoveSetCases {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture 'runs'
            $run = Invoke-Block -Text (Get-ExlCounterSetBlock -Role Mailbox).RemoveSet -Fixture $fixture -Environment @{ FAKE_LOGMAN_DELETE = $Delete }
            Test-Lines $run.Lines $Expect
            $run.Calls | Should -Be @('stop ExchangeLogReport-Counters', 'delete ExchangeLogReport-Counters')
            Test-Path -LiteralPath $fixture.Root | Should -BeTrue -Because 'step 1 never touches the folders'
            @(Get-ChildItem -LiteralPath $fixture.Root).Count | Should -Be 2
        } finally { Remove-Fixture $fixture }
    }

    It 'Remove, step 2: refuses while the set exists, or cannot be read' -ForEach @(@{ Query = 0 }, @{ Query = 5 }) {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture 'runs'
            $run = Invoke-Block -Text (Get-ExlCounterSetBlock -Role Mailbox).RemoveFolders -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = $Query }
            Test-Lines $run.Lines @('^Folders: not removed\. The set still exists or could not be read: run the first step before this one\.$')
            @(Get-ChildItem -LiteralPath $fixture.Root).Count | Should -Be 2
            $run.Calls | Should -Be @('query ExchangeLogReport-Counters')
        } finally { Remove-Fixture $fixture }
    }

    It 'Remove, step 2: says there is nothing to remove' {
        $fixture = New-Fixture
        try {
            $run = Invoke-Block -Text (Get-ExlCounterSetBlock -Role Mailbox).RemoveFolders -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = -2144337918 }
            Test-Lines $run.Lines @('^Folders: there are none$')
        } finally { Remove-Fixture $fixture }
    }

    It 'Remove, step 2: removes the run folders of a set that is gone, and the folder of the runs, in Full and in Constrained Language Mode' -ForEach @(@{ Constrained = $false }, @{ Constrained = $true }) {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture 'runs'
            [IO.File]::WriteAllText((Join-Path $fixture.Dir 'Logs\neighbour.txt'), 'keep')
            $run = Invoke-Block -Text (Get-ExlCounterSetBlock -Role Mailbox).RemoveFolders -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = -2144337918 } -Constrained:$Constrained
            Test-Lines $run.Lines @('^Folders: removed$')
            Test-Path -LiteralPath $fixture.Root | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $fixture.Dir 'Logs\neighbour.txt') | Should -BeTrue -Because 'nothing outside the folder of the runs is touched'
        } finally { Remove-Fixture $fixture }
    }

    It 'Remove, step 2: touches nothing when the folder holds something else or is a link: <Root>' -ForEach @(@{ Root = 'foreign' }, @{ Root = 'foreignfile' }, @{ Root = 'junction' }, @{ Root = 'runlink' }) {
        $fixture = New-Fixture
        try {
            Set-RootKind $fixture $Root
            $before = @(Get-ChildItem -LiteralPath $fixture.Root -Force | ForEach-Object Name | Sort-Object)
            $run = Invoke-Block -Text (Get-ExlCounterSetBlock -Role Mailbox).RemoveFolders -Fixture $fixture -Environment @{ FAKE_LOGMAN_QUERY = -2144337918 }
            Test-Lines $run.Lines @('^Folders: not removed\. The folder is a link or holds something that is not a run folder of the set: nothing was touched\.$')
            Test-Path -LiteralPath $fixture.Root | Should -BeTrue
            @(Get-ChildItem -LiteralPath $fixture.Root -Force | ForEach-Object Name | Sort-Object) | Should -Be $before
            if ($Root -in 'junction', 'runlink') { Get-Content -LiteralPath (Join-Path $fixture.Outside 'keep.txt') | Should -Be 'keep' }
        } finally { Remove-Fixture $fixture }
    }
}

Describe 'The command that prints the blocks' {
    It 'prints the servers with their role, the blocks of the roles that are present, Check and the two steps of Remove' {
        $printed = Get-PrintedCommand @((New-Server 'EXCH01' 'Mailbox' 'Configuration'), (New-Server 'EXCH02'), (New-Server 'EDGE01' 'Edge' 'Discover'))
        $printed.Result.Servers | Should -Be 3
        $printed.Result.Mailbox | Should -Be 2
        $printed.Result.Edge | Should -Be 1
        $printed.Result.Roles | Should -Be @('Mailbox', 'Edge')
        $printed.Text | Should -Match 'EXCH01: Mailbox server \(set in the configuration\)'
        $printed.Text | Should -Match 'EXCH02: Mailbox server \(role not set: taken as Mailbox\)'
        $printed.Text | Should -Match 'EDGE01: Edge server \(found by -Mode Discover\)'
        $printed.Text | Should -Match 'Create . Mailbox servers: EXCH01, EXCH02 \(49 counter paths\)'
        $printed.Text | Should -Match 'Create . Edge servers: EDGE01 \(24 counter paths\)'
        $printed.Text | Should -Match 'Check . every server'
        $printed.Text | Should -Match 'Remove, step 1'
        $printed.Text | Should -Match 'Remove, step 2'
        $printed.Text | Should -Match 'never put anything else there'
        $mailbox = Get-ExlCounterSetBlock -Role Mailbox
        $edge = Get-ExlCounterSetBlock -Role Edge
        $text = Get-Normalised $printed.Text
        foreach ($block in $mailbox.Create, $edge.Create, $mailbox.Check, $mailbox.RemoveSet, $mailbox.RemoveFolders) { $text.Contains((Get-Normalised $block)) | Should -BeTrue }
    }

    It 'prints no Edge block for a configuration without an Edge server, and no Mailbox block for one without a Mailbox server' {
        $mailboxOnly = Get-PrintedCommand @((New-Server 'EXCH01'))
        $mailboxOnly.Result.Roles | Should -Be @('Mailbox')
        $mailboxOnly.Text | Should -Not -Match 'Create . Edge'
        $edgeOnly = Get-PrintedCommand @((New-Server 'EDGE01' 'Edge' 'Configuration'))
        $edgeOnly.Result.Roles | Should -Be @('Edge')
        $edgeOnly.Text | Should -Not -Match 'Create . Mailbox'
        $edgeOnly.Text | Should -Not -Match 'Mailbox server'
    }

    It 'says so when there is no server' {
        $none = Get-PrintedCommand @()
        $none.Result.Servers | Should -Be 0
        $none.Text | Should -Match 'There is no server in the configuration'
    }

    It 'puts no server name in any block, whatever the name is' {
        $hostile = "EXCH01'; Remove-Item C:\ -Recurse #", '$(calc)', 'a"b', 'EXCH`02'
        $printed = Get-PrintedCommand @($hostile | ForEach-Object { New-Server $_ })
        $reference = Get-PrintedCommand @((New-Server 'X'))
        $blocks = Get-ExlCounterSetBlock -Role Mailbox
        foreach ($block in $blocks.Create, $blocks.Check, $blocks.RemoveSet, $blocks.RemoveFolders) {
            $printed.Text.Contains($block.TrimEnd("`n")) | Should -BeTrue
            foreach ($name in $hostile) { $block.Contains($name) | Should -BeFalse }
        }
        $reference.Result.Blocks[0].Create | Should -BeExactly $printed.Result.Blocks[0].Create
    }

    It 'contacts no server and changes nothing' {
        Mock Invoke-Command { throw 'remote call' } -ModuleName ExchangeLogReport
        Mock New-PSSession { throw 'remote session' } -ModuleName ExchangeLogReport
        Mock Enter-PSSession { throw 'remote session' } -ModuleName ExchangeLogReport
        Mock Start-Process { throw 'process' } -ModuleName ExchangeLogReport
        Mock Resolve-ExlServerRole { throw 'role' } -ModuleName ExchangeLogReport
        Mock Test-ExlServerAccess { throw 'access' } -ModuleName ExchangeLogReport
        Mock Test-ExlIisSites { throw 'iis' } -ModuleName ExchangeLogReport
        Mock Invoke-ExlCounterCollection { throw 'collection' } -ModuleName ExchangeLogReport
        Mock Register-ExlScheduledTask { throw 'task' } -ModuleName ExchangeLogReport
        $collector = [ExchangeLogReport.CounterCollector]
        $statics = [Reflection.BindingFlags]'NonPublic,Static'
        $count = { [pscustomobject]@{ Listings = $collector.GetField('Listings', $statics).GetValue($null); Opened = $collector.GetField('FilesOpened', $statics).GetValue($null) } }
        $before = & $count
        $listing = { @(Get-ChildItem -LiteralPath $script:Work -Recurse -Force -File | ForEach-Object { $_.FullName + '|' + $_.Length + '|' + $_.LastWriteTimeUtc.Ticks }) }
        $files = & $listing
        $started = Get-Date
        $printed = Get-PrintedCommand @((New-Server 'NO-SUCH-SERVER-1'), (New-Server 'NO-SUCH-EDGE-1' 'Edge' 'Configuration'))
        $printed.Result.Servers | Should -Be 2
        $after = & $count
        $after.Listings | Should -Be $before.Listings
        $after.Opened | Should -Be $before.Opened
        (& $listing) | Should -Be $files
        ((Get-Date) - $started).TotalSeconds | Should -BeLessThan 30
        foreach ($name in 'Invoke-Command', 'New-PSSession', 'Enter-PSSession', 'Start-Process', 'Resolve-ExlServerRole', 'Test-ExlServerAccess', 'Test-ExlIisSites', 'Invoke-ExlCounterCollection', 'Register-ExlScheduledTask') {
            Should -Invoke $name -ModuleName ExchangeLogReport -Times 0 -Exactly
        }
    }

    It 'does not touch a server, a share or the network in its code' {
        $body = (Get-Command Invoke-ExlCounterSetCommand).ScriptBlock.Ast.Extent.Text + (Get-Command Get-ExlCounterSetBlock).ScriptBlock.Ast.Extent.Text
        foreach ($pattern in 'Invoke-Command', 'New-PSSession', 'Test-Path', 'Get-ChildItem', 'Get-Item', 'Set-Content', 'Out-File', 'New-Item', 'Remove-Item', 'Start-Process', 'Test-Connection', 'Test-NetConnection', 'Resolve-DnsName', 'Get-CimInstance', 'Get-WmiObject', '\\\\', 'Resolve-ExlServerRole', 'Open-ExlStore') {
            $body | Should -Not -Match $pattern -Because $pattern
        }
    }

    It 'is a switch of -Mode Status only, and a mode that does not use it says so' {
        (Get-Command $script:Entry).Parameters['CounterSetCommands'].SwitchParameter | Should -BeTrue
        @(Get-ExlIgnoredParameter -Mode Status -Name 'CounterSetCommands').Count | Should -Be 0
        @(Get-ExlIgnoredParameter -Mode Collect -Name 'CounterSetCommands') | Should -Be @('-CounterSetCommands ignored with -Mode Collect: used by -Mode Status only.')
        @(Get-ExlIgnoredParameter -Mode Report -Name 'CounterSetCommands').Count | Should -Be 1
        (Get-Content -LiteralPath $script:Entry -Raw) | Should -Match '(?s)\.PARAMETER CounterSetCommands.*?creates nothing, changes nothing and contacts no server'
    }

    It 'runs from the command line: the house output, the blocks, the next steps, exit code 0, no database and no server' {
        $dir = Join-Path $script:Work 'entry'
        [void][IO.Directory]::CreateDirectory($dir)
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'config\ExchangeLogReport.config.psd1'))
        $servers = "Servers = @(`r`n        @{ Name = 'NO-SUCH-EXCH01' }`r`n        @{ Name = 'NO-SUCH-EDGE01'; Role = 'Edge' }`r`n    )"
        $text = [regex]::Replace($text, "(?ms)^    Servers = @\(.*?^    \)", $servers.Replace('$', '$$'))
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$dir\data\test.sqlite'").Replace("Path          = '.\logs'", "Path          = '$dir\toollogs'").Replace("OutputPath            = '.\reports'", "OutputPath            = '$dir\reports'")
        $config = Join-Path $dir 'test.config.psd1'
        [IO.File]::WriteAllText($config, $text, [Text.UTF8Encoding]::new($true))
        $started = Get-Date
        $output = Remove-Ansi ((& $script:Pwsh -NoLogo -NoProfile -File $script:Entry -DevelopmentMode -Mode status -counterSetCommands -ConfigPath $config 2>&1 | Out-String))
        $exit = $LASTEXITCODE
        $exit | Should -Be 0 -Because $output
        $output | Should -Match 'Mode\s+Status'
        $output | Should -Match 'commands for the performance counters'
        $output | Should -Match '1/2.*Servers concerned'
        $output | Should -Match 'NO-SUCH-EXCH01: Mailbox server \(role not set: taken as Mailbox\)'
        $output | Should -Match 'NO-SUCH-EDGE01: Edge server \(set in the configuration\)'
        $output | Should -Match '2/2.*Blocks to paste on each server'
        $output | Should -Match 'Commands for the collector set printed'
        $output | Should -Match 'Next steps'
        $output | Should -Match 'Sources\.PerformanceCounters = \$true'
        $output | Should -Match 'Run-Collector\.cmd -Mode Status'
        $normal = Get-Normalised $output
        foreach ($role in 'Mailbox', 'Edge') {
            $blocks = Get-ExlCounterSetBlock -Role $role
            $normal.Contains((Get-Normalised $blocks.Create)) | Should -BeTrue -Because "the Create block of $role"
        }
        $normal.Contains((Get-Normalised (Get-ExlCounterSetBlock -Role Mailbox).Check)) | Should -BeTrue
        $normal.Contains((Get-Normalised (Get-ExlCounterSetBlock -Role Mailbox).RemoveFolders)) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $dir 'data') | Should -BeFalse -Because 'no database is opened or created'
        ((Get-Date) - $started).TotalSeconds | Should -BeLessThan 120
    }
}

Describe 'The status of the counters points to the command' {
    BeforeAll {
        function New-HostSettings([bool]$On, [object[]]$Servers) {
            [pscustomobject]@{ Sources = [pscustomobject]@{ PerformanceCounters = $On; PerformanceCounterDatabases = $true }; Servers = $Servers; Zone = [TimeZoneInfo]::Utc }
        }
        function New-Store {
            $dir = Join-Path $script:Work ('store-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
            [void][IO.Directory]::CreateDirectory($dir)
            [ExchangeLogReport.Store]::new((Join-Path $dir 'db.sqlite'), $false, 'synthetic')
        }
        $script:Status = { param($store, $settings) Show-ExlCounterStatus -Store $store -Settings $settings }
    }

    It 'adds the pointer to a server without measurement, and to no other line, when the source is on' {
        $store = New-Store
        try {
            $newest = [DateTimeOffset]::UtcNow.AddMinutes(-12).ToUnixTimeMilliseconds()
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv1','$newest');")
            $servers = @([pscustomobject]@{ Name = 'SRV1' }, [pscustomobject]@{ Name = 'SRV2' })
            $on = Remove-Ansi (& $script:Module $script:Status $store (New-HostSettings $true $servers) 6>&1 | Out-String)
            $lines = @($on -split "`r?`n")
            $none = @($lines | Where-Object { $_ -match 'SRV2: no measurement' })
            $none.Count | Should -Be 1
            $on | Should -Match 'SRV2: no measurement\s+No collector set on this server yet\? \.\\Run-Collector\.cmd -Mode Status -CounterSetCommands prints what to paste on it'
            @($lines | Where-Object { $_ -match 'CounterSetCommands' }).Count | Should -Be 1
            $on | Should -Match 'SRV1: newest sample 12 min'
        } finally { $store.Dispose() }
    }

    It 'shows, for each server, the gap that the reader kept, as it kept it, and nothing for a server without one' {
        $store = New-Store
        try {
            $newest = [DateTimeOffset]::UtcNow.AddMinutes(-5).ToUnixTimeMilliseconds()
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv1','$newest');")
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv2','$newest');")
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv3','$newest');")
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_gap:srv1','2 of 46 planned counters have no column (ASP.NET, ASP.NET Applications)');")
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_gap:srv3','');")
            $servers = @([pscustomobject]@{ Name = 'SRV1' }, [pscustomobject]@{ Name = 'SRV2' }, [pscustomobject]@{ Name = 'SRV3' })
            $on = Remove-Ansi (& $script:Module $script:Status $store (New-HostSettings $true $servers) 6>&1 | Out-String)
            $on | Should -Match 'SRV1: 2 of 46 planned counters have no column \(ASP\.NET, ASP\.NET Applications\)'
            @([regex]::Matches($on, 'planned counters have no column')).Count | Should -Be 1
            $on | Should -Not -Match 'CounterSetCommands'
        } finally { $store.Dispose() }
    }

    It 'shows the gap that the reader kept at the level of information, the one of the collection, and not as a warning' {
        $store = New-Store
        try {
            $newest = [DateTimeOffset]::UtcNow.AddMinutes(-5).ToUnixTimeMilliseconds()
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_newest:srv1','$newest');")
            $store.Exec("INSERT INTO metadata(key,value) VALUES('counters_gap:srv1','2 of 46 planned counters are not recognised in this server''s language (Netlogon)');")
            $servers = @([pscustomobject]@{ Name = 'SRV1' })
            Mock -ModuleName ExchangeLogReport Write-ExlItem { }
            [void](& $script:Module $script:Status $store (New-HostSettings $true $servers) 6>&1)
            Should -Invoke -ModuleName ExchangeLogReport Write-ExlItem -Times 1 -Exactly -ParameterFilter { $Text -like '*SRV1: 2 of 46 planned counters are not recognised in this server''s language (Netlogon)' -and $Status -eq 'Info' }
            Should -Invoke -ModuleName ExchangeLogReport Write-ExlItem -Times 0 -Exactly -ParameterFilter { $Status -eq 'Warn' }
        } finally { $store.Dispose() }
    }

    It 'says nothing about the command when the source is off' {
        $store = New-Store
        try {
            $off = Remove-Ansi (& $script:Module $script:Status $store (New-HostSettings $false @([pscustomobject]@{ Name = 'SRV1' })) 6>&1 | Out-String)
            $off | Should -Match 'not collected'
            $off | Should -Not -Match 'CounterSetCommands'
        } finally { $store.Dispose() }
    }
}

Describe 'No file of the package starts logman or a process for the counters' {
    BeforeAll {
        $script:Package = @(Get-ChildItem -LiteralPath $script:Root -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.cs', '.cmd', '.json', '.bat' -and $_.FullName.Substring($script:Root.Length) -notmatch '^\\(lib|docs)\\' })
        # The code of a file: its text without the comments, and without the text of its strings when -WithoutStrings (the text of the blocks and of the messages is data, not a command).
        function Get-CodeText([IO.FileInfo]$File, [switch]$WithoutStrings) {
            $text = [IO.File]::ReadAllText($File.FullName)
            if ($File.Extension -eq '.cs') {
                $pattern = '@"(?:[^"]|"")*"|"(?:[^"\\\r\n]|\\.)*"|''(?:[^''\\]|\\.)''|//[^\r\n]*|/\*[\s\S]*?\*/'
                return [regex]::Replace($text, $pattern, { param($m) if ($m.Value.StartsWith('//') -or $m.Value.StartsWith('/*')) { '' } elseif ($WithoutStrings) { '""' } else { $m.Value } })
            }
            if ($File.Extension -in '.ps1', '.psm1', '.psd1') {
                $tokens = $null; $errors = $null
                [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
                $kept = foreach ($token in $tokens) {
                    if ($token.Kind -eq 'Comment') { continue }
                    if ($WithoutStrings -and $token.Kind -in 'StringLiteral', 'StringExpandable', 'HereStringLiteral', 'HereStringExpandable') { '""' } else { $token.Text }
                }
                return ($kept -join "`n")
            }
            return $text
        }
        # a process is started by one of these, in C# or in PowerShell
        $script:Starters = 'ProcessStartInfo|new\s+Process\b|\bProcess\.(Start|GetProcesses)|Win32_Process|CreateProcess|ShellExecute|Start-Process|Invoke-Expression|\biex\b|Start-Job|Start-ThreadJob|Invoke-Command|Invoke-WmiMethod|Invoke-CimMethod|WScript\.Shell|Shell\.Application|-ComObject'
    }

    It 'has the files of the package to look at: the module, the entry script, the engine sources, the setup console and the cmd files' {
        $names = @($script:Package | ForEach-Object { $_.FullName.Substring($script:Root.Length + 1) })
        $names | Should -Contain 'ExchangeLogReport.psm1'
        $names | Should -Contain 'Invoke-ExchangeLogReport.ps1'
        $names | Should -Contain 'src\Engine.CounterSet.cs'
        $names | Should -Contain 'src\Engine.CollectCounters.cs'
        $names | Should -Contain 'src\Engine.CounterCatalogue.cs'
        $names | Should -Contain 'src\Setup.Config.ps1'
        $names | Should -Contain 'Run-Collector.cmd'
        @($names | Where-Object { $_ -like 'src\Engine.*.cs' }).Count | Should -BeGreaterThan 40
    }

    It 'names logman in no file of the package but as text of the blocks and in comments: no code of the module, the entry script, the engine or the cmd files calls it' {
        foreach ($file in $script:Package) {
            $code = Get-CodeText $file -WithoutStrings
            $code | Should -Not -Match '(?i)\blogman\b' -Because "$($file.Name) names logman in code"
        }
        # the text where it is named is the text of the blocks and the two constants of the engine: the file that holds them is the one that names it in strings
        $named = @($script:Package | Where-Object { (Get-CodeText $_) -match '(?i)\blogman\b' } | ForEach-Object Name)
        $named | Should -Be @('Engine.CounterSet.cs')
    }

    It 'starts no process in the code of the counters: the engine files that list, read and translate them, those that define the set and the functions of the module for them' {
        foreach ($name in 'Engine.CollectCounters.cs', 'Engine.CounterCatalogue.cs', 'Engine.CounterSet.cs') {
            $file = $script:Package | Where-Object Name -eq $name
            (Get-CodeText $file -WithoutStrings) | Should -Not -Match $script:Starters -Because $name
            (Get-CodeText $file -WithoutStrings) | Should -Not -Match 'System\.Diagnostics\.Process|\bProcess\s+\w+\s*=' -Because $name
        }
        $module = $script:Package | Where-Object Name -eq 'ExchangeLogReport.psm1'
        $tokens = $null; $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($module.FullName), [ref]$tokens, [ref]$errors)
        $functions = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -match 'Counter' }, $true))
        $functions.Count | Should -BeGreaterThan 3
        foreach ($function in $functions) {
            foreach ($command in $function.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                $name = $command.GetCommandName()
                if ($name) { $name | Should -Not -Match ('^(' + $script:Starters + ')$') -Because "$($function.Name) calls $name" }
                elseif ($command.InvocationOperator -in 'Ampersand', 'Dot') { $command.CommandElements[0] | Should -BeOfType ([Management.Automation.Language.VariableExpressionAst]) -Because "$($function.Name) runs $($command.Extent.Text): only a block of the function itself, held in a variable, may be called" }
            }
            $code = (@($tokens | Where-Object { $_.Kind -ne 'Comment' -and $_.Extent.StartOffset -ge $function.Extent.StartOffset -and $_.Extent.EndOffset -le $function.Extent.EndOffset } | ForEach-Object Text)) -join ' '
            $code | Should -Not -Match 'Diagnostics\.Process\]\s*::\s*Start|ProcessStartInfo' -Because $function.Name
        }
    }

    It 'starts a process in three engine files only, none of them for the counters, and in no file of PowerShell of the package' {
        $engine = @($script:Package | Where-Object { $_.Extension -eq '.cs' -and (Get-CodeText $_ -WithoutStrings) -match 'ProcessStartInfo|new\s+Process\b|\bProcess\.Start' } | ForEach-Object Name | Sort-Object)
        $engine | Should -Be @('Engine.CollectPerfLog.cs', 'Engine.Serve.cs', 'Storage.Audit.cs')
        foreach ($file in $script:Package | Where-Object { $_.Extension -in '.ps1', '.psm1' }) {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($file.FullName), [ref]$tokens, [ref]$errors)
            foreach ($command in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                $name = $command.GetCommandName()
                if ($name) { $name | Should -Not -Match '^(Start-Process|Invoke-Expression|iex|Start-Job|Start-ThreadJob|Invoke-WmiMethod|Invoke-CimMethod)$' -Because "$($file.Name) calls $name" }
            }
        }
    }

    It 'does not name a program of the counters in the cmd files and the entry script: the collection reads files and starts nothing' {
        foreach ($name in 'Run-Collector.cmd', 'Start-Portal.cmd', 'Start-Setup.cmd', 'Database-Storage.cmd', 'Invoke-ExchangeLogReport.ps1') {
            $file = $script:Package | Where-Object Name -eq $name
            $file | Should -Not -BeNullOrEmpty -Because $name
            [IO.File]::ReadAllText($file.FullName) | Should -Not -Match '(?i)\b(logman|typeperf|perfmon)\b' -Because $name
        }
    }
}
