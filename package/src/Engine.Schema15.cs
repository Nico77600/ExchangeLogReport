// =============================================================================
//  Exchange Log Report - engine, part 2c: schema 15
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  Schema 15 adds, in one step after schema 14, the objects of the sizes, the performance counters, the client requests per hour, the profile of
//  each server and the deferrals of a message. Every object is empty (the count of the deferrals is 0) when it is created:
//    message_rollup.defers   number of deferrals of a message (0 until it is counted)
//    client_session.field_ms the time of the request each value of a session (client, device, software, mode, addresses) comes from (NULL: the start of the session)
//    access_usage.client_ms, mailbox_ms   the time of the request the address and client, and the mailbox, of a day come from (NULL: the last time of the row)
//    size_hour               size of a file (the transport queue database) and free space of its volume, one row per server and hour
//    database_size_day       size of each mailbox database and free space of its volumes, one row per server, database and day
//    size_hour.volume_key, database_size_day.volume_key   the short key of the volume of the file (the serial number the server gives the volume; NULL: not read), to tell
//                            on one server which files share a volume; it names no path and means nothing on another server
//    perf_instance           dictionary of the instances (a database, a disk) the counters are read for; the id 0 is the server itself and has no row
//    perf_stat_hour          one row per server, counter, instance and hour (number of samples, sum, minimum, maximum)
//    perf_stat_day           the same per day, kept after the hourly rows are removed
//    perf_detail_hour        the same per hour for the databases that were above a threshold or among the worst of their hour
//    perf_minute             the samples of one hour, one BLOB of 60 values, for the hours near or over a threshold
//    access_hour             client requests, failures and time per server, protocol and hour
//    server_profile          the role and the functions of a server, one row per server and change
//  The additive part of the upgrade is ONE transaction that creates tables and adds columns with a constant default (NULL for most): it reads no row of an
//  existing table, so its cost does not depend on the number of messages. EnsureShape15 is the only place that creates the objects of this schema.
//  The deferrals of the messages that are stored already are counted after it, one window of time after the other, each in a transaction of its own
//  (metadata schema15_defers holds the next window): an interrupted upgrade is completed by the next writable open, and the portal answers
//  RollupPending until the count is complete. The same pass puts in order the messages that have two events at the same millisecond stored in another order
//  than MessageEventOrder gives: their rollup rows are computed again from the queue once the last window is read.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>What size_hour holds: the kind of the row of the transport queue database and the name of its file (the table keeps no path).</summary>
    internal static class SizeKinds
    {
        internal const string Queue = "QueueDatabase", QueueFile = "mail.que";
    }

    public sealed partial class Store
    {
        /// <summary>The instance of a performance counter that is the server itself (no row in perf_instance).</summary>
        internal const long PerfServerInstance = 0;

        /// <summary>Tests: called with the name of each step of the upgrade to schema 15 ("additive15", "committed15", then "defers-window" after each window of the count of the deferrals, "order" before the queue of the messages put in order is drained, "order-chunk" after each chunk of it and "defers-done"). A hook that stops the process simulates a kill.</summary>
        internal static Action<string> Schema15StepHook;

        static void Schema15Step(string step) { var hook = Schema15StepHook; if (hook != null) hook(step); }

        /// <summary>The state of the count of the deferrals of the stored messages: "scan:" and the start of the next window (milliseconds), "order" when the windows are read and the queue is drained, or "done".</summary>
        internal const string DefersKey = "schema15_defers";

        /// <summary>Length of the window of time whose deferred messages one transaction of the count reads (tests lower it).</summary>
        internal static long DefersWindowMs = 3600000L;

        /// <summary>Stored events read per second by the count of the deferrals, for the estimate of the plan only (an order of magnitude, to be measured).</summary>
        internal const long DefersEventsPerSecond = 200000;

        // ------------------------------------------------------------------ the objects

        /// <summary>Name and canonical CREATE TABLE text of every table of schema 15 (message_rollup is extended by Schema15Columns).</summary>
        internal static readonly string[][] Schema15Tables = {
            new[] { "size_hour", "CREATE TABLE size_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, kind TEXT NOT NULL, name TEXT NOT NULL COLLATE NOCASE, " +
                "bytes INTEGER NOT NULL, volume_free INTEGER, volume_total INTEGER, volume_key INTEGER, " +
                "PRIMARY KEY(hour_ms, server, kind, name)) WITHOUT ROWID" },
            new[] { "database_size_day", "CREATE TABLE database_size_day(" +
                "day_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, database TEXT NOT NULL COLLATE NOCASE, " +
                "bytes INTEGER NOT NULL, volume_free INTEGER, volume_total INTEGER, log_volume_free INTEGER, log_volume_total INTEGER, volume_key INTEGER, " +
                "PRIMARY KEY(day_ms, server, database)) WITHOUT ROWID" },
            new[] { "perf_instance", "CREATE TABLE perf_instance(id INTEGER PRIMARY KEY, name TEXT NOT NULL COLLATE NOCASE UNIQUE)" },
            new[] { "perf_stat_hour", "CREATE TABLE perf_stat_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, counter INTEGER NOT NULL, instance INTEGER NOT NULL DEFAULT 0, " +
                "n INTEGER NOT NULL, sum REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, " +
                "PRIMARY KEY(hour_ms, server, counter, instance)) WITHOUT ROWID" },
            new[] { "perf_stat_day", "CREATE TABLE perf_stat_day(" +
                "day_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, counter INTEGER NOT NULL, instance INTEGER NOT NULL DEFAULT 0, " +
                "n INTEGER NOT NULL, sum REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, " +
                "PRIMARY KEY(day_ms, server, counter, instance)) WITHOUT ROWID" },
            new[] { "perf_detail_hour", "CREATE TABLE perf_detail_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, counter INTEGER NOT NULL, instance INTEGER NOT NULL DEFAULT 0, " +
                "n INTEGER NOT NULL, sum REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, " +
                "PRIMARY KEY(hour_ms, server, counter, instance)) WITHOUT ROWID" },
            new[] { "perf_minute", "CREATE TABLE perf_minute(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, counter INTEGER NOT NULL, instance INTEGER NOT NULL DEFAULT 0, " +
                "samples BLOB NOT NULL, PRIMARY KEY(hour_ms, server, counter, instance)) WITHOUT ROWID" },
            new[] { "access_hour", "CREATE TABLE access_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, protocol TEXT NOT NULL COLLATE NOCASE, " +
                "requests INTEGER NOT NULL, failures INTEGER NOT NULL, total_ms INTEGER NOT NULL, max_ms INTEGER NOT NULL, " +
                "PRIMARY KEY(hour_ms, server, protocol)) WITHOUT ROWID" },
            new[] { "server_profile", "CREATE TABLE server_profile(" +
                "server TEXT NOT NULL COLLATE NOCASE, since_ms INTEGER NOT NULL, role TEXT NOT NULL DEFAULT '', functions TEXT NOT NULL DEFAULT '', " +
                "PRIMARY KEY(server, since_ms)) WITHOUT ROWID" }
        };

        /// <summary>The automatic indexes (UNIQUE columns) the tables of Schema15Tables create: their sqlite_master name and their table.</summary>
        internal static readonly string[][] Schema15AutoIndexes = { new[] { "sqlite_autoindex_perf_instance_1", "perf_instance" } };

        /// <summary>Table, column and declared type (with its constraints) of every column schema 15 adds to an existing table, in the order they are added.</summary>
        internal static readonly string[][] Schema15Columns = {
            new[] { "message_rollup", "defers", "INTEGER NOT NULL DEFAULT 0" },
            new[] { "client_session", "field_ms", "TEXT" },
            new[] { "access_usage", "client_ms", "INTEGER" },
            new[] { "access_usage", "mailbox_ms", "INTEGER" },
            new[] { "size_hour", "volume_key", "INTEGER" },
            new[] { "database_size_day", "volume_key", "INTEGER" }
        };

        /// <summary>The message_rollup definition of schema 15: the schema-14 text with the column added before its table constraint, as ALTER TABLE ADD COLUMN stores it.</summary>
        internal static readonly string Schema15RollupTableSql = Schema14RollupTableSql.Replace(", UNIQUE(kind,identity))",
            string.Concat(Schema15Columns.Where(c => c[0] == "message_rollup").Select(c => ", " + c[1] + " " + c[2])) + ", UNIQUE(kind,identity))");

        // ------------------------------------------------------------------ the retention

        /// <summary>Rows removed by the last PurgeSchema15.</summary>
        internal long LastSchema15Purged { get; private set; }

        /// <summary>
        /// The retention of the schema-15 tables, with the cutoffs of Purge: the hourly rows of the counters and of the client requests go with
        /// Storage.RetentionDays, the sizes and the daily rows with Storage.QueueRetentionDays, the per-database detail and the minute samples with
        /// Storage.QueueDetailRetentionDays. Whole hours and whole days before a cutoff go; the hourly rows of the counters are rolled up into perf_stat_day
        /// before they go. server_profile and perf_instance hold one row per change and per name and are not purged.
        /// </summary>
        void PurgeSchema15(long retentionCutoffMs, long queueDetailCutoffMs, long queueCutoffMs, SqliteTransaction tx)
        {
            long removed = 0;
            long hours = FloorHour(retentionCutoffMs), detailHours = FloorHour(queueDetailCutoffMs), queueHours = FloorHour(queueCutoffMs);
            long queueDays = queueCutoffMs - ((queueCutoffMs % RetentionDayMs + RetentionDayMs) % RetentionDayMs);
            // The hourly rows that go are added to their day first, in the same transaction: each hour is counted once in the day, whatever the cutoff does to a day that is cut in two.
            using (var rollUp = Command("INSERT INTO perf_stat_day(day_ms,server,counter,instance,n,sum,min,max) SELECT hour_ms-(hour_ms%@d),server,counter,instance,SUM(n),SUM(sum),MIN(min),MAX(max) " +
                "FROM perf_stat_hour WHERE hour_ms<@t GROUP BY 1,2,3,4 ON CONFLICT(day_ms,server,counter,instance) DO UPDATE SET n=n+excluded.n,sum=sum+excluded.sum,min=MIN(min,excluded.min),max=MAX(max,excluded.max);", tx))
            {
                rollUp.Parameters.AddWithValue("@d", RetentionDayMs);
                rollUp.Parameters.AddWithValue("@t", hours);
                rollUp.ExecuteNonQuery();
            }
            foreach (var step in new[] {
                new object[] { "DELETE FROM access_hour WHERE hour_ms < @t;", hours }, new object[] { "DELETE FROM perf_stat_hour WHERE hour_ms < @t;", hours },
                new object[] { "DELETE FROM perf_detail_hour WHERE hour_ms < @t;", detailHours }, new object[] { "DELETE FROM perf_minute WHERE hour_ms < @t;", detailHours },
                new object[] { "DELETE FROM size_hour WHERE hour_ms < @t;", queueHours }, new object[] { "DELETE FROM perf_stat_day WHERE day_ms < @t;", queueDays },
                new object[] { "DELETE FROM database_size_day WHERE day_ms < @t;", queueDays } })
            {
                using (var c = Command((string)step[0], tx))
                {
                    c.Parameters.AddWithValue("@t", (long)step[1]);
                    removed += c.ExecuteNonQuery();
                }
            }
            LastSchema15Purged = removed;
        }

        // ------------------------------------------------------------------ the step

        /// <summary>
        /// Schema 15 (from a committed schema 14): EnsureShape15, the version and nothing else, in ONE transaction. A database that is already at
        /// schema 15 gets the shape check (objects added by a later build are created here).
        /// </summary>
        void MigrateSchema15()
        {
            if (StoredSchemaVersion() >= 15)
            {
                if (!HasShape15())
                    using (var tx = Begin()) { EnsureShape15(tx); tx.Commit(); }
                if (DefersBackfillPending(null)) BackfillDefers();
                return;
            }
            using (var tx = Begin())
            {
                EnsureShape15(tx);
                SetMetadata(tx, "schema_version", "15", true);
                Schema15Step("additive15");
                tx.Commit();
            }
            Schema15Step("committed15");
            if (DefersBackfillPending(null)) BackfillDefers();
        }

        // ------------------------------------------------------------------ the count of the deferrals of the stored messages

        /// <summary>The deferrals of the stored messages are not all counted (metadata schema15_defers); read in the transaction of the caller when it gives one.</summary>
        internal bool DefersBackfillPending(SqliteTransaction tx)
        {
            try
            {
                using (var c = Command("SELECT value FROM metadata WHERE key='" + DefersKey + "';", tx))
                {
                    string value = c.ExecuteScalar() as string;
                    return value != null && !string.Equals(value, "done", StringComparison.Ordinal);
                }
            }
            catch (SqliteException) { return false; }
        }

        /// <summary>message_rollup has the count of the deferrals of schema 15.</summary>
        internal bool HasRollupDefersColumn(SqliteTransaction tx)
        {
            using (var c = Command("SELECT COUNT(*) FROM pragma_table_info('message_rollup') WHERE name='defers';", tx))
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 1;
        }

        /// <summary>The start of the next window to count, from the state; 0 when the state names none (the count then starts at the oldest event).</summary>
        long DefersCursor()
        {
            using (var c = Command("SELECT value FROM metadata WHERE key='" + DefersKey + "';"))
            {
                string value = c.ExecuteScalar() as string;
                long from;
                return value != null && value.StartsWith("scan:", StringComparison.Ordinal) &&
                    long.TryParse(value.Substring(5), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out from) ? from : 0;
            }
        }
        /// <summary>The last window is counted and the messages whose events of one instant were stored in another order are queued for their rollup: the queue is drained next.</summary>
        internal const string DefersOrderState = "order";

        bool DefersOrderPending()
        {
            using (var c = Command("SELECT value FROM metadata WHERE key='" + DefersKey + "';"))
                return string.Equals(c.ExecuteScalar() as string, DefersOrderState, StringComparison.Ordinal);
        }

        /// <summary>
        /// Counts the deferrals of the messages that are stored, and puts in the order of MessageEventOrder the messages whose events of one instant were stored in
        /// the order of their row ids: the events are read once, from the oldest, one window of time (DefersWindowMs) per transaction. In each window only the rows of
        /// the messages that have a DEFER event are written, with the number of their DEFER events, and the messages that have two events at the same millisecond
        /// that the order of their row ids does not give in that order are queued in message_rollup_dirty. The next window is recorded in the same transaction, so an
        /// interrupted pass resumes at the first window that was not committed, and doing a window again gives the same numbers and queues the same messages.
        /// After the last window the state is "order": the queue is drained in transactions of their own, as the recomputation of schema 14 does (what is not
        /// drained stays queued), and the state is "done". Memory does not depend on the number of messages: the keys of a window stay inside the statement.
        /// </summary>
        void BackfillDefers()
        {
            long from = DefersCursor();
            bool scanning = !DefersOrderPending();
            while (scanning)
            {
                using (var tx = Begin())
                {
                    object first;
                    using (var c = Command("SELECT MIN(time_ms) FROM message_event WHERE time_ms>=@from;", tx))
                    {
                        c.Parameters.AddWithValue("@from", from);
                        first = c.ExecuteScalar();
                    }
                    if (first == null || first is DBNull)
                    {
                        SetMetadata(tx, DefersKey, DefersOrderState, true);
                        tx.Commit();
                        break;
                    }
                    long at = Convert.ToInt64(first, CultureInfo.InvariantCulture);
                    long start = Math.Max(from, at - ((at % DefersWindowMs + DefersWindowMs) % DefersWindowMs)), end = start + DefersWindowMs;
                    using (var c = Command("UPDATE message_rollup SET defers=(SELECT COUNT(*) FROM message_event e WHERE e.msg_hash=message_rollup.msg_hash AND " +
                        "e.message_id=message_rollup.identity COLLATE BINARY AND e.event_id='DEFER') WHERE kind=" + MessageKindMessage.ToString(CultureInfo.InvariantCulture) + " AND identity IN " +
                        "(SELECT message_id FROM message_event INDEXED BY ix_msg_flow WHERE time_ms>=@a AND time_ms<@b AND event_id='DEFER' AND message_id IS NOT NULL);", tx))
                    {
                        c.Parameters.AddWithValue("@a", start);
                        c.Parameters.AddWithValue("@b", end);
                        c.ExecuteNonQuery();
                    }
                    // The events of one message at one millisecond, in the order of their row ids and in the order of MessageEventOrder: a message where the two differ is queued.
                    if (!Schema14RecomputePending(tx)) using (var c = Command("INSERT OR IGNORE INTO message_rollup_dirty SELECT 'message',message_id,msg_hash FROM (SELECT DISTINCT message_id,msg_hash FROM (" +
                        "SELECT e.message_id AS message_id,e.msg_hash AS msg_hash," +
                        "row_number() OVER (PARTITION BY e.message_id,e.time_ms ORDER BY e.id) AS by_id," +
                        "row_number() OVER (PARTITION BY e.message_id,e.time_ms ORDER BY " + MessageEventOrder.SqlOrderOf("e") + ") AS by_content " +
                        "FROM message_event e WHERE e.time_ms>=@a AND e.time_ms<@b AND e.message_id IS NOT NULL AND " +
                        "EXISTS(SELECT 1 FROM message_event f INDEXED BY ix_msg_flow WHERE f.time_ms=e.time_ms AND f.message_id=e.message_id AND f.id<>e.id)) WHERE by_id<>by_content);", tx))
                    {
                        c.Parameters.AddWithValue("@a", start);
                        c.Parameters.AddWithValue("@b", end);
                        c.ExecuteNonQuery();
                    }
                    SetMetadata(tx, DefersKey, "scan:" + end.ToString(CultureInfo.InvariantCulture), true);
                    tx.Commit();
                    from = end;
                }
                Schema15Step("defers-window");
                if (WalBytes > 1L << 30) Checkpoint("TRUNCATE");
            }
            // The recomputation of schema 14 left to the end of the collection holds every message in the queue already: it puts them in order too.
            if (!Schema14RecomputePending(null))
            {
                Schema15Step("order");
                RecomputingInPlace = true;
                try
                {
                    DrainMessageRollups(Schema14ChunkKeys, System.Threading.CancellationToken.None, () =>
                    {
                        Schema15Step("order-chunk");
                        if (WalBytes > 1L << 30) Checkpoint("TRUNCATE");
                    });
                }
                finally { RecomputingInPlace = false; }
            }
            using (var tx = Begin())
            {
                SetMetadata(tx, DefersKey, "done", true);
                tx.Commit();
            }
            Schema15Step("defers-done");
        }

        // ------------------------------------------------------------------ the shape

        /// <summary>Every table, automatic index and column of schema 15 exists (the cheap check of an open of a schema-15 database).</summary>
        bool HasShape15()
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            using (var c = Command("SELECT name FROM sqlite_master WHERE type IN('table','index');"))
            using (var r = c.ExecuteReader()) while (r.Read()) names.Add(r.GetString(0));
            if (!Schema15Tables.All(t => names.Contains(t[0])) || !Schema15AutoIndexes.All(index => names.Contains(index[0]))) return false;
            foreach (var table in Schema15Columns.Select(col => col[0]).Distinct())
            {
                var columns = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                using (var c = Command("SELECT name FROM pragma_table_info('" + table + "');"))
                using (var r = c.ExecuteReader()) while (r.Read()) columns.Add(r.GetString(0));
                if (!Schema15Columns.Where(col => col[0] == table).All(col => columns.Contains(col[1]))) return false;
            }
            return true;
        }

        /// <summary>Creates every missing table and column of schema 15; idempotent. Existing tables keep their rows and their text.</summary>
        void EnsureShape15(SqliteTransaction tx)
        {
            var tables = new HashSet<string>(StringComparer.Ordinal);
            using (var c = Command("SELECT name FROM sqlite_master WHERE type='table';", tx))
            using (var r = c.ExecuteReader()) while (r.Read()) tables.Add(r.GetString(0));
            foreach (var table in Schema15Tables)
                if (!tables.Contains(table[0])) Exec(tx, table[1] + ";");
            bool counted = false;
            foreach (var column in Schema15Columns)
            {
                bool present;
                using (var c = Command("SELECT COUNT(*) FROM pragma_table_info('" + column[0] + "') WHERE name=@n;", tx))
                {
                    c.Parameters.AddWithValue("@n", column[1]);
                    present = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0;
                }
                if (present) continue;
                Exec(tx, "ALTER TABLE " + column[0] + " ADD COLUMN " + column[1] + " " + column[2] + ";");
                if (column[0] == "message_rollup" && column[1] == "defers") counted = true;
            }
            // The stored messages get their count of deferrals after the upgrade (BackfillDefers); a table without a row has nothing to count.
            if (counted)
            {
                bool stored;
                using (var c = Command("SELECT EXISTS(SELECT 1 FROM message_rollup);", tx)) stored = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0;
                SetMetadata(tx, DefersKey, stored ? "scan:0" : "done", true);
            }
        }
    }

    public sealed partial class Store
    {
        /// <summary>The key of the daily check of the functions of a server (metadata): the key is this prefix and the lower-case name, the value the day (UTC, milliseconds), a bar, and the findings.</summary>
        internal const string FunctionsCheckPrefix = "functions_check:";

        /// <summary>
        /// The role and the functions of a server as the collection read it, one row per server and change: the row is added when the latest row of the server says
        /// something else (or there is none). The reports and the portal read it, never the configuration. Returns whether a row was added; false too when the database has no
        /// such table (it is not upgraded). since_ms never goes backwards for a server, even when the clock of the collector does.
        /// </summary>
        public bool SaveServerProfile(string server, string role, string functions, long nowMs)
        {
            if (string.IsNullOrWhiteSpace(server) || !HasTable("server_profile")) return false;
            role = role ?? ""; functions = functions ?? "";
            using (var tx = Begin())
            {
                bool found = false;
                long last = 0;
                string lastRole = null, lastFunctions = null;
                using (var c = Command("SELECT since_ms, role, functions FROM server_profile WHERE server=@s ORDER BY since_ms DESC LIMIT 1;", tx))
                {
                    c.Parameters.AddWithValue("@s", server);
                    using (var r = c.ExecuteReader())
                        if (r.Read()) { found = true; last = r.GetInt64(0); lastRole = r.GetString(1); lastFunctions = r.GetString(2); }
                }
                if (found && string.Equals(lastRole, role, StringComparison.Ordinal) && string.Equals(lastFunctions, functions, StringComparison.Ordinal)) { tx.Commit(); return false; }
                using (var c = Command("INSERT INTO server_profile(server, since_ms, role, functions) VALUES(@s, @t, @r, @f);", tx))
                {
                    c.Parameters.AddWithValue("@s", server);
                    c.Parameters.AddWithValue("@t", found && nowMs <= last ? last + 1 : nowMs);
                    c.Parameters.AddWithValue("@r", role);
                    c.Parameters.AddWithValue("@f", functions);
                    c.ExecuteNonQuery();
                }
                tx.Commit();
                return true;
            }
        }

        /// <summary>Keeps what the daily check of the functions of a server found (an empty text: nothing) and the day it was made.</summary>
        public void SaveFunctionsCheck(string server, long dayMs, string findings)
        {
            if (string.IsNullOrWhiteSpace(server)) return;
            using (var tx = Begin())
            {
                SetMetadata(tx, FunctionsCheckPrefix + server.ToLowerInvariant(), dayMs.ToString(CultureInfo.InvariantCulture) + "|" + (findings ?? ""), true);
                tx.Commit();
            }
        }
    }

    /// <summary>The profile of each server (server_profile) as a report or the portal reads it.</summary>
    internal static class ServerProfiles
    {
        /// <summary>The functions of each server at the end of a period: the latest row that starts before it, by server (any letter case). A server that has no row, and an Edge Transport server (it does transport only, not by choice), is not in the answer.</summary>
        internal static Dictionary<string, string> Functions(Func<string, SqliteCommand> command, long toMs)
        {
            var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            using (var c = command(FunctionsSql))
            {
                c.Parameters.AddWithValue("@to", toMs);
                using (var r = c.ExecuteReader()) while (r.Read()) result[r.GetString(0)] = r.GetString(1);
            }
            return result;
        }

        /// <summary>The statement of Functions (a reader that is not a command runs the same text, with @to).</summary>
        internal const string FunctionsSql = "SELECT p.server, p.functions FROM server_profile p WHERE p.role <> 'Edge' AND p.since_ms = (SELECT MAX(q.since_ms) FROM server_profile q WHERE q.server = p.server AND q.since_ms < @to);";

        /// <summary>The role of each server at the end of a period: the latest row that starts before it, by server (any letter case).</summary>
        internal static Dictionary<string, string> Roles(Func<string, SqliteCommand> command, long toMs)
        {
            var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            using (var c = command("SELECT p.server, p.role FROM server_profile p WHERE p.since_ms = (SELECT MAX(q.since_ms) FROM server_profile q WHERE q.server = p.server AND q.since_ms < @to);"))
            {
                c.Parameters.AddWithValue("@to", toMs);
                using (var r = c.ExecuteReader()) while (r.Read()) result[r.GetString(0)] = r.GetString(1);
            }
            return result;
        }

        /// <summary>The same as Functions, and an empty answer for a database that has no server_profile table.</summary>
        internal static Dictionary<string, string> FunctionsOrNone(Func<string, SqliteCommand> command, long toMs)
        {
            try { return Functions(command, toMs); }
            catch (SqliteException) { return new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase); }
        }

        /// <summary>Whether the text of functions of a server (ClientAccess,Transport) names the function: a server without a row, or with an empty text, does both.</summary>
        internal static bool Does(Dictionary<string, string> functions, string server, string function)
        {
            string text;
            if (functions == null || !functions.TryGetValue(server ?? "", out text) || string.IsNullOrEmpty(text)) return true;
            return text.Split(',').Any(x => string.Equals(x, function, StringComparison.OrdinalIgnoreCase));
        }
    }
}
