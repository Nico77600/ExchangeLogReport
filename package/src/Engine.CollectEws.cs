// =============================================================================
//  Exchange Log Report - engine, collection of the Exchange Web Services back-end log
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The kind EwsBackEnd of the collector (Logging\Ews): the parse stage reads the new part of a file and returns the new read position, the
//  apply stage writes what the parse stage kept. The log is read for evidence only: nothing of it is stored but the address it names for a
//  security identifier (SID) that token requests of the front end log as their user.
//
//  Exchange logs the user of a token (OAuth) request as a SID. The EWS back-end log writes the same request again, with the same RequestId and
//  the user as an address (AuthenticatedUser). A SID that nothing else names is paired with that address when a line of this log has the
//  RequestId of one of its requests: the evidence kind "ews-backend" (see IdentityMap). It ranks with eas-mailbox, after the anchor and the
//  MAPI back end, and never makes a SID ambiguous against them.
//
//  The join needs the front-end request, so the log is read in the collection that reads the front-end line: the requests of the SIDs that
//  still need evidence are indexed by the apply thread while the HttpProxy files are applied (IndexEwsRequest), and the files of this kind are
//  parsed once every HttpProxy file is applied (ParseSchedule), against that index, which is then read only. A file is read only when the
//  index has a request, and at most Collection.EwsEvidenceMBPerRun bytes per collection; what is not read is passed over (the read position
//  moves to the end of the file), because its lines can be joined to the requests of this collection only.
// =============================================================================
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace ExchangeLogReport
{
    public sealed partial class CollectorOptions
    {
        /// <summary>Bytes of the EWS back-end log read per collection for SID evidence (Collection.EwsEvidenceMBPerRun).</summary>
        public long EwsEvidenceBytesPerRun = 512L * 1048576;
    }

    public sealed partial class Collector
    {
        // Bounds of the index: requests per SID (a few lines name an address as well as thousands), and in all.
        const int EwsRequestsPerSid = 100, EwsIndexMax = 200000;
        const string EwsBudgetReason = "Beyond the EWS evidence budget (not read)";

        Dictionary<Guid, string> _ewsIndex;     // RequestId of a token request of the front end -> its SID; written by the apply thread, then read only
        Dictionary<string, int> _ewsPerSid;
        int _ewsPlanned;                        // 0: not known yet, 1: a file of the EWS back end is planned, 2: none
        long _ewsBytesUsed;
        readonly object _ewsBudget = new object();
        bool _ewsBudgetReported;

        /// <summary>
        /// Apply thread, a front-end request whose user is a SID (before Canonical): the request is indexed by its RequestId when the EWS back end is
        /// planned and the SID still needs evidence. Only the HttpProxy lines of EWS under a bearer token are indexed.
        /// </summary>
        void IndexEwsRequest(AccessRecord r)
        {
            if (r.RequestId == null || !string.Equals(r.Source, "HttpProxy", StringComparison.Ordinal) || !string.Equals(r.Protocol, "Ews", StringComparison.OrdinalIgnoreCase)
                || !string.Equals(r.AuthType, "Bearer", StringComparison.OrdinalIgnoreCase)) return;
            if (_ewsPlanned == 0)
                _ewsPlanned = _o.EwsEvidenceBytesPerRun > 0 && _planned != null
                    && _planned.Any(j => string.Equals(j.Kind, "EwsBackEnd", StringComparison.OrdinalIgnoreCase) && j.Files.Count > 0) ? 1 : 2;
            if (_ewsPlanned != 1 || !_identities.NeedsEvidence(r.User)) return;
            Guid id;
            if (!Guid.TryParse(r.RequestId, out id)) return;
            var index = _ewsIndex ?? (_ewsIndex = new Dictionary<Guid, string>());
            if (index.Count >= EwsIndexMax) return;
            var perSid = _ewsPerSid ?? (_ewsPerSid = new Dictionary<string, int>(StringComparer.Ordinal));
            int n;
            perSid.TryGetValue(r.User, out n);
            if (n >= EwsRequestsPerSid) return;
            perSid[r.User] = n + 1;
            index[id] = r.User;
        }

        /// <summary>Parse thread: up to `wanted` bytes of the budget of the collection (what is left of it, at the time of the call).</summary>
        long ReserveEwsBytes(long wanted)
        {
            lock (_ewsBudget)
            {
                long take = Math.Min(Math.Max(0, _o.EwsEvidenceBytesPerRun - _ewsBytesUsed), wanted);
                _ewsBytesUsed += take;
                return take;
            }
        }

        long ParseEwsBackEnd(ParseContext c)
        {
            long offset = c.StartOffset;
            var index = _ewsIndex;
            if (string.IsNullOrEmpty(c.Path)) return offset;
            if (_identities == null || index == null || index.Count == 0) return SkipEwsFile(c, false);
            long take = ReserveEwsBytes(Math.Max(0, new FileInfo(c.Path).Length - offset));
            if (take <= 0) return SkipEwsFile(c, true);
            int iTime = -1, iReq = -1, iAuth = -1, iUser = -1, iImpersonated = -1;
            Action bind = () =>
            {
                var m = c.Map;
                iTime = m.Index("DateTime"); iReq = m.Index("RequestId"); iAuth = m.Index("AuthenticationType");
                iUser = m.Index("AuthenticatedUser"); iImpersonated = m.Index("ImpersonatedUser");
            };
            if (c.Map.Load(c.Fields)) bind();
            long unmatched = 0;
            bool full = false;
            foreach (var line in LogReader.Lines(c.Path, offset, c.Memo != null ? c.Memo.Read : null))
            {
                if (offset - c.StartOffset >= take) { full = true; break; }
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
                if (iReq < 0 || iUser < 0) { Noise(c, "No #Fields header", 1); continue; }
                c.Split.Split(line, ',');
                Guid id;
                string sid;
                string requestId = c.Split.Get(iReq);
                if (requestId == null || !Guid.TryParse(requestId, out id) || !index.TryGetValue(id, out sid)) { unmatched++; continue; }
                long t;
                if (!c.Split.TryTime(iTime, out t)) { Noise(c, "Unreadable line", 1); continue; }
                Seen(c, t);
                // A token request of a user: the line names the user as an address. An application token names nobody; a request made on behalf of
                // another mailbox (impersonation) names a caller that is not the mailbox: neither pairs the SID with an account.
                string authentication = c.Split.Get(iAuth), user = c.Split.Get(iUser), impersonated = c.Split.Get(iImpersonated);
                if (!string.Equals(authentication, "Bearer", StringComparison.OrdinalIgnoreCase) || user == null) { Noise(c, "Token request without a user (EWS back end)", 1); continue; }
                if (impersonated != null && !string.Equals(impersonated, user, StringComparison.OrdinalIgnoreCase)) { Noise(c, "Impersonated request (EWS back end)", 1); continue; }
                // Lower-casing a character outside ASCII can give an ASCII letter: such a value is refused before it is lower-cased.
                string address = user.All(ch => ch < 128) && WellFormedAddress(user = user.ToLowerInvariant()) ? user : null;
                if (address == null) { Noise(c, "User that is not a well-formed address (EWS back end)", 1); continue; }
                c.Result.Kept++;
                AddFileAddress(c, sid, address, t, true);
            }
            if (unmatched > 0) Noise(c, "Request of no SID that needs evidence", unmatched);
            if (full)
            {
                // The budget of the collection is spent: the rest of the file is not read, and the next collection starts after it.
                Noise(c, EwsBudgetReason, 1);
                offset = EwsTailOffset(c.Path, offset);
            }
            return offset;
        }

        /// <summary>
        /// A file that is not read in this collection (no request to join, or the budget spent): its read position moves to the end of its last
        /// complete line, so that it is not listed again. Its header is read once, so that a later read knows the columns.
        /// </summary>
        long SkipEwsFile(ParseContext c, bool overBudget)
        {
            if (c.Fields == null && c.StartOffset == 0)
            {
                int seen = 0;
                foreach (var line in LogReader.Lines(c.Path, 0, c.Memo != null ? c.Memo.Read : null))
                {
                    if (++seen > 12) break;
                    if (line.First == '#' && line.StartsWith("#Fields:")) { c.Fields = line.Text(); break; }
                }
            }
            if (overBudget) Noise(c, EwsBudgetReason, 1);
            return EwsTailOffset(c.Path, c.StartOffset);
        }

        /// <summary>The offset after the last line end of the file (found in its last 64 KB); `start` when there is none, or nothing after `start`.</summary>
        static long EwsTailOffset(string path, long start)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                long length = fs.Length;
                if (length <= start) return start;
                int size = (int)Math.Min(length - start, 65536);
                var buffer = new byte[size];
                fs.Seek(length - size, SeekOrigin.Begin);
                int got = 0;
                while (got < size)
                {
                    int read = fs.Read(buffer, got, size - got);
                    if (read <= 0) break;
                    got += read;
                }
                for (int i = got - 1; i >= 0; i--)
                    if (buffer[i] == (byte)'\n') return length - size + i + 1;
                return start;
            }
        }

        void ApplyEwsBackEnd(ApplyFile f, ParseContext c)
        {
            MergeEvidence(c);
            long skipped;
            if (!_ewsBudgetReported && f != null && f.Result != null && f.Result.NoiseReasons.TryGetValue(EwsBudgetReason, out skipped) && skipped > 0)
            {
                _ewsBudgetReported = true;
                _messages.Add("WARN|" + string.Format(System.Globalization.CultureInfo.InvariantCulture,
                    "Identities: the EWS back-end log was read up to Collection.EwsEvidenceMBPerRun ({0:N0} MB) and the rest of it was passed over; an account that only EWS requests name may stay unresolved.",
                    _o.EwsEvidenceBytesPerRun / 1048576));
            }
        }
    }
}
