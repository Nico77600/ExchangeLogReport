// =============================================================================
//  Exchange Log Report - budgeted report rows and per-dataset scratch tables
//  Author: Nicolas Fabert
// =============================================================================
using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.ExceptionServices;
using System.Text;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    internal sealed class ReportErrors
    {
        readonly List<Exception> _errors = new List<Exception>();
        public int Count { get { return _errors.Count; } }
        public void Add(Exception error) { _errors.Add(error); }
        // Cleanup is attempted completely; no failure is replaced or swallowed.
        public void Run(Action action)
        {
            try { action(); }
            catch (Exception error) { _errors.Add(error); }
        }
        public void ThrowIfAny()
        {
            if (_errors.Count == 1) ExceptionDispatchInfo.Capture(_errors[0]).Throw();
            if (_errors.Count > 1) throw new AggregateException("Report operation and cleanup failed.", _errors);
        }
    }

    // A scanner or an indexer may keep a file or a folder that this tool has just written open for a moment, and its rename or its removal
    // then fails with an access or a sharing error. A step on the work files of the tool is run again after a short wait, at most seven
    // times and about 1.6 s in all. The step makes its own checks each time, any other error is raised at once, and the error of the last
    // attempt is raised as it is.
    internal static class WorkFiles
    {
        static readonly int[] DelaysMs = { 25, 50, 100, 200, 400, 400, 400 };

        internal static bool IsHeldByAnother(Exception e)
        {
            if (!(e is IOException) && !(e is UnauthorizedAccessException)) return false;
            return e.HResult == unchecked((int)0x80070005) || e.HResult == unchecked((int)0x80070020);
        }

        internal static void Retry(Action step)
        {
            for (int attempt = 0; ; attempt++)
            {
                try { step(); return; }
                catch (Exception e) when (attempt < DelaysMs.Length && IsHeldByAnother(e)) { System.Threading.Thread.Sleep(DelaysMs[attempt]); }
            }
        }
    }

    internal static class ReportMemory
    {
        public static long Bytes(object value)
        {
            if (value == null) return 8;
            var s = value as string; if (s != null) return 32L + s.Length * 2L;
            if (value is long || value is TranscriptRef) return 32;
            var strings = value as string[];
            if (strings != null)
            {
                long total = 32;
                for (int i = 0; i < strings.Length; i++) total += strings[i] == null ? 8 : 32L + strings[i].Length * 2L;
                return total;
            }
            var array = value as object[];
            if (array != null)
            {
                long total = 32;
                for (int i = 0; i < array.Length; i++) total += Bytes(array[i]);
                return total;
            }
            var list = value as List<object[]>;
            if (list != null)
            {
                long total = 32;
                for (int i = 0; i < list.Count; i++) total += Bytes(list[i]);
                return total;
            }
            var rows = value as IEnumerable<object[]>; if (rows != null) return 32L + rows.Sum(x => Bytes(x));
            return 32;
        }
    }

    internal sealed class TranscriptRef
    {
        public readonly long Id;
        public TranscriptRef(long id) { Id = id; }
    }

    internal sealed class StoredReportRow
    {
        public object[] Values;
        public long Sort, Group;
        public int Ordinal, Priority;
    }

    internal sealed class ExactMessageCounts : IDisposable
    {
        readonly ReportScratch _scratch;
        readonly string _server;
        readonly SqliteCommand _addServer;
        readonly SqliteParameter _serverParameter, _identityParameter;
        // Server names compare case-insensitively and keep the first spelling; identities stay exact (ordinal) strings.
        readonly Dictionary<string, int> _ids = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        readonly List<string> _names = new List<string>();
        readonly Dictionary<int, HashSet<string>> _current = new Dictionary<int, HashSet<string>>();
        readonly List<long[]> _hours = new List<long[]>();
        long _hour = long.MinValue;

        public ExactMessageCounts(ReportScratch scratch)
        {
            _scratch = scratch;
            _server = "message_server_" + scratch.NewId().ToString(System.Globalization.CultureInfo.InvariantCulture);
            // The server is an integer id, so the primary key needs no managed collation callback.
            using (var c = scratch.Command("CREATE TABLE " + _server +
                "(server_id INTEGER, identity TEXT COLLATE BINARY, PRIMARY KEY(server_id,identity)) WITHOUT ROWID;"))
                c.ExecuteNonQuery();
            _addServer = scratch.Own(scratch.Command("INSERT OR IGNORE INTO " + _server + " VALUES(@s,@i);"));
            _serverParameter = _addServer.Parameters.Add("@s", SqliteType.Integer); _identityParameter = _addServer.Parameters.Add("@i", SqliteType.Text);
            _addServer.Prepare();
        }

        // Rows arrive in time order: only the current hour is held in memory, then its distinct identities are flushed.
        public void Add(string server, long hour, string identity)
        {
            if (hour != _hour)
            {
                if (hour < _hour) throw new InvalidDataException("Message events must be read in time order.");
                Flush();
                _hour = hour;
            }
            int id;
            if (!_ids.TryGetValue(server, out id)) { id = _names.Count; _ids[server] = id; _names.Add(server); }
            HashSet<string> set;
            if (!_current.TryGetValue(id, out set)) _current[id] = set = new HashSet<string>(StringComparer.Ordinal);
            set.Add(identity);
        }

        void Flush()
        {
            foreach (var kv in _current)
            {
                if (kv.Value.Count == 0) continue;
                _hours.Add(new[] { kv.Key, _hour, kv.Value.Count });
                // Sorted identities keep the scratch index inserts local.
                var sorted = new string[kv.Value.Count];
                kv.Value.CopyTo(sorted);
                Array.Sort(sorted, StringComparer.Ordinal);
                _serverParameter.Value = kv.Key;
                foreach (var identity in sorted)
                {
                    _identityParameter.Value = identity;
                    _addServer.ExecuteNonQuery();
                }
                kv.Value.Clear();
            }
        }

        public void Read(Action<string, long> server, Action<string, long, long> hour)
        {
            Flush();
            _hour = long.MaxValue;
            var totals = new Dictionary<int, long>();
            using (var c = _scratch.Command("SELECT server_id,COUNT(*) FROM " + _server + " GROUP BY server_id;"))
            using (var r = c.ExecuteReader()) while (r.Read()) totals[r.GetInt32(0)] = r.GetInt64(1);
            foreach (var id in totals.Keys.OrderBy(x => _names[x], StringComparer.OrdinalIgnoreCase)) server(_names[id], totals[id]);
            foreach (var h in _hours.OrderBy(x => _names[(int)x[0]], StringComparer.OrdinalIgnoreCase).ThenBy(x => x[1])) hour(_names[(int)h[0]], h[1], h[2]);
        }

        public void Dispose()
        {
            _addServer.Dispose();
            _scratch.Forget(_addServer);
            using (var c = _scratch.Command("DROP TABLE " + _server + ";")) c.ExecuteNonQuery();
        }
    }

    internal sealed class ReportScratch : IDisposable
    {
        sealed class DiskTable
        {
            public string Name;
            public SqliteCommand Insert;
            public SqliteParameter Ordinal, Sort, Group, Priority, Data;
            public bool Indexed;
        }

        readonly string _path;
        MemoryStream _rowBuffer;
        BinaryWriter _rowWriter;
        SqliteConnection _db;
        SqliteTransaction _transaction;
        int _nextDataset;
        readonly Dictionary<int, DiskTable> _tables = new Dictionary<int, DiskTable>();
        readonly List<ReportRows> _datasets = new List<ReportRows>();
        readonly List<SqliteCommand> _auxiliary = new List<SqliteCommand>();
        readonly long _retainedLimit;
        readonly int _cacheKb;
        long _retained, _working;
        public long PeakBufferBytes { get; private set; }
        public long SpilledRows { get; private set; }
        public long StagedRows { get; private set; }
        public long PeakFileBytes { get; private set; }
        /// <summary>The work file of the report.</summary>
        public string WorkFile { get { return _path; } }
        /// <summary>Why the work file could not be deleted because another program held it; null when it was deleted.</summary>
        public Exception Leftover { get; private set; }
        public readonly List<Exception> WorkerFailures = new List<Exception>();

        // The work file of a report is written to Report.ScratchFolder when it is set, else to the report folder (on the
        // volume chosen for the reports). The file is opened through an extended path, so the 260-character limit does not
        // apply; what remains is the SQLite Windows VFS bound of 1040 UTF-8 bytes for the full name (prefix included), of
        // which 8 bytes are kept for the journal suffixes. A folder beyond it stops the report with a message that says to
        // set Report.ScratchFolder to a shorter local path.
        internal const int MaxScratchPathBytes = 1040 - 8;
        const long MinFreeBytes = 256L * 1048576;

        /// <summary>The folder for the work file: Report.ScratchFolder when set, else the report folder; checked to be short enough
        /// and to have room. freeBytes is the free space of its drive (-1 when it cannot be read).</summary>
        internal static string Folder(string configured, string outputFolder, out long freeBytes)
        {
            string folder;
            bool own = !string.IsNullOrWhiteSpace(configured);
            freeBytes = -1;
            try { folder = Path.GetFullPath(own ? configured.Trim() : outputFolder); }
            catch (Exception error)
            {
                throw new IOException((own ? "Report.ScratchFolder is not a valid path: " + configured : "The report folder is not a valid path: " + outputFolder) + " (" + error.Message + ")", error);
            }
            folder = folder.TrimEnd('\\', '/');
            // ".report-" + 32 hex digits + ".tmp" + the journal suffixes SQLite may add.
            int nameBytes = System.Text.Encoding.UTF8.GetByteCount(Store.SqlitePath(folder)) + 1 + 64;
            if (nameBytes > MaxScratchPathBytes)
                throw new IOException((own ? "The report work folder " : "The report folder ") + folder + " is too long for the SQLite library to hold the report work file ("
                    + nameBytes + " bytes with the file name, the limit is " + MaxScratchPathBytes + "): set Report.ScratchFolder to a shorter local path such as C:\\Temp.");
            try { Directory.CreateDirectory(folder); }
            catch (Exception error) { throw new IOException("The report work folder " + folder + " cannot be created: " + error.Message + " Set Report.ScratchFolder to a local folder you can write to.", error); }
            try
            {
                var drive = new DriveInfo(Path.GetPathRoot(folder));
                freeBytes = drive.AvailableFreeSpace;
                if (drive.AvailableFreeSpace < MinFreeBytes)
                    throw new IOException("The report work folder " + folder + " has only " + (drive.AvailableFreeSpace / 1048576) + " MB free (at least "
                        + (MinFreeBytes / 1048576) + " MB are needed, a large report several GB): free some space or set Report.ScratchFolder to another drive.");
            }
            catch (ArgumentException) { }
            catch (IOException error) when (error.Message.StartsWith("The report work folder", StringComparison.Ordinal)) { throw; }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return folder;
        }

        public ReportScratch(string folder, long budgetBytes)
        {
            _path = Path.Combine(folder, ".report-" + Guid.NewGuid().ToString("N") + ".tmp");
            _retainedLimit = budgetBytes / 2 - 8L * 1048576;
            // Same share of the budget as the report database cache (budget / 4, at most 256 MB); 8 MB when no budget is given.
            _cacheKb = (int)Math.Max(8192L, Math.Min(256L * 1024, budgetBytes / 4096));
        }

        public int Register(ReportRows rows) { _datasets.Add(rows); return ++_nextDataset; }
        public void Unregister(ReportRows rows) { _datasets.Remove(rows); }
        internal SqliteCommand Own(SqliteCommand command) { _auxiliary.Add(command); return command; }
        internal void Forget(SqliteCommand command) { _auxiliary.Remove(command); }

        public bool Retain(long bytes, ReportRows owner)
        {
            while (_retained + bytes > _retainedLimit)
            {
                var largest = _datasets.Where(x => x.MemoryBytes > 0).OrderByDescending(x => x.MemoryBytes).FirstOrDefault();
                if (largest == null) { owner.Spill(); return false; }
                largest.Spill();
                if (owner.OnDisk) return false;
            }
            _retained += bytes;
            Track();
            return true;
        }

        public void Release(long bytes) { _retained -= bytes; }
        public void Working(long bytes) { _working = bytes; Track(); }
        void Track() { PeakBufferBytes = Math.Max(PeakBufferBytes, _retained + _working); }

        void Open()
        {
            if (_db != null) return;
            _db = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = Store.SqlitePath(_path), Pooling = false }.ToString());
            try
            {
                // SQLite creates the file lazily: a path it cannot open fails at the first statement, not at Open().
                _db.Open();
                _db.CreateCollation("EXL_REPORT_ID", (x, y) => StringComparer.OrdinalIgnoreCase.Compare(x, y));
                using (var c = _db.CreateCommand())
                {
                    c.CommandText = "PRAGMA page_size=16384; PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; PRAGMA locking_mode=EXCLUSIVE; PRAGMA temp_store=FILE; PRAGMA cache_size=-" + _cacheKb.ToString(System.Globalization.CultureInfo.InvariantCulture) + ";";
                    c.ExecuteNonQuery();
                }
                _transaction = _db.BeginTransaction();
            }
            catch (SqliteException error)
            {
                _db.Dispose(); _db = null;
                throw new IOException("The work file " + _path + " (" + System.Text.Encoding.UTF8.GetByteCount(Store.SqlitePath(_path)) + " bytes) could not be created: " + error.Message
                    + ". It needs a short local path with free space: for a report, set Report.ScratchFolder to such a folder.", error);
            }
        }

        internal SqliteCommand Command(string sql)
        {
            Open();
            var c = _db.CreateCommand();
            c.Transaction = _transaction;
            c.CommandTimeout = 0;
            c.CommandText = sql;
            return c;
        }

        internal int NewId() { return ++_nextDataset; }

        DiskTable Table(int dataset)
        {
            DiskTable table;
            if (_tables.TryGetValue(dataset, out table)) return table;
            string name = "d" + dataset;
            using (var c = Command("CREATE TABLE " + name + "(ordinal INTEGER PRIMARY KEY, sort_key INTEGER, group_id INTEGER, priority INTEGER, data BLOB);"))
                c.ExecuteNonQuery();
            table = new DiskTable { Name = name, Insert = Command("INSERT INTO " + name + " VALUES(@n,@s,@g,@p,@v);") };
            table.Ordinal = table.Insert.Parameters.Add("@n", SqliteType.Integer);
            table.Sort = table.Insert.Parameters.Add("@s", SqliteType.Integer);
            table.Group = table.Insert.Parameters.Add("@g", SqliteType.Integer);
            table.Priority = table.Insert.Parameters.Add("@p", SqliteType.Integer);
            table.Data = table.Insert.Parameters.Add("@v", SqliteType.Blob);
            table.Insert.Prepare();
            _tables[dataset] = table;
            return table;
        }

        public void Add(int dataset, StoredReportRow row, bool staged)
        {
            var table = Table(dataset);
            if (_rowBuffer == null) { _rowBuffer = new MemoryStream(); _rowWriter = new BinaryWriter(_rowBuffer, Encoding.UTF8, true); }
            _rowBuffer.SetLength(0);
            Write(_rowWriter, row.Values);
            _rowWriter.Flush();
            table.Ordinal.Value = row.Ordinal;
            table.Sort.Value = row.Sort;
            table.Group.Value = row.Group;
            table.Priority.Value = row.Priority;
            table.Data.Value = _rowBuffer.ToArray();
            table.Insert.ExecuteNonQuery();
            table.Data.Value = DBNull.Value;
            if (_rowBuffer.Capacity > 4 * 1048576) { _rowBuffer = null; _rowWriter = null; }
            if (staged) StagedRows++; else SpilledRows++;
        }

        void Index(int dataset)
        {
            var table = Table(dataset);
            if (table.Indexed) return;
            using (var c = Command("CREATE INDEX g" + dataset + " ON " + table.Name + "(group_id,priority,sort_key,ordinal);"))
                c.ExecuteNonQuery();
            table.Indexed = true;
        }

        public int Sort(int dataset)
        {
            var old = Table(dataset);
            int sorted = NewId();
            var next = Table(sorted);
            // The destination is a different table: no self-insert copy or window function.
            using (var c = Command("INSERT INTO " + next.Name + "(sort_key,group_id,priority,data) SELECT sort_key,group_id,priority,data FROM " +
                old.Name + " ORDER BY sort_key,ordinal;"))
                c.ExecuteNonQuery();
            Drop(dataset);
            return sorted;
        }

        public IEnumerable<StoredReportRow> Read(int dataset, long? group = null, int? priority = null, int limit = int.MaxValue, bool reverse = false)
        {
            DiskTable table;
            if (!_tables.TryGetValue(dataset, out table)) yield break;
            if (group.HasValue) Index(dataset);
            string direction = reverse ? " DESC" : "";
            using (var c = Command("SELECT ordinal,sort_key,group_id,priority,data FROM " + table.Name +
                (group.HasValue ? " WHERE group_id=@g" : "") + (priority.HasValue ? " AND priority=@p" : "") +
                " ORDER BY " + (group.HasValue ? "sort_key" + direction + "," : "") + "ordinal" + direction + " LIMIT @limit;"))
            {
                if (group.HasValue) c.Parameters.AddWithValue("@g", group.Value);
                if (priority.HasValue) c.Parameters.AddWithValue("@p", priority.Value);
                c.Parameters.AddWithValue("@limit", limit);
                using (var r = c.ExecuteReader())
                    while (r.Read())
                    {
                        var bytes = (byte[])r.GetValue(4);
                        int at = 0;
                        yield return new StoredReportRow { Ordinal = r.GetInt32(0), Sort = r.GetInt64(1), Group = r.GetInt64(2),
                            Priority = r.GetInt32(3), Values = (object[])ReadValue(bytes, ref at) };
                    }
            }
        }

        public void Drop(int dataset)
        {
            DiskTable table;
            if (!_tables.TryGetValue(dataset, out table)) return;
            table.Insert.Dispose();
            using (var c = Command("DROP TABLE " + table.Name + ";")) c.ExecuteNonQuery();
            _tables.Remove(dataset);
            PeakFileBytes = Math.Max(PeakFileBytes, new FileInfo(_path).Length);
        }

        static void Write(BinaryWriter w, object value)
        {
            if (value == null || value is DBNull) { w.Write((byte)0); return; }
            if (value is string) { w.Write((byte)1); w.Write((string)value); return; }
            if (value is long) { w.Write((byte)2); w.Write((long)value); return; }
            if (value is int) { w.Write((byte)3); w.Write((int)value); return; }
            if (value is double) { w.Write((byte)4); w.Write((double)value); return; }
            if (value is bool) { w.Write((byte)5); w.Write((bool)value); return; }
            var strings = value as string[];
            if (strings != null) { w.Write((byte)6); w.Write(strings.Length); foreach (var s in strings) Write(w, s); return; }
            var array = value as object[];
            if (array != null) { w.Write((byte)7); w.Write(array.Length); foreach (var x in array) Write(w, x); return; }
            var rows = value as IEnumerable<object[]>;
            if (rows != null)
            {
                var list = rows as List<object[]> ?? rows.ToList();
                w.Write((byte)8); w.Write(list.Count); foreach (var row in list) Write(w, row);
                return;
            }
            var reference = value as TranscriptRef;
            if (reference != null) { w.Write((byte)9); w.Write(reference.Id); return; }
            throw new InvalidDataException("Unsupported report value: " + value.GetType().FullName);
        }

        static int ReadLength(byte[] b, ref int at)
        {
            if (at + 4 > b.Length) throw new InvalidDataException("Invalid temporary report value.");
            int n = BitConverter.ToInt32(b, at); at += 4;
            if (n < 0) throw new InvalidDataException("Invalid temporary report value.");
            return n;
        }

        // The values are written by Write above: a tag, then the value; strings as a 7-bit encoded byte count and UTF-8.
        static object ReadValue(byte[] b, ref int at)
        {
            if (at >= b.Length) throw new InvalidDataException("Invalid temporary report value.");
            switch (b[at++])
            {
                case 0: return null;
                case 1:
                    {
                        int length = 0, shift = 0, part;
                        do
                        {
                            if (at >= b.Length || shift > 28) throw new InvalidDataException("Invalid temporary report value.");
                            part = b[at++];
                            length |= (part & 0x7F) << shift; shift += 7;
                        } while ((part & 0x80) != 0);
                        if (length < 0 || at + length > b.Length) throw new InvalidDataException("Invalid temporary report value.");
                        string text = length == 0 ? "" : Encoding.UTF8.GetString(b, at, length);
                        at += length;
                        return text;
                    }
                case 2: { if (at + 8 > b.Length) throw new InvalidDataException("Invalid temporary report value."); long v = BitConverter.ToInt64(b, at); at += 8; return v; }
                case 3: { if (at + 4 > b.Length) throw new InvalidDataException("Invalid temporary report value."); int v = BitConverter.ToInt32(b, at); at += 4; return v; }
                case 4: { if (at + 8 > b.Length) throw new InvalidDataException("Invalid temporary report value."); double v = BitConverter.ToDouble(b, at); at += 8; return v; }
                case 5: { if (at >= b.Length) throw new InvalidDataException("Invalid temporary report value."); return b[at++] != 0; }
                case 6:
                    var strings = new string[ReadLength(b, ref at)];
                    for (int i = 0; i < strings.Length; i++) strings[i] = (string)ReadValue(b, ref at);
                    return strings;
                case 7:
                    var array = new object[ReadLength(b, ref at)];
                    for (int i = 0; i < array.Length; i++) array[i] = ReadValue(b, ref at);
                    return array;
                case 8:
                    int count = ReadLength(b, ref at);
                    var rows = new List<object[]>(Math.Min(count, 1024));
                    for (int i = 0; i < count; i++) rows.Add((object[])ReadValue(b, ref at));
                    return rows;
                case 9: { if (at + 8 > b.Length) throw new InvalidDataException("Invalid temporary report value."); long id = BitConverter.ToInt64(b, at); at += 8; return new TranscriptRef(id); }
                default: throw new InvalidDataException("Invalid temporary report value.");
            }
        }

        public void Dispose()
        {
            var errors = new ReportErrors();
            if (File.Exists(_path)) errors.Run(() => PeakFileBytes = Math.Max(PeakFileBytes, new FileInfo(_path).Length));
            foreach (var table in _tables.Values) errors.Run(table.Insert.Dispose);
            foreach (var command in _auxiliary) errors.Run(command.Dispose);
            if (_transaction != null) errors.Run(_transaction.Dispose);
            if (_db != null) errors.Run(_db.Dispose);
            if (File.Exists(_path))
            {
                PeakFileBytes = Math.Max(PeakFileBytes, new FileInfo(_path).Length);
                // A scanner may hold the closed file for a moment: it is deleted again after a short wait. A file still held then is left
                // to the sweep of the stale work files, and the caller says so once the report is complete.
                errors.Run(() =>
                {
                    try { WorkFiles.Retry(() => File.Delete(_path)); }
                    catch (Exception error) when (WorkFiles.IsHeldByAnother(error)) { Leftover = error; }
                });
            }
            _datasets.Clear();
            errors.ThrowIfAny();
        }
    }

    public sealed class ReportRows : IEnumerable<object[]>, IDisposable
    {
        readonly List<StoredReportRow> _memory = new List<StoredReportRow>();
        readonly ReportScratch _scratch;
        int _dataset;
        readonly Func<IEnumerable<object[]>> _source;
        readonly bool _staged;
        bool _sorted, _discarded;
        Dictionary<long, List<StoredReportRow>> _groups;
        long _groupBytes;
        internal bool OnDisk { get; private set; }
        internal long MemoryBytes { get; private set; }
        public int Count { get; private set; }

        public ReportRows() { }
        internal ReportRows(ReportScratch scratch, bool staged = false)
        {
            _scratch = scratch; _dataset = scratch.Register(this);
            _staged = staged; OnDisk = staged;
        }
        internal ReportRows(Func<IEnumerable<object[]>> source, int count) { _source = source; Count = count; }
        public void Add(object[] row) { Add(row, 0, 0); }

        internal void Add(object[] row, long utcMs, long group, int priority = 0)
        {
            EnsureActive();
            ForgetGroups();
            var entry = new StoredReportRow { Values = row, Sort = utcMs, Group = group, Priority = priority, Ordinal = Count };
            long bytes = ReportMemory.Bytes(row) + 96;
            if (_scratch == null || (!OnDisk && _scratch.Retain(bytes, this))) { _memory.Add(entry); MemoryBytes += bytes; }
            else _scratch.Add(_dataset, entry, _staged);
            Count++;
        }

        public object[] this[int index]
        {
            get { EnsureActive(); if (OnDisk || _source != null) throw new InvalidOperationException("Indexed access requires in-memory report rows."); return _memory[index].Values; }
            set
            {
                EnsureActive();
                if (_scratch != null || _source != null) throw new InvalidOperationException("Budgeted report rows cannot be mutated by index.");
                _memory[index].Values = value;
            }
        }

        void EnsureActive() { if (_discarded) throw new ObjectDisposedException("ReportRows"); }
        void ForgetGroups()
        {
            if (_groupBytes > 0) { _scratch.Release(_groupBytes); MemoryBytes -= _groupBytes; }
            _groups = null; _groupBytes = 0;
        }

        internal void Spill()
        {
            EnsureActive();
            if (OnDisk) return;
            OnDisk = true;
            int ordinal = 0;
            foreach (var entry in _memory)
            {
                if (_sorted) entry.Ordinal = ordinal++;
                _scratch.Add(_dataset, entry, _staged);
            }
            _sorted = false;
            _scratch.Release(MemoryBytes);
            MemoryBytes = 0; _groupBytes = 0; _groups = null;
            _memory.Clear(); _memory.TrimExcess();
        }

        internal void SortByTime()
        {
            EnsureActive();
            if (OnDisk) { _dataset = _scratch.Sort(_dataset); return; }
            _memory.Sort((a, b) => a.Sort != b.Sort ? a.Sort.CompareTo(b.Sort) : a.Ordinal.CompareTo(b.Ordinal));
            _sorted = true;
        }

        internal List<object[]> ReadGroup(long group)
        {
            EnsureActive();
            if (OnDisk) return _scratch.Read(_dataset, group, 0).Select(x => x.Values).ToList();
            return _memory.Where(x => x.Group == group).OrderBy(x => x.Sort).ThenBy(x => x.Ordinal).Select(x => x.Values).ToList();
        }

        internal List<object[]> Sample(long group, long count)
        {
            EnsureActive();
            if (!OnDisk && _groups == null)
            {
                long bytes = Count * 136L;
                if (_scratch.Retain(bytes, this))
                {
                    MemoryBytes += bytes; _groupBytes = bytes;
                    _groups = _memory.GroupBy(x => x.Group).ToDictionary(x => x.Key, x => x.ToList());
                }
            }
            IEnumerable<StoredReportRow> kept;
            if (!OnDisk)
            {
                List<StoredReportRow> rows;
                if (!_groups.TryGetValue(group, out rows)) throw new InvalidDataException("Missing SMTP sample group.");
                var latest = rows.OrderByDescending(x => x.Sort).ThenByDescending(x => x.Ordinal);
                var failed = latest.Where(x => x.Priority == 0).Take(150).ToList();
                kept = count <= 200 ? rows : failed.Concat(latest.Where(x => x.Priority == 1).Take(200 - failed.Count));
            }
            else
            {
                var failed = count > 200 ? _scratch.Read(_dataset, group, 0, 150, true).ToList() : null;
                kept = count <= 200 ? _scratch.Read(_dataset, group, limit: (int)count) :
                    failed.Concat(_scratch.Read(_dataset, group, 1, 200 - failed.Count, true));
            }
            return kept.OrderBy(x => x.Sort).ThenBy(x => x.Ordinal).Select(x => (object[])x.Values.Clone()).ToList();
        }

        public IEnumerator<object[]> GetEnumerator()
        {
            EnsureActive();
            return (_source != null ? SourceRows() : OnDisk ? _scratch.Read(_dataset).Select(x => x.Values) : _memory.Select(x => x.Values)).GetEnumerator();
        }
        IEnumerable<object[]> SourceRows()
        {
            int count = 0;
            foreach (var row in _source()) { count++; yield return row; }
            Count = count;
        }
        IEnumerator IEnumerable.GetEnumerator() { return GetEnumerator(); }

        public void Dispose()
        {
            if (_discarded) return;
            _discarded = true;
            if (_scratch != null)
            {
                _scratch.Release(MemoryBytes); _scratch.Unregister(this);
                if (OnDisk) _scratch.Drop(_dataset);
            }
            MemoryBytes = 0; _groupBytes = 0; _groups = null;
            _memory.Clear(); _memory.TrimExcess();
        }
    }
}
