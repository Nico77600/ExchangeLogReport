#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }
<#
    Mail credential file: the current format (a random entropy of its own for each file) and the reading of the files that earlier versions wrote
    (no Format field, one entropy for every file). An old file is never refused and never changed by a read; it is replaced by the next save.
    Nothing here needs a configuration file: the credential functions read only the Mail section. The whole file runs under the French culture.
#>

BeforeDiscovery {
    $script:Scopes = @('User', 'Computer')
}

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    $script:Module = Get-Module ExchangeLogReport
    $script:Previous = [Threading.Thread]::CurrentThread.CurrentCulture
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $script:Self = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:FixedEntropy = [Text.Encoding]::UTF8.GetBytes('Exchange Log Report - mail credential')
    $script:Command = '.\Run-Collector.cmd -Mode MailCheck -Credential (Get-Credential)'

    function New-Settings([string]$Name, [string]$Scope = 'User') {
        $dir = Join-Path $TestDrive $Name
        [void][IO.Directory]::CreateDirectory($dir)
        [pscustomobject]@{ Mail = [pscustomobject]@{ CredentialFile = (Join-Path $dir 'mail.credential'); CredentialScope = $Scope } }
    }
    function New-Cred([string]$Password = 'Sup3r-secret') { [pscredential]::new('CONTOSO\svc-smtp', (ConvertTo-SecureString $Password -AsPlainText -Force)) }
    function Get-Data($Settings) { Get-Content -LiteralPath $Settings.Mail.CredentialFile -Raw -Encoding utf8 | ConvertFrom-Json }
    function ConvertTo-DpapiScope([string]$Scope) { if ($Scope -eq 'Computer') { [Security.Cryptography.DataProtectionScope]::LocalMachine } else { [Security.Cryptography.DataProtectionScope]::CurrentUser } }

    # A file as every version up to and including 3.1.0 wrote it: no Format, no Entropy, the fixed entropy, the restricted access of 3.1.0.
    function New-OldFile($Settings, [string]$Scope, [string]$Password = 'Sup3r-secret', [switch]$LowerCaseNames, [switch]$KeepFolderAccess) {
        $protected = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($Password), $script:FixedEntropy, (ConvertTo-DpapiScope $Scope))
        $content = [ordered]@{
            Tool = 'Exchange Log Report'; UserName = 'CONTOSO\svc-smtp'; Scope = $Scope; Password = [Convert]::ToBase64String($protected)
            WrittenBy = [Security.Principal.WindowsIdentity]::GetCurrent().Name; Computer = [Environment]::MachineName; Written = '2026-11-01T10:00:00+00:00'
        }
        $json = $content | ConvertTo-Json
        if ($LowerCaseNames) { $json = [regex]::Replace($json, '"(Tool|UserName|Scope|Password|WrittenBy|Computer|Written)":', { param($m) '"' + $m.Groups[1].Value.ToLowerInvariant() + '":' }) }
        $path = $Settings.Mail.CredentialFile
        [IO.File]::WriteAllText($path, $json, [Text.UTF8Encoding]::new($false))
        if (-not $KeepFolderAccess) {
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($path), (& $script:Module { New-ExlCredentialSecurity }))
        }
    }
    function Read-Credential($Settings) {
        # The module writes its warning to the information stream: it is captured with 6>&1 and told apart from the object that is returned.
        $out = & { & $script:Module { param($x) Read-ExlMailCredential -Settings $x } $Settings } 6>&1
        [pscustomobject]@{
            Credential = ($out | Where-Object { $_ -isnot [Management.Automation.InformationRecord] -and $_ -isnot [string] } | Select-Object -First 1)
            Warnings   = @($out | Where-Object { $_ -is [Management.Automation.InformationRecord] } | ForEach-Object { [string]$_ } | Where-Object { $_ -match 'Mail credential file' })
        }
    }
    function Get-Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
}

AfterAll {
    [Threading.Thread]::CurrentThread.CurrentCulture = $script:Previous
}

