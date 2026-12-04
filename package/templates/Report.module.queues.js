// Page module "queues": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the queue history of ext.queues (the report) or of /api/queues (the portal, read when the tab opens): per server, the queue length over time,
// the typical week, the days, the peaks, the destinations and the pressure indicators. A figure measured by the server (queue log) and an estimate made from the
// stored mail events are never drawn on one axis.
(__exl.modules = __exl.modules || []).push({ name: "queues", init(api) {
  const TEXT = {
    tab: "Queues over time",
    intro: "How full the queues of each server were over time. One card per server: the server in focus, or the one with the highest queue, is open. Measured figures come from the queue log of the server, or, when it has none, from the performance counters of its collector set and from its performance log when that source is on, one figure per minute. Estimates are made from the stored mail events and are drawn apart.",
    unavailable: reason => `This part of the report is not available: ${reason}. The rest of the report is complete.`,
    noServers: "No server of this report has queue figures or mail in this period.",
    measured: "Measured", estimate: "Estimate",
    noMeasurement: "No queue measurement for this server.",
    sourceName: { 1: "queue log", 2: "performance log", 5: "performance counters" }, measuredFrom: names => `measured from the ${names.join(" and the ")}`,
    overTime: "Queues over time", overTimeHelp: "Messages in the queues of the server: average, maximum and 95th percentile of each hour.",
    profiles: "Profiles", week: "Typical week", weekHelp: "Highest queue of each hour, averaged over the weeks of the period.",
    days: "Day by day", daysHelp: "Highest queue of each day, the daily average, and the median of the last 7 days.",
    peaks: "Peaks", peaksHelp: threshold => `The hours with the highest queue. Minutes above ${threshold} ${threshold === 1 ? "message" : "messages"} are about, from the hour's histogram.`,
    destinations: "Destinations", destinationsHelp: "Next hops with the longest queue when a connection to them started. A connection opens only when there is something to send.",
    indicators: "Pressure indicators", indicatorsHelp: days => `Estimates from the stored mail events. Time in server is read for the last ${days === 1 ? "day" : `${days} days`} of the period only.`,
    indicatorsMeasured: "Deferrals and time in server are estimates from the stored mail events. Back pressure is measured by the performance counters of this server for the hours in which they show it; the answers 452 4.3.1 are counted only for the other hours. The counter shows only a pressure that lasts more than about five minutes: a shorter one is an estimate from those answers.",
    noValue: (list) => `No measurement of back pressure from ${list.map(p => `${p.process} (${p.hours} ${p.hours === 1 ? "hour" : "hours"})`).join(", ")}: not running or not read. Those hours are not fully measured.`,
    deferrals: "Deferrals per hour", timeInServer: "Time in server (95th percentile)", backPressure: "Answers 452 4.3.1 (back pressure) per hour",
    legendAvg: "Average", legendMax: "Maximum", legendP95: "95th percentile", legendBack: "Back pressure", legendStart: "Transport service started",
    legendMail: "Mail handled per hour", focusHour: "Hour opened by the link",
    pressure: "Back pressure", estimateWord: "estimate", measuredWord: "measured", mixedWord: "measured, estimate for the other hours",
    backPressureMeasured: "Back pressure, longest sustained time in the hour", sustained: "Measured by the performance counters: the longest time the transport had been under back pressure at a moment of the hour, counted from when the pressure began (it may have begun before the hour). A pressure that lasts through several hours is not counted again in each.",
    healthAt: "Health of {server} at that hour", messagesAt: "messages of that hour", pressureAt: "Back pressure, {from} to {to}",
    other: "Other destinations", poison: "Poison messages at most", noChart: "Not enough data to draw this.",
    peaksClick: "Click an hour to open the messages of that hour on this server.", pressureSummary: "deferrals, time in server, answers 452 4.3.1: estimates from the logs",
    database: "Queue database (mail.que)",
    databaseHelp: "Size of the file at each hourly collection, and the free space of its volume. The file grows with a backlog and does not shrink by itself.",
    databaseNone: "No size collected yet",
    databaseNoneHelp: "The size of mail.que is read at each collection, once -Mode Discover has recorded where the file is (Sources.QueueDatabaseSize). Nothing was read for this server yet.",
    databaseOutside: since => `No size was read in this period. The first reading is from ${since}.`,
    databaseOne: "Only one reading so far: the curve needs two.",
    databaseSize: "Size of mail.que", databaseFree: "Free space of its volume", databaseSince: since => `Read since ${since}.`,
    databaseNow: (size, free, total) => `now ${size}${free == null ? "" : `, ${free} free${total ? ` of ${total}` : ""}`}`,
    cols: { hour: "Hour", max: "Highest", above: "Minutes above", submission: "Submission queue", largest: "Largest delivery queue", messages: "Mail that hour",
            hop: "Next hop", sessions: "Connections", failed: "Failed", sent: "Messages sent", bytes: "Bytes sent", queueMax: "Longest queue" }
  };
  const NS = "http://www.w3.org/2000/svg", DAY = 86400, MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  const svg = (tag, attrs, text) => { const n = document.createElementNS(NS, tag); for (const k of Object.keys(attrs || {})) n.setAttribute(k, String(attrs[k])); if (text != null) n.textContent = text; return n; };
  const pad = n => String(n).padStart(2, "0");
  const fmt1 = n => (Math.round(n * 10) / 10).toLocaleString("en-GB", { maximumFractionDigits: 1 });
  const when = s => { const d = new Date(s * 1000); return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())} ${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}`; };
  const dayText = s => { const d = new Date(s * 1000); return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`; };
  const dayLabel = s => { const d = new Date(s * 1000); return `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}`; };
  // The labels of the time axis: up to three days, a tick on each round hour of a step that fits (1, 2, 3, 6 or 12 hours), labelled with its day and its hour;
  // then each day once at its midnight (every second or third day when there are too many). A label is never repeated and always says which day it is.
  const HOUR_STEPS = [1, 2, 3, 6, 12];
  function hourTicks(t0, t1, count) {
    const span = t1 - t0;
    for (const hours of HOUR_STEPS) {
      const step = hours * 3600, first = Math.ceil(t0 / step) * step, ticks = [];
      for (let t = first; t <= t1; t += step) ticks.push(t);
      if (ticks.length > count && hours !== HOUR_STEPS[HOUR_STEPS.length - 1]) continue;
      return ticks.map(t => {
        const at = (t - t0) / span;
        return { t, label: `${dayLabel(t)} ${pad(new Date(t * 1000).getUTCHours())}:00`, anchor: at < 0.05 ? "start" : at > 0.95 ? "end" : "middle" };
      });
    }
    return [];
  }
  function axisTicks(t0, t1, count, centered) {
    const span = Math.max(1, t1 - t0);
    if (span <= 3 * DAY && !centered) return hourTicks(t0, t1, count);
    const first = Math.ceil(t0 / DAY) * DAY, days = [];
    for (let t = first; t < t1; t += DAY) days.push(t);
    if (!days.length) return [];
    const step = Math.max(1, Math.ceil(days.length / Math.max(2, count)));
    const labels = [];
    for (let i = 0; i < days.length; i += step) labels.push({ t: centered ? days[i] + DAY / 2 : days[i], label: dayLabel(days[i]), anchor: "middle" });
    return labels;
  }
  // The ticks of the vertical axis: whole numbers on a step of 1, 2 or 5 times a power of ten, about four intervals, the top at least 1.
  function niceAxis(max, wanted = 4) {
    const top = Math.max(1, Number.isFinite(max) ? max : 1), raw = top / wanted, p = Math.pow(10, Math.floor(Math.log10(raw))), f = raw / p;
    const step = Math.max(1, (f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10) * p), last = Math.ceil(top / step - 1e-9) * step, ticks = [];
    for (let v = 0; v <= last + step / 2; v += step) ticks.push(v);
    return { top: last, ticks };
  }
  const text = (value, fallback = "") => value == null || value === "" ? fallback : String(value);
  const durationText = ms => api.duration(ms);

  api.css(`
.q-wrap { display:grid; gap:16px; }
.q-server { border:1px solid var(--cp-border); border-radius:14px; background:var(--cp-surface); scroll-margin-top:64px; }
.q-server > summary { cursor:pointer; padding:12px 16px; font-weight:600; display:flex; gap:10px; align-items:center; flex-wrap:wrap; }
.q-server > div { padding:4px 16px 16px; display:grid; gap:18px; }
.q-block h4 { margin:0 0 2px; font-size:14px; } .q-block p { margin:0 0 8px; font-size:12.5px; color:var(--cp-text-muted); }
.q-empty { border:1px dashed var(--cp-border-strong); border-radius:12px; padding:12px 14px; }
.q-chart { position:relative; max-width:100%; overflow-x:auto; }
.q-chart svg { display:block; width:100%; height:auto; min-width:420px; }
.q-chart svg text { fill:var(--cp-text-muted); font:11px "Segoe UI", system-ui, sans-serif; }
.q-chart .q-grid { stroke:var(--cp-border); stroke-width:1; } .q-chart .q-axis { stroke:var(--cp-border-strong); stroke-width:1; }
.q-chart .q-band { fill:var(--cp-accent-soft); } .q-chart .q-max { fill:none; stroke:var(--cp-accent); stroke-width:1.8; }
.q-chart .q-avg { fill:none; stroke:var(--cp-text-muted); stroke-width:1.4; } .q-chart .q-p95 { fill:none; stroke:var(--cp-link); stroke-width:1.4; stroke-dasharray:5 3; }
.q-chart .q-hit { fill:var(--cp-accent-soft); stroke:var(--cp-accent); stroke-width:1.5; }
.q-chart .q-ep { fill:var(--cp-warning-soft); stroke:var(--cp-warning); stroke-width:1; stroke-dasharray:3 3; }
.q-chart .q-start { stroke:var(--cp-text-soft); stroke-width:1.5; } .q-chart .q-mail { fill:var(--cp-neutral-soft); }
.q-chart .q-bar { fill:var(--cp-accent); } .q-chart .q-est { fill:none; stroke:var(--cp-link); stroke-width:1.6; stroke-dasharray:5 3; } .q-chart .q-estbar { fill:var(--cp-link); fill-opacity:.55; }
.q-chart .q-median { fill:none; stroke:var(--cp-text); stroke-width:1.6; }
.q-chart .q-size { fill:none; stroke:var(--cp-accent); stroke-width:1.8; } .q-chart .q-room { fill:none; stroke:var(--cp-link); stroke-width:1.6; }
.q-chart .q-cursor { stroke:var(--cp-text); stroke-width:1; opacity:.5; } .q-chart .q-cell { fill:var(--cp-accent); } .q-chart .q-cellbase { fill:var(--cp-neutral-soft); }
.q-chart:focus-within svg { outline:2px solid var(--cp-link); outline-offset:2px; }
.q-tip { position:absolute; pointer-events:none; background:var(--cp-text); color:var(--cp-surface); padding:5px 8px; border-radius:7px; font-size:12px; white-space:pre-line; z-index:3; max-width:280px; }
.q-legend { display:flex; gap:16px; flex-wrap:wrap; font-size:12px; color:var(--cp-text-muted); margin:4px 0 0; }
.q-legend i { display:inline-block; width:14px; height:0; border-top:2px solid; margin-right:5px; vertical-align:middle; }
.q-legend i.q-i-max { border-color:var(--cp-accent); } .q-legend i.q-i-avg { border-color:var(--cp-text-muted); } .q-legend i.q-i-p95 { border-color:var(--cp-link); border-top-style:dashed; }
.q-legend i.q-i-back { height:10px; border:1px dashed var(--cp-warning); background:var(--cp-warning-soft); } .q-legend i.q-i-start { height:10px; border-top:0; border-left:2px solid var(--cp-text-soft); width:0; }
.q-legend i.q-i-mail { height:10px; border:0; background:var(--cp-neutral-soft); }
.q-table { border-collapse:collapse; width:100%; font-size:13px; } .q-table th { text-align:left; font-weight:600; padding:5px 8px; border-bottom:1px solid var(--cp-border-strong); white-space:nowrap; }
.q-table td { padding:5px 8px; border-bottom:1px solid var(--cp-border); vertical-align:top; overflow-wrap:break-word; } .q-table .num { text-align:right; font-variant-numeric:tabular-nums; }
.q-table tr.q-click { cursor:pointer; } .q-table tr.q-click:hover { background:var(--cp-accent-soft); }
.q-table button.q-link { font:inherit; padding:0; border:0; background:none; color:var(--cp-link); cursor:pointer; text-align:left; }
.q-folds { display:grid; gap:8px; align-content:start; }
.q-fold { border:1px solid var(--cp-border); border-radius:12px; scroll-margin-top:64px; }
.q-fold > summary { display:flex; gap:6px 12px; align-items:baseline; flex-wrap:wrap; padding:9px 14px; cursor:pointer; font-size:14px; } .q-fold > summary .q-ft { font-weight:600; } .q-fold > summary .q-fs { color:var(--cp-text-muted); font-size:12px; font-weight:400; }
.q-fold > .q-fb { padding:2px 14px 14px; min-width:0; }
.q-two { display:grid; grid-template-columns:1fr 1fr; gap:18px; } @media (max-width:900px) { .q-two { grid-template-columns:1fr; } }
`);

  // ---- charts ----------------------------------------------------------------------------------------------------
  const W = 880, M = { l: 46, r: 12, t: 10, b: 24 };
  function frame(height, t0, t1, highest, yLabel, options) {
    const width = (options && options.width) || W;
    const node = svg("svg", { viewBox: `0 0 ${width} ${height}`, role: "img" });
    const iw = width - M.l - M.r, ih = height - M.t - M.b, span = Math.max(1, t1 - t0), axis = niceAxis(highest);
    const x = t => M.l + (t - t0) / span * iw, y = v => M.t + ih - v / axis.top * ih;
    for (const v of axis.ticks) {
      const yy = y(v);
      node.append(svg("line", { class: v === 0 ? "q-axis" : "q-grid", x1: M.l, x2: width - M.r, y1: yy, y2: yy }), svg("text", { x: M.l - 6, y: yy + 4, "text-anchor": "end" }, yLabel ? yLabel(v) : api.number(v)));
    }
    const n = Math.min(6, Math.max(2, Math.floor(iw / 140)));
    for (const k of axisTicks(t0, t1, n, !!(options && options.centered))) node.append(svg("text", { x: x(k.t), y: height - 6, "text-anchor": k.anchor }, k.label));
    return { node, x, y, iw, ih, height };
  }
  // The cursor: the nearest point of the series, with a text; works with the mouse and with the arrow keys.
  function interact(wrap, chart, points, describe) {
    if (!points.length) return;
    const tip = api.make("div", "q-tip"); tip.hidden = true; wrap.append(tip);
    const cursor = svg("line", { class: "q-cursor", y1: M.t, y2: chart.height - M.b }); cursor.style.display = "none"; chart.node.append(cursor);
    let at = -1;
    const show = i => {
      at = Math.max(0, Math.min(points.length - 1, i));
      const p = points[at], px = chart.x(p.t);
      cursor.setAttribute("x1", px); cursor.setAttribute("x2", px); cursor.style.display = "";
      tip.textContent = describe(p); tip.hidden = false;
      const rect = chart.node.getBoundingClientRect(), left = px / W * rect.width;
      tip.style.left = `${Math.min(Math.max(0, left + 10), Math.max(0, rect.width - 200))}px`; tip.style.top = "4px";
    };
    const hide = () => { cursor.style.display = "none"; tip.hidden = true; at = -1; };
    chart.node.addEventListener("mousemove", e => {
      const rect = chart.node.getBoundingClientRect(), vx = (e.clientX - rect.left) / rect.width * W;
      let lo = 0, hi = points.length - 1;
      while (lo < hi) { const mid = (lo + hi) >> 1; if (chart.x(points[mid].t) < vx) lo = mid + 1; else hi = mid; }
      show(lo > 0 && Math.abs(chart.x(points[lo - 1].t) - vx) < Math.abs(chart.x(points[lo].t) - vx) ? lo - 1 : lo);
    });
    chart.node.addEventListener("mouseleave", hide);
    chart.node.setAttribute("tabindex", "0");
    chart.node.addEventListener("keydown", e => {
      if (e.key === "ArrowRight") { show(at < 0 ? 0 : at + 1); e.preventDefault(); }
      else if (e.key === "ArrowLeft") { show(at < 0 ? points.length - 1 : at - 1); e.preventDefault(); }
      else if (e.key === "Escape") hide();
    });
    chart.node.addEventListener("blur", hide);
  }
  const path = (points, x, y, key) => points.map((p, i) => `${i ? "L" : "M"}${x(p.t).toFixed(1)} ${y(p[key]).toFixed(1)}`).join("");

  // The hour a link names, marked in the charts of each server (the focus option of the tab): a list of functions for each server.
  const marks = new Map();
  const addMark = (key, fn) => { if (!marks.has(key)) marks.set(key, []); marks.get(key).push(fn); };
  // The back pressure of a server: its periods come from the counters (source 5) or from the answers 452 4.3.1 (source 4); never both for one hour.
  const MEASURED = 5;
  const pressureEpisodes = server => (server.episodes || []).filter(e => e.kind === "BackPressure");
  function pressureWord(server) {
    const list = pressureEpisodes(server), measured = list.filter(e => e.source === MEASURED).length;
    if (!list.length) return server.pressure && server.pressure.measuredHours > 0 ? TEXT.measuredWord : TEXT.estimateWord;
    return measured === 0 ? TEXT.estimateWord : measured === list.length ? (hasEstimateHours(server) ? TEXT.mixedWord : TEXT.measuredWord) : TEXT.mixedWord;
  }
  const hasEstimateHours = server => (server.episodes || []).some(e => e.kind === "BackPressure" && e.source !== MEASURED);
  // The hourly series of a server with its episodes, its service starts and the mail it handled.
  function overTime(server) {
    const rows = server.hourly, step = (server.hourlyStepHours || 1) * 3600;
    const points = rows.map(r => ({ t: r[0], avg: r[1] || 0, max: r[2] || 0, p95: r[3] == null ? (r[2] || 0) : r[3] }));
    const t0 = points[0].t, t1 = points[points.length - 1].t + step;
    const highest = Math.max(...points.map(p => p.max));
    const wrap = api.make("div", "q-chart"), mail = server.volume || [], mailMax = Math.max(1, ...mail.map(v => v[1]));
    const chart = frame(210, t0, t1, highest);
    const clip = (a, b) => [Math.max(a, t0), Math.min(b, t1)];
    for (const e of server.episodes || []) {
      if (e.kind !== "BackPressure") continue;
      const [a, b] = clip(e.start, e.end == null ? e.start + 60 : e.end);
      if (b <= a) continue;
      const r = svg("rect", { class: "q-ep", x: chart.x(a), y: M.t, width: Math.max(2, chart.x(b) - chart.x(a)), height: chart.ih });
      r.append(svg("title", {}, `${TEXT.legendBack} (${e.source === MEASURED ? TEXT.measuredWord : TEXT.estimateWord}): ${when(e.start)}${e.end == null ? "" : " - " + when(e.end)}`));
      chart.node.append(r);
    }
    for (const v of mail) chart.node.append(svg("rect", { class: "q-mail", x: chart.x(v[0]), y: M.t + chart.ih - v[1] / mailMax * 18, width: Math.max(1, chart.x(v[0] + step) - chart.x(v[0]) - 1), height: v[1] / mailMax * 18 }));
    const band = points.map(p => `${chart.x(p.t).toFixed(1)} ${chart.y(p.max).toFixed(1)}`).join("L"), back = points.slice().reverse().map(p => `${chart.x(p.t).toFixed(1)} ${chart.y(p.avg).toFixed(1)}`).join("L");
    chart.node.append(svg("path", { class: "q-band", d: `M${band}L${back}Z` }), svg("path", { class: "q-avg", d: path(points, chart.x, chart.y, "avg") }),
      svg("path", { class: "q-p95", d: path(points, chart.x, chart.y, "p95") }), svg("path", { class: "q-max", d: path(points, chart.x, chart.y, "max") }));
    for (const e of server.episodes || []) {
      if (e.kind !== "ServiceStart" || e.start < t0 || e.start > t1) continue;
      const l = svg("line", { class: "q-start", x1: chart.x(e.start), x2: chart.x(e.start), y1: M.t + chart.ih - 14, y2: M.t + chart.ih });
      l.append(svg("title", {}, `${TEXT.legendStart}: ${when(e.start)}`));
      chart.node.append(l);
    }
    chart.node.setAttribute("aria-label", `${TEXT.overTime}, ${server.server}: highest ${api.number(Math.max(...points.map(p => p.max)))} ${Math.max(...points.map(p => p.max)) === 1 ? "message" : "messages"}, from ${when(t0)} to ${when(t1)}.`);
    const mailAt = new Map(mail.map(v => [v[0], v[1]]));
    interact(wrap, chart, points, p => `${when(p.t)}\n${TEXT.legendAvg} ${fmt1(p.avg)} / ${TEXT.legendMax} ${api.number(p.max)} / ${TEXT.legendP95} ${fmt1(p.p95)}${mailAt.has(p.t) ? `\n${TEXT.legendMail}: ${api.number(mailAt.get(p.t))}` : ""}`);
    wrap.prepend(chart.node);
    addMark(server.server.toLowerCase(), hour => {
      for (const old of chart.node.querySelectorAll(".q-hit")) old.remove();
      if (!(hour >= t0 && hour < t1)) return false;
      const hit = svg("rect", { class: "q-hit", x: chart.x(hour), y: M.t, width: Math.max(3, chart.x(hour + step) - chart.x(hour)), height: chart.ih });
      hit.append(svg("title", {}, `${TEXT.focusHour}: ${when(hour)}`));
      chart.node.append(hit);
      return true;
    });
    const legend = api.make("div", "q-legend");
    for (const [cls, label] of [["q-i-max", TEXT.legendMax], ["q-i-avg", TEXT.legendAvg], ["q-i-p95", TEXT.legendP95], ["q-i-back", `${TEXT.legendBack} (${pressureWord(server)})`], ["q-i-start", TEXT.legendStart], ["q-i-mail", TEXT.legendMail]]) {
      const item = api.make("span"); item.append(api.make("i", cls), document.createTextNode(label)); legend.append(item);
    }
    const out = api.make("div"); out.append(wrap, legend);
    return out;
  }

  // The size of mail.que, or the free space of its volume, at each collection: one curve and its cursor.
  function sizeCurve(server, rows, column, label, cls) {
    const step = (server.stepHours || 1) * 3600, points = rows.filter(r => r[column] != null).map(r => ({ t: r[0], v: r[column] }));
    if (points.length < 2) return null;
    const t0 = points[0].t, t1 = points[points.length - 1].t + step, chart = frame(130, t0, t1, Math.max(...points.map(p => p.v)) * 1.1, v => api.bytes(v));
    chart.node.append(svg("path", { class: cls, d: path(points, chart.x, chart.y, "v") }));
    chart.node.setAttribute("aria-label", `${label}, ${server.server}: from ${api.bytes(points[0].v)} to ${api.bytes(points[points.length - 1].v)}, ${when(t0)} to ${when(t1)}.`);
    const wrap = api.make("div", "q-chart");
    interact(wrap, chart, points, p => `${when(p.t)}\n${api.bytes(p.v)}`);
    wrap.prepend(chart.node);
    if (column === 1) addMark(server.server.toLowerCase(), hour => {
      for (const old of chart.node.querySelectorAll(".q-hit")) old.remove();
      if (!(hour >= t0 && hour < t1)) return false;
      const hit = svg("rect", { class: "q-hit", x: chart.x(hour), y: M.t, width: Math.max(3, chart.x(hour + step) - chart.x(hour)), height: chart.ih });
      hit.append(svg("title", {}, `${TEXT.focusHour}: ${when(hour)}`));
      chart.node.append(hit);
      return true;
    });
    return block(label, null, wrap);
  }

  // The folded block of the queue database of a card: what was read, as a curve of the size and a curve of the free space of the volume.
  function databaseFold(server, size) {
    if (!size) return null;
    const key = server.server.toLowerCase(), rows = size.points || [], latest = size.latest;
    const body = [api.make("p", null, TEXT.databaseHelp)];
    let summary;
    if (!latest) {
      summary = TEXT.databaseNone;
      body.push(api.make("p", null, size.since == null ? TEXT.databaseNoneHelp : TEXT.databaseOutside(dayText(size.since))));
    } else {
      summary = TEXT.databaseNow(api.bytes(latest[1]), latest[2] == null ? null : api.bytes(latest[2]), latest[3] ? api.bytes(latest[3]) : null);
      const curves = [sizeCurve(size, rows, 1, TEXT.databaseSize, "q-size"), sizeCurve(size, rows, 2, TEXT.databaseFree, "q-room")].filter(Boolean);
      if (!curves.length) body.push(api.make("p", null, TEXT.databaseOne));
      else { const grid = api.make("div", "q-two"); grid.append(...curves); body.push(grid); }
      if (size.since != null) body.push(api.make("p", null, TEXT.databaseSince(dayText(size.since))));
    }
    return fold(`qm-${key}`, TEXT.database, summary, ...body);
  }

  // Hour of the day by day of the week: the highest queue of each hour, averaged over the weeks.
  function week(server) {
    const sum = new Float64Array(7 * 24), n = new Float64Array(7 * 24), top = new Float64Array(7 * 24);
    for (const r of server.hourly) {
      const d = new Date(r[0] * 1000), slot = ((d.getUTCDay() + 6) % 7) * 24 + d.getUTCHours();
      sum[slot] += r[2] || 0; n[slot]++; if ((r[2] || 0) > top[slot]) top[slot] = r[2] || 0;
    }
    const values = Array.from(sum, (s, i) => n[i] ? s / n[i] : null), max = Math.max(1, ...values.map(v => v || 0));
    const cw = 30, ch = 20, left = 38, node = svg("svg", { viewBox: `0 0 ${left + 24 * cw + 4} ${7 * ch + 22}`, role: "img", preserveAspectRatio: "xMinYMin meet" });
    node.setAttribute("aria-label", `${TEXT.week}, ${server.server}`);
    for (let d = 0; d < 7; d++) {
      node.append(svg("text", { x: left - 6, y: d * ch + 14, "text-anchor": "end" }, WEEKDAYS[d]));
      for (let h = 0; h < 24; h++) {
        const v = values[d * 24 + h];
        const cell = svg("rect", { class: v == null ? "q-cellbase" : "q-cell", x: left + h * cw, y: d * ch + 1, width: cw - 2, height: ch - 2, rx: 3 });
        if (v != null) cell.setAttribute("fill-opacity", String(Math.max(0.08, v / max)));
        cell.append(svg("title", {}, `${WEEKDAYS[d]} ${pad(h)}:00: ${v == null ? "-" : `${fmt1(v)} (highest ${api.number(top[d * 24 + h])})`}`));
        node.append(cell);
      }
    }
    for (let h = 0; h < 24; h += 3) node.append(svg("text", { x: left + h * cw + cw / 2, y: 7 * ch + 15, "text-anchor": "middle" }, pad(h)));
    const wrap = api.make("div", "q-chart"); wrap.append(node);
    return wrap;
  }

  // The days of the period: the highest queue, the average and the median of the highest queues of the last 7 days.
  function days(server) {
    const rows = server.daily || [];
    const points = rows.map(r => ({ t: r[0], avg: r[1] || 0, max: r[2] || 0 }));
    points.forEach((p, i) => { const win = points.slice(Math.max(0, i - 6), i + 1).map(q => q.max).sort((a, b) => a - b); p.median = win.length % 2 ? win[win.length >> 1] : (win[win.length / 2 - 1] + win[win.length / 2]) / 2; });
    const t0 = points[0].t, t1 = points[points.length - 1].t + DAY, highest = Math.max(...points.map(p => p.max));
    const chart = frame(170, t0, t1, highest, null, { width: 640, centered: true }), bw = Math.max(1, chart.x(t0 + DAY) - chart.x(t0) - 2);
    for (const p of points) chart.node.append(svg("rect", { class: "q-bar", "fill-opacity": ".35", x: chart.x(p.t) + 1, y: chart.y(p.max), width: bw, height: Math.max(0, chart.y(0) - chart.y(p.max)) }));
    chart.node.append(svg("path", { class: "q-avg", d: path(points.map(p => ({ ...p, t: p.t + DAY / 2 })), chart.x, chart.y, "avg") }), svg("path", { class: "q-median", d: path(points.map(p => ({ ...p, t: p.t + DAY / 2 })), chart.x, chart.y, "median") }));
    chart.node.setAttribute("aria-label", `${TEXT.days}, ${server.server}`);
    const wrap = api.make("div", "q-chart");
    interact(wrap, chart, points.map(p => ({ ...p, t: p.t + DAY / 2 })), p => `${dayText(p.t - DAY / 2)}\n${TEXT.legendMax} ${api.number(p.max)} / ${TEXT.legendAvg} ${fmt1(p.avg)} / median of 7 days ${fmt1(p.median)}`);
    wrap.prepend(chart.node);
    return wrap;
  }

  // A row with a function in goes[i] opens something: its first cell is a button (the keyboard reaches it) and the whole row answers a click.
  function table(headers, rows, numeric = [], goes = []) {
    const t = api.make("table", "q-table"), head = api.make("tr");
    headers.forEach((h, i) => { const th = api.make("th", numeric.includes(i) ? "num" : null, h); th.scope = "col"; head.append(th); });
    const thead = api.make("thead"); thead.append(head); t.append(thead);
    const body = api.make("tbody");
    rows.forEach((row, r) => {
      const go = goes[r], tr = api.make("tr", go ? "q-click" : null);
      row.forEach((cell, i) => {
        const td = api.make("td", numeric.includes(i) ? "num" : null, cell == null ? "-" : String(cell));
        if (i === 0 && go) { const b = api.make("button", "q-link", td.textContent); b.type = "button"; b.addEventListener("click", e => { e.stopPropagation(); go(); }); td.replaceChildren(b); }
        tr.append(td);
      });
      if (go) tr.addEventListener("click", () => go());
      body.append(tr);
    });
    t.append(body);
    const wrap = api.make("div", "q-chart"); wrap.append(t);
    return wrap;
  }

  // The lists of messages exist in the portal and in the detailed report only.
  const detail = api.served || api.meta.detailed === true;
  const quote = value => `"${String(value).replace(/"/g, "'")}"`;
  // The messages of one hour on one server: the hour and the server are filters set by the link, which the reader removes.
  function messagesOf(server, hour) {
    const from = api.stamp(hour).slice(0, 16), to = api.stamp(hour + 3600).slice(0, 16);
    return () => api.nav({ view: "mail", sub: "messages", extra: [{ label: `Hour ${from}`, q: `lastevent>=${quote(from)} lastevent<${quote(to)}` }, { label: `Server ${server.server}`, q: `servers:${quote("=" + server.server)}` }] });
  }
  function peaks(server) {
    const list = server.peaks || [], box = api.make("div");
    box.append(table([TEXT.cols.hour, TEXT.cols.max, TEXT.cols.above, TEXT.cols.submission, TEXT.cols.largest, TEXT.cols.messages],
      list.map(p => [when(p.hour), api.number(p.max), p.minutesAbove == null ? null : api.number(p.minutesAbove), p.submission == null ? null : api.number(p.submission), p.largest == null ? null : api.number(p.largest), p.messages == null ? null : api.number(p.messages)]), [1, 2, 3, 4, 5],
      list.map(p => detail && p.messages > 0 ? messagesOf(server, p.hour) : null)));
    if (detail && list.some(p => p.messages > 0)) box.append(api.make("p", null, TEXT.peaksClick));
    return box;
  }

  function destinations(hops) {
    return table([TEXT.cols.hop, TEXT.cols.sessions, TEXT.cols.failed, TEXT.cols.sent, TEXT.cols.bytes, TEXT.cols.queueMax],
      hops.map(h => [h.nextHop === "(other)" ? TEXT.other : h.nextHop, api.number(h.sessions), api.number(h.failed), api.number(h.messages), api.bytes(h.bytes), api.number(h.queueMax)]), [1, 2, 3, 4, 5]);
  }

  // One estimate drawn as bars or as a line, on its own axis.
  function mini(title, rows, index, kind, format, measured) {
    const points = rows.filter(r => r[index] != null).map(r => ({ t: r[0], v: r[index] }));
    const block = api.make("div", "q-block"), head = api.make("h4", null, title); head.append(document.createTextNode(" "), api.make("span", measured ? "pill good" : "pill", measured ? TEXT.measured : TEXT.estimate));
    block.append(head);
    if (measured) block.append(api.make("p", "muted", TEXT.sustained));
    if (!points.length || !points.some(p => p.v > 0)) { block.append(api.make("p", null, TEXT.noChart)); return block; }
    const t0 = points[0].t, t1 = points[points.length - 1].t + 3600, chart = frame(120, t0, t1, Math.max(...points.map(p => p.v)), format);
    if (kind === "bars") for (const p of points) chart.node.append(svg("rect", { class: "q-estbar", x: chart.x(p.t), y: chart.y(p.v), width: Math.max(1.5, chart.x(p.t + 3600) - chart.x(p.t) - 1), height: Math.max(0, chart.y(0) - chart.y(p.v)) }));
    else chart.node.append(svg("path", { class: "q-est", d: path(points, chart.x, chart.y, "v") }));
    chart.node.setAttribute("aria-label", `${title} (${measured ? TEXT.measuredWord : TEXT.estimateWord})`);
    const wrap = api.make("div", "q-chart");
    interact(wrap, chart, points, p => `${when(p.t)}\n${format ? format(p.v) : api.number(p.v)}`);
    wrap.prepend(chart.node); block.append(wrap);
    return block;
  }

  function indicators(server, rows, limits) {
    const mine = rows.filter(r => String(r[1]).toLowerCase() === server.server.toLowerCase());
    if (!mine.length) return null;
    const box = api.make("div");
    box.append(api.make("p", null, server.pressure ? TEXT.indicatorsMeasured : TEXT.indicatorsHelp(limits.timeInServerDays || 7)));
    const grid = api.make("div", "q-two");
    grid.append(mini(TEXT.deferrals, mine, 2, "bars"), mini(TEXT.timeInServer, mine, 3, "line", durationText));
    // A server with counters shows the sustained time they measured; the answers 452 4.3.1 stay for its hours without a counter (the answer has none for the others).
    if (server.pressure && server.pressure.measuredHours > 0) {
      grid.append(mini(TEXT.backPressureMeasured, mine, 5, "bars", seconds => durationText(seconds * 1000), true));
      if (mine.some(r => r[4] != null && r[4] > 0)) grid.append(mini(TEXT.backPressure, mine, 4, "bars"));
    } else grid.append(mini(TEXT.backPressure, mine, 4, "bars"));
    box.append(grid);
    return box;
  }

  function block(title, help, content) {
    const b = api.make("div", "q-block");
    b.append(api.make("h4", null, title));
    if (help) b.append(api.make("p", null, help));
    b.append(content);
    return b;
  }

  // A block of a card that is folded: a line with its title and a short summary. A click opens it; a link to it opens it and the card around it.
  function fold(id, title, summary, ...content) {
    const d = api.make("details", "q-fold"), head = api.make("summary"), inner = api.make("div", "q-fb q-block");
    d.id = id;
    head.append(api.make("span", "q-ft", title), api.make("span", "q-fs", summary));
    inner.append(...content); d.append(head, inner);
    d.addEventListener("toggle", () => { if (d.open) for (let up = d.parentElement; up; up = up.parentElement) if (up.tagName === "DETAILS" && !up.open) up.open = true; });
    return d;
  }
  const plural = (n, one, many) => `${api.number(n)} ${n === 1 ? one : many}`;
  // The highest queue of a server in the period: what chooses the card that is open.
  const highest = server => server.measured ? Math.max(0, ...(server.hourly || []).map(r => r[2] || 0)) : 0;

  // The pill of a card for the periods of back pressure of its server: measured by the counters, or estimated from the answers 452 4.3.1, as the card says.
  function pressurePill(server) {
    const list = pressureEpisodes(server);
    if (!list.length) return null;
    const word = pressureWord(server);
    let label;
    if (list.length > 1) label = `${TEXT.pressure}: ${list.length} periods, ${word}`;
    else {
      const e = list[0], from = when(e.start), to = e.end == null ? null : when(e.end - 60);
      label = to ? `${TEXT.pressure} ${from.slice(5)} to ${to.slice(0, 10) === from.slice(0, 10) ? to.slice(11) : to.slice(5)}, ${word}` : `${TEXT.pressure} from ${from.slice(5)}, ${word}`;
    }
    return api.make("span", "pill warn", label);
  }
  // Under the chart of a server: each period of back pressure with the links to the health of the server at that hour (only when it has counters) and to the messages of that hour.
  function pressureNotes(server) {
    const list = pressureEpisodes(server).slice(0, 5), box = api.make("div");
    for (const e of list) {
      const p = api.make("p", "q-note"), word = e.source === MEASURED ? TEXT.measuredWord : TEXT.estimateWord, hour = Math.floor(e.start / 3600) * 3600;
      p.append(document.createTextNode(`${TEXT.pressureAt.replace("{from}", when(e.start)).replace("{to}", e.end == null ? "?" : when(e.end - 60).slice(11))} (${word}): `));
      const parts = [];
      if (server.pressure) { const b = api.make("button", "q-link", TEXT.healthAt.replace("{server}", server.server)); b.type = "button"; b.addEventListener("click", () => api.nav({ view: "health", sub: "hours", focus: { server: server.server, hour } })); parts.push(b); }
      if (detail) { const b = api.make("button", "q-link", TEXT.messagesAt); b.type = "button"; b.addEventListener("click", messagesOf(server, hour)); parts.push(b); }
      parts.forEach((b, i) => { if (i) p.append(document.createTextNode(" \u00b7 ")); p.append(b); });
      if (parts.length) box.append(p);
    }
    return box.childNodes.length ? box : null;
  }

  function serverPanel(server, data, open, size) {
    const key = server.server.toLowerCase(), details = api.make("details", "q-server"), summary = api.make("summary");
    details.open = open; details.id = `qs-${key}`; summary.dataset.server = server.server;
    summary.append(api.make("span", null, server.server), api.make("span", server.measured ? "pill good" : "pill", server.measured ? TEXT.measured : TEXT.noMeasurement));
    const names = server.measured ? (server.sources || [server.source]).map(s => TEXT.sourceName[s]).filter(Boolean) : [];
    if (names.length && !(names.length === 1 && server.source === 1)) summary.append(api.make("span", "pill", TEXT.measuredFrom(names)));
    if (server.measured && server.poisonMax) summary.append(api.make("span", "pill warn", `${TEXT.poison} ${api.number(server.poisonMax)}`));
    const pill = pressurePill(server);
    if (pill) summary.append(pill);
    details.append(summary);
    const body = api.make("div"), folds = api.make("div", "q-folds"), database = databaseFold(server, size);
    if (database) folds.append(database);
    if (server.measured && server.hourly.length) {
      body.append(block(TEXT.overTime, TEXT.overTimeHelp, overTime(server)));
      const notes = pressureNotes(server);
      if (notes) body.append(notes);
      if (server.pressure && (server.pressure.noValue || []).length) body.append(api.make("p", "q-note", TEXT.noValue(server.pressure.noValue)));
      const profile = api.make("div", "q-two"), shown = [];
      if (server.hourly.length >= 72 && (server.hourlyStepHours || 1) === 1) { profile.append(block(TEXT.week, TEXT.weekHelp, week(server))); shown.push("typical week"); }
      if ((server.daily || []).length >= 3) { profile.append(block(TEXT.days, TEXT.daysHelp, days(server))); shown.push("day by day"); }
      if (profile.childNodes.length) folds.append(fold(`qw-${key}`, TEXT.profiles, shown.join(" and "), profile));
      const list = server.peaks || [];
      if (list.length) folds.append(fold(`qk-${key}`, TEXT.peaks, `the ${plural(list.length, "hour", "hours")} with the highest queue`, api.make("p", null, TEXT.peaksHelp(api.number(server.threshold))), peaks(server)));
    } else {
      const empty = api.make("div", "q-empty");
      if (server.functions) empty.append(api.make("strong", null, api.functions("queuesNotCollected", { functions: server.functions })));
      else empty.append(api.make("strong", null, TEXT.noMeasurement), document.createTextNode(` ${text(server.reason)}`));
      body.append(empty);
    }
    const hops = (data.nextHops || []).filter(h => String(h.server).toLowerCase() === key);
    if (hops.length) folds.append(fold(`qd-${key}`, TEXT.destinations, `${plural(hops.length, "next hop", "next hops")}, ${plural(hops.reduce((a, h) => a + (h.failed || 0), 0), "failed connection", "failed connections")}`, api.make("p", null, TEXT.destinationsHelp), destinations(hops)));
    const est = indicators(server, data.indicators || [], data.limits || {});
    if (est) folds.append(fold(`qp-${key}`, TEXT.indicators, TEXT.pressureSummary, est));
    if (folds.childNodes.length) body.append(folds);
    details.append(body);
    return details;
  }

  // One card is open: the server of the scope when the page has one, else the server with the highest queue.
  function draw(body, data, size) {
    body.replaceChildren();
    marks.clear();
    if (!data || data.available === false) { body.append(api.make("div", "q-empty", TEXT.unavailable(text(data && data.reason, "no data")))); return; }
    const servers = data.servers || [];
    if (!servers.length) { body.append(api.make("div", "q-empty", TEXT.noServers)); return; }
    const scoped = String(api.scope().server || "").toLowerCase();
    let first = servers.findIndex(x => scoped && x.server.toLowerCase() === scoped);
    if (first < 0) first = servers.reduce((best, x, i) => highest(x) > highest(servers[best]) ? i : best, 0);
    // The sizes of mail.que come apart from the queue history: a report without them (or a server they say nothing of) has no such block.
    const sizes = new Map(((size && size.available !== false && size.servers) || []).map(x => [String(x.server).toLowerCase(), x]));
    const wrap = api.make("div", "q-wrap");
    servers.forEach((server, i) => wrap.append(serverPanel(server, data, i === first, sizes.get(server.server.toLowerCase()))));
    body.append(wrap);
  }

  api.addTab("queues", TEXT.tab, {
    caption: TEXT.intro,
    render(body) {
      body.append(api.make("p", "muted", "Loading..."));
      const sizes = (api.served ? api.get("/api/queues/database") : api.ext("views").then(views => views && views.queueDatabase)).catch(() => ({ available: false }));
      return Promise.all([api.served ? api.get("/api/queues") : api.ext("queues"), sizes]).then(([data, size]) => draw(body, data, size), error => draw(body, { available: false, reason: error && error.message ? error.message : "the data could not be read" }));
    },
    focus(f, shown) {
      if (!f || f.hour == null) return;
      const card = shown ? shown.closest(".q-server") : null, key = f.server ? String(f.server).toLowerCase() : card ? card.id.replace(/^qs-/, "") : "";
      for (const mark of marks.get(key) || []) mark(Number(f.hour));
    }
  });
} });
