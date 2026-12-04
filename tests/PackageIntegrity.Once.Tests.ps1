#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    The package is verified once in a process, and nothing that the process uses afterwards is taken on the word of that check alone.

    The entry script runs the signed verifier (manifest, signatures, hashes of the whole tree) at the start of its process and hands the result to the module it
    imports. After that, whoever uses a file compares the bytes it uses with the hashes the signed manifest listed: the module with its own files and the
    manifest when it takes the result (Assert-ExlVerifiedPowerShellFiles), the engine with the sources it hashes and compiles (Lock-ExlEngineSources), the loader
    of the SQLite libraries with the libraries it hashes and holds open (Lock-ExlPackageFiles). A separate process verifies for itself.

    The cases run the real entry script, module and verifier from a copy of the package whose Authenticode checks are a recording stub
    (tests\support\PackageFixture.ps1); a hook of the copy of the verifier changes a file at the instant after the check and before its use.

    The verifier, every signed PowerShell file and the manifest are held open from before the signature check until the process ends, so that hook cannot change
    them: the cases of the last block try to swap, delete, overwrite and rename them and their folders from inside the process and from another one.
#>

BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot 'support\PackageFixture.ps1')
    $script:Repo = Split-Path $PSScriptRoot -Parent
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Work = Join-Path ([IO.Path]::GetTempPath()) ('exl-once-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][IO.Directory]::CreateDirectory($script:Work)
    $script:Package = Join-Path $script:Work 'package'
    [void](New-StubbedPackage -RepoRoot $script:Repo -Destination $script:Package)
    $script:Counter = Join-Path $script:Work 'signatures.txt'
    $script:Entry = Join-Path $script:Package 'Invoke-ExchangeLogReport.ps1'
    $script:Psd1 = Join-Path $script:Package 'ExchangeLogReport.psd1'
    $script:Database = Join-Path $script:Work 'data\ExchangeLogReport.sqlite'
    # The bytes of every file a case changes, to put them back.
    $script:Changed = 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src\Get-ExlExchangeSettings.ps1', 'Invoke-ExchangeLogReport.ps1', 'PackageIntegrity.psd1', 'Database-Storage.ps1', 'Start-Setup.ps1', 'src\Test-PackageIntegrity.ps1', 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1', 'src\Engine.Text.cs', 'lib\sqlite\Microsoft.Data.Sqlite.dll', 'templates\Report.template.js'
    $script:Pristine = @{}
    foreach ($relative in $script:Changed) { $script:Pristine[$relative] = [IO.File]::ReadAllBytes((Join-Path $script:Package $relative)) }

    # One child process: the text it wrote, its exit code, and how often each file had its signature checked.
    function Invoke-Child([string]$Code, [string]$AfterVerify = '') {
        Remove-Item -LiteralPath $script:Counter -ErrorAction SilentlyContinue
        $env:EXL_TEST_COUNTER = $script:Counter
        $env:EXL_TEST_AFTER_VERIFY = $AfterVerify
        try {
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Code))
            $text = (& $script:Pwsh -NoProfile -NonInteractive -EncodedCommand $encoded 2>&1 | Out-String)
            $exit = $LASTEXITCODE
        }
        finally { Remove-Item Env:\EXL_TEST_COUNTER, Env:\EXL_TEST_AFTER_VERIFY -ErrorAction SilentlyContinue }
        $checks = @{}
        if (Test-Path -LiteralPath $script:Counter) {
            foreach ($line in [IO.File]::ReadAllLines($script:Counter)) { $name = $line.Split('|')[1]; $checks[$name] = 1 + [int]$checks[$name] }
        }
        [pscustomobject]@{ Text = [regex]::Replace($text, '\x1b\[[0-9;]*m', ''); Code = $exit; Checks = $checks }
    }
    # The files are held until the process ends. The cases that exercise what the module checks for a root that this process verified, whatever happens to the files
    # afterwards, let go of the holds first, as a process that verified without them would be.
    $script:Release = 'foreach ($held in @([AppDomain]::CurrentDomain.GetData(''ExchangeLogReport.HeldFiles'').Values)) { $held.Dispose() }'
    function Restore-Package { foreach ($relative in $script:Changed) { [IO.File]::WriteAllBytes((Join-Path $script:Package $relative), $script:Pristine[$relative]) } }
    # A Portal start of the entry script, which stops by itself after a few seconds without a request.
    function Start-Portal([string]$AfterVerify = '') {
        $ready = Join-Path $script:Work 'ready.json'
        Remove-Item -LiteralPath $ready -ErrorAction SilentlyContinue
        $run = Invoke-Child ("& '$script:Entry' -Mode Portal -DatabasePath '$script:Database' -NoBrowser -Port 0 -IdleMinutes 0.05 -ReadyFile '$ready' -DevelopmentMode; 'EXIT=' + `$LASTEXITCODE") $AfterVerify
        $run | Add-Member -NotePropertyName Ready -NotePropertyValue (Test-Path -LiteralPath $ready) -PassThru
    }

    # A report that collects first, from a folder of logs that holds none: it builds the HTML page from the templates of the package.
    $noise = foreach ($entry in (Import-PowerShellDataFile -LiteralPath (Join-Path $script:Package 'config\ExchangeLogReport.config.psd1')).Noise.GetEnumerator() | Sort-Object Key) {
        "$($entry.Key) = @($((@($entry.Value | ForEach-Object { "'" + ([string]$_).Replace("'", "''") + "'" })) -join ','))"
    }
    $script:ReportFolder = Join-Path $script:Work 'reports'
    $script:ReportConfig = Join-Path $script:Work 'report.config.psd1'
    [void][IO.Directory]::CreateDirectory((Join-Path $script:Work 'logs\X01\Exchange'))
    [IO.File]::WriteAllText($script:ReportConfig, @"
@{
    Servers = @(@{ Name = 'X01'; Role = 'Mailbox'; ExchangePath = '$(Join-Path $script:Work 'logs\X01\Exchange')'; IisLogPath = '$(Join-Path $script:Work 'iis')' })
    Sources = @{}
    Noise = @{ $($noise -join "`n") }
    Collection = @{ StaleSourceHours = 0 }
    Storage = @{ DatabasePath = '$script:Database' }
    Report = @{ OutputPath = '$script:ReportFolder'; Formats = @('Csv', 'Html') }
    Logging = @{ Path = '$(Join-Path $script:Work 'logfolder')' }
    Mail = @{ Enabled = `$false }
}
"@, [Text.UTF8Encoding]::new($false))
    function Start-Report([string]$AfterVerify = '') {
        Remove-Item -LiteralPath $script:ReportFolder -Recurse -Force -ErrorAction SilentlyContinue
        $run = Invoke-Child ("& '$script:Entry' -Mode Report -ReportType Usage -Range Last7Days -Collect -ConfigPath '$script:ReportConfig' -DevelopmentMode; 'EXIT=' + `$LASTEXITCODE") $AfterVerify
        $run | Add-Member -NotePropertyName Pages -NotePropertyValue @(Get-ChildItem -LiteralPath $script:ReportFolder -Recurse -Filter '*.html' -ErrorAction SilentlyContinue).Count -PassThru
    }

    # A database of the current schema, made by the engine of the copy (an empty one: the portal opens it read-only).
    [void][IO.Directory]::CreateDirectory((Split-Path $script:Database))
    $made = Invoke-Child ("Import-Module '$script:Psd1' -Force 3>`$null; Initialize-ExlEngine -Root '$script:Package'; [ExchangeLogReport.Store]::new('$script:Database', `$false, 'synthetic').Dispose(); 'MADE'")
    if ($made.Text -notmatch 'MADE') { throw "The database of the cases was not made: $($made.Text)" }
}

AfterAll {
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) { Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'The package is verified once in a process' {
    AfterEach { Restore-Package }

    It 'checks the manifest and each PowerShell file once for a Portal start, not once per step' {
        $run = Start-Portal
        $run.Text | Should -Match 'EXIT=0'
        $run.Text | Should -Match 'Portal stopped: idle for'
        # One run of the verifier: the manifest and each file it lists as signed are judged once; the verifier itself three times (the entry script before it
        # runs it, then its own two checks of itself).
        foreach ($name in 'PackageIntegrity.psd1', 'Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'Get-ExlExchangeSettings.ps1') {
            $run.Checks[$name] | Should -Be 1 -Because "the signature of $name is judged by the verifier of the start only"
        }
        $run.Checks['Test-PackageIntegrity.ps1'] | Should -Be 3
    }

    It 'checks once when the module is imported and its checks are then called again and again' {
        $run = Invoke-Child ("Import-Module '$script:Psd1' -Force 3>`$null; & (Get-Module ExchangeLogReport) { Assert-ExlPackageIntegrity; Assert-ExlPackageIntegrity -Root `$script:ToolRoot; Assert-ExlPackageIntegrity }; 'DONE'")
        $run.Text | Should -Match 'DONE'
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1
    }

    It 'does not verify again for a module that is imported again: the process holds the verification, and the files are compared with it' {
        $run = Invoke-Child ("Import-Module '$script:Psd1' -Force 3>`$null; Import-Module '$script:Psd1' -Force 3>`$null; 'DONE'")
        $run.Text | Should -Match 'DONE'
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1
    }

    It 'takes the result of the entry script once, and refuses a result that is not for its own package instead of verifying in its place' {
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
`$domain = [AppDomain]::CurrentDomain
`$domain.SetData('ExchangeLogReport.VerifiedStart', [pscustomobject]@{ Root = 'C:\Elsewhere'; Signer = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'; ManifestSha256 = ('0' * 64); Files = @([pscustomobject]@{ Path = 'x'; Sha256 = ('0' * 64) }); Distribution = `$false })
try { Import-Module '$script:Psd1' -Force 3>`$null; 'IMPORTED' } catch { 'REFUSED: ' + `$_.Exception.Message }
'TAKEN=' + (`$null -eq `$domain.GetData('ExchangeLogReport.VerifiedStart'))
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'TAKEN=True'
        $run.Text | Should -Match 'REFUSED: Package integrity \[HandOverRejected\]'
        $run.Text | Should -Not -Match 'IMPORTED'
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1 -Because 'the module does not verify in place of a result that it refused'
    }

    It 'refuses a changed package when the module is imported without the entry script' {
        $template = Join-Path $script:Package 'templates\Report.template.js'
        $original = [IO.File]::ReadAllBytes($template)
        [IO.File]::AppendAllText($template, "`r`n// changed")
        try {
            $run = Invoke-Child ("try { Import-Module '$script:Psd1' -Force 3>`$null } catch { 'REFUSED: ' + `$_.Exception.Message }")
            $run.Text | Should -Match 'REFUSED: Package integrity: SHA256 mismatch: templates\\Report\.template\.js'
        }
        finally { [IO.File]::WriteAllBytes($template, $original) }
    }
}

Describe 'A package that was verified stays verified for the life of the process' {
    AfterEach {
        Restore-Package
        Remove-Item -LiteralPath (Join-Path $script:Package 'engine') -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'refuses to initialize the engine, and compiles nothing, when the manifest is deleted after the verification' {
        $manifest = Join-Path $script:Package 'PackageIntegrity.psd1'
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
$script:Release
`$module = Get-Module ExchangeLogReport
Remove-Item -LiteralPath '$manifest'
'HELD=' + (& `$module { param(`$r) (Get-ExlVerifiedSourceHashes -Root `$r).Count } '$script:Package')
try { & `$module { param(`$r) Initialize-ExlEngine -Root `$r } '$script:Package'; 'INITIALIZED' } catch { 'REFUSED: ' + `$_.Exception.Message }
'COMPILED=' + [bool]('ExchangeLogReport.Store' -as [type])
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'HELD=\d{3}'
        $run.Text | Should -Match 'REFUSED: Package integrity \[ManifestMissing\]'
        $run.Text | Should -Not -Match 'INITIALIZED'
        $run.Text | Should -Match 'COMPILED=False'
    }

    It 'refuses a module that is imported again after the manifest was deleted, and keeps no engine' {
        $manifest = Join-Path $script:Package 'PackageIntegrity.psd1'
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
$script:Release
Remove-Item -LiteralPath '$manifest'
try { Import-Module '$script:Psd1' -Force 3>`$null; 'IMPORTED' } catch { 'REFUSED: ' + `$_.Exception.Message }
'COMPILED=' + [bool]('ExchangeLogReport.Store' -as [type])
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'REFUSED: Package integrity \[ManifestMissing\]'
        $run.Text | Should -Not -Match 'IMPORTED'
        $run.Text | Should -Match 'COMPILED=False'
    }

    It 'keeps what the process verified when the manifest is replaced by another: the files are compared with the hashes held, not with the disk' {
        $manifest = Join-Path $script:Package 'PackageIntegrity.psd1'
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
$script:Release
[IO.File]::WriteAllText('$manifest', '@{}')
try { Import-Module '$script:Psd1' -Force 3>`$null; 'IMPORTED' } catch { 'REFUSED: ' + `$_.Exception.Message }
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'REFUSED: Package integrity \[PackageFileHash\]: PackageIntegrity.psd1 is not the file the signed manifest lists'
        $run.Text | Should -Not -Match 'IMPORTED'
    }

    It 'does not lower a verification made as a distribution: later checks, a module imported again and a library that is gone leave the package a distribution' {
        Add-EngineFilePlaceholder -Package $script:Package
        $engine = Join-Path $script:Package 'engine'
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
`$module = Get-Module ExchangeLogReport
& `$module { param(`$r) Assert-ExlPackageIntegrity -Root `$r -Distribution } '$script:Package'
& `$module { param(`$r) Assert-ExlPackageIntegrity -Root `$r } '$script:Package'
'STATE=' + (& `$module { param(`$r) Get-ExlEngineSourceState -Root `$r } '$script:Package')
Remove-Item -LiteralPath '$engine' -Recurse -Force
Import-Module '$script:Psd1' -Force 3>`$null
`$module = Get-Module ExchangeLogReport
'STATE2=' + (& `$module { param(`$r) Get-ExlEngineSourceState -Root `$r } '$script:Package')
try { & `$module { param(`$r) Initialize-ExlEngine -Root `$r } '$script:Package'; 'INITIALIZED' } catch { 'REFUSED: ' + `$_.Exception.Message }
'COMPILED=' + [bool]('ExchangeLogReport.Store' -as [type])
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'STATE=Required'
        $run.Text | Should -Match 'STATE2=Required'
        $run.Text | Should -Match 'REFUSED: Package integrity \[EngineLibraryMissing\]'
        $run.Text | Should -Not -Match 'INITIALIZED'
        $run.Text | Should -Match 'COMPILED=False'
    }
}

Describe 'A file changed after the check and before its use is refused' {
    AfterEach { Restore-Package }

    It 'refuses <Name>, changed right after the verifier accepted the tree' -ForEach @(
        @{ Name = 'an engine source'; File = 'src\Engine.Text.cs' }
        @{ Name = 'a SQLite library'; File = 'lib\sqlite\Microsoft.Data.Sqlite.dll' }
        @{ Name = 'a template of the portal'; File = 'templates\Report.template.js' }
    ) {
        $target = Join-Path $script:Package $File
        $run = Start-Portal "[IO.File]::AppendAllBytes('$target', [byte[]]@(13, 10, 35, 32))"
        $run.Ready | Should -BeFalse
        $run.Text | Should -Not -Match 'Portal running'
        $run.Text | Should -Not -Match 'EXIT=0'
        $leaf = [regex]::Escape((Split-Path $File -Leaf))
        $run.Text | Should -Match "Package integrity(?: \[\w+\])?: \S*$leaf is not the file the signed manifest lists"
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1
    }

    It 'writes the report from the verified templates, and writes no page when a template changed after the start, before the report is built' {
        $clean = Start-Report
        $clean.Pages | Should -Be 1 -Because $clean.Text
        $target = Join-Path $script:Package 'templates\Report.template.js'
        $tampered = Start-Report "[IO.File]::AppendAllBytes('$target', [byte[]]@(13, 10, 47, 47))"
        $tampered.Pages | Should -Be 0
        $tampered.Text | Should -Not -Match 'EXIT=0|EXIT=2'
        $tampered.Text | Should -Match 'Package integrity: templates\\Report\.template\.js is not the file the signed manifest lists; the report is not written\.'
        $tampered.Checks['PackageIntegrity.psd1'] | Should -Be 1
    }

    It 'cannot change an engine source or a SQLite library while it is hashed and compiled or loaded' {
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
& (Get-Module ExchangeLogReport) {
    param(`$Root)
    `$sources = Lock-ExlEngineSources -Root `$Root -Filters 'Engine.Text.cs'
    `$libraries = Lock-ExlPackageFiles -Root `$Root -Relative 'lib\sqlite\Microsoft.Data.Sqlite.dll'
    try {
        foreach (`$file in (Join-Path `$Root 'src\Engine.Text.cs'), (Join-Path `$Root 'lib\sqlite\Microsoft.Data.Sqlite.dll')) {
            try { [IO.File]::AppendAllBytes(`$file, [byte[]]@(32)); 'CHANGED ' + `$file } catch [IO.IOException] { 'LOCKED ' + [IO.Path]::GetFileName(`$file) }
            try { [IO.File]::Delete(`$file); 'DELETED ' + `$file } catch [IO.IOException] { 'KEPT ' + [IO.Path]::GetFileName(`$file) } catch [UnauthorizedAccessException] { 'KEPT ' + [IO.Path]::GetFileName(`$file) }
        }
    }
    finally { Unlock-ExlEngineSources `$sources; foreach (`$s in `$libraries) { `$s.Dispose() } }
} '$script:Package'
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'LOCKED Engine\.Text\.cs'
        $run.Text | Should -Match 'LOCKED Microsoft\.Data\.Sqlite\.dll'
        $run.Text | Should -Match 'KEPT Engine\.Text\.cs'
        $run.Text | Should -Match 'KEPT Microsoft\.Data\.Sqlite\.dll'
        $run.Text | Should -Not -Match 'CHANGED|DELETED'
    }
}

