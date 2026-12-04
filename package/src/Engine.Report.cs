// =============================================================================
//  Exchange Log Report - engine, part 4: report (SQLite -> CSV + HTML)
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  Datasets (HTML tabs: sessions, issues, users, operations, messages, smtpclients; servers and daily
//  feed the server cards and the chart; every dataset is also a CSV file). Edge report (every server of
//  the report is an Edge Transport server): servers, daily, smtpclients, smtpdestinations, messages, smtp.
//    servers     one row per server: is it really used? (users, requests, mail flow)
//    daily       one row per day x server
//    users       one row per real user (protocols, clients, servers, failures), with its clients and devices
//    clients     one row per user x protocol x client (user agent or device): versions, devices, addresses (CSV)
//    operations  one row per protocol x operation: volume, failures, latency (server-wide)
//    smtpclients one row per SMTP client (address + HELO): applications and devices sending mail
//    smtpdestinations  Edge report: one row per SMTP destination (address + send connector): where the Edge sends mail
//    access      one row per day x server x user x protocol (CSV only: can be large)
//    sessions    Detailed: ONE ROW PER CLIENT SESSION, with its timeline (front and back end) behind
//    issues      Detailed: failed and slow requests with their resolution (recovered or not)
//    messages    Detailed: ONE ROW PER MESSAGE, with its route (tracking + SMTP) behind, and the mail
//                refused during the SMTP conversation (no Message-ID)
//    smtp        Detailed: one row per SMTP transaction, with the session transcript (CSV)
//  Times in the datasets are local wall-clock seconds of the report time zone.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    public sealed partial class ReportRequest
    {
        public long StartMs, EndMs, DetailCutoffMs;
        public TimeZoneInfo Zone = TimeZoneInfo.Utc;
        public string TimeZoneName = "UTC";
        public string[] Users = new string[0], Servers = new string[0], ConfiguredServers = new string[0];
        public bool Detailed, IncludeRoutingDetails = true, IncludeSessionDetails = true, WriteCsv = true, WriteHtml = true;
        public string OutputFolder, FilePrefix = "ExchangeLogs", CsvDelimiter = ";", TemplatePath;
        public string Title = "Exchange Server usage and troubleshooting", ToolVersion = "", Generated = "";
        public long RecoveryWindowMs = 1800000, SlowRequestMs = 5000;
        // After this long a message that was still waiting is read as "no later event" instead of pending (Collection.MessageExpiryHours; the 2 days of Exchange).
        public long MessageExpiryMs = 172800000L;
        // Tracking events the result model does not know, by name, with their number (filled by the messages dataset; the report says so in its notes).
        internal Dictionary<string, long> UnknownMessageEvents = new Dictionary<string, long>(StringComparer.Ordinal);
        // 0 = every row of every table in the HTML report; a value caps each table (CSV files are always complete).
        public int MaxHtmlRows;
        // Auto: one HTML file while the data to put in it is at most SingleFileMaxMB, else the page and a <FilePrefix>_data folder.
        public string HtmlLayout = "Auto";
        public int SingleFileMaxMB = 200;
        // Size of one data file of the HTML report (a block is never split).
        public long HtmlPackBytes = 8L * 1048576;
        // Folder of the report work file; empty = the report folder (a short path either way: the SQLite library cannot open a longer one).
        public string ScratchFolder;
        public int MemoryBudgetMB = 512, Parallelism;
        public Action<string> Progress;
        public int EffectiveParallelism { get { return Parallelism > 0 ? Parallelism : Math.Max(1, Math.Min(4, Environment.ProcessorCount - 1)); } }
        internal long WorkingBudgetBytes { get { return (long)MemoryBudgetMB * 1048576 / 4; } }
        internal int DatabaseCacheMB { get { return Math.Min(256, MemoryBudgetMB / 4); } }
        // Edge report: every server of the report is an Edge Transport server (SMTP and message tracking only):
        // no client access dataset, SMTP destinations added, Edge layout in the HTML file.
        public bool Edge;
        public string[] EdgeServers = new string[0];
        // Panels of the report that the host switches (Report.Summary, Report.HowToRead, Report.Queues): the page opens with the summary, the how-to-read
        // strip shows FirstVisit, Closed or Off, and the queue history is built unless Queues is false.
        public bool Summary = true, Queues = true;
        public string HowToRead = "FirstVisit";
        // "Protocol|Action|Url" of the long-polling requests (Collection.LongRunningPatterns): the page names them in its help.
        public string[] LongRunningPatterns = new string[0];
        // The health of the collection host (shape of ext.health) as JSON text; null or empty when it was not read.
        public string Health;
        internal ReportScratch Scratch;
    }

    /// <summary>Kinds: text, num, time (local seconds), list (string[]), steps (list of rows).</summary>
    public sealed class Column
    {
        public string Name, Kind;
        public bool Grid = true, Csv = true;
        /// <summary>What the column holds (ColumnClass); a column added to a dataset by Dataset.Add has the class ColumnClasses lists for it.</summary>
        public string Class = ColumnClass.None;
        public Column(string name, string kind) { Name = name; Kind = kind; }
    }

    public sealed class Dataset
    {
        public string Name, FileName;
        public List<Column> Columns = new List<Column>();
        public ReportRows Rows = new ReportRows();
        public bool Html = true;
        internal long SessionsWithFailures, FailedSessionCount, RefusedBeforeMessage;
        internal List<object[]> FailureSample = new List<object[]>();
        public Dataset(string name, string fileName) { Name = name; FileName = fileName; }
        internal Dataset(string name, string fileName, ReportScratch scratch) : this(name, fileName) { Rows = new ReportRows(scratch); }
        public Column Add(string name, string kind) { var c = new Column(name, kind) { Class = ColumnClasses.Of(Name, name) }; Columns.Add(c); return c; }
    }

    public sealed class ReportFile { public string Path, Dataset; public long Rows, Bytes; }

    public sealed class ReportResult
    {
        public string Folder, HtmlPath, Title;
        /// <summary>Every server of the report is an Edge Transport server (the report is an Edge report).</summary>
        public bool Edge;
        /// <summary>The Edge Transport servers of the report (all of them in an Edge report; some of them in a report of both roles).</summary>
        public string[] EdgeServers = new string[0];
        public List<ReportFile> Files = new List<ReportFile>();
        public Dictionary<string, long> Counts = new Dictionary<string, long>();
        public List<string> Notes = new List<string>();
        /// <summary>Rows of the servers dataset: server, verdict, real users, requests, failed, unresolved, protocols, first, last, days, SMTP in, out, rejected, messages...</summary>
        public List<object[]> ServerRows = new List<object[]>();
        /// <summary>Time of each step, slowest first (execution log).</summary>
        public List<string> Steps = new List<string>();
        /// <summary>Detailed report: the main problems of the period, for the body of the e-mail (top 10 per kind).</summary>
        public List<ReportHighlight> Highlights = new List<ReportHighlight>();
        public long PeakBufferBytes, SpilledRows;
        public int MemoryBudgetMB, Parallelism;
        public int DatabaseCacheMB;
        public long TranscriptReads, TranscriptBytes, ScratchPeakBytes;
        /// <summary>Folder of the report work file and the free space of its drive when the report started (-1: unknown).</summary>
        public string ScratchFolder;
        public long ScratchFreeBytes;
        /// <summary>Folder of the data files next to the page; null when the report is one HTML file.</summary>
        public string HtmlDataFolder;
        public int HtmlDataFiles;
        public long HtmlDataBytes;
        /// <summary>The data folder of the earlier report (renamed .previous) when it could not be removed once the new report was
        /// in place; null otherwise. The report is complete either way and Notes says to delete it.</summary>
        public string HtmlPreviousDataFolder;
        /// <summary>HTML tables cut by Report.MaxHtmlRows, as "name (rows of total rows)"; empty when every row is in the page.</summary>
        public List<string> HtmlCutTables = new List<string>();
        public long StagedRows;
        /// <summary>What the modules of the report contribute to its description, by module (the "ext" of the description): a module whose data could not be built holds {"available": false, "reason": ...}.</summary>
        public Dictionary<string, object> Ext = new Dictionary<string, object>(StringComparer.Ordinal);
        /// <summary>Problems that did not stop the report (a module that could not be built); the caller writes them to its log.</summary>
        public List<string> Warnings = new List<string>();
        /// <summary>The columns of every dataset of the report as written, by dataset name: name, kind, grid, CSV and class.</summary>
        public Dictionary<string, Column[]> Schema = new Dictionary<string, Column[]>(StringComparer.Ordinal);
    }

    /// <summary>One kind of problem of a Detailed report and its first rows (e-mail summary).</summary>
    public sealed class ReportHighlight
    {
        public string Title, Hint;
        public string[] Columns;
        public List<string[]> Rows = new List<string[]>();
        /// <summary>Number of items of this kind in the report (the rows are the first 10).</summary>
        public long Total;
    }

    public static partial class ReportBuilder
    {
        // ------------------------------------------------------------------ filters

        sealed class Sql
        {
            public readonly Dictionary<string, object> P = new Dictionary<string, object>();
            int _n;
            public string Users(string[] users, params string[] columns)
            {
                var parts = new List<string>();
                foreach (var u in users ?? new string[0])
                {
                    if (string.IsNullOrWhiteSpace(u)) continue;
                    string name = "@u" + (_n++);
                    P[name] = "%" + u.Trim().ToLowerInvariant() + "%";
                    foreach (var col in columns) parts.Add("lower(" + col + ") LIKE " + name);
                }
                return parts.Count == 0 ? "" : " AND (" + string.Join(" OR ", parts) + ")";
            }
            public string Servers(string[] servers, string column)
            {
                var names = new List<string>();
                foreach (var s in servers ?? new string[0])
                {
                    if (string.IsNullOrWhiteSpace(s)) continue;
                    string name = "@s" + (_n++);
                    P[name] = s.Trim().ToLowerInvariant();
                    names.Add(name);
                }
                return names.Count == 0 ? "" : " AND lower(" + column + ") IN (" + string.Join(",", names) + ")";
            }
        }

        /// <summary>The report statements are stepped on the connection's own handle (the values the data reader gives, without its cost per value); tests turn it off to compare.</summary>
        internal static bool RawReads = true;

        static bool RawParameters(Dictionary<string, object> p)
        {
            if (p == null) return true;
            foreach (var v in p.Values) if (v != null && !(v is long || v is int || v is string || v is double || v is DBNull)) return false;
            return true;
        }

        static IEnumerable<object[]> Rows(Store store, string sql, Dictionary<string, object> p)
        {
            var watch = System.Diagnostics.Stopwatch.StartNew();
            long n = 0;
            if (RawReads && RawParameters(p))
            {
                SQLitePCL.sqlite3_stmt statement;
                var handle = store.Connection.Handle;
                int rc = SQLitePCL.raw.sqlite3_prepare_v2(handle, sql, out statement);
                if (rc != SQLitePCL.raw.SQLITE_OK) throw new SqliteException(SQLitePCL.raw.sqlite3_errmsg(handle).utf8_to_string(), rc);
                try
                {
                    if (p != null)
                        foreach (var pair in p)
                        {
                            int at = SQLitePCL.raw.sqlite3_bind_parameter_index(statement, pair.Key);
                            if (at == 0) continue;
                            object v = pair.Value;
                            if (v == null || v is DBNull) SQLitePCL.raw.sqlite3_bind_null(statement, at);
                            else if (v is long) SQLitePCL.raw.sqlite3_bind_int64(statement, at, (long)v);
                            else if (v is int) SQLitePCL.raw.sqlite3_bind_int64(statement, at, (int)v);
                            else if (v is string) SQLitePCL.raw.sqlite3_bind_text(statement, at, (string)v);
                            else SQLitePCL.raw.sqlite3_bind_double(statement, at, (double)v);
                        }
                    int width = SQLitePCL.raw.sqlite3_column_count(statement), transcript = -1;
                    for (int i = 0; i < width; i++)
                        if (string.Equals(SQLitePCL.raw.sqlite3_column_name(statement, i).utf8_to_string(), "transcript", StringComparison.OrdinalIgnoreCase)) transcript = i;
                    while ((rc = SQLitePCL.raw.sqlite3_step(statement)) == SQLitePCL.raw.SQLITE_ROW)
                    {
                        var row = new object[width];
                        for (int i = 0; i < width; i++)
                        {
                            switch (SQLitePCL.raw.sqlite3_column_type(statement, i))
                            {
                                case SQLitePCL.raw.SQLITE_INTEGER: row[i] = SQLitePCL.raw.sqlite3_column_int64(statement, i); break;
                                case SQLitePCL.raw.SQLITE_FLOAT: row[i] = SQLitePCL.raw.sqlite3_column_double(statement, i); break;
                                case SQLitePCL.raw.SQLITE_TEXT: row[i] = SQLitePCL.raw.sqlite3_column_text(statement, i).utf8_to_string(); break;
                                case SQLitePCL.raw.SQLITE_BLOB: row[i] = Packed.Unpack(SQLitePCL.raw.sqlite3_column_blob(statement, i).ToArray()); break;
                            }
                        }
                        if (transcript >= 0 && row[transcript] is string)
                        {
                            row[transcript] = SmtpAuth.RedactTranscript((string)row[transcript]);
                            if (_steps != null) { _transcriptReads++; _transcriptBytes += ((string)row[transcript]).Length * 2L; }
                        }
                        n++;
                        yield return row;
                    }
                    if (rc != SQLitePCL.raw.SQLITE_DONE) throw new SqliteException(SQLitePCL.raw.sqlite3_errmsg(handle).utf8_to_string(), rc);
                }
                finally { SQLitePCL.raw.sqlite3_finalize(statement); Timed(watch, n, sql); }
                yield break;
            }
            try
            {
                using (var c = store.Command(sql, p))
                using (var r = c.ExecuteReader())
                {
                    int transcript = -1;
                    for (int i = 0; i < r.FieldCount; i++) if (string.Equals(r.GetName(i), "transcript", StringComparison.OrdinalIgnoreCase)) transcript = i;
                    while (r.Read())
                    {
                        int fields = r.FieldCount;
                        var row = new object[fields];
                        for (int i = 0; i < fields; i++)
                        {
                            object cell = r.GetValue(i);
                            if (cell is DBNull) continue;
                            row[i] = cell is byte[] ? Packed.Unpack(cell) : cell;
                        }
                        // Transcripts stored before the AUTH payloads were removed at collection are cleaned when they are read.
                        if (transcript >= 0 && row[transcript] is string) row[transcript] = SmtpAuth.RedactTranscript((string)row[transcript]);
                        if (_steps != null && transcript >= 0 && row[transcript] is string)
                        {
                            _transcriptReads++;
                            _transcriptBytes += ((string)row[transcript]).Length * 2L;
                        }
                        n++;
                        yield return row;
                    }
                }
            }
            finally { Timed(watch, n, sql); }
        }

        static IEnumerable<List<T>> Batches<T>(IEnumerable<T> rows, int size, Func<T, int> weight = null)
        {
            var batch = new List<T>();
            int count = 0;
            foreach (var row in rows)
            {
                batch.Add(row); count += weight == null ? 1 : Math.Max(1, weight(row));
                if (count >= size) { yield return batch; batch = new List<T>(); count = 0; }
            }
            if (batch.Count > 0) yield return batch;
        }

        /// <summary>Time of each step of the report being built (query and use of its rows, files), for the execution log.</summary>
        [ThreadStatic] static List<KeyValuePair<double, string>> _steps;
        [ThreadStatic] static long _transcriptReads, _transcriptBytes;

        static void Timed(System.Diagnostics.Stopwatch watch, long rows, string what)
        {
            if (_steps == null) return;
            string text = what.Length > 140 ? what.Substring(0, 140) + "..." : what;
            _steps.Add(new KeyValuePair<double, string>(watch.Elapsed.TotalSeconds, rows.ToString("N0", CultureInfo.InvariantCulture) + " rows: " + text));
        }

        static T Get<T>(Dictionary<string, T> d, string key) where T : new()
        {
            T v;
            if (!d.TryGetValue(key, out v)) { v = new T(); d[key] = v; }
            return v;
        }

        internal sealed class ServerStats
        {
            public long Users, Requests, Failed, Unresolved, FirstMs, LastMs, Days, SmtpIn, SmtpOut, SmtpRejected, Messages, Deliveries, MessageFailures;
            public List<object[]> Protocols = new List<object[]>();
        }

        internal sealed class DayStats { public long Users, Requests, Failed, SmtpIn, SmtpOut, Messages; }

        // ------------------------------------------------------------------ datasets shared with Serve
        // Column lists, statements and row builders of the servers, daily, users, issues and operations datasets. The report reads
        // them through its store; Serve reads them through its read-only connection, with its own filters and ISO times.

        internal static readonly string[] IssueColumns = { "Time:time", "Server:text", "Source:text", "Protocol:text", "User:text", "Mailbox:text", "Client IP:text", "Client:text",
            "Method:text", "URL:text", "Action:text", "Status:num", "Sub-status:num", "Win32 status:num", "Back-end status:num", "Error code:text",
            "Target server:text", "Authentication:text", "Duration (ms):num", "Outcome:text", "Resolution:text", "Recovered after:text",
            "Request ID:text", "User agent:text", "Errors:text" };
        internal static readonly string[] ServerColumns = { "Server:text", "Verdict:text", "Real users:num", "Requests:num", "Failed requests:num", "Unresolved failures:num",
            "Protocols:text", "First activity:time", "Last activity:time", "Active days:num", "SMTP received:num", "SMTP sent:num",
            "SMTP rejected:num", "Messages:num", "Deliveries:num", "Message failures:num", "Protocol detail:steps" };
        internal static readonly string[] DailyColumns = { "Day:text", "Server:text", "Real users:num", "Requests:num", "Failed requests:num", "SMTP received:num", "SMTP sent:num", "Messages:num" };
        internal static readonly string[] UserColumns = { "User:text", "Mailbox:text", "Protocols:text", "Clients:text", "Servers:text", "Requests:num", "Failed requests:num",
            "Unresolved failures:num", "Active days:num", "First seen:time", "Last seen:time", "Last client IP:text", "Last user agent:text", "Protocol detail:steps",
            "Clients and devices:steps", "Authentication:text", "Identifiers:steps" };
        internal static readonly string[] AuthenticationColumns = { "Protocol:text", "Authentication:text", "OAuth possible:text", "Users:num", "Clients:num", "Devices:num",
            "Requests:num", "Failed requests:num", "Active days:num", "First seen:time", "Last seen:time", "Servers:text", "Clients detail:steps" };
        internal static readonly string[] OperationColumns = { "Protocol:text", "Operation:text", "Requests:num", "Share of protocol (%):num", "Failures:num", "Failure rate (%):num",
            "Slow:num", "Average (ms):num", "Max (ms):num", "Servers:text" };

        /// <summary>The fields of an issue row (indexes used by IssueResolution and IssueRow), and the join that completes them from the IIS log.</summary>
        internal const string IssueFields = "e.time_ms,e.server,e.source,e.protocol,e.user,e.mailbox,e.client_ip,e.user_agent,e.method,e.url,e.action,e.status," +
            "COALESCE(e.sub_status,i.sub_status),COALESCE(e.win32,i.win32),e.backend_status,e.error_code,e.target_server,e.auth_type," +
            "COALESCE(NULLIF(e.duration_ms,0),i.time_taken),e.outcome,e.recovered_ms,e.request_id,e.errors";
        internal const string IssueFrom = " FROM access_event e LEFT JOIN iis_status i ON i.server=e.server AND i.request_id=e.request_id ";

        /// <summary>
        /// Resolution of an issue row (IssueFields): Slow success, Recovered (recovered_ms), Recovered later (a later success of the same user and
        /// protocol the same day or the next, lastSuccess(user, protocol, day) = MAX(last_success_ms) of access_usage, 0 when none), Unresolved; ""
        /// for a success.
        /// </summary>
        internal static string IssueResolution(object[] r, TimeZoneInfo zone, Func<string, string, string, long> lastSuccess, out string after)
        {
            return IssueResolution(L(r[0]), S(r[4]), S(r[3]), S(r[19]), L(r[20]), zone, ms => TimeUtil.Day(ms, zone), lastSuccess, true, out after);
        }

        /// <summary>
        /// The same resolution from the fields it reads: time, user, protocol, outcome, recovered_ms. day(ms) is the day of an instant in zone;
        /// describe=false leaves after null (the resolution alone, for the counts).
        /// </summary>
        internal static string IssueResolution(long t, string user, string protocol, string outcome, long recovered, TimeZoneInfo zone, Func<long, string> day,
            Func<string, string, string, long> lastSuccess, bool describe, out string after)
        {
            after = null;
            if (outcome == "Slow") return "Slow success";
            if (outcome == "Success") return "";
            if (recovered > 0) { if (describe) after = TimeUtil.Duration((recovered - t) / 1000.0); return "Recovered"; }
            long later = Math.Max(lastSuccess(user, protocol, day(t)), lastSuccess(user, protocol, day(t + 86400000L)));
            if (later > t) { if (describe) after = "later (" + TimeUtil.Format(later, zone, "yyyy-MM-dd HH:mm") + ")"; return "Recovered later"; }
            return "Unresolved";
        }

        internal static object[] IssueRow(object[] r, Func<long, object> local, string resolution, string after)
        {
            return new object[] { local(L(r[0])), S(r[1]), S(r[2]), S(r[3]), S(r[4]), S(r[5]), S(r[6]), Identity.Client(S(r[7])), S(r[8]), S(r[9]), S(r[10]),
                r[11], r[12], r[13], r[14], S(r[15]), S(r[16]), S(r[17]), r[18], S(r[19]), resolution, after, S(r[21]), S(r[7]), S(r[22]) };
        }

        /// <summary>Client access figures per server (and per day x server into daily) from access_usage; usageWhere = " FROM access_usage WHERE ...".</summary>
        internal static Dictionary<string, ServerStats> UsageByServer(Func<string, IEnumerable<object[]>> rows, string usageWhere, Dictionary<string, DayStats> daily)
        {
            var servers = new Dictionary<string, ServerStats>(StringComparer.OrdinalIgnoreCase);
            foreach (var r in rows("SELECT server, COUNT(DISTINCT user), SUM(requests), SUM(client_errors+server_errors), MIN(first_ms), MAX(last_ms), COUNT(DISTINCT day)" + usageWhere + " GROUP BY server;"))
            {
                var s = Get(servers, S(r[0]));
                s.Users = L(r[1]); s.Requests = L(r[2]); s.Failed = L(r[3]); s.FirstMs = L(r[4]); s.LastMs = L(r[5]); s.Days = L(r[6]);
            }
            foreach (var r in rows("SELECT server, protocol, SUM(requests), SUM(client_errors+server_errors)" + usageWhere + " GROUP BY server, protocol ORDER BY 3 DESC;"))
                Get(servers, S(r[0])).Protocols.Add(new object[] { S(r[1]), L(r[2]), L(r[3]) });
            UsageByDay(rows, usageWhere, daily);
            return servers;
        }

        /// <summary>Client access figures per day x server into daily, from access_usage.</summary>
        internal static void UsageByDay(Func<string, IEnumerable<object[]>> rows, string usageWhere, Dictionary<string, DayStats> daily)
        {
            foreach (var r in rows("SELECT day, server, COUNT(DISTINCT user), SUM(requests), SUM(client_errors+server_errors)" + usageWhere + " GROUP BY day, server;"))
            {
                var d = Get(daily, S(r[0]) + "|" + S(r[1]));
                d.Users = L(r[2]); d.Requests = L(r[3]); d.Failed = L(r[4]);
            }
        }

        /// <summary>Servers without client access (Edge Transport, mail flow only): activity dates from the mail flow ranges, days from the daily mail flow.</summary>
        internal static void FinishServers(Dictionary<string, ServerStats> servers, Dictionary<string, DayStats> daily, IEnumerable<KeyValuePair<string, long[]>> flowRange)
        {
            foreach (var kv in flowRange)
            {
                var s = Get(servers, kv.Key);
                if (s.Requests > 0) continue;
                if (s.FirstMs == 0 || kv.Value[0] < s.FirstMs) s.FirstMs = kv.Value[0];
                if (kv.Value[1] > s.LastMs) s.LastMs = kv.Value[1];
            }
            foreach (var kv in servers.Where(x => x.Value.Requests == 0))
                kv.Value.Days = daily.Count(d => d.Key.EndsWith("|" + kv.Key, StringComparison.OrdinalIgnoreCase) && d.Value.SmtpIn + d.Value.SmtpOut + d.Value.Messages > 0);
        }

        /// <summary>
        /// Rows of the servers dataset: every configured server (within the server filter) first, used or not, then the other servers seen. functions (server_profile at the end of the
        /// period) tells which servers are not read for client access or for transport; a server that has none, or that does both, is judged on both.
        /// </summary>
        internal static List<object[]> ServerRows(Dictionary<string, ServerStats> servers, Dictionary<string, long> unresolvedByServer, string[] configured, string[] filterServers, Func<long, object> local, Dictionary<string, string> functions = null,
            ICollection<string> edgeServers = null)
        {
            var rows = new List<object[]>();
            var names = new List<string>();
            var filter = new HashSet<string>((filterServers ?? new string[0]).Where(x => !string.IsNullOrWhiteSpace(x)), StringComparer.OrdinalIgnoreCase);
            foreach (var n in configured ?? new string[0]) if ((filter.Count == 0 || filter.Contains(n)) && !names.Contains(n, StringComparer.OrdinalIgnoreCase)) names.Add(n);
            foreach (var n in servers.Keys.OrderBy(x => x)) if (!names.Contains(n, StringComparer.OrdinalIgnoreCase)) names.Add(n);
            foreach (var n in names)
            {
                ServerStats s;
                if (!servers.TryGetValue(n, out s)) s = new ServerStats();
                long unresolved; unresolvedByServer.TryGetValue(n, out unresolved);
                bool access = s.Users > 0, mail = s.SmtpIn + s.SmtpOut + s.Messages > 0;
                string verdict = access && mail ? "In use" : access ? "Client access only" : mail ? "Mail flow only" : "No real usage";
                // A server that is not read for one of the two jobs is judged on the other one only: "No real usage" says it did neither.
                // An Edge Transport server in a report of both roles has no client access: it cannot be "No real usage", it is judged on its mail flow.
                if (edgeServers != null && edgeServers.Contains(n, StringComparer.OrdinalIgnoreCase)) verdict = mail ? "Mail flow only" : "No mail flow";
                else if (verdict == "No real usage") verdict = !ServerProfiles.Does(functions, n, "ClientAccess") ? "No mail flow" : !ServerProfiles.Does(functions, n, "Transport") ? "No client access" : verdict;
                rows.Add(new object[] { n, verdict, s.Users, s.Requests, s.Failed, unresolved,
                    string.Join(", ", s.Protocols.Select(p => p[0] + " " + L(p[1]).ToString("N0", CultureInfo.InvariantCulture))),
                    local(s.FirstMs), local(s.LastMs), s.Days, s.SmtpIn, s.SmtpOut, s.SmtpRejected, s.Messages, s.Deliveries, s.MessageFailures, s.Protocols });
            }
            return rows;
        }

        /// <summary>Rows of the daily dataset (days d0..d1 of the period, ordinal order of "day|server").</summary>
        internal static List<object[]> DailyRows(Dictionary<string, DayStats> daily, string d0, string d1)
        {
            var rows = new List<object[]>();
            foreach (var kv in daily.OrderBy(k => k.Key, StringComparer.Ordinal))
            {
                var key = kv.Key.Split('|');
                if (string.CompareOrdinal(key[0], d0) < 0 || string.CompareOrdinal(key[0], d1) > 0) continue;
                rows.Add(new object[] { key[0], key[1], kv.Value.Users, kv.Value.Requests, kv.Value.Failed, kv.Value.SmtpIn, kv.Value.SmtpOut, kv.Value.Messages });
            }
            return rows;
        }

        /// <summary>A clients-and-devices row of a user's detail, from a row of the clients dataset.</summary>
        internal static object[] DeviceRow(object[] c) { return new object[] { c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[11], c[13] }; }

        /// <summary>The identity_map rows (security identifiers Exchange logged as the user of token requests), for the Identifiers detail of the users.</summary>
        internal const string IdentitySql = "SELECT sid,user,status,names,hints,lines,first_ms,last_ms FROM identity_map";

        /// <summary>
        /// An identity_map row (IdentitySql) in the Identifiers detail: [security identifier, status, evidence, hints, requests, first seen, last seen],
        /// under the SID itself and under its account (resolved, or the account its rows were merged with: status "ambiguous, merged with ...").
        /// A SID resolved without any line of its own was named before its first token request: "resolved (paired in advance)", as -Mode Status says.
        /// </summary>
        internal static void AddIdentity(Dictionary<string, List<object[]>> identitiesOf, object[] r, Func<long, object> local)
        {
            string status = S(r[2]);
            if (status != IdentityMap.Resolved && S(r[1]) != null) status += ", merged with " + S(r[1]);
            else if (status == IdentityMap.Resolved && L(r[5]) == 0) status += " (paired in advance)";
            var cells = new object[] { S(r[0]), status, IdentityMap.EvidenceText(S(r[3])), S(r[4]), L(r[5]), local(L(r[6])), local(L(r[7])) };
            Get(identitiesOf, S(r[0])).Add(cells);
            string user = S(r[1]);
            if (user != null && user != S(r[0])) Get(identitiesOf, user).Add(cells);
        }

        /// <summary>Every identity_map row by user (null when the database has no identity_map: a database of an earlier 3.0 build opened read-only).</summary>
        internal static Dictionary<string, List<object[]>> IdentityRows(Store store, Func<string, IEnumerable<object[]>> rows, Func<long, object> local)
        {
            if (!store.HasTable("identity_map")) return null;
            var identitiesOf = new Dictionary<string, List<object[]>>(StringComparer.Ordinal);
            foreach (var r in rows(IdentitySql + " ORDER BY sid;")) AddIdentity(identitiesOf, r, local);
            return identitiesOf;
        }

        /// <summary>
        /// Rows of the users dataset from access_usage (usageWhere = " FROM access_usage WHERE ..."), most requests first. details=false leaves the
        /// protocol detail and the clients and devices out (null) and does not read the protocol detail. The authentication types of a user come from
        /// access_client (clientsWhere = " FROM access_client WHERE ..."); null for a user without client rows.
        /// </summary>
        internal static List<object[]> UserRows(Func<string, IEnumerable<object[]>> rows, string usageWhere, Dictionary<string, long> unresolvedByUser,
            Dictionary<string, List<object[]>> clientsOf, Func<long, object> local, bool details, string clientsWhere, Dictionary<string, List<object[]>> identitiesOf = null)
        {
            var modes = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var r in rows("SELECT user, group_concat(DISTINCT auth_type)" + clientsWhere + " GROUP BY user;"))
                modes[S(r[0]) ?? ""] = AuthMode.ModesOf(S(r[1]));
            var lastSeen = new Dictionary<string, object[]>(StringComparer.Ordinal);
            foreach (var r in rows("SELECT user, client_ip, user_agent FROM (SELECT user, client_ip, user_agent, ROW_NUMBER() OVER (PARTITION BY user ORDER BY last_ms DESC) AS rn" + usageWhere + ") WHERE rn = 1;"))
                lastSeen[S(r[0])] = r;
            // The families of the clients of an account are the ones of the clients dataset and of the device cards (protocol, user agent, device type);
            // an account the clients table does not know keeps the family of the user agent of its daily usage.
            var clients = new Dictionary<string, Dictionary<string, long>>(StringComparer.Ordinal);
            foreach (var r in rows("SELECT user, protocol, user_agent, device_type, SUM(requests)" + clientsWhere + " GROUP BY user, protocol, user_agent, device_type;"))
            {
                var c = Get(clients, S(r[0]));
                string family = ClientFamily(S(r[1]), S(r[2]), S(r[3]));
                long n; c.TryGetValue(family, out n); c[family] = n + L(r[4]);
            }
            var fromClients = new HashSet<string>(clients.Keys, StringComparer.Ordinal);
            foreach (var r in rows("SELECT user, user_agent, SUM(requests)" + usageWhere + " GROUP BY user, user_agent;"))
            {
                if (fromClients.Contains(S(r[0]))) continue;
                var c = Get(clients, S(r[0]));
                string family = Identity.Client(S(r[1]));
                long n; c.TryGetValue(family, out n); c[family] = n + L(r[2]);
            }
            var detail = new Dictionary<string, List<object[]>>(StringComparer.Ordinal);
            if (details)
                foreach (var r in rows("SELECT user, protocol, SUM(requests), SUM(client_errors+server_errors), MAX(last_ms), group_concat(DISTINCT server)" + usageWhere + " GROUP BY user, protocol ORDER BY 3 DESC;"))
                    Get(detail, S(r[0])).Add(new object[] { S(r[1]), L(r[2]), L(r[3]), local(L(r[4])), (S(r[5]) ?? "").Replace(",", ", ") });
            var result = new List<object[]>();
            foreach (var r in rows("SELECT user, MAX(mailbox), SUM(requests), SUM(client_errors+server_errors), MIN(first_ms), MAX(last_ms), group_concat(DISTINCT server), group_concat(DISTINCT protocol), COUNT(DISTINCT day)" + usageWhere + " GROUP BY user ORDER BY SUM(requests) DESC;"))
            {
                string user = S(r[0]);
                object[] last; lastSeen.TryGetValue(user, out last);
                Dictionary<string, long> fam; clients.TryGetValue(user, out fam);
                long unresolved; unresolvedByUser.TryGetValue(user, out unresolved);
                List<object[]> det; detail.TryGetValue(user, out det);
                List<object[]> devices = null; if (clientsOf != null) clientsOf.TryGetValue(user, out devices);
                string mode; modes.TryGetValue(user ?? "", out mode);
                List<object[]> ids = null; if (identitiesOf != null && user != null) identitiesOf.TryGetValue(user, out ids);
                result.Add(new object[] { user, S(r[1]), (S(r[7]) ?? "").Replace(",", ", "),
                    fam == null ? null : string.Join(", ", fam.OrderByDescending(x => x.Value).Select(x => x.Key)),
                    (S(r[6]) ?? "").Replace(",", ", "), L(r[2]), L(r[3]), unresolved, L(r[8]), local(L(r[4])), local(L(r[5])),
                    last == null ? null : S(last[1]), last == null ? null : S(last[2]),
                    details ? det ?? new List<object[]>() : null, details ? devices ?? new List<object[]>() : null, mode,
                    details ? ids ?? new List<object[]>() : null });
            }
            return result;
        }

        /// <summary>
        /// Rows of the authentication dataset from access_client (clientsWhere = " FROM access_client WHERE ..."): one row per protocol and display mode
        /// (AuthMode.Of of the stored token; two tokens of one mode merge), with the distinct users, clients (user x user agent x device), devices,
        /// requests, failures, active days, first and last seen, servers, and the clients behind the row. Protocol (ordinal, ignoring case), then most
        /// users first, then mode. details=false leaves the clients detail out (null) and does not build it: one statement grouped by protocol and
        /// token gives the figures, and the clients are read only for a protocol where two of its rows have one display mode (two tokens of one mode,
        /// or two spellings of the protocol), whose distinct counts cannot be added.
        /// </summary>
        internal static List<object[]> AuthenticationRows(Func<string, IEnumerable<object[]>> rows, string clientsWhere, Func<long, object> local, bool details = true)
        {
            if (details) return AuthenticationClientRows(rows, clientsWhere, local, true);
            var byKey = new Dictionary<string, List<object[]>>(StringComparer.Ordinal);
            foreach (var r in rows("SELECT protocol, auth_type, COUNT(DISTINCT user), COUNT(DISTINCT user||char(10)||user_agent||char(10)||device_id), COUNT(DISTINCT nullif(device_id,'')), " +
                "SUM(requests), SUM(failures), MIN(first_ms), MAX(last_ms), COUNT(DISTINCT day), group_concat(DISTINCT servers)" + clientsWhere + " GROUP BY protocol, auth_type ORDER BY protocol, auth_type;"))
            {
                string key = (S(r[0]) ?? "").ToLowerInvariant() + "\n" + AuthMode.Of(S(r[1]));
                List<object[]> same;
                if (!byKey.TryGetValue(key, out same)) byKey[key] = same = new List<object[]>();
                same.Add(r);
            }
            var exact = new HashSet<string>(byKey.Where(x => x.Value.Count > 1).Select(x => x.Key.Substring(0, x.Key.IndexOf('\n'))), StringComparer.Ordinal);
            var result = new List<object[]>();
            foreach (var x in byKey)
            {
                if (exact.Contains(x.Key.Substring(0, x.Key.IndexOf('\n')))) continue;
                var r = x.Value[0];
                var servers = new SortedSet<string>((S(r[10]) ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries).Select(s => s.Trim()).Where(s => s.Length > 0), StringComparer.OrdinalIgnoreCase);
                long first = L(r[7]);
                result.Add(new object[] { S(r[0]), AuthMode.Of(S(r[1])), AuthMode.OAuthPossible(S(r[0])), L(r[2]), L(r[3]), L(r[4]), L(r[5]), L(r[6]),
                    L(r[9]), local(first > 0 ? first : 0), local(Math.Max(0, L(r[8]))), string.Join(", ", servers), null });
            }
            foreach (string protocol in exact)
                result.AddRange(AuthenticationClientRows(rows, clientsWhere + " AND protocol='" + protocol.Replace("'", "''") + "' COLLATE NOCASE", local, false));
            return result.OrderBy(x => (string)x[0] ?? "", StringComparer.OrdinalIgnoreCase).ThenByDescending(x => (long)x[3]).ThenBy(x => (string)x[1], StringComparer.Ordinal).ToList();
        }

        /// <summary>The rows of AuthenticationRows from the clients of the selection: one statement grouped by client, one by day.</summary>
        static List<object[]> AuthenticationClientRows(Func<string, IEnumerable<object[]>> rows, string clientsWhere, Func<long, object> local, bool details)
        {
            var groups = new Dictionary<string, AuthGroup>(StringComparer.Ordinal);
            Func<string, string, AuthGroup> group = (protocol, mode) =>
            {
                string key = (protocol ?? "").ToLowerInvariant() + "\n" + mode;
                AuthGroup g;
                if (!groups.TryGetValue(key, out g)) groups[key] = g = new AuthGroup { Protocol = protocol, Mode = mode };
                return g;
            };
            foreach (var r in rows("SELECT protocol, auth_type, user, user_agent, device_id, MAX(device_type), SUM(requests), SUM(failures), MIN(first_ms), MAX(last_ms), group_concat(DISTINCT servers)" +
                clientsWhere + " GROUP BY protocol, auth_type, user, user_agent, device_id ORDER BY protocol, auth_type, user, user_agent, device_id;"))
            {
                string protocol = S(r[0]), user = S(r[2]) ?? "", agent = S(r[3]) ?? "", device = S(r[4]) ?? "", type = S(r[5]);
                var g = group(protocol, AuthMode.Of(S(r[1])));
                var servers = (S(r[10]) ?? "").Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries).Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
                g.Users.Add(user);
                if (device.Length > 0) g.Devices.Add(device);
                foreach (var s in servers) g.Servers.Add(s);
                long requests = L(r[6]), failures = L(r[7]), first = L(r[8]), last = L(r[9]);
                g.Requests += requests; g.Failures += failures;
                if (first > 0 && (g.First == 0 || first < g.First)) g.First = first;
                if (last > g.Last) g.Last = last;
                string clientKey = user + "\n" + agent + "\n" + device;
                AuthClient c;
                if (!g.Clients.TryGetValue(clientKey, out c))
                {
                    g.Clients[clientKey] = c = new AuthClient { User = user, Client = details ? ClientFamily(protocol, agent, type) : null, Type = type, Device = device.Length == 0 ? null : device };
                    g.Order.Add(c);
                }
                if (c.Type == null) c.Type = type;
                if (details) foreach (var s in servers) c.Servers.Add(s);
                c.Requests += requests; c.Failures += failures; if (last > c.Last) c.Last = last;
            }
            foreach (var r in rows("SELECT protocol, auth_type, day" + clientsWhere + " GROUP BY protocol, auth_type, day;"))
                group(S(r[0]), AuthMode.Of(S(r[1]))).Days.Add(S(r[2]) ?? "");
            var result = new List<object[]>();
            foreach (var g in groups.Values.Where(x => x.Users.Count > 0).OrderBy(x => x.Protocol ?? "", StringComparer.OrdinalIgnoreCase).ThenByDescending(x => x.Users.Count).ThenBy(x => x.Mode, StringComparer.Ordinal))
                result.Add(new object[] { g.Protocol, g.Mode, AuthMode.OAuthPossible(g.Protocol), (long)g.Users.Count, (long)g.Clients.Count, (long)g.Devices.Count, g.Requests, g.Failures,
                    (long)g.Days.Count, local(g.First), local(g.Last), string.Join(", ", g.Servers),
                    details ? g.Order.Select(c => new object[] { c.User, c.Client, c.Type, c.Device, string.Join(", ", c.Servers), c.Requests, c.Failures, local(c.Last) }).ToList() : null });
            return result;
        }

        sealed class AuthGroup
        {
            public string Protocol, Mode;
            public long Requests, Failures, First, Last;
            public HashSet<string> Users = new HashSet<string>(StringComparer.Ordinal), Devices = new HashSet<string>(StringComparer.Ordinal), Days = new HashSet<string>(StringComparer.Ordinal);
            public SortedSet<string> Servers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            public Dictionary<string, AuthClient> Clients = new Dictionary<string, AuthClient>(StringComparer.Ordinal);
            public List<AuthClient> Order = new List<AuthClient>();
        }

        sealed class AuthClient
        {
            public string User, Client, Type, Device;
            public long Requests, Failures, Last;
            public SortedSet<string> Servers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        }

        // ------------------------------------------------------------------ build

        /// <summary>Name of the file that marks a report folder written by this tool.</summary>
        public const string ReportMark = ".exl-report";

        /// <summary>What a module of the report reads and writes: the datasets it may extend and the description it contributes to.</summary>
        internal sealed class ReportContext
        {
            public Store Store; public ReportRequest Request; public ReportResult Result;
            public List<Dataset> Sets;                           // the datasets of the report; a module may append columns or datasets
            public Dictionary<string, object> Ext;               // serialised as "ext" of the description
            public Func<long, object> Local; public string Day0, Day1;
        }

        // The modules of the report, implemented in their own files; without an implementation the calls are removed at compile time.
        static partial void ContributeDevices(ReportContext x);
        static partial void ContributeMailStatistics(ReportContext x);
        static partial void ContributeQueues(ReportContext x);
        static partial void ContributeOnboarding(ReportContext x);
        static partial void ContributeHealth(ReportContext x);
        // The figures of the views of the page (ext.views): each view writes its own key and reports its own failure.
        static partial void ContributeViewMail(ReportContext x);
        static partial void ContributeViewClient(ReportContext x);
        static partial void ContributeViewUsage(ReportContext x);
        static partial void ContributeViewHealth(ReportContext x);
        static partial void ContributeDecommission(ReportContext x);
        // The summary of the views, from the answers above.
        static partial void ContributeSummary(ReportContext x);
        // Last, on the finished datasets. Not guarded: an export that cannot be anonymised must not be written.
        static partial void ApplyAnonymisation(ReportContext x);

        /// <summary>
        /// Runs one module. A module that throws leaves the report complete: its entry of the description says it is not available and the reason
        /// is one warning of the result.
        /// </summary>
        internal static void RunContribution(ReportContext x, string module, Action contribute)
        {
            try { contribute(); }
            catch (Exception error)
            {
                string reason = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
                x.Ext[module] = new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", reason } };
                x.Result.Warnings.Add("The " + module + " part of the report is not available (" + reason + ").");
            }
        }

        /// <summary>The "views" entry of the description: one entry per view, each written by the module of its view.</summary>
        internal static Dictionary<string, object> ViewsExt(ReportContext x)
        {
            object existing;
            var views = x.Ext.TryGetValue("views", out existing) ? existing as Dictionary<string, object> : null;
            if (views == null) x.Ext["views"] = views = new Dictionary<string, object>(StringComparer.Ordinal);
            return views;
        }

        public static ReportResult Build(Store store, ReportRequest q)
        {
            if (q.MemoryBudgetMB < 64 || q.MemoryBudgetMB > 16384) throw new ArgumentOutOfRangeException("MemoryBudgetMB", "Report memory budget must be 64 to 16384 MB.");
            if (q.Parallelism < 0 || q.Parallelism > 16) throw new ArgumentOutOfRangeException("Parallelism", "Report parallelism must be 0 to 16.");
            if (q.MaxHtmlRows < 0) throw new ArgumentOutOfRangeException("MaxHtmlRows", "Report.MaxHtmlRows must be 0 (every row) or a row count.");
            if (q.SingleFileMaxMB < 1 || q.SingleFileMaxMB > 4096) throw new ArgumentOutOfRangeException("SingleFileMaxMB", "Report.SingleFileMaxMB must be 1 to 4096.");
            if (q.HtmlPackBytes < 1024) throw new ArgumentOutOfRangeException("HtmlPackBytes", "The HTML data file size must be at least 1 KB.");
            if (!new[] { "Auto", "SingleFile", "Folder" }.Contains(q.HtmlLayout ?? "", StringComparer.OrdinalIgnoreCase)) throw new ArgumentOutOfRangeException("HtmlLayout", "Report.HtmlLayout must be 'Auto', 'SingleFile' or 'Folder'.");
            var result = new ReportResult { Folder = q.OutputFolder, Title = q.Title, Edge = q.Edge, EdgeServers = q.EdgeServers ?? new string[0] };
            Directory.CreateDirectory(q.OutputFolder);
            // The mark of a folder this tool created: Report.RetentionDays removes no other folder.
            string mark = Path.Combine(q.OutputFolder, ReportMark);
            if (!File.Exists(mark))
                File.WriteAllText(mark, "Exchange Log Report: report folder\r\nCreated=" + DateTimeOffset.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture) + "\r\n", new UTF8Encoding(false));
            long previousCache = L(store.Query("PRAGMA cache_size;", null).Rows[0][0]);
            _steps = new List<KeyValuePair<double, string>>();
            _transcriptReads = 0; _transcriptBytes = 0;
            long scratchFree;
            result.ScratchFolder = ReportScratch.Folder(q.ScratchFolder, q.OutputFolder, out scratchFree);
            result.ScratchFreeBytes = scratchFree;
            var scratch = new ReportScratch(result.ScratchFolder, (long)q.MemoryBudgetMB * 1048576);
            var errors = new ReportErrors();
            bool snapshot = false;
            try
            {
                q.Scratch = scratch;
                store.Exec("PRAGMA cache_size=-" + (q.DatabaseCacheMB * 1024).ToString(CultureInfo.InvariantCulture) + ";");
                store.BeginReportSnapshot(); snapshot = true;
                Build(store, q, result);
                result.PeakBufferBytes = scratch.PeakBufferBytes;
                result.SpilledRows = scratch.SpilledRows;
                result.StagedRows = scratch.StagedRows;
                result.MemoryBudgetMB = q.MemoryBudgetMB;
                result.Parallelism = q.EffectiveParallelism;
                result.DatabaseCacheMB = q.DatabaseCacheMB;
                result.TranscriptReads = _transcriptReads;
                result.TranscriptBytes = _transcriptBytes;
            }
            catch (Exception error) { errors.Add(error); }
            finally
            {
                foreach (var error in scratch.WorkerFailures) errors.Add(error);
                q.Scratch = null;
                if (snapshot) errors.Run(store.EndReportSnapshot);
                errors.Run(() => store.Exec("PRAGMA cache_size=" + previousCache.ToString(CultureInfo.InvariantCulture) + ";"));
                errors.Run(() => result.Steps = _steps.OrderByDescending(x => x.Key).Select(x => x.Key.ToString("0.0", CultureInfo.InvariantCulture) + " s, " + x.Value).ToList());
                _steps = null;
                errors.Run(scratch.Dispose);
                result.ScratchPeakBytes = scratch.PeakFileBytes;
                // A complete report does not fail for a work file that another program still holds: a later run removes it.
                if (scratch.Leftover != null)
                {
                    if (errors.Count > 0) errors.Add(scratch.Leftover);
                    else result.Warnings.Add("The work file of the report could not be removed because another program holds it: " + scratch.WorkFile + ". A later run removes it once it is more than two hours old.");
                }
            }
            errors.ThrowIfAny();
            return result;
        }

        const int ContributionCacheKilobytes = 16384;

        static void Build(Store store, ReportRequest q, ReportResult result)
        {
            Directory.CreateDirectory(q.OutputFolder);
            var zone = q.Zone;
            string d0 = TimeUtil.Day(q.StartMs, zone), d1 = TimeUtil.Day(q.EndMs - 1, zone), d2 = TimeUtil.Day(q.EndMs + 86400000L, zone);
            Func<long, object> local = ms => ms > 0 ? (object)TimeUtil.ToLocalSeconds(ms, zone) : null;

            if (q.Progress != null) q.Progress("Client access failures");
            // ---- client access: failures and their resolution --------------------------------------
            var f = new Sql(); f.P["@t0"] = q.StartMs; f.P["@t1"] = q.EndMs; f.P["@d0"] = d0; f.P["@d2"] = d2;
            string fu = f.Users(q.Users, "e.user", "e.mailbox"), fs = f.Servers(q.Servers, "e.server");
            var lastSuccess = new Dictionary<string, long>(StringComparer.Ordinal);
            foreach (var r in Rows(store, "SELECT user, protocol, day, MAX(last_success_ms) FROM access_usage WHERE day >= @d0 AND day <= @d2 GROUP BY user, protocol, day;", f.P))
                lastSuccess[S(r[0]) + "|" + S(r[1]) + "|" + S(r[2])] = L(r[3]);
            bool withSuccesses = q.Detailed && q.Users.Any(u => !string.IsNullOrWhiteSpace(u));
            var issues = new Dataset("issues", "ClientAccess-Requests", q.Scratch) { Html = q.Detailed };
            foreach (var n in IssueColumns) { var p = n.Split(':'); issues.Add(p[0], p[1]); }
            var unresolvedByServer = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            var unresolvedByUser = new Dictionary<string, long>(StringComparer.Ordinal);
            var unresolvedDetail = new Dictionary<string, UnresolvedUser>(StringComparer.Ordinal);
            string issueSql = "SELECT " + IssueFields + IssueFrom +
                "WHERE e.time_ms >= @t0 AND e.time_ms < @t1" + fu + fs + (withSuccesses ? "" : " AND e.outcome <> 'Success'") + " ORDER BY e.time_ms;";
            Func<string, string, string, long> lastSuccessOf = (u, p, d) => { long x; return lastSuccess.TryGetValue(u + "|" + p + "|" + d, out x) ? x : 0; };
            foreach (var r in Rows(store, issueSql, f.P))
            {
                long t = L(r[0]);
                string server = S(r[1]), user = S(r[4]), protocol = S(r[3]);
                string after;
                string resolution = IssueResolution(r, zone, lastSuccessOf, out after);
                if (resolution == "Unresolved")
                {
                    long n;
                    unresolvedByServer.TryGetValue(server, out n); unresolvedByServer[server] = n + 1;
                    unresolvedByUser.TryGetValue(user ?? "", out n); unresolvedByUser[user ?? ""] = n + 1;
                    if (q.Detailed)
                    {
                        UnresolvedUser u;
                        if (!unresolvedDetail.TryGetValue(user ?? "", out u)) { u = new UnresolvedUser(); unresolvedDetail[user ?? ""] = u; }
                        u.Count++;
                        if (protocol != null) u.Protocols.Add(protocol);
                        if (server != null) u.Servers.Add(server);
                        if (t >= u.LastMs) { u.LastMs = t; u.LastError = FailureText(r[11], r[12], r[13], r[14], S(r[15])); }
                    }
                }
                issues.Rows.Add(IssueRow(r, local, resolution, after));
            }

            // ---- client access aggregates ------------------------------------------------------------
            if (q.Progress != null) q.Progress("Client access aggregates");
            var a = new Sql(); a.P["@d0"] = d0; a.P["@d1"] = d1;
            string au = a.Users(q.Users, "user", "mailbox"), asv = a.Servers(q.Servers, "server");
            string usageWhere = " FROM access_usage WHERE day >= @d0 AND day <= @d1" + au + asv;
            var daily = new Dictionary<string, DayStats>(StringComparer.OrdinalIgnoreCase);
            var servers = UsageByServer(sql => Rows(store, sql, a.P), usageWhere, daily);

            // ---- mail flow aggregates ----------------------------------------------------------------
            if (q.Progress != null) q.Progress("Mail flow aggregates");
            var m = new Sql(); m.P["@t0"] = q.StartMs; m.P["@t1"] = q.EndMs;
            string su = m.Users(q.Users, "mail_from", "rcpts"), ss = m.Servers(q.Servers, "server");
            string tu = m.Users(q.Users, "sender", "recipients"), ts = m.Servers(q.Servers, "server");
            string smtpWhere = " FROM smtp_transaction WHERE time_ms >= @t0 AND time_ms < @t1" + su + ss;
            string msgWhere = " FROM message_event WHERE time_ms >= @t0 AND time_ms < @t1" + tu + ts;
            foreach (var r in Rows(store, "SELECT server, direction, status, COUNT(*)" + smtpWhere + " GROUP BY server, direction, status;", m.P))
            {
                var s = Get(servers, S(r[0]));
                long n = L(r[3]);
                if (S(r[1]) == "Receive") s.SmtpIn += n; else s.SmtpOut += n;
                if (S(r[2]) == "Rejected") s.SmtpRejected += n;
            }
            foreach (var r in Rows(store, "SELECT time_ms/3600000, server, direction, COUNT(*)" + smtpWhere + " GROUP BY 1, 2, 3;", m.P))
            {
                var d = Get(daily, TimeUtil.Day(L(r[0]) * 3600000L, zone) + "|" + S(r[1]));
                if (S(r[2]) == "Receive") d.SmtpIn += L(r[3]); else d.SmtpOut += L(r[3]);
            }
            // Keep the covering source scan and chronology. Exact binary identities live in the bounded, disk-backed
            // report scratch database, not a hash-only set or an unbounded collection of managed strings.
            var msgRange = new Dictionary<string, long[]>(StringComparer.OrdinalIgnoreCase);
            using (var counts = new ExactMessageCounts(q.Scratch))
            {
            foreach (var r in Rows(store, "SELECT time_ms, server, event_id, COALESCE(message_id, internal_id)" + msgWhere + " ORDER BY time_ms;", m.P))
            {
                long t = L(r[0]);
                string server = S(r[1]) ?? "", ev = S(r[2]), id = S(r[3]);
                var s = Get(servers, server);
                if (ev == "DELIVER") s.Deliveries++; else if (ev == "FAIL" || ev == "DSN") s.MessageFailures++;
                long[] range;
                if (!msgRange.TryGetValue(server, out range)) msgRange[server] = new[] { t, t }; else range[1] = t;
                if (id == null) continue;
                counts.Add(server, t / 3600000L, id);
            }
            counts.Read((server, n) => Get(servers, server).Messages = n,
                (server, hour, n) => Get(daily, TimeUtil.Day(hour * 3600000L, zone) + "|" + server).Messages += n);
            }
            // Servers without client access (Edge Transport, mail flow only): activity dates and days from the mail flow.
            var flowRange = new List<KeyValuePair<string, long[]>>(msgRange);
            foreach (var r in Rows(store, "SELECT server, MIN(time_ms), MAX(time_ms)" + smtpWhere + " GROUP BY server;", m.P))
                flowRange.Add(new KeyValuePair<string, long[]>(S(r[0]), new[] { L(r[1]), L(r[2]) }));
            FinishServers(servers, daily, flowRange);

            // ---- servers dataset: every configured server appears, used or not --------------------------
            var serverSet = new Dataset("servers", "Servers");
            foreach (var n in ServerColumns) { var p = n.Split(':'); serverSet.Add(p[0], p[1]); }
            serverSet.Columns[16].Grid = false; serverSet.Columns[16].Csv = false;
            foreach (var row in ServerRows(servers, unresolvedByServer, q.ConfiguredServers, q.Servers, local, ServerProfiles.FunctionsOrNone(sql => store.Command(sql), q.EndMs), q.Edge ? null : q.EdgeServers)) serverSet.Rows.Add(row);
            // Summary of the e-mail (columns as above, before the Edge report drops the client access ones).
            result.ServerRows = serverSet.Rows.Select(r => (object[])r.Clone()).ToList();

            // ---- daily dataset ----------------------------------------------------------------------------
            var dailySet = new Dataset("daily", "Daily");
            foreach (var n in DailyColumns) { var p = n.Split(':'); dailySet.Add(p[0], p[1]); }
            foreach (var row in DailyRows(daily, d0, d1)) dailySet.Rows.Add(row);

            // ---- users dataset ----------------------------------------------------------------------------
            if (q.Progress != null) q.Progress("Users and clients");
            var userSet = new Dataset("users", "Users", q.Scratch);
            foreach (var n in UserColumns) { var p = n.Split(':'); userSet.Add(p[0], p[1]); }
            userSet.Columns[13].Grid = false; userSet.Columns[13].Csv = false;
            userSet.Columns[14].Grid = false; userSet.Columns[14].Csv = false;
            userSet.Columns[16].Grid = false; userSet.Columns[16].Csv = false;
            // Clients and devices: a CSV of their own, and the detail of each user in the HTML report.
            var clientSet = BuildClients(store, q, d0, d1, local);
            clientSet.Html = false;
            var clientsOf = new Dictionary<string, List<object[]>>(StringComparer.Ordinal);
            foreach (var c in clientSet.Rows) Get(clientsOf, S(c[0])).Add(DeviceRow(c));
            // The access_client rows of the clients dataset (same user and server filters).
            string clientsWhere = " FROM access_client WHERE day >= @d0 AND day <= @d1" + a.Users(q.Users, "user") + ServerFilter(q.Servers, a.P, "','||COALESCE(servers,'')||','");
            var identitiesOf = IdentityRows(store, sql => Rows(store, sql, a.P), local);
            foreach (var row in UserRows(sql => Rows(store, sql, a.P), usageWhere, unresolvedByUser, clientsOf, local, true, clientsWhere, identitiesOf)) userSet.Rows.Add(row);
            Dataset authenticationSet = null;
            if (!q.Edge)
            {
                authenticationSet = new Dataset("authentication", "Authentication", q.Scratch);
                foreach (var n in AuthenticationColumns) { var p = n.Split(':'); authenticationSet.Add(p[0], p[1]); }
                authenticationSet.Columns[12].Grid = false; authenticationSet.Columns[12].Csv = false;
                foreach (var row in AuthenticationRows(sql => Rows(store, sql, a.P), clientsWhere, local)) authenticationSet.Rows.Add(row);
            }

            // ---- detailed datasets ------------------------------------------------------------------------
            Dataset messageSet = null, smtpSet = null, sessionSet = null;
            if (q.Detailed)
            {
                if (!q.Edge)
                {
                    if (q.Progress != null) q.Progress("Client sessions");
                    sessionSet = BuildSessions(store, q, local);
                }
                if (q.Progress != null) q.Progress("Message journeys");
                messageSet = BuildMessages(store, q, tu, su, ts, m.P, local);
                if (q.UnknownMessageEvents.Count > 0)
                    result.Notes.Add("The message tracking logs hold events this report does not know: " + string.Join(", ", q.UnknownMessageEvents.OrderByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal).Take(10).Select(x => x.Key + " (" + x.Value.ToString("N0", CultureInfo.InvariantCulture) + ")")) + ". They are shown by their name and do not change any result.");
                smtpSet = BuildSmtp(store, q, su, ss, m.P, local);
                smtpSet.Html = false;
            }
            var detailWatch = System.Diagnostics.Stopwatch.StartNew();
            if (q.Progress != null) q.Progress("SMTP client/destination details");
            var smtpClientSet = BuildSmtpClients(store, q, su, ss, m.P, local);
            // A report of both roles lists the destinations of its Edge servers only: the Mailbox servers send through the connectors of their own.
            string edgeScope = q.Edge ? ss : (q.EdgeServers ?? new string[0]).Length == 0 ? null : m.Servers((q.EdgeServers ?? new string[0]).Where(e => q.Servers.Length == 0 || q.Servers.Contains(e, StringComparer.OrdinalIgnoreCase)).ToArray(), "server");
            var smtpDestinationSet = edgeScope == null || (!q.Edge && edgeScope.Length == 0) ? null : BuildSmtpDestinations(store, q, su, edgeScope, m.P, local);
            Timed(detailWatch, smtpClientSet.Rows.Count + (smtpDestinationSet == null ? 0 : smtpDestinationSet.Rows.Count), "SMTP client/destination details");
            var operationSet = q.Users.Any(u => !string.IsNullOrWhiteSpace(u)) ? null : BuildOperations(store, q, d0, d1);

            // ---- notes ------------------------------------------------------------------------------------
            if (q.DetailCutoffMs > q.StartMs)
                result.Notes.Add((q.Edge ? "SMTP transcripts are kept " : "Request-level failures, client sessions and SMTP transcripts are kept ") + Math.Round((DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - q.DetailCutoffMs) / 86400000.0) +
                    " days: before " + TimeUtil.Format(q.DetailCutoffMs, zone, "yyyy-MM-dd HH:mm") + " the report shows the daily aggregates only.");
            if (q.Edge)
                result.Notes.Add("Edge Transport report: SMTP protocol logs and message tracking of " + string.Join(", ", q.EdgeServers) + ". An Edge Transport server has no client access (no IIS, HttpProxy, MAPI, ActiveSync, POP or IMAP).");
            else
            {
                if (TimeUtil.ToLocal(q.StartMs, zone).TimeOfDay != TimeSpan.Zero || TimeUtil.ToLocal(q.EndMs, zone).TimeOfDay != TimeSpan.Zero)
                    result.Notes.Add("Client access usage is aggregated per day: the first and last day of the period are counted as whole days.");
                if (operationSet == null) result.Notes.Add("Operations are measured per server, not per user: the Operations view is not built when the report is filtered on users.");
            }

            // ---- files ------------------------------------------------------------------------------------
            List<Dataset> sets;
            if (q.Edge)
            {
                // Client access columns mean nothing on an Edge Transport server: left out of the files.
                var clientAccess = new[] { "Real users", "Requests", "Failed requests", "Unresolved failures", "Protocols", "Protocol detail" };
                DropColumns(serverSet, clientAccess);
                DropColumns(dailySet, clientAccess);
                sets = new List<Dataset> { serverSet, dailySet, smtpClientSet, smtpDestinationSet };
                if (q.Detailed) { sets.Add(messageSet); sets.Add(smtpSet); }
            }
            else
            {
                sets = new List<Dataset> { serverSet, dailySet, userSet, clientSet };
                if (operationSet != null) sets.Add(operationSet);
                sets.Add(authenticationSet);
                sets.Add(smtpClientSet);
                if (smtpDestinationSet != null) sets.Add(smtpDestinationSet);
                if (q.Detailed) { sets.Add(sessionSet); sets.Add(issues); sets.Add(messageSet); sets.Add(smtpSet); }
            }
            var context = new ReportContext { Store = store, Request = q, Result = result, Sets = sets, Ext = result.Ext, Local = local, Day0 = d0, Day1 = d1 };
            // The contributions read the store through a small page cache: what the datasets cached is released first.
            store.Exec("PRAGMA shrink_memory;");
            store.Exec("PRAGMA cache_size=-" + Math.Min(ContributionCacheKilobytes, q.DatabaseCacheMB * 1024).ToString(CultureInfo.InvariantCulture) + ";");
            try
            {
                RunContribution(context, "devices", () => ContributeDevices(context));
                RunContribution(context, "mailStatistics", () => ContributeMailStatistics(context));
                RunContribution(context, "queues", () => ContributeQueues(context));
                RunContribution(context, "onboarding", () => ContributeOnboarding(context));
                RunContribution(context, "health", () => ContributeHealth(context));
                ContributeViewMail(context);
                ContributeViewClient(context);
                ContributeViewUsage(context);
                ContributeViewHealth(context);
                RunContribution(context, "decommission", () => ContributeDecommission(context));
                ContributeSummary(context);
            }
            finally { store.Exec("PRAGMA cache_size=-" + (q.DatabaseCacheMB * 1024).ToString(CultureInfo.InvariantCulture) + ";"); }
            ApplyAnonymisation(context);
            foreach (var d in sets) result.Schema[d.Name] = d.Columns.ToArray();
            foreach (var d in sets) result.Counts[d.Name] = d.Rows.Count;
            if (q.Detailed) result.Highlights = BuildHighlights(q, unresolvedDetail, sessionSet, smtpClientSet, smtpDestinationSet, authenticationSet);
            if (q.Anonymise) AnonymiseHighlights(context);
            if (sessionSet != null && sets.Contains(sessionSet))
                result.Counts["sessionsWithFailures"] = sessionSet.SessionsWithFailures;
            if (messageSet != null && sets.Contains(messageSet))
                result.Counts["messagesRefusedSmtp"] = messageSet.RefusedBeforeMessage;
            // The rows of a dataset that is also written to the HTML report are read once: the CSV file is written by the pass over the same rows.
            Func<Dataset, string> csvPath = d => Path.Combine(q.OutputFolder, q.FilePrefix + "-" + d.FileName + ".csv");
            Dictionary<string, CsvSink> csvOfHtml = null;
            var csvFiles = new Dictionary<string, ReportFile>(StringComparer.Ordinal);
            ReportFile accessFile = null;
            try
            {
                if (q.WriteCsv)
                {
                    if (q.Progress != null) q.Progress("CSV exports");
                    var csvWatch = System.Diagnostics.Stopwatch.StartNew();
                    if (q.WriteHtml) csvOfHtml = new Dictionary<string, CsvSink>(StringComparer.Ordinal);
                    foreach (var d in sets)
                    {
                        if (csvOfHtml != null && d.Html) csvOfHtml[d.Name] = new CsvSink(d, csvPath(d), q.CsvDelimiter);
                        else csvFiles[d.Name] = WriteCsv(d, csvPath(d), q.CsvDelimiter);
                    }
                    Timed(csvWatch, sets.Where(x => csvFiles.ContainsKey(x.Name)).Sum(x => (long)x.Rows.Count), "CSV files of the datasets");
                    string accessPath = Path.Combine(q.OutputFolder, q.FilePrefix + "-ClientAccess-Daily.csv");
                    // The daily client access file is read from the database, not from the datasets: an anonymised export does not write it.
                    if (!q.Edge && !q.Anonymise) accessFile = WriteAccessCsv(store, accessPath, q.CsvDelimiter, "SELECT day, server, user, mailbox, protocol, requests, successes, client_errors, server_errors, slow, bytes_in, bytes_out, CASE WHEN requests > 0 THEN total_ms / requests END, max_ms, first_ms, last_ms, client_ip, user_agent" + usageWhere + " ORDER BY day, server, user, protocol;", a.P, zone);
                }
                ReportFile htmlFile = null;
                if (q.WriteHtml)
                {
                    if (q.Progress != null) q.Progress("HTML compression");
                    result.HtmlPath = Path.Combine(q.OutputFolder, q.FilePrefix + ".html");
                    var htmlWatch = System.Diagnostics.Stopwatch.StartNew();
                    htmlFile = WriteHtml(store, q, sets, result, result.HtmlPath, csvOfHtml, csvFiles);
                    Timed(htmlWatch, sets.Where(x => x.Html).Sum(x => q.MaxHtmlRows > 0 ? (long)Math.Min(x.Rows.Count, q.MaxHtmlRows) : x.Rows.Count), "HTML file");
                }
                if (q.WriteCsv)
                {
                    foreach (var d in sets)
                    {
                        var file = csvFiles[d.Name];
                        result.Files.Add(file);
                        result.Counts[d.Name] = file.Rows;
                    }
                    if (accessFile != null) result.Files.Add(accessFile);
                }
                if (htmlFile != null) result.Files.Add(htmlFile);
            }
            finally
            {
                if (csvOfHtml != null) foreach (var sink in csvOfHtml.Values) sink.Dispose();
            }
        }

        // ------------------------------------------------------------------ main problems (e-mail summary)

        sealed class UnresolvedUser
        {
            public long Count, LastMs;
            public string LastError;
            public SortedSet<string> Protocols = new SortedSet<string>(StringComparer.OrdinalIgnoreCase), Servers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        }

        /// <summary>"401.1 Win32 1326", "200 back end 503 DeviceNotProvisioned": what failed, as short as possible.</summary>
        static string FailureText(object status, object sub, object win32, object backEnd, string errorCode)
        {
            var sb = new StringBuilder();
            if (status != null) { sb.Append(L(status)); if (sub != null && L(sub) != 0) sb.Append('.').Append(L(sub)); }
            if (win32 != null && L(win32) != 0) sb.Append(" Win32 ").Append(L(win32));
            if (backEnd != null && L(backEnd) != 0 && L(backEnd) != L(status)) sb.Append(" back end ").Append(L(backEnd));
            if (!string.IsNullOrWhiteSpace(errorCode)) sb.Append(' ').Append(errorCode.Length > 60 ? errorCode.Substring(0, 60) + "..." : errorCode);
            return sb.ToString().Trim();
        }

        static string Cell(object v, int max = 70)
        {
            string s = S(v) ?? "";
            s = s.Replace("\r", " ").Replace("\n", " ").Trim();
            return s.Length > max ? s.Substring(0, max) + "..." : s;
        }

        static string LocalText(object localSeconds)
        {
            return localSeconds == null ? "" : DateTimeOffset.FromUnixTimeSeconds(L(localSeconds)).UtcDateTime.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture);
        }

        static List<object[]> TopRows(IEnumerable<object[]> rows, Comparison<object[]> compare, out long total)
        {
            total = 0;
            var top = new List<object[]>(11);
            foreach (var row in rows)
            {
                total++;
                KeepTopRow(top, row, compare);
            }
            return top;
        }

        static void KeepTopRow(List<object[]> top, object[] row, Comparison<object[]> compare)
        {
            int i = top.FindIndex(x => compare(row, x) < 0);
            if (i < 0) i = top.Count;
            if (i >= 10) return;
            top.Insert(i, row);
            if (top.Count > 10) top.RemoveAt(10);
        }

        static int SessionSeverity(string outcome) { return outcome == "Failed" ? 0 : outcome == "Failed at end" ? 1 : outcome == "Intermittent errors" ? 2 : 9; }

        /// <summary>
        /// The main problems of a Detailed report, 10 per kind, worst first: users with unresolved failures, client
        /// sessions that failed (Failed, Failed at end, Intermittent errors; Recovered sessions are left out), SMTP
        /// clients with refused or deferred transactions, and on an Edge report the SMTP destinations with failures.
        /// </summary>
        static List<ReportHighlight> BuildHighlights(ReportRequest q, Dictionary<string, UnresolvedUser> unresolved, Dataset sessions, Dataset smtpClients, Dataset destinations,
            Dataset authentication)
        {
            var list = new List<ReportHighlight>();
            if (!q.Edge)
            {
                var users = new ReportHighlight { Title = "Users with unresolved failures", Hint = "Failed requests not followed by a success of the same user and protocol.", Columns = new[] { "User", "Unresolved", "Protocols", "Servers", "Last failure", "Last error" } };
                users.Total = unresolved.Count;
                foreach (var kv in unresolved.OrderByDescending(x => x.Value.Count).ThenBy(x => x.Key, StringComparer.Ordinal).Take(10))
                    users.Rows.Add(new[] { Cell(kv.Key, 50), kv.Value.Count.ToString("N0", CultureInfo.InvariantCulture), string.Join(", ", kv.Value.Protocols), string.Join(", ", kv.Value.Servers),
                        TimeUtil.Format(kv.Value.LastMs, q.Zone, "yyyy-MM-dd HH:mm"), Cell(kv.Value.LastError) });
                list.Add(users);

                if (sessions != null)
                {
                    int iStart = sessions.Columns.FindIndex(x => x.Name == "Start"), iOutcome = sessions.Columns.FindIndex(x => x.Name == "Outcome"), iUser = sessions.Columns.FindIndex(x => x.Name == "User");
                    int iProtocol = sessions.Columns.FindIndex(x => x.Name == "Protocol"), iClient = sessions.Columns.FindIndex(x => x.Name == "Client"), iRequests = sessions.Columns.FindIndex(x => x.Name == "Requests");
                    int iFailures = sessions.Columns.FindIndex(x => x.Name == "Failures"), iError = sessions.Columns.FindIndex(x => x.Name == "Last error");
                    var h = new ReportHighlight { Title = "Client sessions that failed", Hint = "Failed, failed at end or intermittent errors (recovered sessions are not listed).", Columns = new[] { "User", "Client", "Outcome", "Failures", "Start", "Last error" } };
                    h.Total = sessions.FailedSessionCount;
                    foreach (var r in sessions.FailureSample)
                        h.Rows.Add(new[] { Cell(r[iUser], 50), Cell(S(r[iProtocol]) + " " + S(r[iClient]), 50), S(r[iOutcome]), L(r[iFailures]).ToString("N0", CultureInfo.InvariantCulture) + " / " + L(r[iRequests]).ToString("N0", CultureInfo.InvariantCulture),
                            LocalText(r[iStart]), Cell(r[iError]) });
                    list.Add(h);
                }

                if (authentication != null)
                {
                    // One row per protocol with users on Basic (the authentication rows are one per protocol and mode), most users first.
                    var basic = authentication.Rows.Where(r => S(r[1]) == "Basic").OrderByDescending(r => L(r[3])).ThenBy(r => S(r[0]), StringComparer.OrdinalIgnoreCase).ToList();
                    var h = new ReportHighlight { Title = "Users on Basic authentication", Hint = "Clients that send a user name and password with every request: ActiveSync devices and applications to move to OAuth.", Columns = new[] { "Protocol", "Users", "Devices", "Requests", "Last seen" } };
                    h.Total = basic.Count;
                    foreach (var r in basic.Take(10))
                        h.Rows.Add(new[] { S(r[0]), L(r[3]).ToString("N0", CultureInfo.InvariantCulture), L(r[5]).ToString("N0", CultureInfo.InvariantCulture), L(r[6]).ToString("N0", CultureInfo.InvariantCulture), LocalText(r[10]) });
                    list.Add(h);
                }
            }
            if (smtpClients != null)
            {
                long total;
                var refused = TopRows(smtpClients.Rows.Where(r => L(r[6]) + L(r[7]) > 0), (a, b) =>
                {
                    int c = (L(b[6]) + L(b[7])).CompareTo(L(a[6]) + L(a[7]));
                    return c != 0 ? c : L(b[4]).CompareTo(L(a[4]));
                }, out total);
                var h = new ReportHighlight { Title = "SMTP clients with refused or deferred mail", Hint = "Applications, devices or servers whose messages were rejected or deferred.", Columns = new[] { "Client", "Transactions", "Rejected", "Deferred", "Last seen", "Last error" } };
                h.Total = total;
                foreach (var r in refused)
                    h.Rows.Add(new[] { Cell(S(r[0]) + (string.IsNullOrEmpty(S(r[1])) ? "" : " (" + S(r[1]) + ")"), 60), L(r[4]).ToString("N0", CultureInfo.InvariantCulture), L(r[6]).ToString("N0", CultureInfo.InvariantCulture),
                        L(r[7]).ToString("N0", CultureInfo.InvariantCulture), LocalText(r[14]), Cell(r[15]) });
                list.Add(h);
            }
            if (destinations != null)
            {
                long total;
                var failing = TopRows(destinations.Rows.Where(r => L(r[6]) + L(r[7]) > 0),
                    (a, b) => (L(b[6]) + L(b[7])).CompareTo(L(a[6]) + L(a[7])), out total);
                var h = new ReportHighlight { Title = "SMTP destinations with failures", Hint = "Remote servers that deferred or refused mail sent by the Edge Transport servers.", Columns = new[] { "Destination", "Transactions", "Deferred", "Failed", "Last seen", "Last error" } };
                h.Total = total;
                foreach (var r in failing)
                    h.Rows.Add(new[] { Cell(S(r[0]) + (string.IsNullOrEmpty(S(r[1])) ? "" : " (" + S(r[1]) + ")"), 60), L(r[4]).ToString("N0", CultureInfo.InvariantCulture), L(r[6]).ToString("N0", CultureInfo.InvariantCulture),
                        L(r[7]).ToString("N0", CultureInfo.InvariantCulture), LocalText(r[13]), Cell(r[14]) });
                list.Add(h);
            }
            return list;
        }

        // ------------------------------------------------------------------ messages: one row per message

        static Dataset BuildMessages(Store store, ReportRequest q, string userFilter, string smtpUserFilter, string serverFilter, Dictionary<string, object> p, Func<long, object> local)
        {
            var set = new Dataset("messages", "Messages", q.Scratch);
            q.UnknownMessageEvents.Clear();
            foreach (var n in new[] { "First event:time", "Last event:time", "Duration:text", "Status:text", "Sender:text", "Recipients:list", "Recipient count:num",
                "Delivered:num", "Failed:num", "Subject:text", "Size (KB):num", "Direction:text", "Servers:text", "Events:text", "SMTP sessions:num",
                "Message ID:text", "Route:steps", "SMTP transcripts:steps",
                "Result:text", "Family:text", "Result code:num", "Sendings:num", "Marks:text", "Status (3.1):text", "Recipient results:text", "Report of:text", "Reported by:text",
                "Chronology:steps", "Deferrals:num" })
            { var x = n.Split(':'); set.Add(x[0], x[1]); }
            set.Columns[16].Grid = false; set.Columns[16].Csv = q.IncludeRoutingDetails;
            set.Columns[17].Grid = false; set.Columns[17].Csv = false;
            // The result of the message: appended after the 3.1 columns, which keep their place. Status is the final result as a pill and Status (3.1) the
            // word of the earlier rules; the recipients' own results, the links to the reports and the chronology are detail columns for the page.
            // Family says what Result says: it is not a column of the grid; the CSV keeps it.
            set.Columns[19].Grid = false;
            set.Columns[20].Grid = false;
            set.Columns[23].Grid = false;
            set.Columns[24].Grid = false; set.Columns[24].Csv = false;
            set.Columns[25].Grid = false;
            set.Columns[26].Grid = false;
            set.Columns[27].Grid = false; set.Columns[27].Csv = false;
            string selection = "SELECT msg_hash,message_id FROM message_event WHERE time_ms >= @t0 AND time_ms < @t1 AND message_id IS NOT NULL" + userFilter + serverFilter;

            // Only compact metadata is staged (the recipients of a conversation only when the route is built: they pair a
            // conversation with its tracking RECEIVE, as Serve does). Source reads keep the existing binary indexes;
            // case-insensitive matching is indexed in the private scratch database, not in the source.
            var links = new MessageSmtpLinks(q.Scratch);
            var rules = MailFlowRules.Read(sql => store.Command(sql));
            string smtpColumns = "message_id,time_ms,end_ms,server,direction,role,connector,remote_ep,local_ep,helo,tls,auth,mail_from,rcpt_count,status,response," +
                (q.IncludeRoutingDetails && q.WriteHtml ? "CASE WHEN transcript IS NOT NULL THEN id END" : "NULL") +
                ",session_id," + SmtpAuthView.Columns + ",internal_id," + (q.IncludeRoutingDetails ? "rcpts" : "NULL");
            string smtpSql = "SELECT " + smtpColumns + " FROM smtp_transaction WHERE (msg_hash,message_id) IN (" + selection + ") ORDER BY message_id,id;";
            foreach (var row in Rows(store, smtpSql, p)) links.Add(row);
            // Sessions whose Message-ID has no message of its own in the period: one that differs from a message's by letter case can still belong to it
            // (SessionOwners decides). At most MaxOrphans are read, the first ones.
            var owners = new SessionOwners(store, p);
            foreach (var row in Rows(store, "SELECT " + smtpColumns + " FROM smtp_transaction WHERE time_ms >= @t0 AND time_ms < @t1 AND message_id IS NOT NULL AND msg_hash IS NOT NULL AND NOT EXISTS (SELECT 1 FROM message_event e WHERE e.msg_hash = smtp_transaction.msg_hash AND e.message_id = smtp_transaction.message_id) ORDER BY id LIMIT " + SessionOwners.MaxOrphans + ";", p))
                owners.AddOrphan(row);
            Journey j = null;
            // What the result of a message reads besides its events: the proof rules, the Discover snapshots, the end of the logs of each server.
            var ends = TrackingEnds(store);
            var results = new ResultContext {
                Rules = rules, Directory = DirectoryLookup.Read(store), ExpiryMs = q.MessageExpiryMs > 0 ? q.MessageExpiryMs : 172800000L, Zone = q.Zone,
                EndOfLogsMs = ends.Count == 0 ? 0 : ends.Values.Max(),
                EndOfLogsOf = server => { long end; return server != null && ends.TryGetValue(server, out end) ? end : 0; } };
            results.EdgeAsOf = results.Directory.EdgeAsOf;
            // What the chronology data of every message reads besides its events. The page composes the chronology when a message is opened.
            var chronology = q.IncludeRoutingDetails && q.WriteHtml ? ChronologySettings.Create(rules, results.Directory) : null;
            // A report names its original in its reference: the original is linked to it, and its row waits (up to a limit) until every message has been read.
            var reportedBy = new Dictionary<string, string>(StringComparer.Ordinal);
            results.ReportedBy = id => { string report; return id != null && reportedBy.TryGetValue(id, out report) ? report : null; };
            var held = new List<HeldMessageRow>();
            // Events without a Message-ID (a deferral, an agent step) belong to the message whose server and internal number they carry: read once, up to a limit,
            // and attached to the journey that names the same pair.
            var unnumbered = new Dictionary<string, List<object[]>>(StringComparer.OrdinalIgnoreCase);
            foreach (var r in Rows(store, "SELECT message_id,time_ms,server,event_id,source,internal_id,sender,recipients,recipient_status,recipient_count,total_bytes,subject,client_ip,client_host,server_host,connector,source_context,directionality,related_recipient,reference,server_ip,network_id,custom_data FROM message_event WHERE time_ms >= @t0 AND time_ms < @t1 AND message_id IS NULL AND internal_id IS NOT NULL" + serverFilter + " ORDER BY " + MessageEventOrder.SqlOrder + " LIMIT 100000;", p))
            {
                string key = S(r[2]) + "|" + S(r[5]);
                List<object[]> list;
                if (!unnumbered.TryGetValue(key, out list)) { list = new List<object[]>(); unnumbered[key] = list; }
                list.Add(r);
            }
            var pending = new List<PendingMessage>(ClassifyBatch);
            Action complete = () =>
            {
                if (pending.Count == 0) return;
                int degree = Math.Min(q.EffectiveParallelism, pending.Count);
                if (degree > 1)
                    System.Threading.Tasks.Parallel.For(0, pending.Count, new System.Threading.Tasks.ParallelOptions { MaxDegreeOfParallelism = degree }, i => pending[i].Result = ResultModel.ClassifyJourney(pending[i].J, results));
                else
                    foreach (var m in pending) m.Result = ResultModel.ClassifyJourney(m.J, results);
                foreach (var m in pending)
                {
                    var result = m.Result;
                    result.Marks |= m.Linked;
                    m.J.Result = result;
                    foreach (var unknown in result.UnknownEvents) { long n; q.UnknownMessageEvents.TryGetValue(unknown.Key, out n); q.UnknownMessageEvents[unknown.Key] = n + unknown.Value; }
                    if (result.ReportOf != null && reportedBy.Count < 100000) reportedBy[result.ReportOf] = m.J.MessageId;
                    // The row of a message whose report is not known yet waits: its chronology and its Reported by cell name the report.
                    if ((result.Marks & MessageMarks.HasReport) != 0 && result.ReportedBy == null && held.Count < 20000) held.Add(new HeldMessageRow { Message = m, Time = m.J.First, Id = m.J.MessageId });
                    else set.Rows.Add(JourneyRow(m.J, m.Sessions, q, local, rules, null, results, m.Linked, null, chronology, result), m.J.First, 0);
                }
                pending.Clear();
            };            Action flush = () =>
            {
                if (j == null) return;
                MessageMarks linked;
                var sessions = owners.Link(j.MessageId, links.Read(j.MessageId), out linked);
                if (unnumbered.Count > 0)
                {
                    var seenPairs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var e in j.Events)
                    {
                        string pair = S(e[2]) + "|" + S(e[5]);
                        List<object[]> more;
                        if (S(e[5]) != null && seenPairs.Add(pair) && unnumbered.TryGetValue(pair, out more)) { j.Attached.AddRange(more); unnumbered.Remove(pair); }
                    }
                }
                // The row, with the route and the chronology that read the result, when the batch is full (batches are classified in parallel).
                pending.Add(new PendingMessage { J = j, Sessions = sessions, Linked = linked });
                if (pending.Count >= ClassifyBatch) complete();            };
            foreach (var r in Rows(store, "SELECT message_id,time_ms,server,event_id,source,internal_id,sender,recipients,recipient_status,recipient_count,total_bytes,subject,client_ip,client_host,server_host,connector,source_context,directionality,related_recipient,reference,server_ip,network_id,custom_data FROM message_event WHERE (msg_hash,message_id) IN (" + selection + ") ORDER BY message_id," + MessageEventOrder.SqlOrder + ";", p))
            {
                string id = S(r[0]);
                if (j == null || !string.Equals(j.MessageId, id, StringComparison.Ordinal))
                {
                    flush();
                    j = new Journey { MessageId = id, First = L(r[1]) };
                }
                j.Last = L(r[1]);
                if (j.Sender == null) j.Sender = S(r[6]);
                if (j.Subject == null) j.Subject = S(r[11]);
                if (j.Direction == null) j.Direction = S(r[17]);
                j.Size = Math.Max(j.Size, L(r[10]));
                j.MaxCount = Math.Max(j.MaxCount, L(r[9]));
                j.Events.Add(r);
            }
            flush();
            complete();
            foreach (var h in held)
            {
                string report;
                if (reportedBy.TryGetValue(h.Id, out report)) h.Message.Result.ReportedBy = report;
                set.Rows.Add(JourneyRow(h.Message.J, h.Message.Sessions, q, local, rules, null, results, h.Message.Linked, null, chronology, h.Message.Result), h.Time, 0);
            }
            links.Dispose();
            // Mail refused during the SMTP conversation (relay denied, unknown recipient, size...): no Message-ID,
            // no tracking event. One row each, so that every message problem is in the same view.
            foreach (var r in Rows(store, "SELECT time_ms,end_ms,server,role,connector,remote_ep,helo,tls,auth,mail_from,rcpts,status,response," +
                (q.IncludeRoutingDetails && q.WriteHtml ? "CASE WHEN transcript IS NOT NULL THEN id END" : "NULL") + ",session_id," + SmtpAuthView.Columns + " FROM smtp_transaction " +
                "WHERE time_ms >= @t0 AND time_ms < @t1 AND direction='Receive' AND message_id IS NULL AND status <> 'Accepted'" + smtpUserFilter + serverFilter + RefusedMailOrder, p))
            {
                long t = L(r[0]), end = r[1] == null ? t : L(r[1]);
                var rcpts = (S(r[10]) ?? "").Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries).Where(x => x.Trim().Length > 0).ToArray();
                string status = S(r[11]) == "Deferred" ? "Deferred (SMTP)" : S(r[11]) == "Rejected" ? "Rejected (SMTP)" : "Not completed (SMTP)";
                var parts = new List<string>();
                if (S(r[5]) != null) parts.Add("remote " + S(r[5]));
                if (S(r[4]) != null) parts.Add(S(r[4]));
                if (S(r[6]) != null) parts.Add("HELO " + S(r[6]));
                if (S(r[7]) != null) parts.Add(S(r[7]));
                if (S(r[8]) != null) parts.Add("auth " + S(r[8]));
                AddAuthentication(parts, SmtpAuthView.Fields(r, 15), S(r[9]));
                if (S(r[12]) != null) parts.Add(S(r[12]));
                var route = new List<object[]> { new object[] { local(t), S(r[2]), "SMTP Receive" + (S(r[3]) != null ? " (" + S(r[3]) + ")" : ""), S(r[11]), string.Join(" | ", parts), 1L, t } };
                var transcripts = new List<object[]>();
                if (r[13] != null) transcripts.Add(new object[] { local(t), S(r[2]), "Receive " + S(r[14]), new TranscriptRef(L(r[13])) });
                var refused = ResultModel.ClassifySmtp(S(r[11]), S(r[12]));
                set.RefusedBeforeMessage++;
                set.Rows.Add(new object[] {
                    local(t), local(end), TimeUtil.Duration((end - t) / 1000.0), ResultModel.Label(refused.Code), S(r[9]), rcpts.Select(x => x + " (" + S(r[11]) + ")").ToArray(),
                    (long)rcpts.Length, 0L, status == "Rejected (SMTP)" ? (long)rcpts.Length : 0L, null, null, "Incoming (SMTP)", S(r[2]), "SMTP " + S(r[11]), 1L,
                    null, q.IncludeRoutingDetails ? route : new List<object[]>(), transcripts,
                    refused.Headline, ResultModel.FamilyLabel(refused.Family), (long)(int)refused.Code, 1L, "", status, "[]", null, null, null, 0L }, t, 0);
            }
            set.Rows.SortByTime();
            return set;
        }

        /// <param name="clock">Wall-clock text of a UTC time as the steps show it; by default derived from <paramref name="local"/> (seconds on the caller's clock).</param>
        /// <param name="rules">The stored rules of the external status (MailFlowRules.Read of the database the events come from).</param>
        /// <param name="results">The context of the result model: with it the row also carries the result of the message (the cells after the 3.1 ones); without it the row is the 3.1 row.</param>
        /// <param name="extraMarks">Marks the caller knows (a session linked ignoring case).</param>
        /// <param name="seen">Receives the result of the message.</param>
        /// <param name="chronology">The settings of the chronology data: with them (and a result) the row also carries the data of the chronology of the message, built from the same events as the route.</param>
        /// <param name="classified">The result of the message when the caller has already classified it (a batch is classified in parallel). Without a <paramref name="results"/> the row stays the 3.1 row and the chronology is in Journey.Chronology.</param>
        static object[] JourneyRow(Journey j, List<object[]> sessions, ReportRequest q, Func<long, object> local, MailFlowRules rules, Func<long, string> clock = null,
            ResultContext results = null, MessageMarks extraMarks = MessageMarks.None, Action<MessageResult> seen = null,
            ChronologySettings chronology = null, MessageResult classified = null)
        {
            MessageResult outcome = classified;
            if (outcome == null && results != null) outcome = ResultModel.ClassifyJourney(j, results);
            if (outcome != null)
            {
                outcome.Marks |= extraMarks;
                j.Result = outcome;
            }
            string chronologyJson = null;
            var summary = new JourneySummary { Rules = rules };
            // e: 14 server_host, 15 connector, 20 server_ip
            foreach (var e in j.Events) summary.Add(S(e[2]), S(e[3]) ?? "", S(e[7]), S(e[8]), S(e[18]), S(e[15]), MailFlowRules.PeerKey(S(e[14]), S(e[20])));
            var steps = new List<object[]>();
            if (q.IncludeRoutingDetails)
            {
                // The servers whose logs are available: the configured ones and every server the message itself went through.
                var collected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var n in q.ConfiguredServers ?? new string[0]) collected.Add(RouteBuilder.Short(n));
                foreach (var e in j.Events) collected.Add(RouteBuilder.Short(S(e[2])));
                steps = RouteBuilder.Build(j, sessions, collected, local, clock ?? (ms => ClockOfSeconds(L(local(ms)))), outcome == null ? null : chronology, outcome, out chronologyJson);
                j.Chronology = chronologyJson;
            }
            var transcripts = new List<object[]>();
            if (sessions != null)
                foreach (var s in sessions)
                    if (s[16] != null)
                        transcripts.Add(new object[] { local(L(s[1])), S(s[3]), S(s[4]) + " " + S(s[17]), new TranscriptRef(L(s[16])) });
            var row = summary.Row(j, sessions == null ? 0L : sessions.Count, local, steps, transcripts);
            if (results == null) return row;
            var withResult = WithResult(row, outcome, extraMarks, q.IncludeRoutingDetails, local, chronologyJson);
            if (seen != null) seen(outcome);
            return withResult;
        }

        /// <summary>
        /// The row of a message with its result: Status becomes the final result as a pill, Recipients carries the pill of each recipient, and the cells
        /// Result (the sentence), Family, Result code, Sendings, Marks, Status (3.1), Recipient results, Report of, Reported by, Chronology and Deferrals follow the 3.1 cells.
        /// The counts of the 3.1 cells (Delivered, Failed...) are those of the earlier rules.
        /// </summary>
        static object[] WithResult(object[] row, MessageResult result, MessageMarks extraMarks, bool details, Func<long, object> local, string chronology)
        {
            result.Marks |= extraMarks;
            var all = new object[row.Length + 11];
            Array.Copy(row, all, row.Length);
            int c = row.Length;
            all[c + 5] = row[3];                                                                  // Status (3.1)
            if (result.Family != ResultFamily.None) all[3] = ResultModel.Label(result.Code);
            var latest = result.SendingList.Count == 0 ? null : result.SendingList[result.SendingList.Count - 1].All;
            if (latest != null)
            {
                var names = new List<string>(latest.Count);
                List<string> aliases = null;
                foreach (var x in latest)
                {
                    if (x.Address == null) continue;
                    if (x.Counted) names.Add(ResultModel.FamilyOf(x.Code) == ResultFamily.Delivered ? x.Address : x.Address + " (" + ResultModel.Label(x.Code) + ")");
                    else (aliases ?? (aliases = new List<string>())).Add(x.Address + " (" + (x.Code == ResultCode.ListExpanded ? "Expanded" : x.Code == ResultCode.AddressResolved ? "Resolved" : "Redirected") + ")");
                }
                if (aliases != null) names.AddRange(aliases);
                if (names.Count > 0) all[5] = names.ToArray();
            }            all[c] = result.Headline;
            all[c + 1] = ResultModel.FamilyLabel(result.Family);
            all[c + 2] = (long)(int)result.Code;
            all[c + 3] = (long)result.Sendings;
            all[c + 4] = ResultModel.MarkNames(result.Marks);
            all[c + 6] = details ? ResultModel.RecipientJson(result, local) : "[]";
            all[c + 7] = result.ReportOf;
            all[c + 8] = result.ReportedBy;
            all[c + 9] = chronology;
            all[c + 10] = (long)result.Defers;
            return all;
        }

        /// <summary>The last line read of each server's message tracking logs (UTC milliseconds): the end of the logs that a pending result is told against.</summary>
        static Dictionary<string, long> TrackingEnds(Store store) { return TrackingEnds(sql => store.Command(sql)); }

        static Dictionary<string, long> TrackingEnds(Func<string, SqliteCommand> command)
        {
            var ends = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            foreach (var r in ServeRows(command, "SELECT server, MAX(last_ms) FROM source_file WHERE kind='Tracking' AND last_ms IS NOT NULL GROUP BY server;"))
                if (r[0] != null && r[1] != null) ends[S(r[0])] = L(r[1]);
            return ends;
        }

        /// <summary>
        /// What the result of a message and the data of its chronology read besides its events, from the statements of a database (the portal's read connection):
        /// the proof rules, the Discover snapshots and the end of the logs of each server. The time of the chronology is the wall clock of the zone.
        /// </summary>
        internal static ServeChronology ServeChronologyOf(Func<string, SqliteCommand> command, MailFlowRules rules, TimeZoneInfo zone)
        {
            var ends = TrackingEnds(command);
            var results = new ResultContext {
                Rules = rules, Directory = DirectoryLookup.ReadFrom(command), Zone = zone,
                EndOfLogsMs = ends.Count == 0 ? 0 : ends.Values.Max(),
                EndOfLogsOf = server => { long end; return server != null && ends.TryGetValue(server, out end) ? end : 0; } };
            results.EdgeAsOf = results.Directory.EdgeAsOf;
            var settings = ChronologySettings.Create(rules, results.Directory);
            settings.Local = ms => ms > 0 ? (object)TimeUtil.ToLocalSeconds(ms, zone) : null;
            return new ServeChronology { Results = results, Settings = settings };
        }

        /// <summary>
        /// The context of the chronology data and of the result of one message in the portal, and what was built: the chronology data (JSON; null: none) and the
        /// cells of the result that follow it in the detail (ServeResultColumns, in that order).
        /// </summary>
        internal sealed class ServeChronology
        {
            internal ResultContext Results;
            internal ChronologySettings Settings;
            internal string Json;
            internal object[] Cells;
        }

        /// <summary>The columns of the portal's detail of a message that the result adds after the evidence: the cells of the result of the report's row, in its order.</summary>
        internal static readonly string[] ServeResultColumns = {
            "Result:text", "Family:text", "Result code:num", "Sendings:num", "Marks:text", "Status (3.1):text", "Recipient results:text", "Report of:text", "Reported by:text", "Chronology:steps", "Deferrals:num" };

        // The messages of a batch: their journeys and sessions, the result to come.
        const int ClassifyBatch = 128;
        sealed class PendingMessage { public Journey J; public List<object[]> Sessions; public MessageMarks Linked; public MessageResult Result; }

        sealed class HeldMessageRow { public PendingMessage Message; public long Time; public string Id; }

        /// <summary>
        /// The SMTP sessions of a message: linked by the exact text of the Message-ID first. A session whose identifier differs only by letter case is
        /// linked only when exactly one message of the period can own it, and the message is marked. The check reads the period once per such
        /// identifier, at most MaxChecks times in a report: beyond that, a session that is not an exact match is left unlinked.
        /// </summary>
        sealed class SessionOwners
        {
            const int MaxChecks = 20;
            internal const int MaxOrphans = 2000;
            readonly Store _store;
            readonly Dictionary<string, object> _p;
            readonly Dictionary<string, bool> _single = new Dictionary<string, bool>(StringComparer.Ordinal);
            // The sessions whose Message-ID has no message of its own, by the identifier in lower case.
            readonly Dictionary<string, List<object[]>> _orphans = new Dictionary<string, List<object[]>>(StringComparer.OrdinalIgnoreCase);
            int _checks;

            public SessionOwners(Store store, Dictionary<string, object> p) { _store = store; _p = p; }

            public void AddOrphan(object[] session)
            {
                string key = S(session[0]) ?? "";
                List<object[]> list;
                if (!_orphans.TryGetValue(key, out list)) { list = new List<object[]>(); _orphans[key] = list; }
                list.Add(session);
            }

            public List<object[]> Link(string id, List<object[]> sessions, out MessageMarks marks)
            {
                marks = MessageMarks.None;
                List<object[]> kept = null;
                if (sessions != null)
                    for (int i = 0; i < sessions.Count; i++)
                    {
                        string own = S(sessions[i][0]);
                        bool keep = string.Equals(own, id, StringComparison.Ordinal);
                        if (!keep && OnlyOwner(own)) { keep = true; marks |= MessageMarks.SmtpLinkedIgnoringCase; }
                        if (keep) { if (kept != null) kept.Add(sessions[i]); }
                        else if (kept == null) { kept = new List<object[]>(); for (int k = 0; k < i; k++) kept.Add(sessions[k]); }
                    }
                List<object[]> extra;
                if (_orphans.Count > 0 && id != null && _orphans.TryGetValue(id, out extra) && OnlyOwner(S(extra[0][0])))
                {
                    if (kept == null) kept = sessions == null ? new List<object[]>() : new List<object[]>(sessions);
                    kept.AddRange(extra);
                    marks |= MessageMarks.SmtpLinkedIgnoringCase;
                }
                return kept ?? sessions;
            }

            bool OnlyOwner(string sessionId)
            {
                if (string.IsNullOrEmpty(sessionId)) return false;
                bool single;
                if (_single.TryGetValue(sessionId, out single)) return single;
                if (_checks >= MaxChecks) return false;
                _checks++;
                var p = new Dictionary<string, object> { { "@t0", _p["@t0"] }, { "@t1", _p["@t1"] }, { "@m", sessionId } };
                var rows = Rows(_store, "SELECT COUNT(DISTINCT message_id) FROM message_event WHERE time_ms >= @t0 AND time_ms < @t1 AND message_id = @m COLLATE NOCASE;", p).ToList();
                single = rows.Count > 0 && rows[0][0] != null && L(rows[0][0]) == 1;
                _single[sessionId] = single;
                return single;
            }
        }

        static string ClockOfSeconds(long seconds) { return TimeSpan.FromSeconds(((seconds % 86400) + 86400) % 86400).ToString(@"hh\:mm\:ss", CultureInfo.InvariantCulture); }
        internal static string ClockOfUtcMs(long ms) { return ClockOfSeconds(ms / 1000); }

        /// <summary>Authentication facts of an SMTP step: the account proved by the server, kept apart from the mechanism and from the envelope sender.</summary>
        static void AddAuthentication(List<string> parts, string[] auth, string envelopeSender)
        {
            parts.Add("Authentication mechanism " + auth[0]);
            parts.Add("Authentication result " + auth[1]);
            parts.Add("Authenticated user " + auth[3]);
            parts.Add("Identity evidence " + auth[4]);
            if (!string.IsNullOrEmpty(envelopeSender)) parts.Add("envelope sender " + envelopeSender);
        }

        static string StepDetail(object[] e, string[] rcpts)
        {
            // e: 4 source, 8 recipient_status, 12 client_ip, 13 client_host, 14 server_host, 15 connector, 16 source_context, 18 related_recipient
            var parts = new List<string>();
            string evt = S(e[3]) ?? "";
            if (S(e[4]) != null) parts.Add(S(e[4]));
            string client = S(e[13]) ?? S(e[12]);
            string peer = S(e[14]);
            if (evt == "RECEIVE" && client != null) parts.Add("from " + client);
            if ((evt == "SEND" || evt == "SENDEXTERNAL") && peer != null) parts.Add("to " + peer);
            if (S(e[15]) != null) parts.Add("connector " + S(e[15]));
            if (rcpts.Length > 0) parts.Add(rcpts.Length <= 3 ? string.Join("; ", rcpts) : string.Join("; ", rcpts.Take(3)) + " (+" + (rcpts.Length - 3) + ")");
            if (S(e[18]) != null) parts.Add("related " + Identity.Cap(S(e[18]), 120));
            if (S(e[8]) != null) parts.Add(Identity.Cap(S(e[8]), 250));
            if (evt != "RECEIVE" && evt != "SEND" && evt != "SENDEXTERNAL" && S(e[16]) != null && parts.Count < 3) parts.Add(Identity.Cap(S(e[16]), 160));
            return string.Join(" | ", parts);
        }

        // ------------------------------------------------------------------ SMTP transactions

        static Dataset BuildSmtp(Store store, ReportRequest q, string userFilter, string serverFilter, Dictionary<string, object> p, Func<long, object> local)
        {
            var set = new Dataset("smtp", "SmtpSessions");
            foreach (var n in new[] { "Time:time", "End:time", "Server:text", "Direction:text", "Role:text", "Connector:text", "Remote:text", "Local:text",
                "HELO:text", "TLS:text", "Authentication:text", "Mail from:text", "Recipient count:num", "Recipients:text", "Message ID:text",
                "Status:text", "Response:text", "Session ID:text", "Transcript:text", "Authentication mechanism:text", "Authentication result:text",
                "Last AUTH attempt:text", "Authenticated user:text", "Identity evidence:text" })
            { var x = n.Split(':'); set.Add(x[0], x[1]); }
            set.Columns[18].Grid = false; set.Columns[18].Csv = q.IncludeRoutingDetails;
            string where = " FROM smtp_transaction WHERE time_ms >= @t0 AND time_ms < @t1" +
                userFilter.Replace("sender", "mail_from").Replace("recipients", "rcpts") + serverFilter;
            string sql = "SELECT time_ms,end_ms,server,direction,role,connector,remote_ep,local_ep,helo,tls,auth,mail_from,rcpt_count,rcpts,message_id,status,response,session_id," +
                (q.IncludeRoutingDetails ? "transcript" : "NULL") + "," + SmtpAuthView.Columns + where + SmtpTimeOrder;
            int count = checked((int)L(store.Query("SELECT COUNT(*)" + where + ";", new System.Collections.Hashtable(p)).Rows[0][0]));
            // CSV-only details are streamed once from the source, never copied into the temporary report database.
            set.Rows = new ReportRows(() => SmtpRows(store, sql, p, local), count);
            return set;
        }

        static IEnumerable<object[]> SmtpRows(Store store, string sql, Dictionary<string, object> p, Func<long, object> local)
        {
            foreach (var r in Rows(store, sql, p))
            {
                var auth = SmtpAuthView.Fields(r, 19);
                yield return new object[] { local(L(r[0])), local(L(r[1])), S(r[2]), S(r[3]), S(r[4]), S(r[5]), S(r[6]), S(r[7]), S(r[8]), S(r[9]), S(r[10]),
                    S(r[11]), r[12], (S(r[13]) ?? "").Replace(";", "; "), S(r[14]), S(r[15]), S(r[16]), S(r[17]), S(r[18]), auth[0], auth[1], auth[2], auth[3], auth[4] };
            }
        }

        // ------------------------------------------------------------------ SMTP clients

        // Transactions of the same millisecond keep the order of ix_smtp_flow(time_ms,server,direction,status) then rowid, which
        // is what 2.x read implicitly: with only "ORDER BY time_ms" the order of ties followed whichever index the planner chose.
        const string SmtpTimeOrder = " ORDER BY time_ms,server,direction,status,id;";

        // Refused mail of the Messages view (message_id IS NULL): 2.x filtered on ix_smtp_message and sorted by "time_ms" only, so transactions of
        // the same millisecond kept the rowid order of that scan, not the order of ix_smtp_flow. Their order is the order of the Messages file.
        const string RefusedMailOrder = " ORDER BY time_ms,id;";

        /// <summary>
        /// One row per SMTP client (remote address + HELO name): the applications, devices, servers and
        /// users that send mail to the collected servers, with their volume and refusals. Hops between the
        /// collected Exchange servers (HELO of a configured server, delivery to the mailbox role) are left out.
        /// The Detailed report keeps up to 200 transactions per client (refusals first) with their transcript.
        /// </summary>
        static Dataset BuildSmtpClients(Store store, ReportRequest q, string userFilter, string serverFilter, Dictionary<string, object> p, Func<long, object> local)
        {
            var set = new Dataset("smtpclients", "SmtpClients", q.Scratch);
            foreach (var n in new[] { "Remote IP:text", "HELO:text", "Servers:text", "Connectors:text", "Transactions:num", "Accepted:num", "Rejected:num",
                "Deferred:num", "Not completed:num", "Recipients:num", "Senders:text", "TLS:text", "Authentication:text", "First seen:time", "Last seen:time",
                "Last error:text", "Transactions detail:steps", "Authentication mechanism:text", "Authentication result:text", "Last AUTH attempt:text",
                "Authenticated users:text", "Identity evidence:text", "Transactions without authenticated user:num" })
            { var x = n.Split(':'); set.Add(x[0], x[1]); }
            set.Columns[16].Grid = false; set.Columns[16].Csv = false;
            // A report that has an Edge Transport server says on which side each client is (the Internet, or your organization); the column is in the page only, the CSV file keeps its columns.
            var edgeServers = new HashSet<string>(q.EdgeServers ?? new string[0], StringComparer.OrdinalIgnoreCase);
            MailFlowRules sides = edgeServers.Count > 0 ? MailFlowRules.Read(sql => store.Command(sql)) : null;
            if (sides != null) set.Add("Side", "text").Csv = false;
            var exchange = new HashSet<string>((q.ConfiguredServers ?? new string[0]).Select(x => x.ToUpperInvariant()), StringComparer.OrdinalIgnoreCase);
            var clients = new Dictionary<string, SmtpClient>(StringComparer.OrdinalIgnoreCase);
            var transactions = q.Detailed && q.WriteHtml ? new ReportRows(q.Scratch) : null;
            var accounts = new SmtpAuthAccounts(q.Scratch);
            foreach (var r in Rows(store, "SELECT time_ms,server,connector,remote_ep,helo,tls,auth,mail_from,rcpt_count,status,response,message_id,id,role," + SmtpAuthView.Columns + " FROM smtp_transaction " +
                "WHERE time_ms >= @t0 AND time_ms < @t1 AND direction='Receive'" + userFilter + serverFilter + SmtpTimeOrder, p))
            {
                string helo = S(r[4]), role = S(r[13]);
                if (string.Equals(role, "Mailbox", StringComparison.OrdinalIgnoreCase)) continue;
                if (helo != null && exchange.Contains(Identity.ServerName(helo) ?? "")) continue;
                string ip = Identity.Host(S(r[3])) ?? "";
                SmtpClient c;
                string key = ip + "|" + (helo ?? "");
                if (!clients.TryGetValue(key, out c)) { c = new SmtpClient { Id = clients.Count + 1, Ip = ip, Helo = helo, First = L(r[0]) }; clients[key] = c; }
                long t = L(r[0]);
                string status = S(r[9]) ?? "";
                c.Last = t; c.Count++;
                switch (status)
                {
                    case "Accepted": c.Accepted++; break;
                    case "Rejected": c.Rejected++; c.LastError = S(r[10]); break;
                    case "Deferred": c.Deferred++; c.LastError = S(r[10]); break;
                    default: c.Incomplete++; break;
                }
                c.Recipients += L(r[8]);
                c.Servers.Add(S(r[1]) ?? ""); if (S(r[2]) != null) c.Connectors.Add(S(r[2]));
                if (S(r[5]) != null) c.Tls.Add(S(r[5]));
                if (S(r[6]) != null) c.Auth.Add(S(r[6]));
                var auth = SmtpAuthView.Fields(r, 14);
                c.AuthMechanism.Add(auth[0]); c.AuthResult.Add(auth[1]); c.AuthAttempt.Add(auth[2]); c.AuthEvidence.Add(auth[4]);
                if (r[17] == null) c.WithoutUser++; else accounts.Add(c.Id, S(r[17]));
                string from = string.IsNullOrEmpty(S(r[7])) ? "<>" : S(r[7]);
                long k; c.Senders.TryGetValue(from, out k); c.Senders[from] = k + 1;
                if (transactions != null)
                    transactions.Add(new object[] { local(t), S(r[1]), S(r[2]), status, from, L(r[8]), S(r[10]), S(r[11]), q.IncludeRoutingDetails ? (object)L(r[12]) : null,
                        auth[0], auth[1], auth[2], auth[3], auth[4] },
                        t, c.Id, status == "Accepted" ? 1 : 0);
            }
            foreach (var batch in Batches(clients.Values.OrderByDescending(x => x.Count).Select(c => new {
                Client = c, Detail = transactions == null ? new List<object[]>() : transactions.Sample(c.Id, c.Count)
            }), 500, x => x.Detail.Count))
            {
                ReferenceTranscripts(batch.SelectMany(x => x.Detail), 8);
                foreach (var item in batch)
                {
                    var c = item.Client; var detail = item.Detail;
                    var cells = new object[] { c.Ip, c.Helo, string.Join(", ", c.Servers.OrderBy(x => x)), string.Join(", ", c.Connectors.OrderBy(x => x)), c.Count, c.Accepted,
                        c.Rejected, c.Deferred, c.Incomplete, c.Recipients,
                        string.Join(", ", c.Senders.OrderByDescending(x => x.Value).Take(3).Select(x => x.Key + " x" + x.Value.ToString(CultureInfo.InvariantCulture))) + (c.Senders.Count > 3 ? " (+" + (c.Senders.Count - 3) + ")" : ""),
                        c.Tls.Count == 0 ? "No" : string.Join(", ", c.Tls.OrderBy(x => x)), c.Auth.Count == 0 ? "Anonymous" : string.Join(", ", c.Auth.OrderBy(x => x)),
                        local(c.First), local(c.Last), c.LastError, detail,
                        string.Join(", ", c.AuthMechanism), string.Join(", ", c.AuthResult), string.Join(", ", c.AuthAttempt),
                        accounts.List(c.Id), string.Join(", ", c.AuthEvidence), c.WithoutUser };
                    if (sides != null)
                    {
                        Array.Resize(ref cells, cells.Length + 1);
                        cells[cells.Length - 1] = c.Servers.Any(edgeServers.Contains) ? PerimeterSide.OfClient(sides, c.Ip, c.Helo) : null;
                    }
                    set.Rows.Add(cells);
                }
            }
            accounts.Dispose();
            if (transactions != null) transactions.Dispose();
            return set;
        }

        sealed class SmtpClient
        {
            public long Id, WithoutUser;
            public SortedSet<string> AuthMechanism = new SortedSet<string>(StringComparer.Ordinal), AuthResult = new SortedSet<string>(StringComparer.Ordinal);
            public SortedSet<string> AuthAttempt = new SortedSet<string>(StringComparer.Ordinal), AuthEvidence = new SortedSet<string>(StringComparer.Ordinal);
            public string Ip, Helo, LastError;
            public long First, Last, Count, Accepted, Rejected, Deferred, Incomplete, Recipients;
            public SortedSet<string> Servers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase), Connectors = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            public SortedSet<string> Tls = new SortedSet<string>(StringComparer.Ordinal), Auth = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
            public Dictionary<string, long> Senders = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        }

        /// <summary>Removes columns (and their values in every row) from a dataset.</summary>
        static void DropColumns(Dataset d, IEnumerable<string> names)
        {
            var drop = new HashSet<int>(d.Columns.Select((c, i) => new { c, i }).Where(x => names.Contains(x.c.Name)).Select(x => x.i));
            if (drop.Count == 0) return;
            d.Columns = d.Columns.Where((c, i) => !drop.Contains(i)).ToList();
            for (int r = 0; r < d.Rows.Count; r++) d.Rows[r] = d.Rows[r].Where((v, i) => !drop.Contains(i)).ToArray();
        }

        // ------------------------------------------------------------------ SMTP destinations (Edge report)

        static readonly System.Text.RegularExpressions.Regex BannerRx = new System.Text.RegularExpressions.Regex(@"(?m)^\S+ S: 220[ -](\S+)", System.Text.RegularExpressions.RegexOptions.Compiled);

        /// <summary>
        /// One row per SMTP destination of the Edge Transport servers (remote address + send connector): Exchange
        /// Online, the MX of the internet domains, the mailbox servers of the organization (EdgeSync), with volume,
        /// deferrals and failures. The remote host is the name in its 220 banner (SMTP transcript, DetailRetentionDays).
        /// The Detailed report keeps up to 200 transactions per destination (failures first) with their transcript.
        /// </summary>
        static Dataset BuildSmtpDestinations(Store store, ReportRequest q, string userFilter, string serverFilter, Dictionary<string, object> p, Func<long, object> local)
        {
            var set = new Dataset("smtpdestinations", "SmtpDestinations", q.Scratch);
            foreach (var n in new[] { "Remote IP:text", "Remote host:text", "Connector:text", "Servers:text", "Transactions:num", "Sent:num", "Deferred:num", "Failed:num",
                "Not completed:num", "Recipients:num", "Senders:text", "TLS:text", "First seen:time", "Last seen:time", "Last error:text", "Transactions detail:steps" })
            { var x = n.Split(':'); set.Add(x[0], x[1]); }
            set.Columns[15].Grid = false; set.Columns[15].Csv = false;
            // The side of each destination (the Internet, or your organization) is in the page only: the CSV file keeps its columns.
            var sides = MailFlowRules.Read(sql => store.Command(sql));
            set.Add("Side", "text").Csv = false;
            var targets = new Dictionary<string, SmtpTarget>(StringComparer.OrdinalIgnoreCase);
            var transactions = q.Detailed && q.WriteHtml ? new ReportRows(q.Scratch) : null;
            foreach (var r in Rows(store, "SELECT time_ms,server,connector,remote_ep,tls,mail_from,rcpt_count,status,response,message_id,id,transcript IS NOT NULL FROM smtp_transaction " +
                "WHERE time_ms >= @t0 AND time_ms < @t1 AND direction='Send'" + userFilter + serverFilter + SmtpTimeOrder, p))
            {
                string ip = Identity.Host(S(r[3])) ?? "", connector = S(r[2]) ?? "";
                SmtpTarget c;
                if (!targets.TryGetValue(ip + "|" + connector, out c)) { c = new SmtpTarget { Id = targets.Count + 1, Ip = ip, Connector = connector, First = L(r[0]) }; targets[ip + "|" + connector] = c; }
                long t = L(r[0]);
                string status = S(r[7]) ?? "";
                c.Last = t; c.Count++;
                switch (status)
                {
                    case "Sent": c.Sent++; break;
                    case "Rejected": c.Failed++; c.LastError = S(r[8]); break;
                    case "Deferred": c.Deferred++; c.LastError = S(r[8]); break;
                    default: c.Incomplete++; break;
                }
                if (L(r[11]) != 0) { c.WithTranscript.Enqueue(L(r[10])); if (c.WithTranscript.Count > 3) c.WithTranscript.Dequeue(); }
                c.Recipients += L(r[6]);
                c.Servers.Add(S(r[1]) ?? "");
                if (S(r[4]) != null) c.Tls.Add(S(r[4]));
                string from = string.IsNullOrEmpty(S(r[5])) ? "<>" : S(r[5]);
                long k; c.Senders.TryGetValue(from, out k); c.Senders[from] = k + 1;
                if (transactions != null)
                    transactions.Add(new object[] { local(t), S(r[1]), S(r[2]), status, from, L(r[6]), S(r[8]), S(r[9]), q.IncludeRoutingDetails ? (object)L(r[10]) : null },
                        t, c.Id, status == "Sent" ? 1 : 0);
            }
            // Remote host: the name in the 220 banner, from the last transcripts of each destination.
            var banners = new TranscriptCache(store, Math.Min(16L * 1048576, q.WorkingBudgetBytes / 8));
            q.Scratch.Working(banners.LimitBytes);
            foreach (var c in targets.Values)
                foreach (var id in c.WithTranscript.Reverse())
                {
                    string s = banners.Get(id); if (s == null) continue;
                    var b = BannerRx.Match(s); if (b.Success) { c.Host = b.Groups[1].Value; break; }
                }
            q.Scratch.Working(0);
            banners.Clear();
            foreach (var batch in Batches(targets.Values.OrderByDescending(x => x.Count).Select(c => new {
                Target = c, Detail = transactions == null ? new List<object[]>() : transactions.Sample(c.Id, c.Count)
            }), 500, x => x.Detail.Count))
            {
                ReferenceTranscripts(batch.SelectMany(x => x.Detail), 8);
                foreach (var item in batch)
                {
                    var c = item.Target; var detail = item.Detail;
                    set.Rows.Add(new object[] { c.Ip, c.Host, c.Connector, string.Join(", ", c.Servers), c.Count, c.Sent, c.Deferred, c.Failed, c.Incomplete, c.Recipients,
                        string.Join(", ", c.Senders.OrderByDescending(x => x.Value).Take(3).Select(x => x.Key + " x" + x.Value.ToString(CultureInfo.InvariantCulture))) + (c.Senders.Count > 3 ? " (+" + (c.Senders.Count - 3) + ")" : ""),
                        c.Tls.Count == 0 ? "No" : string.Join(", ", c.Tls), local(c.First), local(c.Last), c.LastError, detail, PerimeterSide.OfDestination(sides, c.Ip, c.Connector) });
                }
            }
            if (transactions != null) transactions.Dispose();
            return set;
        }

        sealed class SmtpTarget
        {
            public long Id;
            public string Ip, Host, Connector, LastError;
            public long First, Last, Count, Sent, Deferred, Failed, Incomplete, Recipients;
            public SortedSet<string> Servers = new SortedSet<string>(StringComparer.OrdinalIgnoreCase), Tls = new SortedSet<string>(StringComparer.Ordinal);
            public Dictionary<string, long> Senders = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            /// <summary>Ids of the last transactions with a transcript (remote host of the 220 banner).</summary>
            public Queue<long> WithTranscript = new Queue<long>();
        }

        // ------------------------------------------------------------------ CSV

        /// <summary>A cell that a spreadsheet would run as a formula: a formula character after any leading blanks, or a leading tab or line break.</summary>
        internal static bool IsFormulaCell(string s)
        {
            int i = 0;
            while (i < s.Length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) i++;
            if (i == s.Length) return false;
            return "=+-@".IndexOf(s[i]) >= 0 || s[0] == '\t' || s[0] == '\r' || s[0] == '\n';
        }

        internal static string Csv(object v, string sep)
        {
            if (v == null) return "";
            string s;
            if (v is string) s = (string)v;
            else if (v is long || v is int || v is double) return Convert.ToString(v, CultureInfo.InvariantCulture);
            else s = Convert.ToString(v, CultureInfo.InvariantCulture);
            if (IsFormulaCell(s)) s = "'" + s;
            if (s.IndexOf(sep, StringComparison.Ordinal) >= 0 || s.IndexOf('"') >= 0 || s.IndexOf('\n') >= 0 || s.IndexOf('\r') >= 0) s = "\"" + s.Replace("\"", "\"\"") + "\"";
            return s;
        }

        [ThreadStatic] static long _csvSecond;
        [ThreadStatic] static string _csvSecondText;

        static string CsvTime(long seconds)
        {
            if (_csvSecondText != null && _csvSecond == seconds) return _csvSecondText;
            string text = DateTimeOffset.FromUnixTimeSeconds(seconds).UtcDateTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);
            _csvSecond = seconds; _csvSecondText = text;
            return text;
        }

        static string CsvCell(object v, Column c)
        {
            if (v == null) return null;
            switch (c.Kind)
            {
                case "time": return CsvTime(L(v));
                case "list": return string.Join("; ", (string[])v);
                case "steps":
                    var text = new StringBuilder();
                    bool route = c.Name == "Route";
                    bool firstLine = true;
                    foreach (var step in (List<object[]>)v)
                    {
                        if (!firstLine) text.Append('\n');
                        firstLine = false;
                        int count = route ? Math.Min(6, step.Length) : step.Length;
                        for (int i = 0; i < count; i++)
                        {
                            if (i > 0) text.Append(" | ");
                            object x = step[i];
                            // The route keeps its precision (the order of events within a second matters) and the submission each step belongs to.
                            if (route && i == 5) { if (x != null) text.Append("submission ").Append(S(x)); continue; }
                            if (i == 0 && x != null)
                            {
                                text.Append(CsvTime(L(x)));
                                if (route && step.Length > 6 && step[6] != null) text.Append('.').Append((((L(step[6]) % 1000) + 1000) % 1000).ToString("000", CultureInfo.InvariantCulture));
                                continue;
                            }
                            // Nested rows (log files of a timeline step): "role server path" separated by ";".
                            var nested = x as IEnumerable<object[]>;
                            if (nested != null) { text.Append(string.Join("; ", nested.Select(n => string.Join(" ", n.Take(4).Where(y => y != null).Select(S))))); continue; }
                            text.Append(S(x));
                        }
                    }
                    return text.ToString();
                default: return null;
            }
        }

        /// <summary>One cell as Csv() writes it, without the intermediate strings of a row.</summary>
        static void WriteCsvCell(TextWriter w, object v, string sep)
        {
            if (v == null) return;
            string s;
            if (v is string) s = (string)v;
            else if (v is long) { w.Write(((long)v).ToString(CultureInfo.InvariantCulture)); return; }
            else if (v is int || v is double) { w.Write(Convert.ToString(v, CultureInfo.InvariantCulture)); return; }
            else s = Convert.ToString(v, CultureInfo.InvariantCulture);
            if (IsFormulaCell(s)) s = "'" + s;
            bool quote;
            if (sep.Length == 1)
            {
                quote = false;
                char delimiter = sep[0];
                for (int i = 0; i < s.Length; i++) { char ch = s[i]; if (ch == delimiter || ch == '"' || ch == '\n' || ch == '\r') { quote = true; break; } }
            }
            else quote = s.IndexOf(sep, StringComparison.Ordinal) >= 0 || s.IndexOf('"') >= 0 || s.IndexOf('\n') >= 0 || s.IndexOf('\r') >= 0;
            if (!quote) { w.Write(s); return; }
            w.Write('"'); w.Write(s.Replace("\"", "\"\"")); w.Write('"');
        }

        /// <summary>The CSV file of a dataset, written row by row: by WriteCsv, or by the pass that writes the data of the HTML report over the same rows.</summary>
        sealed class CsvSink : IDisposable
        {
            readonly Dataset _dataset;
            readonly string _path, _partial, _sep;
            readonly int[] _slots;
            readonly Column[] _shown;
            StreamWriter _writer;

            public CsvSink(Dataset d, string path, string sep)
            {
                _dataset = d; _path = path; _sep = sep; _partial = path + ".partial";
                var cols = d.Columns.Select((c, i) => new { c, i }).Where(x => x.c.Csv).ToList();
                _slots = cols.Select(x => x.i).ToArray();
                _shown = cols.Select(x => x.c).ToArray();
                _writer = new StreamWriter(_partial, false, new UTF8Encoding(true), 65536);
                _writer.Write(string.Join(sep, cols.Select(x => Csv(x.c.Name, sep))));
                _writer.Write("\r\n");
            }

            public void Write(object[] row)
            {
                var w = _writer;
                for (int k = 0; k < _slots.Length; k++)
                {
                    if (k > 0) w.Write(_sep);
                    object v = row[_slots[k]];
                    WriteCsvCell(w, CsvCell(v, _shown[k]) ?? v, _sep);
                }
                w.Write("\r\n");
            }

            /// <summary>Every row of the dataset, and the first limit of them to the caller.</summary>
            public IEnumerable<object[]> Tee(IEnumerable<object[]> rows, int limit)
            {
                int given = 0;
                foreach (var row in rows)
                {
                    Write(row);
                    if (given < limit) { given++; yield return row; }
                }
            }

            public ReportFile Finish()
            {
                _writer.Dispose(); _writer = null;
                WorkFiles.Retry(() => File.Move(_partial, _path, true));
                return new ReportFile { Path = _path, Dataset = _dataset.Name, Rows = _dataset.Rows.Count, Bytes = new FileInfo(_path).Length };
            }

            public void Dispose() { if (_writer != null) { _writer.Dispose(); _writer = null; } }
        }

        static ReportFile WriteCsv(Dataset d, string path, string sep)
        {
            using (var sink = new CsvSink(d, path, sep))
            {
                foreach (var row in d.Rows) sink.Write(row);
                return sink.Finish();
            }
        }

        static ReportFile WriteAccessCsv(Store store, string path, string sep, string sql, Dictionary<string, object> p, TimeZoneInfo zone)
        {
            string[] header = { "Day", "Server", "User", "Mailbox", "Protocol", "Requests", "Successes", "Client errors", "Server errors", "Slow", "Bytes in", "Bytes out",
                "Average (ms)", "Max (ms)", "First seen", "Last seen", "Last client IP", "Last user agent" };
            long rows = 0;
            string partial = path + ".partial";
            using (var w = new StreamWriter(partial, false, new UTF8Encoding(true), 65536))
            {
                w.Write(string.Join(sep, header.Select(h => Csv(h, sep))));
                w.Write("\r\n");
                foreach (var r in Rows(store, sql, p))
                {
                    r[14] = r[14] == null ? null : TimeUtil.Format(L(r[14]), zone, "yyyy-MM-dd HH:mm:ss");
                    r[15] = r[15] == null ? null : TimeUtil.Format(L(r[15]), zone, "yyyy-MM-dd HH:mm:ss");
                    for (int k = 0; k < r.Length; k++)
                    {
                        if (k > 0) w.Write(sep);
                        WriteCsvCell(w, r[k], sep);
                    }
                    w.Write("\r\n");
                    rows++;
                }
            }
            WorkFiles.Retry(() => File.Move(partial, path, true));
            return new ReportFile { Path = path, Dataset = "access", Rows = rows, Bytes = new FileInfo(path).Length };
        }
    }
}
