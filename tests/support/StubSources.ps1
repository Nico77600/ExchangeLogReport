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

# A portal route of a view that is not built yet: the handler is a method of ServeRead that answers { available: false } and nothing else, takes the
# parameters of a selection, is not admitted as an aggregate, and lives in the source file that the report and the portal compile and a collection does not.
function Assert-ViewStub {
    param([Parameter(Mandatory)][string]$Handler, [Parameter(Mandatory)][string]$Source)
    $flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
    $serve = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ServeRead', $true)
    $method = $serve.GetMethod($Handler, $flags)
    $method | Should -Not -BeNullOrEmpty -Because $Handler
    $method.ReturnType | Should -Be ([object])
    $serve.GetField($Handler + 'Parameters', $flags).GetValue($null) | Should -Be @('from', 'to', 'server', 'user')
    $aggregate = $serve.GetField($Handler + 'Aggregate', $flags)
    $aggregate.IsLiteral | Should -BeTrue
    $aggregate.GetRawConstantValue() | Should -BeFalse
    $answer = $method.Invoke([Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($serve), @($null))
    @($answer.Keys) | Should -Be @('available')
    $answer['available'] | Should -BeFalse
    $flavours = Get-EngineSourceFlavours $Source
    $flavours.Collection | Should -BeFalse -Because "$Source is not compiled for a collection"
    $flavours.Report | Should -BeTrue -Because "$Source is compiled for a report"
    $flavours.Portal | Should -BeTrue -Because "$Source is compiled for the portal"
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
