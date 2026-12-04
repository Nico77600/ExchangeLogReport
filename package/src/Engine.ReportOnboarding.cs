// =============================================================================
//  Exchange Log Report - engine, report onboarding data
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The data of the first-visit help of the report (ReportBuilder.ContributeOnboarding, declared in Engine.Report.cs, is implemented here):
//  the coverage of the sources over the period and the options of the panels. It is written to ext.onboarding of the report description. The
//  coverage is read by OnboardingData.CoverageOf from any reader of the store, so that the portal answers the same figures at GET /api/coverage
//  (Engine.ViewSummary.cs). The sentences of the summary are in Engine.ViewSummary.cs.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;

namespace ExchangeLogReport
{
    public static partial class ReportBuilder
    {
        static partial void ContributeOnboarding(ReportContext x)
        {
            // The strip is drawn by the page: a report without a page carries none.
            if (!x.Request.WriteHtml) return;
            x.Ext["onboarding"] = OnboardingData.Build(x);
        }
    }

    /// <summary>The coverage of a report and the options of its help panels, built from the datasets of the report and the files of the store.</summary>
    internal static class OnboardingData
    {
        /// <summary>The kinds of log file of each family of the coverage strip.</summary>
        internal static readonly string[] ClientAccessKinds = { "HttpProxy", "Iis", "MapiBackEnd", "EasBackEnd", "Imap4", "Pop3" };
        internal static readonly string[] MailKinds = { "SmtpReceive", "SmtpSend", "Tracking" };
        internal const string ClientAccess = "ClientAccess", Mail = "Mail";

        // Indexes of the columns of the servers dataset (ReportBuilder.ServerColumns).
        const int ServerName = 0;

        /// <summary>The first and last day of a period are whole days of the report time zone; a period longer than this has no per-day strip.</summary>
        internal const int MaxStripDays = 3660;

        /// <summary>A statement over the store: its text and its named parameters, the rows it returns.</summary>
        internal delegate IEnumerable<object[]> RowReader(string sql, Dictionary<string, object> parameters);

        /// <summary>The value of an option of the request when this engine has the field (the options of the panels are added to the request by the host), else the default.</summary>
        internal static T Option<T>(ReportRequest q, string name, T fallback)
        {
            if (q == null) return fallback;
            try
            {
                var field = typeof(ReportRequest).GetField(name, BindingFlags.Public | BindingFlags.Instance);
                object value = field != null ? field.GetValue(q) : null;
                if (value == null) { var property = typeof(ReportRequest).GetProperty(name, BindingFlags.Public | BindingFlags.Instance); value = property != null ? property.GetValue(q, null) : null; }
                return value is T ? (T)value : fallback;
            }
            catch (Exception) { return fallback; }
        }

        internal static Dictionary<string, object> Build(ReportBuilder.ReportContext x)
        {
            var q = x.Request;
            bool summaryOn = Option(q, "Summary", true);
            string howToRead = Option(q, "HowToRead", "FirstVisit");
            if (!string.Equals(howToRead, "Closed", StringComparison.OrdinalIgnoreCase) && !string.Equals(howToRead, "Off", StringComparison.OrdinalIgnoreCase)) howToRead = "FirstVisit";
            else howToRead = char.ToUpperInvariant(howToRead[0]) + howToRead.Substring(1).ToLowerInvariant();

            var names = (x.Result.ServerRows ?? new List<object[]>()).Select(r => Text(r[ServerName])).Where(n => n.Length > 0).ToList();
            var data = CoverageOf(new CoverageSelection
            {
                StartMs = q.StartMs, EndMs = q.EndMs, Day0 = x.Day0, Day1 = x.Day1, Zone = q.Zone ?? TimeZoneInfo.Utc, Edge = q.Edge, Servers = names, Local = x.Local,
                Rows = (sql, p) => ReportBuilder.OnboardingRows(x.Store, sql, p)
            });
            data["options"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "summary", summaryOn }, { "howToRead", howToRead } };

            // The days the details are kept, for the empty state of a list that the retention emptied.
            if (q.DetailCutoffMs > 0)
            {
                long days = (long)Math.Round((DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - q.DetailCutoffMs) / 86400000.0);
                if (days > 0) data["detailDays"] = days;
            }
            var patterns = Option<string[]>(q, "LongRunningPatterns", null);
            if (patterns != null && patterns.Length > 0) data["longRunningPatterns"] = patterns;
            return data;
        }

