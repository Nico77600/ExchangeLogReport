// =============================================================================
//  Exchange Log Report - engine, part 2b: schema 14
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  Schema 14 adds, in one step after schema 13:
//    smtp_connection_hour  additive counters of the SMTP sessions per hour, with or without mail
//    smtp_transaction.tls_detail, smtp_tls_hour, smtp_tls_dirty   cipher and key exchange of the TLS sessions and their hourly counts
//    mail_stat_hour, mail_stat_dirty    hourly statistics derived from message_rollup and the queue of the rollup rows to count again
//    mail_domain_hour    the sender and recipient domains of the messages per hour of their last event, filled from the newest hour back (metadata mail_domain_from_ms)
//    message_event.custom_data          rule identifier, action and mode of the agent events
//    message_rollup.family, result, sendings, marks   the result of a message, from its events (the result model), computed again for every stored message by the upgrade
//    queue_metric, queue_stat_5m, queue_stat_hour, transport_episode, queue_nexthop_hour   transport queue and connectivity history
//    discover_snapshot, discover_object   dated snapshots of the directory objects found by -Mode Discover
//    integrity_seal, integrity_range   the signed ledger of the runs and the digests of the rows they added (Engine.Integrity.cs)
//  The upgrade has two parts. The additive part (tables, columns, triggers, metadata and the version) is ONE transaction. The recomputation of
//  the message rows follows through message_rollup_dirty, in transactions of their own: an interrupted upgrade is completed by the next writable
//  open, and the portal answers RollupPending until the queue is empty. EnsureShape14 is the only place that creates the objects of this schema.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The plan of a pending upgrade, read without changing anything (the announcement of the host is built from it).</summary>
    public sealed class UpgradePlan
    {
        public int From, To;                 // 14 -> 15 (or an older source)
        public long DatabaseBytes, Messages; // size of the file; message_rollup rows to reconcile
        public long EstimatedSeconds;        // from Messages and the measured rate of the reconciliation
        public string[] Changes;             // one plain sentence per change
    }

    public sealed partial class Store
    {
        internal const long RetentionDayMs = 86400000L;
        /// <summary>Default retention of the 5-minute queue statistics and of the hourly queue statistics (days), as Storage.QueueDetailRetentionDays and Storage.QueueRetentionDays.</summary>
        public const int DefaultQueueDetailRetentionDays = 35, DefaultQueueRetentionDays = 400;
        internal const long QueueBucketMs = 300000L;

        internal const string RulesVersionKey = "recipient_rules_version", RecomputeKey = "schema14_recompute",
            SmtpConnectionsSinceKey = "smtp_connections_since_ms", TlsDetailSinceKey = "tls_detail_since_ms", CustomDataSinceKey = "custom_data_since_ms",
            EasEvidenceScanKey = "identity_evidence_scan_eas", DiscoverLastKey = "discover_last_ms";

        /// <summary>
        /// true: the opening of a database leaves the recomputation of the message rows in message_rollup_dirty (the end of a collection that defers its
        /// rollups drains it, Collection.DeferRollups); false (default): the open drains it in transactions of its own before it returns, which is what a
        /// report and the copy maintenance need. Set before opening the store.
        /// </summary>
        public static bool DeferSchema14Recompute;

        /// <summary>Messages reconciled per second by the recomputation, for the estimate of the plan (a measured order of magnitude on a 100,000-message database).</summary>
        internal const long Schema14KeysPerSecond = 3000;
        /// <summary>Keys reconciled per transaction by the recomputation of an open (tests lower it to interrupt the drain between two chunks).</summary>
        internal static int Schema14ChunkKeys = 100000;

        /// <summary>Tests: called with the name of each step of the upgrade ("additive", "committed", "recompute", "recompute-chunk", "done"). A hook that stops the process simulates a kill.</summary>
        internal static Action<string> Schema14StepHook;

        static void Schema14Step(string step) { var hook = Schema14StepHook; if (hook != null) hook(step); }

        // ------------------------------------------------------------------ the objects

        /// <summary>Name and canonical CREATE TABLE text of every table of schema 14 (message_rollup is extended by Schema14Columns).</summary>
        internal static readonly string[][] Schema14Tables = {
            new[] { "smtp_connection_hour", "CREATE TABLE smtp_connection_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, direction TEXT NOT NULL, role TEXT NOT NULL DEFAULT '', " +
                "connector TEXT NOT NULL DEFAULT '' COLLATE NOCASE, tls TEXT NOT NULL DEFAULT '', outcome INTEGER NOT NULL, n INTEGER NOT NULL, " +
                "PRIMARY KEY(hour_ms, server, direction, role, connector, tls, outcome)) WITHOUT ROWID" },
            new[] { "smtp_tls_hour", "CREATE TABLE smtp_tls_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, direction TEXT NOT NULL, connector TEXT NOT NULL DEFAULT '' COLLATE NOCASE, " +
                "tls TEXT NOT NULL DEFAULT '', cipher TEXT NOT NULL DEFAULT '', kex TEXT NOT NULL DEFAULT '', n INTEGER NOT NULL, " +
                "PRIMARY KEY(hour_ms, server, direction, connector, tls, cipher, kex)) WITHOUT ROWID" },
            new[] { "smtp_tls_dirty", "CREATE TABLE smtp_tls_dirty(hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, PRIMARY KEY(hour_ms, server)) WITHOUT ROWID" },
            new[] { "mail_stat_hour", "CREATE TABLE mail_stat_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, direction INTEGER NOT NULL, status INTEGER NOT NULL, " +
                "duration_class INTEGER NOT NULL, size_class INTEGER NOT NULL, n INTEGER NOT NULL, bytes INTEGER NOT NULL, duration_ms INTEGER NOT NULL, " +
                "PRIMARY KEY(hour_ms, server, direction, status, duration_class, size_class)) WITHOUT ROWID" },
            new[] { "mail_stat_dirty", "CREATE TABLE mail_stat_dirty(rollup_id INTEGER PRIMARY KEY)" },
            new[] { "mail_domain_hour", "CREATE TABLE mail_domain_hour(" +
                "hour_ms INTEGER NOT NULL, direction INTEGER NOT NULL, side INTEGER NOT NULL, domain TEXT NOT NULL, messages INTEGER NOT NULL, bytes INTEGER NOT NULL, refused INTEGER NOT NULL, " +
                "PRIMARY KEY(hour_ms, direction, side, domain)) WITHOUT ROWID" },
            new[] { "queue_metric", "CREATE TABLE queue_metric(id INTEGER PRIMARY KEY, name TEXT NOT NULL COLLATE NOCASE UNIQUE)" },
            new[] { "queue_stat_5m", "CREATE TABLE queue_stat_5m(" +
                "bucket_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, metric INTEGER NOT NULL, source INTEGER NOT NULL, " +
                "n INTEGER NOT NULL, sum REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, " +
                "PRIMARY KEY(bucket_ms, server, metric, source)) WITHOUT ROWID" },
            new[] { "queue_stat_hour", "CREATE TABLE queue_stat_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, metric INTEGER NOT NULL, source INTEGER NOT NULL, " +
                "n INTEGER NOT NULL, sum REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, hist BLOB, " +
                "PRIMARY KEY(hour_ms, server, metric, source)) WITHOUT ROWID" },
            new[] { "transport_episode", "CREATE TABLE transport_episode(" +
                "server TEXT NOT NULL COLLATE NOCASE, kind TEXT NOT NULL, start_ms INTEGER NOT NULL, end_ms INTEGER, source INTEGER NOT NULL, detail TEXT, " +
                "PRIMARY KEY(server, kind, start_ms, source)) WITHOUT ROWID" },
            new[] { "queue_nexthop_hour", "CREATE TABLE queue_nexthop_hour(" +
                "hour_ms INTEGER NOT NULL, server TEXT NOT NULL COLLATE NOCASE, next_hop TEXT NOT NULL COLLATE NOCASE, " +
                "sessions INTEGER, failed INTEGER, messages INTEGER, bytes INTEGER, queue_max INTEGER, queue_sum INTEGER, " +
                "PRIMARY KEY(hour_ms, server, next_hop)) WITHOUT ROWID" },
            new[] { "discover_snapshot", "CREATE TABLE discover_snapshot(id INTEGER PRIMARY KEY, taken_ms INTEGER NOT NULL UNIQUE, imported_ms INTEGER NOT NULL, origin TEXT)" },
            new[] { "discover_object", "CREATE TABLE discover_object(" +
                "kind TEXT NOT NULL COLLATE NOCASE, guid TEXT NOT NULL COLLATE NOCASE, name TEXT, data TEXT, " +
                "first_snapshot INTEGER NOT NULL, last_snapshot INTEGER NOT NULL, PRIMARY KEY(kind, guid)) WITHOUT ROWID" },
            new[] { "integrity_seal", "CREATE TABLE integrity_seal(" +
                "seq INTEGER PRIMARY KEY, run_id INTEGER, time_ms INTEGER NOT NULL, reason TEXT NOT NULL, account TEXT, tool_version TEXT, schema_version INTEGER NOT NULL, " +
                "schema_hash TEXT NOT NULL, facts TEXT NOT NULL, key_id TEXT NOT NULL, prev_hash TEXT NOT NULL, ranges_hash TEXT NOT NULL, hash TEXT NOT NULL, signature BLOB NOT NULL)" },
            new[] { "integrity_range", "CREATE TABLE integrity_range(" +
                "tbl TEXT NOT NULL, from_id INTEGER NOT NULL, to_id INTEGER NOT NULL, row_count INTEGER NOT NULL, min_ms INTEGER NOT NULL, max_ms INTEGER NOT NULL, " +
                "digest TEXT NOT NULL, seal INTEGER NOT NULL, PRIMARY KEY(tbl, from_id)) WITHOUT ROWID" }
        };

        /// <summary>The automatic indexes (UNIQUE columns) the tables of Schema14Tables create: their sqlite_master name and their table.</summary>
        internal static readonly string[][] Schema14AutoIndexes = {
            new[] { "sqlite_autoindex_queue_metric_1", "queue_metric" }, new[] { "sqlite_autoindex_discover_snapshot_1", "discover_snapshot" } };

        /// <summary>Table, column and declared type (with its constraints) of every column schema 14 adds to an existing table, in the order they are added.</summary>
        internal static readonly string[][] Schema14Columns = {
            new[] { "smtp_transaction", "tls_detail", "TEXT" },
            new[] { "message_event", "custom_data", "TEXT" },
            new[] { "message_rollup", "family", "INTEGER" },
            new[] { "message_rollup", "result", "INTEGER" },
            new[] { "message_rollup", "sendings", "INTEGER NOT NULL DEFAULT 1" },
            new[] { "message_rollup", "marks", "INTEGER NOT NULL DEFAULT 0" }
        };

        /// <summary>The message_rollup definition of schema 14: the schema-13 text with the four columns added before its table constraint, as ALTER TABLE ADD COLUMN stores it.</summary>
        internal static readonly string Schema14RollupTableSql = ServeRollupTableSql.Replace(", UNIQUE(kind,identity))",
            string.Concat(Schema14Columns.Where(c => c[0] == "message_rollup").Select(c => ", " + c[1] + " " + c[2])) + ", UNIQUE(kind,identity))");

        /// <summary>Name, table and canonical text of the triggers that queue the rollup rows to count in the hourly statistics (every writer that keeps its triggers on).</summary>
        internal static readonly string[][] Schema14Triggers = {
            new[] { "tr_message_rollup_stat_insert", "message_rollup", "CREATE TRIGGER tr_message_rollup_stat_insert AFTER INSERT ON message_rollup BEGIN INSERT INTO mail_stat_dirty VALUES(NEW.id) ON CONFLICT DO NOTHING; END" },
            new[] { "tr_message_rollup_stat_update", "message_rollup", "CREATE TRIGGER tr_message_rollup_stat_update AFTER UPDATE OF member_first_ms,member_last_ms,first_ms,last_ms,status,family,result,direction,servers,size_kb,recipient_count,delivered,failed,sendings,marks,events_count,kind ON message_rollup BEGIN INSERT INTO mail_stat_dirty VALUES(NEW.id) ON CONFLICT DO NOTHING; END" },
            new[] { "tr_message_rollup_stat_delete", "message_rollup", "CREATE TRIGGER tr_message_rollup_stat_delete AFTER DELETE ON message_rollup BEGIN INSERT INTO mail_stat_dirty VALUES(OLD.id) ON CONFLICT DO NOTHING; END" }
        };

        // ------------------------------------------------------------------ the hooks

        /// <summary>Counts the queued rollup rows in the hourly statistics and the queued SMTP hours in the TLS counts (the statistics lot); called where the rollups are reconciled, in the same transaction.</summary>
        partial void RefreshSchema14Derived(SqliteTransaction tx);

        /// <summary>The retention of the schema-14 tables; the three cutoffs are those of Purge. LastSchema14Purged is the number of rows it removed.</summary>
        partial void PurgeSchema14(long retentionCutoffMs, long queueDetailCutoffMs, long queueCutoffMs, SqliteTransaction tx);

        /// <summary>Rows removed by the last PurgeSchema14.</summary>
        internal long LastSchema14Purged { get; private set; }

        partial void PurgeSchema14(long retentionCutoffMs, long queueDetailCutoffMs, long queueCutoffMs, SqliteTransaction tx)
        {
            long removed = 0;
            // Whole hours (and 5-minute buckets) before a cutoff go; the one that the cutoff cuts stays, as mail_flow_hour does.
            long hours = FloorHour(retentionCutoffMs), details = queueDetailCutoffMs - ((queueDetailCutoffMs % QueueBucketMs + QueueBucketMs) % QueueBucketMs), queueHours = FloorHour(queueCutoffMs);
            foreach (var step in new[] {
                new[] { "DELETE FROM smtp_connection_hour WHERE hour_ms < @t;", "h" }, new[] { "DELETE FROM smtp_tls_hour WHERE hour_ms < @t;", "h" },
                new[] { "DELETE FROM smtp_tls_dirty WHERE hour_ms < @t;", "h" }, new[] { "DELETE FROM mail_stat_hour WHERE hour_ms < @t;", "h" }, new[] { "DELETE FROM mail_domain_hour WHERE hour_ms < @t;", "h" },
                new[] { "DELETE FROM queue_stat_5m WHERE bucket_ms < @t;", "d" },
                new[] { "DELETE FROM queue_stat_hour WHERE hour_ms < @t;", "q" }, new[] { "DELETE FROM queue_nexthop_hour WHERE hour_ms < @t;", "q" },
                new[] { "DELETE FROM transport_episode WHERE COALESCE(end_ms, start_ms) < @t;", "e" } })
            {
                long cutoff = step[1] == "h" ? hours : step[1] == "d" ? details : step[1] == "q" ? queueHours : queueCutoffMs;
                using (var c = Command(step[0], tx))
                {
                    c.Parameters.AddWithValue("@t", cutoff);
                    removed += c.ExecuteNonQuery();
                }
            }
            LastSchema14Purged = removed;
        }

        // ------------------------------------------------------------------ the pending upgrade

        /// <summary>
        /// What the next writable open of this database would do, read without changing anything (a read-only open, like RequiresUpgrade); null when
        /// the database does not exist or is current. A database whose recomputation of the schema-14 upgrade was interrupted gives a plan that
        /// finishes it (from 15 to 15 when the schema is current). A newer schema is refused with the message of the open.
        /// </summary>
        public static UpgradePlan PendingUpgrade(string path)
        {
            if (string.IsNullOrEmpty(path) || !File.Exists(path)) return null;
            int to = int.Parse(SchemaVersion, CultureInfo.InvariantCulture);
            using (var s = new Store(path, true, null, false))
            {
                int from = s.StoredSchemaVersion();
                bool recompute = from >= 14 && s.Schema14RecomputePending(null);
                bool defers = from >= 15 && s.DefersBackfillPending(null);
                if (!s.UpgradePending && !recompute && !defers) return null;
                var plan = new UpgradePlan { From = from, To = to };
                foreach (string suffix in new[] { "", "-wal" })
                {
                    var f = new FileInfo(path + suffix);
                    if (f.Exists) plan.DatabaseBytes += f.Length;
                }
                plan.Messages = recompute ? s.CountRows("message_rollup_dirty") : from >= 14 ? 0 : s.CountRows(s.HasTable("message_rollup") ? "message_rollup" : "message_event");
                plan.EstimatedSeconds = plan.Messages / Schema14KeysPerSecond + 1;
                if (from < 15 || defers) plan.EstimatedSeconds += s.CountRows("message_event") / DefersEventsPerSecond;
                var changes = new List<string>();
                if (recompute)
                    changes.Add("Finishes the recomputation of the message results that an earlier start did not complete (" + plan.Messages.ToString(CultureInfo.InvariantCulture) + " messages left).");
                if (defers)
                    changes.Add("Finishes counting the deferrals of the stored messages, and putting their events in order, that an earlier start did not complete.");
                if (from < 14)
                {
                    if (from < 13) changes.Add("Brings the database from schema " + from.ToString(CultureInfo.InvariantCulture) + " to schema 13 first (message rollups, SMTP clients, mail flow per hour).");
                    changes.Add("Adds the hourly counters of the SMTP connections, counted from the upgrade on.");
                    changes.Add("Adds the TLS cipher of the SMTP sessions, recorded from the upgrade on.");
                    changes.Add("Adds the rule identifier of the agent events, recorded from the upgrade on.");
                    changes.Add("Adds the hourly mail statistics, built from the stored messages.");
                    changes.Add("Computes the result of the " + plan.Messages.ToString(CultureInfo.InvariantCulture) + " stored messages again: its family, its code, its sendings and its marks.");
                    changes.Add("Adds the transport queue and connectivity history tables.");
                    changes.Add("Adds the tables of the dated Discover snapshots.");
                    changes.Add("Adds the two tables of the integrity ledger, which starts at the first collection.");
                }
                if (from < 15)
                {
                    changes.Add("Adds the tables of the sizes, of the performance counters, of the client requests per hour and of the profile of each server, empty until they are collected.");
                    changes.Add("Adds the count of the deferrals to the stored messages and counts it for the stored events, one hour of events at a time; only the messages that were deferred are written; computes again the messages that have two events at the same millisecond that were stored in another order than the one the reports give; the portal says the statistics are being counted until it is done.");
                    changes.Add("A database of schema 15 cannot be opened by version 3.2 or older.");
                }
                plan.Changes = changes.ToArray();
                return plan;
            }
        }

        long CountRows(string table)
        {
            try { using (var c = Command("SELECT COUNT(*) FROM " + table + ";")) return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture); }
            catch (SqliteException) { return 0; }
        }

        // ------------------------------------------------------------------ the step

        /// <summary>
        /// Schema 14 (from a committed schema 13): the additive part (EnsureShape14, the metadata and the version) in ONE transaction, then the
        /// recomputation of the message rows through message_rollup_dirty. A database that is already at schema 14 gets the shape check (objects
        /// added by a later build are created here) and finishes an interrupted recomputation.
        /// </summary>
        void MigrateSchema14()
        {
            if (StoredSchemaVersion() >= 14)
            {
                if (!HasShape14())
                    using (var tx = Begin()) { EnsureShape14(tx); tx.Commit(); }
                if (Schema14RecomputePending(null) && !DeferSchema14Recompute) DrainSchema14Recompute();
                return;
            }
            using (var tx = Begin())
            {
                EnsureShape14(tx);
                long now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                foreach (string key in new[] { SmtpConnectionsSinceKey, TlsDetailSinceKey, CustomDataSinceKey })
                    SetMetadata(tx, key, now.ToString(CultureInfo.InvariantCulture), false);
                SetMetadata(tx, RulesVersionKey, "2", true);
                SetMetadata(tx, "schema_version", "14", true);
                Schema14Step("additive");
                tx.Commit();
            }
            Schema14Step("committed");
            if (Schema14RecomputePending(null) && !DeferSchema14Recompute) DrainSchema14Recompute();
        }

        void SetMetadata(SqliteTransaction tx, string key, string value, bool overwrite)
        {
            using (var c = Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO " + (overwrite ? "UPDATE SET value=excluded.value;" : "NOTHING;"), tx))
            {
                c.Parameters.AddWithValue("@k", key); c.Parameters.AddWithValue("@v", value);
                c.ExecuteNonQuery();
            }
        }

        /// <summary>Drains the queue of the recomputation in transactions of their own (resumable: what is not drained stays queued).</summary>
        void DrainSchema14Recompute()
        {
            Schema14Step("recompute");
            RecomputingInPlace = true;
            try
            {
                DrainMessageRollups(Schema14ChunkKeys, CancellationToken.None, () =>
                {
                    Schema14Step("recompute-chunk");
                    if (WalBytes > 1L << 30) Checkpoint("TRUNCATE");
                });
            }
            finally { RecomputingInPlace = false; }
            Schema14Step("done");
        }

        /// <summary>The reconciliation changes the rows that exist with UPDATE statements (the recomputation of the stored rows after the upgrade).</summary>
        internal bool RecomputingInPlace { get; private set; }

        /// <summary>The recomputation of the message rows of the upgrade is not finished (metadata schema14_recompute).</summary>
        internal bool Schema14RecomputePending(SqliteTransaction tx)
        {
            try
            {
                using (var c = Command("SELECT value FROM metadata WHERE key='" + RecomputeKey + "';", tx)) return string.Equals(c.ExecuteScalar() as string, "pending", StringComparison.Ordinal);
            }
            catch (SqliteException) { return false; }
        }

        /// <summary>Marks the recomputation done when the queue is empty, in the transaction of the call that drained it.</summary>
        void CompleteSchema14Recompute(SqliteTransaction tx)
        {
            using (var c = Command("UPDATE metadata SET value='done' WHERE key='" + RecomputeKey + "' AND value='pending' AND NOT EXISTS(SELECT 1 FROM message_rollup_dirty);", tx))
                c.ExecuteNonQuery();
        }

        /// <summary>The table exists, read in the transaction of the caller.</summary>
        internal bool TableExists(string name, SqliteTransaction tx)
        {
            using (var c = Command("SELECT 1 FROM sqlite_master WHERE type='table' AND name=@n;", tx))
            {
                c.Parameters.AddWithValue("@n", name);
                return c.ExecuteScalar() != null;
            }
        }

        /// <summary>message_rollup has the result columns of schema 14.</summary>
        internal bool HasRollupResultColumns(SqliteTransaction tx)
        {
            using (var c = Command("SELECT COUNT(*) FROM pragma_table_info('message_rollup') WHERE name IN('family','result','sendings','marks');", tx))
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 4;
        }

        // ------------------------------------------------------------------ the shape

        /// <summary>Every table, automatic index, column and trigger of schema 14 exists with its canonical text (the cheap check of an open of a schema-14 database).</summary>
        bool HasShape14()
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            using (var c = Command("SELECT name FROM sqlite_master WHERE type IN('table','trigger','index');"))
            using (var r = c.ExecuteReader()) while (r.Read()) names.Add(r.GetString(0));
            if (!Schema14Tables.All(t => names.Contains(t[0])) || !Schema14AutoIndexes.All(index => names.Contains(index[0]))) return false;
            foreach (var trigger in Schema14Triggers) if (!SchemaObjectIs("trigger", trigger[0], trigger[2], null)) return false;
            foreach (var table in Schema14Columns.Select(col => col[0]).Distinct())
            {
                var columns = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                using (var c = Command("SELECT name FROM pragma_table_info('" + table + "');"))
                using (var r = c.ExecuteReader()) while (r.Read()) columns.Add(r.GetString(0));
                if (!Schema14Columns.Where(col => col[0] == table).All(col => columns.Contains(col[1]))) return false;
            }
            return true;
        }

        /// <summary>
        /// Creates every missing table, column and trigger of schema 14, and replaces a trigger whose text differs; idempotent. A table, a column or a
        /// trigger of the hourly statistics that was missing queues every rollup row for them again; a missing result column queues every message
        /// for the recomputation (metadata schema14_recompute). Existing tables keep their rows and their text.
        /// </summary>
        void EnsureShape14(SqliteTransaction tx)
        {
            var tables = new HashSet<string>(StringComparer.Ordinal);
            using (var c = Command("SELECT name FROM sqlite_master WHERE type='table';", tx))
            using (var r = c.ExecuteReader()) while (r.Read()) tables.Add(r.GetString(0));
            bool stats = false, results = false;
            foreach (var table in Schema14Tables)
            {
                if (tables.Contains(table[0])) continue;
                Exec(tx, table[1] + ";");
                if (table[0] == "mail_stat_hour" || table[0] == "mail_stat_dirty") stats = true;
            }
            foreach (var column in Schema14Columns)
            {
                bool present;
                using (var c = Command("SELECT COUNT(*) FROM pragma_table_info('" + column[0] + "') WHERE name=@n;", tx))
                {
                    c.Parameters.AddWithValue("@n", column[1]);
                    present = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0;
                }
                if (present) continue;
                Exec(tx, "ALTER TABLE " + column[0] + " ADD COLUMN " + column[1] + " " + column[2] + ";");
                if (column[0] == "message_rollup") { results = true; stats = true; }
            }
            foreach (var trigger in Schema14Triggers)
            {
                if (SchemaObjectIs("trigger", trigger[0], trigger[2], tx)) continue;
                Exec(tx, "DROP TRIGGER IF EXISTS " + trigger[0] + ";" + trigger[2] + ";");
                stats = true;
            }
            // A bucket of the hourly statistics may have changed while its queue or its trigger was missing: every rollup row is counted again.
            if (stats) Exec(tx, "INSERT OR IGNORE INTO mail_stat_dirty SELECT id FROM message_rollup;");
            if (results)
            {
                Exec(tx, "INSERT OR IGNORE INTO message_rollup_dirty SELECT CASE kind WHEN 0 THEN 'message' ELSE 'smtp' END,identity,msg_hash FROM message_rollup;");
                bool queued;
                using (var c = Command("SELECT EXISTS(SELECT 1 FROM message_rollup_dirty);", tx)) queued = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0;
                SetMetadata(tx, RecomputeKey, queued ? "pending" : "done", true);
            }
            else
            {
                // A fresh database, or one whose version was written before the metadata: nothing is pending.
                SetMetadata(tx, RecomputeKey, "done", false);
            }
        }

        // ------------------------------------------------------------------ the compatibility mapping of the status

        /// <summary>
        /// The result family (1 delivered, 2 sent to next hop, 3 end not visible, 4 pending, 5 not delivered, 6 not sent by design, 7 refused at the
        /// door, 0 unknown) of the status that schemas 8 to 13 store: the family of an identity that has SMTP rows and no tracking event, and of a message the
        /// result model gives no family.
        /// </summary>
        internal static int LegacyResultFamily(string status)
        {
            if (status == null) return 0;
            switch (status)
            {
                case "Delivered": case "Delivered and sent to external": case "Delivered and handed off": return 1;
                case "Sent to external": case "Handed off outside collection": case "Sent (SMTP)": return 2;
                case "In transit": case "Accepted (SMTP)": return 3;
                case "Deferred": return 4;
                case "Failed": case "Partially failed": case "Poison": case "Dropped": case "Partially dropped": return 5;
                case "Suppressed (by design)": return 6;
                case "Deferred (SMTP)": case "Rejected (SMTP)": case "Not completed (SMTP)": return 7;
                default: return 0;
            }
        }
    }
}
