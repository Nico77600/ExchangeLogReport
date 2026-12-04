using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    public sealed partial class Store
    {
        /// <summary>
        /// Schema 11: kind is a code (0 message, 1 smtp), status/direction/servers/events are codes of message_rollup_value (NULL stays NULL for the three
        /// nullable ones), and first_ms/last_ms are NULL when they equal member_first_ms/member_last_ms (readers use COALESCE). The integrity constraint
        /// UNIQUE(kind,identity) of schema 10 is kept, and so is the UPSERT that relies on it.
        /// </summary>
        internal const string ServeRollupTableSql = @"CREATE TABLE message_rollup(
 id INTEGER PRIMARY KEY AUTOINCREMENT, kind INTEGER NOT NULL CHECK(kind IN(0,1)), identity TEXT COLLATE BINARY NOT NULL,
 msg_hash INTEGER, first_ms INTEGER, last_ms INTEGER,
 member_first_ms INTEGER NOT NULL, member_last_ms INTEGER NOT NULL, status INTEGER NOT NULL,
 sender TEXT, recipients TEXT NOT NULL, recipient_count INTEGER NOT NULL, delivered INTEGER NOT NULL,
 failed INTEGER NOT NULL, subject TEXT, size_kb INTEGER, direction INTEGER, servers INTEGER, events INTEGER,
 events_count INTEGER NOT NULL, smtp_count INTEGER NOT NULL, UNIQUE(kind,identity))";
        /// <summary>Schema 11: dictionary of the repeated text values of message_rollup (status, direction, servers, events). Codes are never reused.</summary>
        internal const string ServeRollupValueTableSql = "CREATE TABLE message_rollup_value(id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE)";
        /// <summary>The schema 8 to 10 shape (text columns), only used to move an older database forward.</summary>
        internal const string ServeRollupTableSql10 = @"CREATE TABLE message_rollup(
 id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, identity TEXT COLLATE BINARY NOT NULL,
 msg_hash INTEGER, first_ms INTEGER NOT NULL, last_ms INTEGER NOT NULL,
 member_first_ms INTEGER NOT NULL, member_last_ms INTEGER NOT NULL, status TEXT NOT NULL,
 sender TEXT, recipients TEXT NOT NULL, recipient_count INTEGER NOT NULL, delivered INTEGER NOT NULL,
 failed INTEGER NOT NULL, subject TEXT, size_kb INTEGER, direction TEXT, servers TEXT, events TEXT,
 events_count INTEGER NOT NULL, smtp_count INTEGER NOT NULL, UNIQUE(kind,identity))";
        internal const string ServeRollupDirtyTableSql = @"CREATE TABLE message_rollup_dirty(kind TEXT NOT NULL,identity TEXT COLLATE BINARY NOT NULL,msg_hash INTEGER,
 PRIMARY KEY(kind,identity)) WITHOUT ROWID";
        internal static readonly string[][] ServeRollupIndexes = {
            // "Latest" lists read an ASCENDING index backwards (the rowid id is its implicit last key, so ORDER BY x DESC,id DESC needs no sorter);
            // inserts in time order then append to the right-most page instead of splitting half-empty pages of a DESC index.
            // Covering: the period test (member_last_ms range, member_first_ms bound), the membership of the Messages list (events_count, kind: a
            // tracked message or refused mail, ServeRead.TrackedOrRefused) and the status of the counts are answered from the index entries, so no
            // table row is read to reject a journey outside the period or an SMTP transaction without tracking event.
            // direction and servers (dictionary codes) make the Messages figure per server of the overview index-only (ServeRead.ServerMessages).
            new[] { "ix_rollup_last", "message_rollup", "CREATE INDEX ix_rollup_last ON message_rollup(member_last_ms,member_first_ms,status,events_count,kind,direction,servers)" },
            // status is a dictionary code, compared by equality (the filter is resolved to codes first): no collation.
            new[] { "ix_rollup_status_last", "message_rollup", "CREATE INDEX ix_rollup_status_last ON message_rollup(status,member_last_ms,member_first_ms,events_count,kind,direction,servers)" },
            // Sessions overlapping a period: start_ms bounds the range, end_ms and requests are read from the index entries (counts without row reads).
            new[] { "ix_session_time", "client_session", "CREATE INDEX ix_session_time ON client_session(start_ms,end_ms,requests)" },
            // Schema 10: the identity indexes hold the hash and the time only (the rowid id is the implicit last key): the events of an identity come in time_ms order from the index, and only the events of one instant are sorted, by MessageEventOrder.
            // The hash is a lookup accelerator, never an identity: every lookup compares message_id COLLATE BINARY on the table row.
            new[] { "ix_msg_identity_time", "message_event", "CREATE INDEX ix_msg_identity_time ON message_event(msg_hash,time_ms)" },
            new[] { "ix_smtp_identity_time", "smtp_transaction", "CREATE INDEX ix_smtp_identity_time ON smtp_transaction(msg_hash,time_ms)" },
            // No ix_smtp_latest (schema 11 and later): ix_smtp_flow starts with time_ms and serves the same ordered reads.
            // The tracking events without Message-ID (their identity is internal_id), counted per server by the overview: few rows, a partial index.
            new[] { "ix_msg_noid_flow", "message_event", "CREATE INDEX ix_msg_noid_flow ON message_event(time_ms,server,internal_id) WHERE message_id IS NULL" },
            // The unresolved failures of a period and the last successes they are compared with, read from the index entries alone.
            new[] { "ix_event_resolution", "access_event", "CREATE INDEX ix_event_resolution ON access_event(time_ms,outcome,recovered_ms,server,protocol,user)" },
            new[] { "ix_usage_day_success", "access_usage", "CREATE INDEX ix_usage_day_success ON access_usage(day,user,protocol,last_success_ms)" }
        };
        /// <summary>The indexes of ServeRollupIndexes that the schema-12 shape adds or rebuilds (all but the schema-10 identity indexes).</summary>
        internal static bool ShapeIndex(string[] index) { return index[0] != "ix_msg_identity_time" && index[0] != "ix_smtp_identity_time"; }
        /// <summary>The schema 8 to 10 index set (status with NOCASE, ix_smtp_latest), only used to move an older database forward.</summary>
        internal static readonly string[][] ServeRollupIndexes10 = {
            new[] { "ix_rollup_last", "message_rollup", "CREATE INDEX ix_rollup_last ON message_rollup(member_last_ms)" },
            new[] { "ix_rollup_status_last", "message_rollup", "CREATE INDEX ix_rollup_status_last ON message_rollup(status COLLATE NOCASE,member_last_ms)" },
            new[] { "ix_msg_identity_time", "message_event", "CREATE INDEX ix_msg_identity_time ON message_event(msg_hash,time_ms)" },
            new[] { "ix_smtp_identity_time", "smtp_transaction", "CREATE INDEX ix_smtp_identity_time ON smtp_transaction(msg_hash,time_ms)" },
            new[] { "ix_smtp_latest", "smtp_transaction", "CREATE INDEX ix_smtp_latest ON smtp_transaction(time_ms)" }
        };
        /// <summary>The two message_rollup indexes of schema 11 (and of a schema-12 database written before the covering indexes); only used to move an older database forward.</summary>
        internal static readonly string[][] ServeRollupIndexes11 = {
            new[] { "ix_rollup_last", "message_rollup", "CREATE INDEX ix_rollup_last ON message_rollup(member_last_ms)" },
            new[] { "ix_rollup_status_last", "message_rollup", "CREATE INDEX ix_rollup_status_last ON message_rollup(status,member_last_ms)" }
        };
        /// <summary>ix_session_time before the covering index (schemas 6 to 11, and a schema-12 database written before it).</summary>
        internal const string SessionTimeIndex11 = "CREATE INDEX ix_session_time ON client_session(start_ms)";
        /// <summary>
        /// The two message_rollup indexes of a schema-12 database written with the covering indexes but without events_count and kind (an earlier 3.0
        /// build); only used to recognise that shape, which the next writable open or a migrated copy brings to ServeRollupIndexes.
        /// </summary>
        internal static readonly string[][] ServeRollupIndexesCovering12 = {
            new[] { "ix_rollup_last", "message_rollup", "CREATE INDEX ix_rollup_last ON message_rollup(member_last_ms,member_first_ms,status)" },
            new[] { "ix_rollup_status_last", "message_rollup", "CREATE INDEX ix_rollup_status_last ON message_rollup(status,member_last_ms,member_first_ms)" }
        };
        /// <summary>
        /// The two message_rollup indexes of a schema-12 database written with events_count and kind but without direction and servers, and without the
        /// mail flow structures and the indexes ix_msg_noid_flow, ix_event_resolution and ix_usage_day_success (an earlier 3.0 build); only used to recognise
        /// that shape, which the next writable open or a migrated copy brings to the current one.
        /// </summary>
        internal static readonly string[][] ServeRollupIndexesTracked12 = {
            new[] { "ix_rollup_last", "message_rollup", "CREATE INDEX ix_rollup_last ON message_rollup(member_last_ms,member_first_ms,status,events_count,kind)" },
            new[] { "ix_rollup_status_last", "message_rollup", "CREATE INDEX ix_rollup_status_last ON message_rollup(status,member_last_ms,member_first_ms,events_count,kind)" }
        };
        /// <summary>
        /// Upper bounds of the journey and session spans (member_last_ms - member_first_ms, end_ms - start_ms), as integer text in metadata. Serve bounds
        /// the index range of a period with them: a row with member_last_ms >= to + span has member_first_ms >= to (its own span is at most span), so
        /// member_last_ms in [from, to + span) loses no journey of [from, to); a session that starts before from - span ended before from.
        /// The triggers raise a bound when a longer row is written (by any writer) and never lower it; a stale high value stays correct.
        /// </summary>
        internal static readonly string[] ServeSpanMetadata = { "rollup_max_span_ms", "session_max_span_ms" };
        internal static readonly string[][] ServeSpanTriggers = {
            new[] { "tr_rollup_span_insert", "message_rollup", SpanTriggerSql("tr_rollup_span_insert", "INSERT", "message_rollup", "rollup_max_span_ms", "member_first_ms", "member_last_ms") },
            new[] { "tr_rollup_span_update", "message_rollup", SpanTriggerSql("tr_rollup_span_update", "UPDATE OF member_first_ms,member_last_ms", "message_rollup", "rollup_max_span_ms", "member_first_ms", "member_last_ms") },
            new[] { "tr_session_span_insert", "client_session", SpanTriggerSql("tr_session_span_insert", "INSERT", "client_session", "session_max_span_ms", "start_ms", "end_ms") },
            new[] { "tr_session_span_update", "client_session", SpanTriggerSql("tr_session_span_update", "UPDATE OF start_ms,end_ms", "client_session", "session_max_span_ms", "start_ms", "end_ms") }
        };
        static string SpanTriggerSql(string name, string operation, string table, string key, string first, string last)
        {
            string span = "NEW." + last + "-NEW." + first;
            return "CREATE TRIGGER " + name + " AFTER " + operation + " ON " + table + " BEGIN UPDATE metadata SET value=CAST(" + span + " AS TEXT) WHERE key='" + key +
                "' AND CAST(value AS INTEGER)<" + span + "; END";
        }
        /// <summary>The exact span of the stored rows, read from the covering indexes (no table row): the value a bound must not be lower than.</summary>
        internal const string RollupSpanSql = "SELECT COALESCE(MAX(member_last_ms-member_first_ms),0) FROM message_rollup INDEXED BY ix_rollup_last";
        internal const string SessionSpanSql = "SELECT COALESCE(MAX(end_ms-start_ms),0) FROM client_session INDEXED BY ix_session_time";
        /// <summary>Schema 10: one row per distinct '#Fields' header text of the log files; source_file.fields_id points at it.</summary>
        internal const string SourceFieldsTableSql = "CREATE TABLE source_fields(id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE)";
        /// <summary>Objects dropped by schema 9 (strict prefixes of the identity_time indexes, the DESC session index) and by schema 11 (ix_smtp_latest, served by ix_smtp_flow).</summary>
        static readonly string[] ObsoleteServeIndexes = { "ix_msg_hash", "ix_smtp_hash", "ix_session_latest", "ix_smtp_latest" };
        static readonly string[] ObsoleteServeIndexes10 = { "ix_msg_hash", "ix_smtp_hash", "ix_session_latest" };
        internal const int MessageKindMessage = 0, MessageKindSmtp = 1;

        /// <param name="version">13 (current): the message_event UPDATE trigger also watches the columns of the external status (connector,
        /// server_ip, server_host); 12: the schema-12 definition, only used to recognise and verify a database of that schema.</param>
        internal static string ServeRollupTriggerSql(string table, string operation, int version = 13)
        {
            string body = "";
            foreach (string row in operation == "UPDATE" ? new[] { "OLD", "NEW" } : new[] { operation == "DELETE" ? "OLD" : "NEW" })
            {
                body += "INSERT INTO message_rollup_dirty SELECT 'message'," + row + ".message_id,exl_msg_hash(" + row + ".message_id) WHERE " + row + ".message_id IS NOT NULL ON CONFLICT(kind,identity) DO UPDATE SET msg_hash=excluded.msg_hash;";
                if (table == "smtp_transaction")
                    body += "INSERT OR IGNORE INTO message_rollup_dirty SELECT 'smtp',CAST(" + row + ".id AS TEXT),NULL WHERE " + row + ".message_id IS NULL;";
            }
            string update = operation == "UPDATE" ? (table == "message_event"
                ? " OF id,message_id,time_ms,server,event_id,sender,recipients,recipient_count,total_bytes,subject,directionality,recipient_status,related_recipient" +
                    (version >= 13 ? ",connector,server_ip,server_host" : "")
                : " OF id,message_id,time_ms,end_ms,server,direction,mail_from,rcpts,status") : "";
            return "CREATE TRIGGER tr_" + table + "_rollup_" + operation.ToLowerInvariant() +
                " AFTER " + operation + update + " ON " + table + " BEGIN " + body + " END";
        }

        /// <summary>
        /// Schema 6/7 to the current schema in one transaction: the derived tables are created directly in the current shape (codes, dictionary),
        /// filled by the reconciliation, and the SMTP client structures are built from the stored transactions. Same objects as a fresh database.
        /// </summary>
        void MigrateServeRollups()
        {
            if (StoredSchemaVersion() >= 8) return;
            Exec("PRAGMA temp_store=FILE;");
            try
            {
                using (var tx = Begin())
                {
                    using (var c = Command(ServeRollupTableSql + ";" + ServeRollupValueTableSql + ";" + ServeRollupDirtyTableSql + ";", tx)) c.ExecuteNonQuery();
                    foreach (string name in ObsoleteServeIndexes)   // a schema-7 database still has its hash-only indexes
                        using (var c = Command("DROP INDEX IF EXISTS " + name + ";", tx)) c.ExecuteNonQuery();
                    // The schema-6/7 ix_session_time holds start_ms only; it is replaced by the covering index. An index of the current shape found on a
                    // source table is created again in its canonical form.
                    foreach (var index in ServeRollupIndexes)
                        using (var c = Command("DROP INDEX IF EXISTS " + index[0] + ";" + index[2] + ";", tx)) c.ExecuteNonQuery();
                    InstallSpanBounds(tx);
                    using (var c = Command(@"
INSERT OR IGNORE INTO message_rollup_dirty SELECT 'message',message_id,msg_hash FROM message_event WHERE message_id IS NOT NULL;
INSERT OR IGNORE INTO message_rollup_dirty SELECT 'message',message_id,msg_hash FROM smtp_transaction WHERE message_id IS NOT NULL;
INSERT OR IGNORE INTO message_rollup_dirty SELECT 'smtp',CAST(id AS TEXT),NULL FROM smtp_transaction WHERE message_id IS NULL;", tx))
                        c.ExecuteNonQuery();
                    foreach (string table in new[] { "message_event", "smtp_transaction" })
                    foreach (string operation in new[] { "INSERT", "UPDATE", "DELETE" })
                    {
                        using (var c = Command(ServeRollupTriggerSql(table, operation) + ";", tx)) c.ExecuteNonQuery();
                    }
                    // The rules of the external status, from the stored events, before the rows are written with them.
                    InstallMailFlowRules(tx, false);
                    ReconcileMessageRollupsCore(tx);
                    SeedSpanBounds(tx, true);
                    // These objects already have the current shape (ServeRollupIndexes / ServeRollupTriggerSql), so a schema 6/7 database needs no later migration step.
                    MigrateSourceFields(tx);
                    BuildSmtpClients(tx);
                    BuildMailFlow(tx);
                    // The objects above are the schema-13 ones: MigrateSchema14 then adds the schema-14 objects, whatever the current version is.
                    using (var c = Command("INSERT INTO metadata VALUES('schema_version','13') ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx)) c.ExecuteNonQuery();
                    tx.Commit();
                }
            }
            finally { Exec("PRAGMA temp_store=MEMORY;"); }
        }

        /// <summary>
        /// Schema 10 (from a committed schema 8 or 9), one transaction (an interrupted upgrade restarts from the old schema):
        ///  - schema 9 changes, when coming from 8: drop the redundant hash-only indexes and ix_session_latest, rebuild the DESC "latest" indexes
        ///    ascending and narrow the rollup UPDATE triggers;
        ///  - schema 10 changes: ix_msg_identity_time / ix_smtp_identity_time keep (msg_hash,time_ms) only, and the '#Fields' header text of
        ///    source_file moves into the source_fields dictionary (MigrateSourceFields).
        /// No source row, no message_rollup row and no dirty-queue row changes, so no reconciliation runs. Each index/trigger is replaced only
        /// when its stored definition differs from the canonical one (a database that already has the shape is not rebuilt).
        /// The shape is the schema-10 one (text columns, ix_smtp_latest); MigrateSchema11 then moves it to the current shape.
        /// </summary>
        void MigrateServeSchema10()
        {
            if (StoredSchemaVersion() >= 10) return;
            using (var tx = Begin())
            {
                foreach (string name in ObsoleteServeIndexes10)
                    using (var c = Command("DROP INDEX IF EXISTS " + name + ";", tx)) c.ExecuteNonQuery();
                foreach (var index in ServeRollupIndexes10)
                    if (!SchemaObjectIs("index", index[0], index[2], tx))
                        using (var c = Command("DROP INDEX IF EXISTS " + index[0] + ";" + index[2] + ";", tx)) c.ExecuteNonQuery();
                foreach (string table in new[] { "message_event", "smtp_transaction" })
                foreach (string operation in new[] { "INSERT", "UPDATE", "DELETE" })
                {
                    string name = "tr_" + table + "_rollup_" + operation.ToLowerInvariant(), sql = ServeRollupTriggerSql(table, operation);
                    if (!SchemaObjectIs("trigger", name, sql, tx))
                        using (var c = Command("DROP TRIGGER IF EXISTS " + name + ";" + sql + ";", tx)) c.ExecuteNonQuery();
                }
                MigrateSourceFields(tx);
                using (var c = Command("INSERT INTO metadata VALUES('schema_version','10') ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx)) c.ExecuteNonQuery();
                tx.Commit();
            }
        }

        /// <summary>
        /// Schema 11 (from a committed schema 10), ONE transaction for both parts; any failure rolls back everything and the database stays at schema 10:
        ///  - message_rollup moves to codes (kind, status, direction, servers, events), first_ms/last_ms become NULL when equal to member_first_ms/member_last_ms,
        ///    ids and the AUTOINCREMENT sequence are preserved, and the new rows are compared with the old ones (decoded) before the old table is dropped;
        ///  - the SMTP client structures (BuildSmtpClients) are derived from the stored transactions and proved by a recomputation;
        ///  - ix_smtp_latest is dropped (ix_smtp_flow starts with time_ms).
        /// UNIQUE(kind,identity) is kept. The migration rewrites message_rollup and the client_id of every SMTP transaction: free disk space for the write-ahead log
        /// (about the size of those tables, several GB on a very large database) is required, and the database is unusable by Serve until it is over.
        /// </summary>
        void MigrateSchema11()
        {
            if (StoredSchemaVersion() >= 11) return;
            Exec("PRAGMA temp_store=FILE;");
            try
            {
                using (var tx = Begin())
                {
                    MigrateRollupToCodes(tx);
                    BuildSmtpClients(tx);
                    using (var c = Command("DROP INDEX IF EXISTS ix_smtp_latest;", tx)) c.ExecuteNonQuery();
                    using (var c = Command("INSERT INTO metadata VALUES('schema_version','11') ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx)) c.ExecuteNonQuery();
                    tx.Commit();
                }
            }
            finally { Exec("PRAGMA temp_store=MEMORY;"); }
        }

        /// <summary>
        /// Schema 12 (from a committed schema 11), ONE transaction: the recipient summary of a message also reads recipient_status and
        /// related_recipient, so the six rollup triggers watch those two columns and every tracking identity is reconciled again (the
        /// status texts changed with the same version). SMTP-only keys are unchanged but those of QueueSmtpOnlyStatus, and every row keeps its id (upsert; the id sequence only moves forward). The write-ahead log grows by about the size of
        /// message_rollup and the database is unusable by Serve until the transaction ends, as for schema 11.
        /// The same transaction replaces ix_rollup_last, ix_rollup_status_last and ix_session_time by the covering indexes, adds ix_msg_noid_flow,
        /// ix_event_resolution, ix_usage_day_success and the span bounds (metadata and triggers), and builds the mail flow per hour (BuildMailFlow): the
        /// indexes are dropped before the reconciliation (it then maintains fewer indexes) and built afterwards in one sorted pass each.
        /// </summary>
        void MigrateSchema12()
        {
            if (StoredSchemaVersion() >= 12) return;
            Exec("PRAGMA temp_store=FILE;");
            try
            {
                using (var tx = Begin())
                {
                    foreach (var index in ServeRollupIndexes) if (ShapeIndex(index)) Exec(tx, "DROP INDEX IF EXISTS " + index[0] + ";");
                    InstallSpanBounds(tx);
                    foreach (string table in new[] { "message_event", "smtp_transaction" })
                    foreach (string operation in new[] { "INSERT", "UPDATE", "DELETE" })
                    {
                        string name = "tr_" + table + "_rollup_" + operation.ToLowerInvariant(), sql = ServeRollupTriggerSql(table, operation);
                        if (!SchemaObjectIs("trigger", name, sql, tx))
                            using (var c = Command("DROP TRIGGER IF EXISTS " + name + ";" + sql + ";", tx)) c.ExecuteNonQuery();
                    }
                    // DISTINCT: a message has many events and the queue holds one key per message, so one insert per message instead of one upsert per event row.
                    using (var c = Command("INSERT OR IGNORE INTO message_rollup_dirty SELECT DISTINCT 'message',message_id,msg_hash FROM message_event WHERE message_id IS NOT NULL;", tx)) c.ExecuteNonQuery();
                    QueueSmtpOnlyStatus(tx);
                    ReconcileMessageRollupsCore(tx);
                    CreateCoveringIndexes(tx);
                    // A database of schema 11 or older has the access_client of its schema (Schema creates the table only when it is missing).
                    EnsureAuthShape(tx);
                    // Most SMTP-only identities are not reconciled again by this step: the bounds are set from every stored row, not checked against the triggers.
                    SeedSpanBounds(tx, false);
                    BuildMailFlow(tx);
                    using (var c = Command("INSERT INTO metadata VALUES('schema_version','12') ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx)) c.ExecuteNonQuery();
                    tx.Commit();
                }
            }
            finally { Exec("PRAGMA temp_store=MEMORY;"); }
        }

        /// <summary>
        /// Schema 13 (from a committed schema 12 of the current shape), ONE transaction: the message status also says when a message left the
        /// organization (Sent to external, see MailFlowRules), so the message_event UPDATE trigger also watches connector, server_ip and server_host,
        /// the accepted domains are learnt from the stored events and written with the rules (metadata mailflow_accepted_domains and mailflow_rules),
        /// and only the identities with a SENDEXTERNAL event are reconciled again: no other row can change (a SEND stays a hand-off whatever the
        /// rules). Every row keeps its id (upsert; the id sequence only moves forward) and no source row changes. An interrupted migration leaves the
        /// database at schema 12; the next writable open runs it again.
        /// </summary>
        void MigrateSchema13()
        {
            if (StoredSchemaVersion() >= 13) return;
            Exec("PRAGMA temp_store=FILE;");
            try
            {
                using (var tx = Begin())
                {
                    foreach (string table in new[] { "message_event", "smtp_transaction" })
                    foreach (string operation in new[] { "INSERT", "UPDATE", "DELETE" })
                    {
                        string name = "tr_" + table + "_rollup_" + operation.ToLowerInvariant(), sql = ServeRollupTriggerSql(table, operation);
                        if (!SchemaObjectIs("trigger", name, sql, tx))
                            using (var c = Command("DROP TRIGGER IF EXISTS " + name + ";" + sql + ";", tx)) c.ExecuteNonQuery();
                    }
                    InstallMailFlowRules(tx, true);
                    ReconcileMessageRollupsCore(tx);
                    using (var c = Command("INSERT INTO metadata VALUES('schema_version','13') ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx)) c.ExecuteNonQuery();
                    tx.Commit();
                }
            }
            catch { _mailFlow = null; throw; }
            finally { Exec("PRAGMA temp_store=MEMORY;"); }
        }

        MailFlowRules _mailFlow;

        /// <summary>The stored rules of the external status, read once in the caller's transaction and then kept up to date by the writers of this store.</summary>
        internal MailFlowRules MailFlowRulesIn(SqliteTransaction tx)
        {
            if (_mailFlow == null) _mailFlow = MailFlowRules.Read(sql => Command(sql, tx));
            return _mailFlow;
        }

        /// <summary>Forgets the rules kept in memory (a transaction that wrote them was rolled back): the next reader reads the stored ones.</summary>
        internal void ForgetMailFlowRules() { _mailFlow = null; }

        /// <summary>The stored rules of the external status (MailFlowRules.Read of the metadata of this database).</summary>
        public MailFlowRules ReadMailFlowRules() { return MailFlowRules.Read(sql => Command(sql)); }

        /// <summary>The text of metadata mailflow_pending (MailFlowRules.ParsePending), null when there is none.</summary>
        public string ReadPendingMailFlow(SqliteTransaction tx = null)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key='" + MailFlowRules.PendingKey + "';", tx)) return c.ExecuteScalar() as string;
        }

        /// <summary>Writes metadata mailflow_pending in the caller's transaction, or removes it (null).</summary>
        internal void WritePendingMailFlow(SqliteTransaction tx, string text)
        {
            if (text == null) { Exec(tx, "DELETE FROM metadata WHERE key='" + MailFlowRules.PendingKey + "';"); return; }
            using (var c = Command("INSERT INTO metadata(key,value) VALUES('" + MailFlowRules.PendingKey + "',@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx))
            {
                c.Parameters.AddWithValue("@v", text);
                c.ExecuteNonQuery();
            }
        }

        /// <summary>
        /// Learns the accepted domains and the addresses of the collected servers from every stored tracking event, in ONE pass in rowid order,
        /// adds the servers of the stored events to the collected servers, keeps the configured lists of the stored rules, and writes both metadata
        /// keys in the caller's transaction. queueExternal: the same pass queues for reconciliation every identity with a SENDEXTERNAL event (the
        /// only rows the rules can change).
        /// </summary>
        MailFlowRules InstallMailFlowRules(SqliteTransaction tx, bool queueExternal)
        {
            var stored = MailFlowRules.Read(sql => Command(sql, tx));
            var servers = new SortedSet<string>(StringComparer.Ordinal);
            var learnt = stored.WithConfiguration(stored.InternalDomains, stored.InternalConnectors, null);
            learnt.External = true;
            // Name and address of the hosts the events show (server-hostname, server-ip; self: the host is the server that logged the event):
            // their addresses are kept once every collected server is known.
            var hosts = new HashSet<(string, string, bool)>();
            using (var queue = Command("INSERT OR IGNORE INTO message_rollup_dirty VALUES('message',@m,@h);", tx))
            using (var c = Command("SELECT server,event_id,source,sender,recipients,directionality,server_host,server_ip,message_id,msg_hash FROM message_event;", tx))
            using (var r = c.ExecuteReader())
            {
                var pm = queue.Parameters.Add("@m", SqliteType.Text); var ph = queue.Parameters.Add("@h", SqliteType.Integer);
                while (r.Read())
                {
                    string server = r.IsDBNull(0) ? null : r.GetString(0), evt = ReportBuilder.ServeText(r.GetValue(1));
                    if (server != null) servers.Add(server);
                    learnt.LearnFrom(evt, ReportBuilder.ServeText(r.GetValue(2)), ReportBuilder.ServeText(r.GetValue(3)), ReportBuilder.ServeText(r.GetValue(4)), ReportBuilder.ServeText(r.GetValue(5)));
                    string host = ReportBuilder.ServeText(r.GetValue(6)), ip = ReportBuilder.ServeText(r.GetValue(7));
                    if (!string.IsNullOrWhiteSpace(host) && !string.IsNullOrWhiteSpace(ip) && hosts.Count < 65536)
                        hosts.Add((MailFlowRules.ServerKey(host), ip.Trim(), MailFlowRules.ServerKey(host) == MailFlowRules.ServerKey(server)));
                    if (queueExternal && evt == "SENDEXTERNAL" && !r.IsDBNull(8))
                    {
                        pm.Value = r.GetValue(8); ph.Value = r.IsDBNull(9) ? (object)DBNull.Value : r.GetValue(9);
                        queue.ExecuteNonQuery();
                    }
                }
            }
            var rules = learnt.WithConfiguration(stored.InternalDomains, stored.InternalConnectors, servers);
            foreach (var h in hosts.OrderBy(x => x.Item2, StringComparer.Ordinal).ThenBy(x => x.Item1, StringComparer.Ordinal))
                rules.LearnServerAddress(h.Item3 ? h.Item1 : "", h.Item1, h.Item2);
            WriteMailFlowRules(tx, rules);
            return rules;
        }

        void WriteMailFlowRules(SqliteTransaction tx, MailFlowRules rules)
        {
            using (var c = Command("INSERT INTO metadata(key,value) VALUES(@k,@v) ON CONFLICT(key) DO UPDATE SET value=excluded.value;", tx))
            {
                var k = c.Parameters.Add("@k", SqliteType.Text); var v = c.Parameters.Add("@v", SqliteType.Text);
                k.Value = MailFlowRules.DomainsKey; v.Value = rules.DomainsText(); c.ExecuteNonQuery();
                k.Value = MailFlowRules.RulesKey; v.Value = rules.RulesText(); c.ExecuteNonQuery();
            }
            _mailFlow = rules;
        }

        /// <summary>Queues for reconciliation every identity with a SENDEXTERNAL event: the only rows the rules of the external status can change.</summary>
        void QueueExternalSends(SqliteTransaction tx)
        {
            Exec(tx, "INSERT OR IGNORE INTO message_rollup_dirty SELECT DISTINCT 'message',message_id,msg_hash FROM message_event WHERE event_id='SENDEXTERNAL' AND message_id IS NOT NULL;");
        }

        /// <summary>
        /// Queues for reconciliation, in ONE scan of the SENDEXTERNAL events, only the identities that newly learnt domains or server addresses can
        /// change: a recipient in one of the domains or in a sub-domain of one, or a next host that is one of the addresses (such a recipient
        /// can only go from Sent to external back to a hand-off). Returns the number of events that matched.
        /// </summary>
        long QueueExternalSendsFor(SqliteTransaction tx, ICollection<string> domains, ICollection<string> servers)
        {
            if (domains.Count == 0 && servers.Count == 0) return 0;
            var domainSet = new HashSet<string>(domains, StringComparer.Ordinal);
            var serverSet = new HashSet<string>(servers, StringComparer.Ordinal);
            long matched = 0;
            using (var queue = Command("INSERT OR IGNORE INTO message_rollup_dirty VALUES('message',@m,@h);", tx))
            using (var c = Command("SELECT message_id,msg_hash,recipients,server_host,server_ip FROM message_event WHERE event_id='SENDEXTERNAL' AND message_id IS NOT NULL;", tx))
            using (var r = c.ExecuteReader())
            {
                var pm = queue.Parameters.Add("@m", SqliteType.Text); var ph = queue.Parameters.Add("@h", SqliteType.Integer);
                while (r.Read())
                {
                    bool hit = serverSet.Count > 0 && serverSet.Contains(MailFlowRules.PeerKey(ReportBuilder.ServeText(r.GetValue(3)), ReportBuilder.ServeText(r.GetValue(4))));
                    if (!hit && domainSet.Count > 0)
                        foreach (var x in (ReportBuilder.ServeText(r.GetValue(2)) ?? "").Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries))
                            if (MailFlowRules.InDomainSet(MailFlowRules.DomainOf(x), domainSet)) { hit = true; break; }
                    if (!hit) continue;
                    pm.Value = r.GetValue(0); ph.Value = r.IsDBNull(1) ? (object)DBNull.Value : r.GetValue(1);
                    queue.ExecuteNonQuery();
                    matched++;
                }
            }
            return matched;
        }

        /// <summary>
        /// Writes the rules of a collection in its transaction when they differ from the stored ones (other configured lists, another server, a
        /// saturated set of domains), and queues the identities with a SENDEXTERNAL event, whose rows were written with the previous rules.
        /// Returns true when the rules changed.
        /// </summary>
        internal bool UpdateMailFlowRules(SqliteTransaction tx, MailFlowRules rules)
        {
            if (rules.SameAs(MailFlowRulesIn(tx))) return false;
            WriteMailFlowRules(tx, rules);
            QueueExternalSends(tx);
            return true;
        }

        /// <summary>
        /// Writes the rules of a collection that only gained learnt domains and server addresses (the stored rules plus domains and addresses),
        /// queues the identities they can change (QueueExternalSendsFor, one scan) and removes metadata mailflow_pending, in the caller's transaction.
        /// Returns the number of SENDEXTERNAL events that matched.
        /// </summary>
        internal long ApplyLearntMailFlowRules(SqliteTransaction tx, MailFlowRules rules, ICollection<string> domains, ICollection<string> servers)
        {
            long matched = 0;
            if (!rules.SameAs(MailFlowRulesIn(tx)))
            {
                WriteMailFlowRules(tx, rules);
                matched = QueueExternalSendsFor(tx, domains, servers);
            }
            WritePendingMailFlow(tx, null);
            return matched;
        }

        /// <summary>
        /// A schema-12 database written by an earlier 3.0 build (before the covering indexes and the span bounds, with covering rollup indexes
        /// without events_count and kind, or without direction and servers, ix_msg_noid_flow, ix_event_resolution, ix_usage_day_success and the mail flow
        /// per hour) gets the current shape at its next writable open, in one transaction: each index or trigger whose stored definition differs from the
        /// canonical one is rebuilt, the two metadata rows are added and set to the exact span of the stored rows, the SMTP-only identities of
        /// QueueSmtpOnlyStatus are reconciled, and the mail flow is built from the rows (BuildMailFlow) when one of its tables or triggers is missing or
        /// differs. A database without the authentication columns (HasAuthShape) gets them first (EnsureAuthShape); when they are the only difference,
        /// nothing else is rebuilt or reconciled. A database that has the shape is not changed (eighteen sqlite_master reads, one metadata read and
        /// three table_info reads).
        /// </summary>
        void EnsureServeShape12()
        {
            // Schema 13 has the same shape: a schema-13 database written without the authentication columns (from 6/7 directly) is folded here too.
            if (StoredSchemaVersion() < 12) return;
            bool conforming = HasMailFlow(null);
            foreach (var index in ServeRollupIndexes)
                if (ShapeIndex(index) && !SchemaObjectIs("index", index[0], index[2], null)) conforming = false;
            foreach (var trigger in ServeSpanTriggers)
                if (!SchemaObjectIs("trigger", trigger[0], trigger[2], null)) conforming = false;
            using (var c = Command("SELECT COUNT(*) FROM metadata WHERE key IN('rollup_max_span_ms','session_max_span_ms');"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != ServeSpanMetadata.Length) conforming = false;
            bool auth = HasAuthShape(null);
            if (conforming && auth) return;
            Exec("PRAGMA temp_store=FILE;");
            try
            {
                using (var tx = Begin())
                {
                    // The table rebuild runs first, before the reconciliations below.
                    if (!auth) EnsureAuthShape(tx);
                    if (conforming) { tx.Commit(); return; }
                    foreach (var index in ServeRollupIndexes)
                        if (ShapeIndex(index) && !SchemaObjectIs("index", index[0], index[2], tx))
                            Exec(tx, "DROP INDEX IF EXISTS " + index[0] + ";" + index[2] + ";");
                    InstallSpanBounds(tx);
                    SeedSpanBounds(tx, false);
                    QueueSmtpOnlyStatus(tx);
                    ReconcileMessageRollupsCore(tx);
                    // A missing or different table or trigger may have let rows be written without their bucket being queued: the table is built again.
                    if (!HasMailFlow(tx)) BuildMailFlow(tx);
                    ReconcileMailFlow(tx);
                    tx.Commit();
                }
            }
            finally { Exec("PRAGMA temp_store=MEMORY;"); }
        }

        /// <summary>
        /// The authentication columns of the current shape: access_client.auth_type is its seventh key column and client_session.auth_modes exists.
        /// The key columns are read from the table (pragma_table_info), never from the stored CREATE TABLE text, which ALTER TABLE statements of
        /// earlier versions changed.
        /// </summary>
        internal bool HasAuthShape(SqliteTransaction tx)
        {
            using (var c = Command("SELECT (SELECT COUNT(*) FROM pragma_table_info('access_client') WHERE pk>0)=7 AND " +
                "(SELECT COUNT(*) FROM pragma_table_info('access_client') WHERE name='auth_type' AND pk=7)=1 AND " +
                "(SELECT COUNT(*) FROM pragma_table_info('client_session') WHERE name='auth_modes')=1;", tx))
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 1;
        }

        /// <summary>
        /// Gives access_client the key column auth_type and client_session the column auth_modes, in the caller's transaction (idempotent).
        /// access_client is rebuilt under its canonical definition: every row is copied with auth_type '' (no type recorded) and the row counts
        /// of both tables must be equal before the old table is dropped (else the transaction is rolled back); ix_client_user is built again
        /// in one sorted pass. client_session gets a nullable column (ALTER TABLE: no row is rewritten).
        /// </summary>
        void EnsureAuthShape(SqliteTransaction tx)
        {
            bool key;
            using (var c = Command("SELECT (SELECT COUNT(*) FROM pragma_table_info('access_client') WHERE pk>0)=7 AND " +
                "(SELECT COUNT(*) FROM pragma_table_info('access_client') WHERE name='auth_type' AND pk=7)=1;", tx))
                key = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 1;
            if (!key)
            {
                const string Columns = "day,user,protocol,client_ip,user_agent,device_id,device_type,software,requests,failures,first_ms,last_ms,servers";
                Exec(tx, "ALTER TABLE access_client RENAME TO access_client_old;");
                Exec(tx, AccessClientTableSql + ";");
                Exec(tx, "INSERT INTO access_client(" + Columns + ",auth_type) SELECT " + Columns + ",'' FROM access_client_old ORDER BY day,user,protocol,client_ip,user_agent,device_id;");
                using (var c = Command("SELECT (SELECT COUNT(*) FROM access_client)=(SELECT COUNT(*) FROM access_client_old);", tx))
                    if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 1)
                        throw new InvalidOperationException("The rebuild of access_client with its authentication key did not copy every row; it was rolled back.");
                // Dropping the old table drops its ix_client_user.
                Exec(tx, "DROP TABLE access_client_old; CREATE INDEX ix_client_user ON access_client(user, day);");
            }
            bool modes;
            using (var c = Command("SELECT COUNT(*) FROM pragma_table_info('client_session') WHERE name='auth_modes';", tx))
                modes = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 1;
            if (!modes) Exec(tx, "ALTER TABLE client_session ADD COLUMN auth_modes TEXT;");
        }

        /// <summary>
        /// Queues for reconciliation the SMTP-only identities with a Message-ID (kind 0, no tracking event) stored as 'Not completed (SMTP)': the rules
        /// name a sent transaction 'Sent (SMTP)', which a row written by an older build or schema calls 'Not completed (SMTP)'. The reconciliation
        /// recomputes those rows (the other columns keep their values, the ids are kept); a row that is not completed indeed keeps its status.
        /// </summary>
        void QueueSmtpOnlyStatus(SqliteTransaction tx)
        {
            Exec(tx, "INSERT OR IGNORE INTO message_rollup_dirty SELECT 'message',r.identity,r.msg_hash FROM message_rollup r " +
                "WHERE r.status IN(SELECT id FROM message_rollup_value WHERE text='Not completed (SMTP)') AND r.kind=" + MessageKindMessage.ToString(CultureInfo.InvariantCulture) + " AND r.events_count=0;");
        }

        /// <summary>The indexes of the schema-12 shape (ShapeIndex: each built in one sorted pass over its table).</summary>
        void CreateCoveringIndexes(SqliteTransaction tx)
        {
            foreach (var index in ServeRollupIndexes)
                if (ShapeIndex(index)) Exec(tx, index[2] + ";");
        }

        /// <summary>The two span-bound metadata rows ('0' when absent) and the four triggers that raise them (each replaced when its definition differs).</summary>
        long _pendingRollupSpan = -1, _pendingSessionSpan = -1;
        /// <summary>The span of a message_rollup row or a client_session row written by this connection; FlushSpanBounds raises the bounds to them.</summary>
        internal void NoteRollupSpan(long span) { if (span > _pendingRollupSpan) _pendingRollupSpan = span; }
        internal void NoteSessionSpan(long span) { if (span > _pendingSessionSpan) _pendingSessionSpan = span; }
        /// <summary>
        /// Raises the span bounds to the longest rows written since the last call, in the writer's transaction (never lowers them). The triggers do the
        /// same for every writer; the collection apply connection runs with its triggers turned off, so its writers note their rows here.
        /// </summary>
        internal void FlushSpanBounds(SqliteTransaction tx)
        {
            if (_pendingRollupSpan < 0 && _pendingSessionSpan < 0) return;
            using (var c = Command("UPDATE metadata SET value=CAST(@r AS TEXT) WHERE key='rollup_max_span_ms' AND @r>=0 AND CAST(value AS INTEGER)<@r;" +
                "UPDATE metadata SET value=CAST(@s AS TEXT) WHERE key='session_max_span_ms' AND @s>=0 AND CAST(value AS INTEGER)<@s;", tx))
            {
                c.Parameters.AddWithValue("@r", _pendingRollupSpan); c.Parameters.AddWithValue("@s", _pendingSessionSpan);
                c.ExecuteNonQuery();
            }
            _pendingRollupSpan = -1; _pendingSessionSpan = -1;
        }

        void InstallSpanBounds(SqliteTransaction tx)
        {
            Exec(tx, "INSERT OR IGNORE INTO metadata(key,value) VALUES('rollup_max_span_ms','0'),('session_max_span_ms','0');");
            foreach (var trigger in ServeSpanTriggers)
                if (!SchemaObjectIs("trigger", trigger[0], trigger[2], tx))
                    Exec(tx, "DROP TRIGGER IF EXISTS " + trigger[0] + ";" + trigger[2] + ";");
        }

        /// <summary>
        /// Sets both bounds to the exact span of the stored rows (two covering index scans). checkRollups: the rollup triggers were installed before every
        /// message_rollup row of this transaction was written, so the bound they maintained must already cover the rows (proof that they fired).
        /// </summary>
        void SeedSpanBounds(SqliteTransaction tx, bool checkRollups)
        {
            long rollupSpan, sessionSpan, stored;
            using (var c = Command(RollupSpanSql + ";", tx)) rollupSpan = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            using (var c = Command(SessionSpanSql + ";", tx)) sessionSpan = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            if (checkRollups)
            {
                using (var c = Command("SELECT CAST(value AS INTEGER) FROM metadata WHERE key='rollup_max_span_ms';", tx)) stored = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
                if (stored < rollupSpan) throw new InvalidOperationException("Schema 12 migration: span bound lower than the rows; it was rolled back.");
            }
            using (var c = Command("UPDATE metadata SET value=@r WHERE key='rollup_max_span_ms'; UPDATE metadata SET value=@s WHERE key='session_max_span_ms';", tx))
            {
                c.Parameters.AddWithValue("@r", Math.Max(0L, rollupSpan).ToString(CultureInfo.InvariantCulture));
                c.Parameters.AddWithValue("@s", Math.Max(0L, sessionSpan).ToString(CultureInfo.InvariantCulture));
                c.ExecuteNonQuery();
            }
        }

        void MigrateRollupToCodes(SqliteTransaction tx)
        {
            // The AUTOINCREMENT sequence is read BEFORE the old table is dropped (dropping it deletes its sqlite_sequence row): URL ids are never reused.
            long? oldSequence = null;
            using (var c = Command("SELECT seq FROM sqlite_sequence WHERE name='message_rollup';", tx))
            { object v = c.ExecuteScalar(); if (v != null && !(v is DBNull)) oldSequence = Convert.ToInt64(v, CultureInfo.InvariantCulture); }
            long oldRows;
            using (var c = Command("SELECT COUNT(*) FROM message_rollup;", tx)) oldRows = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            Exec(tx, ServeRollupValueTableSql + ";");
            // One scan for the distinct combinations, then the dictionary in text order.
            Exec(tx, "CREATE TEMP TABLE message_rollup_distinct AS SELECT DISTINCT status,direction,servers,events FROM message_rollup;" +
                "INSERT INTO message_rollup_value(text) SELECT v FROM (SELECT status v FROM message_rollup_distinct UNION SELECT direction FROM message_rollup_distinct " +
                "UNION SELECT servers FROM message_rollup_distinct UNION SELECT events FROM message_rollup_distinct) WHERE v IS NOT NULL ORDER BY v;" +
                "DROP TABLE temp.message_rollup_distinct;");
            Exec(tx, "DROP INDEX IF EXISTS ix_rollup_last; DROP INDEX IF EXISTS ix_rollup_status_last; ALTER TABLE message_rollup RENAME TO message_rollup_10;");
            // The canonical definition is created under its own name (a RENAME stores a quoted name that differs from it).
            Exec(tx, ServeRollupTableSql + ";");
            Exec(tx, @"INSERT INTO message_rollup(id,kind,identity,msg_hash,first_ms,last_ms,member_first_ms,member_last_ms,status,sender,recipients,recipient_count,delivered,failed,subject,size_kb,direction,servers,events,events_count,smtp_count)
SELECT r.id,CASE r.kind WHEN 'message' THEN 0 WHEN 'smtp' THEN 1 END,r.identity,r.msg_hash,NULLIF(r.first_ms,r.member_first_ms),NULLIF(r.last_ms,r.member_last_ms),r.member_first_ms,r.member_last_ms,
 s.id,r.sender,r.recipients,r.recipient_count,r.delivered,r.failed,r.subject,r.size_kb,d.id,v.id,x.id,r.events_count,r.smtp_count
FROM message_rollup_10 r JOIN message_rollup_value s ON s.text=r.status LEFT JOIN message_rollup_value d ON d.text=r.direction LEFT JOIN message_rollup_value v ON v.text=r.servers LEFT JOIN message_rollup_value x ON x.text=r.events ORDER BY r.id;");
            long newRows;
            using (var c = Command("SELECT COUNT(*) FROM message_rollup;", tx)) newRows = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            if (newRows != oldRows) throw new InvalidOperationException("The schema 11 migration copied " + newRows.ToString(CultureInfo.InvariantCulture) + " of " + oldRows.ToString(CultureInfo.InvariantCulture) + " message_rollup rows; it was rolled back.");
            using (var c = Command(@"SELECT COUNT(*) FROM message_rollup_10 p LEFT JOIN message_rollup n ON n.id=p.id
 LEFT JOIN message_rollup_value s ON s.id=n.status LEFT JOIN message_rollup_value d ON d.id=n.direction LEFT JOIN message_rollup_value v ON v.id=n.servers LEFT JOIN message_rollup_value x ON x.id=n.events
WHERE n.id IS NULL OR NOT (p.kind IS CASE n.kind WHEN 0 THEN 'message' WHEN 1 THEN 'smtp' END AND p.identity IS n.identity AND p.msg_hash IS n.msg_hash
 AND p.first_ms IS COALESCE(n.first_ms,n.member_first_ms) AND p.last_ms IS COALESCE(n.last_ms,n.member_last_ms) AND (n.first_ms IS NULL)=(p.first_ms IS p.member_first_ms) AND (n.last_ms IS NULL)=(p.last_ms IS p.member_last_ms)
 AND p.member_first_ms IS n.member_first_ms AND p.member_last_ms IS n.member_last_ms AND p.status IS s.text AND p.sender IS n.sender AND p.recipients IS n.recipients
 AND p.recipient_count IS n.recipient_count AND p.delivered IS n.delivered AND p.failed IS n.failed AND p.subject IS n.subject AND p.size_kb IS n.size_kb
 AND p.direction IS d.text AND p.servers IS v.text AND p.events IS x.text AND p.events_count IS n.events_count AND p.smtp_count IS n.smtp_count);", tx))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0)
                    throw new InvalidOperationException("A message_rollup row does not decode to its schema 10 value; the schema 11 migration was rolled back.");
            Exec(tx, "DROP TABLE message_rollup_10;");
            if (oldSequence.HasValue)
            {
                // The new table's sequence follows the largest inserted id; it must never be lower than the old one (an id that was used is never reused).
                using (var c = Command("UPDATE sqlite_sequence SET seq=MAX(seq,@s) WHERE name='message_rollup';", tx)) { c.Parameters.AddWithValue("@s", oldSequence.Value); c.ExecuteNonQuery(); }
                using (var c = Command("INSERT INTO sqlite_sequence(name,seq) SELECT 'message_rollup',@s WHERE NOT EXISTS(SELECT 1 FROM sqlite_sequence WHERE name='message_rollup');", tx)) { c.Parameters.AddWithValue("@s", oldSequence.Value); c.ExecuteNonQuery(); }
            }
            // The schema-11 shape: the schema-12 step replaces both indexes by the covering ones (built once, after its reconciliation).
            foreach (var index in ServeRollupIndexes11) Exec(tx, index[2] + ";");
        }

        /// <summary>
        /// Schema 10, inside the caller's migration transaction: the distinct '#Fields' texts of source_file go to source_fields (ids in text order),
        /// source_file.fields_id points at them, and ONLY AFTER every row has been compared byte for byte with its dictionary text is the old
        /// source_file.fields cleared. A mismatch aborts (and rolls back) the whole migration. Readers use COALESCE(dictionary text, fields), so a
        /// row without fields_id (a non-text value, or a row written by an external tool) keeps being read from its own column.
        /// </summary>
        void MigrateSourceFields(SqliteTransaction tx)
        {
            bool column = false;
            using (var c = Command("PRAGMA table_info(source_file);", tx))
            using (var r = c.ExecuteReader()) while (r.Read()) if (string.Equals(r.GetString(1), "fields_id", StringComparison.OrdinalIgnoreCase)) column = true;
            using (var c = Command("CREATE TABLE IF NOT EXISTS " + SourceFieldsTableSql.Substring("CREATE TABLE ".Length) + ";" + (column ? "" : "ALTER TABLE source_file ADD COLUMN fields_id INTEGER;"), tx)) c.ExecuteNonQuery();
            using (var c = Command(@"INSERT OR IGNORE INTO source_fields(text) SELECT fields FROM source_file WHERE fields IS NOT NULL AND typeof(fields)='text' GROUP BY fields ORDER BY fields;
UPDATE source_file SET fields_id=(SELECT d.id FROM source_fields d WHERE d.text=source_file.fields) WHERE fields_id IS NULL AND fields IS NOT NULL AND typeof(fields)='text';", tx)) c.ExecuteNonQuery();
            using (var c = Command(@"SELECT COUNT(*) FROM source_file s WHERE s.fields IS NOT NULL AND typeof(s.fields)='text'
 AND NOT EXISTS(SELECT 1 FROM source_fields d WHERE d.id=s.fields_id AND d.text=s.fields);", tx))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0)
                    throw new InvalidOperationException("A source_file header text does not match its source_fields dictionary entry; the schema 10 migration was rolled back.");
            using (var c = Command("UPDATE source_file SET fields=NULL WHERE fields_id IS NOT NULL AND fields IS NOT NULL;", tx)) c.ExecuteNonQuery();
            using (var c = Command("SELECT COUNT(*) FROM source_file s WHERE s.fields_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM source_fields d WHERE d.id=s.fields_id);", tx))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0)
                    throw new InvalidOperationException("A source_file row points at a missing source_fields entry; the schema 10 migration was rolled back.");
        }

        bool SchemaObjectIs(string type, string name, string sql, SqliteTransaction tx)
        {
            using (var c = Command("SELECT sql FROM sqlite_master WHERE type=@t AND name=@n;", tx))
            {
                c.Parameters.AddWithValue("@t", type); c.Parameters.AddWithValue("@n", name);
                return string.Equals((c.ExecuteScalar() as string ?? "").Trim().TrimEnd(';'), sql, StringComparison.Ordinal);
            }
        }

        /// <summary>
        /// Exact check that mail_flow_hour equals the recomputation of every hour and server from the rows (MailFlowRecomputeSql), compared both ways, and
        /// that no bucket waits in mail_flow_dirty. Throws InvalidDataException at the first difference; returns the number of rows. Read-only.
        /// </summary>
        internal static long VerifyMailFlowCore(Func<string, SqliteCommand> command, Action tick)
        {
            Action step = () => { if (tick != null) tick(); };
            using (var c = command("SELECT EXISTS(SELECT 1 FROM mail_flow_dirty);"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0) throw new InvalidDataException("InvalidMailFlow: unreconciled mail flow work is queued.");
            step();
            // Both sides are projected column by column with the spelling of the server as its bytes (hex): the spelling is part of the proof in both
            // directions, whatever the collation of the column the operands come from.
            int width;
            using (var c = command("SELECT COUNT(*) FROM pragma_table_info('mail_flow_hour');")) width = Convert.ToInt32(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            string names = string.Join(",", Enumerable.Range(1, width).Select(i => "c" + i.ToString(CultureInfo.InvariantCulture)));
            string projected = string.Join(",", Enumerable.Range(1, width).Select(i => i == 2 ? "hex(c2)" : "c" + i.ToString(CultureInfo.InvariantCulture)));
            string sides = "WITH recomputed(" + names + ") AS (" + MailFlowRecomputeSql + "), stored(" + names + ") AS (SELECT * FROM mail_flow_hour) ";
            using (var c = command(sides + "SELECT EXISTS(SELECT " + projected + " FROM recomputed EXCEPT SELECT " + projected + " FROM stored);"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0) throw new InvalidDataException("InvalidMailFlow: mail_flow_hour differs from the rows.");
            step();
            using (var c = command(sides + "SELECT EXISTS(SELECT " + projected + " FROM stored EXCEPT SELECT " + projected + " FROM recomputed);"))
                if (Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) != 0) throw new InvalidDataException("InvalidMailFlow: mail_flow_hour differs from the rows.");
            step();
            using (var c = command("SELECT COUNT(*) FROM mail_flow_hour;")) return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
        }

        /// <summary>Explicitly reconcile committed writable changes. Never called by verification or Serve.</summary>
        public void RefreshServeRollups()
        {
            if (ReadOnly) throw new InvalidOperationException("Explicit rollup refresh requires a writable store.");
            using (var tx = Begin()) { ReconcileMessageRollups(tx); tx.Commit(); }
        }

        // ------------------------------------------------------------------ the context of the stored results

        /// <summary>The expiry time of a waiting message when the host never set one: the 48 hours of Exchange.</summary>
        internal const long DefaultMessageExpiryMs = 172800000L;
        internal const string MessageExpiryKey = "message_expiry_ms", ResultContextKey = "result_context";

        /// <summary>What the stored result of a message reads besides its events, read once per reconciliation call.</summary>
        internal sealed class ResultState
        {
            public ResultContext Model;
            public MailFlowRules Rules;
            public long ExpiryMs, EndMin, EndMax;
            public string DiscoverStamp, ServersStamp;
            /// <summary>The end of the logs of each server (case-insensitive name).</summary>
            public Dictionary<string, long> Ends;
        }

        /// <summary>The ends of the servers as the context of the stored results keeps them: name:end, sorted, separated by commas (a name with a separator is left out).</summary>
        static string EndsText(Dictionary<string, long> ends)
        {
            return string.Join(",", ends.Where(x => x.Key.IndexOfAny(new[] { ',', ':', ';', '=' }) < 0).OrderBy(x => x.Key, StringComparer.OrdinalIgnoreCase)
                .Select(x => x.Key.ToLowerInvariant() + ":" + x.Value.ToString(CultureInfo.InvariantCulture)));
        }

        /// <summary>
        /// The earliest end of the logs from which a waiting message can have been moved by the servers whose end moved since the stored context (null: the context
        /// does not say, or a server left it: every server counts). A message waits on its own server, or on the greatest end when its server has none: both move only
        /// with the ends that moved, from the end they had. Long.MaxValue: no end moved.
        /// </summary>
        static long? MovedEndsFrom(string stored, Dictionary<string, long> ends)
        {
            if (stored == null || stored.Length == 0) return null;
            var before = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            foreach (var part in stored.Split(','))
            {
                int colon = part.LastIndexOf(':'); long value;
                if (colon <= 0 || !long.TryParse(part.Substring(colon + 1), NumberStyles.None, CultureInfo.InvariantCulture, out value)) return null;
                before[part.Substring(0, colon)] = value;
            }
            long from = long.MaxValue;
            foreach (var key in before.Keys) if (!ends.ContainsKey(key)) return null;
            foreach (var e in ends)
            {
                if (e.Key.IndexOfAny(new[] { ',', ':', ';', '=' }) >= 0) return null;
                long was;
                if (!before.TryGetValue(e.Key, out was)) return null;
                if (e.Value > was) from = Math.Min(from, was);
                else if (e.Value < was) return null;
            }
            return from;
        }

        DirectoryLookup _directory;
        string _directoryStamp;
        MailFlowRules _serversOf;
        string _serversStamp;

        /// <summary>
        /// The expiry time after which a message that was waiting is read as "no later event" (Collection.MessageExpiryHours), kept in the database so that the
        /// collection, the portal and the report agree. A value that differs from the stored one is applied by the next reconciliation, which queues the messages
        /// it can change. The default is 48 hours.
        /// </summary>
        public void SetMessageExpiry(long expiryMs)
        {
            if (ReadOnly) throw new InvalidOperationException("The expiry time needs a writable store.");
            if (expiryMs <= 0) throw new ArgumentOutOfRangeException(nameof(expiryMs));
            using (var tx = Begin())
            {
                if (MessageExpiryIn(tx) != expiryMs) SetMetadata(tx, MessageExpiryKey, expiryMs.ToString(CultureInfo.InvariantCulture), true);
                tx.Commit();
            }
        }

        long MessageExpiryIn(SqliteTransaction tx)
        {
            long value;
            return long.TryParse(MetadataIn(tx, MessageExpiryKey), NumberStyles.None, CultureInfo.InvariantCulture, out value) && value > 0 ? value : DefaultMessageExpiryMs;
        }

        string MetadataIn(SqliteTransaction tx, string key)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key=@k;", tx))
            {
                c.Parameters.AddWithValue("@k", key);
                return c.ExecuteScalar() as string;
            }
        }

        /// <summary>A short text that changes with the set of the collected servers and learnt server addresses (the hand-offs to them are not "next hop" any more).</summary>
        string ServersStampOf(MailFlowRules rules)
        {
            if (!ReferenceEquals(rules, _serversOf))
            {
                ulong hash = 14695981039346656037UL;
                foreach (var server in rules.Servers.OrderBy(x => x, StringComparer.Ordinal))
                {
                    foreach (char ch in server) hash = (hash ^ ch) * 1099511628211UL;
                    hash = (hash ^ 0x7C) * 1099511628211UL;
                }
                _serversStamp = hash.ToString("x16", CultureInfo.InvariantCulture);
                _serversOf = rules;
            }
            return _serversStamp;
        }

        /// <summary>The lookup of the Discover snapshots as of the transaction, read again only when the snapshots changed.</summary>
        DirectoryLookup DirectoryIn(SqliteTransaction tx, out string stamp)
        {
            stamp = "none";
            if (TableExists("discover_snapshot", tx) && TableExists("discover_object", tx))
                using (var c = Command("SELECT (SELECT COALESCE(MAX(id),0) FROM discover_snapshot)||'/'||(SELECT COUNT(*) FROM discover_object)||'/'||(SELECT COALESCE(SUM(last_snapshot),0) FROM discover_object);", tx))
                    stamp = Convert.ToString(c.ExecuteScalar(), CultureInfo.InvariantCulture);
            if (_directory == null || _directoryStamp != stamp)
            {
                _directory = DirectoryLookup.ReadFrom(sql => Command(sql, tx));
                _directoryStamp = stamp;
            }
            return _directory;
        }

        /// <summary>The proof rules, the Discover snapshots, the end of the logs of each server and the expiry time, as of the transaction.</summary>
        internal ResultState LoadResultState(SqliteTransaction tx)
        {
            var state = new ResultState { Rules = MailFlowRulesIn(tx), ExpiryMs = MessageExpiryIn(tx) };
            string stamp;
            var directory = DirectoryIn(tx, out stamp);
            state.DiscoverStamp = stamp;
            state.ServersStamp = ServersStampOf(state.Rules);
            var ends = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            using (var c = Command("SELECT server,MAX(last_ms) FROM source_file WHERE kind='Tracking' AND last_ms IS NOT NULL GROUP BY server;", tx))
            using (var r = c.ExecuteReader())
                while (r.Read()) if (!r.IsDBNull(0) && !r.IsDBNull(1)) ends[r.GetString(0)] = r.GetInt64(1);
            state.Ends = ends;
            state.EndMin = ends.Count == 0 ? 0 : ends.Values.Min();
            state.EndMax = ends.Count == 0 ? 0 : ends.Values.Max();
            state.Model = ReportBuilder.ResultReads.Context(state.Rules, directory, state.ExpiryMs, ends);
            return state;
        }

        /// <summary>
        /// Queues the messages whose stored result can differ from the one the current context gives, in the transaction of the caller: those that were
        /// waiting when the end of the logs has moved past their expiry time or their "in progress" minutes, and those a changed expiry time, set of
        /// collected servers or Discover snapshot can change. The recomputation of an upgrade does not call it (it computes every message). Returns the
        /// number of messages queued.
        /// </summary>
        long QueueResultChanges(SqliteTransaction tx, ResultState state)
        {
            if (RecomputingInPlace) return 0;
            string stored = MetadataIn(tx, ResultContextKey);
            string now = "d=" + state.DiscoverStamp + ";x=" + state.ExpiryMs.ToString(CultureInfo.InvariantCulture) + ";s=" + state.ServersStamp +
                ";e=" + state.EndMin.ToString(CultureInfo.InvariantCulture) + ";f=" + state.EndMax.ToString(CultureInfo.InvariantCulture) + ";v=" + EndsText(state.Ends);
            if (stored == now) return 0;
            var old = new Dictionary<string, string>(StringComparer.Ordinal);
            if (stored != null)
                foreach (var part in stored.Split(';'))
                {
                    int eq = part.IndexOf('=');
                    if (eq > 0) old[part.Substring(0, eq)] = part.Substring(eq + 1);
                }
            string Was(string key) { string v; return old.TryGetValue(key, out v) ? v : null; }
            var families = new SortedSet<int>();
            if (stored == null) { if (state.DiscoverStamp != "none" && state.DiscoverStamp != "0/0/0") families.Add(2); }
            else
            {
                if (Was("d") != state.DiscoverStamp) families.Add(2);
                if (Was("x") != state.ExpiryMs.ToString(CultureInfo.InvariantCulture)) { families.Add(3); families.Add(4); }
                if (Was("s") != state.ServersStamp) { families.Add(2); families.Add(3); }
            }
            long queued = 0;
            const string Queue = "INSERT OR IGNORE INTO message_rollup_dirty SELECT 'message',r.identity,r.msg_hash FROM message_rollup r ";
            if (families.Count > 0)
                using (var c = Command(Queue + "WHERE r.kind=0 AND r.events_count>0 AND r.family IN(" + string.Join(",", families.Select(f => f.ToString(CultureInfo.InvariantCulture))) + ");", tx))
                    queued += c.ExecuteNonQuery();
            if (!families.Contains(4))
            {
                // Waiting messages the end of the logs has moved past: unfinished for longer than the expiry time, or no longer "in progress".
                if (stored == null)
                    using (var c = Command(Queue + "WHERE r.kind=0 AND r.events_count>0 AND r.family=4;", tx)) queued += c.ExecuteNonQuery();
                else if (state.EndMax > 0)
                {
                    long before;
                    if (!long.TryParse(Was("e"), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out before)) before = 0;
                    // Only the servers whose end moved can change a waiting message: the window starts at the earliest end they had, not at the smallest end of all servers
                    // (a server that was retired keeps its end for ever and would hold the window open).
                    long? moved = MovedEndsFrom(Was("v"), state.Ends);
                    if (moved.HasValue) before = moved.Value;
                    const long InProgress = 300000L;
                    // A message flips when the end of the logs is more than the delay after the start of its sending, which is not before its first event:
                    // the first event is bound from above and the last event from below, both read from the index entries before any row is fetched.
                    if (before != long.MaxValue)
                    using (var c = Command(Queue + "INDEXED BY ix_rollup_last WHERE r.member_last_ms>=@lo AND r.member_first_ms<@hi AND r.kind=0 AND r.events_count>0 AND r.family=4;", tx))
                    {
                        c.Parameters.AddWithValue("@lo", before - state.ExpiryMs);
                        c.Parameters.AddWithValue("@hi", state.EndMax - state.ExpiryMs);
                        queued += c.ExecuteNonQuery();
                    }
                    if (before != long.MaxValue)
                    using (var c = Command(Queue + "INDEXED BY ix_rollup_last WHERE r.member_last_ms>=@lo AND r.member_first_ms<@hi AND r.kind=0 AND r.events_count>0 AND r.family=4 AND r.result=402;", tx))
                    {
                        c.Parameters.AddWithValue("@lo", before - InProgress);
                        c.Parameters.AddWithValue("@hi", state.EndMax - InProgress);
                        queued += c.ExecuteNonQuery();
                    }
                }
            }
            SetMetadata(tx, ResultContextKey, now, true);
            return queued;
        }

        /// <summary>The context of the stored results for a reconciliation: read, and its changes queued (the keys queued are drained by the same call). Null: no result columns.</summary>
        ResultState PrepareResults(SqliteTransaction tx, out long queued)
        {
            queued = 0;
            if (!HasRollupResultColumns(tx)) return null;
            var state = LoadResultState(tx);
            queued = QueueResultChanges(tx, state);
            return state;
        }


        /// <summary>Rollup identities drained by the latest ReconcileMessageRollups call (collection statistics only).</summary>
        internal long LastReconciledKeys { get; private set; }

        /// <summary>
        /// Drain durable invalidations before the collector publishes its transaction. Never called by Serve. The SMTP client work and the mail flow
        /// buckets queued by the triggers are drained first, so one call leaves every derived structure consistent.
        /// </summary>
        public void ReconcileMessageRollups(SqliteTransaction transaction)
        {
            if (ReadOnly) throw new InvalidOperationException("Rollup reconciliation requires a writable collection transaction.");
            if (transaction == null) throw new ArgumentNullException(nameof(transaction));
            ReconcileSmtpClients(transaction);
            ReconcileMailFlow(transaction);
            ReconcileMessageRollupsCore(transaction);
            RefreshSchema14Derived(transaction);
            CompleteSchema14Recompute(transaction);
        }

        /// <summary>The message_rollup part of the reconciliation (also used by the migration, before the SMTP client structures exist).</summary>
        void ReconcileMessageRollupsCore(SqliteTransaction transaction)
        {
            LastReconciledKeys = 0;
            SqliteCommand select = null;
            try
            {
                long flipped;
                var results = PrepareResults(transaction, out flipped);
                using (var reconciler = new RollupReconciler(this, transaction, results))
                {
                    while (true)
                    {
                        var batch = new List<object[]>();
                        if (select == null) select = Command("SELECT kind,identity,msg_hash FROM message_rollup_dirty ORDER BY kind,identity LIMIT 128;", transaction);
                        using (var r = select.ExecuteReader()) while (r.Read()) batch.Add(new object[] { r.GetString(0), r.GetString(1), r.IsDBNull(2) ? (object)DBNull.Value : r.GetInt64(2) });
                        if (batch.Count == 0) break;
                        LastReconciledKeys += batch.Count;
                        foreach (var key in batch) reconciler.Key(key, true);
                        // The keys of the batch leave the queue as their rows are written: all of them before the queue is read again.
                        reconciler.Flush();
                    }
                    reconciler.Finish();
                }
            }
            finally { if (select != null) select.Dispose(); }
        }

        /// <summary>
        /// Reconciles keys the caller still holds in memory (a collection that writes the invalidations itself, queue empty): same result as queueing them in
        /// message_rollup_dirty and calling ReconcileMessageRollups, without writing and deleting the queue rows. The keys are those the queue would hold
        /// ('message', Message-ID, msg_hash from hashes) and ('smtp', rowid as text, NULL); the caller sorts them as the queue would be read (ORDER BY
        /// kind,identity: messages by CompareUtf8Binary, then rowids by CompareDecimalText), because message_rollup ids follow that order.
        /// </summary>
        internal void ReconcileMessageRollupKeys(SqliteTransaction transaction, string[] messages, Dictionary<string, long?> hashes, long[] smtp, HeldRollupRows held = null)
        {
            if (ReadOnly) throw new InvalidOperationException("Rollup reconciliation requires a writable collection transaction.");
            if (transaction == null) throw new ArgumentNullException(nameof(transaction));
            LastReconciledKeys = 0;
            long flipped;
            ForgetStatHours();
            var results = PrepareResults(transaction, out flipped);
            if (messages.Length == 0 && smtp.Length == 0)
            {
                // A commit without keys still moves the end of the logs of its servers: the context is refreshed (as the queue path does), and the messages it made
                // out of date are reconciled now.
                if (flipped > 0)
                {
                    ReconcileMessageRollupsCore(transaction);
                    RefreshSchema14Derived(transaction);
                }
                return;
            }
            using (var reconciler = new RollupReconciler(this, transaction, results, held, true))
            {
                reconciler.PrepareHeldCounts(messages, hashes);
                // A message the context queued that is one of these keys is reconciled once, here: its queue row goes with it.
                foreach (var id in messages) reconciler.Key("message", id, hashes[id], flipped > 0);
                foreach (long id in smtp) reconciler.Key("smtp", id.ToString(CultureInfo.InvariantCulture), null);
                reconciler.Finish();
            }
            LastReconciledKeys = messages.Length + smtp.Length;
            // The messages the end of the logs or a changed context made out of date are in the queue: the same call drains them.
            if (flipped > 0)
            {
                long keys = LastReconciledKeys;
                ReconcileMessageRollupsCore(transaction);
                LastReconciledKeys += keys;
            }
            RefreshSchema14Derived(transaction);
        }

        static readonly long[] Pow10 = { 1L, 10L, 100L, 1000L, 10000L, 100000L, 1000000L, 10000000L, 100000000L, 1000000000L, 10000000000L, 100000000000L,
            1000000000000L, 10000000000000L, 100000000000000L, 1000000000000000L, 10000000000000000L, 100000000000000000L, 1000000000000000000L };

        static int DecimalDigits(long v)   // v >= 0
        {
            int n = 1;
            while (n < Pow10.Length && v >= Pow10[n]) n++;
            return n;
        }

        /// <summary>
        /// Order of the decimal texts of two integers (string.CompareOrdinal of their ToString, the BINARY order of the ASCII digits), without the texts:
        /// with as many digits, the order of the numbers; otherwise the shorter one against the same number of leading digits of the longer one, the
        /// shorter first when they are equal (a prefix). Negative numbers (never a rowid of the collection) are compared through their texts.
        /// </summary>
        internal static int CompareDecimalText(long a, long b)
        {
            if (a == b) return 0;
            if (a < 0 || b < 0) return string.CompareOrdinal(a.ToString(CultureInfo.InvariantCulture), b.ToString(CultureInfo.InvariantCulture));
            int da = DecimalDigits(a), db = DecimalDigits(b);
            if (da == db) return a < b ? -1 : 1;
            if (da < db) { long head = b / Pow10[db - da]; return a <= head ? -1 : 1; }
            long lead = a / Pow10[da - db];
            return lead < b ? -1 : 1;
        }

        /// <summary>
        /// Stopwatch ticks spent by the rollup reconciliations of this store (cumulative, apply thread): reading the rows of the keys, and writing their
        /// rollup rows (dictionary codes, recipients JSON, upsert or delete, queue row). The collection statistics show the difference over a run.
        /// </summary>
        internal long RollupReadTicks, RollupWriteTicks;

        /// <summary>
        /// Order of SQLite's BINARY collation (memcmp of the UTF-8 bytes), which is the order of the code points. string.CompareOrdinal compares UTF-16
        /// units and would put a surrogate pair (U+10000 and above) before U+E000..U+FFFF.
        /// </summary>
        public static int CompareUtf8Binary(string a, string b)
        {
            int n = Math.Min(a.Length, b.Length);
            for (int i = 0; i < n; i++)
            {
                int x = a[i], y = b[i];
                if (x == y) continue;
                // Surrogates (D800..DFFF) move above E000..FFFF, the way their code points sort.
                if (x >= 0xD800 && y >= 0xD800) { x = x >= 0xE000 ? x - 0x800 : x + 0x2000; y = y >= 0xE000 ? y - 0x800 : y + 0x2000; }
                return x < y ? -1 : 1;
            }
            return a.Length == b.Length ? 0 : a.Length < b.Length ? -1 : 1;
        }

        /// <summary>
        /// Reconciles the message_rollup_dirty queue in transactions of at most chunkKeys keys (the end of a collection that deferred the rollups): each chunk
        /// is committed, so an interruption leaves the rest queued (Serve answers 503 until it is drained). Stops between chunks when cancel is set.
        /// afterChunk (optional) runs after each commit, outside any transaction (the collection bounds the WAL there). Returns the keys drained.
        /// </summary>
        public long DrainMessageRollups(int chunkKeys, System.Threading.CancellationToken cancel) { return DrainMessageRollups(chunkKeys, cancel, null); }

        public long DrainMessageRollups(int chunkKeys, System.Threading.CancellationToken cancel, Action afterChunk)
        {
            if (ReadOnly) throw new InvalidOperationException("Rollup reconciliation requires a writable store.");
            if (chunkKeys < 1) throw new ArgumentOutOfRangeException(nameof(chunkKeys));
            long drained = 0;
            Exec("PRAGMA temp_store=FILE;");
            try
            {
                while (!cancel.IsCancellationRequested)
                {
                    using (var tx = Begin())
                    {
                        long flipped;
                        var results = PrepareResults(tx, out flipped);
                        var keys = new List<object[]>();
                        using (var c = Command("SELECT kind,identity,msg_hash FROM message_rollup_dirty ORDER BY kind,identity LIMIT @n;", tx))
                        {
                            c.Parameters.AddWithValue("@n", chunkKeys);
                            using (var r = c.ExecuteReader()) while (r.Read()) keys.Add(new object[] { r.GetString(0), r.GetString(1), r.IsDBNull(2) ? (object)DBNull.Value : r.GetInt64(2) });
                        }
                        // The mail flow buckets queued with the rollup keys are reconciled with the first chunk (a few keys per hour and server).
                        ReconcileMailFlow(tx);
                        if (keys.Count == 0) { CompleteSchema14Recompute(tx); tx.Commit(); break; }
                        ReconcileSmtpClients(tx);
                        using (var reconciler = new RollupReconciler(this, tx, results))
                        {
                            foreach (var key in keys) reconciler.Key(key, true);
                            reconciler.Finish();
                        }
                        RefreshSchema14Derived(tx);
                        tx.Commit();
                        drained += keys.Count;
                    }
                    if (afterChunk != null) afterChunk();
                }
            }
            finally { Exec("PRAGMA temp_store=MEMORY;"); }
            LastReconciledKeys = drained;
            return drained;
        }

        /// <summary>
        /// State of one reconciliation, shared by the queue drain and the in-memory key path: the dictionary of the repeated texts (loaded once, new texts are
        /// appended, codes are never reused), the statements prepared once and bound by index, and the cached source readers.
        /// </summary>
        sealed class RollupReconciler : IDisposable
        {
            sealed class Source { public SqliteCommand Command; public SqliteParameter M, H, Sid; public long Key; }

            readonly Store _store;
            readonly SqliteTransaction _tx;
            readonly Dictionary<string, long> _codes = new Dictionary<string, long>(StringComparer.Ordinal);
            // The source readers hand back the same cached command for the same SQL; its parameters are bound once per key.
            readonly Dictionary<string, Source> _sources = new Dictionary<string, Source>(StringComparer.Ordinal);
            SqliteCommand _addValue;
            Prepared _delete, _upsert, _clear, _statQueue, _update;
            // The message_rollup table has the result columns of schema 14 (the migration steps before it reconcile through the same code), and the
            // connection runs without triggers: the rows it writes are queued for the hourly statistics here, as tr_message_rollup_stat_* would.
            // _updateInPlace: the recomputation of the stored rows of the upgrade to schema 14 (every key has its row).
            // _defers: the table has the count of the deferrals of schema 15, written with the result.
            readonly bool _results, _queueStats, _updateInPlace, _defers;
            ReportBuilder.RollupReads _reads;   // the two reads of every message key, as raw statements (null: RawRollupReads off)
            object[] _current;
            long _currentKey;
            // The recipients JSON of every key, through one writer: the same text as JsonSerializer.Serialize (same writer, default encoder).
            readonly System.Buffers.ArrayBufferWriter<byte> _jsonBuffer = new System.Buffers.ArrayBufferWriter<byte>(1024);
            Utf8JsonWriter _json;

            readonly MailFlowRules _rules;
            // The context of the stored results and their calculation (null: the table has no result columns).
            readonly ReportBuilder.ResultReads _results_;

            // The rows the collector inserted in this transaction or an earlier one of its run (null: none held).
            readonly HeldRollupRows _held;

            // The hours of the written rows go to the store's memory (Store.StatHours), not to mail_stat_dirty: only for a collection that counts them in this transaction.
            readonly bool _memoryStats;
            readonly bool _noteStats;
            Prepared _statOld;

            public RollupReconciler(Store store, SqliteTransaction tx, ResultState state = null, HeldRollupRows held = null, bool memoryStats = false)
            {
                _store = store; _tx = tx; _held = held; _memoryStats = memoryStats;
                _rules = store.MailFlowRulesIn(tx);
                using (var c = store.Command("SELECT id,text FROM message_rollup_value;", tx))
                using (var r = c.ExecuteReader()) while (r.Read()) _codes[r.GetString(1)] = r.GetInt64(0);
                _results = store.HasRollupResultColumns(tx);
                _defers = _results && store.HasRollupDefersColumn(tx);
                bool statTables = _results && store.TriggersOff && store.TableExists("mail_stat_dirty", tx);
                _queueStats = statTables && !memoryStats;
                _noteStats = statTables && memoryStats;
                _updateInPlace = _results && store.RecomputingInPlace;
                if (_results) _results_ = new ReportBuilder.ResultReads((state ?? store.LoadResultState(tx)).Model);
            }

            object Code(object text)
            {
                if (text == null || text is DBNull) return DBNull.Value;
                string value = text as string ?? Convert.ToString(text, CultureInfo.InvariantCulture);
                long id;
                if (_codes.TryGetValue(value, out id)) return id;
                if (_addValue == null) { _addValue = _store.Command("INSERT INTO message_rollup_value(text) VALUES(@t) RETURNING id;", _tx); _addValue.Parameters.Add("@t", SqliteType.Text); }
                _addValue.Parameters["@t"].Value = value;
                id = Convert.ToInt64(_addValue.ExecuteScalar(), CultureInfo.InvariantCulture);
                _codes[value] = id;
                return id;
            }

            /// <summary>
            /// Binds the recipients JSON as the UTF-8 bytes the writer produced: the bytes the text of those bytes would be encoded to (the writer
            /// escapes every non-ASCII character), without the string and its encoding again.
            /// </summary>
            void BindJson(Prepared statement, int index, object value)
            {
                var list = value as string[];
                if (list == null) { statement.Set(index, JsonSerializer.Serialize(value)); return; }
                _jsonBuffer.Clear();
                if (_json == null) _json = new Utf8JsonWriter(_jsonBuffer); else _json.Reset(_jsonBuffer);
                _json.WriteStartArray();
                foreach (var x in list) _json.WriteStringValue(x);
                _json.WriteEndArray();
                _json.Flush();
                statement.SetUtf8(index, _jsonBuffer.WrittenSpan);
            }

            SqliteCommand SourceFor(string sql)
            {
                Source s;
                if (!_sources.TryGetValue(sql, out s))
                {
                    s = new Source { Command = _store.Command(sql, _tx), Key = -1 };
                    s.M = s.Command.Parameters.Add("@m", SqliteType.Text); s.H = s.Command.Parameters.Add("@h", SqliteType.Integer); s.Sid = s.Command.Parameters.Add("@sid", SqliteType.Integer);
                    _sources.Add(sql, s);
                }
                if (s.Key != _currentKey)
                {
                    s.M.Value = _current[1]; s.H.Value = _current[2];
                    s.Sid.Value = (string)_current[0] == "smtp" ? long.Parse((string)_current[1], CultureInfo.InvariantCulture) : 0L;
                    s.Key = _currentKey;
                }
                return s.Command;
            }

            readonly object[] _memoryKey = new object[3];

            /// <summary>
            /// The counts that prove a key's rows are the held ones, for all the message keys of a batch in a few statements instead of one or two for each key.
            /// Small batches keep reading them key by key.
            /// </summary>
            public void PrepareHeldCounts(string[] messages, Dictionary<string, long?> hashes)
            {
                if (_reads == null || _held == null || messages.Length < HeldRollupRows.BatchCountKeys) return;
                var distinct = new HashSet<long>();
                var list = new List<long>(messages.Length);
                foreach (var id in messages) { long? hash = hashes[id]; if (hash.HasValue && distinct.Add(hash.Value)) list.Add(hash.Value); }
                _reads.CountBatch(_store, list);
            }

            /// <summary>A key held in memory, through the array Key(object[]) reads (filled again for every key; nothing keeps it after the call).</summary>
            public void Key(string kind, string identity, long? hash, bool clearQueue = false)
            {
                _memoryKey[0] = kind; _memoryKey[1] = identity; _memoryKey[2] = hash.HasValue ? (object)hash.Value : DBNull.Value;
                Key(_memoryKey, clearQueue);
            }

            /// <summary>
            /// Recomputes the rollup row of one key ({ kind, identity, msg_hash or DBNull }); with clearQueue also deletes the key from message_rollup_dirty.
            /// The events of the key are read now; its row is written, in the order of the keys, when a later key or Flush asks for it (the result of a message
            /// is calculated meanwhile on another thread): Flush or Finish must follow the last key.
            /// </summary>
            public void Key(object[] key, bool clearQueue)
            {
                if (_upsert == null) Prepare();
                _current = key; _currentKey++;
                string kind = (string)key[0], identity = (string)key[1];
                long events;
                long? smtpFirst, smtpLast;
                if (_reads != null) _reads.Hash = key[2];
                long mark = System.Diagnostics.Stopwatch.GetTimestamp();
                if (_reads != null) { if (kind == "message") _reads.ChooseHeld(identity); else { _reads.EventsHeld = false; _reads.SmtpHeld = false; } }
                var row = ReportBuilder.ReadServeRollupBounds(SourceFor, kind, identity, true, out events, out smtpFirst, out smtpLast, _reads, rules: _rules, eventsOrder: MessageEventOrder.OrderByOf(_results));
                long read = System.Diagnostics.Stopwatch.GetTimestamp();
                _store.RollupReadTicks += read - mark;
                var item = new Pending { Kind = kind, Identity = identity, Hash = key[2], ClearQueue = clearQueue, Row = row, Events = events, SmtpFirst = smtpFirst, SmtpLast = smtpLast };
                if (row != null && _results)
                {
                    // The events of the key were read with its row (raw reads): the model takes the journey they built, on a thread of the pool; the reference reads
                    // read them again, here.
                    var journey = kind == "message" && events > 0 && _reads != null ? _reads.TakeJourney() : null;
                    if (journey != null)
                    {
                        item.Journey = journey;
                        item.Job = new ClassifyJob(_results_, journey, row[3] as string);
                        OfferJob(item.Job);
                    }
                    else item.Result = _results_.Compute(SourceFor, kind, row[3] as string, events);
                }
                _pending.Enqueue(item);
                _store.RollupWriteTicks += System.Diagnostics.Stopwatch.GetTimestamp() - read;
                if (_pending.Count > PendingKeys) Write(_pending.Dequeue());
            }

            /// <summary>The calculations of the results are handed to the pool a few at a time.</summary>
            void OfferJob(ClassifyJob job)
            {
                _jobs.Add(job);
                if (_jobs.Count < ClassifyBatch) return;
                var batch = _jobs.ToArray();
                _jobs.Clear();
                System.Threading.Tasks.Task.Run(() => { foreach (var j in batch) j.Run(); });
            }

            /// <summary>Writes the rows of the keys that are waiting for their result.</summary>
            public void Flush()
            {
                while (_pending.Count > 0) Write(_pending.Dequeue());
            }

            void Prepare()
            {
                _delete = new Prepared(_store, "DELETE FROM message_rollup WHERE kind=@p0 AND identity=@p1;", 2);
                _clear = new Prepared(_store, "DELETE FROM message_rollup_dirty WHERE kind=@p0 AND identity=@p1;", 2);
                // The result columns: the family, the code, the sendings and the marks of the result model.
                _upsert = new Prepared(_store, @"INSERT INTO message_rollup(kind,identity,msg_hash,first_ms,last_ms,member_first_ms,member_last_ms,status,sender,recipients,recipient_count,delivered,failed,subject,size_kb,direction,servers,events,events_count,smtp_count" + (_results ? ",family,result,sendings,marks" + (_defers ? ",defers" : "") : "") + @")
VALUES(@p0,@p1,@p2,@p3,@p4,@p5,@p6,@p7,@p8,@p9,@p10,@p11,@p12,@p13,@p14,@p15,@p16,@p17,@p18,@p19" + (_results ? ",@p20,@p21,@p22,@p23" + (_defers ? ",@p24" : "") : "") + @")
ON CONFLICT(kind,identity) DO UPDATE SET first_ms=excluded.first_ms,last_ms=excluded.last_ms,member_first_ms=excluded.member_first_ms,member_last_ms=excluded.member_last_ms,status=excluded.status,sender=excluded.sender,
recipients=excluded.recipients,recipient_count=excluded.recipient_count,delivered=excluded.delivered,failed=excluded.failed,subject=excluded.subject,size_kb=excluded.size_kb,
direction=excluded.direction,servers=excluded.servers,events=excluded.events,events_count=excluded.events_count,smtp_count=excluded.smtp_count" +
                    (_results ? ",family=excluded.family,result=excluded.result,sendings=excluded.sendings,marks=excluded.marks" + (_defers ? ",defers=excluded.defers" : "") : "") + ";", _results ? (_defers ? 25 : 24) : 20);
                if (_updateInPlace)
                    _update = new Prepared(_store, @"UPDATE message_rollup SET first_ms=@p3,last_ms=@p4,member_first_ms=@p5,member_last_ms=@p6,status=@p7,sender=@p8,recipients=@p9,recipient_count=@p10,delivered=@p11,failed=@p12,
subject=@p13,size_kb=@p14,direction=@p15,servers=@p16,events=@p17,events_count=@p18,smtp_count=@p19,family=@p20,result=@p21,sendings=@p22,marks=@p23" + (_defers ? ",defers=@p24" : "") + " WHERE kind=@p0 AND identity=@p1;", _defers ? 25 : 24);
                if (_noteStats) _statOld = new Prepared(_store, "SELECT member_last_ms,events_count FROM message_rollup WHERE kind=@p0 AND identity=@p1;", 2);
                if (_queueStats) _statQueue = new Prepared(_store, "INSERT OR IGNORE INTO mail_stat_dirty SELECT id FROM message_rollup WHERE kind=@p0 AND identity=@p1;", 2);
                if (RawRollupReads) _reads = new ReportBuilder.RollupReads(_store, _results) { Held = _held };
            }

            /// <summary>The row of a key, in the order of the keys: its result is waited for here (calculated by whoever takes it first).</summary>
            void Write(Pending item)
            {
                long mark = System.Diagnostics.Stopwatch.GetTimestamp();
                var row = item.Row;
                string kind = item.Kind, identity = item.Identity;
                // The queue keeps the text kind; the table keeps its code.
                long kindCode = kind == "smtp" ? MessageKindSmtp : MessageKindMessage;
                if (_noteStats)
                {
                    // The hour the row was counted in before, when it was counted (a message with tracking events).
                    _store.StatKeys++;
                    var written = _store.KeysWritten;
                    bool proven = false;
                    if (written != null)
                    {
                        proven = written.Add(Store.KeyNumber(kindCode, identity));
                        if (written.Count > Store.MaxTrackedKeys) _store.KeysWritten = null;
                    }
                    if (!proven)
                    {
                        _statOld.Set(0, kindCode); _statOld.Set(1, identity);
                        try { if (_statOld.Step() && (kindCode == MessageKindSmtp || _statOld.Int64(1) > 0)) _store.StatHours.Add(FloorHour(_statOld.Int64(0))); }
                        finally { _statOld.Reset(); }
                    }
                }
                if (row == null)
                {
                    if (_statQueue != null) { _statQueue.Set(0, kindCode); _statQueue.Set(1, identity); _statQueue.Run(); }
                    _delete.Set(0, kindCode); _delete.Set(1, identity);
                    _delete.Run();
                }
                else
                {
                    long firstMs = Convert.ToInt64(row[0], CultureInfo.InvariantCulture), lastMs = Convert.ToInt64(row[1], CultureInfo.InvariantCulture);
                    long memberFirst = firstMs, memberLast = lastMs;
                    // The SMTP bounds come from the same rows as smtp_count (one query in ReadServeRollupBounds).
                    if (item.SmtpFirst.HasValue) { memberFirst = Math.Min(memberFirst, item.SmtpFirst.Value); memberLast = Math.Max(memberLast, item.SmtpLast.Value); }
                    _store.NoteRollupSpan(memberLast - memberFirst);
                    if (_noteStats && (kindCode == MessageKindSmtp || item.Events > 0)) _store.StatHours.Add(FloorHour(memberLast));
                    // status, direction, servers and events are dictionary codes.
                    object status = Code(row[3]), direction = Code(row[11]), servers = Code(row[12]), eventCodes = Code(row[13]);
                    var stored = item.Result;
                    if (item.Job != null) { stored = item.Job.Wait(); _reads.Recycle(item.Journey); }
                    long events = item.Events;
                    void Bind(Prepared u)
                    {
                        u.Set(0, kindCode); u.Set(1, identity);
                        if (u == _upsert) u.Set(2, item.Hash);
                        // first_ms / last_ms are stored only when they differ from the member bounds (readers COALESCE them).
                        u.Set(3, firstMs == memberFirst ? DBNull.Value : (object)firstMs);
                        u.Set(4, lastMs == memberLast ? DBNull.Value : (object)lastMs);
                        u.Set(5, memberFirst); u.Set(6, memberLast);
                        u.Set(7, status); u.Set(8, row[4] ?? DBNull.Value); BindJson(u, 9, row[5]);
                        u.Set(10, row[6] ?? DBNull.Value); u.Set(11, row[7] ?? DBNull.Value); u.Set(12, row[8] ?? DBNull.Value);
                        u.Set(13, row[9] ?? DBNull.Value); u.Set(14, row[10] ?? DBNull.Value);
                        u.Set(15, direction); u.Set(16, servers); u.Set(17, eventCodes);
                        u.Set(18, events); u.Set(19, row[14] ?? DBNull.Value);
                        if (_results) { u.Set(20, stored.Family); u.Set(21, stored.Code); u.Set(22, stored.Sendings); u.Set(23, stored.Marks); if (_defers) u.Set(24, stored.Defers); }
                    }
                    // The recomputation of the stored rows changes them in place: an upsert would take a sequence number for every row it only updates.
                    if (_update != null)
                    {
                        Bind(_update);
                        if (_update.Run() == 0) { Bind(_upsert); _upsert.Run(); }
                    }
                    else { Bind(_upsert); _upsert.Run(); }
                    if (_statQueue != null) { _statQueue.Set(0, kindCode); _statQueue.Set(1, identity); _statQueue.Run(); }
                }
                if (item.ClearQueue)
                {
                    _clear.Set(0, kind); _clear.Set(1, identity);   // the dirty queue keeps the text kind
                    _clear.Run();
                }
                _store.RollupWriteTicks += System.Diagnostics.Stopwatch.GetTimestamp() - mark;
            }

            /// <summary>A key read and waiting to be written, with the calculation of its result.</summary>
            sealed class Pending
            {
                public string Kind, Identity;
                public object Hash;
                public bool ClearQueue;
                public object[] Row;
                public long Events;
                public long? SmtpFirst, SmtpLast;
                public ReportBuilder.Journey Journey;
                public ClassifyJob Job;
                public ReportBuilder.StoredResult Result;
            }

            /// <summary>
            /// The result of one journey, calculated by the first that takes it: a thread of the pool when it is free, the thread that writes the row when it
            /// is not (a busy pool never delays the collection), and waited for when another thread has begun.
            /// </summary>
            sealed class ClassifyJob
            {
                readonly ReportBuilder.ResultReads _calculation;
                readonly ReportBuilder.Journey _journey;
                readonly string _status;
                int _state;   // 0 waiting, 1 taken, 2 done
                ReportBuilder.StoredResult _result;
                Exception _error;
                public ClassifyJob(ReportBuilder.ResultReads calculation, ReportBuilder.Journey journey, string status) { _calculation = calculation; _journey = journey; _status = status; }

                public void Run()
                {
                    if (System.Threading.Interlocked.CompareExchange(ref _state, 1, 0) != 0) return;
                    try { _result = _calculation.FromJourney(_journey, _status); }
                    catch (Exception error) { _error = error; }
                    finally { System.Threading.Volatile.Write(ref _state, 2); }
                }

                public ReportBuilder.StoredResult Wait()
                {
                    Run();
                    var wait = new System.Threading.SpinWait();
                    while (System.Threading.Volatile.Read(ref _state) != 2) wait.SpinOnce();
                    if (_error != null) throw new InvalidOperationException("The result of a message could not be calculated.", _error);
                    return _result;
                }
            }

            /// <summary>Keys read ahead of their row.</summary>
            const int PendingKeys = 32, ClassifyBatch = 8;
            readonly List<ClassifyJob> _jobs = new List<ClassifyJob>(ClassifyBatch);
            readonly Queue<Pending> _pending = new Queue<Pending>();

            /// <summary>
            /// Raises the span bounds to the rows written, in the reconciliation's transaction (the triggers do the same; a collection that turned them
            /// off relies on this). Every caller calls it after its last key, before it commits.
            /// </summary>
            public void Finish() { Flush(); _store.FlushSpanBounds(_tx); }

            /// <summary>Releases the statements only: on an exception the transaction is rolled back and no SQL runs here.</summary>
            public void Dispose()
            {
                foreach (var s in _sources.Values) s.Command.Dispose();
                if (_addValue != null) _addValue.Dispose();
                foreach (var p in new[] { _delete, _upsert, _clear, _statQueue, _update, _statOld }) if (p != null) p.Dispose();
                if (_reads != null) _reads.Dispose();
                if (_json != null) _json.Dispose();
            }
        }

        /// <summary>
        /// The reconciliation reads the rows of a message key through raw statements (RollupReads); false: through Microsoft.Data.Sqlite, the
        /// reference path that Serve and the verification use (tests compare both).
        /// </summary>
        internal static bool RawRollupReads = true;
    }

    public static partial class ReportBuilder
    {
        internal static string ClientFamily(string protocol, string agent, string deviceType)
        {
            if (string.Equals(protocol, "Eas", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrEmpty(deviceType)) return deviceType + " (ActiveSync)";
            if (string.IsNullOrEmpty(agent))
            {
                if (string.Equals(protocol, "Imap4", StringComparison.OrdinalIgnoreCase)) return "IMAP4 client";
                if (string.Equals(protocol, "Pop3", StringComparison.OrdinalIgnoreCase)) return "POP3 client";
                if (string.Equals(protocol, "Mapi", StringComparison.OrdinalIgnoreCase)) return "Outlook (MAPI)";
            }
            return Identity.Client(agent);
        }

        static long L(object v) { return v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture); }

        static string S(object v)
        {
            if (v is byte[]) return Packed.Text(v);
            return v == null ? null : Convert.ToString(v, CultureInfo.InvariantCulture);
        }

        // Internal (with JourneySummary): the rollup reconciliation keeps one summary for all its keys (RollupReads).
        internal sealed class Journey
        {
            public string MessageId, Sender, Subject, Direction;
            public long First, Last, Size, MaxCount;
            public List<object[]> Events = new List<object[]>();
            /// <summary>Events of the same servers and internal numbers that carry no Message-ID (a deferral, an agent step): read by the result model, never by the 3.1 rules.</summary>
            public List<object[]> Attached = new List<object[]>();
            /// <summary>The result of the message, set by the report for the code that writes its chronology data.</summary>
            internal MessageResult Result;
            /// <summary>The chronology data of the message as JSON, set with the route (null: none was written).</summary>
            internal string Chronology;
        }

        static readonly HashSet<string> Final = new HashSet<string>(StringComparer.Ordinal) { "Delivered", "Failed", "Dropped", "Poison", "Suppressed" };
        // Names a distribution list or an alias that was replaced by its members: shown, never counted as a recipient.
        static readonly HashSet<string> Alias = new HashSet<string>(StringComparer.Ordinal) { "Expanded", "Resolved", "Redirected" };
        const string HandedOff = "Handed off";

        internal sealed class JourneySummary
        {
            readonly Dictionary<string, string> status = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            readonly List<string> order = new List<string>(), servers = new List<string>(), events = new List<string>();
            readonly HashSet<string> eventSet = new HashSet<string>(StringComparer.Ordinal);
            // A list is empty only when no event names a member for it: noMember (EXPAND without members), givers (events naming members),
            // confirmed (a DROP states that the list was expanded). Decided when the row is built, so that a member event arriving
            // after the empty EXPAND still counts.
            readonly HashSet<string> noMember = new HashSet<string>(StringComparer.OrdinalIgnoreCase), givers = new HashSet<string>(StringComparer.OrdinalIgnoreCase),
                confirmed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            bool dropped, suppressed;
            // The next host of the last hand-off of a recipient when that hand-off may have left the organization (a SENDEXTERNAL through a connector
            // that is not internal, accepted by the remote server, for a recipient of a foreign domain); decided in Row, once every server of the
            // journey is known (a host of the journey is a collected server).
            readonly Dictionary<string, string> outside = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            /// <summary>The rules of the external status (null or External false: a SENDEXTERNAL is a hand-off like a SEND).</summary>
            internal MailFlowRules Rules;
            /// <summary>Empties the summary for the next message, as a new one (the reconciliation uses one for all its keys).</summary>
            internal JourneySummary Reset()
            {
                status.Clear(); order.Clear(); servers.Clear(); events.Clear(); eventSet.Clear();
                noMember.Clear(); givers.Clear(); confirmed.Clear(); outside.Clear();
                dropped = false; suppressed = false;
                return this;
            }
            void Set(string rcpt, string value)
            {
                if (string.IsNullOrEmpty(rcpt)) return;
                string current;
                if (!status.TryGetValue(rcpt, out current)) order.Add(rcpt);
                else if (current == "Delivered" && value != "Failed") return;
                status[rcpt] = value;
            }
            string Current(string rcpt) { string cur; return status.TryGetValue(rcpt, out cur) ? cur : null; }
            void Transit(string[] rcpts) { foreach (var x in rcpts) if (!status.ContainsKey(x)) Set(x, "In transit"); }

            /// <summary>Entries of a recipient-status text: separated by ';' outside single quotes (an entry can quote text holding ';').</summary>
            internal static List<string> SplitEntries(string text)
            {
                var list = new List<string>();
                if (string.IsNullOrEmpty(text)) return list;
                var sb = new StringBuilder();
                bool quoted = false;
                foreach (char c in text)
                {
                    // The quotes only delimit an entry; the readers (route, summary) want its text.
                    if (c == '\'') { quoted = !quoted; continue; }
                    if (c == ';' && !quoted) { list.Add(sb.ToString()); sb.Clear(); }
                    else sb.Append(c);
                }
                list.Add(sb.ToString());
                return list;
            }
            /// <summary>Entry of the k-th of n recipients: one entry per recipient, or one entry for all; otherwise unknown (null).</summary>
            internal static string Entry(List<string> entries, int k, int n)
            {
                if (entries.Count == n) return entries[k];
                return entries.Count == 1 ? entries[0] : null;
            }
            // A lone recipient owns the whole text, whatever ';' it holds: the quoting of the entries is only needed to tell several recipients apart.
            internal static string EntryOf(string text, List<string> entries, int k, int n) { return n == 1 ? text?.Replace("'", "") : Entry(entries, k, n); }
            internal static bool IsExpansion(string entry) { return entry != null && entry.Contains("RESOLVER.GRP.Expanded"); }
            // Mail the organization chose not to deliver, by design: out-of-office replies that must not cross the boundary,
            // automatic forwards and replies to external recipients, and recipients suppressed by the meeting-forward rules.
            internal static bool IsSuppression(string entry)
            {
                return entry != null && (entry.Contains("RESOLVER.OOF.ExtToInt") || entry.Contains("RESOLVER.OOF.IntToExt")
                    || entry.Contains("RESOLVER.MSGTYPE.AF") || entry.Contains("RESOLVER.MSGTYPE.AR") || entry.Contains("RESOLVER.MER.Suppressed"));
            }

            /// <param name="connector">connector-id of the event; peer: MailFlowRules.PeerKey of its next host (both read for SENDEXTERNAL only).</param>
            internal void Add(string server, string evt, string recipients, string recipientStatus, string related, string connector = null, string peer = null)
            {
                evt = evt ?? "";
                var rcpts = (recipients ?? "").Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries);
                if (!servers.Contains(server, StringComparer.OrdinalIgnoreCase)) servers.Add(server);
                // A DROP that only reports a list expansion is the end of the EXPAND, not an event of its own.
                List<string> entries = null;
                bool[] expansion = null;
                if (evt == "DROP")
                {
                    entries = SplitEntries(recipientStatus);
                    expansion = new bool[rcpts.Length];
                    for (int k = 0; k < rcpts.Length; k++)
                    {
                        string e = EntryOf(recipientStatus, entries, k, rcpts.Length);
                        expansion[k] = e != null ? IsExpansion(e) : Current(rcpts[k]) == "Expanded";
                    }
                }
                if (!(expansion != null && expansion.Length > 0 && expansion.All(x => x)) && eventSet.Add(evt)) events.Add(evt);
                string cur;
                switch (evt)
                {
                    case "DELIVER": foreach (var x in rcpts) Set(x, "Delivered"); break;
                    // SENDEXTERNAL: handed over by SMTP outside the transport services of the organization (an Edge Transport server to the
                    // mailbox servers or the internet, a mailbox server to a smart host or the internet). A hand-off, unless the logs prove that
                    // it left the organization: then the recipient is sent to external (decided in Row).
                    case "SEND": case "SENDEXTERNAL":
                        {
                            bool external = evt == "SENDEXTERNAL" && Rules != null && Rules.Active && !string.IsNullOrEmpty(peer) && !Rules.IsInternalConnector(connector);
                            List<string> replies = external && rcpts.Length > 1 ? SplitEntries(recipientStatus) : null;
                            for (int k = 0; k < rcpts.Length; k++)
                            {
                                string x = rcpts[k];
                                if (status.TryGetValue(x, out cur) && Final.Contains(cur)) continue;
                                Set(x, HandedOff);
                                outside[x] = external && MailFlowRules.Accepted(EntryOf(recipientStatus, replies, k, rcpts.Length)) && Rules.IsForeign(x) ? peer : null;
                            }
                        }
                        break;
                    case "FAIL": foreach (var x in rcpts) Set(x, "Failed"); break;
                    case "DEFER": foreach (var x in rcpts) { if (!status.TryGetValue(x, out cur) || !Final.Contains(cur)) Set(x, "Deferred"); } break;
                    case "POISONMESSAGE": foreach (var x in rcpts) Set(x, "Poison"); break;
                    case "EXPAND":
                        Transit(rcpts);
                        if (related != null)
                        {
                            if (rcpts.Length > 0) givers.Add(related); else noMember.Add(related);
                            cur = Current(related);
                            if (cur == null || !Final.Contains(cur)) Set(related, "Expanded");
                        }
                        break;
                    case "DROP":
                        if (rcpts.Length == 0) dropped = true;
                        for (int k = 0; k < rcpts.Length; k++)
                        {
                            string x = rcpts[k], e = EntryOf(recipientStatus, entries, k, rcpts.Length);
                            cur = Current(x);
                            if (expansion[k]) { confirmed.Add(x); if (cur == null || !Final.Contains(cur) || cur == "Dropped") Set(x, "Expanded"); }
                            else if (IsSuppression(e)) { Set(x, "Suppressed"); suppressed = true; }
                            else { Set(x, "Dropped"); dropped = true; }
                        }
                        break;
                    case "RESOLVE": case "REDIRECT":
                        Transit(rcpts);
                        if (related != null)
                        {
                            if (rcpts.Length > 0) givers.Add(related);
                            cur = Current(related);
                            if (cur != null && !rcpts.Contains(related, StringComparer.OrdinalIgnoreCase) && !Final.Contains(cur) && !Alias.Contains(cur))
                                Set(related, evt == "RESOLVE" ? "Resolved" : "Redirected");
                        }
                        break;
                    default: Transit(rcpts); break;
                }
            }
            /// <param name="duration">false: no Duration text (null), for a caller that does not keep it (the rollup reconciliation).</param>
            internal object[] Row(Journey j, long smtpCount, Func<long, object> local, List<object[]> steps, List<object[]> transcripts, bool duration = true)
            {
                foreach (var d in noMember)
                    if (!givers.Contains(d) && confirmed.Contains(d) && Current(d) == "Expanded") { status[d] = "Suppressed"; suppressed = true; }
                // A hand-off that may have left the organization is sent to external when its next host is not a collected server (a configured
                // server or a server of this journey).
                if (outside.Count > 0)
                {
                    var journeyServers = new HashSet<string>(servers.Select(s => MailFlowRules.ServerKey(s)), StringComparer.Ordinal);
                    foreach (var pair in outside)
                    {
                        string cur;
                        if (pair.Value != null && status.TryGetValue(pair.Key, out cur) && cur == HandedOff && !journeyServers.Contains(pair.Value) && !Rules.IsCollected(pair.Value))
                            status[pair.Key] = MailFlowRules.SentToExternalStatus;
                    }
                }
                var finals = order.Where(r => !Alias.Contains(status[r])).ToList();
                var aliases = order.Where(r => Alias.Contains(status[r])).ToList();
                int total = finals.Count;
                int delivered = 0, failed = 0, sent = 0, external = 0, deferred = 0, drop = 0, supp = 0, transit = 0;
                foreach (var r in finals)
                    switch (status[r])
                    {
                        case "Delivered": delivered++; break;
                        case "Failed": case "Poison": failed++; break;
                        case HandedOff: sent++; break;
                        case "Sent to external": external++; break;
                        case "Deferred": deferred++; break;
                        case "Dropped": drop++; break;
                        case "Suppressed": supp++; break;
                        default: transit++; break;
                    }
                string overall;
                if (total == 0) overall = dropped ? "Dropped" : suppressed ? "Suppressed (by design)" : "In transit";
                else if (failed == total) overall = "Failed";
                else if (failed > 0) overall = "Partially failed";
                else if (drop > 0) overall = delivered + sent + external + deferred + transit == 0 ? "Dropped" : "Partially dropped";
                else if (supp == total) overall = "Suppressed (by design)";
                else if (delivered + supp == total) overall = "Delivered";
                else if (external > 0 && delivered + external + supp == total) overall = delivered > 0 ? "Delivered and sent to external" : "Sent to external";
                else if (delivered + external + sent + supp == total) overall = delivered > 0 ? "Delivered and handed off" : "Handed off outside collection";
                else if (deferred > 0) overall = "Deferred";
                else overall = "In transit";
                return new object[] {
                    local(j.First), local(j.Last), duration ? TimeUtil.Duration((j.Last - j.First) / 1000.0) : null, overall, j.Sender,
                    finals.Select(r => status[r] == "Delivered" ? r : r + " (" + status[r] + ")")
                        .Concat(aliases.Select(r => r + " (" + status[r] + ")")).ToArray(),
                    Math.Max(j.MaxCount, (long)total), (long)delivered, (long)failed, j.Subject, j.Size > 0 ? (object)(long)Math.Ceiling(j.Size / 1024.0) : null,
                    j.Direction, string.Join(" > ", servers), string.Join(" > ", events), smtpCount, j.MessageId, steps, transcripts };
            }
        }

        internal static readonly string[] ServeMessageColumns = {
            "First event:time", "Last event:time", "Duration:text", "Status:text", "Sender:text", "Recipients:list",
            "Recipient count:num", "Delivered:num", "Failed:num", "Subject:text", "Size (KB):num", "Direction:text",
            "Servers:text", "Events:text", "SMTP sessions:num", "Message ID:text", "Route:steps", "SMTP transcripts:steps"
        };

        /// <param name="dispose">false when the supplied command is a cached, reusable prepared statement owned by the caller.</param>
        internal static IEnumerable<object[]> ServeRows(Func<string, SqliteCommand> command, string sql, bool dispose = true)
        {
            var c = command(sql);
            try
            {
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var row = new object[r.FieldCount];
                        for (int n = 0; n < row.Length; n++) { object v = r.GetValue(n); row[n] = v is DBNull ? null : v; }
                        yield return row;
                    }
            }
            finally { if (dispose) c.Dispose(); }
        }

        static object[] ReadServeRollup(Func<string, SqliteCommand> command, string kind, string identity, out long eventCount, MailFlowRules rules)
        {
            long? first, last;
            return ReadServeRollupBounds(command, kind, identity, false, out eventCount, out first, out last, rules: rules);
        }

        /// <summary>The result stored in message_rollup for one key.</summary>
        internal struct StoredResult { public long Family, Code, Sendings, Marks, Defers; }

        /// <summary>
        /// The stored result of a message (family, code, sendings, marks, deferrals) from the events of its identity, through the result model with the context of
        /// the store (the proof rules, the Discover snapshots, the end of the logs of each server, the expiry time). The same events and the same
        /// context as the report give the same result; the sentences are not built. An event without a Message-ID is not read, and the link of a
        /// message to the report of another message is not drawn: both are known to the report only.
        /// </summary>
        internal sealed class ResultReads
        {
            // The columns of the events as the report reads them (the model's layout: index 21 network_id, 22 custom_data).
            const string EventsFrom = "SELECT message_id,time_ms,server,event_id,source,internal_id,sender,recipients,recipient_status,recipient_count,total_bytes,subject,client_ip,client_host,server_host,connector,source_context,directionality,related_recipient,reference,server_ip,network_id,custom_data FROM message_event WHERE msg_hash=@h AND message_id=@m COLLATE BINARY";
            internal static readonly string EventsSql = EventsFrom + MessageEventOrder.OrderBy;
            /// <summary>The events in the order of their row ids, for the verification of a database written before their order was settled by content.</summary>
            internal const string StoredEventsSql = EventsFrom + MessageEventOrder.StoredOrderBy;
            readonly ResultContext _context;
            readonly string _eventsSql;

            internal ResultReads(ResultContext context, bool storedOrder = false) { _context = context; _eventsSql = storedOrder ? StoredEventsSql : EventsSql; }

            /// <summary>The code of an identity that has SMTP rows and no tracking event, from its 3.1 status (the family is the one of the status).</summary>
            static long SmtpOnlyCode(string status)
            {
                switch (status)
                {
                    case "Sent (SMTP)": return (long)(int)ResultCode.NextHop;
                    case "Accepted (SMTP)": return (long)(int)ResultCode.ReceivedNoLaterEvent;
                    case "Rejected (SMTP)": return (long)(int)ResultCode.SmtpRejected;
                    case "Deferred (SMTP)": return (long)(int)ResultCode.SmtpRetryAsked;
                    case "Not completed (SMTP)": return (long)(int)ResultCode.SmtpNotCompleted;
                    default: return 0;
                }
            }

            /// <summary>The context of the stored results: no zone (the sentences are not built), the codes only.</summary>
            internal static ResultContext Context(MailFlowRules rules, DirectoryLookup directory, long expiryMs, IDictionary<string, long> ends)
            {
                var ended = new Dictionary<string, long>(ends, StringComparer.OrdinalIgnoreCase);
                return new ResultContext {
                    Rules = rules, Directory = directory, ExpiryMs = expiryMs > 0 ? expiryMs : Store.DefaultMessageExpiryMs, CodesOnly = true,
                    EndOfLogsMs = ended.Count == 0 ? 0 : ended.Values.Max(),
                    EndOfLogsOf = server => { long end; return server != null && ended.TryGetValue(server, out end) ? end : 0; } };
            }

            /// <summary>
            /// The result of a key. kind: "message" or "smtp"; status: the 3.1 status of its row (the SMTP-only rows and the refused mail are given their
            /// result from it); events: the tracking events of the key (0: none). command: the statements bound to the current key, as the reconciliation and
            /// the verification hold them.
            /// </summary>
            internal StoredResult Compute(Func<string, SqliteCommand> command, string kind, string status, long events)
            {
                if (kind == "smtp")
                {
                    var refused = ResultModel.ClassifySmtp(status == "Rejected (SMTP)" ? "Rejected" : status == "Deferred (SMTP)" ? "Deferred" : null, null);
                    return new StoredResult { Family = (long)refused.Family, Code = (long)(int)refused.Code, Sendings = 1, Marks = 0 };
                }
                if (events == 0) return new StoredResult { Family = Store.LegacyResultFamily(status), Code = SmtpOnlyCode(status), Sendings = 1, Marks = 0 };
                var journey = new Journey();
                foreach (var r in ServeRows(command, _eventsSql, false))
                {
                    var row = new object[r.Length];
                    for (int i = 0; i < row.Length; i++) row[i] = r[i] == null ? null : Packed.Unpack(r[i]);
                    long time = L(row[1]);
                    if (journey.Events.Count == 0) { journey.MessageId = S(row[0]); journey.First = time; }
                    journey.Last = time;
                    if (journey.Sender == null) journey.Sender = S(row[6]);
                    if (journey.Subject == null) journey.Subject = S(row[11]);
                    if (journey.Direction == null) journey.Direction = S(row[17]);
                    journey.Events.Add(row);
                }
                return FromJourney(journey, status);
            }

            /// <summary>The result of a message from its journey (the rows in the layout of EventsSql; the columns the model does not read may be left null).</summary>
            internal StoredResult FromJourney(Journey journey, string status)
            {
                var result = ResultModel.ClassifyJourney(journey, _context);
                if (result.Family == ResultFamily.None) return new StoredResult { Family = Store.LegacyResultFamily(status), Code = 0, Sendings = Math.Max(1, result.Sendings), Marks = (long)(int)result.Marks, Defers = result.Defers };
                return new StoredResult { Family = (long)(int)result.Family, Code = (long)(int)result.Code, Sendings = result.Sendings, Marks = (long)(int)result.Marks, Defers = result.Defers };
            }
        }

        /// <summary>
        /// The two reads of every message key of a reconciliation (its tracking events; the COUNT/MIN/MAX of its SMTP rows) as raw statements bound
        /// by index, with typed column reads: the values ReadServeRollupBounds computes are those of the Microsoft.Data.Sqlite path (S and L of
        /// GetValue): INTEGER and TEXT columns are read directly, NULL gives null / 0, any other storage class goes through GetValue's object and S / L.
        /// </summary>
        internal sealed class RollupReads : IDisposable
        {
            internal readonly Prepared Events, Counter, Smtp, SmtpFirst, SmtpLast, SmtpServers, CountEvents, CountSmtp;
            internal object Hash;   // msg_hash of the key (long or DBNull), bound with its Message-ID
            // The rows the collector just inserted (null: every read goes to the database). For the current key: the events are those of HeldKey (none when
            // HeldKey is null) and the SMTP rows of an identity without events are the held ones, once the counts of the store prove that no other row exists.
            internal HeldRollupRows Held;
            internal HeldRollupRows.Key HeldKey;
            internal bool EventsHeld, SmtpHeld;
            // The result model reads the same events: with WantRows each event is also kept as a row of the layout of ResultReads.EventsSql in the journey of the key,
            // which is left in Journey (null when the key has no tracking event).
            internal bool WantRows;
            internal Journey Journey;
            // The rows of a journey go back here once its result is known (the model keeps none of them): the next key fills them again.
            readonly Stack<object[]> _rows = new Stack<object[]>();
            internal object[] RentRow() { return _rows.Count > 0 ? _rows.Pop() : new object[23]; }
            /// <summary>The journey of the key just read, which the caller now owns until it gives it back with Recycle.</summary>
            internal Journey TakeJourney() { var journey = Journey; Journey = null; return journey; }
            internal void Recycle(Journey journey)
            {
                if (journey == null) return;
                foreach (var row in journey.Events) _rows.Push(row);
                journey.Events.Clear();
            }
            // Used again for every key: the reconciliation stores neither the route nor the transcripts of the row (always empty lists here).
            internal readonly JourneySummary Summary = new JourneySummary();
            internal readonly List<object[]> NoSteps = new List<object[]>(), NoTranscripts = new List<object[]>();
            // The row of an 'smtp' key (the projection of ReadServeRollupBounds), filled again for every key: nothing keeps it after the call.
            internal readonly object[] SmtpRow = new object[7];

            /// <param name="wantRows">The events are also kept for the result model (the table has the result columns, and so the columns of schema 14).</param>
            internal RollupReads(Store store, bool wantRows = false)
            {
                WantRows = wantRows;
                Events = new Prepared(store, "SELECT time_ms,server,event_id,sender,recipients,recipient_count,total_bytes,subject,directionality,recipient_status,related_recipient,connector,server_host,server_ip" +
                    (wantRows ? ",source,internal_id,source_context,reference,network_id,custom_data" : "") + " FROM message_event WHERE msg_hash=@p0 AND message_id=@p1 COLLATE BINARY" + MessageEventOrder.OrderByOf(wantRows), 2);
                Counter = new Prepared(store, "SELECT COUNT(*),MIN(time_ms),MAX(time_ms) FROM smtp_transaction WHERE msg_hash=@p0 AND message_id=@p1 COLLATE BINARY;", 2);
                Smtp = new Prepared(store, "SELECT time_ms,end_ms,server,mail_from,rcpts,status,direction FROM smtp_transaction WHERE id=@p0 AND message_id IS NULL AND direction='Receive' AND (status IS NULL OR status<>'Accepted');", 1);
                // The first row, the last row and the servers of a message that has SMTP rows and no tracking event.
                const string where = " FROM smtp_transaction WHERE msg_hash=@p0 AND message_id=@p1 COLLATE BINARY";
                SmtpFirst = new Prepared(store, "SELECT time_ms,end_ms,server,mail_from,rcpts,status,direction" + where + " ORDER BY time_ms,id LIMIT 1;", 2);
                SmtpLast = new Prepared(store, "SELECT time_ms,end_ms,server,mail_from,rcpts,status,direction" + where + " ORDER BY time_ms DESC,id DESC LIMIT 1;", 2);
                SmtpServers = new Prepared(store, "SELECT DISTINCT server" + where + " ORDER BY server;", 2);
                CountEvents = new Prepared(store, "SELECT COUNT(*) FROM message_event WHERE msg_hash=@p0;", 1);
                CountSmtp = new Prepared(store, "SELECT COUNT(*) FROM smtp_transaction WHERE msg_hash=@p0;", 1);
            }

            static long CountOf(Prepared q, long hash)
            {
                q.Set(0, hash);
                try { return q.Step() ? q.Int64(0) : -1; }
                finally { q.Reset(); }
            }

            /// <summary>
            /// Decides which reads of the next key the held rows replace. The events are those held when the store has exactly as many events with the
            /// hash of the key as are held (so no older event, no ignored duplicate, no row that was not kept, and nothing of another identity that is not
            /// held); the SMTP rows of an identity that has no event are the held ones under the same condition on the SMTP rows.
            /// </summary>
            internal void ChooseHeld(string identity)
            {
                EventsHeld = false; SmtpHeld = false; HeldKey = null;
                if (Held == null || !(Hash is long)) return;
                long hash = (long)Hash;
                int heldEvents = Held.EventsOf(hash);
                if (EventCountOf(hash) != heldEvents) return;
                EventsHeld = true;
                HeldKey = Held.Find(identity);
                HeldRollupRows.KeysRead++;
                if (heldEvents == 0 && SmtpCountOf(hash) == Held.SmtpOf(hash)) SmtpHeld = true;
            }

            // The counts of the hashes of a large batch, read together before its first key (null: read key by key). The batch inserted its rows
            // before it reconciles, and reconciling writes no event or SMTP row, so the counts hold for every key of the batch.
            Dictionary<long, int> _eventCounts, _smtpCounts;

            long EventCountOf(long hash) { int n; return _eventCounts != null ? (_eventCounts.TryGetValue(hash, out n) ? n : 0) : CountOf(CountEvents, hash); }

            long SmtpCountOf(long hash) { int n; return _smtpCounts != null ? (_smtpCounts.TryGetValue(hash, out n) ? n : 0) : CountOf(CountSmtp, hash); }

            /// <summary>The events of every hash, and the SMTP rows of those that hold no event of the batch (the only ones whose SMTP count is asked).</summary>
            internal void CountBatch(Store store, List<long> hashes)
            {
                hashes.Sort();
                _eventCounts = CountsOf(store, "message_event", hashes);
                var quiet = new List<long>();
                foreach (long hash in hashes) if (Held.EventsOf(hash) == 0) quiet.Add(hash);
                _smtpCounts = CountsOf(store, "smtp_transaction", quiet);
            }

            const int CountChunk = 500;

            static Dictionary<long, int> CountsOf(Store store, string table, List<long> hashes)
            {
                var counts = new Dictionary<long, int>(hashes.Count);
                int at = 0;
                while (at < hashes.Count)
                {
                    int n = Math.Min(CountChunk, hashes.Count - at);
                    var marks = new string[n];
                    for (int i = 0; i < n; i++) marks[i] = "@p" + i.ToString(CultureInfo.InvariantCulture);
                    using (var q = new Prepared(store, "SELECT msg_hash,COUNT(*) FROM " + table + " WHERE msg_hash IN (" + string.Join(",", marks) + ") GROUP BY msg_hash;", n))
                    {
                        for (int i = 0; i < n; i++) q.Set(i, hashes[at + i]);
                        try { while (q.Step()) counts[q.Int64(0)] = (int)Math.Min(int.MaxValue, q.Int64(1)); }
                        finally { q.Reset(); }
                    }
                    at += n;
                }
                return counts;
            }

            readonly object[] _firstRow = new object[7], _lastRow = new object[7];

            internal object[] FirstRow { get { return _firstRow; } }
            internal object[] LastRow { get { return _lastRow; } }

            /// <summary>A held SMTP row in the projection of the statements SmtpFirst and SmtpLast, in the array given.</summary>
            internal object[] HeldRow(HeldRollupRows.HeldSmtp row, object[] cells)
            {
                cells[0] = row.TimeMs; cells[1] = row.EndMs; cells[2] = row.Server; cells[3] = row.MailFrom; cells[4] = row.Rcpts; cells[5] = row.Status; cells[6] = row.Direction;
                return cells;
            }

            /// <summary>The only row of a statement that has exactly one (the raw reads of ServeRows(...).Single()), in the array given.</summary>
            internal object[] ReadOne(Prepared q, string identity, object[] row)
            {
                Bind(q, identity);
                try
                {
                    if (!q.Step()) throw new InvalidOperationException("The SMTP row of a rollup key was not found.");
                    for (int n = 0; n < row.Length; n++) row[n] = q.Value(n);
                    if (q.Step()) throw new InvalidOperationException("A read of one SMTP row returned several.");
                }
                finally { q.Reset(); }
                return row;
            }

            internal object[] ReadFirst(string identity) { return ReadOne(SmtpFirst, identity, _firstRow); }
            internal object[] ReadLast(string identity) { return ReadOne(SmtpLast, identity, _lastRow); }

            internal string[] ReadServers(string identity)
            {
                var list = new List<string>();
                Bind(SmtpServers, identity);
                try { while (SmtpServers.Step()) list.Add(S(SmtpServers.Value(0))); }
                finally { SmtpServers.Reset(); }
                return list.ToArray();
            }

            internal Prepared Bind(Prepared q, string identity) { q.Set(0, Hash); q.Set(1, identity); return q; }

            public void Dispose() { Events.Dispose(); Counter.Dispose(); Smtp.Dispose(); SmtpFirst.Dispose(); SmtpLast.Dispose(); SmtpServers.Dispose(); CountEvents.Dispose(); CountSmtp.Dispose(); }
        }

        /// <summary>L(GetValue) of a column of a raw statement.</summary>
        static long L(Prepared q, int column)
        {
            int type = q.Type(column);
            if (type == SQLitePCL.raw.SQLITE_INTEGER) return q.Int64(column);
            if (type == SQLitePCL.raw.SQLITE_NULL) return 0;
            return L(q.Value(column));
        }

        /// <summary>S(GetValue) of a column of a raw statement (a packed BLOB is unpacked).</summary>
        static string S(Prepared q, int column)
        {
            int type = q.Type(column);
            if (type == SQLitePCL.raw.SQLITE_TEXT) return q.Text(column);
            if (type == SQLitePCL.raw.SQLITE_NULL) return null;
            return S(q.Value(column));
        }

        /// <summary>
        /// Same result as ReadServeMessage(details: false), plus MIN/MAX(time_ms) of the SMTP rows counted in the row (one query with the COUNT; null when none).
        /// With reuse the commands come from a caller-owned cache and are not disposed here. reads (reconciliation): the two reads of a message key
        /// through its raw statements, the rare other reads through command; the row then has no Duration (null, the reconciliation does not store it)
        /// and the empty route and transcript lists of reads. sentStatus: the status of an SMTP-only row (SmtpOnlyStatus). rules: the stored rules of the external status of the database (MailFlowRules.Read; Off for a schema-12 database).
        /// </summary>
        internal static object[] ReadServeRollupBounds(Func<string, SqliteCommand> command, string kind, string identity, bool reuse, out long eventCount, out long? smtpFirstMs, out long? smtpLastMs, RollupReads reads = null, bool sentStatus = true, MailFlowRules rules = null, string eventsOrder = null)
        {
            // Retain recipient summary state, not the event history or SMTP conversation arrays.
            eventCount = 0; smtpFirstMs = null; smtpLastMs = null;
            Journey journey = null;
            var summary = reads != null ? reads.Summary.Reset() : new JourneySummary();
            summary.Rules = rules;
            if (kind == "message" && reads != null)
            {
                // The same values, in the same order, as AccumulateEvent in the ServeRows loop below; the typed reads of the first-value columns
                // (sender, subject, direction) are made only while they are still unset (the reconciliation reads every event of a collection).
                var q = reads.Bind(reads.Events, identity);
                reads.Journey = null;
                if (reads.EventsHeld)
                {
                    // The events the collector inserted, which are all the events of the hash: the values the statement below would return, in its order.
                    var held = reads.HeldKey == null || reads.HeldKey.Events == null ? null : reads.HeldKey.OrderedEvents();
                    if (held != null)
                        foreach (var e in held)
                        {
                            long time = e.TimeMs;
                            if (journey == null) journey = new Journey { MessageId = identity, First = time };
                            journey.Last = time; eventCount++;
                            if (journey.Sender == null) journey.Sender = e.Sender;
                            if (journey.Subject == null) journey.Subject = e.Subject;
                            if (journey.Direction == null) journey.Direction = e.Directionality;
                            journey.Size = Math.Max(journey.Size, e.TotalBytes);
                            journey.MaxCount = Math.Max(journey.MaxCount, e.RecipientCount);
                            summary.Add(e.Server, e.EventId, e.Recipients, e.RecipientStatus, e.Related, e.Connector, MailFlowRules.PeerKey(e.ServerHost, e.ServerIp));
                            if (reads.WantRows)
                            {
                                var row = reads.RentRow();
                                row[1] = time; row[2] = e.Server; row[3] = e.EventId; row[4] = e.Source; row[5] = e.InternalId; row[6] = e.Sender; row[7] = e.Recipients; row[8] = e.RecipientStatus;
                                row[9] = e.RecipientCount; row[10] = e.TotalBytes; row[11] = e.Subject; row[14] = e.ServerHost; row[15] = e.Connector; row[16] = e.SourceContext; row[17] = e.Directionality; row[18] = e.Related;
                                row[19] = e.Reference; row[20] = e.ServerIp; row[21] = e.NetworkId; row[22] = e.CustomData;
                                journey.Events.Add(row);
                            }
                        }
                }
                else
                try
                {
                    while (q.Step())
                    {
                        long time = L(q, 0);
                        if (journey == null) journey = new Journey { MessageId = identity, First = time };
                        journey.Last = time; eventCount++;
                        if (journey.Sender == null) journey.Sender = S(q, 3);
                        if (journey.Subject == null) journey.Subject = S(q, 7);
                        if (journey.Direction == null) journey.Direction = S(q, 8);
                        journey.Size = Math.Max(journey.Size, L(q, 6));
                        journey.MaxCount = Math.Max(journey.MaxCount, L(q, 5));
                        string server = S(q, 1), eventId = S(q, 2), recipients = S(q, 4), recipientStatus = S(q, 9), related = S(q, 10), connector = S(q, 11), serverHost = S(q, 12), serverIp = S(q, 13);
                        summary.Add(server, eventId, recipients, recipientStatus, related, connector, MailFlowRules.PeerKey(serverHost, serverIp));
                        if (reads.WantRows)
                        {
                            // The cells the model does not read (message_id, client_ip, client_host) are left null.
                            var row = reads.RentRow();
                            row[1] = time; row[2] = server; row[3] = eventId; row[4] = S(q, 14); row[5] = S(q, 15); row[6] = S(q, 3); row[7] = recipients; row[8] = recipientStatus;
                            row[9] = L(q, 5); row[10] = L(q, 6); row[11] = S(q, 7); row[14] = serverHost; row[15] = connector; row[16] = S(q, 16); row[17] = S(q, 8); row[18] = related;
                            row[19] = S(q, 17); row[20] = serverIp; row[21] = S(q, 18); row[22] = S(q, 19);
                            journey.Events.Add(row);
                        }
                    }
                }
                finally { q.Reset(); }
                if (reads.WantRows) reads.Journey = journey;
            }
            else if (kind == "message")
            foreach (var row in ServeRows(command, "SELECT time_ms,server,event_id,sender,recipients,recipient_count,total_bytes,subject,directionality,recipient_status,related_recipient,connector,server_host,server_ip FROM message_event WHERE msg_hash=@h AND message_id=@m COLLATE BINARY" + (eventsOrder ?? MessageEventOrder.OrderBy), !reuse))
            {
                journey = AccumulateEvent(journey, summary, identity, L(row[0]), S(row[1]), S(row[2]), S(row[3]), S(row[4]), L(row[5]), L(row[6]), S(row[7]), S(row[8]), S(row[9]), S(row[10]), S(row[11]), S(row[12]), S(row[13]));
                eventCount++;
            }
            string where = " FROM smtp_transaction WHERE " + (kind == "message" ? "msg_hash=@h AND message_id=@m COLLATE BINARY" :
                "id=@sid AND message_id IS NULL AND direction='Receive' AND (status IS NULL OR status<>'Accepted')");
            string projection = "SELECT time_ms,end_ms,server,mail_from,rcpts,status,direction";
            long count;
            object[] first, last;
            string[] servers;
            if (kind == "smtp" && reads != null)
            {
                // The same row as the ServeRows read below, as a raw statement: each column is the value of GetValue (Prepared.Value; NULL gives null).
                var q = reads.Smtp;
                q.Set(0, long.Parse(identity, CultureInfo.InvariantCulture));
                var row = reads.SmtpRow;
                try
                {
                    if (!q.Step()) return null;
                    for (int n = 0; n < row.Length; n++) row[n] = q.Value(n);
                    if (q.Step()) throw new InvalidOperationException("More than one SMTP row for one rowid.");
                }
                finally { q.Reset(); }
                first = last = row;
                count = 1;
                if (first[0] != null) { smtpFirstMs = Convert.ToInt64(first[0], CultureInfo.InvariantCulture); smtpLastMs = smtpFirstMs; }
                servers = new[] { S(first[2]) };
            }
            else if (kind == "smtp")
            {
                // id is the key: at most one row, which is the first and the last row, its server the only one; COUNT, MIN and MAX come from it.
                var only = ServeRows(command, projection + where + ";", !reuse).ToList();
                if (only.Count > 1) throw new InvalidOperationException("More than one SMTP row for one rowid.");
                if (only.Count == 0) return null;
                first = last = only[0];
                count = 1;
                if (first[0] != null) { smtpFirstMs = Convert.ToInt64(first[0], CultureInfo.InvariantCulture); smtpLastMs = smtpFirstMs; }
                servers = new[] { S(first[2]) };
            }
            else if (reads != null && reads.SmtpHeld && journey == null)
            {
                // An identity without tracking event whose SMTP rows are all held: the first row, the last row and the servers of the statements below.
                var held = reads.HeldKey == null || reads.HeldKey.Smtp == null ? null : reads.HeldKey.OrderedSmtp();
                if (held == null || held.Count == 0) return null;
                count = held.Count;
                smtpFirstMs = held[0].TimeMs;
                smtpLastMs = held[0].TimeMs;
                foreach (var h in held) { if (h.TimeMs < smtpFirstMs) smtpFirstMs = h.TimeMs; if (h.TimeMs > smtpLastMs) smtpLastMs = h.TimeMs; }
                first = reads.HeldRow(held[0], reads.FirstRow);
                last = reads.HeldRow(held[held.Count - 1], reads.LastRow);
                var names = new List<string>(2);
                foreach (var h in held) if (!names.Contains(h.Server, StringComparer.Ordinal)) names.Add(h.Server);
                names.Sort(Store.CompareUtf8Binary);
                servers = names.ToArray();
            }
            else if (reads != null)
            {
                // The COUNT/MIN/MAX below, as a raw statement (GetInt64 and IsDBNull are sqlite3_column_int64 and the NULL storage class).
                var q = reads.Bind(reads.Counter, identity);
                try
                {
                    if (!q.Step()) throw new InvalidOperationException("The SMTP count of a rollup key returned no row.");
                    count = q.Int64(0);
                    if (q.Type(1) != SQLitePCL.raw.SQLITE_NULL) { smtpFirstMs = q.Int64(1); smtpLastMs = q.Int64(2); }
                }
                finally { q.Reset(); }
                if (journey != null) return summary.Row(journey, count, t => t, reads.NoSteps, reads.NoTranscripts, duration: false);
                if (count == 0) return null;
                first = reads.ReadFirst(identity);
                last = reads.ReadLast(identity);
                servers = reads.ReadServers(identity);
            }
            else
            {
                // One scan of the same WHERE gives the SMTP row count and the time bounds the rollup stores as member_first_ms/member_last_ms.
                var counter = command("SELECT COUNT(*),MIN(time_ms),MAX(time_ms)" + where + ";");
                try
                {
                    using (var r = counter.ExecuteReader())
                    {
                        r.Read();
                        count = r.GetInt64(0);
                        if (!r.IsDBNull(1)) { smtpFirstMs = r.GetInt64(1); smtpLastMs = r.GetInt64(2); }
                    }
                }
                finally { if (!reuse) counter.Dispose(); }
                if (journey != null) return summary.Row(journey, count, t => t, new List<object[]>(), new List<object[]>());
                if (count == 0) return null;
                first = ServeRows(command, projection + where + " ORDER BY time_ms,id LIMIT 1;", !reuse).Single();
                last = ServeRows(command, projection + where + " ORDER BY time_ms DESC,id DESC LIMIT 1;", !reuse).Single();
                servers = ServeRows(command, "SELECT DISTINCT server" + where + " ORDER BY server;", !reuse).Select(r => S(r[0])).ToArray();
            }
            return SmtpOnlyRow(kind, first, last, servers, count, identity, reads == null,
                reads != null ? reads.NoSteps : new List<object[]>(), reads != null ? reads.NoTranscripts : new List<object[]>(), sentStatus);
        }

        /// <summary>
        /// One tracking event of a journey (columns of the rollup event read, in MessageEventOrder): the journey's first values, bounds, size and
        /// recipient count, and the recipient summary. Shared by the reads of one identity and by the merge-scan verification.
        /// </summary>
        internal static Journey AccumulateEvent(Journey journey, JourneySummary summary, string identity, long time, string server, string eventId, string sender,
            string recipients, long recipientCount, long totalBytes, string subject, string directionality, string recipientStatus, string relatedRecipient,
            string connector, string serverHost, string serverIp)
        {
            if (journey == null) journey = new Journey { MessageId = identity, First = time };
            journey.Last = time;
            if (journey.Sender == null) journey.Sender = sender;
            if (journey.Subject == null) journey.Subject = subject;
            if (journey.Direction == null) journey.Direction = directionality;
            journey.Size = Math.Max(journey.Size, totalBytes);
            journey.MaxCount = Math.Max(journey.MaxCount, recipientCount);
            summary.Add(server, eventId, recipients, recipientStatus, relatedRecipient, connector, MailFlowRules.PeerKey(serverHost, serverIp));
            return journey;
        }

        /// <summary>
        /// The status of an identity with SMTP rows and no tracking event, from the status of its last SMTP row. sent: a sent transaction with a
        /// Message-ID is 'Sent (SMTP)' (the current rules); false gives 'Not completed (SMTP)', the status the rows of schemas 8 to 11 and of earlier
        /// 3.0 builds carry, and the status of refused mail without Message-ID (kind smtp) whose last status is an unexpected 'Sent', as in the
        /// static report.
        /// </summary>
        internal static string SmtpOnlyStatus(string last, bool sent = true)
        {
            return last == "Deferred" ? "Deferred (SMTP)" : last == "Rejected" ? "Rejected (SMTP)" : last == "Accepted" ? "Accepted (SMTP)" :
                sent && last == "Sent" ? "Sent (SMTP)" : "Not completed (SMTP)";
        }

        /// <summary>
        /// The row of an identity with SMTP rows and no tracking event. first/last: the first and the last of its SMTP rows in time_ms,id order, projected as
        /// time_ms,end_ms,server,mail_from,rcpts,status,direction; servers: its distinct servers in BINARY order; count: its SMTP rows. sentStatus: see
        /// SmtpOnlyStatus.
        /// </summary>
        internal static object[] SmtpOnlyRow(string kind, object[] first, object[] last, string[] servers, long count, string identity, bool duration,
            List<object[]> steps, List<object[]> transcripts, bool sentStatus = true)
        {
            string status = SmtpOnlyStatus(S(last[5]), sentStatus && kind == "message");
            var recipients = (S(first[4]) ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries);
            long from = L(first[0]), to = last[1] == null ? L(last[0]) : L(last[1]);
            return new object[] { from, to, duration ? TimeUtil.Duration((to-from)/1000.0) : null, status, S(first[3]),
                kind == "smtp" ? recipients.Select(r => r + " (" + S(last[5]) + ")").ToArray() : recipients,
                (long)recipients.Length, 0L, status == "Rejected (SMTP)" ? (long)recipients.Length : 0L, null, null,
                S(first[6]) == "Send" ? "Outgoing (SMTP)" : "Incoming (SMTP)", string.Join(" > ", servers),
                "SMTP " + S(last[5]), count, kind == "message" ? identity : null, steps, transcripts };
        }

        /// <summary>S of a stored value (a packed BLOB is unpacked), for the merge-scan verification.</summary>
        internal static string ServeText(object value) { return S(value); }

        /// <summary>
        /// The rules of the tracking rollup row, fed one identity at a time by the merge-scan verification: Begin, one Event per tracking row of the
        /// identity (columns 2.. of RollupMergeScan.EventsSql, in MessageEventOrder), then Row with the count of its SMTP rows. SentSmtpStatus: the status
        /// of the identities without tracking event that the merge scan computes itself (SmtpOnlyStatus).
        /// </summary>
        internal abstract class RollupRules
        {
            internal bool SentSmtpStatus = true;
            internal abstract void Begin(string identity);
            internal abstract void Event(SqliteDataReader row);
            internal abstract object[] Row(long smtpCount);
            internal static object Value(SqliteDataReader row, int column) { object v = row.GetValue(column); return v is DBNull ? null : v; }
        }

        /// <summary>
        /// The current rules: the engine's JourneySummary, through AccumulateEvent, with the stored rules of the external status of the database
        /// (MailFlow; Off reproduces the schema-12 rules exactly).
        /// </summary>
        internal sealed class EngineRollupRules : RollupRules
        {
            readonly JourneySummary _summary = new JourneySummary();
            readonly List<object[]> _noSteps = new List<object[]>(), _noTranscripts = new List<object[]>();
            Journey _journey; string _identity;
            internal MailFlowRules MailFlow;
            internal override void Begin(string identity) { _summary.Reset(); _summary.Rules = MailFlow; _journey = null; _identity = identity; }
            internal override void Event(SqliteDataReader r)
            {
                _journey = AccumulateEvent(_journey, _summary, _identity, L(Value(r, 2)), S(Value(r, 3)), S(Value(r, 4)), S(Value(r, 5)), S(Value(r, 6)),
                    L(Value(r, 7)), L(Value(r, 8)), S(Value(r, 9)), S(Value(r, 10)), S(Value(r, 11)), S(Value(r, 12)), S(Value(r, 13)), S(Value(r, 14)), S(Value(r, 15)));
            }
            internal override object[] Row(long smtpCount) { return _summary.Row(_journey, smtpCount, t => t, _noSteps, _noTranscripts, duration: false); }
        }
    }

    /// <summary>
    /// The tracking rows and SMTP rows a collection inserted, kept in memory until their rollups are reconciled, so that the reconciliation does not
    /// read back what the collector just wrote. A key may use them only when the store holds no row of its hash that is not held here: the counts of the
    /// two covering indexes (msg_hash, time_ms) are compared with the counts held, which also covers rows of an older run, rows ignored as duplicates,
    /// rows not kept (cap, unusual text) and different identities that share a hash. At most Cap rows are held; the rest take the read path.
    /// </summary>
    internal sealed class HeldRollupRows
    {
        public const int DefaultCap = 1000000;

        /// <summary>Upper bound of the rollup rows held between commits (estimated memory), and the size above which they are not carried to the next commit.</summary>
        public const long DefaultCapBytes = 24L * 1048576, CarryBytes = 8L * 1048576;

        /// <summary>The batch of message keys from which the counts that prove a key are read together (tests lower it).</summary>
        internal static int BatchCountKeys = 256;

        /// <summary>Keys whose rows were taken from memory instead of the store (tests and statistics).</summary>
        internal static long KeysRead;

        /// <summary>The cells of a tracking row (Writer.InsertMessage) that the rollup and the result of a message read, and its rowid.</summary>
        internal sealed class HeldEvent
        {
            public long RowId, TimeMs, RecipientCount, TotalBytes;
            /// <summary>The rank of the event in MessageEventOrder, read once when the row is held.</summary>
            public double Rank;
            public string Server, EventId, Source, InternalId, NetworkId, Sender, Recipients, RecipientStatus, Subject, ClientIp, ClientHost, ServerIp, ServerHost, Connector, SourceContext, Related, Reference, Directionality, CustomData;
        }

        /// <summary>The columns of an SMTP row that the rollup of an SMTP-only identity reads.</summary>
        internal sealed class HeldSmtp { public long RowId, TimeMs; public object EndMs; public string Server, Direction, MailFrom, Rcpts, Status; }

        /// <summary>The rows held for one Message-ID, in the order they were inserted.</summary>
        internal sealed class Key
        {
            public List<HeldEvent> Events;
            public List<HeldSmtp> Smtp;

            static readonly Comparison<HeldEvent> ByTime = MessageEventOrder.Compare;

            static readonly Comparison<HeldSmtp> SmtpByTime = (a, b) => a.TimeMs != b.TimeMs ? (a.TimeMs < b.TimeMs ? -1 : 1) : a.RowId < b.RowId ? -1 : a.RowId > b.RowId ? 1 : 0;

            /// <summary>The events in the order of MessageEventOrder.</summary>
            public List<HeldEvent> OrderedEvents() { if (Events.Count > 1) Events.Sort(ByTime); return Events; }

            /// <summary>The SMTP rows in the order of ORDER BY time_ms,id.</summary>
            public List<HeldSmtp> OrderedSmtp() { if (Smtp.Count > 1) Smtp.Sort(SmtpByTime); return Smtp; }
        }

        readonly int _cap;
        readonly long _capBytes;
        int _rows;
        long _bytes;
        readonly Dictionary<string, Key> _keys = new Dictionary<string, Key>(StringComparer.Ordinal);
        readonly Dictionary<long, int> _eventsByHash = new Dictionary<long, int>(), _smtpByHash = new Dictionary<long, int>();

        public HeldRollupRows(int cap) : this(cap, long.MaxValue) { }

        public HeldRollupRows(int cap, long capBytes) { _cap = cap; _capBytes = capBytes; }

        public int Rows { get { return _rows; } }

        /// <summary>The estimate of the memory the held rows take (text twice its length, and a fixed part per row).</summary>
        public long Bytes { get { return _bytes; } }

        static long Cost(object[] row, int[] cells)
        {
            long bytes = 200;
            foreach (int cell in cells) { var text = row[cell] as string; if (text != null) bytes += 2L * text.Length; }
            return bytes;
        }

        static readonly int[] SmtpTextCells = { 2, 3, 12, 14, 17 };

        public int EventsOf(long hash) { int n; return _eventsByHash.TryGetValue(hash, out n) ? n : 0; }

        public int SmtpOf(long hash) { int n; return _smtpByHash.TryGetValue(hash, out n) ? n : 0; }

        public Key Find(string identity) { Key key; return _keys.TryGetValue(identity, out key) ? key : null; }

        /// <summary>The text is stored and read back unchanged: no NUL (a read stops there), no surrogate (a lone one is replaced when the text is encoded).</summary>
        static bool Plain(object cell)
        {
            if (cell == null) return true;
            var text = cell as string;
            if (text == null) return false;
            return text.AsSpan().IndexOf('\0') < 0 && text.AsSpan().IndexOfAnyInRange('\uD800', '\uDFFF') < 0;
        }

        static readonly int[] EventTextCells = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 26 };

        Key KeyOf(string identity)
        {
            Key key;
            if (!_keys.TryGetValue(identity, out key)) { key = new Key(); _keys.Add(identity, key); }
            return key;
        }

        /// <summary>A tracking row that was inserted (Run() changed a row). False: not held, and its hash then never passes the count test.</summary>
        public bool AddEvent(string identity, long rowId, object[] row)
        {
            if (_rows >= _cap || identity == null || row.Length < 27 || !(row[25] is long) || !(row[0] is long) || !(row[10] is long) || !(row[11] is long)) return false;
            foreach (int cell in EventTextCells) if (!Plain(row[cell])) return false;
            long cost = Cost(row, EventTextCells) + 2L * identity.Length;
            if (_bytes + cost > _capBytes) return false;
            _bytes += cost;
            long hash = (long)row[25];
            var key = KeyOf(identity);
            if (key.Events == null) key.Events = new List<HeldEvent>(4);
            key.Events.Add(new HeldEvent {
                RowId = rowId, TimeMs = (long)row[0], Rank = MessageEventOrder.RankOf((string)row[2]), RecipientCount = (long)row[10], TotalBytes = (long)row[11], Server = (string)row[1], EventId = (string)row[2], Source = (string)row[3], InternalId = (string)row[5],
                NetworkId = (string)row[6], Sender = (string)row[7], Recipients = (string)row[8], RecipientStatus = (string)row[9], Subject = (string)row[12], ClientIp = (string)row[13], ClientHost = (string)row[14], ServerIp = (string)row[15], ServerHost = (string)row[16],
                Connector = (string)row[17], SourceContext = (string)row[18], Related = (string)row[19], Reference = (string)row[20], Directionality = (string)row[21], CustomData = (string)row[26] });
            int n; _eventsByHash.TryGetValue(hash, out n); _eventsByHash[hash] = n + 1;
            _rows++;
            return true;
        }

        /// <summary>An SMTP row that has a Message-ID and was inserted (cells of Writer.InsertSmtp).</summary>
        public bool AddSmtp(string identity, long hash, long rowId, object[] row)
        {
            if (_rows >= _cap || identity == null || !(row[0] is long) || !(row[1] == null || row[1] is long)) return false;
            if (!Plain(row[2]) || !Plain(row[3]) || !Plain(row[12]) || !Plain(row[14]) || !Plain(row[17]) || row[2] == null || row[3] == null) return false;
            long cost = Cost(row, SmtpTextCells) + 2L * identity.Length;
            if (_bytes + cost > _capBytes) return false;
            _bytes += cost;
            var key = KeyOf(identity);
            if (key.Smtp == null) key.Smtp = new List<HeldSmtp>(2);
            key.Smtp.Add(new HeldSmtp { RowId = rowId, TimeMs = (long)row[0], EndMs = row[1], Server = (string)row[2], Direction = (string)row[3], MailFrom = (string)row[12], Rcpts = (string)row[14], Status = (string)row[17] });
            int n; _smtpByHash.TryGetValue(hash, out n); _smtpByHash[hash] = n + 1;
            _rows++;
            return true;
        }

        public void Clear()
        {
            _keys.Clear(); _eventsByHash.Clear(); _smtpByHash.Clear(); _rows = 0; _bytes = 0;
        }

        /// <summary>After a commit: a small set stays for the next commit of the same run (a message seen in both), a large one goes.</summary>
        public void EndBatch() { if (_bytes > CarryBytes) Clear(); }
    }
}
