// Page module "mailstats": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
(__exl.modules = __exl.modules || []).push({ name: "mailstats", init(api) {
  const { make, number } = api, SVG = "http://www.w3.org/2000/svg", edge = api.meta.edge === true;
  api.css(`
.ms-head { display:flex; justify-content:space-between; align-items:flex-end; gap:12px; flex-wrap:wrap; margin-bottom:12px; }
.ms-head h2 { margin:0; font-size:20px; } .ms-head .row { display:flex; gap:8px; align-items:center; flex-wrap:wrap; }
.ms-head button.on { border-color:var(--cp-accent); background:var(--cp-accent-soft); color:var(--cp-accent); }
.ms-tiles { display:grid; grid-template-columns:repeat(auto-fit,minmax(170px,1fr)); gap:12px; margin-bottom:16px; }
button.ms-tile { text-align:left; font:inherit; color:inherit; border:1px solid var(--cp-border); border-radius:14px; padding:12px 14px; background:var(--cp-surface); cursor:pointer; }
button.ms-tile:hover { border-color:var(--cp-accent); }
.ms-tile span { display:block; font-size:12.5px; color:var(--cp-text-muted); } .ms-tile strong { display:block; font-size:26px; line-height:1.25; font-variant-numeric:tabular-nums; } .ms-tile small { display:block; color:var(--cp-text-muted); font-size:11.5px; }
.ms-panel { background:var(--cp-surface); border:1px solid var(--cp-border); border-radius:16px; padding:16px 18px; margin-bottom:16px; }
.ms-panel h3 { margin:0 0 4px; font-size:16px; } .ms-panel .ms-source { margin:0 0 8px; font-size:12px; color:var(--cp-text-muted); }
.ms-two { display:grid; grid-template-columns:minmax(0,1fr) minmax(0,1fr); gap:16px; } .ms-two > * { min-width:0; } @media (max-width:980px) { .ms-two { grid-template-columns:minmax(0,1fr); } }
.ms-scroll { overflow-x:auto; max-width:100%; } .ms-table { border-collapse:collapse; width:100%; font-size:13px; } .ms-table th { text-align:left; font-weight:600; border-bottom:1px solid var(--cp-border-strong); padding:5px 8px; white-space:nowrap; }
.ms-table td { padding:5px 8px; border-bottom:1px solid var(--cp-border); vertical-align:top; } .ms-table .num { text-align:right; font-variant-numeric:tabular-nums; }
.ms-table tr.ms-click { cursor:pointer; } .ms-table tr.ms-click:hover { background:var(--cp-accent-soft); }
.ms-table button.ms-link { font:inherit; padding:0; border:0; background:none; color:var(--cp-link); cursor:pointer; text-align:left; }
.ms-bar { display:inline-block; height:10px; border-radius:0 4px 4px 0; background:var(--cp-accent); vertical-align:middle; }
.ms-chart rect.ms-col { fill:var(--cp-accent); opacity:.85; } .ms-chart rect.ms-open { cursor:pointer; } .ms-chart rect.ms-col:hover, .ms-chart rect.ms-col:focus { opacity:1; outline:none; stroke:var(--cp-text); stroke-width:1; }
.ms-chart text { fill:var(--cp-text-muted); font-size:11px; } .ms-chart line { stroke:var(--cp-border); }
.ms-note { color:var(--cp-text-muted); font-size:12px; margin:6px 0 0; }
.ms-empty { border:1px dashed var(--cp-border-strong); border-radius:12px; padding:14px 16px; }
.ms-switch button.on { border-color:var(--cp-accent); background:var(--cp-accent-soft); }
.ms-fold { border:1px solid var(--cp-border); border-radius:12px; margin:0 0 8px; background:var(--cp-surface); scroll-margin-top:64px; }
.ms-fold > summary { display:flex; gap:6px 12px; align-items:baseline; flex-wrap:wrap; padding:9px 14px; cursor:pointer; font-size:14px; }
.ms-fold > summary .ms-ft { font-weight:600; } .ms-fold > summary .ms-fs { color:var(--cp-text-muted); font-size:12px; font-weight:400; }
.ms-fold > .ms-fb { padding:2px 14px 14px; min-width:0; } .ms-fold h3 { margin:12px 0 4px; font-size:14px; }
.ms-group { margin:14px 0 6px; font-size:13px; font-weight:600; color:var(--cp-text-muted); text-transform:uppercase; letter-spacing:.04em; }
`);

  const pct = x => x == null ? "" : `${(x * 100).toFixed(x > 0 && x < 0.1 ? 1 : 0)}%`;
  const dur = ms => ms == null ? "-" : api.duration(ms);
  const kb = n => api.bytes(n * 1024);
  const day = seconds => api.stamp(seconds).slice(0, 10);
  const el = (tag, cls, text) => make(tag, cls, text);
  const svg = (parent, tag, attrs, text) => { const e = document.createElementNS(SVG, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (text != null) e.textContent = text; parent.append(e); return e; };

  function panel(title, source) {
    const box = el("section", "ms-panel"); box.append(el("h3", null, title));
    if (source) box.append(el("p", "ms-source", source));
    return box;
  }
  function table(columns, rows, options = {}) {
    const t = el("table", "ms-table"), head = el("tr");
    for (const c of columns) { const th = el("th", c.num ? "num" : null, c.label); head.append(th); }
    t.append(head);
    for (const r of rows) {
      const tr = el("tr", r.go ? "ms-click" : null);
      columns.forEach((c, i) => {
        const td = el("td", c.num ? "num" : null), v = r.cells[i];
        if (v instanceof Node) td.append(v); else if (v != null) td.append(document.createTextNode(String(v)));
        if (i === 0 && r.go) { const b = el("button", "ms-link"); b.type = "button"; b.append(...td.childNodes); td.replaceChildren(b); b.addEventListener("click", e => { e.stopPropagation(); r.go(); }); }
        tr.append(td);
      });
      if (r.go) tr.addEventListener("click", () => r.go());
      t.append(tr);
    }
    const wrap = el("div", "ms-scroll"); wrap.append(t);
    return wrap;
  }
  const barCell = (value, max) => { const b = el("span", "ms-bar"); b.style.width = `${Math.max(1, Math.round(100 * value / Math.max(1, max)))}%`; return b; };
  const quote = text => `"${String(text).replace(/"/g, "'")}"`;
  // The lists of messages exist in the portal and in the detailed report only: a row or a bar that would open them does nothing else there.
  const detail = api.served || api.meta.detailed === true;
  const go = (tab, expression) => tab === "messages" && !detail ? null : () => api.openTab(tab, expression);
  const plural = (n, one, many) => `${number(n)} ${n === 1 ? one : many}`;
  function classLabels(bounds, format) {
    const out = [];
    for (let i = 0; i <= bounds.length; i++) out.push(i === 0 ? `under ${format(bounds[0])}` : i === bounds.length ? `over ${format(bounds[i - 1])}` : `${format(bounds[i - 1])} to ${format(bounds[i])}`);
    return out;
  }

  function hours(data) {
    const h = data.hourly, rows = h.rows, box = panel("Messages per hour",
      `Messages by the hour of their last event, counted at the server that received them first${h.unit === "day" ? " (one bar per day above 14 days)" : ""}. ${h.zone === "UTC" ? "Hours are UTC: the time zone of this report has a half-hour offset. " : ""}Hover a bar for its figures${detail ? `; click it to open Messages on that ${h.unit}` : ""}.`);
    box.id = "ms-hours";
    if (!rows.length) return box;
    const width = 1176, left = 44, top = 10, height = 150, max = Math.max(1, ...rows.map(r => r[1])), step = (width - left) / rows.length;
    const root = svg(box, "svg", { viewBox: `0 0 ${width} ${height + 30}`, class: "ms-chart", role: "img", "aria-label": "Messages per hour" });
    root.style.width = "100%"; root.style.height = "auto";
    for (const v of [0, Math.round(max / 2), max]) { const y = top + height - v / max * height; svg(root, "line", { x1: left, x2: width, y1: y, y2: y }); svg(root, "text", { x: left - 6, y: y + 4, "text-anchor": "end" }, number(v)); }
    rows.forEach((r, i) => {
      const barHeight = r[1] / max * height, x = left + i * step;
      const rect = svg(root, "rect", { class: "ms-col", x: x + 1, y: top + height - barHeight, width: Math.max(1, step - 2), height: Math.max(0, barHeight) });
      const text = `${h.unit === "day" ? day(r[0]) : api.stamp(r[0]).slice(0, 16)}\n${number(r[1])} ${r[1] === 1 ? "message" : "messages"}\n${number(r[3] + r[4])} refused or deferred`;
      svg(rect, "title", {}, text); rect.setAttribute("aria-label", text.replace(/\n/g, ", "));
      const open = go("messages", h.unit === "day" ? `lastevent:${day(r[0])}` : `lastevent>=${quote(api.stamp(r[0]).slice(0, 16))} lastevent<${quote(api.stamp(r[0] + 3600).slice(0, 16))}`);
      if (open) {
        rect.setAttribute("class", "ms-col ms-open"); rect.setAttribute("tabindex", "0"); rect.setAttribute("role", "button");
        rect.addEventListener("click", open); rect.addEventListener("keydown", e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); open(); } });
      }
      if (h.unit === "hour" ? ((r[0] % 86400) === 0 || i === 0) : (i % 7 === 0)) svg(root, "text", { x: x + 2, y: top + height + 16 }, day(r[0]).slice(5));
    });
    return box;
  }

  function distribution(title, source, counts, labels, rowGo) {
    const total = counts.reduce((a, b) => a + b, 0), max = Math.max(0, ...counts);
    return [el("p", "ms-source", source), table([{ label: title === "Delivery time" ? "Delivered in" : "Size" }, { label: "Messages", num: true }, { label: "Share", num: true }, { label: "" }],
      counts.map((n, i) => ({ cells: [labels[i], number(n), pct(total ? n / total : 0), barCell(n, max)], go: rowGo ? rowGo(i) : null })))];
  }

  function render(body) {
    let direction = null;
    // The blocks the reader opened stay open when the figures are asked again (the direction of the portal).
    const opened = new Set();
    const holder = el("div"); body.append(holder);
    const empty = message => { holder.replaceChildren(); const b = el("div", "ms-empty"); b.append(message); holder.append(b); };
    const reasonText = r => ({ PeriodTooLarge: "the period is longer than 31 days", MailStatPending: "the statistics are being counted", RollupPending: "the statistics are being counted", UserFilter: "a user is selected" }[r] || String(r || "no reason was given"));
    // A block that is folded: a line with its title and a short summary; a click opens it and a link to it opens it.
    function fold(id, title, summary, ...content) {
      const d = el("details", "ms-fold"), head = el("summary"), line = el("span", "ms-fs", summary), inner = el("div", "ms-fb");
      d.id = id; d.open = opened.has(id);
      head.append(el("span", "ms-ft", title), line); inner.append(...content.filter(x => x != null)); d.append(head, inner);
      d.addEventListener("toggle", () => { if (d.open) opened.add(id); else opened.delete(id); });
      d.summaryLine = line;
      return d;
    }
    async function load() {
      holder.replaceChildren(el("p", "ms-note", "Loading..."));
      let data;
      try { data = api.served ? await api.get("/api/smtp/statistics", direction ? { direction } : {}) : await api.ext("mailStatistics"); }
      catch (error) { empty(`This part of the report is not available: ${error && error.message ? error.message : "the call failed"}. The rest of the report is complete.`); return; }
      if (!data || data.available === false) {
        if (data && !data.reason) empty(`Mail statistics: nothing collected for ${(api.meta.servers && api.meta.servers.length ? api.meta.servers : api.meta.configuredServers || []).join(", ") || "these servers"}. Either nothing happened, or this log is off or was not read. The report cannot tell the two apart: check with -Mode Status.`);
        else empty(`This part of the report is not available: ${reasonText(data && data.reason)}. The rest of the report is complete.`);
        return;
      }
      draw(data);
    }

    function draw(data) {
      holder.replaceChildren();
      const meta = api.meta, t = data.tiles || {};
      const head = el("div", "ms-head"), title = el("div");
      title.append(el("span", "label", "Mail statistics"), el("h2", null, `Mail flow, ${String(meta.periodStart || "").slice(0, 10)} to ${String(meta.periodEnd || "").slice(0, 10)}`));
      head.append(title);
      if (api.served) {
        const row = el("div", "row"); row.append(el("span", "muted", "Direction"));
        for (const [label, value] of [["All", null], ["Incoming", "Inbound"], ["Outgoing", "Outbound"]]) {
          const b = el("button", value === direction ? "on" : null, label); b.type = "button";
          b.addEventListener("click", () => { direction = value; load(); }); row.append(b);
        }
        head.append(row);
      }
      holder.append(head);

      // Tiles: each one goes to the block that explains it; a block that is folded opens.
      const targets = {};
      const tile = (label, value, small, target) => {
        const b = el("button", "ms-tile"); b.type = "button"; b.append(el("span", null, label), el("strong", null, value), el("small", null, small));
        b.addEventListener("click", () => { const n = targets[target]; if (!n) return; if (n.tagName === "DETAILS") n.open = true; n.scrollIntoView({ block: "start", behavior: "smooth" }); }); return b;
      };
      const tlsRows = data.tls || [], tlsTotal = tlsRows.reduce((a, r) => a + r.n, 0);
      const byVersion = new Map();
      for (const r of tlsRows) byVersion.set(r.version, (byVersion.get(r.version) || 0) + r.n);
      const tlsText = [...byVersion.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([v, n]) => `${v || "none"}: ${pct(tlsTotal ? n / tlsTotal : 0)}`).join(" - ");
      const directionName = { Inbound: "incoming", Outbound: "outgoing" }[direction];
      const tiles = el("div", "ms-tiles");
      tiles.append(
        tile("Messages per day", number(t.perDay), `${t.peakHourMessages ? `peak ${number(t.peakHourMessages)} in one hour` : ""}${directionName ? `${t.peakHourMessages ? " - " : ""}${number(t.messages)} ${directionName} in the period` : ""}`, "hours"),
        tile("Delivery time (median)", dur(t.medianMs), `average ${dur(t.averageMs)} - 95% under ${dur(t.p95Ms)}`, "delivery"),
        tile("Slowest 1%", t.slowest1PercentMs == null ? "-" : `> ${dur(t.slowest1PercentMs)}`, `${number(t.slowest1PercentMessages)} ${t.slowest1PercentMessages === 1 ? "message" : "messages"}`, "delivery"),
        tile("Refused or deferred", pct(t.transactions ? t.refusedOrDeferred / t.transactions : 0), `${number(t.refused)} refused, ${number(t.deferred)} deferred`, "refusals"),
        tile("SMTP with TLS", pct(t.tlsShare), tlsText || "-", "tls"),
        tile("Signed-in senders", pct(t.signedInShare), `anonymous: ${pct(t.transactions ? 1 - t.signedInShare : 0)} (${edge ? "Internet hosts" : "internet and relays"})`, "connectors"));
      holder.append(tiles);
      if (data.hourly) holder.append(targets.hours = hours(data));

      // Delivery time and message size.
      const d = data.delivery, s = data.size;
      const approx = d && d.exact ? "" : " Medians and percentiles are estimated inside their classes.";
      const deliveryLabels = classLabels(d.bounds, dur);
      const dp = fold("ms-delivery", "Delivery time", `${deliveryLabels.length} classes, from ${deliveryLabels[0]} to ${deliveryLabels[deliveryLabels.length - 1]}; medians per direction`,
        ...distribution("Delivery time", edge ? "From the first to the last log event of each message on the Edge servers: the time it spent at the perimeter, not its whole journey. A message handed to the next hop counts as delivered."
          : "From the first to the last log event of each delivered message on the collected servers. Mail handed to a server outside the collection stops at the hand-off.", d.counts, deliveryLabels),
        el("p", "ms-note", `Median ${dur(d.medianMs)} - 95th percentile ${dur(d.p95Ms)}${d.maxMs != null ? ` - maximum ${dur(d.maxMs)}` : ""}. Per direction: incoming ${dur(d.byDirection && d.byDirection.Inbound)}, outgoing ${dur(d.byDirection && d.byDirection.Outbound)} (medians).${approx}`));
      targets.delivery = dp;
      const labels = classLabels(s.bounds, kb);
      const sp = fold("ms-size", "Message size", `total volume ${api.bytes(s.totalBytes)}, largest ${s.largestKb == null ? "-" : kb(s.largestKb)}`,
        ...distribution("Message size", "Source: message tracking (total-bytes).", s.counts, labels, i => {
          const lo = i === 0 ? null : s.bounds[i - 1], hi = i === s.bounds.length ? null : s.bounds[i];
          return go("messages", lo == null ? `sizekb<${hi}` : hi == null ? `sizekb>=${lo}` : `sizekb>=${lo} sizekb<${hi}`);
        }),
        el("p", "ms-note", `Total volume: ${api.bytes(s.totalBytes)}. Median ${kb(s.medianKb || 0)} - average ${kb(s.averageKb || 0)} - 95th percentile ${kb(s.p95Kb || 0)} - largest ${s.largestKb == null ? "-" : kb(s.largestKb)}.${s.recipientsPerMessage == null ? "" : ` Recipients per message: ${s.recipientsPerMessage}.`}${approx}`));

      // By server and connector, and the TLS versions.
      const since = data.since || {}, connectors = data.connectors || [], countedConnections = connectors.some(c => c.connections != null), withSessions = connectors.some(c => c.sessionsWithMail != null);
      const columns = [{ label: "Server" }, { label: "Connector" }, { label: "Direction" }, { label: "Transactions", num: true }];
      if (withSessions) columns.push({ label: "Sessions with mail", num: true });
      if (countedConnections) columns.push({ label: "Connections", num: true });
      columns.push({ label: "Refused", num: true }, { label: "Deferred", num: true }, { label: "TLS", num: true }, { label: "Signed in", num: true });
      const serverCount = new Set(connectors.map(c => String(c.server).toLowerCase())).size;
      const cp = fold("ms-connectors", "By server and connector", `${plural(connectors.length, "connector", "connectors")} on ${plural(serverCount, "server", "servers")}: transactions, refused, deferred, TLS, signed in`,
        el("p", "ms-source", "Transactions are the MAIL FROM commands that reached a result. Source: the SMTP clients of the period."),
        table(columns, connectors.map(c => ({
          cells: [c.server, c.connector, c.direction, number(c.transactions), ...(withSessions ? [c.sessionsWithMail == null ? "" : number(c.sessionsWithMail)] : []), ...(countedConnections ? [c.connections == null ? "" : number(c.connections)] : []),
            `${number(c.refused)} (${pct(c.transactions ? c.refused / c.transactions : 0)})`, number(c.deferred), pct(c.tlsShare), pct(c.signedInShare)],
          go: String(c.direction).toLowerCase() === "send" ? () => api.nav({ view: "mail", sub: "queues", focus: { part: `qd-${String(c.server).toLowerCase()}` } }) : go("smtpclients", `connector:${quote("=" + c.connector)} server:${quote("=" + c.server)}`)
        }))),
        el("p", "ms-note", `A line of mail received opens its SMTP clients; a line of mail sent opens the destinations of its server.${countedConnections && since.connections ? ` Connections are counted since ${day(since.connections)}.` : ""}`));
      targets.connectors = cp;

      const tpContent = [el("p", "ms-source", "Source: the SMTP clients of the period.")];
      const versions = [...byVersion.keys()].sort((a, b) => (a === "") - (b === "") || a.localeCompare(b));
      const per = (v, dir) => tlsRows.filter(r => r.version === v && r.direction === dir).reduce((a, r) => a + r.n, 0);
      tpContent.push(table([{ label: "Protocol" }, { label: "Received", num: true }, { label: "Sent", num: true }, { label: "Share", num: true }, { label: "" }],
        versions.map(v => {
          const name = v === "" ? "No TLS" : v === "STARTTLS" ? "STARTTLS (version not logged)" : v, old = tlsRows.some(r => r.version === v && r.old);
          const label = old ? (() => { const s2 = el("span", "pill warn", name); return s2; })() : name;
          return { cells: [label, number(per(v, "Receive")), number(per(v, "Send")), pct(tlsTotal ? byVersion.get(v) / tlsTotal : 0), barCell(byVersion.get(v), tlsTotal)],
            go: go("smtpclients", v === "" ? `tls:${quote("=")}` : `tls:${quote("=" + v)}`) };
        })));
      const ciphers = tlsRows.filter(r => r.cipher);
      if (ciphers.length) {
        tpContent.push(el("p", "ms-note", `Cipher of each version${since.tlsDetail ? `, recorded since ${day(since.tlsDetail)}` : ""}.`));
        tpContent.push(table([{ label: "Protocol" }, { label: "Cipher" }, { label: "Direction" }, { label: "Transactions", num: true }], ciphers.map(r => ({ cells: [r.version || "No TLS", r.cipher, r.direction === "Receive" ? "Received" : "Sent", number(r.n)] }))));
      }
      const tp = fold("ms-tls", "TLS versions and ciphers", `${plural(versions.length, "version", "versions")}, received and sent`, ...tpContent);
      targets.tls = tp;

      // Top domains, top relays, refusals.
      const domains = data.domains || {};
      let side = "sender";
      const list = el("div"), switcher = el("div", "ms-switch");
      const dp2 = fold("ms-domains", "Top domains", "", el("p", "ms-source", "Domains, never addresses. Yours are marked."), switcher, list);
      const drawDomains = () => {
        list.replaceChildren();
        const items = domains[side] || [];
        dp2.summaryLine.textContent = domains.tooLarge ? "too many messages to list" : `${plural(items.length, `${side} domain`, `${side} domains`)}; domains, never addresses`;
        if (domains.tooLarge) { list.append(el("p", "ms-note", "This selection holds too many messages to list its domains in the portal. Build a report for this period.")); return; }
        const other = domains.other && domains.other[side] ? domains.other[side] : { domains: 0, messages: 0 };
        const rows = items.map(x => {
          const name = x.own ? (() => { const s3 = el("span"); s3.append(document.createTextNode(`${x.domain} `), el("span", "pill good", "yours")); return s3; })() : x.domain;
          return { cells: [name, number(x.messages), pct(x.share), api.bytes(x.bytes), number(x.refused)], go: go("messages", side === "sender" ? `sender:${quote("@" + x.domain)}` : `recipients:${quote("@" + x.domain)}`) };
        });
        if (other.domains > 0) { const m = el("span", "muted", `${number(other.domains)} other domains`); rows.push({ cells: [m, number(other.messages), "", "", ""] }); }
        list.append(table([{ label: "Domain" }, { label: "Messages", num: true }, { label: "Share", num: true }, { label: "Volume", num: true }, { label: "Refused", num: true }], rows));
        if (domains.capped) list.append(el("p", "ms-note", "The counters of the domains are full: the domains seen after that are in the other domains."));
      };
      for (const [label, value] of [["Sender domains", "sender"], ["Recipient domains", "recipient"]]) {
        const b = el("button", value === side ? "on" : null, label); b.type = "button";
        b.addEventListener("click", () => { side = value; for (const x of switcher.children) x.classList.toggle("on", x === b); drawDomains(); }); switcher.append(b);
      }
      drawDomains();

      const hosts = data.hosts || [], destinations = data.destinations || [], tlsPill = text => text === "No" || !text ? el("span", "pill warn", "No") : el("span", "pill good", text);
      const hp = !edge ? null : fold("ms-hosts", "Top sending hosts", `the ${plural(hosts.length, "host", "hosts")} that send the most`,
        el("p", "ms-source", "Hosts that send to your servers, with their side: the Internet, or your organization. Source: the SMTP clients of the period, all servers together."),
        table([{ label: "Host" }, { label: "Side" }, { label: "Transactions", num: true }, { label: "Refused", num: true }, { label: "Deferred", num: true }, { label: "TLS" }],
          hosts.map(h => ({ cells: [`${h.host}${h.helo ? ` ${h.helo}` : ""}`, h.side, number(h.transactions), `${number(h.refused)} (${pct(h.transactions ? h.refused / h.transactions : 0)})`, number(h.deferred), tlsPill(h.tls)],
            go: go("smtpclients", `remoteip:${quote("=" + h.host)}${h.helo ? ` helo:${quote("=" + h.helo)}` : ""}`) }))),
        el("p", "ms-note", "The first lines of SMTP clients, most transactions first. A row opens its client."));
      const dp3 = !edge ? null : fold("ms-dests", "Top destinations", `the ${plural(destinations.length, "destination", "destinations")} that receive the most`,
        el("p", "ms-source", "Where your servers send mail, with the side of the destination. Source: the SMTP clients of the period, all servers together."),
        table([{ label: "Destination" }, { label: "Side" }, { label: "Transactions", num: true }, { label: "Deferred", num: true }, { label: "Failed", num: true }, { label: "TLS" }],
          destinations.map(h => ({ cells: [`${h.host}${h.connector ? ` (${h.connector})` : ""}`, h.side, number(h.transactions), number(h.deferred), number(h.failed), tlsPill(h.tls)],
            go: go("smtpdestinations", `remoteip:${quote("=" + h.host)}${h.connector ? ` connector:${quote("=" + h.connector)}` : ""}`) }))),
        el("p", "ms-note", "The first lines of SMTP destinations, most transactions first. A row opens its destination."));
      const relays = data.relays || [];
      const rp = edge ? null : fold("ms-relays", "Top relays", `${plural(relays.length, "machine", "machines")} that send through your servers`,
        el("p", "ms-source", "Machines that send through your servers: internal clients only (private addresses, or your own domains in HELO)."),
        table([{ label: "Client" }, { label: "Connector" }, { label: "Messages", num: true }, { label: "To outside", num: true }, { label: "TLS" }, { label: "Sign-in" }],
          relays.map(r => ({ cells: [`${r.host}${r.helo ? ` ${r.helo}` : ""}`, r.connector, number(r.messages), pct(r.outsideShare), r.tls ? el("span", "pill good", r.tls) : el("span", "pill warn", "No"), r.signedIn ? "Signed in" : "Anonymous"],
            go: go("smtpclients", `remoteip:${quote("=" + r.host)}${r.helo ? ` helo:${quote("=" + r.helo)}` : ""}`) }))),
        el("p", "ms-note", "To outside: the share of their messages sent outside the organization. Click a row to see the client in SMTP clients."));
      const refusals = data.refusals || [];
      // Where a refusal leads: the destinations that did not accept, the queues for back pressure, the clients that were refused or deferred.
      const refusalGo = r => {
        const deferred = r.kind === "deferred";
        if (edge && r.by === "Back pressure") return () => api.nav({ view: "mail", sub: "queues" });
        if (edge && r.direction === "Send") return () => api.nav({ view: "mail", sub: "smtpdestinations", extra: [{ label: deferred ? "Destinations with deferred transactions" : "Destinations with failed transactions", q: deferred ? "deferred>0" : "failed>0" }], sort: [deferred ? "Deferred" : "Failed", -1] });
        return () => api.nav({ view: "mail", sub: "smtpclients", extra: [{ label: deferred ? "Clients with deferred transactions" : "Clients with refused transactions", q: deferred ? "deferred>0" : "rejected>0" }], sort: [deferred ? "Deferred" : "Rejected", -1] });
      };
      const meaningOf = r => (r.meaning ? r.meaning.charAt(0).toUpperCase() + r.meaning.slice(1) : "") + (r.kind === "deferred" ? " (deferred)" : "");
      const fp = fold("ms-refusals", "Why mail was refused or deferred", edge ? `${plural(refusals.length, "SMTP response", "SMTP responses")}, with who refused` : `${plural(refusals.length, "SMTP response", "SMTP responses")}, with their meaning`,
        edge ? el("p", "ms-source", "One line per answer of the SMTP conversation. Refused by names the filter or the connector that gave the answer when the answer says so; several agents use the same code, and an answer that does not say who gave it is not determined.") : null,
        table(edge ? [{ label: "Response" }, { label: "Refused by" }, { label: "Meaning" }, { label: "Count", num: true }] : [{ label: "Response" }, { label: "Meaning" }, { label: "Count", num: true }], refusals.map(r => {
          const response = `${r.code}${r.enhanced ? ` ${r.enhanced}` : ""}`;
          return {
            cells: edge ? [response, r.by ? el("span", `pill${r.kind === "deferred" ? " warn" : ""}`, r.by) : el("span", "muted", "Not determined"), meaningOf(r), number(r.n)] : [response, meaningOf(r), number(r.n)],
            go: refusalGo(r)
          };
        })),
        el("p", "ms-note", edge ? "A refusal opens the SMTP clients that were refused or deferred; back pressure opens the queues; a destination that did not accept opens the SMTP destinations." : "A response opens the SMTP clients that were refused or deferred, the most affected first."));
      targets.refusals = fp;
      const group = text => el("div", "ms-group", text);
      if (edge) holder.append(group("At the perimeter"), fp, tp, hp, dp3, cp, group("The messages"), dp2, dp, sp);
      else holder.append(dp, sp, cp, tp, dp2, rp, fp);

      if (data.addresses) {
        const ap = panel("Top addresses", "Addresses of the senders and recipients with the most messages (Report.MailStatistics.TopAddresses).");
        const two2 = el("div", "ms-two");
        for (const [label, key] of [["Senders", "sender"], ["Recipients", "recipient"]]) {
          const one = el("div"); one.append(el("h3", null, label));
          one.append(table([{ label: "Address" }, { label: "Messages", num: true }], (data.addresses[key] || []).map(a => ({ cells: [a.address, number(a.messages)] })))); two2.append(one);
        }
        ap.append(two2); holder.append(ap);
      }
      for (const note of data.notes || []) holder.append(el("p", "ms-note", note));
    }
    return load();
  }

  api.addTab("mailstats", "Mail statistics", { before: api.meta.edge ? ["messages", "smtpclients"] : "messages", render });
} });
