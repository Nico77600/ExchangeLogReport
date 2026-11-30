// =============================================================================
//  Exchange Log Report - chronology data of a message: the events of the route and the facts the page needs to tell them in plain words
//  Author: Nicolas Fabert
//
//  The chronology of a message (one block per server in travel order, one plain sentence per step) is composed by the page, when the message is
//  opened, from the compact data written here (templates\Report.module.chronology.js, with the sentences of Report.reasons.json). The data holds
//  the events as the route builder ordered them: codes, times, and servers, addresses and texts as indexes into one table of strings per message.
//  It also holds what only the engine can establish: the proofs of the mail flow rules, the Edge servers and the rule names of Discover, the
//  result of each recipient and the sendings of the result model. Nothing here writes a sentence and nothing decides the result of a message.
// =============================================================================
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading;

namespace ExchangeLogReport
{
    public static partial class ReportBuilder
    {
        /// <summary>What the chronology data reads besides the events of the message.</summary>
        internal sealed class ChronologySettings
        {
            /// <summary>The proof rules of the end of the route (null: no hand-off is shown as sent outside).</summary>
            public MailFlowRules Rules;
            /// <summary>An Edge Transport server of the organization recorded by Discover (null: none is known).</summary>
            public Func<string, bool> IsEdge;
            /// <summary>The name of a transport rule from its identifier, null when unknown (null: identifiers are shown).</summary>
            public Func<string, string> RuleName;
            /// <summary>The time of a step as the page shows it (wall-clock seconds), when it is not the one the route is built with (the portal's route keeps UTC milliseconds for the page to format); null: the route's own.</summary>
            public Func<long, object> Local;

            /// <summary>The settings of a report: the proof rules and the Discover lookup (may be null).</summary>
            internal static ChronologySettings Create(MailFlowRules rules, DirectoryLookup directory)
            {
                var s = new ChronologySettings { Rules = rules };
                if (directory != null)
                {
                    s.IsEdge = directory.IsEdge;
                    s.RuleName = guid => { string name; long asOf; bool current; return directory.TryRule(guid, out name, out asOf, out current) ? name : null; };
                }
                return s;
            }
        }

        internal static partial class RouteBuilder
        {
            /// <summary>Chronologies whose data could not be written (the page keeps the route for those messages).</summary>
            internal static int ChronologyFailures;

            /// <summary>What writing the data cost in this process: the time in Stopwatch ticks, the messages and the characters written (read by the measurements).</summary>
            internal static long ChronologyTicks, ChronologyMessages, ChronologyChars;

            /// <summary>The version of the data; the page reads only the one it knows.</summary>
            internal const int ChronologyDataVersion = 1;

            /// <summary>The events the data names by their place in this list; any other event is written as its name. The page holds the same list.</summary>
            internal static readonly string[] ChronologyEvents = {
                "SUBMIT", "RECEIVE", "RESUBMIT", "AGENTINFO", "EXPAND", "RESOLVE", "REDIRECT", "TRANSFER", "SEND", "SENDEXTERNAL", "DEFER", "SUBMITDEFER",
                "RESUBMITDEFER", "DELIVER", "DUPLICATEDELIVER", "FAIL", "DELIVERFAIL", "SUBMITFAIL", "RESUBMITFAIL", "DSN", "DROP", "INITMESSAGECREATED",
                "MODERATORAPPROVE", "MODERATORREJECT", "MODERATIONEXPIRE", "POISONMESSAGE", "BADMAIL", "THROTTLE", "PROCESS", "PROCESSMEETINGMESSAGE",
                "NOTIFYMAPI", "LOAD", "SUPPRESSED", "DUPLICATEEXPAND", "DUPLICATEREDIRECT", "HARECEIVE", "HADISCARD", "HAREDIRECT", "HAREDIRECTFAIL" };
            static readonly Dictionary<string, int> ChronologyEventCode = ChronologyEvents.Select((n, i) => new KeyValuePair<string, int>(n, i)).ToDictionary(p => p.Key, p => p.Value, StringComparer.Ordinal);