Describe 'The verified files are held from before the check until the process ends' {
    BeforeAll {
        $script:Held = 'Invoke-ExchangeLogReport.ps1', 'Database-Storage.ps1', 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src\Test-PackageIntegrity.ps1', 'src\Get-ExlExchangeSettings.ps1',
            'Start-Setup.ps1', 'src\Setup.Config.ps1', 'src\Setup.Model.ps1', 'src\Setup.Gui.ps1', 'PackageIntegrity.psd1'
        $script:Swap = Join-Path $script:Work 'swap-hook.ps1'
        $script:SwapLog = Join-Path $script:Work 'swap.log'
        # What a writer of the package does at the instant after the verifier accepted the tree: for each held file a write, an overwrite, a replacement, a deletion and a
        # rename, and the rename of the folders above them; two of the writes from another process. Every attempt is recorded as "<what>|<outcome>|<Windows error>".
        [IO.File]::WriteAllText($script:Swap, @'
param([string]$Package, [string]$Log, [string[]]$Names)
function Test-Swap([string]$What, [scriptblock]$Action) {
    try { & $Action; [IO.File]::AppendAllText($Log, "$What|SUCCEEDED|0`n") }
    catch { $cause = $_.Exception; while ($cause.InnerException) { $cause = $cause.InnerException }; [IO.File]::AppendAllText($Log, "$What|FAILED|$($cause.HResult -band 0xFFFF)`n") }
}
$other = Join-Path (Split-Path $Package -Parent) 'replacement.bin'
foreach ($name in $Names) {
    $path = Join-Path $Package $name
    Test-Swap "append $name" { [IO.File]::AppendAllBytes($path, [byte[]]@(32)) }
    Test-Swap "overwrite $name" { [IO.File]::WriteAllBytes($path, [byte[]]@(32)) }
    Test-Swap "replace $name" { [IO.File]::WriteAllBytes($other, [byte[]]@(33)); [IO.File]::Replace($other, $path, $path + '.backup') }
    Test-Swap "delete $name" { [IO.File]::Delete($path) }
    Test-Swap "rename $name" { [IO.File]::Move($path, $path + '.moved') }
}
Test-Swap 'rename the folder src' { [IO.Directory]::Move((Join-Path $Package 'src'), (Join-Path $Package 'src.moved')) }
Test-Swap 'rename the package folder' { [IO.Directory]::Move($Package, $Package + '.moved') }
Test-Swap 'rename the folder above the package' { [IO.Directory]::Move((Split-Path $Package -Parent), (Split-Path $Package -Parent) + '.moved') }
foreach ($name in 'src\Test-PackageIntegrity.ps1', 'ExchangeLogReport.psm1') {
    $path = Join-Path $Package $name
    $outcome = & (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile -NonInteractive -Command "try { [IO.File]::AppendAllBytes('$path', [byte[]]@(32)); 'SUCCEEDED|0' } catch { `$c = `$_.Exception; while (`$c.InnerException) { `$c = `$c.InnerException }; 'FAILED|' + (`$c.HResult -band 0xFFFF) }"
    [IO.File]::AppendAllText($Log, "another process appends $name|$outcome`n")
}
'@)
        function Get-Swap { @(if (Test-Path -LiteralPath $script:SwapLog) { [IO.File]::ReadAllLines($script:SwapLog) | ForEach-Object { $f = $_.Split('|'); [pscustomobject]@{ What = $f[0]; Outcome = $f[1]; Error = [int]$f[2] } } }) }
        function Get-SwapHook([string]$Package = $script:Package) { "& '$script:Swap' -Package '$Package' -Log '$script:SwapLog' -Names " + (($script:Held | ForEach-Object { "'$_'" }) -join ',') }
        function Get-PackageState([string]$Package = $script:Package) { ($script:Held | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $Package $_) -Algorithm SHA256).Hash }) -join ' ' }
        $script:Expected = $script:Held.Count * 5 + 3 + 2
    }
    BeforeEach { Remove-Item -LiteralPath $script:SwapLog -ErrorAction SilentlyContinue }
    AfterEach { Restore-Package; Remove-Item -LiteralPath (Join-Path $script:Work 'replacement.bin') -ErrorAction SilentlyContinue }

    It 'refuses every swap of a verified file and of its folders right after the verifier accepted the tree, and the Portal start of the entry script runs on the verified bytes' {
        $before = Get-PackageState
        $run = Start-Portal (Get-SwapHook)
        $run.Text | Should -Match 'EXIT=0'
        $run.Text | Should -Match 'Portal stopped: idle for'
        $swaps = @(Get-Swap)
        $swaps.Count | Should -Be $script:Expected
        @($swaps | Where-Object Outcome -ne 'FAILED') | Should -BeNullOrEmpty
        @($swaps | Where-Object { $_.What -match '^(append|overwrite|delete|rename) (?!the )' -and $_.Error -ne 32 }) | Should -BeNullOrEmpty -Because 'a file that is held answers with a sharing violation'
        @($swaps | Where-Object { $_.What -match 'folder' -and $_.Error -notin 5, 32 }) | Should -BeNullOrEmpty
        @($swaps | Where-Object { $_.What -match '^another process' -and $_.Error -ne 32 }) | Should -BeNullOrEmpty
        Get-PackageState | Should -Be $before
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1
        # The process is gone: the files can be written again and the folders renamed.
        foreach ($name in $script:Held) { [IO.File]::AppendAllBytes((Join-Path $script:Package $name), [byte[]]@(32)) }
        Restore-Package
        [IO.Directory]::Move($script:Package, $script:Package + '.moved')
        [IO.Directory]::Move($script:Package + '.moved', $script:Package)
        Get-PackageState | Should -Be $before
    }

    It 'keeps them held after the entry script returned, for the life of the process, and holds nothing in a tree without a manifest' {
        $probe = { param($File) "try { [IO.File]::AppendAllBytes('$File', [byte[]]@(32)); 'WRITABLE' } catch { 'HELD' }" }
        $run = Invoke-Child ("& '$script:Entry' -Mode Portal -DatabasePath '$script:Database' -NoBrowser -Port 0 -IdleMinutes 0.05 -DevelopmentMode; 'EXIT=' + `$LASTEXITCODE; " + (& $probe (Join-Path $script:Package 'ExchangeLogReport.psm1')))
        $run.Text | Should -Match 'EXIT=0'
        $run.Text | Should -Match '(?m)^HELD\s*$'
        $tree = Join-Path $script:Work 'tree'
        Remove-Item -LiteralPath $tree -Recurse -Force -ErrorAction SilentlyContinue
        Copy-Item -LiteralPath $script:Package -Destination $tree -Recurse
        Remove-Item -LiteralPath (Join-Path $tree 'PackageIntegrity.psd1')
        try {
            $plain = Invoke-Child ("& '$(Join-Path $tree 'Invoke-ExchangeLogReport.ps1')' -Mode Portal -DatabasePath '$script:Database' -NoBrowser -Port 0 -IdleMinutes 0.05 -DevelopmentMode 3>`$null; 'EXIT=' + `$LASTEXITCODE; " + (& $probe (Join-Path $tree 'ExchangeLogReport.psm1')) + "; 'TABLE=' + (`$null -ne [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.HeldFiles'))")
            $plain.Text | Should -Match 'EXIT=0'
            $plain.Text | Should -Match '(?m)^WRITABLE\s*$'
            $plain.Text | Should -Match 'TABLE=False'
        }
        finally { Remove-Item -LiteralPath $tree -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'holds them when the module is imported without the entry script, before it judges the verifier, and again for a second import' {
        $probe = "try { [IO.File]::AppendAllBytes('$(Join-Path $script:Package 'src\Test-PackageIntegrity.ps1')', [byte[]]@(32)); 'WRITABLE' } catch { 'HELD' }"
        $run = Invoke-Child ("Import-Module '$script:Psd1' -Force 3>`$null; $probe; Import-Module '$script:Psd1' -Force 3>`$null; $probe; 'COUNT=' + [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.HeldFiles').Count") (Get-SwapHook)
        @(Get-Swap | Where-Object Outcome -ne 'FAILED') | Should -BeNullOrEmpty
        @(Get-Swap).Count | Should -Be $script:Expected
        @([regex]::Matches($run.Text, '(?m)^HELD\s*$')).Count | Should -Be 2
        $run.Text | Should -Match "COUNT=$($script:Held.Count)\b"
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1
    }

    It 'holds them in the storage tool, and the tool runs on the verified bytes' {
        $before = Get-PackageState
        $run = Invoke-Child ("& '$(Join-Path $script:Package 'Database-Storage.ps1')' --storage-audit --database '$script:Database' -DevelopmentMode; 'EXIT=' + `$LASTEXITCODE") (Get-SwapHook)
        @(Get-Swap).Count | Should -Be $script:Expected
        @(Get-Swap | Where-Object Outcome -ne 'FAILED') | Should -BeNullOrEmpty
        $run.Text | Should -Not -Match 'Package integrity'
        Get-PackageState | Should -Be $before
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 1
    }

    It 'holds them in the setup console, which reads the configuration it then replaces from a file that is not held' {
        $before = Get-PackageState
        $run = Invoke-Child ("& '$(Join-Path $script:Package 'Start-Setup.ps1')' -Check -DevelopmentMode 3>`$null; 'EXIT=' + `$LASTEXITCODE") (Get-SwapHook)
        @(Get-Swap).Count | Should -Be $script:Expected
        @(Get-Swap | Where-Object Outcome -ne 'FAILED') | Should -BeNullOrEmpty
        $run.Text | Should -Not -Match 'did not start'
        Get-PackageState | Should -Be $before
        $script:Held | Should -Not -Contain 'config\ExchangeLogReport.config.psd1'
        $config = Join-Path $script:Package 'config\ExchangeLogReport.config.psd1'
        $replacement = $config + '.new'
        [IO.File]::WriteAllBytes($replacement, [IO.File]::ReadAllBytes($config))
        try {
            $run = Invoke-Child ("& '$(Join-Path $script:Package 'Start-Setup.ps1')' -Check -DevelopmentMode 3>`$null; [IO.File]::Replace('$replacement', '$config', '$config.bak'); 'REPLACED'")
            $run.Text | Should -Match 'REPLACED'
        }
        finally { Remove-Item -LiteralPath $replacement, "$config.bak" -ErrorAction SilentlyContinue }
    }

    It 'refuses a start whose file another process holds so that it cannot be shared, after the bounded retries, with an identifier and the Windows error, before any check' {
        $target = Join-Path $script:Package 'src\Get-ExlExchangeSettings.ps1'
        $lock = [IO.File]::Open($target, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try { $run = Start-Portal }
        finally { $lock.Dispose() }
        $run.Text | Should -Match 'Package integrity \[PackageFileLocked\]: src\\Get-ExlExchangeSettings\.ps1 cannot be held open for reading \(Windows error 32\)'
        $run.Text | Should -Not -Match 'EXIT=0'
        $run.Ready | Should -BeFalse
        $run.Checks.Count | Should -Be 0 -Because 'no signature was judged and the verifier did not run'
    }

    It 'refuses a start whose signed file is not there, with an identifier, and checks nothing' {
        Remove-Item -LiteralPath (Join-Path $script:Package 'src\Setup.Gui.ps1')
        $run = Start-Portal
        $run.Text | Should -Match 'Package integrity \[PackageFileMissing\]: src\\Setup\.Gui\.ps1 is not there \(Windows error 2\)'
        $run.Text | Should -Not -Match 'EXIT=0'
        $run.Checks.Count | Should -Be 0
    }

    It 'refuses a start whose verifier is behind a junction, by checking the final path of the open handle' {
        $real = Join-Path $script:Work 'realsrc'
        $folder = Join-Path $script:Package 'src'
        Move-Item -LiteralPath $folder -Destination $real
        [void](New-Item -ItemType Junction -Path $folder -Target $real)
        try { $run = Start-Portal }
        finally { [IO.Directory]::Delete($folder); Move-Item -LiteralPath $real -Destination $folder }
        $run.Text | Should -Match 'Package integrity \[PackageFileRedirected\]: src\\Test-PackageIntegrity\.ps1 resolves to another path'
        $run.Text | Should -Not -Match 'EXIT=0'
        $run.Checks.Count | Should -Be 0
    }

    It 'disposes every handle already opened when a later file is missing, leaving nothing held in the process' {
        $missing = Join-Path $script:Package 'src\Setup.Gui.ps1'
        $first = Join-Path $script:Package 'Invoke-ExchangeLogReport.ps1'
        Remove-Item -LiteralPath $missing
        $code = @"
try { Import-Module '$script:Psd1' -Force -ErrorAction Stop 3>`$null; 'IMPORTED' } catch { 'REFUSED: ' + `$_.Exception.Message }
`$held = [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.HeldFiles')
'COUNT=' + (`$(if (`$null -eq `$held) { 0 } else { `$held.Count }))
try { `$s = [IO.File]::Open('$first', [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None); `$s.Dispose(); 'UNLOCKED' } catch { 'LOCKED' }
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'REFUSED: Package integrity \[PackageFileMissing\]: src\\Setup\.Gui\.ps1'
        $run.Text | Should -Not -Match 'IMPORTED'
        $run.Text | Should -Match 'COUNT=0'
        $run.Text | Should -Match '(?m)^UNLOCKED\s*$'
        $run.Checks.Count | Should -Be 0
    }
}
