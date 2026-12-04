// =============================================================================
//  Exchange Log Report - engine, report of the queues over time
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The queue and connectivity history of the report (ReportBuilder.ContributeQueues, declared in Engine.Report.cs, is implemented here) and of the
//  portal (ServeRead.Queues in Engine.ServeQueues.cs reads the same way). QueueHistory.Build reads the history tables for a period and, for the
//  servers that are in it, the pressure indicators that the stored mail events give. Measured figures (queue log) and estimates (stored events)
//  are different keys of the answer: the page never draws them on one axis. The back pressure of a server that has performance counters is measured for its hours
//  with a sample (periods of source 5, the sustained time in the sixth figure of its indicator rows, and the key pressure of its entry); the estimate stays for its other hours.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The order in which the sources of the queue history are preferred for one hour of a server, and how the hours of several sources are put together.</summary>
    internal static class QueueSources
    {
        /// <summary>The queue log (exact), then the performance counters, then the performance log.</summary>
        internal static readonly int[] Order = { QueueMetrics.SourceQueueLog, QueueMetrics.SourceCounters, QueueMetrics.SourcePerformanceLog };

        /// <summary>The rank of a source in Order: the lower, the sooner preferred.</summary>
        internal static int Rank(int source) { int i = Array.IndexOf(Order, source); return i < 0 ? Order.Length : i; }

        /// <summary>The hours of the preferred list, and the hours of the other list that the preferred one has no row for, in time order (the lists are in time order).</summary>
        internal static List<T> Combine<T>(List<T> preferred, List<T> other, Func<T, long> hour, Func<T, int> source)
        {
            if (other.Count == 0) return preferred;
            if (preferred.Count == 0) return other;
            var have = new HashSet<long>(preferred.Select(hour));
            var all = new List<T>(preferred);
            all.AddRange(other.Where(r => !have.Contains(hour(r))));
            all.Sort((a, b) => hour(a).CompareTo(hour(b)));
            return all;
        }
    }

    /// <summary>Reads the queue history of a period into the "queues" description of the report and the answer of /api/queues.</summary>
    internal static class QueueHistory
    {
        /// <summary>Rows of the hourly series kept per server; a longer period is merged into steps of several hours.</summary>
        internal const int MaxHourlyRows = 4000;
        /// <summary>The 5-minute series is given for a period of at most this many hours.</summary>
        internal const int FineMaxHours = 72;
        internal const int PeaksPerServer = 10, NextHopsPerServer = 25, TimeInServerDays = 7, RejectionRows = 500000;
        /// <summary>Back-pressure rejections that are less than this far apart belong to one episode.</summary>
        internal const long EpisodeGapMs = 10 * 60000L;

        internal sealed class Selection
        {
            public long From, To;
            /// <summary>Only these servers (any letter case); empty: every server of the history.</summary>
            public string[] Servers = new string[0];
            /// <summary>Servers to list even when the history holds nothing for them.</summary>
            public string[] Known = new string[0];
            /// <summary>Servers that are Edge Transport servers besides the ones the profile of the servers says are.</summary>
            public string[] EdgeServers = new string[0];
            /// <summary>The wall-clock seconds of a UTC time in the time zone of the report.</summary>
            public Func<long, long> LocalSeconds;
            public Func<string, SqliteCommand> Command;
            /// <summary>Days at the end of the period over which the time spent in a server is read (the other estimates cover the whole period).</summary>
            public int TimeInServerDays = QueueHistory.TimeInServerDays;
        }

        sealed class HourRow { public long Hour, N; public double Sum, Min, Max; public long[] Bins = new long[QueueHist.Bins]; public int Source; }

        sealed class Indicator { public long Deferrals, Rejections; public long[] Time = new long[QueueHist.Bins]; public long TimeN; public double TimeMin = double.MaxValue, TimeMax; }

        static object Num(double value, int digits)
        {
            if (double.IsNaN(value) || double.IsInfinity(value)) return null;
            return Math.Round(value, digits, MidpointRounding.AwayFromZero);
        }

        static SqliteParameter P(SqliteCommand c, string name, object value) { return c.Parameters.AddWithValue(name, value ?? DBNull.Value); }

        static string[] Distinct(IEnumerable<string> names)
        {
            var list = new List<string>();
            foreach (string n in names) if (!string.IsNullOrEmpty(n) && !list.Contains(n, StringComparer.OrdinalIgnoreCase)) list.Add(n);
            list.Sort(StringComparer.OrdinalIgnoreCase);
            return list.ToArray();
        }

        public static Dictionary<string, object> Unavailable(string reason)
        {
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
        }

        public static Dictionary<string, object> Build(Selection s)
        {
            long from = Store.FloorHour(s.From), to = s.To;
            var found = new List<string>();
            foreach (string table in new[] { "queue_stat_hour", "queue_nexthop_hour", "mail_flow_hour" })
                using (var c = s.Command("SELECT DISTINCT server FROM " + table + " WHERE hour_ms>=@a AND hour_ms<@b;"))
                {
                    P(c, "@a", from); P(c, "@b", to);
                    using (var r = c.ExecuteReader()) while (r.Read()) found.Add(r.GetString(0));
                }
            var names = Distinct(found.Concat(s.Known ?? new string[0]));
            if (s.Servers != null && s.Servers.Length > 0) names = names.Where(n => s.Servers.Contains(n, StringComparer.OrdinalIgnoreCase)).ToArray();

            var servers = new List<object>();
            var indicators = new List<object[]>();
            var hops = new List<object>();
            var scan = ScanEvents(s, names);
            // What each server is read for (server_profile): a server that is not read for transport has nothing measured or estimated, and the answer says why.
            var profile = ServerProfiles.FunctionsOrNone(s.Command, s.To);
            // The back pressure that the performance counters measured, for the servers and the hours in which it was above 0: the estimate from the logs is not drawn there. An hour in which
            // the counter read 0 keeps the estimate, which is the only evidence of a pressure that lasted less than the five minutes the counter needs.
            var measuredPressure = MeasuredPressure.Read(s.Command, s.From, s.To, s.Servers);
            var sampledPressure = MeasuredPressure.Sampled(s.Command, s.From, s.To, s.Servers);
            var noValue = MeasuredPressure.NoValue(s.Command, s.From, s.To, s.Servers, s.EdgeServers);
            foreach (string name in names)
            {
                SortedDictionary<long, double> covered;
                if (!measuredPressure.TryGetValue(name, out covered) || covered.Count == 0) covered = null;
                var entry = new Dictionary<string, object>(StringComparer.Ordinal) { { "server", name } };
                if (!ServerProfiles.Does(profile, name, "Transport")) entry["functions"] = profile[name];
                // The queue log is the measure of a server. A server that has none is measured by the performance counters of its collector set, as an Edge Transport server, and by the
                // performance log (opt-in) for the hours the counters do not cover. An hour is read from one source only, the first of these, and the figures of two sources are never added.
                int source = QueueMetrics.SourceQueueLog;
                var hourly = ReadHourly(s, name, from, to, source);
                if (hourly.Count == 0)
                {
                    hourly = QueueSources.Combine(ReadHourly(s, name, from, to, QueueMetrics.SourceCounters), ReadHourly(s, name, from, to, QueueMetrics.SourcePerformanceLog), r => r.Hour, r => r.Source);
                    if (hourly.Count > 0) source = hourly.Any(r => r.Source == QueueMetrics.SourceCounters) ? QueueMetrics.SourceCounters : QueueMetrics.SourcePerformanceLog;
                }
                bool measured = hourly.Count > 0;
                entry["measured"] = measured;
                entry["source"] = measured ? (object)source : null;
                if (measured && hourly.Select(r => r.Source).Distinct().Count() > 1) entry["sources"] = QueueSources.Order.Where(x => hourly.Any(r => r.Source == x)).Select(x => (object)(long)x).ToArray();
                entry["reason"] = measured ? null : NoMeasurementReason(s, name, from, to);
                if (measured) FillMeasured(s, name, from, to, hourly, entry);
                else { entry["hourly"] = new object[0]; entry["peaks"] = new object[0]; }
                entry["volume"] = ReadVolume(s, name, from, to);
                entry["hourlyStepHours"] = Step(from, to);
                // Stored episodes (service starts), then the estimated ones.
                var stored = ReadEpisodes(s, name);
                var estimated = ReadIndicators(s, name, indicators, scan, covered);
                var all = stored.Concat(estimated).Concat(MeasuredEpisodes(s, covered)).OrderBy(e => (long)e[1]).ToList();
                entry["episodes"] = all.Select(e => (object)new Dictionary<string, object>(StringComparer.Ordinal) {
                    { "kind", e[0] }, { "start", s.LocalSeconds((long)e[1]) }, { "end", e[2] == null ? null : (object)s.LocalSeconds((long)e[2]) }, { "source", e[3] } }).ToArray();
                long sampled;
                sampledPressure.TryGetValue(name, out sampled);
                if (covered != null || sampled > 0)
                {
                    var pressure = new Dictionary<string, object>(StringComparer.Ordinal) { { "measuredHours", covered == null ? 0 : covered.Count }, { "sampledHours", sampled } };
                    SortedDictionary<string, long> missing;
                    if (noValue.TryGetValue(name, out missing)) pressure["noValue"] = missing.Select(p => (object)new Dictionary<string, object>(StringComparer.Ordinal) { { "process", p.Key }, { "hours", p.Value } }).ToArray();
                    entry["pressure"] = pressure;
                }
                servers.Add(entry);
                foreach (var hop in ReadNextHops(s, name, from, to)) hops.Add(hop);
            }
            indicators.Sort((a, b) => { int c = ((long)a[0]).CompareTo((long)b[0]); return c != 0 ? c : string.Compare((string)a[1], (string)b[1], StringComparison.OrdinalIgnoreCase); });
            var result = new Dictionary<string, object>(StringComparer.Ordinal) {
                { "available", true }, { "servers", servers.ToArray() }, { "indicators", indicators.ToArray() }, { "nextHops", hops.ToArray() },
                { "limits", new Dictionary<string, object>(StringComparer.Ordinal) { { "timeInServerDays", s.TimeInServerDays }, { "peaksPerServer", PeaksPerServer }, { "nextHopsPerServer", NextHopsPerServer }, { "fineStepMinutes", 5 } } }
            };
            return result;
        }

        // ------------------------------------------------------------------ measured series

        /// <summary>The metric that holds the messages waiting in all the queues of a server, in the queue log or in the performance log.</summary>
        static int TotalMetric(int source) { return QueueMetrics.IsCounterFamily(source) ? QueueMetrics.MessagesQueuedForDelivery : QueueMetrics.Messages; }

        /// <summary>
        /// Why a server has no measure in the period. The state of the performance log segments of the server is in the Fields text of their source_file rows
        /// (written by the collection): a segment skipped after its tries is named, nothing else is guessed. Any failure to read it gives the general reason.
        /// </summary>
        static string NoMeasurementReason(Selection s, string server, long from, long to)
        {
            const string general = "No queue log was collected for this server in this period.";
            try
            {
                using (var c = s.Command("SELECT COALESCE(d.text,f.fields) FROM source_file f LEFT JOIN source_fields d ON d.id=f.fields_id WHERE f.server=@s COLLATE NOCASE AND f.kind='PerfLog' ORDER BY f.id DESC LIMIT 1000;"))
                {
                    P(c, "@s", server);
                    using (var r = c.ExecuteReader())
                        while (r.Read())
                        {
                            string state = r.IsDBNull(0) ? null : r.GetString(0);
                            if (state == null || !state.StartsWith("perf1;", StringComparison.Ordinal)) continue;
                            long created = 0;
                            bool skipped = false;
                            foreach (string part in state.Split(';'))
                            {
                                if (part.StartsWith("created=", StringComparison.Ordinal)) long.TryParse(part.Substring(8), NumberStyles.None, CultureInfo.InvariantCulture, out created);
                                else if (part.StartsWith("skip=", StringComparison.Ordinal)) skipped = true;
                            }
                            if (skipped && created >= from - 86400000L && created < to)
                                return "The performance log of this server was not read for this period: its segments were skipped (the collection log says why).";
                        }
                }
            }
            catch (SqliteException) { }
            return general;
        }

        static List<HourRow> ReadHourly(Selection s, string server, long from, long to, int source)
        {
            var rows = new List<HourRow>();
            using (var c = s.Command("SELECT hour_ms,n,sum,min,max,hist FROM queue_stat_hour WHERE server=@s AND metric=@m AND source=@src AND hour_ms>=@a AND hour_ms<@b ORDER BY hour_ms;"))
            {
                P(c, "@s", server); P(c, "@m", (long)TotalMetric(source)); P(c, "@src", (long)source); P(c, "@a", from); P(c, "@b", to);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var row = new HourRow { Hour = r.GetInt64(0), N = r.GetInt64(1), Sum = r.GetDouble(2), Min = r.GetDouble(3), Max = r.GetDouble(4), Source = source };
                        QueueHist.Decode(r.IsDBNull(5) ? null : r.GetValue(5), row.Bins);
                        rows.Add(row);
                    }
            }
            return rows;
        }

        static HourRow Merge(IEnumerable<HourRow> rows, long hour)
        {
            var m = new HourRow { Hour = hour, Min = double.MaxValue, Max = double.MinValue };
            foreach (var r in rows)
            {
                m.N += r.N; m.Sum += r.Sum; if (r.Min < m.Min) m.Min = r.Min; if (r.Max > m.Max) m.Max = r.Max;
                for (int i = 0; i < m.Bins.Length; i++) m.Bins[i] += r.Bins[i];
            }
            return m;
        }

        /// <summary>Hours per row of the hourly series: 1, or more when the period would give more than MaxHourlyRows rows.</summary>
        static int Step(long from, long to) { return (int)Math.Max(1, ((to - from) / 3600000L + MaxHourlyRows - 1) / MaxHourlyRows); }

        /// <summary>The mail handled per hour (mail_flow_hour: the messages the tracking events and SMTP transactions of the hour show), in the same steps as the hourly series.</summary>
        static object[] ReadVolume(Selection s, string server, long from, long to)
        {
            long span = Step(from, to) * 3600000L;
            var sums = new SortedDictionary<long, long>();
            using (var c = s.Command("SELECT hour_ms,messages FROM mail_flow_hour WHERE server=@s AND hour_ms>=@a AND hour_ms<@b ORDER BY hour_ms;"))
            {
                P(c, "@s", server); P(c, "@a", from); P(c, "@b", to);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        long bucket = from + (r.GetInt64(0) - from) / span * span, n;
                        sums.TryGetValue(bucket, out n);
                        sums[bucket] = n + r.GetInt64(1);
                    }
            }
            return sums.Select(kv => new object[] { s.LocalSeconds(kv.Key), kv.Value }).ToArray();
        }

        static object[] Row(long at, HourRow r)
        {
            return new object[] { at, Num(r.N > 0 ? r.Sum / r.N : 0, 2), Num(r.Max, 0), Num(QueueHist.Quantile(r.Bins, 0.95, r.Min, r.Max), 1) };
        }

        static void FillMeasured(Selection s, string server, long from, long to, List<HourRow> hourly, Dictionary<string, object> entry)
        {
            // The hourly series, merged into steps of several hours when the period is long.
            int step = Step(from, to);
            var series = new List<object[]>();
            if (step == 1) foreach (var r in hourly) series.Add(Row(s.LocalSeconds(r.Hour), r));
            else
            {
                long span = step * 3600000L;
                foreach (var g in hourly.GroupBy(r => (r.Hour - from) / span)) { var merged = Merge(g, from + g.Key * span); series.Add(Row(s.LocalSeconds(merged.Hour), merged)); }
            }
            entry["hourly"] = series.ToArray();
            entry["first"] = s.LocalSeconds(hourly[0].Hour);
            entry["last"] = s.LocalSeconds(hourly[hourly.Count - 1].Hour);
            // Days of the report time zone.
            var days = new List<object[]>();
            foreach (var g in hourly.GroupBy(r => (long)Math.Floor(s.LocalSeconds(r.Hour) / 86400.0)))
                days.Add(Row(g.Key * 86400, Merge(g, g.First().Hour)));
            entry["daily"] = days.ToArray();
            // The level the period exceeds 5 % of the time, and the hours that spent time above it.
            var all = Merge(hourly, hourly[0].Hour);
            double p95 = QueueHist.Quantile(all.Bins, 0.95, all.Min, all.Max);
            double threshold = Math.Max(1, Math.Ceiling(double.IsNaN(p95) ? 0 : p95));
            entry["threshold"] = threshold;
            var peaks = new List<object>();
            foreach (var r in hourly.Where(h => h.Max > 0 && h.Max >= threshold).OrderByDescending(h => h.Max).ThenBy(h => h.Hour).Take(PeaksPerServer))
            {
                var peak = new Dictionary<string, object>(StringComparer.Ordinal) { { "hour", s.LocalSeconds(r.Hour) }, { "max", Num(r.Max, 0) }, { "minutesAbove", Num(Above(r.Bins, threshold), 0) } };
                peak["messages"] = ScalarLong(s, "SELECT messages FROM mail_flow_hour WHERE hour_ms=@h AND server=@s;", server, r.Hour);
                peak["submission"] = ScalarMax(s, server, r.Hour, r.Source, QueueMetrics.SubmissionQueue);
                peak["largest"] = QueueMetrics.IsCounterFamily(r.Source)
                    ? ScalarMax(s, server, r.Hour, r.Source, QueueMetrics.InternalLargestQueue, QueueMetrics.ExternalLargestQueue)
                    : ScalarMax(s, server, r.Hour, r.Source, QueueMetrics.LargestQueue);
                peaks.Add(peak);
            }
            entry["peaks"] = peaks.ToArray();
            var sourceOf = hourly.ToDictionary(h => h.Hour, h => h.Source);
            bool mixed = sourceOf.Values.Distinct().Count() > 1;
            double poisonMax = double.NaN;
            using (var c = s.Command("SELECT hour_ms,source,max FROM queue_stat_hour WHERE server=@s AND metric=@m AND hour_ms>=@a AND hour_ms<@b AND source IN (" + string.Join(",", sourceOf.Values.Distinct().Select(x => x.ToString(CultureInfo.InvariantCulture))) + ");"))
            {
                P(c, "@s", server); P(c, "@m", (long)QueueMetrics.Poison); P(c, "@a", from); P(c, "@b", to);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        int chosen;
                        if (mixed && (!sourceOf.TryGetValue(r.GetInt64(0), out chosen) || chosen != r.GetInt64(1))) continue;
                        double value = r.GetDouble(2);
                        if (double.IsNaN(poisonMax) || value > poisonMax) poisonMax = value;
                    }
            }
            entry["poisonMax"] = double.IsNaN(poisonMax) ? null : Num(poisonMax, 0);
            // The 5-minute series, for a short period.
            if (to - from <= FineMaxHours * 3600000L)
            {
                var fine = new List<object[]>();
                foreach (int source in sourceOf.Values.Distinct().OrderBy(x => x))
                {
                    var one = new List<KeyValuePair<long, object[]>>();
                    using (var c = s.Command("SELECT bucket_ms,n,sum,max FROM queue_stat_5m WHERE server=@s AND metric=@m AND source=@src AND bucket_ms>=@a AND bucket_ms<@b ORDER BY bucket_ms;"))
                    {
                        P(c, "@s", server); P(c, "@m", (long)TotalMetric(source)); P(c, "@src", (long)source); P(c, "@a", from); P(c, "@b", to);
                        using (var r = c.ExecuteReader())
                            while (r.Read())
                            {
                                long n = r.GetInt64(1), bucket = r.GetInt64(0);
                                int chosen;
                                if (mixed && (!sourceOf.TryGetValue(Store.FloorHour(bucket), out chosen) || chosen != source)) continue;
                                one.Add(new KeyValuePair<long, object[]>(bucket, new object[] { s.LocalSeconds(bucket), Num(n > 0 ? r.GetDouble(2) / n : 0, 2), Num(r.GetDouble(3), 0) }));
                            }
                    }
                    fine.AddRange(one.Select(k => k.Value));
                }
                if (mixed) fine = fine.OrderBy(p => (long)p[0]).ToList();
                entry["fine"] = fine.ToArray();
            }
        }

        /// <summary>The samples above a level, from the histogram: the bins that start above it and the share of the bin it falls in.</summary>
        static double Above(long[] bins, double level)
        {
            double above = 0;
            for (int i = 1; i < bins.Length; i++)
            {
                if (bins[i] == 0) continue;
                double lo = QueueHist.Lower(i), hi = i >= bins.Length - 1 ? lo : QueueHist.Lower(i + 1);
                if (lo >= level) above += bins[i];
                else if (hi > level) above += bins[i] * (hi - level) / (hi - lo);
            }
            return above;
        }

        static object ScalarLong(Selection s, string sql, string server, long hour)
        {
            using (var c = s.Command(sql)) { P(c, "@h", hour); P(c, "@s", server); object v = c.ExecuteScalar(); return v == null || v is DBNull ? null : (object)Convert.ToInt64(v, CultureInfo.InvariantCulture); }
        }

        /// <summary>The highest value of an hour among one or more metrics of a source.</summary>
        static object ScalarMax(Selection s, string server, long hour, int source, params int[] metrics)
        {
            using (var c = s.Command("SELECT MAX(max) FROM queue_stat_hour WHERE hour_ms=@h AND server=@s AND metric IN (" + string.Join(",", metrics.Select(m => m.ToString(CultureInfo.InvariantCulture))) + ") AND source=@src;"))
            {
                P(c, "@h", hour); P(c, "@s", server); P(c, "@src", (long)source);
                object v = c.ExecuteScalar();
                return v == null || v is DBNull ? null : Num(Convert.ToDouble(v, CultureInfo.InvariantCulture), 0);
            }
        }

        /// <summary>The periods of back pressure that the counters measured, whole hours that touch the period, as [kind, start ms, end ms, source].</summary>
        static IEnumerable<object[]> MeasuredEpisodes(Selection s, SortedDictionary<long, double> covered)
        {
            if (covered == null) yield break;
            foreach (var e in MeasuredPressure.Episodes(covered))
                if (e.End > s.From && e.Start < s.To) yield return new object[] { "BackPressure", e.Start, e.End, (long)MeasuredPressure.SourceCounters };
        }

        // ------------------------------------------------------------------ episodes and next hops

        /// <summary>The stored episodes that touch the period of one server, as [kind, start ms, end ms or null, source]; the starts that two logs both wrote count once.</summary>
        static List<object[]> ReadEpisodes(Selection s, string server)
        {
            var list = new List<object[]>();
            using (var c = s.Command("SELECT kind,start_ms,end_ms,source FROM transport_episode WHERE server=@s AND COALESCE(end_ms,start_ms)>=@a AND start_ms<@b ORDER BY start_ms,source LIMIT 1000;"))
            {
                P(c, "@s", server); P(c, "@a", s.From); P(c, "@b", s.To);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        string kind = r.GetString(0);
                        long start = r.GetInt64(1);
                        if (list.Any(e => (string)e[0] == kind && Math.Abs((long)e[1] - start) < 120000)) continue;
                        list.Add(new object[] { kind, start, r.IsDBNull(2) ? null : (object)r.GetInt64(2), r.GetInt64(3) });
                    }
            }
            return list;
        }

        static IEnumerable<object> ReadNextHops(Selection s, string server, long from, long to)
        {
            var list = new List<object>();
            using (var c = s.Command("SELECT MIN(next_hop),SUM(COALESCE(sessions,0)),SUM(COALESCE(failed,0)),SUM(COALESCE(messages,0)),SUM(COALESCE(bytes,0)),MAX(COALESCE(queue_max,0)) FROM queue_nexthop_hour " +
                "WHERE server=@s AND hour_ms>=@a AND hour_ms<@b GROUP BY next_hop COLLATE NOCASE ORDER BY MAX(COALESCE(queue_max,0)) DESC, SUM(COALESCE(sessions,0)) DESC, 1 LIMIT @k;"))
            {
                P(c, "@s", server); P(c, "@a", from); P(c, "@b", to); P(c, "@k", (long)NextHopsPerServer);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                        list.Add(new Dictionary<string, object>(StringComparer.Ordinal) {
                            { "server", server }, { "nextHop", r.GetString(0) }, { "sessions", r.GetInt64(1) }, { "failed", r.GetInt64(2) }, { "messages", r.GetInt64(3) },
                            { "bytes", r.GetInt64(4) }, { "queueMax", r.GetInt64(5) } });
            }
            return list;
        }

        // ------------------------------------------------------------------ indicators (estimates from the stored events)

        /// <summary>The deferrals per hour and the time in server of every server of the selection, from one read of the events of the period for all of them.</summary>
        sealed class EventScan { public readonly Dictionary<string, SortedDictionary<long, Indicator>> ByServer = new Dictionary<string, SortedDictionary<long, Indicator>>(StringComparer.OrdinalIgnoreCase); }

        static EventScan ScanEvents(Selection s, string[] names)
        {
            var scan = new EventScan();
            if (names.Length == 0) return scan;
            foreach (string name in names) scan.ByServer[name] = new SortedDictionary<long, Indicator>();
            Func<string, long, Indicator> at = (server, h) =>
            {
                var hours = scan.ByServer[server]; Indicator i;
                if (!hours.TryGetValue(h, out i)) hours[h] = i = new Indicator();
                return i;
            };
            var marks = string.Join(",", names.Select((n, k) => "@n" + k.ToString(CultureInfo.InvariantCulture)));
            using (var c = s.Command("SELECT server,(time_ms-((time_ms%3600000+3600000)%3600000)),COUNT(*) FROM message_event INDEXED BY ix_msg_flow " +
                "WHERE time_ms>=@a AND time_ms<@b AND server COLLATE NOCASE IN (" + marks + ") AND event_id='DEFER' GROUP BY server COLLATE NOCASE,2;"))
            {
                P(c, "@a", s.From); P(c, "@b", s.To);
                for (int k = 0; k < names.Length; k++) P(c, "@n" + k.ToString(CultureInfo.InvariantCulture), names[k]);
                using (var r = c.ExecuteReader()) while (r.Read()) at(r.GetString(0), r.GetInt64(1)).Deferrals += r.GetInt64(2);
            }
            long timeFrom = Math.Max(s.From, s.To - s.TimeInServerDays * 86400000L);
            using (var c = s.Command("SELECT s,b,b-a FROM (SELECT server s, MIN(CASE WHEN event_id IN ('RECEIVE','SUBMIT') THEN time_ms END) a, MAX(CASE WHEN event_id IN ('SEND','DELIVER','FAIL','DROP') THEN time_ms END) b " +
                "FROM message_event INDEXED BY ix_msg_flow WHERE time_ms>=@a AND time_ms<@b AND server COLLATE NOCASE IN (" + marks + ") AND internal_id IS NOT NULL GROUP BY server COLLATE NOCASE,internal_id) WHERE a IS NOT NULL AND b IS NOT NULL AND b>=a;"))
            {
                P(c, "@a", timeFrom); P(c, "@b", s.To);
                for (int k = 0; k < names.Length; k++) P(c, "@n" + k.ToString(CultureInfo.InvariantCulture), names[k]);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        long end = r.GetInt64(1); double ms = r.GetInt64(2);
                        var i = at(r.GetString(0), Store.FloorHour(end));
                        i.Time[QueueHist.Bin(ms)]++; i.TimeN++; if (ms < i.TimeMin) i.TimeMin = ms; if (ms > i.TimeMax) i.TimeMax = ms;
                    }
            }
            return scan;
        }

        /// <summary>
        /// The pressure indicators of a server, from the events already stored: the deferrals per hour, the time the messages spent in the server (the
        /// last 7 days of the period; the 95th percentile of the time between the first RECEIVE or SUBMIT and the last SEND, DELIVER, FAIL or DROP of a
        /// message on that server) and the SMTP answers "452 4.3.1" (back pressure) that the server gave. Rows are added to indicators; the back-pressure
        /// episodes (answers less than ten minutes apart) are returned as [kind, start ms, end ms, source].
        /// </summary>
        static List<object[]> ReadIndicators(Selection s, string server, List<object[]> indicators, EventScan scan, SortedDictionary<long, double> covered)
        {
            SortedDictionary<long, Indicator> hours;
            if (!scan.ByServer.TryGetValue(server, out hours)) hours = new SortedDictionary<long, Indicator>();
            // An hour that has a counter shows the sustained time of the back pressure, not the answers 452 4.3.1.
            if (covered != null) foreach (var pair in covered) if (pair.Value > 0 && pair.Key >= Store.FloorHour(s.From) && pair.Key < s.To && !hours.ContainsKey(pair.Key)) hours[pair.Key] = new Indicator();
            Func<long, Indicator> at = h => { Indicator i; if (!hours.TryGetValue(h, out i)) hours[h] = i = new Indicator(); return i; };
            var times = new List<long>();
            using (var c = s.Command("SELECT time_ms FROM smtp_transaction INDEXED BY ix_smtp_flow WHERE time_ms>=@a AND time_ms<@b AND server=@s COLLATE NOCASE AND direction='Receive' AND status='Deferred' " +
                "AND response LIKE '452 4.3.1%' ORDER BY time_ms LIMIT " + RejectionRows.ToString(CultureInfo.InvariantCulture) + ";"))
            {
                P(c, "@a", s.From); P(c, "@b", s.To); P(c, "@s", server);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        long t = r.GetInt64(0), hour = Store.FloorHour(t);
                        if (covered != null && covered.ContainsKey(hour)) continue;
                        times.Add(t); at(hour).Rejections++;
                    }
            }
            foreach (var kv in hours)
            {
                var i = kv.Value;
                double seconds = 0;
                bool measured = covered != null && covered.TryGetValue(kv.Key, out seconds);
                if (i.Deferrals == 0 && i.Rejections == 0 && i.TimeN == 0 && !(measured && seconds > 0)) continue;
                var row = new List<object> { s.LocalSeconds(kv.Key), server, i.Deferrals, i.TimeN > 0 ? Num(QueueHist.Quantile(i.Time, 0.95, i.TimeMin, i.TimeMax), 0) : null, measured ? null : (object)i.Rejections };
                if (covered != null) row.Add(measured ? Num(seconds, 0) : null);
                indicators.Add(row.ToArray());
            }
            var episodes = new List<object[]>();
            if (times.Count > 0)
            {
                long start = times[0], last = times[0];
                foreach (long t in times.Skip(1))
                {
                    if (t - last > EpisodeGapMs) { episodes.Add(new object[] { "BackPressure", start, last + 60000, (long)QueueMetrics.SourceEstimate }); start = t; }
                    last = t;
                }
                episodes.Add(new object[] { "BackPressure", start, last + 60000, (long)QueueMetrics.SourceEstimate });
            }
            return episodes;
        }
    }

    /// <summary>
    /// The size of the transport queue database (mail.que) of each server and the free space of its volume, one reading for each hour of collection (size_hour):
    /// the "queueDatabase" entry of the views of the description of the report (ext.views) and the answer of /api/queues/database. A server that has no reading is listed with none.
    /// </summary>
    internal static class QueueDatabaseSizes
    {
        public static Dictionary<string, object> Build(QueueHistory.Selection s)
        {
            long from = Store.FloorHour(s.From), to = s.To;
            var found = new List<string>();
            using (var c = s.Command("SELECT DISTINCT server FROM size_hour WHERE kind=@k AND hour_ms>=@a AND hour_ms<@b;"))
            {
                c.Parameters.AddWithValue("@k", SizeKinds.Queue); c.Parameters.AddWithValue("@a", from); c.Parameters.AddWithValue("@b", to);
                using (var r = c.ExecuteReader()) while (r.Read()) found.Add(r.GetString(0));
            }
            var names = new List<string>();
            foreach (string n in found.Concat(s.Known ?? new string[0])) if (!string.IsNullOrEmpty(n) && !names.Contains(n, StringComparer.OrdinalIgnoreCase)) names.Add(n);
            names.Sort(StringComparer.OrdinalIgnoreCase);
            if (s.Servers != null && s.Servers.Length > 0) names = names.Where(n => s.Servers.Contains(n, StringComparer.OrdinalIgnoreCase)).ToList();
            int step = (int)Math.Max(1, ((to - from) / 3600000L + QueueHistory.MaxHourlyRows - 1) / QueueHistory.MaxHourlyRows);
            var servers = new List<object>();
            foreach (string name in names)
            {
                var points = new SortedDictionary<long, object[]>();
                object[] latest = null;
                using (var c = s.Command("SELECT hour_ms,bytes,volume_free,volume_total FROM size_hour WHERE server=@s AND kind=@k AND hour_ms>=@a AND hour_ms<@b ORDER BY hour_ms;"))
                {
                    c.Parameters.AddWithValue("@s", name); c.Parameters.AddWithValue("@k", SizeKinds.Queue); c.Parameters.AddWithValue("@a", from); c.Parameters.AddWithValue("@b", to);
                    using (var r = c.ExecuteReader())
                        while (r.Read())
                        {
                            long at = r.GetInt64(0);
                            latest = new object[] { s.LocalSeconds(at), r.GetInt64(1), r.IsDBNull(2) ? null : (object)r.GetInt64(2), r.IsDBNull(3) ? null : (object)r.GetInt64(3) };
                            points[(at - from) / (step * 3600000L)] = latest;
                        }
                }
                object since = null;
                using (var c = s.Command("SELECT MIN(hour_ms) FROM size_hour WHERE server=@s AND kind=@k;"))
                {
                    c.Parameters.AddWithValue("@s", name); c.Parameters.AddWithValue("@k", SizeKinds.Queue);
                    object first = c.ExecuteScalar();
                    if (first != null && !(first is DBNull)) since = s.LocalSeconds(Convert.ToInt64(first, CultureInfo.InvariantCulture));
                }
                servers.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "server", name }, { "since", since }, { "stepHours", step }, { "latest", latest }, { "points", points.Values.ToArray() } });
            }
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", true }, { "servers", servers.ToArray() } };
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>Report.Queues: the host sets the option when this engine has it; an engine without the field always builds the view.</summary>
        static bool QueuesEnabled(ReportRequest request)
        {
            var field = typeof(ReportRequest).GetField("Queues", BindingFlags.Public | BindingFlags.Instance);
            return field == null || field.FieldType != typeof(bool) || (bool)field.GetValue(request);
        }

        static partial void ContributeQueues(ReportContext x)
        {
            var q = x.Request;
            if (!QueuesEnabled(q)) { x.Ext["queues"] = QueueHistory.Unavailable("The queue history is switched off (Report.Queues)."); return; }
            var selection = new QueueHistory.Selection
            {
                From = q.StartMs, To = q.EndMs,
                Servers = q.Edge ? q.EdgeServers : q.Servers,
                Known = q.Edge ? q.EdgeServers : q.ConfiguredServers,
                EdgeServers = q.EdgeServers ?? new string[0],
                LocalSeconds = ms => { object local = x.Local(ms); return local == null ? 0 : Convert.ToInt64(local, CultureInfo.InvariantCulture); },
                Command = sql => x.Store.Command(sql)
            };
            x.Ext["queues"] = QueueHistory.Build(selection);
            try { ViewsExt(x)["queueDatabase"] = QueueDatabaseSizes.Build(selection); }
            catch (Exception error)
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                ViewsExt(x)["queueDatabase"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The queue database size part of the report is not available (" + reason + ").");
            }
        }
    }
}
