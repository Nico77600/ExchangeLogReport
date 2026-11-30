#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    Compilation of the engine: the sources that are hashed are the sources that are compiled.
    Initialize-ExlEngine opens every engine source once, with writers and renames excluded, hashes the bytes it reads through that handle, compares each
    hash with the one the signed manifest lists (when the package has one), and keeps the handles until the compiler is done. A source that differs from
    the manifest, or that cannot be locked, stops the engine from being compiled. The compile itself (Add-Type with the same references and options)
    is unchanged.

    Nothing here compiles the engine in this process: a process holds one compiled engine. The one test that compiles runs in a child process.
    The manifest of a package is simulated: the module judges a package from the copy of the signed manifest that the verifier accepted, and
    these tests give it one, since the verifier itself is covered by PackageIntegrity.Tests.ps1.
#>

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force 3>$null
    $script:Module = Get-Module ExchangeLogReport
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Saved = & $script:Module { [pscustomobject]@{ Verified = $script:PackageVerified; Manifest = $script:VerifiedManifest } }

    # A copy of the engine sources (and the storage sources) that each test may change, lock or tamper with; the manifest file only has to exist.
    function New-Package([string]$Name) {
        $root = Join-Path $TestDrive $Name
        $src = Join-Path $root 'src'
        [void][IO.Directory]::CreateDirectory($src)
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' }) {
            Copy-Item -LiteralPath $f.FullName -Destination $src
        }
        [IO.File]::WriteAllText((Join-Path $root 'PackageIntegrity.psd1'), '@{}')
        return $root
    }
    function Get-Listed([string]$Root, [string[]]$Patterns = @('Engine.*.cs')) {
        $files = foreach ($p in $Patterns) { Get-ChildItem -LiteralPath (Join-Path $Root 'src') -Filter $p -File }
        @($files | Sort-Object Name | ForEach-Object { @{ Path = "src\$($_.Name)"; Sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } })
    }
    # The SQLite libraries a compile loads, as the signed manifest lists them: the loader compares them with it too.
    function Get-ListedLibraries([string]$Root) {
        @(Get-ChildItem -LiteralPath (Join-Path $Root 'lib\sqlite') -Recurse -File | ForEach-Object { @{ Path = [IO.Path]::GetRelativePath($Root, $_.FullName); Sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } })
    }
    function Set-Verified([string]$Root, $Files) {
        & $script:Module { param($r, $f) $script:PackageVerified = $true; $script:VerifiedManifest = [pscustomobject]@{ Root = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($r)); Files = @($f) } } $Root $Files
    }
    function Lock-Sources([string]$Root, [string[]]$Filters = @('Engine.*.cs')) {
        & $script:Module { param($r, $f) Lock-ExlEngineSources -Root $r -Filters $f } $Root $Filters
    }
    function Unlock-Sources($Locked) { & $script:Module { param($l) Unlock-ExlEngineSources $l } $Locked }
    function Test-CanWrite([string]$Path) {
        try { $s = [IO.File]::Open($Path, 'Open', 'Write', 'ReadWrite'); $s.Dispose(); return $true } catch { return $false }
    }
}

