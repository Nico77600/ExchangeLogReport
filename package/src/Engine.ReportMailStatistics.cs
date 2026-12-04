// =============================================================================
//  Exchange Log Report - engine, mail statistics
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The mail statistics of a selection (a period, servers, a direction), computed from the derived tables when their queues are empty and from the
//  rows otherwise, with the same statements: the report (ReportBuilder.ContributeMailStatistics, declared in Engine.Report.cs) and the portal
//  (GET /api/smtp/statistics, Engine.ServeStatistics.cs) share MailStatistics.Compute, so that both give the same figures.
//
//  Honest labels: "transactions" are the MAIL FROM commands that reached a result (smtp_client_hour); connections, which include those that carried no
//  mail, are counted from the upgrade to schema 14 on (smtp_connection_hour) and are null before. Delivery time is the time between the first and the
//  last event of a delivered message on the collected servers. A message belongs to the server of its first event and to the hour of its last event.
//  The tab holds counts, shares, durations, sizes, connector names, domains and, for relays, the address and HELO name of internal machines; a mailbox
//  address is never part of it unless Report.MailStatistics.TopAddresses is set.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>What the report reads of the options Report.MailStatistics.* (the host copies them by name when the field exists).</summary>
    public sealed partial class ReportRequest
    {
        public bool MailStatistics = true, MailStatisticsTopAddresses;
        public int MailStatisticsTopDomains = 20, MailStatisticsMinDomainMessages = 5, MailStatisticsMaxDomains = 50000;
    }

    /// <summary>The selection and the limits of one computation of the mail statistics.</summary>
    internal sealed class MailStatQuery
    {
        public long From, To;
        public string[] Servers = new string[0];
        /// <summary>-1: every direction; else one of Store.StatDirectionInbound, StatDirectionOutbound, StatDirectionInternal.</summary>
        public int Direction = -1;
        public TimeZoneInfo Zone = TimeZoneInfo.Utc;
        public int TopDomains = 20, MinDomainMessages = 5, MaxDomains = 50000, TopRelays = 20, TopRefusals = 20;
        public bool TopAddresses;
        /// <summary>Every server of the selection is an Edge Transport server: what an Edge server hands to the next hop counts as delivered, the refusals say who refused, the top lists are the sending hosts and the destinations.</summary>
        public bool Edge;
        /// <summary>Only what the tiles and the description need (cheap, from the hourly tables).</summary>
        public bool Summary;
        /// <summary>The most messages whose delivery times and sizes are sorted for exact figures; beyond it they are interpolated inside their classes.</summary>
        public long ExactRowsMax = 1000000;
        /// <summary>The most tracked messages a scan of their senders and recipients may read; beyond it the domains are not listed (0: no limit).</summary>
        public long DomainRowsMax;
        /// <summary>The most SMTP transactions whose sessions and refusal reasons are read from the transaction rows (0: no limit).</summary>
        public long TransactionRowsMax;
        public long MemoryBytes;
        public CancellationToken Cancel;
        /// <summary>The hourly tables are not read while a queue is not empty (the portal answers 503 before it gets here; the report recomputes).</summary>
        public bool UseTables = true;
        public Func<long, object> Local;
    }

    internal sealed class MailStatResult
    {
        public Dictionary<string, object> Ext;
        public List<object[]> HourlyRows = new List<object[]>(), ConnectorRows = new List<object[]>(), DomainRows = new List<object[]>();
    }

    /// <summary>
    /// Who refused or deferred a mail on an Edge Transport server, deduced from the SMTP response that the protocol log kept. This table is the one place of the
    /// product that says so: an entry names an origin only for a response that identifies it by its text or by its enhanced status code; every other response
    /// (a transport rule, which says what its author wrote, and the answers that several agents share) has no origin ("not determined"), and nothing is
    /// guessed. A response that the log of a send connector holds was given by the destination.
    /// </summary>
    internal static class RefusedBy
    {
        internal const string Connection = "Connection filtering", Recipient = "Recipient filtering", Sender = "Sender filtering", Content = "Content filtering",
            Connector = "Receive connector", BackPressure = "Back pressure", Destination = "Destination";

        sealed class Entry
        {
            public string Direction, Origin, Words, Enhanced;
            public string[] Needles;
        }

        // The needles are searched in the whole response, in any letter case; Enhanced, when given, is the enhanced status code of the response. Both must hold.
        static readonly Entry[] Table =
        {
            new Entry { Direction = "Receive", Origin = Sender, Enhanced = "5.1.0", Needles = new[] { "Sender denied" }, Words = "the sender is on the blocked senders list" },
            new Entry { Direction = "Receive", Origin = Content, Needles = new[] { "rejected as spam by Content Filtering" }, Words = "the message was refused as spam" },
            new Entry { Direction = "Receive", Origin = Connection, Needles = new[] { "Client host [", "] blocked" }, Words = "the address of the sending host is blocked" },
            new Entry { Direction = "Receive", Origin = Connection, Needles = new[] { "External client with IP address ", "does not have permissions to submit to this server" }, Words = "the address of the sending host is blocked" },
            new Entry { Direction = "Receive", Origin = Connection, Needles = new[] { "your IP has been found on a block list" }, Words = "the address of the sending host is blocked" },
            new Entry { Direction = "Receive", Origin = Recipient, Enhanced = "5.1.1", Needles = new[] { "User unknown" }, Words = "the recipient does not exist in your organization" },
            new Entry { Direction = "Receive", Origin = Connector, Enhanced = "5.7.54", Needles = new string[0], Words = "the server does not relay mail to this domain for this client" },
            new Entry { Direction = "Receive", Origin = Connector, Needles = new[] { "Unable to relay" }, Words = "the server does not relay mail to this domain for this client" },
            new Entry { Direction = "Receive", Origin = Connector, Enhanced = "5.7.57", Needles = new string[0], Words = "the client must sign in before sending" },
            new Entry { Direction = "Receive", Origin = Connector, Enhanced = "5.3.4", Needles = new[] { "Message size exceeds fixed maximum message size" }, Words = "the message is too large" },
            new Entry { Direction = "Receive", Origin = BackPressure, Enhanced = "4.3.1", Needles = new string[0], Words = "the server was short of disk or memory (back pressure): the sender tries again" }
        };

        /// <summary>The origin of a refusal or a deferral and its words; null when the response does not identify it.</summary>
        internal static string Of(string direction, bool deferred, string enhanced, string response, out string words)
        {
            words = null;
            if (string.Equals(direction, "Send", StringComparison.OrdinalIgnoreCase))
            {
                words = deferred ? "the destination asked to try again later, or did not answer" : "the destination refused the mail";
                return Destination;
            }
            if (!string.Equals(direction, "Receive", StringComparison.OrdinalIgnoreCase)) return null;
            foreach (var e in Table)
            {
                if (e.Enhanced != null && !string.Equals(e.Enhanced, enhanced, StringComparison.Ordinal)) continue;
                bool all = true;
                foreach (var needle in e.Needles) if ((response ?? "").IndexOf(needle, StringComparison.OrdinalIgnoreCase) < 0) { all = false; break; }
                if (!all) continue;
                words = e.Words;
                return e.Origin;
            }
            return null;
        }
    }

    /// <summary>The side of an SMTP client or destination of an Edge Transport server: the Internet, or your organization (its Exchange servers, which an Edge server serves).</summary>
    internal static class PerimeterSide
    {
        internal const string Internet = "Internet", Organization = "Your organization";

        /// <summary>A client of a receive connector: a private address, or a HELO name of an accepted domain of the organization.</summary>
        internal static string OfClient(MailFlowRules rules, string ip, string helo)
        {
            if (MailStatFigures.PrivateAddress(ip)) return Organization;
            string name = (helo ?? "").Trim().ToLowerInvariant();
            return name.Length > 0 && rules != null && rules.IsAcceptedDomain(name) ? Organization : Internet;
        }

        /// <summary>A destination of a send connector: a private address, or a connector that stays inside the organization (EdgeSync, the connectors of Exchange Online).</summary>
        internal static string OfDestination(MailFlowRules rules, string ip, string connector)
        {
            if (MailStatFigures.PrivateAddress(ip)) return Organization;
            return rules != null && !string.IsNullOrWhiteSpace(connector) && rules.IsInternalConnector(connector) ? Organization : Internet;
        }
    }

    internal static class MailStatFigures
    {
        internal const string Wording = "Delivery time on the collected servers.";

        struct StatRow { public long H; public string S; public int Dr, Fam, Dc, Sc; public long N, B, Du; }

        sealed class Counter { public long Messages, Bytes, Refused; }

        /// <summary>The meaning of an enhanced status code of a refusal or a deferral, from the approved wording of the reasons ("Reasons in words").</summary>
        static readonly Dictionary<string, string> Meaning = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            { "4.3.1", "the server was short of disk or memory (back pressure)" },
            { "4.4.1", "the other server did not answer, or closed the connection" }, { "4.4.2", "the other server did not answer, or closed the connection" },
            { "4.4.7", "the message waited too long and expired" },
            { "5.1.1", "this address does not exist" },
            { "5.2.2", "the mailbox is full" },
            { "5.2.3", "the message is too large" }, { "5.3.4", "the message is too large" },
            { "5.4.6", "the message went round in a loop" }, { "5.4.14", "the message went round in a loop" },
            { "5.7.1", "the sender is not allowed to send to this recipient" },
            { "5.7.54", "the server does not relay mail to this domain for this client" },
            { "5.7.57", "the client must sign in before sending" },
            { "5.7.133", "this group accepts only signed-in senders" }
        };

        static string MeaningOf(string enhanced)
        {
            string text;
            if (enhanced == null) return "";
            if (Meaning.TryGetValue(enhanced, out text)) return text;
            if (enhanced.StartsWith("4.7.", StringComparison.Ordinal)) return "the two servers could not agree on encryption (TLS)";
            return "";
        }

        // ------------------------------------------------------------------ helpers

        sealed class Ctx
        {
            public Func<string, SqliteCommand> Command;
            public MailStatQuery Q;
            public HashSet<string> Servers;
            public string Where(string column, List<object> p)
            {
                if (Q.Servers.Length == 0) return "";
                var parts = new List<string>();
                for (int i = 0; i < Q.Servers.Length; i++) { parts.Add(column + "=@sv" + i.ToString(CultureInfo.InvariantCulture) + " COLLATE NOCASE"); p.Add("@sv" + i.ToString(CultureInfo.InvariantCulture)); p.Add(Q.Servers[i]); }
                return " AND (" + string.Join(" OR ", parts) + ")";
            }
            public IEnumerable<object[]> Read(string sql, params object[] p)
            {
                using (var c = Command(sql))
                {
                    for (int i = 0; i + 1 < p.Length; i += 2) c.Parameters.AddWithValue((string)p[i], p[i + 1] ?? DBNull.Value);
                    using (var r = c.ExecuteReader())
                    {
                        long n = 0;
                        while (r.Read())
                        {
                            if ((++n & 1023) == 0) Q.Cancel.ThrowIfCancellationRequested();
                            var row = new object[r.FieldCount];
                            for (int i = 0; i < row.Length; i++) row[i] = r.IsDBNull(i) ? null : r.GetValue(i);
                            yield return row;
                        }
                    }
                }
            }
            public long One(string sql, params object[] p) { foreach (var r in Read(sql, p)) return r[0] == null ? 0 : Convert.ToInt64(r[0], CultureInfo.InvariantCulture); return 0; }
            public bool Table(string name) { return One("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='" + name + "';") != 0; }
        }

        static long L(object v) { return v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }
        static string T(object v) { return v == null ? null : Packed.Text(v); }

        static bool SmtpDirectionMatches(MailStatQuery q, string direction)
        {
            if (q.Direction < 0) return true;
            bool receive = string.Equals(direction, "Receive", StringComparison.OrdinalIgnoreCase);
            return q.Direction == Store.StatDirectionInbound ? receive : q.Direction == Store.StatDirectionOutbound ? !receive : false;
        }

        /// <summary>Receive or Send, whatever spelling a counter was written with (Receive, Inbound, Incoming; Send, Outbound, Outgoing).</summary>
        static string NormalDirection(string text)
        {
            string t = (text ?? "").Trim();
            return t.StartsWith("rec", StringComparison.OrdinalIgnoreCase) || t.StartsWith("in", StringComparison.OrdinalIgnoreCase) ? "Receive" : "Send";
        }

        static bool IsOldTls(string version)
        {
            return version.StartsWith("SSL", StringComparison.OrdinalIgnoreCase) || version.StartsWith("TLS 1.0", StringComparison.OrdinalIgnoreCase) || version.StartsWith("TLS 1.1", StringComparison.OrdinalIgnoreCase);
        }

        internal static bool PrivateAddress(string host)
        {
            System.Net.IPAddress ip;
            if (string.IsNullOrEmpty(host) || !System.Net.IPAddress.TryParse(host, out ip)) return false;
            if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
            if (System.Net.IPAddress.IsLoopback(ip)) return true;
            var b = ip.GetAddressBytes();
            if (b.Length == 4) return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254);
            return (b[0] & 0xFE) == 0xFC || (b[0] == 0xFE && (b[1] & 0xC0) == 0x80);
        }

        // ------------------------------------------------------------------ percentiles

        /// <summary>The value at fraction p of a distribution held in classes (counts has one more entry than bounds), interpolated inside its class; the open class gives its lower bound.</summary>
        internal static double? ClassPercentile(long[] counts, long[] bounds, double p)
        {
            long total = counts.Sum();
            if (total == 0) return null;
            double rank = p * total, cumulative = 0;
            int last = 0;
            for (int i = 0; i < counts.Length; i++)
            {
                if (counts[i] == 0) continue;
                last = i;
                if (cumulative + counts[i] >= rank)
                {
                    double lower = i == 0 ? 0 : bounds[i - 1];
                    if (i >= bounds.Length) return lower;
                    return lower + (rank - cumulative) / counts[i] * (bounds[i] - lower);
                }
                cumulative += counts[i];
            }
            return last == 0 ? 0 : bounds[last - 1];
        }

        /// <summary>The value of rank ceil(p x n) of the sorted values (nearest rank).</summary>
        internal static long NearestRank(List<long> sorted, double p)
        {
            int index = (int)Math.Ceiling(p * sorted.Count) - 1;
            return sorted[Math.Max(0, Math.Min(sorted.Count - 1, index))];
        }

        static object Round(double? value) { return value.HasValue ? (object)Math.Round(value.Value, 1) : null; }
        static double Share(long part, long whole) { return whole <= 0 ? 0 : Math.Round((double)part / whole, 4); }

        // ------------------------------------------------------------------ the figures

        internal static MailStatResult Compute(Func<string, SqliteCommand> command, MailStatQuery q)
        {
            var ctx = new Ctx { Command = command, Q = q };
            var result = new MailStatResult();
            var ext = new Dictionary<string, object>(StringComparer.Ordinal);
            result.Ext = ext;
            long from = q.From, to = q.To;
            bool tables = q.UseTables && ctx.Table("mail_stat_hour") && ctx.Table("mail_stat_dirty") && ctx.One("SELECT EXISTS(SELECT 1 FROM mail_stat_dirty);") == 0;
            bool hasResultColumns = ctx.One("SELECT COUNT(*) FROM pragma_table_info('message_rollup') WHERE name IN('family','marks');") == 2;
            if (!hasResultColumns) { ext["available"] = false; ext["reason"] = "The database has not been upgraded to the current schema."; return result; }

            var rows = StatRows(ctx, from, to, tables);
            long messages = rows.Sum(r => r.N);
            long transactions = ctx.One("SELECT COALESCE(SUM(smtp_in+smtp_out),0) FROM mail_flow_hour WHERE hour_ms>=@a AND hour_ms<@b" + ServerFilter(ctx, "server"), Params(ctx, from, to));
            if (messages == 0 && transactions == 0)
            {
                ext["available"] = false;
                return result;
            }
            ext["available"] = true;
            long sinceConnections = Metadata(ctx, Store.SmtpConnectionsSinceKey), sinceTls = Metadata(ctx, Store.TlsDetailSinceKey);
            ext["since"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "connections", Seconds(q, sinceConnections) }, { "tlsDetail", Seconds(q, sinceTls) } };

            var hourlyMessages = new SortedDictionary<long, long>();
            foreach (var r in rows) { long v; hourlyMessages.TryGetValue(r.H, out v); hourlyMessages[r.H] = v + r.N; }

            // Delivery time and size, from the classes of the rows.
            var deliveryCounts = new long[StatClasses.DurationMs.Length + 1];
            var sizeCounts = new long[StatClasses.SizeKb.Length + 1];
            var byDirection = new Dictionary<int, long[]> { { 1, new long[deliveryCounts.Length] }, { 2, new long[deliveryCounts.Length] }, { 3, new long[deliveryCounts.Length] } };
            long delivered = 0, deliveredMs = 0, sized = 0, bytes = 0;
            foreach (var r in rows)
            {
                if (MailFlowView.CountsForDelivery(r.Fam, q.Edge) && r.Dc >= 0)
                {
                    deliveryCounts[r.Dc] += r.N; delivered += r.N; deliveredMs += r.Du;
                    long[] d; if (byDirection.TryGetValue(r.Dr, out d)) d[r.Dc] += r.N;
                }
                if (r.Sc >= 0) { sizeCounts[r.Sc] += r.N; sized += r.N; }
                bytes += r.B;
            }

            bool exact = false;
            long? medianMs = null, p95Ms = null, p99Ms = null, maxMs = null;
            double? medianKb = null, p95Kb = null; long? largestKb = null; double? averageKb = null, recipientsPerMessage = null;
            Func<double, double?> deliveryAt = p => ClassPercentile(deliveryCounts, StatClasses.DurationMs, p);
            Func<double, double?> sizeAt = p => ClassPercentile(sizeCounts, StatClasses.SizeKb, p);
            if (!q.Summary && messages <= q.ExactRowsMax) exact = ReadExact(ctx, q, from, to, out medianMs, out p95Ms, out p99Ms, out maxMs, out medianKb, out p95Kb, out largestKb, out recipientsPerMessage);
            if (!exact)
            {
                double? m = deliveryAt(0.5), p = deliveryAt(0.95), s = deliveryAt(0.99);
                medianMs = m.HasValue ? (long?)Math.Round(m.Value) : null; p95Ms = p.HasValue ? (long?)Math.Round(p.Value) : null; p99Ms = s.HasValue ? (long?)Math.Round(s.Value) : null;
                maxMs = null;
                medianKb = sizeAt(0.5); p95Kb = sizeAt(0.95);
            }
            averageKb = sized > 0 ? (double?)bytes / 1024.0 / sized : null;

            // The SMTP side.
            var smtp = SmtpFigures(ctx, q, from, to, sinceConnections, hourlyMessages);

            long peakHour = 0, peak = 0;
            foreach (var kv in hourlyMessages) if (kv.Value > peak) { peak = kv.Value; peakHour = kv.Key; }
            double days = Math.Max(1.0 / 24, (to - from) / 86400000.0);
            var tiles = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "messages", messages }, { "perDay", Math.Round(messages / days, 1) }, { "peakHour", peak == 0 ? null : Seconds(q, peakHour) }, { "peakHourMessages", peak },
                { "medianMs", medianMs }, { "averageMs", delivered > 0 ? (object)(long)Math.Round((double)deliveredMs / delivered) : null }, { "p95Ms", p95Ms },
                { "slowest1PercentMs", p99Ms }, { "slowest1PercentMessages", delivered > 0 ? (long)Math.Max(1, Math.Round(delivered * 0.01)) : 0L }, { "delivered", delivered },
                { "transactions", smtp.Transactions }, { "refused", smtp.Refused }, { "deferred", smtp.Deferred }, { "refusedOrDeferred", smtp.Refused + smtp.Deferred },
                { "tlsShare", Share(smtp.WithTls, smtp.Transactions) }, { "signedInShare", Share(smtp.SignedIn, smtp.Received) }
            };
            ext["tiles"] = tiles;
            ext["notes"] = new List<object> { Wording };
            ext["selection"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "servers", q.Servers }, { "direction", q.Direction < 0 ? null : (object)DirectionName(q.Direction) } };
            if (q.Summary) return result;

            // The hours, or the days above 14 days.
            var hourly = HourlyTable(q, hourlyMessages, smtp, to - from);
            ext["hourly"] = hourly.Item1;
            result.HourlyRows = hourly.Item2;

            ext["delivery"] = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "bounds", StatClasses.DurationMs }, { "counts", deliveryCounts }, { "medianMs", medianMs }, { "p95Ms", p95Ms }, { "maxMs", maxMs }, { "exact", exact },
                { "byDirection", new Dictionary<string, object>(StringComparer.Ordinal) {
                    { "Inbound", DirectionMedian(byDirection[1]) }, { "Outbound", DirectionMedian(byDirection[2]) }, { "Internal", DirectionMedian(byDirection[3]) } } }
            };
            ext["size"] = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "bounds", StatClasses.SizeKb }, { "counts", sizeCounts }, { "medianKb", Round(medianKb) }, { "averageKb", Round(averageKb) }, { "p95Kb", Round(p95Kb) },
                { "largestKb", largestKb }, { "totalBytes", bytes }, { "recipientsPerMessage", Round(recipientsPerMessage) }, { "exact", exact }
            };
            ext["connectors"] = smtp.ConnectorObjects;
            result.ConnectorRows = smtp.ConnectorCsv;
            ext["tls"] = smtp.TlsObjects;
            if (q.Edge)
            {
                // On an Edge Transport server the senders are Internet hosts and the Exchange servers of the organization, not applications: the top lists are the hosts and the destinations.
                var rules = MailFlowRules.Read(ctx.Command);
                ext["edge"] = true;
                ext["relays"] = new List<object>();
                ext["hosts"] = Hosts(ctx, q, rules, from, to);
                ext["destinations"] = Destinations(ctx, q, rules, from, to);
            }
            else ext["relays"] = Relays(ctx, q, from, to);
            ext["refusals"] = Refusals(ctx, q, from, to, smtp);
            var domains = Domains(ctx, q, from, to, messages, result.DomainRows);
            ext["domains"] = domains.Item1;
            if (domains.Item2 != null) ext["addresses"] = domains.Item2;
            return result;
        }

        static string DirectionName(int direction) { return direction == Store.StatDirectionInbound ? "Inbound" : direction == Store.StatDirectionOutbound ? "Outbound" : "Internal"; }

        static object DirectionMedian(long[] counts)
        {
            return counts.Sum() == 0 ? null : (object)(long)Math.Round(ClassPercentile(counts, StatClasses.DurationMs, 0.5) ?? 0);
        }

        static string ServerFilter(Ctx ctx, string column) { return ctx.Q.Servers.Length == 0 ? "" : " AND (" + string.Join(" OR ", Enumerable.Range(0, ctx.Q.Servers.Length).Select(i => column + "=@sv" + i.ToString(CultureInfo.InvariantCulture) + " COLLATE NOCASE")) + ")"; }

        static object[] Params(Ctx ctx, long a, long b)
        {
            var p = new List<object> { "@a", a, "@b", b };
            for (int i = 0; i < ctx.Q.Servers.Length; i++) { p.Add("@sv" + i.ToString(CultureInfo.InvariantCulture)); p.Add(ctx.Q.Servers[i]); }
            return p.ToArray();
        }

        static long Metadata(Ctx ctx, string key)
        {
            foreach (var r in ctx.Read("SELECT value FROM metadata WHERE key=@k;", "@k", key))
            {
                long v;
                if (long.TryParse(Convert.ToString(r[0], CultureInfo.InvariantCulture), NumberStyles.None, CultureInfo.InvariantCulture, out v)) return v;
            }
            return 0;
        }

        /// <summary>A moment as the seconds of the selection's clock: the report time zone when its offsets are whole hours, UTC otherwise.</summary>
        static object Seconds(MailStatQuery q, long ms)
        {
            if (ms <= 0) return null;
            return WholeHourZone(q) ? TimeUtil.ToLocalSeconds(ms, q.Zone) : ms / 1000;
        }

        static bool WholeHourZone(MailStatQuery q)
        {
            long step = Math.Max(Store.HourMs, ((q.To - q.From) / 64 / Store.HourMs + 1) * Store.HourMs);
            for (long t = q.From; t <= q.To + step; t += step)
                if (q.Zone.GetUtcOffset(DateTimeOffset.FromUnixTimeMilliseconds(t)).Ticks % TimeSpan.TicksPerHour != 0) return false;
            return q.Zone.BaseUtcOffset.Ticks % TimeSpan.TicksPerHour == 0;
        }

        // ------------------------------------------------------------------ the rows of the hourly table (or their recomputation)

        static List<StatRow> StatRows(Ctx ctx, long from, long to, bool tables)
        {
            var list = new List<StatRow>();
            var q = ctx.Q;
            long hA = Store.CeilHour(from), hB = Store.FloorHour(to);
            Action<IEnumerable<object[]>> add = source =>
            {
                foreach (var r in source)
                {
                    var row = new StatRow { H = L(r[0]), S = T(r[1]) ?? "", Dr = (int)L(r[2]), Fam = (int)L(r[3]), Dc = (int)L(r[4]), Sc = (int)L(r[5]), N = L(r[6]), B = L(r[7]), Du = L(r[8]) };
                    if (q.Servers.Length > 0 && !q.Servers.Any(s => string.Equals(s, row.S, StringComparison.OrdinalIgnoreCase))) continue;
                    if (q.Direction >= 0 && row.Dr != q.Direction) continue;
                    list.Add(row);
                }
            };
            if (tables && hA < hB)
            {
                add(ctx.Read("SELECT hour_ms,server,direction,status,duration_class,size_class,n,bytes,duration_ms FROM mail_stat_hour WHERE hour_ms>=@a AND hour_ms<@b;", "@a", hA, "@b", hB));
                if (from < hA) add(ctx.Read(Store.MailStatRowsSql + ";", "@a", from, "@b", hA));
                if (hB < to) add(ctx.Read(Store.MailStatRowsSql + ";", "@a", hB, "@b", to));
            }
            else add(ctx.Read(Store.MailStatRowsSql + ";", "@a", from, "@b", to));
            return list;
        }

        // ------------------------------------------------------------------ exact figures

        static bool ReadExact(Ctx ctx, MailStatQuery q, long from, long to, out long? medianMs, out long? p95Ms, out long? p99Ms, out long? maxMs,
            out double? medianKb, out double? p95Kb, out long? largestKb, out double? recipientsPerMessage)
        {
            medianMs = p95Ms = p99Ms = maxMs = null; medianKb = p95Kb = null; largestKb = null; recipientsPerMessage = null;
            string selection = ScanSelection(ctx, q);
            if (selection == null) return true;
            const string system = "(COALESCE(r.marks,0)&3840)=0";
            var durations = new List<long>();
            var sizes = new List<long>();
            long recipients = 0, counted = 0;
            using (var command = ctx.Command("SELECT r.member_last_ms-r.member_first_ms,COALESCE(r.family,0)" + (q.Edge ? " IN(1,2)" : "=1") + ",r.size_kb,r.recipient_count FROM message_rollup r WHERE r.kind=0 AND r.events_count>0 AND r.member_last_ms>=@a AND r.member_last_ms<@b AND " + system + selection + ";"))
            {
                command.Parameters.AddWithValue("@a", from);
                command.Parameters.AddWithValue("@b", to);
                using (var reader = command.ExecuteReader())
                {
                    long rows = 0;
                    while (reader.Read())
                    {
                        if ((++rows & 1023) == 0) ctx.Q.Cancel.ThrowIfCancellationRequested();
                        if (L(reader.GetValue(1)) != 0) durations.Add(reader.IsDBNull(0) ? 0 : L(reader.GetValue(0)));
                        if (!reader.IsDBNull(2)) sizes.Add(L(reader.GetValue(2)));
                        if (!reader.IsDBNull(3)) recipients += L(reader.GetValue(3));
                        counted++;
                    }
                }
            }
            if (durations.Count > 0)
            {
                durations.Sort();
                medianMs = NearestRank(durations, 0.5); p95Ms = NearestRank(durations, 0.95); p99Ms = NearestRank(durations, 0.99); maxMs = durations[durations.Count - 1];
            }
            if (sizes.Count > 0) { sizes.Sort(); medianKb = NearestRank(sizes, 0.5); p95Kb = NearestRank(sizes, 0.95); largestKb = sizes[sizes.Count - 1]; }
            if (counted > 0) recipientsPerMessage = (double)recipients / counted;
            return true;
        }

        /// <summary>The conditions on r.servers and r.direction (dictionary codes) that select the servers and the direction; null when nothing can match.</summary>
        static string ScanSelection(Ctx ctx, MailStatQuery q)
        {
            if (q.Servers.Length == 0 && q.Direction < 0) return "";
            var sb = new StringBuilder();
            var serverCodes = new List<long>(); var directionCodes = new List<long>();
            foreach (var r in ctx.Read("SELECT id,text FROM message_rollup_value;"))
            {
                string text = T(r[1]) ?? "";
                if (q.Servers.Length > 0)
                {
                    int cut = text.IndexOf(" > ", StringComparison.Ordinal);
                    string first = cut < 0 ? text : text.Substring(0, cut);
                    if (q.Servers.Any(s => string.Equals(s, first, StringComparison.OrdinalIgnoreCase))) serverCodes.Add(L(r[0]));
                }
                if (q.Direction >= 0 && DirectionCode(text) == q.Direction) directionCodes.Add(L(r[0]));
            }
            if (q.Servers.Length > 0) { if (serverCodes.Count == 0) return null; sb.Append(" AND r.servers IN(").Append(string.Join(",", serverCodes.Select(x => x.ToString(CultureInfo.InvariantCulture)))).Append(")"); }
            if (q.Direction >= 0) { if (directionCodes.Count == 0) return null; sb.Append(" AND r.direction IN(").Append(string.Join(",", directionCodes.Select(x => x.ToString(CultureInfo.InvariantCulture)))).Append(")"); }
            return sb.ToString();
        }

        static int DirectionCode(string text)
        {
            if (text.StartsWith("Incoming", StringComparison.OrdinalIgnoreCase)) return Store.StatDirectionInbound;
            if (text.StartsWith("Originating", StringComparison.OrdinalIgnoreCase) || text.StartsWith("Outgoing", StringComparison.OrdinalIgnoreCase)) return Store.StatDirectionOutbound;
            return -2;
        }

        // ------------------------------------------------------------------ SMTP

        sealed class SmtpData
        {
            public long Transactions, Refused, Deferred, WithTls, SignedIn, Received;
            public SortedDictionary<long, long[]> Hours = new SortedDictionary<long, long[]>();   // hour: in, out, refused, deferred, connections (-1: not counted)
            public List<object> ConnectorObjects = new List<object>(), TlsObjects = new List<object>();
            public List<object[]> ConnectorCsv = new List<object[]>();
            public List<long> HourKeys = new List<long>();
            public bool ConnectionsCounted;
        }

        sealed class ConnectorKey
        {
            public string Server, Connector, Direction;
            public long Transactions, Refused, Deferred, WithTls, SignedIn, Sessions = -1, Connections = -1;
        }

        static SmtpData SmtpFigures(Ctx ctx, MailStatQuery q, long from, long to, long sinceConnections, SortedDictionary<long, long> hourlyMessages)
        {
            var data = new SmtpData();
            long a = Store.FloorHour(from), b = Store.CeilHour(to);
            var connectors = new Dictionary<string, ConnectorKey>(StringComparer.OrdinalIgnoreCase);
            Func<string, string, string, ConnectorKey> keyOf = (server, connector, direction) =>
            {
                string id = server + "\u0001" + connector + "\u0001" + direction;
                ConnectorKey k;
                if (!connectors.TryGetValue(id, out k)) connectors[id] = k = new ConnectorKey { Server = server, Connector = connector, Direction = direction };
                return k;
            };
            var tls = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            var servers = new List<object>();
            if (ctx.Table("smtp_client_hour") && ctx.Table("smtp_client"))
            {
                var p = new List<object> { "@a", a, "@b", b };
                string where = ctx.Where("c.server", p);
                foreach (var r in ctx.Read("SELECT MIN(c.server COLLATE BINARY),MIN(COALESCE(c.connector,'') COLLATE BINARY),c.direction,COALESCE(s.text,''),COALESCE(t.text,''),CASE WHEN c.account IS NOT NULL AND c.account<>'' THEN 1 ELSE 0 END,SUM(h.n) " +
                    "FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id LEFT JOIN smtp_client_value s ON s.id=h.status LEFT JOIN smtp_client_value t ON t.id=h.tls " +
                    "WHERE h.hour_ms>=@a AND h.hour_ms<@b" + where + " GROUP BY c.server COLLATE NOCASE,COALESCE(c.connector,'') COLLATE NOCASE,c.direction,COALESCE(s.text,''),COALESCE(t.text,''),6;", p.ToArray()))
                {
                    string direction = T(r[2]);
                    if (!SmtpDirectionMatches(q, direction)) continue;
                    string status = T(r[3]), tlsText = T(r[4]) ?? "";
                    long n = L(r[6]);
                    bool signed = L(r[5]) != 0, receive = string.Equals(direction, "Receive", StringComparison.OrdinalIgnoreCase);
                    var k = keyOf(T(r[0]), T(r[1]), direction);
                    k.Transactions += n; data.Transactions += n;
                    if (status == "Rejected") { k.Refused += n; data.Refused += n; }
                    if (status == "Deferred") { k.Deferred += n; data.Deferred += n; }
                    if (tlsText.Length > 0) { k.WithTls += n; data.WithTls += n; }
                    if (signed) { k.SignedIn += n; if (receive) data.SignedIn += n; }
                    if (receive) data.Received += n;
                    string tkey = (receive ? "Receive" : "Send") + "\u0001" + tlsText;
                    long have; tls.TryGetValue(tkey, out have); tls[tkey] = have + n;
                }
                var hp = new List<object> { "@a", a, "@b", b };
                string hwhere = ctx.Where("c.server", hp);
                foreach (var r in ctx.Read("SELECT h.hour_ms,c.direction,SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id LEFT JOIN smtp_client_value s ON s.id=h.status " +
                    "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND s.text='Deferred'" + hwhere + " GROUP BY h.hour_ms,c.direction;", hp.ToArray()))
                    if (SmtpDirectionMatches(q, T(r[1]))) Hour(data, L(r[0]))[3] += L(r[2]);
            }
            // The SMTP transactions per hour, as the servers dataset counts them.
            foreach (var r in ctx.Read("SELECT hour_ms,SUM(smtp_in),SUM(smtp_out),SUM(smtp_rejected) FROM mail_flow_hour WHERE hour_ms>=@a AND hour_ms<@b" + ServerFilter(ctx, "server") + " GROUP BY hour_ms;", Params(ctx, a, b)))
            {
                var h = Hour(data, L(r[0]));
                if (q.Direction < 0 || q.Direction == Store.StatDirectionInbound) h[0] += L(r[1]);
                if (q.Direction < 0 || q.Direction == Store.StatDirectionOutbound) h[1] += L(r[2]);
                if (q.Direction < 0) h[2] += L(r[3]);
            }
            // The connections, including those without mail: counted from the upgrade on.
            data.ConnectionsCounted = sinceConnections > 0 && sinceConnections < to && ctx.Table("smtp_connection_hour");
            if (data.ConnectionsCounted)
            {
                long firstHour = Store.FloorHour(sinceConnections);
                foreach (var r in ctx.Read("SELECT hour_ms,server,direction,connector,SUM(n) FROM smtp_connection_hour WHERE hour_ms>=@a AND hour_ms<@b" + ServerFilter(ctx, "server") + " GROUP BY hour_ms,server COLLATE NOCASE,direction,connector COLLATE NOCASE;", Params(ctx, a, b)))
                {
                    string direction = NormalDirection(T(r[2]));
                    if (!SmtpDirectionMatches(q, direction)) continue;
                    Hour(data, L(r[0]))[4] += L(r[4]);
                    var k = keyOf(T(r[1]), T(r[3]) ?? "", direction);
                    k.Connections = Math.Max(0, k.Connections) + L(r[4]);
                }
                foreach (var k in connectors.Values) if (k.Connections < 0) k.Connections = 0;
                // An hour before the first counted hour has no connection figure.
                foreach (var kv in data.Hours) if (kv.Key < firstHour) kv.Value[4] = -1;
            }
            else foreach (var kv in data.Hours) kv.Value[4] = -1;
            data.HourKeys = data.Hours.Keys.ToList();

            // Sessions that carried mail: read from the transactions of a selection that is not too large.
            if (ctx.Table("smtp_transaction") && (q.TransactionRowsMax == 0 || data.Transactions <= q.TransactionRowsMax))
            {
                var sp = new List<object> { "@a", from, "@b", to };
                string swhere = ctx.Where("e.server", sp);
                foreach (var r in ctx.Read("SELECT e.server,COALESCE(e.connector,''),e.direction,COUNT(DISTINCT e.session_id) FROM smtp_transaction e WHERE e.time_ms>=@a AND e.time_ms<@b AND e.status IN('Accepted','Sent') AND e.session_id IS NOT NULL" +
                    swhere + " GROUP BY e.server COLLATE NOCASE,COALESCE(e.connector,'') COLLATE NOCASE,e.direction;", sp.ToArray()))
                {
                    if (!SmtpDirectionMatches(q, T(r[2]))) continue;
                    var k = keyOf(T(r[0]), T(r[1]), T(r[2]));
                    k.Sessions = L(r[3]);
                }
            }

            foreach (var k in connectors.Values.OrderByDescending(x => x.Transactions).ThenBy(x => x.Server, StringComparer.OrdinalIgnoreCase).ThenBy(x => x.Connector, StringComparer.OrdinalIgnoreCase))
            {
                if (k.Transactions == 0 && k.Connections <= 0 && k.Sessions <= 0) continue;
                object sessions = k.Sessions >= 0 ? (object)k.Sessions : null, connectionsValue = data.ConnectionsCounted ? (object)Math.Max(0, k.Connections) : null;
                data.ConnectorObjects.Add(new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "server", k.Server }, { "connector", k.Connector }, { "direction", k.Direction }, { "transactions", k.Transactions }, { "sessionsWithMail", sessions }, { "connections", connectionsValue },
                    { "refused", k.Refused }, { "deferred", k.Deferred }, { "tlsShare", Share(k.WithTls, k.Transactions) }, { "signedInShare", Share(k.SignedIn, k.Transactions) }
                });
                data.ConnectorCsv.Add(new object[] { k.Server, k.Connector, k.Direction, k.Transactions, sessions, connectionsValue, k.Refused, k.Deferred, Math.Round(Share(k.WithTls, k.Transactions) * 100, 1), Math.Round(Share(k.SignedIn, k.Transactions) * 100, 1) });
            }

            // The TLS versions, and the ciphers recorded since the upgrade.
            var ciphers = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            if (ctx.Table("smtp_tls_hour"))
                foreach (var r in ctx.Read("SELECT direction,tls,cipher,SUM(n) FROM smtp_tls_hour WHERE hour_ms>=@a AND hour_ms<@b" + ServerFilter(ctx, "server") + " GROUP BY direction,tls,cipher;", Params(ctx, a, b)))
                {
                    string direction = NormalDirection(T(r[0]));
                    if (!SmtpDirectionMatches(q, direction)) continue;
                    string version = T(r[1]) ?? "", cipher = T(r[2]) ?? "", key = direction + "\u0001" + version;
                    ciphers[key + "\u0001" + cipher] = L(r[3]);
                    long have; tls.TryGetValue(key + "\u0002", out have); tls[key + "\u0002"] = have + L(r[3]);
                }
            foreach (var kv in tls.Where(x => !x.Key.EndsWith("\u0002", StringComparison.Ordinal)).OrderBy(x => x.Key, StringComparer.Ordinal))
            {
                var parts = kv.Key.Split('\u0001');
                string direction = parts[0], version = parts[1];
                long detailed; tls.TryGetValue(kv.Key + "\u0002", out detailed);
                foreach (var c in ciphers.Where(x => x.Key.StartsWith(kv.Key + "\u0001", StringComparison.OrdinalIgnoreCase)).OrderByDescending(x => x.Value))
                    data.TlsObjects.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "direction", direction }, { "version", version }, { "cipher", c.Key.Substring(kv.Key.Length + 1) }, { "n", c.Value }, { "old", IsOldTls(version) } });
                if (kv.Value > detailed)
                    data.TlsObjects.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "direction", direction }, { "version", version }, { "cipher", "" }, { "n", kv.Value - detailed }, { "old", IsOldTls(version) } });
            }
            return data;
        }

        static long[] Hour(SmtpData data, long hour)
        {
            long[] h;
            if (!data.Hours.TryGetValue(hour, out h)) data.Hours[hour] = h = new long[5];
            return h;
        }

        // ------------------------------------------------------------------ the hours, or the days

        static Tuple<Dictionary<string, object>, List<object[]>> HourlyTable(MailStatQuery q, SortedDictionary<long, long> messages, SmtpData smtp, long spanMs)
        {
            bool localZone = WholeHourZone(q), perDay = spanMs > 14L * 86400000L;
            var hours = new SortedSet<long>(messages.Keys);
            foreach (long h in smtp.Hours.Keys) hours.Add(h);
            var rows = new SortedDictionary<long, long?[]>();
            foreach (long hour in hours)
            {
                long seconds = localZone ? TimeUtil.ToLocalSeconds(hour, q.Zone) : hour / 1000;
                long key = perDay ? seconds - (((seconds % 86400) + 86400) % 86400) : seconds;
                long?[] row;
                if (!rows.TryGetValue(key, out row)) rows[key] = row = new long?[6];
                long m; messages.TryGetValue(hour, out m);
                long[] s; smtp.Hours.TryGetValue(hour, out s);
                row[0] = (row[0] ?? 0) + m;
                if (s != null)
                {
                    row[1] = (row[1] ?? 0) + s[0]; row[2] = (row[2] ?? 0) + s[1]; row[3] = (row[3] ?? 0) + s[2]; row[4] = (row[4] ?? 0) + s[3];
                    if (s[4] >= 0 && smtp.ConnectionsCounted) row[5] = (row[5] ?? 0) + s[4];
                }
            }
            var list = new List<object>(); var csv = new List<object[]>();
            foreach (var kv in rows)
            {
                var v = kv.Value;
                var row = new object[] { kv.Key, v[0] ?? 0, v[1] ?? 0, v[2] ?? 0, v[3] ?? 0, v[4] ?? 0, v[5].HasValue ? (object)v[5].Value : null };
                list.Add(row); csv.Add(row);
            }
            var shape = new Dictionary<string, object>(StringComparer.Ordinal) { { "unit", perDay ? "day" : "hour" }, { "zone", localZone ? "report" : "UTC" }, { "rows", list } };
            return Tuple.Create(shape, csv);
        }

        // ------------------------------------------------------------------ top relays

        sealed class RelayClient
        {
            public long Id, Messages, Order;
            public string Host, Helo, Connector;
            public bool SignedIn;
            public Dictionary<string, long> Tls;
        }

        /// <summary>
        /// An address written as four decimal numbers is judged on its bytes; any other spelling (IPv6, a name, a number with a leading zero or a port)
        /// is decoded and judged by PrivateAddress(string).
        /// </summary>
        static bool PrivateAddress(ReadOnlySpan<byte> host)
        {
            if (host.Length == 0) return false;
            bool dotted = host.Length >= 7 && host.Length <= 15;
            int octet = 0, digits = 0, count = 0, first = 0, second = 0;
            for (int i = 0; dotted && i <= host.Length; i++)
            {
                if (i == host.Length || host[i] == (byte)'.')
                {
                    if (digits == 0 || count == 4) { dotted = false; break; }
                    if (count == 0) first = octet; else if (count == 1) second = octet;
                    count++; octet = 0; digits = 0;
                    continue;
                }
                int digit = host[i] - (byte)'0';
                if (digit < 0 || digit > 9 || (digits == 1 && octet == 0)) { dotted = false; break; }
                octet = octet * 10 + digit; digits++;
                if (digits > 3 || octet > 255) { dotted = false; break; }
            }
            if (dotted && count == 4) return first == 127 || first == 10 || (first == 172 && second >= 16 && second <= 31) || (first == 192 && second == 168) || (first == 169 && second == 254);
            return PrivateAddress(Encoding.UTF8.GetString(host));
        }

        /// <summary>Whether a HELO name (as the bytes the store holds) is one of the accepted domains of the organization; the answer for a name is kept.</summary>
        sealed class HeloNames
        {
            const int Limit = 8192;
            readonly MailFlowRules _rules;
            readonly Dictionary<ulong, List<KeyValuePair<byte[], bool>>> _known = new Dictionary<ulong, List<KeyValuePair<byte[], bool>>>();
            int _count;
            public HeloNames(MailFlowRules rules) { _rules = rules; }
            public bool Accepts(ReadOnlySpan<byte> helo)
            {
                if (helo.Length == 0) return false;
                ulong hash = 14695981039346656037UL;
                foreach (byte b in helo) { hash ^= b; hash *= 1099511628211UL; }
                List<KeyValuePair<byte[], bool>> bucket;
                if (_known.TryGetValue(hash, out bucket))
                    foreach (var entry in bucket) if (helo.SequenceEqual(entry.Key)) return entry.Value;
                string lower = Encoding.UTF8.GetString(helo).ToLowerInvariant();
                bool accepted = lower.Length > 0 && _rules.IsAcceptedDomain(lower);
                if (_count >= Limit) { _known.Clear(); _count = 0; }
                if (!_known.TryGetValue(hash, out bucket)) _known[hash] = bucket = new List<KeyValuePair<byte[], bool>>(1);
                bucket.Add(new KeyValuePair<byte[], bool>(helo.ToArray(), accepted));
                _count++;
                return accepted;
            }
        }

        /// <summary>
        /// The relays among the clients of the statement (sorted by client, then TLS version): internal machines or clients that say a HELO name of the
        /// organization, most messages first, then host. The rows are read as bytes and a client is turned into text only when it can be among the first
        /// ones asked for, so that a store of many clients holds and allocates next to nothing for them.
        /// </summary>
        static List<RelayClient> TopRelays(Ctx ctx, MailFlowRules rules, string sql, List<object> parameters, int take)
        {
            var best = new List<RelayClient>();
            if (take <= 0) return best;
            SQLitePCL.sqlite3 handle;
            using (var probe = ctx.Command("SELECT 1;")) handle = probe.Connection.Handle;
            SQLitePCL.sqlite3_stmt statement;
            int rc = SQLitePCL.raw.sqlite3_prepare_v2(handle, sql, out statement);
            if (rc != SQLitePCL.raw.SQLITE_OK) throw new SqliteException(SQLitePCL.raw.sqlite3_errmsg(handle).utf8_to_string(), rc);
            try
            {
                for (int i = 0; i + 1 < parameters.Count; i += 2)
                {
                    int at = SQLitePCL.raw.sqlite3_bind_parameter_index(statement, (string)parameters[i]);
                    if (at == 0) continue;
                    object v = parameters[i + 1];
                    if (v is long) SQLitePCL.raw.sqlite3_bind_int64(statement, at, (long)v);
                    else SQLitePCL.raw.sqlite3_bind_text(statement, at, (string)v);
                }
                var helos = new HeloNames(rules);
                byte[] host = new byte[64], helo = new byte[64], connector = new byte[64];
                int hostLength = 0, heloLength = 0, connectorLength = 0;
                bool hostNull = false, started = false, keep = false, signedIn = false;
                long id = 0, messages = 0, order = 0, rows = 0;
                var tlsRows = new List<KeyValuePair<string, long>>();
                var tlsNames = new List<KeyValuePair<byte[], string>>();
                Action finish = () =>
                {
                    if (!started || !keep) return;
                    RelayClient worst = best.Count >= take ? best[best.Count - 1] : null;
                    if (worst != null && messages < worst.Messages) return;
                    var client = new RelayClient { Id = id, Messages = messages, Order = order, SignedIn = signedIn,
                        Host = hostNull ? null : Encoding.UTF8.GetString(host, 0, hostLength) };
                    if (worst != null && messages == worst.Messages && CompareRelays(client, worst) >= 0) return;
                    client.Helo = Encoding.UTF8.GetString(helo, 0, heloLength);
                    client.Connector = Encoding.UTF8.GetString(connector, 0, connectorLength);
                    client.Tls = new Dictionary<string, long>(StringComparer.Ordinal);
                    foreach (var tlsRow in tlsRows) client.Tls[tlsRow.Key] = tlsRow.Value;
                    int place = best.Count;
                    while (place > 0 && CompareRelays(client, best[place - 1]) < 0) place--;
                    best.Insert(place, client);
                    if (best.Count > take) best.RemoveAt(best.Count - 1);
                };
                while ((rc = SQLitePCL.raw.sqlite3_step(statement)) == SQLitePCL.raw.SQLITE_ROW)
                {
                    if ((++rows & 1023) == 0) ctx.Q.Cancel.ThrowIfCancellationRequested();
                    long client = SQLitePCL.raw.sqlite3_column_int64(statement, 0);
                    if (!started || client != id)
                    {
                        finish();
                        started = true; id = client; messages = 0; tlsRows.Clear();
                        signedIn = SQLitePCL.raw.sqlite3_column_int64(statement, 4) != 0;
                        hostNull = !ColumnBytes(statement, 1, ref host, out hostLength);
                        ColumnBytes(statement, 2, ref helo, out heloLength);
                        keep = PrivateAddress(new ReadOnlySpan<byte>(host, 0, hostNull ? 0 : hostLength)) || helos.Accepts(new ReadOnlySpan<byte>(helo, 0, heloLength));
                        if (keep) { ColumnBytes(statement, 3, ref connector, out connectorLength); order++; }
                    }
                    if (!keep) continue;
                    messages += SQLitePCL.raw.sqlite3_column_int64(statement, 6);
                    var name = SQLitePCL.raw.sqlite3_column_blob(statement, 5);
                    string text = null;
                    foreach (var known in tlsNames) if (name.SequenceEqual(known.Key)) { text = known.Value; break; }
                    if (text == null)
                    {
                        text = Encoding.UTF8.GetString(name);
                        if (tlsNames.Count < 256) tlsNames.Add(new KeyValuePair<byte[], string>(name.ToArray(), text));
                    }
                    tlsRows.Add(new KeyValuePair<string, long>(text, SQLitePCL.raw.sqlite3_column_int64(statement, 6)));
                }
                if (rc != SQLitePCL.raw.SQLITE_DONE) throw new SqliteException(SQLitePCL.raw.sqlite3_errmsg(handle).utf8_to_string(), rc);
                finish();
            }
            finally { SQLitePCL.raw.sqlite3_finalize(statement); }
            return best;
        }

        /// <summary>The order of the relays: most messages first, then the host (ordinal), then the order in which the clients were met.</summary>
        static int CompareRelays(RelayClient a, RelayClient b)
        {
            if (a.Messages != b.Messages) return a.Messages > b.Messages ? -1 : 1;
            int host = string.CompareOrdinal(a.Host, b.Host);
            return host != 0 ? host : a.Order.CompareTo(b.Order);
        }

        /// <summary>The text of a column as UTF-8 bytes in the buffer (grown when it is too small); false for NULL. A column that does not hold text goes through Packed.Text.</summary>
        static bool ColumnBytes(SQLitePCL.sqlite3_stmt statement, int column, ref byte[] buffer, out int length)
        {
            int type = SQLitePCL.raw.sqlite3_column_type(statement, column);
            length = 0;
            if (type == SQLitePCL.raw.SQLITE_NULL) return false;
            ReadOnlySpan<byte> text;
            if (type == SQLitePCL.raw.SQLITE_TEXT) text = SQLitePCL.raw.sqlite3_column_blob(statement, column);
            else
            {
                object value = type == SQLitePCL.raw.SQLITE_BLOB ? (object)SQLitePCL.raw.sqlite3_column_blob(statement, column).ToArray()
                    : type == SQLitePCL.raw.SQLITE_INTEGER ? (object)SQLitePCL.raw.sqlite3_column_int64(statement, column).ToString(CultureInfo.InvariantCulture)
                    : (object)SQLitePCL.raw.sqlite3_column_double(statement, column).ToString(CultureInfo.InvariantCulture);
                text = Encoding.UTF8.GetBytes(Packed.Text(value) ?? "");
            }
            if (buffer.Length < text.Length) buffer = new byte[Math.Max(text.Length, buffer.Length * 2)];
            text.CopyTo(buffer);
            length = text.Length;
            return true;
        }

        static List<object> Relays(Ctx ctx, MailStatQuery q, long from, long to)
        {
            var list = new List<object>();
            if (q.Direction == Store.StatDirectionOutbound || !ctx.Table("smtp_client_hour") || !ctx.Table("smtp_client")) return list;
            MailFlowRules rules = MailFlowRules.Read(ctx.Command);
            long a = Store.FloorHour(from), b = Store.CeilHour(to);
            var p = new List<object> { "@a", a, "@b", b };
            string where = ctx.Where("c.server", p);
            var top = TopRelays(ctx, rules, "SELECT c.id,c.remote_host,COALESCE(c.helo,''),COALESCE(c.connector,''),CASE WHEN c.account IS NOT NULL AND c.account<>'' THEN 1 ELSE 0 END,COALESCE(t.text,''),SUM(h.n) " +
                "FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id LEFT JOIN smtp_client_value s ON s.id=h.status LEFT JOIN smtp_client_value t ON t.id=h.tls " +
                "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND c.direction='Receive' AND s.text='Accepted'" + where + " GROUP BY c.id,t.text ORDER BY c.id,t.text;", p, q.TopRelays);
            bool outside = ctx.Table("smtp_transaction");
            foreach (var relay in top)
            {
                long accepted = relay.Messages, outsideN = 0, known = 0;
                if (outside)
                    foreach (var r in ctx.Read("SELECT COUNT(*),COALESCE(SUM(CASE WHEN s.text IN('Sent to external','Delivered and sent to external') THEN 1 ELSE 0 END),0) FROM smtp_transaction t " +
                        "JOIN message_rollup m ON m.kind=0 AND m.msg_hash=t.msg_hash AND m.identity=t.message_id COLLATE BINARY LEFT JOIN message_rollup_value s ON s.id=m.status " +
                        "WHERE t.client_id=@c AND t.time_ms>=@a AND t.time_ms<@b;", "@c", relay.Id, "@a", from, "@b", to))
                    { known = L(r[0]); outsideN = L(r[1]); }
                string tlsText = relay.Tls.OrderByDescending(x => x.Value).First().Key;
                list.Add(new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "host", relay.Host }, { "helo", relay.Helo }, { "connector", relay.Connector }, { "messages", accepted },
                    { "outsideShare", Share(outsideN, known) }, { "tls", tlsText }, { "signedIn", relay.SignedIn }
                });
            }
            return list;
        }

        // ------------------------------------------------------------------ the sending hosts and the destinations of an Edge Transport server

        /// <summary>The hosts that send the most to the servers (remote address and HELO name, all servers and connectors together): transactions, refused, deferred, the TLS version most used and the side.</summary>
        static List<object> Hosts(Ctx ctx, MailStatQuery q, MailFlowRules rules, long from, long to)
        {
            var list = new List<object>();
            if (q.Direction == Store.StatDirectionOutbound || !ctx.Table("smtp_client_hour") || !ctx.Table("smtp_client")) return list;
            long a = Store.FloorHour(from), b = Store.CeilHour(to);
            var p = new List<object> { "@a", a, "@b", b };
            string where = ctx.Where("c.server", p);
            foreach (var top in ctx.Read("SELECT MIN(COALESCE(c.remote_host,'') COLLATE BINARY),COALESCE(c.helo,'') COLLATE BINARY,SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id " +
                "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND c.direction='Receive'" + where + " GROUP BY COALESCE(c.remote_host,'') COLLATE BINARY,COALESCE(c.helo,'') COLLATE BINARY ORDER BY 3 DESC,1,2 LIMIT " +
                Math.Max(0, q.TopRelays).ToString(CultureInfo.InvariantCulture) + ";", p.ToArray()))
            {
                string host = T(top[0]) ?? "", helo = T(top[1]) ?? "";
                var one = new List<object> { "@a", a, "@b", b, "@h", host, "@e", helo };
                var figures = CountsOf(ctx, "SELECT s.text,t.text,SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id LEFT JOIN smtp_client_value s ON s.id=h.status LEFT JOIN smtp_client_value t ON t.id=h.tls " +
                    "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND c.direction='Receive' AND COALESCE(c.remote_host,'')=@h COLLATE BINARY AND COALESCE(c.helo,'')=@e COLLATE BINARY" + ctx.Where("c.server", one) + " GROUP BY s.text,t.text;", one.ToArray(), "Rejected", "Deferred");
                list.Add(new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "host", host }, { "helo", helo }, { "side", PerimeterSide.OfClient(rules, host, helo) }, { "transactions", figures.Item1 }, { "refused", figures.Item2 }, { "deferred", figures.Item3 }, { "tls", figures.Item4 }
                });
            }
            return list;
        }

        /// <summary>The destinations that receive the most from the servers (remote address and send connector): transactions, deferred, failed, the TLS version most used and the side.</summary>
        static List<object> Destinations(Ctx ctx, MailStatQuery q, MailFlowRules rules, long from, long to)
        {
            var list = new List<object>();
            if (q.Direction == Store.StatDirectionInbound || !ctx.Table("smtp_client_hour") || !ctx.Table("smtp_client")) return list;
            long a = Store.FloorHour(from), b = Store.CeilHour(to);
            var p = new List<object> { "@a", a, "@b", b };
            string where = ctx.Where("c.server", p);
            foreach (var top in ctx.Read("SELECT MIN(COALESCE(c.remote_host,'') COLLATE BINARY),COALESCE(c.connector,'') COLLATE BINARY,SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id " +
                "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND c.direction='Send'" + where + " GROUP BY COALESCE(c.remote_host,'') COLLATE BINARY,COALESCE(c.connector,'') COLLATE BINARY ORDER BY 3 DESC,1,2 LIMIT " +
                Math.Max(0, q.TopRelays).ToString(CultureInfo.InvariantCulture) + ";", p.ToArray()))
            {
                string host = T(top[0]) ?? "", connector = T(top[1]) ?? "";
                var one = new List<object> { "@a", a, "@b", b, "@h", host, "@e", connector };
                var figures = CountsOf(ctx, "SELECT s.text,t.text,SUM(h.n) FROM smtp_client_hour h JOIN smtp_client c ON c.id=h.client_id LEFT JOIN smtp_client_value s ON s.id=h.status LEFT JOIN smtp_client_value t ON t.id=h.tls " +
                    "WHERE h.hour_ms>=@a AND h.hour_ms<@b AND c.direction='Send' AND COALESCE(c.remote_host,'')=@h COLLATE BINARY AND COALESCE(c.connector,'')=@e COLLATE BINARY" + ctx.Where("c.server", one) + " GROUP BY s.text,t.text;", one.ToArray(), "Deferred", "Rejected");
                list.Add(new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "host", host }, { "connector", connector }, { "side", PerimeterSide.OfDestination(rules, host, connector) }, { "transactions", figures.Item1 }, { "deferred", figures.Item2 }, { "failed", figures.Item3 }, { "tls", figures.Item4 }
                });
            }
            return list;
        }

        /// <summary>The transactions, those of the two named statuses and the TLS version with the most transactions ("No" when none was used) of a statement that groups status, TLS and count.</summary>
        static Tuple<long, long, long, string> CountsOf(Ctx ctx, string sql, object[] parameters, string first, string second)
        {
            long all = 0, one = 0, two = 0;
            var tls = new Dictionary<string, long>(StringComparer.Ordinal);
            foreach (var r in ctx.Read(sql, parameters))
            {
                string status = T(r[0]) ?? "", version = T(r[1]) ?? "";
                long n = L(r[2]);
                all += n;
                if (status == first) one += n; else if (status == second) two += n;
                long have; tls.TryGetValue(version, out have); tls[version] = have + n;
            }
            string best = tls.Count == 0 ? "" : tls.OrderByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal).First().Key;
            return Tuple.Create(all, one, two, best.Length == 0 ? "No" : best);
        }

        // ------------------------------------------------------------------ why mail was refused or deferred

        static List<object> Refusals(Ctx ctx, MailStatQuery q, long from, long to, SmtpData smtp)
        {
            var list = new List<object>();
            if (!ctx.Table("smtp_transaction")) return list;
            if (q.TransactionRowsMax > 0 && smtp.Refused + smtp.Deferred > q.TransactionRowsMax) return list;
            var p = new List<object> { "@a", from, "@b", to };
            string where = ctx.Where("e.server", p);
            var counts = new Dictionary<string, long>(StringComparer.Ordinal);
            foreach (var r in ctx.Read("SELECT e.status,e.response,e.direction FROM smtp_transaction e WHERE e.time_ms>=@a AND e.time_ms<@b AND e.status IN('Rejected','Deferred')" + where + ";", p.ToArray()))
            {
                if (!SmtpDirectionMatches(q, T(r[2]))) continue;
                string code = "", enhanced = "", response = T(r[1]) ?? "";
                var m = System.Text.RegularExpressions.Regex.Match(response, @"^\s*([2-5]\d\d)(?:[ -]+([2-5]\.\d{1,3}\.\d{1,3}))?", System.Text.RegularExpressions.RegexOptions.CultureInvariant);
                if (m.Success) { code = m.Groups[1].Value; enhanced = m.Groups[2].Value; }
                string kind = T(r[0]) == "Deferred" ? "deferred" : "refused";
                // An Edge Transport server also says who refused (the direction and the origin are part of the key, so the same code from two origins is two lines).
                string by = null, words = null, direction = "";
                if (q.Edge) { direction = NormalDirection(T(r[2])); by = RefusedBy.Of(direction, kind == "deferred", enhanced, response, out words); }
                string key = code + "\u0001" + enhanced + "\u0001" + kind + (q.Edge ? "\u0001" + direction + "\u0001" + (by ?? "") + "\u0001" + (words ?? "") : "");
                long have; counts.TryGetValue(key, out have); counts[key] = have + 1;
            }
            foreach (var kv in counts.OrderByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal).Take(q.TopRefusals))
            {
                var parts = kv.Key.Split('\u0001');
                var line = new Dictionary<string, object>(StringComparer.Ordinal) { { "code", parts[0] }, { "enhanced", parts[1] }, { "meaning", MeaningOf(parts[1]) }, { "n", kv.Value }, { "kind", parts[2] } };
                if (q.Edge)
                {
                    line["direction"] = parts[3]; line["by"] = parts[4].Length == 0 ? null : parts[4];
                    if (parts[5].Length > 0) line["meaning"] = parts[5];
                }
                list.Add(line);
            }
            return list;
        }

        // ------------------------------------------------------------------ domains

        /// <summary>mail_domain_hour holds every hour from this one on (or every hour that holds a message, when the first hour held is that of the oldest message), and the hourly statistics are not waiting for a recount.</summary>
        static bool DomainHoursFilled(Ctx ctx, long hour)
        {
            if (!ctx.Table("mail_domain_hour") || ctx.One("SELECT EXISTS(SELECT 1 FROM mail_stat_dirty);") != 0) return false;
            foreach (var r in ctx.Read("SELECT value FROM metadata WHERE key=@k;", "@k", Store.DomainFromKey))
            {
                long from;
                if (!long.TryParse(Convert.ToString(r[0], CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out from)) return false;
                if (from <= hour) return true;
                foreach (var oldest in ctx.Read("SELECT member_last_ms FROM message_rollup INDEXED BY ix_rollup_last ORDER BY member_last_ms LIMIT 1;"))
                    return oldest[0] != null && from <= Store.FloorHour(L(oldest[0]));
                return false;
            }
            return false;
        }

        static Tuple<Dictionary<string, object>, Dictionary<string, object>> Domains(Ctx ctx, MailStatQuery q, long from, long to, long messages, List<object[]> csv)
        {
            var shape = new Dictionary<string, object>(StringComparer.Ordinal);
            string selection = ScanSelection(ctx, q);
            long estimate = messages;
            if (q.DomainRowsMax > 0 && estimate > q.DomainRowsMax || selection == null)
            {
                shape["sender"] = new List<object>(); shape["recipient"] = new List<object>(); shape["other"] = new Dictionary<string, object> { { "domains", 0L }, { "messages", 0L } };
                shape["capped"] = false; shape["tooLarge"] = selection != null;
                return Tuple.Create(shape, (Dictionary<string, object>)null);
            }
            MailFlowRules rules = MailFlowRules.Read(ctx.Command);
            int cap = q.MaxDomains;
            if (q.MemoryBytes > 0) cap = (int)Math.Max(1000, Math.Min(cap, q.MemoryBytes / 2 / 160));
            var sender = new Dictionary<string, Counter>(StringComparer.Ordinal); var recipient = new Dictionary<string, Counter>(StringComparer.Ordinal);
            var senderAddress = q.TopAddresses ? new Dictionary<string, Counter>(StringComparer.Ordinal) : null;
            var recipientAddress = q.TopAddresses ? new Dictionary<string, Counter>(StringComparer.Ordinal) : null;
            long overflow = 0, overflowMessages = 0, noSender = 0, overflowRecipient = 0;
            Func<Dictionary<string, Counter>, string, long, bool, long, bool> note = (dictionary, domain, size, refused, add) =>
            {
                Counter c;
                if (!dictionary.TryGetValue(domain, out c))
                {
                    if (dictionary.Count >= cap) return false;
                    dictionary[domain] = c = new Counter();
                }
                if (refused) c.Refused += add; else { c.Messages += add; c.Bytes += size; }
                return true;
            };
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var memo = new Dictionary<string, string>(StringComparer.Ordinal);
            Action<long, long> scan = (a, b) =>
            {
                foreach (var r in ctx.Read("SELECT r.kind,r.sender,r.recipients,COALESCE(r.size_kb,0) FROM message_rollup r WHERE ((r.kind=0 AND r.events_count>0) OR r.kind=1) AND r.member_last_ms>=@a AND r.member_last_ms<@b" + selection + ";", "@a", a, "@b", b))
                {
                    bool refused = L(r[0]) == 1;
                    long size = L(r[3]) * 1024;
                    string address = T(r[1]);
                    string sd = MailDomains.DomainOf(address, memo);
                    if (sd == null) { if (!refused) noSender++; }
                    else
                    {
                        if (!note(sender, sd, size, refused, 1)) { if (!refused) overflowMessages++; }
                        if (senderAddress != null && !refused) note(senderAddress, address.Trim().ToLowerInvariant(), size, false, 1);
                    }
                    seen.Clear();
                    foreach (string rcpt in RecipientList(T(r[2])))
                    {
                        string rd = MailDomains.DomainOf(rcpt, memo);
                        if (rd == null) continue;
                        if (seen.Add(rd) && !note(recipient, rd, size, refused, 1)) overflowRecipient++;
                        if (recipientAddress != null && !refused) note(recipientAddress, rcpt.Trim().ToLowerInvariant(), size, false, 1);
                    }
                }
            };
            // The whole hours come from mail_domain_hour when it holds all of them and nothing exceeds the cap; the rest of the period, and any other case, is scanned.
            bool counted = false;
            long wholeFrom = Store.CeilHour(from), wholeTo = Store.FloorHour(to);
            if (q.UseTables && !q.TopAddresses && q.Servers.Length == 0 && wholeFrom < wholeTo && DomainHoursFilled(ctx, wholeFrom))
            {
                bool fits = true;
                foreach (var r in ctx.Read("SELECT side,domain,SUM(messages),SUM(bytes),SUM(refused) FROM mail_domain_hour WHERE hour_ms>=@a AND hour_ms<@b" + (q.Direction >= 0 ? " AND direction=@d" : "") + " GROUP BY side,domain;",
                    q.Direction >= 0 ? new object[] { "@a", wholeFrom, "@b", wholeTo, "@d", (long)q.Direction } : new object[] { "@a", wholeFrom, "@b", wholeTo }))
                {
                    long side = L(r[0]), messagesOf = L(r[2]), bytesOf = L(r[3]), refusedOf = L(r[4]);
                    string domain = T(r[1]) ?? "";
                    if (side == 2) { noSender += messagesOf; continue; }
                    var dictionary = side == 0 ? sender : recipient;
                    Counter c;
                    if (!dictionary.TryGetValue(domain, out c))
                    {
                        if (dictionary.Count >= cap) { fits = false; break; }
                        dictionary[domain] = c = new Counter();
                    }
                    c.Messages += messagesOf; c.Bytes += bytesOf; c.Refused += refusedOf;
                }
                if (fits)
                {
                    if (from < wholeFrom) scan(from, wholeFrom);
                    if (wholeTo < to) scan(wholeTo, to);
                    counted = overflowMessages == 0 && overflowRecipient == 0;
                }
                if (!counted) { sender.Clear(); recipient.Clear(); noSender = 0; overflowMessages = 0; overflowRecipient = 0; }
            }
            if (!counted) scan(from, to);
            overflow = Math.Max(0, overflowMessages);
            Func<Dictionary<string, Counter>, string, long, List<object>> list = (dictionary, side, total) =>
            {
                var items = new List<object>();
                long folded = 0, foldedMessages = 0;
                var ordered = dictionary.OrderByDescending(x => x.Value.Messages).ThenBy(x => x.Key, StringComparer.Ordinal).ToList();
                int listed = 0;
                foreach (var kv in ordered)
                {
                    bool own = rules.IsAcceptedDomain(kv.Key);
                    bool big = kv.Value.Messages >= q.MinDomainMessages;
                    if (big && (listed < q.TopDomains || own))
                    {
                        listed++;
                        items.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "domain", kv.Key }, { "own", own }, { "messages", kv.Value.Messages }, { "share", Share(kv.Value.Messages, total) }, { "bytes", kv.Value.Bytes }, { "refused", kv.Value.Refused } });
                    }
                    else { folded++; foldedMessages += kv.Value.Messages; }
                    if (big) csv.Add(new object[] { side, kv.Key, own ? "yes" : "no", kv.Value.Messages, Math.Round(Share(kv.Value.Messages, total) * 100, 2), kv.Value.Bytes, kv.Value.Refused });
                }
                shape["other" + side] = new Dictionary<string, object> { { "domains", folded }, { "messages", foldedMessages } };
                return items;
            };
            long senderTotal = Math.Max(1, messages - noSender);
            shape["sender"] = list(sender, "Sender", senderTotal);
            shape["recipient"] = list(recipient, "Recipient", Math.Max(1, messages));
            var otherSender = (Dictionary<string, object>)shape["otherSender"]; var otherRecipient = (Dictionary<string, object>)shape["otherRecipient"];
            shape.Remove("otherSender"); shape.Remove("otherRecipient");
            shape["other"] = new Dictionary<string, object> { { "domains", (long)otherSender["domains"] + (long)otherRecipient["domains"] }, { "messages", (long)otherSender["messages"] + overflowMessages },
                { "sender", otherSender }, { "recipient", otherRecipient } };
            shape["capped"] = overflowMessages > 0 || overflowRecipient > 0;
            shape["noSender"] = noSender;
            Dictionary<string, object> addresses = null;
            if (senderAddress != null)
            {
                Func<Dictionary<string, Counter>, List<object>> top = dictionary => dictionary.OrderByDescending(x => x.Value.Messages).ThenBy(x => x.Key, StringComparer.Ordinal).Take(q.TopDomains)
                    .Select(x => (object)new Dictionary<string, object> { { "address", x.Key }, { "messages", x.Value.Messages } }).ToList();
                addresses = new Dictionary<string, object> { { "sender", top(senderAddress) }, { "recipient", top(recipientAddress) } };
            }
            return Tuple.Create(shape, addresses);
        }

        /// <summary>A domain in its ASCII (punycode) form, so that the two spellings of an international domain count as one.</summary>
        static string Normalise(string domain) { return MailDomains.Normalise(domain); }

        /// <summary>The addresses of the JSON array that message_rollup keeps in recipients (a text that is not an array gives none).</summary>
        internal static IEnumerable<string> RecipientList(string json) { return MailDomains.RecipientList(json); }
    }

    public static partial class ReportBuilder
    {
        static partial void ContributeMailStatistics(ReportContext x)
        {
            var q = x.Request;
            if (!q.MailStatistics) return;
            if (q.Users.Any(u => !string.IsNullOrWhiteSpace(u)))
            {
                x.Ext["mailStatistics"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", "A report filtered on users does not build the mail statistics." } };
                return;
            }
            var query = new MailStatQuery
            {
                From = q.StartMs, To = q.EndMs, Servers = q.Servers.Where(s => !string.IsNullOrWhiteSpace(s)).ToArray(), Zone = q.Zone, Local = x.Local,
                TopDomains = q.MailStatisticsTopDomains, MinDomainMessages = q.MailStatisticsMinDomainMessages, MaxDomains = q.MailStatisticsMaxDomains, TopAddresses = q.MailStatisticsTopAddresses,
                MemoryBytes = q.WorkingBudgetBytes, Edge = q.Edge
            };
            var result = MailStatFigures.Compute(sql => x.Store.Command(sql), query);
            x.Ext["mailStatistics"] = result.Ext;
            if (!(result.Ext.ContainsKey("available") && (bool)result.Ext["available"])) return;
            AddStatisticsDatasets(x, result);
        }

        static void AddStatisticsDatasets(ReportContext x, MailStatResult result)
        {
            string prefix = "MailStatistics-";
            var hourly = new Dataset("mailstatshourly", prefix + "Hourly") { Html = false };
            hourly.Add("Hour", "time"); hourly.Add("Messages", "num"); hourly.Add("SMTP received", "num"); hourly.Add("SMTP sent", "num"); hourly.Add("Refused", "num"); hourly.Add("Deferred", "num"); hourly.Add("Connections", "num");
            foreach (var row in result.HourlyRows) hourly.Rows.Add(row);
            var connectors = new Dataset("mailstatsconnectors", prefix + "Connectors") { Html = false };
            connectors.Add("Server", "text").Class = ColumnClass.Host; connectors.Add("Connector", "text").Class = ColumnClass.Connector; connectors.Add("Direction", "text");
            connectors.Add("Transactions", "num"); connectors.Add("Sessions with mail", "num"); connectors.Add("Connections", "num"); connectors.Add("Refused", "num"); connectors.Add("Deferred", "num");
            connectors.Add("TLS (%)", "num"); connectors.Add("Signed in (%)", "num");
            foreach (var row in result.ConnectorRows) connectors.Rows.Add(row);
            var domains = new Dataset("mailstatsdomains", prefix + "Domains") { Html = false };
            domains.Add("Side", "text"); domains.Add("Domain", "text").Class = ColumnClass.Domain; domains.Add("Own", "text"); domains.Add("Messages", "num"); domains.Add("Share (%)", "num"); domains.Add("Volume (bytes)", "num"); domains.Add("Refused", "num");
            foreach (var row in result.DomainRows) domains.Rows.Add(row);
            x.Sets.Add(hourly); x.Sets.Add(connectors); x.Sets.Add(domains);
        }
    }
}
