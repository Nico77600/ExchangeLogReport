// Page module "devices": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws, in the detail of an account, one card per device, a timeline with one line per device and the session list with a device chip and
// a device filter; and it shows the device as a chip in the Device column of the client sessions.
(__exl.modules = __exl.modules || []).push({ name: "devices", init(api) {
  const { make, number } = api;
  const SVG = "http://www.w3.org/2000/svg";
  const DAY = 86400, HOUR = 3600;
  const IDENTIFIED_HELP = {
    ActiveSync: "This phone or tablet gave its own identifier. It stays one device when its address changes.",
    Outlook: "The same address and the same Outlook version are counted as one computer. A computer that changes address appears as two devices; several computers behind one address appear as one.",
    Browser: "The same address and the same browser are counted as one device.",
    Application: "The same address and the same application name are counted as one device."
  };
  const CARD_FIELDS = ["id", "letter", "kind", "label", "identifiedBy", "version", "protocols", "sessions", "failedSessions", "requests", "failedRequests", "basic", "servers", "addresses", "first", "last", "authentication"];

  api.css(`
.dx-c1 { --dx: var(--dev-1); } .dx-c2 { --dx: var(--dev-2); } .dx-c3 { --dx: var(--dev-3); } .dx-c4 { --dx: var(--dev-4); } .dx-c0 { --dx: var(--dev-other); }
.dx-dot { display: inline-flex; align-items: center; justify-content: center; width: 18px; height: 18px; border-radius: 50%; background: var(--dx); color: #fff; font-size: 10.5px; font-weight: 700; flex: none; }
.dx-c2 .dx-dot { color: #0b0b0b; }
.dx-chip { display: inline-flex; align-items: center; gap: 6px; padding: 1px 9px 1px 4px; border-radius: 999px; border: 1px solid var(--cp-border); font-size: 12px; white-space: nowrap; background: var(--cp-surface); max-width: 100%; }
.dx-chip span { overflow: hidden; text-overflow: ellipsis; }
.dx { margin: 0 0 18px; }
.dx h3 { margin: 14px 0 6px; }
.dx-cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(225px, 1fr)); gap: 12px; margin: 10px 0; }
.dx-card { text-align: left; font: inherit; color: inherit; cursor: pointer; border: 1px solid var(--cp-border); border-top: 4px solid var(--dx); border-radius: 14px; padding: 12px 14px; background: var(--cp-surface); }
.dx-card[aria-pressed="true"] { border-color: var(--dx); background: var(--cp-accent-soft); }
.dx-card:focus-visible, .dx-pick button:focus-visible, .dx-zoom button:focus-visible { outline: 2px solid var(--cp-accent); outline-offset: 2px; }
.dx-card h4 { margin: 0 0 2px; font-size: 14px; display: flex; gap: 8px; align-items: center; }
.dx-card dl { margin: 8px 0 0; display: grid; grid-template-columns: auto 1fr; gap: 2px 10px; font-size: 12.5px; }
.dx-card dt { color: var(--cp-text-muted); } .dx-card dd { margin: 0; overflow-wrap: break-word; }
.dx-card .term { border-bottom: 1px dotted var(--cp-text-muted); cursor: help; }
.dx-pick { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin: 8px 0; }
.dx-pick button, .dx-zoom button { font: inherit; padding: 4px 11px; border-radius: 9px; border: 1px solid var(--cp-border); background: var(--cp-surface); color: var(--cp-text); cursor: pointer; display: inline-flex; gap: 6px; align-items: center; }
.dx-pick button[aria-pressed="true"], .dx-zoom button[aria-pressed="true"] { border-color: var(--cp-accent); background: var(--cp-accent-soft); }
.dx-legend { display: flex; gap: 16px; flex-wrap: wrap; align-items: center; font-size: 12.5px; color: var(--cp-text-muted); margin: 6px 0; }
.dx-legend i { display: inline-block; width: 12px; height: 12px; border-radius: 3px; margin-right: 5px; vertical-align: -1px; background: var(--dev-1); }
.dx-zoom { display: inline-flex; gap: 6px; align-items: center; }
.dx-zoom input[type=range] { width: 160px; }
.dx-lanes { width: 100%; height: auto; display: block; }
.dx-lanes text { fill: var(--cp-text-muted); font: 11.5px "Segoe UI", system-ui, sans-serif; }
.dx-lanes .dx-label { fill: var(--cp-text); font-size: 12.5px; }
.dx-lanes .dx-grid { stroke: var(--cp-border); stroke-width: 1; }
.dx-lanes text.dx-letter { fill: #fff; font-weight: 700; font-size: 10.5px; } .dx-c2 text.dx-letter { fill: #0b0b0b; }
.dx-bar { fill: var(--dx); cursor: default; } .dx-bar.click { cursor: pointer; }
.dx-fail { fill: var(--cp-danger); stroke: var(--cp-surface); stroke-width: 1; }
.dx-dotfill { fill: var(--dx); }
.dx-tip { position: fixed; pointer-events: none; background: var(--cp-text); color: var(--cp-surface); padding: 6px 9px; border-radius: 8px; font-size: 12px; max-width: 320px; z-index: 50; white-space: pre-line; }
.dx-day td { background: var(--cp-surface-soft); color: var(--cp-text-muted); font-size: 12px; }
.dx-note { margin: 4px 0; }
.dx-fold { margin: 8px 0; }
.dx-fold > summary { cursor: pointer; }
`);

  // ---- Small helpers -----------------------------------------------------------------------------------
  const svg = (tag, attrs, text) => {
    const e = document.createElementNS(SVG, tag);
    for (const k in attrs) e.setAttribute(k, String(attrs[k]));
    if (text != null) e.textContent = text;
    return e;
  };
  const colourOf = letter => { const i = letter && letter.length === 1 ? letter.charCodeAt(0) - 65 : 99; return `dx-c${i >= 0 && i < 4 ? i + 1 : 0}`; };
  const lowerText = s => String(s == null ? "" : s).toLowerCase();
  const dayOf = wall => Math.floor(wall / DAY);
  const dateText = wall => api.stamp(dayOf(wall) * DAY).slice(0, 10);
  const clockText = wall => api.stamp(wall).slice(11, 16);
  // The label of a device without its address (the address is on its own line of the card).
  const shortLabel = card => {
    let text = String(card.label || "");
    for (const address of card.addresses || []) {
      const tail = ` - ${address}`;
      if (text.endsWith(tail)) { text = text.slice(0, -tail.length); break; }
    }
    return text;
  };
  const chip = (letter, text, title) => {
    const node = make("span", `dx-chip ${colourOf(letter)}`);
    node.append(make("i", "dx-dot", letter), make("span", null, text));
    if (title) node.title = title;
    return node;
  };
  const columnIndex = (set, name) => { const d = api.meta.datasets[set]; return d ? d.columns.findIndex(c => c.name === name) : -1; };

  // ---- The Device column of the client sessions: a chip -------------------------------------------------------
  api.columns("sessions", { after: "User", names: ["Device"] });
  api.onColumn("sessions", "Device", value => {
    const text = String(value == null ? "" : value), at = text.indexOf(" - ");
    if (at < 1) return null;
    return chip(text.slice(0, at), text.slice(at + 3), text);
  });

  // ---- Data of one account -------------------------------------------------------------------------------
  const cardOf = a => {
    const c = {};
    CARD_FIELDS.forEach((k, i) => { c[k] = a[i]; });
    c.protocols = (a[6] || []).map(p => ({ name: p[0], n: p[1] }));
    c.servers = a[12] || []; c.addresses = a[13] || [];
    return c;
  };
  // A timeline as the page draws it: { mode, capped, lines: [{ id, spans: [{ s, e, f, id, k }] | buckets: [{ h, n, f }] }] }, times in wall-clock seconds.
  const staticTimeline = cell => {
    if (!Array.isArray(cell) || !cell.length) return null;
    const lines = cell.map(r => r[1] === "b" ?
      { id: r[0], buckets: (r[2] || []).map(b => ({ h: b[0], n: b[1], f: b[2] })) } :
      { id: r[0], spans: (r[2] || []).map(x => ({ s: x[0], e: Math.max(x[0], x[1]), f: x[2], id: x[3], k: x[4] })) });
    return { mode: cell.some(r => r[1] === "b") ? "buckets" : "spans", capped: false, lines };
  };
  // Epoch seconds as the wall clock of the time zone the answer names (the report time zone; this browser's zone when it names none), which is how
  // the page keeps every time.
  const clockOf = zone => {
    const tryZone = name => { try { return new Intl.DateTimeFormat("en-GB", { timeZone: name, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" }); } catch { return null; } };
    const format = (zone ? tryZone(zone) : null) || tryZone(undefined);
    return epoch => {
      const p = {};
      for (const part of format.formatToParts(new Date(epoch * 1000))) p[part.type] = part.value;
      return Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour % 24, +p.minute, +p.second) / 1000;
    };
  };
  const servedTimeline = answer => {
    if (!answer || !Array.isArray(answer.devices)) return null;
    const wallOf = clockOf(answer.zone);
    const lines = answer.devices.map(d => d.buckets ?
      { id: d.id, buckets: d.buckets.map(b => ({ h: wallOf(b[0]), n: b[1], f: b[2] })) } :
      { id: d.id, spans: (d.spans || []).map(x => ({ s: wallOf(x[0]), e: Math.max(wallOf(x[0]), wallOf(x[1])), f: x[2], id: x[3], k: null })) });
    return { mode: answer.mode === "buckets" ? "buckets" : "spans", capped: !!answer.capped, lines };
  };
  const userKey = name => {
    const bytes = new TextEncoder().encode(String(name));
    let binary = ""; for (const b of bytes) binary += String.fromCharCode(b);
    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  };

  // ---- The detail of an account ---------------------------------------------------------------------------------
  const DETAIL_COLUMNS = ["Devices", "Device timeline"];
  api.onDetail("users", (row, body, context) => {
    const at = columnIndex("users", "Devices");
    if (at < 0 || !Array.isArray(row[at])) return false;
    context.after((full, node) => draw(full, node, at));
    return false;
  });

  function draw(row, body, at) {
    // The two detail columns come out of the standard detail as tables of numbers: they are this module's data.
    for (const h of Array.from(body.querySelectorAll("h3"))) {
      if (!DETAIL_COLUMNS.includes(h.textContent)) continue;
      const next = h.nextElementSibling;
      if (next && next.tagName === "TABLE") next.remove();
      h.remove();
    }
    const user = row[columnIndex("users", "User")];
    const cards = row[at].map(cardOf);
    const holder = make("section", "dx");
    const anchor = Array.from(body.querySelectorAll("h3")).find(h => /^Clients and devices \(/.test(h.textContent));
    if (anchor) anchor.before(holder); else body.append(holder);
    const state = { selected: new Set(), failuresOnly: false, timeline: null, listeners: new Set(), render: null, openSession: null, change: null };
    const changed = () => { for (const fn of state.listeners) fn(); };
    state.change = changed;
    const letters = new Map(cards.map(c => [c.id, c]));

    if (!cards.length) { holder.append(make("h3", null, "Devices and clients (0)"), make("p", "muted", "No client of this account was recorded in the period.")); return; }

    // The cards.
    const firsts = cards.map(c => c.first).filter(v => v != null), lasts = cards.map(c => c.last).filter(v => v != null);
    holder.append(make("h3", null, `Devices and clients (${cards.length})`));
    holder.append(make("p", "muted small", firsts.length && lasts.length
      ? `${cards.length} device${cards.length === 1 ? "" : "s"} used this account between ${api.stamp(Math.min(...firsts)).slice(0, 16)} and ${api.stamp(Math.max(...lasts)).slice(0, 16)}. Click a card to keep only that device below.`
      : `${cards.length} device${cards.length === 1 ? "" : "s"} used this account. Click a card to keep only that device below.`));
    const grid = make("div", "dx-cards");
    const buttons = new Map();
    for (const card of cards) {
      const b = make("button", `dx-card ${colourOf(card.letter)}`); b.type = "button"; b.setAttribute("aria-pressed", "false");
      const title = make("h4"); title.append(make("span", "dx-dot", card.letter), make("span", null, shortLabel(card)));
      b.append(title, make("span", "muted small", (card.addresses.length > 6 ? card.addresses.slice(0, 6).join(", ") + ` (+${card.addresses.length - 6})` : card.addresses.join(", ")) || " "));
      const dl = make("dl");
      const add = (name, value) => { const dd = make("dd"); if (value instanceof Node) dd.append(value); else dd.textContent = value; dl.append(make("dt", null, name), dd); };
      add("Did", card.protocols.map(p => `${p.name} ${number(p.n)}`).join(", ") || "");
      const sessionsText = make("span");
      if (card.sessions != null) { sessionsText.append(document.createTextNode(number(card.sessions))); if (card.failedSessions) { sessionsText.append(document.createTextNode(" - "), make("span", "pill bad", `${number(card.failedSessions)} failed`)); } add("Sessions", sessionsText); }
      else { sessionsText.append(document.createTextNode(number(card.requests))); if (card.failedRequests) sessionsText.append(document.createTextNode(" - "), make("span", "pill bad", `${number(card.failedRequests)} failed`)); add("Requests", sessionsText); }
      const signIn = make("span");
      (card.authentication ? String(card.authentication).split(", ") : []).forEach((mode, i) => { if (i) signIn.append(document.createTextNode(", ")); signIn.append(mode === "Basic" ? make("span", "pill warn", mode) : document.createTextNode(mode)); });
      add("Sign-in", signIn);
      add("Servers", card.servers.join(", "));
      add("Seen", card.first != null && card.last != null ? `${api.stamp(card.first).slice(5, 16)} to ${api.stamp(card.last).slice(5, 16)}` : "");
      const identified = make("span", "term", card.identifiedBy || ""); identified.title = IDENTIFIED_HELP[card.kind] || "";
      add("Identified by", identified);
      b.append(dl);
      b.addEventListener("click", () => { if (state.selected.has(card.id)) state.selected.delete(card.id); else state.selected.add(card.id); changed(); });
      buttons.set(card.id, b); grid.append(b);
    }
    holder.append(grid);
    if (cards.some(c => c.kind === "Outlook")) holder.append(make("p", "muted small dx-note", "Computers are told apart by their address."));
    state.listeners.add(() => { for (const [id, b] of buttons) b.setAttribute("aria-pressed", state.selected.has(id) ? "true" : "false"); });

    // The timeline, then the table of the clients and devices, which stays available under its heading, folded.
    const timelineBox = make("div", "dx-timeline");
    holder.append(timelineBox);
    if (anchor) {
      const table = anchor.nextElementSibling;
      if (table && table.tagName === "TABLE") {
        const fold = make("details", "dx-fold"), summary = make("summary", null, "Show as table");
        fold.append(summary, table); holder.append(anchor, fold);
      } else anchor.remove();
    }
    const timelineCell = columnIndex("users", "Device timeline");
    const finish = timeline => { state.timeline = timeline; drawTimeline(timelineBox, timeline, cards, letters, state, changed, user); decorateSessions(body, state, cards); };
    if (!api.served) {
      const timeline = timelineCell >= 0 ? staticTimeline(row[timelineCell]) : null;
      if (timeline) finish(timeline); else decorateSessions(body, state, cards);
    } else {
      timelineBox.append(make("p", "muted", "Reading the timeline of this account..."));
      api.get(`/api/users/${userKey(user)}/timeline`).then(answer => { timelineBox.replaceChildren(); finish(servedTimeline(answer)); })
        .catch(error => { timelineBox.replaceChildren(make("p", "muted", `The timeline is not available: ${error && error.message ? error.message : error}`)); decorateSessions(body, state, cards); });
    }
  }

  // ---- The timeline: one line per device ---------------------------------------------------------------
  function drawTimeline(box, timeline, cards, byId, state, changed, user) {
    if (!timeline || !timeline.lines.length) return;
    const lines = timeline.lines.filter(l => byId.has(l.id)).sort((a, b) => cards.indexOf(byId.get(a.id)) - cards.indexOf(byId.get(b.id)));
    const unknown = timeline.lines.filter(l => !byId.has(l.id));
    const all = lines.concat(unknown);
    if (!all.length) return;
    let lo = Infinity, hi = -Infinity;
    for (const l of all) {
      for (const s of l.spans || []) { if (s.s < lo) lo = s.s; if (s.e > hi) hi = s.e; }
      for (const b of l.buckets || []) { if (b.h < lo) lo = b.h; if (b.h + HOUR > hi) hi = b.h + HOUR; }
    }
    if (!Number.isFinite(lo)) return;
    hi = Math.max(hi, lo + 60);
    box.append(make("h3", null, "Timeline: which device was active when"));
    box.append(make("p", "muted small", timeline.mode === "buckets"
      ? "One line per device, oldest on the left. There are too many sessions to draw each one: a cell is one hour of one device, darker when it holds more sessions, with a red diamond when one of them had failures."
      : "One line per device, oldest on the left. A block is a client session; a red diamond is a session with failures. Hover a block to read it, click it to open its request timeline."));
    if (timeline.capped) box.append(make("p", "muted small", "The picture shows the first 250,000 sessions only."));
    const legend = make("div", "dx-legend"), key = make("span"); key.append(make("i"), document.createTextNode(timeline.mode === "buckets" ? "hour with sessions (colour of its device)" : "session (colour of its device)"));
    const bad = make("span"); const diamond = svg("svg", { width: 12, height: 12 }); diamond.append(svg("path", { d: "M6 0 12 6 6 12 0 6z", class: "dx-fail" })); bad.append(diamond, document.createTextNode(" session with failures"));
    legend.append(key, bad);
    // Zoom: the whole period, one day, six hours; a slider moves the window.
    const zoom = make("span", "dx-zoom"), levels = [["Period", hi - lo], ["1 day", DAY], ["6 hours", 6 * HOUR]].filter(([, length], i) => i === 0 || length < hi - lo);
    let level = 0, start = lo;
    const slider = make("input"); slider.type = "range"; slider.min = "0"; slider.max = "1000"; slider.value = "0"; slider.setAttribute("aria-label", "Move the window of the timeline");
    const levelButtons = levels.map(([label], i) => { const b = make("button", null, label); b.type = "button"; b.setAttribute("aria-pressed", i === 0 ? "true" : "false"); b.addEventListener("click", () => { level = i; start = Math.min(Math.max(start, lo), Math.max(lo, hi - levels[i][1])); render(); }); return b; });
    zoom.append(make("span", "muted small", "Zoom:"), ...levelButtons, slider);
    legend.append(zoom);
    box.append(legend);
    const left = 190, right = 16, top = 26, lane = 40, width = 1230, height = top + all.length * lane + 6;
    const canvas = svg("svg", { class: "dx-lanes", viewBox: `0 0 ${width} ${height}`, role: "img", "aria-label": `Sessions of ${user} per device, from ${api.stamp(lo).slice(0, 16)} to ${api.stamp(hi).slice(0, 16)}` });
    box.append(canvas);
    const tip = make("div", "dx-tip"); tip.hidden = true; box.append(tip);
    const clickable = state.clickable = new Map();

    function render() {
      const length = levels[level][1], w0 = level === 0 ? lo : start, w1 = level === 0 ? hi : Math.min(hi, w0 + length);
      const x = t => left + (t - w0) / Math.max(1, w1 - w0) * (width - left - right);
      canvas.replaceChildren();
      levelButtons.forEach((b, i) => b.setAttribute("aria-pressed", i === level ? "true" : "false"));
      slider.hidden = level === 0;
      const span = w1 - w0, step = span > 2 * DAY ? DAY : span > DAY ? 6 * HOUR : span > 6 * HOUR ? 3 * HOUR : span > 2 * HOUR ? HOUR : 600;
      for (let t = Math.ceil(w0 / step) * step; t <= w1; t += step) {
        canvas.append(svg("line", { class: "dx-grid", x1: x(t), x2: x(t), y1: top - 6, y2: top + all.length * lane }));
        canvas.append(svg("text", { x: x(t) + 3, y: 14 }, t % DAY === 0 ? api.stamp(t).slice(5, 10) : clockText(t)));
      }
      all.forEach((l, i) => {
        const card = byId.get(l.id), y = top + i * lane, group = svg("g", { class: card ? colourOf(card.letter) : "dx-c0" });
        const selected = !state.selected.size || state.selected.has(l.id);
        if (!selected) group.setAttribute("opacity", "0.2");
        group.append(svg("circle", { cx: 12, cy: y + 16, r: 9, class: "dx-dotfill" }), svg("text", { x: 12, y: y + 20, "text-anchor": "middle", class: "dx-letter" }, card ? card.letter : "?"));
        const name = card ? shortLabel(card) : "Unknown device", laneLabel = svg("text", { x: 28, y: y + 20, class: "dx-label" }, name.length > 25 ? `${name.slice(0, 24)}…` : name);
        if (name.length > 25) laneLabel.append(svg("title", {}, name));
        group.append(laneLabel);
        group.append(svg("line", { class: "dx-grid", x1: left, x2: width - right, y1: y + lane - 4, y2: y + lane - 4 }));
        for (const s of l.spans || []) {
          if (s.e < w0 || s.s > w1) continue;
          const bar = svg("rect", { class: "dx-bar", x: x(Math.max(s.s, w0)), y: y + 6, width: Math.max(3, x(Math.min(s.e, w1)) - x(Math.max(s.s, w0)) - 1), height: 20, rx: 3 });
          bar.dataset.tip = `${card ? `${card.letter} - ${shortLabel(card)}` : "Unknown device"}\n${api.stamp(s.s)}, ${api.duration((s.e - s.s) * 1000)}, ${s.f > 0 ? `${s.f} failed request${s.f === 1 ? "" : "s"}` : "OK"}`;
          bar.dataset.sid = String(s.id);
          group.append(bar);
          if (s.f > 0) group.append(svg("path", { class: "dx-fail", d: `M${x(Math.max(s.s, w0)) + 5} ${y - 4}l5 5-5 5-5-5z` }));
        }
        for (const b of l.buckets || []) {
          if (b.h + HOUR < w0 || b.h > w1) continue;
          const cell = svg("rect", { class: "dx-bar", x: x(Math.max(b.h, w0)), y: y + 6, width: Math.max(3, x(Math.min(b.h + HOUR, w1)) - x(Math.max(b.h, w0)) - 1), height: 20, rx: 2, opacity: Math.min(1, 0.3 + b.n / 12) });
          cell.dataset.tip = `${card ? `${card.letter} - ${shortLabel(card)}` : "Unknown device"}\n${api.stamp(b.h).slice(0, 16)}, ${number(b.n)} session${b.n === 1 ? "" : "s"}${b.f > 0 ? `, ${number(b.f)} with failures` : ""}`;
          group.append(cell);
          if (b.f > 0) group.append(svg("path", { class: "dx-fail", d: `M${x(Math.max(b.h, w0)) + 5} ${y - 4}l5 5-5 5-5-5z` }));
        }
        canvas.append(group);
      });
      for (const bar of canvas.querySelectorAll("rect[data-sid]")) {
        const open = state.openSession ? state.openSession(Number(bar.dataset.sid)) : null;
        if (open) { bar.classList.add("click"); bar.dataset.tip += "\nClick: request timeline"; }
      }
    }
    slider.addEventListener("input", () => { const room = Math.max(0, hi - lo - levels[level][1]); start = lo + room * (Number(slider.value) / 1000); render(); });
    canvas.addEventListener("mousemove", e => {
      const text = e.target.dataset && e.target.dataset.tip;
      if (!text) { tip.hidden = true; return; }
      tip.textContent = text; tip.hidden = false; tip.style.left = `${Math.min(e.clientX + 14, innerWidth - 330)}px`; tip.style.top = `${e.clientY + 14}px`;
    });
    canvas.addEventListener("mouseleave", () => { tip.hidden = true; });
    canvas.addEventListener("click", e => {
      const sid = e.target.dataset && e.target.dataset.sid;
      if (sid !== undefined && state.openSession) state.openSession(Number(sid), true);
    });
    state.listeners.add(render);
    state.render = render;
    render();
  }

  // ---- The session list of the account: device chip, day separators, device filter, failures only -----------------
  // The standard detail draws the list (the report's sessions, or the portal's newest 200, read later); this adds a column to it, matching each
  // line to its session by position and by its start time, and leaves a line it cannot match without a chip.
  function decorateSessions(body, state, cards) {
    const byId = new Map(cards.map(c => [c.id, c]));
    const sequence = () => {
      const t = state.timeline;
      if (!t || t.mode !== "spans") return null;
      const all = [];
      for (const l of t.lines) for (const s of l.spans || []) all.push({ ...s, device: l.id });
      all.sort((a, b) => a.s - b.s || (a.k != null && b.k != null ? a.k - b.k : (a.id || 0) - (b.id || 0)));
      return all;
    };
    const seq = sequence();
    if (!seq) return;
    const tableOf = () => {
      const h = Array.from(body.querySelectorAll("h3")).find(x => /^Client sessions/.test(x.textContent));
      if (!h) return null;
      const next = h.nextElementSibling;
      const table = next && next.tagName === "TABLE" ? next : next ? next.querySelector("table.mini") : null;
      return table ? { heading: h, table } : null;
    };
    let done = false, observer = null;
    const attach = () => {
      if (done) return true;
      const found = tableOf();
      if (!found || found.table.dataset.dx) return !!found;
      done = true;
      if (observer) observer.disconnect();
      found.table.dataset.dx = "1";
      build(found, seq, state, byId, cards);
      return true;
    };
    if (attach()) return;
    // The portal reads the sessions of the account after the detail is drawn.
    observer = new MutationObserver(() => { attach(); });
    observer.observe(body, { childList: true, subtree: true });
    setTimeout(() => { if (observer) observer.disconnect(); }, 60000);
  }

  function build(found, seq, state, byId, cards) {
    const { heading, table } = found;
    // The separators of the days that the first-visit help drew in this table are replaced by the ones below, which sit with the device chips.
    table.querySelectorAll("tr.exl-day").forEach(tr => tr.remove());
    const rows = Array.from(table.querySelectorAll("tr")).slice(1);
    // The list is oldest first in a report, newest first when the portal reads it from the server; the lines say which.
    const newestFirst = rows.length > 1 && rows[0].children[0].textContent > rows[rows.length - 1].children[0].textContent;
    const ordered = seq ? (newestFirst ? seq.slice().reverse() : seq) : null;
    const columns = table.querySelectorAll("tr")[0].children.length;
    // The device filter and the failures filter, above the list.
    const bar = make("div", "dx-pick");
    bar.append(make("span", "muted small", "Show:"));
    const all = make("button", null, "All devices"); all.type = "button"; bar.append(all);
    const pickers = new Map();
    for (const card of cards) {
      const b = make("button", colourOf(card.letter)); b.type = "button"; b.append(make("span", "dx-dot", card.letter), document.createTextNode(` ${shortLabel(card).replace(/^Windows /, "")}`));
      b.title = `${card.letter} - ${card.label}`;
      b.addEventListener("click", () => { if (state.selected.has(card.id)) state.selected.delete(card.id); else state.selected.add(card.id); state.change(); });
      pickers.set(card.id, b); bar.append(b);
    }
    const failures = make("button", null, "Failures only"); failures.type = "button"; bar.append(failures);
    const count = make("span", "muted small"); bar.append(count);
    heading.before(bar);
    all.addEventListener("click", () => { state.selected.clear(); state.change(); });
    failures.addEventListener("click", () => { state.failuresOnly = !state.failuresOnly; state.change(); });

    // The Device column.
    const matched = [];
    if (ordered) {
      const head = table.querySelectorAll("tr")[0];
      const th = make("th", null, "Device"); head.children[0].after(th);
      rows.forEach((tr, i) => {
        const s = ordered[i], td = make("td", "nowrap");
        // The line is this session when its start time is the one drawn in its first cell.
        const ok = s && tr.children[0] && tr.children[0].textContent === api.stamp(s.s);
        if (ok) {
          const card = byId.get(s.device);
          if (card) td.append(chip(card.letter, shortLabel(card).replace(/^Windows /, ""), `${card.letter} - ${card.label}`));
          tr.dataset.dxDevice = s.device; tr.dataset.dxFailed = s.f > 0 ? "1" : "0"; tr.dataset.dxStart = String(s.s);
          matched.push({ tr, s });
        }
        tr.children[0].after(td);
      });
    }
    const index = new Map(matched.filter(m => m.s.id != null).map(m => [m.s.id, m.tr]));
    state.openSession = (id, go) => { const tr = index.get(id); if (!tr) return null; if (go) tr.click(); return tr; };
    if (state.render) state.render();

    // Day separators, then the filters.
    const separators = [];
    let lastDay = null;
    const columnsWithDevice = columns + (ordered ? 1 : 0);
    matched.forEach((m, k) => {
      const day = dayOf(m.s.s);
      if (day === lastDay) return;
      lastDay = day;
      const tr = make("tr", "dx-day"), td = make("td"); td.colSpan = columnsWithDevice;
      let text = dateText(m.s.s);
      if (!newestFirst && k === 0) text += " - first activity of this account in the report";
      td.textContent = text; tr.append(td); m.tr.before(tr); separators.push(tr);
    });
    if (!newestFirst && matched.length > 1) {
      const last = matched[matched.length - 1], tr = make("tr", "dx-day"), td = make("td"); td.colSpan = columnsWithDevice;
      td.textContent = `${api.stamp(last.s.s)} - last activity of this account in the report`; tr.append(td); last.tr.after(tr); separators.push(tr);
    }
    const apply = () => {
      const picked = state.selected;
      all.setAttribute("aria-pressed", picked.size ? "false" : "true");
      for (const [id, b] of pickers) b.setAttribute("aria-pressed", picked.has(id) ? "true" : "false");
      failures.setAttribute("aria-pressed", state.failuresOnly ? "true" : "false");
      let shown = 0;
      for (const m of matched) {
        const hide = (picked.size && !picked.has(m.tr.dataset.dxDevice)) || (state.failuresOnly && m.tr.dataset.dxFailed !== "1");
        m.tr.hidden = !!hide; if (!hide) shown++;
      }
      // A separator stays while a line of its day is shown.
      for (const sep of separators) {
        let n = sep.nextElementSibling, any = false;
        while (n && !n.classList.contains("dx-day")) { if (!n.hidden) any = true; n = n.nextElementSibling; }
        if (!n && sep === separators[separators.length - 1] && !newestFirst) any = any || shown > 0;
        sep.hidden = !any;
      }
      count.textContent = ordered ? `${number(shown)} of ${number(matched.length)} ${matched.length === 1 ? "session" : "sessions"}, ${newestFirst ? "newest" : "oldest"} first` : "";
    };
    state.listeners.add(apply);
    apply();
  }
} });
