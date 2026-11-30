// Page module "queues": registers itself in the core script, which calls init(api) once with the page api (see ReportBuilder.TemplateModules).
// It draws the queue history of ext.queues (the report) or of /api/queues (the portal, read when the tab opens): per server, the queue length over time,
// the typical week, the days, the peaks, the destinations and the pressure indicators. A figure measured by the server (queue log) and an estimate made from the
// stored mail events are never drawn on one axis.
(__exl.modules = __exl.modules || []).push({ name: "queues", init(api) {
  const TEXT = {
    tab: "Queues over time",
    intro: "How full the queues of each server were over time. Measured figures come from the queue log of the server, or from its performance log when that source is on, one figure per minute. Estimates are made from the stored mail events and are drawn apart.",
    unavailable: reason => `This part of the report is not available: ${reason}. The rest of the report is complete.`,
    noServers: "No server of this report has queue figures or mail in this period.",
    measured: "Measured", estimate: "Estimate",
    noMeasurement: "No queue measurement for this server.",
    overTime: "Queues over time", overTimeHelp: "Messages in the queues of the server: average, maximum and 95th percentile of each hour.",
    profiles: "Profiles", week: "Typical week", weekHelp: "Highest queue of each hour, averaged over the weeks of the period.",
    days: "Day by day", daysHelp: "Highest queue of each day, the daily average, and the median of the last 7 days.",
    peaks: "Peaks", peaksHelp: threshold => `The hours with the highest queue. Minutes above ${threshold} ${threshold === 1 ? "message" : "messages"} are about, from the hour's histogram.`,
    destinations: "Destinations", destinationsHelp: "Next hops with the longest queue when a connection to them started. A connection opens only when there is something to send.",
    indicators: "Pressure indicators", indicatorsHelp: days => `Estimates from the stored mail events. Time in server is read for the last ${days === 1 ? "day" : `${days} days`} of the period only.`,
    deferrals: "Deferrals per hour", timeInServer: "Time in server (95th percentile)", backPressure: "Answers 452 4.3.1 (back pressure) per hour",
    legendAvg: "Average", legendMax: "Maximum", legendP95: "95th percentile", legendBack: "Back pressure (estimate)", legendStart: "Transport service started",
    legendMail: "Mail handled per hour",
    other: "Other destinations", poison: "Poison messages at most", noChart: "Not enough data to draw this.",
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
.q-server { border:1px solid var(--cp-border); border-radius:14px; background:var(--cp-surface); }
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
.q-chart .q-ep { fill:var(--cp-warning-soft); stroke:var(--cp-warning); stroke-width:1; stroke-dasharray:3 3; }
.q-chart .q-start { stroke:var(--cp-text-soft); stroke-width:1.5; } .q-chart .q-mail { fill:var(--cp-neutral-soft); }
.q-chart .q-bar { fill:var(--cp-accent); } .q-chart .q-est { fill:none; stroke:var(--cp-link); stroke-width:1.6; stroke-dasharray:5 3; } .q-chart .q-estbar { fill:var(--cp-link); fill-opacity:.55; }
.q-chart .q-median { fill:none; stroke:var(--cp-text); stroke-width:1.6; }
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
      r.append(svg("title", {}, `${TEXT.legendBack}: ${when(e.start)}${e.end == null ? "" : " - " + when(e.end)}`));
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
    const legend = api.make("div", "q-legend");
    for (const [cls, label] of [["q-i-max", TEXT.legendMax], ["q-i-avg", TEXT.legendAvg], ["q-i-p95", TEXT.legendP95], ["q-i-back", TEXT.legendBack], ["q-i-start", TEXT.legendStart], ["q-i-mail", TEXT.legendMail]]) {
      const item = api.make("span"); item.append(api.make("i", cls), document.createTextNode(label)); legend.append(item);
    }
    const out = api.make("div"); out.append(wrap, legend);
    return out;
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

  function table(headers, rows, numeric = []) {
    const t = api.make("table", "q-table"), head = api.make("tr");
    headers.forEach((h, i) => { const th = api.make("th", numeric.includes(i) ? "num" : null, h); th.scope = "col"; head.append(th); });
    const thead = api.make("thead"); thead.append(head); t.append(thead);
    const body = api.make("tbody");
    for (const row of rows) { const tr = api.make("tr"); row.forEach((cell, i) => tr.append(api.make("td", numeric.includes(i) ? "num" : null, cell == null ? "-" : String(cell)))); body.append(tr); }
    t.append(body);
    const wrap = api.make("div", "q-chart"); wrap.append(t);
    return wrap;
  }

  function peaks(server) {
    return table([TEXT.cols.hour, TEXT.cols.max, TEXT.cols.above, TEXT.cols.submission, TEXT.cols.largest, TEXT.cols.messages],
      (server.peaks || []).map(p => [when(p.hour), api.number(p.max), p.minutesAbove == null ? null : api.number(p.minutesAbove), p.submission == null ? null : api.number(p.submission), p.largest == null ? null : api.number(p.largest), p.messages == null ? null : api.number(p.messages)]), [1, 2, 3, 4, 5]);
  }

  function destinations(hops) {
    return table([TEXT.cols.hop, TEXT.cols.sessions, TEXT.cols.failed, TEXT.cols.sent, TEXT.cols.bytes, TEXT.cols.queueMax],
      hops.map(h => [h.nextHop === "(other)" ? TEXT.other : h.nextHop, api.number(h.sessions), api.number(h.failed), api.number(h.messages), api.bytes(h.bytes), api.number(h.queueMax)]), [1, 2, 3, 4, 5]);
  }

  // One estimate drawn as bars or as a line, on its own axis.
  function mini(title, rows, index, kind, format) {
    const points = rows.filter(r => r[index] != null).map(r => ({ t: r[0], v: r[index] }));
    const block = api.make("div", "q-block"), head = api.make("h4", null, title); head.append(document.createTextNode(" "), api.make("span", "pill", TEXT.estimate));
    block.append(head);
    if (!points.length || !points.some(p => p.v > 0)) { block.append(api.make("p", null, TEXT.noChart)); return block; }
    const t0 = points[0].t, t1 = points[points.length - 1].t + 3600, chart = frame(120, t0, t1, Math.max(...points.map(p => p.v)), format);
    if (kind === "bars") for (const p of points) chart.node.append(svg("rect", { class: "q-estbar", x: chart.x(p.t), y: chart.y(p.v), width: Math.max(1.5, chart.x(p.t + 3600) - chart.x(p.t) - 1), height: Math.max(0, chart.y(0) - chart.y(p.v)) }));
    else chart.node.append(svg("path", { class: "q-est", d: path(points, chart.x, chart.y, "v") }));
    chart.node.setAttribute("aria-label", `${title} (${TEXT.estimate})`);
    const wrap = api.make("div", "q-chart");
    interact(wrap, chart, points, p => `${when(p.t)}\n${format ? format(p.v) : api.number(p.v)}`);
    wrap.prepend(chart.node); block.append(wrap);
    return block;
  }

  function indicators(server, rows, limits) {
    const mine = rows.filter(r => String(r[1]).toLowerCase() === server.server.toLowerCase());
    if (!mine.length) return null;
    const box = api.make("div", "q-block"), head = api.make("h4", null, TEXT.indicators);
    box.append(head, api.make("p", null, TEXT.indicatorsHelp(limits.timeInServerDays || 7)));
    const grid = api.make("div", "q-two");
    grid.append(mini(TEXT.deferrals, mine, 2, "bars"), mini(TEXT.timeInServer, mine, 3, "line", durationText), mini(TEXT.backPressure, mine, 4, "bars"));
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

  function serverPanel(server, data, open) {
    const details = api.make("details", "q-server"), summary = api.make("summary");
    details.open = open;
    summary.append(api.make("span", null, server.server), api.make("span", server.measured ? "pill good" : "pill", server.measured ? TEXT.measured : TEXT.noMeasurement));
    if (server.measured && server.poisonMax) summary.append(api.make("span", "pill warn", `${TEXT.poison} ${api.number(server.poisonMax)}`));
    details.append(summary);
    const body = api.make("div");
    if (server.measured && server.hourly.length) {
      body.append(block(TEXT.overTime, TEXT.overTimeHelp, overTime(server)));
      const profile = api.make("div", "q-two");
      if (server.hourly.length >= 72 && (server.hourlyStepHours || 1) === 1) profile.append(block(TEXT.week, TEXT.weekHelp, week(server)));
      if ((server.daily || []).length >= 3) profile.append(block(TEXT.days, TEXT.daysHelp, days(server)));
      if (profile.childNodes.length) body.append(block(TEXT.profiles, null, profile));
      if ((server.peaks || []).length) body.append(block(TEXT.peaks, TEXT.peaksHelp(api.number(server.threshold)), peaks(server)));
    } else {
      const empty = api.make("div", "q-empty"); empty.append(api.make("strong", null, TEXT.noMeasurement), document.createTextNode(` ${text(server.reason)}`));
      body.append(empty);
    }
    const hops = (data.nextHops || []).filter(h => String(h.server).toLowerCase() === server.server.toLowerCase());
    if (hops.length) body.append(block(TEXT.destinations, TEXT.destinationsHelp, destinations(hops)));
    const est = indicators(server, data.indicators || [], data.limits || {});
    if (est) body.append(est);
    details.append(body);
    return details;
  }

  function draw(body, data) {
    body.replaceChildren();
    if (!data || data.available === false) { body.append(api.make("div", "q-empty", TEXT.unavailable(text(data && data.reason, "no data")))); return; }
    const servers = data.servers || [];
    if (!servers.length) { body.append(api.make("div", "q-empty", TEXT.noServers)); return; }
    const wrap = api.make("div", "q-wrap");
    servers.forEach((server, i) => wrap.append(serverPanel(server, data, servers.length <= 3 || i < 1)));
    body.append(wrap);
  }

  api.addTab("queues", TEXT.tab, {
    caption: TEXT.intro,
    render(body) {
      body.append(api.make("p", "muted", "Loading..."));
      (api.served ? api.get("/api/queues") : api.ext("queues")).then(data => draw(body, data), error => draw(body, { available: false, reason: error && error.message ? error.message : "the data could not be read" }));
    }
  });
} });
