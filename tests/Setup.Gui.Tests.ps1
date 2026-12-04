#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The window of the setup console: the definition (plain data, from verified bytes, nothing that runs), the scripts (nothing from data is interpreted, nothing loaded or
    started outside the one place for each, no network), the launcher and the entry script as they are started, and the window itself, built and walked off screen in a
    single-threaded apartment in a child process: every screen from a model, the Continue and Back rules, the controls when elevated or not, when the folder can be written by
    others and when the file changed on disk, the password that never stays, the demonstration that writes and starts nothing, the dialogs, the theme and the layout.
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Package = Join-Path $script:RepoRoot 'package'
    $script:Pwsh = Join-Path $PSHOME 'pwsh.exe'
    $script:Scripts = 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1', 'Start-Setup.ps1'
    function Get-Text([string]$Relative) { [IO.File]::ReadAllText((Join-Path $script:Package $Relative)) }
    function Remove-Ansi([string]$Text) { [regex]::Replace($Text, '\x1B\[[0-9;]*m', '') }

    # A script run in a PowerShell of its own through a small wrapper, with its parameters as a hash table; the wrapper reports the window-system assemblies that are loaded
    # when the script has ended (an empty text: none) and the exit code of the script.
    function Invoke-WithAssemblyDump {
        param([Parameter(Mandatory)][string]$Script, [hashtable]$Parameters = @{})
        $wrapper = Join-Path $TestDrive ('wrapper-' + [guid]::NewGuid().ToString('N') + '.ps1')
        $pairs = foreach ($key in $Parameters.Keys) { $value = $Parameters[$key]; "$key = " + $(if ($value -is [bool]) { if ($value) { '$true' } else { '$false' } } else { "'$value'" }) }
        $lines = @(
            '$p = @{ ' + ($pairs -join '; ') + ' }'
            "& '$Script' @p"
            '$code = $LASTEXITCODE'
            '''ASSEMBLIES='' + ((([AppDomain]::CurrentDomain.GetAssemblies() | ForEach-Object { $_.GetName().Name }) | Where-Object { $_ -match ''^(Presentation|WindowsBase$|System\.Xaml$|UIAutomation)'' }) -join '','')'
            '$n = @([AppDomain]::CurrentDomain.GetAssemblies() | ForEach-Object { $_.GetName().Name })'
            '$i = [array]::IndexOf($n, ''WindowsBase'')'
            'if ($i -ge 0) { ''WHO='' + (($n[[Math]::Max(0, $i - 10)..($i - 1)]) -join '','') + '' PID='' + $PID + '' PARENT='' + (Get-Process -Id $PID).Parent.ProcessName }'
            'exit $code'
        )
        [IO.File]::WriteAllText($wrapper, ($lines -join "`n"))
        # The child starts from a clean environment and without Multicore JIT startup profile playback so another PowerShell process cannot pre-load a window system into it.
        $info = [Diagnostics.ProcessStartInfo]::new($script:Pwsh)
        foreach ($argument in '-NoProfile', '-NonInteractive', '-File', $wrapper) { $info.ArgumentList.Add($argument) }
        $info.UseShellExecute = $false; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true; $info.RedirectStandardInput = $true
        $info.Environment.Clear()
        foreach ($name in 'SystemRoot', 'windir', 'SystemDrive', 'TEMP', 'TMP', 'USERPROFILE', 'LOCALAPPDATA', 'APPDATA', 'ProgramFiles', 'ProgramData', 'COMPUTERNAME', 'USERNAME', 'PATH', 'PATHEXT') {
            $value = [Environment]::GetEnvironmentVariable($name)
            if ($null -ne $value) { $info.Environment[$name] = $value }
        }
        $info.Environment['DOTNET_MultiCoreJitMinNumCpus'] = 'FFFF'
        $process = [Diagnostics.Process]::Start($info)
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(240000)) { $process.Kill() }
        $output = @(([string]$stdout.Result + "`n" + [string]$stderr.Result) -split "\r?\n" | Where-Object { $_ })
        $code = $process.ExitCode
        $process.Dispose()
        $found = @($output | Where-Object { $_ -like 'ASSEMBLIES=*' } | Select-Object -First 1)
        [pscustomobject]@{ Code = $code; Output = @($output | Where-Object { $_ -notlike 'ASSEMBLIES=*' -and $_ -notlike 'WHO=*' }); Assemblies = $(if ($found.Count) { $found[0].Substring(11) } else { 'WRAPPER DID NOT REPORT' }) + $($who = @($output | Where-Object { $_ -like 'WHO=*' }); if ($who.Count) { ' [' + $who[0] + ']' } else { '' }) }
    }

    # The whole walk of the window runs once, in a child process in a single-threaded apartment; the tests below read what it found.
    $work = Join-Path $TestDrive 'walk'
    [void][IO.Directory]::CreateDirectory($work)
    $walkInfo = [Diagnostics.ProcessStartInfo]::new($script:Pwsh)
    foreach ($argument in '-NoProfile', '-STA', '-File', (Join-Path $PSScriptRoot 'support\SetupGuiWalk.ps1'), '-Package', $script:Package, '-Work', $work) { $walkInfo.ArgumentList.Add($argument) }
    $walkInfo.UseShellExecute = $false; $walkInfo.RedirectStandardOutput = $true; $walkInfo.RedirectStandardError = $true; $walkInfo.RedirectStandardInput = $true
    $walkInfo.Environment['DOTNET_MultiCoreJitMinNumCpus'] = 'FFFF'
    $walkProcess = [Diagnostics.Process]::Start($walkInfo)
    $walkProcess.StandardInput.Close()
    $walkOut = $walkProcess.StandardOutput.ReadToEndAsync(); $walkErr = $walkProcess.StandardError.ReadToEndAsync()
    if (-not $walkProcess.WaitForExit(240000)) { $walkProcess.Kill() }
    $output = @(([string]$walkOut.Result + "`n" + [string]$walkErr.Result) -split "\r?\n" | Where-Object { $_ })
    $walkProcess.Dispose()
    $line = @($output | Where-Object { $_ -like 'RESULT=*' })
    if ($line.Count -ne 1) { throw "The walk of the window gave no result:`n$($output -join "`n")" }
    $script:R = $line[0].Substring(7) | ConvertFrom-Json -AsHashtable -Depth 20
}

Describe 'The window definition' {
    BeforeAll {
        $script:Xaml = Get-Text 'templates\Setup.Gui.xaml'
        $settings = [Xml.XmlReaderSettings]::new()
        $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
        $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($script:Xaml), $settings)
        try { $script:Document = [Xml.XmlDocument]::new(); $script:Document.Load($reader) } finally { $reader.Dispose() }
    }

    It 'is well formed, is a window, and holds nothing that runs: no provider, no code, no method, no external type, no source, no dictionary, no image' {
        $script:Document.DocumentElement.LocalName | Should -Be 'Window'
        $markup = [regex]::Replace($script:Xaml, '(?s)<!--.*?-->', '')
        $markup | Should -Not -Match '(?i)ObjectDataProvider|XmlDataProvider|x:Code|x:FactoryMethod|FactoryMethod|MethodName|x:Class|clr-namespace|assembly=|Source\s*=|ResourceDictionary|BitmapImage|ImageBrush|<Image|MediaElement|WebBrowser|<Frame|Hyperlink|<Run[\s>]|Binding\s+Path|Converter|\.xaml|file:|pack:'
        $names = @($script:Document.SelectNodes('//*') | ForEach-Object LocalName | Sort-Object -Unique)
        $allowed = 'Window', 'Window.Resources', 'Style', 'Setter', 'Setter.Value', 'ControlTemplate', 'ControlTemplate.Triggers', 'Trigger', 'Border', 'ContentPresenter', 'TextBlock', 'Grid', 'Grid.RowDefinitions', 'Grid.ColumnDefinitions',
        'RowDefinition', 'ColumnDefinition', 'StackPanel', 'WrapPanel', 'ScrollViewer', 'Button', 'ComboBox'
        @($names | Where-Object { $_ -notin $allowed }) | Should -BeNullOrEmpty
        $script:Document.DocumentElement.NamespaceURI | Should -Be 'http://schemas.microsoft.com/winfx/2006/xaml/presentation'
    }

    It 'holds no text: every string of the window is in the one table of the script' {
        foreach ($node in $script:Document.SelectNodes('//*')) {
            foreach ($attribute in $node.Attributes) {
                if ($attribute.Value.StartsWith('{')) { continue }
                $attribute.LocalName | Should -Not -BeIn @('Text', 'Content', 'Header', 'Title', 'ToolTip', 'Tag', 'Uid') -Because "$($node.LocalName)@$($attribute.LocalName)"
            }
        }
    }

    It 'names every control that the window needs, once' {
        $gui = Get-Text 'src\Setup.Gui.ps1'
        $block = [regex]::Match($gui, "(?s)foreach \(\`$name in 'Root'.*?\) \{").Value
        $needed = @([regex]::Matches($block, "'([A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne 'Root' -or $true })
        $needed.Count | Should -BeGreaterThan 20
        $named = @($script:Document.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $_.Attributes | Where-Object LocalName -eq 'Name' | ForEach-Object Value })
        foreach ($name in $needed) { @($named | Where-Object { $_ -ceq $name }).Count | Should -Be 1 -Because $name }
    }

    It 'is in the lists of the signed package as an inventory file, and has no font or colour that comes from a file' {
        Get-Text 'src\Test-PackageIntegrity.ps1' | Should -Match ([regex]::Escape("'templates\Setup.Gui.xaml'"))
        $script:Xaml | Should -Not -Match 'FontFamily="[^"]*[/#\\]'
    }
}

Describe 'The scripts of the console' {
    It 'interpret nothing that comes from data, load nothing from a path they were given and open no connection' -ForEach @(
        @{ File = 'src\Setup.Config.ps1' }, @{ File = 'src\Setup.Model.ps1' }, @{ File = 'src\Setup.Gui.ps1' }, @{ File = 'Start-Setup.ps1' }
    ) {
        $text = Get-Text $File
        $text | Should -Not -Match '(?i)Invoke-Expression|\biex\b|ScriptBlock\]::Create|ExecutionContext\.InvokeCommand|Add-Type|ObjectDataProvider|XmlDataProvider|Invoke-WebRequest|Invoke-RestMethod|System\.Net\.Sockets|System\.Net\.Http|HttpClient|WebClient|TcpClient|Resolve-DnsName|\[Net\.Dns\]|System\.Net\.Dns|New-PSSession|Enter-PSSession|Invoke-Command|Import-Clixml|ConvertFrom-Json|Update-TypeData|Start-BitsTransfer|Hyperlink|NavigateUri|Navigate\('
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package $File), [ref]$null, [ref]$null)
        # The only dot-sourcing is the entry script's own, of three files named in its text, each compared with the signed manifest first.
        $dot = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.InvocationOperator -eq 'Dot' }, $true) | ForEach-Object { $_.Extent.Text })
        if ($File -eq 'Start-Setup.ps1') { @($dot | Sort-Object) | Should -Be @(@('. $load ''src\Setup.Config.ps1''', '. $load ''src\Setup.Model.ps1''', '. $load ''src\Setup.Gui.ps1''', '. (Join-Path $root $Relative)') | Sort-Object) }
        else { $dot.Count | Should -Be 0 }
    }

    It 'read the window definition only from the verified buffer, and from nothing else' {
        $gui = Get-Text 'src\Setup.Gui.ps1'
        @([regex]::Matches($gui, 'XamlReader\]::(\w+)\(') | ForEach-Object { $_.Groups[1].Value }) | Should -Be @('Load')
        ([regex]::Matches($gui, 'XamlReader')).Count | Should -Be 1
        $gui | Should -Match 'Read-SetupVerifiedFile -Root \$PackageRoot -Relative \$script:SetupGuiXaml'
        $gui | Should -Match '\[IO\.MemoryStream\]::new\(\$read\.Bytes\)'
        $gui | Should -Not -Match '(?i)LoadComponent|ParserContext|Source\s*=|BitmapImage|ImageSource|FontFamily\]::new\(\$|Load\(\$path|ReadAllText|Get-Content'
        ([regex]::Matches($gui, '\$script:SetupGuiXaml = ')).Count | Should -Be 1
        $gui | Should -Not -Match '(?i)HwndSource|AddHook|WndProc|AllowDrop|DragEnter|\.Drop\b|Add_Drop|uiAccess|SendMessage|RegisterWindowMessage|PostMessage'
    }

    It 'assign what comes from data to a text property only: no inline, no run, no hyperlink and no binding is made of it' {
        $gui = Get-Text 'src\Setup.Gui.ps1'
        $gui | Should -Not -Match '(?i)\[System\.Windows\.Documents\.|Inlines\.Add|\.Inlines|Hyperlink|\[System\.Windows\.Data\.|SetBinding|BindingOperations|IValueConverter|XamlWriter'
        ([regex]::Matches($gui, '\.Text = ')).Count | Should -BeGreaterThan 5
    }

    It 'start a process in one function only, the one of the model, which takes a name from a closed list' {
        $names = foreach ($file in $script:Scripts) {
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package $file), [ref]$null, [ref]$null)
            $hits = $ast.FindAll({
                    param($node)
                    ($node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in 'Start-Process', 'Invoke-Item', 'Invoke-WmiMethod', 'Invoke-CimMethod', 'Start-Job', 'Start-ThreadJob', 'Invoke-Command') -or
                    ($node -is [Management.Automation.Language.TypeExpressionAst] -and $node.TypeName.Name -match '(^|\.)ProcessStartInfo$|(^|\.)Process$') -or
                    ($node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Member.Value -in 'Start', 'ShellExecute' -and $node.Expression.Extent.Text -match 'Process')
                }, $true)
            foreach ($hit in $hits) {
                $parent = $hit.Parent
                while ($null -ne $parent -and $parent -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $parent = $parent.Parent }
                if ($null -eq $parent) { "$file`:TOP" } else { "$file`:$($parent.Name)" }
            }
        }
        @($names | Select-Object -Unique) | Should -Be @('src\Setup.Model.ps1:Start-SetupCommand')
    }

    It 'say every text of the window through the one table: each key that is used is there, and each key that is there is used' {
        $gui = Get-Text 'src\Setup.Gui.ps1'
        $table = [regex]::Match($gui, "(?s)\`$script:SetupGuiText = @\{(.*?)\r?\n\}\r?\n\r?\nfunction Get-SetupText")
        $table.Success | Should -BeTrue
        $keys = @([regex]::Matches($table.Groups[1].Value, "(?m)^    '([^']+)' = ") | ForEach-Object { $_.Groups[1].Value })
        @($keys | Group-Object | Where-Object Count -gt 1) | Should -BeNullOrEmpty
        $body = $gui.Replace($table.Value, '')
        $used = [Collections.Generic.HashSet[string]]::new()
        foreach ($match in [regex]::Matches($body, 'Get-SetupText\s+(?:\(?''([^'']+)''|\(?"([^"]+)")')) { [void]$used.Add($(if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value })) }
        # keys built from a name (screen.<name>, roles.*, storage.preset.*, mail.*.*, theme.*, collection.state.*, check.area.*, schedule.*)
        $dynamic = @('screen.', 'roles.', 'storage.preset.', 'storage.type.', 'mail.enc.', 'mail.auth.', 'mail.attach.', 'theme.', 'collection.state.', 'collection.group.', 'check.area.', 'schedule.', 'step.', 'button.', 'footer.')
        foreach ($key in @($used | Where-Object { -not $_.EndsWith('.') -and -not $_.Contains('$') })) { if ($key -notin $keys) { $key | Should -BeIn $keys -Because 'used and not defined' } }
        foreach ($key in $keys) {
            if ($used.Contains($key) -or $body.Contains("'$key'")) { continue }
            @($dynamic | Where-Object { $key.StartsWith($_, [StringComparison]::Ordinal) }).Count | Should -BeGreaterThan 0 -Because "$key is defined and not used"
        }
        foreach ($text in 'Hyperlink', 'Latest release') { $table.Groups[1].Value | Should -Not -Match $text }
        $table.Groups[1].Value | Should -Not -Match '(?i)\b(Fable|Claude|Copilot|assistant|AI-assisted)\b'
    }

    It 'are plain ASCII with the line ends of the signed files, and have no comment that tells a fix, a version or a finding' -ForEach @(
        @{ File = 'src\Setup.Gui.ps1' }, @{ File = 'Start-Setup.ps1' }
    ) {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $script:Package $File))
        $bytes[0] | Should -Not -Be 0xEF
        $text = [Text.Encoding]::ASCII.GetString($bytes)
        $text | Should -Not -Match '[^\x00-\x7F]'
        $text | Should -Not -Match '(?<!\r)\n'
        $text | Should -Not -Match "`t"
        $text | Should -Not -Match '(?im)^\s*#.*\b(fixes|fixed (in|by)|bugfix|bug|workaround|regression|found in the lab|lab finding|since 3\.|in 3\.[0-9]|version 3\.)\b'
    }

    It 'are not read by the other modes: nothing in the module, the entry script or the storage tool names the window system, the console or its scripts' {
        foreach ($file in 'ExchangeLogReport.psm1', 'Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'src\Get-ExlExchangeSettings.ps1') {
            $lines = @((Get-Text $file) -split "`r?`n" | Where-Object { $_ -notmatch '^\$script:VerifiedPowerShellFiles|^\s+''Start-Setup\.ps1'', ''src\\Setup\.' })
            ($lines -join "`n") | Should -Not -Match '(?i)Presentation(Framework|Core)|WindowsBase|System\.Xaml|System\.Windows\.|XamlReader|Setup\.Gui|Setup\.Model|Start-Setup|Show-SetupWindow' -Because $file
        }
        foreach ($launcher in 'Run-Collector.cmd', 'Start-Portal.cmd', 'Database-Storage.cmd') { Get-Text $launcher | Should -Not -Match '(?i)Setup' -Because $launcher }
    }
}