        // ------------------------------------------------------------------ coverage

        /// <summary>The selection of a coverage: the period, the servers and a reader of the store.</summary>
        internal sealed class CoverageSelection
        {
            public long StartMs, EndMs;
            /// <summary>The first and the last day of the period (yyyy-MM-dd, report time zone).</summary>
            public string Day0, Day1;
            public TimeZoneInfo Zone = TimeZoneInfo.Utc;
            public bool Edge;
            public List<string> Servers = new List<string>();
            /// <summary>The wall-clock seconds of a UTC time in the time zone of the report.</summary>
            public Func<long, object> Local;
            public RowReader Rows;
        }

        internal sealed class Coverage
        {
            public string Server, Family;
            /// <summary>What the server is read for, when it is not read for this family (client access or mail): the text of its functions; null otherwise.</summary>
            public string Functions;
            public long FirstMs, LastMs, Lines, Kept, Noise;
            public bool[] Days;
            public bool NoiseOnly { get { return Lines > 0 && Kept == 0; } }
            public Dictionary<string, object> ToJson(Func<long, object> local)
            {
                return new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "server", Server }, { "family", Family },
                    { "first", FirstMs > 0 ? local(FirstMs) : null }, { "last", LastMs > 0 ? local(LastMs) : null },
                    { "days", Days.Select(d => d ? 1 : 0).ToArray() },
                    { "lines", Lines }, { "kept", Kept }, { "noise", Noise }, { "noiseOnly", NoiseOnly }
                };
            }

            /// <summary>The entry with the functions of the server added when it is not read for the family.</summary>
            public Dictionary<string, object> ToJson(Func<long, object> local, bool withFunctions)
            {
                var json = ToJson(local);
                if (withFunctions && Functions != null) json["functions"] = Functions;
                return json;
            }
        }

        /// <summary>
        /// What the data covers: one entry per server and family of sources (client access, mail) with one flag per day of the period, the days without any
        /// data, the first and the last line read, and the counters that start at an upgrade when the period reaches back before it.
        /// </summary>
        internal static Dictionary<string, object> CoverageOf(CoverageSelection s)
        {
            DateTime first = DayOf(s.Day0), last = DayOf(s.Day1);
            int periodDays = Math.Max(1, (last - first).Days + 1);
            var coverage = ReadCoverage(s, first, periodDays);
            var anyDay = new bool[periodDays];
            foreach (var c in coverage) for (int i = 0; i < periodDays; i++) if (c.Days[i]) anyDay[i] = true;
            int withData = anyDay.Count(d => d);

            var data = new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "available", true },
                { "periodDays", periodDays },
                { "daysWithoutData", periodDays - withData },
                { "firstDay", s.Day0 },
                { "lastDay", s.Day1 },
                { "coverage", coverage.Select(c => c.ToJson(s.Local, true)).ToArray() }
            };
            var firstLine = coverage.Where(c => c.FirstMs > 0).OrderBy(c => c.FirstMs).ThenBy(c => c.Server, StringComparer.OrdinalIgnoreCase).FirstOrDefault();
            var lastLine = coverage.Where(c => c.LastMs > 0).OrderByDescending(c => c.LastMs).ThenBy(c => c.Server, StringComparer.OrdinalIgnoreCase).FirstOrDefault();
            if (firstLine != null) data["firstLine"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "time", s.Local(firstLine.FirstMs) }, { "server", firstLine.Server }, { "family", firstLine.Family } };
            if (lastLine != null) data["lastLine"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "time", s.Local(lastLine.LastMs) }, { "server", lastLine.Server }, { "family", lastLine.Family } };

            // History of the counters that start at an upgrade: worth a note only when the period reaches back before it.
            var since = new List<object>();
            foreach (var pair in new[] { Tuple.Create("connections", Store.SmtpConnectionsSinceKey), Tuple.Create("tlsDetail", Store.TlsDetailSinceKey), Tuple.Create("customData", Store.CustomDataSinceKey) })
            {
                long ms = MetadataMs(s, pair.Item2);
                if (ms > s.StartMs) since.Add(new Dictionary<string, object>(StringComparer.Ordinal) { { "id", pair.Item1 }, { "time", s.Local(ms) } });
            }
            data["since"] = since.ToArray();
            return data;
        }

        /// <summary>One entry per server and family of sources (client access, mail): the files of the store that overlap the period, clamped to it, per day.</summary>
        static List<Coverage> ReadCoverage(CoverageSelection s, DateTime firstDay, int periodDays)
        {
            var byKey = new Dictionary<string, Coverage>(StringComparer.OrdinalIgnoreCase);
            var order = new List<Coverage>();
            foreach (var server in s.Servers)
                foreach (var family in s.Edge ? new[] { Mail } : new[] { ClientAccess, Mail })
                {
                    var c = new Coverage { Server = server, Family = family, Days = new bool[periodDays] };
                    byKey[server + "|" + family] = c; order.Add(c);
                }
            if (!s.Edge)
            {
                var profile = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                try { foreach (var r in s.Rows(ServerProfiles.FunctionsSql, new Dictionary<string, object> { { "@to", s.EndMs } })) profile[Text(r[0])] = Text(r[1]); }
                catch (Exception error) when (!(error is OperationCanceledException)) { }
                foreach (var c in order)
                    if (!ServerProfiles.Does(profile, c.Server, c.Family == ClientAccess ? "ClientAccess" : "Transport")) c.Functions = profile[c.Server];
            }
            var kinds = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var k in ClientAccessKinds) kinds[k] = ClientAccess;
            foreach (var k in MailKinds) kinds[k] = Mail;
            var p = new Dictionary<string, object> { { "@t0", s.StartMs }, { "@t1", s.EndMs } };
            string sql = "SELECT server, kind, first_ms, last_ms, lines, kept, noise FROM source_file WHERE kind IN (" +
                string.Join(",", kinds.Keys.Select(k => "'" + k + "'")) + ") AND COALESCE(first_ms,0) > 0 AND COALESCE(last_ms,0) >= @t0 AND first_ms < @t1;";
            foreach (var r in s.Rows(sql, p))
            {
                string family; Coverage c;
                if (!kinds.TryGetValue(Text(r[1]), out family) || !byKey.TryGetValue(Text(r[0]) + "|" + family, out c)) continue;
                long start = Math.Max(Convert.ToInt64(r[2], CultureInfo.InvariantCulture), s.StartMs), end = Math.Min(Convert.ToInt64(r[3], CultureInfo.InvariantCulture), s.EndMs - 1);
                if (end < start) continue;
                if (c.FirstMs == 0 || start < c.FirstMs) c.FirstMs = start;
                if (end > c.LastMs) c.LastMs = end;
                c.Lines += Number(r[4]); c.Kept += Number(r[5]); c.Noise += Number(r[6]);
                int from = Math.Max(0, (TimeUtil.ToLocal(start, s.Zone).Date - firstDay).Days), to = Math.Min(periodDays - 1, (TimeUtil.ToLocal(end, s.Zone).Date - firstDay).Days);
                for (int i = from; i <= to; i++) c.Days[i] = true;
            }
            return order;
        }

        static long MetadataMs(CoverageSelection s, string key)
        {
            foreach (var r in s.Rows("SELECT value FROM metadata WHERE key=@k;", new Dictionary<string, object> { { "@k", key } }))
            {
                long ms;
                if (long.TryParse(Text(r[0]), NumberStyles.Integer, CultureInfo.InvariantCulture, out ms)) return ms;
            }
            return 0;
        }

        // ------------------------------------------------------------------ small helpers

        static string Text(object v)
        {
            if (v == null) return "";
            return Convert.ToString(v, CultureInfo.InvariantCulture) ?? "";
        }

        static long Number(object v)
        {
            if (v == null) return 0;
            try { return Convert.ToInt64(v, CultureInfo.InvariantCulture); } catch (Exception) { return 0; }
        }

        static DateTime DayOf(string day)
        {
            DateTime d;
            return DateTime.TryParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out d) ? d.Date : DateTime.UtcNow.Date;
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>The rows of a statement over the store of the report (the reader of the report builder).</summary>
        internal static IEnumerable<object[]> OnboardingRows(Store store, string sql, Dictionary<string, object> parameters) { return Rows(store, sql, parameters); }
    }
}