            // The flags of a tracking step: facts the page cannot establish, written for the steps that the sentences need them for.
            const int FlagProvenOutside = 1, FlagEdge = 2, FlagSendExternalOutside = 4, FlagEmptyList = 8;

            // A text longer than this is cut where it is written: the page must stay usable with hostile data. No log line holds a value this long.
            const int ChronologyTextBound = 262144;
            const int ChronologyHostBound = 255, ChronologyNameCap = 48;

            static readonly ConcurrentDictionary<string, bool> AddressCache = new ConcurrentDictionary<string, bool>(StringComparer.Ordinal);

            static bool IsAddress(string host)
            {
                bool known;
                if (AddressCache.TryGetValue(host, out known)) return known;
                System.Net.IPAddress ip;
                known = System.Net.IPAddress.TryParse(host, out ip);
                if (AddressCache.Count > 20000) AddressCache.Clear();
                AddressCache[host] = known;
                return known;
            }

            /// <summary>A value of the logs as one line of printable text, cut as the sentences cut it.</summary>
            static string CapName(string text, int max)
            {
                if (text == null) return "";
                text = CleanLine(text);
                return text.Length <= max ? text : text.Substring(0, max - 1) + "\u2026";
            }

            static string CleanLine(string text)
            {
                if (string.IsNullOrEmpty(text)) return "";
                StringBuilder sb = null;
                for (int i = 0; i < text.Length; i++)
                {
                    char c = text[i];
                    bool bad = char.IsControl(c) || c == '\u2028' || c == '\u2029';
                    if (bad && sb == null) { sb = new StringBuilder(text.Length); sb.Append(text, 0, i); }
                    if (sb != null) sb.Append(bad ? ' ' : c);
                }
                return (sb == null ? text : sb.ToString()).Trim();
            }

            [ThreadStatic] static ChronologyWriter writer;

            /// <summary>The compact data of the chronology of the steps of Build as JSON; null when the steps cannot be written.</summary>
            static string ChronologyData(List<Step> ordered, List<Step> tracking, HashSet<string> collected, Func<long, object> local, ChronologySettings settings, MessageResult result)
            {
                if (settings == null || tracking.Count == 0 && !ordered.Any(s => !s.Tracking)) return null;
                long started = System.Diagnostics.Stopwatch.GetTimestamp();
                try
                {
                    string data = (writer ?? (writer = new ChronologyWriter())).Write(ordered, tracking, collected, settings.Local ?? local, settings, result);
                    Interlocked.Increment(ref ChronologyMessages); Interlocked.Add(ref ChronologyChars, data.Length);
                    return data;
                }
                catch (Exception)
                {
                    Interlocked.Increment(ref ChronologyFailures);
                    return null;
                }
                finally { Interlocked.Add(ref ChronologyTicks, System.Diagnostics.Stopwatch.GetTimestamp() - started); }
            }

            sealed class ChronologyWriter
            {
                StringBuilder body = new StringBuilder(4096), output = new StringBuilder(4096);
                readonly Dictionary<string, int> table = new Dictionary<string, int>(StringComparer.Ordinal);
                readonly List<string> strings = new List<string>();
                readonly SortedSet<int> addresses = new SortedSet<int>();
                readonly Dictionary<string, ResultCode> codes = new Dictionary<string, ResultCode>(StringComparer.OrdinalIgnoreCase);
                readonly HashSet<int> codeRefs = new HashSet<int>();
                readonly List<int> codeOrder = new List<int>();
                readonly HashSet<string> journeyServers = new HashSet<string>(StringComparer.Ordinal);
                Func<long, object> local;
                long bucket, bucketOffset;
                bool haveBucket;
                int baseOffset;

                int Ref(string text)
                {
                    if (text == null) return -1;
                    int at;
                    if (table.TryGetValue(text, out at)) return at;
                    if (text.Length > ChronologyTextBound)
                    {
                        int cut = ChronologyTextBound;
                        if (char.IsHighSurrogate(text[cut - 1])) cut--;
                        text = text.Substring(0, cut);
                        if (table.TryGetValue(text, out at)) return at;
                    }
                    at = strings.Count;
                    strings.Add(text);
                    table[text] = at;
                    return at;
                }

