#Requires -Version 7.4
# Opens a report page in a hidden headless Edge and measures what the browser does with it: the time to the first draw, the time until the table of the
# messages is complete, the JS heap at each stage (after a garbage collection), the time to open a message in the middle of the list and to compose its
# chronology, and the time to scroll the list to its end. One line of JSON is written. Not a test: a measurement for the reports of a few hundred
# thousand messages (run it where the machine is quiet).
param([Parameter(Mandatory)][string]$ReportHtml, [Parameter(Mandatory)][string]$WorkFolder, [int]$TimeoutSeconds = 900)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Cdp.ps1')
[void][IO.Directory]::CreateDirectory($WorkFolder)
$edge = Start-ExlEdge -WorkFolder $WorkFolder
function Get-Heap {
    [void](Invoke-ExlCdp $edge 'HeapProfiler.collectGarbage' @{} -TimeoutSeconds 120)
    $heap = Invoke-ExlCdp $edge 'Runtime.getHeapUsage' @{}
    [math]::Round($heap.usedSize / 1MB, 1)
}
try {
    $result = [ordered]@{ report = $ReportHtml }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Open-ExlPage -Session $edge -Url ([Uri]::new($ReportHtml).AbsoluteUri)
    if (-not (Wait-ExlJs -Session $edge -Expression 'window.__exlTiming && __exlTiming.firstTab != null' -TimeoutSeconds $TimeoutSeconds)) { throw 'The page did not draw its first table.' }
    $result.firstRenderMs = [int]$watch.Elapsed.TotalMilliseconds
    $result.firstRenderPageMs = [int](Invoke-ExlJs $edge '__exlTiming.firstTab')
    $result.heapAfterFirstRenderMB = Get-Heap
    $watch.Restart()
    if (-not (Wait-ExlJs -Session $edge -Expression '__exlTiming.ready && __exlTiming.ready.messages' -TimeoutSeconds $TimeoutSeconds)) { throw 'The table of the messages was not complete in time.' }
    $result.messagesCompleteMs = [int]$watch.Elapsed.TotalMilliseconds + $result.firstRenderMs
    $opened = Invoke-ExlJs $edge @'
(async () => {
  const tab = [...document.querySelectorAll("#tabs button")].find(b => b.firstChild.textContent === "Messages");
  if (!tab) return false;
  tab.click();
  for (let i = 0; i < 600 && !document.querySelector("#spacer .grid-row"); i++) await new Promise(r => setTimeout(r, 100));
  return !!document.querySelector("#spacer .grid-row");
})()
'@ -TimeoutSeconds 120
    if ($opened -ne $true) { throw 'The Messages tab drew no row.' }
    $result.messagesRows = [int](Invoke-ExlJs $edge '(window.__exlStats && __exlStats.shown) || 0')
    $result.heapAfterMessagesMB = Get-Heap
    # A message in the middle of the list: its row opens, its detail is read from a block, its chronology composed.
    $detail = Invoke-ExlJs $edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), scroller = document.getElementById("viewport");
  const rows = () => document.querySelectorAll("#spacer .grid-row");
  for (let i = 0; i < 100 && rows().length === 0; i++) await sleep(100);
  const t0 = performance.now();
  scroller.scrollTop = Math.floor((scroller.scrollHeight - scroller.clientHeight) / 2);
  await sleep(500);
  const scrolled = performance.now() - t0;
  const row = [...rows()][Math.floor(rows().length / 2)];
  const dialog = document.getElementById("detail");
  const t1 = performance.now();
  row.click();
  for (let i = 0; i < 600 && !(dialog.open && document.querySelector("#detail-body dl")); i++) await sleep(50);
  await sleep(200);
  const opened = performance.now() - t1;
  const chrono = document.querySelector("#detail-body .msg-chrono");
  const out = { scrollMs: Math.round(scrolled), openMs: Math.round(opened - 250), composed: !!chrono, composeMs: window.__exl && __exl.chronology ? Math.round(__exl.chronology.lastMs * 10) / 10 : null, steps: document.querySelectorAll("#detail-body .msg-ev").length };
  dialog.close();
  return out;
})()
'@ -TimeoutSeconds 300
    $result.detail = $detail
    $result.heapAfterDetailMB = Get-Heap
    $result.scrollToEndMs = Invoke-ExlJs $edge @'
(async () => {
  const sleep = ms => new Promise(r => setTimeout(r, ms)), scroller = document.getElementById("viewport");
  const t = performance.now(); scroller.scrollTop = scroller.scrollHeight; await sleep(500); return Math.round(performance.now() - t - 500);
})()
'@
    $result.heapAfterScrollMB = Get-Heap
    $result | ConvertTo-Json -Depth 5 -Compress
} finally { Stop-ExlEdge $edge }
