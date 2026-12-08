#Requires -Version 7.4
<#
.SYNOPSIS
    Exchange Log Report - setup console, the configuration file (read, patch, back up, write).

.DESCRIPTION
    Dot-sourced by the entry script of the setup console, after the module is imported. It loads no assembly and starts no process.

    The configuration file is read as data: Import-PowerShellDataFile for the values and Parser.ParseFile for the syntax tree, on the one set of bytes that a
    held handle keeps from changing. Nothing in it is run. A change is a patch of the text computed from the syntax tree: only the extent of a value that
    the operator changed, or one line added to its block, is new; every comment, key order, blank line, line ending and byte order mark outside those places
    stays as it was. The patched text is validated by the module (ConvertTo-ExlSettings), written to a work file, read back and compared with the file as it
    was opened, and put in place by File.Replace after a backup; the module reads the result (Import-ExlConfiguration) and the previous file is put back when it
    refuses it.

    Functions
      Open-SetupConfig          the file as data: bytes, hash, text, syntax tree, values
      Get-SetupKeyList          the closed list of the keys that the console may write
      Get-SetupPatch            the new text of a set of changes, checked, without writing anything
      Save-SetupConfig          the whole write path
      Merge-SetupChange         the changes of the operator against a file edited meanwhile (three-way)
      Get-SetupFolderFinding    the writers of the package folder, config and config\backup that are not administrators
      Test-SetupSaveAllowed     whether a save is allowed here: elevated, and no such writer
      Assert-SetupSaveAllowed   refuses what Test-SetupSaveAllowed refuses; Save-SetupConfig calls it first and again just before the replace
      Enter-SetupLock, Exit-SetupLock, Clear-SetupLeftover, Remove-SetupOldBackup

    A failure is an exception whose Data['Code'] names it (the message is for reading, never matched).

.NOTES
    Author  : Nicolas Fabert
    Version : 3.3.0
#>

$script:SetupConfigMaxBytes = 1MB
$script:SetupBackupKeep = 10
$script:SetupTextMaxLength = 4096
$script:SetupValidationSeconds = 30
$script:SetupBackupName = 'ExchangeLogReport.config'
$script:SetupWorkPrefix = '.ExchangeLogReport.config.psd1.'
# The set of steps of a save that a test can stop at, in order. Null outside the tests.
$script:SetupStepHook = $null
# Every character that PowerShell reads as a single quote in a single-quoted string: the apostrophe and the four typographic quotes.
$script:SetupQuotePattern = "['" + [char]0x2018 + [char]0x2019 + [char]0x201A + [char]0x201B + ']'

function New-SetupError {
    <# An exception with a code that a caller tests, a message for reading and the problems the module named. #>
    param([Parameter(Mandatory)][string]$Code, [Parameter(Mandatory)][string]$Message, [string[]]$Detail = @(), [Exception]$Inner)
    $exception = if ($Inner) { [InvalidOperationException]::new("[$Code] $Message", $Inner) } else { [InvalidOperationException]::new("[$Code] $Message") }
    $exception.Data['Code'] = $Code
    $exception.Data['Detail'] = $Detail
    return $exception
}

function Get-SetupModule {
    $module = Get-Module -Name ExchangeLogReport
    if ($null -eq $module) { throw (New-SetupError 'ModuleNotLoaded' 'The Exchange Log Report module is not loaded.') }
    return $module
}

function Invoke-SetupStep {
    <# The step of a save that was reached: a test can stop the process or fail here. #>
    param([Parameter(Mandatory)][string]$Name)
    if ($null -ne $script:SetupStepHook) { & $script:SetupStepHook $Name }
}

# ---- the closed list of keys ---------------------------------------------------------------------------------------------------------------------------------

function Get-SetupKeyList {
    <#
        The keys that the console may write: nothing else is ever written (Security, Noise, Logging, Sources.PerformanceLog, PerformanceLogPath, the path keys of a
        server and every key that is not here are kept as they are). Kind decides how a value is checked and written; the module decides whether it is valid.
        A key that this version of the module does not know is refused until it does (Test-SetupKeyKnown).
    #>
    $sources = [ordered]@{
        HttpProxy = 'Bool'; IisFrontEnd = 'Bool'; SmtpReceive = 'Bool'; SmtpSend = 'Bool'; MessageTracking = 'Bool'; MapiBackEnd = 'Bool'; EasBackEnd = 'Bool'; PopImap = 'Bool'
        QueueLog = 'Bool'; ConnectivityLog = 'Bool'; EwsBackEnd = 'Choice'; PerformanceCounters = 'Bool'; PerformanceCounterDatabases = 'Bool'; QueueDatabaseSize = 'Bool'; DatabaseSize = 'Bool'
    }
    $labels = @{}
    foreach ($row in @(Get-ExlSourceCatalogue)) { $labels[[string]$row.Key] = [string]$row.Label }
    $list = [Collections.Generic.List[object]]::new()
    $add = {
        param([string]$Path, [string]$Kind, [string]$Comment = '')
        $list.Add([pscustomobject]@{ Path = $Path; Kind = $Kind; Comment = $Comment })
    }
    & $add 'Servers' 'Servers'
    foreach ($name in $sources.Keys) { & $add "Sources.$name" $sources[$name] $(if ($labels.ContainsKey($name)) { $labels[$name] } else { '' }) }
    foreach ($name in 'SmtpConnectionCounts', 'TlsDetail', 'TrackingCustomData') { & $add "Collection.$name" 'Bool' }
    & $add 'Collection.BackfillDays' 'Int'
    & $add 'Storage.DatabasePath' 'String'
    foreach ($name in 'RetentionDays', 'DetailRetentionDays', 'QueueDetailRetentionDays', 'QueueRetentionDays', 'MinFreeSpaceMB') { & $add "Storage.$name" 'Int' }
    & $add 'Storage.FreeSpaceAction' 'Choice'
    & $add 'Report.DefaultType' 'String'
    & $add 'Report.Formats' 'StringList'
    & $add 'Report.OutputPath' 'String'
    & $add 'Report.TimeZone' 'String'
    & $add 'Report.DecommissionServers' 'StringList'
    & $add 'Report.DatabaseLowFreeSpacePercent' 'Int'
    & $add 'Health.Tasks.Names' 'StringList'
    & $add 'Mail.Enabled' 'Bool'
    & $add 'Mail.SmtpServer' 'String'
    & $add 'Mail.Port' 'Int'
    foreach ($name in 'Encryption', 'Authentication', 'CredentialScope', 'Attach') { & $add "Mail.$name" 'Choice' }
    foreach ($name in 'From', 'FromName') { & $add "Mail.$name" 'String' }
    foreach ($name in 'To', 'Cc', 'Bcc') { & $add "Mail.$name" 'StringList' }
    return $list.ToArray()
}

function Resolve-SetupKey {
    <# The row of the closed list for a path, in any letter case; a refusal for a path that is not in it. #>
    param([Parameter(Mandatory)][string]$Path)
    $row = @(Get-SetupKeyList | Where-Object { [string]::Equals($_.Path, $Path, [StringComparison]::OrdinalIgnoreCase) })
    if ($row.Count -ne 1) { throw (New-SetupError 'KeyNotAllowed' "The console does not write this setting: $(ConvertTo-ExlSafeText $Path)") }
    return $row[0]
}

# ---- values and literals -------------------------------------------------------------------------------------------------------------------------------------

function Test-SetupSafeText {
    <# $null when a text can be written inside a single-quoted literal and read back as it is; otherwise why it cannot. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    if ($Text.Length -gt $script:SetupTextMaxLength) { return 'too long' }
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $char = $Text[$i]
        if ([char]::IsHighSurrogate($char)) {
            if ($i + 1 -lt $Text.Length -and [char]::IsLowSurrogate($Text[$i + 1])) { $i++; continue }
            return 'a character that is not valid'
        }
        if ([char]::IsLowSurrogate($char)) { return 'a character that is not valid' }
        $category = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($char)
        if ($category -in 'Control', 'Format', 'LineSeparator', 'ParagraphSeparator', 'PrivateUse', 'OtherNotAssigned') { return 'a line break or a control character' }
    }
    return $null
}

function ConvertTo-SetupQuoted {
    <# A string as a single-quoted literal: every character that PowerShell reads as a quote is doubled. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $problem = Test-SetupSafeText $Text
    if ($problem) { throw (New-SetupError 'ValueRefused' "A value cannot be written: it has $problem.") }
    return "'" + [regex]::Replace($Text, $script:SetupQuotePattern, '$0$0') + "'"
}

function ConvertTo-SetupLiteral {
    <# One value as the text of a data file: a switch, a whole number, a single-quoted string, a list of them or a block of them on one line. #>
    param([Parameter(Mandatory)][AllowNull()]$Value)
    if ($null -eq $Value) { throw (New-SetupError 'ValueRefused' 'A value cannot be empty (null).') }
    if ($Value -is [bool]) { return $(if ($Value) { '$true' } else { '$false' }) }
    if ($Value -is [string]) { return ConvertTo-SetupQuoted $Value }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [uint16] -or $Value -is [uint32] -or $Value -is [byte] -or $Value -is [sbyte]) {
        return ([long]$Value).ToString([Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [Collections.IDictionary]) {
        $pairs = foreach ($key in $Value.Keys) {
            if ([string]$key -cnotmatch '^[A-Za-z][A-Za-z0-9]*$') { throw (New-SetupError 'ValueRefused' 'A key of a block is not a plain name.') }
            "$key = $(ConvertTo-SetupLiteral $Value[$key])"
        }
        return $(if (@($pairs).Count) { '@{ ' + (@($pairs) -join '; ') + ' }' } else { '@{}' })
    }
    if ($Value -is [Collections.IEnumerable]) {
        $items = @(foreach ($item in $Value) { ConvertTo-SetupLiteral $item })
        return $(if ($items.Count) { '@(' + ($items -join ', ') + ')' } else { '@()' })
    }
    throw (New-SetupError 'ValueRefused' "A value of this type cannot be written: $($Value.GetType().Name).")
}

function ConvertTo-SetupValue {
    <# A value of the operator as the data that reading the file back gives, after the checks that writing needs (type, characters). The module checks the rest. #>
    param([Parameter(Mandatory)][string]$Kind, [AllowNull()]$Value, [Parameter(Mandatory)][string]$Name)
    $refuse = { param([string]$Why) throw (New-SetupError 'ValueRefused' "The value of $Name is refused: $Why.") }
    switch ($Kind) {
        'Bool' { if ($Value -isnot [bool]) { & $refuse 'it must be true or false' }; return $Value }
        'Int' {
            if ($Value -isnot [int] -and $Value -isnot [long] -and $Value -isnot [int16] -and $Value -isnot [uint16] -and $Value -isnot [uint32] -and $Value -isnot [byte] -and $Value -isnot [sbyte]) { & $refuse 'it must be a whole number' }
            $number = [long]$Value
            return $(if ($number -ge [int]::MinValue -and $number -le [int]::MaxValue) { [int]$number } else { $number })
        }
        { $_ -in 'String', 'Choice' } {
            if ($Value -isnot [string]) { & $refuse 'it must be text' }
            $problem = Test-SetupSafeText $Value
            if ($problem) { & $refuse "it has $problem" }
            return $Value
        }
        'StringList' {
            if ($null -eq $Value -or $Value -is [string] -or $Value -isnot [Collections.IEnumerable] -or $Value -is [Collections.IDictionary]) { & $refuse 'it must be a list of texts' }
            $items = [Collections.Generic.List[string]]::new()
            foreach ($item in $Value) {
                if ($item -isnot [string]) { & $refuse 'it must be a list of texts' }
                $problem = Test-SetupSafeText $item
                if ($problem) { & $refuse "an item has $problem" }
                $items.Add($item)
            }
            return , ([object[]]$items.ToArray())
        }
        default { throw (New-SetupError 'ValueRefused' "No such kind of value: $Kind.") }
    }
}

# ---- data: copy, compare, read, set ---------------------------------------------------------------------------------------------------------------------------

function Copy-SetupData {
    <# A deep copy of data read from a file (blocks, lists, values), with blocks that ignore the letter case of their keys. #>
    param([AllowNull()]$Value)
    if ($Value -is [Collections.IDictionary]) {
        $copy = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($key in $Value.Keys) { $copy[[string]$key] = Copy-SetupData $Value[$key] }
        return $copy
    }
    if ($Value -is [Collections.IEnumerable] -and $Value -isnot [string]) {
        return , ([object[]]@(foreach ($item in $Value) { Copy-SetupData $item }))
    }
    return $Value
}

function Add-SetupDifference {
    param($Expected, $Actual, [string]$Path, [Collections.Generic.List[string]]$Found)
    $label = if ($Path) { $Path } else { '(file)' }
    $expectedBlock = $Expected -is [Collections.IDictionary]
    $actualBlock = $Actual -is [Collections.IDictionary]
    if ($expectedBlock -or $actualBlock) {
        if (-not ($expectedBlock -and $actualBlock)) { $Found.Add($label); return }
        $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($key in $Expected.Keys) { [void]$keys.Add([string]$key) }
        foreach ($key in $Actual.Keys) { [void]$keys.Add([string]$key) }
        foreach ($key in $keys) {
            $child = if ($Path) { "$Path.$key" } else { $key }
            if ($Expected.Contains($key) -and $Actual.Contains($key)) { Add-SetupDifference $Expected[$key] $Actual[$key] $child $Found }
            else { $Found.Add($child) }
        }
        return
    }
    $expectedList = $Expected -is [Collections.IEnumerable] -and $Expected -isnot [string]
    $actualList = $Actual -is [Collections.IEnumerable] -and $Actual -isnot [string]
    if ($expectedList -or $actualList) {
        if (-not ($expectedList -and $actualList)) { $Found.Add($label); return }
        $left = @($Expected); $right = @($Actual)
        if ($left.Count -ne $right.Count) { $Found.Add($label); return }
        for ($i = 0; $i -lt $left.Count; $i++) { Add-SetupDifference $left[$i] $right[$i] "$Path[$i]" $Found }
        return
    }
    if ($null -eq $Expected -or $null -eq $Actual) { if (-not ($null -eq $Expected -and $null -eq $Actual)) { $Found.Add($label) }; return }
    if ($Expected -is [string] -or $Actual -is [string]) {
        if (-not ($Expected -is [string] -and $Actual -is [string] -and [string]::Equals($Expected, $Actual, [StringComparison]::Ordinal))) { $Found.Add($label) }
        return
    }
    if ($Expected -is [bool] -or $Actual -is [bool]) {
        if (-not ($Expected -is [bool] -and $Actual -is [bool] -and $Expected -eq $Actual)) { $Found.Add($label) }
        return
    }
    try { if ([decimal]$Expected -ne [decimal]$Actual) { $Found.Add($label) } } catch { $Found.Add($label) }
}

function Compare-SetupData {
    <# The paths at which two sets of data differ: a key that is in one and not in the other, a value that is not the same. Empty when they are equal. #>
    param([AllowNull()]$Expected, [AllowNull()]$Actual)
    $found = [Collections.Generic.List[string]]::new()
    Add-SetupDifference $Expected $Actual '' $found
    return $found.ToArray()
}

function Test-SetupSame {
    <# Whether two sets of data are equal. #>
    param([AllowNull()]$Expected, [AllowNull()]$Actual)
    return @(Compare-SetupData $Expected $Actual).Count -eq 0
}

function Get-SetupDataValue {
    <# The value at a dotted path of data, and whether the path is there. #>
    param([Parameter(Mandatory)]$Data, [Parameter(Mandatory)][string]$Path)
    $cursor = $Data
    foreach ($segment in $Path.Split('.')) {
        if ($cursor -isnot [Collections.IDictionary] -or -not $cursor.Contains($segment)) { return [pscustomobject]@{ Exists = $false; Value = $null } }
        $cursor = $cursor[$segment]
    }
    return [pscustomobject]@{ Exists = $true; Value = $cursor }
}

function Set-SetupDataValue {
    param([Parameter(Mandatory)][hashtable]$Data, [Parameter(Mandatory)][string]$Path, [AllowNull()]$Value)
    $segments = $Path.Split('.')
    $cursor = $Data
    for ($i = 0; $i -lt $segments.Count - 1; $i++) {
        if (-not $cursor.ContainsKey($segments[$i]) -or $cursor[$segments[$i]] -isnot [hashtable]) { $cursor[$segments[$i]] = [hashtable]::new([StringComparer]::OrdinalIgnoreCase) }
        $cursor = $cursor[$segments[$i]]
    }
    $cursor[$segments[-1]] = $Value
}

# ---- reading the file ----------------------------------------------------------------------------------------------------------------------------------------

function Assert-SetupNotReparse {
    <# Refuses a path that is a reparse point by the rule of the module (the tag, not the bare attribute); a path that does not exist is not one. #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$What)
    $item = try { Get-Item -LiteralPath $Path -Force -ErrorAction Stop } catch { $null }
    if ($null -eq $item) { return }
    $tag = & (Get-SetupModule) { param($Item) Get-RefusedReparseTag -Item $Item } $item
    if ($tag) { throw (New-SetupError 'ReparsePoint' "$What is a reparse point that is not accepted (tag 0x$tag).") }
}

function Get-SetupWindowsError {
    param([Exception]$Exception)
    for ($depth = 0; $null -ne $Exception -and $depth -lt 6; $depth++) {
        $hresult = [long]$Exception.HResult -band 0xFFFFFFFFL
        if (($hresult -shr 16) -eq 0x8007) { return [int]($hresult -band 0xFFFFL) }
        $Exception = $Exception.InnerException
    }
    return 0
}

function ConvertFrom-SetupBytes {
    <# The text of a file and what is needed to write it back byte for byte: the byte order mark and the encoding. Anything that is not valid UTF-8 or UTF-16 is refused. #>
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $skip = 0
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    if ($Bytes.Length -ge 4 -and (($Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE -and $Bytes[2] -eq 0 -and $Bytes[3] -eq 0) -or ($Bytes[0] -eq 0 -and $Bytes[1] -eq 0 -and $Bytes[2] -eq 0xFE -and $Bytes[3] -eq 0xFF))) {
        throw (New-SetupError 'InvalidEncoding' 'The file is encoded in UTF-32: save it as UTF-8.')
    }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { $skip = 3 }
    elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) { $skip = 2; $encoding = [Text.UnicodeEncoding]::new($false, $false, $true) }
    elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF) { $skip = 2; $encoding = [Text.UnicodeEncoding]::new($true, $false, $true) }
    try { $text = $encoding.GetString($Bytes, $skip, $Bytes.Length - $skip) }
    catch { throw (New-SetupError 'InvalidEncoding' 'The file is not valid UTF-8: save it as UTF-8.' -Inner $_.Exception) }
    $preamble = [byte[]]::new($skip)
    [Array]::Copy($Bytes, $preamble, $skip)
    [pscustomobject]@{ Text = $text; Encoding = $encoding; Preamble = $preamble }
}

