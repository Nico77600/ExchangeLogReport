// =============================================================================
//  Exchange Log Report - engine, part 3: collector (log files -> SQLite)
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  A collection has two stages (Engine.Pipeline.cs runs them):
//    1. PARSE  (several threads, one file each): reads the new part of a log file,
//              removes and counts the noise, and turns the lines of real users and
//              real messages into records. Nothing is shared between files: the
//              parsers only read the noise rules.
//    2. APPLY  (one thread, the only one that uses the database): client access
//              aggregates, client sessions, recoveries, then the rows, in batched
//              transactions. The read position of a file is saved in the same
//              transaction as its rows: an interrupted collection restarts exactly
//              where it stopped, without duplicates.
//
//  Kinds of log files
//    HttpProxy    Logging\HttpProxy\<protocol>\*.log    main source of client access
//    Iis          inetpub\logs\LogFiles\W3SVC1\*.log    front-end IIS: sub-status / Win32 status of
//                                                       proxied failures, requests never proxied,
//                                                       accounts rejected by Basic authentication
//    SmtpReceive  TransportRoles\Logs\<role>\ProtocolLog\SmtpReceive\*.log
//    SmtpSend     TransportRoles\Logs\<role>\ProtocolLog\SmtpSend\*.log
//    Tracking     TransportRoles\Logs\MessageTracking\MSGTRK*.log
//    MapiBackEnd  Logging\MapiHttp\Mailbox\*.log         see Engine.Sessions.cs
//    EasBackEnd   inetpub\logs\LogFiles\W3SVC2\*.log    see Engine.Sessions.cs
//    Imap4, Pop3  Logging\Imap4, Logging\Pop3           see Engine.Sessions.cs (optional)
// =============================================================================
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    public enum DeferRollupsMode { Auto, Never, Always }

    /// <summary>Settings of a collection, filled by PowerShell from the configuration file.</summary>
    public sealed partial class CollectorOptions
    {
        public TimeZoneInfo Zone = TimeZoneInfo.Utc;
        public long RunId;
        public long NowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        public long RetentionCutoffMs;            // older lines are not stored at all
        public long DetailCutoffMs;               // older lines feed the aggregates only
        public long RecoveryWindowMs = 30 * 60000L;
        public long SmtpIdleMs = 10 * 60000L;
        public int MaxTranscriptLines = 200;
        public bool StoreAllRequests;
        public string[] FullDetailUsers = new string[0];
        public string[] SystemUserPatterns = new string[0];
        public string[] ProbeUserAgentPatterns = new string[0];
        public string[] ProbeUrlPatterns = new string[0];
        public string[] ProbeSenderPatterns = new string[0];
        public string[] ExcludedClientIps = new string[0];
        public string[] IgnoredTrackingEvents = new string[0];
        public long SessionIdleMs = 30 * 60000L;  // a client session ends after this inactivity
        /// <summary>
        /// Resolve the accounts Exchange logs as a SID (token requests) from the evidence in the logs, and merge their stored rows with the
        /// account's (Collection.ResolveSids). false: the SIDs stay as logged, nothing is gathered or renamed.
        /// </summary>
        public bool ResolveSids = true;
        /// <summary>Count every SMTP session per hour (smtp_connection_hour), with or without mail (Collection.SmtpConnectionCounts).</summary>
        public bool SmtpConnectionCounts = true;
        /// <summary>Keep the cipher, the key exchange and the hash negotiated by an SMTP session in smtp_transaction.tls_detail (Collection.TlsDetail).</summary>
        public bool TlsDetail = true;
        /// <summary>Keep the rule identifier, action and mode of the agent events of message tracking in message_event.custom_data (Collection.TrackingCustomData).</summary>
        public bool TrackingCustomData = true;
        /// <summary>The optional mapping file (Collection.IdentityMapFile): SID -> account, for SIDs without evidence in the logs; null: none.</summary>
        public Dictionary<string, string> ManualIdentities;
        /// <summary>Bytes of already collected HttpProxy files read again for SID evidence per collection (Collection.EvidenceRescanMBPerRun).</summary>
        public long EvidenceRescanBytesPerRun = 2048L * 1048576;
        /// <summary>Queue and connectivity lines older than QueueCutoffMs are not stored, and the five-minute queue figures older than QueueDetailCutoffMs are left out of the store (Storage.QueueRetentionDays, Storage.QueueDetailRetentionDays). 0: no cutoff.</summary>
        public long QueueCutoffMs, QueueDetailCutoffMs;
        public long SlowRequestMs = 5000;         // successful requests slower than this are kept as "Slow"
        public string[] LongRunningPatterns = new string[0]; // "Protocol|Action|Url" of long-polling requests (never slow)
        public int SessionDetailRequests = 40;    // first requests of a session always kept in its timeline
        public int MaxSegmentSteps = 80;          // timeline steps written per session and log file
        public int Parallelism;                   // files read at the same time (0: one per processor, 2 to 16)
        public int MaxFilesPerServer = 4;         // files of one server read at the same time (0: no limit)
        public double BatchSeconds = 30;          // a transaction is committed at least this often...
        public int BatchRows = 500000;            // ...or after this many rows
        /// <summary>
        /// The apply thread disables the triggers of its own write connection (SQLITE_DBCONFIG_ENABLE_TRIGGER) and writes the effects of
        /// tr_*_rollup_insert itself: SQLite opens a statement journal for every INSERT of a table that has a trigger calling a function.
        /// The triggers stay defined and active for every other connection and outside the apply thread. false: let the triggers run.
        /// </summary>
        public bool DisableTriggersDuringApply = true;
        /// <summary>
        /// Seconds between two background copies of the WAL into the database (passive checkpoints of the collection). Frequent copies keep the
        /// part of the WAL not copied yet small: the TRUNCATE of a WAL restart (WalRestartBytes) then has little left to copy.
        /// </summary>
        public int CheckpointSeconds = 10;
        /// <summary>
        /// Bound of the WAL file: when it is larger than this after a commit, the apply thread copies the whole WAL into the database and
        /// empties it (TRUNCATE checkpoint, between two transactions). The apply thread holds its batch transaction open while it waits for
        /// files, so the passive copies alone never let SQLite start the log again. 0: no bound.
        /// </summary>
        public long WalRestartBytes = 4L * 1024 * 1024 * 1024;
        /// <summary>
        /// Page cache (KB) of the apply connection during the collection (default 1 GB, given back to Store.CacheKilobytes at the end; SQLite only
        /// allocates the pages it reads); 0: keep the cache of the store.
        /// </summary>
        public int CacheKilobytes = 1048576;
        /// <summary>
        /// Message rollups of a collection: Never (default) reconciles them with every commit; Always keeps the invalidations in message_rollup_dirty
        /// and reconciles them once, after the last batch (a run that fails or is stopped leaves them queued: Serve answers 503 until the next
        /// collection, Purge or RefreshServeRollups drains them); Auto does that only for an initial bulk import (message_rollup empty and more than
        /// DeferRollupsAboveBytes planned). Except with Always, more than 100 000 keys already in message_rollup_dirty (an interrupted bulk run)
        /// are drained in chunks before the first batch, then the rollups are reconciled with every commit.
        /// </summary>
        public DeferRollupsMode DeferRollups = DeferRollupsMode.Never;
        public long DeferRollupsAboveBytes = 5L * 1024 * 1024 * 1024;
        /// <summary>Tests and diagnostics: each commit appends the content of message_rollup_dirty, read just before the reconciliation.</summary>
        public System.Collections.Generic.List<string> RollupQueueTrace;
        /// <summary>
        /// The external status of a message (MailFlowRules): the domains that are ours although the logs may not show them (Collection.InternalDomains,
        /// a domain and its sub-domains), the Send connectors that stay inside the company (Collection.InternalConnectors, regular expressions added to
        /// the defaults) and the configured servers (collected servers).
        /// </summary>
        public string[] InternalDomains = new string[0];
        public string[] InternalConnectors = new string[0];
        public string[] ConfiguredServers = new string[0];
    }

    /// <summary>Outcome of one file.</summary>
    public sealed class FileResult
    {
        public string Server, Kind, Path, Error;
        public long BytesRead, Lines, Kept, Noise, Stored;
        public long FirstMs, LastMs;
        public bool Reset, Unchanged;
        public double Seconds;
        public Dictionary<string, long> NoiseReasons = new Dictionary<string, long>(StringComparer.Ordinal);
    }

    public sealed partial class Collector
    {
        readonly Store _store;
        readonly CollectorOptions _o;
        readonly SafeRegex _systemUsers, _probeAgents, _probeUrls, _probeSenders, _longRunning;
        readonly HashSet<string> _ignoredEvents, _watched;
        readonly DayCache _days;

        static readonly Regex QueuedRx = new Regex(@"<([^>\s]+)>[^\[]*\[InternalId=(\d+)", RegexOptions.Compiled);
        static readonly Regex AcceptedIdRx = new Regex(@"^2\d\d\s+[\d.]+\s+\S*\s*<([^>\s]+@[^>\s]+)>", RegexOptions.Compiled);
        static readonly Regex InternetIdRx = new Regex(@"InternetMessageId\s*<([^>\s]+)>", RegexOptions.Compiled | RegexOptions.IgnoreCase);
        static readonly Regex TlsRx = new Regex(@"SP_PROT_(TLS|SSL)(\d)_(\d)", RegexOptions.Compiled);
        readonly Func<string, bool> _systemAddress;   // IsSystemAddress, one delegate for the memo of every line

        public long RecoveredCount { get; private set; }

        public Collector(Store store, CollectorOptions options)
        {
            _store = store;
            _o = options;
            _systemUsers = Build(options.SystemUserPatterns, "Noise.SystemUserPatterns");
            _probeAgents = Build(options.ProbeUserAgentPatterns, "Noise.ProbeUserAgentPatterns");
            _probeUrls = Build(options.ProbeUrlPatterns, "Noise.ProbeUrlPatterns");
            _probeSenders = Build(options.ProbeSenderPatterns, "Noise.ProbeSenderPatterns");
            _longRunning = Build(options.LongRunningPatterns, "Collection.LongRunningPatterns");
            _ignoredEvents = new HashSet<string>((options.IgnoredTrackingEvents ?? new string[0]).Select(e => e.ToUpperInvariant()), StringComparer.Ordinal);
            _watched = new HashSet<string>((options.FullDetailUsers ?? new string[0]).Where(u => !string.IsNullOrWhiteSpace(u)).Select(u => u.Trim().ToLowerInvariant()), StringComparer.Ordinal);
            _days = new DayCache(options.Zone);
            _systemAddress = IsSystemAddress;
            LoadPendingFailures();
            LoadAccounts();
            LoadIdentities();
            RegisterStoredSids();
            if (_identities != null) _identities.Freeze();
            LoadStoredDays();
            LoadMailFlowRules();
        }

        // ================================================================ rules of the external status (apply thread)

        // _mailFlow: the rules the rows of this collection are written with (the stored ones with the configured lists). _learning: the same
        // plus the domains and server addresses learnt from the rows applied (and those an interrupted collection left in mailflow_pending).
        // A configuration change, the first domain learnt or a set of domains that becomes full is written with the next commit and reconciles
        // every identity with a SENDEXTERNAL event; the other learnt domains and addresses are kept in mailflow_pending with each commit and
        // applied ONCE, at the end of the collection (FinishMailFlowRules), with one scan that queues only the identities they can change. The
        // stored rows always match the stored rules.
        MailFlowRules _mailFlow, _learning;
        bool _mailFlowChanged;     // _mailFlow differs from the stored rules: written (and every SENDEXTERNAL identity queued) with the next commit
        int _pendingWritten;       // the number of learnt items written in mailflow_pending (-1: unknown, write again)
        bool _pendingStored;       // mailflow_pending may exist in the database

        void LoadMailFlowRules()
        {
            var stored = _store.MailFlowRulesIn(null);
            _mailFlow = stored.WithConfiguration(_o.InternalDomains, _o.InternalConnectors, _o.ConfiguredServers);
            _mailFlow.External = true;
            _mailFlowChanged = !_mailFlow.SameAs(stored);
            _learning = _mailFlow.Copy();
            string pending = _store.ReadPendingMailFlow();
            _pendingStored = pending != null;
            string[] domains, servers;
            MailFlowRules.ParsePending(pending, out domains, out servers);
            _learning.AddLearnt(domains, servers);
            _pendingWritten = _pendingStored ? -1 : 0;
        }

        /// <summary>The number of domains and server addresses learnt and not written in the rules yet.</summary>
        int PendingMailFlow() { return _learning.LearnedCount - _mailFlow.LearnedCount + _learning.ServerCount - _mailFlow.ServerCount; }

        /// <summary>The accepted domains and the server address a stored row proves (columns of Writer.InsertMessage).</summary>
        void LearnMailFlow(object[] row)
        {
            _learning.LearnFrom(row[2] as string, row[3] as string, row[7] as string, row[8] as string, row[21] as string);
            _learning.LearnServerAddress(row[1] as string, row[16] as string, row[15] as string);
        }

        /// <summary>
        /// In the transaction of a commit, before its reconciliation: the rules when the configuration changed, the first domain was learnt or the
        /// set of domains became full (every SENDEXTERNAL identity queued), else the learnt items in mailflow_pending when they grew.
        /// </summary>
        void SaveMailFlowRules(SqliteTransaction tx)
        {
            // The first domain known, like a set that becomes full, changes the status of any recipient: the rules are written at once.
            if (!_mailFlow.HasDomains && _learning.HasDomains) { _mailFlow = _learning.Copy(); _mailFlowChanged = true; }
            if (_learning.Saturated && !_mailFlow.Saturated)
            {
                _mailFlow = _learning.Copy();
                _mailFlowChanged = true;
                _messages.Add(string.Format(System.Globalization.CultureInfo.InvariantCulture, "WARN|Sent to external: the list of the domains learnt from the logs is full ({0}); it may miss a domain of yours, so no message is shown as sent to external (-Mode Status).", MailFlowRules.MaxLearnedDomains));
            }
            if (_mailFlowChanged)
            {
                _store.UpdateMailFlowRules(tx, _mailFlow);
                _mailFlowChanged = false;
            }
            int pending = PendingMailFlow();
            if (pending == _pendingWritten) return;
            if (pending > 0)
                _store.WritePendingMailFlow(tx, MailFlowRules.PendingText(_learning.LearnedDomains.Except(_mailFlow.LearnedDomains, StringComparer.Ordinal),
                    _learning.Servers.Except(_mailFlow.Servers, StringComparer.Ordinal)));
            else if (_pendingStored || _pendingWritten != 0) _store.WritePendingMailFlow(tx, null);
            _pendingWritten = pending;
            _pendingStored = pending > 0;
        }

        /// <summary>
        /// The end of a collection, in a transaction of its own: the learnt domains and server addresses join the rules, the identities they
        /// can change are queued (one scan) and, unless reconcile is false (rollups deferred to the final drain), reconciled. Does nothing when
        /// nothing changed. A failure leaves the stored rules and mailflow_pending as they were, for the next collection.
        /// </summary>
        void FinishMailFlowRules(bool reconcile)
        {
            if (!_mailFlowChanged && PendingMailFlow() == 0 && !_pendingStored && !(_learning.Saturated && !_mailFlow.Saturated) && !(!_mailFlow.HasDomains && _learning.HasDomains)) return;
            var before = _mailFlow;
            try
            {
                using (var tx = _store.Begin())
                {
                    SaveMailFlowRules(tx);
                    var rules = _learning.Copy();
                    var domains = _learning.LearnedDomains.Except(_mailFlow.LearnedDomains, StringComparer.Ordinal).ToArray();
                    var servers = _learning.Servers.Except(_mailFlow.Servers, StringComparer.Ordinal).ToArray();
                    long events = _store.ApplyLearntMailFlowRules(tx, rules, domains, servers);
                    if (reconcile) _store.ReconcileMessageRollups(tx);
                    tx.Commit();
                    if (domains.Length + servers.Length > 0)
                        _messages.Add(string.Format(System.Globalization.CultureInfo.InvariantCulture, "INFO|Sent to external: {0} domain(s) of yours and {1} server address(es) learnt from the logs ({2}); the messages of {3} SENDEXTERNAL event(s) to them reconciled again.",
                            domains.Length, servers.Length, string.Join(", ", domains.Concat(servers).Take(20)) + (domains.Length + servers.Length > 20 ? ", ..." : ""), events));
                    _mailFlow = rules;
                    _pendingWritten = 0;
                    _pendingStored = false;
                }
            }
            catch
            {
                _store.ForgetMailFlowRules();
                _mailFlow = before;
                _mailFlowChanged = true;
                _pendingWritten = -1;
                _pendingStored = true;
                throw;
            }
        }

        static SafeRegex Build(string[] patterns, string name)
        {
            var list = (patterns ?? new string[0]).Where(p => !string.IsNullOrWhiteSpace(p)).ToArray();
            if (list.Length == 0) return null;
            return new SafeRegex(new Regex(string.Join("|", list.Select(p => "(?:" + p + ")")), RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled, SafeRegex.MatchLimit), name);
        }

        /// <summary>
        /// A configured regular expression with a match time limit. A match that exceeds the limit is tried once more; a second timeout counts as no
        /// match for that line, is counted, and is never remembered (the same value is tried again the next time it comes). An expression that
        /// exceeds the limit MaxTimeouts times in the collection stops being tried for the rest of it (a catastrophic pattern must not stall every
        /// line); that is reported with the name of its setting.
        /// </summary>
        sealed class SafeRegex
        {
            internal static TimeSpan MatchLimit = TimeSpan.FromSeconds(2);
            internal static int MaxTimeouts = 10;
            // Tests only: the number of first attempts of every match (and the one input they apply to, null: every input) that are taken as timeouts.
            internal static int StallAttempts;
            internal static string StallOnly;
            /// <summary>The timeouts and dropped matches met by the current thread: a verdict computed while it moved is not remembered.</summary>
            [ThreadStatic] internal static long ThreadTimeouts;
            readonly Regex _regex;
            long _timeouts;
            internal readonly string Name;
            internal SafeRegex(Regex regex, string name) { _regex = regex; Name = name; }
            internal long Timeouts { get { return Interlocked.Read(ref _timeouts); } }
            internal bool Disabled { get { return Timeouts >= MaxTimeouts; } }
            internal bool IsMatch(string input)
            {
                if (Disabled) { ThreadTimeouts++; return false; }
                for (int attempt = 0; attempt < 2; attempt++)
                {
                    try
                    {
                        if (attempt < StallAttempts && (StallOnly == null || StallOnly == input)) throw new RegexMatchTimeoutException();
                        return _regex.IsMatch(input);
                    }
                    catch (RegexMatchTimeoutException) { }
                }
                Interlocked.Increment(ref _timeouts);
                ThreadTimeouts++;
                return false;
            }
        }
        /// <summary>The matches of the configured regular expressions that exceeded their time limit in this collection, and the settings they belong to.</summary>
        public long RegexTimeouts { get { return new[] { _systemUsers, _probeAgents, _probeUrls, _probeSenders, _longRunning }.Where(r => r != null).Sum(r => r.Timeouts); } }
        /// <summary>The settings whose expression was dropped for the rest of the collection after too many timeouts.</summary>
        public string[] RegexDroppedSources { get { return new[] { _systemUsers, _probeAgents, _probeUrls, _probeSenders, _longRunning }.Where(r => r != null && r.Disabled).Select(r => r.Name).ToArray(); } }
        public string[] RegexTimeoutSources { get { return new[] { _systemUsers, _probeAgents, _probeUrls, _probeSenders, _longRunning }.Where(r => r != null && r.Timeouts > 0).Select(r => r.Name).ToArray(); } }

        // ================================================================ noise rules (read only: used by the parse threads)

        bool IsSystemIdentity(string identity)
        {
            if (_systemUsers == null || string.IsNullOrEmpty(identity)) return false;
            return _systemUsers.IsMatch(identity) || _systemUsers.IsMatch(Identity.Bare(identity));
        }

        bool IsSystemAddress(string address)
        {
            if (string.IsNullOrEmpty(address)) return false;
            if (_probeSenders != null && _probeSenders.IsMatch(address)) return true;
            return IsSystemIdentity(address);
        }

        bool ExcludedIp(string ip)
        {
            if (string.IsNullOrEmpty(ip) || _o.ExcludedClientIps == null) return false;
            foreach (var prefix in _o.ExcludedClientIps) if (!string.IsNullOrEmpty(prefix) && ip.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        /// <summary>Reason why a client access line is not a real user request; null for a real user.</summary>
        string ClientNoise(string user, string mailbox, string agent, string ip, string url, int status)
        {
            if (_probeAgents != null && !string.IsNullOrEmpty(agent) && _probeAgents.IsMatch(agent)) return "Monitoring probe (user agent)";
            if (IsSystemIdentity(user) || (user == null && IsSystemIdentity(mailbox))) return "System or health mailbox";
            if (_probeUrls != null && !string.IsNullOrEmpty(url) && _probeUrls.IsMatch(url)) return "Health check URL";
            if (ExcludedIp(ip)) return "Excluded client address";
            if (user == null) return status == 401 ? "Authentication challenge (anonymous 401)" : "Anonymous request";
            return null;
        }

        /// <summary>
        /// Per parse thread: the values and verdicts already computed. Logs repeat the same accounts, agents, URLs and
        /// addresses millions of times (probes above all): each is normalised and tested against the noise rules once.
        /// </summary>
        sealed class Memo
        {
            public readonly FieldSplitter Split = new FieldSplitter();
            public readonly LineBuffer Read = new LineBuffer();   // the read buffer of LogReader, kept from one file to the next
            public DayCache Days;
            public readonly Dictionary<string, string> Users = new Dictionary<string, string>(StringComparer.Ordinal);
            public readonly Dictionary<string, string> Mailboxes = new Dictionary<string, string>(StringComparer.Ordinal);
            public readonly Dictionary<string, string> PlusAgents = new Dictionary<string, string>(StringComparer.Ordinal);
            public readonly Dictionary<string, bool> ProbeAgents = new Dictionary<string, bool>(StringComparer.Ordinal);
            public readonly Dictionary<string, bool> SystemIdentities = new Dictionary<string, bool>(StringComparer.Ordinal);
            public readonly Dictionary<string, bool> ProbeUrls = new Dictionary<string, bool>(StringComparer.Ordinal);
            public readonly Dictionary<string, bool> ExcludedIps = new Dictionary<string, bool>(StringComparer.Ordinal);
            public readonly Dictionary<string, bool> SystemAddresses = new Dictionary<string, bool>(StringComparer.Ordinal);   // lower-case senders and recipients
            public readonly Dictionary<string, string> Senders = new Dictionary<string, string>(StringComparer.Ordinal);       // tracking sender as logged -> lower case

            /// <summary>Bounded memory: the dictionaries are emptied when one grows too large.</summary>
            public void Trim()
            {
                const int max = 100000;
                if (Users.Count > max || Mailboxes.Count > max || PlusAgents.Count > max || ProbeAgents.Count > max || SystemIdentities.Count > max || ProbeUrls.Count > max || ExcludedIps.Count > max || SystemAddresses.Count > max || Senders.Count > max)
                {
                    Users.Clear(); Mailboxes.Clear(); PlusAgents.Clear(); ProbeAgents.Clear(); SystemIdentities.Clear(); ProbeUrls.Clear(); ExcludedIps.Clear(); SystemAddresses.Clear(); Senders.Clear();
                }
            }
        }

        static TValue Remember<TValue>(Dictionary<string, TValue> d, string key, Func<string, TValue> compute)
        {
            TValue v;
            if (d.TryGetValue(key, out v)) return v;
            long timeouts = SafeRegex.ThreadTimeouts;
            v = compute(key);
            // A verdict that a timeout or a dropped expression gave is not the verdict of the value: it is not remembered.
            if (SafeRegex.ThreadTimeouts == timeouts) d[key] = v;
            return v;
        }

        string UserOf(Memo m, string raw) { return raw == null ? null : Remember(m.Users, raw, Identity.User); }
        string MailboxOf(Memo m, string raw) { return raw == null ? null : Remember(m.Mailboxes, raw, Identity.Mailbox); }
        static string PlusAgent(Memo m, string raw) { return raw == null ? null : Remember(m.PlusAgents, raw, x => x.Replace('+', ' ')); }

        /// <summary>ClientNoise with the verdicts of this thread already known.</summary>
        string ClientNoise(Memo m, string user, string mailbox, string agent, string ip, string url, int status)
        {
            if (_probeAgents != null && !string.IsNullOrEmpty(agent) && Remember(m.ProbeAgents, agent, x => _probeAgents.IsMatch(x))) return "Monitoring probe (user agent)";
            if (_systemUsers != null)
            {
                if (!string.IsNullOrEmpty(user) && Remember(m.SystemIdentities, user, IsSystemIdentity)) return "System or health mailbox";
                if (user == null && !string.IsNullOrEmpty(mailbox) && Remember(m.SystemIdentities, mailbox, IsSystemIdentity)) return "System or health mailbox";
            }
            if (_probeUrls != null && !string.IsNullOrEmpty(url) && Remember(m.ProbeUrls, url, x => _probeUrls.IsMatch(x))) return "Health check URL";
            if (!string.IsNullOrEmpty(ip) && _o.ExcludedClientIps != null && _o.ExcludedClientIps.Length > 0 && Remember(m.ExcludedIps, ip, ExcludedIp)) return "Excluded client address";
            if (user == null) return status == 401 ? "Authentication challenge (anonymous 401)" : "Anonymous request";
            return null;
        }

        static string Outcome(int status)
        {
            if (status >= 100 && status < 400) return "Success";
            if (status >= 500) return "ServerError";
            if (status >= 400) return "ClientError";
            return "Incomplete";
        }

        bool Watched(string user, string mailbox)
        {
            if (_watched.Count == 0) return false;
            return (user != null && (_watched.Contains(user) || _watched.Contains(Identity.Bare(user)))) || (mailbox != null && _watched.Contains(mailbox));
        }

        // ================================================================ records

        /// <summary>One file being parsed by one thread: its new lines become records, nothing else is touched.</summary>
        sealed class ParseContext
        {
            public FileWork Work;
            public FileResult Result;
            public string Server, Role, Path, Fields;
            public long StartOffset, LastWriteMs;
            public FieldMap Map = new FieldMap();
            public FieldSplitter Split;
            public Memo Memo;
            public DayCache Days;
            public readonly List<AccessRecord> Access;
            public readonly List<object[]> IisStatus = new List<object[]>();
            public readonly List<BackEndLine> BackEnd = new List<BackEndLine>();
            public SmtpSpool Spool;          // sanitized SMTP sessions and transactions of the file, on disk (SMTP logs only)
            public string SpoolFolder;
            public readonly List<object[]> Messages;
            public readonly List<PiConnection> PopImap = new List<PiConnection>();
            public bool PopImapBackEnd;
            // SIDs: the names the file pairs with each SID and the accounts its devices reported (merged by the apply thread before the records).
            public Dictionary<string, FileEvidence> Evidence;
            public bool EvidenceOnly;        // read again for the evidence only, up to EvidenceLimit (lines already collected)
            public long EvidenceLimit, EvidenceBeforeMs;   // and lines logged before EvidenceBeforeMs only
            // Aggregates of the file, by the account as logged (the apply thread makes it canonical when it merges them).
            public readonly Dictionary<string, UsageAcc> Usage = new Dictionary<string, UsageAcc>(StringComparer.Ordinal);
            public readonly Dictionary<string, ActionAcc> Actions = new Dictionary<string, ActionAcc>(StringComparer.Ordinal);
            public readonly Dictionary<string, ClientAcc> Clients = new Dictionary<string, ClientAcc>(StringComparer.Ordinal);
            public readonly Dictionary<string, List<long>> Successes = new Dictionary<string, List<long>>(StringComparer.Ordinal);
            public readonly CountMemo Counts = new CountMemo();   // the entries of the last record counted in the four dictionaries above
            public Dictionary<string, string> HookFailures;       // the observers that threw while this file was read, by name: the first failure of each (HookFailed)
            public SmtpConnectionStats Connections;               // the sessions of the SMTP file counted per hour (null: not counted)
            public SmtpCounting Counting;                         // the lines, kept lines and noise lines of the SMTP file, counted once whatever the number of reads (null: not an SMTP file)
            public int CustomDataIndex = -1;                      // column of custom-data in the tracking file (-1: not read)
            public long ConnectionsCountedTo, ConnectionsCountedToMs;   // a file read again from its start (it shrank or was replaced): the sessions that start before this offset and no later than this time were counted by the earlier read
            public HashSet<string> Straddle;                      // SMTP file: the ids of the sessions that the earlier read counted whole and whose last lines are read again by this one (SmtpStraddle)
            public List<StraddleSession> StraddleCandidates;      // SMTP file: the sessions this read counted that end after a session started later than them is open
            public string[] StraddleOut;                          // SMTP file: the ids that the next read needs (null: none)
            public int StraddleDropped;                           // SMTP file: the sessions that were not remembered because SmtpStraddleCap was reached

            /// <summary>
            /// The two lists that grow with a large file are sized from the bytes to read, so that they are not copied into a new large array at every
            /// doubling: about one message tracking row per kilobyte, one HttpProxy request kept per 4 KB (most lines are noise). Bounded; a file with more
            /// records grows its list as before (same records, same order).
            /// </summary>
            public ParseContext() : this(null, 0) { }

            public ParseContext(string kind, long bytes) : this(kind, bytes, null) { }

            /// <summary>lists: the lists of an applied file to use again (empty; ListPool), null: new lists.</summary>
            internal ParseContext(string kind, long bytes, ListPool lists)
            {
                int access = kind == "HttpProxy" ? Expected(bytes, 4096) : 0, messages = kind == "Tracking" ? Expected(bytes, 1024) : 0;
                Access = lists != null && (kind == "HttpProxy" || kind == "Iis") ? lists.Access(access) : new List<AccessRecord>(access);
                Messages = lists != null && kind == "Tracking" ? lists.Messages(messages) : new List<object[]>(messages);
            }

            static int Expected(long bytes, int bytesPerRecord) { return (int)Math.Min(1 << 20, Math.Max(0, bytes / bytesPerRecord)); }
            public double PackSeconds;       // compression of the stored texts on this parse thread (statistics)
        }

        /// <summary>
        /// The lists of records of the files already applied (HttpProxy and IIS requests, message tracking rows), emptied and given to the next
        /// files, which fill the arrays already allocated rather than allocating large arrays of their own. The parse threads take, the apply thread gives back
        /// once the file is applied (nothing keeps the list after that). Bounded: at most MaxLists lists per kind, none above MaxCapacity entries
        /// (a larger list is left to the GC), and the lists are dropped at the end of every collection.
        /// </summary>
        sealed class ListPool
        {
            internal const int MaxLists = 8, MaxCapacity = 1 << 18;
            readonly Stack<List<AccessRecord>> _access = new Stack<List<AccessRecord>>();
            readonly Stack<List<object[]>> _messages = new Stack<List<object[]>>();

            public List<AccessRecord> Access(int capacity) { return Take(_access, capacity); }
            public List<object[]> Messages(int capacity) { return Take(_messages, capacity); }

            List<T> Take<T>(Stack<List<T>> pool, int capacity)
            {
                List<T> list = null;
                lock (this) { if (pool.Count > 0) list = pool.Pop(); }
                if (list == null) return new List<T>(capacity);
                if (list.Capacity < capacity) list.Capacity = capacity;
                return list;
            }

            /// <summary>Gives back the lists of an applied file (apply thread).</summary>
            public void Return(ParseContext c)
            {
                Give(_access, c.Access);
                Give(_messages, c.Messages);
            }

            void Give<T>(Stack<List<T>> pool, List<T> list)
            {
                // A list never filled has no array to keep (capacity 0).
                if (list.Capacity == 0 || list.Capacity > MaxCapacity) return;
                list.Clear();
                lock (this) { if (pool.Count < MaxLists) pool.Push(list); }
            }

            public int Count { get { lock (this) return _access.Count + _messages.Count; } }

            public void Clear() { lock (this) { _access.Clear(); _messages.Clear(); } }
        }

        /// <summary>One file being applied (apply thread).</summary>
        sealed class ApplyFile
        {
            public string Server, Role, Kind, Path;
            public long FileId;
            public FileResult Result;
        }

        sealed class UsageAcc
        {
            public string Day, Server, User, Protocol, Mailbox, ClientIp, UserAgent;
            public long Requests, Successes, ClientErrors, ServerErrors, BytesIn, BytesOut, TotalMs, MaxMs, LastSuccessMs, LastFailureMs, Slow;
            public long FirstMs = long.MaxValue, LastMs, ClientMs, MailboxMs;

            // The address and the client of a day are those of its latest front-end request that has one, the mailbox those of its latest request that has one:
            // at the same time the smaller ordinal text (the address and the client as a pair, a missing one last), whatever the order the files are applied.
            public void NoteClient(long t, string ip, string agent)
            {
                if (ip == null && agent == null) return;
                if (t > ClientMs || (t == ClientMs && (ClientIp == null && UserAgent == null || PairBefore(ip, agent, ClientIp, UserAgent)))) { ClientMs = t; ClientIp = ip; UserAgent = agent; }
            }

            public void NoteMailbox(long t, string mailbox)
            {
                if (mailbox != null && (t > MailboxMs || (t == MailboxMs && (Mailbox == null || string.CompareOrdinal(mailbox, Mailbox) < 0)))) { MailboxMs = t; Mailbox = mailbox; }
            }

            static int TextOrder(string a, string b)
            {
                return ReferenceEquals(a, b) ? 0 : a == null ? 1 : b == null ? -1 : string.CompareOrdinal(a, b);
            }

            static bool PairBefore(string ip, string agent, string heldIp, string heldAgent)
            {
                int c = TextOrder(ip, heldIp);
                return c != 0 ? c < 0 : TextOrder(agent, heldAgent) < 0;
            }

            public void Merge(UsageAcc o)
            {
                Requests += o.Requests; Successes += o.Successes; ClientErrors += o.ClientErrors; ServerErrors += o.ServerErrors; Slow += o.Slow;
                BytesIn += o.BytesIn; BytesOut += o.BytesOut; TotalMs += o.TotalMs; MaxMs = Math.Max(MaxMs, o.MaxMs);
                LastSuccessMs = Math.Max(LastSuccessMs, o.LastSuccessMs); LastFailureMs = Math.Max(LastFailureMs, o.LastFailureMs);
                FirstMs = Math.Min(FirstMs, o.FirstMs); LastMs = Math.Max(LastMs, o.LastMs);
                NoteClient(o.ClientMs, o.ClientIp, o.UserAgent);
                NoteMailbox(o.MailboxMs, o.Mailbox);
            }
        }

        sealed class AccessRecord
        {
            public long TimeMs, BytesIn, BytesOut, DurationMs;
            public int Status;
            public int? SubStatus, Win32, BackEndStatus;
            public string Source, Protocol, User, Mailbox, ClientIp, UserAgent, Method, Url, Action, ErrorCode, TargetServer, AuthType, Routing, RequestId, Errors;
            public string DeviceId, DeviceType, ClientInstance, MailboxGuid, Detail;
            public string Needle, Needle2;    // text that finds the raw line in its log file (default: RequestId)
            public bool FromBackEnd;          // back-end log line (IMAP/POP back end): no client address of its own
            public ClientSession Session;     // session already resolved by the caller
            // Computed once (by the parse thread for HttpProxy and IIS, Prepared; by the apply thread otherwise).
            public bool Prepared, Failure, Slow;
            public string Outcome, Day, Agent, Why, Back, KeyRest;
            public string AuthToken;          // AuthMode.Token(AuthType): the stored authentication type of access_client and client_session
            // The stored url and errors (Packed.Adaptive), computed by the parse thread for a record that may be written (else by InsertEvent).
            public bool PackedOnParse;
            public object StoredUrl, StoredErrors;
        }

        static void Noise(ParseContext c, string reason, long lines)
        {
            long n;
            c.Result.NoiseReasons.TryGetValue(reason, out n);
            c.Result.NoiseReasons[reason] = n + lines;
            c.Result.Noise += lines;
        }

        static void Seen(ParseContext c, long t)
        {
            if (c.Result.FirstMs == 0 || t < c.Result.FirstMs) c.Result.FirstMs = t;
            if (t > c.Result.LastMs) c.Result.LastMs = t;
        }

        /// <summary>Parse stage of one file (any thread). Returns the new read position.</summary>
        long Parse(ParseContext c, string kind)
        {
            switch (kind)
            {
                case "HttpProxy": return ParseHttpProxy(c);
                case "Iis": return ParseIis(c);
                case "SmtpReceive": return ParseSmtp(c, "Receive");
                case "SmtpSend": return ParseSmtp(c, "Send");
                case "Tracking": return ParseTracking(c);
                case "MapiBackEnd": return ParseMapiBackEnd(c);
                case "EasBackEnd": return ParseEasBackEnd(c);
                case "Imap4": return ParsePopImap(c, "Imap4");
                case "Pop3": return ParsePopImap(c, "Pop3");
                case "QueueLog": return ParseQueueLog(c);
                case "Connectivity": return ParseConnectivity(c);
                case "PerfLog": return ParsePerfLog(c);
                case "EwsBackEnd": return ParseEwsBackEnd(c);
                default: throw new ArgumentException("Unknown log kind: " + kind);
            }
        }

        // Observers of the SMTP protocol log and of message tracking, implemented in their own files; without an implementation the calls are
        // removed at compile time. outcome of a session: 1 with mail (a message was accepted or sent), 2 without mail (no transaction, or only refused,
        // deferred or unfinished ones), 3 proxied to a mailbox server, 4 probe or system only.
        const int SessionWithMail = 1, SessionWithoutMail = 2, SessionProxied = 3, SessionProbeOrSystem = 4;
        partial void OnSmtpSessionEnd(ParseContext c, SmtpSession s, string direction, int outcome);
        partial void OnSmtpTlsLine(SmtpSession s, string text);
        partial void OnTrackingRow(ParseContext c, FieldSplitter split, object[] row);

        // An observer that throws never stops the file: its first failure of the file is kept, and the apply thread reports it once per collection.
        void NotifySessionEnd(ParseContext c, SmtpSession s, string direction, int outcome)
        {
            try { OnSmtpSessionEnd(c, s, direction, outcome); }
            catch (Exception error) { HookFailed(c, "OnSmtpSessionEnd", error); }
        }

        void NotifyTlsLine(ParseContext c, SmtpSession s, string text)
        {
            try { OnSmtpTlsLine(s, text); }
            catch (Exception error) { HookFailed(c, "OnSmtpTlsLine", error); }
        }

        void NotifyTrackingRow(ParseContext c, object[] row)
        {
            try { OnTrackingRow(c, c.Split, row); }
            catch (Exception error) { HookFailed(c, "OnTrackingRow", error); }
        }

        static void HookFailed(ParseContext c, string hook, Exception error)
        {
            if (c.HookFailures == null) c.HookFailures = new Dictionary<string, string>(StringComparer.Ordinal);
            if (!c.HookFailures.ContainsKey(hook)) c.HookFailures[hook] = error.GetType().Name + ": " + Identity.Cap(error.Message, 300);
        }

        // ================================================================ HttpProxy

        long ParseHttpProxy(ParseContext c)
        {
            long offset = c.StartOffset;
            int iTime = -1, iReq = -1, iProto = -1, iStem = -1, iAction = -1, iAuthType = -1, iUser = -1, iAnchor = -1, iAgent = -1, iIp = -1,
                iStatus = -1, iBack = -1, iError = -1, iMethod = -1, iTarget = -1, iRouting = -1, iReqBytes = -1, iRespBytes = -1, iTotal = -1, iErrors = -1,
                iClientReq = -1, iQuery = -1, iIsAuth = -1;
            Action bind = () =>
            {
                var m = c.Map;
                iTime = m.Index("DateTime"); iReq = m.Index("RequestId"); iProto = m.Index("Protocol"); iStem = m.Index("UrlStem");
                iAction = m.Index("ProtocolAction"); iAuthType = m.Index("AuthenticationType"); iUser = m.Index("AuthenticatedUser");
                iAnchor = m.Index("AnchorMailbox"); iAgent = m.Index("UserAgent"); iIp = m.Index("ClientIpAddress"); iStatus = m.Index("HttpStatus");
                iBack = m.Index("BackEndStatus"); iError = m.Index("ErrorCode"); iMethod = m.Index("Method"); iTarget = m.Index("TargetServer");
                iRouting = m.Index("RoutingType"); iReqBytes = m.Index("RequestBytes"); iRespBytes = m.Index("ResponseBytes");
                iTotal = m.Index("TotalRequestTime"); iErrors = m.Index("GenericErrors"); iClientReq = m.Index("ClientRequestId"); iQuery = m.Index("UrlQuery");
                iIsAuth = m.Index("IsAuthenticated");
            };
            if (c.Map.Load(c.Fields)) bind();
            string folder = Path.GetFileName(Path.GetDirectoryName(c.Path));
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                if (c.EvidenceOnly && offset >= c.EvidenceLimit) break;
                offset = line.NextOffset;
                c.Result.Lines++;
                if (line.Length == 0) { Noise(c, line.Oversized ? LogLine.TooLong : "Empty line", 1); continue; }
                if (line.First == '#')
                {
                    if (line.StartsWith("#Fields:")) { string text = line.Text(); c.Map.Load(text); c.Fields = text; bind(); }
                    Noise(c, "Header", 1);
                    continue;
                }
                if (line.StartsWith("DateTime,")) { Noise(c, "Header", 1); continue; }
                if (iTime < 0) { Noise(c, "No #Fields header", 1); continue; }
                c.Split.Split(line, ',');
                long t;
                if (!c.Split.TryTime(iTime, out t)) { Noise(c, "Unreadable line", 1); continue; }
                Seen(c, t);
                if (t < _o.RetentionCutoffMs) { Noise(c, "Older than retention", 1); continue; }
                int status = c.Split.GetInt(iStatus, 0);
                var memo = c.Memo;
                string user = UserOf(memo, c.Split.GetCached(iUser));
                string mailbox = MailboxOf(memo, c.Split.GetCached(iAnchor));
                string agent = c.Split.GetCached(iAgent), ip = c.Split.GetCached(iIp), url = c.Split.GetCached(iStem);
                if (status == 0 && user == null && url == null) { Noise(c, "Unreadable line", 1); continue; }
                string why = ClientNoise(memo, user, mailbox, agent, ip, url, status);
                if (why != null) { Noise(c, why, 1); continue; }
                c.Result.Kept++;
                string anchor = c.Split.Get(iAnchor), query = c.Split.Get(iQuery), protocol = c.Split.Get(iProto) ?? folder;
                if (_o.ResolveSids && user != null && (!c.EvidenceOnly || t < c.EvidenceBeforeMs)) GatherEvidence(c, user, protocol, anchor, url, query, iIsAuth, t);
                if (c.EvidenceOnly) continue;
                string clientReq = c.Split.Get(iClientReq);
                var r = new AccessRecord
                {
                    TimeMs = t, Source = "HttpProxy", Protocol = protocol, User = user, Mailbox = mailbox,
                    ClientIp = ip, UserAgent = agent, Method = c.Split.Get(iMethod), Url = url, Action = c.Split.Get(iAction),
                    Status = status, ErrorCode = Identity.Cap(c.Split.Get(iError), 300), TargetServer = c.Split.Get(iTarget),
                    AuthType = c.Split.Get(iAuthType), Routing = c.Split.Get(iRouting), RequestId = c.Split.Get(iReq),
                    BytesIn = c.Split.GetLong(iReqBytes, 0), BytesOut = c.Split.GetLong(iRespBytes, 0), DurationMs = c.Split.GetLong(iTotal, 0),
                    Errors = Identity.Cap(c.Split.Get(iErrors), 500)
                };
                Enrich(r, query, clientReq, anchor);
                int back = c.Split.GetInt(iBack, 0);
                if (back > 0) r.BackEndStatus = back;
                Prepare(c, r);
                c.Access.Add(r);
            }
            return offset;
        }

        // ================================================================ IIS (front end)

        long ParseIis(ParseContext c)
        {
            long offset = c.StartOffset;
            int iDate = -1, iTime = -1, iMethod = -1, iStem = -1, iQuery = -1, iUser = -1, iIp = -1, iAgent = -1, iStatus = -1, iSub = -1, iWin = -1, iOut = -1, iIn = -1, iTaken = -1;
            Action bind = () =>
            {
                var m = c.Map;
                iDate = m.Index("date"); iTime = m.Index("time"); iMethod = m.Index("cs-method"); iStem = m.Index("cs-uri-stem");
                iQuery = m.Index("cs-uri-query"); iUser = m.Index("cs-username"); iIp = m.Index("c-ip"); iAgent = m.Index("cs(User-Agent)");
                iStatus = m.Index("sc-status"); iSub = m.Index("sc-substatus"); iWin = m.Index("sc-win32-status");
                iOut = m.Index("sc-bytes"); iIn = m.Index("cs-bytes"); iTaken = m.Index("time-taken");
            };
            if (c.Map.Load(c.Fields)) bind();
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                offset = line.NextOffset;
                c.Result.Lines++;
                if (line.Length == 0) { Noise(c, line.Oversized ? LogLine.TooLong : "Empty line", 1); continue; }
                if (line.First == '#')
                {
                    if (line.StartsWith("#Fields:")) { string text = line.Text(); c.Map.Load(text); c.Fields = text; bind(); }
                    Noise(c, "Header", 1);
                    continue;
                }
                if (iDate < 0 || iTime < 0) { Noise(c, "No #Fields header", 1); continue; }
                c.Split.Split(line, ' ');
                long t;
                if (!c.Split.TryTime(iDate, iTime, out t)) { Noise(c, "Unreadable line", 1); continue; }
                Seen(c, t);
                if (t < _o.RetentionCutoffMs) { Noise(c, "Older than retention", 1); continue; }
                int status = c.Split.GetInt(iStatus, 0);
                var memo = c.Memo;
                string user = UserOf(memo, c.Split.GetCached(iUser));
                string agent = PlusAgent(memo, c.Split.GetCached(iAgent));
                string ip = c.Split.GetCached(iIp), url = c.Split.GetCached(iStem);
                string why = ClientNoise(memo, user, null, agent, ip, url, status);
                if (why != null) { Noise(c, why, 1); continue; }
                string query = c.Split.Get(iQuery);
                int cafe = CafeIdAt(query);
                if (cafe >= 0)
                {
                    // Proxied request: HttpProxy has the full record. IIS adds the sub-status and Win32 status of failures.
                    // A 401 with an account and an IIS sub-status / Win32 error is a logon rejected by IIS itself
                    // (HttpProxy logs it as anonymous); a plain 401 of the back end is already in HttpProxy with its user.
                    bool denied = status == 401 && user != null && (c.Split.GetInt(iSub, 0) > 0 || c.Split.GetLong(iWin, 0) != 0);
                    if (status >= 400 && t >= _o.DetailCutoffMs)
                    {
                        c.IisStatus.Add(new object[] { c.Server, query.Substring(cafe, CafeIdLength), t, (long)status, (long)c.Split.GetInt(iSub, 0), c.Split.GetLong(iWin, 0), c.Split.GetLong(iTaken, 0) });
                        c.Result.Kept++;
                    }
                    else if (denied) c.Result.Kept++;
                    else Noise(c, "Already in HttpProxy log", 1);
                    // Basic authentication rejected (401.1, Win32 1326 logon failure, 1909 locked, 1330 expired...):
                    // HttpProxy logs it as anonymous, only IIS knows the account that tried.
                    if (denied)
                    {
                        var rejected = new AccessRecord
                        {
                            TimeMs = t, Source = "IIS", Protocol = Identity.Protocol(url), User = user, ClientIp = ip, UserAgent = agent,
                            Method = c.Split.Get(iMethod), Url = url, Status = status, SubStatus = c.Split.GetInt(iSub, 0),
                            Win32 = (int)c.Split.GetLong(iWin, 0), BytesIn = c.Split.GetLong(iIn, 0), BytesOut = c.Split.GetLong(iOut, 0),
                            DurationMs = c.Split.GetLong(iTaken, 0), RequestId = query.Substring(cafe, CafeIdLength), ErrorCode = LogonError((int)c.Split.GetLong(iWin, 0))
                        };
                        Enrich(rejected, query, null, null);
                        Prepare(c, rejected);
                        c.Access.Add(rejected);
                    }
                    continue;
                }
                if (status < 400) { Noise(c, "Served by IIS without proxy (success)", 1); continue; }
                // Rejected by IIS before reaching the proxy: a real failure that HttpProxy never sees.
                c.Result.Kept++;
                var r = new AccessRecord
                {
                    TimeMs = t, Source = "IIS", Protocol = Identity.Protocol(url), User = user, ClientIp = ip, UserAgent = agent,
                    Method = c.Split.Get(iMethod), Url = url, Status = status, SubStatus = c.Split.GetInt(iSub, 0),
                    Win32 = (int)c.Split.GetLong(iWin, 0), BytesIn = c.Split.GetLong(iIn, 0), BytesOut = c.Split.GetLong(iOut, 0),
                    DurationMs = c.Split.GetLong(iTaken, 0)
                };
                r.Needle = c.Split.Get(iDate) + " " + c.Split.Get(iTime) + " ";
                r.Needle2 = c.Split.Get(iUser);
                Enrich(r, query, null, null);
                Prepare(c, r);
                c.Access.Add(r);
            }
            return offset;
        }

        const string CafeKey = "cafeReqId=";
        const int CafeIdLength = 36;

        /// <summary>
        /// Where the HttpProxy request id starts in an IIS query, -1 without one: the first "cafeReqId=" (that case) followed by 36 characters
        /// of [0-9a-fA-F-], whatever comes after them. The match of the regular expression cafeReqId=([0-9a-fA-F-]{36}), without a Match per line;
        /// the id itself is only cut out for the lines that keep it.
        /// </summary>
        static int CafeIdAt(string query)
        {
            if (query == null) return -1;
            for (int at = query.IndexOf(CafeKey, StringComparison.Ordinal); at >= 0; at = query.IndexOf(CafeKey, at + 1, StringComparison.Ordinal))
            {
                int start = at + CafeKey.Length;
                if (query.Length - start < CafeIdLength) return -1;   // a later occurrence has even fewer characters after it
                int i = 0;
                while (i < CafeIdLength)
                {
                    char ch = query[start + i];
                    if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F') || ch == '-')) break;
                    i++;
                }
                if (i == CafeIdLength) return start;
            }
            return -1;
        }

        static string LogonError(int win32)
        {
            switch (win32)
            {
                case 1326: return "Logon failure: unknown user name or bad password (1326)";
                case 1909: return "Account locked out (1909)";
                case 1330: return "Password expired (1330)";
                case 1331: return "Account disabled (1331)";
                case 1907: return "Password must be changed (1907)";
                case 1793: return "Account expired (1793)";
                case 0: return "Authentication failed";
                default: return "Authentication failed (Win32 " + win32.ToString(System.Globalization.CultureInfo.InvariantCulture) + ")";
            }
        }

        // ================================================================ client access: aggregates, details, recovery

        /// <summary>What does not depend on the other files: outcome, slow, day, session key without the account.</summary>
        void Compute(AccessRecord r, DayCache days, string server)
        {
            r.Outcome = Outcome(r.Status);
            r.Failure = r.Outcome != "Success";
            r.Slow = !r.Failure && _o.SlowRequestMs > 0 && r.DurationMs >= _o.SlowRequestMs && !LongRunning(r);
            r.Day = days.Day(r.TimeMs);
            r.Agent = Identity.Cap(r.UserAgent, 300);
            r.AuthToken = AuthMode.Token(r.AuthType);
            if (r.Failure) r.Why = Describe(r);
            var m = _computeMemo ?? (_computeMemo = new ComputeMemo());
            if (r.FromBackEnd) r.Back = server;
            else
            {
                if (!m.HasBack || !string.Equals(r.TargetServer, m.Target, StringComparison.Ordinal)) { m.Back = Identity.ServerName(r.TargetServer); m.Target = r.TargetServer; m.HasBack = true; }
                r.Back = m.Back;
            }
            if (!m.HasKey || !string.Equals(r.Protocol, m.Protocol, StringComparison.Ordinal) || !string.Equals(r.ClientIp, m.Ip, StringComparison.Ordinal) ||
                !string.Equals(r.UserAgent, m.Agent, StringComparison.Ordinal) || !string.Equals(r.DeviceId, m.Device, StringComparison.Ordinal) ||
                !string.Equals(r.MailboxGuid, m.MailboxGuid, StringComparison.Ordinal) || !string.Equals(r.ClientInstance, m.Instance, StringComparison.Ordinal))
            {
                m.KeyRest = SessionKeyRest(r.Protocol, r.ClientIp, r.UserAgent, r.DeviceId, r.MailboxGuid, r.ClientInstance);
                m.Protocol = r.Protocol; m.Ip = r.ClientIp; m.Agent = r.UserAgent; m.Device = r.DeviceId; m.MailboxGuid = r.MailboxGuid; m.Instance = r.ClientInstance;
                m.HasKey = true;
            }
            r.KeyRest = m.KeyRest;
        }

        /// <summary>
        /// The last back-end server name and session key computed by this thread (Compute runs on the parse threads and on the apply thread): the requests
        /// of one client follow each other with the same values, and both are functions of those values only, so the previous result is given back.
        /// </summary>
        sealed class ComputeMemo
        {
            public bool HasBack, HasKey;
            public string Target, Back;
            public string Protocol, Ip, Agent, Device, MailboxGuid, Instance, KeyRest;
        }

        [ThreadStatic] static ComputeMemo _computeMemo;

        /// <summary>
        /// The entries of the last record counted in the dictionaries of one file (ParseContext.Counts): a record with the same fields as the
        /// previous one has the same keys, so its entries are those of the previous record, without the key texts and the lookups. A record with
        /// other fields builds its keys and looks them up as before (same dictionaries, same keys). Only for dictionaries nothing else changes.
        /// </summary>
        sealed class CountMemo
        {
            public string Day, Server, User, Protocol;
            public UsageAcc Usage;
            public string ActionDay, ActionServer, ActionProtocol, Action;
            public ActionAcc ActionEntry;
            public string ClientDay, ClientUser, ClientProtocol, Ip, Agent, Device, ClientServer, Auth;
            public ClientAcc Client;
            public string SuccessUser, SuccessProtocol;
            public List<long> Successes;
        }

        static bool Same(string a, string b) { return ReferenceEquals(a, b) || string.Equals(a, b, StringComparison.Ordinal); }

        /// <summary>Counts a request in usage, operations, clients and successes (by the account as given). memo: the entries of the previous record of these dictionaries (null: none).</summary>
        static void Count(AccessRecord r, string server, Dictionary<string, UsageAcc> usage, Dictionary<string, ActionAcc> actions, Dictionary<string, ClientAcc> clients, Dictionary<string, List<long>> successes, CountMemo memo = null)
        {
            UsageAcc u;
            if (memo != null && memo.Usage != null && Same(memo.Day, r.Day) && Same(memo.Server, server) && Same(memo.User, r.User) && Same(memo.Protocol, r.Protocol)) u = memo.Usage;
            else
            {
                string key = r.Day + "|" + server + "|" + r.User + "|" + r.Protocol;
                if (!usage.TryGetValue(key, out u)) { u = new UsageAcc { Day = r.Day, Server = server, User = r.User, Protocol = r.Protocol }; usage[key] = u; }
                if (memo != null) { memo.Day = r.Day; memo.Server = server; memo.User = r.User; memo.Protocol = r.Protocol; memo.Usage = u; }
            }
            u.Requests++;
            if (!r.Failure) { u.Successes++; if (r.TimeMs > u.LastSuccessMs) u.LastSuccessMs = r.TimeMs; }
            else
            {
                if (r.Outcome == "ServerError") u.ServerErrors++; else u.ClientErrors++;
                if (r.TimeMs > u.LastFailureMs) u.LastFailureMs = r.TimeMs;
            }
            if (r.Slow) u.Slow++;
            u.BytesIn += r.BytesIn; u.BytesOut += r.BytesOut; u.TotalMs += r.DurationMs;
            if (r.DurationMs > u.MaxMs) u.MaxMs = r.DurationMs;
            if (r.TimeMs < u.FirstMs) u.FirstMs = r.TimeMs;
            if (r.TimeMs >= u.LastMs) u.LastMs = r.TimeMs;
            // Address and client of the latest front-end request (back-end lines have no client address of their own).
            if (!r.FromBackEnd) u.NoteClient(r.TimeMs, r.ClientIp, r.Agent);
            if (r.Mailbox != null) u.NoteMailbox(r.TimeMs, r.Mailbox);

            string action = r.Action ?? "?";
            ActionAcc a;
            if (memo != null && memo.ActionEntry != null && Same(memo.ActionDay, r.Day) && Same(memo.ActionServer, server) && Same(memo.ActionProtocol, r.Protocol) && Same(memo.Action, action)) a = memo.ActionEntry;
            else
            {
                string ak = r.Day + "|" + server + "|" + r.Protocol + "|" + action;
                if (!actions.TryGetValue(ak, out a)) { a = new ActionAcc { Day = r.Day, Server = server, Protocol = r.Protocol ?? "Other", Action = action }; actions[ak] = a; }
                if (memo != null) { memo.ActionDay = r.Day; memo.ActionServer = server; memo.ActionProtocol = r.Protocol; memo.Action = action; memo.ActionEntry = a; }
            }
            a.Requests++;
            if (r.Failure) a.Failures++;
            if (r.Slow) a.Slow++;
            a.TotalMs += r.DurationMs; a.MaxMs = Math.Max(a.MaxMs, r.DurationMs);

            if (!r.FromBackEnd)
            {
                string agent = r.Agent ?? "", device = r.DeviceId ?? "", ip = r.ClientIp ?? "";
                ClientAcc cl;
                if (memo != null && memo.Client != null && Same(memo.ClientDay, r.Day) && Same(memo.ClientUser, r.User) && Same(memo.ClientProtocol, r.Protocol) && Same(memo.Ip, ip) &&
                    Same(memo.Agent, agent) && Same(memo.Device, device) && Same(memo.ClientServer, server) && Same(memo.Auth, r.AuthToken)) cl = memo.Client;
                else
                {
                    string ck = r.Day + "|" + r.User + "|" + r.Protocol + "|" + ip + "|" + agent + "|" + device + "|" + server + "|" + r.AuthToken;
                    if (!clients.TryGetValue(ck, out cl)) { cl = new ClientAcc { Day = r.Day, Server = server, User = r.User, Protocol = r.Protocol ?? "Other", Ip = ip, Agent = agent, DeviceId = device, Auth = r.AuthToken }; clients[ck] = cl; }
                    if (memo != null)
                    {
                        memo.ClientDay = r.Day; memo.ClientUser = r.User; memo.ClientProtocol = r.Protocol; memo.Ip = ip; memo.Agent = agent; memo.Device = device; memo.ClientServer = server;
                        memo.Auth = r.AuthToken; memo.Client = cl;
                    }
                }
                cl.Requests++;
                if (r.Failure) cl.Failures++;
                if (r.DeviceType != null) cl.DeviceType = r.DeviceType;
                cl.First = Math.Min(cl.First, r.TimeMs); cl.Last = Math.Max(cl.Last, r.TimeMs);
            }

            if (!r.Failure)
            {
                List<long> list;
                if (memo != null && memo.Successes != null && Same(memo.SuccessUser, r.User) && Same(memo.SuccessProtocol, r.Protocol)) list = memo.Successes;
                else
                {
                    string sk = r.User + "\u0001" + r.Protocol;
                    if (!successes.TryGetValue(sk, out list)) { list = new List<long>(); successes[sk] = list; }
                    if (memo != null) { memo.SuccessUser = r.User; memo.SuccessProtocol = r.Protocol; memo.Successes = list; }
                }
                list.Add(r.TimeMs);
            }
        }

        /// <summary>Parse thread: computes and counts a client access record of the file.</summary>
        void Prepare(ParseContext c, AccessRecord r)
        {
            if (c.Days == null) c.Days = new DayCache(_o.Zone);
            Compute(r, c.Days, c.Server);
            Count(r, c.Server, c.Usage, c.Actions, c.Clients, c.Successes, c.Counts);
            r.Prepared = true;
            // A record that can be written to access_event (HandleAccess: failure, slow, every request, or a watched account, which is only known
            // with the canonical account): its long texts are packed here, off the apply thread.
            if (r.TimeMs >= _o.DetailCutoffMs && (r.Failure || r.Slow || _o.StoreAllRequests || _watched.Count > 0))
            {
                r.StoredUrl = Adaptive(c, Identity.Cap(r.Url, 300));
                r.StoredErrors = Adaptive(c, r.Errors);
                r.PackedOnParse = true;
            }
        }

        /// <summary>Packed.Adaptive on a parse thread, its time in ParseContext.PackSeconds (compression on the parse threads, statistics).</summary>
        static object Adaptive(ParseContext c, string text)
        {
            if (text == null) return null;
            long mark = Stopwatch.GetTimestamp();
            object value = Packed.Adaptive(text);
            c.PackSeconds += Stopwatch.GetElapsedTime(mark).TotalSeconds;
            return value;
        }

        /// <summary>Packed.Pack on a parse thread (see Adaptive).</summary>
        static byte[] Pack(ParseContext c, string text)
        {
            if (text == null) return null;
            long mark = Stopwatch.GetTimestamp();
            byte[] value = Packed.Pack(text);
            c.PackSeconds += Stopwatch.GetElapsedTime(mark).TotalSeconds;
            return value;
        }

        /// <summary>Apply thread: the aggregates of a file, with the canonical form of the accounts, into the batch.</summary>
        void MergeAggregates(ParseContext c)
        {
            var b = _batch;
            foreach (var u in c.Usage.Values)
            {
                string user = Canonical(u.User);
                string key = u.Day + "|" + u.Server + "|" + user + "|" + u.Protocol;
                UsageAcc into;
                if (!b.Usage.TryGetValue(key, out into)) { u.User = user; b.Usage[key] = u; }
                else into.Merge(u);
            }
            foreach (var a in c.Actions.Values)
            {
                string key = a.Day + "|" + a.Server + "|" + a.Protocol + "|" + a.Action;
                ActionAcc into;
                if (!b.Actions.TryGetValue(key, out into)) b.Actions[key] = a;
                else { into.Requests += a.Requests; into.Failures += a.Failures; into.Slow += a.Slow; into.TotalMs += a.TotalMs; into.MaxMs = Math.Max(into.MaxMs, a.MaxMs); }
            }
            foreach (var cl in c.Clients.Values)
            {
                string user = Canonical(cl.User);
                string key = cl.Day + "|" + user + "|" + cl.Protocol + "|" + cl.Ip + "|" + cl.Agent + "|" + cl.DeviceId + "|" + cl.Server + "|" + cl.Auth;
                ClientAcc into;
                if (!b.Clients.TryGetValue(key, out into)) { cl.User = user; b.Clients[key] = cl; }
                else
                {
                    into.Requests += cl.Requests; into.Failures += cl.Failures; into.DeviceType = cl.DeviceType ?? into.DeviceType;
                    into.First = Math.Min(into.First, cl.First); into.Last = Math.Max(into.Last, cl.Last);
                }
            }
            foreach (var kv in c.Successes)
            {
                int sep = kv.Key.IndexOf('\u0001');
                string key = Canonical(kv.Key.Substring(0, sep)) + "|" + kv.Key.Substring(sep + 1);
                SuccessTimes list;
                if (!_successes.TryGetValue(key, out list)) { list = new SuccessTimes(); _successes[key] = list; }
                list.AddRange(kv.Value);
            }
        }

        /// <summary>
        /// Apply thread: the part of a client access record that depends on the other files (canonical account,
        /// client session, failures kept with their id for the recoveries). A record not prepared by its parse
        /// thread (IMAP, POP) is computed and counted here.
        /// </summary>
        void HandleAccess(ApplyFile f, AccessRecord r)
        {
            bool sid = _identities != null && SidForm(r.User);
            if (sid) ObserveSid(r);
            r.User = CanonicalOf(r.User, sid);
            if (!r.Prepared)
            {
                Compute(r, _days, f.Server);
                var b = _batch;
                var successes = new Dictionary<string, List<long>>(StringComparer.Ordinal);
                Count(r, f.Server, b.Usage, b.Actions, b.Clients, successes);
                foreach (var kv in successes) foreach (var t in kv.Value) AddSuccess(r.User + "|" + r.Protocol, t);
            }
            if (r.TimeMs >= _o.DetailCutoffMs) AddToSession(f, r, r.Failure, r.Slow);
            bool keepDetail = r.Failure || r.Slow || _o.StoreAllRequests || Watched(r.User, r.Mailbox);
            if (!keepDetail || r.TimeMs < _o.DetailCutoffMs) return;
            long id = InsertEvent(f, r, r.Slow ? "Slow" : r.Outcome);
            if (r.Failure && id > 0) _failures.Add(new PendingFailure { Id = id, Key = r.User + "|" + r.Protocol, TimeMs = r.TimeMs });
        }
        bool LongRunning(AccessRecord r)
        {
            return _longRunning != null && _longRunning.IsMatch(r.Protocol + "|" + (r.Action ?? "") + "|" + (r.Url ?? ""));
        }

        long InsertEvent(ApplyFile f, AccessRecord r, string outcome)
        {
            var w = _writer.InsertEvent;
            w.Set(0, r.TimeMs); w.Set(1, f.Server); w.Set(2, r.Source); w.Set(3, r.Protocol); w.Set(4, r.User); w.Set(5, r.Mailbox); w.Set(6, r.ClientIp);
            w.Set(7, r.Agent); w.Set(8, r.Method); w.Set(9, r.PackedOnParse ? r.StoredUrl : Adaptive(Identity.Cap(r.Url, 300))); w.Set(10, r.Action); w.Set(11, (long)r.Status);
            w.Set(12, r.SubStatus.HasValue ? (object)(long)r.SubStatus.Value : null); w.Set(13, r.Win32.HasValue ? (object)(long)r.Win32.Value : null);
            w.Set(14, r.BackEndStatus.HasValue ? (object)(long)r.BackEndStatus.Value : null); w.Set(15, r.ErrorCode); w.Set(16, r.TargetServer); w.Set(17, r.AuthType);
            w.Set(18, r.Routing); w.Set(19, r.BytesIn); w.Set(20, r.BytesOut); w.Set(21, r.DurationMs); w.Set(22, outcome); w.Set(23, r.RequestId); w.Set(24, r.PackedOnParse ? r.StoredErrors : Adaptive(r.Errors));
            object id = w.Scalar();
            _batch.Rows++;
            if (id == null || id is DBNull) return 0;
            f.Result.Stored++;
            return Convert.ToInt64(id);
        }

        // ---------------------------------------------------------------- recoveries

        sealed class PendingFailure { public long Id, TimeMs; public string Key; }

        readonly List<PendingFailure> _failures = new List<PendingFailure>();
        readonly Dictionary<string, SuccessTimes> _successes = new Dictionary<string, SuccessTimes>(StringComparer.Ordinal);

        /// <summary>
        /// Times of the successes of one account and protocol in a collection, in chunks of at most ChunkSize values (64 KB, below the large
        /// object heap) instead of one array that doubles in the large object heap. The first chunk grows like a list (most keys have few
        /// successes); the next ones are full chunks. Sorted chunk by chunk: the first success at or after a time is the smallest of the first
        /// value at or after it of every chunk, the value the binary search of the whole sorted list found.
        /// </summary>
        internal sealed class SuccessTimes
        {
            internal const int ChunkSize = 8192;
            readonly List<long[]> _chunks = new List<long[]>();
            int _last;   // values in the last chunk

            public long Count { get { return _chunks.Count == 0 ? 0 : (long)(_chunks.Count - 1) * ChunkSize + _last; } }

            public void Add(long t)
            {
                long[] chunk = _chunks.Count == 0 ? null : _chunks[_chunks.Count - 1];
                if (chunk == null || _last == ChunkSize) { chunk = new long[_chunks.Count == 0 ? 4 : ChunkSize]; _chunks.Add(chunk); _last = 0; }
                else if (_last == chunk.Length) { Array.Resize(ref chunk, Math.Min(ChunkSize, chunk.Length * 2)); _chunks[_chunks.Count - 1] = chunk; }
                chunk[_last++] = t;
            }

            public void AddRange(List<long> times) { foreach (long t in times) Add(t); }

            public void Sort()
            {
                for (int c = 0; c < _chunks.Count; c++) Array.Sort(_chunks[c], 0, c == _chunks.Count - 1 ? _last : ChunkSize);
            }

            /// <summary>After Sort: the smallest time at or after t; false when there is none.</summary>
            public bool FirstAtOrAfter(long t, out long found)
            {
                bool any = false; found = 0;
                for (int c = 0; c < _chunks.Count; c++)
                {
                    int n = c == _chunks.Count - 1 ? _last : ChunkSize;
                    int i = Array.BinarySearch(_chunks[c], 0, n, t);
                    if (i < 0) i = ~i;
                    if (i < n && (!any || _chunks[c][i] < found)) { found = _chunks[c][i]; any = true; }
                }
                return any;
            }
        }

        void AddSuccess(string key, long t)
        {
            SuccessTimes list;
            if (!_successes.TryGetValue(key, out list)) { list = new SuccessTimes(); _successes[key] = list; }
            list.Add(t);
        }

        /// <summary>Failures of the last two days not recovered yet: a success of this collection can recover them.</summary>
        void LoadPendingFailures()
        {
            if (_store.ReadOnly) return;
            using (var c = _store.Command("SELECT id, user, protocol, time_ms FROM access_event WHERE outcome <> 'Success' AND recovered_ms IS NULL AND time_ms >= @since;"))
            {
                c.Parameters.AddWithValue("@since", _o.NowMs - 2 * 86400000L);
                using (var r = c.ExecuteReader())
                    while (r.Read()) if (!r.IsDBNull(1)) _failures.Add(new PendingFailure { Id = r.GetInt64(0), Key = r.GetString(1) + "|" + (r.IsDBNull(2) ? "" : r.GetString(2)), TimeMs = r.GetInt64(3) });
            }
        }

        /// <summary>
        /// A failure followed, within the recovery window, by a success of the same user and protocol (on any server)
        /// is recovered at the time of the first such success. Computed once all files are read, so that the order in
        /// which the files were read does not matter.
        /// </summary>
        List<long[]> ResolveRecoveries()
        {
            var recovered = new List<long[]>();
            foreach (var list in _successes.Values) list.Sort();
            foreach (var f in _failures)
            {
                SuccessTimes list;
                long success;
                if (!_successes.TryGetValue(f.Key, out list) || list.Count == 0) continue;
                if (list.FirstAtOrAfter(f.TimeMs, out success) && success - f.TimeMs <= _o.RecoveryWindowMs) recovered.Add(new[] { f.Id, success });
            }
            return recovered;
        }

        /// <summary>
        /// Writes the back-end connections and the recoveries found during the collection, then renames the rows written under a SID before its
        /// evidence arrived. Call once, after the last file.
        /// </summary>
        public long Complete()
        {
            // Rules that changed without any commit of this collection (nothing new to read), or learnt items an interrupted collection left:
            // written, and the rows they change reconciled.
            FinishMailFlowRules(true);
            CompleteBackEnd();
            var recovered = ResolveRecoveries();
            _failures.Clear();
            _successes.Clear();
            RecoveredCount = 0;
            if (recovered.Count > 0)
                using (var tx = _store.Begin())
                using (var c = _store.Command("UPDATE access_event SET recovered_ms=@r WHERE id=@id AND recovered_ms IS NULL;", tx))
                {
                    var pr = c.Parameters.Add("@r", SqliteType.Integer); var pid = c.Parameters.Add("@id", SqliteType.Integer);
                    long n = 0;
                    foreach (var x in recovered) { pid.Value = x[0]; pr.Value = x[1]; n += c.ExecuteNonQuery(); }
                    tx.Commit();
                    RecoveredCount = n;
                }
            ApplyResolvedIdentities();
            ReportIdentityWarnings();
            return RecoveredCount;
        }

        // ---------------------------------------------------------------- aggregates of a batch

        void FlushUsage()
        {
            var w = _writer.Usage;
            foreach (var u in _batch.Usage.Values)
            {
                w.Set(0, u.Day); w.Set(1, u.Server); w.Set(2, u.User); w.Set(3, u.Protocol ?? "Other"); w.Set(4, u.Mailbox); w.Set(5, u.Requests); w.Set(6, u.Successes);
                w.Set(7, u.ClientErrors); w.Set(8, u.ServerErrors); w.Set(9, u.BytesIn); w.Set(10, u.BytesOut); w.Set(11, u.TotalMs); w.Set(12, u.MaxMs);
                w.Set(13, u.FirstMs); w.Set(14, u.LastMs); w.Set(15, u.LastSuccessMs); w.Set(16, u.LastFailureMs); w.Set(17, u.ClientIp); w.Set(18, u.UserAgent); w.Set(19, u.Slow);
                w.Set(20, u.ClientIp != null || u.UserAgent != null ? (object)u.ClientMs : null); w.Set(21, u.Mailbox != null ? (object)u.MailboxMs : null);
                w.Run();
            }
            _batch.Usage.Clear();
        }

        // ================================================================ SMTP protocol logs

        sealed class SmtpLine { public long Time; public string Tag, Data, Context; }

        sealed class SmtpTxn
        {
            public long StartMs, EndMs, RcptCount;
            public string MailFrom, MessageId, InternalId, Response, LastError;
            public readonly StringBuilder Rcpts = new StringBuilder();   // at most RcptTextMax characters: what is stored is capped to 4000
            public List<SmtpLine> Lines = new List<SmtpLine>();
            public List<SmtpLine> LeadIn;   // lines between the end of the previous transaction and this MAIL FROM
            public int Index;               // ordinal in its session, kept or not
            public int LineCount;           // lead-in and body lines, also those the caps dropped
            public bool DataSent;
            public bool Kept;     // within the retention and not of the system: decided once, at its MAIL
            public MailRef Ref;   // where its MAIL is in the authentication evidence (not valid: not observed)
        }

        const int RcptTextMax = 4001, TranscriptTextMax = 12001, GapLineMax = 40, OpeningCharMax = 4000, TranscriptCharMax = 12000;

        sealed class SmtpSession
        {
            public string Id, Connector, Local, Remote, Helo, Tls, Auth;
            public string ProxyIp, ProxyPort, ProxyHelo;   // XPROXY: client submission proxied by a front end
            public bool Proxied;                          // front end: the session was handed over to a mailbox server
            public long StartMs, LastMs, StartOffset;
            public int Lines;
            public SmtpAuthTracker Tracker;
            public AuthFragment Head;                     // what the parts of the evidence say of the session
            public long Spooled;                          // number of the session in the spool
            public int Txns, KeptTxns, SpooledTxns;       // transactions seen, kept, numbered for the spool
            public int MailTxns;                          // kept transactions that ended with a 2xx answer to the message: mail accepted or sent
            // A transcript is the opening of the session, the part of the conversation of one transaction and the closing: the lines of the other
            // transactions are only counted. Opening: before the first MAIL FROM. Gap: since the end of the latest transaction (it becomes the
            // lead-in of the next one, or the closing of the session).
            public List<SmtpLine> Opening = new List<SmtpLine>(), Gap = new List<SmtpLine>();
            public int GapCount;                          // lines of the gap, also those the cap dropped
            public List<int> TxLines = new List<int>();   // lines (lead-in and body) of every transaction, kept or not
            public int TxIndex;                           // ordinal of the next transaction, kept or not
            public SmtpTxn Current;
            // The latest kept transaction waits here until the next one or the end of the session (its transcript needs the final closing);
            // the earlier ones are in the spool with their raw body (RawBodies), packed at the end of the session.
            public SmtpSpoolTx Pending;
            public int PendingOrd, RawBodies;
            public bool Opened;                           // the session was opened ('+') in this file: only those are counted
            public string TlsDetail;                      // cipher, key exchange and hash of the latest negotiation (OnSmtpTlsLine)
            public LinkedListNode<SmtpSession> OpenNode;  // place among the sessions still open (SmtpConnectionStats)
            public SmtpSession OpenPrev, OpenNext;        // place among the sessions not ended yet (SmtpCounting)
            public bool Unended;
            public long LinesBefore;                      // the lines counted before the first line of the session
            public long LastOffset;                       // offset of the start of the last line of the session read so far
            public bool Counted;                          // the last lines of a session that an earlier read counted whole: nothing of it is counted again
        }

        /// <summary>A session that was counted whole by this read (or by an earlier one, Carried) and may have lines after the position the next read starts at.</summary>
        internal struct StraddleSession { public string Id; public long Start, Last; public bool Carried; }

        /// <summary>The most sessions of a file remembered for the next read (SmtpStraddle); more are read as before, and counted by a diagnostic.</summary>
        const int SmtpStraddleCap = 1024;

        /// <summary>
        /// The lines of an SMTP file are counted when the read position leaves them behind. A read that ends while sessions are open stops the position
        /// at the first of them, and the next read starts there: what starts before that position is counted by this read, what starts at or after it by the
        /// next one. A count that starts after a session that is not ended yet waits for the end of the file.
        /// </summary>
        sealed class SmtpCounting
        {
            public struct Waiting { public long Start, Lines; public string Reason; }   // Reason null: kept lines

            public SmtpSession First, Last;
            public readonly List<Waiting> Pending = new List<Waiting>();

            public void Add(SmtpSession s)
            {
                s.OpenPrev = Last; s.OpenNext = null; s.Unended = true;
                if (Last != null) Last.OpenNext = s; else First = s;
                Last = s;
            }

            public void Remove(SmtpSession s)
            {
                if (!s.Unended) return;
                s.Unended = false;
                if (s.OpenPrev != null) s.OpenPrev.OpenNext = s.OpenNext; else First = s.OpenNext;
                if (s.OpenNext != null) s.OpenNext.OpenPrev = s.OpenPrev; else Last = s.OpenPrev;
                s.OpenPrev = s.OpenNext = null;
            }
        }

        /// <summary>Counts lines (noise of a reason, or kept lines for a null reason) that start at an offset of the file: now, or at the end of the read when a session that started earlier is not ended.</summary>
        static void CountLines(ParseContext c, long start, string reason, long lines)
        {
            var k = c.Counting;
            if (k.First != null && k.First.StartOffset < start) k.Pending.Add(new SmtpCounting.Waiting { Start = start, Reason = reason, Lines = lines });
            else if (reason == null) c.Result.Kept += lines;
            else Noise(c, reason, lines);
        }

        /// <summary>
        /// A session that ends while a session started after it is still open may have lines after the position that the next read starts at (the first session still open at the
        /// end of this read). This read counts the session whole; the next read finds its last lines there, as a session of their own: the ids are kept per file (SmtpStraddle)
        /// so that those lines are not counted a second time.
        /// </summary>
        static void NoteStraddle(ParseContext c, SmtpSession s)
        {
            var open = c.Counting;
            // Nothing straddles a position unless a session that is still open started no later than the last line of this one, and a session counted by this read
            // starts before it. The last lines of a session that an earlier read counted are at the position of this read, or after it: they stay with it.
            if (open.First == null || s.LastOffset < open.First.StartOffset) return;
            if (!s.Counted && open.Last.StartOffset <= s.StartOffset) return;
            var list = c.StraddleCandidates;
            if (list == null) { list = new List<StraddleSession>(); c.StraddleCandidates = list; }
            if (list.Count >= 32 && open.First != null) { long from = open.First.StartOffset; list.RemoveAll(x => x.Last < from); }
            if (list.Count >= SmtpStraddleCap) { c.StraddleDropped++; return; }
            list.Add(new StraddleSession { Id = s.Id, Start = s.StartOffset, Last = s.LastOffset, Carried = s.Counted });
        }

        /// <summary>The ids that the next read needs: the sessions counted by this read that start before its end position and have a line at or after it, and those that an earlier read counted whose last lines are still at or after it.</summary>
        static void SetStraddle(ParseContext c, long position)
        {
            var list = c.StraddleCandidates;
            if (list == null) return;
            var ids = new List<string>();
            foreach (var x in list) if ((x.Carried || x.Start < position) && x.Last >= position && !ids.Contains(x.Id)) ids.Add(x.Id);
            if (ids.Count > 0) c.StraddleOut = ids.ToArray();
        }

        /// <summary>The counts of a session, unless an earlier read of the file (read again from its start) counted it.</summary>
        static void CountSession(ParseContext c, SmtpSession s, string reason, long lines)
        {
            if (s.Counted) return;
            if (s.StartOffset < c.ConnectionsCountedTo && s.StartMs <= c.ConnectionsCountedToMs) return;
            CountLines(c, s.StartOffset, reason, lines);
        }

        SmtpSession StartSmtpSession(ParseContext c, string direction, bool receive, string sid, long t, long start)
        {
            if (c.Spool == null) c.Spool = new SmtpSpool(c.SpoolFolder);
            var s = new SmtpSession { Id = sid, StartMs = t, StartOffset = start, Spooled = c.Spool.NewSession() };
            s.Head = new AuthFragment { Server = c.Server, Direction = direction, Role = c.Role ?? "", SessionId = sid, SourceKey = Store.FileKey(c.Server, c.Path), FirstOffset = start, FirstMs = t };
            s.Tracker = new SmtpAuthTracker(receive, s.Head, c.Spool, s.Spooled);
            if (c.Connections != null) c.Connections.Started(s);
            c.Counting.Add(s);
            return s;
        }

        /// <summary>
        /// SMTP protocol logs are read session by session. A session without any mail transaction
        /// (connect, banner, EHLO, QUIT: load balancer probes, port scanners, monitoring) is noise.
        /// Sessions still open at the end of the active file are not written: the read position stays
        /// at their first line so that the next collection reads them complete.
        /// </summary>
        long ParseSmtp(ParseContext c, string direction)
        {
            var sessions = new Dictionary<string, SmtpSession>(StringComparer.Ordinal);
            long offset = c.StartOffset, lineStart = offset, fileLastMs = 0;
            int iTime = -1, iConn = -1, iSess = -1, iLocal = -1, iRemote = -1, iEvt = -1, iData = -1, iCtx = -1, iSeq = -1;
            Action bind = () =>
            {
                var m = c.Map;
                iTime = m.Index("date-time"); iConn = m.Index("connector-id"); iSess = m.Index("session-id"); iLocal = m.Index("local-endpoint");
                iRemote = m.Index("remote-endpoint"); iEvt = m.Index("event"); iData = m.Index("data"); iCtx = m.Index("context"); iSeq = m.Index("sequence-number");
            };
            if (c.Map.Load(c.Fields)) bind();
            c.Counting = new SmtpCounting();
            bool receive = direction == "Receive";
            bool active = _o.NowMs - c.LastWriteMs < _o.SmtpIdleMs;
            if (_o.SmtpConnectionCounts) c.Connections = new SmtpConnectionStats(active, c.ConnectionsCountedTo, c.ConnectionsCountedToMs);
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                long start = lineStart;
                lineStart = line.NextOffset;
                offset = line.NextOffset;
                // A file read again from its start counts again neither the lines of the earlier read nor the lines it logged no later than its latest time.
                bool counted = start >= c.ConnectionsCountedTo;
                if (counted) c.Result.Lines++;
                if (line.Length == 0) { if (counted) CountLines(c, start, line.Oversized ? LogLine.TooLong : "Empty line", 1); continue; }
                if (line.First == '#')
                {
                    if (line.StartsWith("#Fields:")) { string text = line.Text(); c.Map.Load(text); c.Fields = text; bind(); }
                    if (counted) CountLines(c, start, "Header", 1);
                    continue;
                }
                if (iSess < 0 || iEvt < 0) { if (counted) CountLines(c, start, "No #Fields header", 1); continue; }
                c.Split.Split(line, ',');
                long t;
                if (!c.Split.TryTime(iTime, out t)) { if (counted) CountLines(c, start, "Unreadable line", 1); continue; }
                if (!counted && t > c.ConnectionsCountedToMs) { counted = true; c.Result.Lines++; }
                Seen(c, t);
                if (t > fileLastMs) fileLastMs = t;
                string sid = c.Split.Get(iSess) ?? "";
                string evt = c.Split.GetRaw(iEvt) ?? "";
                string data = c.Split.Get(iData) ?? "";
                string ctx = c.Split.Get(iCtx) ?? "";
                long seq = c.Split.GetLong(iSeq, -1);
                SmtpSession s;
                if (evt == "+")
                {
                    if (sessions.TryGetValue(sid, out s)) EmitSession(c, s, direction);
                    if (c.Straddle != null) c.Straddle.Remove(sid);
                    s = StartSmtpSession(c, direction, receive, sid, t, start);
                    s.Opened = true;
                    s.LinesBefore = c.Result.Lines - (counted ? 1 : 0);
                    sessions[sid] = s;
                }
                else if (!sessions.TryGetValue(sid, out s))
                {
                    s = StartSmtpSession(c, direction, receive, sid, t, start);
                    s.LinesBefore = c.Result.Lines - (counted ? 1 : 0);
                    // The last lines of a session that the read before this one counted whole.
                    s.Counted = c.Straddle != null && c.Straddle.Contains(sid);
                    sessions[sid] = s;
                }
                s.Lines++;
                s.LastMs = t;
                s.LastOffset = start;
                if (s.Connector == null) { s.Connector = c.Split.Get(iConn); s.Head.Connector = s.Connector; }
                if (s.Local == null) { s.Local = c.Split.Get(iLocal); s.Head.LocalEp = s.Local; }
                if (s.Remote == null) { s.Remote = c.Split.Get(iRemote); s.Head.RemoteEp = s.Remote; }
                bool command = receive ? evt == "<" : evt == ">";
                bool response = receive ? evt == ">" : evt == "<";
                // What is stored of the line has no AUTH payload nor challenge; the commands below read the line as logged and keep none of it.
                string cleanData, cleanCtx;
                bool payload;
                s.Tracker.Line(evt, command, response, t, seq, start, data, ctx, out cleanData, out cleanCtx, out payload);
                var entry = new SmtpLine { Time = t, Tag = command ? "C:" : response ? "S:" : evt, Data = cleanData, Context = cleanCtx };
                // MAIL FROM opens a new transaction: its line is added to that transaction below.
                bool opensTransaction = command && !payload && data.TrimStart().StartsWith("MAIL FROM:", StringComparison.OrdinalIgnoreCase);
                // A front end that reuses a cached connection announces the next proxied session while the previous transaction is over: the
                // line belongs to what follows that transaction, not to its body.
                if (evt == "*" && s.Current != null && s.Current.EndMs != 0 && JoinedContains(data, ctx, "Proxying inbound session")) FinishTxn(c, s, direction);
                if (!opensTransaction)
                {
                    List<SmtpLine> target;
                    int cap;
                    if (s.Current != null) { target = s.Current.Lines; cap = _o.MaxTranscriptLines; s.Current.LineCount++; }
                    else if (s.TxIndex == 0) { target = s.Opening; cap = _o.MaxTranscriptLines; }
                    else { target = s.Gap; cap = GapLineMax; s.GapCount++; }
                    if (target.Count < cap) target.Add(entry);
                }

                if (evt == "*")
                {
                    // The rules read data, a space and context as one text. That text is only built for the lines a pattern can match: TlsRx needs
                    // "SP_PROT_" (that case; no space in the pattern, so in data or in context), InternetIdRx a '<' (may follow the space between them).
                    string text = null;
                    if (data.IndexOf("SP_PROT_", StringComparison.Ordinal) >= 0 || ctx.IndexOf("SP_PROT_", StringComparison.Ordinal) >= 0)
                    {
                        text = data + " " + ctx;
                        var tls = TlsRx.Match(text);
                        if (tls.Success)
                        {
                            s.Tls = tls.Groups[1].Value + " " + tls.Groups[2].Value + "." + tls.Groups[3].Value;
                            NotifyTlsLine(c, s, text);
                        }
                    }
                    if (s.Current != null && s.Current.MessageId == null && (data.IndexOf('<') >= 0 || ctx.IndexOf('<') >= 0))
                    {
                        var id = InternetIdRx.Match(text ?? (text = data + " " + ctx));
                        if (id.Success) s.Current.MessageId = "<" + id.Groups[1].Value + ">";
                    }
                    if (JoinedContains(data, ctx, "Proxy session was successfully set up")) s.Proxied = true;
                }
                else if (command && !payload)
                {
                    string cmd = data.TrimStart();
                    string up = cmd.ToUpperInvariant();
                    if (up.StartsWith("EHLO ") || up.StartsWith("HELO ")) { s.Helo = cmd.Substring(5).Trim(); s.Head.Helo = s.Helo; }
                    else if (up.StartsWith("XPROXY "))
                    {
                        // Client submission (587) proxied by a front end: the real client is in XPROXY.
                        foreach (var part in cmd.Substring(7).Split(' '))
                        {
                            int eq = part.IndexOf('=');
                            if (eq <= 0) continue;
                            string k = part.Substring(0, eq).ToUpperInvariant(), v = part.Substring(eq + 1);
                            if (k == "IP") s.ProxyIp = v; else if (k == "PORT") s.ProxyPort = v; else if (k == "DOMAIN") s.ProxyHelo = v;
                        }
                    }
                    else if (up.StartsWith("STARTTLS")) { if (s.Tls == null) s.Tls = "STARTTLS"; }
                    else if (up.StartsWith("AUTH ") || up.StartsWith("X-EXPS")) s.Auth = s.Tracker.LastMechanism;
                    else if (up.StartsWith("MAIL FROM:"))
                    {
                        FinishTxn(c, s, direction);
                        s.Current = new SmtpTxn { StartMs = t, MailFrom = Identity.SmtpAddress(cmd.Substring(10)) };
                        s.Current.Kept = t >= _o.RetentionCutoffMs && !IsSystemAddress(s.Current.MailFrom);
                        s.Current.Ref = s.Tracker.Mail(t, seq, start, s.Current.Kept);
                        s.Current.LeadIn = s.Gap; s.Current.LineCount = s.GapCount + 1; s.Current.Index = s.TxIndex++;
                        s.Gap = new List<SmtpLine>(); s.GapCount = 0;
                        s.Current.Lines.Add(entry);
                    }
                    else if (up.StartsWith("RCPT TO:"))
                    {
                        if (s.Current != null)
                        {
                            var rcpts = s.Current.Rcpts;
                            if (rcpts.Length < RcptTextMax)
                            {
                                if (s.Current.RcptCount > 0) rcpts.Append(';');
                                rcpts.Append(Identity.SmtpAddress(cmd.Substring(8)));
                                if (rcpts.Length > RcptTextMax) rcpts.Length = RcptTextMax;
                            }
                            s.Current.RcptCount++;
                        }
                    }
                    else if (up.StartsWith("DATA") || up.StartsWith("BDAT")) { if (s.Current != null) s.Current.DataSent = true; }
                    else if (up.StartsWith("RSET") || up.StartsWith("QUIT")) FinishTxn(c, s, direction);
                }
                else if (response && s.Current != null)
                {
                    string code = data.Length >= 3 ? data.Substring(0, 3) : data;
                    if (code.StartsWith("4") || code.StartsWith("5")) s.Current.LastError = data;
                    if (s.Current.DataSent && code != "354")
                    {
                        s.Current.Response = data;
                        s.Current.EndMs = t;
                        var q = QueuedRx.Match(data);
                        if (q.Success) { s.Current.MessageId = "<" + q.Groups[1].Value + ">"; s.Current.InternalId = q.Groups[2].Value; }
                        else if (s.Current.MessageId == null && code.StartsWith("2"))
                        {
                            // Delivery to a mailbox server (port 475): "250 2.0.0 OK <message-id> [Hostname=...]".
                            var id = AcceptedIdRx.Match(data);
                            if (id.Success) s.Current.MessageId = "<" + id.Groups[1].Value + ">";
                        }
                    }
                }
                if (evt == "-") { EmitSession(c, s, direction); sessions.Remove(sid); }
            }
            long safe = offset;
            SmtpSession holding = null;
            List<SmtpSession> idle = null;
            foreach (var s in sessions.Values)
            {
                if (active && fileLastMs - s.LastMs < _o.SmtpIdleMs) { if (s.StartOffset < safe) { safe = s.StartOffset; holding = s; } }
                else { if (idle == null) idle = new List<SmtpSession>(); idle.Add(s); }
            }
            if (idle != null) foreach (var s in idle) EmitSession(c, s, direction);
            // The next read starts at the position: it counts what starts there or later; this one counts what starts before.
            foreach (var w in c.Counting.Pending)
                if (w.Start < safe) { if (w.Reason == null) c.Result.Kept += w.Lines; else Noise(c, w.Reason, w.Lines); }
            c.Counting.Pending.Clear();
            if (holding != null) { c.Result.Lines = holding.LinesBefore; SetStraddle(c, safe); }
            if (c.Connections != null) c.Connections.Finish(safe);
            return safe;
        }

        /// <summary>
        /// (a + " " + b).IndexOf(phrase, OrdinalIgnoreCase) >= 0 without joining them: the phrase is in a, in b, or across the space between
        /// them (only a space matches a space), the part before one of its spaces ending a and the part after it starting b.
        /// </summary>
        static bool JoinedContains(string a, string b, string phrase)
        {
            if (a.IndexOf(phrase, StringComparison.OrdinalIgnoreCase) >= 0 || b.IndexOf(phrase, StringComparison.OrdinalIgnoreCase) >= 0) return true;
            for (int k = phrase.IndexOf(' '); k >= 0; k = phrase.IndexOf(' ', k + 1))
                if (a.AsSpan().EndsWith(phrase.AsSpan(0, k), StringComparison.OrdinalIgnoreCase) && b.AsSpan().StartsWith(phrase.AsSpan(k + 1), StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        /// <summary>
        /// A mail transaction of the session is finished: what is stored of it is computed here (parse thread) and goes to the spool, at the latest
        /// with the next transaction or the end of the session (only the latest one waits in memory: its transcript needs the final preamble).
        /// A transaction that is not kept (older than the retention, or of the system) only counts.
        /// </summary>
        void FinishTxn(ParseContext c, SmtpSession s, string direction)
        {
            var x = s.Current;
            if (x == null) return;
            s.Current = null;
            s.Txns++;
            s.TxLines.Add(x.LineCount);
            if (!x.Kept) return;   // x.StartMs < RetentionCutoffMs or IsSystemAddress(x.MailFrom), as decided at its MAIL
            s.KeptTxns++;
            var t = new SmtpSpoolTx
            {
                StartMs = x.StartMs, EndMs = x.EndMs, Rcpts = x.RcptCount, MailFrom = x.MailFrom, RcptText = x.Rcpts.ToString(), MessageId = x.MessageId, InternalId = x.InternalId,
                Status = TxnStatus(x, direction), Response = Identity.Cap(x.Response ?? x.LastError, 500),
                Index = x.Index,
                Body = x.StartMs >= _o.DetailCutoffMs ? TranscriptText(x.LeadIn) + TranscriptText(x.Lines) : null
            };
            if (x.Ref.Valid) { t.Part = x.Ref.Part; t.Position = x.Ref.Position; }
            // The values the apply thread binds. Both are the same for the text as logged and for the text as the spool gives it back (UTF-8:
            // a lone surrogate and U+FFFD have the same bytes, and the same length in characters).
            t.PackedResponse = Adaptive(c, t.Response);
            t.MessageHash = Store.MessageHash(t.MessageId);
            if (t.Status == "Accepted" || t.Status == "Sent") s.MailTxns++;
            if (s.Pending != null) SpoolPending(c, s);
            s.Pending = t;
            s.PendingOrd = s.SpooledTxns++;
        }

        /// <summary>The transaction waiting in memory goes to the spool before the end of its session: with its raw body, packed at the end.</summary>
        static void SpoolPending(ParseContext c, SmtpSession s)
        {
            if (s.Pending.Body != null) s.RawBodies++;
            c.Spool.AddTx(s.Spooled, s.PendingOrd, s.Pending);
            s.Pending = null;
        }

        /// <summary>The stored transcript of a transaction: Pack(Cap(text, 12000)), the text exactly as the spool would give it back to the apply thread.</summary>
        static byte[] PackTranscript(ParseContext c, string composed)
        {
            return Pack(c, Identity.Cap(SpoolText(composed), TranscriptCharMax));
        }

        /// <summary>"[2 earlier transactions, 31 lines omitted]": what stands for the transactions of the session that are not this one.</summary>
        static string Omitted(int transactions, string which, long lines)
        {
            return "[" + transactions.ToString(System.Globalization.CultureInfo.InvariantCulture) + " " + which + " transaction" + (transactions == 1 ? "" : "s") + ", " +
                lines.ToString(System.Globalization.CultureInfo.InvariantCulture) + " line" + (lines == 1 ? "" : "s") + " omitted]\n";
        }

        /// <summary>
        /// The text of one transaction of a session: opening, marker of the earlier transactions, lead-in and body (body), marker of the later ones,
        /// closing. Over the cap, the closing goes first, then the end of the opening; the cap itself then cuts the end of the body.
        /// </summary>
        internal static string ComposeTranscript(string opening, string closing, int index, List<int> txLines, string body)
        {
            long before = 0, after = 0;
            for (int i = 0; i < txLines.Count; i++) { if (i < index) before += txLines[i]; else if (i > index) after += txLines[i]; }
            int later = txLines.Count - index - 1;
            string middle = (index > 0 ? Omitted(index, "earlier", before) : "") + body + (later > 0 ? Omitted(later, "later", after) : "");
            if (opening.Length + middle.Length + closing.Length <= TranscriptCharMax) return opening + middle + closing;
            if (opening.Length + middle.Length <= TranscriptCharMax) return opening + middle;
            const string cut = "[opening truncated]\n";
            int keep = Math.Max(0, TranscriptCharMax - middle.Length - cut.Length);
            if (keep >= opening.Length) return opening + middle;
            int end = keep == 0 ? 0 : opening.LastIndexOf('\n', keep - 1) + 1;
            return opening.Substring(0, end) + cut + middle;
        }

        /// <summary>A text as the spool gives it back (written and read as UTF-8): a lone surrogate becomes U+FFFD; unchanged without surrogates.</summary>
        internal static string SpoolText(string text)
        {
            if (text == null) return null;
            foreach (char ch in text) if (char.IsSurrogate(ch)) return Encoding.UTF8.GetString(Encoding.UTF8.GetBytes(text));
            return text;
        }

        static string TxnStatus(SmtpTxn x, string direction)
        {
            string r = x.Response ?? "";
            if (r.StartsWith("2")) return direction == "Receive" ? "Accepted" : "Sent";
            if (r.StartsWith("5")) return "Rejected";
            if (r.StartsWith("4")) return "Deferred";
            if (x.LastError != null) return x.LastError.StartsWith("5") ? "Rejected" : "Deferred";
            return "Incomplete";
        }

        /// <summary>One smtp_transaction row per mail transaction of the session (columns of Writer.InsertSmtp).</summary>
        void EmitSession(ParseContext c, SmtpSession s, string direction)
        {
            c.Counting.Remove(s);
            NoteStraddle(c, s);
            FinishTxn(c, s, direction);
            // The opening and the closing are final: the transcripts of the kept transactions are packed now (parse thread), the apply thread only binds them.
            if (s.SpooledTxns > 0)
            {
                string opening = SpoolText(TranscriptText(s.Opening)), closing = SpoolText(TranscriptText(s.Gap));
                if (opening.Length > OpeningCharMax) opening = opening.Substring(0, opening.LastIndexOf('\n', OpeningCharMax - 1) + 1) + "[opening truncated]\n";
                var txLines = s.TxLines;
                if (s.RawBodies > 0) c.Spool.PackTranscripts(s.Spooled, (index, body) => PackTranscript(c, ComposeTranscript(opening, closing, index, txLines, body)));
                var last = s.Pending;
                if (last != null)
                {
                    if (last.Body != null) last.PackedTranscript = PackTranscript(c, ComposeTranscript(opening, closing, last.Index, txLines, last.Body));
                    c.Spool.AddTx(s.Spooled, s.PendingOrd, last);
                    s.Pending = null;
                }
            }
            // Authentication evidence: a front-end session that only proxied the client has no transaction, but its proof is
            // what a mailbox server needs to show who the transaction was submitted by.
            long parts = s.Tracker.Finish(_o.RetentionCutoffMs);
            if (parts == 0) c.Spool.Drop(s.Spooled);
            if (parts > 0 || s.SpooledTxns > 0)
            {
                c.Spool.Finish(s.Spooled, new SmtpSpoolSession
                {
                    Id = s.Spooled, Parts = parts, Txns = s.SpooledTxns, SessionId = s.Id, Connector = s.Connector, Local = s.Local, Remote = s.Remote, Helo = s.Helo, Tls = PackTls(s.Tls, s.TlsDetail), Auth = s.Auth,
                    ProxyIp = s.ProxyIp, ProxyPort = s.ProxyPort, ProxyHelo = s.ProxyHelo
                });
            }
            NotifySessionEnd(c, s, direction, s.Txns == 0 ? (s.Proxied ? SessionProxied : SessionWithoutMail) : s.KeptTxns == 0 ? SessionProbeOrSystem : s.MailTxns > 0 ? SessionWithMail : SessionWithoutMail);
            if (s.Txns == 0)
            {
                if (s.Proxied) { CountSession(c, s, "Client submission proxied to a mailbox server (recorded there)", s.Lines); return; }
                string ip = s.Remote ?? "";
                int colon = ip.LastIndexOf(':');
                if (colon > 0) ip = ip.Substring(0, colon);
                long known;
                string reason = "Connection without message (" + ip + ")";
                if (!c.Result.NoiseReasons.TryGetValue(reason, out known) && c.Result.NoiseReasons.Count > 40) reason = "Connection without message (other addresses)";
                CountSession(c, s, reason, s.Lines);
                return;
            }
            CountSession(c, s, s.KeptTxns > 0 ? null : "Probe or system message (SMTP)", s.Lines);
        }

        /// <summary>The transcript lines as text, at most what the cap of the stored transcript needs (12000 characters and one more).</summary>
        string TranscriptText(List<SmtpLine> lines)
        {
            var sb = new StringBuilder();
            // TimeUtil.Format(time, zone, "HH:mm:ss.fff") once per second of the lines: a zone offset is a whole number of minutes, so the lines of one
            // UTC second share their local "HH:mm:ss" and the milliseconds are those of the UTC time.
            long second = long.MinValue;
            string clock = null;
            foreach (var l in lines)
            {
                long ms = l.Time % 1000; if (ms < 0) ms += 1000;
                if (l.Time - ms != second) { second = l.Time - ms; clock = TimeUtil.Format(second, _o.Zone, "HH:mm:ss"); }
                sb.Append(clock).Append('.').Append((char)('0' + ms / 100)).Append((char)('0' + ms / 10 % 10)).Append((char)('0' + ms % 10));
                sb.Append(' ').Append(l.Tag).Append(' ').Append(l.Data);
                if (!string.IsNullOrEmpty(l.Context)) sb.Append("  [").Append(l.Context).Append(']');
                sb.Append('\n');
                if (sb.Length > TranscriptTextMax) break;
            }
            if (sb.Length > TranscriptTextMax) sb.Length = TranscriptTextMax;
            return sb.ToString();
        }

        /// <summary>
        /// One smtp_transaction row of a spooled transaction (columns of Writer.InsertSmtp). fragment: the evidence part of its MAIL, when it has one.
        /// The response and the transcript were packed by the parse thread (FinishTxn, EmitSession).
        /// </summary>
        object[] SmtpRow(string server, string role, string direction, SmtpSpoolSession s, SmtpSpoolTx x, long? fragment)
        {
            string remote, helo, auth;
            if (s.ProxyIp != null)
            {
                // Show the real client of a proxied submission, not the front end that relayed it.
                remote = s.ProxyIp + (s.ProxyPort != null ? ":" + s.ProxyPort : "");
                helo = s.ProxyHelo;
                auth = "Authenticated client (proxied by " + (Identity.ServerName(s.Helo) ?? "front end") + ")";
            }
            else { remote = s.Remote; helo = s.Helo; auth = s.Auth; }
            // The authenticated user is resolved when the batch is applied: here only the place of the MAIL in the evidence.
            object fragmentId = null, sequence = null, source = null, result = null;
            if (direction != "Receive") source = SmtpAuth.NotApplicable;
            else if (fragment.HasValue) { fragmentId = fragment.Value; sequence = x.Position; }
            else { source = SmtpAuth.Missing; result = SmtpAuth.Unknown; }
            return new object[] {
                x.StartMs, x.EndMs > 0 ? (object)x.EndMs : null, server, direction, role, s.Connector, s.SessionId, s.Local, remote, helo, TlsVersionOf(s.Tls), auth,
                x.MailFrom, x.Rcpts, Identity.Cap(x.RcptText, 4000), x.MessageId, x.InternalId, x.Status, x.PackedResponse, x.PackedTranscript,
                fragmentId, sequence, source, result };
        }

        // ================================================================ message tracking

        static readonly string[] TrackingNames = { "date-time", "client-ip", "client-hostname", "server-ip", "server-hostname", "source-context", "connector-id", "source",
            "event-id", "internal-message-id", "message-id", "network-message-id", "recipient-address", "recipient-status", "total-bytes",
            "recipient-count", "related-recipient-address", "reference", "message-subject", "sender-address", "return-path", "message-info",
            "directionality", "log-id" };

        /// <summary>One message_event row per tracking event of a real message (columns of Writer.InsertMessage: msg_hash at index 25, custom_data at index 26, null unless OnTrackingRow sets it).</summary>
        long ParseTracking(ParseContext c)
        {
            long offset = c.StartOffset;
            var idx = new int[TrackingNames.Length];
            Action bind = () =>
            {
                for (int i = 0; i < TrackingNames.Length; i++) idx[i] = c.Map.Index(TrackingNames[i]);
                c.CustomDataIndex = _o.TrackingCustomData ? c.Map.Index("custom-data") : -1;
            };
            if (c.Map.Load(c.Fields)) bind();
            Func<int, string> get = i => c.Split.Get(idx[i]);
            Func<string, object> v = o => string.IsNullOrEmpty(o) ? null : o;
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                offset = line.NextOffset;
                c.Result.Lines++;
                if (line.Length == 0) { Noise(c, line.Oversized ? LogLine.TooLong : "Empty line", 1); continue; }
                if (line.First == '#')
                {
                    if (line.StartsWith("#Fields:")) { string text = line.Text(); c.Map.Load(text); c.Fields = text; bind(); }
                    Noise(c, "Header", 1);
                    continue;
                }
                if (!c.Map.Loaded) { Noise(c, "No #Fields header", 1); continue; }
                c.Split.Split(line, ',');
                long t;
                if (!c.Split.TryTime(idx[0], out t)) { Noise(c, "Unreadable line", 1); continue; }
                Seen(c, t);
                if (t < _o.RetentionCutoffMs) { Noise(c, "Older than retention", 1); continue; }
                string evt = (get(8) ?? "").ToUpperInvariant();
                if (_ignoredEvents.Contains(evt)) { Noise(c, "Shadow redundancy event (" + evt + ")", 1); continue; }
                string rawSender = c.Split.GetCached(idx[19]);
                string sender = rawSender == null ? "" : Remember(c.Memo.Senders, rawSender, x => x.ToLowerInvariant());
                string recipients = (get(12) ?? "").ToLowerInvariant();
                if (sender.Length > 0 && Remember(c.Memo.SystemAddresses, sender, _systemAddress)) { Noise(c, "System or probe message", 1); continue; }
                if (recipients.Length > 0 && AllSystem(c.Memo, recipients)) { Noise(c, "System or probe message", 1); continue; }
                c.Result.Kept++;
                // The last column is msg_hash, computed here (parse thread) from the Message-ID of the row.
                object messageId = v(get(10));
                long? hash = Store.MessageHash(messageId as string);
                var row = new object[] {
                    t, c.Server, evt, v(get(7)), messageId, v(get(9)), v(get(11)), v(sender), v(Identity.Cap(recipients, 8000)), v(Identity.Cap(get(13), 2000)),
                    (long)c.Split.GetInt(idx[15], 0), c.Split.GetLong(idx[14], 0), v(Identity.Cap(get(18), 300)), v(get(1)), v(get(2)), v(get(3)), v(get(4)), v(get(6)),
                    v(Identity.Cap(get(5), 400)), v(Identity.Cap(get(16), 1000)), v(Identity.Cap(get(17), 300)), v(get(22)), v(Identity.Cap(get(21), 400)), v(get(20)), v(get(23)),
                    hash.HasValue ? (object)hash.Value : null, null };
                NotifyTrackingRow(c, row);
                c.Messages.Add(row);
            }
            return offset;
        }

        /// <summary>Every recipient (lower case, ';' between them) is a system address; the verdict of each address is kept in the memo of the thread.</summary>
        bool AllSystem(Memo m, string recipients)
        {
            int start = 0;
            while (start <= recipients.Length)
            {
                int end = recipients.IndexOf(';', start);
                if (end < 0) end = recipients.Length;
                if (end > start && !Remember(m.SystemAddresses, recipients.Substring(start, end - start), _systemAddress)) return false;
                start = end + 1;
            }
            return true;
        }
    }
}
