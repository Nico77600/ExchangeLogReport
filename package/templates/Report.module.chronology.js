// Page module "chronology": the plain-language chronology of a message, composed in the browser when the message is opened. The engine writes only the
// compact data of the events (codes, times, and servers, addresses and texts as indexes into one table of strings per message) and the facts that only it
// can establish; the sentences come from the reason book of the page (Report.reasons.json). The same function serves the static report and the portal.
// Every value of the logs is treated as hostile text: this file builds strings and plain objects, never markup, and the module that draws the result
// sets every value with textContent.
(function () {
  "use strict";
  const root = typeof __exl !== "undefined" ? __exl : (globalThis.__exl = globalThis.__exl || {});

  // The events the data names by their place in this list, as in the engine (ReportBuilder.RouteBuilder.ChronologyEvents); any other event is a name.
  const EVENTS = ["SUBMIT", "RECEIVE", "RESUBMIT", "AGENTINFO", "EXPAND", "RESOLVE", "REDIRECT", "TRANSFER", "SEND", "SENDEXTERNAL", "DEFER", "SUBMITDEFER",
    "RESUBMITDEFER", "DELIVER", "DUPLICATEDELIVER", "FAIL", "DELIVERFAIL", "SUBMITFAIL", "RESUBMITFAIL", "DSN", "DROP", "INITMESSAGECREATED",
    "MODERATORAPPROVE", "MODERATORREJECT", "MODERATIONEXPIRE", "POISONMESSAGE", "BADMAIL", "THROTTLE", "PROCESS", "PROCESSMEETINGMESSAGE",
    "NOTIFYMAPI", "LOAD", "SUPPRESSED", "DUPLICATEEXPAND", "DUPLICATEREDIRECT", "HARECEIVE", "HADISCARD", "HAREDIRECT", "HAREDIRECTFAIL"];
  const DATA_VERSION = 1;
  const FLAG_PROVEN_OUTSIDE = 1, FLAG_EDGE = 2, FLAG_SEND_EXTERNAL_OUTSIDE = 4, FLAG_EMPTY_LIST = 8;
  const PATTERN_TEXT_CAP = 16384;
  const STEP_CAP = 2000, TECH_CAP = 30, MEMBER_CAP = 500, NAME_CAP = 48, HOVER_CAP = 2000, CUT_CAP = 24;
  const CODE = { Unknown: 0, NextHopOutside: 201, NextHopExchangeOnline: 202, NextHopEdge: 210, RejectedByTransportRule: 500, RejectedByDestination: 501, RecipientNotFound: 502, MailboxFull: 503, NotAllowed: 504, Expired: 505 };
  const MARK = { SeveralSendings: 1, DifferentMessages: 2, NotSure: 4, ContradictoryEvents: 8, CutInStorage: 16, SmtpLinkedIgnoringCase: 32, NonDeliveryReport: 256, DelayReport: 512, JournalReport: 1024, ApprovalRequest: 2048 };

  // ---- Text as the engine reads it: white space, case and character classes of .NET --------------------------------------------------------------
  const isSpaceCode = c => (c >= 9 && c <= 13) || c === 32 || c === 0x85 || c === 0xa0 || c === 0x1680 || (c >= 0x2000 && c <= 0x200a) || c === 0x2028 || c === 0x2029 || c === 0x202f || c === 0x205f || c === 0x3000;
  function trim(s) {
    let a = 0, b = s.length;
    while (a < b && isSpaceCode(s.charCodeAt(a))) a++;
    while (b > a && isSpaceCode(s.charCodeAt(b - 1))) b--;
    return a === 0 && b === s.length ? s : s.slice(a, b);
  }
  function trimStart(s) { let a = 0; while (a < s.length && isSpaceCode(s.charCodeAt(a))) a++; return a ? s.slice(a) : s; }
  const isBlank = s => s == null || trim(String(s)).length === 0;
  const isEmpty = s => s == null || s === "";
  // Where the invariant case mapping of .NET differs from the one of the browser: the characters that keep their case, or map to another one.
  const UPPER_EXC = new Map([[0x131, 0x131], [0x19b, 0x19b], [0x264, 0x264], [0x1c8a, 0x1c8a], [0xa7cd, 0xa7cd], [0xa7cf, 0xa7cf], [0xa7d3, 0xa7d3], [0xa7d5, 0xa7d5], [0xa7db, 0xa7db],
    [0x1f80, 0x1f88], [0x1f81, 0x1f89], [0x1f82, 0x1f8a], [0x1f83, 0x1f8b], [0x1f84, 0x1f8c], [0x1f85, 0x1f8d], [0x1f86, 0x1f8e], [0x1f87, 0x1f8f],
    [0x1f90, 0x1f98], [0x1f91, 0x1f99], [0x1f92, 0x1f9a], [0x1f93, 0x1f9b], [0x1f94, 0x1f9c], [0x1f95, 0x1f9d], [0x1f96, 0x1f9e], [0x1f97, 0x1f9f],
    [0x1fa0, 0x1fa8], [0x1fa1, 0x1fa9], [0x1fa2, 0x1faa], [0x1fa3, 0x1fab], [0x1fa4, 0x1fac], [0x1fa5, 0x1fad], [0x1fa6, 0x1fae], [0x1fa7, 0x1faf],
    [0x1fb3, 0x1fbc], [0x1fc3, 0x1fcc], [0x1ff3, 0x1ffc]]);
  const LOWER_EXC = new Map([[0x1c89, 0x1c89], [0xa7cb, 0xa7cb], [0xa7cc, 0xa7cc], [0xa7ce, 0xa7ce], [0xa7d2, 0xa7d2], [0xa7d4, 0xa7d4], [0xa7da, 0xa7da], [0xa7dc, 0xa7dc]]);
  const ASCII = /^[\x00-\x7f]*$/;
  function mapCase(s, upper) {
    if (ASCII.test(s)) return upper ? s.toUpperCase() : s.toLowerCase();
    const exceptions = upper ? UPPER_EXC : LOWER_EXC;
    let out = "";
    for (let i = 0; i < s.length; i++) {
      const ch = s[i], code = s.charCodeAt(i), fixed = exceptions.get(code);
      if (fixed !== undefined) { out += String.fromCharCode(fixed); continue; }
      const mapped = upper ? ch.toUpperCase() : ch.toLowerCase();
      out += mapped.length === 1 ? mapped : ch;
    }
    return out;
  }
  const lowerInv = s => mapCase(s, false);
  // The key of a text compared without regard to case, one character at a time (OrdinalIgnoreCase).
  const ci = s => mapCase(s, true);
  const includesCI = (text, part) => ci(text).includes(ci(part));
  const W = "\\p{L}\\p{Mn}\\p{Nd}\\p{Pc}";
  // A code such as 5.1.1 between two non-word characters (\b of .NET).
  const codeRx = parts => new RegExp(`(?<![${W}])(?:${parts})(?![${W}])`, "u");
  const TOKEN_RX = new RegExp(`(?<![${W}])[245]\\.\\p{Nd}{1,3}\\.\\p{Nd}{1,3}(?![${W}])`, "gu");
  const ITEM_ID_RX = /^[0-9A-F]{8,}$/;
  const ISO_TIME_RX = /^\p{Nd}{4}-\p{Nd}\p{Nd}-\p{Nd}\p{Nd}T\p{Nd}/u;
  const TRANSPORT_STATUS_RX = /^\p{Nd}{3}[ -]\p{Nd}\.\p{Nd}+\.\p{Nd}+|RESOLVER\.|QUEUE\.|StoreDriver\./u;
  const RETRY_RX = /retryinterval=([\p{Nd}:.]+)/iu;
  const ONLINE_RX = /^Outbound to Office 365/i;
  const NOT_FOUND_RX = codeRx("5\\.1\\.1"), FULL_RX = codeRx("5\\.2\\.2"), EXPIRED_RX = codeRx("4\\.4\\.7"), NOT_ALLOWED_RX = codeRx("5\\.7\\.1|5\\.2\\.3|5\\.3\\.4|5\\.7\\.133");
  const READABLE = [
    [/RESOLVER\.GRP\.Expanded/, "distribution list expanded"],
    [/RESOLVER\.OOF\.IntToExt/, "out-of-office reply not sent outside the organization"],
    [/RESOLVER\.OOF\.ExtToInt/, "external out-of-office reply handled, not delivered"],
    [/RESOLVER\.MSGTYPE\.AF/, "auto-forward to an external recipient blocked"],
    [/RESOLVER\.MSGTYPE\.AR/, "auto-reply to an external recipient blocked"],
    [/RESOLVER\.GRP\.BlockedMessage/, "message blocked by the group"],
    [/RESOLVER\.GRP\.NotRedirected/, "group message not redirected"],
    [/RESOLVER\.MER\.Suppressed/, "recipient suppressed"],
    [/RESOLVER\.ADR\.RecipientNotFound/, "recipient not found (SMTP address lookup)"],
    [/RESOLVER\.ADR\.ExRecipNotFound/, "recipient not found (legacy Exchange address)"],
    [/RESOLVER\.RST\.SenderNotAuthenticatedForGroup/, "sender not authenticated for the group"],
    [/QUEUE\.TransportAgent/, "deleted by a transport agent"],
    [/StoreDriver\.Rules/, "deleted by a mailbox rule"],
    [/SharedMailboxSentItemsAgent/, "sent item copied to the shared mailbox"],
    [/mailbox full|QuotaExceeded/i, "mailbox full (quota exceeded)"],
    [/dynamic mailbox database throttling/, "mailbox database throttling limit exceeded"],
    [/recipient thread limit exceeded/, "recipient thread limit exceeded"]];

  // ---- The reason book ----------------------------------------------------------------------------------------------------------------------------
  // The sentences of the chronology: events (a text and an optional second line each), codes (enhanced status codes in words) and results.marks. A sentence
  // holds {name} for a value and {n?one|many} for a word that follows the number n; a value that is missing leaves nothing.
  function dotNetPattern(pattern) {
    return pattern.replace(/\\b/g, `(?:(?<=[${W}])(?![${W}])|(?<![${W}])(?=[${W}]))`).replace(/\\d/g, "\\p{Nd}");
  }
  function newBook(reasons) {
    const book = { texts: new Map(), subs: new Map(), marks: new Map(), codes: [] };
    if (!reasons || typeof reasons !== "object" || Array.isArray(reasons)) return book;
    const isObject = v => v !== null && typeof v === "object" && !Array.isArray(v);
    if (isObject(reasons.events))
      for (const name of Object.keys(reasons.events)) {
        const v = reasons.events[name];
        if (typeof v === "string") { book.texts.set(name, v); continue; }
        if (!isObject(v)) continue;
        if (typeof v.text === "string") book.texts.set(name, v.text);
        if (typeof v.sub === "string") book.subs.set(name, v.sub);
      }
    if (Array.isArray(reasons.codes))
      for (const e of reasons.codes) {
        if (!isObject(e) || typeof e.words !== "string") continue;
        const entry = { words: e.words, codes: [], pattern: null };
        if (Array.isArray(e.codes)) entry.codes = e.codes.filter(x => typeof x === "string");
        if (typeof e.pattern === "string") {
          const source = dotNetPattern(e.pattern);
          try { entry.pattern = new RegExp(source, "iu"); } catch { try { entry.pattern = new RegExp(source, "i"); } catch { entry.pattern = null; } }
        }
        book.codes.push(entry);
      }
    if (isObject(reasons.results) && isObject(reasons.results.marks))
      for (const name of Object.keys(reasons.results.marks)) if (typeof reasons.results.marks[name] === "string") book.marks.set(name, reasons.results.marks[name]);
    return book;
  }

  // values: name, value, name, value... The first pair of a name wins; a number after the name of a plural choice selects its word.
  function format(template, values) {
    if (!template) return "";
    const valueOf = name => {
      for (let k = 0; k + 1 < values.length; k += 2) if (values[k] === name) return values[k + 1] == null ? null : String(values[k + 1]);
      return null;
    };
    let out = "";
    for (let i = 0; i < template.length; i++) {
      const c = template[i];
      const close = c === "{" ? template.indexOf("}", i + 1) : -1;
      if (close < 0) { out += c; continue; }
      const q = template.indexOf("?", i + 1);
      if (q > 0 && q < close) {
        const v = valueOf(template.slice(i + 1, q)), words = template.slice(q + 1, close).split("|");
        let one = false;
        if (v !== null && /^[\t-\r ]*[+-]?[0-9]+[\t-\r ]*$/.test(v)) { try { one = BigInt(trim(v)) === 1n; } catch { one = false; } }
        out += words.length > 1 ? (one ? words[0] : words[1]) : words[0];
      } else out += valueOf(template.slice(i + 1, close)) ?? "";
      i = close;
    }
    return trim(out);
  }
  const bookText = (book, key, values) => book.texts.has(key) ? format(book.texts.get(key), values || []) : "";
  const bookSub = (book, key, values) => book.subs.has(key) ? format(book.subs.get(key), values || []) : "";
  const bookMark = (book, key, values) => book.marks.has(key) ? format(book.marks.get(key), values || []) : "";

  // An enhanced status code of the text in words: the first code of the text that the book knows, else a name it knows; null when none.
  function words(book, status) {
    if (isEmpty(status) || book.codes.length === 0) return null;
    TOKEN_RX.lastIndex = 0;
    for (const m of status.matchAll(TOKEN_RX))
      for (const c of book.codes) if (c.codes.some(x => x === m[0])) return c.words;
    const folded = ci(status);
    for (const c of book.codes)
      if (c.codes.some(x => /\p{L}/u.test(x) && !ci(x).endsWith(".X") && folded.includes(ci(x)))) return c.words;
    // A long text is tried one entry at a time, and each entry cut: a search over text of that size must not become quadratic.
    const parts = status.length <= PATTERN_TEXT_CAP ? [status] : status.split(";").map(e => (e.length > PATTERN_TEXT_CAP ? e.slice(0, PATTERN_TEXT_CAP) : e));
    for (const c of book.codes) if (c.pattern && parts.some(e => c.pattern.test(e))) return c.words;
    return null;
  }

  // ---- Recipient status texts ---------------------------------------------------------------------------------------------------------------------
  // The entries of a status text: separated by ';' outside single quotes (an entry can quote text holding ';'); the quotes themselves are dropped.
  function splitEntries(text) {
    const list = [];
    if (isEmpty(text)) return list;
    let cur = "", quoted = false;
    for (const c of text) {
      if (c === "'") { quoted = !quoted; continue; }
      if (c === ";" && !quoted) { list.push(cur); cur = ""; } else cur += c;
    }
    list.push(cur);
    return list;
  }
  const entryAt = (entries, k, n) => entries.length === n ? entries[k] : entries.length === 1 ? entries[0] : null;
  // A lone recipient owns the whole text, whatever ';' it holds.
  const entryOf = (text, entries, k, n) => n === 1 ? (text == null ? null : text.split("'").join("")) : entryAt(entries, k, n);
  const isExpansion = entry => entry != null && entry.includes("RESOLVER.GRP.Expanded");
  const isSuppression = entry => entry != null && (entry.includes("RESOLVER.OOF.ExtToInt") || entry.includes("RESOLVER.OOF.IntToExt")
    || entry.includes("RESOLVER.MSGTYPE.AF") || entry.includes("RESOLVER.MSGTYPE.AR") || entry.includes("RESOLVER.MER.Suppressed"));
  // A reply that accepts the recipient: a 2xx SMTP code.
  function accepted(reply) {
    if (isEmpty(reply)) return false;
    const r = trimStart(reply);
    return r.length >= 3 && r[0] === "2" && /^\p{Nd}$/u.test(r[1]) && /^\p{Nd}$/u.test(r[2]) && (r.length === 3 || !/^\p{Nd}$/u.test(r[3]));
  }
  // The text of one recipient-status entry for a reader: a known code in words, the raw text otherwise.
  function readable(entry) {
    if (isBlank(entry)) return "";
    const led = /\{LED=([^}]*)\}/.exec(entry);
    const text = led ? led[1] : entry;
    if (isBlank(text)) return "";
    for (const [rx, label] of READABLE)
      if (rx.test(text)) {
        const retry = RETRY_RX.exec(text);
        return label + (retry ? " (retry " + retry[1].replace(/\.\p{Nd}+$/u, "") + ")" : "");
      }
    return trim(text);
  }
  // All the entries of a status text in words, once each. The cap of the stored text can cut the last entry of a list: it is ignored when others are whole.
  function reasonOf(status) {
    let raw = splitEntries(status);
    const whole = raw.filter(e => !e.startsWith("[{LED=") || e.endsWith("}]"));
    if (whole.length > 0) raw = whole;
    const seen = new Set(), out = [];
    for (const e of raw) { const r = readable(e); if (r.length > 0 && !seen.has(r)) { seen.add(r); out.push(r); } }
    return out.join("; ");
  }
  // The entries of a DELIVER status, one per recipient: an item id with its delivery and client submit times is one Inbox entry (empty text).
  function deliveryEntries(status, n) {
    const raw = splitEntries(status), list = [];
    for (let i = 0; i < raw.length; i++) {
      const e = trim(raw[i]);
      if (ITEM_ID_RX.test(e)) {
        if (i + 1 < raw.length && ISO_TIME_RX.test(trim(raw[i + 1]))) i++;
        if (i + 1 < raw.length && trimStart(raw[i + 1]).startsWith("ClientSubmitTime:")) i++;
        list.push("");
      } else if (ISO_TIME_RX.test(e)) list.push("");
      else list.push(e.startsWith("ClientSubmitTime:") ? "" : e);
    }
    while (list.length > Math.max(1, n) && list[list.length - 1].length === 0) list.pop();
    return list;
  }
  function movedTo(status, k, n) {
    if (isEmpty(status)) return null;
    const entries = deliveryEntries(status, n);
    let e;
    if (entries.length === n && k < n) e = entries[k];
    else if (entries.length === 1) e = entries[0];
    else if (n === 1) { e = trim(status.split("'").join("")); e = trim(e.replace(/;+$/, "")); }
    else e = entries.length ? entries[0] : null;
    if (isBlank(e)) return null;
    e = trim(e);
    if (ITEM_ID_RX.test(e) || ISO_TIME_RX.test(e) || e.startsWith("ClientSubmitTime:") || e.startsWith("DefaultFolderType:") || TRANSPORT_STATUS_RX.test(e)) return null;
    return e;
  }
  const identityCap = (value, max) => value == null || value.length <= max ? value : value.slice(0, max) + "...";

  // ---- Durations and clock times --------------------------------------------------------------------------------------------------------------------
  const pad2 = n => (n < 10 ? "0" : "") + n;
  // A duration of whole milliseconds as the engine words it.
  function duration(ms) {
    if (ms < 0) ms = 0;
    if (ms >= 86400000) return `${Math.floor(ms / 86400000)} d ${pad2(Math.floor(ms / 3600000) % 24)} h`;
    if (ms >= 3600000) return `${Math.floor(ms / 3600000)} h ${pad2(Math.floor(ms / 60000) % 60)} min`;
    if (ms >= 60000) return `${Math.floor(ms / 60000) % 60} min ${pad2(Math.floor(ms / 1000) % 60)} s`;
    const tenths = Math.floor((ms + 50) / 100);
    return `${Math.floor(tenths / 10)}${tenths % 10 ? "." + (tenths % 10) : ""} s`;
  }
  const clockText = seconds => { const s = ((seconds % 86400) + 86400) % 86400; return `${pad2(Math.floor(s / 3600))}:${pad2(Math.floor(s / 60) % 60)}:${pad2(s % 60)}`; };

  // ---- The composer ---------------------------------------------------------------------------------------------------------------------------------
  class Composer {
    // data: the compact data of the message; context: { book, collected (the short names of the servers whose logs are collected, as given by the report) }.
    constructor(data, context) {
      this.book = context.book;
      this.configured = context.collected;
      this.t = data.t;
      this.ip = new Set((data.ip || []).map(i => this.t[i]));
      this.z = data.z || 0;
      const c = data.c || {};
      this.R = c;
      this.codes = new Map();
      for (const [at, code] of c.rc || []) this.codes.set(ci(this.t[at]), code);
      this.T = (data.e || []).map((a, i) => this.trackingStep(a, i));
      this.O = (data.s || []).map(a => this.smtpStep(a));
      this.eventServers = new Set();
      for (const x of this.T) this.eventServers.add(ci(this.short(x.Server)));
      this.shorts = new Map();
      this.cuts = [];
      this.used = new Set();
      this.owner = new Map();
      this.items = [];
      this.dashed = [];
      this.display = new Map();
      this.listItem = new Map();
      this.unknownEvents = new Set();
      this.pending = [];
      this.truncated = 0;
      this.dsn = undefined;
      this.deliveredOn = null;
      this.sentTo = null;
    }

    str(i) { return i == null || i < 0 ? null : this.t[i]; }

    trackingStep(a, index) {
      const ev = a[1], extra = a.length > 17 && a[17] ? a[17] : null, rc = a[6];
      const step = {
        Tracking: true, Index: index, Ms: a[0], Event: typeof ev === "number" ? EVENTS[ev] : String(ev), Source: this.str(a[2]), Server: this.str(a[3]), InternalId: this.str(a[4]),
        Sender: this.str(a[5]), Rcpts: Array.isArray(rc) ? rc.map(i => this.t[i]) : [], Status: this.str(a[7]), Client: this.str(a[8]), Peer: this.str(a[9]), ServerIp: this.str(a[10]),
        Connector: this.str(a[11]), Related: this.str(a[12]), Context: this.str(a[13]), Count: a[14] || 0, Sub: a[15] || 0, Flags: a[16] || 0,
        Offset: extra && extra.o !== undefined ? extra.o : this.z, Foreign: extra && extra.fr ? new Set(extra.fr) : null, Rules: null
      };
      if (extra && extra.ru) step.Rules = extra.ru.map(r => ({ Id: this.str(r[0]), Name: this.str(r[1]), Action: this.str(r[2]), Mode: this.str(r[3]) }));
      return step;
    }

    smtpStep(a) {
      return { Tracking: false, Ms: a[0], Server: this.str(a[1]), Receive: a[2] === 1, Role: this.str(a[3]), SessionId: this.str(a[4]), Detail: this.str(a[5]) || "",
        Linked: a[6] >= 0 ? a[6] : -1, Offset: a.length > 7 ? a[7] : this.z };
    }

    // ------------------------------------------------------------------ names and small helpers

    short(host) {
      if (isEmpty(host)) return "";
      let v = this.shorts ? this.shorts.get(host) : undefined;
      if (v === undefined) {
        const dot = host.indexOf(".");
        v = lowerInv(dot < 0 ? host : host.slice(0, dot));
        if (this.shorts) this.shorts.set(host, v);
      }
      return v;
    }
    isCollected(shortName) { const k = ci(shortName); return this.configured.has(k) || this.eventServers.has(k); }
    time(step) { return step.Ms > 0 ? Math.floor(step.Ms / 1000) + step.Offset : null; }
    clock(step) { return clockText(Math.floor(step.Ms / 1000) + step.Offset); }
    X(key, ...values) { return bookText(this.book, key, values); }
    XSub(key, ...values) { return bookSub(this.book, key, values); }

    disp(server) {
      if (isEmpty(server)) return "";
      const shown = this.display.get(this.short(server));
      return shown !== undefined ? shown : this.cap(server.includes(".") && !this.ip.has(server) ? mapCase(this.short(server), true) : server);
    }

    // A value of the logs as one line of printable text, cut at max characters; the full text of a value that was cut goes to the hover text.
    cap(text, max = NAME_CAP) {
      if (text == null) return "";
      text = clean(text);
      if (text.length <= max) return text;
      const cut = text.slice(0, max - 1) + "\u2026";
      if (text.length <= HOVER_CAP && this.cuts.length < CUT_CAP) this.cuts.push([cut, text]);
      return cut;
    }
    // The sentence with the values that were cut given back in full; null when none of them is in it.
    hover(sentence) {
      if (isEmpty(sentence) || this.cuts.length === 0) return null;
      let full = sentence;
      for (const [cut, whole] of this.cuts) if (full.includes(cut)) full = full.split(cut).join(whole);
      return full === sentence ? null : full;
    }
    names(list) {
      const first = [];
      for (const x of list.slice(0, 3)) first.push(this.cap(x, 80));
      const text = first.join(", ");
      return list.length > 3 ? text + " (+" + (list.length - 3) + ")" : text;
    }
    distinctList(addresses) {
      const set = [], seen = new Set();
      for (const a of addresses) if (!isBlank(a) && !seen.has(ci(a))) { seen.add(ci(a)); set.push(a); }
      return set;
    }
    recipientCount(steps) {
      const set = new Set();
      let declared = 0;
      for (const s of steps) { for (const r of s.Rcpts) set.add(ci(r)); declared = Math.max(declared, s.Count); }
      return Math.max(set.size, Math.min(declared, 2147483647));
    }

    stepDetail(x) {
      const parts = [], evt = x.Event;
      if (x.Source != null) parts.push(x.Source);
      if (evt === "RECEIVE" && x.Client != null) parts.push("from " + x.Client);
      if ((evt === "SEND" || evt === "SENDEXTERNAL") && x.Peer != null) parts.push("to " + x.Peer);
      if (x.Connector != null) parts.push("connector " + x.Connector);
      if (x.Rcpts.length > 0) parts.push(x.Rcpts.length <= 3 ? x.Rcpts.join("; ") : x.Rcpts.slice(0, 3).join("; ") + " (+" + (x.Rcpts.length - 3) + ")");
      if (x.Related != null) parts.push("related " + identityCap(x.Related, 120));
      if (x.Status != null) parts.push(identityCap(x.Status, 250));
      if (evt !== "RECEIVE" && evt !== "SEND" && evt !== "SENDEXTERNAL" && x.Context != null && parts.length < 3) parts.push(identityCap(x.Context, 160));
      return parts.join(" | ");
    }

    techOf(x) {
      if (!x.Tracking) return { event: "SMTP " + (x.Receive ? "Receive" : "Send"), source: x.Role ?? "SMTP", id: x.SessionId, detail: this.cap(x.Detail, 400) };
      return { event: x.Event, source: x.Source, id: x.InternalId, detail: this.cap(this.stepDetail(x), 400) };
    }

    newItem(fields) {
      return Object.assign({ Id: null, Mark: "done", Text: "", Sub: "", Server: null, Ms: 0, Sending: 0, Fold: false, Header: false, From: null, Origin: null, Tech: [], TechTotal: 0, Members: null, MemberTotal: 0 }, fields);
    }

    make(id, first, mark, text, sub, ...more) {
      const it = this.newItem({ Id: id, Mark: mark, Text: text ?? "", Sub: sub ?? "", Ms: first.Ms, Server: first.Server, Sending: first.Sub || 0, Step: first });
      this.take(it, first);
      for (const m of more) if (m) this.take(it, m);
      if (this.pending.length > 0) { it.Tech.splice(0, 0, ...this.pending); it.TechTotal += this.pending.length; this.pending.length = 0; }
      if (this.items.length >= STEP_CAP) { this.truncated++; return it; }
      this.items.push(it);
      return it;
    }

    take(it, s) {
      if (!s) return;
      this.used.add(s); this.owner.set(s, it);
      it.TechTotal++;
      if (it.Tech.length < TECH_CAP) it.Tech.push(this.techOf(s));
    }

    fold(x, ...more) {
      const it = this.make("FoldedTechnical", x, "done", "", "", ...more);
      it.Fold = true;
      return it;
    }

    codeOf(address) {
      if (isEmpty(address)) return CODE.Unknown;
      const code = this.codes.get(ci(address));
      return code === undefined ? CODE.Unknown : code;
    }

    // ------------------------------------------------------------------ run

    run() {
      let lastServer = null;
      for (const x of this.T) {
        if (x.Server === lastServer) continue;
        lastServer = x.Server;
        const k = this.short(x.Server);
        if (k.length > 0 && !this.display.has(k)) this.display.set(k, x.Server);
      }
      for (let i = 0; i < this.T.length; i++) {
        if (this.used.has(this.T[i])) continue;
        this.handle(i);
      }
      this.attachSessions();
      return this.write();
    }

    get dsnKind() { if (this.dsn === undefined) this.dsn = this.findDsnKind(); return this.dsn; }

    // Where each recipient was delivered or handed on, read once when a distribution list needs it.
    indexFanOut() {
      if (this.deliveredOn) return;
      this.deliveredOn = new Map(); this.sentTo = new Map();
      for (const x of this.T) {
        if (x.Event === "DELIVER") for (const r of x.Rcpts) if (!this.deliveredOn.has(ci(r))) this.deliveredOn.set(ci(r), this.disp(x.Server));
        if ((x.Event === "SEND" || x.Event === "SENDEXTERNAL") && !isEmpty(x.Peer)) for (const r of x.Rcpts) if (!this.sentTo.has(ci(r))) this.sentTo.set(ci(r), this.disp(x.Peer));
      }
    }

    findDsnKind() {
      const dsn = this.T.find(x => x.Event === "DSN");
      if (!dsn) return null;
      const status = dsn.Status ?? "";
      if (includesCI(status, "delay")) return "delay";
      if (includesCI(status, "relay") || includesCI(status, "success")) return "delivery";
      return this.T.some(x => x.Event === "FAIL" || x.Event === "BADMAIL" || x.Event === "DROP" || x.Event === "POISONMESSAGE") ? "non-delivery" : "delivery";
    }

    *after(i, withinMs) {
      const T = this.T;
      for (let k = i + 1; k < T.length; k++) {
        if (T[k].Ms - T[i].Ms > withinMs) return;
        if (!this.used.has(T[k])) yield T[k];
      }
    }

    handle(i) {
      const x = this.T[i];
      switch (x.Event) {
        case "SUBMIT": return this.submitted(i, x);
        case "RECEIVE": return this.received(i, x);
        case "RESUBMIT": return this.newCopy(i, x);
        case "AGENTINFO": return this.agent(x);
        case "EXPAND": return this.expand(x);
        case "RESOLVE": return this.resolved(i, x);
        case "REDIRECT": return this.redirected(x);
        case "TRANSFER": return this.split(i, x);
        case "SEND": case "SENDEXTERNAL": return this.sent(i, x);
        case "DEFER": return this.deferred(i, x, false);
        case "SUBMITDEFER": case "RESUBMITDEFER": return this.deferred(i, x, true);
        case "DELIVER": return this.delivered(i, x);
        case "DUPLICATEDELIVER": return this.duplicate(x);
        case "FAIL": case "DELIVERFAIL": return this.failed(x);
        case "SUBMITFAIL": case "RESUBMITFAIL": return this.submitFailed(x);
        case "DSN": return this.report(x);
        case "DROP": return this.dropped(x);
        case "INITMESSAGECREATED": this.make("AwaitingModerator", x, "waiting", this.X("AwaitingModerator"), this.XSub("AwaitingModerator")); return;
        case "MODERATORAPPROVE": this.make("ModeratorApproved", x, "done", this.X("ModeratorApproved"), this.XSub("ModeratorApproved")); return;
        case "MODERATORREJECT": this.make("ModeratorRejected", x, "problem", this.X("ModeratorRejected"), this.XSub("ModeratorRejected")); return;
        case "MODERATIONEXPIRE": this.make("ModerationExpired", x, "problem", this.X("ModerationExpired"), this.XSub("ModerationExpired")); return;
        case "POISONMESSAGE": this.make("PoisonSetAside", x, "problem", this.X("PoisonSetAside"), this.XSub("PoisonSetAside")); return;
        case "BADMAIL": this.make("BadMail", x, "problem", this.X("BadMail"), this.XSub("BadMail")); return;
        case "THROTTLE": this.make("Throttled", x, "waiting", this.X("Throttled"), this.XSub("Throttled")); return;
        case "PROCESS": case "PROCESSMEETINGMESSAGE": case "NOTIFYMAPI": case "LOAD": case "SUPPRESSED": case "DUPLICATEEXPAND": case "DUPLICATEREDIRECT":
        case "HARECEIVE": case "HADISCARD": case "HAREDIRECT": case "HAREDIRECTFAIL":
          this.fold(x); return;
        default: {
          const name = this.cap(x.Event, 40);
          this.unknownEvents.add(name);
          this.make("UnknownEvent", x, "unknown", this.X("UnknownEvent", "event", name), this.XSub("UnknownEvent", "event", name));
        }
      }
    }

    // ------------------------------------------------------------------ entry into the organization

    mailboxSource(source) { return !(source === "SMTP" || source === "AGENT" || source === "ROUTING"); }

    mailboxSubmission(x, receive) {
      const n = this.recipientCount(receive == null ? [x] : [x, receive]);
      const sender = this.cap(x.Sender, 80);
      const it = this.make("SubmittedByMailbox", x, "done", this.X("SubmittedByMailbox", "sender", sender, "n", String(n)), this.XSub("SubmittedByMailbox"), receive);
      it.Origin = this.X("OriginMailbox", "sender", sender);
      return it;
    }

    submitted(i, x) {
      let receive = null;
      for (const y of this.after(i, 2000))
        if (y.Event === "RECEIVE" && this.mailboxSource(y.Source) && this.short(y.Server) === this.short(x.Server) && y.InternalId === x.InternalId) { receive = y; break; }
      this.mailboxSubmission(x, receive);
    }

    fromCollectedServer(x) { const client = this.short(x.Client); return client.length > 0 && this.isCollected(client); }

    received(i, x) {
      if (x.Source === "SMTP") {
        if (this.fromCollectedServer(x)) {
          const it = this.make("ReceivedFromServer", x, "done", "", "");
          it.Header = true; it.Fold = true; it.From = x.Client;
          return;
        }
        const host = this.cap(x.Client, NAME_CAP);
        const sentence = host.length === 0 ? this.X("ReceivedNoHost", "server", this.disp(x.Server))
          : (x.Flags & FLAG_PROVEN_OUTSIDE) !== 0 ? this.X("ReceivedFromOutside", "server", this.disp(x.Server), "host", host)
            : this.X("ReceivedFromHost", "server", this.disp(x.Server), "host", host);
        const received = this.make("ReceivedFromOutside", x, "done", sentence, "");
        received.Origin = host;
        return;
      }
      if (this.mailboxSource(x.Source)) { this.mailboxSubmission(x, null); return; }
      this.newCopy(i, x);
    }

    newCopy(i, x) {
      if (i === 0 && x.Event === "RECEIVE") {
        // A message the server made itself starts with this event: nothing was copied.
        this.used.add(x); this.pending.push(this.techOf(x));
        return;
      }
      let other = null;
      if (x.Event === "RESUBMIT")
        for (const y of this.after(i, 1000)) if (y.Event === "RECEIVE" && (y.Source === "AGENT" || y.Source === "ROUTING") && this.short(y.Server) === this.short(x.Server)) { other = y; break; }
      const reason = this.cap(x.Context, 80);
      this.make("NewCopyCreated", x, "done", this.X("NewCopyCreated"), reason.length > 0 ? this.XSub("NewCopyCreated", "reason", reason) : "", other);
    }

    split(i, x) {
      const more = [];
      for (const y of this.after(i, 1000)) if (y.Event === "TRANSFER" && this.short(y.Server) === this.short(x.Server)) more.push(y);
      const reason = this.cap(x.Context, 80);
      this.make("SplitIntoCopies", x, "done", this.X("SplitIntoCopies"), reason.length > 0 ? this.XSub("SplitIntoCopies", "reason", reason) : "", ...more);
    }

    agent(x) {
      const rules = x.Rules || [];
      if (rules.length === 0) { this.fold(x); return; }
      for (let k = 0; k < rules.length; k++) {
        const name = rules[k].Name;
        const test = !isEmpty(rules[k].Mode) && ci(rules[k].Mode) !== ci("Enforce");
        const text = this.X("RuleApplied", "rule", this.cap(isEmpty(name) ? rules[k].Id : name, 60), "action", this.cap(rules[k].Action, 60)), sub = test ? this.XSub("RuleApplied") : "";
        if (k === 0) { this.make("RuleApplied", x, "done", text, sub); continue; }
        // The other rules of the same event: their own sentences, without the technical lines of the event again.
        if (this.items.length >= STEP_CAP) { this.truncated++; continue; }
        this.items.push(this.newItem({ Id: "RuleApplied", Mark: "done", Text: text, Sub: sub, Ms: x.Ms, Server: x.Server, Sending: x.Sub || 0, Step: x }));
      }
    }

    // ------------------------------------------------------------------ lists and addresses

    expand(x) {
      const list = x.Related;
      if (isEmpty(list)) { this.fold(x); return; }
      if (x.Rcpts.length > 0) {
        this.indexFanOut();
        const members = this.distinctList(x.Rcpts);
        const counts = new Map(), order = [];
        for (const m of members) {
          let where = this.deliveredOn.get(ci(m));
          if (where === undefined) where = this.sentTo.get(ci(m));
          if (where === undefined) continue;
          const c = counts.get(where) || 0;
          if (c === 0) order.push(where);
          counts.set(where, c + 1);
        }
        const servers = order.slice().sort((a, b) => counts.get(b) - counts.get(a) || (a < b ? -1 : a > b ? 1 : 0))
          .map(s => this.X("FanOutPart", "count", String(counts.get(s)), "server", s)).join(", ");
        const n = String(members.length), shown = this.cap(list, 80);
        const it = this.make("ListExpanded", x, "done", this.X("ListExpanded", "list", shown, "n", n),
          servers.length > 0 ? this.XSub("ListExpanded", "list", shown, "n", n, "servers", servers) : this.XSub("ListExpandedNoServers", "list", shown, "n", n));
        it.MemberTotal = members.length;
        it.Members = members.slice(0, MEMBER_CAP).map(m => this.cap(m, 120));
        this.listItem.set(ci(list), it);
      } else if ((x.Flags & FLAG_EMPTY_LIST) !== 0) {
        const it = this.make("ListEmpty", x, "done", this.X("ListEmpty", "list", this.cap(list, 80)), "");
        this.listItem.set(ci(list), it);
      } else this.fold(x);
    }

    resolved(i, x) {
      const b = x.Rcpts.length ? x.Rcpts[0] : undefined;
      if (isEmpty(x.Related) || isEmpty(b)) { this.fold(x); return; }
      this.make("AddressResolved", x, "done", this.X("AddressResolved", "a", this.cap(x.Related, 80), "b", this.cap(b, 80)), "");
    }

    redirected(x) {
      const b = x.Rcpts.length ? x.Rcpts[0] : undefined;
      if (isEmpty(x.Related) || isEmpty(b)) { this.fold(x); return; }
      const context = x.Context ?? "";
      const sub = includesCI(context, "Rule") ? this.XSub("RedirectedByRule") : includesCI(context, "forward") ? this.XSub("RedirectedByForwarding") : "";
      this.make("Redirected", x, "done", this.X("Redirected", "a", this.cap(x.Related, 80), "b", this.cap(b, 80)), sub);
    }

    // ------------------------------------------------------------------ hand-over

    sendKey(x) { return [this.short(x.Server), this.short(x.Peer), x.Connector ?? "", String(Math.floor(x.Ms / 1000)), x.Event].join("|"); }

    // The hand-off left the organization when the logs prove it: the data says whether the step is a candidate, and which recipients are foreign.
    provenOutside(s, recipientIndex, entry) {
      return s.Event === "SENDEXTERNAL" && (s.Flags & FLAG_SEND_EXTERNAL_OUTSIDE) !== 0 && accepted(entry) && s.Foreign !== null && s.Foreign.has(recipientIndex);
    }

    sent(i, x) {
      const group = [x], key = this.sendKey(x);
      for (const y of this.after(i, 1000)) if ((y.Event === "SEND" || y.Event === "SENDEXTERNAL") && this.sendKey(y) === key) group.push(y);
      const peer = x.Peer;
      const inside = !isEmpty(peer) && this.isCollected(this.short(peer));
      const recipients = [], proven = [], seen = new Set();
      for (const g of group) {
        const entries = splitEntries(g.Status);
        for (let k = 0; k < g.Rcpts.length; k++) {
          const r = g.Rcpts[k];
          if (seen.has(ci(r))) continue;
          seen.add(ci(r));
          recipients.push(r);
          const code = this.codeOf(r);
          if (code === CODE.NextHopOutside || (code === CODE.Unknown && this.provenOutside(g, k, entryOf(g.Status, entries, k, g.Rcpts.length)))) proven.push(r);
        }
      }
      let host = this.cap(isEmpty(peer) ? x.ServerIp : peer, NAME_CAP);
      if (host.length === 0) host = this.X("UnknownHost");
      const connector = this.cap(x.Connector, 80);
      const count = recipients.length;
      if (inside) {
        this.make("PassedToServer", x, "done", this.X("PassedToServer", "server", this.disp(peer), "n", String(Math.max(1, count))), "", ...group.slice(1));
        return;
      }
      if (proven.length > 0) {
        const who = this.names(proven);
        const outside = this.make("SentOutsideAccepted", x, "done", this.X("SentOutsideAccepted", "recipients", who, "host", host), this.XSub("SentOutsideAccepted"), ...group.slice(1));
        this.addDashed(host, true, proven, outside);
        const provenKeys = new Set(proven.map(ci));
        const rest = recipients.filter(r => !provenKeys.has(ci(r)));
        if (rest.length > 0) this.handed(x, null, host, connector, rest);
        return;
      }
      this.handed(x, group, host, connector, recipients);
    }

    handed(x, group, host, connector, recipients) {
      const peer = x.Peer;
      const online = (connector.length > 0 && ONLINE_RX.test(connector)) || recipients.some(r => this.codeOf(r) === CODE.NextHopExchangeOnline);
      const edge = !online && (recipients.some(r => this.codeOf(r) === CODE.NextHopEdge) || ((x.Flags & FLAG_EDGE) !== 0 && !isEmpty(peer)));
      let id = "HandedToUncollectedServer", text, sub = "";
      if (online) text = this.X("HandedToExchangeOnline", "connector", connector);
      else if (edge) { id = "HandedToUncollectedServer"; text = this.X("SentToEdge", "edge", host); sub = this.XSub("SentToEdge"); }
      else {
        text = connector.length > 0 ? this.X("HandedToUncollectedServer", "host", host, "connector", connector) : this.X("HandedToUncollectedServerNoConnector", "host", host);
        sub = this.XSub("HandedToUncollectedServer");
      }
      let at;
      if (group !== null) at = this.make(id, x, "done", text, sub, ...group.slice(1));
      else {
        // The recipients of the same hand-off that the logs do not prove outside: a second sentence, the events are with the first.
        at = this.newItem({ Id: id, Mark: "done", Text: text, Sub: sub, Ms: x.Ms, Server: x.Server, Step: x });
        if (this.items.length < STEP_CAP) this.items.push(at);
      }
      this.addDashed(host, false, recipients, at);
    }

    addDashed(host, outside, recipients, at) {
      let d = this.dashed.find(e => e.At === at && ci(e.Host) === ci(host));
      if (!d) { d = { Host: host, Outside: false, Rcpts: [], Ms: at.Ms, At: at, Sending: 0, Keys: new Set() }; this.dashed.push(d); }
      d.Outside = d.Outside || outside;
      for (const r of recipients) if (!d.Keys.has(ci(r))) { d.Keys.add(ci(r)); d.Rcpts.push(r); }
    }

    // ------------------------------------------------------------------ delays

    reasonKey(x) { return this.cap(x.Status ?? "", 80); }

    recipientKey(x) {
      if (x.Rcpts.length > 50) return x.Rcpts.length + ":" + x.Rcpts.slice(0, 3).join(";");
      return x.Rcpts.map(r => [ci(r), r]).sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)).map(p => p[1]).join(";");
    }

    reasonWords(status) {
      if (isBlank(status)) return "";
      const w = words(this.book, status);
      if (!isEmpty(w)) return w;
      const known = reasonOf(status);
      return this.cap(known.length > 0 ? known : status, 200);
    }

    endKind(y) {
      switch (y.Event) {
        case "DELIVER": return "delivered";
        case "SEND": case "SENDEXTERNAL": return "sent";
        case "FAIL": case "DELIVERFAIL": case "BADMAIL": case "POISONMESSAGE": case "SUBMITFAIL": case "RESUBMITFAIL": return "given up";
        case "DROP": return isExpansion(y.Status) ? null : "given up";
        default: return null;
      }
    }

    deferred(i, x, submit) {
      const T = this.T;
      const keyOf = s => (submit ? "submit" : "defer") + "|" + this.short(s.Server) + "|" + (s.Connector ?? "") + "|" + this.reasonKey(s) + "|" + this.recipientKey(s) + "|" + s.Sub;
      const key = keyOf(x);
      const group = [x];
      for (let k = i + 1; k < T.length; k++) {
        const y = T[k];
        if (this.used.has(y)) continue;
        const same = submit ? (y.Event === "SUBMITDEFER" || y.Event === "RESUBMITDEFER") : y.Event === "DEFER";
        if (same && keyOf(y) === key) group.push(y);
      }
      const last = group[group.length - 1];
      const n = group.length;
      const length = duration(last.Ms - x.Ms);
      const recipients = this.distinctList(group.flatMap(g => g.Rcpts));
      const reason = this.reasonWords(x.Status);

      let endKind = "waiting", end = null;
      const set = new Set(recipients.map(ci));
      for (const y of T) {
        if (y.Ms < last.Ms || group.includes(y)) continue;
        const kind = this.endKind(y);
        if (kind === null || !y.Rcpts.some(r => set.has(ci(r)))) continue;
        endKind = kind; end = y;
        break;
      }
      const endText = endKind === "delivered" ? this.XSub("EndDelivered", "time", this.clock(end)) : endKind === "sent" ? this.XSub("EndSent", "time", this.clock(end))
        : endKind === "given up" ? this.XSub("EndGivenUp", "time", this.clock(end)) : this.XSub("EndWaiting");
      const why = reason.length > 0 ? this.XSub("Reason", "reason", reason) : "";
      let text, sub;
      if (submit) {
        text = this.X("MailboxSubmitDelayed");
        const tries = n > 1 ? this.XSub("Tries", "n", String(n), "duration", length) : "";
        sub = [why, tries, endText].filter(s => s.length > 0).join(" ");
      } else {
        let verb, target;
        if (x.Source === "SMTP") {
          verb = this.X("VerbReach");
          const peer = !isEmpty(x.Peer) && this.short(x.Peer) !== this.short(x.Server) ? this.cap(x.Peer) : "";
          target = peer.length > 0 ? peer : this.X("TargetNextServer");
        } else { verb = this.X("VerbDeliverTo"); target = this.names(recipients); }
        text = n > 1 ? this.X("Deferred", "verb", verb, "target", target, "n", String(n), "duration", length) : this.X("DeferredOnce", "verb", verb, "target", target);
        sub = [why, endText].filter(s => s.length > 0).join(" ");
      }
      this.make(submit ? "MailboxSubmitDelayed" : "Deferred", x, endKind === "given up" ? "problem" : "waiting", text, sub, ...group.slice(1));
    }

    // ------------------------------------------------------------------ delivery

    delivered(i, x) {
      const T = this.T;
      const group = [x];
      let lastMs = x.Ms;
      for (let k = i + 1; k < T.length; k++) {
        const y = T[k];
        if (y.Ms - lastMs > 2000) break;
        if (this.used.has(y) || y.Event !== "DELIVER" || this.short(y.Server) !== this.short(x.Server) || y.Sub !== x.Sub) continue;
        group.push(y); lastMs = y.Ms;
      }
      const mailboxes = this.distinctList(group.flatMap(g => g.Rcpts));
      const folders = new Map(), order = [], counted = new Set();
      for (const g of group)
        for (let k = 0; k < g.Rcpts.length; k++) {
          if (counted.has(ci(g.Rcpts[k]))) continue;
          counted.add(ci(g.Rcpts[k]));
          const folder = movedTo(g.Status, k, g.Rcpts.length);
          if (folder === null) continue;
          const c = folders.get(folder) || 0;
          if (c === 0) order.push(folder);
          folders.set(folder, c + 1);
        }
      const n = Math.max(mailboxes.length, this.recipientCount(group));
      const sub = order.map(f => this.XSub("Delivered", "k", String(folders.get(f)), "folder", this.cap(f, 80))).join(" ");
      this.make("Delivered", x, "done", this.X("Delivered", "n", String(n)), sub, ...group.slice(1));
    }

    duplicate(x) {
      this.make("DuplicateIgnored", x, "done", this.X("DuplicateIgnored", "recipient", this.names(this.distinctList(x.Rcpts))), "");
    }

    // ------------------------------------------------------------------ failures

    kindOfCode(code) {
      switch (code) {
        case CODE.RejectedByTransportRule: return "Rule";
        case CODE.RejectedByDestination: return "Destination";
        case CODE.RecipientNotFound: return "NotFound";
        case CODE.MailboxFull: return "Full";
        case CODE.NotAllowed: return "NotAllowed";
        case CODE.Expired: return "Expired";
        default: return "Other";
      }
    }

    kindOf(x, recipient, entry) {
      const code = this.codeOf(recipient);
      if (code !== CODE.Unknown) return this.kindOfCode(code);
      const t = entry ?? "";
      if (includesCI(t, "TRANSPORT.RULES")) return "Rule";
      if (includesCI(t, "RecipientNotFound") || includesCI(t, "ExRecipNotFound") || NOT_FOUND_RX.test(t)) return "NotFound";
      if (includesCI(t, "mailbox full") || includesCI(t, "QuotaExceeded") || FULL_RX.test(t)) return "Full";
      if (includesCI(t, "QUEUE.Expired") || EXPIRED_RX.test(t)) return "Expired";
      if (includesCI(t, "RESOLVER.RST.") || NOT_ALLOWED_RX.test(t)) return "NotAllowed";
      if (x.Source === "SMTP" && !isEmpty(x.Peer) && this.short(x.Peer) !== this.short(x.Server) && trimStart(t).startsWith("5")) return "Destination";
      return "Other";
    }

    quoted(entry, kind) {
      let t = clean(entry ?? "");
      const semi = t.indexOf(";");
      if (kind === "Rule" && semi >= 0) t = trim(t.slice(semi + 1));
      return this.cap(t, 250);
    }

    failed(x) {
      const entries = splitEntries(x.Status);
      const groups = [], byKey = new Map();
      const rcpts = x.Rcpts.length === 0 ? [""] : x.Rcpts;
      for (let k = 0; k < rcpts.length; k++) {
        const entry = x.Rcpts.length === 0 ? x.Status : entryOf(x.Status, entries, k, x.Rcpts.length);
        const kind = this.kindOf(x, rcpts[k], entry);
        const gk = kind + "|" + this.cap(entry ?? "", 120);
        let g = byKey.get(gk);
        if (!g) { g = { key: gk, kind, entry, list: [] }; byKey.set(gk, g); groups.push(g); }
        if (rcpts[k].length > 0) g.list.push(rcpts[k]);
      }
      let first = true;
      for (const g of groups) {
        const kind = g.kind, entry = g.entry;
        const who = g.list.length > 0 ? this.names(this.distinctList(g.list)) : "";
        let key, text, sub = "";
        const quote = this.quoted(entry, kind);
        const reasonGiven = quote.length > 0 ? this.XSub("ReasonGiven", "text", quote) : "";
        switch (kind) {
          case "Rule": key = "FailRejectedByTransportRule"; text = this.X(key, "recipients", who); sub = reasonGiven; break;
          case "Destination":
            key = "FailRejectedByDestination"; text = this.X(key, "recipients", who, "host", this.cap(isEmpty(x.Peer) ? x.ServerIp : x.Peer)); sub = reasonGiven; break;
          case "NotFound": key = "FailRecipientNotFound"; text = this.X(key, "recipients", who); break;
          case "Full": key = "FailMailboxFull"; text = this.X(key, "recipients", who); break;
          case "NotAllowed": {
            const why = words(this.book, entry);
            key = "FailNotAllowed";
            text = isEmpty(why) ? this.X("FailNotAllowedPlain", "recipients", who) : this.X(key, "recipients", who, "why", why);
            sub = reasonGiven;
            break;
          }
          case "Expired": {
            const mine = new Set(g.list.map(ci));
            let begin = null;
            for (const y of this.T) if (y.Event === "DEFER" && y.Ms <= x.Ms && y.Rcpts.some(r => mine.has(ci(r))) && (begin === null || y.Ms < begin.Ms)) begin = y;
            key = "FailExpired";
            text = begin === null ? this.X("FailExpiredPlain", "recipients", who) : this.X(key, "recipients", who, "duration", duration(x.Ms - begin.Ms));
            break;
          }
          default: key = "FailCouldNot"; text = this.X(key, "recipients", who); sub = reasonGiven; break;
        }
        if (first) { this.make("Failed", x, "problem", text, sub); first = false; }
        else if (this.items.length < STEP_CAP) this.items.push(this.newItem({ Id: "Failed", Mark: "problem", Text: text, Sub: sub, Ms: x.Ms, Server: x.Server, Step: x }));
      }
    }

    submitFailed(x) {
      const reason = this.reasonWords(x.Status);
      this.make("MailboxSubmitFailed", x, "problem", this.X("MailboxSubmitFailed"), reason.length > 0 ? this.XSub("Reason", "reason", reason) : "");
    }

    report(x) {
      const kindKey = this.dsnKind === "delay" ? "KindDelay" : this.dsnKind === "delivery" ? "KindDelivery" : "KindNonDelivery";
      const to = this.cap(x.Rcpts.length ? x.Rcpts[0] : x.Sender, 80);
      this.make("ReportSent", x, "done", this.X("ReportSent", "kind", this.X(kindKey), "sender", to), "");
    }

    dropped(x) {
      const n = x.Rcpts.length;
      if (n === 0) { this.fold(x); return; }
      const entries = splitEntries(x.Status);
      const deleted = [], design = [];
      let expansion = false, attached = false;
      for (let k = 0; k < n; k++) {
        const entry = entryOf(x.Status, entries, k, n);
        if (isExpansion(entry)) {
          expansion = true;
          const li = this.listItem.get(ci(x.Rcpts[k]));
          if (!attached && li !== undefined) { this.take(li, x); attached = true; }
        } else if (isSuppression(entry)) design.push([x.Rcpts[k], this.designReason(entry)]);
        else deleted.push(x.Rcpts[k]);
      }
      let made = false;
      const reasons = [];
      for (const p of design) if (!reasons.includes(p[1])) reasons.push(p[1]);
      for (const reason of reasons) {
        const text = this.X("NotSentByDesign", "reason", reason);
        if (!made) { this.make("NotSentByDesign", x, "done", text, ""); made = true; }
        else if (this.items.length < STEP_CAP) this.items.push(this.newItem({ Id: "NotSentByDesign", Mark: "done", Text: text, Ms: x.Ms, Server: x.Server, Step: x }));
      }
      if (deleted.length > 0) {
        const text = this.X("DeletedByRuleOrAgent", "recipients", this.names(this.distinctList(deleted)));
        if (!made) { this.make("DeletedByRuleOrAgent", x, "problem", text, this.XSub("DeletedByRuleOrAgent")); made = true; }
        else if (this.items.length < STEP_CAP) this.items.push(this.newItem({ Id: "DeletedByRuleOrAgent", Mark: "problem", Text: text, Sub: this.XSub("DeletedByRuleOrAgent"), Ms: x.Ms, Server: x.Server, Step: x }));
      }
      if (!made) {
        if (attached) this.used.add(x);
        else if (expansion) this.fold(x);
      }
    }

    designReason(entry) {
      if (entry.includes("RESOLVER.OOF.IntToExt") || entry.includes("RESOLVER.MSGTYPE.AR")) return this.X("DesignAutoReply");
      if (entry.includes("RESOLVER.MSGTYPE.AF")) return this.X("DesignAutoForward");
      if (entry.includes("RESOLVER.MER.Suppressed")) return this.X("DesignSuppressed");
      return this.cap(readable(entry), 120);
    }

    // ------------------------------------------------------------------ SMTP conversations

    attachSessions() {
      const ignoringCase = (this.R.mk & MARK.SmtpLinkedIgnoringCase) !== 0;
      for (const s of this.O) {
        let target = null;
        const linked = s.Linked >= 0 ? this.T[s.Linked] : null;
        if (linked) target = this.owner.get(linked) || null;
        const tech = this.techOf(s);
        if (ignoringCase) tech.detail = (tech.detail + " | linked to this message ignoring letter case").replace(/^[ |]+/, "");
        if (target === null) {
          if (this.items.length >= STEP_CAP) { this.truncated++; continue; }
          const item = this.newItem({ Id: "SmtpSessionLinked", Mark: "done", Ms: s.Ms, Server: s.Server, Fold: true, TechTotal: 1, Step: s });
          item.Tech.push(tech);
          this.items.push(item);
          continue;
        }
        target.TechTotal++;
        if (target.Tech.length < TECH_CAP) target.Tech.push(tech);
      }
    }

    // ------------------------------------------------------------------ the marks of the message

    contradictory() {
      const ends = new Map();
      const note = (r, kind) => { const k = ci(r); let e = ends.get(k); if (!e) { e = { name: r, kinds: new Set() }; ends.set(k, e); } e.kinds.add(kind); };
      for (const x of this.T) {
        const entries = x.Event === "DROP" ? splitEntries(x.Status) : null;
        for (let k = 0; k < x.Rcpts.length; k++) {
          let kind = null;
          if (x.Event === "DELIVER") kind = "delivered";
          else if (x.Event === "FAIL" || x.Event === "DELIVERFAIL") kind = "failed";
          else if (x.Event === "POISONMESSAGE") kind = "poison";
          else if (x.Event === "DROP") {
            const e = entryOf(x.Status, entries, k, x.Rcpts.length);
            kind = isExpansion(e) ? null : isSuppression(e) ? "design" : "deleted";
          }
          if (kind !== null) note(x.Rcpts[k], kind);
        }
      }
      for (const e of ends.values()) if (e.kinds.size > 1) return e.name;
      return null;
    }

    marksAndReports() {
      const R = this.R, marks = [], reports = [];
      const mk = R.mk || 0;
      const one = (flag, id, text) => { if ((mk & flag) === 0 || isEmpty(text)) return; marks.push({ id, text }); };
      const n = Math.max(R.sn || 0, (R.sl || []).length);
      one(MARK.SeveralSendings, "SeveralSendings", bookMark(this.book, "SeveralSendings", ["n", String(Math.max(2, n))]));
      one(MARK.DifferentMessages, "DifferentMessages", bookMark(this.book, "DifferentMessages"));
      one(MARK.NotSure, "NotSure", bookMark(this.book, "NotSure"));
      if ((mk & MARK.ContradictoryEvents) !== 0)
        one(MARK.ContradictoryEvents, "ContradictoryEvents", bookMark(this.book, "ContradictoryEvents", ["recipient", this.cap(this.contradictory() ?? this.X("SomeRecipient"), 80)]));
      one(MARK.CutInStorage, "CutInStorage", bookMark(this.book, "CutInStorage"));
      const reportedBy = this.str(R.rb), reportOf = this.str(R.ro);
      if (!isEmpty(reportedBy))
        reports.push({ kind: this.dsnKind === "delay" ? "DelayReport" : this.dsnKind === "delivery" ? "DeliveryReport" : "NonDeliveryReport", identity: reportedBy, direction: "received" });
      if (!isEmpty(reportOf)) {
        const kind = (mk & MARK.DelayReport) !== 0 ? "DelayReport" : (mk & MARK.JournalReport) !== 0 ? "JournalReport"
          : (mk & MARK.ApprovalRequest) !== 0 ? "ApprovalRequest" : (mk & MARK.NonDeliveryReport) !== 0 ? "NonDeliveryReport" : "Report";
        reports.push({ kind, identity: reportOf, direction: "of" });
      }
      return { marks, reports };
    }

    // ------------------------------------------------------------------ output

    timeOfMs(ms, offset) { return ms > 0 ? Math.floor(ms / 1000) + offset : null; }

    itemJson(it) {
      const o = { id: it.Id, mark: it.Mark, time: this.time(it.Step), ms: ((it.Ms % 1000) + 1000) % 1000, text: it.Text, sub: it.Sub };
      const hover = this.hover(isEmpty(it.Sub) ? it.Text : it.Text + "\n" + it.Sub);
      if (hover !== null) o.hover = hover;
      if (it.Fold) o.fold = true;
      if (it.Members !== null) o.members = { total: it.MemberTotal, list: it.Members };
      o.tech = it.Tech.map(t => { const e = { event: t.event ?? "", source: t.source ?? "", id: t.id ?? "" }; if (!isEmpty(t.detail)) e.detail = t.detail; return e; });
      if (it.TechTotal > it.Tech.length) o.techTotal = it.TechTotal;
      return o;
    }

    // The sendings of the route: a new one begins at each entry into the organization (a mailbox submission, or mail received from a host that is not a
    // collected server) after the first. The result model replaces this with its own sendings when it gives them.
    assignSendings() {
      let number = 1, entered = false;
      for (const it of this.items) {
        const entry = it.Id === "SubmittedByMailbox" || it.Id === "ReceivedFromOutside";
        if (entry && entered) number++;
        if (entry) entered = true;
        it.Sending = number;
      }
    }

    // Events that only describe the machinery are one folded step per run; those after the last step of a sending belong to that step.
    foldRuns() {
      const merged = [];
      for (const it of this.items) {
        const prev = merged.length > 0 ? merged[merged.length - 1] : null;
        if (it.Id === "FoldedTechnical" && prev !== null && prev.Id === "FoldedTechnical" && prev.Sending === it.Sending && this.short(prev.Server) === this.short(it.Server)) this.absorb(prev, it);
        else merged.push(it);
      }
      this.items = merged;
      for (const sending of Array.from(new Set(this.items.map(i => i.Sending)))) {
        const mine = this.items.filter(i => i.Sending === sending);
        let lastVisible = -1;
        for (let k = mine.length - 1; k >= 0; k--) if (mine[k].Id !== "FoldedTechnical") { lastVisible = k; break; }
        if (lastVisible < 0) continue;
        for (let k = lastVisible + 1; k < mine.length; k++) { this.absorb(mine[lastVisible], mine[k]); this.items.splice(this.items.indexOf(mine[k]), 1); }
      }
    }

    absorb(into, from) {
      for (const t of from.Tech) if (into.Tech.length < TECH_CAP) into.Tech.push(t);
      into.TechTotal += from.TechTotal;
    }

    write() {
      if (this.items.length === 0 && this.dashed.length === 0) return null;
      const R = this.R, book = this.book;
      this.assignSendings();
      this.foldRuns();
      const list = (R.sl || []).map(([number, start]) => ({ Number: number, StartMs: start }));
      const starts = list.length > 0 ? list.slice().sort((a, b) => a.StartMs - b.StartMs) : null;
      if (starts !== null)
        for (const it of this.items) {
          let pick = starts[0];
          for (const s of starts) if (s.StartMs <= it.Ms) pick = s;
          it.Sending = pick.Number > 0 ? pick.Number : starts.indexOf(pick) + 1;
        }
      for (const d of this.dashed) d.Sending = d.At.Sending;
      const out = { sendings: [] };
      const numbers = Array.from(new Set(this.items.map(i => i.Sending).concat(this.dashed.map(d => d.Sending)))).sort((a, b) => a - b);
      for (const sending of numbers) {
        const mine = this.items.filter(i => i.Sending === sending);
        const startMs = mine.length > 0 ? Math.min(...mine.map(i => i.Ms)) : Math.min(...this.dashed.filter(d => d.Sending === sending).map(d => d.Ms));
        const sendingJson = { n: sending, start: startMs > 0 ? Math.floor(startMs / 1000) + this.offsetNear(startMs, mine) : null, blocks: [] };
        const servers = [];
        for (const it of mine) { const s = this.short(it.Server); if (!servers.includes(s)) servers.push(s); }
        for (let b = 0; b < servers.length; b++) {
          const steps = mine.filter(i => this.short(i.Server) === servers[b]);
          const first = steps[0];
          const name = this.disp(first.Server), time = this.clock(first.Step);
          let header;
          if (first.Header) header = this.X("BlockFromServer", "server", name, "from", this.disp(first.From), "time", time);
          else if (b === 0) {
            const origin = steps.map(s => s.Origin).find(o => !isEmpty(o));
            header = isEmpty(origin) ? this.X("BlockFirstNoOrigin", "server", name, "time", time) : this.X("BlockFirst", "server", name, "time", time, "origin", origin);
          } else header = this.X("BlockPlain", "server", name, "time", time);
          const block = { kind: "server", server: name, header };
          const headerHover = this.hover(header);
          if (headerHover !== null) block.hover = headerHover;
          block.time = this.time(first.Step);
          block.steps = steps.map(s => this.itemJson(s));
          sendingJson.blocks.push(block);
        }
        for (const d of this.dashed.filter(e => e.Sending === sending)) {
          const block = { kind: d.Outside ? "outside" : "notCollected", server: d.Host };
          const dashedHeader = d.Outside ? this.X("BlockOutside", "host", d.Host) : this.X("BlockNotCollected", "host", d.Host);
          block.header = dashedHeader;
          const dashedHover = this.hover(dashedHeader);
          if (dashedHover !== null) block.hover = dashedHover;
          block.steps = [{ id: "EndOfRoute", mark: "unknown", time: null, text: this.X("BlockEnd", "recipients", this.names(d.Rcpts)), sub: "", tech: [] }];
          sendingJson.blocks.push(block);
        }
        out.sendings.push(sendingJson);
      }
      const { marks, reports } = this.marksAndReports();
      out.marks = marks;
      out.reports = reports;
      const above = this.above();
      if (above.length > 0) out.above = above;
      if (this.unknownEvents.size > 0) out.unknownEvents = Array.from(this.unknownEvents).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0)).slice(0, 20);
      if (this.truncated > 0) out.truncated = this.truncated;
      return out;
    }

    // The wall-clock offset of a sending start: the one of the step that holds the earliest time.
    offsetNear(ms, mine) {
      for (const it of mine) if (it.Ms === ms) return it.Step.Offset;
      for (const d of this.dashed) if (d.Ms === ms) return d.At.Step.Offset;
      return this.z;
    }

    above() {
      const R = this.R;
      if (this.items.length === 0 || isEmpty(R.ab)) return "";
      let first = this.items[0], last = this.items[0];
      for (const i of this.items) { if (i.Ms < first.Ms) first = i; if (i.Ms > last.Ms) last = i; }
      return this.X("Above", "start", this.clock(first.Step), "result", R.ab, "end", this.clock(last.Step), "duration", duration(last.Ms - first.Ms));
    }
  }

  // A value of the logs as one line of printable text.
  function clean(text) {
    if (isEmpty(text)) return "";
    return trim(text.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, " "));
  }

  // The chronology of a message from its compact data, as the object the page draws (sendings, marks, reports, above); null when the data holds
  // nothing to tell or cannot be read. context: { book: newBook(reasons), collected: Set of the case-folded short names of the collected servers }.
  function compose(data, context) {
    if (!data || data.v !== DATA_VERSION || !Array.isArray(data.t) || !context || !context.book || context.book.texts.size === 0) return null;
    const started = performance.now();
    try { return new Composer(data, context).run(); } catch { return null; } finally { root.chronology.lastMs = performance.now() - started; }
  }
  // The short names of the servers whose logs are collected (the first label of each name, in lower case), folded for comparison.
  function collectedSet(names) {
    const set = new Set();
    for (const n of names || []) { const dot = String(n).indexOf("."); set.add(ci(lowerInv(dot < 0 ? String(n) : String(n).slice(0, dot)))); }
    return set;
  }

  // The book of the page and its collected servers are read once, when the page starts its modules; of(data) is what the messages module calls.
  let context = null;
  const of = data => (context ? compose(data, context) : null);
  // lastMs: the time the last composition took (read by the measurements).
  root.chronology = { lastMs: 0, EVENTS, DATA_VERSION, newBook, compose, collectedSet, words, duration, format, lowerInv, ci, of };
  (__exl.modules = __exl.modules || []).push({ name: "chronology", init(api) { context = { book: newBook(api.reasons), collected: collectedSet(api.meta.configuredServers) }; } });
})();