                int HostRef(string host)
                {
                    // No host name is longer than 255 characters: what is longer is no name, and the page shows names as they are logged.
                    if (host != null && host.Length > ChronologyHostBound) host = host.Substring(0, char.IsHighSurrogate(host[ChronologyHostBound - 1]) ? ChronologyHostBound - 1 : ChronologyHostBound);
                    int at = Ref(host);
                    if (at >= 0 && host.IndexOf('.') >= 0 && IsAddress(strings[at])) addresses.Add(at);
                    return at;
                }

                /// <summary>Seconds that the wall clock of a time is ahead of UTC, as the page shows it.</summary>
                int OffsetOf(long ms)
                {
                    if (ms <= 0) return baseOffset;
                    long b = ms / 900000;
                    if (haveBucket && b == bucket) return (int)bucketOffset;
                    object v = local(ms);
                    long seconds = v == null ? 0 : Convert.ToInt64(v, CultureInfo.InvariantCulture);
                    bucket = b; bucketOffset = seconds - ms / 1000; haveBucket = true;
                    return (int)bucketOffset;
                }

                static void Escape(StringBuilder sb, string s)
                {
                    sb.Append('"');
                    int start = 0;
                    for (int i = 0; i < s.Length; i++)
                    {
                        char c = s[i];
                        string rep = null;
                        if (c == '"') rep = "\\\"";
                        else if (c == '\\') rep = "\\\\";
                        else if (c == '<' || c == '>' || c == '&') rep = "\\u00" + ((int)c).ToString("x2", CultureInfo.InvariantCulture);
                        else if (c < 0x20) rep = c == '\n' ? "\\n" : c == '\r' ? "\\r" : c == '\t' ? "\\t" : "\\u" + ((int)c).ToString("x4", CultureInfo.InvariantCulture);
                        else if (char.IsSurrogate(c))
                        {
                            if (char.IsHighSurrogate(c) && i + 1 < s.Length && char.IsLowSurrogate(s[i + 1])) { i++; continue; }
                            rep = "\\u" + ((int)c).ToString("x4", CultureInfo.InvariantCulture);
                        }
                        else if (c == '\u2028') rep = "\\u2028";
                        else if (c == '\u2029') rep = "\\u2029";
                        if (rep == null) continue;
                        sb.Append(s, start, i - start).Append(rep);
                        start = i + 1;
                    }
                    sb.Append(s, start, s.Length - start).Append('"');
                }

                static void Num(StringBuilder sb, long n) { sb.Append(n.ToString(CultureInfo.InvariantCulture)); }

                ResultCode CodeOf(string address)
                {
                    ResultCode code;
                    return address != null && codes.TryGetValue(address, out code) ? code : ResultCode.Unknown;
                }

                static string S0(object[] row, int at) { return row != null && at < row.Length ? S(row[at]) : null; }

