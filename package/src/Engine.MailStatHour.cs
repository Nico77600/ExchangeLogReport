// =============================================================================
//  Exchange Log Report - engine, hourly mail statistics (schema 14)
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The two derived tables of the mail statistics and the code that keeps them equal to a recomputation:
//    mail_stat_hour   one row per UTC hour of the last event x server x direction x result family x delivery time class x size class,
//                     counted from the tracked messages of message_rollup (kind 0 with tracking events); queue: mail_stat_dirty
//    smtp_tls_hour    the SMTP transactions that carry a TLS cipher (smtp_transaction.tls_detail) per hour, server, direction, connector,
//                     protocol, cipher and key exchange; queue: smtp_tls_dirty
//  Both are exactly the text of their recomputation (MailStatRecomputeSql, TlsRecomputeSql): the same statements serve the refresh, the full
//  rebuild, the verification of the storage tool and the readers that cannot use the table while its queue is not empty.
//
//  A message belongs to the hour of its last event, as it belongs to a period (the period test of the Messages list is on member_last_ms).
//  A row that moves between hours moves inside [hour of its first event, hour of its last event]: the hours of every queued row are counted again
//  from the rows, never added to and subtracted from. A queued row that no longer exists (retention, a rule recomputation) also counts again the
//  oldest hour; the storage tool proves the table against the rows (its verification) and a difference there rebuilds it.
//
//  The class numbers are the position of the value among the bounds of StatClasses (a value on a bound is in the class that starts there).
//  duration_class and size_class are -1 when the message has no figure: a size that was not logged, or a message the system generated (a
//  report, a journal copy, an approval request: the marks of the result model), which counts as a message and in no distribution.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    public sealed partial class Store
    {
        /// <summary>Codes of mail_stat_hour.direction: the direction of the first tracking event (Incoming) or of the submission (Originating, Outgoing).</summary>
        internal const int StatDirectionUnknown = 0, StatDirectionInbound = 1, StatDirectionOutbound = 2, StatDirectionInternal = 3;

        /// <summary>The marks of the messages the system generates (non-delivery, delay, journal report, approval request): MessageMarks 256 to 2048.</summary>
        const int SystemMessageMarks = 256 | 512 | 1024 | 2048;

        /// <summary>The most rows queued for the hourly statistics that are counted again hour by hour; more are rebuilt in one pass.</summary>
        internal static int MailStatIncrementalRows = 50000;
        /// <summary>The most hours counted again in one refresh; more are rebuilt in one pass.</summary>
        internal static int MailStatIncrementalHours = 240;
        /// <summary>The longest span of one message (hours) whose every hour is counted again; beyond it the last such hours are.</summary>
        const int MailStatSpanHours = 744;

        /// <summary>Tests: the hours counted again by the last refresh, and whether it rebuilt the whole table.</summary>
        internal long LastMailStatHours { get; private set; }
        internal bool LastMailStatRebuilt { get; private set; }

        static string ClassExpression(string value, long[] bounds)
        {
            var text = new StringBuilder("(");
            for (int i = 0; i < bounds.Length; i++)
                text.Append(i == 0 ? "" : "+").Append("(").Append(value).Append(">=").Append(bounds[i].ToString(CultureInfo.InvariantCulture)).Append(")");
            return text.Append(")").ToString();
        }

        /// <summary>The statements that give mail_stat_hour its rows: the columns hour_ms, server, direction, status, duration_class, size_class, n, bytes, duration_ms.</summary>
        internal static string MailStatRecomputeSql(string where, string hint = "")
        {
            string duration = "(r.member_last_ms-r.member_first_ms)", system = "(COALESCE(r.marks,0)&" + SystemMessageMarks.ToString(CultureInfo.InvariantCulture) + ")<>0";
            return "SELECT g.h,MIN(g.s COLLATE BINARY),g.dr,g.fam,g.dc,g.sc,SUM(g.n),SUM(g.b),SUM(g.du) FROM (" +
                "SELECT c.h h,COALESCE(CASE WHEN instr(v.text,' > ')>0 THEN substr(v.text,1,instr(v.text,' > ')-1) ELSE v.text END,'') s," +
                "CASE WHEN d.text LIKE 'Incoming%' THEN 1 WHEN d.text LIKE 'Originating%' OR d.text LIKE 'Outgoing%' THEN 2 ELSE 0 END dr,c.fam fam,c.dc dc,c.sc sc,c.n n,c.b b,c.du du FROM (" +
                "SELECT r.member_last_ms-((r.member_last_ms%3600000+3600000)%3600000) h,r.servers sv,r.direction di,COALESCE(r.family,0) fam," +
                "CASE WHEN " + system + " THEN -1 ELSE " + ClassExpression(duration, StatClasses.DurationMs) + " END dc," +
                "CASE WHEN " + system + " OR r.size_kb IS NULL THEN -1 ELSE " + ClassExpression("r.size_kb", StatClasses.SizeKb) + " END sc," +
                "COUNT(*) n,SUM(CASE WHEN " + system + " THEN 0 ELSE COALESCE(r.size_kb,0)*1024 END) b,SUM(CASE WHEN " + system + " THEN 0 ELSE " + duration + " END) du " +
                "FROM message_rollup r" + hint + " WHERE r.kind=0 AND r.events_count>0" + where + " GROUP BY 1,2,3,4,5,6) c " +
                "LEFT JOIN message_rollup_value v ON v.id=c.sv LEFT JOIN message_rollup_value d ON d.id=c.di) g " +
                "GROUP BY g.h,g.s COLLATE NOCASE,g.dr,g.fam,g.dc,g.sc";
        }

        const string MailStatPeriod = " AND r.member_last_ms>=@a AND r.member_last_ms<@b";

        /// <summary>The rows of the hours of [a, b) (the bounds are whole hours): the statements of the readers that cannot use the table.</summary>
        internal static string MailStatRowsSql { get { return MailStatRecomputeSql(MailStatPeriod, " INDEXED BY ix_rollup_last"); } }

        bool _mailStatReady;

        /// <summary>The tables and the columns the hourly statistics need exist (cached once true: they are never dropped during the life of a store).</summary>
        bool MailStatReady(SqliteTransaction tx)
        {
            if (_mailStatReady) return true;
            if (!TableExists("mail_stat_dirty", tx) || !TableExists("mail_stat_hour", tx) || !HasRollupResultColumns(tx)) return false;
            return _mailStatReady = true;
        }

        long Scalar(SqliteTransaction tx, string sql, params object[] parameters)
        {
            using (var c = Command(sql, tx))
            {
                for (int i = 0; i + 1 < parameters.Length; i += 2) c.Parameters.AddWithValue((string)parameters[i], parameters[i + 1]);
                object value = c.ExecuteScalar();
                return value == null || value is DBNull ? 0 : Convert.ToInt64(value, CultureInfo.InvariantCulture);
            }
        }

        partial void RefreshSchema14Derived(SqliteTransaction tx)
        {
            RefreshMailStat(tx);
            RefreshSmtpTls(tx);
        }

        /// <summary>
        /// Counts the queued rollup rows in mail_stat_hour. The recomputation of an upgrade and a drain that has more chunks to come leave their rows queued
        /// (every chunk would count the same hours again): the last chunk, which finds message_rollup_dirty empty, counts them all.
        /// </summary>
        /// <summary>
        /// The hours of the rollup rows a collection wrote (the hour of the last event of each row before and after the write) and the number of rows it wrote,
        /// kept in memory until the same transaction counts them (RefreshMailStat) instead of one queue row per key.
        /// </summary>
        internal readonly SortedSet<long> StatHours = new SortedSet<long>();
        internal long StatKeys;

        internal void ForgetStatHours() { StatHours.Clear(); StatKeys = 0; }

        /// <summary>
        /// The keys written by a run that started on an empty message_rollup (null: not tracked). A key not in the set has no row yet, so the hour it was counted in
        /// before is not read. The set is dropped above MaxTrackedKeys: the keys then read their old hour as any other run does.
        /// </summary>
        internal HashSet<long> KeysWritten;
        internal static int MaxTrackedKeys = 2000000;

        internal void BeginKeyTracking()
        {
            KeysWritten = Scalar(null, "SELECT EXISTS(SELECT 1 FROM message_rollup);") == 0 ? new HashSet<long>() : null;
        }

        internal void EndKeyTracking() { KeysWritten = null; }

        /// <summary>The key of a row as a 64-bit number (FNV-1a over its kind and identity): two keys with the same number only make the second one read its old hour.</summary>
        internal static long KeyNumber(long kind, string identity)
        {
            unchecked
            {
                ulong h = 14695981039346656037UL ^ (ulong)kind;
                h *= 1099511628211UL;
                foreach (char ch in identity) { h ^= ch; h *= 1099511628211UL; }
                return (long)h;
            }
        }

        void RefreshMailStat(SqliteTransaction tx)
        {
            LastMailStatHours = 0; LastMailStatRebuilt = false;
            if (!MailStatReady(tx)) { ForgetStatHours(); return; }
            long queued = Scalar(tx, "SELECT COUNT(*) FROM (SELECT 1 FROM mail_stat_dirty LIMIT " + (MailStatIncrementalRows + 1).ToString(CultureInfo.InvariantCulture) + ");");
            long written = StatKeys;
            if (queued + written == 0) { RefreshMailDomains(tx, null, false); return; }
            bool more = Scalar(tx, "SELECT EXISTS(SELECT 1 FROM message_rollup_dirty);") != 0;
            // The hours of the queued rows are read from the rows, those of the rows a collection wrote are in memory (StatHours): the hours are counted again whatever
            // the number of rows, and only more than MailStatIncrementalHours of them are counted by a rebuild. A drain with more chunks to come leaves its rows for its last chunk.
            if (more && queued + written > MailStatIncrementalRows) return;
            if (RecomputingInPlace && more) return;
            var hours = new SortedSet<long>(StatHours);
            ForgetStatHours();
            long vanished = 0;
            using (var c = Command("SELECT d.rollup_id,r.member_first_ms,r.member_last_ms,r.kind,r.events_count FROM mail_stat_dirty d LEFT JOIN message_rollup r ON r.id=d.rollup_id;", tx))
            using (var r = c.ExecuteReader())
                while (r.Read())
                {
                    if (!r.IsDBNull(1) && (r.GetInt64(3) == 1 || r.GetInt64(4) <= 0)) { hours.Add(FloorHour(r.GetInt64(1))); hours.Add(FloorHour(r.GetInt64(2))); }
                    if (r.IsDBNull(1) || r.GetInt64(3) != 0 || r.GetInt64(4) <= 0) { vanished++; continue; }
                    long first = FloorHour(r.GetInt64(1)), last = FloorHour(r.GetInt64(2));
                    long start = Math.Max(first, last - (MailStatSpanHours - 1) * HourMs);
                    for (long h = start; h <= last; h += HourMs) hours.Add(h);
                    if (first < start) hours.Add(first);
                    if (hours.Count > MailStatIncrementalHours) break;
                }
            if (hours.Count > MailStatIncrementalHours)
            {
                RebuildMailStat(tx);
                if (queued == 0) RefreshMailDomains(tx, hours, false); else RefreshMailDomains(tx, null, true, true);
                return;
            }
            if (vanished > 0)
            {
                // A row that is gone (its events were purged) was counted in an hour that only the table remembers: the oldest one is the hour retention cuts.
                using (var c = Command("SELECT MIN(hour_ms) FROM mail_stat_hour;", tx))
                {
                    object oldest = c.ExecuteScalar();
                    if (oldest != null && !(oldest is DBNull)) hours.Add(Convert.ToInt64(oldest, CultureInfo.InvariantCulture));
                }
            }
            Exec(tx, "DELETE FROM mail_stat_dirty;");
            foreach (long hour in hours) RecomputeMailStatHour(tx, hour);
            LastMailStatHours = hours.Count;
            RefreshMailDomains(tx, hours, false);
        }

        void RecomputeMailStatHour(SqliteTransaction tx, long hour)
        {
            using (var c = Command("DELETE FROM mail_stat_hour WHERE hour_ms=@a;", tx)) { c.Parameters.AddWithValue("@a", hour); c.ExecuteNonQuery(); }
            // The range of one hour of the index on the last event, whatever the statistics of ANALYZE say (the planner would otherwise read every message row).
            using (var c = Command("INSERT INTO mail_stat_hour " + MailStatRecomputeSql(MailStatPeriod, " INDEXED BY ix_rollup_last") + " ORDER BY 1,2,3,4,5,6;", tx))
            {
                c.Parameters.AddWithValue("@a", hour); c.Parameters.AddWithValue("@b", hour + HourMs);
                c.ExecuteNonQuery();
            }
        }

        /// <summary>Every hour from the rows, and an empty queue: the first fill after an upgrade, the repair of a table that differs.</summary>
        internal void RebuildMailStat(SqliteTransaction tx)
        {
            Exec(tx, "DELETE FROM mail_stat_hour; DELETE FROM mail_stat_dirty;");
            Exec(tx, "INSERT INTO mail_stat_hour " + MailStatRecomputeSql("") + " ORDER BY 1,2,3,4,5,6;");
            LastMailStatRebuilt = true;
        }

        // ------------------------------------------------------------------ TLS cipher per hour

        /// <summary>The statements that give smtp_tls_hour its rows (columns hour_ms, server, direction, connector, tls, cipher, kex, n) for the transactions of [@a, @b).</summary>
        internal static string TlsRecomputeSql(string where)
        {
            string cipher = "COALESCE(substr(e.tls_detail,8,CASE WHEN instr(e.tls_detail,';')>8 THEN instr(e.tls_detail,';')-8 ELSE 120 END),'')";
            const string afterKex = "substr(e.tls_detail,instr(e.tls_detail,'kex=')+4)";
            string kex = "CASE WHEN instr(e.tls_detail,'kex=')>0 THEN substr(" + afterKex + ",1,CASE WHEN instr(" + afterKex + ",';')>0 THEN instr(" + afterKex + ",';')-1 ELSE 120 END) ELSE '' END";
            return "SELECT e.time_ms-((e.time_ms%3600000+3600000)%3600000) h,MIN(e.server COLLATE BINARY) s,e.direction dr,MIN(COALESCE(e.connector,'') COLLATE BINARY) cn,COALESCE(e.tls,'') tl," + cipher + " ci," + kex + " kx,COUNT(*) n " +
                "FROM smtp_transaction e WHERE e.tls_detail IS NOT NULL" + where + " GROUP BY 1,e.server COLLATE NOCASE,e.direction,COALESCE(e.connector,'') COLLATE NOCASE,COALESCE(e.tls,''),ci,kx";
        }

        const string TlsPeriod = " AND e.time_ms>=@a AND e.time_ms<@b";
        internal static string TlsRowsSql { get { return TlsRecomputeSql(TlsPeriod); } }

        bool _tlsReady;

        /// <summary>Queues the hours of SMTP transactions whose cipher was written or changed (the collector, whose apply connection runs without triggers).</summary>
        internal void QueueSmtpTls(SqliteTransaction tx, IEnumerable<(long, string)> keys)
        {
            using (var c = Command("INSERT OR IGNORE INTO smtp_tls_dirty VALUES(@h,@s);", tx))
            {
                var h = c.Parameters.Add("@h", SqliteType.Integer); var s = c.Parameters.Add("@s", SqliteType.Text);
                foreach (var key in keys) { h.Value = key.Item1; s.Value = key.Item2; c.ExecuteNonQuery(); }
            }
        }

        /// <summary>Counts again the hours and servers queued in smtp_tls_dirty, and the oldest hour of the table (the hour retention cuts).</summary>
        void RefreshSmtpTls(SqliteTransaction tx)
        {
            if (!_tlsReady)
            {
                if (!TableExists("smtp_tls_dirty", tx) || !TableExists("smtp_tls_hour", tx) || !HasSmtpTlsDetail(tx)) return;
                _tlsReady = true;
            }
            var keys = new List<(long, string)>();
            using (var c = Command("SELECT hour_ms,server FROM smtp_tls_dirty;", tx))
            using (var r = c.ExecuteReader()) while (r.Read()) keys.Add((r.GetInt64(0), r.GetString(1)));
            long oldest = 0;
            using (var c = Command("SELECT MIN(hour_ms) FROM smtp_tls_hour;", tx))
            {
                object value = c.ExecuteScalar();
                if (value != null && !(value is DBNull)) oldest = Convert.ToInt64(value, CultureInfo.InvariantCulture);
            }
            if (keys.Count == 0 && oldest == 0) return;
            var buckets = new SortedSet<(long, string)>(keys.Select(k => (FloorHour(k.Item1), k.Item2.ToUpperInvariant())));
            Exec(tx, "DELETE FROM smtp_tls_dirty;");
            foreach (var key in buckets) RecomputeTlsBucket(tx, key.Item1, key.Item2);
            if (oldest != 0) RecomputeTlsHourIfDifferent(tx, oldest);
        }

        bool HasSmtpTlsDetail(SqliteTransaction tx)
        {
            using (var c = Command("SELECT COUNT(*) FROM pragma_table_info('smtp_transaction') WHERE name='tls_detail';", tx))
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) == 1;
        }

        void RecomputeTlsBucket(SqliteTransaction tx, long hour, string server)
        {
            using (var c = Command("DELETE FROM smtp_tls_hour WHERE hour_ms=@a AND server=@s COLLATE NOCASE;", tx))
            { c.Parameters.AddWithValue("@a", hour); c.Parameters.AddWithValue("@s", server); c.ExecuteNonQuery(); }
            using (var c = Command("INSERT INTO smtp_tls_hour " + TlsRecomputeSql(TlsPeriod + " AND e.server=@s COLLATE NOCASE") + ";", tx))
            {
                c.Parameters.AddWithValue("@a", hour); c.Parameters.AddWithValue("@b", hour + HourMs); c.Parameters.AddWithValue("@s", server);
                c.ExecuteNonQuery();
            }
        }

        void RecomputeTlsHourIfDifferent(SqliteTransaction tx, long hour)
        {
            long stored = Scalar(tx, "SELECT COALESCE(SUM(n),0) FROM smtp_tls_hour WHERE hour_ms=@a;", "@a", hour);
            long rows = Scalar(tx, "SELECT COUNT(*) FROM smtp_transaction e WHERE e.tls_detail IS NOT NULL AND e.time_ms>=@a AND e.time_ms<@b;", "@a", hour, "@b", hour + HourMs);
            if (stored == rows) return;
            Exec(tx, "DELETE FROM smtp_tls_hour WHERE hour_ms=" + hour.ToString(CultureInfo.InvariantCulture) + ";");
            using (var c = Command("INSERT INTO smtp_tls_hour " + TlsRowsSql + ";", tx))
            {
                c.Parameters.AddWithValue("@a", hour); c.Parameters.AddWithValue("@b", hour + HourMs);
                c.ExecuteNonQuery();
            }
        }


        // ------------------------------------------------------------------ domains per hour

        /// <summary>metadata: the hour from which mail_domain_hour holds every hour (the hours before it are filled, newest first, a little at each collection).</summary>
        internal const string DomainFromKey = "mail_domain_from_ms";

        /// <summary>The longest a collection spends filling hours of mail_domain_hour that are not filled yet (an upgrade fills them all).</summary>
        internal static int MailDomainBackfillMs = 250;

        long DomainFrom(SqliteTransaction tx)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key=@k;", tx))
            {
                c.Parameters.AddWithValue("@k", DomainFromKey);
                long v;
                return long.TryParse(Convert.ToString(c.ExecuteScalar(), CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out v) ? v : -1;
            }
        }

        /// <summary>
        /// Keeps mail_domain_hour equal to a recomputation: the given hours (at and after the hour from which the table is filled) are counted again from the rows,
        /// then the hours before it are filled, newest first, within the time a collection may spend (an upgrade fills all of them). reset empties the table first.
        /// </summary>
        void RefreshMailDomains(SqliteTransaction tx, IEnumerable<long> hours, bool reset, bool complete = false)
        {
            if (!TableExists("mail_domain_hour", tx)) return;
            if (reset)
            {
                Exec(tx, "DELETE FROM mail_domain_hour; DELETE FROM metadata WHERE key='" + DomainFromKey + "';");
            }
            long from = DomainFrom(tx);
            if (from < 0)
            {
                object last = null;
                using (var c = Command("SELECT member_last_ms FROM message_rollup INDEXED BY ix_rollup_last ORDER BY member_last_ms DESC LIMIT 1;", tx)) last = c.ExecuteScalar();
                if (last == null || last is DBNull) return;
                from = FloorHour(Convert.ToInt64(last, CultureInfo.InvariantCulture)) + HourMs;
                SetMetadata(tx, DomainFromKey, from.ToString(CultureInfo.InvariantCulture), true);
            }
            if (hours != null) foreach (long hour in hours) if (hour >= from) RecomputeMailDomainHour(tx, hour);
            object first = null;
            using (var c = Command("SELECT member_last_ms FROM message_rollup INDEXED BY ix_rollup_last ORDER BY member_last_ms LIMIT 1;", tx)) first = c.ExecuteScalar();
            if (first == null || first is DBNull) return;
            long oldest = FloorHour(Convert.ToInt64(first, CultureInfo.InvariantCulture));
            if (from <= oldest) return;
            var watch = System.Diagnostics.Stopwatch.StartNew();
            bool everything = RecomputingInPlace || complete;
            while (from > oldest && (everything || watch.ElapsedMilliseconds < MailDomainBackfillMs))
            {
                from -= HourMs;
                RecomputeMailDomainHour(tx, from);
            }
            SetMetadata(tx, DomainFromKey, from.ToString(CultureInfo.InvariantCulture), true);
        }

        /// <summary>
        /// Fills every hour of mail_domain_hour that is not filled yet, newest first, in transactions of their own of at most a few seconds (a first import, a
        /// deferred drain or any run that counted its rows by a rebuild leaves the hours before the newest to this call).
        /// </summary>
        internal void CompleteMailDomains()
        {
            while (true)
            {
                bool more;
                using (var tx = Begin())
                {
                    more = BackfillMailDomains(tx, MailDomainStepMs);
                    tx.Commit();
                }
                if (!more) return;
            }
        }

        internal static int MailDomainStepMs = 4000;

        bool BackfillMailDomains(SqliteTransaction tx, int budgetMs)
        {
            if (!TableExists("mail_domain_hour", tx)) return false;
            long from = DomainFrom(tx);
            if (from < 0) { RefreshMailDomains(tx, null, false); from = DomainFrom(tx); if (from < 0) return false; }
            object first = null;
            using (var c = Command("SELECT member_last_ms FROM message_rollup INDEXED BY ix_rollup_last ORDER BY member_last_ms LIMIT 1;", tx)) first = c.ExecuteScalar();
            if (first == null || first is DBNull) return false;
            long oldest = FloorHour(Convert.ToInt64(first, CultureInfo.InvariantCulture));
            var watch = System.Diagnostics.Stopwatch.StartNew();
            while (from > oldest && watch.ElapsedMilliseconds < budgetMs)
            {
                from -= HourMs;
                RecomputeMailDomainHour(tx, from);
            }
            SetMetadata(tx, DomainFromKey, from.ToString(CultureInfo.InvariantCulture), true);
            return from > oldest;
        }

        /// <summary>The rows of mail_domain_hour of one hour, counted from the rollup rows whose last event is in it (the scan of the domains of a period, hour by hour).</summary>
        void RecomputeMailDomainHour(SqliteTransaction tx, long hour)
        {
            var counts = new Dictionary<string, MailDomains.Count>(StringComparer.Ordinal);
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var memo = new Dictionary<string, string>(StringComparer.Ordinal);
            using (var c = Command("SELECT r.kind,r.sender,r.recipients,COALESCE(r.size_kb,0),d.text FROM message_rollup r INDEXED BY ix_rollup_last LEFT JOIN message_rollup_value d ON d.id=r.direction " +
                "WHERE r.member_last_ms>=@a AND r.member_last_ms<@b AND ((r.kind=0 AND r.events_count>0) OR r.kind=1);", tx))
            {
                c.Parameters.AddWithValue("@a", hour); c.Parameters.AddWithValue("@b", hour + HourMs);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        bool refused = r.GetInt64(0) == 1;
                        long size = r.GetInt64(3) * 1024;
                        int direction = r.IsDBNull(4) ? MailDomains.NoDirection : MailDomains.DirectionCode(Packed.Text(r.GetValue(4)) ?? "");
                        string sender = r.IsDBNull(1) ? null : Packed.Text(r.GetValue(1));
                        string sd = MailDomains.DomainOf(sender, memo);
                        if (sd == null) { if (!refused) MailDomains.Note(counts, direction, 2, "", false, 0, 1); }
                        else MailDomains.Note(counts, direction, 0, sd, refused, size, 1);
                        seen.Clear();
                        foreach (string rcpt in MailDomains.RecipientList(r.IsDBNull(2) ? null : Packed.Text(r.GetValue(2))))
                        {
                            string rd = MailDomains.DomainOf(rcpt, memo);
                            if (rd == null) continue;
                            if (seen.Add(rd)) MailDomains.Note(counts, direction, 1, rd, refused, size, 1);
                        }
                    }
            }
            using (var c = Command("DELETE FROM mail_domain_hour WHERE hour_ms=@a;", tx)) { c.Parameters.AddWithValue("@a", hour); c.ExecuteNonQuery(); }
            if (counts.Count == 0) return;
            using (var c = Command("INSERT INTO mail_domain_hour(hour_ms,direction,side,domain,messages,bytes,refused) VALUES(@h,@d,@s,@n,@m,@b,@f);", tx))
            {
                var h = c.Parameters.Add("@h", SqliteType.Integer); var d = c.Parameters.Add("@d", SqliteType.Integer); var s = c.Parameters.Add("@s", SqliteType.Integer);
                var n = c.Parameters.Add("@n", SqliteType.Text); var m = c.Parameters.Add("@m", SqliteType.Integer); var b = c.Parameters.Add("@b", SqliteType.Integer); var f = c.Parameters.Add("@f", SqliteType.Integer);
                c.Prepare();
                h.Value = hour;
                foreach (var kv in counts)
                {
                    var key = MailDomains.SplitKey(kv.Key);
                    d.Value = key.Item1; s.Value = key.Item2; n.Value = key.Item3;
                    m.Value = kv.Value.Messages; b.Value = kv.Value.Bytes; f.Value = kv.Value.Refused;
                    c.ExecuteNonQuery();
                }
            }
        }
    }

    /// <summary>What the domains of the mail statistics are made of: shared by the statements that keep mail_domain_hour and by the scan that reads the rows of a period.</summary>
    internal static class MailDomains
    {
        internal const int NoDirection = -3;

        /// <summary>The direction of a rollup row as the statistics select it: Inbound or Outbound, else a code no selection matches.</summary>
        internal static int DirectionCode(string text)
        {
            if (text.StartsWith("Incoming", StringComparison.OrdinalIgnoreCase)) return Store.StatDirectionInbound;
            if (text.StartsWith("Originating", StringComparison.OrdinalIgnoreCase) || text.StartsWith("Outgoing", StringComparison.OrdinalIgnoreCase)) return Store.StatDirectionOutbound;
            return -2;
        }

        /// <summary>A domain in its ASCII (punycode) form, so that the two spellings of an international domain count as one.</summary>
        internal static string Normalise(string domain)
        {
            foreach (char ch in domain)
                if (ch > 127)
                {
                    try { return new System.Globalization.IdnMapping().GetAscii(domain); } catch (ArgumentException) { return domain; }
                }
            return domain;
        }

        /// <summary>The normalised domain of an address (null: none), remembered for the addresses that repeat.</summary>
        internal static string DomainOf(string address, Dictionary<string, string> memo)
        {
            if (address == null) return null;
            string known;
            if (memo.TryGetValue(address, out known)) return known;
            string domain = MailFlowRules.DomainOf(address);
            if (domain != null) domain = Normalise(domain);
            if (memo.Count >= 100000) memo.Clear();
            memo[address] = domain;
            return domain;
        }

        /// <summary>The addresses of the JSON array that message_rollup keeps in recipients (a text that is not an array gives none).</summary>
        internal static IEnumerable<string> RecipientList(string json)
        {
            if (string.IsNullOrEmpty(json) || json[0] != '[') yield break;
            int i = 1;
            while (i < json.Length)
            {
                int open = json.IndexOf('"', i);
                if (open < 0) yield break;
                int j = open + 1;
                int close = json.IndexOf('"', j);
                int slash = json.IndexOf('\\', j, (close < 0 ? json.Length : close) - j);
                if (slash < 0)
                {
                    if (close < 0) { yield return json.Substring(j); yield break; }
                    yield return json.Substring(j, close - j);
                    i = close + 1;
                    continue;
                }
                var sb = new StringBuilder();
                i = j;
                while (i < json.Length && json[i] != '"')
                {
                    if (json[i] == '\\' && i + 1 < json.Length)
                    {
                        char e = json[i + 1];
                        if (e == 'u' && i + 5 < json.Length) { int code; if (int.TryParse(json.Substring(i + 2, 4), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out code)) sb.Append((char)code); i += 6; continue; }
                        sb.Append(e == 'n' ? '\n' : e == 't' ? '\t' : e == 'r' ? '\r' : e); i += 2; continue;
                    }
                    sb.Append(json[i]); i++;
                }
                i++;
                yield return sb.ToString();
            }
        }

        // The key of a count: direction, side (0 sender, 1 recipient, 2 messages without a sender domain), domain.
        static string KeyOf(int direction, int side, string domain) { return direction.ToString(CultureInfo.InvariantCulture) + "\u0001" + side.ToString(CultureInfo.InvariantCulture) + "\u0001" + domain; }

        internal static Tuple<int, int, string> SplitKey(string key)
        {
            int a = key.IndexOf('\u0001'), b = key.IndexOf('\u0001', a + 1);
            return Tuple.Create(int.Parse(key.Substring(0, a), CultureInfo.InvariantCulture), int.Parse(key.Substring(a + 1, b - a - 1), CultureInfo.InvariantCulture), key.Substring(b + 1));
        }

        internal sealed class Count { public long Messages, Bytes, Refused; }

        internal static void Note(Dictionary<string, Count> counts, int direction, int side, string domain, bool refused, long size, long add)
        {
            string key = KeyOf(direction, side, domain);
            Count c;
            if (!counts.TryGetValue(key, out c)) { c = new Count(); counts[key] = c; }
            if (refused) c.Refused += add; else { c.Messages += add; c.Bytes += size; }
        }
    }
}
