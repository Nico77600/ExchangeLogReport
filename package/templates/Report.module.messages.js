// Page module "messages": the final result of a message in the list (a pill and a sentence), and the detail of a message as one block per server in
// travel order, one plain sentence per step, the technical details one click away. The sentences are composed when the message is opened, from the
// compact data of its detail (Report.module.chronology.js). It registers itself in the core script, which calls init(api) once with the page api
// (see ReportBuilder.TemplateModules). Every value drawn comes from the logs and is set with textContent.
(__exl.modules = __exl.modules || []).push({ name: "messages", init(api) {
  const SET = "messages";
  // The families of the result (the numbers of the vocabulary are fixed once released) and the code of each result.
  const FAMILIES = {
    1: { label: "Delivered", glyph: "\u2713", tone: "ok" },
    2: { label: "Sent to next hop", glyph: "\u2197", tone: "out" },
    3: { label: "No later event", glyph: "?", tone: "unk" },
    4: { label: "Pending", glyph: "\u2026", tone: "wait" },
    5: { label: "Not delivered", glyph: "\u00d7", tone: "bad" },
    6: { label: "Not sent, by design", glyph: "\u2013", tone: "des" },
    7: { label: "Refused (SMTP)", glyph: "\u00d7", tone: "bad" }
  };
  const EDGE_CODE = 210;
  const CODES = {
    unknown: 0, deliveredtomailbox: 100, duplicateignored: 101, nexthop: 200, nexthopoutside: 201, nexthopexchangeonline: 202, nexthopedge: 210,
    collectedservernoevent: 300, receivednolaterevent: 301, delayedinqueue: 400, awaitingmoderation: 401, inprogress: 402,
    rejectedbytransportrule: 500, rejectedbydestination: 501, recipientnotfound: 502, mailboxfull: 503, notallowed: 504, expired: 505, moderatorrejected: 506,
    moderationexpired: 507, deletedbyruleoragent: 508, poison: 509, couldnotbedelivered: 599, suppressedbydesign: 600,
    smtprejected: 700, smtpretryasked: 701, smtpnotcompleted: 702, listexpanded: 800, addressresolved: 801, redirected: 802
  };
  const FAMILY_NAMES = {
    delivered: 1, senttonexthop: 2, endnotvisible: 3, nolaterevent: 3, pending: 4, notdelivered: 5, notsentbydesign: 6, refusedatthedoor: 7, refusedsmtp: 7, notarecipient: 8
  };
  const MARKS = { 1: "SeveralSendings", 2: "DifferentMessages", 4: "NotSure", 8: "ContradictoryEvents", 16: "CutInStorage" };
  const norm = s => String(s == null ? "" : s).toLowerCase().replace(/[^a-z0-9]/g, "");
  const reasons = api.reasons || {};
  const markTexts = (reasons.results && reasons.results.marks) || {};
  const kinds = (reasons.results && reasons.results.reportKinds) || {};
  const pills = (reasons.results && reasons.results.pills) || {};
  const details = (reasons.results && reasons.results.details) || {};
  // The pill of a code is the word of the reasons file; a code it does not name keeps the word of its family.
  const labelOf = (code, info) => (code !== null && pills[String(code)]) || (code === EDGE_CODE ? "Sent to Edge" : info.label);
  // The sentence of a code that has no variable part, which a recipient result leaves out: the one of the reasons file without its optional parts.
  const standardSentence = code => {
    const text = code !== null ? details[String(code)] : null;
    return text == null ? "" : String(text).replace(/\[[^\]]*\]/g, "").replace(/\{\w+\}/g, "").replace(/\s+/g, " ").trim();
  };
  const fill = (text, values) => String(text || "").replace(/\{(\w+)\}/g, (all, name) => (values && values[name] != null ? String(values[name]) : ""));

  api.css(`
    .msg-pill { display: inline-flex; align-items: center; gap: 6px; padding: 1px 10px 1px 7px; border-radius: 999px; font-size: 12.5px; white-space: nowrap; background: var(--cp-neutral-soft); color: var(--cp-text); vertical-align: baseline; }
    .msg-pill .msg-glyph { font-weight: 700; }
    .msg-pill.ok, .msg-pill.out { background: var(--cp-success-soft); color: var(--cp-success); }
    .msg-pill.unk { background: var(--cp-neutral-soft); color: var(--cp-text); }
    .msg-pill.wait { background: var(--cp-warning-soft); color: var(--cp-warning); }
    .msg-pill.bad { background: var(--cp-danger-soft); color: var(--cp-danger); }
    .msg-pill.des { background: var(--cp-neutral-soft); color: var(--cp-text-muted); }
    .msg-sentence { margin-left: 6px; }
    .msg-doubt { margin-left: 6px; display: inline-block; min-width: 16px; text-align: center; border-radius: 999px; border: 1px solid var(--cp-warning); color: var(--cp-warning); font-size: 11px; font-weight: 700; line-height: 14px; }
    .msg-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 12px; flex-wrap: wrap; }
    .msg-head p { margin: 4px 0 0; }
    .msg-head button.on { border-color: var(--cp-accent); color: var(--cp-accent); }
    .msg-chrono h3 { margin: 16px 0 6px; }
    .msg-chrono .msg-note { margin: 0; color: var(--cp-text-muted); font-size: 12.5px; }
    .msg-sending { margin: 14px 0 0; padding: 6px 10px; border-radius: 8px; background: var(--cp-surface-soft); border: 1px solid var(--cp-border); font-size: 13px; font-weight: 600; }
    .msg-hop { border: 1px solid var(--cp-border); border-radius: 12px; margin: 10px 0; overflow: hidden; }
    .msg-hop.dashed { border-style: dashed; }
    .msg-hop-head { background: var(--cp-surface-soft); padding: 7px 14px; font-weight: 600; overflow-wrap: anywhere; }
    .msg-ev { display: grid; grid-template-columns: 92px 22px minmax(0, 1fr); gap: 0 8px; padding: 8px 14px; border-top: 1px solid var(--cp-border); align-items: start; }
    .msg-ev time { color: var(--cp-text-muted); font-variant-numeric: tabular-nums; font-size: 12.5px; padding-top: 1px; }
    .msg-ev .mark { width: 18px; height: 18px; border-radius: 50%; border: 2px solid var(--cp-border-strong); display: inline-flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 700; margin-top: 1px; }
    .msg-ev .mark.done { border-color: var(--cp-success); color: var(--cp-success); }
    .msg-ev .mark.problem { border-color: var(--cp-danger); color: var(--cp-danger); }
    .msg-ev .mark.waiting { border-color: var(--cp-warning); color: var(--cp-warning); }
    .msg-ev .mark.unknown { border-style: dashed; }
    .msg-ev p { margin: 0; overflow-wrap: anywhere; }
    .msg-ev .why { color: var(--cp-text-muted); font-size: 12.5px; }
    .msg-ev.fold { display: none; }
    .msg-ev .tech { display: none; font: 11.5px/1.5 Consolas, monospace; color: var(--cp-text-soft); margin-top: 3px; overflow-wrap: anywhere; }
    .msg-chrono.show-tech .msg-ev .tech { display: block; }
    .msg-chrono.show-tech .msg-ev.fold { display: grid; }
    .msg-chrono.show-tech .msg-ev.fold .mark { border-style: dotted; }
    .msg-fan { margin: 4px 0 0; padding: 6px 10px; border-left: 3px solid var(--cp-link); background: var(--cp-surface-soft); border-radius: 0 8px 8px 0; font-size: 12.5px; overflow-wrap: anywhere; }
    .msg-fan button { margin-left: 8px; }
    .msg-members { margin: 6px 0 0; padding-left: 18px; max-height: 220px; overflow: auto; font-size: 12.5px; }
    .msg-banner { border: 1px solid var(--cp-warning); background: var(--cp-warning-soft); border-radius: 12px; padding: 10px 14px; margin: 8px 0; overflow-wrap: anywhere; }
    .msg-kv { display: grid; grid-template-columns: 170px minmax(0, 1fr); gap: 3px 12px; font-size: 13px; }
    .msg-kv dt { color: var(--cp-text-muted); }
    .msg-kv dd { margin: 0; overflow-wrap: break-word; }
    .msg-table { width: 100%; border-collapse: collapse; font-size: 13px; }
    .msg-table th, .msg-table td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--cp-border); vertical-align: top; overflow-wrap: break-word; word-break: normal; }
    .msg-table td.msg-when { white-space: nowrap; }
    .msg-chrono .msg-tech-only { display: none; }
    .msg-chrono.show-tech .msg-tech-only { display: block; }
    .msg-legacy > summary { cursor: pointer; margin: 14px 0 6px; font-weight: 600; }
  `);

  // ---- The result of a message: family, code and pill ------------------------------------------------------------------------------------------
  const indexOf = name => { const d = api.meta.datasets && api.meta.datasets[SET]; return d ? d.columns.findIndex(c => c.name === name) : -1; };
  const cell = (row, name) => { const k = indexOf(name); return k >= 0 && Array.isArray(row) ? row[k] : undefined; };
  function codeOf(value) {
    if (value == null || value === "") return null;
    if (typeof value === "number" && Number.isFinite(value)) return value;
    const text = String(value).trim();
    if (/^\d+$/.test(text)) return Number(text);
    const known = CODES[norm(text)];
    return known === undefined ? null : known;
  }
  function resultOf(row) {
    let code = codeOf(cell(row, "Result code")), family = code !== null && code > 0 ? Math.floor(code / 100) : null;
    if (family === null) { const f = FAMILY_NAMES[norm(cell(row, "Family"))]; family = f === undefined ? null : f; }
    if (family === null) return null;
    const info = FAMILIES[family];
    if (!info) return null;
    return { family, code, label: labelOf(code, info), info };
  }
  function pillNode(result) {
    const pill = api.make("span", `msg-pill ${result.info.tone}`), glyph = api.make("span", "msg-glyph", result.info.glyph);
    glyph.setAttribute("aria-hidden", "true");
    pill.append(glyph, api.make("span", "msg-label", result.label));
    return pill;
  }
  function marksOf(value) {
    const found = [];
    if (typeof value === "number") { for (const bit of Object.keys(MARKS)) if (value & Number(bit)) found.push(MARKS[bit]); }
    else if (typeof value === "string") for (const part of value.split(/[,;\s]+/)) { const n = norm(part); for (const name of Object.values(MARKS)) if (norm(name) === n) found.push(name); }
    else if (Array.isArray(value)) for (const part of value) { const n = norm(part); for (const name of Object.values(MARKS)) if (norm(name) === n) found.push(name); }
    return found;
  }

  api.columns(SET, { after: "First event", names: ["Result", "Sendings", "Marks"] });
  api.onColumn(SET, "Result", (value, row) => {
    const result = resultOf(row);
    if (!result) return null;
    const box = api.make("span");
    box.append(pillNode(result));
    const own = cell(row, "Result"), sentence = own != null && own !== "" ? own : value;
    if (sentence != null && sentence !== "" && String(sentence) !== result.label) box.append(api.make("span", "msg-sentence", String(sentence)));
    const doubts = marksOf(cell(row, "Marks"));
    if (doubts.length) {
      const chip = api.make("span", "msg-doubt", "!");
      const texts = doubts.map(id => fill(markTexts[id], { n: cell(row, "Sendings"), recipient: "" })).filter(Boolean);
      if (texts.length) chip.title = texts.join(" ");
      chip.setAttribute("role", "img"); chip.setAttribute("aria-label", texts.length ? texts.join(" ") : "Doubt");
      box.append(chip);
    }
    return box;
  });

  // ---- The detail of a message ----------------------------------------------------------------------------------------------------------------
  const parse = value => {
    if (value == null || value === "") return null;
    if (typeof value === "object") return value;
    try { return JSON.parse(String(value)); } catch { return null; }
  };
  const clockOf = (t, ms) => {
    if (t == null) return "";
    const text = api.stamp(t).slice(11);
    return ms == null ? text : `${text}.${String(ms).padStart(3, "0")}`;
  };
  const MARK_GLYPH = { done: "\u2713", problem: "\u00d7", waiting: "\u2026", unknown: "?" };

  function membersNode(step) {
    const members = step.members;
    const box = api.make("div", "msg-fan"), list = api.make("ul", "msg-members");
    list.hidden = true;
    const button = api.make("button", null, "show them"); button.type = "button"; button.setAttribute("aria-expanded", "false");
    button.addEventListener("click", () => {
      list.hidden = !list.hidden; button.setAttribute("aria-expanded", String(!list.hidden)); button.textContent = list.hidden ? "show them" : "hide them";
    });
    for (const m of members.list || []) list.append(api.make("li", null, String(m)));
    if (members.total > (members.list || []).length) list.append(api.make("li", "msg-note", `(+${api.number(members.total - members.list.length)})`));
    box.append(button);
    return { box, list };
  }

  function stepNode(step) {
    const row = api.make("div", `msg-ev${step.fold ? " fold" : ""}`);
    row.append(api.make("time", null, clockOf(step.time, step.ms)));
    row.append(api.make("span", `mark ${MARK_GLYPH[step.mark] ? step.mark : "unknown"}`, MARK_GLYPH[step.mark] || "?"));
    const text = api.make("div");
    if (step.text) { const p = api.make("p", null, step.text); p.title = step.hover || step.text; text.append(p); }
    if (step.sub) {
      if (step.members && step.members.list) {
        const { box, list } = membersNode(step);
        box.prepend(document.createTextNode(step.sub));
        text.append(box, list);
      } else text.append(api.make("p", "why", step.sub));
    }
    const tech = api.make("div", "tech");
    for (const t of step.tech || []) tech.append(api.make("div", null, [t.event, t.source].filter(Boolean).join(" ") + (t.detail ? ` | ${t.detail}` : "") + (t.id ? ` | internal-message-id ${t.id}` : "")));
    if (step.techTotal > (step.tech || []).length) tech.append(api.make("div", null, `(+${api.number(step.techTotal - step.tech.length)})`));
    if ((step.tech || []).length || step.techTotal) text.append(tech);
    row.append(text);
    return row;
  }

  function chronologyNode(chrono, onTech) {
    const box = api.make("div");
    const several = (chrono.sendings || []).length > 1;
    for (const sending of chrono.sendings || []) {
      if (several) box.append(api.make("div", "msg-sending", `Sending ${sending.n}${sending.start != null ? ` \u2014 ${api.stamp(sending.start)}` : ""}`));
      let number = 0;
      for (const block of sending.blocks || []) {
        const hop = api.make("section", `msg-hop${block.kind === "server" ? "" : " dashed"}`);
        const head = api.make("div", "msg-hop-head", `${block.kind === "server" ? `${++number}. ` : ""}${block.header || block.server || ""}`);
        head.title = block.hover || block.header || "";
        hop.append(head);
        for (const step of block.steps || []) hop.append(stepNode(step));
        box.append(hop);
      }
    }
    return box;
  }

  // The chronology of a message from the data of its detail (composed by the chronology module).
  function chronologyOf(data) {
    // A chronology that is already composed is drawn as it is.
    if (Array.isArray(data.sendings)) return data;
    return __exl.chronology ? __exl.chronology.of(data) : null;
  }

  function banners(chrono, row) {
    const box = api.make("div");
    for (const mark of chrono.marks || []) {
      if (!mark || !mark.text) continue;
      const b = api.make("div", "msg-banner", mark.text); b.setAttribute("role", "note"); box.append(b);
    }
    for (const report of chrono.reports || []) {
      if (!report || !report.identity) continue;
      const kind = kinds[report.kind] || "";
      const text = report.direction === "received" ? fill(markTexts.ReportOnOriginal, { kind }) : kind ? fill(markTexts.ReportOnReport, { kind: kind.charAt(0).toUpperCase() + kind.slice(1), identity: report.identity }) : "";
      if (!text) continue;
      const b = api.make("div", "msg-banner", text); b.setAttribute("role", "note");
      const open = api.make("button", null, markTexts.OpenIt || "Open it."); open.type = "button"; open.style.marginLeft = "8px";
      open.addEventListener("click", () => { try { const dialog = open.closest("dialog"); if (dialog && dialog.open) dialog.close(); } catch { } api.openTab(SET, report.identity); });
      b.append(open);
      box.append(b);
    }
    return box;
  }

  // Recipient results of the result model: one object per recipient with address, code, and when they apply detail, when, where, memberOf. A detail
  // that is the standard sentence of the code is not repeated for every recipient: the sentence comes from the reasons file.
  function recipientsTable(value) {
    const list = parse(value);
    if (!Array.isArray(list) || !list.length) return null;
    const items = list.map(x => Array.isArray(x) ? { address: x[0], code: x[1], detail: x[2], when: x[3], where: x[4] } : x).filter(x => x && typeof x === "object" && !x.memberOf);
    if (!items.length) return null;
    const hasWhen = items.some(x => x.when), hasWhere = items.some(x => x.where);
    const table = api.make("table", "msg-table"), head = api.make("tr");
    for (const h of ["Recipient", "Final result", hasWhen ? "When" : null, hasWhere ? "Where the proof is" : null]) if (h) head.append(api.make("th", null, h));
    table.append(head);
    for (const x of items.slice(0, 200)) {
      const tr = api.make("tr");
      const who = api.make("td", null, String(x.address || ""));
      const result = api.make("td");
      const code = codeOf(x.code), family = code !== null && code > 0 ? Math.floor(code / 100) : FAMILY_NAMES[norm(x.family)];
      const info = FAMILIES[family], sentence = String(x.detail != null && x.detail !== "" ? x.detail : standardSentence(code));
      if (info) result.append(pillNode({ info, label: labelOf(code, info) }), api.make("span", "msg-sentence", sentence));
      else result.append(document.createTextNode(sentence));
      tr.append(who, result);
      if (hasWhen) tr.append(api.make("td", "msg-when", x.when == null ? "" : typeof x.when === "number" ? api.stamp(x.when).slice(11) : String(x.when)));
      if (hasWhere) tr.append(api.make("td", null, String(x.where || "")));
      table.append(tr);
    }
    const wrap = api.make("div");
    wrap.append(table);
    if (items.length > 200) wrap.append(api.make("p", "msg-note", `(+${api.number(items.length - 200)})`));
    return wrap;
  }

  // The mail refused during the SMTP conversation has no Message-ID, no tracking event and no chronology data: its detail is drawn in the same layout from
  // the cells of its row (the server, the answer, the recipients), as one block with one step.
  // The result of mail refused during the conversation when the row carries none: from the word of its status.
  const SMTP_STATUS = { rejectedsmtp: 700, deferredsmtp: 701, notcompletedsmtp: 702 };
  function refusedResultOf(row) {
    if (cell(row, "Message ID")) return null;
    const code = SMTP_STATUS[norm(cell(row, "Status (3.1)") || cell(row, "Status"))];
    if (code === undefined) return null;
    const info = FAMILIES[7];
    return { family: 7, code, label: labelOf(code, info), info };
  }
  // The sentence of a code with the answer of the server, from the first step of the route when the row has no sentence of its own: the optional parts
  // of the sentence that have no value are left out.
  function sentenceFor(row, code) {
    const template = code !== null ? details[String(code)] : null;
    if (template == null) return "";
    const route = Array.isArray(cell(row, "Route")) ? cell(row, "Route") : [], logged = String((route[0] || [])[4] || "");
    const answer = /\| (\d{3} [^|]*)$/.exec(logged);
    const values = { text: answer ? answer[1].trim() : "" };
    return String(template).replace(/\[([^\]]*)\]/g, (all, inner) => /\{(\w+)\}/.test(inner) && !values[/\{(\w+)\}/.exec(inner)[1]] ? "" : inner)
      .replace(/\{(\w+)\}/g, (all, name) => values[name] || "").replace(/ Answer of the server: ""\./, "").replace(/\s+/g, " ").trim();
  }
  const sentenceOf = (row, result) => {
    const own = cell(row, "Result");
    return own != null && own !== "" ? String(own) : (result && (sentenceFor(row, result.code) || result.label)) || "";
  };
  function refusedChronology(row, result) {
    if (!result || result.family !== 7) return null;
    const route = Array.isArray(cell(row, "Route")) ? cell(row, "Route") : [], first = route[0] || [];
    const server = String(first[1] || cell(row, "Servers") || ""), logged = String(first[4] || "");
    const helo = /HELO ([^ |]+)/.exec(logged), remote = /remote ([^ :|]+)/.exec(logged), origin = helo ? helo[1] : remote ? remote[1] : "";
    const when = cell(row, "First event"), sender = cell(row, "Sender"), n = Number(cell(row, "Recipient count")) || 0;
    const header = `${server || "The server"} answered an SMTP conversation${when != null ? ` — ${api.stamp(when).slice(11)}` : ""}${origin ? `, from ${origin}` : ""}`;
    const sub = [sender ? `Mail from ${sender}` : "", n ? `for ${n} ${n === 1 ? "recipient" : "recipients"}` : ""].filter(Boolean).join(" ");
    const step = {
      time: when, mark: result.code === 701 ? "waiting" : "problem", text: sentenceOf(row, result), sub: sub ? `${sub}.` : "",
      tech: route.map(s => ({ event: String(s[3] || ""), source: String(s[2] || ""), detail: String(s[4] || "") }))
    };
    return { sendings: [{ n: 1, start: when, blocks: [{ kind: "server", header, hover: header, steps: [step] }] }], marks: [], reports: [] };
  }
  // The recipients of mail refused during the conversation: the addresses of the row, each with the result of the mail.
  function refusedRecipients(row, result) {
    const list = cell(row, "Recipients");
    if (!Array.isArray(list)) return [];
    const sentence = sentenceOf(row, result);
    return list.map(p => ({ address: String(p).replace(/ \([^()]*\)$/, ""), code: result.code, detail: sentence }));
  }

  api.onDetail(SET, (row, body, context) => {
    const result = resultOf(row) || refusedResultOf(row);
    const data = parse(cell(row, "Chronology"));
    const chrono = data ? chronologyOf(data) : refusedChronology(row, result);
    if (!chrono || !Array.isArray(chrono.sendings) || !chrono.sendings.length) return false;
    const refused = !data;
    const root = api.make("div", "msg-chrono");
    let tech = api.recall("tech") === true;
    const apply = button => { root.classList.toggle("show-tech", tech); button.textContent = tech ? "Hide technical details" : "Show technical details"; button.classList.toggle("on", tech); button.setAttribute("aria-pressed", String(tech)); };
    const kv = rows => {
      const dl = api.make("dl", "msg-kv");
      for (const [k, v] of rows) { if (v == null || v === "") continue; dl.append(api.make("dt", null, k), api.make("dd", null, String(v))); }
      return dl;
    };

    const head = api.make("div", "msg-head"), lead = api.make("div");
    lead.append(api.make("span", "muted small", "Message"));
    const facts = api.make("p");
    const sender = cell(row, "Sender"), first = cell(row, "First event"), size = cell(row, "Size (KB)");
    const line = [sender ? `From ${sender}` : null, first != null ? api.stamp(first) : null, size != null && size !== "" ? `${api.number(size)} KB` : null].filter(x => x != null).join(", ");
    if (line) facts.append(document.createTextNode(`${line}. `));
    const headline = sentenceOf(row, result);
    if (result) facts.append(pillNode(result), document.createTextNode(" "));
    if (headline) facts.append(document.createTextNode(headline));
    lead.append(facts);
    if (chrono.above) lead.append(api.make("p", "msg-note", chrono.above));
    const button = api.make("button", null, "Show technical details"); button.type = "button";
    button.addEventListener("click", () => { tech = !tech; api.remember("tech", tech); apply(button); });
    head.append(lead, button);
    root.append(head);

    const table = recipientsTable(refused ? refusedRecipients(row, result) : cell(row, "Recipient results"));
    if (table) { root.append(api.make("h3", null, "Final result for each recipient"), table); }
    const around = api.make("div"); around.dataset.around = "message"; root.append(around);

    root.append(api.make("h3", null, "What happened, step by step"));
    root.append(api.make("p", "msg-note", "Grouped by server, in the order the message travelled. Times are those of the server logs."));
    root.append(chronologyNode(chrono));

    const banner = banners(chrono, row);
    const messageId = cell(row, "Message ID");
    root.append(api.make("h3", null, messageId ? "Is it one message? (identity)" : "Identity"));
    root.append(kv([
      ["Message-ID", messageId || "none: this mail was refused before it had one"],
      ["Sendings", messageId ? chrono.sendings.length : ""], ["Seen on", cell(row, "Servers")], ["Direction", cell(row, "Direction")]
    ]));
    if (banner.childNodes.length) root.append(banner);

    // What only a person who checks the logs needs: the cells of the earlier rules and of the result model, shown on request.
    const counts = [cell(row, "Recipient count"), cell(row, "Delivered"), cell(row, "Failed")];
    const technical = api.make("div", "msg-tech-only");
    technical.append(api.make("h3", null, "Technical details"), kv([
      ["Result code", cell(row, "Result code") != null ? cell(row, "Result code") : result && result.code], ["Family", cell(row, "Family") || (result && result.info.label)], ["Status (3.1)", cell(row, "Status (3.1)") || (!data ? cell(row, "Status") : "")],
      ["Counts of the earlier rules", counts[0] == null ? "" : `${api.number(counts[0])} ${Number(counts[0]) === 1 ? "recipient" : "recipients"}, ${api.number(counts[1] || 0)} delivered, ${api.number(counts[2] || 0)} failed`],
      ["Events", cell(row, "Events")], ["SMTP sessions", cell(row, "SMTP sessions")], ["Last event", cell(row, "Last event") != null ? api.stamp(cell(row, "Last event")) : ""], ["Duration", cell(row, "Duration")]
    ]));
    root.append(technical);
    apply(button);
    body.append(root);
    if (refused && !cell(row, "Subject")) context.setTitle(`${sender || "Unknown sender"} - refused during SMTP`);

    // The standard facts and the transcripts follow; the route as logged is folded. What this module drew already is not shown again: the field list,
    // the cells it draws itself, the plain list of the recipients.
    context.after((r, host) => {
      const nodes = Array.from(host.children);
      const start = nodes.indexOf(root);
      for (let i = start + 1; i < nodes.length; i++) {
        const n = nodes[i];
        if (n.tagName === "DL" && !n.classList.contains("msg-kv")) { n.remove(); continue; }
        if (n.tagName !== "H3") continue;
        const title = n.textContent || "";
        if (/^(Chronology|Recipient results|Status \(3\.1\)|Status|Family|Result|Marks|Report of|Reported by)$/.test(title)) {
          const next = n.nextElementSibling;
          n.remove();
          if (next && next.tagName !== "H3") next.remove();
        } else if (/^Route \(/.test(title)) {
          const details = api.make("details", "msg-legacy"), summary = api.make("summary", null, "Route as logged");
          details.append(summary);
          let next = n.nextElementSibling;
          n.remove();
          while (next && next.tagName !== "H3") { const after = next.nextElementSibling; details.append(next); next = after; }
          host.insertBefore(details, next);
        } else if (table && /^\d+ recipients?/.test(title)) {
          let next = n.nextElementSibling;
          n.remove();
          while (next && next.tagName !== "H3") { const after = next.nextElementSibling; next.remove(); next = after; }
        }
      }
    });
    return false;
  });
} });
