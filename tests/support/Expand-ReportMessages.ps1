#Requires -Version 7.4
# Makes a report with more messages from a report with fewer: the data files of the messages (summary chunks and detail blocks) of a report in the
# folder layout are written again, once for each copy, with the rows renumbered, and the description of the report is told the new count. Everything
# else in the report stays as it is. The copies repeat the same messages, which is all a measurement of the page needs: how long it takes to open the
# report and what the browser holds, for a report of that many messages.
param([Parameter(Mandatory)][string]$ReportFolder, [Parameter(Mandatory)][int]$Copies, [Parameter(Mandatory)][string]$OutputFolder)
$ErrorActionPreference = 'Stop'
if (-not ('ExlCrc32' -as [type])) {
    Add-Type -TypeDefinition @'
public static class ExlCrc32
{
    static readonly uint[] Table = Make();
    static uint[] Make() { var t = new uint[256]; for (uint n = 0; n < 256; n++) { uint c = n; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[n] = c; } return t; }
    public static uint Of(byte[] b) { uint c = 0xFFFFFFFFu; for (int i = 0; i < b.Length; i++) c = Table[(c ^ b[i]) & 0xFF] ^ (c >> 8); return ~c; }
}
'@
}
$latin1 = [Text.Encoding]::Latin1
$htmlFile = Get-ChildItem -LiteralPath $ReportFolder -Filter '*.html' -File | Select-Object -First 1
$html = [IO.File]::ReadAllText($htmlFile.FullName, [Text.Encoding]::UTF8)
$open = '<script id="report-meta" type="application/json">'
$at = $html.IndexOf($open); $end = $html.IndexOf('</script>', $at)
if ($at -lt 0 -or $end -lt 0) { throw 'The page holds no description.' }
$meta = $html.Substring($at + $open.Length, $end - $at - $open.Length) | ConvertFrom-Json -Depth 50
$folderName = $meta.data.folder
if (-not $folderName) { throw 'The report is not in the folder layout (Report.HtmlLayout = Folder).' }
$messages = $meta.datasets.messages
$rows = [long]$messages.rows
$inData = Join-Path $ReportFolder $folderName; $outData = Join-Path $OutputFolder $folderName
[void][IO.Directory]::CreateDirectory($outData)
foreach ($f in Get-ChildItem -LiteralPath $inData -File) { if ($f.Name -notmatch '^[sd]-messages-') { Copy-Item -LiteralPath $f.FullName -Destination $outData } }
foreach ($extra in Get-ChildItem -LiteralPath $ReportFolder -File -Force) { if ($extra.Name -ne $htmlFile.Name -and $extra.Name -like '.exl*') { Copy-Item -LiteralPath $extra.FullName -Destination $OutputFolder } }

$isMessages = { param($f) $f.set -eq 'messages' }
$sequence = @{ c = 0; d = 0 }
$made = @{ c = [Collections.Generic.List[object]]::new(); d = [Collections.Generic.List[object]]::new() }
foreach ($kind in 'c', 'd') {
    $sources = @($meta.data.files | Where-Object { $_.set -eq 'messages' -and $_.kind -eq $kind })
    for ($t = 0; $t -lt $Copies; $t++) {
        foreach ($f in $sources) {
            $sequence[$kind]++
            $name = $(if ($kind -eq 'c') { 's-' } else { 'd-' }) + 'messages-' + ([string]$sequence[$kind]).PadLeft(3, '0') + '.js'
            $text = [IO.File]::ReadAllText((Join-Path $inData $f.name), $latin1)
            $shift = [long]$t * $rows
            $text = [regex]::Replace($text, '^__exl\.file\("([^"]*)","[^"]*"\);', { param($m) '__exl.file("' + $m.Groups[1].Value + '","' + $name + '");' }, 'None')
            if ($shift -ne 0) { $text = [regex]::Replace($text, '(?m)^__exl\.push\("(\w)","(\w+)",(\d+),', { param($m) '__exl.push("' + $m.Groups[1].Value + '","' + $m.Groups[2].Value + '",' + ([long]$m.Groups[3].Value + $shift) + ',' }) }
            $bytes = $latin1.GetBytes($text)
            [IO.File]::WriteAllBytes((Join-Path $outData $name), $bytes)
            $entry = $f | ConvertTo-Json -Depth 5 | ConvertFrom-Json -Depth 5
            $entry.name = $name; $entry.first = [long]$f.first + $shift; $entry.bytes = $bytes.Length; $entry.crc = [ExlCrc32]::Of($bytes)
            $made[$kind].Add($entry)
        }
    }
}
$ordered = [Collections.Generic.List[object]]::new()
$done = @{ c = $false; d = $false }
foreach ($f in $meta.data.files) {
    if ($f.set -ne 'messages') { $ordered.Add($f); continue }
    if (-not $done[$f.kind]) { $done[$f.kind] = $true; $ordered.AddRange($made[$f.kind]) }
}
$meta.data.files = @($ordered)
$messages.rows = $rows * $Copies; $messages.total = [long]$messages.total * $Copies
$json = $meta | ConvertTo-Json -Depth 50 -Compress
$json = $json.Replace('<', '<').Replace('>', '>').Replace('&', '&')
[IO.File]::WriteAllText((Join-Path $OutputFolder $htmlFile.Name), $html.Substring(0, $at + $open.Length) + $json + $html.Substring($end), [Text.UTF8Encoding]::new($false))
[pscustomobject]@{ Messages = $messages.rows; Files = $ordered.Count; DataBytes = ($ordered | Measure-Object bytes -Sum).Sum; Html = (Join-Path $OutputFolder $htmlFile.Name) } | ConvertTo-Json -Compress
