// =============================================================================
//  Exchange Log Report - engine, portal: devices
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The timeline of an account in the portal: GET /api/users/{id}/timeline (route registered in Engine.Serve.cs). The sessions of the account
//  are read from client_session through ix_session_user, one pass, and given to the page as spans (start, end, failures, session ID) per
//  device; above DeviceTimelines.SpansPerAccount spans the answer is one cell per device and hour. The cards of the same account come with the
//  detail of the user (Engine.ServeUsage.cs), from the same rows as the report.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace ExchangeLogReport
{
    internal sealed partial class ServeRead
    {
        /// <summary>The most sessions of one account the timeline reads; beyond it the answer says it is capped.</summary>
        internal const int TimelineSessionLimit = 250000;

        /// <summary>
        /// The where clause of the sessions of one account (@eu) within the selection: the index range of the session list, the order window and
        /// the server filter. The statements that use it name ix_session_user.
        /// </summary>
        internal static string AccountSessionWhere(ServeFilter f)
        {
            return "c.user=@eu AND c.start_ms<@t AND c.start_ms>=@sf AND c.end_ms>=@f" + OrderWindow(f, "c.start_ms") +
                (f.Server == null ? "" : " AND (instr(','||lower(COALESCE(c.front_ends,''))||',',','||lower(@s)||',')>0 OR instr(','||lower(COALESCE(c.back_ends,''))||',',','||lower(@s)||',')>0)");
        }

        /// <summary>The timeline of the account whose id is key over the selection; a null key asks for the summary the report description carries.</summary>
        internal object UserTimeline(string key, ServeFilter f)
        {
            if (key == null)
                return new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "available", true }, { "timeline", true }, { "spansPerAccount", DeviceTimelines.SpansPerAccount }, { "sessionLimit", TimelineSessionLimit }, { "maxDays", ModuleSelectionDays }
                };
            string user = UserName(key);
            var timelines = new DeviceTimelines();
            var identities = new Dictionary<string, string>(StringComparer.Ordinal);
            long read = 0;
            bool capped = false;
            string sql = "SELECT c.id,c.start_ms,c.end_ms,c.protocol,c.client_ip,c.user_agent,c.device_id,c.device_type,c.software," + ReportBuilder.SessionFailuresSql("c") +
                " FROM client_session c INDEXED BY ix_session_user WHERE " + AccountSessionWhere(f) + " ORDER BY c.start_ms,c.id LIMIT " + (TimelineSessionLimit + 1).ToString(CultureInfo.InvariantCulture) + ";";
            using (var c = FilterCommand(sql, f))
            {
                c.Parameters.AddWithValue("@eu", user);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        _cancel.ThrowIfCancellationRequested();
                        if (++read > TimelineSessionLimit) { capped = true; break; }
                        Func<int, string> text = i => r.IsDBNull(i) ? null : Text(r.GetValue(i));
                        string protocol = text(3), address = text(4), agent = text(5), device = text(6), type = text(7), software = text(8);
                        string memo = protocol + "\u0001" + address + "\u0001" + agent + "\u0001" + device, id;
                        if (!identities.TryGetValue(memo, out id))
                        {
                            if (identities.Count >= 20000) identities.Clear();
                            identities[memo] = id = DeviceRules.Compute(user, protocol, address, agent, device, type, software).Id;
                        }
                        timelines.Add(user, id, r.GetInt64(1) / 1000, Math.Max(r.GetInt64(1), r.GetInt64(2)) / 1000, r.GetInt64(9), r.GetInt64(0), read - 1);
                    }
            }
            var rows = timelines.Cell(user, null) ?? new List<object[]>();
            bool buckets = rows.Any(x => (string)x[1] == "b");
            var devices = rows.Select(x => buckets ? (object)new Dictionary<string, object>(StringComparer.Ordinal) { { "id", x[0] }, { "buckets", x[2] } } :
                new Dictionary<string, object>(StringComparer.Ordinal) { { "id", x[0] }, { "spans", ((object[])x[2]).Select(s => ((object[])s).Take(4).ToArray()).ToArray() } }).ToArray();
            return new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "from", Math.Max(f.From, f.OrderFrom ?? f.From) / 1000 }, { "to", Math.Min(f.To, f.OrderTo ?? f.To) / 1000 },
                { "mode", buckets ? "buckets" : "spans" }, { "capped", capped }, { "zone", IanaZone(_options.Zone) }, { "devices", devices }
            };
        }

        /// <summary>
        /// Gives the cards of an account the sessions of the selection: how many sessions each device had and how many had failures. The sessions
        /// are counted by the fields that decide the identity, so a row is a handful of devices at most.
        /// </summary>
        internal void CountAccountSessions(string user, ServeFilter f, AccountDevices account)
        {
            string sql = "SELECT c.protocol,c.client_ip,c.user_agent,c.device_id,c.device_type,c.software,COUNT(*),SUM(CASE WHEN " + ReportBuilder.SessionFailuresSql("c") + ">0 THEN 1 ELSE 0 END)" +
                " FROM client_session c INDEXED BY ix_session_user WHERE " + AccountSessionWhere(f) + " GROUP BY c.protocol,c.client_ip,c.user_agent,c.device_id,c.device_type,c.software;";
            using (var c = FilterCommand(sql, f))
            {
                c.Parameters.AddWithValue("@eu", user);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        _cancel.ThrowIfCancellationRequested();
                        Func<int, string> text = i => r.IsDBNull(i) ? null : Text(r.GetValue(i));
                        var card = account.Card(DeviceRules.Compute(user, text(0), text(1), text(2), text(3), text(4), text(5)));
                        card.HasSessions = true; card.Sessions += r.GetInt64(6); card.FailedSessions += r.GetInt64(7);
                    }
            }
        }
    }
}
