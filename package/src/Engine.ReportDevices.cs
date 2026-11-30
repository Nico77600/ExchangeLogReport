// =============================================================================
//  Exchange Log Report - engine, report of the devices
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The devices of an account for the report: the identity of each client row and of each session (DeviceRules), the letters (A, B, C... by
//  decreasing activity inside one account), the cards and the timeline the page draws them from. ReportBuilder.ContributeDevices, declared in
//  Engine.Report.cs, adds the two detail columns to the users dataset; the clients and sessions datasets carry their Device columns from the
//  start (Engine.ReportSessions.cs). The portal builds the same cards from the same rows (Engine.ServeUsage.cs, Engine.ServeDevices.cs).
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.CompilerServices;

namespace ExchangeLogReport
{
    public sealed partial class ReportRequest
    {
        /// <summary>Device columns in the clients and client sessions files, device cards and timeline in the detail of an account.</summary>
        public bool Devices = true;
    }

    /// <summary>What one device of one account did, gathered from the rows of access_client and from the client sessions.</summary>
    internal sealed class DeviceCard
    {
        internal DeviceIdentity Identity;
        internal string Letter = "";
        internal readonly Dictionary<string, long> Protocols = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        internal long Requests, FailedRequests, Sessions, FailedSessions, FirstMs = long.MaxValue, LastMs;
        internal bool HasSessions, Basic;
        internal readonly HashSet<string> Tokens = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        internal readonly SortedSet<string> Servers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase), Addresses = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        // The identity kept for the card is the one of its busiest row, so that two reads of the same rows show the same label.
        long _bestRequests = -1;
        string _bestTie = "";

        internal void Adopt(DeviceIdentity identity, long requests, string tie)
        {
            if (Identity == null || requests > _bestRequests || (requests == _bestRequests && string.CompareOrdinal(tie, _bestTie) < 0))
            {
                Identity = identity; _bestRequests = requests; _bestTie = tie;
            }
        }
    }

    /// <summary>The devices of one account: letters follow the order of decreasing activity.</summary>
    internal sealed class AccountDevices
    {
        internal readonly string User;
        readonly Dictionary<string, DeviceCard> _byId = new Dictionary<string, DeviceCard>(StringComparer.Ordinal);
        readonly List<DeviceCard> _cards = new List<DeviceCard>();
        bool _ranked;
        internal AccountDevices(string user) { User = user; }
        internal IReadOnlyList<DeviceCard> Cards { get { return _cards; } }

        internal DeviceCard Card(DeviceIdentity identity)
        {
            DeviceCard card;
            if (_byId.TryGetValue(identity.Id, out card)) return card;
            card = new DeviceCard { Identity = identity };
            _byId[identity.Id] = card; _cards.Add(card);
            // A device met after the ranking (a session whose rows of access_client are not in the selection) goes after the others.
            if (_ranked) card.Letter = DeviceRules.Letter(_cards.Count - 1);
            return card;
        }

        internal DeviceCard Find(string id) { DeviceCard card; return _byId.TryGetValue(id ?? "", out card) ? card : null; }

        internal void Rank()
        {
            _cards.Sort((a, b) =>
            {
                int c = b.Requests.CompareTo(a.Requests);
                return c != 0 ? c : string.CompareOrdinal(a.Identity.Key, b.Identity.Key);
            });
            for (int i = 0; i < _cards.Count; i++) _cards[i].Letter = DeviceRules.Letter(i);
            _ranked = true;
        }
    }

    /// <summary>
    /// The devices of every account of a report (or of one account in the portal). Built from the rows of ClientSql, ranked once, then asked for the
    /// card of a session. Not shared between threads.
    /// </summary>
    internal sealed class DeviceBook
    {
        readonly Dictionary<string, AccountDevices> _accounts = new Dictionary<string, AccountDevices>(StringComparer.Ordinal);
        static readonly ConditionalWeakTable<ReportRequest, DeviceBook> Books = new ConditionalWeakTable<ReportRequest, DeviceBook>();

        internal static void Remember(ReportRequest request, DeviceBook book) { Books.Remove(request); Books.Add(request, book); }
        internal static DeviceBook For(ReportRequest request) { DeviceBook book; return Books.TryGetValue(request, out book) ? book : null; }

        internal int Accounts { get { return _accounts.Count; } }
        internal int Devices { get { return _accounts.Values.Sum(a => a.Cards.Count); } }

        internal AccountDevices Account(string user)
        {
            AccountDevices account;
            if (!_accounts.TryGetValue(user ?? "", out account)) _accounts[user ?? ""] = account = new AccountDevices(user ?? "");
            return account;
        }

        internal AccountDevices Existing(string user) { AccountDevices account; return _accounts.TryGetValue(user ?? "", out account) ? account : null; }

        /// <summary>The identity of a row of ClientSql: an ActiveSync device is told apart by its device ID whatever its address, the others by their address.</summary>
        internal static DeviceIdentity IdentityOf(object[] clientRow)
        {
            string device = ReportBuilder.Text(clientRow[3]);
            string addresses = ReportBuilder.Text(clientRow[5]) ?? "";
            int comma = addresses.IndexOf(',');
            string address = string.IsNullOrEmpty(device) ? (comma >= 0 ? addresses.Substring(0, comma) : addresses) : "";
            return DeviceRules.Compute(ReportBuilder.Text(clientRow[0]), ReportBuilder.Text(clientRow[1]), address, ReportBuilder.Text(clientRow[2]), device,
                ReportBuilder.Text(clientRow[4]), clientRow.Length > 13 ? ReportBuilder.Text(clientRow[13]) : null);
        }

        internal DeviceIdentity AddClientRow(object[] r)
        {
            var identity = IdentityOf(r);
            string user = ReportBuilder.Text(r[0]), protocol = ReportBuilder.Text(r[1]) ?? "";
            long requests = ReportBuilder.Number(r[7]), failed = ReportBuilder.Number(r[8]);
            var card = Account(user).Card(identity);
            card.Adopt(identity, requests, protocol + "|" + (ReportBuilder.Text(r[2]) ?? ""));
            long n; card.Protocols.TryGetValue(protocol, out n); card.Protocols[protocol] = n + requests;
            card.Requests += requests; card.FailedRequests += failed;
            foreach (var s in (ReportBuilder.Text(r[6]) ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries)) card.Servers.Add(s);
            foreach (var a in (ReportBuilder.Text(r[5]) ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries)) card.Addresses.Add(a);
            long first = ReportBuilder.Number(r[10]), last = ReportBuilder.Number(r[11]);
            if (first > 0 && first < card.FirstMs) card.FirstMs = first;
            if (last > card.LastMs) card.LastMs = last;
            foreach (var token in (r[12] == null ? "" : ReportBuilder.Text(r[12]) ?? "").Split(','))
            {
                card.Tokens.Add(token);
                if (AuthMode.Of(token) == "Basic") card.Basic = true;
            }
            return identity;
        }

        internal void Finish() { foreach (var account in _accounts.Values) account.Rank(); }

        /// <summary>The cell Device of a row: the letter and the label of the device.</summary>
        internal static string Cell(DeviceCard card) { return card.Letter + " - " + card.Identity.Label; }
    }

    /// <summary>
    /// The sessions of each account as the page draws them: one span per session (start, end, failures, session ID, ordinal in the sessions
    /// dataset) up to a bound per account, then one cell per device and hour. Collected while the sessions dataset is built, in its order.
    /// </summary>
    internal sealed class DeviceTimelines
    {
        internal const int SpansPerAccount = 2000;
        internal const int SpansInAll = 500000;
        const long Hour = 3600;
        static readonly ConditionalWeakTable<Dataset, DeviceTimelines> Timelines = new ConditionalWeakTable<Dataset, DeviceTimelines>();

        internal struct Span { internal long Start, End, Session, Ordinal; internal long Failures; internal string Device; }

        sealed class Line
        {
            internal List<Span> Spans = new List<Span>();
            internal SortedDictionary<string, SortedDictionary<long, long[]>> Buckets;
        }

        readonly Dictionary<string, Line> _lines = new Dictionary<string, Line>(StringComparer.Ordinal);
        long _spans;
        internal bool Capped { get; private set; }

        internal static void Remember(Dataset sessions, DeviceTimelines timelines) { Timelines.Remove(sessions); Timelines.Add(sessions, timelines); }
        internal static DeviceTimelines Of(Dataset sessions) { DeviceTimelines t; return sessions != null && Timelines.TryGetValue(sessions, out t) ? t : null; }

        internal void Add(string user, string device, long start, long end, long failures, long session, long ordinal)
        {
            Line line;
            if (!_lines.TryGetValue(user ?? "", out line)) _lines[user ?? ""] = line = new Line();
            if (line.Buckets == null && (line.Spans.Count >= SpansPerAccount || _spans >= SpansInAll))
            {
                Capped = true;
                line.Buckets = new SortedDictionary<string, SortedDictionary<long, long[]>>(StringComparer.Ordinal);
                _spans -= line.Spans.Count;
                foreach (var s in line.Spans) Bucket(line, s.Device, s.Start, s.Failures);
                line.Spans = null;
            }
            if (line.Buckets != null) { Bucket(line, device, start, failures); return; }
            line.Spans.Add(new Span { Start = start, End = end, Failures = failures, Session = session, Ordinal = ordinal, Device = device });
            _spans++;
        }

        static void Bucket(Line line, string device, long start, long failures)
        {
            SortedDictionary<long, long[]> hours;
            if (!line.Buckets.TryGetValue(device, out hours)) line.Buckets[device] = hours = new SortedDictionary<long, long[]>();
            long hour = start - ((start % Hour) + Hour) % Hour;
            long[] cell;
            if (!hours.TryGetValue(hour, out cell)) hours[hour] = cell = new long[2];
            cell[0]++; if (failures > 0) cell[1]++;
        }

        /// <summary>
        /// The cell "Device timeline" of an account: one row per device, [id, "s", spans] or [id, "b", buckets]; a span is [start, end, failures,
        /// session id, ordinal], a bucket [hour, sessions, failed sessions]. Null when the account has no session.
        /// </summary>
        internal List<object[]> Cell(string user, AccountDevices account)
        {
            Line line;
            if (!_lines.TryGetValue(user ?? "", out line)) return null;
            var rows = new List<object[]>();
            var order = account == null ? new List<string>() : account.Cards.OrderBy(c => c.Letter.Length).ThenBy(c => c.Letter, StringComparer.Ordinal).Select(c => c.Identity.Id).ToList();
            if (line.Buckets != null)
            {
                foreach (var id in order.Concat(line.Buckets.Keys.Where(k => !order.Contains(k))).Distinct())
                {
                    SortedDictionary<long, long[]> hours;
                    if (!line.Buckets.TryGetValue(id, out hours)) continue;
                    rows.Add(new object[] { id, "b", hours.Select(h => (object)new object[] { h.Key, h.Value[0], h.Value[1] }).ToArray() });
                }
                return rows;
            }
            foreach (var id in order.Concat(line.Spans.Select(s => s.Device).Where(k => !order.Contains(k))).Distinct())
            {
                var spans = line.Spans.Where(s => s.Device == id).Select(s => (object)new object[] { s.Start, s.End, s.Failures, s.Session, s.Ordinal }).ToArray();
                if (spans.Length > 0) rows.Add(new object[] { id, "s", spans });
            }
            return rows;
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>The text of a value of a row; null when it is absent or empty.</summary>
        internal static string Text(object v) { string s = S(v); return string.IsNullOrEmpty(s) ? null : s; }
        internal static long Number(object v) { return L(v); }

        /// <summary>
        /// The cards of one device as the page reads them, as a row: id, letter, kind, label, identified by, version, protocols [[name, requests]], sessions,
        /// failed sessions, requests, failed requests, basic, servers, addresses, first seen, last seen, sign-in types. Sessions are null when no session was read (a
        /// report without session detail).
        /// </summary>
        internal static object[] DeviceCardRow(DeviceCard c, Func<long, object> local)
        {
            return new object[] { c.Identity.Id, c.Letter, c.Identity.Kind, c.Identity.Label, c.Identity.IdentifiedBy, c.Identity.Version,
                c.Protocols.OrderByDescending(p => p.Value).ThenBy(p => p.Key, StringComparer.OrdinalIgnoreCase).Select(p => (object)new object[] { p.Key, p.Value }).ToArray(),
                c.HasSessions ? (object)c.Sessions : null, c.HasSessions ? (object)c.FailedSessions : null, c.Requests, c.FailedRequests, c.Basic,
                c.Servers.ToArray(), c.Addresses.Take(50).ToArray(),
                c.FirstMs == long.MaxValue ? null : local(c.FirstMs), c.LastMs > 0 ? local(c.LastMs) : null, AuthMode.ModesOf(string.Join(",", c.Tokens)) };
        }

        /// <summary>The same card as an object (the answer of the portal): the protocols are a map of requests.</summary>
        internal static Dictionary<string, object> DeviceCardObject(DeviceCard c, Func<long, object> local)
        {
            var protocols = new Dictionary<string, object>(StringComparer.Ordinal);
            foreach (var p in c.Protocols.OrderByDescending(p => p.Value).ThenBy(p => p.Key, StringComparer.OrdinalIgnoreCase)) protocols[p.Key] = p.Value;
            var card = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "id", c.Identity.Id }, { "letter", c.Letter }, { "kind", c.Identity.Kind }, { "label", c.Identity.Label }, { "identifiedBy", c.Identity.IdentifiedBy },
                { "version", c.Identity.Version }, { "protocols", protocols }, { "sessions", c.HasSessions ? (object)c.Sessions : null }, { "failures", c.HasSessions ? (object)c.FailedSessions : null },
                { "requests", c.Requests }, { "failedRequests", c.FailedRequests }, { "basic", c.Basic }, { "servers", c.Servers.ToArray() }, { "addresses", c.Addresses.Take(50).ToArray() },
                { "first", c.FirstMs == long.MaxValue ? null : local(c.FirstMs) }, { "last", c.LastMs > 0 ? local(c.LastMs) : null },
                { "authentication", AuthMode.ModesOf(string.Join(",", c.Tokens)) }
            };
            return card;
        }

        /// <summary>The cell "Devices" of an account: its cards, most active first (null cards: an empty list).</summary>
        internal static List<object[]> DeviceCardRows(AccountDevices account, Func<long, object> local)
        {
            var rows = new List<object[]>();
            if (account == null) return rows;
            foreach (var card in account.Cards.OrderBy(c => c.Letter.Length).ThenBy(c => c.Letter, StringComparer.Ordinal)) rows.Add(DeviceCardRow(card, local));
            return rows;
        }

        /// <summary>The two detail columns the devices add to the users dataset.</summary>
        internal static readonly string[] UserDeviceColumns = { "Devices:steps", "Device timeline:steps" };

        static partial void ContributeDevices(ReportContext x)
        {
            var q = x.Request;
            if (!q.Devices)
            {
                x.Ext["devices"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", "The devices are turned off (Report.Devices)." } };
                return;
            }
            var users = x.Sets.FirstOrDefault(d => d.Name == "users");
            var book = DeviceBook.For(q);
            if (users == null || book == null) return;
            var sessions = x.Sets.FirstOrDefault(d => d.Name == "sessions");
            var timelines = DeviceTimelines.Of(sessions);
            var extended = new Dataset(users.Name, users.FileName, q.Scratch);
            foreach (var c in users.Columns) extended.Columns.Add(new Column(c.Name, c.Kind) { Grid = c.Grid, Csv = c.Csv, Class = c.Class });
            foreach (var n in UserDeviceColumns)
            {
                if (timelines == null && n.StartsWith("Device timeline", StringComparison.Ordinal)) continue;
                var p = n.Split(':');
                var column = extended.Add(p[0], p[1]);
                column.Grid = false; column.Csv = false;
            }
            foreach (var row in users.Rows)
            {
                string user = S(row[0]);
                var account = book.Existing(user);
                var cells = new object[row.Length + (timelines == null ? 1 : 2)];
                Array.Copy(row, cells, row.Length);
                cells[row.Length] = DeviceCardRows(account, x.Local);
                if (timelines != null) cells[row.Length + 1] = timelines.Cell(user, account);
                extended.Rows.Add(cells);
            }
            int at = x.Sets.IndexOf(users);
            x.Sets[at] = extended;
            users.Rows.Dispose();
            x.Ext["devices"] = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "available", true }, { "accounts", (long)book.Accounts }, { "devices", (long)book.Devices }, { "timeline", timelines != null }, { "capped", timelines != null && timelines.Capped },
                { "spansPerAccount", DeviceTimelines.SpansPerAccount }
            };
        }
    }
}
