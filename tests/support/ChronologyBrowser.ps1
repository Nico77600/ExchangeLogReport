# The chronology composer of the page in the test browser (tests\support\Cdp.ps1 must be dot-sourced first). A page holds the module of the package and the
# reason book; the cases are loaded as a script file and composed there, so that a few thousand messages cost one call.

function Get-ExlChronologyFiles {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Work)
    [void][IO.Directory]::CreateDirectory($Work)
    Copy-Item -LiteralPath (Join-Path $Root 'templates\Report.module.chronology.js') -Destination (Join-Path $Work 'chronology.js') -Force
    $reasons = [IO.File]::ReadAllText((Join-Path $Root 'templates\Report.reasons.json'))
    [IO.File]::WriteAllText((Join-Path $Work 'reasons.js'), 'window.__reasons = ' + $reasons + ';', [Text.UTF8Encoding]::new($false))
}

# The page that composes: cases is an array of [id, collected servers, compact data] in window.__cases; golden an array of the expected JSON in window.__golden.
function Start-ExlChronologyPage {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Work)
    Get-ExlChronologyFiles -Root $Root -Work $Work
    $html = @'
<!doctype html><meta charset="utf-8"><title>chronology</title>
<script>window.__exl = {};</script>
<script src="reasons.js"></script>
<script src="chronology.js"></script>
<script src="cases.js"></script>
<script>
window.__book = __exl.chronology.newBook(window.__reasons);
window.__composeOne = (text, collected) => {
  const out = __exl.chronology.compose(JSON.parse(text), { book: window.__book, collected: __exl.chronology.collectedSet(collected) });
  return out === null ? null : JSON.stringify(out);
};
// The same, with the reasons of the test (a text that is not JSON gives a book with no sentence).
window.__composeWith = (text, collected, reasonsText) => {
  let book = window.__book;
  if (reasonsText) { let parsed = null; try { parsed = JSON.parse(reasonsText); } catch { } book = __exl.chronology.newBook(parsed); }
  const out = __exl.chronology.compose(JSON.parse(text), { book, collected: __exl.chronology.collectedSet(collected) });
  return out === null ? null : JSON.stringify(out);
};
window.__compare = (limit) => {
  const bad = []; let ok = 0;
  const cases = window.__cases || [], golden = window.__golden || [];
  for (let i = 0; i < cases.length; i++) {
    const [id, collected, text] = cases[i];
    let got = null, error = null;
    if (text !== "null") { try { got = window.__composeOne(text, collected); } catch (e) { error = String(e && e.stack || e); } }
    const expected = golden[i] === "null" ? null : JSON.stringify(JSON.parse(golden[i]));
    if (error === null && got === expected) { ok++; continue; }
    if (bad.length < limit) {
      let at = 0; const a = expected || "", b = got || "";
      while (at < a.length && a[at] === b[at]) at++;
      bad.push({ id, error, expected: a.slice(Math.max(0, at - 120), at + 200), got: b.slice(Math.max(0, at - 120), at + 200) });
    }
  }
  return JSON.stringify({ total: cases.length, ok, failed: cases.length - ok, bad });
};
</script>
'@
    [IO.File]::WriteAllText((Join-Path $Work 'compose.html'), $html, [Text.UTF8Encoding]::new($false))
}

# Writes cases.js for the page: lines of "id TAB collected-json TAB data" (the output of Invoke-ChronologyCases.ps1) and the golden lines of the same ids.
function Write-ExlChronologyCases {
    param([Parameter(Mandatory)][string]$Work, [Parameter(Mandatory)][string[]]$NewLines, [Parameter(Mandatory)][string[]]$GoldenLines)
    $golden = [Collections.Generic.Dictionary[string, string]]::new()
    foreach ($l in $GoldenLines) { $a = $l.IndexOf("`t"); $b = $l.IndexOf("`t", $a + 1); $golden[$l.Substring(0, $a)] = $l.Substring($b + 1) }
    $cases = [Text.StringBuilder]::new('window.__cases = [')
    $expected = [Text.StringBuilder]::new('window.__golden = [')
    $first = $true
    foreach ($l in $NewLines) {
        $a = $l.IndexOf("`t"); $b = $l.IndexOf("`t", $a + 1)
        $id = $l.Substring(0, $a)
        if (-not $golden.ContainsKey($id)) { throw "No golden output for the case $id." }
        if (-not $first) { [void]$cases.Append(','); [void]$expected.Append(',') }
        $first = $false
        [void]$cases.Append('[').Append([Text.Json.JsonSerializer]::Serialize[string]($id)).Append(',').Append($l.Substring($a + 1, $b - $a - 1)).Append(',').Append([Text.Json.JsonSerializer]::Serialize[string]($l.Substring($b + 1))).Append(']')
        [void]$expected.Append([Text.Json.JsonSerializer]::Serialize[string]($golden[$id]))
    }
    [void]$cases.Append('];'); [void]$expected.Append('];')
    # A script file never holds the end of a script element, and U+2028 is no line break to a script: the text is written as it is, escaped by the serializer.
    [IO.File]::WriteAllText((Join-Path $Work 'cases.js'), $cases.ToString() + "`n" + $expected.ToString(), [Text.UTF8Encoding]::new($false))
}

# The composed chronology of one message (the JSON text, null when none) from its compact data.
function Invoke-ExlCompose {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Data, [string[]]$Collected = @(), [string]$Reasons = $null)
    $list = ConvertTo-Json -InputObject @($Collected) -Compress
    $literal = [Text.Json.JsonSerializer]::Serialize[string]($Data)
    $reasonsLiteral = if ($Reasons) { [Text.Json.JsonSerializer]::Serialize[string]($Reasons) } else { 'null' }
    Invoke-ExlJs $Session "window.__composeWith($literal, $list, $reasonsLiteral)"
}

# The words the book gives to an enhanced status code of a text (null when it gives none).
function Get-ExlWords {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Reasons, [Parameter(Mandatory)][string]$Status)
    $book = [Text.Json.JsonSerializer]::Serialize[string]($Reasons)
    $text = [Text.Json.JsonSerializer]::Serialize[string]($Status)
    Invoke-ExlJs $Session "__exl.chronology.words(__exl.chronology.newBook(JSON.parse($book)), $text)"
}
