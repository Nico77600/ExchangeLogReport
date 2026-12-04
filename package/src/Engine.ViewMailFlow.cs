// =============================================================================
//  Exchange Log Report - engine: mail flow overview
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The figures of the Mail flow overview: five tiles (slower than the late limit, refused or not delivered or pending, deferred, back pressure, highest
//  queue) and one line per server; for an Edge Transport report six tiles (received from the Internet, sent to the Internet, refused during SMTP, slower than the
//  late limit, deferred, back pressure), one line per server with its figures and the messages of each day. The report (ReportBuilder.ContributeViewMail, declared in Engine.Report.cs, implemented here) writes them to
//  ext.views.mail; the portal (GET /api/views/mail, route registered in Engine.Serve.cs) answers them for a selection. Both call MailFlowView.Build, so a
//  report and the portal give the same figures for the same period.
//
//  Two parts, which the portal asks for apart so that the cheap tiles are drawn first:
//    quick     from the hourly tables: mail_stat_hour (late, refused, not delivered, pending), message_rollup (mail refused during the SMTP conversation),
//              queue_stat_hour (highest queue, poison messages) and mail_flow_hour (mail handled, SMTP clients)
//    pressure  from the stored rows of the period, read once each: the DEFER tracking events and the SMTP answers "452 4.3.1" (back pressure)
//  The answers 452 4.3.1 are read in time order, one row at a time: only an open episode per server is kept (its start, its last answer, the totals), so the
//  memory does not depend on the number of rows. Episodes are the ones of the queue history (answers less than ten minutes apart, the last one counted for
//  a minute) and the figure is an estimate from the logs. For a server that has performance counters, the hours with a sample of the sustained back pressure time
//  are measured instead (MeasuredPressure, Engine.ViewHealth.cs): their answers 452 4.3.1 are not counted, the measured periods are added, and the tile and the line of the
//  server say which source they come from (measured, estimate, or mixed when the server has both for different hours).
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The figures of the Mail flow overview of a selection.</summary>
    internal static class MailFlowView
    {
        /// <summary>A delivered message is late when its delivery time reaches this limit: one of the class bounds of the delivery time (StatClasses.DurationMs).</summary>
        internal const long LateLimitMs = 300000;
        /// <summary>The parts of an answer.</summary>
        internal const string PartQuick = "quick", PartPressure = "pressure";

        internal sealed class Selection
        {
            public long From, To;
            /// <summary>Only these servers (any letter case); empty: every server.</summary>
            public string[] Servers = new string[0];
            /// <summary>Servers to list even when nothing was stored for them.</summary>
            public string[] Known = new string[0];
            /// <summary>The wall-clock seconds of a UTC time in the time zone of the report.</summary>
            public Func<long, long> LocalSeconds;
            public Func<string, SqliteCommand> Command;
            public CancellationToken Cancel;
            /// <summary>
            /// False: a mail statistics queue that is not empty leaves the tiles that read it unavailable (the portal never counts rows another writer has not
            /// counted yet). True: those tiles are counted again from the rows (a report).
            /// </summary>
            public bool Recompute;
            /// <summary>"quick", "pressure" or null for both.</summary>
            public string Part;
            /// <summary>Every server of the selection is an Edge Transport server: the figures of an Edge report (received, sent, refused, one line per server with its figures, the days).</summary>
            public bool Edge;
        }

        sealed class Server
        {
            public string Name;
            public long Messages, SmtpTransactions, Late, Refused, NotDelivered, Pending, Deferred;
            // An Edge Transport server: the messages it accepted from outside the organization and handed on, the SMTP transactions it refused, the tracking failures, the days with mail.
            public long Received, Sent, SmtpRefused, Failures, LastMs;
            public readonly HashSet<long> Days = new HashSet<long>();
            public bool HasQueueLog, HasPerformanceLog;
            public double QueueMax = -1, PerformanceMax = -1, PoisonQueueLog = -1, PoisonPerformance = -1;
            public long QueueHour, PerformanceHour;
            /// <summary>The figures of the performance counters and of the performance log, as (hour, source, whether it is a poison figure, highest value); put together by ResolvePerformance.</summary>
            public List<Tuple<long, int, bool, double>> PerformanceRows;
            // The open episode of back pressure and the totals of the closed ones.
            public long EpisodeStart = -1, EpisodeLast, PressureMs, Episodes, LongestStart, LongestEnd, LongestMs;
            // The back pressure of the servers that have counters is measured for their hours with a sample: Covered, and the episodes of each source.
            public bool Covered;
            public long MeasuredEpisodes, EstimatedEpisodes;
            /// <summary>The processes that gave the back pressure counter no value in an hour of the period.</summary>
            public string[] NoValue = new string[0];
            /// <summary>An hour of a server is read from one source only: the performance counters first, the performance log for the hours they have no row for.</summary>
            public void ResolvePerformance()
            {
                if (PerformanceRows == null) return;
                var best = new Dictionary<long, int>();
                foreach (var row in PerformanceRows)
                {
                    int have;
                    if (!best.TryGetValue(row.Item1, out have) || QueueSources.Rank(row.Item2) < QueueSources.Rank(have)) best[row.Item1] = row.Item2;
                }
                foreach (var row in PerformanceRows)
                {
                    int source;
                    if (!best.TryGetValue(row.Item1, out source) || source != row.Item2) continue;
                    double max = row.Item4;
                    if (row.Item3) { PoisonPerformance = Math.Max(PoisonPerformance, max); continue; }
                    HasPerformanceLog = true;
                    if (max > PerformanceMax || (max == PerformanceMax && row.Item1 < PerformanceHour)) { PerformanceMax = max; PerformanceHour = row.Item1; }
                }
                PerformanceRows = null;
            }
            public double Queue { get { return HasQueueLog ? QueueMax : HasPerformanceLog ? PerformanceMax : -1; } }
            public long QueueAt { get { return HasQueueLog ? QueueHour : PerformanceHour; } }
            public double Poison { get { return HasQueueLog ? PoisonQueueLog : HasPerformanceLog ? PoisonPerformance : -1; } }
        }

        /// <summary>The messages of a result family that count in the delivery time: the delivered ones, and on an Edge Transport server the ones handed to the next hop (an Edge never delivers to a mailbox).</summary>
        internal static bool CountsForDelivery(long family, bool edge)
        {
            return family == (int)ResultFamily.Delivered || (edge && family == (int)ResultFamily.SentToNextHop);
        }

        /// <summary>The figures of an Edge Transport selection that the hourly statistics give: the messages accepted from outside the organization and handed on, by local day.</summary>
        sealed class EdgeFigures
        {
            public long Received, Sent;
            public readonly SortedDictionary<long, long[]> Days = new SortedDictionary<long, long[]>();
        }

        static long DayOf(Selection s, long hourMs)
        {
            long seconds = s.LocalSeconds(hourMs);
            return seconds - (((seconds % 86400) + 86400) % 86400);
        }

        static SqliteParameter P(SqliteCommand c, string name, object value) { return c.Parameters.AddWithValue(name, value ?? DBNull.Value); }
        static long L(object v) { return v == null || v is DBNull ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }
        static double D(object v) { return v == null || v is DBNull ? 0 : Convert.ToDouble(v, CultureInfo.InvariantCulture); }
        static Dictionary<string, object> Map() { return new Dictionary<string, object>(StringComparer.Ordinal); }

        public static Dictionary<string, object> Unavailable(string reason)
        {
            var d = Map(); d["available"] = false; d["reason"] = reason; return d;
        }

        /// <summary>The class number of a delivery time that reaches the late limit (a value on a bound is in the class that starts there).</summary>
        internal static int LateClass { get { return Array.IndexOf(StatClasses.DurationMs, LateLimitMs) + 1; } }

        static bool Table(Selection s, string name)
        {
            using (var c = s.Command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=@n;")) { P(c, "@n", name); return L(c.ExecuteScalar()) != 0; }
        }

        static string ServerClause(Selection s, string column, SqliteCommand c)
        {
            if (s.Servers.Length == 0) return "";
            var marks = new List<string>();
            for (int i = 0; i < s.Servers.Length; i++) { marks.Add("@v" + i.ToString(CultureInfo.InvariantCulture)); P(c, "@v" + i.ToString(CultureInfo.InvariantCulture), s.Servers[i]); }
            return " AND " + column + " COLLATE NOCASE IN (" + string.Join(",", marks) + ")";
        }

        static bool Selected(Selection s, string name)
        {
            return s.Servers.Length == 0 || s.Servers.Any(x => string.Equals(x, name, StringComparison.OrdinalIgnoreCase));
        }

        public static Dictionary<string, object> Build(Selection s)
        {
            string part = string.IsNullOrEmpty(s.Part) ? null : s.Part;
            bool quick = part == null || part == PartQuick, pressure = part == null || part == PartPressure;
            var servers = new Dictionary<string, Server>(StringComparer.OrdinalIgnoreCase);
            Func<string, Server> at = name =>
            {
                Server x;
                if (!servers.TryGetValue(name, out x)) servers[name] = x = new Server { Name = name };
                return x;
            };
            foreach (string known in s.Known ?? new string[0]) if (!string.IsNullOrWhiteSpace(known) && Selected(s, known)) at(known);

            var tiles = Map();
            long hourFrom = Store.FloorHour(s.From);
            var edge = s.Edge ? new EdgeFigures() : null;
            if (quick)
            {
                ReadMailFlow(s, hourFrom, at);
                ReadQueues(s, hourFrom, at);
                if (edge == null) tiles["highestQueue"] = HighestQueue(s, servers.Values);
                var late = ReadResults(s, at, edge);
                tiles["late"] = late.Item1;
                if (edge == null) tiles["unresolved"] = late.Item2;
                else
                {
                    ReadEdgeHours(s, hourFrom, at);
                    // The hourly statistics that are being counted leave the tiles that read them unavailable (the portal), not at zero.
                    var counted = !(late.Item1 is Dictionary<string, object> pending && pending.ContainsKey("available"));
                    tiles["received"] = counted ? Count(edge.Received) : late.Item1; tiles["sent"] = counted ? Count(edge.Sent) : late.Item1;
                    tiles["refused"] = ReadSmtpRefused(s, at);
                }
            }
            if (pressure)
            {
                ReadDeferrals(s, at);
                ReadBackPressure(s, at, servers.Values);
                tiles["deferred"] = Deferred(servers.Values);
                tiles["backPressure"] = BackPressure(s, servers.Values);
            }
            // What each server is read for (server_profile): a server that is not read for transport says so instead of "No mail".
            var profile = Table(s, "server_profile") ? ServerProfiles.Functions(s.Command, s.To) : null;
            var list = servers.Values.OrderBy(x => x.Name, StringComparer.OrdinalIgnoreCase).Select(x => Entry(s, x, quick, pressure, profile, edge != null)).ToArray();
            // Nothing collected for the selection: the answer says no more, as the mail statistics do.
            if (list.Length == 0) { var none = Map(); none["available"] = false; return none; }
            var result = Map();
            result["available"] = true;
            if (part != null) result["part"] = part;
            result["lateMs"] = LateLimitMs;
            if (edge != null)
            {
                result["edge"] = true;
                if (quick) result["days"] = edge.Days.Select(d => new object[] { d.Key, d.Value[0], d.Value[1] }).ToArray();
            }
            result["tiles"] = tiles;
            result["servers"] = list;
            return result;
        }

        static object Count(long n) { var t = Map(); t["count"] = n; return t; }

        static object Entry(Selection s, Server x, bool quick, bool pressure, Dictionary<string, string> profile, bool edge)
        {
            var e = Map();
            e["server"] = x.Name;
            if (!ServerProfiles.Does(profile, x.Name, "Transport")) e["functions"] = profile[x.Name];
            if (quick)
            {
                e["messages"] = x.Messages;
                e["smtpClients"] = x.SmtpTransactions > 0;
                e["poison"] = x.Poison > 0 ? (object)(long)Math.Round(x.Poison) : null;
                if (edge)
                {
                    e["received"] = x.Received; e["sent"] = x.Sent; e["refused"] = x.SmtpRefused; e["failures"] = x.Failures; e["activeDays"] = (long)x.Days.Count;
                    e["last"] = x.LastMs > 0 ? (object)s.LocalSeconds(x.LastMs) : null;
                }
            }
            if (pressure) e["backPressure"] = x.Episodes > 0;
            if (pressure && x.Covered) e["pressureSource"] = SourceOf(x);
            if (pressure && x.NoValue.Length > 0) e["pressureNoValue"] = x.NoValue;
            return e;
        }

        // ------------------------------------------------------------------ the hourly tables

        /// <summary>The mail handled and the SMTP transactions of each server, from mail_flow_hour.</summary>
        static void ReadMailFlow(Selection s, long hourFrom, Func<string, Server> at)
        {
            if (!Table(s, "mail_flow_hour")) return;
            using (var c = s.Command("SELECT server,COALESCE(SUM(messages),0),COALESCE(SUM(smtp_in+smtp_out),0) FROM mail_flow_hour WHERE hour_ms>=@a AND hour_ms<@b"))
            {
                P(c, "@a", hourFrom); P(c, "@b", s.To);
                c.CommandText += ServerClause(s, "server", c) + " GROUP BY server COLLATE NOCASE;";
                using (var r = c.ExecuteReader())
                    while (r.Read()) { var x = at(r.GetString(0)); x.Messages += L(r.GetValue(1)); x.SmtpTransactions += L(r.GetValue(2)); }
            }
        }

        /// <summary>The highest queue and the poison messages of each server. Like the queue history, a server is read from its queue log, else from its performance counters and its performance log (an hour from one of them), never from two sources for one hour.</summary>
        static void ReadQueues(Selection s, long hourFrom, Func<string, Server> at)
        {
            if (!Table(s, "queue_stat_hour")) return;
            var performance = new List<Server>();
            int totalLog = QueueMetrics.Messages, totalPerformance = QueueMetrics.MessagesQueuedForDelivery;
            using (var c = s.Command("SELECT server,source,metric,hour_ms,max FROM queue_stat_hour WHERE hour_ms>=@a AND hour_ms<@b AND ((source=@q AND metric IN(@mq,@p)) OR (source IN(@f,@k) AND metric IN(@mf,@p)))"))
            {
                P(c, "@a", hourFrom); P(c, "@b", s.To); P(c, "@q", (long)QueueMetrics.SourceQueueLog); P(c, "@f", (long)QueueMetrics.SourcePerformanceLog); P(c, "@k", (long)QueueMetrics.SourceCounters);
                P(c, "@mq", (long)totalLog); P(c, "@mf", (long)totalPerformance); P(c, "@p", (long)QueueMetrics.Poison);
                c.CommandText += ServerClause(s, "server", c) + ";";
                using (var r = c.ExecuteReader())
                {
                    long rows = 0;
                    while (r.Read())
                    {
                        if ((++rows & 1023) == 0) s.Cancel.ThrowIfCancellationRequested();
                        var x = at(r.GetString(0));
                        long source = r.GetInt64(1), metric = r.GetInt64(2), hour = r.GetInt64(3);
                        double max = D(r.GetValue(4));
                        bool log = source == QueueMetrics.SourceQueueLog;
                        if (metric == QueueMetrics.Poison && log) { x.PoisonQueueLog = Math.Max(x.PoisonQueueLog, max); continue; }
                        // The earliest hour of the highest value.
                        if (log) { x.HasQueueLog = true; if (max > x.QueueMax || (max == x.QueueMax && hour < x.QueueHour)) { x.QueueMax = max; x.QueueHour = hour; } }
                        else
                        {
                            if (x.PerformanceRows == null) { x.PerformanceRows = new List<Tuple<long, int, bool, double>>(); performance.Add(x); }
                            x.PerformanceRows.Add(Tuple.Create(hour, (int)source, metric == QueueMetrics.Poison, max));
                        }
                    }
                }
                foreach (var x in performance) x.ResolvePerformance();
            }
        }

        static object HighestQueue(Selection s, IEnumerable<Server> servers)
        {
            Server best = null;
            foreach (var x in servers.OrderBy(v => v.Name, StringComparer.OrdinalIgnoreCase))
                if (x.Queue >= 0 && (best == null || x.Queue > best.Queue || (x.Queue == best.Queue && x.QueueAt < best.QueueAt))) best = x;
            if (best == null) return null;
            var t = Map();
            t["value"] = (long)Math.Round(best.Queue); t["server"] = best.Name; t["hour"] = s.LocalSeconds(best.QueueAt);
            return t;
        }

        /// <summary>
        /// The delivered messages that reached the late limit and the messages that did not end well (refused, not delivered, pending), from mail_stat_hour for
        /// the whole hours of the period and from the rows of message_rollup for a part of an hour (the same rule as the mail statistics), and the messages
        /// refused during the SMTP conversation (a message of its own in the Messages list), from message_rollup.
        /// </summary>
        static Tuple<object, object> ReadResults(Selection s, Func<string, Server> at, EdgeFigures edge)
        {
            var ok = Table(s, "mail_stat_hour") && Table(s, "mail_stat_dirty") && Table(s, "message_rollup");
            if (!ok) return Tuple.Create<object, object>(Unavailable("NotUpgraded"), Unavailable("NotUpgraded"));
            using (var c = s.Command("SELECT COUNT(*) FROM pragma_table_info('message_rollup') WHERE name IN('family','marks');"))
                if (L(c.ExecuteScalar()) != 2) return Tuple.Create<object, object>(Unavailable("NotUpgraded"), Unavailable("NotUpgraded"));
            bool tables;
            using (var c = s.Command("SELECT EXISTS(SELECT 1 FROM mail_stat_dirty);")) tables = L(c.ExecuteScalar()) == 0;
            if (!tables && !s.Recompute) return Tuple.Create<object, object>(Unavailable("MailStatPending"), Unavailable("MailStatPending"));

            long hA = Store.CeilHour(s.From), hB = Store.FloorHour(s.To), late = 0, refused = 0, notDelivered = 0, pending = 0;
            int lateClass = LateClass;
            Action<string, long, long, long, long, long> add = (name, family, durationClass, n, hour, direction) =>
            {
                if (name == null || !Selected(s, name)) return;
                var x = at(name);
                if (edge != null)
                {
                    // An Edge Transport server delivers nothing to a mailbox: what it handed to the next hop counts as delivered.
                    if (CountsForDelivery(family, true) && durationClass >= lateClass) { x.Late += n; late += n; }
                    long[] day;
                    if (direction == Store.StatDirectionInbound && family != (int)ResultFamily.RefusedAtTheDoor)
                    {
                        x.Received += n; edge.Received += n;
                        if (!edge.Days.TryGetValue(DayOf(s, hour), out day)) edge.Days[DayOf(s, hour)] = day = new long[2];
                        day[0] += n;
                    }
                    else if (direction == Store.StatDirectionOutbound && CountsForDelivery(family, true))
                    {
                        x.Sent += n; edge.Sent += n;
                        if (!edge.Days.TryGetValue(DayOf(s, hour), out day)) edge.Days[DayOf(s, hour)] = day = new long[2];
                        day[1] += n;
                    }
                    return;
                }
                if (family == (int)ResultFamily.Delivered && durationClass >= lateClass) { x.Late += n; late += n; }
                else if (family == (int)ResultFamily.RefusedAtTheDoor) { x.Refused += n; refused += n; }
                else if (family == (int)ResultFamily.NotDelivered) { x.NotDelivered += n; notDelivered += n; }
                else if (family == (int)ResultFamily.Pending) { x.Pending += n; pending += n; }
            };
            Action<long, long> recompute = (a, b) =>
            {
                using (var c = s.Command(Store.MailStatRowsSql + ";"))
                {
                    P(c, "@a", a); P(c, "@b", b);
                    using (var r = c.ExecuteReader())
                    {
                        long rows = 0;
                        while (r.Read())
                        {
                            if ((++rows & 1023) == 0) s.Cancel.ThrowIfCancellationRequested();
                            add(r.IsDBNull(1) ? null : Packed.Text(r.GetValue(1)), L(r.GetValue(3)), L(r.GetValue(4)), L(r.GetValue(6)), L(r.GetValue(0)), L(r.GetValue(2)));
                        }
                    }
                }
            };
            if (tables && hA < hB)
            {
                if (edge != null)
                {
                    // The hours of an Edge Transport selection: every direction and result, the classes of the delivery time cut at the late limit.
                    using (var c = s.Command("SELECT server,hour_ms,direction,status,duration_class>=@lc,SUM(n) FROM mail_stat_hour WHERE hour_ms>=@a AND hour_ms<@b"))
                    {
                        P(c, "@a", hA); P(c, "@b", hB); P(c, "@lc", (long)lateClass);
                        c.CommandText += ServerClause(s, "server", c) + " GROUP BY server COLLATE NOCASE,hour_ms,direction,status,duration_class>=@lc;";
                        using (var r = c.ExecuteReader())
                        {
                            long rows = 0;
                            while (r.Read())
                            {
                                if ((++rows & 1023) == 0) s.Cancel.ThrowIfCancellationRequested();
                                add(r.GetString(0), L(r.GetValue(3)), L(r.GetValue(4)) != 0 ? lateClass : 0, L(r.GetValue(5)), L(r.GetValue(1)), L(r.GetValue(2)));
                            }
                        }
                    }
                }
                else
                using (var c = s.Command("SELECT server,status,duration_class,SUM(n) FROM mail_stat_hour WHERE hour_ms>=@a AND hour_ms<@b AND status IN(1,4,5,7)"))
                {
                    P(c, "@a", hA); P(c, "@b", hB);
                    c.CommandText += ServerClause(s, "server", c) + " GROUP BY server COLLATE NOCASE,status,duration_class;";
                    using (var r = c.ExecuteReader()) while (r.Read()) add(r.GetString(0), L(r.GetValue(1)), L(r.GetValue(2)), L(r.GetValue(3)), 0, 0);
                }
                if (s.From < hA) recompute(s.From, hA);
                if (hB < s.To) recompute(hB, s.To);
            }
            else recompute(s.From, s.To);

            // Mail refused during the SMTP conversation has no tracking event: the rollup rows of kind 1 (an Edge Transport selection counts the refused transactions instead).
            if (edge == null)
            using (var c = s.Command("SELECT v.text,r.family,COUNT(*) FROM message_rollup r INDEXED BY ix_rollup_last LEFT JOIN message_rollup_value v ON v.id=r.servers " +
                "WHERE r.kind=1 AND r.member_last_ms>=@a AND r.member_last_ms<@b AND r.family IN(4,5,7) GROUP BY r.servers,r.family;"))
            {
                P(c, "@a", s.From); P(c, "@b", s.To);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        string text = r.IsDBNull(0) ? null : r.GetString(0);
                        int cut = text == null ? -1 : text.IndexOf(" > ", StringComparison.Ordinal);
                        string name = text == null ? null : cut < 0 ? text : text.Substring(0, cut);
                        add(string.IsNullOrWhiteSpace(name) ? null : name, L(r.GetValue(1)), 0, L(r.GetValue(2)), 0, 0);
                    }
            }
            var lateTile = Map(); lateTile["count"] = late; lateTile["limitMs"] = LateLimitMs;
            var unresolved = Map(); unresolved["count"] = refused + notDelivered + pending; unresolved["refused"] = refused; unresolved["notDelivered"] = notDelivered; unresolved["pending"] = pending;
            return Tuple.Create<object, object>(lateTile, unresolved);
        }

        /// <summary>The tracking failures, the days with mail and the last activity of each Edge Transport server, from the hours of mail_flow_hour.</summary>
        static void ReadEdgeHours(Selection s, long hourFrom, Func<string, Server> at)
        {
            if (!Table(s, "mail_flow_hour")) return;
            using (var c = s.Command("SELECT server,hour_ms,tracking+smtp_in+smtp_out,failures,MAX(COALESCE(tracking_last_ms,0),COALESCE(smtp_last_ms,0)) FROM mail_flow_hour WHERE hour_ms>=@a AND hour_ms<@b"))
            {
                P(c, "@a", hourFrom); P(c, "@b", s.To);
                c.CommandText += ServerClause(s, "server", c) + ";";
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var x = at(r.GetString(0));
                        x.Failures += L(r.GetValue(3));
                        if (L(r.GetValue(2)) <= 0) continue;
                        x.Days.Add(DayOf(s, L(r.GetValue(1))));
                        x.LastMs = Math.Max(x.LastMs, Math.Min(L(r.GetValue(4)), s.To - 1));
                    }
            }
        }

        /// <summary>
        /// The SMTP transactions that were refused (status Rejected, either direction, as the SMTP figures of the mail statistics count them): the whole hours from
        /// mail_flow_hour, the part of an hour at either end of the period from the stored transactions.
        /// </summary>
        static object ReadSmtpRefused(Selection s, Func<string, Server> at)
        {
            long total = 0, a = Store.CeilHour(s.From), b = Store.FloorHour(s.To);
            bool hours = Table(s, "mail_flow_hour") && a < b;
            if (hours)
                using (var c = s.Command("SELECT server,COALESCE(SUM(smtp_rejected),0) FROM mail_flow_hour WHERE hour_ms>=@a AND hour_ms<@b"))
                {
                    P(c, "@a", a); P(c, "@b", b);
                    c.CommandText += ServerClause(s, "server", c) + " GROUP BY server COLLATE NOCASE;";
                    using (var r = c.ExecuteReader()) while (r.Read()) { long n = L(r.GetValue(1)); at(r.GetString(0)).SmtpRefused += n; total += n; }
                }
            if (!Table(s, "smtp_transaction")) return Count(total);
            Action<long, long> scan = (from, to) =>
            {
                if (from >= to) return;
                using (var c = s.Command("SELECT server,COUNT(*) FROM smtp_transaction INDEXED BY ix_smtp_flow WHERE time_ms>=@a AND time_ms<@b AND status='Rejected'"))
                {
                    P(c, "@a", from); P(c, "@b", to);
                    c.CommandText += ServerClause(s, "server", c) + " GROUP BY server COLLATE NOCASE;";
                    using (var r = c.ExecuteReader()) while (r.Read()) { long n = L(r.GetValue(1)); at(r.GetString(0)).SmtpRefused += n; total += n; }
                }
            };
            if (hours) { scan(s.From, a); scan(b, s.To); } else scan(s.From, s.To);
            return Count(total);
        }

        // ------------------------------------------------------------------ the stored rows of the period

        /// <summary>The DEFER tracking events of each server: one grouped read of the covering index of the mail flow.</summary>
        static void ReadDeferrals(Selection s, Func<string, Server> at)
        {
            if (!Table(s, "message_event")) return;
            using (var c = s.Command("SELECT server,COUNT(*) FROM message_event INDEXED BY ix_msg_flow WHERE time_ms>=@a AND time_ms<@b AND event_id='DEFER'"))
            {
                P(c, "@a", s.From); P(c, "@b", s.To);
                c.CommandText += ServerClause(s, "server", c) + " GROUP BY server COLLATE NOCASE;";
                using (var r = c.ExecuteReader()) while (r.Read()) at(r.GetString(0)).Deferred += L(r.GetValue(1));
            }
        }

        /// <summary>
        /// The answers 452 4.3.1 that the servers gave, in time order, one row at a time. A server keeps one open episode: its first and last answer; an answer
        /// more than ten minutes after the last one closes the episode (it counts until a minute after its last answer) and opens the next. Nothing but the
        /// totals of the closed episodes and the longest one is kept, whatever the number of answers.
        /// </summary>
        static void ReadBackPressure(Selection s, Func<string, Server> at, IEnumerable<Server> all)
        {
            // What the counters measured: the hours of a server that have a sample are measured, and the answers 452 4.3.1 of those hours are not counted.
            var covered = MeasuredPressure.Read(s.Command, s.From, s.To, s.Servers);
            var known = all.ToDictionary(v => v.Name, v => v, StringComparer.OrdinalIgnoreCase);
            foreach (var pair in MeasuredPressure.NoValue(s.Command, s.From, s.To, s.Servers, null))
            {
                Server missing;
                if (known.TryGetValue(pair.Key, out missing)) missing.NoValue = pair.Value.Keys.ToArray();
            }
            foreach (var pair in covered)
            {
                Server x;
                if (pair.Value.Count == 0 || !known.TryGetValue(pair.Key, out x)) continue;
                x.Covered = true;
                foreach (var e in MeasuredPressure.Episodes(pair.Value))
                {
                    if (e.End <= s.From || e.Start >= s.To) continue;
                    long length = (long)Math.Round(e.Seconds * 1000);
                    x.Episodes++; x.MeasuredEpisodes++; x.PressureMs += length;
                    if (length > x.LongestMs) { x.LongestMs = length; x.LongestStart = e.Start; x.LongestEnd = e.End; }
                }
            }
            if (!Table(s, "smtp_transaction")) return;
            using (var c = s.Command("SELECT time_ms,server FROM smtp_transaction INDEXED BY ix_smtp_flow WHERE time_ms>=@a AND time_ms<@b AND direction='Receive' AND status='Deferred' AND response LIKE '452 4.3.1%'"))
            {
                P(c, "@a", s.From); P(c, "@b", s.To);
                c.CommandText += ServerClause(s, "server", c) + " ORDER BY time_ms;";
                using (var r = c.ExecuteReader())
                {
                    long rows = 0;
                    while (r.Read())
                    {
                        if ((++rows & 1023) == 0) s.Cancel.ThrowIfCancellationRequested();
                        var x = at(r.GetString(1));
                        long t = r.GetInt64(0);
                        SortedDictionary<long, double> measured;
                        if (x.Covered && covered.TryGetValue(x.Name, out measured) && measured.ContainsKey(Store.FloorHour(t))) continue;
                        if (x.EpisodeStart >= 0 && t - x.EpisodeLast > QueueHistory.EpisodeGapMs) Close(x);
                        if (x.EpisodeStart < 0) x.EpisodeStart = t;
                        x.EpisodeLast = t;
                    }
                }
            }
            foreach (var x in all) if (x.EpisodeStart >= 0) Close(x);
        }

        static void Close(Server x)
        {
            long end = x.EpisodeLast + 60000, length = end - x.EpisodeStart;
            x.Episodes++; x.EstimatedEpisodes++; x.PressureMs += length;
            if (length > x.LongestMs) { x.LongestMs = length; x.LongestStart = x.EpisodeStart; x.LongestEnd = end; }
            x.EpisodeStart = -1;
        }

        static object Deferred(IEnumerable<Server> servers)
        {
            Server top = null; long total = 0, count = 0;
            foreach (var x in servers.OrderBy(v => v.Name, StringComparer.OrdinalIgnoreCase))
            {
                if (x.Deferred <= 0) continue;
                total += x.Deferred; count++;
                if (top == null || x.Deferred > top.Deferred) top = x;
            }
            var t = Map();
            t["count"] = total; t["servers"] = count; t["server"] = top == null ? null : top.Name;
            return t;
        }

        static object BackPressure(Selection s, IEnumerable<Server> servers)
        {
            Server worst = null; long total = 0, count = 0, episodes = 0, measured = 0, estimated = 0;
            int covered = 0, listed = 0;
            foreach (var x in servers.OrderBy(v => v.Name, StringComparer.OrdinalIgnoreCase))
            {
                listed++; if (x.Covered) covered++;
                if (x.Episodes == 0) continue;
                total += x.PressureMs; count++; episodes += x.Episodes; measured += x.MeasuredEpisodes; estimated += x.EstimatedEpisodes;
                if (worst == null || x.PressureMs > worst.PressureMs) worst = x;
            }
            var t = Map();
            // One source for the tile: measured when every period was, estimate when every period was, else mixed; with no period, measured when every server has counters.
            string source = episodes > 0 ? (measured > 0 && estimated > 0 ? "mixed" : measured > 0 ? "measured" : "estimate") : covered == 0 ? "estimate" : covered == listed ? "measured" : "mixed";
            t["ms"] = total; t["episodes"] = episodes; t["servers"] = count; t["source"] = source;
            t["server"] = worst == null ? null : worst.Name;
            t["from"] = worst == null ? null : (object)s.LocalSeconds(worst.LongestStart);
            t["to"] = worst == null ? null : (object)s.LocalSeconds(worst.LongestEnd);
            if (covered > 0) t["serverSource"] = worst == null ? null : SourceOf(worst);
            return t;
        }

        /// <summary>The source of the back pressure of a server that has counters: measured, estimate (the periods it had were all estimated), or mixed.</summary>
        static string SourceOf(Server x)
        {
            return x.MeasuredEpisodes > 0 && x.EstimatedEpisodes > 0 ? "mixed" : x.MeasuredEpisodes > 0 || x.EstimatedEpisodes == 0 ? "measured" : "estimate";
        }
    }

    internal sealed partial class ServeRead
    {
        /// <summary>The parameters of GET /api/views/mail: the selection and the part asked for (quick or pressure; none: both).</summary>
        internal static readonly string[] ViewMailParameters = { "from", "to", "server", "user", "part" };
        /// <summary>Whether GET /api/views/mail is admitted and timed as an aggregate: its pressure part reads the stored rows of the period.</summary>
        internal const bool ViewMailAggregate = true;

        /// <summary>The tiles and the servers of the Mail flow view.</summary>
        internal object ViewMail(ServeFilter f)
        {
            LimitSelection(f);
            string part = f.Query == null ? null : f.Query["part"];
            if (part != null)
            {
                part = part.Trim().ToLowerInvariant();
                if (part != MailFlowView.PartQuick && part != MailFlowView.PartPressure) throw new ServeError(400, "InvalidParameter", "part must be quick or pressure.");
            }
            return ViewMailPart(f, part);
        }

        /// <summary>One part of the Mail flow view for the selection (null: both).</summary>
        internal object ViewMailPart(ServeFilter f, string part)
        {
            if (f.User != null) return MailFlowView.Unavailable("UserFilter");
            var zone = _options.Zone;
            return MailFlowView.Build(new MailFlowView.Selection
            {
                From = f.From, To = f.To, Servers = f.Server == null ? new string[0] : new[] { f.Server }, Known = SourceServers().ToArray(),
                LocalSeconds = ms => TimeUtil.ToLocalSeconds(ms, zone), Command = Command, Cancel = _cancel, Recompute = false, Part = part, Edge = Edges(f.To).Only
            });
        }

        /// <summary>The Edge Transport servers of a database, and whether every server of it is one (then the portal has the structure of an Edge report).</summary>
        internal sealed class EdgeScope
        {
            internal string[] Servers = new string[0];
            internal bool Only;
        }

        /// <summary>
        /// The roles the collection recorded (server_profile, at the end of the period) of the servers whose logs are stored. A server with no recorded role is a Mailbox server: a
        /// database that does not hold one (an earlier schema) is never an Edge database.
        /// </summary>
        internal EdgeScope Edges(long toMs)
        {
            var scope = new EdgeScope();
            using (var c = Command("SELECT 1 FROM sqlite_master WHERE type='table' AND name='server_profile';"))
                if (c.ExecuteScalar() == null) return scope;
            var roles = ServerProfiles.Roles(Command, toMs);
            var all = SourceServers();
            scope.Servers = all.Where(s => { string role; return roles.TryGetValue(s, out role) && string.Equals(role, "Edge", StringComparison.OrdinalIgnoreCase); }).ToArray();
            scope.Only = all.Count > 0 && scope.Servers.Length == all.Count;
            return scope;
        }
    }

    public static partial class ReportBuilder
    {
        static partial void ContributeViewMail(ReportContext x)
        {
            var q = x.Request;
            try
            {
                if (q.Users.Any(u => !string.IsNullOrWhiteSpace(u))) { ViewsExt(x)["mail"] = MailFlowView.Unavailable("UserFilter"); return; }
                ViewsExt(x)["mail"] = MailFlowView.Build(new MailFlowView.Selection
                {
                    From = q.StartMs, To = q.EndMs, Servers = q.Servers.Where(s => !string.IsNullOrWhiteSpace(s)).ToArray(), Known = q.ConfiguredServers ?? new string[0],
                    LocalSeconds = ms => { object local = x.Local(ms); return local == null ? 0 : Convert.ToInt64(local, CultureInfo.InvariantCulture); },
                    Command = sql => x.Store.Command(sql), Recompute = true, Edge = q.Edge
                });
            }
            catch (Exception error)
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                ViewsExt(x)["mail"] = MailFlowView.Unavailable("Failed");
                x.Result.Warnings.Add("The mail flow overview of the report is not available (" + reason + ").");
            }
        }
    }
}