function Get-SetupNewLine {
    <# The line ending that the file uses most: a line break that is inserted follows it. #>
    param([Parameter(Mandatory)][string]$Text)
    $crlf = [regex]::Matches($Text, "`r`n").Count
    $lf = [regex]::Matches($Text, "(?<!`r)`n").Count
    return $(if ($lf -gt $crlf) { "`n" } else { "`r`n" })
}

function Open-SetupConfig {
    <#
        The configuration file as data, from one read of its bytes. The handle stays open (other readers may read, nobody may write) while the two readers of
        the module's rules run on the path: Parser.ParseFile for the syntax tree and Import-PowerShellDataFile for the values, so that both see the bytes
        that were hashed. A file over 1 MB is refused on the open handle, before anything reads it. Nothing in the file is run.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    if (-not [IO.File]::Exists($full)) { throw (New-SetupError 'NotFound' 'The configuration file does not exist.') }
    Assert-SetupNotReparse ([IO.Path]::GetDirectoryName($full)) 'The configuration folder'
    Assert-SetupNotReparse $full 'The configuration file'
    $stream = $null
    try {
        try { $stream = [IO.FileStream]::new($full, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4096, [IO.FileOptions]::SequentialScan) }
        catch { throw (New-SetupError 'ReadFailed' "The configuration file cannot be opened (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) }
        Assert-SetupNotReparse $full 'The configuration file'
        if ($stream.Length -gt $script:SetupConfigMaxBytes) { throw (New-SetupError 'TooLarge' 'The configuration file is larger than 1 MB.') }
        $bytes = [byte[]]::new([int]$stream.Length)
        $read = 0
        while ($read -lt $bytes.Length) {
            $count = $stream.Read($bytes, $read, $bytes.Length - $read)
            if ($count -le 0) { break }
            $read += $count
        }
        if ($read -ne $bytes.Length) { throw (New-SetupError 'ReadFailed' 'The configuration file could not be read completely.') }
        $decoded = ConvertFrom-SetupBytes $bytes
        $tokens = $null; $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($full, [ref]$tokens, [ref]$errors)
        if (@($errors).Count) { throw (New-SetupError 'SyntaxError' 'The configuration file is not valid PowerShell data.' -Detail @($errors | ForEach-Object { "line $($_.Extent.StartLineNumber), column $($_.Extent.StartColumnNumber): $($_.ErrorId)" })) }
        if (-not [string]::Equals($ast.Extent.StartScriptPosition.GetFullScript(), $decoded.Text, [StringComparison]::Ordinal)) {
            throw (New-SetupError 'EncodingMismatch' 'The parser read the file otherwise than the console does: save it as UTF-8.')
        }
        try { $data = Import-PowerShellDataFile -LiteralPath $full -ErrorAction Stop }
        catch { throw (New-SetupError 'NotData' 'The configuration file is not a PowerShell data file (it holds an expression, a command or a variable).' -Inner $_.Exception) }
        if ($data -isnot [hashtable] -or -not (Test-SetupPlainData $data)) { throw (New-SetupError 'NotData' 'The configuration file is not a block of settings made of plain values.') }
        $info = [IO.FileInfo]::new($full)
        [pscustomobject]@{
            Path = $full; Directory = [IO.Path]::GetDirectoryName($full); Length = [long]$bytes.Length; LastWriteTimeUtc = $info.LastWriteTimeUtc
            Sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)); Bytes = $bytes; Text = $decoded.Text; Preamble = $decoded.Preamble
            Encoding = $decoded.Encoding; NewLine = (Get-SetupNewLine $decoded.Text); Data = $data; Ast = $ast
        }
    }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
}

function Test-SetupPlainData {
    <# Whether every value of data read from the file is a plain one: a switch, a number, a text, a list or a block of them (a script block is data for the reader of the module, and not for the console). #>
    param([AllowNull()]$Value, [int]$Depth = 0)
    if ($Depth -gt 32) { return $false }
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [string] -or $Value -is [ValueType]) { return $true }
    if ($Value -is [Collections.IDictionary]) {
        foreach ($key in $Value.Keys) { if ($key -isnot [string] -or -not (Test-SetupPlainData $Value[$key] ($Depth + 1))) { return $false } }
        return $true
    }
    if ($Value -is [Collections.IEnumerable]) {
        foreach ($item in $Value) { if (-not (Test-SetupPlainData $item ($Depth + 1))) { return $false } }
        return $true
    }
    return $false
}

function Get-SetupFileState {
    <# Length, last write time and SHA-256 of the file as it is now. #>
    param([Parameter(Mandatory)][string]$Path)
    $stream = [IO.FileStream]::new($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $bytes = [byte[]]::new([int][Math]::Min($stream.Length, $script:SetupConfigMaxBytes + 1))
        $read = 0
        while ($read -lt $bytes.Length) { $count = $stream.Read($bytes, $read, $bytes.Length - $read); if ($count -le 0) { break }; $read += $count }
        $info = [IO.FileInfo]::new($Path)
        $hasher = [Security.Cryptography.SHA256]::Create()
        try { $hash = [Convert]::ToHexString($hasher.ComputeHash($bytes, 0, $read)) } finally { $hasher.Dispose() }
        return [pscustomobject]@{ Length = [long]$stream.Length; LastWriteTimeUtc = $info.LastWriteTimeUtc; Sha256 = $hash }
    }
    finally { $stream.Dispose() }
}

function Test-SetupSnapshotCurrent {
    <# Whether the file on disk is still the file that was opened: same length, same last write time, same SHA-256. #>
    param([Parameter(Mandatory)]$Snapshot)
    try { $state = Get-SetupFileState -Path $Snapshot.Path } catch { return $false }
    return $state.Length -eq $Snapshot.Length -and $state.LastWriteTimeUtc -eq $Snapshot.LastWriteTimeUtc -and $state.Sha256 -ceq $Snapshot.Sha256
}

# ---- what the module makes of a candidate --------------------------------------------------------------------------------------------------------------------

function Test-SetupWithin {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Folder)
    $prefix = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Folder)) + [IO.Path]::DirectorySeparatorChar
    return $Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-SetupExternalPath {
    <# The files named by the configuration that validating would open and that are outside the package folder or on a share: not opened, shown as findings. #>
    param([Parameter(Mandatory)][hashtable]$Data, [Parameter(Mandatory)][string]$Root)
    $found = [Collections.Generic.List[object]]::new()
    $value = Get-SetupDataValue $Data 'Collection.IdentityMapFile'
    if ($value.Exists -and $value.Value -is [string] -and $value.Value.Trim()) {
        $expanded = [Environment]::ExpandEnvironmentVariables($value.Value.Trim())
        $full = try { if ([IO.Path]::IsPathRooted($expanded)) { [IO.Path]::GetFullPath($expanded) } else { [IO.Path]::GetFullPath((Join-Path $Root $expanded)) } } catch { $expanded }
        if (-not (Test-SetupWithin $full $Root)) { $found.Add([pscustomobject]@{ Key = 'Collection.IdentityMapFile'; Path = (ConvertTo-ExlSafeText $value.Value) }) }
    }
    return $found.ToArray()
}

function Invoke-SetupValidation {
    <#
        The module's own check of a candidate (ConvertTo-ExlSettings, the function that Import-ExlConfiguration calls), on a copy, without opening a file that is outside
        the package folder: the identity map file of such a path is left out of the copy and reported in NotRead. Returns Valid, Errors, Warnings, Settings, NotRead.
    #>
    param([Parameter(Mandatory)][hashtable]$Data, [Parameter(Mandatory)][string]$Root, [string]$Path, [string]$PathsFile)
    $copy = Copy-SetupData $Data
    $external = @(Get-SetupExternalPath -Data $copy -Root $Root)
    if ($external.Count) { Set-SetupDataValue $copy 'Collection.IdentityMapFile' '' }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $arguments = @{ Data = $copy; Root = $Root }
    if ($Path) { $arguments.Path = $Path }
    if ($PathsFile) { $arguments.PathsFile = $PathsFile }
    try {
        $settings = ConvertTo-ExlSettings @arguments
        if ($clock.Elapsed.TotalSeconds -gt $script:SetupValidationSeconds) { return [pscustomobject]@{ Valid = $false; Errors = @('The validation took too long.'); Warnings = @(); Settings = $null; NotRead = $external; TimedOut = $true } }
        return [pscustomobject]@{ Valid = $true; Errors = @(); Warnings = @($settings['Warnings']); Settings = $settings; NotRead = $external; TimedOut = $false }
    }
    catch {
        $lines = @($_.Exception.Message -split "\r?\n" | Where-Object { $_ -match '^\s*- ' } | ForEach-Object { $_ -replace '^\s*- ', '' })
        if (-not $lines.Count) { $lines = @(ConvertTo-ExlSafeText $_.Exception.Message) }
        return [pscustomobject]@{ Valid = $false; Errors = $lines; Warnings = @(); Settings = $null; NotRead = $external; TimedOut = $false }
    }
}

