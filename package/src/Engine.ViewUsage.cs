// =============================================================================
//  Exchange Log Report - engine, report and portal: usage view
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The Usage view: the figures of its tiles and of Modern against legacy authentication. ReportBuilder.ContributeViewUsage (declared in
//  Engine.Report.cs) writes them to ext.views.usage of the report description; GET /api/views/usage (route registered in Engine.Serve.cs) gives the
//  same answer for the selection of the portal. Both are read by UsageAdoption.Build from the daily tables, in one pass over the client rows of
//  the selection: the rows come ordered by user, so a user is held while its rows go by and no list of users is built.
//  The Authentication CSV and GET /api/authentication are not touched: the page adds the column "Modern or legacy" to the rows it holds.
//  The trends (UsageWeeks; ext.views.trends of the description and GET /api/usage/trends, an aggregate route with its deadline) are the same figures week by
//  week over every stored day up to the end of the selection.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace ExchangeLogReport
{
    /// <summary>What an authentication value of client access says about the way a user signs in.</summary>
    internal enum AuthKind { Unrecorded, Modern, Kerberos, Windows, Basic, Other }

    /// <summary>
    /// The rule that sorts an authentication value into Modern (OAuth: a token) or Legacy (Kerberos, NTLM or Negotiate, Basic: Windows authentication
    /// and a password with every request). The value is read as AuthMode.Of reads a stored token, without regard to letter case; no value recorded
    /// is Unrecorded, and any other type (Forms, Certificate, ADFS, Anonymous, a type this tool does not name) is Other: it belongs to neither group.
    /// </summary>
    internal static class AuthenticationGroups
    {
        internal const string Modern = "Modern", Legacy = "Legacy", NotClassified = "Not classified";

        internal static AuthKind Of(string value)
        {
            if (string.IsNullOrWhiteSpace(value)) return AuthKind.Unrecorded;
            switch (AuthMode.Of(value.Trim()).ToLowerInvariant())
            {
                case "unknown": return AuthKind.Unrecorded;
                case "oauth": return AuthKind.Modern;
                case "kerberos": return AuthKind.Kerberos;
                case "ntlm": case "negotiate": return AuthKind.Windows;
                case "basic": return AuthKind.Basic;
                default: return AuthKind.Other;
            }
        }

        /// <summary>The text of the column "Modern or legacy" for an authentication value.</summary>
        internal static string Group(string value)
        {
            switch (Of(value))
            {
                case AuthKind.Modern: return Modern;
                case AuthKind.Kerberos: case AuthKind.Windows: case AuthKind.Basic: return Legacy;
                default: return NotClassified;
            }
        }
    }

    /// <summary>The users of a selection by the way they sign in, built from the client rows (access_client) and the daily usage (access_usage).</summary>
    internal static class UsageAdoption
    {
        /// <summary>The protocols that the tile Users on old protocols counts: Outlook Anywhere and IMAP4.</summary>
        internal static readonly string[] OldProtocols = { "rpchttp", "imap4" };

        internal const int Modern = 1, Kerberos = 2, Windows = 4, Basic = 8, Other = 16, Recorded = Modern | Kerberos | Windows | Basic | Other, Legacy = Kerberos | Windows | Basic;

        sealed class ProtocolFigures
        {
            public string Name;
            public long Users, Modern, Legacy, Kerberos, Windows, Basic;
        }

        sealed class Totals
        {
            public long Recorded, Modern, Legacy, Kerberos, Windows, Basic, Other;
            public readonly Dictionary<string, ProtocolFigures> Protocols = new Dictionary<string, ProtocolFigures>(StringComparer.OrdinalIgnoreCase);
            // The protocols of the user whose rows are going by, with what each one used.
            public readonly Dictionary<string, int> Held = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            public readonly Dictionary<string, string> HeldNames = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        }

        internal static string S(object v) { return v is byte[] ? Packed.Text(v) : v == null ? null : Convert.ToString(v, CultureInfo.InvariantCulture); }
        internal static long L(object v) { return v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }

        /// <summary>The statement fragment " FROM table WHERE ..." with the index that gives the rows in the order of its key.</summary>
        internal static string IndexedBy(string where, string table, string index)
        {
            string head = " FROM " + table + " WHERE";
            if (where == null || !where.StartsWith(head, StringComparison.Ordinal)) throw new ArgumentException("The selection of " + table + " must start with" + head + ".", "where");
            return " FROM " + table + " INDEXED BY " + index + " WHERE" + where.Substring(head.Length);
        }

        internal static int Flag(AuthKind kind)
        {
            switch (kind)
            {
                case AuthKind.Modern: return Modern;
                case AuthKind.Kerberos: return Kerberos;
                case AuthKind.Windows: return Windows;
                case AuthKind.Basic: return Basic;
                case AuthKind.Other: return Other;
                default: return 0;
            }
        }

        /// <summary>
        /// The answer of the Usage view. usageWhere is " FROM access_usage WHERE ..." and clientsWhere " FROM access_client WHERE ..." for the selection,
        /// each ending in a condition. Three statements: the users of the usage, the old protocols, and the client rows grouped by user, protocol and
        /// type and read in that order. Memory does not depend on the number of rows or users: one user and the protocols are held.
        /// </summary>
        internal static Dictionary<string, object> Build(Func<string, IEnumerable<object[]>> rows, string usageWhere, string clientsWhere)
        {
            long users = 0;
            foreach (var r in rows("SELECT COUNT(DISTINCT user)" + usageWhere + ";")) users = L(r[0]);

            var totals = new Totals();
            string current = null;
            foreach (var r in rows("SELECT user, protocol, auth_type" + clientsWhere + " GROUP BY user, protocol, auth_type ORDER BY user, protocol, auth_type;"))
            {
                string user = S(r[0]) ?? "", protocol = S(r[1]) ?? "";
                if (current != null && !string.Equals(user, current, StringComparison.Ordinal)) Release(totals);
                current = user;
                int flag = Flag(AuthenticationGroups.Of(S(r[2])));
                int held;
                totals.Held.TryGetValue(protocol, out held);
                totals.Held[protocol] = held | flag;
                string name;
                if (!totals.HeldNames.TryGetValue(protocol, out name) || string.CompareOrdinal(protocol, name) < 0) totals.HeldNames[protocol] = protocol;
            }
            if (current != null) Release(totals);

            var old = new Dictionary<string, object>(StringComparer.Ordinal);
            long oldUsers = 0;
            string oldWhere = usageWhere + " AND lower(protocol) IN (" + string.Join(",", OldProtocols.Select(p => "'" + p + "'")) + ")";
            foreach (var r in rows("SELECT COUNT(DISTINCT user)" + oldWhere + ";")) oldUsers = L(r[0]);
            if (oldUsers > 0)
                foreach (var r in rows("SELECT MIN(protocol), COUNT(DISTINCT user)" + oldWhere + " GROUP BY lower(protocol) ORDER BY MIN(protocol);"))
                    old[S(r[0]) ?? ""] = L(r[1]);

            var protocols = new Dictionary<string, object>(StringComparer.Ordinal);
            foreach (var p in totals.Protocols.Values.OrderByDescending(x => x.Users).ThenBy(x => x.Name, StringComparer.OrdinalIgnoreCase).ThenBy(x => x.Name, StringComparer.Ordinal))
            {
                var figures = new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "users", p.Users }, { "modern", p.Modern }, { "legacy", p.Legacy }, { "kerberos", p.Kerberos }, { "ntlm", p.Windows }, { "basic", p.Basic }
                };
                string possible = AuthMode.OAuthPossible(p.Name);
                figures["oauthPossible"] = possible == "Yes" ? (object)true : possible == "No" ? false : (object)null;
                protocols[p.Name] = figures;
            }
            return new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "available", true },
                { "users", users },
                { "authentication", new Dictionary<string, object>(StringComparer.Ordinal)
                    { { "recorded", totals.Recorded }, { "modern", totals.Modern }, { "legacy", totals.Legacy }, { "kerberos", totals.Kerberos }, { "ntlm", totals.Windows },
                      { "basic", totals.Basic }, { "other", totals.Other } } },
                { "protocols", protocols },
                { "old", new Dictionary<string, object>(StringComparer.Ordinal) { { "users", oldUsers }, { "protocols", old } } }
            };
        }

        /// <summary>The servers of the selection that are not read for client access or for transport, with what they are read for: the answer of the usage view names them so that the page does not read their zeros as unused.</summary>
        internal static object[] NotRead(Dictionary<string, string> functions, string[] servers)
        {
            return (functions ?? new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)).Where(kv => !ServerProfiles.Does(functions, kv.Key, "ClientAccess") || !ServerProfiles.Does(functions, kv.Key, "Transport"))
                .Where(kv => servers == null || servers.Length == 0 || servers.Contains(kv.Key, StringComparer.OrdinalIgnoreCase)).OrderBy(kv => kv.Key, StringComparer.OrdinalIgnoreCase)
                .Select(kv => (object)new Dictionary<string, object>(StringComparer.Ordinal) { { "server", kv.Key }, { "functions", kv.Value } }).ToArray();
        }

        /// <summary>Adds the user held to the totals and starts the next one.</summary>
        static void Release(Totals t)
        {
            int all = 0;
            foreach (var held in t.Held)
            {
                all |= held.Value;
                ProtocolFigures p;
                if (!t.Protocols.TryGetValue(held.Key, out p)) t.Protocols[held.Key] = p = new ProtocolFigures { Name = t.HeldNames[held.Key] };
                else if (string.CompareOrdinal(t.HeldNames[held.Key], p.Name) < 0) p.Name = t.HeldNames[held.Key];
                p.Users++;
                if ((held.Value & Modern) != 0) p.Modern++;
                if ((held.Value & Legacy) != 0) p.Legacy++;
                if ((held.Value & Kerberos) != 0) p.Kerberos++;
                if ((held.Value & Windows) != 0) p.Windows++;
                if ((held.Value & Basic) != 0) p.Basic++;
            }
            if ((all & Recorded) != 0) t.Recorded++;
            if ((all & Modern) != 0) t.Modern++;
            if ((all & Legacy) != 0) t.Legacy++;
            if ((all & Kerberos) != 0) t.Kerberos++;
            if ((all & Windows) != 0) t.Windows++;
            if ((all & Basic) != 0) t.Basic++;
            if ((all & Other) != 0) t.Other++;
            t.Held.Clear(); t.HeldNames.Clear();
        }
    }

    /// <summary>
    /// The trends of the Usage view: users per server, client requests and messages, and the users on modern and on legacy authentication, week by
    /// week over every stored day up to the end of the selection (the report period or the day bar), not only over the selection.
    /// A week runs from Monday to Sunday over the days of the report time zone (the day of the daily tables is already that day; an hour of mail_stat_hour
    /// is put in its day by the zone); no regional setting of the machine is read. A week that a series covers in part (the first week of the retention, the
    /// week in progress, or a week cut by the end of the selection) is partial. At most MaxWeeks weeks are drawn, the most recent.
    /// Memory: the counters of the weeks (at most MaxWeeks of them, per server and per series) and the weeks of one user while its rows go by. The rows are
    /// read in the order of the indexes ix_usage_user and ix_client_user (user, then day), so no list of users is built and nothing grows with the number
    /// of rows or of users.
    /// </summary>
    internal static class UsageWeeks
    {
        internal const int MaxWeeks = 156, MaxServers = 1024;
        const string OtherServers = "(other servers)";
        static readonly long EpochDay = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).Ticks / TimeSpan.TicksPerDay;

        /// <summary>The days since 0001-01-01 of a day written yyyy-MM-dd; -1 when the text is not a day.</summary>
        internal static int DayNumber(string day)
        {
            int y, m, d;
            if (day == null || day.Length != 10 || day[4] != '-' || day[7] != '-') return -1;
            if (!int.TryParse(day.Substring(0, 4), NumberStyles.None, CultureInfo.InvariantCulture, out y) || !int.TryParse(day.Substring(5, 2), NumberStyles.None, CultureInfo.InvariantCulture, out m) ||
                !int.TryParse(day.Substring(8, 2), NumberStyles.None, CultureInfo.InvariantCulture, out d)) return -1;
            if (y < 1 || m < 1 || m > 12 || d < 1 || d > DateTime.DaysInMonth(y, m)) return -1;
            return (int)(new DateTime(y, m, d).Ticks / TimeSpan.TicksPerDay);
        }

        internal static string DayText(int dayNumber) { return new DateTime(dayNumber * TimeSpan.TicksPerDay).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture); }

        /// <summary>The week of a day: its number counted from 0001-01-01, a Monday, so that a week starts at a multiple of 7.</summary>
        internal static int WeekNumber(int dayNumber) { return dayNumber / 7; }

        /// <summary>The ISO 8601 week of the Monday that starts a week (the week with the first Thursday of its year is week 1), as 2026-W37.</summary>
        internal static string IsoWeek(int week)
        {
            var thursday = new DateTime((week * 7L + 3) * TimeSpan.TicksPerDay);
            return thursday.Year.ToString("D4", CultureInfo.InvariantCulture) + "-W" + (((thursday.DayOfYear - 1) / 7) + 1).ToString("D2", CultureInfo.InvariantCulture);
        }

        sealed class Range
        {
            public int First = -1, Last = -1;
            public bool Any { get { return First >= 0 && Last >= First; } }
            public void Clip(int last) { if (Last > last) Last = last; }
        }

        sealed class Counters
        {
            public readonly long[] Users, Requests, Modern, Legacy, Kerberos, Windows, Basic, Messages;
            public readonly int[] Days;
            public readonly List<long[]> ServerUsers = new List<long[]>();
            public readonly List<string> ServerNames = new List<string>();
            public readonly Dictionary<string, int> ServerIndex = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            public Counters(int n)
            {
                Users = new long[n]; Requests = new long[n]; Modern = new long[n]; Legacy = new long[n]; Kerberos = new long[n]; Windows = new long[n]; Basic = new long[n]; Messages = new long[n];
                Days = new int[n];
            }
        }

        static Range Span(Func<string, string, string, IEnumerable<object[]>> rows, string sql, Func<object, int> day)
        {
            var range = new Range();
            foreach (var r in rows(sql, null, null))
            {
                if (r[0] == null || r[1] == null) continue;
                range.First = day(r[0]); range.Last = day(r[1]);
            }
            return range;
        }

        /// <summary>
        /// The answer of the trends. usageWhere and clientsWhere are " FROM access_usage WHERE ..." and " FROM access_client WHERE ..." with @d0 and @d1 for the
        /// days and the filters of the selection; mailFilter is " AND ..." for the servers of the selection on mail_stat_hour, or null when the selection cannot
        /// be counted in messages (a user). lastDay is the last day of the selection. rows(sql, d0, d1) runs a statement with the days @d0 and @d1.
        /// </summary>
        internal static Dictionary<string, object> Build(Func<string, string, string, IEnumerable<object[]>> rows, string usageWhere, string clientsWhere, string mailFilter, string lastDay, TimeZoneInfo zone)
        {
            int selectionLast = DayNumber(lastDay);
            var usage = Span(rows, "SELECT MIN(day), MAX(day) FROM access_usage;", v => DayNumber(UsageAdoption.S(v)));
            var client = Span(rows, "SELECT MIN(day), MAX(day) FROM access_client;", v => DayNumber(UsageAdoption.S(v)));
            var mail = new Range();
            string mailReason = null;
            if (mailFilter == null) mailReason = "Messages are not counted for one user.";
            else
            {
                long tables = 0, pending = 0;
                foreach (var r in rows("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('mail_stat_hour','mail_stat_dirty');", null, null)) tables = UsageAdoption.L(r[0]);
                if (tables == 2) foreach (var r in rows("SELECT EXISTS(SELECT 1 FROM mail_stat_dirty);", null, null)) pending = UsageAdoption.L(r[0]);
                if (tables != 2) mailReason = "The database has no hourly message statistics.";
                else if (pending != 0) mailReason = "The hourly message statistics are being computed.";
                else mail = Span(rows, "SELECT MIN(hour_ms), MAX(hour_ms) FROM mail_stat_hour;", v => DayNumber(TimeUtil.Day(Convert.ToInt64(v, CultureInfo.InvariantCulture), zone)));
            }
            if (!mail.Any && mailReason == null) mailReason = "No message is counted in the stored hourly statistics.";
            var ranges = new[] { usage, client, mail };
            foreach (var range in ranges) { if (selectionLast >= 0) range.Clip(selectionLast); if (!range.Any) { range.First = -1; range.Last = -1; } }
            var present = ranges.Where(x => x.Any).ToArray();
            if (selectionLast < 0 || present.Length == 0) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false } };

            int first = present.Min(x => x.First), last = present.Max(x => x.Last);
            int week0 = WeekNumber(first), week1 = WeekNumber(last);
            bool truncated = week1 - week0 + 1 > MaxWeeks;
            if (truncated) { week0 = week1 - MaxWeeks + 1; first = Math.Max(first, week0 * 7); }
            int n = week1 - week0 + 1;
            string d0 = DayText(first), d1 = DayText(last);

            var dayWeeks = new Dictionary<string, int>(StringComparer.Ordinal);
            Func<string, int> weekOf = day =>
            {
                int w;
                if (day == null) return -1;
                if (dayWeeks.TryGetValue(day, out w)) return w;
                int number = DayNumber(day);
                w = number < 0 ? -1 : WeekNumber(number) - week0;
                if (w < 0 || w >= n) w = -1;
                dayWeeks[day] = w;
                return w;
            };

            var c = new Counters(n);
            if (usage.Any) CountUsers(rows, c, UsageAdoption.IndexedBy(usageWhere, "access_usage", "ix_usage_user"), d0, d1, weekOf);
            if (usage.Any) CountRequests(rows, c, usageWhere, d0, d1, weekOf);
            if (client.Any) CountAuthentication(rows, c, UsageAdoption.IndexedBy(clientsWhere, "access_client", "ix_client_user"), d0, d1, weekOf);
            if (mail.Any) CountMessages(rows, c, mailFilter, d0, d1, zone, week0, n);

            var weeks = new List<object>(n);
            for (int i = 0; i < n; i++)
            {
                int start = (week0 + i) * 7, end = start + 6;
                bool partial = false;
                foreach (var range in present) if (start <= range.Last && end >= range.First && (start < range.First || end > range.Last)) partial = true;
                Func<Range, long[], object> value = (range, series) => range.Any && start <= range.Last && end >= range.First ? (object)series[i] : null;
                weeks.Add(new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "start", DayText(start) }, { "end", DayText(end) }, { "iso", IsoWeek(week0 + i) }, { "partial", partial },
                    { "days", usage.Any && start <= usage.Last && end >= usage.First ? (object)(long)c.Days[i] : null },
                    { "users", value(usage, c.Users) }, { "requests", value(usage, c.Requests) }, { "messages", value(mail, c.Messages) },
                    { "modern", value(client, c.Modern) }, { "legacy", value(client, c.Legacy) }, { "kerberos", value(client, c.Kerberos) },
                    { "ntlm", value(client, c.Windows) }, { "basic", value(client, c.Basic) }
                });
            }

            var servers = new List<object>();
            foreach (int k in Enumerable.Range(0, c.ServerNames.Count).OrderBy(k => c.ServerNames[k], StringComparer.OrdinalIgnoreCase).ThenBy(k => c.ServerNames[k], StringComparer.Ordinal))
            {
                var series = new List<object>(n);
                for (int i = 0; i < n; i++)
                {
                    int start = (week0 + i) * 7, end = start + 6;
                    series.Add(usage.Any && start <= usage.Last && end >= usage.First ? (object)c.ServerUsers[k][i] : null);
                }
                servers.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "name", c.ServerNames[k] }, { "users", series } });
            }

            Func<Range, object> span = range => range.Any ? new Dictionary<string, object>(StringComparer.Ordinal) { { "from", DayText(range.First) }, { "to", DayText(range.Last) } } : null;
            return new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "available", true },
                { "from", d0 }, { "to", d1 }, { "truncated", truncated },
                { "weeks", weeks },
                { "servers", servers },
                { "coverage", new Dictionary<string, object>(StringComparer.Ordinal) { { "usage", span(usage) }, { "client", span(client) }, { "mail", span(mail) }, { "mailReason", mailReason } } }
            };
        }

        static int ServerSlot(Counters c, string name, int weeks)
        {
            int slot;
            if (c.ServerIndex.TryGetValue(name, out slot))
            {
                if (string.CompareOrdinal(name, c.ServerNames[slot]) < 0 && slot != MaxServers) c.ServerNames[slot] = name;
                return slot;
            }
            if (c.ServerNames.Count >= MaxServers) { name = OtherServers; if (c.ServerIndex.TryGetValue(name, out slot)) return slot; }
            slot = c.ServerNames.Count;
            c.ServerIndex[name] = slot; c.ServerNames.Add(name); c.ServerUsers.Add(new long[weeks]);
            return slot;
        }

        /// <summary>Distinct users per week and per server, from the rows of the usage ordered by user: the weeks and servers of one user are held while its rows go by.</summary>
        static void CountUsers(Func<string, string, string, IEnumerable<object[]>> rows, Counters c, string from, string d0, string d1, Func<string, int> weekOf)
        {
            var weeks = new HashSet<int>();
            var pairs = new HashSet<long>();
            string current = null;
            Action release = () =>
            {
                foreach (int w in weeks) c.Users[w]++;
                foreach (long pair in pairs) c.ServerUsers[(int)(pair & 0xFFFF)][(int)(pair >> 16)]++;
                weeks.Clear(); pairs.Clear();
            };
            foreach (var r in rows("SELECT user, day, server" + from + " ORDER BY user, day;", d0, d1))
            {
                string user = UsageAdoption.S(r[0]) ?? "";
                if (current != null && !string.Equals(user, current, StringComparison.Ordinal)) release();
                current = user;
                int w = weekOf(UsageAdoption.S(r[1]));
                if (w < 0) continue;
                weeks.Add(w);
                pairs.Add(((long)w << 16) | (long)ServerSlot(c, UsageAdoption.S(r[2]) ?? "", c.Users.Length));
            }
            if (current != null) release();
        }

        /// <summary>Requests per week and the days of a week that have usage, from the usage grouped by day (the order of its key).</summary>
        static void CountRequests(Func<string, string, string, IEnumerable<object[]>> rows, Counters c, string from, string d0, string d1, Func<string, int> weekOf)
        {
            foreach (var r in rows("SELECT day, SUM(requests)" + from + " GROUP BY day ORDER BY day;", d0, d1))
            {
                int w = weekOf(UsageAdoption.S(r[0]));
                if (w < 0) continue;
                c.Requests[w] += UsageAdoption.L(r[1]);
                c.Days[w]++;
            }
        }

        /// <summary>
        /// Users on modern and on legacy authentication per week, with the rule of AuthenticationGroups and the bits of UsageAdoption: a user who used two types in
        /// a week is counted under each. The client rows come ordered by user; the weeks of one user (a bit set of what it used) are held while they go by.
        /// </summary>
        static void CountAuthentication(Func<string, string, string, IEnumerable<object[]>> rows, Counters c, string from, string d0, string d1, Func<string, int> weekOf)
        {
            var held = new Dictionary<int, int>();
            string current = null;
            Action release = () =>
            {
                foreach (var kv in held)
                {
                    int w = kv.Key, bits = kv.Value;
                    if ((bits & UsageAdoption.Modern) != 0) c.Modern[w]++;
                    if ((bits & (UsageAdoption.Kerberos | UsageAdoption.Windows | UsageAdoption.Basic)) != 0) c.Legacy[w]++;
                    if ((bits & UsageAdoption.Kerberos) != 0) c.Kerberos[w]++;
                    if ((bits & UsageAdoption.Windows) != 0) c.Windows[w]++;
                    if ((bits & UsageAdoption.Basic) != 0) c.Basic[w]++;
                }
                held.Clear();
            };
            foreach (var r in rows("SELECT user, day, auth_type" + from + " AND auth_type <> '' ORDER BY user, day;", d0, d1))
            {
                string user = UsageAdoption.S(r[0]) ?? "";
                if (current != null && !string.Equals(user, current, StringComparison.Ordinal)) release();
                current = user;
                int w = weekOf(UsageAdoption.S(r[1]));
                if (w < 0) continue;
                int bits;
                held.TryGetValue(w, out bits);
                held[w] = bits | UsageAdoption.Flag(AuthenticationGroups.Of(UsageAdoption.S(r[2])));
            }
            if (current != null) release();
        }

        /// <summary>Messages per week from the hourly statistics, in the order of their key; an hour is put in the day of the report time zone.</summary>
        static void CountMessages(Func<string, string, string, IEnumerable<object[]>> rows, Counters c, string filter, string d0, string d1, TimeZoneInfo zone, int week0, int n)
        {
            int first = DayNumber(d0), last = DayNumber(d1);
            long a = (first - EpochDay - 2) * 86400000L, b = (last - EpochDay + 3) * 86400000L;
            foreach (var r in rows("SELECT hour_ms, SUM(n) FROM mail_stat_hour WHERE hour_ms >= " + a.ToString(CultureInfo.InvariantCulture) + " AND hour_ms < " + b.ToString(CultureInfo.InvariantCulture) + filter + " GROUP BY hour_ms ORDER BY hour_ms;", d0, d1))
            {
                int number = DayNumber(TimeUtil.Day(UsageAdoption.L(r[0]), zone)), w = number < first || number > last ? -1 : WeekNumber(number) - week0;
                if (w >= 0 && w < n) c.Messages[w] += UsageAdoption.L(r[1]);
            }
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>
        /// The Usage view of the description (ext.views.usage), read with the filters of the report. Not for an Edge Transport report, which has no client
        /// access. A view that cannot be built is not available in the description and gives one warning; it never fails the report.
        /// </summary>
        static partial void ContributeViewUsage(ReportContext x)
        {
            var q = x.Request;
            if (q.Edge) return;
            try
            {
                var a = new Sql(); a.P["@d0"] = x.Day0; a.P["@d1"] = x.Day1;
                string usageWhere = " FROM access_usage WHERE day >= @d0 AND day <= @d1" + a.Users(q.Users, "user", "mailbox") + a.Servers(q.Servers, "server");
                string clientsWhere = " FROM access_client WHERE day >= @d0 AND day <= @d1" + a.Users(q.Users, "user") + ServerFilter(q.Servers, a.P, "','||COALESCE(servers,'')||','");
                var usage = UsageAdoption.Build(sql => Rows(x.Store, sql, a.P), usageWhere, clientsWhere);
                if (usage.ContainsKey("available") && true.Equals(usage["available"])) usage["servers"] = UsageAdoption.NotRead(ServerProfiles.FunctionsOrNone(sql => x.Store.Command(sql), q.EndMs), q.Servers);
                ViewsExt(x)["usage"] = usage;
            }
            catch (Exception error) when (!(error is OperationCanceledException))
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                ViewsExt(x)["usage"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The usage view of the report is not available (" + reason + ").");
            }
            try
            {
                var a = new Sql(); a.P["@d0"] = x.Day0; a.P["@d1"] = x.Day1;
                string usageWhere = " FROM access_usage WHERE day >= @d0 AND day <= @d1" + a.Users(q.Users, "user", "mailbox") + a.Servers(q.Servers, "server");
                string clientsWhere = " FROM access_client WHERE day >= @d0 AND day <= @d1" + a.Users(q.Users, "user") + ServerFilter(q.Servers, a.P, "','||COALESCE(servers,'')||','");
                string mailFilter = (q.Users ?? new string[0]).Any(u => !string.IsNullOrWhiteSpace(u)) ? null : a.Servers(q.Servers, "server");
                ViewsExt(x)["trends"] = UsageWeeks.Build((sql, d0, d1) => { a.P["@d0"] = d0; a.P["@d1"] = d1; return Rows(x.Store, sql, a.P); }, usageWhere, clientsWhere, mailFilter, x.Day1, q.Zone);
            }
            catch (Exception error) when (!(error is OperationCanceledException))
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                ViewsExt(x)["trends"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The usage trends of the report are not available (" + reason + ").");
            }
        }
    }

    internal sealed partial class ServeRead
    {
        /// <summary>The parameters of GET /api/views/usage: the selection.</summary>
        internal static readonly string[] ViewUsageParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/views/usage is admitted and timed as an aggregate: it reads every client row of its period.</summary>
        internal const bool ViewUsageAggregate = true;

        /// <summary>The tiles of the Usage view and the figures of Modern against legacy authentication, for the selection.</summary>
        internal object ViewUsage(ServeFilter f)
        {
            long from, to; string d0, d1;
            if (!DayWindow(f, out from, out to, out d0, out d1))
                return UsageAdoption.Build(sql => new object[0][], " FROM access_usage WHERE 0", " FROM access_client WHERE 0");
            var usage = UsageAdoption.Build(sql => Read(sql, f, d0, d1), " FROM access_usage WHERE day >= @d0 AND day <= @d1" + UsageFilter(f), ClientsWhere(f));
            usage["servers"] = UsageAdoption.NotRead(ServerProfiles.FunctionsOrNone(Command, f.To), f.Server == null ? null : new[] { f.Server });
            return usage;
        }

        /// <summary>The parameters of GET /api/usage/trends: the selection.</summary>
        internal static readonly string[] UsageTrendsParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/usage/trends is admitted and timed as an aggregate: it reads the daily tables over the whole retention.</summary>
        internal const bool UsageTrendsAggregate = true;

        /// <summary>
        /// The week by week trends of the Usage view, for the server and the user of the selection and for every stored day up to the end of its period (from is
        /// not the start of the trend). Read by UsageWeeks.Build, as the report description does.
        /// </summary>
        internal object UsageTrends(ServeFilter f)
        {
            long from, to; string d0, d1;
            if (!DayWindow(f, out from, out to, out d0, out d1)) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false } };
            return UsageWeeks.Build((sql, a, b) => Read(sql, f, a, b), " FROM access_usage WHERE day >= @d0 AND day <= @d1" + UsageFilter(f), ClientsWhere(f),
                f.User != null ? null : f.Server == null ? "" : " AND server=@s COLLATE NOCASE", d1, _options.Zone);
        }
    }
}
