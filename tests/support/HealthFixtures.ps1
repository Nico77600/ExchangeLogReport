# Counter rows written by hand into a database of the current schema, for the tests of the Health view and of the measured back pressure: the hours, the days,
# the databases that were kept, the minutes of an hour, and the metadata of a server. Dot-source it after the module is imported and the engine initialised.

$script:HealthHour = 3600000L
$script:HealthDay = 86400000L
# 2026-11-02 00:00 UTC, a Monday: the first day of the periods of these tests.
$script:HealthOrigin = [DateTimeOffset]::new(2026, 11, 2, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeMilliseconds()

function New-HealthStore {
    param([Parameter(Mandatory)][string]$Path)
    $store = [ExchangeLogReport.Store]::new($Path, $false, 'synthetic')
    $store.Dispose()
    return $Path
}

function ConvertTo-SqlValue {
    param($Value)
    if ($null -eq $Value) { return 'NULL' }
    if ($Value -is [string]) { return "'" + $Value.Replace("'", "''") + "'" }
    if ($Value -is [double] -or $Value -is [single] -or $Value -is [decimal]) { return ([double]$Value).ToString('R', [Globalization.CultureInfo]::InvariantCulture) }
    return [string][long]$Value
}

# Rows of a table of the counters: arrays of values in the order of the columns given.
function Add-HealthRows {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Table, [Parameter(Mandatory)][string]$Columns, [Parameter(Mandatory)][object[]]$Rows)
    for ($i = 0; $i -lt $Rows.Count; $i += 400) {
        $chunk = $Rows[$i..([Math]::Min($i + 399, $Rows.Count - 1))]
        $values = foreach ($row in $chunk) { '(' + ((@($row) | ForEach-Object { ConvertTo-SqlValue $_ }) -join ',') + ')' }
        $Store.Exec("INSERT INTO $Table($Columns) VALUES" + ($values -join ',') + ';')
    }
}

# One hour of one counter of one server: n samples, their sum, minimum and maximum (an average of Sum / N).
function Add-HealthHour {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][long]$Hour, [Parameter(Mandatory)][string]$Server, [Parameter(Mandatory)][int]$Counter, [long]$Instance = 0, [long]$N = 60, [double]$Average, [double]$Min = -1, [Parameter(Mandatory)][double]$Max, [string]$Table = 'perf_stat_hour')
    if (-not $PSBoundParameters.ContainsKey('Average')) { $Average = $Max / 2 }
    if ($Min -lt 0) { $Min = [Math]::Min($Average, $Max) }
    $key = if ($Table -eq 'perf_stat_day') { 'day_ms' } else { 'hour_ms' }
    Add-HealthRows $Store $Table "$key,server,counter,instance,n,sum,min,max" @(, @($Hour, $Server, $Counter, $Instance, $N, ($Average * $N), $Min, $Max))
}

function Add-HealthInstance {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Name)
    $Store.Exec("INSERT OR IGNORE INTO perf_instance(name) VALUES('" + $Name.Replace("'", "''") + "');")
    return [long]$Store.Query("SELECT id FROM perf_instance WHERE name='" + $Name.Replace("'", "''") + "';", $null).Rows[0][0]
}

# The 60 samples of an hour of one series, NaN where there is no sample (a number or $null for each minute).
function Add-HealthMinutes {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][long]$Hour, [Parameter(Mandatory)][string]$Server, [Parameter(Mandatory)][int]$Counter, [long]$Instance = 0, [Parameter(Mandatory)][AllowNull()][object[]]$Values)
    $bytes = [byte[]]::new(240)
    for ($i = 0; $i -lt 60; $i++) {
        $v = if ($i -lt $Values.Count -and $null -ne $Values[$i]) { [single]$Values[$i] } else { [single]::NaN }
        [BitConverter]::GetBytes($v).CopyTo($bytes, $i * 4)
    }
    $hex = [Convert]::ToHexString($bytes)
    $Store.Exec("INSERT INTO perf_minute(hour_ms,server,counter,instance,samples) VALUES($Hour,'$($Server.Replace("'", "''"))',$Counter,$Instance,X'$hex');")
}

# What the collection records about a server: the newest sample, and the planned counters that have no column.
function Set-HealthMetadata {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Server, [long]$Newest, [string]$Gap, [string]$Basis)
    if ($Newest) { $Store.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES('counters_newest:" + $Server.ToLowerInvariant() + "','$Newest');") }
    if ($Gap) { $Store.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES('counters_gap:" + $Server.ToLowerInvariant() + "','" + $Gap.Replace("'", "''") + "');") }
    if ($Basis) { $Store.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES('counters_basis:" + $Server.ToLowerInvariant() + "','" + $Basis.Replace("'", "''") + "');") }
}

# The answers of a report that covers [Start, End) of the database: its description (ext).
function Get-HealthReportExt {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][long]$Start, [Parameter(Mandatory)][long]$End, [string[]]$Configured = @(), [string[]]$Servers = @(), [bool]$Edge = $false, [bool]$Anonymise = $false, [string]$Work, [string[]]$EdgeServers = @())
    $q = [ExchangeLogReport.ReportRequest]::new()
    $q.StartMs = $Start; $q.EndMs = $End
    $q.OutputFolder = if ($Work) { Join-Path $Work ('report-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) } else { Join-Path ([IO.Path]::GetTempPath()) ('exl-health-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
    $q.Detailed = $true; $q.WriteHtml = $false; $q.WriteCsv = $false; $q.MemoryBudgetMB = 64; $q.Parallelism = 1
    $q.Zone = [TimeZoneInfo]::Utc; $q.TimeZoneName = 'UTC'
    $q.ConfiguredServers = [string[]]$Configured; $q.Servers = [string[]]$Servers; $q.Edge = $Edge; $q.Anonymise = $Anonymise; $q.EdgeServers = [string[]]$EdgeServers
    $store = [ExchangeLogReport.Store]::new($Path, $true, 'synthetic')
    try { [ExchangeLogReport.ReportBuilder]::Build($store, $q) } finally { $store.Dispose() }
}