function Get-SetupSettingValue {
    <# The value at a dotted path of validated settings, and whether the path is there. #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Path)
    $cursor = $Settings
    foreach ($segment in $Path.Split('.')) {
        if ($cursor -is [Collections.IDictionary]) {
            if (-not $cursor.Contains($segment)) { return [pscustomobject]@{ Exists = $false; Value = $null } }
            $cursor = $cursor[$segment]
        }
        else { return [pscustomobject]@{ Exists = $false; Value = $null } }
    }
    return [pscustomobject]@{ Exists = $true; Value = $cursor }
}

function Get-SetupSettingsText {
    <# The validated settings as text, for comparing two validations. #>
    param([Parameter(Mandatory)]$Settings)
    $copy = [ordered]@{}
    foreach ($key in $Settings.Keys) { if ($key -notin 'Zone', 'Warnings') { $copy[$key] = $Settings[$key] } }
    return ($copy | ConvertTo-Json -Depth 8 -Compress)
}

function Get-SetupBaseline {
    <# The settings that the module gives a file that sets nothing but one server: what is a default. #>
    param([Parameter(Mandatory)][string]$Root)
    $data = @{ Servers = @(@{ Name = 'SETUPBASELINE' }); Sources = @{}; Noise = @{}; Collection = @{}; Storage = @{}; Report = @{}; Logging = @{} }
    $result = Invoke-SetupValidation -Data $data -Root $Root
    if (-not $result.Valid) { throw (New-SetupError 'BaselineFailed' 'The module does not accept an empty configuration.' -Detail $result.Errors) }
    return $result.Settings
}

function Test-SetupServerKeyKnown {
    <# Whether the module accepts a key in a server block (Functions, Sources): it does when a configuration that sets it validates. #>
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Root)
    $value = switch ($Key) { 'Functions' { @('Transport') } default { @{ HttpProxy = $true } } }
    $data = @{ Servers = @(@{ Name = 'SETUPPROBE'; $Key = $value }); Sources = @{}; Noise = @{}; Collection = @{}; Storage = @{}; Report = @{}; Logging = @{} }
    return (Invoke-SetupValidation -Data $data -Root $Root).Valid
}

# ---- the servers ---------------------------------------------------------------------------------------------------------------------------------------------

$script:SetupServerOwned = 'Name', 'Functions', 'Sources'

function ConvertTo-SetupServerList {
    <# The servers of the operator as the data of the file: only Name, Functions and Sources, each checked as a value; per-server sources are keys of the closed list. #>
    param([Parameter(Mandatory)]$Servers)
    if ($Servers -isnot [Collections.IEnumerable] -or $Servers -is [string] -or $Servers -is [Collections.IDictionary]) { throw (New-SetupError 'ValueRefused' 'Servers must be a list of servers.') }
    $sourceKeys = @(Get-SetupKeyList | Where-Object { $_.Path -like 'Sources.*' })
    $list = [Collections.Generic.List[object]]::new()
    foreach ($server in $Servers) {
        if ($server -isnot [Collections.IDictionary]) { throw (New-SetupError 'ValueRefused' 'A server must be a block of settings.') }
        $entry = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($key in $server.Keys) {
            $name = @($script:SetupServerOwned | Where-Object { [string]::Equals($_, [string]$key, [StringComparison]::OrdinalIgnoreCase) })
            if ($name.Count -ne 1) { throw (New-SetupError 'KeyNotAllowed' "The console does not write this setting of a server: $(ConvertTo-ExlSafeText ([string]$key))") }
            switch ($name[0]) {
                'Name' { $entry['Name'] = ConvertTo-SetupValue 'String' $server[$key] 'Servers[].Name' }
                'Functions' { $entry['Functions'] = ConvertTo-SetupValue 'StringList' $server[$key] 'Servers[].Functions' }
                'Sources' {
                    if ($server[$key] -isnot [Collections.IDictionary]) { throw (New-SetupError 'ValueRefused' 'The sources of a server must be a block of settings.') }
                    $block = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
                    foreach ($sourceKey in $server[$key].Keys) {
                        $row = @($sourceKeys | Where-Object { [string]::Equals($_.Path, "Sources.$sourceKey", [StringComparison]::OrdinalIgnoreCase) })
                        if ($row.Count -ne 1) { throw (New-SetupError 'KeyNotAllowed' "The console does not write this source for a server: $(ConvertTo-ExlSafeText ([string]$sourceKey))") }
                        $block[($row[0].Path.Substring(8))] = ConvertTo-SetupValue $row[0].Kind $server[$key][$sourceKey] "Servers[].Sources.$sourceKey"
                    }
                    $entry['Sources'] = $block
                }
            }
        }
        if (-not $entry.ContainsKey('Name') -or -not $entry['Name'].Trim()) { throw (New-SetupError 'ValueRefused' 'A server needs a name.') }
        $list.Add($entry)
    }
    return , $list.ToArray()
}

function Get-SetupServerTable {
    <# The blocks of the Servers value of the file, in order, as syntax-tree nodes. #>
    param([Parameter(Mandatory)]$Expression)
    $tables = [Collections.Generic.List[object]]::new()
    $visit = $null
    $visit = {
        param($Node)
        if ($Node -is [Management.Automation.Language.HashtableAst]) { $tables.Add($Node) }
        elseif ($Node -is [Management.Automation.Language.ArrayLiteralAst]) { foreach ($element in $Node.Elements) { & $visit $element } }
        elseif ($Node -is [Management.Automation.Language.ParenExpressionAst]) { & $visit $Node.Pipeline.PipelineElements[0].Expression }
        elseif ($Node -is [Management.Automation.Language.ArrayExpressionAst]) {
            foreach ($statement in $Node.SubExpression.Statements) {
                if ($statement -isnot [Management.Automation.Language.PipelineAst] -or $statement.PipelineElements.Count -ne 1 -or $statement.PipelineElements[0] -isnot [Management.Automation.Language.CommandExpressionAst]) {
                    throw (New-SetupError 'UnsupportedShape' 'The list of servers holds something that is not a block: edit it by hand.')
                }
                & $visit $statement.PipelineElements[0].Expression
            }
        }
        else { throw (New-SetupError 'UnsupportedShape' 'The list of servers holds something that is not a block: edit it by hand.') }
    }
    & $visit $Expression
    return , $tables.ToArray()
}

function Get-SetupPairs {
    <# The (key, value text, value node) of every pair of a block of the file; a key that is defined twice or is not a plain name is refused. #>
    param([Parameter(Mandatory)]$Table, [Parameter(Mandatory)][string]$Text)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pair in $Table.KeyValuePairs) {
        if ($pair.Item1 -isnot [Management.Automation.Language.StringConstantExpressionAst]) { throw (New-SetupError 'UnsupportedShape' 'A key of the file is not a name: edit it by hand.') }
        $key = $pair.Item1.Value
        if ($key -cnotmatch '^[A-Za-z][A-Za-z0-9]*$') { throw (New-SetupError 'UnsupportedShape' 'A key of the file is not a plain name: edit it by hand.') }
        if (-not $seen.Add($key)) { throw (New-SetupError 'UnsupportedShape' 'A key is defined twice in a block: edit it by hand.') }
        [pscustomobject]@{ Key = $key; Text = $Text.Substring($pair.Item2.Extent.StartOffset, $pair.Item2.Extent.EndOffset - $pair.Item2.Extent.StartOffset); Pair = $pair }
    }
}

function Resolve-SetupServer {
    <#
        The servers as they are after the change: for each server of the operator, its Name, Functions and Sources as given and every other key of the block of the
        same name in the file as it is (Role and the folder keys, in their order, with their own text). Entries are the data; Texts are the one-line blocks to write.
    #>
    param([Parameter(Mandatory)]$Desired, [Parameter(Mandatory)]$Snapshot)
    $old = $Snapshot.Data['Servers']
    $oldEntries = @(if ($null -ne $old) { if ($old -is [Collections.IDictionary]) { , $old } else { $old } })
    $oldTables = @()
    $rootTable = Get-SetupRootTable $Snapshot.Ast
    $serversPair = Find-SetupPair $rootTable 'Servers'
    if ($null -ne $serversPair) { $oldTables = Get-SetupServerTable (Get-SetupExpression $serversPair) }
    if ($oldTables.Count -ne $oldEntries.Count) { throw (New-SetupError 'UnsupportedShape' 'The list of servers of the file could not be matched with its values.') }
    $used = [Collections.Generic.HashSet[int]]::new()
    $entries = [Collections.Generic.List[object]]::new()
    $texts = [Collections.Generic.List[string]]::new()
    foreach ($server in $Desired) {
        $index = -1
        for ($i = 0; $i -lt $oldEntries.Count; $i++) {
            if (-not $used.Contains($i) -and [string]::Equals([string]$oldEntries[$i]['Name'], $server['Name'], [StringComparison]::OrdinalIgnoreCase)) { $index = $i; break }
        }
        $entry = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        $parts = [Collections.Generic.List[string]]::new()
        $entry['Name'] = $server['Name']
        $parts.Add("Name = $(ConvertTo-SetupQuoted $server['Name'])")
        $done = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$done.Add('Name')
        if ($index -ge 0) {
            [void]$used.Add($index)
            foreach ($pair in @(Get-SetupPairs $oldTables[$index] $Snapshot.Text)) {
                if ($pair.Key -ieq 'Name') { continue }
                if ($pair.Key -in 'Functions', 'Sources') {
                    if ($server.ContainsKey($pair.Key) -and $done.Add($pair.Key)) { $entry[$pair.Key] = $server[$pair.Key]; $parts.Add("$($pair.Key) = $(ConvertTo-SetupLiteral $server[$pair.Key])") }
                    continue
                }
                if ($pair.Text -match '[\r\n]') { throw (New-SetupError 'UnsupportedShape' "The value of $($pair.Key) in a server spans several lines: edit the servers by hand.") }
                [void]$done.Add($pair.Key)
                $entry[$pair.Key] = Copy-SetupData $oldEntries[$index][$pair.Key]
                $parts.Add("$($pair.Key) = $($pair.Text)")
            }
        }
        foreach ($key in 'Functions', 'Sources') {
            if ($server.ContainsKey($key) -and $done.Add($key)) { $entry[$key] = $server[$key]; $parts.Add("$key = $(ConvertTo-SetupLiteral $server[$key])") }
        }
        $entries.Add($entry)
        $texts.Add('@{ ' + ($parts -join '; ') + ' }')
    }
    [pscustomobject]@{ Entries = $entries.ToArray(); Texts = $texts.ToArray() }
}

# ---- the syntax tree -----------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupRootTable {
    <# The one block of settings that the file is made of. #>
    param([Parameter(Mandatory)]$Ast)
    if ($null -ne $Ast.ParamBlock -or $null -ne $Ast.BeginBlock -or $null -ne $Ast.ProcessBlock -or $null -ne $Ast.DynamicParamBlock -or $null -eq $Ast.EndBlock -or $Ast.EndBlock.Statements.Count -ne 1) {
        throw (New-SetupError 'UnsupportedShape' 'The file is not made of one block of settings.')
    }
    $statement = $Ast.EndBlock.Statements[0]
    if ($statement -isnot [Management.Automation.Language.PipelineAst] -or $statement.PipelineElements.Count -ne 1 -or $statement.PipelineElements[0] -isnot [Management.Automation.Language.CommandExpressionAst] -or
        $statement.PipelineElements[0].Expression -isnot [Management.Automation.Language.HashtableAst]) {
        throw (New-SetupError 'UnsupportedShape' 'The file is not made of one block of settings.')
    }
    return $statement.PipelineElements[0].Expression
}

function Find-SetupPair {
    <# The pair of a key in a block of the file, in any letter case, or $null; a key that is defined twice is refused. #>
    param([Parameter(Mandatory)]$Table, [Parameter(Mandatory)][string]$Key)
    $found = $null
    foreach ($pair in $Table.KeyValuePairs) {
        if ($pair.Item1 -is [Management.Automation.Language.StringConstantExpressionAst] -and [string]::Equals($pair.Item1.Value, $Key, [StringComparison]::OrdinalIgnoreCase)) {
            if ($null -ne $found) { throw (New-SetupError 'UnsupportedShape' "A key is defined twice in a block: $Key. Edit the file by hand.") }
            $found = $pair
        }
    }
    return $found
}

function Get-SetupExpression {
    <# The expression that a pair holds as its value. #>
    param([Parameter(Mandatory)]$Pair)
    $statement = $Pair.Item2
    if ($statement -isnot [Management.Automation.Language.PipelineAst] -or $statement.PipelineElements.Count -ne 1 -or $statement.PipelineElements[0] -isnot [Management.Automation.Language.CommandExpressionAst]) {
        throw (New-SetupError 'UnsupportedShape' 'A value of the file is not a plain value: edit the file by hand.')
    }
    return $statement.PipelineElements[0].Expression
}

function Get-SetupLineStart {
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][int]$Offset)
    if ($Offset -le 0) { return 0 }
    return $Text.LastIndexOf("`n", $Offset - 1, [StringComparison]::Ordinal) + 1
}

function Get-SetupIndent {
    <# The white space that starts the line of an offset. #>
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][int]$Offset)
    $start = Get-SetupLineStart $Text $Offset
    $end = $start
    while ($end -lt $Text.Length -and ($Text[$end] -eq ' ' -or $Text[$end] -eq "`t")) { $end++ }
    return $Text.Substring($start, $end - $start)
}

