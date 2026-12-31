# Helpers of the scaffold tests: which engine flavours compile a source file, and whether a view of the portal is wired as a stub.
# Dot-source it after the module is imported and the engine initialised.

# What each flavour of the engine compiles (the lists of the module): a collection, a report that reads the database as it is, the portal.
function Get-EngineSourceFlavours {
    param([Parameter(Mandatory)][string]$Name)
    $module = Get-Module ExchangeLogReport
    $collection = @(& $module { $script:CollectionEngineSources })
    $reportExcluded = @(& $module { $script:ReportExcludedEngineSources })
    $portalExcluded = @(& $module { $script:PortalExcludedEngineSources })
    [pscustomobject]@{ Collection = ($Name -in $collection); Report = ($Name -notin $reportExcluded); Portal = ($Name -notin $portalExcluded) }
}

# A page module that is only registered: it is in the order of the page script, after the modules that draw something.
function Assert-ModuleListed {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Root)
    $field = [ExchangeLogReport.ReportBuilder].GetField('TemplateModules', [Reflection.BindingFlags]'NonPublic,Public,Static')
    $modules = @($field.GetValue($null))
    $modules | Should -Contain $Name
    $modules.IndexOf('queues') | Should -BeLessThan $modules.IndexOf($Name)
    Test-Path -LiteralPath (Join-Path $Root "templates\Report.module.$Name.js") | Should -BeTrue
}