Describe 'The launcher and the entry script' {
    BeforeAll {
        # A folder shaped like the package: the launcher, a stand-in for the verifier and for the entry script that say how they were started, and the PowerShell of the tests.
        function New-LauncherFolder {
            param([int]$VerifierExit = 0)
            $folder = Join-Path $TestDrive ('launcher (x86) ' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            [void][IO.Directory]::CreateDirectory((Join-Path $folder 'src'))
            [void](New-Item -ItemType Junction -Path (Join-Path $folder 'powershell') -Target $PSHOME)
            Copy-Item -LiteralPath (Join-Path $script:Package 'Start-Setup.cmd') -Destination $folder
            [IO.File]::WriteAllText((Join-Path $folder 'src\Test-PackageIntegrity.ps1'), "param(`$Root, [switch]`$Distribution, [switch]`$SuppressTrustWarning) 'VERIFIER distribution=' + `$Distribution; exit $VerifierExit")
            [IO.File]::WriteAllText((Join-Path $folder 'Start-Setup.ps1'), "'ENTRY args=' + (`$args -join ',') + ' apartment=' + [Threading.Thread]::CurrentThread.GetApartmentState() + ' modules=' + `$env:PSModulePath; exit 0")
            $folder
        }
        function Invoke-Launcher {
            param([string]$Folder, [string[]]$Arguments = @())
            $out = Join-Path $TestDrive ('launcher-' + [guid]::NewGuid().ToString('N') + '.txt')
            $empty = Join-Path $TestDrive 'empty.in'
            [IO.File]::WriteAllText($empty, '')
            $quoted = ($Arguments | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' '
            $process = Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList '/c', "`"$(Join-Path $Folder 'Start-Setup.cmd')`" $quoted" -WindowStyle Hidden -PassThru -Wait -RedirectStandardInput $empty -RedirectStandardOutput $out
            [pscustomobject]@{ Code = $process.ExitCode; Text = [IO.File]::ReadAllText($out) }
        }
    }
    AfterAll { Get-ChildItem -LiteralPath $TestDrive -Directory -Filter 'launcher*' -ErrorAction SilentlyContinue | ForEach-Object { if (Test-Path (Join-Path $_.FullName 'powershell')) { [IO.Directory]::Delete((Join-Path $_.FullName 'powershell')) } } }

    It 'uses the bundled PowerShell by its full path, no profile, the verifier with -Distribution first, and a single-threaded apartment for the window only' {
        $text = Get-Text 'Start-Setup.cmd'
        $text | Should -Match '(?m)^"%~dp0powershell\\pwsh\.exe" -NoLogo -NoProfile -File "%~dp0src\\Test-PackageIntegrity\.ps1" -Root "%~dp0\." -Distribution -SuppressTrustWarning\r?$'
        $text | Should -Match '(?m)^"%~dp0powershell\\pwsh\.exe" -NoLogo -NoProfile -STA -File "%~dp0Start-Setup\.ps1" %check%\r?$'
        $text.IndexOf('Test-PackageIntegrity.ps1') | Should -BeLessThan $text.IndexOf('Start-Setup.ps1" %check%')
        $text | Should -Match '(?m)^set "PSModulePath=%~dp0powershell\\Modules"\r?$'
        $text | Should -Match '(?m)^set POWERSHELL_UPDATECHECK=Off\r?$'
        ([regex]::Matches($text, '%\*')).Count | Should -Be 0
        ([regex]::Matches($text, 'pwsh\.exe')).Count | Should -Be 3
        $text | Should -Not -Match '(?i)-ExecutionPolicy|-Command|-EncodedCommand|-WindowStyle|powershell\.exe"? '
    }

    It 'starts the entry script with nothing, or with -Check in any letter case, after the verifier, with the modules of the package only' -ForEach @(
        @{ Arguments = @(); Expect = 'ENTRY args= apartment=STA' }
        @{ Arguments = @('-Check'); Expect = 'ENTRY args=-Check apartment=STA' }
        @{ Arguments = @('-CHECK'); Expect = 'ENTRY args=-Check apartment=STA' }
    ) {
        $folder = New-LauncherFolder
        $run = Invoke-Launcher $folder $Arguments
        $run.Code | Should -Be 0
        $run.Text | Should -Match 'VERIFIER distribution=True'
        $run.Text | Should -Match ([regex]::Escape($Expect) -replace '-Check', '(?i)-Check')
        $run.Text.IndexOf('VERIFIER') | Should -BeLessThan $run.Text.IndexOf('ENTRY')
        $run.Text | Should -Match ([regex]::Escape("$folder\powershell\Modules"))
    }

    It 'refuses every other argument, with exit code 2 and no start: a task, a script or a launcher with arguments cannot open the console' -ForEach @(
        @{ Arguments = @('-Mode', 'Collect') }, @{ Arguments = @('-Demo') }, @{ Arguments = @('-Check', 'x') }, @{ Arguments = @('-Check', '-Demo') }, @{ Arguments = @('-ConfigPath', 'C:\x.psd1') }
        @{ Arguments = @('-DevelopmentMode') }, @{ Arguments = @('x') }, @{ Arguments = @('-Theme', 'Dark') }, @{ Arguments = @('-Checkx') }
    ) {
        $folder = New-LauncherFolder
        $run = Invoke-Launcher $folder $Arguments
        $run.Code | Should -Be 2
        $run.Text | Should -Match 'takes no argument but -Check'
        $run.Text | Should -Not -Match 'ENTRY'
    }

    It 'stops when the package cannot be verified, before anything else, and waits for a key only when there is a window to read' {
        $folder = New-LauncherFolder -VerifierExit 1
        $run = Invoke-Launcher $folder @('-Check')
        $run.Code | Should -Be 1
        $run.Text | Should -Match 'VERIFIER'
        $run.Text | Should -Match 'The package could not be verified\. Read the message above\.'
        $run.Text | Should -Not -Match 'ENTRY'
    }

    It 'is refused by the verifier of the package when it, the entry script or the window definition differ from the manifest' {
        $verifier = Get-Text 'src\Test-PackageIntegrity.ps1'
        foreach ($name in 'Start-Setup.cmd', 'Start-Setup.ps1', 'src\Setup.Gui.ps1', 'templates\Setup.Gui.xaml') { $verifier | Should -Match ([regex]::Escape("'$name'")) }
    }

    It 'checks as text, in the house format, with the exit code of the verdict, and loads no window system' {
        $run = Invoke-WithAssemblyDump -Script (Join-Path $script:Package 'Start-Setup.ps1') -Parameters @{ Check = $true; DevelopmentMode = $true }
        $output = @($run.Output | ForEach-Object { Remove-Ansi ([string]$_) })
        $run.Code | Should -BeIn 0, 2
        ($output -join "`n") | Should -Match 'Exchange Log Report setup'
        ($output -join "`n") | Should -Match '1/2'
        ($output -join "`n") | Should -Match 'Next steps'
        ($output -join "`n") | Should -Match 'Exit code\s+[02]'
        $run.Assemblies | Should -Be ''
    }

    It 'does not open a window in a thread that is not single-threaded: it says so in text and exits with 1, loading nothing' {
        $output = @(& $script:Pwsh -NoProfile -MTA -File (Join-Path $script:Package 'Start-Setup.ps1') -Demo -DevelopmentMode 2>&1 | ForEach-Object { Remove-Ansi ([string]$_) })
        $LASTEXITCODE | Should -Be 1
        ($output -join "`n") | Should -Match 'single-threaded apartment'
    }

    It 'gives the text and the exit code 1 for each fact that forbids a window, from the one decision function, whatever session the test runs in: the apartment, Server Core, a remote session, no desktop, a restricted language mode' {
        # A copy of the package whose reader of the session facts is replaced by one that answers what the test says; the entry script, the decision and the text are the real ones.
        $copy = Join-Path $TestDrive 'package-copy'
        [void](New-Item -ItemType Directory -Path $copy)
        foreach ($item in Get-ChildItem -LiteralPath $script:Package | Where-Object { $_.Name -notin 'docs', 'PackageIntegrity.psd1' }) { Copy-Item -LiteralPath $item.FullName -Destination $copy -Recurse }
        $model = Join-Path $copy 'src\Setup.Model.ps1'
        $override = @(
            'function Get-SetupSessionFact {'
            '    $f = Get-Content -LiteralPath (Join-Path $PSScriptRoot ''..\forced-facts.json'') -Raw | ConvertFrom-Json'
            '    [pscustomobject]@{ InstallationType = [string]$f.InstallationType; Interactive = [bool]$f.Interactive; Remote = [bool]$f.Remote; LanguageMode = [string]$f.LanguageMode; Apartment = [string]$f.Apartment }'
            '}'
        ) -join "`r`n"
        $rawModel = [IO.File]::ReadAllText($model) -replace '(?s)\r?\n# SIG # Begin signature block.*$', ''
        [IO.File]::WriteAllText($model, $rawModel + "`r`n" + $override + "`r`n")
        $cases = @(
            @{ Fact = @{ Apartment = 'MTA'; InstallationType = 'Server Core'; Interactive = $false; Remote = $true; LanguageMode = 'ConstrainedLanguage' }; Words = 'single-threaded apartment' }
            @{ Fact = @{ Apartment = 'STA'; InstallationType = 'Server Core'; Interactive = $false; Remote = $true; LanguageMode = 'ConstrainedLanguage' }; Words = 'Server Core' }
            @{ Fact = @{ Apartment = 'STA'; InstallationType = 'Server'; Interactive = $false; Remote = $true; LanguageMode = 'ConstrainedLanguage' }; Words = 'remote PowerShell session' }
            @{ Fact = @{ Apartment = 'STA'; InstallationType = 'Server'; Interactive = $false; Remote = $false; LanguageMode = 'ConstrainedLanguage' }; Words = 'no desktop' }
            @{ Fact = @{ Apartment = 'STA'; InstallationType = 'Server'; Interactive = $true; Remote = $false; LanguageMode = 'ConstrainedLanguage' }; Words = 'ConstrainedLanguage mode' }
        )
        foreach ($case in $cases) {
            [IO.File]::WriteAllText((Join-Path $copy 'forced-facts.json'), ($case.Fact | ConvertTo-Json))
            $info = [Diagnostics.ProcessStartInfo]::new($script:Pwsh)
            foreach ($argument in '-NoProfile', '-NonInteractive', '-STA', '-File', (Join-Path $copy 'Start-Setup.ps1'), '-Demo', '-DevelopmentMode') { $info.ArgumentList.Add($argument) }
            $info.UseShellExecute = $false; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true; $info.RedirectStandardInput = $true
            $process = [Diagnostics.Process]::Start($info)
            $process.StandardInput.Close()
            $out = $process.StandardOutput.ReadToEndAsync(); $err = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(120000)) { $process.Kill() }
            $text = Remove-Ansi (([string]$out.Result + [string]$err.Result) -replace '\s*\r?\n\s*', ' ')
            $code = $process.ExitCode
            $process.Dispose()
            $code | Should -Be 1 -Because $case.Words
            $text | Should -Match ([regex]::Escape($case.Words)) -Because $text
            $text | Should -Match 'DEMONSTRATION, made-up data'
        }
    }

    It 'knows only -Check, -Demo, -Theme and -DevelopmentMode: none of them names a file, a script, a runner or a value of the configuration' {
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package 'Start-Setup.ps1'), [ref]$null, [ref]$null)
        $parameters = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        $parameters | Should -Be @('Check', 'Demo', 'Theme', 'DevelopmentMode')
        @($ast.ParamBlock.Parameters | Where-Object { $_.StaticType -eq [string] }).Count | Should -Be 1
        (Get-Text 'Start-Setup.ps1') | Should -Not -Match '\$env:(?!PSModulePath)\w+|GetEnvironmentVariable'
    }

    It 'sets the culture of the process and the module path of the package as its first acts' {
        $text = Get-Text 'Start-Setup.ps1'
        $text | Should -Match '\$env:PSModulePath = Join-Path \$PSHOME ''Modules'''
        $text | Should -Match 'CurrentCulture = \[Globalization\.CultureInfo\]::GetCultureInfo\(''en-US''\)'
        $text.IndexOf('PSModulePath') | Should -BeLessThan $text.IndexOf('Import-Module')
    }

    It 'keeps the four decision functions of the other entry scripts, word for word' {
        foreach ($name in 'Get-OwnerSignatureVerdict', 'Get-PathReparseTag', 'Test-ReparseTagAllowed', 'Get-RefusedReparseTag') {
            $texts = foreach ($relative in 'Start-Setup.ps1', 'Database-Storage.ps1', 'Invoke-ExchangeLogReport.ps1') {
                $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package $relative), [ref]$null, [ref]$null)
                $found = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name }, $true))
                $found.Count | Should -Be 1 -Because "$name in $relative"
                $found[0].Extent.Text.Replace("`r`n", "`n")
            }
            @($texts | Select-Object -Unique).Count | Should -Be 1 -Because $name
        }
    }

    It 'keeps the function that holds the verified files and the list of what it holds, word for word in the three entry scripts and the module' {
        $files = 'Start-Setup.ps1', 'Database-Storage.ps1', 'Invoke-ExchangeLogReport.ps1', 'ExchangeLogReport.psm1'
        $functions = foreach ($relative in $files) {
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package $relative), [ref]$null, [ref]$null)
            $found = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Lock-PackageFiles' }, $true))
            $found.Count | Should -Be 1 -Because $relative
            $found[0].Extent.Text.Replace("`r`n", "`n")
        }
        @($functions | Select-Object -Unique).Count | Should -Be 1
        $lists = foreach ($relative in $files) {
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package $relative), [ref]$null, [ref]$null)
            $found = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -ceq '$script:VerifiedPowerShellFiles' }, $true))
            $found.Count | Should -Be 1 -Because $relative
            $found[0].Extent.Text.Replace("`r`n", "`n")
        }
        @($lists | Select-Object -Unique).Count | Should -Be 1
    }

    It 'holds a file that another process holds for a moment with the bounds that the module uses for its work files, and refuses with an identifier' {
        $module = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Package 'ExchangeLogReport.psm1'), [ref]$null, [ref]$null)
        $step = $module.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Invoke-ExlWorkStep' }, $true)
        $hold = $module.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Lock-PackageFiles' }, $true)
        $pattern = '\$delays = [0-9, ]+'
        [regex]::Match($hold.Extent.Text, $pattern).Value | Should -Be ([regex]::Match($step.Extent.Text, $pattern).Value)
        [regex]::Match($hold.Extent.Text, '-2147024891, -2147024864').Success | Should -BeTrue
        [regex]::Match($step.Extent.Text, '-2147024891, -2147024864').Success | Should -BeTrue
        $hold.Extent.Text | Should -Match 'PackageFileMissing'
        $hold.Extent.Text | Should -Match 'PackageFileLocked'
        $hold.Extent.Text | Should -Match 'PackageFileRedirected'
        $hold.Extent.Text | Should -Not -Match '(?i)\.Message'
    }
}