function Format-SetupLeaf {
    <# The text of one pair to add, at an indent; a list of servers is one block per line. #>
    param([Parameter(Mandatory)]$Leaf, [Parameter(Mandatory)][string]$Indent, [Parameter(Mandatory)][string]$NewLine)
    if ($Leaf.Contains('Servers')) {
        $inner = foreach ($text in $Leaf['Servers']) { "$Indent    $text" }
        $value = '@(' + $NewLine + ($inner -join $NewLine) + $NewLine + $Indent + ')'
    }
    else { $value = $Leaf['Text'] }
    $comment = if ($Leaf['Comment']) { " # $($Leaf['Comment'])" } else { '' }
    return "$Indent$($Leaf['Key']) = $value$comment"
}

function Format-SetupNode {
    <# The lines of a node to add: a pair, or a block with its pairs. #>
    param([Parameter(Mandatory)]$Node, [Parameter(Mandatory)][string]$Indent, [Parameter(Mandatory)][string]$NewLine)
    $lines = [Collections.Generic.List[string]]::new()
    foreach ($item in $Node.Items) {
        if ($item.Contains('Block')) {
            $lines.Add("$Indent$($item['Key']) = @{")
            foreach ($line in @(Format-SetupNode $item['Block'] "$Indent    " $NewLine)) { $lines.Add($line) }
            $lines.Add("$Indent}")
        }
        else { $lines.Add((Format-SetupLeaf $item $Indent $NewLine)) }
    }
    return $lines.ToArray()
}

function Format-SetupInline {
    <# The pairs to add to a block that is written on one line. #>
    param([Parameter(Mandatory)]$Node)
    $parts = foreach ($item in $Node.Items) {
        if ($item.Contains('Block')) { "$($item['Key']) = @{ $(Format-SetupInline $item['Block']) }" }
        elseif ($item.Contains('Servers')) { "$($item['Key']) = @($($item['Servers'] -join ', '))" }
        else { "$($item['Key']) = $($item['Text'])" }
    }
    return ($parts -join '; ')
}

function Add-SetupInsertion {
    <# Records that a key (with its value, a pair or a path of blocks) is to be added to a block of the file. #>
    param([Parameter(Mandatory)]$Pending, [Parameter(Mandatory)]$Table, [Parameter(Mandatory)][string[]]$Segments, [Parameter(Mandatory)]$Leaf)
    $id = $Table.Extent.StartOffset
    if (-not $Pending.ContainsKey($id)) { $Pending[$id] = [pscustomobject]@{ Table = $Table; Node = [pscustomobject]@{ Items = [Collections.Generic.List[object]]::new() } } }
    $node = $Pending[$id].Node
    for ($i = 0; $i -lt $Segments.Count - 1; $i++) {
        $existing = @($node.Items | Where-Object { $_.Contains('Block') -and $_['Key'] -ieq $Segments[$i] })
        if ($existing.Count) { $node = $existing[0]['Block'] }
        else {
            $block = [pscustomobject]@{ Items = [Collections.Generic.List[object]]::new() }
            $node.Items.Add(@{ Key = $Segments[$i]; Block = $block })
            $node = $block
        }
    }
    $Leaf['Key'] = $Segments[-1]
    $node.Items.Add($Leaf)
}

function Get-SetupInsertEdit {
    <# The edit that adds the pending pairs to a block of the file: lines before its closing brace, or pairs after its last one when it is on one line. #>
    param([Parameter(Mandatory)]$Text, [Parameter(Mandatory)]$Table, [Parameter(Mandatory)]$Node, [Parameter(Mandatory)][string]$NewLine)
    $open = $Table.Extent.StartOffset
    $close = $Table.Extent.EndOffset - 1
    $inside = $Text.Substring($open, $close - $open)
    if ($inside.IndexOfAny([char[]]"`r`n") -lt 0) {
        if ($Table.KeyValuePairs.Count -eq 0) { return @{ Start = $open + 2; End = $close; Text = ' ' + (Format-SetupInline $Node) + ' ' } }
        $at = $Table.KeyValuePairs[$Table.KeyValuePairs.Count - 1].Item2.Extent.EndOffset
        return @{ Start = $at; End = $at; Text = '; ' + (Format-SetupInline $Node) }
    }
    $closeLine = Get-SetupLineStart $Text $close
    $before = $Text.Substring($closeLine, $close - $closeLine)
    $closeIndent = Get-SetupIndent $Text $close
    $indent = if ($Table.KeyValuePairs.Count) { Get-SetupIndent $Text $Table.KeyValuePairs[$Table.KeyValuePairs.Count - 1].Item1.Extent.StartOffset } else { $closeIndent + '    ' }
    $lines = @(Format-SetupNode $Node $indent $NewLine)
    if ($before.Trim().Length -eq 0) { return @{ Start = $closeLine; End = $closeLine; Text = (($lines | ForEach-Object { $_ + $NewLine }) -join '') } }
    return @{ Start = $close; End = $close; Text = $NewLine + ($lines -join $NewLine) + $NewLine + $closeIndent }
}

function Update-SetupText {
    <# The text with its edits applied (sorted, not overlapping). #>
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)]$Edits)
    $sorted = @($Edits | Sort-Object { $_.Start }, { $_.End })
    for ($i = 1; $i -lt $sorted.Count; $i++) { if ($sorted[$i].Start -lt $sorted[$i - 1].End) { throw (New-SetupError 'UnsupportedShape' 'Two changes touch the same place of the file.') } }
    $builder = [Text.StringBuilder]::new($Text.Length + 256)
    $cursor = 0
    foreach ($edit in $sorted) {
        [void]$builder.Append($Text, $cursor, $edit.Start - $cursor)
        [void]$builder.Append($edit.Text)
        $cursor = $edit.End
    }
    [void]$builder.Append($Text, $cursor, $Text.Length - $cursor)
    return $builder.ToString()
}

# ---- the patch -----------------------------------------------------------------------------------------------------------------------------------------------

function Get-SetupPatch {
    <#
        The file with the changes of the operator, checked and not written. Changes: a dotted path of the closed list to its value ('Storage.RetentionDays' = 90,
        'Servers' = the whole list of servers). Returns Bytes and Text of the new file, Applied (path, action: Updated, Added or Rewritten), Skipped (a key that is
        not in the file and would only repeat its default is not added), Unchanged, Expected (the data that the new file must give back), Settings, Warnings,
        NotRead (named files outside the package folder, not opened). Throws KeyNotAllowed, KeyNotValidated, ValueRefused, UnsupportedShape or CandidateInvalid.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Snapshot, [Parameter(Mandatory)][hashtable]$Changes, [Parameter(Mandatory)][string]$Root, [string]$PathsFile)
    $text = $Snapshot.Text
    $newLine = $Snapshot.NewLine
    $baseline = Get-SetupBaseline -Root $Root

    # 1. The keys and the values: only the closed list, each value checked as a value.
    $order = @(Get-SetupKeyList | ForEach-Object Path)
    $asked = @(foreach ($key in $Changes.Keys) { $row = Resolve-SetupKey ([string]$key); [pscustomobject]@{ Key = $key; Row = $row; Rank = [array]::IndexOf($order, $row.Path) } }) | Sort-Object Rank
    $wanted = [ordered]@{}
    foreach ($item in $asked) {
        $row = $item.Row
        if ($wanted.Contains($row.Path)) { throw (New-SetupError 'KeyNotAllowed' "A setting is changed twice: $($row.Path).") }
        if ($row.Kind -eq 'Servers') { $wanted[$row.Path] = [pscustomobject]@{ Row = $row; Value = (ConvertTo-SetupServerList $Changes[$item.Key]) } }
        else { $wanted[$row.Path] = [pscustomobject]@{ Row = $row; Value = (ConvertTo-SetupValue $row.Kind $Changes[$item.Key] $row.Path) } }
    }
    # A key that the module does not know is refused until it does.
    foreach ($path in @($wanted.Keys)) {
        $row = $wanted[$path].Row
        if ($row.Kind -eq 'Servers') {
            foreach ($server in $wanted[$path].Value) {
                foreach ($serverKey in 'Functions', 'Sources') {
                    if ($server.ContainsKey($serverKey) -and -not (Test-SetupServerKeyKnown -Key $serverKey -Root $Root)) {
                        throw (New-SetupError 'KeyNotValidated' "This version of the module does not know Servers[].$serverKey yet: the console does not write it.")
                    }
                }
            }
        }
        elseif (-not (Get-SetupSettingValue $baseline $path).Exists) { throw (New-SetupError 'KeyNotValidated' "This version of the module does not know $path yet: the console does not write it.") }
    }

    # 2. The candidate: the data of the file with every change, checked by the module.
    $candidate = Copy-SetupData $Snapshot.Data
    $resolved = $null
    foreach ($path in $wanted.Keys) {
        if ($wanted[$path].Row.Kind -eq 'Servers') { $resolved = Resolve-SetupServer -Desired $wanted[$path].Value -Snapshot $Snapshot; $candidate['Servers'] = [object[]]$resolved.Entries }
        else { Set-SetupDataValue $candidate $path $wanted[$path].Value }
    }
    $check = Invoke-SetupValidation -Data $candidate -Root $Root -Path $Snapshot.Path -PathsFile $PathsFile
    if (-not $check.Valid) { throw (New-SetupError 'CandidateInvalid' 'The module refuses these settings.' -Detail $check.Errors) }

    # 3. What is written: a key of a list of choices as the module spells it; a key that is not in the file and would only repeat its default is not added.
    $applied = [Collections.Generic.List[object]]::new()
    $skipped = [Collections.Generic.List[string]]::new()
    $unchanged = [Collections.Generic.List[string]]::new()
    $actions = [ordered]@{}
    foreach ($path in $wanted.Keys) {
        $row = $wanted[$path].Row
        $value = $wanted[$path].Value
        if ($row.Kind -eq 'Servers') {
            if (Test-SetupSame @($Snapshot.Data['Servers']) @($resolved.Entries)) { $unchanged.Add($path) } else { $actions[$path] = 'Rewritten' }
            continue
        }
        if ($row.Kind -eq 'Choice') {
            $spelled = Get-SetupSettingValue $check.Settings $path
            if ($spelled.Exists -and $spelled.Value -is [string] -and [string]::Equals($spelled.Value, $value, [StringComparison]::OrdinalIgnoreCase)) { $value = $spelled.Value; $wanted[$path].Value = $value }
        }
        $current = Get-SetupDataValue $Snapshot.Data $path
        if ($current.Exists -and (Test-SetupSame $current.Value $value)) { $unchanged.Add($path); continue }
        if ($current.Exists) { $actions[$path] = 'Updated'; continue }
        $default = Get-SetupSettingValue $baseline $path
        $isDefault = $default.Exists -and (Test-SetupSame $default.Value (Get-SetupSettingValue $check.Settings $path).Value)
        if ($isDefault) {
            $without = Copy-SetupData $candidate
            $segments = $path.Split('.')
            $parent = $without
            foreach ($segment in $segments[0..($segments.Count - 2)]) { $parent = $parent[$segment] }
            [void]$parent.Remove($segments[-1])
            $alone = Invoke-SetupValidation -Data $without -Root $Root -Path $Snapshot.Path -PathsFile $PathsFile
            if ($alone.Valid -and (Get-SetupSettingsText $alone.Settings) -ceq (Get-SetupSettingsText $check.Settings)) { $skipped.Add($path); continue }
        }
        $actions[$path] = 'Added'
    }
    # The servers: a block that only repeats the default (no Functions, no Sources) is not written either.
    if ($actions.Contains('Servers') -or $unchanged.Contains('Servers')) {
        foreach ($server in $wanted['Servers'].Value) {
            foreach ($serverKey in 'Functions', 'Sources') {
                if (-not $server.ContainsKey($serverKey)) { continue }
                $had = @($Snapshot.Data['Servers'] | Where-Object { [string]::Equals([string]$_['Name'], $server['Name'], [StringComparison]::OrdinalIgnoreCase) -and $_.ContainsKey($serverKey) }).Count
                if ($had) { continue }
                $trial = [Collections.Generic.List[object]]::new()
                foreach ($other in $wanted['Servers'].Value) {
                    $copy = [hashtable]::new($other, [StringComparer]::OrdinalIgnoreCase)
                    if ([object]::ReferenceEquals($other, $server)) { [void]$copy.Remove($serverKey) }
                    $trial.Add($copy)
                }
                $again = Resolve-SetupServer -Desired $trial -Snapshot $Snapshot
                $alternative = Copy-SetupData $candidate
                $alternative['Servers'] = [object[]]$again.Entries
                $alone = Invoke-SetupValidation -Data $alternative -Root $Root -Path $Snapshot.Path -PathsFile $PathsFile
                if ($alone.Valid -and (Get-SetupSettingsText $alone.Settings) -ceq (Get-SetupSettingsText $check.Settings)) { [void]$server.Remove($serverKey) }
            }
        }
        $resolved = Resolve-SetupServer -Desired $wanted['Servers'].Value -Snapshot $Snapshot
        if (Test-SetupSame @($Snapshot.Data['Servers']) @($resolved.Entries)) { [void]$actions.Remove('Servers'); if (-not $unchanged.Contains('Servers')) { $unchanged.Add('Servers') } }
        elseif (-not $actions.Contains('Servers')) { $actions['Servers'] = 'Rewritten' }
    }

    # 4. The text: the extent of each value that changed, one line for each key that is added.
    $expected = Copy-SetupData $Snapshot.Data
    $edits = [Collections.Generic.List[object]]::new()
    $pending = @{}
    $rootTable = Get-SetupRootTable $Snapshot.Ast
    foreach ($path in $actions.Keys) {
        $row = $wanted[$path].Row
        $segments = $path.Split('.')
        $table = $rootTable
        $pair = $null
        $depth = 0
        for (; $depth -lt $segments.Count; $depth++) {
            $pair = Find-SetupPair $table $segments[$depth]
            if ($null -eq $pair) { break }
            if ($depth -lt $segments.Count - 1) {
                $inner = Get-SetupExpression $pair
                if ($inner -isnot [Management.Automation.Language.HashtableAst]) { throw (New-SetupError 'UnsupportedShape' "$($segments[$depth]) is not a block of settings: edit the file by hand.") }
                $table = $inner
            }
        }
        if ($row.Kind -eq 'Servers') {
            $literal = @{ Servers = $resolved.Texts; Comment = '' }
            $expected['Servers'] = [object[]]$resolved.Entries
        }
        else {
            $literal = @{ Text = (ConvertTo-SetupLiteral $wanted[$path].Value); Comment = $row.Comment }
            Set-SetupDataValue $expected $path $wanted[$path].Value
        }
        if ($null -ne $pair) {
            $extent = $pair.Item2.Extent
            if ($row.Kind -eq 'Servers') {
                $keyIndent = Get-SetupIndent $text $pair.Item1.Extent.StartOffset
                $inner = foreach ($entryText in $resolved.Texts) { "$keyIndent    $entryText" }
                $replacement = '@(' + $newLine + ($inner -join $newLine) + $newLine + $keyIndent + ')'
            }
            else { $replacement = $literal.Text }
            $edits.Add(@{ Start = $extent.StartOffset; End = $extent.EndOffset; Text = $replacement })
        }
        else { Add-SetupInsertion -Pending $pending -Table $table -Segments $segments[$depth..($segments.Count - 1)] -Leaf $literal }
    }
    foreach ($id in $pending.Keys) { $edits.Add((Get-SetupInsertEdit -Text $text -Table $pending[$id].Table -Node $pending[$id].Node -NewLine $newLine)) }

    $newText = if ($edits.Count) { Update-SetupText -Text $text -Edits $edits } else { $text }
    $body = $Snapshot.Encoding.GetBytes($newText)
    $newBytes = [byte[]]::new($Snapshot.Preamble.Length + $body.Length)
    [Array]::Copy($Snapshot.Preamble, 0, $newBytes, 0, $Snapshot.Preamble.Length)
    [Array]::Copy($body, 0, $newBytes, $Snapshot.Preamble.Length, $body.Length)
    foreach ($path in $actions.Keys) { $applied.Add([pscustomobject]@{ Path = $path; Action = $actions[$path] }) }
    [pscustomobject]@{
        Text = $newText; Bytes = $newBytes; Applied = $applied.ToArray(); Skipped = $skipped.ToArray(); Unchanged = $unchanged.ToArray(); Expected = $expected
        Settings = $check.Settings; Warnings = $check.Warnings; NotRead = $check.NotRead
    }
}

