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
    $script:Changed = 'ExchangeLogReport.psm1', 'ExchangeLogReport.psd1', 'src\Get-ExlExchangeSettings.ps1', 'Invoke-ExchangeLogReport.ps1', 'PackageIntegrity.psd1', 'src\Engine.Text.cs', 'lib\sqlite\Microsoft.Data.Sqlite.dll', 'templates\Report.template.js'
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

    It 'verifies again for a module that is imported again, with no result of the entry script to take' {
        $run = Invoke-Child ("Import-Module '$script:Psd1' -Force 3>`$null; Import-Module '$script:Psd1' -Force 3>`$null; 'DONE'")
        $run.Text | Should -Match 'DONE'
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 2
    }

    It 'takes the result of the entry script once, and only for its own package' {
        $code = @"
Import-Module '$script:Psd1' -Force 3>`$null
`$domain = [AppDomain]::CurrentDomain
`$domain.SetData('ExchangeLogReport.VerifiedStart', [pscustomobject]@{ Root = 'C:\Elsewhere'; Signer = '0F28E442889F17B5F4D251E8F96E7CC6E2C9C6D6'; ManifestSha256 = ('0' * 64); Files = @([pscustomobject]@{ Path = 'x'; Sha256 = ('0' * 64) }); Distribution = `$false })
Import-Module '$script:Psd1' -Force 3>`$null
'TAKEN=' + (`$null -eq `$domain.GetData('ExchangeLogReport.VerifiedStart'))
"@
        $run = Invoke-Child $code
        $run.Text | Should -Match 'TAKEN=True'
        $run.Checks['PackageIntegrity.psd1'] | Should -Be 2 -Because 'a result that names another package is not used: the module verifies for itself'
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

Describe 'A file changed after the check and before its use is refused' {
    AfterEach { Restore-Package }

    It 'refuses <Name>, changed right after the verifier accepted the tree' -ForEach @(
        @{ Name = 'the module'; File = 'ExchangeLogReport.psm1' }
        @{ Name = 'the manifest of the module'; File = 'ExchangeLogReport.psd1' }
        @{ Name = 'the discovery helper'; File = 'src\Get-ExlExchangeSettings.ps1' }
        @{ Name = 'the entry script'; File = 'Invoke-ExchangeLogReport.ps1' }
        @{ Name = 'the signed manifest'; File = 'PackageIntegrity.psd1' }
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
        $run.Text | Should -Match "Package integrity: \S*$leaf is not the file the signed manifest lists"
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
