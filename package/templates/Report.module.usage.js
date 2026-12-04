// Page module "usage": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the Usage view: the overview (three tiles, then the server cards and Activity by day that the core moves into it) and the sub-view Modern
// against legacy authentication, and adds the column "Modern or legacy" to the rows of the Authentication table in the page. Trends (week by week) and
// the trend panel of the second sub-view read the weeks of the engine: ext.views.trends of a static report, GET /api/usage/trends in the portal.
(__exl.modules = __exl.modules || []).push({ name: "usage", init(api) {
  const { make, number } = api;
  api.css(`
.us-tiles { display:grid; grid-template-columns:repeat(auto-fit,minmax(220px,300px)); gap:16px; margin:0 0 20px; }
button.us-tile { display:block; width:100%; min-width:0; text-align:left; font:inherit; color:var(--cp-text); padding:16px 18px; border:1px solid var(--cp-border); border-radius:16px; background:var(--cp-surface); cursor:pointer; }
button.us-tile:not(:disabled):hover { border-color:var(--cp-accent); color:var(--cp-text); }
button.us-tile:disabled { cursor:default; opacity:0.75; }
.us-tile .us-label { display:block; font-size:12px; font-weight:600; margin-bottom:10px; }
.us-tile strong { display:block; font-size:28px; font-weight:650; letter-spacing:-0.025em; font-variant-numeric:tabular-nums; }
.us-tile small { display:block; margin-top:8px; font-size:11px; color:var(--cp-text-muted); }
.us-tile .us-go { display:block; margin-top:10px; font-size:11px; color:var(--cp-link); }
.us-tile.warn strong { color:var(--cp-warning); }
.us-two { display:grid; grid-template-columns:minmax(0,1fr); gap:16px; margin-bottom:16px; } .us-two > * { min-width:0; }
.us-panel { background:var(--cp-surface); border:1px solid var(--cp-border); border-radius:16px; padding:16px 18px; margin-bottom:16px; }
.us-panel h3 { margin:0 0 8px; font-size:16px; } .us-panel p.caption { margin:0 0 10px; }
.us-bars { display:grid; gap:8px; }
.us-row { display:grid; grid-template-columns:104px minmax(0,1fr) 84px; gap:8px; align-items:center; font-size:12px; }
button.us-row { width:100%; text-align:left; font:inherit; color:inherit; background:none; border:0; border-radius:8px; padding:3px 4px; cursor:pointer; }
button.us-row:hover { background:var(--cp-accent-soft); color:inherit; border:0; }
.us-row .us-name { overflow-wrap:anywhere; } button.us-row .us-name { color:var(--cp-link); }
.us-row .us-n { text-align:right; font-variant-numeric:tabular-nums; }
.us-track { display:flex; height:10px; border-radius:8px; background:var(--cp-border); overflow:hidden; }
.us-track i { display:block; height:100%; }
.us-modern { background:var(--cp-success); } .us-kerberos { background:var(--cp-border-strong); } .us-ntlm { background:var(--cp-text-muted); } .us-basic { background:var(--cp-warning); }
.us-legend { display:flex; flex-wrap:wrap; gap:16px; margin-top:10px; font-size:11px; color:var(--cp-text-muted); }
.us-legend i { display:inline-block; width:10px; height:10px; border-radius:3px; margin-right:6px; vertical-align:-1px; }
.us-table { border-collapse:collapse; width:100%; font-size:12px; margin-top:10px; } .us-table th, .us-table td { text-align:left; padding:6px 8px; border-bottom:1px solid var(--cp-border); }
.us-table .num { text-align:right; font-variant-numeric:tabular-nums; }
.us-table tr.us-open { cursor:pointer; } .us-table tr.us-open:hover { background:var(--cp-accent-soft); }
.us-table button { font:inherit; padding:0; border:0; background:none; color:var(--cp-link); cursor:pointer; text-align:left; }
.us-note { color:var(--cp-text-muted); font-size:12px; margin:8px 0 0; }
.us-empty { border:1px dashed var(--cp-border-strong); border-radius:12px; padding:14px 16px; }
.us-chartbox { overflow-x:auto; max-width:100%; }
svg.us-ch { display:block; width:100%; min-width:560px; height:auto; } svg.us-ch.sm { min-width:320px; }
svg.us-ch text { fill:var(--cp-text-muted); font-size:11px; font-family:inherit; }
svg.us-ch .us-g { stroke:var(--cp-border); stroke-width:1; }
svg.us-ch .us-bar { fill:var(--cp-accent); opacity:0.85; } svg.us-ch .us-bar.b2 { fill:var(--cp-link); }
svg.us-ch .us-bar.partial { opacity:1; fill-opacity:0.3; stroke:var(--cp-accent); stroke-width:1; stroke-dasharray:3 2; } svg.us-ch .us-bar.b2.partial { stroke:var(--cp-link); }
svg.us-ch .us-line { fill:none; stroke-width:2; } svg.us-ch .us-line.dashed { stroke-dasharray:5 3; } svg.us-ch .us-line.broken { stroke-dasharray:2 3; }
svg.us-ch .us-dot { fill:var(--cp-surface); stroke-width:1.8; }
svg.us-ch .us-c0 { stroke:var(--cp-accent); } svg.us-ch .us-c1 { stroke:var(--cp-link); } svg.us-ch .us-c2 { stroke:var(--cp-text-soft); } svg.us-ch .us-c3 { stroke:var(--cp-warning); }
svg.us-ch .us-cm { stroke:var(--cp-success); } svg.us-ch .us-cl { stroke:var(--cp-text-soft); } svg.us-ch .us-cb { stroke:var(--cp-warning); }
svg.us-ch .us-hit { fill:transparent; }
.us-legend i.us-ln { width:14px; height:0; border-top:2px solid; border-radius:0; vertical-align:3px; background:none; }
.us-fold { margin-top:10px; font-size:12px; } .us-fold summary { cursor:pointer; color:var(--cp-link); }
.us-figures { border-collapse:collapse; width:100%; font-size:12px; margin-top:8px; } .us-figures th, .us-figures td { text-align:right; padding:4px 8px; border-bottom:1px solid var(--cp-border); font-variant-numeric:tabular-nums; }
.us-figures th:first-child, .us-figures td:first-child { text-align:left; }
.us-scroll { overflow:auto; max-height:320px; }
@media (min-width:980px) { .us-two { grid-template-columns:minmax(0,1fr) minmax(0,1fr); } }
`);

  // ---- The rule: a value of the Authentication column is Modern (OAuth), Legacy (Kerberos, NTLM or Negotiate, Basic) or Not classified (no type recorded,
  // Forms, Certificate, ADFS, Anonymous, any other type). Letter case does not matter; Engine.ViewUsage.cs (AuthenticationGroups) has the same rule.
  const GROUPS = { oauth: "Modern", bearer: "Modern", oauth2: "Modern", kerberos: "Legacy", ntlm: "Legacy", negotiate: "Legacy", basic: "Legacy", liveidbasic: "Legacy" };
  const groupOf = value => GROUPS[String(value == null ? "" : value).trim().toLowerCase()] || "Not classified";

  // ---- The column "Modern or legacy" of the Authentication table, computed from the Authentication cell of each row as the page loads it: the CSV file
  // and the answer of the portal do not have it.
  const COLUMN = "Modern or legacy", authentication = api.meta.datasets.authentication;
  if (authentication && !authentication.columns.some(c => c.name === COLUMN)) {
    const at = authentication.columns.findIndex(c => c.name === "Authentication");
    if (at >= 0) {
      authentication.columns.push({ name: COLUMN, kind: "text", grid: true, derive: row => groupOf(row[at]) });
      api.columns("authentication", { after: "Authentication", names: [COLUMN] });
      api.onColumn("authentication", COLUMN, value => value === "Modern" ? make("span", "pill good", value) : value === "Legacy" ? make("span", "pill", value) : null);
    }
  }

  // ---- The figures: ext.views.usage of a static report, GET /api/views/usage in the portal (the selection of the day bar). Read once.
  let figures = null;
  const read = () => figures ||= (api.served ? api.get("/api/views/usage") : api.ext("views").then(v => v && v.usage ? v.usage : { available: false }))
    .then(v => v && v.available === true ? v : { available: false });
  const num = v => Number(v) || 0;
  const none = (box, text) => { box.replaceChildren(make("p", "us-empty", text)); };

  // ---- The tiles of the overview. A tile is a button: it opens the place it names.
  function tile(label, go, open) {
    const b = make("button", "us-tile"), value = make("strong", null, "..."), note = make("small", null, ""), where = make("span", "us-go", go);
    b.type = "button"; b.append(make("span", "us-label", label), value, note, where);
    b.addEventListener("click", open);
    return { button: b, set(text, line, warn, enabled = true) { value.textContent = text; note.textContent = line; b.classList.toggle("warn", !!warn); b.disabled = !enabled; where.hidden = !enabled; } };
  }
  function overview(body) {
    let oldProtocols = [];
    // The servers that are not read for client access or for mail flow, with what they are read for: their card says what is not collected instead of leaving the zero to be read as unused.
    const notes = new Map();
    api.decorateServerCards((card, name) => {
      if (card.querySelector(".card-functions")) return;
      read().then(() => {
        const functions = notes.get(String(name).toLowerCase());
        if (functions == null || card.querySelector(".card-functions")) return;
        const p = make("p", "card-functions muted");
        if (!/(^|,)ClientAccess(,|$)/.test(functions)) p.textContent = api.functions("clientAccessNotCollected", { functions });
        else if (!/(^|,)Transport(,|$)/.test(functions)) p.textContent = api.functions("mailNotCollected", { functions });
        if (p.textContent) card.insertBefore(p, card.querySelector(".kv"));
      }, () => { });
    });
    const users = tile("Real users", "Opens Client access › Users and devices", () => api.nav({ view: "client", sub: "users" }));
    const legacy = tile("Users on legacy authentication", "Opens Modern against legacy authentication", () => api.nav({ view: "usage", sub: "adoption" }));
    const old = tile("Users on old protocols", "Opens Users and devices, these protocols", () => api.nav({ view: "client", sub: "users", filters: { "m.Protocols": oldProtocols } }));
    const box = make("div", "us-tiles"); box.append(users.button, legacy.button, old.button);
    body.prepend(box);
    for (const t of [users, legacy, old]) t.set("...", "", false, false);
    read().then(v => {
      if (!v.available) { for (const t of [users, legacy, old]) t.set("-", "No figure for this selection", false, false); return; }
      const a = v.authentication || {};
      for (const server of Array.isArray(v.servers) ? v.servers : []) notes.set(String(server.server).toLowerCase(), server.functions);
      users.set(number(num(v.users)), "System mailboxes and probes excluded", false, true);
      legacy.set(num(a.recorded) ? `${number(num(a.legacy))} / ${number(num(v.users))}` : "-",
        num(a.recorded) ? `Basic ${number(num(a.basic))} · NTLM or Negotiate ${number(num(a.ntlm))} · Kerberos ${number(num(a.kerberos))}` : "No authentication type recorded in this period", num(a.basic) > 0, true);
      oldProtocols = Object.entries((v.old && v.old.protocols) || {}).filter(([, n]) => num(n) > 0).map(([name]) => name);
      old.set(number(num(v.old && v.old.users)), "Outlook Anywhere (RpcHttp) or IMAP4", num(v.old && v.old.users) > 0, oldProtocols.length > 0);
    }, error => { for (const t of [users, legacy, old]) t.set("-", `The figures could not be read: ${error && error.message ? error.message : error}`, false, false); });
  }

  // ---- Modern against legacy authentication.
  const open = (sub, filters) => () => api.nav({ view: "client", sub, filters });
  const stack = (parts, total) => {
    const track = make("span", "us-track");
    for (const [cls, n] of parts) if (n > 0) { const s = make("i", cls); s.style.width = `${100 * n / Math.max(1, total)}%`; track.append(s); }
    return track;
  };
  const legend = items => { const l = make("div", "us-legend"); for (const [cls, text] of items) { const s = make("span"), i = make("i", cls); s.append(i, document.createTextNode(text)); l.append(s); } return l; };
  const KEY = [["us-modern", "Modern (OAuth)"], ["us-kerberos", "Kerberos"], ["us-ntlm", "NTLM or Negotiate"], ["us-basic", "Basic"]];

  function usersPanel(v) {
    const a = v.authentication || {}, modern = num(a.modern), legacy = num(a.legacy), kerberos = num(a.kerberos), ntlm = num(a.ntlm), basic = num(a.basic);
    const panel = make("section", "us-panel"), bars = make("div", "us-bars"), scale = Math.max(modern, legacy, kerberos + ntlm + basic, 1);
    panel.append(make("h3", null, "Users"));
    const row = (label, track, n, text) => { const r = make("div", "us-row"); r.setAttribute("role", "img"); r.setAttribute("aria-label", `${label}: ${text}`); r.append(make("span", "us-name", label), track, make("span", "us-n", number(n))); return r; };
    bars.append(row("Modern", stack([["us-modern", modern]], scale), modern, `${modern} users`), row("Legacy", stack([["us-kerberos", kerberos], ["us-ntlm", ntlm], ["us-basic", basic]], scale), legacy, `${legacy} users`));
    panel.append(bars, legend(KEY));
    const table = make("table", "us-table"), head = make("tr");
    for (const [text, cls] of [["Legacy authentication"], ["Users", "num"]]) head.append(make("th", cls, text));
    table.append(head);
    for (const [name, text, n, filters] of [["Basic", "password with every request", basic, ["Basic"]], ["NTLM or Negotiate", "", ntlm, ["NTLM", "Negotiate"]], ["Kerberos", "", kerberos, ["Kerberos"]]]) {
      const tr = make("tr", n > 0 ? "us-open" : null), first = make("td"), pillClass = name === "Basic" ? "pill warn" : "pill";
      first.append(make("span", pillClass, name));
      if (text) first.append(document.createTextNode(" "), make("span", "muted", text));
      tr.append(first, make("td", "num", number(n)));
      if (n > 0) {
        const go = open("authentication", { "m.Authentication": filters });
        tr.tabIndex = 0; tr.addEventListener("click", go);
        tr.addEventListener("keydown", e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); go(); } });
      }
      table.append(tr);
    }
    panel.append(table);
    const without = Math.max(0, num(v.users) - num(a.recorded)), other = num(a.other);
    if (without) panel.append(make("p", "us-note", `${number(without)} user(s) have no authentication type recorded: they are in neither group.`));
    if (other) panel.append(make("p", "us-note", `${number(other)} user(s) used another type (Forms, Certificate, ADFS, Anonymous...): it is in neither group.`));
    return panel;
  }

  function protocolsPanel(v) {
    const panel = make("section", "us-panel"), bars = make("div", "us-bars"), names = Object.keys(v.protocols || {});
    panel.append(make("h3", null, "Per protocol"), make("p", "caption", "Users per protocol and authentication type. Click a protocol to open its rows in Authentication."));
    if (!names.length) { panel.append(make("p", "us-note", "No client access in this selection.")); return panel; }
    for (const name of names) {
      const p = v.protocols[name], modern = num(p.modern), kerberos = num(p.kerberos), ntlm = num(p.ntlm), basic = num(p.basic), total = modern + kerberos + ntlm + basic;
      const r = make("button", "us-row"); r.type = "button";
      r.title = `${name}: OAuth ${modern}, Kerberos ${kerberos}, NTLM or Negotiate ${ntlm}, Basic ${basic}`;
      r.append(make("span", "us-name", name), stack([["us-modern", modern], ["us-kerberos", kerberos], ["us-ntlm", ntlm], ["us-basic", basic]], total), make("span", "us-n", `${number(modern)} · ${number(num(p.legacy))}`));
      r.addEventListener("click", open("authentication", { "m.Protocol": [name] }));
      bars.append(r);
    }
    panel.append(bars, legend(KEY), make("p", "us-note", "Figures: modern · legacy. A user who used two types on a protocol is counted under each."));
    const cannot = names.filter(name => v.protocols[name].oauthPossible === false);
    if (cannot.length) panel.append(make("p", "us-note", `Modern authentication is not possible with ${cannot.join(", ")} (the table of Microsoft's protocols that support it): their users stay on legacy authentication.`));
    return panel;
  }

  // ---- The weeks: ext.views.trends of a static report, GET /api/usage/trends in the portal. Week by week over every stored day up to the end of the period,
  // Monday to Sunday in the report time zone. Read once, when a sub-view that draws them opens. A week that a series covers in part is partial.
  let weeks = null;
  const readWeeks = () => weeks ||= (api.served ? api.get("/api/usage/trends") : api.ext("views").then(v => v && v.trends ? v.trends : { available: false }))
    .then(v => v && v.available === true && Array.isArray(v.weeks) && v.weeks.length ? v : { available: false });
  const NS = "http://www.w3.org/2000/svg";
  const node = (tag, attrs, text) => { const e = document.createElementNS(NS, tag); for (const k of Object.keys(attrs || {})) e.setAttribute(k, String(attrs[k])); if (text != null) e.textContent = text; return e; };
  const niceMax = v => { if (!(v > 0)) return 1; const p = 10 ** Math.floor(Math.log10(v)); for (const m of [1, 2, 2.5, 5, 10]) if (v <= m * p) return m * p; return 10 * p; };
  const weekName = w => `W${String(w.iso).slice(-2)}`;
  const weekTip = w => `${w.iso} (${w.start} to ${w.end})${w.partial ? ", partial week" : ""}${w.days != null && w.days < 7 ? `, ${w.days} of 7 days with usage` : ""}`;
  const SERVER_CLASSES = ["us-c0", "us-c1", "us-c2", "us-c3"], SERVER_COLORS = ["accent", "link", "text-soft", "warning"], MAX_LINES = 8;

  // One chart over the weeks: bars (one series) or lines. series: [{ name, cls, values }], a value is a number or null (no data that week). A partial week is
  // a dashed bar, or a hollow point with a dashed segment; every week has a tooltip with its figures.
  function chart(list, series, options) {
    const W = options.width || 720, H = options.height || 190, M = { l: 56, r: 12, t: 10, b: 26 }, n = list.length, bars = options.bars === true;
    const top = niceMax(Math.max(0, ...series.flatMap(s => s.values).filter(v => v != null)) * 1.05), iw = W - M.l - M.r, ih = H - M.t - M.b, bw = iw / n;
    const x = i => M.l + (i + 0.5) * bw, y = v => M.t + (1 - v / top) * ih;
    const root = node("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": options.label, class: W < 640 ? "us-ch sm" : "us-ch" });
    for (const f of [0, 0.5, 1]) root.append(node("line", { class: "us-g", x1: M.l, x2: W - M.r, y1: y(top * f), y2: y(top * f) }), node("text", { x: M.l - 6, y: y(top * f) + 4, "text-anchor": "end" }, number(Math.round(top * f))));
    const step = Math.max(1, Math.ceil(n / (W < 640 ? 7 : 12)));
    let year = null;
    for (let i = 0; i < n; i += step) { const y4 = String(list[i].iso).slice(0, 4); root.append(node("text", { x: x(i), y: H - 8, "text-anchor": "middle" }, weekName(list[i]) + (y4 !== year ? ` ${y4}` : ""))); year = y4; }
    for (const s of series) {
      if (bars) {
        s.values.forEach((v, i) => { if (v) root.append(node("rect", { class: `us-bar${s.cls ? ` ${s.cls}` : ""}${list[i].partial ? " partial" : ""}`, x: M.l + i * bw + bw * 0.12, y: y(v), width: bw * 0.76, height: y(0) - y(v) })); });
        continue;
      }
      let run = [], broken = false;
      const flush = () => { if (run.length > 1) root.append(node("polyline", { class: `us-line ${s.cls}${s.style ? ` ${s.style}` : ""}${broken ? " broken" : ""}`, points: run.join(" ") })); run = []; };
      s.values.forEach((v, i) => {
        if (v == null) { flush(); return; }
        const point = `${x(i).toFixed(1)},${y(v).toFixed(1)}`;
        if (run.length) {
          const segment = !!(list[i - 1].partial || list[i].partial);
          if (run.length === 1) broken = segment;
          else if (segment !== broken) { const last = run[run.length - 1]; flush(); run = [last]; broken = segment; }
        }
        run.push(point);
        if (list[i].partial) root.append(node("circle", { class: `us-dot ${s.cls}`, cx: x(i).toFixed(1), cy: y(v).toFixed(1), r: 3.5 }));
      });
      flush();
    }
    list.forEach((w, i) => {
      const hit = node("rect", { class: "us-hit", x: M.l + i * bw, y: M.t, width: bw, height: ih });
      hit.append(node("title", null, `${weekTip(w)}: ${series.map(s => `${s.name} ${s.values[i] == null ? "no data" : number(s.values[i])}`).join(" · ")}`));
      root.append(hit);
    });
    const box = make("div", "us-chartbox"); box.append(root);
    return box;
  }
  const lineKey = (cls, text, style) => { const s = make("span"), i = make("i", "us-ln"); i.style.borderColor = `var(--cp-${cls})`; if (style) i.style.borderTopStyle = style; s.append(i, document.createTextNode(text)); return s; };

  // The figures of a chart as a table, folded: the same numbers for a reader who does not see the chart.
  function figureTable(list, columns) {
    const d = make("details", "us-fold"), table = make("table", "us-figures"), head = make("tr"), box = make("div", "us-scroll");
    d.append(make("summary", null, "Figures by week"));
    for (const c of ["Week", ...columns.map(c => c.head)]) head.append(make("th", null, c));
    table.append(head);
    list.forEach((w, i) => {
      const tr = make("tr", null), first = make("td", null, `${w.iso}${w.partial ? " *" : ""}`);
      first.title = weekTip(w); tr.append(first);
      for (const c of columns) tr.append(make("td", null, c.values[i] == null ? "-" : number(c.values[i])));
      table.append(tr);
    });
    box.append(table); d.append(box);
    return d;
  }
  const partialNote = v => v.weeks.some(w => w.partial) ? make("p", "us-note", "A week marked * (dashed bar, hollow point) is partial: the stored days do not cover all of it, or the period ends inside it. Its figures are lower for that reason.") : null;
  const emptyWeeks = text => make("p", "us-empty", text);

  function serverPanel(v) {
    const panel = make("section", "us-panel"), list = v.weeks, named = (v.servers || []).filter(s => s.users.some(n => n != null));
    panel.append(make("h3", null, "Real users per server and week"));
    if (!named.length) { panel.append(emptyWeeks("No daily usage is stored for this selection.")); return panel; }
    const peak = s => Math.max(0, ...s.users.map(n => n || 0));
    const shown = named.length > MAX_LINES ? named.slice().sort((a, b) => peak(b) - peak(a) || a.name.localeCompare(b.name, "en")).slice(0, MAX_LINES).sort((a, b) => named.indexOf(a) - named.indexOf(b)) : named;
    const series = shown.map((s, i) => ({ name: s.name, cls: SERVER_CLASSES[i % SERVER_CLASSES.length], style: i >= SERVER_CLASSES.length ? "dashed" : "", values: s.users }));
    panel.append(chart(list, series, { width: 960, height: 210, label: `Real users per server and week, from ${list[0].start} to ${list[list.length - 1].end}` }));
    const legend = make("div", "us-legend");
    series.forEach(s => legend.append(lineKey(SERVER_COLORS[SERVER_CLASSES.indexOf(s.cls)], s.name, s.style ? "dashed" : "")));
    panel.append(legend);
    if (named.length > shown.length) panel.append(make("p", "us-note", `The ${shown.length} servers with the most users are drawn; ${named.length - shown.length} more are in the figures.`));
    panel.append(figureTable(list, named.map(s => ({ head: s.name, values: s.users }))));
    return panel;
  }

  function seriesPanel(v, title, values, cls, missing) {
    const panel = make("section", "us-panel");
    panel.append(make("h3", null, title));
    if (!values.some(n => n != null)) { panel.append(emptyWeeks(missing)); return panel; }
    panel.append(chart(v.weeks, [{ name: title, cls, values }], { bars: true, width: 560, height: 170, label: `${title}, from ${v.weeks[0].start} to ${v.weeks[v.weeks.length - 1].end}` }));
    panel.append(figureTable(v.weeks, [{ head: title, values }]));
    return panel;
  }

  function trends(body) {
    const wait = make("p", "us-note", "Reading the weeks...");
    body.append(wait);
    readWeeks().then(v => {
      wait.remove();
      if (!v.available) { body.append(emptyWeeks("No weekly figure for this selection: no daily usage is stored.")); return; }
      const messages = v.weeks.map(w => w.messages), c = v.coverage || {};
      body.append(serverPanel(v));
      const two = make("div", "us-two");
      two.append(seriesPanel(v, "Client requests per week", v.weeks.map(w => w.requests), "", "No client request is stored for this selection."),
        seriesPanel(v, "Messages per week", messages, "b2", c.mailReason || "No message statistics are stored for this selection."));
      body.append(two);
      const note = partialNote(v);
      if (note) body.append(note);
      if (v.truncated) body.append(make("p", "us-note", `Only the last ${v.weeks.length} weeks are drawn.`));
      const link = make("button", null, "its own sub-view"); link.type = "button"; link.addEventListener("click", () => api.nav({ view: "usage", sub: "adoption" }));
      const line = make("p", "us-note"); line.append(document.createTextNode("The trend of modern against legacy authentication is in "), link, document.createTextNode("."));
      body.append(line);
    }, error => { wait.remove(); body.append(emptyWeeks(`The weeks could not be read: ${error && error.message ? error.message : error}`)); });
  }

  // The trend panel of Modern against legacy authentication: users on modern authentication, on legacy authentication, and on Basic, week by week.
  function trendPanel() {
    const panel = make("section", "us-panel"), wait = make("p", "us-note", "Reading the weeks...");
    panel.append(make("h3", null, "Trend"), wait);
    readWeeks().then(v => {
      wait.remove();
      if (!v.available || !v.weeks.some(w => w.modern != null)) { panel.append(emptyWeeks("No authentication type is stored for the weeks of this selection.")); return; }
      const m = v.weeks.map(w => w.modern), l = v.weeks.map(w => w.legacy), b = v.weeks.map(w => w.basic);
      panel.append(chart(v.weeks, [{ name: "Modern (OAuth)", cls: "us-cm", values: m }, { name: "Legacy", cls: "us-cl", values: l }, { name: "of which Basic", cls: "us-cb", values: b }],
        { width: 520, height: 190, label: `Users on modern and on legacy authentication per week, from ${v.weeks[0].start} to ${v.weeks[v.weeks.length - 1].end}` }));
      const legendBox = make("div", "us-legend");
      legendBox.append(lineKey("success", "Modern (OAuth)"), lineKey("text-soft", "Legacy"), lineKey("warning", "of which Basic"));
      panel.append(legendBox);
      const note = partialNote(v);
      if (note) panel.append(note);
      panel.append(make("p", "us-note", "Users in each week, over every stored week up to the end of the period. A user who used two types in a week is counted under each."),
        figureTable(v.weeks, [{ head: "Modern", values: m }, { head: "Legacy", values: l }, { head: "of which Basic", values: b }]));
    }, error => { wait.remove(); panel.append(emptyWeeks(`The weeks could not be read: ${error && error.message ? error.message : error}`)); });
    return panel;
  }

  function adoption(body) {
    const wait = make("p", "us-note", "Reading the figures...");
    body.append(wait);
    read().then(v => {
      wait.remove();
      if (!v.available) { body.append(make("p", "us-empty", "No authentication figure for this selection.")); return; }
      const grid = make("div", "us-two");
      grid.append(usersPanel(v), trendPanel());
      body.append(grid, protocolsPanel(v));
    }, error => { wait.remove(); body.append(make("p", "us-empty", `The figures could not be read: ${error && error.message ? error.message : error}`)); });
  }

  api.addOverview("usage", overview);
  api.addTab("trends", "Trends", { view: "usage",
    caption: "Week by week, from the daily usage kept in the database, over every stored week up to the end of the period. A week runs from Monday to Sunday.",
    render: trends });
  api.addTab("adoption", "Modern against legacy authentication", { view: "usage",
    caption: "Modern authentication is OAuth, a token. Legacy authentication is Windows authentication (Kerberos, NTLM, Negotiate) and Basic, where a password travels with every request. A user who used two types in the period is counted under each.",
    render: adoption });
} });
