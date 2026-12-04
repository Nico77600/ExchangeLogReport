#Requires -Version 7.4
# The query plans that tests\Sqlite.QueryPlans.Tests.ps1 compares with the golden recorded by tests\support\New-QueryPlanGolden.ps1.
# Dot-source this file after the engine is loaded (Initialize-ExlEngine).

function Get-QueryPlanText {
    <# The plan of one statement as text: one line per step, two spaces of indent per level of the plan tree. A statement that cannot be prepared gives one line that starts with ERROR. #>
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Sql)
    try { $rows = @($Store.Query("EXPLAIN QUERY PLAN $Sql", $null).Rows) }
    catch { return @('ERROR ' + (($_.Exception.Message -split "`r?`n")[0])) }
    $depth = @{ 0 = -1 }
    foreach ($row in $rows) {
        $level = [int]$depth[[int]$row[1]] + 1
        $depth[[int]$row[0]] = $level
        (' ' * (2 * $level)) + [string]$row[3]
    }
}

function Get-QueryPlanDiagnostic {
    <# The plans that the engine's own diagnostics give for the lists, the overview, the SMTP clients, the report datasets and the keyset pages of a window of the fixture. #>
    param([Parameter(Mandatory)][string]$Database, [Parameter(Mandatory)][long]$From, [Parameter(Mandatory)][long]$To, [Parameter(Mandatory)][string]$Server, [Parameter(Mandatory)][string]$User)
    $diag = [ExchangeLogReport.ServeDiagnostics]
    $iso = { param([long]$Ms) [Uri]::EscapeDataString([DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToString('O', [Globalization.CultureInfo]::InvariantCulture)) }
    $window = "from=$(& $iso $From)&to=$(& $iso $To)"
    $cursor = "&cursor=$($To - 3600000).5"
    $cases = [ordered]@{
        'smtp-clients'               = { $diag::ExplainSmtpClients($Database, $From, $To, $null, $null) }
        'smtp-clients-server'        = { $diag::ExplainSmtpClients($Database, $From, $To, $Server, $null) }
        'smtp-clients-user'          = { $diag::ExplainSmtpClients($Database, $From, $To, $null, $User) }
        'overview'                   = { $diag::ExplainOverview($Database, $From, $To, $null, $null) }
        'overview-server-user'       = { $diag::ExplainOverview($Database, $From, $To, $Server, $User) }
        'message-list'               = { $diag::ExplainMessageList($Database, $From, $To, $null, $null, $null) }
        'message-list-delivered'     = { $diag::ExplainMessageList($Database, $From, $To, $null, $null, 'Delivered') }
        'message-list-server-user'   = { $diag::ExplainMessageList($Database, $From, $To, $Server, $User, $null) }
        'report-datasets'            = { $diag::ExplainReportDatasets($Database, $From, $To, $null, $null) }
        'report-datasets-server-user' = { $diag::ExplainReportDatasets($Database, $From, $To, $Server, $User) }
        'keyset-messages'            = { $diag::ExplainKeyset($Database, 'messages', $window + $cursor) }
        'keyset-sessions'            = { $diag::ExplainKeyset($Database, 'sessions', $window + $cursor) }
        'keyset-issues'              = { $diag::ExplainKeyset($Database, 'issues', $window + $cursor) }
        'keyset-sessions-user'       = { $diag::ExplainKeyset($Database, 'sessions', $window + "&m.User=$User") }
        'keyset-issues-user'         = { $diag::ExplainKeyset($Database, 'issues', $window + "&m.User=$User") }
    }
    foreach ($name in $cases.Keys) {
        $json = & $cases[$name]
        [pscustomobject]@{ name = $name; plan = @($json | ConvertFrom-Json -NoEnumerate | ForEach-Object { $_ } | ForEach-Object { if ($_ -is [string]) { $_ } else { $_ | ConvertTo-Json -Compress -Depth 8 } }) }
    }
}

function Get-QueryPlanFixtureFact {
    <# What the fixture is made of: the rows of its main tables, so that a plan difference can be told from a difference of the data. #>
    param([Parameter(Mandatory)]$Store)
    $rows = [ordered]@{}
    foreach ($table in 'access_event', 'access_usage', 'client_session', 'message_event', 'message_rollup', 'queue_stat_5m', 'smtp_client_hour', 'smtp_transaction') {
        $rows[$table] = [long]$Store.Query("SELECT COUNT(*) FROM $table", $null).Rows[0][0]
    }
    [ordered]@{ rows = $rows }
}

function Get-QueryPlanUser {
    <# A user name of the fixture that every list can be filtered by: the first one in ordinal order that has client sessions. #>
    param([Parameter(Mandatory)]$Store)
    [string]$Store.Query("SELECT MIN(user) FROM client_session WHERE user IS NOT NULL AND user<>''", $null).Rows[0][0]
}
