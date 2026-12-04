// =============================================================================
//  Exchange Log Report - engine, identity map of the security identifiers
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  What the logs say of one security identifier (SID) and how it resolves to an account. The collection fills it, the report and the portal read its result.
// =============================================================================
// =============================================================================
//  Exchange Log Report - engine, part 5: client sessions and back-end correlation
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  A client session is what one client did for one user on one day, until it
//  stays idle longer than SessionIdleMinutes. Its key depends on the protocol:
//    Mapi       user | client address | mailbox GUID | client instance (X-ClientInfo of Outlook)
//    Eas        user | user agent (device model and build; mobile devices change address all the time)
//    Imap4/Pop3 user | client address
//    others     user | client address | user agent
//  The same key is computed from the front-end logs (HttpProxy, IIS) and from the
//  back-end logs, which is how one session gathers several log files:
//    MapiBackEnd  Logging\MapiHttp\Mailbox: Outlook version, cached mode, MAPI status codes
//                 (an HTTP 200 can carry a MAPI failure), same RequestId as HttpProxy
//    EasBackEnd   W3SVC2 (Exchange Back End): ActiveSync errors hidden behind HTTP 200
//                 (DeviceNotProvisioned, UserDisabledForSync...), access state, EAS version
//    Imap4/Pop3   front end (client address, logon, proxy target) and back end (every
//                 command and its result). Back-end connections only know the front-end
//                 server: they are attached to the matching session at the end of the run.
//  Sessions keep their counters, plus a timeline ("steps") per log file: every
//  failure, slow request and milestone (Connect, Provision, logon...) and the first
//  requests of the session are kept one by one; the other successes are folded into
//  "batch" steps. Long healthy sessions stay small, problems keep their detail.
//  The back-end logs are parsed by the parse threads (records only); the sessions
//  are only touched by the apply thread, and written once per batch of files.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{

    /// <summary>What the logs say of one security identifier: one row of identity_map.</summary>
    sealed class IdentityEntry
    {
        public string Sid, User, Status = IdentityMap.Unresolved;
        public readonly Dictionary<string, Dictionary<string, long>> Names = new Dictionary<string, Dictionary<string, long>>(StringComparer.Ordinal);   // kind -> name -> lines
        public readonly Dictionary<string, long[]> Days = new Dictionary<string, long[]>(StringComparer.Ordinal);   // back-end kind -> first and last UTC day of its lines
        public readonly Dictionary<string, long> Hints = new Dictionary<string, long>(StringComparer.Ordinal);   // account the device reported (or "eas-backend:" account of its device) -> lines
        public long Lines, FirstMs, LastMs;
        public long? ResolvedMs, AppliedMs;
        public bool Dirty;
        public bool System;     // User matches Noise.SystemUserPatterns
        public bool Unmerged;   // merged with User, then no longer resolved in this collection (the merge stays)
        public string Ignored;  // the mapping file entry the logs contradict (null: none)
        public bool Literal;    // resolved to an address kept as logged: no account form is made of it
        public string RenameFrom;   // the address the rows were merged with, while only a back-end log named the SID, and stronger evidence now names an account

        /// <summary>The account the rows of the SID were merged with while it was resolved, for a SID no longer resolved (null otherwise).</summary>
        public string MergedWith { get { return Status != IdentityMap.Resolved && AppliedMs != null ? User : null; } }
    }


    /// <summary>
    /// Evidence of the security identifiers (SIDs) Exchange logs as the user of token (OAuth) requests, and their resolution: a SID resolves
    /// to an account only when every line that pairs it with a name names that account. Within one kind of evidence every name must be the
    /// same account (same bare name, same domain when both have one), and the kinds must agree with each other; any disagreement makes the SID
    /// ambiguous: it stays as logged. The anchor kind (the account's own ActiveSync, OWA or ECP lines) resolves at once; the mapi-backend kind
    /// (a join of the back end with the front end) resolves alone only when its lines span two days at least, or with a mapping file entry that
    /// names the same account. The eas-mailbox kind (the address the ActiveSync back end logs next to the SID) and the ews-backend kind (the
    /// address the EWS back end logs for the same request) rank after both: they are used only when no other log evidence names the SID, only
    /// when every line of both gives the same address, and they never make a SID ambiguous against the stronger kinds.
    /// The manual mapping file ranks last and never overrides the anchor and mapi-backend evidence; a file entry wins over the address kinds without
    /// being reported as contradicted. Resolution takes effect in two steps: the
    /// collection writes the requests of the SIDs resolved when it started under their account (Freeze), and its evidence is applied to the
    /// stored rows by the pass at its end, once every file's evidence is in.
    /// </summary>
    sealed class IdentityMap
    {
        public const string Resolved = "resolved", Ambiguous = "ambiguous", Unresolved = "unresolved";
        public const string Anchor = "anchor", MapiBackEnd = "mapi-backend", EasMailbox = "eas-mailbox", EwsBackEnd = "ews-backend", File = "file";
        /// <summary>
        /// What a SID named only by eas-mailbox or ews-backend evidence resolves to. true: the address as logged; its rows merge only with the rows stored under
        /// exactly that address, and stronger evidence later moves them to the account. false: the account the bare-name rule gives ("sam@suffix"
        /// to the known "domain\sam"), which is wrong when another account has that name.
        /// </summary>
        static readonly bool EasMailboxKeepsAddress = true;
        /// <summary>Prefix of a hint: the account the ActiveSync back end logged for a device the front end saw under the SID (never used to merge).</summary>
        public const string EasBackEnd = "eas-backend";
        const string DaysKind = "days";
        static readonly string[] LogKinds = { Anchor, MapiBackEnd };
        internal static readonly string[] Kinds = { Anchor, MapiBackEnd, EasMailbox, EwsBackEnd, File };
        /// <summary>The kinds that name an address as logged, ranked after the others: eas-mailbox, then ews-backend. Together they must name one address.</summary>
        static readonly string[] AddressKinds = { EasMailbox, EwsBackEnd };
        public const int MaxNames = 8, MaxHints = 4;
        const long DayMs = 86400000L;

        readonly Dictionary<string, IdentityEntry> _entries = new Dictionary<string, IdentityEntry>(StringComparer.Ordinal);
        Dictionary<string, string> _frozen = new Dictionary<string, string>(StringComparer.Ordinal);   // SID -> account when the collection started (null: system account)
        HashSet<string> _frozenLiteral = new HashSet<string>(StringComparer.Ordinal);   // the SIDs of _frozen that resolved to an address kept as logged
        readonly Func<string, string> _canonical;
        readonly Func<string, bool> _system;

        /// <summary>canonical: the account form of a name ("sam@suffix" to the known "domain\sam"); system: the SystemUserPatterns test.</summary>
        public IdentityMap(Func<string, string> canonical, Func<string, bool> system) { _canonical = canonical; _system = system; }

        public IEnumerable<IdentityEntry> Entries { get { return _entries.Values; } }
        public bool Has(string sid) { return _entries.ContainsKey(sid); }

        public void Load(IdentityEntry e)
        {
            e.System = e.User != null && _system(e.User);
            _entries[e.Sid] = e;
        }

        IdentityEntry Get(string sid, long t)
        {
            IdentityEntry e;
            if (!_entries.TryGetValue(sid, out e)) { e = new IdentityEntry { Sid = sid, FirstMs = t, LastMs = t, Dirty = true }; _entries[sid] = e; }
            return e;
        }

        static void Span(IdentityEntry e, long first, long last)
        {
            if (first < e.FirstMs) e.FirstMs = first;
            if (last > e.LastMs) e.LastMs = last;
        }

        /// <summary>The SIDs resolved now are the ones TryResolve answers until the next call (the start of a collection).</summary>
        public void Freeze()
        {
            var frozen = new Dictionary<string, string>(StringComparer.Ordinal);
            var literal = new HashSet<string>(StringComparer.Ordinal);
            foreach (var e in _entries.Values)
                if (e.Status == Resolved && e.User != null)
                {
                    frozen[e.Sid] = e.System ? null : e.User;
                    if (e.Literal) literal.Add(e.Sid);
                }
            _frozen = frozen;
            _frozenLiteral = literal;
        }

        /// <summary>The SID resolved to an address kept as logged (Freeze): the account of its rows is that address, not an account form of it.</summary>
        public bool IsLiteral(string sid) { return _frozenLiteral.Contains(sid); }

        /// <summary>Lines of one kind of evidence (first and last time) that pair the SID with a name (lower case, as logged); re-evaluates the SID.</summary>
        public void Add(string sid, string kind, string name, long lines, long first, long last, long now)
        {
            if (string.IsNullOrEmpty(name) || Identity.IsSid(name)) return;
            name = name.Replace(';', ',');
            var e = Get(sid, first);
            Dictionary<string, long> names;
            if (!e.Names.TryGetValue(kind, out names)) { names = new Dictionary<string, long>(StringComparer.Ordinal); e.Names[kind] = names; }
            long n;
            bool known = names.TryGetValue(name, out n);
            if (!known && names.Count >= MaxNames) return;
            names[name] = n + lines;
            Span(e, first, last);
            // A further line with an address already recorded only counts: it changes no verdict, and the back end logs one such line per token request.
            if (known && (kind == EasMailbox || kind == EwsBackEnd)) { e.Dirty = true; return; }
            if (kind == MapiBackEnd)
            {
                long d0 = first / DayMs, d1 = last / DayMs;
                long[] days;
                if (!e.Days.TryGetValue(kind, out days)) e.Days[kind] = new[] { d0, d1 };
                else { days[0] = Math.Min(days[0], d0); days[1] = Math.Max(days[1], d1); }
            }
            e.Dirty = true;
            Evaluate(e, now);
        }

        /// <summary>An account seen with the SID that is not evidence (ActiveSync User=, or the eas-backend account of its device): a hint, never used to merge.</summary>
        public void Hint(string sid, string value, long lines, long first, long last)
        {
            if (string.IsNullOrEmpty(value)) return;
            value = value.Replace(';', ',');
            var e = Get(sid, first);
            long n;
            if (!e.Hints.TryGetValue(value, out n) && e.Hints.Count >= MaxHints) return;
            e.Hints[value] = n + lines;
            Span(e, first, last);
            e.Dirty = true;
        }

        /// <summary>A request recorded under the SID.</summary>
        public void Observe(string sid, long t)
        {
            var e = Get(sid, t);
            e.Lines++;
            Span(e, t, t);
            // The requests of a SID resolved to a system account are written under the SID and removed by the next pass.
            if (e.Status == Resolved && e.System) e.AppliedMs = null;
            e.Dirty = true;
        }

        /// <summary>
        /// The account of a SID resolved when the collection started (Freeze); false for any other SID and for a SID resolved to a system account
        /// (its rows become noise).
        /// </summary>
        public bool TryResolve(string sid, out string user)
        {
            return _frozen.TryGetValue(sid, out user) && user != null;
        }

        public static string Domain(string name)
        {
            int b = name.IndexOf('\\');
            return b > 0 ? name.Substring(0, b) : null;
        }

        /// <summary>Two names of one account: the same bare name, and the same domain when both have one.</summary>
        public static bool SameAccount(string a, string b)
        {
            if (!string.Equals(Identity.Bare(a), Identity.Bare(b), StringComparison.Ordinal)) return false;
            string da = Domain(a), db = Domain(b);
            return da == null || db == null || string.Equals(da, db, StringComparison.Ordinal);
        }

        static bool Agree(Dictionary<string, long> names)
        {
            var list = names.Keys.ToList();
            for (int i = 0; i < list.Count; i++)
                for (int j = i + 1; j < list.Count; j++)
                    if (!SameAccount(list[i], list[j])) return false;
            return true;
        }

        /// <summary>The name of an agreeing kind: the "domain\sam" form first, then the most lines, then the ordinal order.</summary>
        static string Pick(Dictionary<string, long> names)
        {
            return names.OrderBy(x => x.Key.IndexOf('\\') > 0 ? 0 : 1).ThenByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal).First().Key;
        }

        /// <summary>The lines of a back-end kind fall on two different days at least.</summary>
        static bool TwoDays(IdentityEntry e, string kind)
        {
            long[] days;
            return e.Days.TryGetValue(kind, out days) && days[1] > days[0];
        }

        /// <summary>
        /// The one address the back-end logs name for the SID (the ActiveSync back end, then the EWS back end, together); null when none, or when
        /// the lines give more than one: two addresses, from one kind or from two, are no evidence at all.
        /// </summary>
        public static string BackEndAddress(IdentityEntry e)
        {
            string address = null;
            foreach (var kind in AddressKinds)
            {
                Dictionary<string, long> names;
                if (!e.Names.TryGetValue(kind, out names)) continue;
                foreach (var name in names.Keys)
                {
                    if (address == null) address = name;
                    else if (!string.Equals(address, name, StringComparison.Ordinal)) return null;
                }
            }
            return address;
        }

        /// <summary>The rows of the SID were merged with an address a back-end log named, as logged.</summary>
        static bool MergedWithAddress(IdentityEntry e)
        {
            if (e.AppliedMs == null || e.User == null || e.User.IndexOf('@') <= 0 || e.User.IndexOf('\\') >= 0) return false;
            foreach (var kind in AddressKinds)
            {
                Dictionary<string, long> names;
                if (e.Names.TryGetValue(kind, out names) && names.ContainsKey(e.User)) return true;
            }
            return false;
        }

        /// <summary>
        /// The SID still needs evidence: no stronger evidence, no mapping file entry and no address resolved it, and it is not ambiguous. The EWS
        /// back end is read for the requests of such a SID only.
        /// </summary>
        public bool NeedsEvidence(string sid)
        {
            IdentityEntry e;
            return _entries.TryGetValue(sid, out e) && e.Status == Unresolved;
        }

        /// <summary>
        /// The status and account of a SID from its evidence. A SID whose rows were merged with an account keeps that account (MergedWith) when
        /// later evidence makes it ambiguous or unresolved: the merge is not undone, and Unmerged marks the change for the collection log.
        /// </summary>
        public void Evaluate(IdentityEntry e, long now)
        {
            string best = null, bestKind = null;
            bool ambiguous = false;
            var picks = new List<string>();
            foreach (var kind in LogKinds)
            {
                Dictionary<string, long> names;
                if (!e.Names.TryGetValue(kind, out names) || names.Count == 0) continue;
                if (!Agree(names)) { ambiguous = true; continue; }
                string pick = Pick(names);
                if (picks.Any(p => !SameAccount(p, pick))) ambiguous = true;
                picks.Add(pick);
                if (best == null) { best = pick; bestKind = kind; }
            }
            Dictionary<string, long> file;
            string manual = e.Names.TryGetValue(File, out file) && file.Count > 0 ? Pick(file) : null;
            string status, user = null;
            bool literal = false;
            e.Ignored = null;
            if (ambiguous) { status = Ambiguous; if (manual != null) e.Ignored = manual; }
            else if (best != null)
            {
                bool contradicted = manual != null && !SameAccount(manual, best);
                if (contradicted) e.Ignored = manual;
                if (bestKind == Anchor || TwoDays(e, bestKind) || (manual != null && !contradicted)) { status = Resolved; user = best; }
                else status = Unresolved;
            }
            else if (manual != null) { status = Resolved; user = manual; }
            else
            {
                // The weakest log evidence: considered only when no other kind names the SID. Several addresses are no evidence at all.
                string address = BackEndAddress(e);
                if (address != null) { status = Resolved; user = address; literal = EasMailboxKeepsAddress; }
                else status = Unresolved;
            }
            if (user != null && !literal) user = _canonical(user);
            if (status == Resolved && user != null && !string.Equals(user, e.User, StringComparison.Ordinal) && MergedWithAddress(e)) e.RenameFrom = e.User;
            if (status != Resolved && e.AppliedMs != null && e.User != null)
            {
                // Rows already merged with e.User stay with it.
                if (status == e.Status) return;
                if (e.Status == Resolved) e.Unmerged = true;
                e.Status = status;
                e.Dirty = true;
                return;
            }
            if (status == e.Status && string.Equals(user, e.User, StringComparison.Ordinal)) { e.Literal = literal; return; }
            if (status == Resolved) { e.ResolvedMs = now; e.AppliedMs = null; }
            e.Status = status;
            e.User = user;
            e.Literal = literal;
            e.System = user != null && _system(user);
            e.Dirty = true;
        }

        /// <summary>
        /// "anchor:contoso\hank=312;mapi-backend:hank@contoso.test=40;days:mapi-backend=20390-20391": the evidence by kind rank, then most lines,
        /// then name; then the first and last day of each back-end kind.
        /// </summary>
        public static string NamesText(IdentityEntry e)
        {
            var parts = new List<string>();
            foreach (var kind in Kinds)
            {
                Dictionary<string, long> names;
                if (!e.Names.TryGetValue(kind, out names)) continue;
                foreach (var kv in names.OrderByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal))
                    parts.Add(kind + ":" + kv.Key + "=" + kv.Value.ToString(CultureInfo.InvariantCulture));
            }
            foreach (var kv in e.Days.OrderBy(x => x.Key, StringComparer.Ordinal))
                parts.Add(DaysKind + ":" + kv.Key + "=" + kv.Value[0].ToString(CultureInfo.InvariantCulture) + "-" + kv.Value[1].ToString(CultureInfo.InvariantCulture));
            return parts.Count == 0 ? null : string.Join(";", parts);
        }

        /// <summary>The names text as shown to the operator: the evidence, without the days of the back-end kinds.</summary>
        public static string EvidenceText(string names)
        {
            if (string.IsNullOrEmpty(names)) return names;
            var parts = names.Split(';').Where(p => !p.StartsWith(DaysKind + ":", StringComparison.Ordinal)).ToArray();
            return parts.Length == 0 ? null : string.Join(";", parts);
        }

        public static string HintsText(IdentityEntry e)
        {
            if (e.Hints.Count == 0) return null;
            return string.Join(";", e.Hints.OrderByDescending(x => x.Value).ThenBy(x => x.Key, StringComparer.Ordinal).Select(kv => kv.Key + "=" + kv.Value.ToString(CultureInfo.InvariantCulture)));
        }

        /// <summary>The names text read back (the kind "file" is left out: the mapping file is read again at every collection; unknown kinds too).</summary>
        public static void ParseNames(string text, IdentityEntry e)
        {
            if (string.IsNullOrEmpty(text)) return;
            foreach (var part in text.Split(';'))
            {
                int colon = part.IndexOf(':'), eq = part.LastIndexOf('=');
                if (colon <= 0 || eq <= colon) continue;
                string kind = part.Substring(0, colon), value = part.Substring(eq + 1);
                if (kind == DaysKind)
                {
                    int dash = value.IndexOf('-');
                    long d0, d1;
                    if (dash > 0 && long.TryParse(value.Substring(0, dash), NumberStyles.Integer, CultureInfo.InvariantCulture, out d0)
                        && long.TryParse(value.Substring(dash + 1), NumberStyles.Integer, CultureInfo.InvariantCulture, out d1))
                        e.Days[part.Substring(colon + 1, eq - colon - 1)] = new[] { d0, d1 };
                    continue;
                }
                long n;
                if (kind == File || Array.IndexOf(Kinds, kind) < 0 || !long.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out n)) continue;
                Dictionary<string, long> names;
                if (!e.Names.TryGetValue(kind, out names)) { names = new Dictionary<string, long>(StringComparer.Ordinal); e.Names[kind] = names; }
                names[part.Substring(colon + 1, eq - colon - 1)] = n;
            }
        }

        public static void ParseHints(string text, IdentityEntry e)
        {
            if (string.IsNullOrEmpty(text)) return;
            foreach (var part in text.Split(';'))
            {
                int eq = part.LastIndexOf('=');
                long n;
                if (eq > 0 && long.TryParse(part.Substring(eq + 1), NumberStyles.Integer, CultureInfo.InvariantCulture, out n)) e.Hints[part.Substring(0, eq)] = n;
            }
        }
    }
}
