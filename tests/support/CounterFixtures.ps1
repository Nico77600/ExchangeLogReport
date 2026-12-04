# Helpers of the tests of the counter collection: the files of the collector set written by hand (the format measured on a server: no byte order mark, one byte
# per character, CRLF, every field quoted, the time column in local time, the offset of the zone in the first field of the header) and a collection over them.

$script:CounterTime = 'MM/dd/yyyy HH:mm:ss.fff'

# A file of a run: <Root>\<Run>\counters.csv. Columns are paths without the machine ("\Memory\Available MBytes"); a row is a hashtable (Time as a UTC date and time, Cells in the order of the columns).
function New-CounterFile {
    param(
        [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Run, [Parameter(Mandatory)][string[]]$Columns, [Parameter(Mandatory)][object[]]$Rows,
        [int]$Offset = 0, [string]$Zone = 'Coordinated Universal Time', [string]$Machine = 'EXCH01', [Nullable[datetime]]$Created, [Nullable[datetime]]$LastWrite,
        [switch]$NoFinalBreak, [string]$FirstField, [string]$Tail = '', [string]$Description, [switch]$NoExtraCell, [switch]$ExtraCell
    )
    $folder = Join-Path $Root $Run
    [void][IO.Directory]::CreateDirectory($folder)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $first = if ($FirstField) { $FirstField } else { "(PDH-CSV 4.0) ($Zone)($Offset)" }
    $hasDescription = $PSBoundParameters.ContainsKey('Description')
    $header = '"' + $first + '"' + (($Columns | ForEach-Object { ',"\\' + $Machine + $_ + '"' }) -join '') + $(if ($hasDescription) { ',"' + $Description + '"' } else { '' })
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add($header)
    $lastTime = $null
    foreach ($row in $Rows) {
        # The local time of the server: the UTC time minus the offset (UTC = local + offset).
        $local = ([datetime]$row.Time).AddMinutes(-$Offset)
        if ($row.ContainsKey('Local')) { $local = [datetime]$row.Local }
        $text = if ($row.ContainsKey('TimeText')) { $row.TimeText } else { $local.ToString($script:CounterTime, $inv) }
        $cells = @($row.Cells | ForEach-Object { '"' + $_ + '"' })
        $lines.Add('"' + $text + '"' + $(if ($cells.Count) { ',' + ($cells -join ',') } else { '' }) + $(if (($hasDescription -and -not $NoExtraCell) -or $ExtraCell) { ',' + '" "' } else { '' }))
        $lastTime = [datetime]$row.Time
    }
    $text = ($lines -join "`r`n")
    if (-not $NoFinalBreak) { $text += "`r`n" }
    $text += $Tail
    $path = Join-Path $folder 'counters.csv'
    [IO.File]::WriteAllBytes($path, [Text.Encoding]::Latin1.GetBytes($text))
    $created = if ($Created) { [datetime]$Created } else { ([datetime]$Rows[0].Time).AddSeconds(-2) }
    $written = if ($LastWrite) { [datetime]$LastWrite } else { $lastTime.AddSeconds(1) }
    [IO.File]::SetCreationTimeUtc($path, [datetime]::SpecifyKind($created, 'Utc'))
    [IO.File]::SetLastWriteTimeUtc($path, [datetime]::SpecifyKind($written, 'Utc'))
    [IO.Directory]::SetCreationTimeUtc($folder, [datetime]::SpecifyKind($created, 'Utc'))
    return $path
}

# A name table as a server writes it: UTF-16 text, every string ended by a NUL, the strings alternating index and name, one more NUL at the end.
function New-NameTable {
    param([Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][System.Collections.IDictionary]$Pairs, [switch]$NoFinalNul, [switch]$Bom, [string[]]$Raw)
    [void][IO.Directory]::CreateDirectory($Folder)
    $builder = [Text.StringBuilder]::new()
    foreach ($pair in $Pairs.GetEnumerator()) { [void]$builder.Append([string]$pair.Key).Append([char]0).Append([string]$pair.Value).Append([char]0) }
    foreach ($text in $Raw) { [void]$builder.Append($text).Append([char]0) }
    if (-not $NoFinalNul) { [void]$builder.Append([char]0) }
    $bytes = [Text.Encoding]::Unicode.GetBytes($builder.ToString())
    if ($Bom) { $bytes = [byte[]](0xFF, 0xFE) + $bytes }
    $path = Join-Path $Folder $File
    [IO.File]::WriteAllBytes($path, $bytes)
    return $path
}

# Rows of one minute step from $Start for $Count minutes; $Cells is a scriptblock that gets the minute number and returns the cells.
function New-CounterRows {
    param([Parameter(Mandatory)][datetime]$Start, [Parameter(Mandatory)][int]$Count, [Parameter(Mandatory)][scriptblock]$Cells, [int]$StepSeconds = 60)
    for ($i = 0; $i -lt $Count; $i++) { @{ Time = $Start.AddSeconds($i * $StepSeconds); Cells = @(& $Cells $i) } }
}

function ConvertTo-UnixMs { param([Parameter(Mandatory)][datetime]$Time) [DateTimeOffset]::new([datetime]::SpecifyKind($Time, 'Utc')).ToUnixTimeMilliseconds() }

# One collection over the folder of the runs of a server; returns the run of the engine.
function Invoke-CounterRun {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][datetime]$Now, [string]$Server = 'EXCH01', [string]$Role = 'Mailbox', [bool]$Databases = $true, [scriptblock]$Limits, [string]$Tables, [hashtable]$Security, [scriptblock]$Customise)
    $request = [ExchangeLogReport.CounterRequest]::new()
    $request.Server = $Server; $request.Role = $Role; $request.Databases = $Databases; $request.RootForTests = $Root
    if ($Tables) { $request.TablesForTests = $Tables }
    if ($Security) {
        $request.SecurityForTests = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($key in $Security.Keys) { $request.SecurityForTests[[string]$key] = [string]$Security[$key] }
    }
    if ($Limits) { & $Limits $request.Limits }
    if ($Customise) { & $Customise $request }
    return [ExchangeLogReport.CounterCollector]::Collect($Store, @($request), (ConvertTo-UnixMs $Now))
}

function Get-PerfRows {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Sql)
    $rows = @($Store.Query($Sql, $null).Rows | ForEach-Object { , @($_) })
    return , $rows
}
