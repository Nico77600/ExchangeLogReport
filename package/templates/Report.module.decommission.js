// Page module "decommission": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the Servers to decommission view: for each server of Report.DecommissionServers, whether client access and SMTP are still used, the logs that cover
// the period, and who and what still uses it. The report carries the answer (ext.decommission); the portal reads it from /api/decommission when the page starts,
// in the background, so that the header door says how many servers are ready. With no server in the list the report holds no ext.decommission and the module
// registers nothing: no door, no button, no sub-view.
(__exl.modules = __exl.modules || []).push({ name: "decommission", init(api) {
  const listed = api.meta.ext && api.meta.ext.decommission;
  if (!listed) return;

  const TEXT = {
    intro: "The servers listed in Report.DecommissionServers of the configuration file. For each, two questions: is client access no longer used, and is SMTP no longer used.",
    introEdge: "The servers listed in Report.DecommissionServers of the configuration file. For each Edge Transport server, two questions: is mail from the Internet no longer received, and is mail from your organization no longer handed over.",
    introMixed: "The servers listed in Report.DecommissionServers of the configuration file. For each server, two questions: for a Mailbox server, is client access and is SMTP no longer used; for an Edge Transport server, is mail from the Internet and is mail from your organization no longer received.",
    internet: "Mail from the Internet", organization: "Mail from your organization", sides: { internet: "mail from the Internet", organization: "mail from your organization" },
    edgeKinds: { smtpReceive: "SMTP receive", smtpSend: "SMTP send", tracking: "message tracking" },
    coverEdgeLogs: "SMTP receive, SMTP send and message tracking logs cover the period",
    scope: "Figures are those of the period of the report; client access is read as whole days. The user chosen in the scope bar does not apply to this view.",
    loading: "Reading the servers...",
    unavailable: reason => `This part of the report is not available: ${reason}. The rest of the report is complete.`,
    noMatch: "No listed server matches the server chosen in the scope bar.",
    pill: "to decommission", pillTitle: "Listed in Report.DecommissionServers",
    ready: "Ready", notReady: "Not ready", notProven: "Not proven",
    readyWhy: "both are clear and the logs cover the period. Evidence, not an authorisation.",
    notProvenWhy: "both are clear, but the evidence does not cover the period",
    used: "Still used", clear: "No longer used",
    question: "Question", state: "State", period: "In the period", open: "Open",
    clientAccess: "Client access", smtp: "SMTP", logs: "Logs",
    who: "Who and what still uses it", kind: "Kind", whoName: "Who or what", withWhat: "With what", signIn: "Sign-in or TLS", last: "Last seen",
    kinds: { clientAccess: "client access", smtpReceive: "SMTP receive", smtpSend: "SMTP send", tracking: "message tracking" },
    notCollected: "No log of this server is stored: it is not one of the servers the database holds logs of.",
    coverLogs: "client access, SMTP and message tracking logs cover the period",
    ofUsers: user => `of ${user}`
  };
  const num = n => api.number(n);
  const atLeast = (capped, n) => `${capped ? "at least " : ""}${num(n)}`;
  const day = s => (s == null ? "" : api.stamp(s).slice(0, 10));
  const minute = s => (s == null ? "" : api.stamp(s).slice(0, 16));
  const plural = (n, one, many) => `${num(n)} ${n === 1 ? one : many}`;
  const TABLES = { users: "client", sessions: "client", smtpclients: "mail", messages: "mail" };
  const has = name => !!(api.meta.datasets && api.meta.datasets[name]);
  const quoted = s => /[\s"]/.test(s) ? `"${String(s).replace(/"/g, "")}"` : String(s);

  api.css(`
.dc-stack { display:grid; gap:16px; }
.dc-server { border:1px solid var(--cp-border); border-radius:14px; background:var(--cp-surface); padding:14px 16px; }
.dc-head { display:flex; gap:10px; align-items:center; flex-wrap:wrap; margin-bottom:10px; }
.dc-head strong { font-size:16px; }
.dc-why { font-size:12.5px; color:var(--cp-text-muted); }
.dc-link { background:none; border:0; padding:0; font:inherit; color:var(--cp-link); text-decoration:underline; cursor:pointer; }
.dc-open { white-space:nowrap; }
.dc-open .dc-link + .dc-link { margin-left:14px; }
.dc-server .pill { white-space:nowrap; }
.dc-server td:nth-child(-n+2) { white-space:nowrap; }
.dc-who { margin-top:10px; }
.dc-who > summary { cursor:pointer; font-weight:600; }
.dc-who .scroll { margin-top:8px; }
.dc-who tr.dc-row { cursor:pointer; }
.dc-who tr.dc-row:hover { background:var(--cp-surface-soft); }
.dc-note { margin:8px 0 0; font-size:12px; color:var(--cp-text-muted); }
.pill.decom { background:none; border:1px solid var(--cp-border-strong); color:var(--cp-text-muted); font-size:11px; line-height:17px; padding:0 7px; font-weight:400; margin-left:6px; }
`);

  // A link that opens a table of the page with one filter set by the link (a chip that the reader removes).
  function link(text, view, sub, query, label) {
    if (!has(sub)) return null;
    const b = api.make("button", "dc-link", text); b.type = "button";
    b.addEventListener("click", () => api.nav({ view, sub, extra: [{ label, q: query }] }));
    return b;
  }
  // A sub-view of another view, offered only when this page has it (its button is in the tab row, which holds the buttons of every view).
  const tabButton = label => [...document.querySelectorAll("#tabs button")].find(b => b.firstChild && b.firstChild.textContent === label);
  function sub(text, label) {
    if (!tabButton(label)) return null;
    const b = api.make("button", "dc-link", text); b.type = "button";
    b.addEventListener("click", () => { const target = tabButton(label); if (target) target.click(); });
    return b;
  }
  const pillOf = state => state === "ready" ? ["good", TEXT.ready] : state === "notReady" ? ["bad", TEXT.notReady] : ["warn", TEXT.notProven];

  function stateCell(used, last) {
    const cell = api.make("td");
    cell.append(api.make("span", `pill ${used ? "bad" : "good"}`, used ? TEXT.used : `${TEXT.clear}${last ? ` since ${day(last)}` : ""}`));
    return cell;
  }
  function row(...cells) {
    const tr = api.make("tr");
    for (const c of cells) { if (c instanceof Node) tr.append(c); else tr.append(api.make("td", null, c)); }
    return tr;
  }
  function openCell(...buttons) {
    const td = api.make("td", "dc-open");
    for (const b of buttons) if (b) td.append(b);
    return td;
  }

  function clientText(s) {
    const c = s.clientAccess;
    if (!c.used) return "No user, no device, no client request of a real user";
    const parts = [`${atLeast(c.namesCapped, c.users)} ${c.users === 1 && !c.namesCapped ? "user" : "users"}`, `${atLeast(c.namesCapped, c.devices)} ${c.devices === 1 && !c.namesCapped ? "device" : "devices"}`];
    if ((c.protocols || []).length) parts.push(c.protocols.join(", "));
    const where = [];
    if (c.front.used) where.push(`${plural(c.front.requests, "request", "requests")} on the front end`);
    if (c.back.used) where.push(`${plural(c.back.sessions, "session", "sessions")} on the back end`);
    return `${parts.join(", ")}. ${where.join("; ")}.${c.last ? ` Last client request ${minute(c.last)}` : ""}`;
  }
  function smtpText(s) {
    const m = s.smtp, relayed = m.relayed > 0 ? `${plural(m.relayed, "transaction", "transactions")} relayed between the collected servers (not counted)` : "";
    if (!m.used) return `No SMTP client, no message received, sent, delivered or submitted${relayed ? `. ${relayed}` : ""}`;
    const parts = [`${atLeast(m.namesCapped, m.clients)} SMTP ${m.clients === 1 && !m.namesCapped ? "client" : "clients"}`, `${num(m.received)} received, ${num(m.sent)} sent`];
    if (m.delivered > 0) parts.push(`${num(m.delivered)} delivered to mailboxes`);
    if (m.submitted > 0) parts.push(`${num(m.submitted)} submitted`);
    if (m.trackedReceived > 0 && m.received === 0) parts.push(`${num(m.trackedReceived)} received (tracking)`);
    if (relayed) parts.push(relayed);
    if ((m.connectors || []).length) parts.push(plural(m.connectors.length, "connector", "connectors"));
    return `${parts.join("; ")}.${m.last ? ` Last message ${minute(m.last)}` : ""}`;
  }
  function sideText(side, what) {
    if (!side.used) return `No SMTP client of this side, no message ${what}`;
    const parts = [`${atLeast(side.namesCapped, side.clients)} SMTP ${side.clients === 1 && !side.namesCapped ? "client" : "clients"}`, `${num(side.transactions)} ${side.transactions === 1 ? "transaction" : "transactions"}`, `${num(side.messages)} ${side.messages === 1 ? "message" : "messages"}`];
    return `${parts.join("; ")}.${side.last ? ` Last message ${minute(side.last)}` : ""}`;
  }
  function logsText(s) {
    const lg = s.logs, out = [];
    if (lg.state === "none") out.push(TEXT.notCollected);
    else if (lg.state === "cover") out.push(s.edge ? TEXT.coverEdgeLogs : TEXT.coverLogs);
    else for (const l of lg.lines) {
      if (!l.missingCount) continue;
      const first = l.missing[0], last = l.missing[Math.min(l.missing.length, l.missingCount) - 1];
      out.push(`${TEXT.kinds[l.kind] || TEXT.edgeKinds[l.kind] || l.kind}: ${plural(l.missingCount, "day", "days")} without a log${l.missingCount === 1 ? ` (${first})` : ` (${first} to ${last}${l.missing.length < l.missingCount ? ", and others" : ""})`}`);
    }
    const back = s.edge ? { covers: true } : s.clientAccess.back;
    if (!back.covers) out.push(back.since ? `client access on the back end is stored since ${day(back.since)}: before it only the front end is read` : "client access on the back end is not stored");
    if (!s.smtp.complete) out.push("the hourly mail figures are not complete in this database");
    return out.join(". ");
  }

  function whoTable(s) {
    const rows = [...(s.clientAccess.who || []).map(x => ({ kind: x.kind, name: x.name, detail: x.kind === "Device" ? TEXT.ofUsers(x.user) : x.detail, sign: x.signIn, last: x.last, open: x.kind === "Device" ? { sub: "users", view: "client", q: `user:=${quoted(x.user)}`, label: `User ${x.user}` } : { sub: "users", view: "client", q: `user:=${quoted(x.name)}`, label: `User ${x.name}` } })),
      ...(s.smtp.who || []).map(x => ({ kind: x.kind, name: x.helo ? `${x.helo} (${x.address})` : x.address, detail: `${num(x.transactions)} transactions, ${x.connector || ""}`, sign: x.account || "", last: x.last, open: { sub: "smtpclients", view: "mail", q: quoted(x.helo || x.address), label: `${x.kind} ${x.helo || x.address}` } }))];
    if (!rows.length) return null;
    const table = api.make("table", "mini"), head = api.make("tr");
    for (const h of [TEXT.kind, TEXT.whoName, TEXT.withWhat, TEXT.signIn, TEXT.last]) head.append(api.make("th", null, h));
    table.append(head);
    for (const r of rows) {
      const tr = api.make("tr", has(r.open.sub) ? "dc-row" : null);
      tr.append(api.make("td", null, r.kind), api.make("td", null, r.name), api.make("td", null, r.detail), api.make("td", null, r.sign), api.make("td", "nowrap", minute(r.last)));
      if (has(r.open.sub)) {
        tr.tabIndex = 0;
        const go = () => api.nav({ view: r.open.view, sub: r.open.sub, extra: [{ label: r.open.label, q: r.open.q }] });
        tr.addEventListener("click", go);
        tr.addEventListener("keydown", e => { if (e.key === "Enter") go(); });
      }
      table.append(tr);
    }
    const box = api.make("div", "scroll"); box.append(table);
    const details = api.make("details", "dc-who"), summary = api.make("summary", null, TEXT.who);
    const users = s.clientAccess.who.filter(x => x.kind === "User").length, devices = s.clientAccess.who.filter(x => x.kind === "Device").length;
    summary.append(api.make("span", "dc-why", ` ${plural(users, "user", "users")}, ${plural(devices, "device", "devices")}, ${plural(s.smtp.who.length, "SMTP client", "SMTP clients")}`));
    details.append(summary, box);
    return details;
  }

  // The clients of both sides of an Edge Transport server, folded.
  function whoEdge(s) {
    const rows = [...(s.internet.who || []).map(x => ({ ...x, side: "Internet" })), ...(s.organization.who || []).map(x => ({ ...x, side: "Your organization" }))];
    if (!rows.length) return null;
    const table = api.make("table", "mini"), head = api.make("tr");
    for (const h of [TEXT.kind, TEXT.whoName, "Side", TEXT.withWhat, TEXT.signIn, TEXT.last]) head.append(api.make("th", null, h));
    table.append(head);
    for (const r of rows) {
      const tr = api.make("tr", has("smtpclients") ? "dc-row" : null);
      tr.append(api.make("td", null, r.kind), api.make("td", null, r.helo ? `${r.helo} (${r.address})` : r.address), api.make("td", null, r.side), api.make("td", null, `${num(r.transactions)} transactions, ${r.connector || ""}`), api.make("td", null, r.account || ""), api.make("td", "nowrap", minute(r.last)));
      if (has("smtpclients")) {
        tr.tabIndex = 0;
        const go = () => api.nav({ view: "mail", sub: "smtpclients", extra: [{ label: `SMTP client ${r.helo || r.address}`, q: quoted(r.helo || r.address) }] });
        tr.addEventListener("click", go);
        tr.addEventListener("keydown", e => { if (e.key === "Enter") go(); });
      }
      table.append(tr);
    }
    const box = api.make("div", "scroll"); box.append(table);
    const details = api.make("details", "dc-who"), summary = api.make("summary", null, TEXT.who);
    summary.append(api.make("span", "dc-why", ` ${plural(s.internet.who.length, "SMTP client", "SMTP clients")} from the Internet, ${plural(s.organization.who.length, "SMTP client", "SMTP clients")} from your organization`));
    details.append(summary, box);
    return details;
  }
  // The block of an Edge Transport server: no client access, the mail that comes from each side, the logs.
  function edgeBlock(s) {
    const block = api.make("section", "dc-server"); block.dataset.decommission = s.server;
    const [tone, label] = pillOf(s.state), head = api.make("div", "dc-head");
    const why = s.state === "ready" ? TEXT.readyWhy : s.state === "notProven" ? TEXT.notProvenWhy : `${s.used.map(u => TEXT.sides[u]).join(" and ")} still used`;
    head.append(api.make("strong", null, s.server), api.make("span", `pill ${tone}`, label), api.make("span", "dc-why", why));
    const table = api.make("table", "mini"), top = api.make("tr");
    for (const h of [TEXT.question, TEXT.state, TEXT.period, TEXT.open]) top.append(api.make("th", null, h));
    table.append(top);
    const name = s.server, query = `server:=${quoted(name)}`;
    const open = (text, side, used) => {
      if (!used || !has("smtpclients")) return null;
      const b = api.make("button", "dc-link", text); b.type = "button";
      b.addEventListener("click", () => api.nav({ view: "mail", sub: "smtpclients", extra: [{ label: `Server ${name}`, q: query }], filters: { "m.Side": [side] } }));
      return b;
    };
    table.append(
      row(api.make("td", null, TEXT.internet), stateCell(s.internet.used, s.internet.last), sideText(s.internet, "accepted from the Internet"), openCell(open("SMTP clients", "Internet", s.internet.used), s.internet.used ? link("Messages", "mail", "messages", query, `Server ${name}`) : null)),
      row(api.make("td", null, TEXT.organization), stateCell(s.organization.used, s.organization.last), sideText(s.organization, "handed over by your organization"), openCell(open("SMTP clients", "Your organization", s.organization.used))));
    const lg = s.logs, logTone = lg.state === "cover" && s.smtp.complete ? "good" : "warn";
    const logLabel = lg.state === "cover" ? (logTone === "good" ? "Cover the period" : "Partly stored") : lg.state === "none" ? "No log" : lg.lines.filter(l => l.missingCount).length === 1 ? "One gap" : "Gaps";
    const stateTd = api.make("td"); stateTd.append(api.make("span", `pill ${logTone}`, logLabel));
    table.append(row(api.make("td", null, TEXT.logs), stateTd, logsText(s), openCell(sub("What the data covers", "What the data covers"))));
    const scroll = api.make("div", "scroll"); scroll.append(table);
    block.append(head, scroll);
    const who = whoEdge(s);
    if (who) block.append(who);
    return block;
  }

  function serverBlock(s) {
    if (s.edge) return edgeBlock(s);
    const block = api.make("section", "dc-server"); block.dataset.decommission = s.server;
    const [tone, label] = pillOf(s.state), head = api.make("div", "dc-head");
    const why = s.state === "ready" ? TEXT.readyWhy
      : s.state === "notProven" ? TEXT.notProvenWhy
      : `${s.used.map(u => u === "clientAccess" ? "client access" : "SMTP").join(" and ")} still used`;
    head.append(api.make("strong", null, s.server), api.make("span", `pill ${tone}`, label), api.make("span", "dc-why", why));
    const table = api.make("table", "mini"), top = api.make("tr");
    for (const h of [TEXT.question, TEXT.state, TEXT.period, TEXT.open]) top.append(api.make("th", null, h));
    table.append(top);
    const name = s.server, query = `server:=${quoted(name)}`;
    table.append(
      row(api.make("td", null, TEXT.clientAccess), stateCell(s.clientAccess.used, s.clientAccess.last), clientText(s),
        openCell(s.clientAccess.used ? link("Users and devices", "client", "users", query, `Server ${name}`) : null, s.clientAccess.used ? link("Client sessions", "client", "sessions", query, `Server ${name}`) : null)),
      row(api.make("td", null, TEXT.smtp), stateCell(s.smtp.used, s.smtp.last), smtpText(s),
        openCell(s.smtp.used ? link("SMTP clients", "mail", "smtpclients", query, `Server ${name}`) : null, s.smtp.used ? link("Messages", "mail", "messages", query, `Server ${name}`) : null)));
    const lg = s.logs, logTone = lg.state === "cover" && s.clientAccess.back.covers && s.smtp.complete ? "good" : "warn";
    const logLabel = lg.state === "cover" ? (logTone === "good" ? "Cover the period" : "Partly stored") : lg.state === "none" ? "No log" : lg.lines.filter(l => l.missingCount).length === 1 ? "One gap" : "Gaps";
    const stateTd = api.make("td"); stateTd.append(api.make("span", `pill ${logTone}`, logLabel));
    table.append(row(api.make("td", null, TEXT.logs), stateTd, logsText(s), openCell(sub("What the data covers", "What the data covers"), sub("Trends", "Trends"))));
    const scroll = api.make("div", "scroll"); scroll.append(table);
    block.append(head, scroll);
    const who = whoTable(s);
    if (who) block.append(who);
    return block;
  }

  let answer = null, pending = null;
  function ready(data) {
    const servers = data && data.available !== false ? data.servers || [] : [];
    return servers.filter(s => s.state === "ready").length;
  }
  function draw(body) {
    body.replaceChildren();
    const edges = answer && answer.available !== false ? (answer.servers || []).filter(s => s.edge).length : 0, all = answer && answer.available !== false ? (answer.servers || []).length : 0;
    body.append(api.make("p", "caption", edges && edges === all ? TEXT.introEdge : edges ? TEXT.introMixed : TEXT.intro));
    if (!answer) { body.append(api.make("p", "muted", TEXT.loading)); return; }
    if (answer.available === false) { body.append(api.make("div", "notice", TEXT.unavailable(answer.reason || "no data"))); return; }
    const scoped = api.scope().server.toLowerCase();
    const servers = (answer.servers || []).filter(s => !scoped || (api.served || s.server.toLowerCase() === scoped));
    if (!servers.length) { body.append(api.make("div", "notice", TEXT.noMatch)); return; }
    body.append(api.make("p", "dc-note", TEXT.scope));
    const stack = api.make("div", "dc-stack");
    for (const s of servers) stack.append(serverBlock(s));
    body.append(stack);
    decorate();
  }

  let panel = null;
  function load() {
    if (pending) return pending;
    const source = api.served ? api.get("/api/decommission") : api.ext("decommission");
    pending = source.then(data => { answer = data; return data; }, error => { answer = { available: false, reason: error && error.message ? error.message : "the data could not be read" }; return answer; })
      .then(data => {
        api.setDoor("decommission", { value: data && data.available !== false ? `${ready(data)} / ${api.served ? listed.listed : (data.servers || []).length}` : "-", note: "ready to remove" });
        if (panel) draw(panel);
        return data;
      });
    return pending;
  }

  // The pill "to decommission" beside the name of a listed server wherever the page names it: an element with data-server (the server cards, and the
  // elements of the other views that name a server) gets it after its first strong, else at its end.
  const names = new Set((listed.servers || []).map(n => String(typeof n === "string" ? n : n && n.server).toLowerCase()));
  function decorate() {
    for (const node of document.querySelectorAll("[data-server]")) {
      if (!names.has(String(node.dataset.server).toLowerCase()) || node.querySelector(".pill.decom")) continue;
      const pill = api.make("span", "pill decom", TEXT.pill); pill.title = TEXT.pillTitle;
      const strong = node.querySelector("strong");
      if (strong) strong.after(pill); else node.append(pill);
    }
  }
  let scheduled = false;
  const schedule = () => { if (scheduled) return; scheduled = true; requestAnimationFrame(() => { scheduled = false; decorate(); }); };

  if (!api.served) answer = listed;
  api.addOverview("decommission", body => { panel = body; draw(body); load(); }, { caption: "" });
  api.setDoor("decommission", { value: api.served ? `- / ${listed.listed}` : listed.available === false ? "-" : `${ready(listed)} / ${(listed.servers || []).length}`, note: "ready to remove" });
  api.onScope(() => { if (panel) draw(panel); });
  api.onRoute(schedule);
  new MutationObserver(schedule).observe(api.el("tab-panels"), { childList: true, subtree: true });
  decorate();
  // The portal reads the answer in the background: it is the figure of the door.
  if (api.served) setTimeout(() => { load(); }, 0);
} });
