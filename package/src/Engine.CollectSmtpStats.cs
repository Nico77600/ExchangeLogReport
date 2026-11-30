// =============================================================================
//  Exchange Log Report - engine, collection of SMTP connection statistics
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The observers of the SMTP protocol log and of message tracking (OnSmtpSessionEnd, OnSmtpTlsLine, OnTrackingRow, declared in
//  Engine.Collector.cs) are implemented here: the sessions counted per hour, the negotiated cipher, the data that message tracking logs for
//  the agents.
//
//  Sessions. Every session opened in a protocol log file ('+') is counted once, when it ends, by hour of its first line, connector, TLS version
//  and outcome (smtp_connection_hour). The counters of a file are written with the batch that records its read position. A session still open
//  at the end of an active file is not emitted and the file is read again from its first line, which also re-reads the sessions that started
//  after it and have ended: those are counted only by the read that moves the position beyond them. A session that continues in the next file
//  has no '+' there and is not counted a second time.
//
//  TLS detail. The cipher, key exchange and hash of the latest negotiation of a session are kept as 'cipher=<name>;bits=<n>;kex=<name>;hash=<name>'
//  (a name that is missing is left out), on each transaction of the session. The session carries it to the apply thread inside the TLS text of
//  the spool, after a unit separator that no TLS text contains.
//
//  Custom data. Of the custom-data field of an agent event only the rule identifier, the action and the mode of the transport rule entries are
//  kept, as 'ruleId=<id>;action=<action>;mode=<mode>' (entries separated by '|'), at most 400 characters. Nothing else of the field is stored.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

namespace ExchangeLogReport
{
    public sealed partial class Collector
    {
        const long ConnectionHourMs = 3600000L;
        const int TlsDetailMax = 120, CustomDataMax = 400, CustomDataScanMax = 16384, CustomDataEntriesMax = 8;
        const char TlsDetailSeparator = '\u001f';

        // A name is at most 40 letters, digits, '_', '.' or '-': a longer run is not a name and the part is left out.
        static readonly Regex CipherRx = new Regex(@"bulk encryption algorithm ([A-Za-z0-9_.\-]{1,40})(?![A-Za-z0-9_.\-])(?: with strength (\d{1,5}) bits)?", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex HashRx = new Regex(@"MAC hash algorithm ([A-Za-z0-9_.\-]{1,40})(?![A-Za-z0-9_.\-])", RegexOptions.Compiled | RegexOptions.CultureInvariant);
        static readonly Regex KeyExchangeRx = new Regex(@"key exchange algorithm ([A-Za-z0-9_.\-]{1,40})(?![A-Za-z0-9_.\-])", RegexOptions.Compiled | RegexOptions.CultureInvariant);

        /// <summary>The sessions of one SMTP file per hour, connector, TLS version and outcome, and what is needed to count each session once.</summary>
        sealed class SmtpConnectionStats
        {
            struct Pending { public long StartOffset; public (long, string, string, int) Key; }

            readonly LinkedList<SmtpSession> _open;     // sessions started and not yet ended, in order of their first line (active file only)
            readonly List<Pending> _pending = new List<Pending>();
            /// <summary>Sessions per (hour, connector, TLS version, outcome).</summary>
            public readonly Dictionary<(long, string, string, int), long> Counts = new Dictionary<(long, string, string, int), long>();

            readonly long _countedTo, _countedToMs;

            /// <summary>
            /// active: the file may still grow, so a session can stay open at its end (a closed file ends all its sessions). countedTo: the sessions that
            /// start before this offset and no later than countedToMs were counted by an earlier read of the file, which is read again from its start (it shrank or was replaced): they are not counted twice, and a session that is later is new.
            /// </summary>
            public SmtpConnectionStats(bool active, long countedTo = 0, long countedToMs = 0) { _countedTo = countedTo; _countedToMs = countedToMs; if (active) _open = new LinkedList<SmtpSession>(); }

            public void Started(SmtpSession s) { if (_open != null) s.OpenNode = _open.AddLast(s); }

            public void Ended(SmtpSession s, int outcome, long retentionCutoffMs)
            {
                bool earlierOpen = false;
                if (s.OpenNode != null)
                {
                    _open.Remove(s.OpenNode);
                    s.OpenNode = null;
                    var first = _open.First;
                    earlierOpen = first != null && first.Value.StartOffset < s.StartOffset;
                }
                if (!s.Opened || s.StartMs < retentionCutoffMs || (s.StartOffset < _countedTo && s.StartMs <= _countedToMs)) return;
                long hour = s.StartMs - (s.StartMs % ConnectionHourMs + ConnectionHourMs) % ConnectionHourMs;
                var key = (hour, s.Connector ?? "", s.Tls ?? "", outcome);
                if (earlierOpen) _pending.Add(new Pending { StartOffset = s.StartOffset, Key = key });
                else Add(key);
            }

            /// <summary>The end of the file: the sessions that ended while an earlier one was open count only if the read position moves beyond them.</summary>
            public void Finish(long position)
            {
                foreach (var p in _pending) if (p.StartOffset < position) Add(p.Key);
                _pending.Clear();
            }

            void Add((long, string, string, int) key)
            {
                long n;
                Counts.TryGetValue(key, out n);
                Counts[key] = n + 1;
            }
        }

        /// <summary>One row of smtp_connection_hour (the key without the counter).</summary>
        struct ConnectionHourKey : IEquatable<ConnectionHourKey>
        {
            public long Hour;
            public string Server, Direction, Role, Connector, Tls;
            public int Outcome;

            public bool Equals(ConnectionHourKey o)
            {
                return Hour == o.Hour && Outcome == o.Outcome && string.Equals(Server, o.Server, StringComparison.Ordinal) && string.Equals(Direction, o.Direction, StringComparison.Ordinal) &&
                    string.Equals(Role, o.Role, StringComparison.Ordinal) && string.Equals(Connector, o.Connector, StringComparison.Ordinal) && string.Equals(Tls, o.Tls, StringComparison.Ordinal);
            }

            public override bool Equals(object o) { return o is ConnectionHourKey && Equals((ConnectionHourKey)o); }

            public override int GetHashCode()
            {
                unchecked
                {
                    int h = Hour.GetHashCode() * 31 + Outcome;
                    h = h * 31 + (Server == null ? 0 : Server.GetHashCode());
                    h = h * 31 + (Direction == null ? 0 : Direction.GetHashCode());
                    h = h * 31 + (Role == null ? 0 : Role.GetHashCode());
                    h = h * 31 + (Connector == null ? 0 : Connector.GetHashCode());
                    h = h * 31 + (Tls == null ? 0 : Tls.GetHashCode());
                    return h;
                }
            }
        }

        // ------------------------------------------------------------------ the observers

        partial void OnSmtpSessionEnd(ParseContext c, SmtpSession s, string direction, int outcome)
        {
            if (c.Connections != null) c.Connections.Ended(s, outcome, _o.RetentionCutoffMs);
        }

        partial void OnSmtpTlsLine(SmtpSession s, string text)
        {
            if (_o.TlsDetail) s.TlsDetail = TlsDetailFromLine(text);
        }

        partial void OnTrackingRow(ParseContext c, FieldSplitter split, object[] row)
        {
            if (c.CustomDataIndex < 0) return;
            string source = row[3] as string;
            if (source == null || !source.Equals("AGENT", StringComparison.OrdinalIgnoreCase)) return;
            if (split.MayHold(c.CustomDataIndex, "ruleid=")) row[26] = RuleDataOf(split.Get(c.CustomDataIndex));
        }

        // ------------------------------------------------------------------ the apply stage

        /// <summary>The counters of an SMTP file join those of the batch.</summary>
        void NoteConnectionHours(ParseContext c, string server, string role, string direction)
        {
            var stats = c.Connections;
            if (stats == null) return;
            foreach (var kv in stats.Counts)
            {
                var key = new ConnectionHourKey { Hour = kv.Key.Item1, Server = server, Direction = direction, Role = role ?? "", Connector = kv.Key.Item2, Tls = kv.Key.Item3, Outcome = kv.Key.Item4 };
                long n;
                _batch.ConnectionHours.TryGetValue(key, out n);
                _batch.ConnectionHours[key] = n + kv.Value;
            }
        }

        /// <summary>The counters of the batch are added to smtp_connection_hour in the transaction of the batch.</summary>
        void FlushConnectionHours()
        {
            if (_batch.ConnectionHours.Count == 0) return;
            var w = _writer.ConnectionHour;
            foreach (var kv in _batch.ConnectionHours)
            {
                var k = kv.Key;
                w.Set(0, k.Hour); w.Set(1, k.Server); w.Set(2, k.Direction); w.Set(3, k.Role); w.Set(4, k.Connector); w.Set(5, k.Tls); w.Set(6, (long)k.Outcome); w.Set(7, kv.Value);
                w.Run();
            }
        }

        // ------------------------------------------------------------------ TLS detail

        /// <summary>The hour and server of a transaction written with a TLS detail join the queue of smtp_tls_hour.</summary>
        void NoteTlsHour(object timeMs, object server)
        {
            long t = Convert.ToInt64(timeMs, System.Globalization.CultureInfo.InvariantCulture);
            _batch.DirtyTls.Add((t - (t % ConnectionHourMs + ConnectionHourMs) % ConnectionHourMs, (string)server));
        }

        /// <summary>The queue of the batch is written to smtp_tls_dirty in the transaction of the batch (the rows of smtp_tls_hour are counted again from it).</summary>
        void QueueTlsHours()
        {
            if (_batch.DirtyTls.Count == 0) return;
            _store.QueueSmtpTls(_batch.Tx, _batch.DirtyTls);
            _batch.DirtyTls.Clear();
        }

        /// <summary>The TLS text of a session as the spool holds it: the version, then the detail after a unit separator.</summary>
        static string PackTls(string tls, string detail)
        {
            return detail == null ? tls : (tls ?? "") + TlsDetailSeparator + detail;
        }

        /// <summary>The TLS version of a packed TLS text (null: none).</summary>
        static string TlsVersionOf(string packed)
        {
            if (packed == null) return null;
            int at = packed.IndexOf(TlsDetailSeparator);
            if (at < 0) return packed;
            return at == 0 ? null : packed.Substring(0, at);
        }

        /// <summary>The detail of a packed TLS text (null: none).</summary>
        static string TlsDetailOf(SmtpSpoolSession s)
        {
            string packed = s.Tls;
            if (packed == null) return null;
            int at = packed.IndexOf(TlsDetailSeparator);
            return at < 0 ? null : packed.Substring(at + 1);
        }

        /// <summary>
        /// 'cipher=CALG_AES_256;bits=256;kex=CALG_ECDH_EPHEM;hash=CALG_SHA_384' from the text of a negotiation line, null when the line names no cipher.
        /// Names are letters, digits, '_', '.' and '-' only; no certificate text can be in the result.
        /// </summary>
        internal static string TlsDetailFromLine(string text)
        {
            if (text == null || text.Length > 8192 || text.IndexOf("bulk encryption algorithm", StringComparison.Ordinal) < 0) return null;
            var cipher = CipherRx.Match(text);
            if (!cipher.Success) return null;
            var sb = new StringBuilder(96);
            sb.Append("cipher=").Append(cipher.Groups[1].Value);
            if (cipher.Groups[2].Success) sb.Append(";bits=").Append(cipher.Groups[2].Value);
            var kex = KeyExchangeRx.Match(text);
            if (kex.Success) sb.Append(";kex=").Append(kex.Groups[1].Value);
            var hash = HashRx.Match(text);
            if (hash.Success) sb.Append(";hash=").Append(hash.Groups[1].Value);
            return sb.Length > TlsDetailMax ? sb.ToString(0, TlsDetailMax) : sb.ToString();
        }

        // ------------------------------------------------------------------ custom data

        /// <summary>
        /// The transport rule entries of a custom-data field ('S:TRA=ETR|ruleId=...|st=...|action=...|sev=0|mode=Enforce', entries separated by ';')
        /// reduced to 'ruleId=<id>;action=<action>;mode=<mode>', entries separated by '|'. null when the field has no rule entry. A value that is not
        /// made of letters, digits, '_', '.' and '-' is left out, an entry without a rule identifier is ignored.
        /// </summary>
        internal static string RuleDataOf(string text)
        {
            if (string.IsNullOrEmpty(text) || text.IndexOf("ruleId=", StringComparison.OrdinalIgnoreCase) < 0) return null;
            int end = Math.Min(text.Length, CustomDataScanMax);
            StringBuilder result = null;
            int entries = 0;
            for (int start = 0; start < end && entries < CustomDataEntriesMax;)
            {
                int stop = text.IndexOf(';', start, end - start);
                if (stop < 0) stop = end;
                string entry = RuleEntryOf(text, start, stop);
                start = stop + 1;
                if (entry == null) continue;
                int added = (result == null ? 0 : 1) + entry.Length;
                if ((result == null ? 0 : result.Length) + added > CustomDataMax) break;
                if (result == null) result = new StringBuilder(entry.Length); else result.Append('|');
                result.Append(entry);
                entries++;
            }
            return result == null ? null : result.ToString();
        }

        /// <summary>One entry of the field (text[start..stop)) when it is a transport rule entry with a rule identifier.</summary>
        static string RuleEntryOf(string text, int start, int stop)
        {
            while (start < stop && text[start] == ' ') start++;
            if (stop - start >= 2 && (text[start] == 'S' || text[start] == 's') && text[start + 1] == ':') start += 2;
            if (stop - start < 4 || string.Compare(text, start, "TRA=", 0, 4, StringComparison.OrdinalIgnoreCase) != 0) return null;
            string id = null, action = null, mode = null;
            for (int part = start; part < stop;)
            {
                int bar = text.IndexOf('|', part, stop - part);
                if (bar < 0) bar = stop;
                int eq = text.IndexOf('=', part, bar - part);
                if (eq > part)
                {
                    string name = text.Substring(part, eq - part).Trim();
                    if (name.Equals("ruleId", StringComparison.OrdinalIgnoreCase)) id = RuleToken(text, eq + 1, bar, 64, false);
                    else if (name.Equals("action", StringComparison.OrdinalIgnoreCase)) action = RuleToken(text, eq + 1, bar, 64, false);
                    else if (name.Equals("mode", StringComparison.OrdinalIgnoreCase)) mode = RuleToken(text, eq + 1, bar, 32, true);
                }
                part = bar + 1;
            }
            if (id == null) return null;
            var sb = new StringBuilder(160).Append("ruleId=").Append(id);
            if (action != null) sb.Append(";action=").Append(action);
            if (mode != null) sb.Append(";mode=").Append(mode);
            return sb.ToString();
        }

        /// <summary>The value text[start..stop) (spaces around it ignored) when it is made of letters, digits, '_', '.' and '-' (letters only: lettersOnly), at most max characters.</summary>
        static string RuleToken(string text, int start, int stop, int max, bool lettersOnly)
        {
            while (start < stop && text[start] == ' ') start++;
            while (stop > start && text[stop - 1] == ' ') stop--;
            int n = stop - start;
            if (n < 1 || n > max) return null;
            for (int i = start; i < stop; i++)
            {
                char ch = text[i];
                bool letter = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z');
                if (!letter && (lettersOnly || !((ch >= '0' && ch <= '9') || ch == '_' || ch == '.' || ch == '-'))) return null;
            }
            return text.Substring(start, n);
        }
    }
}
