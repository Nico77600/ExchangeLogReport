// =============================================================================
//  Exchange Log Report - engine, report and portal: client access view
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The figures of the Client access view: the tiles (failed and slow requests, sessions with failures, slow sessions), the client requests over time,
//  and one entry per protocol (requests, failures, users, average and slowest latency seen by the clients, the kind of authentication in use). The report
//  (ReportBuilder.ContributeViewClient, in the description as ext.views.client) and the portal (GET /api/views/client, route registered in
//  Engine.Serve.cs) share ClientAccessFigures.Compute: each one gives it the conditions of its own filters, so the figures are those of the lists the
//  tiles open.
//
//  What is read, and how it is bounded: five grouped passes over the daily tables of the period (access_usage twice, access_action, access_client), one
//  pass over the client sessions that overlap the period (index range of ix_session_time) that counts them per hour of their start, and the oldest
//  stored session. Every pass is an aggregate: what stays in memory is one entry per protocol, per authentication type, per day and per hour of the
//  period (at most 14 days of hours), whatever the number of rows read. The hours come from the sessions, which are kept for
//  Storage.DetailRetentionDays: a period that starts before the oldest stored session, or longer than 14 days, is drawn per day from the daily table.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The selection of one computation of the client access figures: the period and the conditions of the filters of the tables it reads.</summary>
    internal sealed class ClientAccessQuery
    {
        public long From, To;
        public TimeZoneInfo Zone = TimeZoneInfo.Utc;
        /// <summary>The first and last day of the period (yyyy-MM-dd, report time zone), as the daily tables hold them.</summary>
        public string FirstDay, LastDay;
        /// <summary>The tails " FROM access_usage WHERE ...", " FROM access_action WHERE ..." (null: not available for this selection), " FROM access_client WHERE ..." and " FROM client_session c WHERE ...".</summary>
        public string Usage, Actions, Clients, Sessions;
        /// <summary>Gives a command the parameters of the conditions above.</summary>
        public Action<SqliteCommand> Bind;
        public CancellationToken Cancel;
        /// <summary>The unresolved failures of the selection when the caller has them (the report: the servers dataset); null leaves the figure out.</summary>
        public long? Unresolved;
        /// <summary>Only these servers (any letter case); empty: every server. It decides which servers that are not read for client access the answer names.</summary>
        public string[] Servers = new string[0];
    }

    internal static class ClientAccessFigures
    {
        /// <summary>The hours of the chart come from sessions: a period longer than this is drawn per day.</summary>
        internal const long HourlySpanMs = 14L * 86400000L;
        /// <summary>The oldest stored session may start this long after the start of the period for the hours to cover it.</summary>
        internal const long CoverageToleranceMs = Store.HourMs;
        /// <summary>The texts of the figures that the anonymised export keeps as they are (see Anonymiser.BuildExtFields).</summary>
        internal static readonly string[] ExtVocabulary =
        {
            "views/client/chart/unit", "views/client/chart/zone", "views/client/protocols[]/protocol", "views/client/protocols[]/authentication"
        };

        sealed class Protocol
        {
            public string Name;
            public long Requests, Failed, Slow, Users, TotalMs, MaxMs;
            public bool Basic, Integrated, OAuth, Other;
        }

        static long L(object v) { return v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }
        static string T(object v) { return v == null ? null : Packed.Text(v); }

        static IEnumerable<object[]> Read(Func<string, SqliteCommand> command, ClientAccessQuery q, string sql)
        {
            using (var c = command(sql))
            {
                q.Bind(c);
                using (var r = c.ExecuteReader())
                {
                    long n = 0;
                    while (r.Read())
                    {
                        if ((++n & 255) == 0) q.Cancel.ThrowIfCancellationRequested();
                        var row = new object[r.FieldCount];
                        for (int i = 0; i < row.Length; i++) row[i] = r.IsDBNull(i) ? null : r.GetValue(i);
                        yield return row;
                    }
                }
            }
        }

        /// <summary>The hours of the zone are whole hours of UTC for the whole period (not a half-hour zone): the wall clock is then shown, UTC otherwise.</summary>
        static bool WholeHourZone(ClientAccessQuery q)
        {
            long step = Math.Max(Store.HourMs, ((q.To - q.From) / 64 / Store.HourMs + 1) * Store.HourMs);
            for (long t = q.From; t <= q.To + step; t += step)
                if (q.Zone.GetUtcOffset(DateTimeOffset.FromUnixTimeMilliseconds(t)).Ticks % TimeSpan.TicksPerHour != 0) return false;
            return q.Zone.BaseUtcOffset.Ticks % TimeSpan.TicksPerHour == 0;
        }

        internal static Dictionary<string, object> Compute(Func<string, SqliteCommand> command, ClientAccessQuery q)
        {
            var protocols = new Dictionary<string, Protocol>(StringComparer.OrdinalIgnoreCase);
            Func<string, Protocol> of = name =>
            {
                Protocol p;
                if (!protocols.TryGetValue(name, out p)) protocols[name] = p = new Protocol { Name = name };
                return p;
            };
            long requests = 0, failed = 0;
            foreach (var r in Read(command, q, "SELECT protocol, SUM(requests), SUM(client_errors+server_errors), COUNT(DISTINCT user), SUM(total_ms), MAX(max_ms)" + q.Usage + " GROUP BY protocol;"))
            {
                var p = of(T(r[0]) ?? "");
                p.Requests = L(r[1]); p.Failed = L(r[2]); p.Users = L(r[3]); p.TotalMs = L(r[4]); p.MaxMs = L(r[5]);
                requests += p.Requests; failed += p.Failed;
            }
            var perDay = new Dictionary<string, long>(StringComparer.Ordinal);
            foreach (var r in Read(command, q, "SELECT day, SUM(requests)" + q.Usage + " GROUP BY day;")) perDay[T(r[0])] = L(r[1]);

            long? slow = null;
            if (q.Actions != null)
            {
                slow = 0;
                foreach (var r in Read(command, q, "SELECT protocol, SUM(slow)" + q.Actions + " GROUP BY protocol;"))
                {
                    long n = L(r[1]);
                    slow += n;
                    Protocol p;
                    if (protocols.TryGetValue(T(r[0]) ?? "", out p)) p.Slow = n;
                }
            }

            foreach (var r in Read(command, q, "SELECT protocol, auth_type" + q.Clients + " GROUP BY protocol, auth_type;"))
            {
                Protocol p;
                if (!protocols.TryGetValue(T(r[0]) ?? "", out p)) continue;
                string mode = AuthMode.Of(T(r[1]) ?? "");
                if (AuthMode.IsBasic(mode)) p.Basic = true;
                else if (AuthMode.IsIntegrated(mode)) p.Integrated = true;
                else if (AuthMode.IsOAuth(mode)) p.OAuth = true;
                else if (mode != "Unknown" && mode != "Anonymous") p.Other = true;
            }

            var perHour = new Dictionary<long, long>();
            long sessions = 0, withFailures = 0, slowSessions = 0;
            string outcome = ReportBuilder.SessionOutcomeSql("c");
            foreach (var r in Read(command, q, "SELECT h, COUNT(*), SUM(r), SUM(o NOT IN('OK','OK (slow)')), SUM(o='OK (slow)') FROM (SELECT c.start_ms/3600000 AS h, c.requests AS r, " + outcome + " AS o" + q.Sessions + ") GROUP BY h;"))
            {
                sessions += L(r[1]); withFailures += L(r[3]); slowSessions += L(r[4]);
                perHour[L(r[0])] = L(r[2]);
            }
            long? oldest = null;
            foreach (var r in Read(command, q, "SELECT MIN(start_ms) FROM client_session;")) if (r[0] != null) oldest = L(r[0]);

            var tiles = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "requests", requests }, { "failedRequests", failed }, { "slowRequests", slow },
                { "sessions", sessions }, { "sessionsWithFailures", withFailures }, { "slowSessions", slowSessions }
            };
            if (q.Unresolved.HasValue) tiles["unresolved"] = q.Unresolved.Value;

            var list = new List<object>();
            foreach (var p in protocols.Values.OrderByDescending(x => x.Requests).ThenBy(x => x.Name, StringComparer.Ordinal))
            {
                string authentication = p.Basic ? "basic" : p.Integrated ? "legacy" : p.OAuth && !p.Other ? "modern" : null;
                list.Add(new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "protocol", p.Name }, { "requests", p.Requests }, { "failed", p.Failed }, { "slow", q.Actions == null ? null : (object)p.Slow }, { "users", p.Users },
                    { "averageMs", p.Requests > 0 ? (object)(p.TotalMs / p.Requests) : null }, { "maxMs", p.Requests > 0 ? (object)p.MaxMs : null }, { "authentication", authentication }
                });
            }

            var result = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "available", true },
                { "tiles", tiles },
                { "chart", Chart(q, perHour, perDay, oldest) },
                { "protocols", list },
                { "serverSide", new Dictionary<string, object>(StringComparer.Ordinal) { { "collected", CountersCollected(command, q) } } }
            };
            var off = NotCollected(command, q);
            if (off.Length > 0) result["notCollected"] = off;
            return result;
        }

        /// <summary>A performance counter is stored for a server of the selection in the period, in the hours that are kept or in the days they were rolled up into.</summary>
        static bool CountersCollected(Func<string, SqliteCommand> command, ClientAccessQuery q)
        {
            var wanted = (q.Servers ?? new string[0]).Where(x => !string.IsNullOrWhiteSpace(x)).ToArray();
            string servers = wanted.Length == 0 ? "" : " AND server COLLATE NOCASE IN (" + string.Join(",", wanted.Select((x, i) => "@cs" + i.ToString(CultureInfo.InvariantCulture))) + ")";
            foreach (var table in new[] { new { Name = "perf_stat_hour", Time = "hour_ms", Span = Store.HourMs }, new { Name = "perf_stat_day", Time = "day_ms", Span = 24 * Store.HourMs } })
            {
                using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='" + table.Name + "';")) if (L(c.ExecuteScalar()) == 0) continue;
                using (var c = command("SELECT EXISTS(SELECT 1 FROM " + table.Name + " WHERE " + table.Time + ">@ca AND " + table.Time + "<@cb" + servers + ");"))
                {
                    c.Parameters.AddWithValue("@ca", q.From - table.Span);
                    c.Parameters.AddWithValue("@cb", q.To);
                    for (int i = 0; i < wanted.Length; i++) c.Parameters.AddWithValue("@cs" + i.ToString(CultureInfo.InvariantCulture), wanted[i]);
                    if (L(c.ExecuteScalar()) != 0) return true;
                }
            }
            return false;
        }

        /// <summary>The servers of the selection that are not read for client access (server_profile, at the end of the period), by name; none when no server says so.</summary>
        static string[] NotCollected(Func<string, SqliteCommand> command, ClientAccessQuery q)
        {
            bool present;
            using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='server_profile';")) present = L(c.ExecuteScalar()) != 0;
            if (!present) return new string[0];
            var profile = ServerProfiles.Functions(command, q.To);
            var wanted = (q.Servers ?? new string[0]).Where(x => !string.IsNullOrWhiteSpace(x)).ToArray();
            return profile.Keys.Where(name => !ServerProfiles.Does(profile, name, "ClientAccess") && (wanted.Length == 0 || wanted.Any(x => string.Equals(x, name, StringComparison.OrdinalIgnoreCase))))
                .OrderBy(name => name, StringComparer.OrdinalIgnoreCase).ToArray();
        }

        /// <summary>The requests over time: per hour of session start when the stored sessions cover the whole period, else per day from the daily table.</summary>
        static Dictionary<string, object> Chart(ClientAccessQuery q, Dictionary<long, long> perHour, Dictionary<string, long> perDay, long? oldestSession)
        {
            bool hours = q.To - q.From <= HourlySpanMs && oldestSession.HasValue && oldestSession.Value - q.From <= CoverageToleranceMs;
            var rows = new List<object>();
            bool wall = WholeHourZone(q);
            if (hours)
            {
                for (long h = q.From / Store.HourMs; h * Store.HourMs < q.To; h++)
                {
                    long n; perHour.TryGetValue(h, out n);
                    long ms = h * Store.HourMs;
                    rows.Add(new object[] { wall ? TimeUtil.ToLocalSeconds(ms, q.Zone) : ms / 1000, n });
                }
            }
            else
            {
                var epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);
                DateTime day = DateTime.ParseExact(q.FirstDay, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal), last = DateTime.ParseExact(q.LastDay, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal);
                for (; day <= last; day = day.AddDays(1))
                {
                    long n; perDay.TryGetValue(day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture), out n);
                    rows.Add(new object[] { (long)(day - epoch).TotalSeconds, n });
                }
            }
            return new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "unit", hours ? "hour" : "day" }, { "zone", hours && !wall ? "UTC" : "report" }, { "rows", rows }
            };
        }
    }

    public static partial class ReportBuilder
    {
        static partial void ContributeViewClient(ReportContext x)
        {
            var q = x.Request;
            if (q.Edge) return;
            try
            {
                var a = new Sql(); a.P["@d0"] = x.Day0; a.P["@d1"] = x.Day1; a.P["@t0"] = q.StartMs; a.P["@t1"] = q.EndMs;
                bool users = q.Users.Any(u => !string.IsNullOrWhiteSpace(u));
                string au = a.Users(q.Users, "user", "mailbox"), days = " WHERE day >= @d0 AND day <= @d1";
                var query = new ClientAccessQuery
                {
                    From = q.StartMs, To = q.EndMs, Zone = q.Zone, FirstDay = x.Day0, LastDay = x.Day1, Servers = q.Servers,
                    Usage = " FROM access_usage" + days + au + a.Servers(q.Servers, "server"),
                    Actions = users ? null : " FROM access_action" + days + a.Servers(q.Servers, "server"),
                    Clients = " FROM access_client" + days + a.Users(q.Users, "user") + ServerFilter(q.Servers, a.P, "','||COALESCE(servers,'')||','"),
                    Sessions = " FROM client_session c WHERE c.end_ms >= @t0 AND c.start_ms < @t1" + a.Users(q.Users, "c.user", "c.mailbox") +
                        ServerFilter(q.Servers, a.P, "','||COALESCE(c.front_ends,'')||','||COALESCE(c.back_ends,'')||','"),
                    Bind = c => { foreach (var pair in a.P) c.Parameters.AddWithValue(pair.Key, pair.Value ?? DBNull.Value); },
                    Cancel = CancellationToken.None
                };
                int unresolved = Array.FindIndex(ServerColumns, c => c.StartsWith("Unresolved failures:", StringComparison.Ordinal));
                if (x.Result.ServerRows != null && unresolved >= 0) query.Unresolved = x.Result.ServerRows.Sum(r => r[unresolved] == null ? 0L : Convert.ToInt64(r[unresolved], CultureInfo.InvariantCulture));
                ViewsExt(x)["client"] = ClientAccessFigures.Compute(sql => x.Store.Command(sql), query);
            }
            catch (Exception error)
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                ViewsExt(x)["client"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The client access view of the report is not available (" + reason + ").");
            }
        }
    }

    internal sealed partial class ServeRead
    {
        /// <summary>The parameters of GET /api/views/client: the selection.</summary>
        internal static readonly string[] ViewClientParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/views/client is admitted and timed as an aggregate: it reads the daily tables and the client sessions of the period.</summary>
        internal const bool ViewClientAggregate = true;

        /// <summary>The tiles, the client requests over time and the protocols of the Client access view, for a selection of at most ModuleSelectionDays.</summary>
        internal object ViewClient(ServeFilter f)
        {
            LimitSelection(f);
            string d0 = TimeUtil.Day(f.From, _options.Zone), d1 = TimeUtil.Day(f.To - 1, _options.Zone);
            var query = new ClientAccessQuery
            {
                From = f.From, To = f.To, Zone = _options.Zone, FirstDay = d0, LastDay = d1, Servers = f.Server == null ? new string[0] : new[] { f.Server },
                Usage = " FROM access_usage WHERE day >= @d0 AND day <= @d1" + UsageFilter(f),
                Actions = f.User == null ? " FROM access_action WHERE day >= @d0 AND day <= @d1" + (f.Server == null ? "" : " AND server=@s COLLATE NOCASE") : null,
                Clients = ClientsWhere(f),
                Sessions = " FROM client_session c WHERE " + SessionWhere(f),
                Bind = c => { FilterParameters(c, f); c.Parameters.AddWithValue("@d0", d0); c.Parameters.AddWithValue("@d1", d1); },
                Cancel = _cancel
            };
            return ClientAccessFigures.Compute(sql => Command(sql), query);
        }
    }
}