Describe 'The other modes never load the window system' {
    BeforeAll {
        # A configuration of one server (this computer) in a folder of the test drive: Collect, Status and Portal start, find nothing to do and stop.
        $script:Dir = Join-Path $TestDrive 'modes'
        [void][IO.Directory]::CreateDirectory($script:Dir)
        $text = [IO.File]::ReadAllText((Join-Path $script:Package 'config\ExchangeLogReport.config.psd1'))
        $text = [regex]::Replace($text, '(?ms)^    Servers = @\(.*?^    \)', "    Servers = @(`r`n        @{ Name = 'localhost' }`r`n    )")
        $text = $text.Replace("'.\data\ExchangeLogReport.sqlite'", "'$($script:Dir)\data\test.sqlite'")
        $script:Config = Join-Path $script:Dir 'test.config.psd1'
        [IO.File]::WriteAllText($script:Config, $text, [Text.UTF8Encoding]::new($true))
        function Invoke-ModeDump {
            param([hashtable]$Parameters)
            $Parameters['DevelopmentMode'] = $true
            Invoke-WithAssemblyDump -Script (Join-Path $script:Package 'Invoke-ExchangeLogReport.ps1') -Parameters $Parameters
        }
    }

    It 'loads no Presentation, WindowsBase, Xaml or UI Automation assembly in Collect, Status or Portal' -ForEach @(
        @{ Name = 'Collect'; Parameters = @{ Mode = 'Collect'; ConfigPath = '@CONFIG@'; Server = 'localhost' } }
        @{ Name = 'Status'; Parameters = @{ Mode = 'Status'; ConfigPath = '@CONFIG@' } }
        @{ Name = 'Portal'; Parameters = @{ Mode = 'Portal'; ConfigPath = '@CONFIG@'; DatabasePath = '@DIR@\none.sqlite'; Port = '0'; NoBrowser = $true } }
    ) {
        $resolved = @{}
        foreach ($key in $Parameters.Keys) { $resolved[$key] = if ($Parameters[$key] -is [string]) { $Parameters[$key].Replace('@CONFIG@', $script:Config).Replace('@DIR@', $script:Dir) } else { $Parameters[$key] } }
        $run = Invoke-ModeDump $resolved
        $run.Assemblies | Should -Be '' -Because ($run.Output -join ' ')
    }
}

