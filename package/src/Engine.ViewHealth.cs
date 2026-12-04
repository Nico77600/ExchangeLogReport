// =============================================================================
//  Exchange Log Report - engine, report and portal: health view
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The Health view: GET /api/views/health, /api/health/hours, /api/health/counters and /api/health/databases (routes registered in Engine.Serve.cs).
//  The report carries the same answers as ext.views.health, healthHours, healthCounters and databases (ReportBuilder.ContributeViewHealth, declared in
//  Engine.Report.cs, implemented here); the portal and the report call the same builders, so they give the same figures for the same period.
//    overview   which servers have counters, the tiles, the hours over a threshold of each server for each day (the door figure of the header)
//    hours      one character an hour for each server over the last 31 days of the period, the hours over a threshold with their counters and minutes
//    counters   one row for each server and counter: average, worst hour, hours over the threshold, state; the portal gives the curve of one counter
//    databases  the size and the free space (below), and the latency of the databases that the counters kept
//  The role of a server is the one of its profile (server_profile), or the one a report names (ReportRequest.EdgeServers). A selection of Edge Transport servers only has the overview of
//  the Edge role: the tiles of the processor, the committed memory, the disk writes (each at its worst hour, by the figure its threshold judges) and the volume of the queue database that has
//  the least free space, the counters of the Edge role in its list, and no databases; its servers carry role "Edge" in each answer. A selection of both roles keeps the overview of the Mailbox role.
//  The counters come from perf_stat_hour (every stored hour) and perf_stat_day (the days that were rolled up when their hours went); a server and an hour with
//  no sample have no state and are never counted as zero. A report keeps one figure a day for each counter and the minutes of the hours over a threshold only.
//  MeasuredPressure gives the Mail flow and Queues views the back pressure that the counters measured, for a server of any role (the estimate from the logs stays for a server and an
//  hour that have no counter).
//
//  The databases are built from the sizes the collection reads (database_size_day, one row for each database and day), without any performance counter:
//  DatabaseSizes.Build gives, for each database, its last size, the space of the volume of its file and of its logs, the growth for a week, an estimate of the
//  time left before its volume is full, and whether the free space is under the threshold (Report.DatabaseLowFreeSpacePercent). The report carries the
//  answer as ext.views.databases and the portal answers GET /api/health/databases with the same object.
//    Growth: the least-squares line through the daily sizes of the last WindowDays days that end at the last reading, which needs at least MinDays daily
//            readings (so it spans at least MinDays - 1 days); never given with fewer.
//    Time left: the free space of the volume divided by the growth of the volume for a day, "more than a year" above 365 days. The growth of the volume is the
//            sum of the growth of the databases of the same server whose last reading carries the same volume key (the serial number the server gives the volume,
//            read once for the run; no path is stored), or, for a reading that has no key, the same total and the same free space of the volume: a database counts with
//            the databases that were read on its volume, and with itself alone when nothing else was read with the same key or figures. The other files of the volume, and the databases that have not enough readings, are not counted: it
//            is an estimate and the page says so. Not given when the last reading is more than StaleDays before the end of the period, when the volume does not
//            grow, or when the space of its volume was not read.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    public sealed partial class ReportRequest
    {
        /// <summary>Report.DatabaseLowFreeSpacePercent: the free space of the volume of a database, in percent of the volume, under which the database is marked (1 to 90, 15 by default).</summary>
        public int DatabaseLowFreeSpacePercent = 15;
    }

    /// <summary>The selection and the threshold of one answer of the databases of the Health view.</summary>
    internal sealed class DatabaseQuery
    {
        internal long From, To;
        /// <summary>Only these servers (any letter case); empty: every server of the data.</summary>
        internal string[] Servers = new string[0];
        internal int LowFreeSpacePercent = 15;
        /// <summary>The wall-clock seconds of a UTC time in the time zone of the report; null: the latency of the databases is not read.</summary>
        internal Func<long, long> LocalSeconds;
        internal Func<string, SqliteCommand> Command;
    }

    /// <summary>The size, the growth and the free space of the databases of the servers, from the daily readings of the collection.</summary>
    internal static class DatabaseSizes
    {
        /// <summary>Daily readings (of different days) needed before a growth is given.</summary>
        internal const int MinDays = 7;
        /// <summary>Days before the last reading whose readings give the growth, the last included.</summary>
        internal const int WindowDays = 28;
        /// <summary>Days before the end of the period of the readings that the answer carries for the curve of a database (one point a day).</summary>
        internal const int SeriesDays = 60;
        /// <summary>A last reading older than this many days before the end of the period gives no estimate of the time left.</summary>
        internal const int StaleDays = 3;
        /// <summary>The time left is "more than a year" above this many days.</summary>
        internal const int YearDays = 365;
        internal const long DayMs = 86400000L;

        internal static long FloorDay(long ms) { return ms - ((ms % DayMs + DayMs) % DayMs); }

        static object Num(double value) { return double.IsNaN(value) || double.IsInfinity(value) ? null : (object)Math.Round(value, 1, MidpointRounding.AwayFromZero); }

        /// <summary>The slope, in bytes a day, of the least-squares line through the readings (day, bytes); readings are in days since the first of them.</summary>
        internal static double Slope(IList<KeyValuePair<long, long>> readings)
        {
            double n = readings.Count, sx = 0, sy = 0, sxx = 0, sxy = 0;
            long origin = readings[0].Key;
            foreach (var r in readings)
            {
                double x = (r.Key - origin) / (double)DayMs, y = r.Value;
                sx += x; sy += y; sxx += x * x; sxy += x * y;
            }
            double denominator = n * sxx - sx * sx;
            return denominator <= 0 ? 0 : (n * sxy - sx * sy) / denominator;
        }

        sealed class Reading { public long Day, Bytes; public long? Free, Total, LogFree, LogTotal, Key; }

        /// <summary>What the readings of one database say before its volume is looked at: its last reading, its growth and whether it is given.</summary>
        sealed class Trend
        {
            public Group Group; public Reading End; public int Count; public bool Enough, Stale; public double Slope;
            /// <summary>The same server and the same volume key at the last reading, or the same total and the same free space for a reading without a key: the volume of a database. Null when the space was not read.</summary>
            public string Volume
            {
                get
                {
                    if (!End.Free.HasValue || !End.Total.HasValue || End.Total.Value <= 0) return null;
                    if (End.Key.HasValue) return Group.Server.ToUpperInvariant() + "|key|" + End.Key.Value.ToString(CultureInfo.InvariantCulture);
                    return Group.Server.ToUpperInvariant() + "|" + End.Total.Value.ToString(CultureInfo.InvariantCulture) + "|" + End.Free.Value.ToString(CultureInfo.InvariantCulture);
                }
            }
        }

        sealed class Group
        {
            public string Server, Database;
            public readonly List<Reading> Readings = new List<Reading>();
        }

        static long? NullableLong(SqliteDataReader r, int i) { return r.IsDBNull(i) ? (long?)null : r.GetInt64(i); }

        public static Dictionary<string, object> Build(DatabaseQuery q)
        {
            long last = FloorDay(Math.Max(q.From, q.To - 1)), first = last - (SeriesDays - 1) * DayMs;
            var groups = new List<Group>();
            using (var c = q.Command("SELECT day_ms,server,database,bytes,volume_free,volume_total,log_volume_free,log_volume_total,volume_key FROM database_size_day WHERE day_ms>=@a AND day_ms<=@b ORDER BY server COLLATE NOCASE, database COLLATE NOCASE, day_ms;"))
            {
                c.Parameters.AddWithValue("@a", first); c.Parameters.AddWithValue("@b", last);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        string server = r.GetString(1), database = r.GetString(2);
                        if (q.Servers != null && q.Servers.Length > 0 && !q.Servers.Contains(server, StringComparer.OrdinalIgnoreCase)) continue;
                        var tail = groups.Count == 0 ? null : groups[groups.Count - 1];
                        if (tail == null || !string.Equals(tail.Server, server, StringComparison.OrdinalIgnoreCase) || !string.Equals(tail.Database, database, StringComparison.OrdinalIgnoreCase))
                        {
                            tail = new Group { Server = server, Database = database };
                            groups.Add(tail);
                        }
                        tail.Readings.Add(new Reading { Day = r.GetInt64(0), Bytes = r.GetInt64(3), Free = NullableLong(r, 4), Total = NullableLong(r, 5), LogFree = NullableLong(r, 6), LogTotal = NullableLong(r, 7), Key = NullableLong(r, 8) });
                    }
            }
            object since = null;
            using (var c = q.Command("SELECT MIN(day_ms) FROM database_size_day;"))
            {
                object min = c.ExecuteScalar();
                if (min != null && !(min is DBNull)) since = Convert.ToInt64(min, CultureInfo.InvariantCulture) / 1000;
            }
            var trends = groups.Select(g => Measure(g, last)).ToList();
            // The growth of a volume: the databases that are given a growth and are not stale, by volume.
            var volumes = new Dictionary<string, List<Trend>>(StringComparer.Ordinal);
            foreach (var t in trends)
            {
                string volume = t.Volume;
                if (volume == null || !t.Enough || t.Stale) continue;
                List<Trend> members;
                if (!volumes.TryGetValue(volume, out members)) { members = new List<Trend>(); volumes[volume] = members; }
                members.Add(t);
            }
            var databases = trends.Select(t => Describe(t, t.Volume != null && t.Enough && !t.Stale ? volumes[t.Volume] : null, q.LowFreeSpacePercent)).ToList();
            // The least free space first: a database whose volume was not read comes last.
            databases = databases.OrderBy(d => d["freePercent"] == null ? 1 : 0).ThenBy(d => d["freePercent"] == null ? 0 : Convert.ToDouble(d["freePercent"], CultureInfo.InvariantCulture))
                .ThenBy(d => (string)d["server"], StringComparer.OrdinalIgnoreCase).ThenBy(d => (string)d["database"], StringComparer.OrdinalIgnoreCase).ToList();
            var answer = new Dictionary<string, object>(StringComparer.Ordinal) {
                { "available", true }, { "lowFreeSpacePercent", q.LowFreeSpacePercent }, { "minDays", MinDays }, { "windowDays", WindowDays }, { "since", since },
                { "databases", databases.Select(d => (object)d).ToArray() } };
            var latency = DatabaseLatency.Read(q);
            if (latency != null) answer["latency"] = latency;
            return answer;
        }

        static Trend Measure(Group g, long lastDay)
        {
            var end = g.Readings[g.Readings.Count - 1];
            var window = g.Readings.Where(r => r.Day > end.Day - WindowDays * DayMs).Select(r => new KeyValuePair<long, long>(r.Day, r.Bytes)).ToList();
            bool enough = window.Count >= MinDays;
            return new Trend { Group = g, End = end, Count = window.Count, Enough = enough, Stale = end.Day < lastDay - StaleDays * DayMs, Slope = enough ? Slope(window) : 0 };
        }

        /// <summary>The answer for one database. Volume: the databases counted with it on its volume (itself included), or null when it is not given a growth.</summary>
        static Dictionary<string, object> Describe(Trend trend, List<Trend> volume, int threshold)
        {
            var readings = trend.Group.Readings;
            var end = trend.End;
            double? percent = end.Total.HasValue && end.Total.Value > 0 && end.Free.HasValue ? Math.Round(100.0 * end.Free.Value / end.Total.Value, 1, MidpointRounding.AwayFromZero) : (double?)null;
            bool enough = trend.Enough;
            double slope = trend.Slope;
            double volumeSlope = volume == null ? slope : volume.Sum(m => m.Slope);
            string projection; object daysLeft = null;
            if (!enough) projection = "NotEnough";
            else if (trend.Stale) projection = "Stale";
            else if (volumeSlope <= 0) projection = "NotGrowing";
            else if (!end.Free.HasValue) projection = "NoVolume";
            else
            {
                double days = end.Free.Value / volumeSlope;
                if (days > YearDays) projection = "OverYear";
                else { projection = "Days"; daysLeft = (long)Math.Max(1, Math.Round(days, MidpointRounding.AwayFromZero)); }
            }
            // One point a day, from the first reading of the series to the last: a day without a reading is a gap.
            long start = readings[0].Day;
            int length = (int)((end.Day - start) / DayMs) + 1;
            var size = new object[length]; var room = new object[length];
            foreach (var r in readings) { int i = (int)((r.Day - start) / DayMs); size[i] = r.Bytes; room[i] = r.Free.HasValue ? (object)r.Free.Value : null; }
            bool counted = enough && !trend.Stale;
            return new Dictionary<string, object>(StringComparer.Ordinal) {
                { "server", trend.Group.Server }, { "database", trend.Group.Database }, { "day", end.Day / 1000 }, { "bytes", end.Bytes }, { "free", end.Free }, { "total", end.Total },
                { "logFree", end.LogFree }, { "logTotal", end.LogTotal }, { "freePercent", percent }, { "low", percent.HasValue && percent.Value < threshold },
                { "readings", trend.Count }, { "growthPerWeek", enough ? Num(slope * 7) : null }, { "volumeGrowthPerWeek", counted ? Num(volumeSlope * 7) : null },
                { "volumeDatabases", counted ? (object)(volume == null ? 1 : volume.Count) : null }, { "projection", projection }, { "daysLeft", daysLeft },
                { "seriesStart", start / 1000 }, { "size", size }, { "room", room } };
        }
    }

    /// <summary>
    /// What the collection recognised of the planned counters of a server, in one sentence, from the two lines it stores for the server: the gap (the planned counters that have no column
    /// and the ones whose names no table of the language of the server translates, each with its objects) and the basis (how the header was read). Null when neither says anything.
    /// </summary>
    internal static class CounterRecognition
    {
        static readonly Regex NoColumn = new Regex(@"(\d+) of (\d+) planned counters have no column \(([^)]*)\)", RegexOptions.CultureInvariant);
        static readonly Regex NotRecognised = new Regex(@"(\d+) of (\d+) planned counters are not recognised in this server's language \(([^)]*)\)", RegexOptions.CultureInvariant);
        static readonly Regex Header = new Regex(@"^header read with ([^;]*)", RegexOptions.CultureInvariant);

        internal static string Text(string gap, string basis)
        {
            var parts = new List<string>();
            var absent = string.IsNullOrEmpty(gap) ? null : NoColumn.Match(gap);
            var foreign = string.IsNullOrEmpty(gap) ? null : NotRecognised.Match(gap);
            bool a = absent != null && absent.Success, f = foreign != null && foreign.Success;
            if (a || f)
            {
                long planned = long.Parse((a ? absent : foreign).Groups[2].Value, CultureInfo.InvariantCulture);
                long missing = (a ? long.Parse(absent.Groups[1].Value, CultureInfo.InvariantCulture) : 0) + (f ? long.Parse(foreign.Groups[1].Value, CultureInfo.InvariantCulture) : 0);
                parts.Add(Math.Max(0, planned - missing).ToString(CultureInfo.InvariantCulture) + " of " + planned.ToString(CultureInfo.InvariantCulture) + " planned counters recognised");
                if (a) parts.Add(absent.Groups[3].Value + " absent");
                if (f) parts.Add(foreign.Groups[3].Value + " not recognised in this server's language");
            }
            else if (!string.IsNullOrEmpty(basis) || !string.IsNullOrEmpty(gap)) parts.Add("every planned counter recognised");
            else return null;
            string text = string.Join("; ", parts);
            var header = string.IsNullOrEmpty(basis) ? null : Header.Match(basis);
            if (header != null && header.Success) text += ". Header read with " + header.Groups[1].Value.Trim();
            return text;
        }
    }

    /// <summary>The families of the counters of the Health view: a grouping of the catalogue for the people who read it, never a list of counters of its own.</summary>
    internal static class HealthFamilies
    {
        internal static readonly string[] Names = { "Transport", "Machine", "Client access", "Databases", "Directory and sign-in", "DAG" };
        internal static int Of(int id) { return id <= 13 ? 0 : id <= 21 ? 1 : id <= 36 ? 2 : id <= 40 ? 3 : id <= 44 ? 4 : 5; }
    }

    /// <summary>The selection of one read of the counters of the Health view.</summary>
    internal sealed class HealthQuery
    {
        internal long From, To;
        /// <summary>Only these servers (any letter case); empty: every server of the data.</summary>
        internal string[] Servers = new string[0];
        /// <summary>Servers to list even when no counter was stored for them.</summary>
        internal string[] Known = new string[0];
        /// <summary>Servers that are Edge Transport servers, besides the ones the profile of the servers says are (a report knows them by its configuration).</summary>
        internal string[] EdgeServers = new string[0];
        /// <summary>The wall-clock seconds of a UTC time in the time zone of the report.</summary>
        internal Func<long, long> LocalSeconds;
        internal Func<string, SqliteCommand> Command;
        internal CancellationToken Cancel;
        /// <summary>Keep one figure a day for each counter (the curves of a report).</summary>
        internal bool WantDaily;
    }

    /// <summary>What the period holds for one counter of one server.</summary>
    internal sealed class HealthCounterAcc
    {
        internal long N, MaxAt, HoursOver, HoursNear, DaysOver;
        internal double Sum, Min = double.MaxValue, Max = double.MinValue;
        /// <summary>The worst figure judged against the threshold over the hours and the days that were added (the highest for Over, the lowest for Under); NaN when none was.</summary>
        internal double Judged = double.NaN;
        /// <summary>The hour (or the day) of Judged.</summary>
        internal long JudgedAt;

        /// <summary>Adds the figure of an hour or of a day that has a threshold.</summary>
        internal void Judge(CounterDef def, double figure, long at)
        {
            if (double.IsNaN(Judged) || (def.Direction == ThresholdDirection.Under ? figure < Judged : figure > Judged)) { Judged = figure; JudgedAt = at; }
        }
        /// <summary>Local day (seconds) to samples, sum and highest value.</summary>
        internal SortedDictionary<long, double[]> Daily;

        internal void Add(long n, double sum, double min, double max, long at)
        {
            N += n; Sum += sum;
            if (min < Min) Min = min;
            if (max > Max) { Max = max; MaxAt = at; }
        }
    }

    /// <summary>An hour of a server over a threshold.</summary>
    internal sealed class HealthIncident
    {
        internal long HourMs;
        internal double Ratio, WorstValue;
        internal int WorstCounter;
        /// <summary>Counter, hourly average and hourly maximum of the counters that have a threshold.</summary>
        internal List<double[]> Counters;
    }

    internal sealed class HealthServer
    {
        internal string Name;
        internal bool Any;
        internal long Hours, HoursOver, HoursBad, FirstHourMs = long.MaxValue, SinceMs = long.MaxValue, Newest;
        internal readonly Dictionary<int, HealthCounterAcc> Counters = new Dictionary<int, HealthCounterAcc>();
        internal char[] Levels;
        /// <summary>Local day (seconds) to the hours over a threshold and the hours over twice a threshold.</summary>
        internal readonly SortedDictionary<long, int[]> Days = new SortedDictionary<long, int[]>();
        internal readonly List<HealthIncident> Incidents = new List<HealthIncident>();
        internal double WorstRatio, WorstValue;
        internal int WorstCounter;
        internal long WorstMs;
        internal string Gap, Basis;

        internal HealthCounterAcc Acc(int id)
        {
            HealthCounterAcc a;
            if (!Counters.TryGetValue(id, out a)) Counters[id] = a = new HealthCounterAcc();
            return a;
        }
    }

    /// <summary>
    /// The counters of a selection, read once from perf_stat_hour (every hour that is stored) and perf_stat_day (the days that were rolled up when their hours went),
    /// in one pass whose memory holds one accumulator for each server and counter and one character for each hour of the last 31 days: the figures do not depend on
    /// the number of rows. An hour has a state when one of its counters has a published threshold: within it (under 80 %), near it, over it, over twice it. An hour
    /// with no sample has none: it is never drawn as a state and never counted as zero.
    /// </summary>
    internal sealed class HealthData
    {
        internal const int GridHoursMax = 744, IncidentsPerServer = 48, MinuteSeriesPerIncident = 3, MinuteSeriesTotal = 300, CurveDaysMax = 120;
        internal const long HourMs = 3600000L, DayMs = 86400000L, LocalDay = 86400L;

        internal HealthQuery Query;
        internal bool Available;
        internal long GridStart;
        internal int GridLength;
        internal readonly Dictionary<string, HealthServer> Servers = new Dictionary<string, HealthServer>(StringComparer.OrdinalIgnoreCase);
        /// <summary>The Edge Transport servers among the ones listed.</summary>
        internal readonly HashSet<string> Edge = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        /// <summary>Whether every server listed is an Edge Transport server: the Health view of such a selection is the one of the Edge role (no databases, the transport and machine tiles).</summary>
        internal bool EdgeOnly { get { return Servers.Count > 0 && Servers.Keys.All(Edge.Contains); } }
        static readonly CounterDef[] ById = IndexCatalogue();
        Dictionary<long, string> _names;

        static CounterDef[] IndexCatalogue()
        {
            int max = 0;
            foreach (var c in CounterCatalogue.All) max = Math.Max(max, c.Id);
            var all = new CounterDef[max + 1];
            foreach (var c in CounterCatalogue.All) all[c.Id] = c;
            return all;
        }

        internal static CounterDef Def(int id) { return id > 0 && id < ById.Length ? ById[id] : null; }
        internal static double R(double v, int digits) { return Math.Round(v, digits, MidpointRounding.AwayFromZero); }
        static Dictionary<string, object> Map() { return new Dictionary<string, object>(StringComparer.Ordinal); }

        static bool Has(HealthQuery q, string table)
        {
            using (var c = q.Command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=@n;")) { c.Parameters.AddWithValue("@n", table); return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0; }
        }

        static bool Selected(HealthQuery q, string name) { return q.Servers == null || q.Servers.Length == 0 || q.Servers.Contains(name, StringComparer.OrdinalIgnoreCase); }

        /// <summary>A command made of a head, the clause of the servers of the selection and a tail; pairs are parameter names and values.</summary>
        internal static SqliteCommand Make(HealthQuery q, string head, string tail, params object[] pairs)
        {
            var c = q.Command(head);
            for (int i = 0; i + 1 < pairs.Length; i += 2) c.Parameters.AddWithValue((string)pairs[i], pairs[i + 1]);
            string clause = "";
            if (q.Servers != null && q.Servers.Length > 0)
            {
                var marks = new List<string>();
                for (int i = 0; i < q.Servers.Length; i++) { string m = "@v" + i.ToString(CultureInfo.InvariantCulture); marks.Add(m); c.Parameters.AddWithValue(m, q.Servers[i]); }
                clause = " AND server COLLATE NOCASE IN (" + string.Join(",", marks) + ")";
            }
            c.CommandText = head + clause + tail;
            return c;
        }

        HealthServer At(string name)
        {
            HealthServer s;
            if (!Servers.TryGetValue(name, out s)) Servers[name] = s = new HealthServer { Name = name };
            return s;
        }

        internal long DayOf(long ms) { long s = Query.LocalSeconds(ms); return s - ((s % LocalDay + LocalDay) % LocalDay); }
        static long FloorDay(long ms) { return ms - ((ms % DayMs + DayMs) % DayMs); }
        static long CeilDay(long ms) { return FloorDay(ms + DayMs - 1); }
        internal static char Level(double ratio, bool judged) { return !judged ? 'u' : ratio > 2 ? 'd' : ratio > 1 ? 'c' : ratio >= CounterCatalogue.NearFraction ? 'b' : 'a'; }

        internal static HealthData Read(HealthQuery q)
        {
            var d = Listed(q);
            if (!Has(q, "perf_stat_hour") || !Has(q, "perf_stat_day")) return d;
            d.Available = true;
            long from = Store.FloorHour(q.From), to = Store.CeilHour(q.To);
            d.GridStart = Math.Max(from, to - GridHoursMax * HourMs);
            d.GridLength = (int)((to - d.GridStart) / HourMs);
            long curveFrom = d.DayOf(q.To - 1) - CurveDaysMax * LocalDay;
            HealthServer cur = null;
            long curHour = long.MinValue;
            double gRatio = 0, gValue = 0;
            int gCounter = 0;
            bool gJudged = false;
            var gCounters = new List<double[]>();
            using (var c = Make(q, "SELECT hour_ms,server,counter,n,sum,min,max FROM perf_stat_hour WHERE instance=0 AND hour_ms>=@a AND hour_ms<@b", " ORDER BY hour_ms,server,counter;", "@a", from, "@b", q.To))
            using (var r = c.ExecuteReader())
            {
                long rows = 0;
                while (r.Read())
                {
                    if ((++rows & 1023) == 0) q.Cancel.ThrowIfCancellationRequested();
                    int id = (int)r.GetInt64(2);
                    var def = Def(id);
                    if (def == null) continue;
                    long hour = r.GetInt64(0);
                    var s = d.At(r.GetString(1));
                    if (!ReferenceEquals(s, cur) || hour != curHour)
                    {
                        if (cur != null) d.EndHour(cur, curHour, gJudged, gRatio, gCounter, gValue, gCounters);
                        cur = s; curHour = hour; gRatio = 0; gValue = 0; gCounter = 0; gJudged = false; gCounters.Clear();
                    }
                    long n = r.GetInt64(3);
                    double sum = r.GetDouble(4), min = r.GetDouble(5), max = r.GetDouble(6);
                    s.Any = true;
                    var acc = s.Acc(id);
                    acc.Add(n, sum, min, max, hour);
                    if (q.WantDaily) d.AddDaily(acc, hour, curveFrom, n, sum, max);
                    if (!def.HasThreshold) continue;
                    double figure = def.Figure(n, sum, min, max), ratio = def.Ratio(figure);
                    acc.Judge(def, figure, hour);
                    gJudged = true;
                    if (ratio > 1) acc.HoursOver++; else if (ratio >= CounterCatalogue.NearFraction) acc.HoursNear++;
                    if (gCounter == 0 || ratio > gRatio) { gRatio = ratio; gCounter = id; gValue = figure; }
                    gCounters.Add(new[] { (double)id, n > 0 ? sum / n : 0, max });
                }
                if (cur != null) d.EndHour(cur, curHour, gJudged, gRatio, gCounter, gValue, gCounters);
            }
            // The days that were rolled up: a day that lies wholly in the period, and the day that the first stored hour of the server cuts (its earlier hours are in the day, the others are hours).
            using (var c = Make(q, "SELECT day_ms,server,counter,n,sum,min,max FROM perf_stat_day WHERE instance=0 AND day_ms>=@a AND day_ms<@b", " ORDER BY day_ms,server,counter;", "@a", CeilDay(q.From), "@b", q.To))
            using (var r = c.ExecuteReader())
            {
                long rows = 0;
                while (r.Read())
                {
                    if ((++rows & 1023) == 0) q.Cancel.ThrowIfCancellationRequested();
                    var def = Def((int)r.GetInt64(2));
                    if (def == null) continue;
                    long day = r.GetInt64(0);
                    var s = d.At(r.GetString(1));
                    bool whole = day + DayMs <= q.To, cut = s.FirstHourMs != long.MaxValue && day == FloorDay(s.FirstHourMs);
                    if (!whole && !cut) continue;
                    s.Any = true;
                    if (day < s.SinceMs) s.SinceMs = day;
                    long n = r.GetInt64(3);
                    double sum = r.GetDouble(4), min = r.GetDouble(5), max = r.GetDouble(6);
                    var acc = s.Acc(def.Id);
                    acc.Add(n, sum, min, max, day);
                    if (q.WantDaily) d.AddDaily(acc, day, curveFrom, n, sum, max);
                    if (def.HasThreshold)
                    {
                        double figure = def.Figure(n, sum, min, max);
                        acc.Judge(def, figure, day);
                        if (def.IsOver(figure)) acc.DaysOver++;
                    }
                }
            }
            using (var c = q.Command("SELECT key,value FROM metadata WHERE key LIKE 'counters_newest:%' OR key LIKE 'counters_gap:%' OR key LIKE 'counters_basis:%';"))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    string key = r.GetString(0), text = Convert.ToString(r.GetValue(1), CultureInfo.InvariantCulture);
                    bool newest = key.StartsWith("counters_newest:", StringComparison.Ordinal), basis = key.StartsWith("counters_basis:", StringComparison.Ordinal);
                    HealthServer s;
                    if (!d.Servers.TryGetValue(key.Substring(newest ? 16 : basis ? 15 : 13), out s)) continue;
                    long ms;
                    if (newest) { if (long.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out ms)) s.Newest = ms; }
                    else if (basis) { if (!string.IsNullOrWhiteSpace(text)) s.Basis = text; }
                    else if (!string.IsNullOrWhiteSpace(text)) s.Gap = text;
                }
            foreach (var s in d.Servers.Values)
            {
                if (s.Any && s.FirstHourMs < s.SinceMs) s.SinceMs = s.FirstHourMs;
                s.Incidents.Sort(CompareIncidents);
                if (s.Incidents.Count > IncidentsPerServer) s.Incidents.RemoveRange(IncidentsPerServer, s.Incidents.Count - IncidentsPerServer);
            }
            return d;
        }

        /// <summary>The servers that are listed whatever the counters hold (the ones the selection names), with their roles; no counter is read.</summary>
        internal static HealthData Listed(HealthQuery q)
        {
            var d = new HealthData { Query = q };
            foreach (string known in q.Known ?? new string[0]) if (!string.IsNullOrWhiteSpace(known) && Selected(q, known)) d.At(known);
            d.ReadRoles();
            return d;
        }

        /// <summary>Which of the servers listed are Edge Transport servers: the ones the request names, and the ones whose last profile at the end of the period says so.</summary>
        void ReadRoles()
        {
            foreach (string name in Query.EdgeServers ?? new string[0]) if (!string.IsNullOrWhiteSpace(name)) Edge.Add(name);
            if (Has(Query, "server_profile"))
                using (var c = Query.Command("SELECT p.server FROM server_profile p WHERE p.role = 'Edge' AND p.since_ms = (SELECT MAX(q.since_ms) FROM server_profile q WHERE q.server = p.server AND q.since_ms < @to);"))
                {
                    c.Parameters.AddWithValue("@to", Query.To);
                    using (var r = c.ExecuteReader()) while (r.Read()) Edge.Add(r.GetString(0));
                }
        }

        static int CompareIncidents(HealthIncident a, HealthIncident b)
        {
            int c = b.Ratio.CompareTo(a.Ratio);
            return c != 0 ? c : a.HourMs.CompareTo(b.HourMs);
        }

        void AddDaily(HealthCounterAcc acc, long ms, long curveFrom, long n, double sum, double max)
        {
            long day = DayOf(ms);
            if (day < curveFrom) return;
            if (acc.Daily == null) acc.Daily = new SortedDictionary<long, double[]>();
            double[] cell;
            if (!acc.Daily.TryGetValue(day, out cell)) acc.Daily[day] = cell = new double[3];
            cell[0] += n; cell[1] += sum; if (max > cell[2]) cell[2] = max;
        }

        void EndHour(HealthServer s, long hour, bool judged, double ratio, int counter, double value, List<double[]> counters)
        {
            s.Hours++;
            if (hour < s.FirstHourMs) s.FirstHourMs = hour;
            if (hour >= GridStart && hour < GridStart + GridLength * HourMs)
            {
                if (s.Levels == null) s.Levels = new string('.', GridLength).ToCharArray();
                s.Levels[(int)((hour - GridStart) / HourMs)] = Level(ratio, judged);
            }
            if (!judged) return;
            if (ratio > s.WorstRatio) { s.WorstRatio = ratio; s.WorstCounter = counter; s.WorstValue = value; s.WorstMs = hour; }
            if (ratio <= 1) return;
            s.HoursOver++;
            if (ratio > 2) s.HoursBad++;
            int[] tally;
            long day = DayOf(hour);
            if (!s.Days.TryGetValue(day, out tally)) s.Days[day] = tally = new int[2];
            tally[0]++;
            if (ratio > 2) tally[1]++;
            s.Incidents.Add(new HealthIncident { HourMs = hour, Ratio = ratio, WorstCounter = counter, WorstValue = value, Counters = new List<double[]>(counters) });
            if (s.Incidents.Count > 2 * IncidentsPerServer) { s.Incidents.Sort(CompareIncidents); s.Incidents.RemoveRange(IncidentsPerServer, s.Incidents.Count - IncidentsPerServer); }
        }

        IEnumerable<HealthServer> Ordered() { return Servers.Values.OrderBy(s => s.Name, StringComparer.OrdinalIgnoreCase); }
        object Local(long ms) { return Query.LocalSeconds(ms); }

        // ------------------------------------------------------------------ the instances and the minutes

        string InstanceName(long id)
        {
            if (id == Store.PerfServerInstance) return "";
            if (_names == null) _names = new Dictionary<long, string>();
            string name;
            if (_names.TryGetValue(id, out name)) return name;
            using (var c = Query.Command("SELECT name FROM perf_instance WHERE id=@i;")) { c.Parameters.AddWithValue("@i", id); name = Convert.ToString(c.ExecuteScalar(), CultureInfo.InvariantCulture) ?? ""; }
            return _names[id] = name;
        }

        static object[] Minutes(byte[] blob)
        {
            var values = new object[60];
            for (int i = 0; i < 60; i++)
            {
                float f = blob != null && blob.Length >= (i + 1) * 4 ? BitConverter.ToSingle(blob, i * 4) : float.NaN;
                values[i] = float.IsNaN(f) || float.IsInfinity(f) ? null : (object)R(f, 1);
            }
            return values;
        }

        /// <summary>The minutes stored for a server and an hour: the series of a counter with a threshold, as many as asked, the nearest to their threshold first.</summary>
        List<object> MinutesOf(string server, long hourMs, int take)
        {
            var list = new List<KeyValuePair<double, object>>();
            using (var c = Query.Command("SELECT counter,instance,samples FROM perf_minute WHERE hour_ms=@h AND server=@s COLLATE NOCASE;"))
            {
                c.Parameters.AddWithValue("@h", hourMs); c.Parameters.AddWithValue("@s", server);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var def = Def((int)r.GetInt64(0));
                        var blob = r.IsDBNull(2) ? null : r.GetValue(2) as byte[];
                        if (def == null || blob == null || blob.Length != 240) continue;
                        var values = Minutes(blob);
                        double top = 0, bottom = double.MaxValue;
                        foreach (var v in values) if (v != null) { if ((double)v > top) top = (double)v; if ((double)v < bottom) bottom = (double)v; }
                        var m = Map();
                        m["counter"] = def.Id; m["instance"] = InstanceName(r.GetInt64(1)); m["values"] = values;
                        list.Add(new KeyValuePair<double, object>(def.HasThreshold ? def.Ratio(def.Direction == ThresholdDirection.Under ? bottom : top) : 0, m));
                    }
            }
            return list.OrderByDescending(p => p.Key).Take(take).Select(p => p.Value).ToList();
        }

        // ------------------------------------------------------------------ the answers

        /// <summary>The overview: which servers have counters, the tiles, and the hours over a threshold of each server for each day. databases: the answer about the databases (the least free space).</summary>
        internal Dictionary<string, object> Overview(Dictionary<string, object> databases)
        {
            var list = Ordered().ToList();
            var servers = new List<object>();
            var days = new List<long>();
            if (Available)
                for (long day = DayOf(Query.From); day <= DayOf(Query.To - 1) && days.Count < 400; day += LocalDay) days.Add(day);
            foreach (var s in list)
            {
                var e = Map();
                e["server"] = s.Name; e["collected"] = s.Any;
                if (Edge.Contains(s.Name)) e["role"] = "Edge";
                e["newest"] = s.Newest > 0 ? Local(s.Newest) : null;
                e["since"] = s.SinceMs != long.MaxValue ? Local(s.SinceMs) : null;
                e["gap"] = s.Gap;
                e["recognised"] = s.Any ? CounterRecognition.Text(s.Gap, s.Basis) : null;
                e["hours"] = s.Hours; e["hoursOver"] = s.HoursOver; e["hoursBad"] = s.HoursBad;
                if (s.WorstCounter > 0) { var w = Map(); w["counter"] = s.WorstCounter; w["value"] = R(s.WorstValue, 1); w["hour"] = Local(s.WorstMs); w["ratio"] = R(s.WorstRatio, 2); e["worst"] = w; } else e["worst"] = null;
                e["daysOver"] = days.Select(day => { int[] t; return (object)(s.Days.TryGetValue(day, out t) ? t[0] : 0); }).ToArray();
                servers.Add(e);
            }
            var collected = list.Where(s => s.Any).ToList();
            var tiles = Map();
            var within = Map();
            within["total"] = collected.Count; within["ok"] = collected.Count(s => s.HoursOver == 0);
            within["over"] = collected.Where(s => s.HoursOver > 0).Select(s => (object)s.Name).ToArray();
            tiles["within"] = within;
            tiles["countersOver"] = collected.Sum(s => s.Counters.Values.Count(a => a.HoursOver + a.DaysOver > 0));
            bool edgeOnly = EdgeOnly;
            if (edgeOnly)
            {
                tiles["processor"] = WorstJudged(collected, 14);
                tiles["memory"] = WorstJudged(collected, 17);
                tiles["diskWrites"] = WorstJudged(collected, 20);
                tiles["queueVolume"] = Available ? QueueVolume() : null;
            }
            else
            {
                tiles["mapi"] = Worst(collected, 22);
                tiles["ldap"] = Worst(collected, 42);
                tiles["slowestDatabase"] = Available ? SlowestDatabase() : null;
                tiles["leastFree"] = LeastFree(databases);
            }
            var result = Map();
            result["available"] = true;
            if (edgeOnly) result["edge"] = true;
            result["collected"] = collected.Count > 0;
            result["hoursOver"] = collected.Sum(s => s.HoursOver);
            result["days"] = days.Select(x => (object)x).ToArray();
            result["servers"] = servers.ToArray();
            result["tiles"] = tiles;
            result["catalogue"] = Catalogue(edgeOnly);
            return result;
        }

        /// <summary>The worst hour of a counter that has a threshold, by the figure the threshold judges (the hourly average for a counter judged on its average); the server, the hour and the figure.</summary>
        object WorstJudged(List<HealthServer> servers, int id)
        {
            HealthServer best = null; HealthCounterAcc bestAcc = null;
            var def = Def(id);
            foreach (var s in servers)
            {
                HealthCounterAcc a;
                if (!s.Counters.TryGetValue(id, out a) || a.N == 0 || double.IsNaN(a.Judged)) continue;
                if (best == null || (def.Direction == ThresholdDirection.Under ? a.Judged < bestAcc.Judged : a.Judged > bestAcc.Judged)) { best = s; bestAcc = a; }
            }
            if (best == null) return null;
            var t = Map();
            t["counter"] = id; t["server"] = best.Name; t["value"] = R(bestAcc.Judged, def.Unit == "seconds" ? 4 : 1); t["hour"] = Local(bestAcc.JudgedAt);
            return t;
        }

        /// <summary>The least free space of the volume of a queue database among the servers, at the last reading of each in the period (size_hour); null when none was read.</summary>
        object QueueVolume()
        {
            if (!Has(Query, "size_hour")) return null;
            string server = null; long at = 0, free = 0, total = 0;
            double least = double.MaxValue;
            using (var c = Make(Query, "SELECT server,MAX(hour_ms),volume_free,volume_total FROM size_hour WHERE kind=@k AND hour_ms>=@a AND hour_ms<@b AND volume_free IS NOT NULL AND volume_total>0", " GROUP BY server COLLATE NOCASE ORDER BY server COLLATE NOCASE;",
                "@k", SizeKinds.Queue, "@a", Store.FloorHour(Query.From), "@b", Query.To))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    long f = r.GetInt64(2), t = r.GetInt64(3);
                    double percent = 100.0 * f / t;
                    if (percent < least) { least = percent; server = r.GetString(0); at = r.GetInt64(1); free = f; total = t; }
                }
            if (server == null) return null;
            var tile = Map();
            tile["server"] = server; tile["freePercent"] = R(least, 1); tile["free"] = free; tile["total"] = total; tile["hour"] = Local(at);
            return tile;
        }

        object Worst(List<HealthServer> servers, int id)
        {
            HealthServer best = null;
            foreach (var s in servers)
            {
                HealthCounterAcc a, b = null;
                if (!s.Counters.TryGetValue(id, out a) || a.N == 0) continue;
                if (best == null || (best.Counters.TryGetValue(id, out b) && a.Max > b.Max)) best = s;
            }
            if (best == null) return null;
            var t = Map(); var acc = best.Counters[id];
            t["counter"] = id; t["server"] = best.Name; t["value"] = R(acc.Max, 1); t["hour"] = Local(acc.MaxAt);
            return t;
        }

        object SlowestDatabase()
        {
            if (!Has(Query, "perf_detail_hour")) return null;
            using (var c = Make(Query, "SELECT server,instance,hour_ms,max FROM perf_detail_hour WHERE counter=39 AND hour_ms>=@a AND hour_ms<@b", " ORDER BY max DESC, hour_ms, server LIMIT 1;", "@a", Store.FloorHour(Query.From), "@b", Query.To))
            using (var r = c.ExecuteReader())
            {
                if (!r.Read()) return null;
                var t = Map();
                t["server"] = r.GetString(0); t["database"] = InstanceName(r.GetInt64(1)); t["hour"] = Local(r.GetInt64(2)); t["value"] = R(r.GetDouble(3), 1); t["threshold"] = Def(39).Threshold;
                return t;
            }
        }

        static object LeastFree(Dictionary<string, object> databases)
        {
            if (databases == null || !databases.ContainsKey("databases")) return null;
            var rows = databases["databases"] as object[];
            if (rows == null) return null;
            foreach (var row in rows)
            {
                var d = row as Dictionary<string, object>;
                if (d == null || d["freePercent"] == null) continue;
                var t = Map();
                t["server"] = d["server"]; t["database"] = d["database"]; t["freePercent"] = d["freePercent"]; t["free"] = d["free"]; t["projection"] = d["projection"]; t["daysLeft"] = d["daysLeft"]; t["low"] = d["low"];
                return t;
            }
            return null;
        }

        /// <summary>The hour by hour part: one character a hour for each server over the last 31 days of the period, and the hours over a threshold with their counters and minutes.</summary>
        internal Dictionary<string, object> Hours()
        {
            var at = new object[Available ? GridLength : 0];
            for (int i = 0; i < at.Length; i++) at[i] = Local(GridStart + i * HourMs);
            var servers = new List<object>();
            var all = new List<KeyValuePair<HealthServer, HealthIncident>>();
            foreach (var s in Ordered())
            {
                var e = Map();
                e["server"] = s.Name; e["collected"] = s.Any;
                if (Edge.Contains(s.Name)) e["role"] = "Edge";
                e["levels"] = s.Levels == null ? null : new string(s.Levels);
                servers.Add(e);
                foreach (var i in s.Incidents) if (i.HourMs >= GridStart) all.Add(new KeyValuePair<HealthServer, HealthIncident>(s, i));
            }
            var ranked = all.OrderByDescending(p => p.Value.Ratio).ThenBy(p => p.Value.HourMs).ThenBy(p => p.Key.Name, StringComparer.OrdinalIgnoreCase).ToList();
            var minutes = new Dictionary<HealthIncident, List<object>>();
            int budget = MinuteSeriesTotal;
            foreach (var p in ranked)
            {
                if (budget <= 0) break;
                var m = MinutesOf(p.Key.Name, p.Value.HourMs, Math.Min(MinuteSeriesPerIncident, budget));
                budget -= m.Count; minutes[p.Value] = m;
            }
            var incidents = all.OrderBy(p => p.Value.HourMs).ThenBy(p => p.Key.Name, StringComparer.OrdinalIgnoreCase).Select(p => (object)IncidentOf(p.Key, p.Value, minutes)).ToArray();
            var limits = Map();
            limits["incidentsPerServer"] = IncidentsPerServer; limits["minuteSeriesPerHour"] = MinuteSeriesPerIncident; limits["minuteSeriesTotal"] = MinuteSeriesTotal; limits["hours"] = GridHoursMax;
            var result = Map();
            result["available"] = true;
            result["first"] = Available && GridLength > 0 ? Local(GridStart) : null;
            result["startUtc"] = Available && GridLength > 0 ? (object)GridStart : null;
            result["at"] = at;
            result["servers"] = servers.ToArray();
            result["incidents"] = incidents;
            result["limits"] = limits;
            return result;
        }

        object IncidentOf(HealthServer s, HealthIncident i, Dictionary<HealthIncident, List<object>> minutes)
        {
            var e = Map();
            e["server"] = s.Name; e["hour"] = Local(i.HourMs); e["level"] = i.Ratio > 2 ? 2 : 1;
            var w = Map(); w["counter"] = i.WorstCounter; w["value"] = R(i.WorstValue, 1); w["ratio"] = R(i.Ratio, 2);
            e["worst"] = w;
            e["counters"] = i.Counters.Select(c => (object)new object[] { (int)c[0], R(c[1], 1), R(c[2], 1) }).ToArray();
            List<object> m;
            e["minutes"] = minutes.TryGetValue(i, out m) ? m.ToArray() : new object[0];
            return e;
        }

        /// <summary>The counters of the list, for the page to name them: number, object, name, family, unit and published threshold.</summary>
        internal static object[] Catalogue(bool edgeOnly = false)
        {
            var catalogue = new List<object>();
            foreach (var def in CounterCatalogue.All)
            {
                if (edgeOnly && def.MailboxOnly) continue;
                var e = Map();
                e["id"] = def.Id; e["object"] = def.Object; e["name"] = def.Name; e["family"] = HealthFamilies.Names[HealthFamilies.Of(def.Id)]; e["unit"] = def.Unit;
                e["threshold"] = def.HasThreshold ? (object)def.Threshold : null; e["mailbox"] = def.MailboxOnly;
                if (def.HasThreshold && (def.Direction != ThresholdDirection.Over || def.Basis != ThresholdBasis.Worst)) { e["direction"] = def.Direction == ThresholdDirection.Under ? "under" : "over"; e["basis"] = def.Basis == ThresholdBasis.Average ? "average" : "worst"; }
                catalogue.Add(e);
            }
            return catalogue.ToArray();
        }

        /// <summary>One counter row for each server and counter: the average, the worst hour, the hours over its threshold and its state.</summary>
        internal Dictionary<string, object> CountersAnswer()
        {
            var servers = new List<object>();
            foreach (var s in Ordered())
            {
                var rows = new List<object>();
                foreach (var pair in s.Counters.OrderBy(p => p.Key))
                {
                    var def = Def(pair.Key); var a = pair.Value;
                    if (a.N == 0) continue;
                    var e = Map();
                    e["counter"] = def.Id; e["n"] = a.N; e["avg"] = R(a.Sum / a.N, 2); e["min"] = R(a.Min, 2); e["max"] = R(a.Max, 2); e["maxHour"] = Local(a.MaxAt);
                    e["hoursOver"] = a.HoursOver; e["daysOver"] = a.DaysOver;
                    e["state"] = !def.HasThreshold ? "none" : a.HoursOver + a.DaysOver > 0 ? "over" : def.Approaches(a.Judged) ? "near" : "ok";
                    if (Query.WantDaily && a.Daily != null)
                        e["daily"] = a.Daily.Select(p => (object)new object[] { p.Key, p.Value[0] > 0 ? R(p.Value[1] / p.Value[0], 2) : 0, R(p.Value[2], 2) }).ToArray();
                    rows.Add(e);
                }
                var entry = Map();
                entry["server"] = s.Name; entry["collected"] = s.Any; entry["gap"] = s.Gap; entry["rows"] = rows.ToArray();
                if (Edge.Contains(s.Name)) entry["role"] = "Edge";
                servers.Add(entry);
            }
            var result = Map();
            result["available"] = true;
            result["servers"] = servers.ToArray();
            return result;
        }

        // ------------------------------------------------------------------ one hour, one counter

        /// <summary>One server at one hour: every counter it has that hour, with its state, and the minutes stored for it.</summary>
        internal static Dictionary<string, object> HourDetail(HealthQuery q, string server, long hourMs)
        {
            var d = new HealthData { Query = q };
            var counters = new List<object>();
            double worst = 0; bool judged = false;
            using (var c = q.Command("SELECT counter,n,sum,min,max FROM perf_stat_hour WHERE hour_ms=@h AND server=@s COLLATE NOCASE AND instance=0 ORDER BY counter;"))
            {
                c.Parameters.AddWithValue("@h", hourMs); c.Parameters.AddWithValue("@s", server);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var def = Def((int)r.GetInt64(0));
                        if (def == null) continue;
                        long n = r.GetInt64(1); double max = r.GetDouble(4), figure = def.Figure(n, r.GetDouble(2), r.GetDouble(3), max);
                        var e = Map();
                        e["counter"] = def.Id; e["n"] = n; e["avg"] = R(n > 0 ? r.GetDouble(2) / n : 0, 2); e["min"] = R(r.GetDouble(3), 2); e["max"] = R(max, 2);
                        if (def.HasThreshold) { judged = true; worst = Math.Max(worst, def.Ratio(figure)); }
                        e["state"] = !def.HasThreshold ? "none" : def.IsOver(figure) ? "over" : def.Approaches(figure) ? "near" : "ok";
                        counters.Add(e);
                    }
            }
            var result = Map();
            result["available"] = true;
            var detail = Map();
            detail["server"] = server; detail["hour"] = q.LocalSeconds(hourMs); detail["measured"] = counters.Count > 0;
            detail["level"] = counters.Count == 0 ? "." : Level(worst, judged).ToString();
            detail["counters"] = counters.ToArray();
            detail["minutes"] = counters.Count == 0 ? new object[0] : d.MinutesOf(server, hourMs, 24).ToArray();
            if (counters.Any(x => (int)((Dictionary<string, object>)x)["counter"] == MeasuredPressure.Counter))
            {
                var missing = MeasuredPressure.NoValue(q.Command, hourMs, hourMs + HourMs, new[] { server }, q.EdgeServers);
                SortedDictionary<string, long> names;
                if (missing.TryGetValue(server, out names)) detail["noValue"] = names.Keys.Select(x => (object)x).ToArray();
            }
            result["detail"] = detail;
            return result;
        }

        /// <summary>One counter of one server over the period: one point for each hour (average, highest), the days that were rolled up, and the minutes stored for it.</summary>
        internal static Dictionary<string, object> Curve(HealthQuery q, string server, int counter)
        {
            var d = new HealthData { Query = q };
            var def = Def(counter);
            if (def == null) throw new ServeError(400, "InvalidParameter", "counter is not a counter of the list.");
            var points = new List<object>();
            long from = Store.FloorHour(q.From);
            using (var c = q.Command("SELECT hour_ms,n,sum,max FROM perf_stat_hour WHERE server=@s COLLATE NOCASE AND counter=@c AND instance=0 AND hour_ms>=@a AND hour_ms<@b ORDER BY hour_ms;"))
            {
                c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@c", (long)counter); c.Parameters.AddWithValue("@a", from); c.Parameters.AddWithValue("@b", q.To);
                using (var r = c.ExecuteReader())
                    while (r.Read()) { long n = r.GetInt64(1); points.Add(new object[] { q.LocalSeconds(r.GetInt64(0)), R(n > 0 ? r.GetDouble(2) / n : 0, 2), R(r.GetDouble(3), 2) }); }
            }
            var days = new List<object>();
            using (var c = q.Command("SELECT day_ms,n,sum,max FROM perf_stat_day WHERE server=@s COLLATE NOCASE AND counter=@c AND instance=0 AND day_ms>=@a AND day_ms<@b ORDER BY day_ms;"))
            {
                c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@c", (long)counter); c.Parameters.AddWithValue("@a", CeilDay(q.From)); c.Parameters.AddWithValue("@b", q.To);
                using (var r = c.ExecuteReader())
                    while (r.Read()) { long n = r.GetInt64(1); days.Add(new object[] { q.LocalSeconds(r.GetInt64(0)), R(n > 0 ? r.GetDouble(2) / n : 0, 2), R(r.GetDouble(3), 2) }); }
            }
            var minutes = new List<object>();
            using (var c = q.Command("SELECT hour_ms,instance,samples FROM perf_minute WHERE server=@s COLLATE NOCASE AND counter=@c AND hour_ms>=@a AND hour_ms<@b ORDER BY hour_ms,instance LIMIT 200;"))
            {
                c.Parameters.AddWithValue("@s", server); c.Parameters.AddWithValue("@c", (long)counter); c.Parameters.AddWithValue("@a", from); c.Parameters.AddWithValue("@b", q.To);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var blob = r.IsDBNull(2) ? null : r.GetValue(2) as byte[];
                        if (blob == null || blob.Length != 240) continue;
                        var m = Map(); m["hour"] = q.LocalSeconds(r.GetInt64(0)); m["instance"] = d.InstanceName(r.GetInt64(1)); m["values"] = Minutes(blob);
                        minutes.Add(m);
                    }
            }
            var curve = Map();
            curve["server"] = server; curve["counter"] = counter; curve["points"] = points.ToArray(); curve["days"] = days.ToArray(); curve["minutes"] = minutes.ToArray();
            var result = Map();
            result["available"] = true; result["curve"] = curve;
            return result;
        }
    }

    /// <summary>
    /// The latency of each database over a period, from the databases that perf_detail_hour keeps (above a threshold or among the five worst of an hour): the worst hour of
    /// the store RPC latency, the database reads, the log writes and the copy queue. A database that was never among them has no figure: the answer does not say zero.
    /// </summary>
    internal static class DatabaseLatency
    {
        sealed class Cell { public long N, Over, At; public double Sum, Max = double.MinValue; }

        /// <summary>The latency of the databases, or null when no performance counter was stored for the selection.</summary>
        internal static Dictionary<string, object> Read(DatabaseQuery q)
        {
            if (q.LocalSeconds == null) return null;
            var query = new HealthQuery { From = q.From, To = q.To, Servers = q.Servers, Command = q.Command, LocalSeconds = q.LocalSeconds };
            using (var c = q.Command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN('perf_stat_hour','perf_detail_hour','perf_instance');"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 3) return null;
            var collected = new List<string>();
            using (var c = q.Command("SELECT substr(key,17) FROM metadata WHERE key LIKE 'counters_newest:%' ORDER BY key;"))
            using (var r = c.ExecuteReader()) while (r.Read()) collected.Add(r.GetString(0));
            var servers = new List<string>();
            foreach (string name in collected)
            {
                if (q.Servers != null && q.Servers.Length > 0 && !q.Servers.Contains(name, StringComparer.OrdinalIgnoreCase)) continue;
                using (var c = q.Command("SELECT server FROM perf_stat_hour WHERE hour_ms>=@a AND hour_ms<@b AND server=@s COLLATE NOCASE LIMIT 1;"))
                {
                    c.Parameters.AddWithValue("@a", Store.FloorHour(q.From)); c.Parameters.AddWithValue("@b", q.To); c.Parameters.AddWithValue("@s", name);
                    object stored = c.ExecuteScalar();
                    if (stored != null && !(stored is DBNull)) servers.Add(Convert.ToString(stored, CultureInfo.InvariantCulture));
                }
            }
            if (servers.Count == 0) return null;
            var cells = new Dictionary<string, Cell>(StringComparer.Ordinal);
            var order = new List<string[]>();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var canonical = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string s in servers) canonical[s] = s;
            using (var c = HealthData.Make(query, "SELECT hour_ms,server,counter,instance,n,sum,max FROM perf_detail_hour WHERE counter IN (37,39,40,45) AND hour_ms>=@a AND hour_ms<@b", " ORDER BY hour_ms;", "@a", Store.FloorHour(q.From), "@b", q.To))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    string server;
                    if (!canonical.TryGetValue(r.GetString(1), out server)) continue;
                    int counter = (int)r.GetInt64(2); long instance = r.GetInt64(3);
                    var def = HealthData.Def(counter);
                    string key = server.ToLowerInvariant() + "\u0001" + instance.ToString(CultureInfo.InvariantCulture);
                    if (seen.Add(key)) order.Add(new[] { server, instance.ToString(CultureInfo.InvariantCulture) });
                    string cellKey = key + "\u0001" + counter.ToString(CultureInfo.InvariantCulture);
                    Cell cell;
                    if (!cells.TryGetValue(cellKey, out cell)) cells[cellKey] = cell = new Cell();
                    double max = r.GetDouble(6);
                    cell.N += r.GetInt64(4); cell.Sum += r.GetDouble(5);
                    if (max > cell.Max) { cell.Max = max; cell.At = r.GetInt64(0); }
                    if (def != null && def.HasThreshold && max > def.Threshold) cell.Over++;
                }
            var names = new Dictionary<long, string>();
            using (var c = q.Command("SELECT id,name FROM perf_instance;"))
            using (var r = c.ExecuteReader()) while (r.Read()) names[r.GetInt64(0)] = r.GetString(1);
            var rows = new List<Dictionary<string, object>>();
            var parts = new[] { new KeyValuePair<string, int>("storeRpc", 37), new KeyValuePair<string, int>("reads", 39), new KeyValuePair<string, int>("logWrites", 40), new KeyValuePair<string, int>("copyQueue", 45) };
            foreach (var o in order)
            {
                string database;
                if (!names.TryGetValue(long.Parse(o[1], CultureInfo.InvariantCulture), out database) || database.Length == 0) continue;
                var e = new Dictionary<string, object>(StringComparer.Ordinal);
                e["server"] = o[0]; e["database"] = database;
                string prefix = o[0].ToLowerInvariant() + "\u0001" + o[1] + "\u0001";
                foreach (var pair in parts)
                {
                    Cell cell;
                    if (!cells.TryGetValue(prefix + pair.Value.ToString(CultureInfo.InvariantCulture), out cell)) { e[pair.Key] = null; continue; }
                    var f = new Dictionary<string, object>(StringComparer.Ordinal);
                    f["max"] = HealthData.R(cell.Max, 1); f["avg"] = HealthData.R(cell.N > 0 ? cell.Sum / cell.N : 0, 1); f["hour"] = q.LocalSeconds(cell.At); f["hoursOver"] = cell.Over;
                    e[pair.Key] = f;
                }
                rows.Add(e);
            }
            var result = new Dictionary<string, object>(StringComparer.Ordinal);
            result["servers"] = servers.OrderBy(s => s, StringComparer.OrdinalIgnoreCase).Select(s => (object)s).ToArray();
            result["databases"] = rows.OrderBy(e => (string)e["server"], StringComparer.OrdinalIgnoreCase).ThenBy(e => (string)e["database"], StringComparer.OrdinalIgnoreCase).Select(e => (object)e).ToArray();
            result["thresholds"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "storeRpc", HealthData.Def(37).Threshold }, { "reads", HealthData.Def(39).Threshold }, { "logWrites", HealthData.Def(40).Threshold } };
            return result;
        }
    }

    /// <summary>
    /// The back pressure that the performance counters measured: for each server, the hours in which the sustained time of a transport process was above 0, the longest sustained
    /// time of each. The counter reads 0 until a pressure has lasted about five minutes, then the seconds the pressure has lasted (300 and more), for about forty-five seconds after it
    /// ended: a pressure that is shorter leaves no value. A server and an hour above 0 are measured; any other hour, one that read 0 included, stays an estimate from the logs where the
    /// logs have answers in it and says nothing where they have none, and the two are never added or drawn for the same server and hour.
    /// The longest value of an hour is the figure of the hour, counted from the start of the pressure (which can lie before the hour), and the values of consecutive hours are never added.
    /// </summary>
    internal static class MeasuredPressure
    {
        internal const int Counter = 13, SourceCounters = QueueMetrics.SourceCounters;

        internal sealed class Episode { public long Start, End; public double Seconds; }

        /// <summary>The processes whose sustained time the counter gives: a Mailbox server has the four, an Edge Transport server runs the transport process only.</summary>
        internal static readonly string[] MailboxProcesses = { "edgetransport", "msexchangefrontendtransport", "msexchangedelivery", "msexchangesubmission" }, EdgeProcesses = { "edgetransport" };

        /// <summary>Server to hour start (UTC ms) to the longest sustained time of that hour in seconds, for the hours above 0; empty when no counter is stored.</summary>
        internal static Dictionary<string, SortedDictionary<long, double>> Read(Func<string, SqliteCommand> command, long from, long to, string[] servers)
        {
            var result = new Dictionary<string, SortedDictionary<long, double>>(StringComparer.OrdinalIgnoreCase);
            using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='perf_stat_hour';"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 0) return result;
            var query = new HealthQuery { Servers = servers ?? new string[0], Command = command };
            using (var c = HealthData.Make(query, "SELECT hour_ms,server,max FROM perf_stat_hour WHERE counter=" + Counter.ToString(CultureInfo.InvariantCulture) + " AND instance=0 AND max>0 AND hour_ms>=@a AND hour_ms<@b", ";", "@a", Store.FloorHour(from), "@b", to))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    SortedDictionary<long, double> hours;
                    string server = r.GetString(1);
                    if (!result.TryGetValue(server, out hours)) result[server] = hours = new SortedDictionary<long, double>();
                    hours[r.GetInt64(0)] = r.GetDouble(2);
                }
            return result;
        }

        /// <summary>Server to the number of hours of the period in which the counter has a sample, whatever its value.</summary>
        internal static Dictionary<string, long> Sampled(Func<string, SqliteCommand> command, long from, long to, string[] servers)
        {
            var result = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='perf_stat_hour';"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 0) return result;
            var query = new HealthQuery { Servers = servers ?? new string[0], Command = command };
            using (var c = HealthData.Make(query, "SELECT server,COUNT(*) FROM perf_stat_hour WHERE counter=" + Counter.ToString(CultureInfo.InvariantCulture) + " AND instance=0 AND hour_ms>=@a AND hour_ms<@b", " GROUP BY server COLLATE NOCASE;", "@a", Store.FloorHour(from), "@b", to))
            using (var r = c.ExecuteReader())
                while (r.Read()) result[r.GetString(0)] = r.GetInt64(1);
            return result;
        }

        /// <summary>The Edge Transport servers: the ones the profile of the servers says are at the end of the period, and the ones given.</summary>
        internal static HashSet<string> EdgeNames(Func<string, SqliteCommand> command, long to, IEnumerable<string> given)
        {
            var edge = new HashSet<string>(given ?? new string[0], StringComparer.OrdinalIgnoreCase);
            using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='server_profile';"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 0) return edge;
            using (var c = command("SELECT p.server FROM server_profile p WHERE p.role = 'Edge' AND p.since_ms = (SELECT MAX(q.since_ms) FROM server_profile q WHERE q.server = p.server AND q.since_ms < @to);"))
            {
                c.Parameters.AddWithValue("@to", to);
                using (var r = c.ExecuteReader()) while (r.Read()) edge.Add(r.GetString(0));
            }
            return edge;
        }

        /// <summary>
        /// The processes that gave no value in an hour in which the counter has a sample (a process that is stopped gives none), by server and process, with the number of such hours.
        /// An hour whose processes were not stored one by one (collected before they were) says nothing.
        /// </summary>
        internal static Dictionary<string, SortedDictionary<string, long>> NoValue(Func<string, SqliteCommand> command, long from, long to, string[] servers, IEnumerable<string> edgeServers)
        {
            var result = new Dictionary<string, SortedDictionary<string, long>>(StringComparer.OrdinalIgnoreCase);
            foreach (string table in new[] { "perf_stat_hour", "perf_detail_hour", "perf_instance" })
                using (var c = command("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='" + table + "';"))
                    if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 0) return result;
            var query = new HealthQuery { Servers = servers ?? new string[0], Command = command };
            var present = new Dictionary<string, Dictionary<long, HashSet<string>>>(StringComparer.OrdinalIgnoreCase);
            using (var c = HealthData.Make(query, "SELECT d.server,d.hour_ms,i.name FROM perf_detail_hour d JOIN perf_instance i ON i.id=d.instance WHERE d.counter=" + Counter.ToString(CultureInfo.InvariantCulture) + " AND d.hour_ms>=@a AND d.hour_ms<@b", ";", "@a", Store.FloorHour(from), "@b", to))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    Dictionary<long, HashSet<string>> hours;
                    HashSet<string> names;
                    string server = r.GetString(0);
                    long hour = r.GetInt64(1);
                    if (!present.TryGetValue(server, out hours)) present[server] = hours = new Dictionary<long, HashSet<string>>();
                    if (!hours.TryGetValue(hour, out names)) hours[hour] = names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    names.Add(r.GetString(2));
                }
            if (present.Count == 0) return result;
            var edge = EdgeNames(command, to, edgeServers);
            foreach (var pair in present)
            {
                var expected = edge.Contains(pair.Key) ? EdgeProcesses : MailboxProcesses;
                foreach (var hour in pair.Value.Values)
                    foreach (string process in expected)
                    {
                        if (hour.Contains(process)) continue;
                        SortedDictionary<string, long> counts;
                        if (!result.TryGetValue(pair.Key, out counts)) result[pair.Key] = counts = new SortedDictionary<string, long>(StringComparer.Ordinal);
                        long n; counts.TryGetValue(process, out n); counts[process] = n + 1;
                    }
            }
            return result;
        }

        /// <summary>
        /// The runs of hours in a row with a sustained time above zero. The seconds of a run are the sum of its peaks, a peak being the longest value of an hour that the next hour of
        /// the run does not exceed (the pressure ended there, or another began): one pressure that lasts through several hours counts once, by its longest value, and the total is
        /// at least the time of the pressure the hours can show.
        /// </summary>
        internal static List<Episode> Episodes(SortedDictionary<long, double> hours)
        {
            var list = new List<Episode>();
            Episode open = null;
            double previous = 0;
            foreach (var pair in hours)
            {
                if (pair.Value <= 0) { open = null; continue; }
                if (open != null && open.End == pair.Key)
                {
                    open.End += HealthData.HourMs;
                    if (pair.Value > previous) open.Seconds += pair.Value - previous;
                    else open.Seconds += pair.Value;
                    previous = pair.Value;
                    continue;
                }
                open = new Episode { Start = pair.Key, End = pair.Key + HealthData.HourMs, Seconds = pair.Value };
                previous = pair.Value;
                list.Add(open);
            }
            return list;
        }
    }

    public static partial class ReportBuilder
    {
        /// <summary>
        /// The Health view in the description: the overview (ext.views.health), the hours (ext.views.healthHours), the counters (ext.views.healthCounters) and the databases (ext.views.databases).
        /// The report of Edge Transport servers has the first three, of the servers it names, and no databases: an Edge Transport server has none.
        /// </summary>
        static partial void ContributeViewHealth(ReportContext x)
        {
            var q = x.Request;
            Func<long, long> local = ms => { object l = x.Local(ms); return l == null ? 0 : Convert.ToInt64(l, CultureInfo.InvariantCulture); };
            string[] edgeServers = q.EdgeServers ?? new string[0];
            string[] servers = (q.Edge ? edgeServers : q.Servers).Where(s => !string.IsNullOrWhiteSpace(s)).ToArray();
            Dictionary<string, object> databases = null;
            if (!q.Edge)
            {
                try
                {
                    databases = DatabaseSizes.Build(new DatabaseQuery { From = q.StartMs, To = q.EndMs, Servers = q.Servers, LowFreeSpacePercent = q.DatabaseLowFreeSpacePercent, LocalSeconds = local, Command = sql => x.Store.Command(sql) });
                    ViewsExt(x)["databases"] = databases;
                }
                catch (Exception error)
                {
                    string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                    ViewsExt(x)["databases"] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                    x.Result.Warnings.Add("The databases of the Health view are not available (" + reason + ").");
                }
            }
            try
            {
                var data = HealthData.Read(new HealthQuery { From = q.StartMs, To = q.EndMs, Servers = servers, Known = (q.Edge ? edgeServers : q.ConfiguredServers) ?? new string[0], EdgeServers = edgeServers, LocalSeconds = local, Command = sql => x.Store.Command(sql), WantDaily = true });
                var views = ViewsExt(x);
                views["health"] = data.Overview(databases);
                views["healthHours"] = data.Hours();
                views["healthCounters"] = data.CountersAnswer();
            }
            catch (Exception error)
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                var views = ViewsExt(x);
                foreach (string key in new[] { "health", "healthHours", "healthCounters" }) views[key] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The counters of the Health view are not available (" + reason + ").");
            }
        }
    }

    internal sealed partial class ServeRead
    {
        /// <summary>The parameters of GET /api/views/health: the selection.</summary>
        internal static readonly string[] ViewHealthParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/views/health is admitted and timed as an aggregate: it reads the counters of the period.</summary>
        internal const bool ViewHealthAggregate = true;

        HealthQuery CounterSelection(ServeFilter f)
        {
            LimitSelection(f);
            var zone = _options.Zone;
            return new HealthQuery
            {
                From = f.From, To = f.To, Servers = f.Server == null ? new string[0] : new[] { f.Server }, Known = SourceServers().ToArray(),
                LocalSeconds = ms => TimeUtil.ToLocalSeconds(ms, zone), Command = Command, Cancel = _cancel
            };
        }

        /// <summary>The overview of the Health view.</summary>
        internal object ViewHealth(ServeFilter f)
        {
            var q = CounterSelection(f);
            var data = HealthData.Read(q);
            var databases = data.EdgeOnly ? null : DatabaseSizes.Build(new DatabaseQuery { From = f.From, To = f.To, Servers = q.Servers, LowFreeSpacePercent = _options.DatabaseLowFreeSpacePercent, LocalSeconds = q.LocalSeconds, Command = Command });
            return data.Overview(databases);
        }

        /// <summary>The parameters of GET /api/health/hours: the selection, and hour (an instant) with server for the counters of one server at one hour.</summary>
        internal static readonly string[] HealthHoursParameters = { "from", "to", "server", "user", "hour" };
        /// <summary>Whether GET /api/health/hours is admitted and timed as an aggregate.</summary>
        internal const bool HealthHoursAggregate = true;

        /// <summary>The hour by hour part of the Health view, or one server at one hour.</summary>
        internal object HealthHours(ServeFilter f)
        {
            var q = CounterSelection(f);
            string hour = f.Query == null ? null : f.Query["hour"];
            if (hour == null) return HealthData.Read(q).Hours();
            if (f.Server == null) throw new ServeError(400, "InvalidParameter", "hour needs a server.");
            return HealthData.HourDetail(q, f.Server, Store.FloorHour(ServeFilter.Time(hour)));
        }

        /// <summary>The parameters of GET /api/health/counters: the selection, and counter (its number) with server for the curve of one counter.</summary>
        internal static readonly string[] HealthCountersParameters = { "from", "to", "server", "user", "counter" };
        /// <summary>Whether GET /api/health/counters is admitted and timed as an aggregate.</summary>
        internal const bool HealthCountersAggregate = true;

        /// <summary>The counters of the Health view, or the curve of one counter of one server.</summary>
        internal object HealthCounters(ServeFilter f)
        {
            var q = CounterSelection(f);
            string counter = f.Query == null ? null : f.Query["counter"];
            if (counter == null) return HealthData.Read(q).CountersAnswer();
            int id;
            if (f.Server == null || !int.TryParse(counter, NumberStyles.None, CultureInfo.InvariantCulture, out id)) throw new ServeError(400, "InvalidParameter", "counter is a number and needs a server.");
            return HealthData.Curve(q, f.Server, id);
        }

        /// <summary>The parameters of GET /api/health/databases: the selection.</summary>
        internal static readonly string[] HealthDatabasesParameters = { "from", "to", "server", "user" };
        /// <summary>Whether GET /api/health/databases is admitted and timed as an aggregate: it reads the daily sizes of the last sixty days and the databases that the counters kept.</summary>
        internal const bool HealthDatabasesAggregate = true;

        /// <summary>The databases of the Health view: size, growth and free space from the daily readings of the collection, and the latency from the counters when there are some (the report carries the same as ext.views.databases).</summary>
        internal object HealthDatabases(ServeFilter f)
        {
            if (HealthData.Listed(CounterSelection(f)).EdgeOnly) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", "An Edge Transport server has no mailbox database." } };
            var zone = _options.Zone;
            return DatabaseSizes.Build(new DatabaseQuery
            {
                From = f.From, To = f.To, Servers = f.Server == null ? new string[0] : new[] { f.Server },
                LowFreeSpacePercent = _options.DatabaseLowFreeSpacePercent, LocalSeconds = ms => TimeUtil.ToLocalSeconds(ms, zone), Command = Command
            });
        }
    }
}
