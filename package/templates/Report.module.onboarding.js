// Page module "onboarding": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// What a newcomer sees first: the summary of the report, how to read it, what the data covers, a glossary with a tooltip on its terms, shorter
// captions, empty states that explain, and the chronology markers of the details. The words come from Report.help.json (api.help); the figures
// from ext.onboarding and ext.health (api.ext). Every part that lacks its data is left out, and the page works without this module.
(__exl.modules = __exl.modules || []).push({ name: "onboarding", async init(api) {
  const help = api.help || {}, words = help.panels || {}, make = api.make, doc = document;
  const asArray = v => Array.isArray(v) ? v : [];
  const text = (o, k, d = "") => o && typeof o === "object" && typeof o[k] === "string" ? o[k] : d;
  // A count of one takes the singular noun: "1 request", not "1 requests".
  const ONE = [["requests", "request"], ["sessions", "session"], ["days", "day"], ["servers", "server"], ["accounts", "account"], ["messages", "message"],
    ["lines", "line"], ["connectors or transport rules", "connector or transport rule"], ["phones or tablets", "phone or tablet"], ["applications", "application"], ["SMTP clients", "SMTP client"]];
  const ONE_PATTERN = new RegExp(`(?<![\\d.,])1 (${ONE.map(x => x[0]).join("|")})\\b`, "g");
  const singular = value => String(value).replace(ONE_PATTERN, (m, noun) => `1 ${ONE.find(x => x[0] === noun)[1]}`);
  const fill = (template, values) => singular(String(template).replace(/\{(\w+)\}/g, (m, k) => values[k] == null ? m : String(values[k])));
  const minutes = seconds => api.stamp(seconds).slice(0, 16);
  // Inline marks of the texts of the help file: `code` and *emphasis*.
  const rich = (node, value) => {
    for (const part of String(value).split(/(`[^`]*`|\*[^*]+\*)/)) {
      if (!part) continue;
      if (part.length > 2 && part[0] === "`" && part[part.length - 1] === "`") node.append(make("code", null, part.slice(1, -1)));
      else if (part.length > 2 && part[0] === "*" && part[part.length - 1] === "*") node.append(make("em", null, part.slice(1, -1)));
      else node.append(doc.createTextNode(part));
    }
    return node;
  };

  api.css(`
.exl-term { border-bottom: 1px dotted currentColor; cursor: help; }
.exl-term:focus-visible { outline: 2px solid var(--cp-accent); outline-offset: 2px; }
.exl-has-term { text-decoration: underline dotted; text-underline-offset: 3px; }
.exl-tip { position: fixed; z-index: 40; max-width: 320px; padding: 8px 10px; border: 1px solid var(--cp-border); border-radius: 8px; background: var(--cp-surface); color: var(--cp-text); box-shadow: var(--cp-shadow); font-size: 12px; line-height: 1.45; pointer-events: none; }
.exl-link { background: none; border: 0; padding: 0; color: var(--cp-link); font: inherit; text-decoration: underline; cursor: pointer; }
.exl-link:hover { color: var(--cp-accent); }
.exl-more { margin-left: 6px; padding: 0 8px; font-size: 12px; border-radius: 999px; }
.exl-sentences { margin: 6px 0 0; padding-left: 20px; line-height: 1.7; }
.exl-caution { margin: 10px 0 0; font-size: 12px; color: var(--cp-text-muted); }
.exl-steps { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 12px; }
.exl-steps > div { padding: 10px 12px; border: 1px solid var(--cp-border); border-radius: 10px; background: var(--cp-surface-soft); font-size: 13px; line-height: 1.5; }
.exl-steps b { display: block; margin-bottom: 4px; }
.exl-closing { margin: 10px 0 0; font-size: 12px; color: var(--cp-text-muted); }
.exl-glossary input[type=search] { width: 100%; margin: 0 0 12px; }
.exl-glossary dl { grid-template-columns: 200px 1fr; }
.exl-glossary dt { font-weight: 600; color: var(--cp-text); }
.exl-glossary dt.exl-focus, .exl-glossary dt.exl-focus + dd { background: var(--cp-accent-soft); border-radius: 6px; }
.exl-cov-track { fill: var(--cp-neutral-soft); stroke: var(--cp-border-strong); stroke-dasharray: 3 3; stroke-width: 0.6; }
.exl-cov-data { fill: var(--cp-accent); }
.exl-cov-data.exl-cov-quiet { opacity: 0.45; }
.exl-cov-label { fill: var(--cp-text); font-size: 11px; }
.exl-cov-day { fill: var(--cp-text-muted); font-size: 10px; }
.exl-cov-grid { stroke: var(--cp-border); }
.exl-cov-period { fill: none; stroke: var(--cp-border-strong); stroke-width: 1; }
.exl-warnings { margin: 0; padding-left: 20px; line-height: 1.6; }
.exl-warnings .todo { display: block; color: var(--cp-text-muted); font-size: 12px; }
.exl-note { margin: 0 0 12px; padding: 8px 12px; border: 1px solid var(--cp-border); border-radius: 8px; background: var(--cp-surface-soft); font-size: 13px; }
tr.exl-day td { background: var(--cp-surface-soft); color: var(--cp-text-muted); font-size: 12px; }
.exl-unavailable { color: var(--cp-text-muted); }
`);

  // ---- The glossary and the tooltip on its terms ----------------------------------------------------------
  const terms = asArray(help.terms).filter(t => t && typeof t.id === "string" && typeof t.term === "string" && typeof t.definition === "string");
  const byPhrase = new Map();
  for (const t of terms) for (const phrase of [t.term, ...asArray(t.aliases)]) { const key = String(phrase).toLowerCase(); if (key && !byPhrase.has(key)) byPhrase.set(key, t); }
  const escapeRx = s => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const phrases = [...byPhrase.keys()].sort((a, b) => b.length - a.length);
  const termRx = phrases.length ? new RegExp(`(?<![\\w-])(${phrases.map(escapeRx).join("|")})(?![\\w-])`, "gi") : null;

  let tip = null, tipOwner = null;
  function showTip(anchor, term) {
    if (!tip) { tip = make("div", "exl-tip"); tip.id = "exl-tip"; tip.setAttribute("role", "tooltip"); doc.body.append(tip); }
    tip.replaceChildren(); rich(tip, term.definition); tip.hidden = false;
    const box = anchor.getBoundingClientRect();
    tip.style.left = `${Math.max(8, Math.min(box.left, window.innerWidth - 336))}px`;
    tip.style.top = `${Math.min(box.bottom + 6, window.innerHeight - 80)}px`;
    anchor.setAttribute("aria-describedby", "exl-tip"); tipOwner = anchor;
  }
  function hideTip() {
    if (tip) tip.hidden = true;
    if (tipOwner) { tipOwner.removeAttribute("aria-describedby"); tipOwner = null; }
  }
  // A word with an explanation: dotted, reachable with the keyboard; the definition shows on hover and on focus, a click opens the glossary at it.
  function termNode(label, term) {
    const s = make("span", "exl-term", label);
    s.tabIndex = 0; s.setAttribute("role", "button"); s.dataset.term = term.id;
    s.addEventListener("mouseenter", () => showTip(s, term)); s.addEventListener("focus", () => showTip(s, term));
    s.addEventListener("mouseleave", hideTip); s.addEventListener("blur", hideTip);
    s.addEventListener("click", () => { hideTip(); openGlossary(term.id); });
    s.addEventListener("keydown", e => {
      if (e.key === "Escape") hideTip();
      else if (e.key === "Enter" || e.key === " ") { e.preventDefault(); hideTip(); openGlossary(term.id); }
    });
    return s;
  }
  // The text with its terms underlined, once each.
  function decorate(value) {
    const out = doc.createDocumentFragment(), source = String(value), seen = new Set();
    if (!termRx) { out.append(doc.createTextNode(source)); return out; }
    let at = 0;
    for (const m of source.matchAll(termRx)) {
      const term = byPhrase.get(m[1].toLowerCase());
      if (!term || seen.has(term.id)) continue;
      seen.add(term.id);
      if (m.index > at) out.append(doc.createTextNode(source.slice(at, m.index)));
      out.append(termNode(m[1], term)); at = m.index + m[1].length;
    }
    if (at < source.length) out.append(doc.createTextNode(source.slice(at)));
    return out;
  }
  function openGlossary(focusId) {
    const box = make("div", "exl-glossary"), search = make("input"), list = make("dl"), pairs = [];
    search.type = "search"; search.placeholder = text(words, "search", "Search"); search.setAttribute("aria-label", text(words, "glossary", "Glossary"));
    for (const t of terms) {
      const dt = make("dt", null, t.term), dd = make("dd");
      dt.id = `exl-term-${t.id}`; rich(dd, t.definition);
      if (t.more) dd.append(make("div", "muted", t.more));
      list.append(dt, dd); pairs.push({ t, dt, dd });
    }
    search.addEventListener("input", () => {
      const needle = search.value.trim().toLowerCase();
      for (const p of pairs) {
        const hit = !needle || [p.t.term, p.t.definition, ...asArray(p.t.aliases)].some(x => String(x).toLowerCase().includes(needle));
        p.dt.hidden = p.dd.hidden = !hit;
      }
    });
    box.append(search, list);
    api.openDetail(text(words, "glossary", "Glossary"), box);
    const target = focusId ? pairs.find(p => p.t.id === focusId) : null;
    if (target) { target.dt.classList.add("exl-focus"); requestAnimationFrame(() => { try { target.dt.scrollIntoView({ block: "center" }); } catch { } }); }
    else search.focus();
  }

  // ---- Navigation from a sentence or a step ---------------------------------------------------------------
  const FALLBACK = { mailstats: ["smtpclients", "messages"] };
  function goTab(tab, filter) {
    if (tab === "overview") { const node = api.el("servers-block"); if (node) node.scrollIntoView({ behavior: "smooth", block: "start" }); return; }
    for (const id of [tab, ...(FALLBACK[tab] || [])]) {
      if (api.openTab(id, filter || "")) { const bar = api.el("tabs"); if (bar) bar.scrollIntoView({ behavior: "smooth", block: "start" }); return; }
    }
  }
  const linkButton = (label, onClick) => { const b = make("button", "exl-link", label); b.type = "button"; b.addEventListener("click", onClick); return b; };

  // ---- The data of the report -----------------------------------------------------------------------------
  const onb = await api.ext("onboarding"), health = await api.ext("health");
  const ready = onb && onb.available === true;
  const mode = ready && onb.options && typeof onb.options.howToRead === "string" ? onb.options.howToRead : "FirstVisit";
  const steps = asArray(help.howToRead).filter(s => s && typeof s.title === "string");
  const unavailable = (body, reason) => body.append(make("p", "exl-unavailable", fill(text(help.emptyStates, "moduleNotAvailable"), { reason: reason || "" })));

  // ---- Buttons of the header ------------------------------------------------------------------------------
  let howDetails = null;
  if (mode !== "Off" && steps.length) {
    api.addHeaderButton(text(words, "help", "Help"), () => {
      if (!howDetails) return;
      howDetails.open = true;
      howDetails.scrollIntoView({ behavior: "smooth", block: "start" });
      const summary = howDetails.querySelector("summary"); if (summary) summary.focus({ preventScroll: true });
    });
  }
  if (terms.length) api.addHeaderButton(text(words, "glossary", "Glossary"), () => openGlossary());

  // ---- Panel 1: what this report says ---------------------------------------------------------------------
  const sentences = ready ? asArray(onb.summary) : [];
  const summaryOn = !ready || !onb.options || onb.options.summary !== false;
  if (summaryOn && (sentences.length || (!ready && text(help.emptyStates, "moduleNotAvailable")))) {
    const body = api.addTopPanel("summary", text(words, "summary", "What this report says"), { collapsible: true, open: true, remember: true });
    if (!ready) unavailable(body, onb && onb.reason);
    else {
      const list = make("ul", "exl-sentences");
      for (const item of sentences) {
        const li = make("li"), full = String(item.text || ""), cut = full.indexOf(": ");
        let rest = full;
        if (cut > 0 && cut < 60) { li.append(make("b", null, full.slice(0, cut + 1)), doc.createTextNode(" ")); rest = full.slice(cut + 2); }
        // Each figure that a tab proves is a link to that tab.
        const places = [];
        for (const link of asArray(item.links)) {
          const label = String(link.text || ""), at = label ? rest.indexOf(label) : -1;
          if (at >= 0 && !places.some(p => at < p.at + p.link.text.length && at + label.length > p.at)) places.push({ at, link });
        }
        places.sort((a, b) => a.at - b.at);
        let from = 0;
        for (const p of places) {
          if (p.at > from) li.append(doc.createTextNode(rest.slice(from, p.at)));
          li.append(linkButton(p.link.text, () => goTab(p.link.tab, p.link.filter))); from = p.at + p.link.text.length;
        }
        if (from < rest.length) li.append(doc.createTextNode(rest.slice(from)));
        list.append(li);
      }
      body.append(list);
      if (onb.caution) {
        const p = make("p", "exl-caution"), full = String(onb.caution), cut = full.indexOf(": ");
        if (cut > 0 && cut < 120) { p.append(make("b", null, full.slice(0, cut + 1)), doc.createTextNode(" " + full.slice(cut + 2))); } else p.textContent = full;
        body.append(p);
      }
    }
  }

  // ---- Panel 2: how to read this report (open on the first visit, closed afterwards) ----------------------
  if (mode !== "Off" && steps.length) {
    const seen = api.recall("howToRead.seen") === true, open = mode === "FirstVisit" && !seen;
    const body = api.addTopPanel("how-to-read", text(words, "howToRead", "How to read this report"), { collapsible: true, open });
    howDetails = body.parentNode;
    const grid = make("div", "exl-steps");
    for (const s of steps) {
      const box = make("div"), head = make("b");
      const label = `${s.step != null ? s.step + ". " : ""}${s.title}`;
      if (s.tab) head.append(linkButton(label, () => goTab(s.tab))); else head.textContent = label;
      box.append(head, decorate(s.text || "")); grid.append(box);
    }
    body.append(grid);
    if (help.howToReadClosing) body.append(make("p", "exl-closing", String(help.howToReadClosing)));
    if (open) api.remember("howToRead.seen", true);
  }

  // ---- Panel 3: what the data covers (always shown: it answers "is an absence a result?") ------------------
  const familyKind = { ClientAccess: text(help.coverage, "kindClientAccess", "client access"), Mail: text(help.coverage, "kindMail", "mail") };
  const coverage = ready ? asArray(onb.coverage) : [];
  if (ready && coverage.length && onb.periodDays > 0) {
    const C = help.coverage || {}, body = api.addTopPanel("coverage", text(words, "coverage", "What the data covers"), {});
    body.append(make("p", "muted", text(C, "intro")));
    const withData = onb.periodDays - (onb.daysWithoutData || 0);
    body.append(make("p", null, fill(text(C, "requested"), { start: api.meta.periodStart, end: api.meta.periodEnd, p: api.number(onb.periodDays), d: api.number(withData) })));
    body.append(coverageStrip(coverage, onb, C));
    const legend = make("div", "legend");
    for (const [label, style] of [[text(C, "legendData"), "var(--cp-accent)"], [text(C, "legendNoData"), "var(--cp-neutral-soft)"]]) {
      const s = make("span", null, label), i = make("i"); i.style.background = style; if (style !== "var(--cp-accent)") i.style.border = "1px dashed var(--cp-border-strong)"; s.prepend(i); legend.append(s);
    }
    body.append(legend);
    if (onb.firstLine && onb.lastLine) {
      const where = l => `${l.server}, ${familyKind[l.family] || l.family}`;
      body.append(make("p", "muted", fill(text(C, "firstLast"), { first: minutes(onb.firstLine.time), firstWhere: where(onb.firstLine), last: minutes(onb.lastLine.time), lastWhere: where(onb.lastLine) })));
    }
    if (onb.daysWithoutData > 0) body.append(make("p", null, fill(text(C, "gaps"), { g: api.number(onb.daysWithoutData), p: api.number(onb.periodDays) })));
    const sinceKey = { connections: "sinceConnections", tlsDetail: "sinceTls", customData: "sinceCustomData" };
    for (const n of asArray(onb.since)) if (sinceKey[n.id] && C[sinceKey[n.id]]) body.append(make("p", "muted", fill(C[sinceKey[n.id]], { date: api.stamp(n.time).slice(0, 10) })));
  }
  // One line per server and family, one cell per day of the requested period: filled where a log file of the family covers the day.
  function coverageStrip(rows, data, C) {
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
      let label = fill(text(C, r.family === "Mail" ? "rowMail" : "rowClientAccess"), { server: r.server });
      if (r.noiseOnly) label += " " + text(C, r.family === "Mail" ? "systemOnly" : "probesOnly");
      const days = asArray(r.days), count = days.reduce((a, b) => a + (b ? 1 : 0), 0);
      const name = add("text", { x: 0, y: y + 11, class: "exl-cov-label" }, label.length > 44 ? label.slice(0, 43) + "…" : label);
      const tooltip = doc.createElementNS(ns, "title"); tooltip.textContent = `${label}: ${count} / ${n}`; name.append(tooltip);
      add("rect", { x: left, y, width, height: 14, rx: 4, class: "exl-cov-track" });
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

  // ---- Panel 4: warnings (Discover and scheduled tasks), only when there is one -----------------------------
  const lines = healthLines(health);
  if (lines.length) {
    const body = api.addTopPanel("warnings", text(words, "warnings", "Warnings"), {});
    const list = make("ul", "exl-warnings");
    for (const l of lines) {
      const li = make("li"); rich(li, l.text);
      if (l.todo) rich(li.appendChild(make("span", "todo")), l.todo);
      list.append(li);
    }
    body.append(list);
  }
  function healthLines(h) {
    const out = [], H = help.health || {};
    if (!h || h.available === false || typeof h !== "object") return out;
    const utc = iso => { const t = typeof iso === "string" ? iso.replace("T", " ").slice(0, 16) : ""; return t ? `${t} UTC` : ""; };
    const d = h.discover;
    if (d && typeof d === "object") {
      if (!d.lastUtc) out.push({ text: text(H, "discoverNone") });
      else if (d.stale) out.push({ text: fill(text(H, "discoverOld"), { n: d.ageDays, date: String(d.lastUtc).slice(0, 10) }) });
      const unknown = asArray(d.unknown);
      if (unknown.length) out.push({ text: fill(text(H, "discoverUnknown"), { n: unknown.length, list: unknown.slice(0, 8).join(", ") + (unknown.length > 8 ? ` +${unknown.length - 8}` : "") }) });
    }
    for (const t of asArray(h.tasks)) {
      const v = { task: t.name, time: utc(t.lastRunUtc), next: utc(t.nextRunUtc), hex: t.lastResultHex, account: t.account || "" };
      const clean = value => v.account ? value : value.replace(/\s*\(\{account\}\)/g, "");
      const pick = (entry, extra) => { const e = entry || {}; out.push({ text: fill(clean(text(e, "text")), { ...v, ...extra }), todo: fill(text(e, "todo"), { ...v, ...extra }) }); };
      const code = String(t.lastResultHex || "").toLowerCase(), codes = H.taskCodes || {};
      if (t.exists === false) { if (t.state === "Warn" || t.state === "Fail") pick(H.taskMissingCollector); continue; }
      if (t.enabled === false) { pick(H.taskDisabled); continue; }
      if (code && codes[code]) pick(codes[code]);
      else if (t.lastResult === 1) pick(H.taskFailed);
      else if (t.lastResult === 2) pick(H.taskWarnings);
      else if (t.state === "Fail" && code && code !== "0x0") pick(H.taskOtherCode);
      else if (!t.lastRunUtc && t.state !== "Ok") pick(H.taskNeverRan);
      else if (t.missedRuns > 0 && t.lastRunUtc && h.checkedUtc) {
        const hours = Math.floor((Date.parse(h.checkedUtc) - Date.parse(t.lastRunUtc)) / 3600000);
        if (Number.isFinite(hours) && hours > 0) pick(H.taskMissed, { h: hours });
      }
    }
    return out.filter(l => l.text);
  }

  // ---- Captions: one sentence, then "More" -----------------------------------------------------------------
  const firstSentence = full => { const m = /^[\s\S]*?[.!?](?=\s+[A-Z(]|$)/.exec(full); return m ? m[0] : full; };
  for (const id of ["sessions", "issues", "users", "operations", "authentication", "messages", "smtpclients", "smtpdestinations"]) {
    if (!api.meta.datasets || !api.meta.datasets[id]) continue;
    // The caption is the description of the table, then a note on the rows that are loaded (note, given by the page): only the description is shortened.
    api.onCaption(id, (node, note) => {
      const whole = node.textContent; if (!whole) return;
      const full = note && whole.endsWith(note) ? whole.slice(0, whole.length - note.length) : whole;
      const spec = (help.captions || {})[id] || {}, short = text(spec, "short") || firstSentence(full), more = text(spec, "more") || full;
      node.replaceChildren();
      if (short.length >= more.length - 1) { node.append(decorate(more)); if (note) node.append(doc.createTextNode(note)); return; }
      const span = make("span"), button = make("button", "exl-more", text(words, "more", "More"));
      let expanded = false;
      button.type = "button"; button.setAttribute("aria-expanded", "false");
      span.append(decorate(short));
      button.addEventListener("click", () => {
        expanded = !expanded; span.replaceChildren(decorate(expanded ? more : short));
        button.textContent = expanded ? text(words, "less", "Less") : text(words, "more", "More"); button.setAttribute("aria-expanded", String(expanded));
      });
      node.append(span, doc.createTextNode(" "), button);
      if (note) node.append(doc.createTextNode(note));
    });
  }

  // ---- Tooltips on column heads and filter labels (the same definitions) ------------------------------------
  function markHeads() {
    const head = api.el("grid-head"); if (!head) return;
    for (const d of head.children) {
      if (d.dataset.exlTerm) continue;
      const term = byPhrase.get(d.textContent.trim().toLowerCase());
      d.dataset.exlTerm = term ? term.id : "-";
      if (term) { d.classList.add("exl-has-term"); d.title = d.title ? `${term.definition}\n${d.title}` : term.definition; }
    }
  }
  function markFilters() {
    const box = api.el("filters"); if (!box) return;
    for (const label of box.children) {
      if (label.tagName !== "LABEL" || label.dataset.exlTerm) continue;
      const first = label.firstChild, term = first && first.nodeType === 3 ? byPhrase.get(first.textContent.trim().toLowerCase()) : null;
      label.dataset.exlTerm = term ? term.id : "-";
      if (term) { label.classList.add("exl-has-term"); label.title = term.definition; }
    }
  }
  if (terms.length) {
    for (const [id, fn] of [["grid-head", markHeads], ["filters", markFilters]]) {
      const node = api.el(id); if (!node) continue;
      new MutationObserver(fn).observe(node, { childList: true }); fn();
    }
  }

  // ---- Empty states -----------------------------------------------------------------------------------------
  const FAMILY = { sessions: "ClientAccess", issues: "ClientAccess", users: "ClientAccess", operations: "ClientAccess", authentication: "ClientAccess", clients: "ClientAccess", messages: "Mail", smtpclients: "Mail", smtpdestinations: "Mail", smtp: "Mail" };
  const tabTitle = () => { const b = api.el("tabs") && api.el("tabs").querySelector("button.active"); const n = b && b.firstChild; return n && n.nodeType === 3 ? n.textContent.trim() : ""; };
  const lowerFirst = s => s.length > 1 && s[1] === s[1].toLowerCase() ? s[0].toLowerCase() + s.slice(1) : s;
  function activeFilters() {
    const found = [], box = api.el("filters"), row = api.el("grid-filter");
    if (box) for (const label of box.querySelectorAll("label")) {
      const first = label.firstChild, name = first && first.nodeType === 3 ? first.textContent.trim() : "";
      const input = label.querySelector("input"), button = label.querySelector("button.multi-button.active");
      if (input && input.value.trim()) found.push(`${name}: ${input.value.trim()}`);
      else if (button) found.push(`${name}: ${button.textContent.trim()}`);
    }
    if (row) for (const input of row.querySelectorAll("input")) if (input.value.trim()) found.push(`${(input.getAttribute("aria-label") || "").replace(/^Filter /, "")}: ${input.value.trim()}`);
    return found;
  }
  function serversWithout(set) {
    const family = FAMILY[set], all = [...new Set(coverage.map(c => c.server))];
    const missing = all.filter(s => !coverage.some(c => c.server === s && c.family === family && asArray(c.days).some(Boolean)));
    const list = missing.length ? missing : all.length ? all : asArray(api.meta.configuredServers);
    return list.length > 6 ? `${list.slice(0, 6).join(", ")} +${list.length - 6}` : list.join(", ");
  }
  api.onEmptyState(ctx => {
    const E = help.emptyStates || {};
    if (!ctx.set) return null;
    if (ctx.rows === 0 && FAMILY[ctx.set] && text(E, "notCollected")) return rich(make("span"), fill(E.notCollected, { tab: tabTitle(), server: serversWithout(ctx.set) }));
    if (ctx.filtered && text(E, "filters")) {
      const values = { rows: lowerFirst(tabTitle()), filters: activeFilters().join(", "), n: ready ? onb.detailDays : null, date: String(api.meta.periodStart || "").slice(0, 10) };
      return make("span", null, fill(ready && onb.detailDays ? E.filters : text(E, "filtersNoRetention", E.filters), values));
    }
    return null;
  });

  // ---- Chronology markers in the details --------------------------------------------------------------------
  const CHR = help.chronology || {};
  const column = (set, name) => { const d = api.meta.datasets && api.meta.datasets[set]; return d ? d.columns.findIndex(c => c.name === name) : -1; };
  const patterns = [];
  for (const p of asArray(api.meta.longRunningPatterns).concat(ready ? asArray(onb.longRunningPatterns) : [])) { try { patterns.push(new RegExp(String(p), "i")); } catch { } }
  api.onDetail("sessions", (row, body, ctx) => {
    ctx.after((r, b) => {
      const iStart = column("sessions", "Start"), iEnd = column("sessions", "End"), iIp = column("sessions", "Client IP"), iRequests = column("sessions", "Requests");
      if (text(CHR, "sessionStarted") && iStart >= 0 && r[iStart] != null) {
        b.prepend(make("p", "exl-note", fill(CHR.sessionStarted, { start: minutes(r[iStart]), end: iEnd >= 0 && r[iEnd] != null ? minutes(r[iEnd]) : "", address: iIp >= 0 ? r[iIp] || "?" : "?", n: iRequests >= 0 ? api.number(r[iRequests]) : "" })));
      }
      const iTimeline = column("sessions", "Timeline"), iProtocol = column("sessions", "Protocol");
      const steps = iTimeline >= 0 ? asArray(r[iTimeline]) : [], items = b.querySelectorAll("ul.timeline > li");
      if (!patterns.length || !text(CHR, "longRunning") || items.length !== steps.length) return;
      steps.forEach((s, k) => {
        if (!patterns.some(rx => rx.test(`${iProtocol >= 0 ? r[iProtocol] : ""}|${s[2] || ""}|${s[1] || ""}`))) return;
        const what = items[k].querySelector(".what"); if (!what) return;
        const tag = make("span", "pill", CHR.longRunning); tag.title = text(CHR, "longRunningHelp"); tag.style.marginLeft = "8px"; what.append(tag);
      });
    });
    return false;
  });
  api.onDetail("users", (row, body, ctx) => {
    ctx.after((r, b) => {
      const tables = [...b.querySelectorAll("table.mini")].filter(t => { const h = t.querySelector("th"); return h && h.textContent === "Start"; });
      for (const table of tables) {
        // The device module draws the separators of a table it decorated.
        if (table.dataset.dx) continue;
        const rows = [...table.querySelectorAll("tr")].slice(1), days = rows.map(tr => (tr.firstChild ? tr.firstChild.textContent : "").slice(0, 10));
        const known = days.filter(d => /^\d{4}-\d{2}-\d{2}$/.test(d)).sort();
        if (!known.length) continue;
        const oldest = known[0], newest = known[known.length - 1], width = rows[0].children.length;
        let previous = null;
        rows.forEach((tr, k) => {
          if (!/^\d{4}-\d{2}-\d{2}$/.test(days[k]) || days[k] === previous) return;
          previous = days[k];
          let label = days[k];
          if (days[k] === oldest && text(CHR, "firstActivity")) label += ` - ${CHR.firstActivity}`;
          else if (days[k] === newest && text(CHR, "lastActivity")) label += ` - ${CHR.lastActivity}`;
          const sep = make("tr", "exl-day"), td = make("td", null, label); td.colSpan = width; sep.append(td); tr.before(sep);
        });
      }
    });
    return false;
  });
  api.onDetail("servers", (row, body, ctx) => {
    ctx.after((r, b) => {
      const iName = column("servers", "Server"), iVerdict = column("servers", "Verdict");
      if (iVerdict < 0 || r[iVerdict] !== "No real usage" || !text(help.emptyStates, "noRealUsage")) return;
      const mine = coverage.filter(c => String(c.server).toLowerCase() === String(r[iName]).toLowerCase());
      const client = mine.find(c => c.family === "ClientAccess") || {}, mail = mine.find(c => c.family === "Mail") || {};
      const parts = fill(help.emptyStates.noRealUsage, { server: r[iName], n: api.number(client.lines || 0), m: api.number(mail.lines || 0) }).split(/(?<=\.) /);
      // The clauses that the lines read do not support are left out: "all of them were probes" needs lines read and none kept.
      const kept = [parts[0]];
      if (parts.length === 4) { if (client.lines > 0 && client.kept === 0) kept.push(parts[1]); if (mail.lines > 0 && mail.kept === 0) kept.push(parts[2]); kept.push(parts[3]); } else kept.push(...parts.slice(1));
      b.prepend(make("p", "exl-note", kept.join(" ")));
    });
    return false;
  });
} });