Describe 'Engine sources, hashed once and locked' {
    It 'hashes the set the way the engine identified its sources before: file name and SHA256 of each file in name order' {
        $locked = Lock-Sources $script:Root
        try {
            $text = [Text.StringBuilder]::new()
            foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter 'Engine.*.cs' -File | Sort-Object Name) {
                [void]$text.Append($f.Name).Append((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash)
            }
            $expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text.ToString())))
            $locked.Hash | Should -BeExactly $expected
            $locked.Files.Count | Should -Be @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter 'Engine.*.cs' -File).Count
            $locked.Files | Should -Be @($locked.Files | Sort-Object { [IO.Path]::GetFileName($_) })
        } finally { Unlock-Sources $locked }
    }

    It 'adds the storage sources only when they are asked for' {
        $without = Lock-Sources $script:Root @('Engine.*.cs')
        $with = Lock-Sources $script:Root @('Engine.*.cs', 'Storage.*.cs')
        try {
            @($without.Files | Where-Object { [IO.Path]::GetFileName($_) -like 'Storage.*' }).Count | Should -Be 0
            @($with.Files | Where-Object { [IO.Path]::GetFileName($_) -like 'Storage.*' }).Count | Should -BeGreaterThan 0
            $with.Hash | Should -Not -Be $without.Hash
        } finally { Unlock-Sources $without; Unlock-Sources $with }
    }

    It 'keeps every source closed to writers, renames and deletion until it is released, and open to readers' {
        $pkg = New-Package 'lock'
        Set-Verified $pkg (Get-Listed $pkg)
        $file = Join-Path $pkg 'src\Engine.Text.cs'
        $locked = Lock-Sources $pkg
        try {
            Test-CanWrite $file | Should -BeFalse
            { [IO.File]::WriteAllText($file, 'x') } | Should -Throw
            { Move-Item -LiteralPath $file -Destination (Join-Path $pkg 'src\moved.cs') -ErrorAction Stop } | Should -Throw
            { Remove-Item -LiteralPath $file -ErrorAction Stop } | Should -Throw
            { Rename-Item -LiteralPath (Join-Path $pkg 'src') -NewName 'src2' -ErrorAction Stop } | Should -Throw
            [IO.File]::ReadAllBytes($file).Length | Should -BeGreaterThan 0
            $reader = [IO.File]::Open($file, 'Open', 'Read', 'Read'); $reader.Dispose()
        } finally { Unlock-Sources $locked }
        foreach ($f in $locked.Files) { Test-CanWrite $f | Should -BeTrue }
    }

    It 'refuses a source that is open for writing elsewhere, and releases the others' {
        $pkg = New-Package 'open'
        Set-Verified $pkg (Get-Listed $pkg)
        $writer = [IO.File]::Open((Join-Path $pkg 'src\Engine.Text.cs'), 'Open', 'ReadWrite', 'ReadWrite')
        try {
            { Lock-Sources $pkg } | Should -Throw '*Engine.Text.cs cannot be locked for reading*'
        } finally { $writer.Dispose() }
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -File) { Test-CanWrite $f.FullName | Should -BeTrue }
    }

    It 'refuses a folder without sources' {
        $pkg = Join-Path $TestDrive 'empty'
        [void][IO.Directory]::CreateDirectory((Join-Path $pkg 'src'))
        { Lock-Sources $pkg } | Should -Throw '*Engine source files not found*'
    }

    It 'locks and hashes a source that Windows compressed with WOF (CompactOS), an accepted reparse tag where Windows shows it, and compares it with the manifest' {
        $pkg = New-Package 'wof'
        $file = Join-Path $pkg 'src\Engine.Text.cs'
        $listed = Get-Listed $pkg
        $null = & compact.exe /C /EXE:XPRESS4K /F $file
        if ($LASTEXITCODE -ne 0) { Set-ItResult -Skipped -Because 'this volume cannot compress a file with WOF'; return }
        Set-Verified $pkg $listed
        $locked = Lock-Sources $pkg
        try { $locked.Files.Count | Should -Be $listed.Count } finally { Unlock-Sources $locked }
    }

    It 'asks the rule of the reparse tag about every source before it opens it, refuses one whose tag is not accepted, and releases the others' {
        $pkg = New-Package 'tag'
        Set-Verified $pkg (Get-Listed $pkg)
        $original =& $script:Module { ${function:Get-RefusedReparseTag} }
        try {
            & $script:Module { function script:Get-RefusedReparseTag { param($Item) if ($Item.Name -ceq 'Engine.Text.cs') { 'A000000C' } } }
            { Lock-Sources $pkg } | Should -Throw '*src\Engine.Text.cs is a reparse point that is not accepted (tag 0xA000000C)*'
            foreach ($f in Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -File) { Test-CanWrite $f.FullName | Should -BeTrue }
            & $script:Module { function script:Get-RefusedReparseTag { param($Item) $null } }
            $locked = Lock-Sources $pkg
            try { $locked.Files.Count | Should -BeGreaterThan 1 } finally { Unlock-Sources $locked }
        }
        finally { & $script:Module { param($f) Set-Item -Path Function:\Get-RefusedReparseTag -Value $f } $original }
    }

    It 'refuses a source that is a symbolic link, whatever its content, and releases the others' {
        $pkg = New-Package 'link'
        Set-Verified $pkg (Get-Listed $pkg)
        $file = Join-Path $pkg 'src\Engine.Text.cs'
        $copy = Join-Path $TestDrive 'link-target.cs'
        Move-Item -LiteralPath $file -Destination $copy
        try { [void](New-Item -ItemType SymbolicLink -Path $file -Target $copy -ErrorAction Stop) }
        catch { Set-ItResult -Skipped -Because 'this account cannot create a symbolic link'; return }
        try { { Lock-Sources $pkg } | Should -Throw '*Engine.Text.cs is a reparse point that is not accepted (tag 0xA000000C)*' }
        finally { (Get-Item -LiteralPath $file -Force).Delete() }
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -File) { Test-CanWrite $f.FullName | Should -BeTrue }
    }

    It 'compares nothing in a source tree that has no manifest, and still hashes what it opens' {
        $pkg = New-Package 'tree'
        Remove-Item -LiteralPath (Join-Path $pkg 'PackageIntegrity.psd1')
        [IO.File]::AppendAllText((Join-Path $pkg 'src\Engine.Text.cs'), "`r`n// edited`r`n")
        $locked = Lock-Sources $pkg
        try { $locked.Hash | Should -Match '^[0-9A-F]{64}$' } finally { Unlock-Sources $locked }
    }
}

