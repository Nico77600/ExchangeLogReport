// =============================================================================
//  Exchange Log Report - engine, report and portal: servers to decommission
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The Servers to decommission view: for each server of Report.DecommissionServers, two questions read from the stored data, each judged on its own:
//  is client access still used, is SMTP still used. The report carries the answer as ext.decommission; the portal serves it at GET /api/decommission
//  (route registered in Engine.Serve.cs). Both come from DecommissionFigures.Compute, so a report and the portal say the same for the same period.
//
//  Client access is used when the server is the front end of a request (access_usage, every day of the retention) or the back end of a client
//  session (client_session.back_ends, kept for the detail retention only: the answer says since when). SMTP is used when a client that is not a
//  collected Exchange server sent mail to it or received mail from it, when mail was delivered to a mailbox on it or submitted on it. SMTP between the
//  collected servers themselves is counted apart (relayed) and never makes a server used. The state of a server is Not ready when either question is
//  answered "used", Ready when both are clear and the logs cover the whole period, Not proven when both are clear and something is missing.
//
//  An Edge Transport server has no client access: its two questions are the mail that comes from the Internet and the mail that comes from your
//  organization (the two sides of the SMTP clients, as the SMTP clients list says them), each from the SMTP transactions of its clients and from the messages
//  that the tracking saw come in that way; its logs are the SMTP receive, SMTP send and message tracking logs.
//
//  Memory is bounded: every statement is grouped by the database or read as a stream; the sets that hold names (users, devices, SMTP clients) stop
//  growing at SetMax entries and say so, and the lists that are returned keep the busiest WhoMax rows.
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
    public sealed partial class ReportRequest
    {
        /// <summary>Report.DecommissionServers: the servers to judge, as the collected servers are named (empty: nothing about decommission anywhere).</summary>
        public string[] DecommissionServers = new string[0];
    }

    /// <summary>The selection and the servers of one answer of the Servers to decommission view.</summary>
    internal sealed class DecommissionQuery
    {
        internal long From, To;
        internal TimeZoneInfo Zone = TimeZoneInfo.Utc;
        /// <summary>The servers to judge, in the order of the configuration.</summary>
        internal string[] Listed = new string[0];
        /// <summary>The servers of the configuration (Servers).</summary>
        internal string[] Collected = new string[0];
        /// <summary>The listed servers that are Edge Transport servers: judged by the mail from the Internet and the mail from the organization, not by client access.</summary>
        internal string[] EdgeServers = new string[0];
        /// <summary>When set, only this listed server is answered.</summary>
        internal string Server;
        /// <summary>A time of the answer: local seconds in the report time zone, as every other time of the page.</summary>
        internal Func<long, object> Time;
        internal CancellationToken Cancel;
        /// <summary>The most names (users, devices, SMTP clients) one server holds; beyond, the figure says "at least".</summary>
        internal int SetMax = 20000;
        /// <summary>The rows of "Who and what still uses it" kept per server.</summary>
        internal int WhoMax = 100;
    }

    /// <summary>The structures an answer reads are not up to date (a writer left work queued): the answer is refused, never approximated.</summary>
    internal sealed class DecommissionPending : Exception
    {
        internal readonly string Code;
        internal DecommissionPending(string code, string message) : base(message) { Code = code; }
    }

    internal static class DecommissionFigures
    {
        const long HourMs = 3600000L, DayMs = 86400000L;
        const int MaxDays = 800;
        static readonly string[] Required = { "clientAccess", "smtpReceive", "smtpSend", "tracking" }, RequiredEdge = { "smtpReceive", "smtpSend", "tracking" };
        static readonly Dictionary<string, string> LogKinds = new Dictionary<string, string>(StringComparer.Ordinal)
            { { "HttpProxy", "clientAccess" }, { "SmtpReceive", "smtpReceive" }, { "SmtpSend", "smtpSend" }, { "Tracking", "tracking" } };

        // ------------------------------------------------------------------ reading

        sealed class Reader
        {
            readonly Func<string, SqliteCommand> _command;
            readonly CancellationToken _cancel;
            internal Reader(Func<string, SqliteCommand> command, CancellationToken cancel) { _command = command; _cancel = cancel; }

            internal IEnumerable<object[]> Rows(string sql, params object[] parameters)
            {
                using (var c = _command(sql))
                {
                    for (int i = 0; i + 1 < parameters.Length; i += 2) c.Parameters.AddWithValue((string)parameters[i], parameters[i + 1] ?? DBNull.Value);
                    using (var r = c.ExecuteReader())
                        while (r.Read())
                        {
                            _cancel.ThrowIfCancellationRequested();
                            var row = new object[r.FieldCount];
                            for (int i = 0; i < row.Length; i++) row[i] = r.IsDBNull(i) ? null : r.GetValue(i);
                            yield return row;
                        }
                }
            }

            internal object Scalar(string sql, params object[] parameters) { foreach (var r in Rows(sql, parameters)) return r[0]; return null; }

            internal bool Has(string table) { return Scalar("SELECT 1 FROM sqlite_master WHERE type='table' AND name=@n;", "@n", table) != null; }
        }

        static long L(object v) { return v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }
        static string S(object v) { return v == null ? null : Convert.ToString(v, CultureInfo.InvariantCulture); }

        static Dictionary<string, object> Obj(params object[] pairs)
        {
            var d = new Dictionary<string, object>(StringComparer.Ordinal);
            for (int i = 0; i + 1 < pairs.Length; i += 2) d[(string)pairs[i]] = pairs[i + 1];
            return d;
        }

        // ------------------------------------------------------------------ figures of one server

        sealed class Account
        {
            internal long Requests, Last;
            internal bool Front, Back;
            internal readonly SortedSet<string> Protocols = new SortedSet<string>(StringComparer.Ordinal), SignIn = new SortedSet<string>(StringComparer.Ordinal);
        }

        sealed class Device
        {
            internal string User, Client;
            internal long Last;
            internal readonly SortedSet<string> SignIn = new SortedSet<string>(StringComparer.Ordinal);
        }

        sealed class SmtpWho
        {
            internal string Direction, Helo, Address, Connector, Account, Side;
            internal long Transactions, Last;
        }

        /// <summary>One side of an Edge Transport server: the clients that came from the Internet, or from your organization.</summary>
        sealed class Side
        {
            internal long Transactions, Last, Messages, MessagesLast;
            internal readonly HashSet<string> Clients = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            internal readonly List<SmtpWho> Who = new List<SmtpWho>();
        }

        sealed class Figures
        {
            internal string Name;
            internal bool Stored, Edge;
            internal readonly Side Internet = new Side(), Organization = new Side();
            internal readonly Dictionary<string, Account> Accounts = new Dictionary<string, Account>(StringComparer.OrdinalIgnoreCase);
            internal readonly Dictionary<string, Device> Devices = new Dictionary<string, Device>(StringComparer.OrdinalIgnoreCase);
            internal readonly SortedSet<string> Protocols = new SortedSet<string>(StringComparer.Ordinal);
            internal bool NamesCapped;
            internal long FrontRequests, FrontLast, BackSessions, BackRequests, BackLast, FrontSessionLast, EverLast;
            internal bool FrontUsed, BackUsed;
            internal readonly HashSet<string> FrontUsers = new HashSet<string>(StringComparer.OrdinalIgnoreCase), BackUsers = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            // SMTP
            internal long Received, Sent, Relayed, Delivered, Submitted, TrackedReceived, SmtpLast, TrackingLast;
            internal bool TrackingKnown;
            internal readonly HashSet<string> Clients = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            internal readonly SortedSet<string> Connectors = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            internal readonly List<SmtpWho> Who = new List<SmtpWho>();
            internal readonly SortedSet<string> RelayServers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            // logs
            internal readonly Dictionary<string, bool[]> Covered = new Dictionary<string, bool[]>(StringComparer.Ordinal);
        }

        // ------------------------------------------------------------------ the answer

        internal static Dictionary<string, object> Compute(Func<string, SqliteCommand> command, DecommissionQuery q)
        {
            var db = new Reader(command, q.Cancel);
            if (q.Time == null) q.Time = ms => ms > 0 ? (object)TimeUtil.ToLocalSeconds(ms, q.Zone) : null;
            var stored = new List<string>();
            if (db.Has("source_file"))
                foreach (var r in db.Rows("SELECT DISTINCT server COLLATE NOCASE FROM source_file ORDER BY server COLLATE NOCASE;")) stored.Add(S(r[0]));
            var collected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var n in stored.Concat(q.Collected ?? new string[0])) { string k = Identity.ServerName(n); if (k != null) collected.Add(k); }

            var days = Days(q);
            var edgeNames = new HashSet<string>(q.EdgeServers ?? new string[0], StringComparer.OrdinalIgnoreCase);
            var figures = new List<Figures>();
            foreach (var name in q.Listed ?? new string[0])
            {
                if (string.IsNullOrWhiteSpace(name) || figures.Any(f => string.Equals(f.Name, name, StringComparison.OrdinalIgnoreCase))) continue;
                if (q.Server != null && !string.Equals(q.Server, name, StringComparison.OrdinalIgnoreCase)) continue;
                string spelling = stored.FirstOrDefault(s => string.Equals(s, name, StringComparison.OrdinalIgnoreCase));
                figures.Add(new Figures { Name = spelling ?? (q.Collected ?? new string[0]).FirstOrDefault(s => string.Equals(s, name, StringComparison.OrdinalIgnoreCase)) ?? name, Stored = spelling != null, Edge = edgeNames.Contains(name) });
            }

            bool sessionsKnown = db.Has("client_session");
            long? oldestSession = null;
            if (sessionsKnown) { object o = db.Scalar("SELECT MIN(start_ms) FROM client_session;"); if (o != null) oldestSession = L(o); }
            bool smtpKnown = db.Has("smtp_client") && db.Has("smtp_client_hour");
            if (smtpKnown && (L(db.Scalar("SELECT EXISTS(SELECT 1 FROM smtp_client_pending) OR EXISTS(SELECT 1 FROM smtp_client_dirty);")) != 0))
                throw new DecommissionPending("SmtpClientsPending", "A writable client committed SMTP transactions that are not grouped into clients yet; finish collection reconciliation first.");
            bool flowKnown = db.Has("mail_flow_hour");
            bool statKnown = db.Has("mail_stat_hour") && db.Has("mail_stat_dirty") && L(db.Scalar("SELECT EXISTS(SELECT 1 FROM mail_stat_dirty);")) == 0;

            MailFlowRules sides = figures.Any(f => f.Stored && f.Edge) ? MailFlowRules.Read(command) : null;
            foreach (var f in figures.Where(x => x.Stored))
            {
                if (!f.Edge && db.Has("access_usage")) FrontEnd(db, q, f, days);
                ReadLogs(db, q, f, days);
                if (smtpKnown) Smtp(db, q, f, collected, stored, sides);
                Tracking(db, q, f, flowKnown, statKnown);
            }
            if (sessionsKnown && figures.Any(f => f.Stored && !f.Edge)) Sessions(db, q, figures.Where(f => f.Stored && !f.Edge).ToList());

            var servers = figures.Select(f => f.Edge ? EdgeServer(q, f, days, smtpKnown, flowKnown, statKnown) : Server(q, f, days, oldestSession, sessionsKnown, smtpKnown, flowKnown, statKnown)).ToList();
            var answer = Obj("available", true, "from", q.Time(q.From), "to", q.Time(q.To), "listed", servers.Count, "servers", servers,
                "ready", servers.Count(s => (string)s["state"] == "ready"), "sessionsSince", oldestSession.HasValue ? q.Time(oldestSession.Value) : null);
            return answer;
        }

        static List<string> Days(DecommissionQuery q)
        {
            var days = new List<string>();
            if (q.To <= q.From) return days;
            string d0 = TimeUtil.Day(q.From, q.Zone), d1 = TimeUtil.Day(q.To - 1, q.Zone);
            DateTime day = DateTime.ParseExact(d0, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            for (string text = d0; days.Count < MaxDays; )
            {
                days.Add(text);
                if (string.Equals(text, d1, StringComparison.Ordinal)) break;
                day = day.AddDays(1);
                text = day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            }
            return days;
        }

        static Account Of(Figures f, DecommissionQuery q, string user)
        {
            Account a;
            if (f.Accounts.TryGetValue(user, out a)) return a;
            if (f.Accounts.Count >= q.SetMax) { f.NamesCapped = true; return null; }
            return f.Accounts[user] = new Account();
        }

        // ------------------------------------------------------------------ client access, front end: the daily usage

        static void FrontEnd(Reader db, DecommissionQuery q, Figures f, List<string> days)
        {
            foreach (string day in days)
                foreach (var r in db.Rows("SELECT user, protocol, requests, first_ms, last_ms FROM access_usage WHERE day=@d AND server=@s;", "@d", day, "@s", f.Name))
                {
                    long first = L(r[3]), last = L(r[4]);
                    if (last < q.From || first >= q.To) continue;
                    f.FrontUsed = true; f.FrontRequests += L(r[2]);
                    if (last > f.FrontLast) f.FrontLast = last;
                    string protocol = S(r[1]) ?? "";
                    if (protocol.Length > 0) f.Protocols.Add(protocol);
                    string user = S(r[0]) ?? "";
                    f.FrontUsers.Add(user);
                    var a = Of(f, q, user);
                    if (a == null) continue;
                    a.Front = true; a.Requests += L(r[2]); if (last > a.Last) a.Last = last; if (protocol.Length > 0) a.Protocols.Add(protocol);
                }
            if (f.FrontUsed) { if (f.FrontLast > f.EverLast) f.EverLast = f.FrontLast; return; }
            // Not used in the period: the last request stored, the days before it newest first (one seek of the primary key per day).
            object oldest = db.Scalar("SELECT MIN(day) FROM access_usage;");
            if (oldest == null || days.Count == 0) return;
            string min = S(oldest);
            DateTime d = DateTime.ParseExact(days[0], "yyyy-MM-dd", CultureInfo.InvariantCulture).AddDays(-1);
            for (int steps = 0; steps < MaxDays; steps++, d = d.AddDays(-1))
            {
                string text = d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                if (string.CompareOrdinal(text, min) < 0) break;
                object last = db.Scalar("SELECT MAX(last_ms) FROM access_usage WHERE day=@d AND server=@s;", "@d", text, "@s", f.Name);
                if (last != null && L(last) > 0) { f.EverLast = Math.Max(f.EverLast, L(last)); break; }
            }
        }

        // ------------------------------------------------------------------ client access, back end and devices: the client sessions

        static string Listing(string name) { return "," + name.ToLowerInvariant() + ","; }

        static void Sessions(Reader db, DecommissionQuery q, List<Figures> list)
        {
            var sql = new StringBuilder("SELECT user, protocol, device_id, device_type, software, user_agent, front_ends, back_ends, requests, start_ms, end_ms, auth_modes FROM client_session WHERE start_ms < @to AND (");
            var parameters = new List<object> { "@to", q.To };
            for (int i = 0; i < list.Count; i++)
            {
                if (i > 0) sql.Append(" OR ");
                sql.Append("instr(','||lower(COALESCE(front_ends,''))||','||lower(COALESCE(back_ends,''))||',', @k").Append(i.ToString(CultureInfo.InvariantCulture)).Append(")>0");
                parameters.Add("@k" + i.ToString(CultureInfo.InvariantCulture)); parameters.Add(Listing(list[i].Name));
            }
            sql.Append(");");
            foreach (var r in db.Rows(sql.ToString(), parameters.ToArray()))
            {
                string[] fronts = Split(S(r[6])), backs = Split(S(r[7]));
                long start = L(r[9]), end = L(r[10]);
                bool inPeriod = end >= q.From && start < q.To;
                foreach (var f in list)
                {
                    bool front = fronts.Any(x => string.Equals(x, f.Name, StringComparison.OrdinalIgnoreCase)), back = backs.Any(x => string.Equals(x, f.Name, StringComparison.OrdinalIgnoreCase));
                    if (!front && !back) continue;
                    if (end > f.EverLast) f.EverLast = end;
                    if (!inPeriod) continue;
                    string user = S(r[0]) ?? "", protocol = S(r[1]) ?? "";
                    if (back) { f.BackUsed = true; f.BackSessions++; f.BackRequests += L(r[8]); if (end > f.BackLast) f.BackLast = end; f.BackUsers.Add(user); }
                    if (front && end > f.FrontSessionLast) f.FrontSessionLast = end;
                    if (protocol.Length > 0) f.Protocols.Add(protocol);
                    var a = Of(f, q, user);
                    string modes = S(r[11]);
                    if (a != null)
                    {
                        if (back) a.Back = true;
                        if (end > a.Last) a.Last = end;
                        if (protocol.Length > 0) a.Protocols.Add(protocol);
                        foreach (var m in Split(modes)) a.SignIn.Add(Mode(m));
                        if (back && !a.Front) a.Requests += L(r[8]);
                    }
                    string device = S(r[2]);
                    if (!string.IsNullOrEmpty(device))
                    {
                        string key = user + "|" + device;
                        Device d;
                        if (!f.Devices.TryGetValue(key, out d))
                        {
                            if (f.Devices.Count >= q.SetMax) { f.NamesCapped = true; continue; }
                            d = f.Devices[key] = new Device { User = user, Client = Cut(S(r[3]) ?? S(r[4]) ?? Identity.Client(S(r[5])), 80) };
                        }
                        if (end > d.Last) d.Last = end;
                        foreach (var m in Split(modes)) d.SignIn.Add(Mode(m));
                    }
                }
            }
        }

        // client_session.auth_modes holds "Mode=requests" entries: the sign-in is the mode.
        static string Mode(string entry) { int at = entry.IndexOf('='); return at > 0 ? entry.Substring(0, at).Trim() : entry; }

        static string[] Split(string text) { return string.IsNullOrEmpty(text) ? new string[0] : text.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries).Select(x => x.Trim()).Where(x => x.Length > 0).ToArray(); }
        static string Cut(string text, int max) { return text == null || text.Length <= max ? text : text.Substring(0, max); }

        // ------------------------------------------------------------------ SMTP: the clients of the server, grouped by the database

        static void Smtp(Reader db, DecommissionQuery q, Figures f, HashSet<string> collected, List<string> stored, MailFlowRules sides)
        {
            long a = Store.FloorHour(q.From), b = Store.CeilHour(q.To);
            var addresses = new Lazy<HashSet<string>>(() => ServerAddresses(db, stored));
            foreach (var r in db.Rows("SELECT c.direction, c.role, c.connector, c.remote_host, c.helo, c.account, " +
                "SUM(CASE WHEN h.hour_ms>=@a AND h.hour_ms<@b THEN h.n ELSE 0 END), MAX(h.max_ms), MAX(CASE WHEN h.hour_ms>=@a AND h.hour_ms<@b THEN h.max_ms END) " +
                "FROM smtp_client c CROSS JOIN smtp_client_hour h ON h.client_id=c.id WHERE c.server=@s COLLATE NOCASE AND h.hour_ms<@b GROUP BY c.id;", "@a", a, "@b", b, "@s", f.Name))
            {
                string direction = S(r[0]) ?? "", role = S(r[1]), connector = S(r[2]), host = S(r[3]) ?? "", helo = S(r[4]), account = S(r[5]);
                long inPeriod = L(r[6]), last = L(r[7]);
                bool receive = string.Equals(direction, "Receive", StringComparison.Ordinal);
                bool hop = string.Equals(role, "Mailbox", StringComparison.OrdinalIgnoreCase) ||
                    (receive ? helo != null && collected.Contains(Identity.ServerName(helo) ?? "") : addresses.Value.Contains(host));
                if (hop)
                {
                    if (inPeriod > 0) { f.Relayed += inPeriod; string peer = receive ? Identity.ServerName(helo) : null; if (peer != null && f.RelayServers.Count < 50) f.RelayServers.Add(peer); }
                    continue;
                }
                if (f.Edge)
                {
                    // An Edge Transport server is asked about the clients that send to it, by side; what it sends on is the consequence of what it received.
                    if (!receive) continue;
                    var side = string.Equals(PerimeterSide.OfClient(sides, host, helo), PerimeterSide.Internet, StringComparison.Ordinal) ? f.Internet : f.Organization;
                    long seen = L(r[8]) > 0 ? L(r[8]) : last;
                    if (seen > side.Last) side.Last = seen;
                    if (inPeriod <= 0) continue;
                    side.Transactions += inPeriod;
                    string clientKey = host + "|" + (helo ?? "");
                    if (!side.Clients.Contains(clientKey)) { if (side.Clients.Count >= q.SetMax) f.NamesCapped = true; else side.Clients.Add(clientKey); }
                    Keep(side.Who, new SmtpWho { Direction = "Receive", Helo = helo, Address = host, Connector = connector, Account = account, Transactions = inPeriod, Last = seen, Side = ReferenceEquals(side, f.Internet) ? PerimeterSide.Internet : PerimeterSide.Organization }, q.WhoMax);
                    continue;
                }
                if (last > f.SmtpLast) f.SmtpLast = last;
                if (inPeriod <= 0) continue;
                if (receive) f.Received += inPeriod; else f.Sent += inPeriod;
                if (connector != null) f.Connectors.Add(connector);
                string key = host + "|" + (helo ?? "");
                if (!f.Clients.Contains(key))
                {
                    if (f.Clients.Count >= q.SetMax) f.NamesCapped = true; else f.Clients.Add(key);
                }
                var who = new SmtpWho { Direction = receive ? "Receive" : "Send", Helo = helo, Address = host, Connector = connector, Account = account, Transactions = inPeriod, Last = L(r[8]) > 0 ? L(r[8]) : last };
                Keep(f.Who, who, q.WhoMax);
            }
        }

        static void Keep(List<SmtpWho> list, SmtpWho item, int max)
        {
            list.Add(item);
            if (list.Count > max * 2) { var keep = list.OrderByDescending(x => x.Transactions).Take(max).ToList(); list.Clear(); list.AddRange(keep); }
        }

        /// <summary>
        /// The addresses the collected servers answer on, read from the local end of a few of their transactions (the first groups of each server): the
        /// destination of a send between two collected servers is one of them.
        /// </summary>
        static HashSet<string> ServerAddresses(Reader db, List<string> stored)
        {
            var addresses = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string server in stored)
                foreach (var r in db.Rows("SELECT t.local_ep FROM smtp_client c CROSS JOIN smtp_client_hour h ON h.client_id=c.id CROSS JOIN smtp_transaction t ON t.id=h.min_id " +
                    "WHERE c.server=@s COLLATE NOCASE AND c.direction='Receive' LIMIT 20;", "@s", server))
                {
                    string host = Identity.RemoteHost(S(r[0]));
                    if (host != null) addresses.Add(host);
                }
            return addresses;
        }

        // ------------------------------------------------------------------ SMTP: the mail seen by the tracking, per hour

        static void Tracking(Reader db, DecommissionQuery q, Figures f, bool flow, bool stat)
        {
            long a = Store.FloorHour(q.From), b = Store.CeilHour(q.To);
            f.TrackingKnown = flow;
            if (f.Edge && stat)
            {
                // The messages that came in from the Internet (direction 1) and from the organization (direction 2), in the period and the hour of the last one before its end.
                foreach (var r in db.Rows("SELECT COALESCE(SUM(CASE WHEN direction=1 AND hour_ms>=@a THEN n ELSE 0 END),0), COALESCE(SUM(CASE WHEN direction=2 AND hour_ms>=@a THEN n ELSE 0 END),0), " +
                    "MAX(CASE WHEN direction=1 THEN hour_ms END), MAX(CASE WHEN direction=2 THEN hour_ms END) FROM mail_stat_hour WHERE hour_ms<@b AND server=@s COLLATE NOCASE;", "@a", a, "@b", b, "@s", f.Name))
                {
                    f.Internet.Messages = L(r[0]); f.Organization.Messages = L(r[1]);
                    if (r[2] != null) f.Internet.MessagesLast = L(r[2]) + HourMs - 1;
                    if (r[3] != null) f.Organization.MessagesLast = L(r[3]) + HourMs - 1;
                }
            }
            if (f.Edge) return;
            if (flow)
            {
                foreach (var r in db.Rows("SELECT COALESCE(SUM(deliveries),0), MAX(CASE WHEN deliveries>0 THEN hour_ms END) FROM mail_flow_hour WHERE hour_ms>=@a AND hour_ms<@b AND server=@s COLLATE NOCASE;", "@a", a, "@b", b, "@s", f.Name))
                { f.Delivered = L(r[0]); if (r[1] != null) f.TrackingLast = Math.Max(f.TrackingLast, L(r[1]) + HourMs - 1); }
                if (f.Delivered == 0)
                {
                    object last = db.Scalar("SELECT MAX(hour_ms) FROM mail_flow_hour WHERE deliveries>0 AND hour_ms<@a AND server=@s COLLATE NOCASE;", "@a", a, "@s", f.Name);
                    if (last != null) f.TrackingLast = Math.Max(f.TrackingLast, L(last) + HourMs - 1);
                }
            }
            if (stat)
            {
                foreach (var r in db.Rows("SELECT COALESCE(SUM(CASE WHEN direction=2 THEN n ELSE 0 END),0), COALESCE(SUM(CASE WHEN direction=1 THEN n ELSE 0 END),0), " +
                    "MAX(CASE WHEN direction IN (1,2) THEN hour_ms END) FROM mail_stat_hour WHERE hour_ms>=@a AND hour_ms<@b AND server=@s COLLATE NOCASE;", "@a", a, "@b", b, "@s", f.Name))
                { f.Submitted = L(r[0]); f.TrackedReceived = L(r[1]); if (r[2] != null) f.TrackingLast = Math.Max(f.TrackingLast, L(r[2]) + HourMs - 1); }
            }
        }

        // ------------------------------------------------------------------ the logs: which days each kind of log covers

        static void ReadLogs(Reader db, DecommissionQuery q, Figures f, List<string> days)
        {
            foreach (var key in f.Edge ? RequiredEdge : Required) f.Covered[key] = new bool[days.Count];
            if (days.Count == 0) return;
            var index = new Dictionary<string, int>(StringComparer.Ordinal);
            for (int i = 0; i < days.Count; i++) index[days[i]] = i;
            foreach (var r in db.Rows("SELECT kind, COALESCE(NULLIF(first_ms,0), last_write_ms), COALESCE(NULLIF(last_ms,0), last_write_ms) FROM source_file WHERE server=@s AND COALESCE(NULLIF(last_ms,0), last_write_ms)>=@from AND COALESCE(NULLIF(first_ms,0), last_write_ms)<@to;", "@s", f.Name, "@from", q.From, "@to", q.To))
            {
                string group;
                if (!LogKinds.TryGetValue(S(r[0]) ?? "", out group)) continue;
                long first = Math.Max(L(r[1]), q.From), last = Math.Min(L(r[2]), q.To - 1);
                if (first > last) continue;
                int i0, i1;
                if (!index.TryGetValue(TimeUtil.Day(first, q.Zone), out i0)) i0 = 0;
                if (!index.TryGetValue(TimeUtil.Day(last, q.Zone), out i1)) i1 = days.Count - 1;
                bool[] flags;
                if (!f.Covered.TryGetValue(group, out flags)) continue;
                for (int i = i0; i <= i1 && i < flags.Length; i++) flags[i] = true;
            }
        }

        // ------------------------------------------------------------------ one server of the answer

        /// <summary>The logs of a server: which days each kind of log covers, and whether they cover the period.</summary>
        static Dictionary<string, object> LogsOf(Figures f, List<string> days, string[] required, out bool covers)
        {
            var lines = new List<object>();
            covers = f.Stored;
            foreach (var key in required)
            {
                var flags = f.Covered.ContainsKey(key) ? f.Covered[key] : new bool[days.Count];
                var missing = new List<string>();
                for (int i = 0; i < flags.Length; i++) if (!flags[i]) missing.Add(days[i]);
                if (days.Count == 0 || missing.Count > 0) covers = false;
                lines.Add(Obj("kind", key, "days", (long)(flags.Length - missing.Count), "of", (long)flags.Length, "missing", missing.Take(31).ToArray(), "missingCount", (long)missing.Count));
            }
            return Obj("state", !f.Stored ? "none" : covers ? "cover" : "gap", "lines", lines.ToArray());
        }

        /// <summary>One server that is an Edge Transport server: the mail from the Internet, the mail from the organization, the logs.</summary>
        static Dictionary<string, object> EdgeServer(DecommissionQuery q, Figures f, List<string> days, bool smtpKnown, bool flowKnown, bool statKnown)
        {
            bool complete = smtpKnown && flowKnown && statKnown;
            Func<Side, Dictionary<string, object>> line = side =>
            {
                long last = Math.Max(side.Last, side.MessagesLast);
                var who = side.Who.OrderByDescending(x => x.Transactions).Take(q.WhoMax).Select(x => (object)Obj("kind", "SMTP client", "name", x.Helo ?? x.Address, "address", x.Address, "helo", x.Helo,
                    "connector", x.Connector, "account", x.Account, "transactions", x.Transactions, "last", q.Time(x.Last))).ToArray();
                return Obj("used", side.Transactions > 0 || side.Messages > 0, "last", last > 0 ? q.Time(last) : null, "clients", (long)side.Clients.Count, "transactions", side.Transactions,
                    "messages", side.Messages, "namesCapped", f.NamesCapped, "who", who);
            };
            var internet = line(f.Internet); var organization = line(f.Organization);
            bool covers;
            var logs = LogsOf(f, days, RequiredEdge, out covers);
            var used = new List<string>(); if ((bool)internet["used"]) used.Add("internet"); if ((bool)organization["used"]) used.Add("organization");
            var reasons = new List<string>();
            if (!f.Stored || !covers) reasons.Add("logs");
            if (!complete) reasons.Add("tracking");
            string state = used.Count > 0 ? "notReady" : reasons.Count == 0 ? "ready" : "notProven";
            return Obj("server", f.Name, "edge", true, "collected", f.Stored, "state", state, "used", used.ToArray(), "unproven", state == "notProven" ? reasons.ToArray() : new string[0],
                "internet", internet, "organization", organization, "smtp", Obj("complete", complete), "logs", logs);
        }

        static Dictionary<string, object> Server(DecommissionQuery q, Figures f, List<string> days, long? oldestSession, bool sessionsKnown, bool smtpKnown, bool flowKnown, bool statKnown)
        {
            // Client access.
            bool backCovers = sessionsKnown && oldestSession.HasValue && days.Count > 0 && string.CompareOrdinal(TimeUtil.Day(oldestSession.Value, q.Zone), days[0]) <= 0;
            bool caUsed = f.FrontUsed || f.BackUsed;
            long caLast = Math.Max(Math.Max(f.FrontLast, f.BackLast), Math.Max(f.FrontSessionLast, f.EverLast));
            var users = new HashSet<string>(f.FrontUsers, StringComparer.OrdinalIgnoreCase);
            users.UnionWith(f.BackUsers);
            var who = new List<object>();
            foreach (var kv in f.Accounts.OrderByDescending(x => x.Value.Requests).ThenByDescending(x => x.Value.Last).Take(q.WhoMax))
                who.Add(Obj("kind", "User", "name", kv.Key, "detail", string.Join(", ", kv.Value.Protocols), "signIn", string.Join(", ", kv.Value.SignIn),
                    "side", kv.Value.Front && kv.Value.Back ? "front and back end" : kv.Value.Back ? "back end" : "front end", "requests", kv.Value.Requests, "last", q.Time(kv.Value.Last)));
            foreach (var kv in f.Devices.OrderByDescending(x => x.Value.Last).Take(q.WhoMax))
                who.Add(Obj("kind", "Device", "name", kv.Value.Client, "detail", "of " + kv.Value.User, "signIn", string.Join(", ", kv.Value.SignIn), "side", "", "requests", 0L, "last", q.Time(kv.Value.Last), "user", kv.Value.User));
            var client = Obj("used", caUsed, "last", caLast > 0 ? q.Time(caLast) : null, "users", (long)users.Count, "devices", (long)f.Devices.Count, "protocols", f.Protocols.ToArray(),
                "requests", f.FrontRequests, "namesCapped", f.NamesCapped,
                "front", Obj("used", f.FrontUsed, "users", (long)f.FrontUsers.Count, "requests", f.FrontRequests, "last", f.FrontLast > 0 ? q.Time(f.FrontLast) : null),
                "back", Obj("used", f.BackUsed, "sessions", f.BackSessions, "users", (long)f.BackUsers.Count, "requests", f.BackRequests, "last", f.BackLast > 0 ? q.Time(f.BackLast) : null,
                    "covers", backCovers, "since", oldestSession.HasValue ? q.Time(oldestSession.Value) : null),
                "who", who.ToArray());

            // SMTP.
            var smtpWho = f.Who.OrderByDescending(x => x.Transactions).Take(q.WhoMax).Select(x => (object)Obj("kind", x.Direction == "Receive" ? "SMTP client" : "SMTP destination",
                "name", x.Helo ?? x.Address, "address", x.Address, "helo", x.Helo, "connector", x.Connector, "account", x.Account, "transactions", x.Transactions, "last", q.Time(x.Last))).ToArray();
            long tracked = f.Delivered + f.Submitted + f.TrackedReceived;
            bool smtpUsed = f.Received > 0 || f.Sent > 0 || tracked > 0;
            long smtpLast = Math.Max(f.SmtpLast, f.TrackingLast);
            bool smtpComplete = smtpKnown && flowKnown && statKnown;
            var smtp = Obj("used", smtpUsed, "last", smtpLast > 0 ? q.Time(smtpLast) : null, "clients", (long)f.Clients.Count, "received", f.Received, "sent", f.Sent, "relayed", f.Relayed,
                "relayServers", f.RelayServers.ToArray(), "delivered", f.Delivered, "submitted", f.Submitted, "trackedReceived", f.TrackedReceived, "connectors", f.Connectors.ToArray(),
                "namesCapped", f.NamesCapped, "complete", smtpComplete, "who", smtpWho);

            // Logs.
            bool covers;
            var logs = LogsOf(f, days, Required, out covers);

            var reasons = new List<string>();
            if (!f.Stored) reasons.Add("logs");
            else if (!covers) reasons.Add("logs");
            if (!backCovers) reasons.Add("backEnd");
            if (!smtpComplete) reasons.Add("tracking");
            string state = caUsed || smtpUsed ? "notReady" : reasons.Count == 0 ? "ready" : "notProven";
            var used = new List<string>(); if (caUsed) used.Add("clientAccess"); if (smtpUsed) used.Add("smtp");
            return Obj("server", f.Name, "collected", f.Stored, "state", state, "used", used.ToArray(), "unproven", state == "notProven" ? reasons.ToArray() : new string[0],
                "clientAccess", client, "smtp", smtp, "logs", logs);
        }
    }

    public static partial class ReportBuilder
    {
        static partial void ContributeDecommission(ReportContext x)
        {
            var q = x.Request;
            if (q.DecommissionServers == null || q.DecommissionServers.Length == 0) return;
            if (q.Anonymise) { x.Ext["decommission"] = Unavailable("An anonymised export does not carry the judgment of servers."); return; }
            if (q.Users.Any(u => !string.IsNullOrWhiteSpace(u))) { x.Ext["decommission"] = Unavailable("A report filtered on users does not judge servers."); return; }
            var query = new DecommissionQuery
            {
                From = q.StartMs, To = q.EndMs, Zone = q.Zone, Listed = q.DecommissionServers, Collected = q.ConfiguredServers, EdgeServers = q.EdgeServers ?? new string[0], Time = x.Local
            };
            x.Ext["decommission"] = DecommissionFigures.Compute(sql => x.Store.Command(sql), query);
        }

        /// <summary>The help data of the page without the words of the Servers to decommission view when no server is listed: nothing of the view is in the report or the portal then.</summary>
        internal static string HelpData(string help, bool listed)
        {
            if (listed) return help;
            var root = System.Text.Json.Nodes.JsonNode.Parse(help) as System.Text.Json.Nodes.JsonObject;
            var summary = root == null ? null : root["summary"] as System.Text.Json.Nodes.JsonObject;
            return summary != null && summary.Remove("decommission") ? root.ToJsonString() : help;
        }

        static Dictionary<string, object> Unavailable(string reason)
        {
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
        }
    }

    internal sealed partial class ServeRead
    {
        /// <summary>The parameters of GET /api/decommission: the selection (the user does not change what a server is used for).</summary>
        internal static readonly string[] DecommissionParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/decommission is admitted and timed as an aggregate: it reads the daily usage, the sessions and the hourly SMTP tables of the period.</summary>
        internal const bool DecommissionAggregate = true;

        /// <summary>The judgment of the servers the configuration lists to decommission; not available when it lists none.</summary>
        internal object Decommission(ServeFilter f)
        {
            var listed = _options.DecommissionServers ?? new string[0];
            if (listed.Length == 0) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false } };
            LimitSelection(f);
            var zone = _options.Zone;
            var query = new DecommissionQuery
            {
                From = f.From, To = f.To, Zone = zone, Listed = listed, Collected = _options.CollectedServers ?? new string[0], EdgeServers = Edges(f.To).Servers, Server = f.Server,
                Time = ms => ms > 0 ? (object)TimeUtil.ToLocalSeconds(ms, zone) : null, Cancel = _cancel
            };
            try { return DecommissionFigures.Compute(Command, query); }
            catch (DecommissionPending pending) { throw new ServeError(503, pending.Code, pending.Message); }
        }

        /// <summary>What the report description says of the view in the portal: the servers the configuration lists, with no figure read; null when it lists none.</summary>
        internal object DecommissionPresence()
        {
            var listed = _options.DecommissionServers ?? new string[0];
            if (listed.Length == 0) return null;
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", true }, { "served", true }, { "listed", (long)listed.Length }, { "servers", listed } };
        }
    }
}