# ---- one console at a time, the work file and the backups ----------------------------------------------------------------------------------------------------

function Enter-SetupLock {
    <# The lock of the package folder: one console at a time may write its configuration (a named mutex, nothing is written to disk). Returns the lock; Exit-SetupLock releases it. #>
    param([Parameter(Mandatory)][string]$Root)
    $key = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root)).ToUpperInvariant()
    $name = 'Global\ExchangeLogReport.Setup.' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($key))).Substring(0, 32)
    $mutex = [Threading.Mutex]::new($false, $name)
    $taken = $false
    try { $taken = $mutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $taken = $true }
    if (-not $taken) { $mutex.Dispose(); throw (New-SetupError 'ConsoleBusy' 'Another setup console is working on this package folder.') }
    return $mutex
}

function Exit-SetupLock {
    param($Lock)
    if ($null -eq $Lock) { return }
    try { $Lock.ReleaseMutex() } catch { }
    $Lock.Dispose()
}

function Get-SetupWorkFile {
    <# The work files of a save left in a folder (a process that was stopped): the exact name only. #>
    param([Parameter(Mandatory)][string]$Directory)
    @(Get-ChildItem -LiteralPath $Directory -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -cmatch ('^' + [regex]::Escape($script:SetupWorkPrefix) + '[0-9a-f]{32}\.tmp$') })
}

function Clear-SetupLeftover {
    <# Removes the work files that a stopped save left in the folder of the configuration, and the backups beyond the ten that are kept. Called with the lock held. Returns how many files were removed. #>
    param([Parameter(Mandatory)][string]$Directory)
    $removed = 0
    foreach ($file in Get-SetupWorkFile $Directory) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        try { [IO.File]::Delete($file.FullName); $removed++ } catch { }
    }
    return $removed + (Remove-SetupOldBackup -Directory $Directory)
}

function Get-SetupBackupFile {
    <# The backups of the configuration in config\backup, the newest first. #>
    param([Parameter(Mandatory)][string]$Directory)
    $folder = Join-Path $Directory 'backup'
    if (-not [IO.Directory]::Exists($folder)) { return @() }
    $pattern = '^' + [regex]::Escape($script:SetupBackupName) + '\.(?<stamp>[0-9]{8}T[0-9]{6}Z)(?:-(?<n>[0-9]{2}))?\.psd1$'
    $files = foreach ($file in Get-ChildItem -LiteralPath $folder -Force -File -ErrorAction SilentlyContinue) {
        $match = [regex]::Match($file.Name, $pattern, [Text.RegularExpressions.RegexOptions]::None)
        if ($match.Success) { [pscustomobject]@{ File = $file; Order = $match.Groups['stamp'].Value + '-' + $(if ($match.Groups['n'].Success) { $match.Groups['n'].Value } else { '00' }) } }
    }
    return @($files | Sort-Object Order -Descending | ForEach-Object File)
}

