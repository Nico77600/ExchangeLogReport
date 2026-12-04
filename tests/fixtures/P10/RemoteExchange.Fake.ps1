# Stand-in for the RemoteExchange.ps1 of an Exchange server: defines the read-only cmdlets of the discovery helper
# from the scenario file named by ELR_P10_SCENARIO. Test fixture, not shipped.
if ($env:ELR_P10_CULTURE) { [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($env:ELR_P10_CULTURE) }
$script:Scenario = Get-Content -LiteralPath $env:ELR_P10_SCENARIO -Raw -Encoding UTF8 | ConvertFrom-Json

function Stop-Scenario([string]$Command) {
    # A cmdlet refused by the account: the error id is fixed, the message is in the language of the scenario.
    $failure = $script:Scenario.fail.PSObject.Properties[$Command]
    if (-not $failure) { return }
    $record = New-Object Management.Automation.ErrorRecord((New-Object InvalidOperationException $failure.Value.message), [string]$failure.Value.id, [Management.Automation.ErrorCategory]::PermissionDenied, $null)
    throw $record
}

function Connect-ExchangeServer { param([switch]$Auto, $ClientApplication) }
function Get-ExchangeServer { Stop-Scenario 'Get-ExchangeServer'; $script:Scenario.exchangeServers }
function Get-TransportService { Stop-Scenario 'Get-TransportService'; $script:Scenario.transportService }
function Get-FrontEndTransportService { $script:Scenario.frontEnd }
function Get-MailboxTransportService { $script:Scenario.mailbox }
function Get-ImapSettings { param($Server) $script:Scenario.imap }
function Get-PopSettings { param($Server) $script:Scenario.pop }
function Get-ReceiveConnector { $script:Scenario.receiveConnectors }
function Get-SendConnector { Stop-Scenario 'Get-SendConnector'; $script:Scenario.sendConnectors }
# The databases of the organisation. It takes no parameter that the helper does not use: -Status (the state of each database, asked of each server) is refused.
if ($script:Scenario.absent -notcontains 'Get-MailboxDatabase') { function Get-MailboxDatabase { [CmdletBinding()] param() Stop-Scenario 'Get-MailboxDatabase'; $script:Scenario.databases } }
if ($script:Scenario.absent -notcontains 'Get-TransportRule') { function Get-TransportRule { Stop-Scenario 'Get-TransportRule'; $script:Scenario.transportRules } }
if ($script:Scenario.absent -notcontains 'Get-EdgeSubscription') { function Get-EdgeSubscription { Stop-Scenario 'Get-EdgeSubscription'; $script:Scenario.edgeSubscriptions } }

function Resolve-HostAddresses([string]$Name) {
    $entry = $script:Scenario.dns.PSObject.Properties | Where-Object { $_.Name -ieq $Name } | Select-Object -First 1
    if (-not $entry) { throw (New-Object Net.Sockets.SocketException) }
    return @($entry.Value | ForEach-Object { "$_" })
}
