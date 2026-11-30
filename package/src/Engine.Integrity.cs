// =============================================================================
//  Exchange Log Report - engine, part 2c: the integrity ledger
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  Every run that wrote closes with one signed seal (integrity_seal). A seal carries the facts of the run, the cheap invariants of the tables,
//  the hash of the previous seal and the hash of the whole set of ranges (integrity_range). A range is a block of at most RangeRows new rows of
//  message_event or smtp_transaction, with a SHA-256 over their source columns in id order: only the rows a run added are read at the end of
//  that run, nothing old is read again. The signature is ECDSA P-384 (in-box .NET): whoever writes can sign, whoever reads can verify.
//
//  What the ledger detects: an older file put back, a swapped database, a truncated table, a changed schema, an edited seal or range, and, by
//  the full verification, any change or removal of a sealed mail-flow row made without the signing key. What it does not detect: a change made
//  by a holder of the signing key who signs again, a change of the client-access aggregates that leaves their invariants intact, rows inserted
//  and removed inside one run. Notes only: nothing here refuses to run or changes an exit code.
//
//  Canonical row text: the id, then every source column as a tag and its bytes (NULL, 64-bit integer, double, UTF-8 text, other BLOB). A packed
//  text (Packed) is decoded first, so a copy that repacks the texts keeps every digest. The columns that the tool rewrites after the insert
//  (authentication, client, transcript, msg_hash) are not part of it.
// =============================================================================
using System;
using System.Buffers.Binary;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    /// <summary>The signing key of the ledger: PKCS#8 private key, SubjectPublicKeyInfo public key and the fingerprint (SHA-256 of the public key, lower-case hexadecimal).</summary>
    public sealed class IntegrityKey
    {
        public byte[] Pkcs8;
        public byte[] PublicKey;
        public string KeyId;
    }

    /// <summary>One sentence of the integrity status, with a code the host can act on.</summary>
    public sealed class IntegrityNote
    {
        public string Code;
        public string Text;
        public long Seq;
    }

    /// <summary>What a seal wrote.</summary>
    public sealed class IntegritySealResult
    {
        public long Seq, RunId, NewMessages, NewSmtp, Ranges, RangesRebuilt, Adopted;
        public string Hash, Reason, KeyId;
        public double Seconds;
        public bool KeyChanged;
    }

    /// <summary>The cheap check: the last seal, its signature and its link, the invariants of the tables.</summary>
    public sealed class IntegrityState
    {
        public bool Started, Checked, Valid;
        public long LastSeq, LastRunId, LastTimeMs;
        public string KeyId, Reason, Hash;
        public List<IntegrityNote> Notes = new List<IntegrityNote>();
        public string Summary;
    }

    /// <summary>The full verification: every seal and every range, read again.</summary>
    public sealed class IntegrityVerification
    {
        public bool Valid;
        public long Seals, Ranges, Rows, AdoptedMessages, AdoptedSmtp;
        public double Seconds;
        public bool Cancelled;
        public List<IntegrityNote> Findings = new List<IntegrityNote>();
        public IntegrityState State;
    }

    public static class IntegrityLedger
    {
        public const string Format = "ELR-SEAL-1";
        /// <summary>Rows per range: a retention that cuts a range reads at most this many rows again.</summary>
        public const int RangeRows = 25000;

        public static IntegrityKey NewKey()
        {
            using (var ecdsa = ECDsa.Create(ECCurve.NamedCurves.nistP384))
                return new IntegrityKey { Pkcs8 = ecdsa.ExportPkcs8PrivateKey(), PublicKey = ecdsa.ExportSubjectPublicKeyInfo(), KeyId = KeyIdOf(ecdsa.ExportSubjectPublicKeyInfo()) };
        }

        /// <summary>The key of a PKCS#8 private key (the public part is derived).</summary>
        public static IntegrityKey FromPkcs8(byte[] pkcs8)
        {
            if (pkcs8 == null || pkcs8.Length == 0) throw new ArgumentException("The signing key is empty.");
            using (var ecdsa = ECDsa.Create())
            {
                ecdsa.ImportPkcs8PrivateKey(pkcs8, out _);
                byte[] spki = ecdsa.ExportSubjectPublicKeyInfo();
                return new IntegrityKey { Pkcs8 = (byte[])pkcs8.Clone(), PublicKey = spki, KeyId = KeyIdOf(spki) };
            }
        }

        public static string KeyIdOf(byte[] publicKey) { return Hex(SHA256.HashData(publicKey)); }

        /// <summary>The fingerprint of a public key file: a PEM or the base64 of the SubjectPublicKeyInfo. Null when the text is neither.</summary>
        public static string KeyIdOfText(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) return null;
            try
            {
                var lines = text.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).Select(l => l.Trim()).Where(l => l.Length > 0 && !l.StartsWith("-----", StringComparison.Ordinal));
                byte[] spki = Convert.FromBase64String(string.Concat(lines));
                using (var ecdsa = ECDsa.Create()) { ecdsa.ImportSubjectPublicKeyInfo(spki, out _); }
                return KeyIdOf(spki);
            }
            catch (Exception e) when (e is FormatException || e is CryptographicException) { return null; }
        }

        public static string PublicKeyText(IntegrityKey key)
        {
            return PemEncoding.WriteString("PUBLIC KEY", key.PublicKey).Replace("\r\n", "\n").Replace("\n", "\r\n") + "\r\n";
        }

        internal static string Hex(byte[] bytes) { return Convert.ToHexString(bytes).ToLowerInvariant(); }
    }

    /// <summary>The canonical bytes of the rows of one range, fed into one SHA-256.</summary>
    sealed class IntegrityRowHasher : IDisposable
    {
        readonly IncrementalHash _hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        readonly byte[] _scratch = new byte[16];

        public void Id(long id) { BinaryPrimitives.WriteInt64LittleEndian(_scratch, id); _hash.AppendData(_scratch, 0, 8); }
        public void Null() { _scratch[0] = 0; _hash.AppendData(_scratch, 0, 1); }
        public void Integer(long value) { _scratch[0] = 1; BinaryPrimitives.WriteInt64LittleEndian(_scratch.AsSpan(1), value); _hash.AppendData(_scratch, 0, 9); }
        public void Real(double value) { _scratch[0] = 4; BinaryPrimitives.WriteInt64LittleEndian(_scratch.AsSpan(1), BitConverter.DoubleToInt64Bits(value)); _hash.AppendData(_scratch, 0, 9); }
        public void Text(ReadOnlySpan<byte> utf8) { Bytes(2, utf8); }
        public void Blob(ReadOnlySpan<byte> bytes) { Bytes(3, bytes); }

        void Bytes(byte tag, ReadOnlySpan<byte> data)
        {
            _scratch[0] = tag; BinaryPrimitives.WriteInt32LittleEndian(_scratch.AsSpan(1), data.Length);
            _hash.AppendData(_scratch, 0, 5);
            _hash.AppendData(data);
        }

        /// <summary>The value of a column of the statement, by its storage class.</summary>
        public void Column(SQLitePCL.sqlite3_stmt stmt, int index)
        {
            switch (SQLitePCL.raw.sqlite3_column_type(stmt, index))
            {
                case SQLitePCL.raw.SQLITE_NULL: Null(); break;
                case SQLitePCL.raw.SQLITE_INTEGER: Integer(SQLitePCL.raw.sqlite3_column_int64(stmt, index)); break;
                case SQLitePCL.raw.SQLITE_FLOAT: Real(SQLitePCL.raw.sqlite3_column_double(stmt, index)); break;
                case SQLitePCL.raw.SQLITE_TEXT: Text(SQLitePCL.raw.sqlite3_column_blob(stmt, index)); break;
                default:
                    {
                        var bytes = SQLitePCL.raw.sqlite3_column_blob(stmt, index);
                        if (bytes.Length > 0 && bytes[0] == 1)
                        {
                            object text = Packed.Unpack(bytes.ToArray());
                            if (text is string) { Text(Encoding.UTF8.GetBytes((string)text)); break; }
                        }
                        Blob(bytes);
                        break;
                    }
            }
        }

        public string Finish() { return IntegrityLedger.Hex(_hash.GetHashAndReset()); }
        public void Dispose() { _hash.Dispose(); }
    }

    public sealed partial class Store
    {
        /// <summary>The two tables whose rows are sealed one by one: the mail flow, which the tool only inserts into.</summary>
        internal static readonly string[] SealedTables = { "message_event", "smtp_transaction" };

        // Source columns, time first. Never the columns rewritten after the insert.
        static readonly Dictionary<string, string> SealedColumns = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            { "message_event", "time_ms,server,event_id,source,message_id,internal_id,network_id,sender,recipients,recipient_status,recipient_count,total_bytes,subject,client_ip,client_host,server_ip,server_host,connector,source_context,related_recipient,reference,directionality,message_info,return_path,log_id,custom_data" },
            { "smtp_transaction", "time_ms,end_ms,server,direction,role,connector,session_id,local_ep,remote_ep,helo,tls,auth,mail_from,rcpt_count,rcpts,message_id,internal_id,status,response" }
        };

        // Tables that only get their highest id or day compared (the tool rewrites their rows).
        static readonly string[][] CoarseTables =
        {
            new[] { "access_event", "id" }, new[] { "client_session", "id" }, new[] { "access_usage", "day" }, new[] { "access_client", "day" }, new[] { "access_action", "day" }
        };

        // ------------------------------------------------------------------ the ledger of this run

        /// <summary>Highest id of each sealed table when the run started: what a ledger that starts in this run adopts without vouching for it.</summary>
        readonly Dictionary<string, long> _runStartMax = new Dictionary<string, long>(StringComparer.Ordinal);

        void CaptureRunStart()
        {
            _runStartMax.Clear();
            foreach (string table in SealedTables)
            {
                try { using (var c = Command("SELECT COALESCE(MAX(id),0) FROM " + table + ";")) _runStartMax[table] = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture); }
                catch (SqliteException) { }
            }
        }

        sealed class SealRow
        {
            public long Seq, RunId, TimeMs, SchemaVersion;
            public string Reason, Account, Tool, SchemaHash, Facts, KeyId, Prev, RangesHash, Hash;
            public byte[] Signature;
            public string Payload()
            {
                return IntegrityPayload(Seq, RunId, TimeMs, Reason, Account, Tool, SchemaVersion, SchemaHash, Facts, KeyId, Prev, RangesHash);
            }
        }

        sealed class RangeRow
        {
            public string Table;
            public long From, To, Rows, MinMs, MaxMs, Seal;
            public string Digest;
            public string Line() { return string.Join("|", Table, From.ToString(CultureInfo.InvariantCulture), To.ToString(CultureInfo.InvariantCulture), Rows.ToString(CultureInfo.InvariantCulture), MinMs.ToString(CultureInfo.InvariantCulture), MaxMs.ToString(CultureInfo.InvariantCulture), Digest, Seal.ToString(CultureInfo.InvariantCulture)); }
        }

        static string Clean(string text) { return (text ?? "").Replace('\r', ' ').Replace('\n', ' '); }

        static string IntegrityPayload(long seq, long runId, long timeMs, string reason, string account, string tool, long schema, string schemaHash, string facts, string keyId, string prev, string rangesHash)
        {
            var i = CultureInfo.InvariantCulture;
            return IntegrityLedger.Format + "\nseq=" + seq.ToString(i) + "\nrun=" + runId.ToString(i) + "\ntime=" + timeMs.ToString(i) + "\nreason=" + Clean(reason) +
                "\naccount=" + Clean(account) + "\ntool=" + Clean(tool) + "\nschema=" + schema.ToString(i) + "\nschemahash=" + schemaHash + "\nfacts=" + Clean(facts) +
                "\nkey=" + keyId + "\nprev=" + prev + "\nranges=" + rangesHash;
        }

        const string SealColumns = "seq,run_id,time_ms,reason,account,tool_version,schema_version,schema_hash,facts,key_id,prev_hash,ranges_hash,hash,signature";

        static SealRow ReadSeal(SqliteDataReader r)
        {
            return new SealRow
            {
                Seq = r.GetInt64(0), RunId = r.IsDBNull(1) ? 0 : r.GetInt64(1), TimeMs = r.GetInt64(2), Reason = r.GetString(3), Account = r.IsDBNull(4) ? "" : r.GetString(4),
                Tool = r.IsDBNull(5) ? "" : r.GetString(5), SchemaVersion = r.GetInt64(6), SchemaHash = r.GetString(7), Facts = r.GetString(8), KeyId = r.GetString(9),
                Prev = r.GetString(10), RangesHash = r.GetString(11), Hash = r.GetString(12), Signature = (byte[])r.GetValue(13)
            };
        }

        SealRow LastSeal(SqliteTransaction tx)
        {
            using (var c = Command("SELECT " + SealColumns + " FROM integrity_seal ORDER BY seq DESC LIMIT 1;", tx))
            using (var r = c.ExecuteReader()) return r.Read() ? ReadSeal(r) : null;
        }

        string Meta(string key, SqliteTransaction tx)
        {
            using (var c = Command("SELECT value FROM metadata WHERE key=@k;", tx)) { c.Parameters.AddWithValue("@k", key); return c.ExecuteScalar() as string; }
        }

        List<RangeRow> Ranges(SqliteTransaction tx)
        {
            var list = new List<RangeRow>();
            using (var c = Command("SELECT tbl,from_id,to_id,row_count,min_ms,max_ms,digest,seal FROM integrity_range ORDER BY tbl,from_id;", tx))
            using (var r = c.ExecuteReader())
                while (r.Read()) list.Add(new RangeRow { Table = r.GetString(0), From = r.GetInt64(1), To = r.GetInt64(2), Rows = r.GetInt64(3), MinMs = r.GetInt64(4), MaxMs = r.GetInt64(5), Digest = r.GetString(6), Seal = r.GetInt64(7) });
            return list;
        }

        static string RangesHash(IEnumerable<RangeRow> ranges)
        {
            var text = new StringBuilder();
            foreach (var r in ranges.OrderBy(x => x.Table, StringComparer.Ordinal).ThenBy(x => x.From)) text.Append(r.Line()).Append('\n');
            return IntegrityLedger.Hex(SHA256.HashData(Encoding.UTF8.GetBytes(text.ToString())));
        }

        string SchemaHash(SqliteTransaction tx)
        {
            var text = new StringBuilder();
            using (var c = Command("SELECT type,name,tbl_name,COALESCE(sql,'') FROM sqlite_schema WHERE name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY type,name;", tx))
            using (var r = c.ExecuteReader())
                while (r.Read()) text.Append(r.GetString(0)).Append('|').Append(r.GetString(1)).Append('|').Append(r.GetString(2)).Append('|').Append(r.GetString(3)).Append('\n');
            return IntegrityLedger.Hex(SHA256.HashData(Encoding.UTF8.GetBytes(text.ToString())));
        }

        long Pragma(string name, SqliteTransaction tx)
        {
            using (var c = Command("PRAGMA " + name + ";", tx)) return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
        }

        // ------------------------------------------------------------------ digests

        sealed class RangeScan
        {
            public long Rows, MinMs = long.MaxValue, MaxMs = long.MinValue, LastId;
            public string Digest;
        }

        /// <summary>
        /// Reads the rows of a table with an id in [from, to] in id order and gives them to emit; a block ends after RangeRows rows (the digest of
        /// the block is made by the caller through the hasher it passes). Used by the seal (new rows), the retention (a range read again) and the full verification.
        /// </summary>
        void ScanRows(string table, long fromId, long toId, int blockRows, SqliteTransaction tx, Func<RangeScan, bool> onBlock, CancellationToken cancel)
        {
            string columns = SealedColumns[table];
            int count = columns.Split(',').Length;
            SQLitePCL.sqlite3_stmt stmt;
            int rc = SQLitePCL.raw.sqlite3_prepare_v2(_db.Handle, "SELECT id," + columns + " FROM " + table + " WHERE id>=@a AND id<=@b ORDER BY id;", out stmt);
            if (rc != SQLitePCL.raw.SQLITE_OK) throw new SqliteException("SQLite: " + SQLitePCL.raw.sqlite3_errmsg(_db.Handle).utf8_to_string(), rc);
            using (stmt)
            using (var hasher = new IntegrityRowHasher())
            {
                SQLitePCL.raw.sqlite3_bind_int64(stmt, SQLitePCL.raw.sqlite3_bind_parameter_index(stmt, "@a"), fromId);
                SQLitePCL.raw.sqlite3_bind_int64(stmt, SQLitePCL.raw.sqlite3_bind_parameter_index(stmt, "@b"), toId);
                var scan = new RangeScan();
                bool open = false;
                try
                {
                    while ((rc = SQLitePCL.raw.sqlite3_step(stmt)) == SQLitePCL.raw.SQLITE_ROW)
                    {
                        long id = SQLitePCL.raw.sqlite3_column_int64(stmt, 0);
                        hasher.Id(id);
                        for (int i = 0; i < count; i++) hasher.Column(stmt, i + 1);
                        long time = SQLitePCL.raw.sqlite3_column_int64(stmt, 1);
                        if (!open) { scan = new RangeScan { Rows = 0 }; open = true; }
                        scan.Rows++; scan.LastId = id;
                        if (time < scan.MinMs) scan.MinMs = time;
                        if (time > scan.MaxMs) scan.MaxMs = time;
                        if (blockRows > 0 && scan.Rows >= blockRows)
                        {
                            scan.Digest = hasher.Finish();
                            open = false;
                            if (!onBlock(scan)) return;
                            cancel.ThrowIfCancellationRequested();
                        }
                    }
                    if (rc != SQLitePCL.raw.SQLITE_DONE) throw new SqliteException("SQLite: " + SQLitePCL.raw.sqlite3_errmsg(_db.Handle).utf8_to_string(), rc);
                    if (open) { scan.Digest = hasher.Finish(); onBlock(scan); }
                }
                finally { SQLitePCL.raw.sqlite3_reset(stmt); }
            }
        }

        /// <summary>Digest, row count and time bounds of the rows of one range as they are now (the first block of an unbounded scan).</summary>
        RangeScan ScanRange(string table, long fromId, long toId, SqliteTransaction tx, CancellationToken cancel)
        {
            RangeScan result = null;
            ScanRows(table, fromId, toId, 0, tx, scan => { result = scan; return false; }, cancel);
            return result ?? new RangeScan { Rows = 0, Digest = "", MinMs = 0, MaxMs = 0 };
        }

        string TailDigest(string table, long id, SqliteTransaction tx)
        {
            if (id <= 0) return "";
            var scan = ScanRange(table, id, id, tx, CancellationToken.None);
            return scan.Rows == 1 ? scan.Digest : "";
        }

        // ------------------------------------------------------------------ the facts

        string BuildFacts(Dictionary<string, long> lastIds, Dictionary<string, long> newRows, Dictionary<string, string> tails, Dictionary<string, long> adopted, IDictionary runFacts, string runStatus, SqliteTransaction tx)
        {
            using (var ms = new MemoryStream())
            {
                using (var w = new Utf8JsonWriter(ms))
                {
                    w.WriteStartObject();
                    w.WriteStartObject("run");
                    foreach (string key in new[] { "files", "bytes", "lines", "kept", "noise" })
                        if (runFacts != null && runFacts.Contains(key) && runFacts[key] != null) w.WriteNumber(key, Convert.ToInt64(runFacts[key], CultureInfo.InvariantCulture));
                    if (!string.IsNullOrEmpty(runStatus)) w.WriteString("status", runStatus);
                    w.WriteEndObject();
                    w.WriteStartObject("tables");
                    foreach (string table in SealedTables)
                    {
                        w.WriteStartObject(table);
                        w.WriteNumber("last_id", lastIds[table]);
                        w.WriteNumber("new_rows", newRows[table]);
                        w.WriteString("tail", tails[table]);
                        if (adopted.ContainsKey(table)) w.WriteNumber("adopted_to_id", adopted[table]);
                        w.WriteEndObject();
                    }
                    w.WriteEndObject();
                    w.WriteStartObject("coarse");
                    foreach (var t in CoarseTables)
                    {
                        try
                        {
                            using (var c = Command("SELECT MAX(" + t[1] + ") FROM " + t[0] + ";", tx))
                            {
                                object v = c.ExecuteScalar();
                                if (v == null || v is DBNull) continue;
                                if (t[1] == "id") w.WriteNumber(t[0], Convert.ToInt64(v, CultureInfo.InvariantCulture)); else w.WriteString(t[0], Convert.ToString(v, CultureInfo.InvariantCulture));
                            }
                        }
                        catch (SqliteException) { }
                    }
                    w.WriteEndObject();
                    w.WriteStartObject("pages");
                    w.WriteNumber("page_count", Pragma("page_count", tx));
                    w.WriteNumber("freelist_count", Pragma("freelist_count", tx));
                    w.WriteEndObject();
                    w.WriteEndObject();
                }
                return Encoding.UTF8.GetString(ms.ToArray());
            }
        }

        static long FactNumber(string facts, string table, string name)
        {
            try
            {
                using (var d = JsonDocument.Parse(facts))
                    return d.RootElement.GetProperty("tables").GetProperty(table).GetProperty(name).GetInt64();
            }
            catch (Exception e) when (e is JsonException || e is KeyNotFoundException || e is InvalidOperationException) { return 0; }
        }

        static string FactText(string facts, string table, string name)
        {
            try
            {
                using (var d = JsonDocument.Parse(facts))
                    return d.RootElement.GetProperty("tables").GetProperty(table).GetProperty(name).GetString() ?? "";
            }
            catch (Exception e) when (e is JsonException || e is KeyNotFoundException || e is InvalidOperationException) { return ""; }
        }

        // ------------------------------------------------------------------ the seal

        /// <summary>
        /// Closes a run that wrote: seals the rows it added to message_event and smtp_transaction, brings the ranges the retention cut up to date, and
        /// writes one signed seal, in one transaction. A failure leaves the database as it was; the run goes on unsealed and the next seal says so (reason gap).
        /// </summary>
        public IntegritySealResult Seal(IntegrityKey key, long runId, string account, string toolVersion, IDictionary runFacts)
        {
            if (ReadOnly) throw new InvalidOperationException("A seal needs a writable store.");
            if (key == null) throw new ArgumentNullException(nameof(key));
            var clock = System.Diagnostics.Stopwatch.StartNew();
            if (!HasTable("integrity_seal") || !HasTable("integrity_range")) using (var create = Begin()) { EnsureShape14(create); create.Commit(); }
            var result = new IntegritySealResult { RunId = runId, KeyId = key.KeyId };
            using (var tx = Begin())
            {
                var last = LastSeal(tx);
                long now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                long seq = last == null ? 1 : last.Seq + 1;
                var lastIds = new Dictionary<string, long>(StringComparer.Ordinal);
                var newRows = new Dictionary<string, long>(StringComparer.Ordinal);
                var tails = new Dictionary<string, string>(StringComparer.Ordinal);
                var adopted = new Dictionary<string, long>(StringComparer.Ordinal);
                string schemaHash = SchemaHash(tx);
                string tool = toolVersion ?? "";

                string reason = "collect";
                if (last == null) reason = "genesis";
                else if (!string.Equals(last.KeyId, key.KeyId, StringComparison.Ordinal)) reason = "key-change";
                else if (!string.Equals(last.SchemaHash, schemaHash, StringComparison.Ordinal) || !string.Equals(last.Tool, tool, StringComparison.Ordinal)) reason = "upgrade";
                else if (UnsealedRunBefore(last, runId, tx)) reason = "gap";

                // The public key stays in the database for the verifier, the one the chain used before it too.
                SetMetadata(tx, "integrity_key_" + key.KeyId, Convert.ToBase64String(key.PublicKey), true);
                SetMetadata(tx, "integrity_key", key.KeyId, true);

                var ranges = Ranges(tx);
                var touched = new List<RangeRow>();
                foreach (string table in SealedTables)
                {
                    long previousLast = last == null ? -1 : FactNumber(last.Facts, table, "last_id");
                    long maxId;
                    using (var c = Command("SELECT COALESCE(MAX(id),0) FROM " + table + ";", tx)) maxId = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
                    long from;
                    if (last == null)
                    {
                        // A ledger that starts in this run adopts what the database held when the run started: no scan, and it says so.
                        long start = _runStartMax.ContainsKey(table) ? Math.Min(_runStartMax[table], maxId) : maxId;
                        if (start > 0) adopted[table] = start;
                        from = start + 1;
                        result.Adopted += start;
                    }
                    else from = previousLast + 1;

                    // Ranges that the retention cut (or emptied) since the last seal.
                    long tableMin = 0; bool any;
                    using (var c = Command("SELECT MIN(time_ms) FROM " + table + ";", tx)) { object v = c.ExecuteScalar(); any = v != null && !(v is DBNull); if (any) tableMin = Convert.ToInt64(v, CultureInfo.InvariantCulture); }
                    foreach (var range in ranges.Where(r => r.Table == table).ToList())
                    {
                        if (!any || range.MaxMs < tableMin) { DeleteRange(range, tx); ranges.Remove(range); continue; }
                        if (range.MinMs >= tableMin) continue;
                        var scan = ScanRange(table, range.From, range.To, tx, CancellationToken.None);
                        if (scan.Rows == 0) { DeleteRange(range, tx); ranges.Remove(range); continue; }
                        range.To = scan.LastId; range.Rows = scan.Rows; range.MinMs = scan.MinMs; range.MaxMs = scan.MaxMs; range.Digest = scan.Digest; range.Seal = seq;
                        using (var c = Command("UPDATE integrity_range SET to_id=@t,row_count=@r,min_ms=@mi,max_ms=@ma,digest=@d,seal=@s WHERE tbl=@tb AND from_id=@f;", tx))
                        {
                            c.Parameters.AddWithValue("@t", range.To); c.Parameters.AddWithValue("@r", range.Rows); c.Parameters.AddWithValue("@mi", range.MinMs);
                            c.Parameters.AddWithValue("@ma", range.MaxMs); c.Parameters.AddWithValue("@d", range.Digest); c.Parameters.AddWithValue("@s", range.Seal);
                            c.Parameters.AddWithValue("@tb", table); c.Parameters.AddWithValue("@f", range.From);
                            c.ExecuteNonQuery();
                        }
                        result.RangesRebuilt++;
                    }

                    // The rows this run added.
                    long added = 0, nextFrom = from;
                    if (maxId >= from)
                    {
                        ScanRows(table, from, maxId, IntegrityLedger.RangeRows, tx, scan =>
                        {
                            touched.Add(new RangeRow { Table = table, From = nextFrom, To = scan.LastId, Rows = scan.Rows, MinMs = scan.MinMs, MaxMs = scan.MaxMs, Digest = scan.Digest, Seal = seq });
                            nextFrom = scan.LastId + 1;
                            added += scan.Rows;
                            return true;
                        }, CancellationToken.None);
                    }
                    foreach (var range in touched.Where(t => t.Table == table))
                    {
                        using (var c = Command("INSERT INTO integrity_range(tbl,from_id,to_id,row_count,min_ms,max_ms,digest,seal) VALUES(@tb,@f,@t,@r,@mi,@ma,@d,@s);", tx))
                        {
                            c.Parameters.AddWithValue("@tb", range.Table); c.Parameters.AddWithValue("@f", range.From); c.Parameters.AddWithValue("@t", range.To);
                            c.Parameters.AddWithValue("@r", range.Rows); c.Parameters.AddWithValue("@mi", range.MinMs); c.Parameters.AddWithValue("@ma", range.MaxMs);
                            c.Parameters.AddWithValue("@d", range.Digest); c.Parameters.AddWithValue("@s", range.Seal);
                            c.ExecuteNonQuery();
                        }
                        ranges.Add(range);
                    }
                    newRows[table] = added;
                    long newLast = Math.Max(maxId, 0);
                    // The highest id that exists now: the next run's rows all have a higher one.
                    lastIds[table] = newLast;
                    tails[table] = TailDigest(table, newLast, tx);
                    if (table == "message_event") result.NewMessages = added; else result.NewSmtp = added;
                }
                result.Ranges = ranges.Count;

                string runStatus = null;
                if (runId > 0) using (var c = Command("SELECT status FROM run WHERE id=@i;", tx)) { c.Parameters.AddWithValue("@i", runId); runStatus = c.ExecuteScalar() as string; }
                string facts = BuildFacts(lastIds, newRows, tails, adopted, runFacts, runStatus, tx);
                string rangesHash = RangesHash(ranges);
                string prev = last == null ? "" : last.Hash;
                string payload = IntegrityPayload(seq, runId, now, reason, account, tool, long.Parse(SchemaVersion, CultureInfo.InvariantCulture), schemaHash, facts, key.KeyId, prev, rangesHash);
                byte[] payloadBytes = Encoding.UTF8.GetBytes(payload);
                byte[] signature;
                using (var ecdsa = ECDsa.Create())
                {
                    ecdsa.ImportPkcs8PrivateKey(key.Pkcs8, out _);
                    signature = ecdsa.SignData(payloadBytes, HashAlgorithmName.SHA384);
                }
                string hash = IntegrityLedger.Hex(SHA256.HashData(payloadBytes));
                using (var c = Command("INSERT INTO integrity_seal(" + SealColumns + ") VALUES(@seq,@run,@time,@reason,@account,@tool,@schema,@schemahash,@facts,@key,@prev,@ranges,@hash,@sig);", tx))
                {
                    c.Parameters.AddWithValue("@seq", seq); c.Parameters.AddWithValue("@run", runId > 0 ? (object)runId : DBNull.Value); c.Parameters.AddWithValue("@time", now);
                    c.Parameters.AddWithValue("@reason", reason); c.Parameters.AddWithValue("@account", Clean(account)); c.Parameters.AddWithValue("@tool", Clean(tool));
                    c.Parameters.AddWithValue("@schema", long.Parse(SchemaVersion, CultureInfo.InvariantCulture)); c.Parameters.AddWithValue("@schemahash", schemaHash);
                    c.Parameters.AddWithValue("@facts", Clean(facts)); c.Parameters.AddWithValue("@key", key.KeyId); c.Parameters.AddWithValue("@prev", prev);
                    c.Parameters.AddWithValue("@ranges", rangesHash); c.Parameters.AddWithValue("@hash", hash); c.Parameters.AddWithValue("@sig", signature);
                    c.ExecuteNonQuery();
                }
                // Old seals no range refers to any more go; the last ones stay.
                using (var c = Command("DELETE FROM integrity_seal WHERE seq < COALESCE((SELECT MIN(seal) FROM integrity_range), @seq) AND seq < @keep;", tx))
                {
                    c.Parameters.AddWithValue("@seq", seq); c.Parameters.AddWithValue("@keep", seq - 24);
                    c.ExecuteNonQuery();
                }
                tx.Commit();
                result.Seq = seq; result.Hash = hash; result.Reason = reason; result.KeyChanged = reason == "key-change";
            }
            result.Seconds = clock.Elapsed.TotalSeconds;
            return result;
        }

        void DeleteRange(RangeRow range, SqliteTransaction tx)
        {
            using (var c = Command("DELETE FROM integrity_range WHERE tbl=@t AND from_id=@f;", tx)) { c.Parameters.AddWithValue("@t", range.Table); c.Parameters.AddWithValue("@f", range.From); c.ExecuteNonQuery(); }
        }

        /// <summary>A run that wrote after the last seal's run and before this one, and was never sealed.</summary>
        bool UnsealedRunBefore(SealRow last, long runId, SqliteTransaction tx)
        {
            if (runId <= 0) return false;
            using (var c = Command("SELECT COUNT(*) FROM run WHERE id>@a AND id<@b AND mode IN('Collect','Report') AND status<>'Running';", tx))
            {
                c.Parameters.AddWithValue("@a", last.RunId); c.Parameters.AddWithValue("@b", runId);
                return Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture) > 0;
            }
        }

        // ------------------------------------------------------------------ the check

        static IntegrityNote Note(string code, string text, long seq = 0) { return new IntegrityNote { Code = code, Text = text, Seq = seq }; }

        bool VerifySeal(SealRow seal, SqliteTransaction tx, out string problem)
        {
            problem = null;
            string payload = seal.Payload();
            byte[] bytes = Encoding.UTF8.GetBytes(payload);
            if (!string.Equals(IntegrityLedger.Hex(SHA256.HashData(bytes)), seal.Hash, StringComparison.Ordinal)) { problem = "its content does not match its hash"; return false; }
            string spki = Meta("integrity_key_" + seal.KeyId, tx);
            if (spki == null) { problem = "its public key is not in the database"; return false; }
            try
            {
                using (var ecdsa = ECDsa.Create())
                {
                    ecdsa.ImportSubjectPublicKeyInfo(Convert.FromBase64String(spki), out _);
                    if (!string.Equals(IntegrityLedger.KeyIdOf(Convert.FromBase64String(spki)), seal.KeyId, StringComparison.Ordinal)) { problem = "its public key does not match its fingerprint"; return false; }
                    if (!ecdsa.VerifyData(bytes, seal.Signature, HashAlgorithmName.SHA384)) { problem = "its signature does not verify"; return false; }
                }
            }
            catch (Exception e) when (e is CryptographicException || e is FormatException) { problem = "its public key cannot be read"; return false; }
            return true;
        }

        /// <summary>
        /// The cheap check: the last seal (hash, signature, link to the previous seal, the key), the set of ranges and the invariants of the tables against the
        /// facts of that seal. Milliseconds: nothing is read again. expectedKeyId is the fingerprint of the public key file of the configuration (null: not compared).
        /// </summary>
        public IntegrityState CheckIntegrity(string expectedKeyId)
        {
            var state = new IntegrityState { Checked = true, Valid = true };
            if (!HasTable("integrity_seal") || !HasTable("integrity_range"))
            {
                state.Checked = false; state.Summary = "Integrity: no seal yet. The first collection of this version writes the first one.";
                return state;
            }
            var last = LastSeal(null);
            if (last == null)
            {
                state.Checked = false; state.Summary = "Integrity: no seal yet. The first collection of this version writes the first one.";
                return state;
            }
            state.Started = true; state.LastSeq = last.Seq; state.LastRunId = last.RunId; state.LastTimeMs = last.TimeMs; state.KeyId = last.KeyId; state.Reason = last.Reason; state.Hash = last.Hash;
            string problem;
            if (!VerifySeal(last, null, out problem))
            {
                state.Valid = false;
                state.Notes.Add(Note("SealInvalid", "Integrity: the last seal (" + last.Seq.ToString(CultureInfo.InvariantCulture) + ") is not valid: " + problem + ".", last.Seq));
                state.Summary = state.Notes[0].Text;
                return state;
            }
            if (last.Seq > 1)
            {
                using (var c = Command("SELECT hash FROM integrity_seal WHERE seq=@s;"))
                {
                    c.Parameters.AddWithValue("@s", last.Seq - 1);
                    string before = c.ExecuteScalar() as string;
                    if (before != null && !string.Equals(before, last.Prev, StringComparison.Ordinal))
                    {
                        state.Valid = false;
                        state.Notes.Add(Note("ChainBroken", "Integrity: the seal " + last.Seq.ToString(CultureInfo.InvariantCulture) + " is not linked to the seal before it.", last.Seq));
                    }
                }
            }
            if (!string.IsNullOrEmpty(expectedKeyId) && !string.Equals(expectedKeyId, last.KeyId, StringComparison.OrdinalIgnoreCase))
            {
                state.Valid = false;
                state.Notes.Add(Note("KeyMismatch", "Integrity: the public key of the last seal is not the one in the configuration folder (ExchangeLogReport.seal.pub).", last.Seq));
            }
            long unfinished;
            using (var c = Command("SELECT COALESCE(MAX(id),0) FROM run WHERE id>@r AND status IN('Running','Interrupted','Failed');")) { c.Parameters.AddWithValue("@r", last.RunId); unfinished = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture); }
            var changed = new List<string>();
            if (!string.Equals(RangesHash(Ranges(null)), last.RangesHash, StringComparison.Ordinal)) changed.Add("the ranges of sealed rows");
            if (unfinished == 0)
            {
                string toolNow = Meta("tool_version", null);
                if (string.Equals(toolNow ?? "", last.Tool, StringComparison.Ordinal) && !string.Equals(SchemaHash(null), last.SchemaHash, StringComparison.Ordinal)) changed.Add("the schema");
                foreach (string table in SealedTables)
                {
                    long lastId = FactNumber(last.Facts, table, "last_id");
                    if (lastId <= 0) continue;
                    long maxId;
                    using (var c = Command("SELECT COALESCE(MAX(id),0) FROM " + table + ";")) maxId = Convert.ToInt64(c.ExecuteScalar(), CultureInfo.InvariantCulture);
                    if (maxId < lastId) { changed.Add(table + " (rows removed)"); continue; }
                    string tail = FactText(last.Facts, table, "tail");
                    if (tail.Length > 0 && !string.Equals(TailDigest(table, lastId, null), tail, StringComparison.Ordinal)) changed.Add(table + " (a sealed row)");
                }
                try
                {
                    using (var d = JsonDocument.Parse(last.Facts))
                    {
                        JsonElement coarse;
                        if (d.RootElement.TryGetProperty("coarse", out coarse))
                            foreach (var t in CoarseTables)
                            {
                                JsonElement sealedValue;
                                if (!coarse.TryGetProperty(t[0], out sealedValue)) continue;
                                using (var c = Command("SELECT MAX(" + t[1] + ") FROM " + t[0] + ";"))
                                {
                                    object v = c.ExecuteScalar();
                                    if (t[1] == "id")
                                    {
                                        long now = v == null || v is DBNull ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture);
                                        if (now < sealedValue.GetInt64()) changed.Add(t[0]);
                                    }
                                    else
                                    {
                                        string now = v == null || v is DBNull ? "" : Convert.ToString(v, CultureInfo.InvariantCulture);
                                        if (string.CompareOrdinal(now, sealedValue.GetString()) < 0) changed.Add(t[0]);
                                    }
                                }
                            }
                    }
                }
                catch (Exception e) when (e is JsonException || e is SqliteException || e is InvalidOperationException) { }
            }
            else state.Notes.Add(Note("NotChecked", "Integrity: the tables were not compared with the last seal: run " + unfinished.ToString(CultureInfo.InvariantCulture) + " did not finish. The next collection seals again.", last.Seq));
            if (changed.Count > 0)
            {
                state.Valid = false;
                state.Notes.Add(Note("Changed", "Integrity: the database changed outside the tool since run " + last.RunId.ToString(CultureInfo.InvariantCulture) + " (" + string.Join(", ", changed) + ").", last.Seq));
            }
            if (last.Reason == "key-change")
                state.Notes.Add(Note("ChainRestarted", "Integrity: the chain restarted at run " + last.RunId.ToString(CultureInfo.InvariantCulture) + " (the signing key changed); the seals before it verify with the old public key.", last.Seq));
            state.Summary = state.Valid
                ? "Integrity: sealed through run " + last.RunId.ToString(CultureInfo.InvariantCulture) + ", chain valid."
                : state.Notes.First(n => n.Code != "NotChecked" && n.Code != "ChainRestarted").Text;
            return state;
        }

        // ------------------------------------------------------------------ the full verification

        /// <summary>The full verification of a console: Ctrl+C stops it (the result then says it was cancelled) instead of ending the process.</summary>
        public IntegrityVerification VerifyIntegrityInteractive(string expectedKeyId)
        {
            using (var source = new CancellationTokenSource())
            {
                ConsoleCancelEventHandler handler = (sender, e) => { e.Cancel = true; source.Cancel(); };
                Console.CancelKeyPress += handler;
                try { return VerifyIntegrity(expectedKeyId, null, source.Token); }
                catch (OperationCanceledException) { return new IntegrityVerification { Valid = false, Cancelled = true }; }
                finally { Console.CancelKeyPress -= handler; }
            }
        }

        /// <summary>
        /// Every seal (hash, signature, link, key) and every range (rows read again: count, time bounds, digest), then the cheap check. Read-only,
        /// interruptible. progress receives a line per range.
        /// </summary>
        public IntegrityVerification VerifyIntegrity(string expectedKeyId, Action<string> progress, CancellationToken cancel)
        {
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var result = new IntegrityVerification { Valid = true };
            if (!HasTable("integrity_seal") || !HasTable("integrity_range"))
            {
                result.State = CheckIntegrity(expectedKeyId);
                result.Valid = false;
                result.Findings.Add(Note("NoLedger", "Integrity: this database has no ledger (no seal was ever written)."));
                return result;
            }
            var seals = new List<SealRow>();
            using (var c = Command("SELECT " + SealColumns + " FROM integrity_seal ORDER BY seq;"))
            using (var r = c.ExecuteReader()) while (r.Read()) seals.Add(ReadSeal(r));
            result.Seals = seals.Count;
            if (seals.Count == 0)
            {
                result.State = CheckIntegrity(expectedKeyId);
                result.Valid = false;
                result.Findings.Add(Note("NoLedger", "Integrity: this database has no ledger (no seal was ever written)."));
                return result;
            }
            SealRow previous = null;
            foreach (var seal in seals)
            {
                cancel.ThrowIfCancellationRequested();
                string problem;
                if (!VerifySeal(seal, null, out problem)) { result.Valid = false; result.Findings.Add(Note("SealInvalid", "Integrity: the seal " + seal.Seq.ToString(CultureInfo.InvariantCulture) + " is not valid: " + problem + ".", seal.Seq)); }
                if (previous != null)
                {
                    if (seal.Seq != previous.Seq + 1) { result.Valid = false; result.Findings.Add(Note("ChainGap", "Integrity: the seals between " + previous.Seq.ToString(CultureInfo.InvariantCulture) + " and " + seal.Seq.ToString(CultureInfo.InvariantCulture) + " are missing.", seal.Seq)); }
                    else if (!string.Equals(seal.Prev, previous.Hash, StringComparison.Ordinal)) { result.Valid = false; result.Findings.Add(Note("ChainBroken", "Integrity: the seal " + seal.Seq.ToString(CultureInfo.InvariantCulture) + " is not linked to the seal before it.", seal.Seq)); }
                    if (seal.Reason == "key-change") result.Findings.Add(Note("ChainRestarted", "Integrity: the chain restarted at seal " + seal.Seq.ToString(CultureInfo.InvariantCulture) + " (run " + seal.RunId.ToString(CultureInfo.InvariantCulture) + "): the signing key changed.", seal.Seq));
                }
                else if (seal.Reason == "genesis")
                {
                    result.AdoptedMessages = FactNumber(seal.Facts, "message_event", "adopted_to_id");
                    result.AdoptedSmtp = FactNumber(seal.Facts, "smtp_transaction", "adopted_to_id");
                }
                previous = seal;
            }
            var ranges = Ranges(null);
            result.Ranges = ranges.Count;
            long knownLast = seals.Count == 0 ? 0 : seals[seals.Count - 1].Seq;
            foreach (var range in ranges)
            {
                cancel.ThrowIfCancellationRequested();
                if (range.Seal > knownLast || !seals.Any(s => s.Seq == range.Seal))
                {
                    if (range.Seal > knownLast) { result.Valid = false; result.Findings.Add(Note("RangeSeal", "Integrity: a range of " + range.Table + " (ids " + range.From.ToString(CultureInfo.InvariantCulture) + " to " + range.To.ToString(CultureInfo.InvariantCulture) + ") names a seal that does not exist.", range.Seal)); }
                }
                var scan = ScanRange(range.Table, range.From, range.To, null, cancel);
                result.Rows += scan.Rows;
                if (scan.Rows != range.Rows || !string.Equals(scan.Digest ?? "", range.Digest, StringComparison.Ordinal))
                {
                    result.Valid = false;
                    result.Findings.Add(Note("RangeChanged", "Integrity: rows of " + range.Table + " sealed by seal " + range.Seal.ToString(CultureInfo.InvariantCulture) + " were changed or removed (ids " + range.From.ToString(CultureInfo.InvariantCulture) + " to " + range.To.ToString(CultureInfo.InvariantCulture) +
                        ": " + range.Rows.ToString(CultureInfo.InvariantCulture) + " rows sealed, " + scan.Rows.ToString(CultureInfo.InvariantCulture) + " found).", range.Seal));
                }
                if (progress != null) progress(range.Table + " " + range.From.ToString(CultureInfo.InvariantCulture) + "-" + range.To.ToString(CultureInfo.InvariantCulture));
            }
            result.State = CheckIntegrity(expectedKeyId);
            if (!result.State.Valid) { result.Valid = false; foreach (var n in result.State.Notes) if (n.Code != "NotChecked" && n.Code != "ChainRestarted") result.Findings.Add(n); }
            if (result.AdoptedMessages > 0 || result.AdoptedSmtp > 0)
                result.Findings.Add(Note("Adopted", "Integrity: the rows present when the ledger started (message_event up to id " + result.AdoptedMessages.ToString(CultureInfo.InvariantCulture) + ", smtp_transaction up to id " + result.AdoptedSmtp.ToString(CultureInfo.InvariantCulture) + ") were adopted, not vouched for.", 1));
            result.Seconds = clock.Elapsed.TotalSeconds;
            return result;
        }
    }
}