function Remove-SetupOldBackup {
    <# Keeps the newest backups (ten) and removes the others. Returns how many were removed. #>
    param([Parameter(Mandatory)][string]$Directory, [int]$Keep = $script:SetupBackupKeep)
    $removed = 0
    $files = @(Get-SetupBackupFile $Directory)
    for ($i = $Keep; $i -lt $files.Count; $i++) {
        if ($files[$i].Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        try { [IO.File]::Delete($files[$i].FullName); $removed++ } catch { }
    }
    return $removed
}

function New-SetupBackup {
    <# The copy of the file as it is, first of all: in config\backup, created with the permissions of config, with a name that cannot be taken (CreateNew). #>
    param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][byte[]]$Bytes)
    $folder = Join-Path $Directory 'backup'
    Assert-SetupNotReparse $folder 'The backup folder'
    if ([IO.File]::Exists($folder)) { throw (New-SetupError 'BackupFailed' 'The backup folder is a file.') }
    try { [void][IO.Directory]::CreateDirectory($folder) } catch { throw (New-SetupError 'BackupFailed' "The backup folder cannot be created (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) }
    Assert-SetupNotReparse $folder 'The backup folder'
    $stamp = [DateTime]::UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $first = 0
    $sameStamp = '^' + [regex]::Escape($script:SetupBackupName) + '\.' + $stamp + '(?:-(?<n>[0-9]{2}))?\.psd1$'
    foreach ($existing in Get-ChildItem -LiteralPath $folder -Force -File -ErrorAction SilentlyContinue) {
        $match = [regex]::Match($existing.Name, $sameStamp, [Text.RegularExpressions.RegexOptions]::None)
        if (-not $match.Success) { continue }
        $taken = if ($match.Groups['n'].Success) { [int]::Parse($match.Groups['n'].Value, [Globalization.CultureInfo]::InvariantCulture) } else { 0 }
        if ($taken + 1 -gt $first) { $first = $taken + 1 }
    }
    for ($number = $first; $number -lt 100; $number++) {
        $name = if ($number -eq 0) { "$($script:SetupBackupName).$stamp.psd1" } else { "$($script:SetupBackupName).$stamp-$($number.ToString('00', [Globalization.CultureInfo]::InvariantCulture)).psd1" }
        $path = Join-Path $folder $name
        try { $stream = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None) }
        catch [IO.IOException] { if ([IO.File]::Exists($path)) { continue } else { throw (New-SetupError 'BackupFailed' "The backup cannot be written (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) } }
        try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        Assert-SetupNotReparse $path 'The backup'
        return $path
    }
    throw (New-SetupError 'BackupFailed' 'No free name for the backup.')
}

function New-SetupWorkFile {
    <# The new content in a file created next to the configuration (CreateNew: never an existing file, never a link), flushed to disk. #>
    param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][byte[]]$Bytes)
    $path = Join-Path $Directory ($script:SetupWorkPrefix + [guid]::NewGuid().ToString('N') + '.tmp')
    try { $stream = [IO.FileStream]::new($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None) }
    catch { throw (New-SetupError 'WriteFailed' "The work file cannot be created (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) }
    try {
        try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) }
        catch { throw (New-SetupError 'WriteFailed' "The work file cannot be written (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) }
    }
    finally { $stream.Dispose() }
    Assert-SetupNotReparse $path 'The work file'
    return $path
}

function Remove-SetupFile {
    param([string]$Path)
    if ($Path -and [IO.File]::Exists($Path)) { try { [IO.File]::Delete($Path) } catch { } }
}

function Invoke-SetupReplace {
    <# File.Replace of a work file over the configuration file, through the bounded retry of the module (a reader that holds the file for a moment: sharing violation or access denied, at most seven times over about 1.6 seconds). #>
    param([Parameter(Mandatory)][string]$Work, [Parameter(Mandatory)][string]$Path)
    & (Get-SetupModule) {
        param([string]$Work, [string]$Path)
        Invoke-ExlWorkStep ({ [IO.File]::Replace($Work, $Path, [NullString]::Value) }.GetNewClosure())
    } $Work $Path
}

function Restore-SetupFile {
    <# Puts the previous bytes back in one step (a work file and File.Replace): the file is the old one or the new one, never a mix. #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes)
    $work = New-SetupWorkFile -Directory ([IO.Path]::GetDirectoryName($Path)) -Bytes $Bytes
    try { Invoke-SetupReplace -Work $work -Path $Path }
    finally { Remove-SetupFile $work }
}

# ---- saving --------------------------------------------------------------------------------------------------------------------------------------------------

function Save-SetupConfig {
    <#
        Writes the changes of the operator to the configuration file. In order: the lock of the package folder; the patch, checked by the module; the file compared
        with the one that was opened (length, last write time, SHA-256); the backup; the new content in a work file, flushed, read back and compared with what
        must be there; the file compared again; File.Replace; Import-ExlConfiguration on the result (the previous file is put back when it refuses it); the oldest
        backups removed; one event and one line in the execution log. Returns Saved, Applied, Skipped, BackupPath, Warnings and the Snapshot of the new file.
        It refuses by itself what Test-SetupSaveAllowed refuses (SaveNotAllowed): first of all, and again just before the replace, so that no window has to call the check first.
        Nothing is written when nothing changes. Throws FileChanged (nothing written) when the file was edited meanwhile: Merge-SetupChange takes it from there.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Snapshot, [Parameter(Mandatory)][hashtable]$Changes, [Parameter(Mandatory)][string]$Root, [string]$PathsFile)
    $lock = Enter-SetupLock -Root $Root
    $backupPath = $null
    $workPath = $null
    $replaced = $false
    try {
        Assert-SetupSaveAllowed -Root $Root
        $directory = $Snapshot.Directory
        Assert-SetupNotReparse $directory 'The configuration folder'
        [void](Clear-SetupLeftover -Directory $directory)
        if (-not $PathsFile) { $PathsFile = Join-Path $directory 'ExchangeLogReport.paths.psd1' }
        $patch = Get-SetupPatch -Snapshot $Snapshot -Changes $Changes -Root $Root -PathsFile $PathsFile
        if (-not $patch.Applied.Count) { return [pscustomobject]@{ Saved = $false; Applied = @(); Skipped = $patch.Skipped; BackupPath = $null; Warnings = $patch.Warnings; Snapshot = $Snapshot } }
        if ($patch.Bytes.Length -gt $script:SetupConfigMaxBytes) { throw (New-SetupError 'TooLarge' 'The new configuration file would be larger than 1 MB.') }
        if (-not (Test-SetupSnapshotCurrent $Snapshot)) { throw (New-SetupError 'FileChanged' 'The configuration file was changed since it was opened. Nothing was written.') }

        $backupPath = New-SetupBackup -Directory $directory -Bytes $Snapshot.Bytes
        Invoke-SetupStep 'BackupWritten'
        $workPath = New-SetupWorkFile -Directory $directory -Bytes $patch.Bytes
        Invoke-SetupStep 'WorkFileWritten'
        $back = Open-SetupConfig -Path $workPath
        $expectedData = Copy-SetupData $patch.Expected; $backData = Copy-SetupData $back.Data
        foreach ($data in $expectedData, $backData) { if ($data.ContainsKey('Servers')) { $data['Servers'] = [object[]]@($data['Servers']) } }
        $differences = @(Compare-SetupData $expectedData $backData)
        if ($differences.Count -or $back.Sha256 -cne [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($patch.Bytes))) {
            throw (New-SetupError 'ReadBackMismatch' 'The file that was written is not the one that was meant. Nothing was changed.' -Detail @($differences | Select-Object -First 20))
        }
        Invoke-SetupStep 'WorkFileChecked'
        if (-not (Test-SetupSnapshotCurrent $Snapshot)) { throw (New-SetupError 'FileChanged' 'The configuration file was changed since it was opened. Nothing was written.') }
        Invoke-SetupStep 'BeforeReplace'
        Assert-SetupSaveAllowed -Root $Root
        try { Invoke-SetupReplace -Work $workPath -Path $Snapshot.Path }
        catch { throw (New-SetupError 'WriteFailed' "The configuration file cannot be replaced (Windows error $(Get-SetupWindowsError $_.Exception))." -Inner $_.Exception) }
        $replaced = $true
        $workPath = $null
        Invoke-SetupStep 'Replaced'

        try {
            $final = Get-SetupFileState -Path $Snapshot.Path
            if ($final.Sha256 -cne [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($patch.Bytes))) { throw (New-SetupError 'PostCheckFailed' 'The file in place is not the one that was written.') }
            if ($patch.NotRead.Count) {
                $read = Import-PowerShellDataFile -LiteralPath $Snapshot.Path -ErrorAction Stop
                $verdict = Invoke-SetupValidation -Data $read -Root $Root -Path $Snapshot.Path -PathsFile $PathsFile
                if (-not $verdict.Valid) { throw (New-SetupError 'PostCheckFailed' 'The module refuses the file that was written.' -Detail $verdict.Errors) }
            }
            else { [void](Import-ExlConfiguration -Path $Snapshot.Path -Root $Root) }
        }
        catch {
            $failure = $_
            try { Restore-SetupFile -Path $Snapshot.Path -Bytes $Snapshot.Bytes }
            catch { throw (New-SetupError 'RollbackFailed' "The file that was written is refused and the previous one could not be put back. The previous file is the backup $backupPath." -Inner $_.Exception) }
            $replaced = $false
            if ($failure.Exception.Data.Contains('Code')) { throw (New-SetupError 'PostCheckFailed' 'The module refuses the file that was written; the previous file was put back.' -Detail @($failure.Exception.Data['Detail']) -Inner $failure.Exception) }
            throw (New-SetupError 'PostCheckFailed' 'The module refuses the file that was written; the previous file was put back.' -Detail @(ConvertTo-ExlSafeText $failure.Exception.Message) -Inner $failure.Exception)
        }
        Invoke-SetupStep 'PostChecked'
        [void](Remove-SetupOldBackup -Directory $directory)
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $summary = "Configuration saved from the setup console by ${sid}: $($patch.Applied.Count) setting(s) changed. Backup: $backupPath"
        Write-ExlLog 'INFO' $summary
        Write-ExlEvent 3005 Information $summary
        return [pscustomobject]@{ Saved = $true; Applied = $patch.Applied; Skipped = $patch.Skipped; BackupPath = $backupPath; Warnings = $patch.Warnings; Snapshot = (Open-SetupConfig -Path $Snapshot.Path) }
    }
    catch {
        Remove-SetupFile $workPath
        if (-not $replaced -and $backupPath) { Remove-SetupFile $backupPath }
        throw
    }
    finally { Exit-SetupLock $lock }
}

# ---- the file was edited meanwhile ---------------------------------------------------------------------------------------------------------------------------

function Get-SetupServerView {
    <# The servers of some data as blocks of what the console owns (Name, Functions, Sources), by name. #>
    param($Data)
    $view = [ordered]@{}
    if ($null -eq $Data -or -not $Data.Contains('Servers')) { return $view }
    foreach ($server in @($Data['Servers'])) {
        if ($server -isnot [Collections.IDictionary] -or -not $server.Contains('Name')) { continue }
        $entry = [hashtable]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($key in $script:SetupServerOwned) { if ($server.Contains($key)) { $entry[$key] = Copy-SetupData $server[$key] } }
        $view[([string]$server['Name']).ToUpperInvariant()] = $entry
    }
    return $view
}

function Merge-SetupChange {
    <#
        The changes of the operator, made against the file as it was opened (Base), applied to the file as it is now (Current): a three-way merge by setting.
        A setting that was not changed on disk is applied; one that is already what the operator wants is already applied; one changed on disk to something else is a
        collision, shown with the three values, and the operator chooses with Resolution (path to 'Ours' or 'Theirs'). The servers are merged by name.
        Returns Changes (give them to Save-SetupConfig with the Current snapshot), Collisions, AlreadyApplied, DiskChanges (every setting that differs on disk) and
        Unresolved (collisions without a choice: Save only when there is none).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Base, [Parameter(Mandatory)]$Current, [Parameter(Mandatory)][hashtable]$Pending, [hashtable]$Resolution = @{})
    $changes = [ordered]@{}
    $collisions = [Collections.Generic.List[object]]::new()
    $already = [Collections.Generic.List[string]]::new()
    $unresolved = [Collections.Generic.List[string]]::new()
    $choice = { param([string]$Path) foreach ($key in $Resolution.Keys) { if ([string]::Equals([string]$key, $Path, [StringComparison]::OrdinalIgnoreCase)) { return [string]$Resolution[$key] } } }
    $conflict = {
        param([string]$Path, $Ours, $Theirs, $BaseValue)
        $collisions.Add([pscustomobject]@{ Path = $Path; Base = $BaseValue; Theirs = $Theirs; Ours = $Ours })
        $picked = & $choice $Path
        if ($picked -ieq 'Ours') { return 'Ours' }
        if ($picked -ieq 'Theirs') { return 'Theirs' }
        $unresolved.Add($Path)
        return $null
    }
    foreach ($key in $Pending.Keys) {
        $row = Resolve-SetupKey ([string]$key)
        if ($row.Kind -ne 'Servers') {
            $ours = ConvertTo-SetupValue $row.Kind $Pending[$key] $row.Path
            $b = Get-SetupDataValue $Base.Data $row.Path
            $t = Get-SetupDataValue $Current.Data $row.Path
            $sameTheirsBase = ($b.Exists -eq $t.Exists) -and (-not $b.Exists -or (Test-SetupSame $b.Value $t.Value))
            if ($sameTheirsBase) { $changes[$row.Path] = $ours; continue }
            if ($t.Exists -and (Test-SetupSame $t.Value $ours)) { $already.Add($row.Path); continue }
            if ((& $conflict $row.Path $ours $t.Value $b.Value) -eq 'Ours') { $changes[$row.Path] = $ours }
            continue
        }
        $oursList = ConvertTo-SetupServerList $Pending[$key]
        $ours = [ordered]@{}
        foreach ($entry in $oursList) { $ours[([string]$entry['Name']).ToUpperInvariant()] = $entry }
        $was = Get-SetupServerView $Base.Data
        $theirs = Get-SetupServerView $Current.Data
        $result = [ordered]@{}
        foreach ($name in $theirs.Keys) { $result[$name] = $theirs[$name] }
        $same = { param($a, $b) Test-SetupSame $a $b }
        $names = [Collections.Generic.List[string]]::new()
        foreach ($name in $was.Keys) { $names.Add($name) }
        foreach ($name in $ours.Keys) { if (-not $names.Contains($name)) { $names.Add($name) } }
        foreach ($name in $names) {
            $label = "Servers[$name]"
            $inBase = $was.Contains($name); $inOurs = $ours.Contains($name); $inTheirs = $theirs.Contains($name)
            if ($inBase -and -not $inOurs) {
                if (-not $inTheirs) { $already.Add($label) }
                elseif (& $same $theirs[$name] $was[$name]) { [void]$result.Remove($name) }
                elseif ((& $conflict $label $null $theirs[$name] $was[$name]) -eq 'Ours') { [void]$result.Remove($name) }
            }
            elseif ($inBase -and $inOurs) {
                if (& $same $ours[$name] $was[$name]) { continue }
                if (-not $inTheirs) { if ((& $conflict $label $ours[$name] $null $was[$name]) -eq 'Ours') { $result[$name] = $ours[$name] } }
                elseif (& $same $theirs[$name] $was[$name]) { $result[$name] = $ours[$name] }
                elseif (& $same $theirs[$name] $ours[$name]) { $already.Add($label) }
                elseif ((& $conflict $label $ours[$name] $theirs[$name] $was[$name]) -eq 'Ours') { $result[$name] = $ours[$name] }
            }
            elseif ($inOurs) {
                if (-not $inTheirs) { $result[$name] = $ours[$name] }
                elseif (& $same $theirs[$name] $ours[$name]) { $already.Add($label) }
                elseif ((& $conflict $label $ours[$name] $theirs[$name] $null) -eq 'Ours') { $result[$name] = $ours[$name] }
            }
        }
        if (-not (& $same @($result.Values) @($theirs.Values))) { $changes['Servers'] = [object[]]@($result.Values) }
    }
    $disk = [Collections.Generic.List[string]]::new()
    foreach ($path in @(Compare-SetupData $Base.Data $Current.Data)) { $disk.Add($path) }
    [pscustomobject]@{ Changes = $changes; Collisions = $collisions.ToArray(); AlreadyApplied = $already.ToArray(); DiskChanges = $disk.ToArray(); Unresolved = $unresolved.ToArray() }
}

# ---- the folder must be safe to save into --------------------------------------------------------------------------------------------------------------------

function Get-SetupFolderFinding {
    <#
        The accounts that are not administrators and can change the package folder, config or config\backup (when it exists), compared by security identifier: the
        local administrators, SYSTEM and TrustedInstaller are the only writers that are expected. CREATOR OWNER is not counted (it gives rights only to whoever creates
        a file, and nobody else can create one here). The built-in administrator and Domain Admins are counted unless they belong to the domain of the account that runs
        the console (or this computer, for a local account); Enterprise Admins are always counted. Empty when the folders are safe. A folder that cannot be read is a
        finding of its own, with an empty Sid.
    #>
    param([Parameter(Mandatory)][string]$Root)
    $rootPath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Root))
    $domain = [Security.Principal.WindowsIdentity]::GetCurrent().User.AccountDomainSid
    $domains = if ($null -ne $domain) { @($domain.Value) } else { @() }
    foreach ($folder in $rootPath, (Join-Path $rootPath 'config'), (Join-Path $rootPath 'config\backup')) {
        try {
            & (Get-SetupModule) { param($Path, $Domains) Get-ExlFolderWriters -Path $Path -TrustedSid @('S-1-5-18', 'S-1-5-32-544', $script:TrustedInstallerSid, 'S-1-3-0') -AdministratorDomainSid $Domains } $folder $domains
        }
        catch {
            $missing = $false
            for ($exception = $_.Exception; $null -ne $exception; $exception = $exception.InnerException) { if ($exception -is [IO.DirectoryNotFoundException] -or $exception -is [IO.FileNotFoundException]) { $missing = $true } }
            if (-not ($missing -and $folder.EndsWith('\backup', [StringComparison]::OrdinalIgnoreCase))) { [pscustomobject]@{ Sid = ''; Path = $folder; Rights = 'unreadable' } }
        }
    }
}

function Test-SetupSaveAllowed {
    <# Whether the console may save here: it runs elevated and nobody but the administrators, SYSTEM and TrustedInstaller can change the folders. Returns Allowed and the reasons. #>
    param([Parameter(Mandatory)][string]$Root, [Nullable[bool]]$Elevated)
    if ($null -eq $Elevated) { $Elevated = & (Get-SetupModule) { Test-ExlElevated } }
    $reasons = [Collections.Generic.List[string]]::new()
    if (-not $Elevated) { $reasons.Add('NotElevated') }
    $findings = @(Get-SetupFolderFinding -Root $Root)
    if ($findings.Count) { $reasons.Add('WritableFolder') }
    [pscustomobject]@{ Allowed = ($reasons.Count -eq 0); Reasons = $reasons.ToArray(); Findings = $findings }
}

function Assert-SetupSaveAllowed {
    <# Throws SaveNotAllowed when Test-SetupSaveAllowed says no: the reasons and the accounts that can write are in the Detail of the error. Nothing is written by it. #>
    param([Parameter(Mandatory)][string]$Root)
    $verdict = Test-SetupSaveAllowed -Root $Root
    if ($verdict.Allowed) { return }
    $why = [Collections.Generic.List[string]]::new()
    if ($verdict.Reasons -contains 'NotElevated') { $why.Add('this window is not run as administrator') }
    if ($verdict.Reasons -contains 'WritableFolder') { $why.Add('an account that is not an administrator can change the package folder, config or config\backup') }
    $detail = @($verdict.Reasons) + @($verdict.Findings | ForEach-Object { '{0} {1}' -f $_.Sid, $_.Path })
    throw (New-SetupError 'SaveNotAllowed' ('The configuration is not saved: ' + ($why -join ', and ') + '.') -Detail $detail)
}