Describe 'Engine sources against the signed manifest' {
    It 'has no listed hashes without a manifest, and refuses a manifest whose verified copy it does not have' {
        $pkg = New-Package 'listed'
        Remove-Item -LiteralPath (Join-Path $pkg 'PackageIntegrity.psd1')
        & $script:Module { param($r) Get-ExlVerifiedSourceHashes -Root $r } $pkg | Should -BeNullOrEmpty
        [IO.File]::WriteAllText((Join-Path $pkg 'PackageIntegrity.psd1'), '@{}')
        & $script:Module { $script:PackageVerified = $true; $script:VerifiedManifest = $null }
        { & $script:Module { param($r) Get-ExlVerifiedSourceHashes -Root $r } $pkg } | Should -Throw '*manifest that was verified*not available*'
        & $script:Module { $script:PackageVerified = $true; $script:VerifiedManifest = [pscustomobject]@{ Root = 'C:\somewhere\else'; Files = @() } }
        { & $script:Module { param($r) Get-ExlVerifiedSourceHashes -Root $r } $pkg } | Should -Throw '*manifest that was verified*not available*'
        & $script:Module { $script:PackageVerified = $false }
        & $script:Module { param($r) Get-ExlVerifiedSourceHashes -Root $r } $pkg | Should -BeNullOrEmpty
    }

    It 'accepts the sources that the manifest lists, whatever the case of the paths in it' {
        $pkg = New-Package 'accept'
        $listed = Get-Listed $pkg
        Set-Verified $pkg @($listed | ForEach-Object { @{ Path = $_.Path.ToUpperInvariant(); Sha256 = $_.Sha256 } })
        $locked = Lock-Sources $pkg
        try { $locked.Files.Count | Should -Be $listed.Count } finally { Unlock-Sources $locked }
    }

    It 'refuses a source that was changed after the manifest was verified, names it, and releases every file' {
        $pkg = New-Package 'changed'
        $listed = Get-Listed $pkg
        Set-Verified $pkg $listed
        $target = Join-Path $pkg 'src\Engine.Text.cs'
        $bytes = [IO.File]::ReadAllBytes($target)
        $bytes[$bytes.Length - 1] = [byte]($bytes[$bytes.Length - 1] -bxor 1)
        [IO.File]::WriteAllBytes($target, $bytes)
        { Lock-Sources $pkg } | Should -Throw '*src\Engine.Text.cs is not the file the signed manifest lists*'
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -File) { Test-CanWrite $f.FullName | Should -BeTrue }
    }

    It 'refuses a source that the manifest does not list' {
        $pkg = New-Package 'extra'
        Set-Verified $pkg (Get-Listed $pkg)
        [IO.File]::WriteAllText((Join-Path $pkg 'src\Engine.Added.cs'), 'namespace ExchangeLogReport { }')
        { Lock-Sources $pkg } | Should -Throw '*src\Engine.Added.cs is not the file the signed manifest lists*'
    }

    It 'refuses a source whose listed hash is not the exact text of the manifest (case of the digits)' {
        $pkg = New-Package 'digits'
        $listed = Get-Listed $pkg
        $listed[0] = @{ Path = $listed[0].Path; Sha256 = $listed[0].Sha256.ToLowerInvariant() }
        Set-Verified $pkg $listed
        { Lock-Sources $pkg } | Should -Throw '*is not the file the signed manifest lists*'
    }

    It 'stops Initialize-ExlEngine before any engine code is compiled when a source differs from the manifest' {
        $pkg = New-Package 'init'
        $listed = Get-Listed $pkg
        Set-Verified $pkg $listed
        [IO.File]::AppendAllText((Join-Path $pkg 'src\Engine.Store.cs'), "`r`nclass Injected { }`r`n")
        Mock -ModuleName ExchangeLogReport Assert-ExlPackageIntegrity { }
        Mock -ModuleName ExchangeLogReport Import-ExlEngineAssembly { throw 'compiled' }
        { Initialize-ExlEngine -Root $pkg } | Should -Throw '*Engine.Store.cs is not the file the signed manifest lists*'
        Should -Invoke Import-ExlEngineAssembly -ModuleName ExchangeLogReport -Times 0 -Exactly
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -File) { Test-CanWrite $f.FullName | Should -BeTrue }
    }

    It 'keeps the sources locked while the compiler runs, and releases them when it is done or fails' {
        $pkg = New-Package 'during'
        Set-Verified $pkg (Get-Listed $pkg)
        [Environment]::SetEnvironmentVariable('ELR_COMPILE_PROBE', $null)
        Mock -ModuleName ExchangeLogReport Assert-ExlPackageIntegrity { }
        Mock -ModuleName ExchangeLogReport Import-ExlEngineAssembly {
            $state = @($Locked.Files | ForEach-Object { try { [IO.File]::Open($_, 'Open', 'Write', 'ReadWrite').Dispose(); 'writable' } catch { 'locked' } })
            [Environment]::SetEnvironmentVariable('ELR_COMPILE_PROBE', ($state -join ','))
            throw 'compile failed'
        }
        { Initialize-ExlEngine -Root $pkg } | Should -Throw 'compile failed'
        $probe = @([Environment]::GetEnvironmentVariable('ELR_COMPILE_PROBE') -split ',')
        [Environment]::SetEnvironmentVariable('ELR_COMPILE_PROBE', $null)
        @($probe | Select-Object -Unique) | Should -Be @('locked')
        $probe.Count | Should -BeGreaterThan 20
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -File) { Test-CanWrite $f.FullName | Should -BeTrue }
    }
}

