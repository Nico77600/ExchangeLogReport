# The end of the data of every demonstration or synthetic database that a browser or showcase test builds (New-DemoDatabase.ps1 -End): one fixed instant, defined here
# once, so that no test depends on the day or the hour at which it runs. The periods that such a test asks for are counted from this instant too.
# ELR_TEST_DEMO_END (an instant in UTC, for example 2026-12-02T23:00:00Z) replaces it for a run that checks the tests against another one.
function Get-DemoEnd {
    $override = [Environment]::GetEnvironmentVariable('ELR_TEST_DEMO_END')
    if ($override) { return [datetime]::Parse($override, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal) }
    return [datetime]::new(2026, 12, 2, 12, 0, 0, [DateTimeKind]::Utc)
}
