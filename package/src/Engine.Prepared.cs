// =============================================================================
//  Exchange Log Report - engine, statements prepared on the SQLite handle
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
// =============================================================================
// =============================================================================
//  Exchange Log Report - engine, part 6: collection pipeline
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  1. Plan    the folders of every server and source are listed in parallel; a file
//             is read when it is new (modified within BackfillDays) or has grown.
//  2. Parse   N threads (Collection.Parallelism) read and parse one file each, every
//             server and source at the same time. Files are taken oldest first, from
//             two streams merged in proportion to their planned bytes (ParseSchedule):
//               main     HttpProxy first: it teaches the "domain\sam" form of the
//                        accounts; then IIS, MAPI and ActiveSync back end, IMAP, POP:
//                        they use the accounts learnt from HttpProxy, so they start
//                        once every HttpProxy file is applied
//               filler   SMTP and message tracking: no link with the other files. Cheap
//                        to parse and long to write, they keep the apply thread busy
//                        while the main stream is parsed (and the threads busy while
//                        the main stream waits for the last HttpProxy file)
//  3. Apply   one thread writes the database: one transaction per batch of files
//             (Collection.BatchSeconds / BatchRows), the read position of every file
//             saved with its rows. A file that cannot be read is reported and left
//             for the next collection; a database error stops the collection.
//  PowerShell polls the run (progress, sources finished) every few hundred ms.
// =============================================================================
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{

    /// <summary>
    /// A statement prepared once for the whole collection and run directly on the SQLite handle: binding by index,
    /// without the per-row parameter lookups of Microsoft.Data.Sqlite (a third of the write time on large collections).
    /// It runs in the transaction open on the connection.
    /// </summary>
    sealed class Prepared : IDisposable
    {
        readonly SQLitePCL.sqlite3 _db;
        readonly SQLitePCL.sqlite3_stmt _stmt;
        readonly int[] _index;

        public Prepared(Store store, string sql, int parameters)
        {
            _db = store.Connection.Handle;
            int rc = SQLitePCL.raw.sqlite3_prepare_v2(_db, sql, out _stmt);
            if (rc != SQLitePCL.raw.SQLITE_OK) throw new SqliteException("SQLite: " + SQLitePCL.raw.sqlite3_errmsg(_db).utf8_to_string() + " (" + sql + ")", rc);
            _index = new int[parameters];
            for (int i = 0; i < parameters; i++) _index[i] = SQLitePCL.raw.sqlite3_bind_parameter_index(_stmt, "@p" + i.ToString(System.Globalization.CultureInfo.InvariantCulture));
        }

        public void Use(SqliteTransaction tx) { }

        /// <summary>Rowid of the row the last successful INSERT of the connection created (read right after Run() returned a change).</summary>
        public long LastRowId { get { return SQLitePCL.raw.sqlite3_last_insert_rowid(_db); } }

        byte[] _utf8 = new byte[4096];

        public void Set(int i, object value)
        {
            int k = _index[i];
            if (value == null || value is DBNull) SQLitePCL.raw.sqlite3_bind_null(_stmt, k);
            else if (value is string) BindText(k, (string)value);
            else if (value is byte[]) SQLitePCL.raw.sqlite3_bind_blob(_stmt, k, (byte[])value);
            else if (value is long) SQLitePCL.raw.sqlite3_bind_int64(_stmt, k, (long)value);
            else if (value is int) SQLitePCL.raw.sqlite3_bind_int64(_stmt, k, (int)value);
            else if (value is double) SQLitePCL.raw.sqlite3_bind_double(_stmt, k, (double)value);
            else if (value is bool) SQLitePCL.raw.sqlite3_bind_int64(_stmt, k, (bool)value ? 1 : 0);
            else BindText(k, Convert.ToString(value, System.Globalization.CultureInfo.InvariantCulture));
        }

        /// <summary>Text through a reused UTF-8 buffer (SQLite copies it): no array per value.</summary>
        void BindText(int k, string s)
        {
            int max = System.Text.Encoding.UTF8.GetMaxByteCount(s.Length);
            if (max > _utf8.Length) _utf8 = new byte[Math.Max(max, _utf8.Length * 2)];
            int n = System.Text.Encoding.UTF8.GetBytes(s, 0, s.Length, _utf8, 0);
            SQLitePCL.raw.sqlite3_bind_text(_stmt, k, new ReadOnlySpan<byte>(_utf8, 0, n));
        }

        public void Set(int i, long value) { SQLitePCL.raw.sqlite3_bind_int64(_stmt, _index[i], value); }

        /// <summary>Text already encoded in UTF-8 (SQLite copies it): the same binding as BindText of the string those bytes decode to.</summary>
        public void SetUtf8(int i, ReadOnlySpan<byte> utf8) { SQLitePCL.raw.sqlite3_bind_text(_stmt, _index[i], utf8); }

        void Check(int rc)
        {
            if (rc == SQLitePCL.raw.SQLITE_ROW || rc == SQLitePCL.raw.SQLITE_DONE) return;
            string message = SQLitePCL.raw.sqlite3_errmsg(_db).utf8_to_string();
            SQLitePCL.raw.sqlite3_reset(_stmt);
            throw new SqliteException("SQLite: " + message, rc);
        }

        /// <summary>Runs the statement; returns the number of rows changed.</summary>
        public int Run()
        {
            int rc = SQLitePCL.raw.sqlite3_step(_stmt);
            while (rc == SQLitePCL.raw.SQLITE_ROW) rc = SQLitePCL.raw.sqlite3_step(_stmt);
            Check(rc);
            int changes = SQLitePCL.raw.sqlite3_changes(_db);
            SQLitePCL.raw.sqlite3_reset(_stmt);
            return changes;
        }

        /// <summary>Runs the statement and returns the integer of the first row (RETURNING id), null without row.</summary>
        public object Scalar()
        {
            int rc = SQLitePCL.raw.sqlite3_step(_stmt);
            object value = null;
            if (rc == SQLitePCL.raw.SQLITE_ROW)
            {
                if (SQLitePCL.raw.sqlite3_column_type(_stmt, 0) != SQLitePCL.raw.SQLITE_NULL) value = SQLitePCL.raw.sqlite3_column_int64(_stmt, 0);
                while (rc == SQLitePCL.raw.SQLITE_ROW) rc = SQLitePCL.raw.sqlite3_step(_stmt);
            }
            Check(rc);
            SQLitePCL.raw.sqlite3_reset(_stmt);
            return value;
        }

        /// <summary>Steps a query: true with a row to read (Type, Int64, Text, Value), false after the last row (the statement is then reset).</summary>
        public bool Step()
        {
            int rc = SQLitePCL.raw.sqlite3_step(_stmt);
            if (rc == SQLitePCL.raw.SQLITE_ROW) return true;
            Check(rc);
            SQLitePCL.raw.sqlite3_reset(_stmt);
            return false;
        }

        /// <summary>Ends a query before its last row (or after a failure while reading it).</summary>
        public void Reset() { SQLitePCL.raw.sqlite3_reset(_stmt); }

        public int Type(int column) { return SQLitePCL.raw.sqlite3_column_type(_stmt, column); }
        public long Int64(int column) { return SQLitePCL.raw.sqlite3_column_int64(_stmt, column); }
        /// <summary>A TEXT column, decoded as Microsoft.Data.Sqlite's GetString does.</summary>
        public string Text(int column) { return SQLitePCL.raw.sqlite3_column_text(_stmt, column).utf8_to_string(); }

        /// <summary>The value as Microsoft.Data.Sqlite's GetValue gives it, by storage class: long, double, string, byte[], or null for NULL.</summary>
        public object Value(int column)
        {
            switch (Type(column))
            {
                case SQLitePCL.raw.SQLITE_INTEGER: return Int64(column);
                case SQLitePCL.raw.SQLITE_FLOAT: return SQLitePCL.raw.sqlite3_column_double(_stmt, column);
                case SQLitePCL.raw.SQLITE_TEXT: return Text(column);
                case SQLitePCL.raw.SQLITE_BLOB: return SQLitePCL.raw.sqlite3_column_blob(_stmt, column).ToArray();
                default: return null;
            }
        }

        public void Dispose() { _stmt.Dispose(); }
    }
}