                internal string Write(List<Step> O, List<Step> T, HashSet<string> collected, Func<long, object> localTime, ChronologySettings S, MessageResult R)
                {
                    body.Clear(); output.Clear(); table.Clear(); strings.Clear(); addresses.Clear(); codes.Clear(); codeRefs.Clear(); codeOrder.Clear(); journeyServers.Clear();
                    local = localTime; haveBucket = false;
                    var rules = S.Rules;
                    bool proof = rules != null && rules.Active;
                    baseOffset = 0;
                    long firstMs = T.Count > 0 ? T[0].Ms : O.Count > 0 ? O[0].Ms : 0;
                    baseOffset = OffsetOf(firstMs);
                    if (R != null)
                        foreach (var sending in R.SendingList)
                            foreach (var r in sending.Recipients)
                                if (r.Address != null && r.Code != ResultCode.Unknown && !codes.ContainsKey(r.Address)) codes[r.Address] = r.Code;
                    if (proof)
                    {
                        string last = null;
                        foreach (var x in T) { if (string.Equals(x.Server, last, StringComparison.Ordinal)) continue; last = x.Server; journeyServers.Add(MailFlowRules.ServerKey(x.Server)); }
                    }
                    body.Append(",\"e\":[");
                    for (int i = 0; i < T.Count; i++)
                    {
                        if (i > 0) body.Append(',');
                        TrackingStep(T[i], proof, collected, rules, S, journeyServers);
                    }
                    body.Append("],\"s\":[");
                    bool firstSession = true;
                    foreach (var s in O)
                    {
                        if (s.Tracking) continue;
                        if (!firstSession) body.Append(',');
                        firstSession = false;
                        SmtpStepData(s);
                    }
                    body.Append(']');
                    ResultData(R);
                    body.Append('}');

                    output.Append("{\"v\":").Append(ChronologyDataVersion.ToString(CultureInfo.InvariantCulture)).Append(",\"z\":");
                    Num(output, baseOffset);
                    output.Append(",\"t\":[");
                    for (int i = 0; i < strings.Count; i++) { if (i > 0) output.Append(','); Escape(output, strings[i]); }
                    output.Append(']');
                    if (addresses.Count > 0)
                    {
                        output.Append(",\"ip\":[");
                        bool first = true;
                        foreach (var a in addresses) { if (!first) output.Append(','); first = false; Num(output, a); }
                        output.Append(']');
                    }
                    output.Append(body);
                    string text = output.ToString();
                    // The buffers are kept for the next message; one that grew for a very large message is let go.
                    if (body.Capacity > 4194304) body = new StringBuilder(4096);
                    if (output.Capacity > 4194304) output = new StringBuilder(4096);
                    return text;
                }

                // One tracking step: [time, event, source, server, internal id, sender, recipients, status, client, next host, next host address,
                // connector, related, source context, recipient count, submission, flags, extras]; a string is an index into the table (-1: none).
                void TrackingStep(Step x, bool proof, HashSet<string> collected, MailFlowRules rules, ChronologySettings S, HashSet<string> journeyServers)
                {
                    var sb = body;
                    sb.Append('[');
                    Num(sb, x.Ms); sb.Append(',');
                    int code;
                    if (ChronologyEventCode.TryGetValue(x.Event, out code)) Num(sb, code); else Escape(sb, x.Event);
                    sb.Append(',');
                    int keep = sb.Length;
                    Num(sb, Ref(x.Source)); sb.Append(',');
                    int server = HostRef(x.Server);
                    Num(sb, server); sb.Append(',');
                    Num(sb, Ref(x.InternalId)); sb.Append(',');
                    Num(sb, Ref(x.Sender)); sb.Append(',');
                    if (x.Rcpts.Length == 0) sb.Append('0');
                    else
                    {
                        sb.Append('[');
                        for (int i = 0; i < x.Rcpts.Length; i++) { if (i > 0) sb.Append(','); Num(sb, Ref(x.Rcpts[i])); }
                        sb.Append(']');
                    }
                    sb.Append(',');
                    Num(sb, Ref(x.Status)); sb.Append(',');
                    Num(sb, HostRef(x.Client)); sb.Append(',');
                    Num(sb, HostRef(x.Peer)); sb.Append(',');
                    Num(sb, Ref(S0(x.Row, 20))); sb.Append(',');
                    Num(sb, Ref(x.Connector)); sb.Append(',');
                    Num(sb, Ref(x.Related)); sb.Append(',');
                    Num(sb, Ref(S0(x.Row, 16))); sb.Append(',');
                    long declared = x.Row != null && x.Row.Length > 9 ? L(x.Row[9]) : 0;
                    Num(sb, declared); sb.Append(',');
                    Num(sb, x.Sub); sb.Append(',');
                    int flags = 0;
                    extra.Clear();
                    if (x.Event == "RECEIVE" && x.Source == "SMTP")
                    {
                        string client = Short(x.Client);
                        if (proof && !(client.Length > 0 && collected.Contains(client)))
                        {
                            string host = CapName(x.Client, ChronologyNameCap);
                            if (host.Length > 0 && ProvenOutsideHost(x, host, rules, S, journeyServers)) flags |= FlagProvenOutside;
                        }
                    }
                    else if (x.Event == "SEND" || x.Event == "SENDEXTERNAL")
                    {
                        if (S.IsEdge != null && !string.IsNullOrEmpty(x.Peer) && S.IsEdge(x.Peer)) flags |= FlagEdge;
                        if (x.Event == "SENDEXTERNAL" && proof) SendExternalFacts(x, rules, journeyServers, ref flags);
                        NoteCodes(x);
                    }
                    else if (x.Event == "FAIL" || x.Event == "DELIVERFAIL") NoteCodes(x);
                    else if (x.Event == "EXPAND" && x.EmptyList) flags |= FlagEmptyList;
                    else if (x.Event == "AGENTINFO") RuleFacts(x, S);
                    int offset = OffsetOf(x.Ms);
                    if (offset != baseOffset) Extra("\"o\":" + offset.ToString(CultureInfo.InvariantCulture));
                    Num(sb, flags);
                    if (extra.Length > 0) sb.Append(",{").Append(extra).Append('}');
                    else TrimTail(sb, keep);
                    sb.Append(']');
                }