Describe 'Credential file, current format' -ForEach $script:Scopes {
    BeforeAll { $script:Scope = $_ }

    It 'writes Format 2 with a random entropy of its own, in the scope asked for' {
        $s = New-Settings "new-$script:Scope" $script:Scope
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $data = Get-Data $s
        @($data.PSObject.Properties.Name) | Should -Be @('Tool', 'Format', 'UserName', 'Scope', 'Password', 'Entropy', 'WrittenBy', 'Computer', 'Written')
        $data.Format | Should -Be 2
        $data.Scope | Should -Be $script:Scope
        [Convert]::FromBase64String($data.Entropy).Length | Should -Be 32
        (Get-Content -LiteralPath $s.Mail.CredentialFile -Raw) | Should -Not -Match 'Sup3r-secret'
    }

    It 'protects the password with that entropy and not with the fixed one of the earlier format' {
        $s = New-Settings "entropy-$script:Scope" $script:Scope
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $data = Get-Data $s
        $blob = [Convert]::FromBase64String($data.Password)
        $plain = [Security.Cryptography.ProtectedData]::Unprotect($blob, [Convert]::FromBase64String($data.Entropy), (ConvertTo-DpapiScope $script:Scope))
        [Text.Encoding]::UTF8.GetString($plain) | Should -BeExactly 'Sup3r-secret'
        { [Security.Cryptography.ProtectedData]::Unprotect($blob, $script:FixedEntropy, (ConvertTo-DpapiScope $script:Scope)) } | Should -Throw
        { [Security.Cryptography.ProtectedData]::Unprotect($blob, $null, (ConvertTo-DpapiScope $script:Scope)) } | Should -Throw
    }

    It 'draws a new entropy at every save' {
        $s = New-Settings "fresh-$script:Scope" $script:Scope
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $first = (Get-Data $s).Entropy
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        (Get-Data $s).Entropy | Should -Not -Be $first
    }

    It 'reads back what it wrote, without a warning, with a password of any characters' {
        $s = New-Settings "round-$script:Scope" $script:Scope
        $password = 'P@ss wörd-é€漢字-' + ('x' * 200)
        Save-ExlMailCredential -Settings $s -Credential (New-Cred $password)
        $read = Read-Credential $s
        $read.Credential.Password | Should -BeExactly $password
        $read.Credential.UserName | Should -Be 'CONTOSO\svc-smtp'
        $read.Credential.Format | Should -Be 2
        $read.Credential.Scope | Should -Be $script:Scope
        $read.Warnings.Count | Should -Be 0
    }
}

Describe 'Credential file written by an earlier version' -ForEach $script:Scopes {
    BeforeAll { $script:Scope = $_ }

    It 'is still read: the password and the account come back' {
        $s = New-Settings "old-$script:Scope" $script:Scope
        New-OldFile $s $script:Scope 'Old-secret'
        $read = Read-Credential $s
        $read.Credential.Password | Should -BeExactly 'Old-secret'
        $read.Credential.UserName | Should -Be 'CONTOSO\svc-smtp'
        $read.Credential.Scope | Should -Be $script:Scope
        $read.Credential.Format | Should -Be 1
    }

    It 'is read with one warning per run, naming the file and the command that writes it again' {
        $s = New-Settings "warn-$script:Scope" $script:Scope
        New-OldFile $s $script:Scope
        $first = Read-Credential $s
        $first.Warnings.Count | Should -Be 1
        $first.Warnings[0] | Should -Match ([regex]::Escape($s.Mail.CredentialFile))
        $first.Warnings[0] | Should -Match ([regex]::Escape($script:Command))
        $first.Credential.Password | Should -BeExactly 'Sup3r-secret'
        $again = Read-Credential $s
        $again.Warnings.Count | Should -Be 0
        $again.Credential.Password | Should -BeExactly 'Sup3r-secret'
    }

    It 'gives one warning, not two, when its access is also too open' {
        $s = New-Settings "both-$script:Scope" $script:Scope
        New-OldFile $s $script:Scope -KeepFolderAccess
        $loose = [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($s.Mail.CredentialFile))
        $loose.SetAccessRuleProtection($false, $false)
        $loose.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'), 'Read', 'Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($s.Mail.CredentialFile), $loose)
        $read = Read-Credential $s
        $read.Warnings.Count | Should -Be 1
        $read.Warnings[0] | Should -Match 'S-1-5-32-545'
        $read.Warnings[0] | Should -Match 'inherits'
        $read.Warnings[0] | Should -Match 'previous file format'
        $read.Warnings[0] | Should -Match ([regex]::Escape($script:Command))
        $read.Credential.Password | Should -BeExactly 'Sup3r-secret'
    }

    It 'is never changed by a read' {
        $s = New-Settings "keep-$script:Scope" $script:Scope
        New-OldFile $s $script:Scope
        $before = Get-Sha $s.Mail.CredentialFile
        [void](Read-Credential $s)
        [void](Read-Credential $s)
        Get-Sha $s.Mail.CredentialFile | Should -Be $before
    }

    It 'is read whatever the case of its field names and of its scope' {
        $s = New-Settings "case-$script:Scope" $script:Scope
        New-OldFile $s $script:Scope -LowerCaseNames
        $text = Get-Content -LiteralPath $s.Mail.CredentialFile -Raw
        $text = $text -replace ('"scope": "' + $script:Scope + '"'), ('"scope": "' + $script:Scope.ToUpperInvariant() + '"')
        [IO.File]::WriteAllText($s.Mail.CredentialFile, $text, [Text.UTF8Encoding]::new($false))
        (Read-Credential $s).Credential.Password | Should -BeExactly 'Sup3r-secret'
    }

    It 'is replaced by the next save: current format, expected access, no warning, the new password' {
        $s = New-Settings "rewrite-$script:Scope" $script:Scope
        New-OldFile $s $script:Scope 'Old-secret'
        Save-ExlMailCredential -Settings $s -Credential (New-Cred 'New-secret')
        (Get-Data $s).Format | Should -Be 2
        @(& $script:Module { param($p) Test-ExlCredentialFileAccess -Path $p } $s.Mail.CredentialFile).Count | Should -Be 0
        $read = Read-Credential $s
        $read.Warnings.Count | Should -Be 0
        $read.Credential.Password | Should -BeExactly 'New-secret'
        @(Get-ChildItem -LiteralPath (Split-Path $s.Mail.CredentialFile -Parent) -Force -Filter '.*.tmp').Count | Should -Be 0
    }

    It 'warns once for each file, not once for all of them' {
        $a = New-Settings "twin-a-$script:Scope" $script:Scope
        $b = New-Settings "twin-b-$script:Scope" $script:Scope
        New-OldFile $a $script:Scope
        New-OldFile $b $script:Scope
        (Read-Credential $a).Warnings.Count | Should -Be 1
        (Read-Credential $b).Warnings.Count | Should -Be 1
    }
}