Describe 'The window, walked off screen' {
    It 'builds every screen from a model without a failure, from verified-style bytes, with the window system loaded from the PowerShell of the tests' {
        foreach ($screen in 'Home', 'Check', 'Servers', 'Roles', 'Collection', 'Storage', 'Schedule', 'Mail', 'Review', 'Start') {
            $script:R.Walk[$screen].Failed | Should -BeFalse -Because "${screen}: $($script:R.Walk[$screen].Text)"
        }
        $script:R.Assemblies | Should -Be 0
        $script:R.Theme | Should -Be 'True'
    }

    It 'puts the controls that each screen needs on it, each with an automation id, and no id twice' {
        $expected = @{
            Home = @('Mode.First', 'Mode.Edit', 'Guide.Copy', 'Guide.Command')
            Check = @('Check.Package', 'Check.Administrator', 'Check.File', 'Check.Change.Servers', 'Check.Change.Mail')
            Servers = @('Servers.NewName', 'Servers.Add', 'Servers.CheckAccess', 'Servers.Discover', 'Servers.Remove.1')
            Roles = @('Roles.1.Both', 'Roles.1.Transport', 'Roles.1.ClientAccess', 'Roles.1.Decommission', 'Roles.4.ClientAccess')
            Collection = @('Collection.HttpProxy', 'Collection.EwsBackEnd', 'Collection.Detail.Collection.TlsDetail', 'Collection.Override', 'Collection.Override.Server')
            Storage = @('Storage.Preset.Standard', 'Storage.RetentionDays', 'Storage.QueueRetentionDays', 'Storage.DatabasePath', 'Report.OutputPath', 'Storage.MinFreeSpaceMB', 'Storage.Action.Warn', 'Storage.Action.Stop', 'Storage.Action.Off', 'Report.TimeZone', 'Report.Format.Csv', 'Report.Type.Usage')
            Schedule = @('Schedule.Collect', 'Schedule.Daily', 'Schedule.Monthly', 'Schedule.Rhythm.Copy', 'Collection.BackfillDays')
            Mail = @('Mail.Enabled')
            Review = @('Review.Ack', 'Review.Accepted')
            Start = @('Start.Saved', 'Start.CreateTasks.Run', 'Start.CreateTasks.Copy', 'Start.CounterSetBlocks.Run', 'Start.Collect.Run', 'Start.Status.Run')
        }
        foreach ($screen in $expected.Keys) {
            $ids = @($script:R.Walk[$screen].Ids)
            foreach ($id in $expected[$screen]) { $ids | Should -Contain $id -Because "$screen needs $id" }
            @($ids | Group-Object | Where-Object { $_.Count -gt 1 -and $_.Name -notlike '*.Command' -and $_.Name -notlike '*.Copy' }).Count | Should -Be 0 -Because "$screen has an id twice"
        }
    }

    It 'shows the same Start page steps as the model and the mail step only when e-mail is on' {
        @($script:R.Run.Commands | Sort-Object) | Should -Be @(@('.\Run-Collector.cmd -Mode Status -CreateTasks', '.\Run-Collector.cmd -Mode Status -CounterSetCommands', '.\Run-Collector.cmd -Mode Collect', '.\Run-Collector.cmd -Mode Status', '.\Run-Collector.cmd -Mode MailCheck') | Sort-Object)
        $script:R.Walk.Start.Ids | Should -Not -Contain 'Start.MailCheck.Run'
        $script:R.Run.Ids | Should -Match 'Start\.MailCheck\.Run'
    }

    It 'lets every pill be used in edit mode, shows the context, and hides the stepper on the first page' {
        $edit = $script:R.Walk.Roles.Frame
        @($edit.Steps.Values | Where-Object { -not $_ }).Count | Should -Be 0
        $edit.Steps.Keys.Count | Should -Be 8
        $edit.Context | Should -Be 'Editing the configuration'
        $script:R.Walk.Home.Frame.Stepper | Should -Be 'Collapsed'
        $script:R.Walk.Start.Frame.Context | Should -Be 'Saved'
        @($script:R.Walk.Start.Frame.Steps.Values | Where-Object { $_ }).Count | Should -Be 0
    }

    It 'in a first setup waits for a pill to be visited, and keeps what was visited when the operator goes back' {
        $first = $script:R.First
        $first.Check.Context | Should -Be 'First setup, step 1 of 8'
        $first.Check.Steps['Step.Check'] | Should -BeTrue
        $first.Check.Steps['Step.Servers'] | Should -BeFalse
        $first.Servers.Context | Should -Be 'First setup, step 2 of 8'
        $first.Servers.Steps['Step.Servers'] | Should -BeTrue
        $first.Servers.Steps['Step.Roles'] | Should -BeFalse
        $first.Roles.Steps['Step.Roles'] | Should -BeTrue
        $first.BackToCheck.Steps['Step.Roles'] | Should -BeTrue
        $first.BackToCheck.Steps['Step.Collection'] | Should -BeFalse
        $first.CheckText | Should -Match 'The configuration file is the delivered one'
    }

    It 'follows the Continue rules: a mode first, one server at least, a number that is a number, Skip when mail is off, Save only when ticked, Close at the end' {
        $r = $script:R.Rules
        $r.HomeNoMode.PrimaryEnabled | Should -BeFalse
        $r.HomeNoMode.Primary | Should -Be 'Start'
        $r.HomeNoMode.Footer | Should -Be 'Choose what you want to do.'
        $r.HomeMode.PrimaryEnabled | Should -BeTrue
        $r.NoServer.PrimaryEnabled | Should -BeFalse
        $r.NoServer.Footer | Should -Be 'Add at least one server to continue.'
        $r.OneServer.PrimaryEnabled | Should -BeTrue
        $r.ServerRows | Should -Be 1
        $r.Duplicate | Should -Match 'is already in the list'
        $r.Bad | Should -Match 'line break|control'
        $r.StorageBad.PrimaryEnabled | Should -BeFalse
        $r.StorageBad.Footer | Should -Be 'Fix the red message to continue.'
        $r.StorageText | Should -Match 'Detail cannot be kept longer than usage: 14 days of detail is more than 5 days of usage'
        $r.StorageGood.PrimaryEnabled | Should -BeTrue
        $r.MailOff.Primary | Should -Be 'Skip'
        $r.MailOn.Primary | Should -Be 'Continue'
        $r.MailOn.PrimaryEnabled | Should -BeFalse
        foreach ($id in 'Mail.SmtpServer', 'Mail.Port', 'Mail.Encryption.StartTls', 'Mail.From', 'Mail.To') { $r.MailIds | Should -Match ([regex]::Escape($id)) }
        $r.ReviewNoAck.Primary | Should -Be 'Save the configuration'
        $r.ReviewNoAck.PrimaryEnabled | Should -BeFalse
        $r.ReviewNoAck.Footer | Should -Be 'The module refuses this configuration: go back to fix it.'
        $script:R.Walk.Start.Frame.Primary | Should -Be 'Close'
        $script:R.Walk.Start.Frame.BackVisible | Should -BeFalse
        $script:R.Walk.Check.Frame.BackVisible | Should -BeTrue
    }

    It 'is read-only when not an administrator and when the folder can be written by others: no Save, no Next steps, no Discover, Restart only where it is safe' {
        $s = $script:R.States
        $s.admin.Review.PrimaryEnabled | Should -BeTrue
        $s.admin.Review.Footer | Should -Be 'Ready to save.'
        $s.admin.RestartEnabled | Should -BeFalse
        $s.admin.DiscoverEnabled | Should -BeTrue
        $s.admin.StartButtons | Should -Not -Contain $false
        $s.admin.HomeIds | Should -Not -Match 'Home\.ReadOnly'
        $s.user.HomeIds | Should -Match 'Home\.ReadOnly'
        $s.user.ReviewIds | Should -Match 'Review\.ReadOnly'
        $s.user.Review.PrimaryEnabled | Should -BeFalse
        $s.user.Review.Footer | Should -Be 'Saving needs an administrator.'
        $s.user.RestartExists | Should -BeTrue
        $s.user.RestartEnabled | Should -BeTrue
        $s.user.DiscoverEnabled | Should -BeFalse
        $s.user.StartButtons | Should -Not -Contain $true
        $s.user.ScheduleText | Should -Match 'Not running as administrator'
        $s.writable.ReviewIds | Should -Match 'Review\.WritableFolder'
        $s.writable.Review.PrimaryEnabled | Should -BeFalse
        $s.writable.RestartEnabled | Should -BeFalse
        $s.writable.DiscoverEnabled | Should -BeFalse
        $s.writable.StartButtons | Should -Not -Contain $true
        $s.busy.HomeIds | Should -Match 'Home\.Busy'
        $s.busy.ReviewIds | Should -Match 'Review\.Busy'
        $s.busy.Review.PrimaryEnabled | Should -BeFalse
        $s.busy.Review.Footer | Should -Be 'Another setup console is open on this package folder: this one is read-only.'
        $s.busy.DiscoverEnabled | Should -BeFalse
        $s.busy.StartButtons | Should -Not -Contain $true
        foreach ($case in 'admin', 'user', 'writable', 'busy') { $s[$case].FileUntouched | Should -BeTrue -Because "$case wrote nothing before a save" }
    }

    It 'when the file changed on disk: writes nothing, says so, offers the two values, and applies the choice' {
        $c = $script:R.Changed
        $c.DialogOpen | Should -BeTrue
        $c.Title | Should -Be 'The file changed while this window was open'
        $c.Overlay | Should -Be 'Visible'
        $c.PageEnabled | Should -BeFalse
        $c.Written | Should -BeTrue
        $c.Backup | Should -BeFalse
        $c.MineExists | Should -BeTrue
        $c.RereadEnabledBefore | Should -BeFalse
        $c.RereadEnabledAfter | Should -BeTrue
        $c.DialogAfter | Should -BeFalse
        $c.Retention | Should -Be 120
        $c.Backfill | Should -Be 7
        $c.Pending | Should -Be 1
        $c.AckReset | Should -BeFalse
    }

    It 'hands the password to the module once: it is in the box until Save, and in no model, page, file or result after it' {
        $s = $script:R.Secret
        $s.LengthBefore | Should -Be 16
        $s.StillThere | Should -Be 16
        $s.LengthAfter | Should -Be 0
        $s.Screen | Should -Be 'Start'
        $s.CredentialFile | Should -BeTrue
        $s.CredentialSaved | Should -BeTrue
        $s.PageHasSecret | Should -BeFalse
        $s.ModelHasSecret | Should -BeFalse
        $s.Config | Should -Not -Match 'Pa55|svc-report|Password'
        $s.CredentialText | Should -Not -Match 'Pa55-Secret-Word'
    }

    It 'marks every screen of a demonstration, writes nothing and starts nothing' {
        $d = $script:R.Demo
        $d.Banner | Should -Be 'Visible'
        $d.BannerText | Should -Match '^DEMONSTRATION\. Every name and number on this screen is made up\.'
        $d.Screen | Should -Be 'Start'
        $d.Runs | Should -BeGreaterThan 3
        $d.Calls | Should -Be 0
        $d.Process | Should -Be 0
        $d.ConfigUnchanged | Should -BeTrue
        $d.Backup | Should -BeFalse
        foreach ($screen in 'Home', 'Check', 'Servers', 'Roles', 'Collection', 'Storage', 'Schedule', 'Mail', 'Review', 'Start') { $script:R.Walk[$screen].Frame.Banner | Should -Be 'Visible' -Because $screen }
    }

    It 'starts the commands of the Start page through the one function, shows their lines, and turns a done step off' {
        $k = $script:R.Run
        $k.Calls.Count | Should -Be 2
        $k.Calls[0] | Should -Match 'Run-Collector\.cmd\|-Mode Status -CounterSetCommands$'
        $k.Calls[1] | Should -Match 'Run-Collector\.cmd\|-Mode Status$'
        $k.Output | Should -Match 'line one'
        $k.Done | Should -Be @('CounterSetBlocks', 'Status')
        $k.StatusDisabled | Should -BeTrue
    }

    It 'puts dialogs in the window: the frame is off behind them, Cancel is the cancel button, the focus cycles, the access keys are on the buttons' {
        $g = $script:R.Dialogs
        $g.Overlay | Should -Be 'Visible'
        $g.PageEnabled | Should -BeFalse
        $g.ActionsEnabled | Should -BeFalse
        $g.StepperEnabled | Should -BeFalse
        $g.CancelIsCancel | Should -BeTrue
        $g.Cycle | Should -Be 'Cycle'
        $g.OverlayAfter | Should -Be 'Collapsed'
        $g.PageEnabledAfter | Should -BeTrue
        $g.PrimaryAccess | Should -BeTrue
        $g.BackAccess | Should -BeTrue
    }

    It 'lets Discover start only with a host name or nothing, and shows the command it starts' {
        $g = $script:R.Dialogs
        $g.DiscoverRunEnabled | Should -BeTrue
        $g.DiscoverIpEnabled | Should -BeFalse
        $g.DiscoverIpCommand | Should -Be '.\Run-Collector.cmd -Mode Discover'
        $g.DiscoverNameEnabled | Should -BeTrue
        $g.DiscoverNameCommand | Should -Be '.\Run-Collector.cmd -Mode Discover -ConnectTo EX-MBX-01'
    }

    It 'follows the theme of Windows: the colours of the system in high contrast, the house accent in light and dark, dark text on the light accent of the dark theme' {
        $t = $script:R.Themes
        $t.HcCard | Should -BeTrue
        $t.HcText | Should -BeTrue
        $t.LightAccent | Should -Be '#FFB11F4B'
        $t.DarkAccent | Should -Be '#FFFD8EA1'
        $t.DarkAccentText | Should -Be '#FF1A1A1A'
    }

    It 'puts the side column under the main one when the window is narrow, and draws a window with content' {
        $l = $script:R.Layout
        $l.WideColumn | Should -Be 1
        $l.WideRow | Should -Be 0
        $l.NarrowColumn | Should -Be 0
        $l.NarrowRow | Should -Be 1
        $l.Colours | Should -BeGreaterThan 8
        $l.Width | Should -BeGreaterThan 1000
    }
    It 'shows nothing of the computer it runs on in a demonstration: no user name, machine name, package folder, temporary folder or profile folder on any screen, in any mode, or in a dialog' {
        $machine = $script:R.Machine
        $leak = $script:R.Leak
        $leak.edit.Length | Should -BeGreaterThan 5000
        $leak.first.Length | Should -BeGreaterThan 3000
        $needles = @($machine.User, $machine.Computer, $machine.Package, $machine.Temp, $machine.Home, $machine.Profile) | Where-Object { $_ -and $_.Length -ge 3 } | Select-Object -Unique
        $needles.Count | Should -BeGreaterThan 3
        foreach ($kind in 'edit', 'first') {
            foreach ($needle in $needles) { $leak[$kind].IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) | Should -Be -1 -Because "$kind shows '$needle'" }
        }
        $leak.edit | Should -Match ([regex]::Escape('C:\Program Files\ExchangeLogReport\config\backup\ExchangeLogReport.config.20260115T093000Z.psd1'))
        $leak.edit | Should -Match ([regex]::Escape('C:\Program Files\ExchangeLogReport\config\ExchangeLogReport.config.psd1'))
        $leak.edit | Should -Match ([regex]::Escape('contoso\exchange-admin'))
    }

    It 'tells the operator, when the writer refuses a save that the window allowed, why: the reasons and the accounts, the window then turns Save off, and nothing was written' {
        $q = $script:R.Refused
        $q.Dialog | Should -BeTrue
        $q.Title | Should -Be 'The configuration was not saved'
        $q.Text | Should -Match 'an account that is not an administrator can change the package folder'
        $q.Text | Should -Match ([regex]::Escape('S-1-5-11 C:\Tool\config'))
        $q.Screen | Should -Be 'Review'
        $q.Findings | Should -Be 1
        $q.Untouched | Should -BeTrue
        $q.Backup | Should -BeFalse
        $q.PrimaryAfter | Should -BeFalse
    }

    It 'says plainly, for a command that opens a window of its own, that a window opened and to come back when it has finished, and does not wait for it' {
        $k = $script:R.Run
        $k.CollectText | Should -Match 'A window opened\. Come back here when it has finished, then run the check below to see the result\.'
        $k.CollectButton | Should -Be 'Started'
        $k.CollectEnabled | Should -BeFalse
        $k.CollectText | Should -Not -Match 'Running\.\.\.'
    }

    It 'lets the main column use the width of the window on a page that has no side column' {
        $l = $script:R.Layout
        $l.RolesWidth | Should -BeGreaterThan ($l.ViewportWidth - 60)
    }
}
