// Page module "views": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the links from a dialog to the other views: "Around this session", "Around this user", "Around this message", "Around this SMTP client" and, in the
// dialog of a server, one button per view. A button opens a sub-view of the page through api.nav, with the filters it sets shown as chips (never a
// filter that the reader cannot see) and Back to return; the dialog closes when the place opens. A link to Health is drawn only for a server whose
// performance counters are collected (ext.views.health of a report, GET /api/views/health of the portal). Every value drawn is set with textContent.
(__exl.modules = __exl.modules || []).push({ name: "views", init(api) {
  const { make } = api;
  const datasets = api.meta.datasets || {};
  const has = name => !!datasets[name];
  const lower = s => String(s == null ? "" : s).toLowerCase();
  const asArray = v => Array.isArray(v) ? v : [];
  const MAX_EXPRESSION = 100, MAX_SERVERS = 3, HOUR = 3600;

  api.css(`
.exl-around { margin: 18px 0 8px; }
.exl-around .sub-head { margin: 0; }
.exl-around-buttons { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin: 8px 0 4px; }
.exl-around-buttons button { font-size: 12px; padding: 6px 12px; }
`);

  // ---- The row of a dialog -----------------------------------------------------------------------------------------------------------------
  const index = (set, name) => asArray(datasets[set] && datasets[set].columns).findIndex(c => c.name === name);
  const cell = (set, row, name) => { const k = index(set, name); return k >= 0 && Array.isArray(row) ? row[k] : undefined; };
  const textOf = (set, row, name) => { const v = cell(set, row, name); return v == null ? "" : String(v).trim(); };
  const listOf = (set, row, name) => {
    const v = cell(set, row, name);
    const parts = Array.isArray(v) ? v : String(v == null ? "" : v).split(/\s*(?:,|>)\s*/);
    return [...new Set(parts.map(p => String(p).trim()).filter(Boolean))];
  };
  const hourOf = t => Math.floor(t / HOUR) * HOUR;
  const clock = t => api.stamp(t).slice(11, 16);
  const minute = t => api.stamp(t).slice(0, 16);

  // ---- The filters that a link sets --------------------------------------------------------------------------------------------------------
  // field:"=value" is the exact value (one of the values of a column that joins several). A chip holds one expression of at most MAX_EXPRESSION characters; when one is
  // longer the expressions go to the search box of the table, which shows them as well.
  const quoted = value => String(value).replace(/"/g, "'").trim();
  const exact = (field, value) => `${field}:"=${quoted(value)}"`;
  const chip = (label, q) => ({ label, q });
  const place = (view, sub, chips, more = {}) => {
    const list = asArray(chips);
    if (!list.length) return { view, sub, ...more };
    return list.every(c => c.q.length <= MAX_EXPRESSION) ? { view, sub, extra: list, ...more } : { view, sub, filters: { q: list.map(c => c.q).join(" ") }, ...more };
  };
  const hourChips = (field, hour) => [chip(`Hour ${minute(hour)}`, `${field}>="${minute(hour)}" ${field}<"${minute(hour + HOUR)}"`)];

  // ---- Health: only for a server whose counters are collected ---------------------------------------------------------------------------
  let counters = null, blocks = 0;
  const healthAnswer = () => counters ||= Promise.resolve(api.served ? api.get("/api/views/health") : api.ext("views").then(v => v && v.health ? v.health : { available: false }))
    .catch(() => ({ available: false }));
  // The one place that reads the shape of the answer about the counters: { available, collected, servers: [{ server, collected, worst: { hour } | null }] }; a server is collected
  // when the answer lists it as such for the period.
  const healthEntry = (answer, server) => asArray(answer && answer.servers).find(s => s && lower(s.server) === lower(server));
  const collectedOn = (answer, server) => !!answer && answer.available !== false && answer.collected === true && !!healthEntry(answer, server) && healthEntry(answer, server).collected === true;

  // ---- A block of buttons ----------------------------------------------------------------------------------------------------------------------
  function go(target) {
    return event => {
      if (!api.nav(target)) return;
      const dialog = event.currentTarget.closest("dialog");
      if (dialog && dialog.open) dialog.close();
      // The row that opened the dialog may be gone: the keyboard goes on from the sub-view that opened.
      requestAnimationFrame(() => {
        if (document.activeElement && document.activeElement !== document.body) return;
        const tab = api.el("tabs").querySelector("button.active:not([hidden])");
        if (tab) tab.focus({ preventScroll: true });
      });
    };
  }
  function button(label, target, primary) {
    const b = make("button", primary ? "primary-button" : null, label); b.type = "button";
    b.addEventListener("click", go(target));
    return b;
  }
  // items: { label, target, primary } for the buttons that are always there; health: { server, label, target, primary, last } for the buttons that wait for the
  // answer about the counters. The block is drawn at once; a Health button joins it when the answer says that the server has counters.
  function block(title, items, health = []) {
    const section = make("section", "exl-around"), buttons = make("div", "exl-around-buttons"), heading = make("h3", "sub-head", title);
    heading.id = `exl-around-${++blocks}`;
    buttons.setAttribute("role", "group"); buttons.setAttribute("aria-labelledby", heading.id);
    for (const i of items) buttons.append(button(i.label, i.target, i.primary));
    section.append(heading, buttons);
    if (health.length) healthAnswer().then(answer => {
      if (!section.isConnected) return;
      const drawn = health.filter(h => collectedOn(answer, h.server) && (!h.only || h.only(healthEntry(answer, h.server))))
        .map(h => ({ last: h.last, node: button(h.label, typeof h.target === "function" ? h.target(healthEntry(answer, h.server)) : h.target, h.primary) }));
      buttons.prepend(...drawn.filter(d => !d.last).map(d => d.node));
      buttons.append(...drawn.filter(d => d.last).map(d => d.node));
      section.hidden = !buttons.childNodes.length;
    });
    section.hidden = !items.length && !health.length;
    return section;
  }
  // The block goes to the place a module reserved in the dialog (data-around), else under the first list of fields.
  function put(host, kind, section) {
    const slot = host.querySelector(`[data-around="${kind}"]`);
    if (slot) { slot.replaceWith(section); return; }
    const fields = Array.from(host.children).find(n => n.tagName === "DL" && !n.classList.contains("msg-kv"));
    if (fields) fields.after(section); else host.append(section);
  }

  // ---- Around a client session -----------------------------------------------------------------------------------------------------------------
  api.onDetail("sessions", (row, body, context) => {
    context.after((r, host) => {
      const set = "sessions", user = textOf(set, r, "User"), start = cell(set, r, "Start"), end = cell(set, r, "End");
      const servers = listOf(set, r, "Back ends"), server = servers[0] || listOf(set, r, "Front ends")[0] || "";
      const failed = Number(cell(set, r, "Failures")) > 0 || Number(cell(set, r, "Slow")) > 0;
      const items = [], health = [];
      if (server && typeof start === "number") health.push({ server, label: `Health of ${server} at ${clock(start)}`, target: { view: "health", sub: "hours", focus: { server, hour: hourOf(start), minute: Math.floor((start - hourOf(start)) / 60) } }, primary: failed });
      if (user) items.push({ label: "Sessions of this user", target: place("client", "sessions", [chip(`User ${user}`, exact("user", user))]) });
      if (user && failed && has("issues") && typeof start === "number") {
        const chips = [chip(`User ${user}`, exact("user", user))];
        if (typeof end === "number") chips.push(chip(`From ${minute(start)} to ${minute(end)}`, `time:"${minute(start)}..${minute(end)}"`));
        items.push({ label: "Its failed and slow requests", target: place("client", "issues", chips) });
      }
      if (server && typeof start === "number") items.push({ label: `Other sessions on ${server} that hour`, target: place("client", "sessions", [chip(`Server ${server}`, exact("server", server)), ...hourChips("start", hourOf(start))]) });
      put(host, "session", block("Around this session", items, health));
    });
    return false;
  });

  // ---- Around a user ---------------------------------------------------------------------------------------------------------------------------
  api.onDetail("users", (row, body, context) => {
    context.after((r, host) => {
      const set = "users", user = textOf(set, r, "User"), mailbox = textOf(set, r, "Mailbox");
      const items = [];
      if (user && has("sessions")) items.push({ label: "Client sessions", target: place("client", "sessions", [chip(`User ${user}`, exact("user", user))]), primary: true });
      if (mailbox.includes("@") && has("messages")) items.push({ label: "Messages sent", target: place("mail", "messages", [chip(`Sender ${mailbox}`, exact("sender", mailbox))]) });
      if (!api.meta.edge) items.push({ label: "Modern against legacy authentication", target: { view: "usage", sub: "adoption" } });
      put(host, "user", block("Around this user", items));
    });
    return false;
  });

  // ---- Around a message ----------------------------------------------------------------------------------------------------------------------
  api.onDetail("messages", (row, body, context) => {
    context.after((r, host) => {
      const set = "messages", first = cell(set, r, "First event"), sender = textOf(set, r, "Sender");
      const servers = listOf(set, r, "Servers").slice(0, MAX_SERVERS), items = [], health = [];
      if (typeof first === "number") {
        const hour = hourOf(first);
        for (const server of servers) {
          items.push({ label: `Queues of ${server} at ${clock(hour)}`, target: { view: "mail", sub: "queues", focus: { server, hour } } });
          health.push({ server, label: `Health of ${server} at ${clock(first)}`, target: { view: "health", sub: "hours", focus: { server, hour, minute: Math.floor((first - hour) / 60) } } });
        }
        const chips = hourChips("firstevent", hour);
        if (servers.length === 1) chips.push(chip(`Server ${servers[0]}`, exact("servers", servers[0])));
        items.push({ label: servers.length === 1 ? `Other messages on ${servers[0]} that hour` : "Other messages that hour", target: place("mail", "messages", chips) });
      }
      if (sender) items.push({ label: "Messages of this sender", target: place("mail", "messages", [chip(`Sender ${sender}`, exact("sender", sender))]) });
      put(host, "message", block("Around this message", items, health));
    });
    return false;
  });

  // ---- Around an SMTP client or an SMTP destination -------------------------------------------------------------------------------------
  const decommissioned = new Set(asArray(api.meta.ext && api.meta.ext.decommission && api.meta.ext.decommission.servers).map(s => lower(typeof s === "string" ? s : s && s.server)));
  const decommissionItem = (server, label) => decommissioned.has(lower(server)) ? { label, target: { view: "decommission", focus: { server } } } : null;
  for (const [set, title] of [["smtpclients", "Around this SMTP client"], ["smtpdestinations", "Around this SMTP destination"]]) {
    api.onDetail(set, (row, body, context) => {
      context.after((r, host) => {
        const items = [];
        for (const server of listOf(set, r, "Servers").slice(0, MAX_SERVERS)) {
          if (has("messages")) items.push({ label: `Messages through ${server}`, target: place("mail", "messages", [chip(`Server ${server}`, exact("servers", server))]) });
          items.push({ label: `Queues of ${server}`, target: { view: "mail", sub: "queues", focus: { server } } });
          const decom = decommissionItem(server, `Who and what still uses ${server}`);
          if (decom) items.push(decom);
        }
        put(host, "smtp", block(title, items));
      });
      return false;
    });
  }

  // ---- A server: one button per view -----------------------------------------------------------------------------------------------------
  api.onDetail("servers", (row, body, context) => {
    context.after((r, host) => {
      const set = "servers", server = textOf(set, r, "Server");
      if (!server) return;
      const items = [{ label: "Mail flow: its queues", target: { view: "mail", sub: "queues", focus: { server } } }];
      if (has("smtpclients")) items.push({ label: "Mail flow: its SMTP clients", target: place("mail", "smtpclients", [chip(`Server ${server}`, exact("server", server))]) });
      if (has("users")) items.push({ label: "Client access: its users", target: place("client", "users", [chip(`Server ${server}`, exact("server", server))]) });
      const decom = decommissionItem(server, "Usage: who and what still uses it");
      if (decom) items.push(decom);
      put(host, "server", block("This server in each view", items, [
        { server, label: "Health: its worst hour", target: entry => ({ view: "health", sub: "hours", focus: { server, hour: hourOf(entry.worst.hour) } }), only: entry => !!(entry && entry.worst && typeof entry.worst.hour === "number"), last: true },
        { server, label: "Health: its counters", target: { view: "health", sub: "counters", focus: { server } }, last: true }]));
    });
    return false;
  });
} });