Describe 'Compiler reads the bytes that were hashed' {
    It 'compiles the verified sources while another thread tries to change them, and the engine is the one that was hashed' {
        $pkg = New-Package 'attack'
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib') -Destination $pkg -Recurse
        $listed = @(Get-Listed $pkg) + @(Get-ListedLibraries $pkg)
        $listedFile = Join-Path $pkg 'listed.json'
        [IO.File]::WriteAllText($listedFile, ($listed | ConvertTo-Json -Depth 3))
        $before = (Get-FileHash -LiteralPath (Join-Path $pkg 'src\Engine.Store.cs') -Algorithm SHA256).Hash
        $child = Join-Path $pkg 'child.ps1'
        [IO.File]::WriteAllText($child, @'
param([string]$ModulePath, [string]$Package, [string]$ListedFile)
Import-Module $ModulePath -Force 3>$null
$module = Get-Module ExchangeLogReport
& $module {
    param($package, $listedFile)
    $files = @(Get-Content -LiteralPath $listedFile -Raw | ConvertFrom-Json | ForEach-Object { @{ Path = $_.Path; Sha256 = $_.Sha256 } })
    $script:PackageVerified = $true
    $script:VerifiedManifest = [pscustomobject]@{ Root = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($package)); Files = $files }
    function script:Assert-ExlPackageIntegrity { }
} $Package $ListedFile
$locked = & $module { param($p) Lock-ExlEngineSources -Root $p -Filters 'Engine.*.cs' } $Package
$state = [hashtable]::Synchronized(@{ Stop = $false; Refused = 0; Written = 0 })
$targets = @('Engine.Store.cs', 'Engine.Report.cs', 'Engine.Serve.cs') | ForEach-Object { Join-Path $Package "src\$_" }
$attacker = Start-ThreadJob -ArgumentList $state, $targets -ScriptBlock {
    param($state, $targets)
    while (-not $state.Stop) {
        foreach ($t in $targets) {
            try { [IO.File]::AppendAllText($t, ' '); $state.Written++ } catch { $state.Refused++ }
            try { [IO.File]::Move($t, "$t.moved"); $state.Written++ } catch { $state.Refused++ }
        }
        Start-Sleep -Milliseconds 2
    }
}
& $module { param($p) Initialize-ExlEngine -Root $p } $Package
$state.Stop = $true
$attacker | Wait-Job | Out-Null
$type = 'ExchangeLogReport.Store' -as [type]
[pscustomobject]@{
    Compiled = [bool]$type; InMemory = [bool]$type -and -not $type.Assembly.Location
    EngineHash = [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.EngineSourceHash'); Hashed = $locked.Hash
    Refused = $state.Refused; Written = $state.Written
} | ConvertTo-Json -Compress
& $module { param($l) Unlock-ExlEngineSources $l } $locked
'@)
        $out = & $script:Pwsh -NoLogo -NoProfile -File $child -ModulePath (Join-Path $script:Root 'ExchangeLogReport.psd1') -Package $pkg -ListedFile $listedFile 2>&1 | Where-Object { $_ -is [string] -and $_ -like '{*' }
        $result = $out | Select-Object -Last 1 | ConvertFrom-Json
        $result.Compiled | Should -BeTrue
        $result.InMemory | Should -BeTrue
        $result.EngineHash | Should -BeExactly $result.Hashed
        $result.Written | Should -Be 0
        $result.Refused | Should -BeGreaterThan 0
        (Get-FileHash -LiteralPath (Join-Path $pkg 'src\Engine.Store.cs') -Algorithm SHA256).Hash | Should -Be $before
        @(Get-ChildItem -LiteralPath (Join-Path $pkg 'src') -Filter '*.moved').Count | Should -Be 0
    }
}

Describe 'Compile path of the module' {
    BeforeAll {
        $tokens = $null; $errors = $null
        $script:Ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'ExchangeLogReport.psm1'), [ref]$tokens, [ref]$errors)
        function Get-Function([string]$Name) { $script:Ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true) }
    }

    It 'compiles the files that were locked and no others: no path of its own, no second read' {
        $import = Get-Function 'Import-ExlEngineAssembly'
        $import | Should -Not -BeNullOrEmpty
        $commands = @($import.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))
        $names = @($commands | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        $names | Should -Not -Contain 'Get-FileHash'
        $names | Should -Not -Contain 'Get-ChildItem'
        $names | Should -Not -Contain 'Get-Content'
        $compile = @($commands | Where-Object { $_.GetCommandName() -eq 'Add-Type' -and $_.Extent.Text -match 'ReferencedAssemblies' })
        $compile.Count | Should -Be 1
        $compile[0].Extent.Text | Should -Match '-LiteralPath \$Locked\.Files '
    }

    It 'reads the sources only through Lock-ExlEngineSources, and always releases them' {
        $initialize = Get-Function 'Initialize-ExlEngine'
        $initialize.Extent.Text | Should -Match 'Lock-ExlEngineSources'
        $initialize.Extent.Text | Should -Match '(?s)try \{ Import-ExlEngineAssembly .*?\}\s*finally \{ Unlock-ExlEngineSources'
        $initialize.Extent.Text | Should -Not -Match 'Get-FileHash'
    }

    It 'still ignores the warnings of the compiler, which Add-Type would otherwise turn into errors' {
        (Get-Function 'Import-ExlEngineAssembly').Extent.Text | Should -Match 'Add-Type -LiteralPath \$Locked\.Files .*-IgnoreWarnings'
    }
}