                readonly StringBuilder extra = new StringBuilder();
                void Extra(string member) { if (extra.Length > 0) extra.Append(','); extra.Append(member); }

                // Cuts the trailing fields that hold nothing from a step that has just been written (its fields are separated by commas).
                void TrimTail(StringBuilder sb, int keep)
                {
                    int end = sb.Length;
                    while (end > keep)
                    {
                        int comma = end - 1;
                        while (comma >= keep && sb[comma] != ',') comma--;
                        int len = end - comma - 1;
                        bool empty = len == 2 && sb[comma + 1] == '-' && sb[comma + 2] == '1' || len == 1 && sb[comma + 1] == '0';
                        if (!empty || comma < keep) break;
                        end = comma;
                    }
                    sb.Length = end;
                }

                static bool ProvenOutsideHost(Step x, string host, MailFlowRules rules, ChronologySettings S, HashSet<string> journeyServers)
                {
                    string key = MailFlowRules.ServerKey(host);
                    if (key.Length == 0 || journeyServers.Contains(key) || rules.IsCollected(key)) return false;
                    if (S.IsEdge != null && S.IsEdge(host)) return false;
                    return rules.IsForeign(x.Sender);
                }

                // A SENDEXTERNAL step, for the recipients whose result the model does not give: whether the hand-off is a candidate for "sent outside"
                // (a next host that is no collected server, a connector that leaves the organization) and which of its recipients are foreign.
                void SendExternalFacts(Step s, MailFlowRules rules, HashSet<string> journeyServers, ref int flags)
                {
                    string peer = MailFlowRules.PeerKey(S0(s.Row, 14), S0(s.Row, 20));
                    if (peer.Length == 0 || rules.IsInternalConnector(s.Connector)) return;
                    if (journeyServers.Contains(peer) || rules.IsCollected(peer)) return;
                    flags |= FlagSendExternalOutside;
                    StringBuilder list = null;
                    for (int k = 0; k < s.Rcpts.Length; k++)
                    {
                        if (CodeOf(s.Rcpts[k]) != ResultCode.Unknown || !rules.IsForeign(s.Rcpts[k])) continue;
                        if (list == null) list = new StringBuilder("\"fr\":["); else list.Append(',');
                        list.Append(k.ToString(CultureInfo.InvariantCulture));
                    }
                    if (list != null) Extra(list.Append(']').ToString());
                }

                // The rules that an agent event names, with the name Discover gives each: [[id, name, action, mode], ...] (-1: none).
                void RuleFacts(Step x, ChronologySettings S)
                {
                    var seen = ResultModel.ParseRules(S0(x.Row, 22), x.Ms).Where(r => !string.IsNullOrWhiteSpace(r.Action)).ToList();
                    if (seen.Count == 0) return;
                    var sb = new StringBuilder("\"ru\":[");
                    for (int k = 0; k < seen.Count; k++)
                    {
                        if (k > 0) sb.Append(',');
                        string name = S.RuleName != null ? S.RuleName(seen[k].Id) : null;
                        sb.Append('[').Append(Ref(seen[k].Id).ToString(CultureInfo.InvariantCulture)).Append(',').Append(Ref(name).ToString(CultureInfo.InvariantCulture)).Append(',')
                          .Append(Ref(seen[k].Action).ToString(CultureInfo.InvariantCulture)).Append(',').Append(Ref(seen[k].Mode).ToString(CultureInfo.InvariantCulture)).Append(']');
                    }
                    Extra(sb.Append(']').ToString());
                }

