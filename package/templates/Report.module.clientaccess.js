// Page module "clientaccess": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the Client access view: its overview (tiles, client requests per hour, the protocols in use) and Protocol statistics (one card per protocol).
// The figures are those of the engine: GET /api/views/client in the portal, ext.views.client of the description in a report.
(__exl.modules = __exl.modules || []).push({ name: "clientaccess", init(api) {
  if (api.meta.edge) return;
  const { make, number } = api, SVG = "http://www.w3.org/2000/svg", datasets = api.meta.datasets || {};
  api.css(`
.ca-tiles { display:grid; grid-template-columns:repeat(auto-fit,minmax(230px,1fr)); gap:16px; margin:0 0 16px; }
button.tile.ca-tile { display:block; font:inherit; text-align:left; cursor:pointer; }
button.tile.ca-tile:disabled { cursor:default; transform:none; border-color:var(--cp-border); }
.ca-tile strong.bad { color:var(--cp-danger); } .ca-tile strong.warn { color:var(--cp-warning); }
.ca-tile small.ca-go { color:var(--cp-link); }
.ca-panel { background:var(--cp-surface); border:1px solid var(--cp-border); border-radius:16px; padding:16px 18px; margin-bottom:16px; }
.ca-panel h3 { margin:0 0 4px; font-size:16px; } .ca-panel .ca-source { margin:0 0 8px; font-size:12px; color:var(--cp-text-muted); }
.ca-chart rect.ca-col { fill:var(--cp-accent); opacity:.85; } .ca-chart rect.ca-click { cursor:pointer; }
.ca-chart rect.ca-click:hover, .ca-chart rect.ca-click:focus { opacity:1; outline:none; stroke:var(--cp-text); stroke-width:1; }
.ca-chart text { fill:var(--cp-text-muted); font-size:11px; } .ca-chart line { stroke:var(--cp-border); }
.ca-chips { display:flex; flex-wrap:wrap; gap:8px; }
.ca-chips button { font:inherit; padding:3px 12px; border:1px solid var(--cp-border); border-radius:999px; background:var(--cp-surface); color:var(--cp-text); cursor:pointer; }
.ca-chips button:hover, .ca-chips button:focus { border-color:var(--cp-accent); color:var(--cp-accent); outline:none; }
.ca-cards { display:grid; grid-template-columns:repeat(auto-fill,minmax(320px,1fr)); gap:16px; }
.ca-card { border:1px solid var(--cp-border); border-radius:14px; padding:16px; background:linear-gradient(160deg,var(--cp-surface) 55%,var(--cp-surface-soft)); scroll-margin-top:64px; }
.ca-card.ca-focus { border-color:var(--cp-accent); }
.ca-card .ca-line { font-size:12px; color:var(--cp-text-muted); margin:6px 0; }
.ca-around { display:flex; flex-wrap:wrap; gap:6px; margin-top:10px; }
.ca-around button { font:inherit; font-size:12px; padding:2px 10px; border:1px solid var(--cp-border); border-radius:8px; background:var(--cp-surface); color:var(--cp-link); cursor:pointer; }
.ca-around button:hover, .ca-around button:focus { border-color:var(--cp-accent); outline:none; }
.ca-note { color:var(--cp-text-muted); font-size:12px; margin:6px 0 12px; }
.ca-empty { border:1px dashed var(--cp-border-strong); border-radius:12px; padding:14px 16px; }
`);

  const el = (tag, cls, text) => make(tag, cls, text);
  const svg = (parent, tag, attrs, text) => { const e = document.createElementNS(SVG, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (text != null) e.textContent = text; parent.append(e); return e; };
  const detail = !!datasets.sessions;
  const NO_FAILURE = ["OK", "OK (slow)"];

  // The figures are asked once for the two sub-views; a failed call is asked again by the next one that opens.
  let figures = null;
  const load = () => figures || (figures = fetchFigures().catch(error => { figures = null; throw error; }));
  async function fetchFigures() {
    if (!api.served) {
      const views = await api.ext("views");
      return views && views.client ? views.client : { available: false };
    }
    const data = await api.get("/api/views/client");
    // The unresolved failures are in the servers of the overview, which the page has asked for already.
    if (data && data.available !== false && data.tiles && datasets.issues && data.tiles.unresolved == null) {
      try {
        const part = (await api.get("/api/overview/servers")).servers, at = part ? part.columns.findIndex(c => c.name === "Unresolved failures") : -1;
        if (at >= 0) data.tiles.unresolved = part.rows.reduce((sum, r) => sum + (Number(r.cells[at]) || 0), 0);
      } catch { }
    }
    return data;
  }

  const notes = [];
  const scopeNote = () => {
    const note = el("p", "ca-note");
    const update = () => { const s = api.scope(); note.textContent = !api.served && (s.server || s.user) ? "These figures are those of every server and user of the report; the scope narrows the lists that open from them." : ""; note.hidden = !note.textContent; };
    notes.push(update); update();
    return note;
  };
  api.onScope(() => { for (const update of notes) update(); });

  const reasonText = r => ({ PeriodTooLarge: "the period is longer than 31 days" }[r] || (r ? String(r) : "no reason was given"));
  const failureText = error => error && error.message ? error.message : "the call failed";
  function unavailable(holder, text) {
    holder.replaceChildren();
    const box = el("div", "ca-empty"); box.append(`This part of the page is not available: ${text}. The lists of this view are complete.`);
    holder.append(box);
  }
  function whenReady(holder, draw) {
    holder.append(el("p", "ca-note", "Loading..."));
    load().then(data => {
      holder.replaceChildren();
      if (!data || data.available === false) { unavailable(holder, data && data.reason ? reasonText(data.reason) : "this report holds no figures for it"); return; }
      holder.append(scopeNote());
      draw(holder, data);
    }, error => unavailable(holder, failureText(error)));
  }
  const panel = (title, source) => {
    const box = el("section", "ca-panel"); box.append(el("h3", null, title));
    if (source) box.append(el("p", "ca-source", source));
    return box;
  };

  // ---- Overview ------------------------------------------------------------------------------------------------------------------------
  function tile(o) {
    const b = el("button", "tile ca-tile"); b.type = "button";
    b.append(el("span", "tile-label", o.label), el("strong", o.value > 0 ? o.tone : null, number(o.value)), el("small", null, o.note));
    if (o.nav) { b.append(el("small", "ca-go", o.go)); b.addEventListener("click", () => api.nav({ view: "client", ...o.nav })); } else b.disabled = true;
    return b;
  }
  function tiles(t) {
    const row = el("div", "ca-tiles");
    if (detail) {
      row.append(
        tile({ label: "Sessions with failures", value: t.sessionsWithFailures, tone: "bad", note: "client session(s) with at least one failed request", go: "Opens Client sessions, with failures",
          nav: { sub: "sessions", filters: { "m.Outcome": NO_FAILURE, "x.Outcome": "1" } } }),
        tile({ label: "Slow sessions", value: t.slowSessions, tone: "warn", note: "client session(s) with a slow request and no failure", go: "Opens Client sessions, slowest first",
          nav: { sub: "sessions", filters: { "m.Outcome": "OK (slow)" }, sort: ["Average (ms)", -1] } }));
      if (datasets.issues && t.unresolved != null)
        row.append(tile({ label: "Unresolved failures", value: t.unresolved, tone: "bad", note: "no success of the same user afterwards", go: "Opens Failed and slow requests, unresolved",
          nav: { sub: "issues", filters: { "m.Resolution": "Unresolved" } } }));
    } else {
      row.append(tile({ label: "Failed requests", value: t.failedRequests, tone: "bad", note: "request(s) of real users that failed", go: "Opens Operations, highest failure rate first",
        nav: datasets.operations ? { sub: "operations", sort: ["Failure rate (%)", -1] } : null }));
      if (t.slowRequests != null)
        row.append(tile({ label: "Slow requests", value: t.slowRequests, tone: "warn", note: "successful request(s) above the slow threshold", go: "Opens Operations, most slow requests first",
          nav: datasets.operations ? { sub: "operations", sort: ["Slow", -1] } : null }));
    }
    return row;
  }

  function chart(c) {
    const hours = c.unit === "hour", rows = c.rows, clickable = hours && detail;
    const box = panel(`Client requests per ${c.unit}`, hours
      ? `Requests of the client sessions that started in each hour.${c.zone === "UTC" ? " Hours are UTC: the time zone of this report has a half-hour offset." : ""}${clickable ? " Click a bar to open the client sessions of that hour." : ""}`
      : "Requests per day. The hours come from the client sessions, which are kept for a limited time and do not cover this period.");
    const width = 1176, left = 52, top = 10, height = 150, max = Math.max(1, ...rows.map(r => r[1])), step = (width - left) / Math.max(1, rows.length);
    const root = svg(box, "svg", { viewBox: `0 0 ${width} ${height + 30}`, class: "ca-chart", role: "img", "aria-label": `Client requests per ${c.unit}` });
    root.style.width = "100%"; root.style.height = "auto";
    for (const v of [0, Math.round(max / 2), max]) { const y = top + height - v / max * height; svg(root, "line", { x1: left, x2: width, y1: y, y2: y }); svg(root, "text", { x: left - 6, y: y + 4, "text-anchor": "end" }, number(v)); }
    const every = Math.max(1, Math.ceil(rows.length / 12));
    rows.forEach((r, i) => {
      const barHeight = r[1] / max * height, x = left + i * step, when = api.stamp(r[0]), label = hours ? when.slice(0, 16) : when.slice(0, 10);
      const rect = svg(root, "rect", { class: `ca-col${clickable ? " ca-click" : ""}`, x: x + 1, y: top + height - barHeight, width: Math.max(1, step - 2), height: Math.max(0, barHeight) });
      const text = `${label}: ${number(r[1])} ${r[1] === 1 ? "request" : "requests"}`;
      svg(rect, "title", {}, text);
      if (clickable) {
        rect.setAttribute("tabindex", "0"); rect.setAttribute("role", "button"); rect.setAttribute("aria-label", text);
        const open = () => api.nav({ view: "client", sub: "sessions", extra: [{ label: `Started in the hour of ${label}`, q: `start>="${label}" start<"${api.stamp(r[0] + 3600).slice(0, 16)}"` }] });
        rect.addEventListener("click", open); rect.addEventListener("keydown", e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); open(); } });
      }
      if (hours ? (r[0] % 86400 === 0 || i === 0) : i % every === 0) svg(root, "text", { x: x + 2, y: top + height + 16 }, when.slice(5, 10));
    });
    return box;
  }

  let focused = null;
  const cardOf = (body, protocol) => [...body.querySelectorAll(".ca-card")].find(c => c.dataset.protocol === protocol) || null;
  function reveal(body) {
    if (!focused) return;
    const card = cardOf(body, focused);
    if (!card) return;
    focused = null;
    for (const c of body.querySelectorAll(".ca-card")) c.classList.toggle("ca-focus", c === card);
    card.scrollIntoView({ block: "start" });
  }

  function chips(list, protocolsBody) {
    const box = panel("Protocols in use");
    if (!list.length) { box.append(el("p", "ca-note", "No client request in this period.")); return box; }
    const row = el("div", "ca-chips");
    for (const p of list) {
      const b = el("button", null, p.protocol); b.type = "button"; b.title = `Open the statistics of ${p.protocol}`;
      b.addEventListener("click", () => { focused = p.protocol; api.nav({ view: "client", sub: "protocols" }); reveal(protocolsBody); });
      row.append(b);
    }
    box.append(row);
    return box;
  }

  let protocolsBody = null;
  api.addOverview("client", body => {
    const holder = el("div"); body.append(holder);
    whenReady(holder, (box, data) => {
      box.append(tiles(data.tiles));
      box.append(data.tiles.requests > 0 ? chart(data.chart) : panel("Client requests", "No client request in this period."));
      box.append(chips(data.protocols, protocolsBody));
      if (data.notCollected && data.notCollected.length) box.append(el("p", "ca-note", api.functions("clientAccessNotCollectedOn", { servers: data.notCollected.join(", "), functions: "Transport" })));
    });
  }, { caption: "Failures and slow requests of the clients, and when in the day the requests come. Each tile opens the list behind it." });

  // ---- Protocol statistics -------------------------------------------------------------------------------------------------------------
  const AUTH = { basic: ["warn", "Basic still used"], legacy: [null, "Legacy authentication used"], modern: ["good", "Modern authentication only"] };
  function card(p, serverSide) {
    const c = el("article", "ca-card"); c.dataset.protocol = p.protocol;
    const head = el("div", "card-head"); head.append(el("strong", null, p.protocol));
    const auth = AUTH[p.authentication];
    if (auth) head.append(el("span", `pill${auth[0] ? ` ${auth[0]}` : ""}`, auth[1]));
    const kv = el("div", "kv");
    for (const [label, value] of [["Requests", number(p.requests)], ["Users", number(p.users)], ["Average latency seen by the clients", p.averageMs == null ? "-" : api.duration(p.averageMs)]]) { const d = el("div", null, label); d.prepend(el("b", null, value)); kv.append(d); }
    const failed = `${number(p.failed)} failed${p.slow != null ? `, ${number(p.slow)} slow` : ""}${p.maxMs != null ? `, slowest request ${api.duration(p.maxMs)}` : ""}`;
    c.append(head, kv, el("p", "ca-line", failed));
    if (!serverSide.collected) c.append(el("p", "ca-line", "Server side: no performance counter is collected on these servers."));
    const around = el("div", "ca-around");
    const go = (label, sub) => { const b = el("button", null, label); b.type = "button"; b.addEventListener("click", () => api.nav({ view: "client", sub, filters: { "m.Protocol": p.protocol } })); around.append(b); };
    if (datasets.sessions) go("Sessions", "sessions");
    if (datasets.operations) go("Operations", "operations");
    if (datasets.authentication) go("Authentication", "authentication");
    if (around.childNodes.length) c.append(around);
    return c;
  }

  const first = ["sessions", "issues", "users", "operations", "authentication"].find(name => datasets[name]);
  protocolsBody = api.addTab("protocols", "Protocol statistics", { view: "client", before: first, caption: "One card per protocol. Latency is the average over the requests that the client access logs record: what the clients see, not the server alone.",
    render(body) {
      const holder = el("div"); body.append(holder);
      whenReady(holder, (box, data) => {
        if (!data.protocols.length) { box.append(el("div", "ca-empty", "No client request in this period.")); return; }
        const cards = el("div", "ca-cards");
        for (const p of data.protocols) cards.append(card(p, data.serverSide || {}));
        box.append(cards);
        reveal(body);
      });
    } });
} });