Describe 'Credential file that cannot be used' {
    It 'is refused with a message that names the file, when its format is newer than this version knows' {
        $s = New-Settings 'newer'
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $text = (Get-Content -LiteralPath $s.Mail.CredentialFile -Raw) -replace '"Format": 2', '"Format": 3'
        [IO.File]::WriteAllText($s.Mail.CredentialFile, $text, [Text.UTF8Encoding]::new($false))
        { Read-Credential $s } | Should -Throw ('*' + [WildcardPattern]::Escape($s.Mail.CredentialFile) + '*format 3*')
    }

    It 'is refused when Format is not a number' -ForEach @('"abc"', '"-1"', '"2.0"', 'null') {
        $s = New-Settings 'badformat'
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $text = (Get-Content -LiteralPath $s.Mail.CredentialFile -Raw) -replace '"Format": 2', ('"Format": ' + $_)
        [IO.File]::WriteAllText($s.Mail.CredentialFile, $text, [Text.UTF8Encoding]::new($false))
        { Read-Credential $s } | Should -Throw '*Format field that is not a number*'
    }

    It 'is refused when its entropy is missing, not base64, or not 32 bytes' -ForEach @(
        @{ Case = 'missing'; Value = $null }
        @{ Case = 'not base64'; Value = '***not base64***' }
        @{ Case = 'too short'; Value = [Convert]::ToBase64String([byte[]]::new(8)) }
        @{ Case = 'too long'; Value = [Convert]::ToBase64String([byte[]]::new(64)) }
    ) {
        $s = New-Settings 'badentropy'
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $data = Get-Content -LiteralPath $s.Mail.CredentialFile -Raw | ConvertFrom-Json -AsHashtable
        if ($null -eq $Value) { $data.Remove('Entropy') } else { $data.Entropy = $Value }
        [IO.File]::WriteAllText($s.Mail.CredentialFile, ($data | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        { Read-Credential $s } | Should -Throw '*is damaged*Entropy*'
    }

    It 'is not read with another entropy than its own, whatever it says about itself' {
        $s = New-Settings 'mislabelled'
        New-OldFile $s 'User'
        $data = Get-Content -LiteralPath $s.Mail.CredentialFile -Raw | ConvertFrom-Json -AsHashtable
        $data.Format = 2
        $data.Entropy = [Convert]::ToBase64String([byte[]](1..32))
        [IO.File]::WriteAllText($s.Mail.CredentialFile, ($data | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        { Read-Credential $s } | Should -Throw '*cannot be read by*'
    }

    It 'says who wrote it and where when DPAPI cannot open the password' {
        $s = New-Settings 'otheraccount'
        Save-ExlMailCredential -Settings $s -Credential (New-Cred)
        $data = Get-Content -LiteralPath $s.Mail.CredentialFile -Raw | ConvertFrom-Json -AsHashtable
        $data.Password = [Convert]::ToBase64String([byte[]](1..40))
        $data.WrittenBy = 'CONTOSO\someone-else'
        [IO.File]::WriteAllText($s.Mail.CredentialFile, ($data | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        { Read-Credential $s } | Should -Throw '*CONTOSO\someone-else*'
    }

    It 'is a null result, not an error, when there is no file' {
        $s = New-Settings 'nofile'
        (Read-Credential $s).Credential | Should -BeNullOrEmpty
    }
}
