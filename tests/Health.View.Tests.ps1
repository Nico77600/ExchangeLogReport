#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.0.0' }

# The scaffold of the Health view: its routes, its source file and its page module exist (the figures are in Health.Counters.Tests.ps1 and Health.Databases.Tests.ps1).

BeforeAll {
    $script:Root = Join-Path (Split-Path $PSScriptRoot -Parent) 'package'
    Import-Module (Join-Path $script:Root 'ExchangeLogReport.psd1') -Force
    Initialize-ExlEngine -Root $script:Root
    . (Join-Path $PSScriptRoot 'support\StubSources.ps1')
}

Describe 'Health view scaffold' {
    It 'wires the hours and counters routes as built routes, in the sources of the report and the portal, with the page module listed' {
        $serve = [ExchangeLogReport.ReportBuilder].Assembly.GetType('ExchangeLogReport.ServeRead', $true)
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Instance,Static'
        foreach ($name in 'HealthHours', 'HealthCounters') {
            $method = $serve.GetMethod($name, $flags)
            $method | Should -Not -BeNullOrEmpty -Because $name
            $serve.GetField($name + 'Parameters', $flags).GetValue($null) | Should -Contain 'server'
            $serve.GetField($name + 'Aggregate', $flags).GetRawConstantValue() | Should -BeTrue -Because $name
        }
        $flavours = Get-EngineSourceFlavours 'Engine.ViewHealth.cs'
        $flavours.Collection | Should -BeFalse
        $flavours.Report | Should -BeTrue
        $flavours.Portal | Should -BeTrue
        Assert-ModuleListed 'health' $script:Root
    }
}