Describe 'Warnings of the compiler' {
    It 'are the known ones only: a new kind of warning in the engine sources fails here' {
        $roslyn = Join-Path $PSHOME 'Microsoft.CodeAnalysis.CSharp.dll'
        if (-not (Test-Path -LiteralPath $roslyn)) { Set-ItResult -Skipped -Because 'this PowerShell does not carry the compiler assemblies'; return }
        $child = Join-Path $TestDrive 'warnings.ps1'
        [IO.File]::WriteAllText($child, @'
param([string]$Package)
Add-Type -Path (Join-Path $PSHOME 'Microsoft.CodeAnalysis.dll'), (Join-Path $PSHOME 'Microsoft.CodeAnalysis.CSharp.dll')
$refs = [Collections.Generic.List[Microsoft.CodeAnalysis.MetadataReference]]::new()
foreach ($n in 'Microsoft.Data.Sqlite', 'SQLitePCLRaw.core') { $refs.Add([Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile((Join-Path $Package "lib\sqlite\$n.dll"))) }
foreach ($f in Get-ChildItem ([IO.Path]::GetDirectoryName([object].Assembly.Location)) -Filter '*.dll') {
    try { [void][Reflection.AssemblyName]::GetAssemblyName($f.FullName); $refs.Add([Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($f.FullName)) } catch { }
}
$trees = [Collections.Generic.List[Microsoft.CodeAnalysis.SyntaxTree]]::new()
foreach ($f in Get-ChildItem (Join-Path $Package 'src') -File | Where-Object { $_.Name -like 'Engine.*.cs' -or $_.Name -like 'Storage.*.cs' }) {
    $trees.Add([Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText($f.FullName), $null, $f.FullName))
}
$options = [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary)
$diagnostics = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('Probe', $trees, $refs, $options).GetDiagnostics()
$groups = $diagnostics | Where-Object { $_.Severity -in 'Warning', 'Error' } | Group-Object { '{0} {1}' -f $_.Severity, $_.Id }
$groups | ForEach-Object { [pscustomobject]@{ Key = $_.Name; Count = $_.Count; First = ($_.Group[0].Location.GetLineSpan().Path | Split-Path -Leaf) } } | ConvertTo-Json -Compress -AsArray
'@)
        $json = & $script:Pwsh -NoLogo -NoProfile -File $child -Package $script:Root 2>&1 | Where-Object { $_ -is [string] -and $_ -like '[[]*' } | Select-Object -Last 1
        $found = @($json | ConvertFrom-Json)
        @($found | Where-Object { $_.Key -like 'Error *' }) | Should -BeNullOrEmpty
        # CS0649: a field that only the host sets, by reflection. CS1701 and CS1702: the version of a framework assembly that the SQLite library was built
        # against differs from the one of this runtime (the compiler assumes they match).
        $known = 'Warning CS0649', 'Warning CS1701', 'Warning CS1702'
        $unknown = @($found | Where-Object { $_.Key -cnotin $known } | ForEach-Object { '{0} x{1} (first in {2})' -f $_.Key, $_.Count, $_.First })
        $unknown | Should -BeNullOrEmpty -Because 'the engine sources must not raise a compiler warning that is not listed here'
    }
}

Describe 'Collection-only compile' {
    It 'lists engine sources that exist, and compiles fewer of them than the whole engine' {
        $listed = & $script:Module { $script:CollectionEngineSources }
        $listed.Count | Should -BeGreaterThan 15
        $all = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter 'Engine.*.cs' -File | ForEach-Object Name)
        foreach ($name in $listed) { $all | Should -Contain $name }
        $listed.Count | Should -BeLessThan $all.Count
        @($listed | Select-Object -Unique).Count | Should -Be $listed.Count
        $bytes = ($listed | ForEach-Object { (Get-Item -LiteralPath (Join-Path $script:Root "src\$_")).Length } | Measure-Object -Sum).Sum
        $total = (Get-ChildItem -LiteralPath (Join-Path $script:Root 'src') -Filter 'Engine.*.cs' -File | Measure-Object Length -Sum).Sum
        $bytes | Should -BeLessThan ($total * 0.65)
    }

    It 'compiles only those files, in memory, with the hash of the files compiled, and leaves the report and portal code out' {
        $pkg = New-Package 'collection'
        Copy-Item -LiteralPath (Join-Path $script:Root 'lib') -Destination $pkg -Recurse
        $listedFile = Join-Path $pkg 'listed.json'
        [IO.File]::WriteAllText($listedFile, (@(Get-Listed $pkg) + @(Get-ListedLibraries $pkg) | ConvertTo-Json -Depth 3))
        $child = Join-Path $pkg 'child.ps1'
        [IO.File]::WriteAllText($child, @'
param([string]$ModulePath, [string]$Package, [string]$ListedFile)
Import-Module $ModulePath -Force 3>$null
$module = Get-Module ExchangeLogReport
& $module {
    param($package, $listedFile)
    $files = @(Get-Content -LiteralPath $listedFile -Raw | ConvertFrom-Json | ForEach-Object { @{ Path = $_.Path; Sha256 = $_.Sha256 } })
    $script:PackageVerified = $true
    $script:VerifiedManifest = [pscustomobject]@{ Root = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($package)); Files = $files }
    function script:Assert-ExlPackageIntegrity { }
} $Package $ListedFile
$names = & $module { $script:CollectionEngineSources }
& $module { param($p) Initialize-ExlEngine -Root $p -Collection } $Package
$type = 'ExchangeLogReport.Store' -as [type]
$text = [Text.StringBuilder]::new()
foreach ($n in ($names | Sort-Object)) { [void]$text.Append($n).Append((Get-FileHash -LiteralPath (Join-Path $Package "src\$n") -Algorithm SHA256).Hash) }
$second = try { & $module { param($p) Initialize-ExlEngine -Root $p } $Package; 'compiled' } catch { $_.Exception.Message }
[pscustomobject]@{
    Store = [bool]$type; InMemory = [bool]$type -and -not $type.Assembly.Location
    Collector = [bool]('ExchangeLogReport.Collector' -as [type]); Rollup = [bool]('ExchangeLogReport.HeldRollupRows' -as [type]) -or [bool]($type.Assembly.GetType('ExchangeLogReport.HeldRollupRows'))
    Request = [bool]('ExchangeLogReport.ReportRequest' -as [type]); Serve = [bool]('ExchangeLogReport.ServeHost' -as [type]); Mail = [bool]('ExchangeLogReport.SmtpSender' -as [type])
    EngineHash = [AppDomain]::CurrentDomain.GetData('ExchangeLogReport.EngineSourceHash')
    Expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text.ToString())))
    Second = $second
} | ConvertTo-Json -Compress
'@)
        $out = & $script:Pwsh -NoLogo -NoProfile -File $child -ModulePath (Join-Path $script:Root 'ExchangeLogReport.psd1') -Package $pkg -ListedFile $listedFile 2>&1 | Where-Object { $_ -is [string] -and $_ -like '{*' }
        $result = $out | Select-Object -Last 1 | ConvertFrom-Json
        $result.Store | Should -BeTrue
        $result.InMemory | Should -BeTrue
        $result.Collector | Should -BeTrue
        $result.Rollup | Should -BeTrue
        $result.Request | Should -BeFalse
        $result.Serve | Should -BeFalse
        $result.Mail | Should -BeFalse
        $result.EngineHash | Should -BeExactly $result.Expected
        $result.Second | Should -Match 'different source is already loaded'
    }

    It 'is what the collection mode of the host asks for, and no other mode' {
        $text = [IO.File]::ReadAllText((Join-Path $script:Root 'Invoke-ExchangeLogReport.ps1'))
        $text | Should -Match "Initialize-ExlEngine -Root \`$PSScriptRoot -Collection:\(\`$Mode -eq 'Collect'\)"
        ([regex]::Matches($text, 'Initialize-ExlEngine .*-Collection')).Count | Should -Be 1
    }
}