# SIG # Begin signature block
# MIImKwYJKoZIhvcNAQcCoIImHDCCJhgCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCDoDj2IkJ9SG89k
# mJBLV0+95FxFmrF2NAvN4G1ueGdA+qCCDW8wggZyMIIEWqADAgECAghkM1HTxzif
# CDANBgkqhkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMx
# EDAOBgNVBAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8G
# A1UEAwwoU1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAe
# Fw0xNjA2MjQyMDQ0MzBaFw0zMTA2MjQyMDQ0MzBaMHgxCzAJBgNVBAYTAlVTMQ4w
# DAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENv
# cnAxNDAyBgNVBAMMK1NTTC5jb20gQ29kZSBTaWduaW5nIEludGVybWVkaWF0ZSBD
# QSBSU0EgUjEwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCfgxNzqrDG
# bSHL24t6h3TQcdyOl3Ka5LuINLTdgAPGL0WkdJq/Hg9Q6p5tePOf+lEmqT2d0bKU
# Vz77OYkbkStW72fL5gvjDjmMxjX0jD3dJekBrBdCfVgWQNz51ShEHZVkMGE6ZPKX
# 13NMfXsjAm3zdetVPW+qLcSvvnSsXf5qtvzqXHnpD0OctVIFD+8+sbGP0EmtpuNC
# GVQ/8y8Ooct8/hP5IznaJRy4PgBKOm8yMDdkHseudQfYVdIYyQ6KvKNc8HwKp4WB
# wg6vj5lc02AlvINaaRwlE81y9eucgJvcLGfE3ckJmNVz68Qho+Uyjj4vUpjGYDdk
# jLJvSlRyGMwnh/rNdaJjIUy1PWT9K6abVa8mTGC0uVz+q0O9rdATZlAfC9KJpv/X
# gAbxwxECMzNhF/dWH44vO2jnFfF3VkopngPawismYTJboFblSSmNNqf1x1KiVgMg
# Lzh4gL32Bq5BNMuURb2bx4kYHwu6/6muakCZE93vUN8BuvIE1tAx3zQ4XldbyDge
# VtSsSKbt//m4wTvtwiS+RGCnd83VPZhZtEPqqmB9zcLlL/Hr9dQg1Zc0bl0EawUR
# 0tOSjAknRO1PNTFGfnQZBWLsiePqI3CY5NEv1IoTGEaTZeVYc9NMPSd6Ij/D+KNV
# t/nmh4LsRR7Fbjp8sU65q2j3m2PVkUG8qQIDAQABo4H7MIH4MA8GA1UdEwEB/wQF
# MAMBAf8wHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKSle44gCUNplkwMAYIKwYBBQUH
# AQEEJDAiMCAGCCsGAQUFBzABhhRodHRwOi8vb2NzcHMuc3NsLmNvbTARBgNVHSAE
# CjAIMAYGBFUdIAAwEwYDVR0lBAwwCgYIKwYBBQUHAwMwOwYDVR0fBDQwMjAwoC6g
# LIYqaHR0cDovL2NybHMuc3NsLmNvbS9zc2wuY29tLXJzYS1Sb290Q0EuY3JsMB0G
# A1UdDgQWBBRUwv4QlQCTzWr158DX2bJLuI8M4zAOBgNVHQ8BAf8EBAMCAYYwDQYJ
# KoZIhvcNAQELBQADggIBAPUPJodwr5miyvXWyfCNZj05gtOII9iCv49UhCe204MH
# 154niU2EjlTRIO5gQ9tXQjzHsJX2vszqoz2OTwbGK1mGf+tzG8rlQCbgPW/M9r1x
# xs19DiBAOdYF0q+UCL9/wlG3K7V7gyHwY9rlnOFpLnUdTsthHvWlM98CnRXZ7WmT
# V7pGRS6AvGW+5xI+3kf/kJwQrfZWsqTU+tb8LryXIbN2g9KR+gZQ0bGAKID+260P
# Z+34fdzZcFt6umi1s0pmF4/n8OdX3Wn+vF7h1YyfE7uVmhX7eSuF1W0+Z0duGwdc
# +1RFDxYRLhHDsLy1bhwzV5Qe/kI0Ro4xUE7bM1eV+jjk5hLbq1guRbfZIsr0WkdJ
# LCjoT4xCPGRo6eZDrBmRqccTgl/8cQo3t51Qezxd96JSgjXktefTCm9r/o35pNfV
# HUvnfWII+NnXrJlJ27WEQRQu9i5gl1NLmv7xiHp0up516eDap8nMLDt7TAp4z5T3
# NmC2gzyKVMtODWgqlBF1JhTqIDfM63kXdlV4cW3iSTgzN9vkbFnHI2LmvM4uVEv9
# XgMqyN0eS3FE0HU+MWJliymm7STheh2ENH+kF3y0rH0/NVjLw78a3Z9UVm1F5VPz
# iIorMaPKPlDRADTsJwjDZ8Zc6Gi/zy4WZbg8Zv87spWrmo2dzJTw7XhQf+xkR6Od
# MIIG9TCCBN2gAwIBAgIQBof4ljXihJpmCqqt2mhAWzANBgkqhkiG9w0BAQsFADB4
# MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24x
# ETAPBgNVBAoMCFNTTCBDb3JwMTQwMgYDVQQDDCtTU0wuY29tIENvZGUgU2lnbmlu
# ZyBJbnRlcm1lZGlhdGUgQ0EgUlNBIFIxMB4XDTI2MTAxMzAyNDgwMloXDTI3MTAx
# MzAyNDgwMlowXDELMAkGA1UEBhMCRlIxGzAZBgNVBAcMEkNoYW50ZWxvdXAtRW4t
# QnJpZTEXMBUGA1UECgwOTmljb2xhcyBGYWJlcnQxFzAVBgNVBAMMDk5pY29sYXMg
# RmFiZXJ0MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAsg6CT0mFQ4jB
# V2plIS4uWFSoVqRHd82Y7XYZ4CUTe/7nPBRUlXXdKTZMMHzGgiG8dEXNE8K1Xe90
# Dgl/FnorzAFlrNWSwf6t27UAUw9xkqtRDVVpVgpixpWkAwjcQeLG+YMqBkGbFi35
# TGvS23lPFWvLp4DxARrv15MtZ/NjNTCAAGUlMP2hFVBknEmrnYjEGyeJ93sl20RS
# WXQQLNqlenBdkGCrQW4XjHtRjJAEqAC68hN6nWevopSQ8CLUV7A1RFfHFarDrzrL
# zr0/NjIdSyIfM9hShln31NDrktB6Ups2XIyrtPDNB7fjkW4jpLlOqQGfYKsU9ErE
# 4SnFsh0yOOjitegyh1RvZ9wH++3DF4CmJfTli5l/gEIm8xCCryxI+K5EogW3wu1y
# u8NT2hcvHjdh7OpRyPyFAuLZ8MfX7kPAJpnuCeOuktzY/20eVD8bDglj+4zgqzsn
# cR/t6T/7w1/HxpRyrVoKvEyRx+mphYh5jMdEa0BjxOL0vAJpdGZSfXGmPm/yPqRn
# 5STTkMtzkVQXPbcvgKM0luzFcQKPHk3qdHLEXa8gf93ktYDbLE5Wd2UHrXz3SZxN
# URHPdIXCr1qgrqQve7041kMpzrkDI5DnG2lvRG4108gp02bHG0muKyZlDdCOra7h
# Zonu2nO79sFallruzzNi0o994PoWksUCAwEAAaOCAZUwggGRMAwGA1UdEwEB/wQC
# MAAwHwYDVR0jBBgwFoAUVML+EJUAk81q9efA19myS7iPDOMwegYIKwYBBQUHAQEE
# bjBsMEgGCCsGAQUFBzAChjxodHRwOi8vY2VydC5zc2wuY29tL1NTTGNvbS1TdWJD
# QS1Db2RlU2lnbmluZy1SU0EtNDA5Ni1SMS5jZXIwIAYIKwYBBQUHMAGGFGh0dHA6
# Ly9vY3Nwcy5zc2wuY29tMFEGA1UdIARKMEgwCAYGZ4EMAQQBMDwGDCsGAQQBgqkw
# AQMDATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3JlcG9zaXRv
# cnkwEwYDVR0lBAwwCgYIKwYBBQUHAwMwTQYDVR0fBEYwRDBCoECgPoY8aHR0cDov
# L2NybHMuc3NsLmNvbS9TU0xjb20tU3ViQ0EtQ29kZVNpZ25pbmctUlNBLTQwOTYt
# UjEuY3JsMB0GA1UdDgQWBBRoUx3630l9wA1fUpkKkw2GUIxl/jAOBgNVHQ8BAf8E
# BAMCB4AwDQYJKoZIhvcNAQELBQADggIBAE3oj6cNuwlDToi1BwjgsA5djfRN4DIi
# BYDFZIRYaIRe/rEdnItz3aqQQdFuwXnJA/MQEmi2WAGek8GeZF+R41s8FbcDxBUE
# BoSt98TuBE+0xgxQWDiPhhXaX1Aw9V0GF4ZnlfCSw1eu2KiASaKn7Bo0PLbEAXff
# vftRXof/kyqtw8iID6I4Rhrf5DI3WVZQodakUUmWnbnziWvEZOWbNOfzwP+7BwEt
# 7jQANfbmEfb4p75rfy5dQVwniTDSvdo6xkrbe1Cr93GS7cJta18IG5CoIVUmdK+s
# W38B1sLuy8Mi0MstMXV3004yaRuzLdNaAM0f9WAFerxemiQC0kdmA44/lWV3lVkM
# WJSwkHBkkSg8Eh0hxcGzTH2xmtDhLJHNNLRwkI9u2Ur+HbLCt50oBgSV8BcCs/1i
# qi884iC/yuX+HIv9YgTUNZ8c4lLaq4VuliJpXLu2buHIsTkO0v0+5oCM91zjTVZm
# ULeH38N0Vr83psiJVuBSxQyt5nRVrpYz7FACq5gtXELkyViq/rGOlJKaRrgQ6WWq
# eoIXqKhVFAdP/jAEm2M8ezoVYsUgPyKY2OcuecV9coulAcxUIUydx6qYiOfsGj5u
# Dy7l4aYjvB771wkUMzUQwxzcDYXJtMMTaWRe6n9EemR67jc73u5CJyFg3PfA5WR1
# wZislcdCZuS6MYIYEjCCGA4CAQEwgYwweDELMAkGA1UEBhMCVVMxDjAMBgNVBAgM
# BVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMREwDwYDVQQKDAhTU0wgQ29ycDE0MDIG
# A1UEAwwrU1NMLmNvbSBDb2RlIFNpZ25pbmcgSW50ZXJtZWRpYXRlIENBIFJTQSBS
# MQIQBof4ljXihJpmCqqt2mhAWzANBglghkgBZQMEAgEFAKCBhDAYBgorBgEEAYI3
# AgEMMQowCKACgAChAoAAMBkGCSqGSIb3DQEJAzEMBgorBgEEAYI3AgEEMBwGCisG
# AQQBgjcCAQsxDjAMBgorBgEEAYI3AgEVMC8GCSqGSIb3DQEJBDEiBCDIqowdePyR
# JVsF7BQ7fe538SdPPMIGoFyoIwLd/Ma4azANBgkqhkiG9w0BAQEFAASCAgBGpr48
# ABXV1XndCxZyJy10OvSYDBMIr/ccvvPdAU0E8XMo4TWi4GmuEUMxNALHCk/3Jpes
# mfwC0I1ZA2/vhr8hDYrkRBR4u7scsv8Py0Xfd0rqZiOjUnqCCs4rtOP0+TkPE1aR
# kgH3kdFNpDa7u1eF8WnVgOeFAFj6P6nTsLdLRcam4ajhMKV0tpOba4fn46Pa1j4Y
# P5T6oR1I0QFATP5EXY4+9MYPXnZbtWlCGOwJYAWexkIIOa/bDMF7As02G2r46GJ/
# w6VV9ZTHv2gCY2goKG67R21q1DW9nsQ9G2igs64lBA/j+joqBE+YwUUVzzs6n/wD
# wyyKcuJTPWj82k5OYLbX1uWKcSPNVoMIrPLFmU1Cg/Nkm1QuXtyZ4QsOvs9l9C7b
# kjJOYr3dq5R/a/hDSPmTw5oN3I/+7EUKo49ppJKRSYX/dvwjvxJ2mksPDCoj9bmA
# LBMsXMc8pwuGLqbC3v+aWH4cv/1YHeYnRw2jvNsPdTMYDOcw1euw6+jBRxEbwgTj
# mF8PtDhV/Lr8mu5bUcVdRO8rJ9WnmOZxMtKXSkAcrGFbW9ylDaI5+G9b1zO/b5Gp
# wfsQhQYdasYP4zI58lt+NglB9Nn6bjF6Nee3o3ZmInb2WQLN8ZHGzmQ3sZe2tKvI
# GBLczDh/j2dJf5V+rItoGcyWF/5DxKmCEpMVyaGCFM8wghTLBgorBgEEAYI3AwMB
# MYIUuzCCFLcGCSqGSIb3DQEHAqCCFKgwghSkAgEDMQ0wCwYJYIZIAWUDBAIBMIGJ
# BgsqhkiG9w0BCRABBKB6BHgwdgIBAQYMKwYBBAGCqTABAwYBMDEwDQYJYIZIAWUD
# BAIBBQAEIArB7BEaEKBp8S7X0ZDznzhc/ljQZEMbajNga2RSubK1Agh2K82Ufgci
# kBgPMjAyNjEyMDQxMzM1MTdaMAMCAQECED86Y+s3awm8htQUKPQQoPKgghGnMIIE
# 8zCCAtugAwIBAgIQVEP4N71a7hgBhHK4XNqO4zANBgkqhkiG9w0BAQsFADByMQsw
# CQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0b24xETAP
# BgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFtcGluZyBJ
# c3N1aW5nIFJTQSBDQSAyMB4XDTI2MDYxMjE3MjI0NloXDTM2MDYwOTE3MjI0NVow
# bjELMAkGA1UEBhMCVVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9u
# MREwDwYDVQQKDAhTU0wgQ29ycDEqMCgGA1UEAwwhU1NMLmNvbSBUaW1lc3RhbXBp
# bmcgVW5pdCAyMDI2IEUxMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE6CWLuGYT
# LkiSOPMLNskOBthXsIhRSA46feOQwvSLcDaNh6vxUzBKEx1KdFBRFs7OHrnH/K0V
# A6MbDQIFpUg0PaOCAVIwggFOMB8GA1UdIwQYMBaAFHCaZcFDgKP86bFkiW7xMJwJ
# Icl8ME0GCCsGAQUFBwEBBEEwPzA9BggrBgEFBQcwAoYxaHR0cDovL2NlcnQuc3Ns
# LmNvbS9TU0wuY29tLXRpbWVTdGFtcGluZy1JLVIyLmNlcjBRBgNVHSAESjBIMDwG
# DCsGAQQBgqkwAQMGATAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29t
# L3JlcG9zaXRvcnkwCAYGZ4EMAQQCMBYGA1UdJQEB/wQMMAoGCCsGAQUFBwMIMEIG
# A1UdHwQ7MDkwN6A1oDOGMWh0dHA6Ly9jcmxzLnNzbC5jb20vU1NMLmNvbS10aW1l
# U3RhbXBpbmctSS1SMi5jcmwwHQYDVR0OBBYEFCesA1a6KGq6FzuDPUB/eagk7MM8
# MA4GA1UdDwEB/wQEAwIHgDANBgkqhkiG9w0BAQsFAAOCAgEAT3ZuzvwDnsIZTXBn
# +hjmuBXgzB12fbYxT9uYe6ZvhvpbZWKcyDQgacETkPw8k6yeqnYCYyFZ063lMPEq
# AhAD2nMG614Zh7PtHW9DWqfsgivxbPYBeN+t7UxgkYT3expbWMdPEqBtWVyHOvLc
# KvMxgJWfJjANwVkwVDfky/j7cf28+iimN8PKc7S/u8/LenRRnV2W2YfncRnkz9Cf
# s5nRDzaZguiHrrp2GxwgnNQSH4GBjHOl3PzLsnVbGoZKi4ZEjgXups4mGGOK7+GB
# 2HAlQn+OS944cHqlkH0gElt2WezoCNRpELph9qaxuBnjSEqXWWfgE6yGBwO0uxKN
# qpWVTHmAwr6SvBPofxubXIuEn9ivR4CLOuAxUSrJ41ZBg/qqG0oJjF6GkRKbxq7c
# yWSkEZYJhmKCg2Hg5fXHagOxiwbmn5JPZ1vhWCrbk3v/dTx2gvTK5+erC5H9/rTc
# ljUI776yd2rfhjfkpvyAsbtXs4D7nrnw8i9wor5+fdtRSJBVxqzLmykFftoL0Up2
# Q++tyKCUdribdcnrB4HKS3s+t3AjdcbA06DCL8GifQi9fL0yRBRNlA4o6BP+Sr75
# 5MaCNjURYZDvDyxJHBBT7cqjZIwsiR8s+6860noFbBBtdge2Iw7CPC/1Q31I27hV
# olS7B0yao3v8X2MtWy3msZlXTcEwggXdMIIDxaADAgECAgh7LJvTFoAymTANBgkq
# hkiG9w0BAQsFADB8MQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNV
# BAcMB0hvdXN0b24xGDAWBgNVBAoMD1NTTCBDb3Jwb3JhdGlvbjExMC8GA1UEAwwo
# U1NMLmNvbSBSb290IENlcnRpZmljYXRpb24gQXV0aG9yaXR5IFJTQTAeFw0xNjAy
# MTIxNzM5MzlaFw00MTAyMTIxNzM5MzlaMHwxCzAJBgNVBAYTAlVTMQ4wDAYDVQQI
# DAVUZXhhczEQMA4GA1UEBwwHSG91c3RvbjEYMBYGA1UECgwPU1NMIENvcnBvcmF0
# aW9uMTEwLwYDVQQDDChTU0wuY29tIFJvb3QgQ2VydGlmaWNhdGlvbiBBdXRob3Jp
# dHkgUlNBMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA+Q/doyt9y9Aq
# /uxnhabnLhu6d+Hj9a+k7PpKXZHEV0drGHdrdvL9k+Q9D8IWngtmw1aUnheDhc5W
# 7/IW/QBi9SIJVOhlF05BueBPRpeqG8i4bmJeabFf2yoCfvxsyvNB2O3Q6Pw/YUjt
# sAMUHRAOSxngu07shmX/NvNeZwILnYZVYf16OO3+4hkAt2+hUGJ1dDyg+sglkrRu
# eiLH+B6h47LdkTGrKx0E/6VKBDfphaQzK/3i1lU0fBmkSmjHsqjTt8qhk4jrwZe8
# jPkd2SKEJHTHBD1qqSmTzOu4W+H+XyWqNFjIwSNUnRuYEcM4nH49hmylD0CGfAL0
# XAJPKMuucZ8POsgz/hElNer8usVgPdl8GNWyqdN1eANyIso6wx/vLOUuqfqeLLZR
# Rv2vA9bqYGjqhRY2a4XpHsCz3cQk3IAqgUFtlD7I4MmBQQCeXr9/xQiYohgsQkCz
# +W84J0tOgPQ9gUfgiHzqHM61dVxRLhwrfxpyKOcAtdF0xtfkn60Hk7ZTNTX8N+TD
# 9l0WviFz3pIK+KBjaryWkmo++LxlVZve9Q2JJgT8JRqmJWnLwm3KfOJZX5es6+8u
# yLzXG1k8K8zyGciTaydjGc/86Sb4ynGbf5P+NGeETpnr/LN4CTNwumamdu0bc+sa
# pQ3EIhMglFYKTixsTrH9z5wJuqIz7YcCAwEAAaNjMGEwHQYDVR0OBBYEFN0ECQei
# 9Xp9UlMSkpXuOIAlDaZZMA8GA1UdEwEB/wQFMAMBAf8wHwYDVR0jBBgwFoAU3QQJ
# B6L1en1SUxKSle44gCUNplkwDgYDVR0PAQH/BAQDAgGGMA0GCSqGSIb3DQEBCwUA
# A4ICAQAgGBGUKfsmnRweHnBh8ZVyk3EkrWiTWI4yrxuzcAP8JSt0hZA9eGr0uYul
# lzu1GJG7Hqf5QFuR+VWZrx4R0Fwdp2bjsZQHDDI5puobsHnYHZxwROOK3cT5lR+K
# OEM/AYWlR6c9RrK85SJo93uc2Cw+CiHILTOsv8WBmTF0wXVxxb6x8CNF9J1r/Blj
# naO8BMYYCyW7U4kPs4BQ3kXuRH+rlHhkmNP2KN2H2HBldPsOuRPrpw9hqTKWzN67
# 7WNMGLupQPegVG4giHF1GOp6tDRy4CMnd1y2kOqGJUCr7zMPy5+CvqIg+/a1LRrm
# woWxdA/7yGUCpFIBR91JIsG/2OtrrH7e7GMzFbcjCI/GD41BWt2OxbmP5UU/eNu6
# 0htAsf5xTT/ggaK6XrTsFeCT3QgffuFVmQsh3pOeCvvmo0m9NjD+53eyoHWXtS2B
# iBdlIPfakACfyVLMMso1fPU9D9gr1/UmbMkGNJYW6nBZGjJ5eQu2iH8PUkg9v2zY
# okQu0U63cljTiROV/kSr+NeLG26cvCygW9VqAK9fN+HV+hALmJyG5yaPzvDsbopX
# C4DjTrLAoGNhkLpVaDd0araS25+hhiK2ZScO7LafQmDkZ8K12kELxNOLYRu8+h+R
# K9dEB166KazZxenvU0ha64DxKFghzbAGVfsnP1OQcKkEHlcnuTCCBsswggSzoAMC
# AQICEFKdu8K4iYf1g4DgsOuiBjYwDQYJKoZIhvcNAQELBQAwfDELMAkGA1UEBhMC
# VVMxDjAMBgNVBAgMBVRleGFzMRAwDgYDVQQHDAdIb3VzdG9uMRgwFgYDVQQKDA9T
# U0wgQ29ycG9yYXRpb24xMTAvBgNVBAMMKFNTTC5jb20gUm9vdCBDZXJ0aWZpY2F0
# aW9uIEF1dGhvcml0eSBSU0EwHhcNMjYwNjEyMTY0MjE1WhcNNDEwMjEyMTczOTM5
# WjByMQswCQYDVQQGEwJVUzEOMAwGA1UECAwFVGV4YXMxEDAOBgNVBAcMB0hvdXN0
# b24xETAPBgNVBAoMCFNTTCBDb3JwMS4wLAYDVQQDDCVTU0wuY29tIFRpbWVzdGFt
# cGluZyBJc3N1aW5nIFJTQSBDQSAyMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIIC
# CgKCAgEAny+r5nNNkLwxRps2B3laUGNU9y7vWiJ5013yf0iXz65bQdwa9bjj8l/S
# keXqHGqfSh2Foae+80E8mDEf93oIwjsy2CX2cXmKxqtF8HJGYB4f6yRhKED50wkb
# OysL02IXf+/EZna44jffhhVz4OU/k52xQ/PnIg/uFhc2Wk+Sc/CHqAr+lYVkPz7L
# y5RqB9f1RKGr9JC37W1LgVdHC50dNIdsa3QXPhltYZubR3npE4Bbfi0joUW5n5O0
# ayweN45R/YVLxA0YGlp1OHVfVnsqXq8bhnw1Lc4kjJ6XOgXlOlw/a8ze57TvbduZ
# l3ehewTmvO0Aky/nqOWDS9IPPxdxdG6vprBbSuHlxNANBAbHTiFgkfZmf0dZYlT/
# AnZIoFxAq0HILPolf4OgWgET76SiWSlm2XYRIXwVjpeqG0plvXwRIQBzSiEJj7Qe
# QFnCvHx4gQMINvN3+yG/1rxhEbajGve0tTP3lX4PPOHVAE0QJp4ZzPI1YYJkhVRr
# iVVxVRU4Fsg4BPwP6I+YLmHb1tZ4RLwOFNLh/gJYDgPlChCoxOogFxXgwPZZrDyE
# RYB0aeOexW0OKacN4RRu9cqF2KKu/Ab5AL7eYDLVGUPrEEyYbIMApVKqpebc0/jD
# QniC+3rkauRAjgVc8m1ip/CQgG1Dw4Z9ulVRAY9VR6Za26LsTbUCAwEAAaOCAVEw
# ggFNMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAU3QQJB6L1en1SUxKS
# le44gCUNplkwTQYIKwYBBQUHAQEEQTA/MD0GCCsGAQUFBzAChjFodHRwOi8vY2Vy
# dC5zc2wuY29tL1NTTGNvbS1Sb290Q0EtUlNBLTQwOTYtUjEuY2VyMD8GA1UdIAQ4
# MDYwNAYEVR0gADAsMCoGCCsGAQUFBwIBFh5odHRwczovL3d3dy5zc2wuY29tL3Jl
# cG9zaXRvcnkwEwYDVR0lBAwwCgYIKwYBBQUHAwgwQgYDVR0fBDswOTA3oDWgM4Yx
# aHR0cDovL2NybHMuc3NsLmNvbS9TU0xjb20tUm9vdENBLVJTQS00MDk2LVIxLmNy
# bDAdBgNVHQ4EFgQUcJplwUOAo/zpsWSJbvEwnAkhyXwwDgYDVR0PAQH/BAQDAgGG
# MA0GCSqGSIb3DQEBCwUAA4ICAQBlFFvNMemA6iBiBYo56IKQjWhWuQaYKuo4qpf0
# KJNERAt1gz+HsA2SL3xA/V+EA8SRPNP9SvX0is+5mDsppYvpKyYGqYP36YFW0mbF
# 1F0ZtXxumCUUO/ZV5mBNKDf5Q4PY7Qb0eWAepUc0rNJr/Mvn5ZiXfJPxDb2xmcg8
# aRD652/nr+Ork2UBP0E43iJdI4LF7Vs29R3SGRLYZOxM15DI4QebsKRl0KDlf4Om
# YGCKc7umTxibkZtN1C1KWgnf9jadU/JwnySaYEBgx6/v+FVC6SGONziY7TcvI9MV
# +qYxHUPlOm6AaQP2dS4bjWXnm86ldCbUkxtOACumSfT97077JNiVa7PZ1IBkd/2P
# E1AC8gs7U+/Yk1BN9XRPIi15k/uA1xF9oeee5KGjyiGKkqIT7W8QkgUT5zeCinFK
# kcKafZMcROSVYpXtmtQqGGR2g4uPYqJ0K1hms6gJXrHt/34p8M9PrV8oNWe0Zl1E
# rDMtXndUg3qhJL4pA3ZUlo7w5lM5ml+A7ijr/3Gk2v4QRoDeE2ShmTXdHgtqo8L/
# fT119mYcETycE2NYGRXsBl3N0rzDsHRr8P3TrprqhRrX04iS0P7eQ+lDxgS3yhGn
# 3OzWGhDt9Gf2x1qe0/qdhFAVOkXxzMZz4Uat6xsAfzX0+/m8GEKW5Ojw/HY+kLvV
# wzSPOzGCAlcwggJTAgEBMIGGMHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhh
# czEQMA4GA1UEBwwHSG91c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMM
# JVNTTC5jb20gVGltZXN0YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4Y
# AYRyuFzajuMwCwYJYIZIAWUDBAIBoIIBYDAaBgkqhkiG9w0BCQMxDQYLKoZIhvcN
# AQkQAQQwHAYJKoZIhvcNAQkFMQ8XDTI2MTIwNDEzMzUxN1owKAYJKoZIhvcNAQk0
# MRswGTALBglghkgBZQMEAgGhCgYIKoZIzj0EAwIwLwYJKoZIhvcNAQkEMSIEILoZ
# mW25jcEGlI3fiwA5r0cjI+mmO79E3B10sYSAQKrbMIHIBgsqhkiG9w0BCRACLzGB
# uDCBtTCBsjCBrwQgV0/qF6r6XnxqK5sIyZixc15FCzhzykTmokygkw5j87AwgYow
# dqR0MHIxCzAJBgNVBAYTAlVTMQ4wDAYDVQQIDAVUZXhhczEQMA4GA1UEBwwHSG91
# c3RvbjERMA8GA1UECgwIU1NMIENvcnAxLjAsBgNVBAMMJVNTTC5jb20gVGltZXN0
# YW1waW5nIElzc3VpbmcgUlNBIENBIDICEFRD+De9Wu4YAYRyuFzajuMwCgYIKoZI
# zj0EAwIESDBGAiEAnhVn0HAzi1DFAjcjrx2iwaxWabQY0FHwKQjlYhRc6WYCIQCu
# L6hEw4PnzXF1YkhVQiWlG9KTYrDX6PQ6TI4CWYADgQ==
# SIG # End signature block
