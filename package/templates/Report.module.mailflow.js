// Page module "mailflow": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the overview of the Mail flow view: five tiles and one line per server; in an Edge Transport report six tiles, one line per server with its
// figures and the messages of each day. A report reads the figures from ext.views.mail; the portal asks
// /api/views/mail for them in two calls (the tiles that come from the hourly tables first, then the ones that read the stored rows of the period).
(__exl.modules = __exl.modules || []).push({ name: "mailflow", init(api) {
  const { make, number } = api, edge = api.meta.edge === true, edgeServers = new Set((api.meta.edgeServers || []).map(x => String(x).toLowerCase()));
  // The side of an SMTP client or destination is read next to the address that says it.
  if (edge) { api.columns("smtpclients", { after: "HELO", names: ["Side"] }); api.columns("smtpdestinations", { after: "Remote host", names: ["Side"] }); }
  api.css(`
.mf-tiles { display:grid; grid-template-columns:repeat(auto-fit,minmax(190px,1fr)); gap:16px; margin:0 0 16px; }
.mf-tiles button.tile { font:inherit; cursor:pointer; }
.mf-tiles .tile strong { font-size:28px; }
.mf-tiles .tile .go { margin-top:10px; color:var(--cp-link); font-size:11px; }
.mf-tiles .tile.mf-warn strong { color:var(--cp-warning); } .mf-tiles .tile.mf-bad strong { color:var(--cp-danger); }
.mf-tiles .tile.mf-wait strong { color:var(--cp-text-muted); }
.mf-panel { background:var(--cp-surface); border:1px solid var(--cp-border); border-radius:14px; padding:16px; margin-bottom:16px; min-width:0; }
.mf-panel h3 { margin:0 0 8px; font-size:15px; }
.mf-scroll { overflow-x:auto; max-width:100%; }
.mf-panel table.mini th { white-space:nowrap; }
.mf-panel button.mf-link { font:inherit; padding:0; border:0; background:none; color:var(--cp-link); cursor:pointer; text-decoration:underline; text-align:left; }
.mf-panel button.mf-link:hover { color:var(--cp-accent); }
.mf-note { color:var(--cp-text-muted); font-size:12.5px; margin:6px 0 0; }
.mf-empty { border:1px dashed var(--cp-border-strong); border-radius:12px; padding:14px 16px; }
.mf-two { display:grid; grid-template-columns:minmax(0,1fr) minmax(0,1fr); gap:16px; } .mf-two > * { min-width:0; } @media (max-width:980px) { .mf-two { grid-template-columns:minmax(0,1fr); } }
.mf-legend { display:flex; gap:8px; align-items:center; font-size:12.5px; color:var(--cp-text-muted); margin:0 0 4px; } .mf-legend i { display:inline-block; width:10px; height:10px; border-radius:2px; }
.mf-chart { width:100%; height:auto; } .mf-chart text { fill:var(--cp-text-muted); font-size:11px; } .mf-chart line { stroke:var(--cp-border); }
.mf-chart rect.mf-a { fill:var(--cp-accent); } .mf-chart rect.mf-b { fill:var(--cp-link); }
`);

  const quote = text => `"${String(text).replace(/"/g, "'")}"`;
  const key = server => String(server).toLowerCase();
  const lists = () => api.served || api.meta.detailed === true;
  const when = seconds => api.stamp(seconds).slice(0, 16);
  // Where the counters of a server measured its back pressure the tile and the line say so; the estimate from the logs is the word when they did not.
  const sourceWord = source => source === "measured" ? "measured" : source === "mixed" ? "measured and estimate" : "estimate";
  // The first of the places that exists opens: a report without lists has no Messages, a report without the mail statistics has no Delivery time.
  const open = (...targets) => () => { for (const t of targets) if (api.nav(t)) return; };
  const reasons = {
    UserFilter: "The mail flow overview is not built for one user. Clear the user to see it.",
    none: "Mail flow: nothing collected for these servers in this period. Either nothing happened, or the logs are off or were not read. Check with -Mode Status.",
    NotUpgraded: "The database has not been upgraded to the current schema.",
    MailStatPending: "The statistics are being counted. Try again in a moment.",
    Failed: "This part of the report could not be built. The rest of the report is complete."
  };

  function render(body) {
    const host = make("div"); body.append(host);
    let turn = 0, answer = { quick: null, pressure: null }, failed = null;

    // The tile builder: a button with a label, a figure, a line and where it leads.
    function tile(label, value, note, go, click, tone) {
      const b = make("button", `tile${tone ? ` mf-${tone}` : ""}`); b.type = "button";
      b.append(make("span", "tile-label", label), make("strong", null, value), make("small", null, note), make("small", "go", go));
      if (click) b.addEventListener("click", click); else b.disabled = true;
      return b;
    }
    const waiting = (label, go) => tile(label, "...", "Counting", go, null, "wait");
    const missing = (label, figure) => tile(label, "-", figure.message || reasons[figure.reason] || "Not available", "", null, "wait");

    function tiles() {
      const quick = answer.quick, pressure = answer.pressure, t = quick ? quick.tiles : null, p = pressure ? pressure.tiles : null, box = make("div", "mf-tiles");
      const limit = quick ? quick.lateMs : 300000, slow = `Slower than ${api.duration(limit)}`, held = lists();

      if (!t) box.append(waiting(slow, "Opens Mail statistics, Delivery time"), waiting("Refused, not delivered or pending", ""));
      else {
        if (t.late.available === false) box.append(missing(slow, t.late));
        else box.append(tile(slow, number(t.late.count), "message(s), from the first to the last log event", "Opens Mail statistics, Delivery time",
          open({ view: "mail", sub: "mailstats", focus: { part: "ms-delivery" } }), t.late.count ? "warn" : ""));
        if (t.unresolved.available === false) box.append(missing("Refused, not delivered or pending", t.unresolved));
        else box.append(tile("Refused, not delivered or pending", number(t.unresolved.count), "message(s) without a good end", held ? "Opens Messages, these results only" : "Opens SMTP clients, most refusals first",
          open({ view: "mail", sub: "messages", filters: { "m.Result": ["Refused (SMTP)", "Not delivered", "Pending"] } }, { view: "mail", sub: "smtpclients", sort: ["Rejected", -1] }), t.unresolved.count ? "bad" : ""));
      }

      if (pressure && pressure.available === false) box.append(missing("Deferred", pressure), missing("Back pressure", pressure));
      else if (!p) box.append(waiting("Deferred", "Opens Queues over time, Pressure indicators"), waiting("Back pressure", "Opens Queues over time"));
      else {
        const d = p.deferred, b = p.backPressure;
        box.append(tile("Deferred", number(d.count), "deferral(s) in the period", held ? "Opens Messages, the most deferred first" : "Opens Queues over time, Pressure indicators",
          open({ view: "mail", sub: "messages", extra: [{ label: "Deferred at least once", q: "deferrals>0" }], sort: ["Deferrals", -1] },
            { view: "mail", sub: "queues", focus: { part: d.server ? `qp-${key(d.server)}` : "", server: d.server } }), d.count ? "warn" : ""));
        if (b.episodes) {
          const same = when(b.from).slice(0, 10) === when(b.to).slice(0, 10), span = `${when(b.from)} to ${same ? when(b.to).slice(11) : when(b.to)}`;
          box.append(tile("Back pressure", api.duration(b.ms), b.servers > 1 ? `${b.servers} servers, ${sourceWord(b.source)}` : `${b.server}, ${span}, ${sourceWord(b.serverSource || b.source)}`, "Opens Queues over time",
            open({ view: "mail", sub: "queues", focus: { part: b.servers > 1 ? "" : `qs-${key(b.server)}`, server: b.servers > 1 ? null : b.server, hour: b.from } }), "warn"));
        } else box.append(tile("Back pressure", "None", b.source === "estimate" ? "No back pressure period" : `No back pressure period, ${sourceWord(b.source)}`, "Opens Queues over time", open({ view: "mail", sub: "queues" })));
      }

      const h = t ? t.highestQueue : undefined;
      if (!t) box.append(waiting("Highest queue", "Opens Queues over time at that hour"));
      else if (!h) box.append(tile("Highest queue", "-", "No queue history in this period", "Opens Queues over time", open({ view: "mail", sub: "queues" })));
      else box.append(tile("Highest queue", number(h.value), `${h.server}, ${when(h.hour)}`, "Opens Queues over time at that hour",
        open({ view: "mail", sub: "queues", focus: { part: `qs-${key(h.server)}`, server: h.server, hour: h.hour } }), h.value > 100 ? "warn" : ""));
      return box;
    }

    // The six tiles of an Edge Transport report: what came in from the Internet, what went out, what the filters and connectors refused, what was deferred,
    // what was slow and the back pressure. Refusing is the job of the filters: its tile has no alarm colour.
    function edgeTiles() {
      const quick = answer.quick, pressure = answer.pressure, t = quick ? quick.tiles : null, p = pressure ? pressure.tiles : null, box = make("div", "mf-tiles");
      const limit = quick ? quick.lateMs : 300000, slow = `Slower than ${api.duration(limit)}`, held = lists();
      const figure = (label, tileAnswer, note, go, click, tone) => {
        if (tileAnswer && tileAnswer.available === false) return missing(label, tileAnswer);
        return tile(label, number(tileAnswer.count), note, go, click, tone);
      };
      // The portal lists the clients and the destinations together, one line each with its direction: the tiles open the lines of a direction.
      const clients = api.served ? open({ view: "mail", sub: "smtpclients", filters: { "m.Direction": ["Receive"] } }) : open({ view: "mail", sub: "smtpclients", filters: { "m.Side": ["Internet"] } }, { view: "mail", sub: "smtpclients" });
      const destinations = api.served ? open({ view: "mail", sub: "smtpclients", filters: { "m.Direction": ["Send"] } }) : open({ view: "mail", sub: "smtpdestinations", filters: { "m.Side": ["Internet"] } }, { view: "mail", sub: "smtpdestinations" });
      const clientsGo = api.served ? "Opens SMTP clients, the mail received" : "Opens SMTP clients, the Internet side", destinationsGo = api.served ? "Opens SMTP clients, the mail sent" : "Opens SMTP destinations, the Internet side";
      if (!t) box.append(waiting("Received from the Internet", clientsGo), waiting("Sent to the Internet", destinationsGo), waiting("Refused during SMTP", "Opens Mail statistics, Why mail was refused or deferred"));
      else box.append(
        figure("Received from the Internet", t.received, "message(s) accepted from outside your organization", clientsGo, clients),
        figure("Sent to the Internet", t.sent, "message(s) handed to the next hop", destinationsGo, destinations),
        figure("Refused during SMTP", t.refused, "SMTP transaction(s) not accepted by your filters and connectors", "Opens Mail statistics, Why mail was refused or deferred",
          open({ view: "mail", sub: "mailstats", focus: { part: "ms-refusals" } })));

      if (pressure && pressure.available === false) box.append(missing("Deferred", pressure));
      else if (!p) box.append(waiting("Deferred", "Opens Messages, Deferrals above 0"));
      else {
        const d = p.deferred;
        box.append(tile("Deferred", number(d.count), "deferral(s) in the period", held ? "Opens Messages, Deferrals above 0" : "Opens SMTP destinations, most deferred first",
          open({ view: "mail", sub: "messages", extra: [{ label: "Deferrals above 0", q: "deferrals>0" }], sort: ["Deferrals", -1] },
            { view: "mail", sub: "smtpdestinations", extra: [{ label: "Destinations with deferred transactions", q: "deferred>0" }], sort: ["Deferred", -1] }), d.count ? "warn" : ""));
      }

      if (!t) box.append(waiting(slow, "Opens Mail statistics, Delivery time"));
      else if (t.late.available === false) box.append(missing(slow, t.late));
      else box.append(tile(slow, number(t.late.count), "message(s), from their arrival on the Edge server to their hand-over", "Opens Mail statistics, Delivery time",
        open({ view: "mail", sub: "mailstats", focus: { part: "ms-delivery" } }), t.late.count ? "warn" : ""));

      if (pressure && pressure.available === false) box.append(missing("Back pressure", pressure));
      else if (!p) box.append(waiting("Back pressure", "Opens Queues over time"));
      else box.append(backPressureTile(p.backPressure));
      return box;
    }

    function backPressureTile(b) {
      if (b.episodes) {
        const same = when(b.from).slice(0, 10) === when(b.to).slice(0, 10), span = `${when(b.from)} to ${same ? when(b.to).slice(11) : when(b.to)}`;
        return tile("Back pressure", api.duration(b.ms), b.servers > 1 ? `${b.servers} servers, ${sourceWord(b.source)}` : `${b.server}, ${span}, ${sourceWord(b.serverSource || b.source)}`, "Opens Queues over time",
          open({ view: "mail", sub: "queues", focus: { part: b.servers > 1 ? "" : `qs-${key(b.server)}`, server: b.servers > 1 ? null : b.server, hour: b.from } }), "warn");
      }
      return tile("Back pressure", "None", b.source === "estimate" ? "No back pressure period" : `No back pressure period, ${sourceWord(b.source)}`, "Opens Queues over time", open({ view: "mail", sub: "queues" }));
    }

    // Messages received and sent on each day, as two charts so that each has its own scale.
    function activity() {
      const panel = make("section", "mf-panel"), quick = answer.quick, days = quick && Array.isArray(quick.days) ? quick.days : [];
      panel.append(make("h3", null, "Activity by day"));
      if (!quick) { panel.append(make("p", "mf-note", "Counting...")); return panel; }
      if (!days.length) { panel.append(make("p", "mf-note", "No message was received or sent in this period.")); return panel; }
      const two = make("div", "mf-two");
      for (const [index, label, cls] of [[1, "Received from the Internet", "mf-a"], [2, "Sent to the Internet", "mf-b"]]) {
        const box = make("div"), legend = make("div", "mf-legend"), swatch = make("i");
        swatch.style.background = cls === "mf-a" ? "var(--cp-accent)" : "var(--cp-link)"; legend.append(swatch, document.createTextNode(label)); box.append(legend);
        const width = 520, height = 150, left = 36, top = 8, base = height - 24, max = Math.max(1, ...days.map(d => d[index])), step = (width - left) / days.length, ns = "http://www.w3.org/2000/svg";
        const svg = document.createElementNS(ns, "svg"); svg.setAttribute("viewBox", `0 0 ${width} ${height}`); svg.setAttribute("class", "mf-chart"); svg.setAttribute("role", "img"); svg.setAttribute("aria-label", `${label}, per day`);
        const add = (tag, attrs, text) => { const e = document.createElementNS(ns, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (text != null) e.textContent = text; svg.append(e); return e; };
        for (const v of [0, Math.round(max / 2), max]) { const y = base - v / max * (base - top); add("line", { x1: left, x2: width, y1: y, y2: y }); add("text", { x: left - 4, y: y + 4, "text-anchor": "end" }, number(v)); }
        days.forEach((d, i) => {
          const h = d[index] / max * (base - top), x = left + i * step, bar = add("rect", { class: cls, x: x + 1, y: base - h, width: Math.max(1, step - 2), height: Math.max(h > 0 ? 1 : 0, h) });
          const hint = document.createElementNS(ns, "title"); hint.textContent = `${api.stamp(d[0]).slice(0, 10)}: ${number(d[index])} message(s)`; bar.append(hint);
          if (days.length <= 16 || i % Math.ceil(days.length / 12) === 0) add("text", { x: x + 1, y: height - 8 }, api.stamp(d[0]).slice(5, 10));
        });
        box.append(svg); two.append(box);
      }
      panel.append(two);
      return panel;
    }

    function servers() {
      const panel = make("section", "mf-panel"), quick = answer.quick, pressure = answer.pressure;
      panel.append(make("h3", null, "By server"));
      if (!quick) { panel.append(make("p", "mf-note", "Counting...")); return panel; }
      // A report holds one set of figures for all its servers: the scope narrows the lines, not the tiles (the scope bar says so).
      const scoped = api.served ? "" : api.scope().server, wanted = scoped ? scoped.toLowerCase() : "";
      const rows = quick.servers.filter(s => !wanted || s.server.toLowerCase() === wanted);
      const byName = new Map(((pressure && pressure.servers) || []).map(s => [s.server.toLowerCase(), s]));
      const wrap = make("div", "mf-scroll"), table = make("table", "mini"), head = make("tr");
      const periodDays = Math.max(1, Math.round((Date.parse(`${String(api.meta.periodEnd).slice(0, 10)}T${String(api.meta.periodEnd).slice(11, 16) || "00:00"}Z`) - Date.parse(`${String(api.meta.periodStart).slice(0, 10)}T${String(api.meta.periodStart).slice(11, 16) || "00:00"}Z`)) / 86400000));
      const labels = edge ? ["Server", "Mail flow", "Received", "Refused", "Sent", "Message failures", "Active days", "Last activity", "Open"] : ["Server", "Mail flow", "Open"];
      for (const label of labels) { const th = make("th", edge && label !== "Server" && label !== "Mail flow" && label !== "Last activity" && label !== "Open" ? "num" : null, label); head.append(th); }
      table.append(head);
      for (const s of rows) {
        const tr = make("tr"), state = make("td"), links = make("td"), more = byName.get(s.server.toLowerCase());
        const name = make("td", null, s.server); name.dataset.server = s.server; tr.append(name);
        const pill = (text, tone) => { state.append(make("span", `pill${tone ? ` ${tone}` : ""}`, text), document.createTextNode(" ")); };
        const figures = () => {
          if (!edge) return [];
          const cell = (v, cls) => make("td", cls || "num", v == null ? "" : number(v));
          return [cell(s.received), cell(s.refused), cell(s.sent), cell(s.failures), make("td", "num", `${number(s.activeDays || 0)} / ${number(periodDays)}`), make("td", null, s.last ? when(s.last) : "")];
        };
        if (s.functions && !/(^|,)Transport(,|$)/.test(s.functions)) {
          state.append(make("span", "muted", api.functions("mailNotCollected", { functions: s.functions }))); tr.append(state, ...figures(), links); table.append(tr); continue;
        }
        if (more && more.backPressure) pill(more.pressureSource ? `Back pressure (${sourceWord(more.pressureSource)})` : "Back pressure", "warn");
        if (more && more.pressureNoValue && more.pressureNoValue.length) state.append(make("span", "muted", `No back pressure measure from ${more.pressureNoValue.join(", ")} in some hours. `));
        if (s.poison) pill("Poison messages", "warn");
        if (!s.messages && !s.smtpClients) pill("No mail");
        else if (!more && !(pressure && pressure.available === false)) state.append(make("span", "muted", "Counting..."));
        else if (more && !more.backPressure && !s.poison) pill("Normal", "good");
        const queues = make("button", "mf-link", "Queues"); queues.type = "button";
        queues.addEventListener("click", open({ view: "mail", sub: "queues", focus: { part: `qs-${key(s.server)}`, server: s.server } }));
        links.append(queues);
        if (more && more.pressureSource) {
          const health = make("button", "mf-link", "Health"); health.type = "button";
          health.addEventListener("click", open({ view: "health", sub: "hours", focus: { server: s.server } }));
          links.append(document.createTextNode(" · "), health);
        }
        if (s.smtpClients) {
          const clients = make("button", "mf-link", "SMTP clients"); clients.type = "button";
          clients.addEventListener("click", open({ view: "mail", sub: "smtpclients", extra: [{ label: `Server ${s.server}`, q: `server:${quote(`=${s.server}`)}` }] }));
          links.append(document.createTextNode(" \u00b7 "), clients);
        }
        if (edge || (edgeServers.has(key(s.server)) && api.meta.datasets && api.meta.datasets.smtpdestinations)) {
          const destinations = make("button", "mf-link", "SMTP destinations"); destinations.type = "button";
          const chip = [{ label: `Server ${s.server}`, q: `server:${quote(`=${s.server}`)}` }];
          destinations.addEventListener("click", open({ view: "mail", sub: "smtpdestinations", extra: chip }, { view: "mail", sub: "smtpclients", extra: chip, filters: { "m.Direction": ["Send"] } }));
          links.append(document.createTextNode(" \u00b7 "), destinations);
        }
        tr.append(state, ...figures(), links); table.append(tr);
      }
      wrap.append(table); panel.append(wrap);
      if (!rows.length) panel.append(make("p", "mf-note", "No server of this report matches the server chosen above."));
      return panel;
    }

    function draw() {
      host.replaceChildren();
      const unusable = failed || (answer.quick && answer.quick.available === false ? answer.quick : null);
      if (unusable) {
        const box = make("div", "mf-empty"); box.append(make("p", null, failed ? `This part of the page is not available: ${failed}. The rest of the page is complete.` : reasons[unusable.reason || "none"] || "The mail flow overview is not available."));
        host.append(box);
      } else if (edge) host.append(edgeTiles(), servers(), activity());
      else host.append(tiles(), servers());
      if (!api.served && api.meta.detailed !== true) host.append(make("p", "notice", edge
        ? "Usage report: figures per server, connector, host and day. The list with one row per message, with its route, is in the Detailed report and in the Portal."
        : "Usage report: figures per server, protocol and day. The lists with one row per client session, request or message are in the Detailed report and in the Portal."));
    }

    async function load() {
      const mine = ++turn; answer = { quick: null, pressure: null }; failed = null; draw();
      try {
        if (!api.served) {
          const views = await api.ext("views"), mail = views && views.mail;
          if (mine !== turn) return;
          answer = { quick: mail || { available: false, reason: "Failed" }, pressure: mail && mail.available !== false ? mail : null };
        } else {
          const quick = await api.get("/api/views/mail", { part: "quick" });
          if (mine !== turn) return;
          answer.quick = quick; draw();
          if (quick && quick.available === false) return;
          // The heavier read starts when the first one is in, so that it never delays the tiles that are cheap.
          // Its failure leaves the first tiles as they are.
          let pressure;
          try { pressure = await api.get("/api/views/mail", { part: "pressure" }); }
          catch (error) { pressure = { available: false, reason: "Failed", message: error && error.message ? error.message : "The call failed" }; }
          if (mine !== turn) return;
          answer.pressure = pressure;
        }
      } catch (error) {
        if (mine !== turn) return;
        failed = error && error.message ? error.message : "the call failed";
      }
      draw();
    }
    if (!api.served) api.onScope(() => { if (answer.quick) draw(); });
    load();
  }

  api.addOverview("mail", render, { caption: edge
    ? "How the mail crossed the perimeter in this period: what came in from the Internet, what went out, what was refused, deferred or slow, and where the servers were under back pressure. A tile opens what is behind it."
    : "How the mail moved in this period: what was late, refused, deferred or held back, and where the queues were longest. A tile opens what is behind it." });
} });