                // The recipients of a hand-off or a failure that the result model has a result for.
                void NoteCodes(Step x)
                {
                    if (codes.Count == 0) return;
                    foreach (var r in x.Rcpts)
                        if (codes.ContainsKey(r)) { int at = Ref(r); if (codeRefs.Add(at)) codeOrder.Add(at); }
                }

                // One SMTP conversation: [time, server, receive, role, session, detail, linked tracking step].
                void SmtpStepData(Step s)
                {
                    var sb = body;
                    Step linked = s.Recv ?? s.Entry ?? (s.Partner != null ? (s.Partner.Recv ?? s.Partner.Entry) : null);
                    int at = linked != null && linked.Tracking ? linked.Seq : -1;
                    sb.Append('[');
                    Num(sb, s.Ms); sb.Append(',');
                    Num(sb, HostRef(s.Server)); sb.Append(',');
                    sb.Append(s.Receive ? '1' : '0').Append(',');
                    Num(sb, Ref(s.Role)); sb.Append(',');
                    Num(sb, Ref(S0(s.Row, 17))); sb.Append(',');
                    Num(sb, Ref(SmtpStep(s).Detail)); sb.Append(',');
                    Num(sb, at);
                    int offset = OffsetOf(s.Ms);
                    if (offset != baseOffset) { sb.Append(','); Num(sb, offset); }
                    sb.Append(']');
                }

                // What the result model says: the sendings, the marks, the reports, the final label and the result of the recipients named above.
                void ResultData(MessageResult R)
                {
                    var sb = body;
                    sb.Append(",\"c\":{");
                    if (R != null)
                    {
                        sb.Append("\"sn\":"); Num(sb, R.Sendings);
                        sb.Append(",\"mk\":"); Num(sb, (long)R.Marks);
                        if (R.Code != ResultCode.Unknown)
                        {
                            ResultFamily family = R.Family != ResultFamily.None ? R.Family : ResultModel.FamilyOf(R.Code);
                            string label = ResultModel.Label(R.Code);
                            if ((family == ResultFamily.Delivered || family == ResultFamily.NotDelivered || family == ResultFamily.SentToNextHop) && !string.IsNullOrEmpty(label))
                            { sb.Append(",\"ab\":"); Escape(sb, label.ToLowerInvariant()); }
                        }
                        if (!string.IsNullOrEmpty(R.ReportedBy)) { sb.Append(",\"rb\":"); Num(sb, Ref(R.ReportedBy)); }
                        if (!string.IsNullOrEmpty(R.ReportOf)) { sb.Append(",\"ro\":"); Num(sb, Ref(R.ReportOf)); }
                        sb.Append(",\"sl\":[");
                        for (int i = 0; i < R.SendingList.Count; i++)
                        {
                            if (i > 0) sb.Append(',');
                            sb.Append('['); Num(sb, R.SendingList[i].Number); sb.Append(','); Num(sb, R.SendingList[i].StartMs); sb.Append(']');
                        }
                        sb.Append(']');
                        if (codeOrder.Count > 0)
                        {
                            sb.Append(",\"rc\":[");
                            for (int i = 0; i < codeOrder.Count; i++)
                            {
                                if (i > 0) sb.Append(',');
                                sb.Append('['); Num(sb, codeOrder[i]); sb.Append(','); Num(sb, (long)CodeOf(strings[codeOrder[i]])); sb.Append(']');
                            }
                            sb.Append(']');
                        }
                    }
                    sb.Append('}');
                }
            }
        }
    }
}
