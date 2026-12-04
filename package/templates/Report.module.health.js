// Page module "health": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the Health view. No performance counter is collected: the overview, Hour by hour and Counters say so, one line per server. Databases does not
// need a counter: it draws the size, the growth and the free space of each database from the daily readings of the collection (a report reads them from
// ext.views.databases, the portal from /api/health/databases). What the data covers draws what the logs cover (a report reads it from ext.onboarding, the
// portal from /api/coverage). The Health view of Edge Transport servers has the same views without Databases (an Edge Transport server has no mailbox database), and its overview
// has the tiles of the transport and of the machine; the size of its queue database is in its queue card of Mail flow, which a tile opens.
(__exl.modules = __exl.modules || []).push({ name: "health", async init(api) {
  const { make } = api, doc = document;
  const help = api.help || {}, words = help.panels || {}, C = help.coverage || {};
  const asArray = v => Array.isArray(v) ? v : [];
  const text = (o, k, d = "") => o && typeof o === "object" && typeof o[k] === "string" ? o[k] : d;
  const fill = (template, values) => String(template).replace(/\{(\w+)\}/g, (m, k) => values[k] == null ? m : String(values[k]));
  const minutes = seconds => api.stamp(seconds).slice(0, 16);

  api.css(`
.hl-servers { margin: 0 0 12px; padding-left: 20px; line-height: 1.7; }
.hl-servers .muted { margin-left: 4px; }
.hl-link { background: none; border: 0; padding: 0; color: var(--cp-link); font: inherit; text-decoration: underline; cursor: pointer; }
.hl-link:hover { color: var(--cp-accent); }
.hl-note { margin: 0; font-size: 12.5px; color: var(--cp-text-muted); }
.exl-cov-track { fill: var(--cp-neutral-soft); stroke: var(--cp-border-strong); stroke-dasharray: 3 3; stroke-width: 0.6; }
.exl-cov-data { fill: var(--cp-accent); }
.exl-cov-data.exl-cov-quiet { opacity: 0.45; }
.exl-cov-label { fill: var(--cp-text); font-size: 11px; }
.exl-cov-day { fill: var(--cp-text-muted); font-size: 10px; }
.exl-cov-none { fill: var(--cp-text-muted); font-size: 10px; }
.exl-cov-grid { stroke: var(--cp-border); }
.exl-cov-period { fill: none; stroke: var(--cp-border-strong); stroke-width: 1; }
`);

  // ---- What the data covers: one line per server and kind of log, one cell per day of the period, and a last line per server for its performance counters.
  const familyKind = { ClientAccess: text(C, "kindClientAccess", "client access"), Mail: text(C, "kindMail", "mail") };
  function coverageStrip(rows, data) {
    const ns = "http://www.w3.org/2000/svg", n = Math.max(1, data.periodDays), left = 260, width = 960, rowHeight = 26, top = 22;
    const svg = doc.createElementNS(ns, "svg"), W = left + width + 10, H = top + rows.length * rowHeight + 6;
    svg.setAttribute("viewBox", `0 0 ${W} ${H}`); svg.setAttribute("width", "100%"); svg.setAttribute("role", "img");
    svg.setAttribute("aria-label", text(words, "coverage", "What the data covers"));
    const add = (tag, attrs, content) => { const e = doc.createElementNS(ns, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (content != null) e.textContent = content; svg.append(e); return e; };
    const x = i => left + i / n * width, cell = width / n;
    const [yy, mm, dd] = String(data.firstDay || "").split("-").map(Number), start = Date.UTC(yy || 1970, (mm || 1) - 1, dd || 1);
    const every = Math.max(1, Math.ceil(56 / cell));
    for (let i = 0; i <= n; i++) {
      add("line", { x1: x(i), x2: x(i), y1: top - 4, y2: top + rows.length * rowHeight, class: "exl-cov-grid" });
      if (i < n && i % every === 0) { const d = new Date(start + i * 86400000); add("text", { x: x(i) + 3, y: top - 8, class: "exl-cov-day" }, `${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(d.getUTCDate()).padStart(2, "0")}`); }
    }
    rows.forEach((r, k) => {
      const y = top + 4 + k * rowHeight;
      let label = fill(text(C, r.family === "Mail" ? "rowMail" : r.family === "Counters" ? "rowCounters" : "rowClientAccess"), { server: r.server });
      if (r.noiseOnly) label += " " + text(C, r.family === "Mail" ? "systemOnly" : "probesOnly");
      const days = asArray(r.days), count = days.reduce((a, b) => a + (b ? 1 : 0), 0);
      const name = add("text", { x: 0, y: y + 11, class: "exl-cov-label" }, label.length > 44 ? label.slice(0, 43) + "…" : label);
      const noFunction = r.functions ? api.functions(r.family === "Mail" ? "mailNotCollected" : "clientAccessNotCollected", { functions: r.functions }) : "";
      const note = r.family === "Counters" ? (r.note || text(C, "notCollected")) : noFunction;
      const tooltip = doc.createElementNS(ns, "title"); tooltip.textContent = note ? `${label}: ${note}` : `${label}: ${count} / ${n}`; name.append(tooltip);
      add("rect", { x: left, y, width, height: 14, rx: 4, class: "exl-cov-track" });
      if (note) { add("text", { x: left + 8, y: y + 11, class: "exl-cov-none" }, note.length > 150 ? note.slice(0, 149) + "…" : note); return; }
      for (let i = 0; i < n;) {
        if (!days[i]) { i++; continue; }
        let j = i; while (j < n && days[j]) j++;
        add("rect", { x: x(i), y, width: x(j) - x(i), height: 14, rx: 4, class: r.noiseOnly ? "exl-cov-data exl-cov-quiet" : "exl-cov-data" });
        i = j;
      }
    });
    add("rect", { x: left, y: top - 4, width, height: rows.length * rowHeight + 4, class: "exl-cov-period" });
    return svg;
  }
  const unavailable = (body, reason) => body.replaceChildren(make("p", "muted", fill(text(help.emptyStates, "moduleNotAvailable", "This part of the page is not available: {reason}."), { reason: reason || "" })));
  async function drawCoverage(body) {
    body.replaceChildren(make("p", "muted", "Loading..."));
    let d;
    try { d = await (api.served ? api.get("/api/coverage") : api.ext("onboarding")); }
    catch (error) { unavailable(body, error && error.message ? error.message : "the call failed"); return; }
    if (!d || d.available !== true || !asArray(d.coverage).length || !(d.periodDays > 0)) { unavailable(body, (d && d.reason) || "no log of these servers was read for this selection"); return; }
    body.replaceChildren(make("p", "muted", text(C, "intro")));
    const withData = d.periodDays - (d.daysWithoutData || 0);
    body.append(make("p", null, fill(text(C, "requested"), { start: api.meta.periodStart, end: api.meta.periodEnd, p: api.number(d.periodDays), d: api.number(withData) })));
    const rows = asArray(d.coverage).slice();
    let overview = null;
    try { overview = await overviewAnswer(); } catch (error) { overview = null; }
    const counterOf = new Map(asArray(overview && overview.servers).map(s => [lower(s.server), s]));
    for (const server of [...new Set(rows.map(r => r.server))]) {
      const c = counterOf.get(lower(server));
      rows.push({ server, family: "Counters", days: [], note: c && c.collected ? (c.recognised || text(C, "countersCollected")) : "" });
    }
    body.append(coverageStrip(rows, d));
    const legend = make("div", "legend");
    for (const [label, style] of [[text(C, "legendData"), "var(--cp-accent)"], [text(C, "legendNoData"), "var(--cp-neutral-soft)"]]) {
      const s = make("span", null, label), i = make("i"); i.style.background = style; if (style !== "var(--cp-accent)") i.style.border = "1px dashed var(--cp-border-strong)"; s.prepend(i); legend.append(s);
    }
    body.append(legend);
    if (d.firstLine && d.lastLine) {
      const where = l => `${l.server}, ${familyKind[l.family] || l.family}`;
      body.append(make("p", "muted", fill(text(C, "firstLast"), { first: minutes(d.firstLine.time), firstWhere: where(d.firstLine), last: minutes(d.lastLine.time), lastWhere: where(d.lastLine) })));
    }
    if (d.daysWithoutData > 0) body.append(make("p", null, fill(text(C, "gaps"), { g: api.number(d.daysWithoutData), p: api.number(d.periodDays) })));
    const sinceKey = { connections: "sinceConnections", tlsDetail: "sinceTls", customData: "sinceCustomData" };
    for (const n of asArray(d.since)) if (sinceKey[n.id] && C[sinceKey[n.id]]) body.append(make("p", "muted", fill(C[sinceKey[n.id]], { date: api.stamp(n.time).slice(0, 10) })));
  }

  // ---- The counters: the answers of the report (ext.views) or of the portal, each read once. Hour by hour and Counters read their own answer when they open.
  const NONE = api.functions("countersNotCollected") || "No performance counter is collected on this server.";
  const memo = new Map();
  const answer = (key, path) => {
    if (!memo.has(key)) memo.set(key, Promise.resolve(api.served ? api.get(path) : api.ext("views").then(v => (v && v[key]) || { available: false, reason: "this report holds no data for this part" }))
      .catch(error => ({ available: false, reason: error && error.message ? error.message : "the call failed" })));
    return memo.get(key);
  };
  const overviewAnswer = () => answer("health", "/api/views/health").then(o => { noteRoles(o); return o; });
  const hoursAnswer = () => answer("healthHours", "/api/health/hours").then(o => { noteRoles(o); return o; });
  const countersAnswer = () => answer("healthCounters", "/api/health/counters").then(o => { noteRoles(o); return o; });
  const lower = s => String(s == null ? "" : s).toLowerCase();
  const inScope = name => { const s = api.served ? "" : lower(api.scope().server); return !s || lower(name) === s; };
  const UNITS = { percent: "%", seconds: "s", "requests per second": "/s", "operations per second": "/s" };
  const num = (v, digits = 1) => v == null ? "-" : Number(v).toLocaleString("en-GB", { maximumFractionDigits: digits });
  // The time of a disk is a fraction of a second: it is shown in milliseconds.
  const inMilliseconds = def => !!def && def.unit === "seconds" && /^Avg\. Disk sec\//.test(def.name || "");
  const withUnit = (def, v) => v == null ? "-" : inMilliseconds(def) ? `${num(v * 1000)} ms` : `${num(v)}${def && def.unit ? ` ${UNITS[def.unit] || def.unit}` : ""}`;
  const catalogueOf = o => new Map(asArray(o && o.catalogue).map(c => [c.id, c]));
  const counterName = def => def ? `${def.object}: ${def.name}` : "";
  // A threshold as the page says it: the limit and, where the counter is judged on the average of the hour or below its limit, how.
  const thresholdText = def => {
    if (!def || def.threshold == null) return "no published threshold";
    const under = def.direction === "under", average = def.basis === "average";
    const limit = def.threshold === 0 ? `none, ${withUnit(def, 0)} at any time` : `${under ? "over" : "under"} ${withUnit(def, def.threshold)}`;
    return average ? `${limit}, hourly average` : limit;
  };
  // The state of a figure against the threshold of its counter, as the engine judges it: the figure is the hourly average for a counter judged on its average, else the highest value.
  const counterState = (def, average, highest) => {
    if (!def || def.threshold == null) return "none";
    const f = def.basis === "average" ? average : highest, t = def.threshold, under = def.direction === "under";
    if (under ? f < t : f > t) return "over";
    return t !== 0 && (under ? f <= t / 0.8 : f >= 0.8 * t) ? "near" : "ok";
  };
  const edgeNames = new Set();
  const isEdge = server => !!api.meta.edge || edgeNames.has(lower(server));
  const noteRoles = o => { for (const s of asArray(o && o.servers)) if (s && s.role === "Edge") edgeNames.add(lower(s.server)); };
  const noneText = s => s && s.newest ? (api.functions("countersNewest", { time: minutes(s.newest) }) || `${NONE} The newest sample is from ${minutes(s.newest)}.`) : NONE;
  const dayStart = seconds => seconds - ((seconds % 86400) + 86400) % 86400;
  const dayName = seconds => api.stamp(seconds).slice(5, 10);
  const stateWord = { over: "Over threshold", near: "Near threshold", ok: "Within threshold", none: "No threshold" };
  const stateTone = { over: "bad", near: "warn", ok: "good", none: "" };
  const levelWord = { a: "Within thresholds", b: "Near a threshold", c: "Over a threshold", d: "Over twice a threshold", u: "No counter with a threshold", ".": "No sample" };
  const levelTone = { a: "good", b: "warn", c: "warn", d: "bad", u: "", ".": "" };
  const pill = (text, tone) => make("span", `pill${tone ? ` ${tone}` : ""}`, text);
  const NS = "http://www.w3.org/2000/svg";

  api.css(`
.hl-tiles { display:grid; grid-template-columns:repeat(auto-fit,minmax(200px,1fr)); gap:16px; margin:0 0 16px; }
.hl-tiles button.tile { font:inherit; cursor:pointer; text-align:left; }
.hl-tiles .tile strong { font-size:28px; }
.hl-tiles .tile .go { margin-top:10px; color:var(--cp-link); font-size:11px; }
.hl-tiles .tile.hl-warn strong { color:var(--cp-warning); } .hl-tiles .tile.hl-bad strong { color:var(--cp-danger); }
.hl-panel { background:var(--cp-surface); border:1px solid var(--cp-border); border-radius:14px; padding:16px; margin-bottom:16px; min-width:0; }
.hl-panel h3 { margin:0 0 8px; font-size:15px; } .hl-panel h4 { margin:14px 0 6px; font-size:13px; }
.hl-scroll { overflow-x:auto; max-width:100%; }
.hl-table { border-collapse:collapse; width:100%; font-size:13px; }
.hl-table th { text-align:left; font-weight:600; padding:5px 8px; border-bottom:1px solid var(--cp-border-strong); white-space:nowrap; }
.hl-table th button { font:inherit; font-weight:600; padding:0; border:0; background:none; color:inherit; cursor:pointer; }
.hl-table th button[aria-sort="ascending"]::after { content:" \\25B2"; font-size:10px; } .hl-table th button[aria-sort="descending"]::after { content:" \\25BC"; font-size:10px; }
.hl-table td { padding:5px 8px; border-bottom:1px solid var(--cp-border); vertical-align:top; }
.hl-table .num { text-align:right; font-variant-numeric:tabular-nums; }
.hl-table tr.hl-open { cursor:pointer; } .hl-table tr.hl-open:hover td, .hl-table tr.hl-open:focus td { background:var(--cp-neutral-soft); }
.hl-table tr.hl-detail > td { background:var(--cp-neutral-soft); padding:12px 16px; }
.hl-days { display:flex; flex-wrap:wrap; gap:6px; margin:0 0 12px; }
.hl-days button { font:inherit; font-size:12px; padding:3px 10px; border:1px solid var(--cp-border-strong); border-radius:999px; background:var(--cp-surface); color:var(--cp-text); cursor:pointer; }
.hl-days button[aria-pressed="true"] { background:var(--cp-accent); color:var(--cp-accent-fg); border-color:var(--cp-accent); }
.hl-heat { display:grid; grid-template-columns:150px repeat(24, minmax(16px, 1fr)); gap:3px; align-items:center; min-width:560px; }
.hl-heat .hl-h { font-size:10px; color:var(--cp-text-muted); text-align:center; } .hl-heat .hl-s { font-size:13px; font-weight:600; padding-right:8px; display:flex; flex-wrap:wrap; align-items:center; gap:2px 6px; overflow-wrap:anywhere; line-height:1.3; }
.hl-heat .hl-none { grid-column:span 24; font-size:12.5px; color:var(--cp-text-muted); }
.hl-cell { height:22px; border:1px solid transparent; border-radius:4px; padding:0; cursor:pointer; background:var(--cp-neutral-soft); }
.hl-cell.a { background:var(--cp-success-soft); } .hl-cell.b { background:var(--cp-warning-soft); border-color:var(--cp-warning); } .hl-cell.c { background:var(--cp-warning); } .hl-cell.d { background:var(--cp-danger); }
.hl-cell.u { background:var(--cp-neutral-soft); } .hl-cell.empty { background:transparent; border:1px dashed var(--cp-border-strong); cursor:default; }
.hl-cell.sel { outline:2px solid var(--cp-text); outline-offset:1px; }
.hl-legend { display:flex; gap:16px; flex-wrap:wrap; font-size:11px; color:var(--cp-text-muted); margin:8px 0; } .hl-legend i { display:inline-block; width:10px; height:10px; border-radius:3px; margin-right:6px; vertical-align:-1px; }
.hl-around { display:flex; flex-wrap:wrap; gap:8px; margin:8px 0 4px; } .hl-around button { font-size:12px; padding:6px 12px; }
.hl-head { display:flex; align-items:center; gap:10px; flex-wrap:wrap; margin-bottom:6px; }
.hl-chart { max-width:780px; } .hl-chart svg { display:block; width:100%; height:auto; } .hl-chart svg text { fill:var(--cp-text-muted); font:11px "Segoe UI", system-ui, sans-serif; }
.hl-chart .hl-grid { stroke:var(--cp-border); stroke-width:1; } .hl-chart .hl-line { fill:none; stroke:var(--cp-accent); stroke-width:1.8; } .hl-chart .hl-max { fill:none; stroke:var(--cp-link); stroke-width:1.2; stroke-dasharray:4 3; }
.hl-chart .hl-thr { stroke:var(--cp-warning); stroke-width:1.2; stroke-dasharray:5 3; } .hl-chart .hl-mark { stroke:var(--cp-text); stroke-width:1; } .hl-chart .hl-dot { fill:var(--cp-accent); }
.hl-filters { display:flex; flex-wrap:wrap; gap:10px; align-items:center; margin:0 0 10px; font-size:13px; } .hl-filters select { font:inherit; }
.hl-empty { border:1px dashed var(--cp-border-strong); border-radius:12px; padding:14px 16px; }
`);

  const link = (label, target) => { const b = make("button", "hl-link", label); b.type = "button"; b.addEventListener("click", () => api.nav(target)); return b; };

  // A line chart: values are numbers or null (a gap); a second series is drawn dashed; the threshold is a line; ticks are { i, label }.
  function lineChart(o) {
    const W = 780, H = o.height || 190, M = { l: 62, r: 12, t: 10, b: 24 }, iw = W - M.l - M.r, ih = H - M.t - M.b;
    const n = Math.max(1, ...o.series.map(s => s.values.length));
    const all = o.series.flatMap(s => s.values).filter(v => v != null).concat(o.threshold != null ? [o.threshold] : []);
    const top = Math.max(1, ...all) * 1.08;
    const svg = doc.createElementNS(NS, "svg"), add = (tag, attrs, content) => { const e = doc.createElementNS(NS, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (content != null) e.textContent = content; svg.append(e); return e; };
    svg.setAttribute("viewBox", `0 0 ${W} ${H}`); svg.setAttribute("role", "img"); svg.setAttribute("aria-label", o.label);
    const x = i => M.l + (n <= 1 ? iw / 2 : i / (n - 1) * iw), y = v => M.t + ih - v / top * ih;
    for (let k = 0; k <= 4; k++) { const v = top / 4 * k; add("line", { x1: M.l, x2: W - M.r, y1: y(v), y2: y(v), class: "hl-grid" }); add("text", { x: M.l - 6, y: y(v) + 4, "text-anchor": "end" }, o.format ? o.format(v) : num(v)); }
    for (const t of o.ticks || []) add("text", { x: x(t.i), y: H - 6, "text-anchor": t.i === 0 ? "start" : t.i >= n - 1 ? "end" : "middle" }, t.label);
    if (o.threshold != null) { add("line", { x1: M.l, x2: W - M.r, y1: y(o.threshold), y2: y(o.threshold), class: "hl-thr" }); add("text", { x: W - M.r - 4, y: y(o.threshold) - 5, "text-anchor": "end" }, o.thresholdLabel || "threshold"); }
    for (const s of o.series) {
      let path = "", pieces = 0;
      s.values.forEach((v, i) => { if (v == null) { path += "|"; return; } path += `${path === "" || path.endsWith("|") ? "M" : "L"}${x(i).toFixed(1)} ${y(v).toFixed(1)}`; });
      for (const piece of path.split("|")) if (piece.length > 1) { pieces++; if (piece.includes("L")) add("path", { d: piece, class: s.cls }); }
      s.values.forEach((v, i) => { if (v != null && s.values[i - 1] == null && s.values[i + 1] == null) add("circle", { cx: x(i), cy: y(v), r: 2.5, class: "hl-dot" }); });
    }
    if (o.mark != null && o.mark >= 0 && o.mark < n) add("line", { x1: x(o.mark), x2: x(o.mark), y1: M.t, y2: M.t + ih, class: "hl-mark" });
    const wrap = make("div", "hl-chart"); wrap.append(svg);
    return wrap;
  }

  // ---- Overview ------------------------------------------------------------------------------------------------------------------------------
  function tile(label, value, note, go, click, tone) {
    const b = make("button", `tile${tone ? ` hl-${tone}` : ""}`); b.type = "button";
    b.append(make("span", "tile-label", label), make("strong", null, value), make("small", null, note), make("small", "go", go));
    b.addEventListener("click", click);
    return b;
  }
  function serverLines(servers) {
    const list = make("ul", "hl-servers");
    for (const s of servers) { const li = make("li"), name = make("b", null, s.server); name.dataset.server = s.server; li.append(name, doc.createTextNode(` — ${noneText(s)}`)); list.append(li); }
    return list;
  }
  const projectionText = d => d.projection === "Days" ? `about ${num(d.daysLeft, 0)} ${d.daysLeft === 1 ? "day" : "days"} left` : d.projection === "OverYear" ? "more than a year left" : "";

  // The tiles of the Edge role: the processor, the committed memory and the disk writes at their worst hour (the figure each threshold judges), and the volume of the queue database, which opens its card in Mail flow.
  function edgeTiles(tiles, t, cat) {
    const at = (x, label, def, shown, note) => tiles.append(tile(label, shown, `${note}, ${x.server}`, "Opens that server at that hour", () => api.nav({ view: "health", sub: "hours", focus: { server: x.server, hour: x.hour } }),
      def && def.threshold != null && counterState(def, x.value, x.value) === "over" ? "warn" : ""));
    if (t.processor) at(t.processor, "Processor", cat.get(14), withUnit(cat.get(14), t.processor.value), "Worst hour, hourly average");
    if (t.memory) at(t.memory, "Memory in use", cat.get(17), withUnit(cat.get(17), t.memory.value), "Committed memory, worst hour");
    if (t.diskWrites) {
      const x = t.diskWrites, def = cat.get(20);
      tiles.append(tile("Slowest disk writes", withUnit(def, x.value), `Worst hour, hourly average, ${x.server}`, "Opens Counters, Machine", () => api.nav({ view: "health", sub: "counters", focus: { family: "Machine" } }), counterState(def, x.value, x.value) === "over" ? "warn" : ""));
    }
    if (t.queueVolume) {
      const x = t.queueVolume;
      tiles.append(tile("Least free space, queue database volume", `${num(x.freePercent)} %`, `${x.server}: ${api.bytes(x.free)} free of ${api.bytes(x.total)}`, "Opens its queue database in Mail flow", () => api.nav({ view: "mail", sub: "queues", focus: { server: x.server, part: "qm-" + lower(x.server) } }), x.freePercent < 15 ? "warn" : ""));
    }
  }

  function drawOverview(body, o) {
    body.replaceChildren();
    if (!o || o.available === false) { unavailable(body, o && o.reason); return; }
    const servers = asArray(o.servers).filter(s => inScope(s.server)), here = servers.filter(s => s.collected);
    if (!servers.length) { body.append(make("p", null, NONE)); return; }
    if (!here.length) {
      body.append(make("div", "hl-empty", ""));
      const box = body.lastChild; box.append(serverLines(servers));
      if (!o.edge) {
        const p = make("p", "hl-note"); p.append(doc.createTextNode("The size and the free space of the databases are in "), link("Databases", { view: "health", sub: "databases" }), doc.createTextNode("."));
        box.append(p);
      }
      box.append(coverageLink());
      return;
    }
    const t = o.tiles || {}, cat = catalogueOf(o), tiles = make("div", "hl-tiles");
    const w = t.within || { ok: 0, total: 0, over: [] };
    tiles.append(tile("Servers within thresholds", `${num(w.ok, 0)} / ${num(w.total, 0)}`, w.over.length ? `Over a threshold: ${w.over.join(", ")}` : "No counter over its threshold", "Opens Hour by hour", () => api.nav({ view: "health", sub: "hours" }), w.over.length ? "warn" : ""));
    tiles.append(tile("Counters over a threshold", num(t.countersOver, 0), "At least one hour over, per server and counter", "Opens Counters, these only", () => api.nav({ view: "health", sub: "counters", focus: { over: true } }), t.countersOver ? "warn" : ""));
    if (o.edge) edgeTiles(tiles, t, cat);
    if (t.mapi) tiles.append(tile("Client access latency (MAPI over HTTP)", withUnit(cat.get(22), t.mapi.value), `Worst hour, ${t.mapi.server}`, "Opens that server at that hour", () => api.nav({ view: "health", sub: "hours", focus: { server: t.mapi.server, hour: t.mapi.hour } })));
    if (t.slowestDatabase) {
      const d = t.slowestDatabase;
      tiles.append(tile("Slowest database", `${num(d.value)} ms`, `${d.database} on ${d.server}, database reads, threshold ${num(d.threshold, 0)} ms`, "Opens Databases", () => api.nav({ view: "health", sub: "databases" }), d.value > d.threshold ? "bad" : ""));
    }
    if (t.leastFree) {
      const d = t.leastFree;
      tiles.append(tile("Least free space of a database", `${num(d.freePercent)} %`, `${d.database} on ${d.server}: ${api.bytes(d.free)} free${projectionText(d) ? `, ${projectionText(d)}` : ""}`, "Opens Databases, least free space first", () => api.nav({ view: "health", sub: "databases" }), d.low ? "bad" : ""));
    }
    if (t.ldap) tiles.append(tile("LDAP search time", withUnit(cat.get(42), t.ldap.value), `Worst hour, threshold ${num(cat.get(42) && cat.get(42).threshold, 0)} ms`, "Opens Counters, Directory and sign-in", () => api.nav({ view: "health", sub: "counters", focus: { family: "Directory and sign-in" } }), t.ldap.value > (cat.get(42) && cat.get(42).threshold) ? "bad" : ""));
    body.append(tiles);

    const panel = make("section", "hl-panel"), days = asArray(o.days), first = Math.max(0, days.length - 62);
    panel.append(make("h3", null, "Hours over a threshold, per server and day"));
    const cap = make("p", "hl-note"); cap.append(doc.createTextNode("Click a figure to open that day hour by hour. Back pressure and queues are in "), link("Mail flow › Queues over time", { view: "mail", sub: "queues" }), doc.createTextNode("."));
    panel.append(cap);
    const wrap = make("div", "hl-scroll"), table = make("table", "hl-table mini"), head = make("tr");
    head.append(make("th", null, "Server"));
    for (let i = first; i < days.length; i++) head.append(make("th", "num", dayName(days[i])));
    table.append(head);
    for (const s of servers) {
      const tr = make("tr"), name = make("td", null, s.server); name.dataset.server = s.server; tr.append(name);
      if (!s.collected) { const td = make("td", "muted", noneText(s)); td.colSpan = Math.max(1, days.length - first); tr.append(td); table.append(tr); continue; }
      for (let i = first; i < days.length; i++) {
        const count = asArray(s.daysOver)[i] || 0, td = make("td", "num");
        if (count) { const b = make("button", "hl-link"); b.type = "button"; b.append(pill(num(count, 0), "warn")); b.addEventListener("click", () => api.nav({ view: "health", sub: "hours", focus: { server: s.server, hour: days[i], day: true } })); td.append(b); }
        else td.textContent = "0";
        tr.append(td);
      }
      table.append(tr);
    }
    wrap.append(table); panel.append(wrap);
    if (first > 0) panel.append(make("p", "hl-note", `The last 62 days of the period are shown.`));
    for (const s of servers) if (s.gap) panel.append(make("p", "hl-note", `${s.server}: ${s.gap}.`));
    body.append(panel, coverageLink());
  }

  // ---- Hour by hour ----------------------------------------------------------------------------------------------------------------------------
  // A static report keeps the counters of the hours over a threshold; the portal reads any hour. The minutes are the stored samples of the worst series.
  let hoursFocus = null;
  function around(server, hour) {
    const from = minutes(hour), to = minutes(hour + 3600), has = name => !!(api.meta.datasets || {})[name];
    const chips = (field, serverField) => [{ label: `Hour ${from}`, q: field === "time" ? `time:"${from}..${to}"` : `${field}>="${from}" ${field}<"${to}"` }, { label: `Server ${server}`, q: `${serverField}:"=${String(server).replace(/"/g, "'")}"` }];
    const box = make("div", "hl-around");
    const add = (label, target) => { const b = make("button", null, label); b.type = "button"; b.addEventListener("click", () => api.nav(target)); box.append(b); };
    if (has("sessions")) add("Client sessions", { view: "client", sub: "sessions", extra: chips("start", "server") });
    if (has("issues")) add("Failed and slow requests", { view: "client", sub: "issues", extra: chips("time", "server") });
    if (has("messages")) add("Messages", { view: "mail", sub: "messages", extra: chips("firstevent", "servers") });
    add("Queues at that hour", { view: "mail", sub: "queues", focus: { server, hour } });
    if (!isEdge(server)) add(`Databases of ${server}`, { view: "health", sub: "databases" });
    return box;
  }

  function renderHours(body) {
    const host = make("div"); body.append(host);
    host.append(make("p", "muted", "Loading..."));
    const ui = { server: null, index: null, day: null, minute: null, data: null, cat: new Map() };
    let turn = 0;
    const indexOf = (hour) => asArray(ui.data && ui.data.at).indexOf(hour);
    const incidentAt = (server, hour) => asArray(ui.data.incidents).find(i => lower(i.server) === lower(server) && i.hour === hour);

    function detailBox(server, hour, index, incident, detail) {
      const box = make("div", "hl-panel"), level = ((ui.data.servers.find(s => lower(s.server) === lower(server)) || {}).levels || "")[index] || ".";
      box.id = "hl-focus";
      const head = make("div", "hl-head"), strong = make("strong", null, `${server} at ${minutes(hour + (ui.minute || 0) * 60)}`);
      head.append(strong, pill(levelWord[level] || "", levelTone[level]));
      box.append(head);
      const series = (detail ? asArray(detail.minutes) : incident ? asArray(incident.minutes) : [])[0];
      if (series) {
        const def = ui.cat.get(series.counter), values = asArray(series.values);
        box.append(make("h4", null, `${counterName(def)}${series.instance ? ` (${series.instance})` : ""}`), make("p", "hl-note", `Minute by minute, ${minutes(hour)} to ${minutes(hour).slice(11, 13)}:59.${ui.minute != null ? " The mark is the minute you came from." : ""}`));
        box.append(lineChart({ series: [{ values, cls: "hl-line" }], threshold: def && def.threshold != null ? def.threshold : null, thresholdLabel: def && def.threshold != null ? `threshold ${withUnit(def, def.threshold)}` : "", format: v => withUnit(def, v), mark: ui.minute != null ? ui.minute : null,
          ticks: [0, 10, 20, 30, 40, 50].map(i => ({ i, label: `${minutes(hour).slice(11, 13)}:${String(i).padStart(2, "0")}` })), label: `${counterName(def)} minute by minute` }));
      } else if (level === "." ) box.append(make("p", "muted", "No sample was stored for this server in this hour."));
      else if (!detail && !incident) box.append(make("p", "muted", "This report keeps the counters of the hours over a threshold only. The portal shows every hour."));
      const rows = detail ? asArray(detail.counters).map(c => ({ id: c.counter, avg: c.avg, max: c.max, state: c.state }))
        : incident ? asArray(incident.counters).map(c => { const def = ui.cat.get(c[0]); return { id: c[0], avg: c[1], max: c[2], state: counterState(def, c[1], c[2]) }; }) : [];
      if (rows.length) {
        const rank = { over: 0, near: 1, ok: 2, none: 3 };
        rows.sort((a, b) => rank[a.state] - rank[b.state] || a.id - b.id);
        box.append(make("h4", null, "Counters of that hour"));
        const wrap = make("div", "hl-scroll"), table = make("table", "hl-table"), head2 = make("tr");
        for (const [label, numeric] of [["Family", false], ["Counter", false], ["Hourly average", true], ["Hourly highest", true], ["Threshold", false], ["State", false]]) head2.append(make("th", numeric ? "num" : null, label));
        table.append(head2);
        for (const r of rows.slice(0, 12)) {
          const def = ui.cat.get(r.id), tr = make("tr", "hl-open"), state = make("td"); tr.tabIndex = 0;
          state.append(pill(stateWord[r.state] || "", stateTone[r.state]));
          const row = [def ? def.family : "", counterName(def), withUnit(def, r.avg), withUnit(def, r.max), thresholdText(def)];
          row.forEach((v, i) => tr.append(make("td", i === 2 || i === 3 ? "num" : null, v)));
          tr.append(state);
          const open = () => api.nav({ view: "health", sub: "counters", focus: { server, counter: r.id } });
          tr.addEventListener("click", open); tr.addEventListener("keydown", e => { if (e.key === "Enter") open(); });
          table.append(tr);
        }
        wrap.append(table); box.append(wrap);
      }
      if (detail && asArray(detail.counters).some(c => c.counter === 13)) {
        const missing = asArray(detail.noValue);
        box.append(make("p", "hl-note", `The back pressure counter shows a pressure only once it has lasted about five minutes; a shorter one is an estimate from the answers 452 4.3.1, in Mail flow.${missing.length ? ` No value from ${missing.join(", ")} in this hour: not running or not read.` : ""}`));
      }
      box.append(make("h4", null, `What happened on ${server} in that hour`), around(server, hour));
      return box;
    }

    async function select(server, hour, minute) {
      ui.server = server; ui.minute = minute == null ? null : minute;
      const index = indexOf(hour);
      ui.index = index >= 0 ? index : null; ui.day = index >= 0 ? dayStart(hour) : ui.day;
      draw();
    }

    function draw() {
      const mine = ++turn, data = ui.data;
      host.replaceChildren();
      if (!data || data.available === false) { unavailable(host, data && data.reason); return; }
      const servers = asArray(data.servers).filter(s => inScope(s.server)), at = asArray(data.at);
      if (!servers.length) { host.append(make("p", null, NONE)); return; }
      if (!servers.some(s => s.collected) || !at.length) { host.append(serverLines(servers.map(s => ({ server: s.server })))); return; }
      const dayList = [...new Set(at.map(dayStart))];
      if (ui.day == null || !dayList.includes(ui.day)) {
        const bad = asArray(data.incidents).map(i => dayStart(i.hour)).sort((a, b) => b - a)[0];
        ui.day = bad != null && dayList.includes(bad) ? bad : dayList[dayList.length - 1];
      }
      const presets = make("div", "hl-days"); presets.setAttribute("role", "group"); presets.setAttribute("aria-label", "Day");
      for (const d of dayList.slice(-31)) { const b = make("button", null, dayName(d)); b.type = "button"; b.setAttribute("aria-pressed", String(d === ui.day)); b.addEventListener("click", () => { ui.day = d; draw(); }); presets.append(b); }
      host.append(presets);
      const byHour = new Map();
      at.forEach((t, i) => { if (dayStart(t) === ui.day) { const h = Math.round((t - ui.day) / 3600); if (!byHour.has(h)) byHour.set(h, i); } });
      const scroll = make("div", "hl-scroll"), grid = make("div", "hl-heat");
      grid.append(make("span"));
      for (let h = 0; h < 24; h++) grid.append(make("span", "hl-h", String(h).padStart(2, "0")));
      for (const s of servers) {
        const label = make("span", "hl-s", s.server); label.dataset.server = s.server; label.title = s.server; grid.append(label);
        if (!s.collected || !s.levels) { grid.append(make("span", "hl-none", NONE)); continue; }
        for (let h = 0; h < 24; h++) {
          const i = byHour.get(h);
          if (i == null) { grid.append(make("span", "hl-cell empty")); continue; }
          const ch = s.levels[i] || ".", cell = make("button", `hl-cell ${ch === "." ? "empty" : ch}${lower(s.server) === lower(ui.server) && i === ui.index ? " sel" : ""}`);
          cell.type = "button"; cell.title = `${s.server}, ${minutes(at[i])}: ${levelWord[ch]}`; cell.setAttribute("aria-label", cell.title);
          if (ch !== ".") cell.addEventListener("click", () => select(s.server, at[i]));
          else cell.tabIndex = -1;
          grid.append(cell);
        }
      }
      scroll.append(grid); host.append(scroll);
      const legend = make("div", "hl-legend");
      for (const [color, label] of [["var(--cp-success-soft)", "Within thresholds"], ["var(--cp-warning-soft)", "Near a threshold"], ["var(--cp-warning)", "Over a threshold"], ["var(--cp-danger)", "More than twice the threshold"], ["var(--cp-neutral-soft)", "No counter with a threshold"]]) {
        const span = make("span", null, label), i = make("i"); i.style.background = color; span.prepend(i); legend.append(span);
      }
      host.append(legend, make("p", "hl-note", "A square with a dashed border has no sample: it is not a state and is never counted as zero."));
      if (ui.server != null && ui.index != null) {
        const hour = at[ui.index], incident = incidentAt(ui.server, hour);
        const place = make("div"); host.append(place);
        const fill1 = detail => { if (mine === turn) place.replaceChildren(detailBox(ui.server, hour, ui.index, incident, detail)); };
        fill1(null);
        if (api.served && ((data.servers.find(s => lower(s.server) === lower(ui.server)) || {}).levels || "")[ui.index] !== ".") {
          api.get("/api/health/hours", { hour: new Date(data.startUtc + ui.index * 3600000).toISOString(), server: ui.server }).then(r => { if (r && r.detail) fill1(r.detail); }, () => { });
        }
      } else host.append(make("p", "notice", "Click a square to read a server at that hour."));
    }

    hoursFocus = f => {
      if (!f || !f.server && f.hour == null) return;
      const data = ui.data;
      if (!data || data.available === false) return;
      if (f.hour != null && !f.day) {
        const hour = Math.floor(f.hour / 3600) * 3600, server = f.server || (asArray(data.servers).find(s => s.collected) || {}).server;
        if (server && indexOf(hour) >= 0) { select(server, hour, f.minute); const node = doc.getElementById("hl-focus"); if (node) node.scrollIntoView({ block: "start" }); return; }
      }
      if (f.hour != null && f.day) ui.day = dayStart(f.hour);
      if (f.server) ui.server = f.server;
      ui.index = null; draw();
    };

    api.onScope(() => { if (ui.data) draw(); });
    return Promise.all([hoursAnswer(), overviewAnswer()]).then(([data, overview]) => { ui.data = data; ui.cat = catalogueOf(overview); draw(); });
  }

  // ---- Counters --------------------------------------------------------------------------------------------------------------------------------
  let countersFocus = null;
  function renderCounters(body) {
    const host = make("div"); body.append(host);
    host.append(make("p", "muted", "Loading..."));
    const ui = { counters: null, hours: null, cat: new Map(), server: "", family: "", over: false, sort: { key: "state", ascending: true }, open: null, curves: new Map() };
    const rank = { over: 0, near: 1, ok: 2, none: 3 };

    function rowsOf() {
      const rows = [];
      for (const s of asArray(ui.counters.servers)) {
        if (!inScope(s.server)) continue;
        for (const r of asArray(s.rows)) { const def = ui.cat.get(r.counter); if (def) rows.push({ ...r, server: s.server, def }); }
      }
      return rows.filter(r => (!ui.server || lower(r.server) === lower(ui.server)) && (!ui.family || r.def.family === ui.family) && (!ui.over || r.state === "over"));
    }
    const columns = [
      ["server", "Server", r => lower(r.server), false], ["family", "Family", r => r.def.family, false], ["counter", "Counter", r => counterName(r.def), false],
      ["threshold", "Threshold", r => r.def.threshold, true], ["avg", "Average", r => r.avg, true], ["max", "Worst hour", r => r.max, true], ["maxHour", "Worst at", r => r.maxHour, false],
      ["over", "Hours over", r => r.hoursOver, true], ["state", "State", r => rank[r.state], false]
    ];

    function curveBox(r) {
      const box = make("div");
      box.append(make("p", "hl-note", `${counterName(r.def)} on ${r.server}: ${thresholdText(r.def)}. ${r.daysOver ? `${num(r.daysOver, 0)} ${r.daysOver === 1 ? "day" : "days"} beyond the hourly figures went over it.` : ""}`));
      const place = make("div"); box.append(place);
      const key = `${lower(r.server)}|${r.counter}`;
      const draw = curve => {
        place.replaceChildren();
        const points = curve.points.length ? curve.points : [], days = curve.days || [];
        const series = days.concat(points);
        if (!series.length) { place.append(make("p", "muted", "No figure of this counter in this period.")); return; }
        const n = series.length, step = Math.max(1, Math.ceil(n / 8));
        const ticks = []; for (let i = 0; i < n; i += step) ticks.push({ i, label: curve.hourly ? minutes(series[i][0]).slice(5) : dayName(series[i][0]) });
        place.append(lineChart({ series: [{ values: series.map(p => p[2]), cls: "hl-max" }, { values: series.map(p => p[1]), cls: "hl-line" }], threshold: r.def.threshold, thresholdLabel: r.def.threshold != null ? `threshold ${withUnit(r.def, r.def.threshold)}` : "", format: v => withUnit(r.def, v), ticks,
          label: `${counterName(r.def)} on ${r.server}: average and highest` }));
        place.append(make("p", "hl-note", `Solid line: ${curve.hourly ? "the hourly average" : "the daily average"}. Dashed line: the highest ${curve.hourly ? "value of the hour" : "value of the day"}.${curve.hourly ? "" : " A report keeps one figure a day for each counter."}`));
        const incident = asArray(curve.minutes).map(m => ({ hour: m.hour, instance: m.instance, over: r.def.threshold == null ? 0 : asArray(m.values).filter(v => v != null && v > r.def.threshold).length, top: Math.max(0, ...asArray(m.values).filter(v => v != null)) })).filter(m => m.over > 0);
        if (incident.length) {
          place.append(make("h4", null, "Minutes over the threshold"));
          const t = make("table", "hl-table"), head = make("tr");
          for (const label of ["Hour", "Instance", "Minutes over", "Highest"]) head.append(make("th", label === "Minutes over" || label === "Highest" ? "num" : null, label));
          t.append(head);
          for (const m of incident.slice(0, 20)) {
            const tr = make("tr", "hl-open"); tr.tabIndex = 0;
            tr.append(make("td", null, minutes(m.hour)), make("td", null, m.instance || "-"), make("td", "num", num(m.over, 0)), make("td", "num", withUnit(r.def, m.top)));
            const go = () => api.nav({ view: "health", sub: "hours", focus: { server: r.server, hour: m.hour } });
            tr.addEventListener("click", go); tr.addEventListener("keydown", e => { if (e.key === "Enter") go(); });
            t.append(tr);
          }
          place.append(t);
        }
      };
      const fromReport = () => {
        const minutesOf = asArray(ui.hours && ui.hours.incidents).filter(i => lower(i.server) === lower(r.server)).flatMap(i => asArray(i.minutes).filter(m => m.counter === r.counter).map(m => ({ hour: i.hour, instance: m.instance, values: m.values })));
        draw({ points: [], days: asArray(r.daily), minutes: minutesOf, hourly: false });
      };
      if (!api.served) { fromReport(); return box; }
      place.append(make("p", "muted", "Loading..."));
      if (!ui.curves.has(key)) ui.curves.set(key, api.get("/api/health/counters", { server: r.server, counter: String(r.counter) }).then(a => a && a.curve ? { ...a.curve, hourly: true } : null, () => null));
      ui.curves.get(key).then(curve => { if (curve) draw(curve); else place.replaceChildren(make("p", "muted", "The curve could not be read.")); });
      return box;
    }

    function draw() {
      host.replaceChildren();
      const c = ui.counters;
      if (!c || c.available === false) { unavailable(host, c && c.reason); return; }
      const servers = asArray(c.servers).filter(s => inScope(s.server));
      if (!servers.length || !servers.some(s => s.collected)) { host.append(serverLines(servers.length ? servers : [{ server: api.scope().server || "this server" }])); return; }
      host.append(make("p", "hl-note", "One row per server and counter over the period: the average, the worst hour and the number of hours over the threshold. Click a row for its curve. A counter with no published threshold has no state."));
      const filters = make("div", "hl-filters");
      const choose = (label, value, options, set) => {
        const wrap = make("label", null, `${label} `), select = make("select"); select.append(new Option("All", ""));
        for (const o of options) select.append(new Option(o, o));
        select.value = value; select.addEventListener("change", () => { set(select.value); draw(); }); wrap.append(select); return wrap;
      };
      filters.append(choose("Server", ui.server, servers.filter(s => s.collected).map(s => s.server), v => { ui.server = v; ui.open = null; }));
      filters.append(choose("Family", ui.family, [...new Set([...ui.cat.values()].map(d => d.family))], v => { ui.family = v; ui.open = null; }));
      const over = make("label"), box = make("input"); box.type = "checkbox"; box.checked = ui.over; box.addEventListener("change", () => { ui.over = box.checked; ui.open = null; draw(); });
      over.append(box, doc.createTextNode(" Over a threshold only")); filters.append(over);
      host.append(filters);
      const rows = rowsOf(), column = columns.find(x => x[0] === ui.sort.key);
      rows.sort((a, b) => {
        const x = column[2](a), y = column[2](b);
        let r = x == null && y == null ? 0 : x == null ? 1 : y == null ? -1 : typeof x === "string" ? x.localeCompare(y, "en") : x - y;
        if (r === 0) r = lower(a.server).localeCompare(lower(b.server), "en") || a.def.id - b.def.id;
        return ui.sort.ascending || x == null || y == null ? r : -r;
      });
      const table = make("table", "hl-table"), head = make("tr");
      for (const [key, label, , numeric] of columns) {
        const th = make("th", numeric ? "num" : null), b = make("button", null, label); b.type = "button";
        if (ui.sort.key === key) b.setAttribute("aria-sort", ui.sort.ascending ? "ascending" : "descending");
        b.addEventListener("click", () => { ui.sort = { key, ascending: ui.sort.key === key ? !ui.sort.ascending : true }; draw(); });
        th.scope = "col"; th.append(b); head.append(th);
      }
      table.append(head);
      for (const r of rows) {
        const id = `${lower(r.server)}|${r.counter}`, tr = make("tr", "hl-open"); tr.tabIndex = 0; tr.dataset.server = r.server; tr.dataset.counter = String(r.counter);
        tr.setAttribute("aria-expanded", String(ui.open === id));
        const state = make("td"); state.append(pill(stateWord[r.state], stateTone[r.state]));
        tr.append(make("td", null, r.server), make("td", null, r.def.family), make("td", null, counterName(r.def)), make("td", null, r.def.threshold != null ? thresholdText(r.def) : "-"),
          make("td", "num", withUnit(r.def, r.avg)), make("td", "num", withUnit(r.def, r.max)), make("td", null, minutes(r.maxHour)), make("td", "num", r.def.threshold != null ? num(r.hoursOver, 0) : "-"), state);
        const toggle = () => { ui.open = ui.open === id ? null : id; draw(); };
        tr.addEventListener("click", toggle); tr.addEventListener("keydown", e => { if (e.key === "Enter") toggle(); });
        table.append(tr);
        if (ui.open === id) { const d = make("tr", "hl-detail"), cell = make("td"); cell.colSpan = columns.length; cell.append(curveBox(r)); d.append(cell); table.append(d); }
      }
      const wrap = make("div", "hl-scroll"); wrap.append(table); host.append(wrap);
      if (!rows.length) host.append(make("p", "hl-note", "No row matches the filters."));
      host.append(make("p", "hl-note", `${num(rows.length, 0)} ${rows.length === 1 ? "row" : "rows"}.`));
      for (const s of servers) if (s.collected && s.gap) host.append(make("p", "hl-note", `${s.server}: ${s.gap}. Those counters have no row: there is no measurement of them, which is not zero.`));
    }

    countersFocus = f => {
      if (!f || !ui.counters) return;
      if (f.over != null) ui.over = !!f.over;
      if (f.family != null) ui.family = String(f.family);
      if (f.server != null) ui.server = String(f.server);
      if (f.counter != null) { const server = f.server || ""; ui.open = `${lower(server)}|${f.counter}`; if (!server) ui.open = null; }
      draw();
      const row = f.counter != null && f.server ? host.querySelector(`tr[data-counter="${f.counter}"]`) : null;
      if (row) row.scrollIntoView({ block: "center" });
    };

    api.onScope(() => { if (ui.counters) draw(); });
    return Promise.all([countersAnswer(), api.served ? Promise.resolve(null) : hoursAnswer(), overviewAnswer()]).then(([counters, hours, overview]) => { ui.counters = counters; ui.hours = hours; ui.cat = catalogueOf(overview); draw(); });
  }

  // ---- Databases: the size of each database file, its growth for a week, the free space of its volume and an estimate of the time left, from the daily
  // readings of the collection. Nothing here needs a performance counter.
  const GROWTH_NOTE = "An estimate for the volume: the free space of the volume divided by its growth for a day, which is the growth of the databases that the server says are on it (the same volume at their last reading; for a reading without that, the same total and the same free space), this database alone when no other was. The logs, the other files of the volume and the databases with too few readings are not counted.";
  const REASONS = {
    Days: days => `about ${api.number(days)} ${days === 1 ? "day" : "days"}`, OverYear: () => "more than a year", NotGrowing: () => "does not grow",
    NotEnough: min => `needs ${min} daily readings`, Stale: () => "last reading too old", NoVolume: () => "volume not read"
  };
  const percentText = p => p == null ? "-" : `${p.toLocaleString("en-GB", { maximumFractionDigits: 1 })} %`;
  const dayOf = seconds => api.stamp(seconds).slice(0, 10);
  const growthText = (g, signed) => g == null ? "-" : `${signed && g > 0 ? "+" : g < 0 ? "-" : ""}${api.bytes(Math.abs(g))}`;
  function leftText(d, min) {
    if (d.projection === "Days") return REASONS.Days(d.daysLeft);
    if (d.projection === "NotEnough") return REASONS.NotEnough(min);
    return (REASONS[d.projection] || (() => "-"))();
  }
  const LATENCY = [["storeRpc", "Store RPC latency, worst hour"], ["reads", "Database reads, worst hour"], ["logWrites", "Log writes, worst hour"], ["copyQueue", "Copy queue, worst hour"]];
  const latencyOver = d => !!d.lat && ["storeRpc", "reads", "logWrites"].some(k => d.lat[k] && d.lat[k].hoursOver > 0);
  function stateOf(d) {
    const over = latencyOver(d);
    if (over && d.low) return ["Over threshold, low free space", "bad"];
    if (over) return ["Over threshold", "bad"];
    if (d.low) return ["Low free space", "bad"];
    return d.noSize ? ["No size read", ""] : d.freePercent == null ? ["Volume not read", ""] : ["Within threshold", "good"];
  }

  api.css(`
.db-table { border-collapse: collapse; width: 100%; font-size: 13px; }
.db-table th { text-align: left; font-weight: 600; padding: 5px 8px; border-bottom: 1px solid var(--cp-border-strong); vertical-align: bottom; }
.db-table th button { font: inherit; font-weight: 600; padding: 0; border: 0; background: none; color: inherit; cursor: pointer; text-align: inherit; }
.db-table th button[aria-sort="ascending"]::after { content: " \\25B2"; font-size: 10px; } .db-table th button[aria-sort="descending"]::after { content: " \\25BC"; font-size: 10px; }
.db-table td { padding: 5px 8px; border-bottom: 1px solid var(--cp-border); vertical-align: top; }
.db-table .num { text-align: right; font-variant-numeric: tabular-nums; } .db-table td.num { white-space: nowrap; } .db-table td .pill { white-space: normal; line-height: 1.3; padding: 2px 9px; border-radius: 12px; }
.db-table button.db-open { font: inherit; padding: 0; border: 0; background: none; color: var(--cp-link); cursor: pointer; text-align: left; text-decoration: underline; }
.db-table tr.db-detail > td { background: var(--cp-neutral-soft); padding: 12px 16px; }
.db-facts { display: grid; grid-template-columns: max-content 1fr; gap: 3px 16px; margin: 0 0 12px; } .db-facts dt { color: var(--cp-text-muted); } .db-facts dd { margin: 0; }
.db-chart { max-width: 760px; } .db-chart svg { display: block; width: 100%; height: auto; } .db-chart svg text { fill: var(--cp-text-muted); font: 11px "Segoe UI", system-ui, sans-serif; }
.db-chart .db-grid { stroke: var(--cp-border); stroke-width: 1; } .db-chart .db-size { fill: none; stroke: var(--cp-accent); stroke-width: 1.8; } .db-chart .db-room { fill: none; stroke: var(--cp-link); stroke-width: 1.8; }
.db-chart .db-limit { stroke: var(--cp-warning); stroke-width: 1.2; stroke-dasharray: 5 3; }
.db-chart .db-size-dot { fill: var(--cp-accent); } .db-chart .db-room-dot { fill: var(--cp-link); }
.db-legend { display: flex; gap: 16px; flex-wrap: wrap; font-size: 12px; color: var(--cp-text-muted); margin: 4px 0 8px; } .db-legend i { display: inline-block; width: 14px; height: 0; border-top: 2px solid; margin-right: 5px; vertical-align: middle; }
.db-legend i.db-i-size { border-color: var(--cp-accent); } .db-legend i.db-i-room { border-color: var(--cp-link); } .db-legend i.db-i-limit { border-color: var(--cp-warning); border-top-style: dashed; }
`);

  // The curve of a database: the size of its file and the free space of its volume, one point a day, with the threshold of the free space.
  function curve(d, data) {
    const ns = "http://www.w3.org/2000/svg", W = 760, H = 220, M = { l: 62, r: 12, t: 10, b: 24 }, iw = W - M.l - M.r, ih = H - M.t - M.b;
    const sizes = asArray(d.size), rooms = asArray(d.room), n = Math.max(sizes.length, rooms.length), limit = d.total ? d.total * data.lowFreeSpacePercent / 100 : null;
    const values = [...sizes, ...rooms, limit].filter(v => v != null), top = Math.max(1, ...values) * 1.08;
    const svg = doc.createElementNS(ns, "svg"), add = (tag, attrs, text) => { const e = doc.createElementNS(ns, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (text != null) e.textContent = text; svg.append(e); return e; };
    svg.setAttribute("viewBox", `0 0 ${W} ${H}`); svg.setAttribute("role", "img");
    svg.setAttribute("aria-label", `${d.database} on ${d.server}: size of the file and free space of its volume, ${n} day${n === 1 ? "" : "s"}, from ${dayOf(d.seriesStart)}.`);
    const x = i => M.l + (n <= 1 ? iw / 2 : i / (n - 1) * iw), y = v => M.t + ih - v / top * ih;
    for (let k = 0; k <= 4; k++) { const v = top / 4 * k; add("line", { x1: M.l, x2: W - M.r, y1: y(v), y2: y(v), class: "db-grid" }); add("text", { x: M.l - 6, y: y(v) + 4, "text-anchor": "end" }, api.bytes(v)); }
    for (const i of n <= 2 ? [0, n - 1] : [0, Math.round((n - 1) / 2), n - 1]) add("text", { x: x(i), y: H - 6, "text-anchor": i === 0 ? "start" : i === n - 1 ? "end" : "middle" }, dayOf(d.seriesStart + i * 86400));
    const line = (list, cls) => {
      let p = "";
      list.forEach((v, i) => { if (v == null) p += "|"; else p += `${p === "" || p.endsWith("|") ? "M" : "L"}${x(i).toFixed(1)} ${y(v).toFixed(1)}`; });
      for (const piece of p.split("|")) if (piece.length > 1 && piece.includes("L")) add("path", { d: piece, class: cls });
      list.forEach((v, i) => { if (v != null && (list[i - 1] == null) && (list[i + 1] == null)) add("circle", { cx: x(i), cy: y(v), r: 2.5, class: `${cls}-dot` }); });
    };
    if (limit != null) add("line", { x1: M.l, x2: W - M.r, y1: y(limit), y2: y(limit), class: "db-limit" });
    line(sizes, "db-size"); line(rooms, "db-room");
    return svg;
  }

  function detail(d, data) {
    const box = make("div"), facts = make("dl", "db-facts"), [state] = stateOf(d);
    const add = (label, value) => { facts.append(make("dt", null, label), make("dd", null, value)); };
    add("Server", d.server);
    add("State", state);
    for (const [k, label] of LATENCY) if (d.lat && d.lat[k]) add(label, `${num(d.lat[k].max)} ${k === "copyQueue" ? "logs" : "ms"} at ${minutes(d.lat[k].hour)}, average ${num(d.lat[k].avg)}${d.lat[k].hoursOver ? `, ${num(d.lat[k].hoursOver, 0)} ${d.lat[k].hoursOver === 1 ? "hour" : "hours"} over its threshold` : ""}`);
    if (d.noSize) { box.append(facts, make("p", "hl-note", "No size of this database was read: the latency comes from the counters, which keep the databases that were over a threshold or among the five slowest of an hour.")); return box; }
    add("Size of the database file", api.bytes(d.bytes));
    add("Growth", d.growthPerWeek == null ? `not given before ${data.minDays} daily readings (${api.number(d.readings)} so far)` : `${growthText(d.growthPerWeek, true)} per week`);
    add("Free space, database volume", d.free == null ? "not read" : `${api.bytes(d.free)} (${percentText(d.freePercent)})${d.total ? ` of ${api.bytes(d.total)}` : ""}`);
    add("Growth of the volume", d.volumeGrowthPerWeek == null ? "not given" : `${growthText(d.volumeGrowthPerWeek, true)} per week, from ${api.number(d.volumeDatabases)} ${d.volumeDatabases === 1 ? "database" : "databases"}`);
    add("Free space, log volume", d.logFree == null ? "not read" : `${api.bytes(d.logFree)}${d.logTotal ? ` of ${api.bytes(d.logTotal)}` : ""}`);
    add("At this rate", d.projection === "Days" ? `full in ${leftText(d, data.minDays)}` : d.projection === "OverYear" ? "more than a year" : d.projection === "NotGrowing" ? "the volume does not grow" : d.projection === "Stale" ? "no estimate: the last reading is too old" : d.projection === "NoVolume" ? "no estimate: the space of the volume was not read" : `no estimate before ${data.minDays} daily readings`);
    add("Last reading", dayOf(d.day));
    box.append(facts);
    if (asArray(d.size).length > 1) {
      const wrap = make("div", "db-chart"), legend = make("div", "db-legend");
      wrap.append(curve(d, data));
      for (const [cls, label] of [["db-i-size", "Size of the database file"], ["db-i-room", "Free space of its volume"], ["db-i-limit", `Low free space: under ${data.lowFreeSpacePercent} % of the volume`]]) {
        const item = make("span"); item.append(make("i", cls), doc.createTextNode(label)); legend.append(item);
      }
      box.append(wrap, legend);
    }
    box.append(make("p", "hl-note", GROWTH_NOTE));
    return box;
  }

  function renderDatabases(body) {
    const host = make("div"); body.append(host);
    let turn = 0, data = null, failed = null, sort = { key: "free", ascending: true };
    const opened = new Set();
    const rowKey = d => `${d.server}\u0000${d.database}`;
    const columnsFor = latency => [
      ["database", "Database", d => d.database.toLowerCase(), false], ["server", "Server", d => d.server.toLowerCase(), false],
      ...(latency ? LATENCY.map(([k, label]) => [k, label.replace(", worst hour", " (worst hour)"), d => d.lat && d.lat[k] ? d.lat[k].max : null, true]) : []),
      ["size", "Size", d => d.bytes, true],
      ["growth", "Growth per week", d => d.growthPerWeek, true], ["free", "Free space", d => d.freePercent, true], ["left", "Full in", d => d.projection === "Days" ? d.daysLeft : d.projection === "OverYear" ? 100000 : null, true], ["state", "State", d => latencyOver(d) ? -1 : d.low ? 0 : 1, false]
    ];
    let columns = columnsFor(false), counted = new Set();
    function table(rows) {
      const t = make("table", "db-table"), head = make("tr"), mine = rows.slice(), column = columns.find(c => c[0] === sort.key);
      mine.sort((a, b) => {
        const x = column[2](a), y = column[2](b);
        if (x == null && y == null) return 0;
        if (x == null) return 1;
        if (y == null) return -1;
        const c = typeof x === "string" ? x.localeCompare(y, "en") : x - y;
        return sort.ascending ? c : -c;
      });
      for (const [key, label, , numeric] of columns) {
        const th = make("th", numeric ? "num" : null), b = make("button", null, label); b.type = "button";
        if (sort.key === key) b.setAttribute("aria-sort", sort.ascending ? "ascending" : "descending");
        b.addEventListener("click", () => { sort = { key, ascending: sort.key === key ? !sort.ascending : true }; draw(); });
        th.scope = "col"; th.append(b); head.append(th);
      }
      const thead = make("thead"); thead.append(head); t.append(thead);
      const tbody = make("tbody");
      for (const d of mine) {
        const tr = make("tr"), name = make("td"), open = make("button", "db-open", d.database), [state, tone] = stateOf(d);
        open.type = "button"; open.setAttribute("aria-expanded", String(opened.has(rowKey(d)))); name.dataset.database = d.database;
        open.addEventListener("click", () => { const k = rowKey(d); if (opened.has(k)) opened.delete(k); else opened.add(k); draw(); });
        name.append(open);
        const server = make("td", null, d.server); server.dataset.server = d.server;
        const num = (text, title) => { const td = make("td", "num", text); if (title) td.title = title; return td; };
        const pill = make("span", `pill${tone ? ` ${tone === "bad" ? "warn" : tone}` : ""}`, state), stateCell = make("td"); stateCell.append(pill);
        tr.append(name, server);
        if (data.latency) for (const [k] of LATENCY) {
          const f = d.lat && d.lat[k], td = num(f ? `${api.number(f.max)}` : "-", f ? "" : counted.has(String(d.server).toLowerCase()) ? "Not among the slowest databases of any hour" : NONE);
          if (f && f.hoursOver) td.className = "num db-over";
          tr.append(td);
        }
        tr.append(d.noSize ? num("-") : num(api.bytes(d.bytes)), num(growthText(d.growthPerWeek, true), d.growthPerWeek == null && !d.noSize ? `Needs ${data.minDays} daily readings; ${d.readings} so far` : ""),
          num(d.free == null ? "-" : `${api.bytes(d.free)} (${percentText(d.freePercent)})`), num(leftText(d, data.minDays)), stateCell);
        tbody.append(tr);
        if (opened.has(rowKey(d))) { const row = make("tr", "db-detail"), cell = make("td"); cell.colSpan = columns.length; cell.append(detail(d, data)); row.append(cell); tbody.append(row); }
      }
      t.append(tbody);
      const wrap = make("div"); wrap.style.overflowX = "auto"; wrap.append(t);
      return wrap;
    }
    // The databases of the sizes, each with its latency when the counters kept it, then the databases that only the counters know.
    function rowsOf(d) {
      const found = new Map(asArray(d.latency && d.latency.databases).map(l => [`${String(l.server).toLowerCase()}\u0000${String(l.database).toLowerCase()}`, l]));
      const seen = new Set(), rows = asArray(d.databases).map(r => {
        const key = `${String(r.server).toLowerCase()}\u0000${String(r.database).toLowerCase()}`; seen.add(key);
        return found.has(key) ? { ...r, lat: found.get(key) } : r;
      });
      for (const [key, l] of found) if (!seen.has(key)) rows.push({ server: l.server, database: l.database, lat: l, noSize: true, low: false, freePercent: null, projection: "NoVolume", readings: 0 });
      return rows;
    }
    function draw() {
      host.replaceChildren();
      if (failed) { host.append(make("p", "muted db-empty", `This part of the page is not available: ${failed}. The rest of the page is complete.`)); return; }
      if (!data) { host.append(make("p", "muted", "Loading...")); return; }
      if (data.available === false) { host.append(make("p", "muted db-empty", "This report holds no size of a database: it was built before they were read, or the reading failed. The rest of the report is complete.")); return; }
      const scoped = api.served ? "" : api.scope().server.toLowerCase();
      const rows = rowsOf(data).filter(d => !scoped || String(d.server).toLowerCase() === scoped);
      if (!rows.length) {
        host.append(make("p", "db-empty", scoped ? "No size of a database of this server was read." : "No size of a database was read in this period. They are read once a day at each collection, once -Mode Discover has recorded the databases of each server (Sources.DatabaseSize)."));
        if (data.since != null && !rows.length && !scoped) host.append(make("p", "hl-note", `The first reading in this database is from ${dayOf(data.since)}.`));
        return;
      }
      columns = columnsFor(!!data.latency);
      counted = new Set(asArray(data.latency && data.latency.servers).map(s => String(s).toLowerCase()));
      host.append(table(rows));
      const low = rows.filter(d => d.low).length;
      host.append(make("p", "hl-note", `${api.number(rows.length)} database${rows.length === 1 ? "" : "s"}, ${low ? `${api.number(low)} with low free space (under ${data.lowFreeSpacePercent} % of the volume)` : `none with low free space (under ${data.lowFreeSpacePercent} % of the volume)`}. ${data.since != null ? `Read since ${dayOf(data.since)}, once a day. ` : ""}${GROWTH_NOTE}`));
    }
    async function load() {
      const mine = ++turn; data = null; failed = null; draw();
      try {
        const answer = api.served ? await api.get("/api/health/databases") : (await api.ext("views") || {}).databases;
        if (mine !== turn) return;
        data = answer || { available: false };
      } catch (error) {
        if (mine !== turn) return;
        failed = error && error.message ? error.message : "the call failed";
      }
      draw();
    }
    if (!api.served) api.onScope(() => { if (data) draw(); });
    load();
  }

  const coverageLink = () => {
    const p = make("p", "hl-note"), b = make("button", "hl-link", text(words, "coverage", "What the data covers")); b.type = "button";
    b.addEventListener("click", () => api.nav({ view: "health", sub: "coverage" }));
    p.append(b, doc.createTextNode(" says which logs were read."));
    return p;
  };

  let overviewBody = null, overviewData = null;
  api.onScope(() => { if (overviewBody && overviewData) drawOverview(overviewBody, overviewData); });
  api.addOverview("health", body => {
    overviewBody = body; body.append(make("p", "muted", "Loading..."));
    return overviewAnswer().then(o => { overviewData = o; drawOverview(body, o); });
  }, { caption: "How the servers held up, hour by hour, from their performance counters." });
  api.addTab("hours", "Hour by hour", { view: "health", caption: "One line per server, one square per hour: the worst state of its counters in that hour. Click a square to read the server at that hour.", render: renderHours, focus: f => { if (hoursFocus) hoursFocus(f); } });
  api.addTab("counters", "Counters", { view: "health", caption: "One row per server and counter over the period: its threshold, its average and its worst hour. Click a row for its curve.", render: renderCounters, focus: f => { if (countersFocus) countersFocus(f); } });
  if (!api.meta.edge) api.addTab("databases", "Databases", { view: "health", caption: "One row per database: its latency in the period when the counters are collected, the size of its file read once a day, its growth for a week and the free space of its volume. A database is marked when the free space of its volume falls under the threshold or its latency goes over a threshold. Click a database for its detail.", render: renderDatabases });
  api.addTab("coverage", text(words, "coverage", "What the data covers"), { view: "health", caption: "What each log covers over the period you asked for: read it before you read an absence as not used.", render: drawCoverage });
  api.setDoor("health", { value: "-", note: "Reading the counters" });
  overviewAnswer().then(o => {
    if (!o || o.available === false) api.setDoor("health", { value: "-", note: "Not available" });
    else if (!o.collected) api.setDoor("health", { value: "-", note: "No counter collected" });
    else api.setDoor("health", { value: `${num(o.hoursOver, 0)} h`, note: "server hours over a threshold" });
  });
} });
